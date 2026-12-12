package main

import (
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"testing"
	"time"
)

func TestStorageHardlinksAndUninstallBoundary(t *testing.T) {
	root := t.TempDir()
	outside := t.TempDir()
	write := func(path, value string) {
		t.Helper()
		if err := os.MkdirAll(filepath.Dir(path), 0700); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(path, []byte(value), 0600); err != nil {
			t.Fatal(err)
		}
	}
	write(filepath.Join(outside, "keep"), "external data")
	if err := os.Symlink(filepath.Join(outside, "keep"), filepath.Join(root, ".migration-complete")); err != nil {
		t.Fatal(err)
	}
	program := filepath.Join(root, "packages/pkg/program")
	write(program, strings.Repeat("a", 20000))
	if err := os.MkdirAll(filepath.Join(root, "releases/v1"), 0700); err != nil {
		t.Fatal(err)
	}
	if err := os.Link(program, filepath.Join(root, "releases/v1/program")); err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink(outside, filepath.Join(root, "releases/v1/external")); err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink("releases/v1", filepath.Join(root, "current")); err != nil {
		t.Fatal(err)
	}
	write(filepath.Join(root, "data/settings"), "keep")
	// A retained file can share an inode with a package. Deleting that package
	// must not count its blocks as released while the user's link survives.
	if err := os.Link(program, filepath.Join(root, "data/copy")); err != nil {
		t.Fatal(err)
	}
	s, err := storage(root)
	if err != nil {
		t.Fatal(err)
	}
	du, err := exec.Command("du", "-s", "-B1", root).Output()
	if err != nil {
		t.Fatal(err)
	}
	want, _ := strconv.ParseInt(strings.Fields(string(du))[0], 10, 64)
	if s.Used != want || s.Retained < 20000 || s.Reclaimable >= s.Used || s.Available == 0 {
		t.Fatalf("incorrect storage: %+v, du=%d", s, want)
	}
	if err := uninstall(root, false); err != nil {
		t.Fatal(err)
	}
	for _, path := range []string{"current", "packages", "releases"} {
		if _, err := os.Lstat(filepath.Join(root, path)); !os.IsNotExist(err) {
			t.Fatalf("not removed: %s", path)
		}
	}
	for _, path := range []string{filepath.Join(root, "data/settings"), filepath.Join(root, "data/copy"), filepath.Join(outside, "keep")} {
		if _, err := os.Stat(path); err != nil {
			t.Fatal(err)
		}
	}
	if err := uninstall(root, false); err != nil {
		t.Fatal("repeat uninstall:", err)
	}
	if err := uninstall(root, true); err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(filepath.Join(root, "data")); !os.IsNotExist(err) {
		t.Fatal("purge retained user data")
	}
	if _, err := os.Stat(filepath.Join(root, ".migration-complete")); err != nil {
		t.Fatal("purge would reimport legacy data", err)
	}
	if data, err := os.ReadFile(filepath.Join(outside, "keep")); err != nil || string(data) != "external data" {
		t.Fatal("modified external files")
	}
}

func TestPurgeRefusesExternalHomeAndRootSymlink(t *testing.T) {
	root, outside := t.TempDir(), t.TempDir()
	if err := os.WriteFile(filepath.Join(root, "hardware.conf"), []byte("DENIAL_PERSIST_DIR="+outside+"\n"), 0600); err != nil {
		t.Fatal(err)
	}
	if err := os.Mkdir(filepath.Join(root, "releases"), 0700); err != nil {
		t.Fatal(err)
	}
	if err := uninstall(root, true); err == nil {
		t.Fatal("purged external home")
	}
	if _, err := os.Stat(filepath.Join(root, "releases")); err != nil {
		t.Fatal("deleted before preflight")
	}
	link := filepath.Join(t.TempDir(), "unsafe")
	if err := os.Symlink(root, link); err != nil {
		t.Fatal(err)
	}
	if err := uninstall(link, false); err == nil {
		t.Fatal("accepted symlink root")
	}
	if _, err := storage(link); err == nil {
		t.Fatal("counted symlink root")
	}
}

func TestDetachedLauncherInstallerSuccessFailureAndRetry(t *testing.T) {
	root, bin := t.TempDir(), t.TempDir()
	dir := filepath.Join(root, "launcher-updates")
	if err := os.Mkdir(dir, 0700); err != nil {
		t.Fatal(err)
	}
	cli := `#!/bin/sh
dir=$(dirname "$2")
case "$1" in
install)
  if [ -f "$dir/reject" ]; then echo '{"ret":1}'; exit 0; fi
  echo '{"ret":0}'
  ;;
start) echo started >"` + dir + `/started" ;;
esac
`
	if err := os.WriteFile(filepath.Join(bin, "miniapp_cli"), []byte(cli), 0700); err != nil {
		t.Fatal(err)
	}
	t.Setenv("PATH", bin+":"+os.Getenv("PATH"))
	filename := "8001779591038452.0_1_36.amr"
	packagePath := filepath.Join(dir, filename)
	script, err := filepath.Abs("../apply-launcher.sh")
	if err != nil {
		t.Fatal(err)
	}
	wait := func(path string) {
		t.Helper()
		deadline := time.Now().Add(8 * time.Second)
		for time.Now().Before(deadline) {
			if _, err := os.Stat(path); err == nil {
				return
			}
			time.Sleep(20 * time.Millisecond)
		}
		t.Fatal("updater did not finish:", path)
	}
	if err := os.WriteFile(packagePath, []byte("verified fixture"), 0600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "reject"), nil, 0600); err != nil {
		t.Fatal(err)
	}
	if err := applyLauncher(root, script, "../other.amr"); err == nil {
		t.Fatal("accepted invalid update path")
	}
	if err := applyLauncher(root, script, filename); err != nil {
		t.Fatal(err)
	}
	wait(filepath.Join(dir, "failed"))
	if _, err := os.Stat(packagePath); err != nil {
		t.Fatal("failed installer discarded verified package")
	}
	if _, err := os.Stat(filepath.Join(dir, "started")); !os.IsNotExist(err) {
		t.Fatal("started app after failed install")
	}
	if err := os.Remove(filepath.Join(dir, "reject")); err != nil {
		t.Fatal(err)
	}
	if err := applyLauncher(root, script, filename); err != nil {
		t.Fatal(err)
	}
	wait(filepath.Join(dir, "started"))
	for _, name := range []string{"failed", filename} {
		if _, err := os.Stat(filepath.Join(dir, name)); !os.IsNotExist(err) {
			t.Fatal("successful installer left stale state:", name)
		}
	}
}

func TestWelcomePerBoot(t *testing.T) {
	root := t.TempDir()
	if welcomeState(root, "a") != "off" {
		t.Fatal("must default off")
	}
	if err := updateWelcome(root, "welcome-on", "a"); err != nil {
		t.Fatal(err)
	}
	if welcomeState(root, "a") != "on" || welcomeState(root, "b") != "due" {
		t.Fatal("boot boundary")
	}
	if err := updateWelcome(root, "welcome-seen", "b"); err != nil {
		t.Fatal(err)
	}
	if welcomeState(root, "b") != "on" {
		t.Fatal("repeated prompt")
	}
	if err := updateWelcome(root, "welcome-off", "b"); err != nil {
		t.Fatal(err)
	}
	if err := updateWelcome(root, "welcome-seen", "c"); err == nil {
		t.Fatal("silently reenabled")
	}
	if welcomeState(root, "c") != "off" || welcomeState(root, "") != "unavailable" {
		t.Fatal("revocation")
	}
	path := filepath.Join(root, "foreign")
	if err := os.WriteFile(path, []byte("foreign"), 0600); err != nil {
		t.Fatal(err)
	}
	if startupCompatibility("rockchip,rk3562-orange-v10", "5.10.160", path, path) != "unknown" {
		t.Fatal("unknown firmware")
	}
	if data, _ := os.ReadFile(path); string(data) != "foreign" {
		t.Fatal("changed firmware")
	}
}
