package main

import (
	"archive/zip"
	"bytes"
	"crypto/sha256"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestOfflineProfileSelection(t *testing.T) {
	d := deviceIdentity{"aarch64", "5.10.test", []string{"vendor,alpha", "vendor,soc"}}
	alpha := Release{Profile: "alpha", Arch: d.Arch, Kernel: d.Kernel, Compatible: "vendor,alpha", Protocol: 1}
	beta := alpha
	beta.Profile, beta.Compatible = "beta", "vendor,beta"
	file := filepath.Join(t.TempDir(), "profiles.json")
	check := func(profiles []Release, want string) {
		t.Helper()
		b, err := json.Marshal(profiles)
		if err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(file, b, 0600); err != nil {
			t.Fatal(err)
		}
		r, err := d.bundled(file)
		if r.Profile != want || (err != nil) != (want == "") {
			t.Fatal(r.Profile, err)
		}
	}
	check([]Release{beta, alpha}, "alpha")
	d.Compatible[0] = beta.Compatible
	check([]Release{alpha, beta}, "beta")
	alpha.Compatible = "vendor,soc"
	check([]Release{alpha, beta}, "")
	d.Kernel = "6.1"
	check([]Release{alpha, beta}, "")
	d.Kernel, d.Arch = beta.Kernel, "armv7l"
	check([]Release{beta}, "")
	d.Arch, beta.Protocol = beta.Arch, 2
	check([]Release{beta}, "")
	dir := t.TempDir()
	if state, _ := d.installation(""); state != "missing" {
		t.Fatal(state)
	}
	for _, name := range []string{"run-denial.sh", "display-session"} {
		if err := os.WriteFile(filepath.Join(dir, name), []byte("#!/bin/sh\n"), 0700); err != nil {
			t.Fatal(err)
		}
	}
	if state, _ := d.installation(dir); state != "repair" {
		t.Fatal(state)
	}
	orange := deviceIdentity{"aarch64", "5.10.160", []string{"rockchip,rk3562-orange-v10"}}
	if state, _ := orange.installation(dir); state != "legacy" {
		t.Fatal(state)
	}
	if err := os.WriteFile(filepath.Join(dir, "catalog.json"), []byte("{}"), 0600); err != nil {
		t.Fatal(err)
	}
	if state, _ := orange.installation(dir); state != "repair" {
		t.Fatal(state)
	}
}

func TestSharedAppComponents(t *testing.T) {
	r := Release{Parts: []Part{
		{Name: "shared", Hash: sum(nil), Size: 1},
		{Name: "libs", Component: true, Hash: sum([]byte("libs")), Size: 10},
		{Name: "web", Component: true, Requires: []string{"libs"}, Hash: sum([]byte("web")), Size: 20},
		{Name: "first", Requires: []string{"web"}, Hash: sum([]byte("first")), Size: 30},
		{Name: "second", Requires: []string{"libs", "web"}, Hash: sum([]byte("second")), Size: 40},
		{Name: "program", Hash: sum(nil), Size: 1},
	}, Apps: []App{{"first", "First", "desktop-apps/opt/first/app"}, {"second", "Second", "desktop-apps/opt/second/app"}}}
	current := t.TempDir()
	check := func(selection, names string, secondBytes int64) {
		t.Helper()
		rows, plan, err := appSelection(r, current, selection, false)
		if err != nil {
			t.Fatal(err)
		}
		var got []string
		for _, p := range plan {
			got = append(got, p.Name)
		}
		if strings.Join(got, ",") != names || rows[1]["bytes"] != secondBytes {
			t.Fatalf("selection %q: plan %v, rows %v", selection, got, rows)
		}
	}
	check("", "shared,program", 70)
	check("first,second", "shared,libs,web,first,second,program", 70)
	installed := fmt.Sprintf("first oldhash 30\nlibs %s 10\nweb %s 20\n", r.Parts[1].Hash, r.Parts[2].Hash)
	if err := os.WriteFile(filepath.Join(current, "installed.parts"), []byte(installed), 0600); err != nil {
		t.Fatal(err)
	}
	check("second", "shared,libs,web,first,second,program", 40)
	r.Parts[2].Hash = sum([]byte("web update"))
	check("", "shared,libs,web,first,program", 60)
}

func TestPinnedMirrorResumeAndIntegrity(t *testing.T) {
	data := []byte("0123456789abcdef")
	requests := 0
	server := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		requests++
		if r.Host != "denial-mirror.internal" || r.Header.Get("Range") != "bytes=3-" {
			t.Errorf("unexpected mirror request: %v %v", r.Host, r.Header)
		}
		w.Header().Set("Content-Range", "bytes 3-15/16")
		w.WriteHeader(206)
		w.Write(data[3:])
	}))
	defer server.Close()
	pin := fmt.Sprintf("%x", sha256.Sum256(server.Certificate().Raw))
	m := Mirror{URL: server.URL, Pin: pin}
	p := Part{Name: "runtime", Size: 16, Hash: sum(data)}
	path := filepath.Join(t.TempDir(), "download")
	if err := os.WriteFile(path, data[:3], 0600); err != nil {
		t.Fatal(err)
	}
	if err := attempt(Mirror{URL: server.URL, Pin: sum(nil)}, p, path); err == nil {
		t.Fatal("accepted wrong mirror certificate")
	}
	if err := attempt(m, p, path); err != nil {
		t.Fatal(err)
	}
	if err := attempt(m, p, path); err != nil || requests != 1 {
		t.Fatal("verified part was downloaded again", requests, err)
	}
	if err := os.WriteFile(path, []byte("invalid content!"), 0600); err != nil {
		t.Fatal(err)
	}
	if err := attempt(m, p, path); err == nil {
		t.Fatal("accepted corrupted blob")
	}
	if st, _ := os.Stat(path); st.Size() != 0 {
		t.Fatal("corrupted partial not discarded")
	}
}

func TestLauncherVersionIdentityAndIntegrity(t *testing.T) {
	const appid = "8001779591038452"
	var archive bytes.Buffer
	z := zip.NewWriter(&archive)
	f, err := z.Create("manifest.json")
	if err != nil {
		t.Fatal(err)
	}
	fmt.Fprint(f, `{"appid":"8001779591038452","version":"0.1.23"}`)
	if err := z.Close(); err != nil {
		t.Fatal(err)
	}
	requests := 0
	server := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		requests++
		if r.URL.Path != "/8001779591038452.0_1_23.amr" {
			t.Error(r.URL.Path)
		}
		w.Write(archive.Bytes())
	}))
	defer server.Close()
	e := Reply{Mirrors: []Mirror{{URL: server.URL, Pin: sum(server.Certificate().Raw)}},
		Launcher: Launcher{AppID: appid, Version: "0.1.23", Hash: sum(archive.Bytes()), Size: int64(archive.Len())}}
	dir := t.TempDir()
	for _, v := range []string{"0.1.23", "0.1.24"} {
		if err := launcherUpdate(e, v, dir, "falcon-aarch64-glibc"); err != nil || requests != 0 {
			t.Fatal("unexpected update", err, requests)
		}
	}
	if err := launcherUpdate(e, "0.1.9", dir, "other-family"); err == nil || requests != 0 {
		t.Fatal("accepted a different ABI")
	}
	if err := launcherUpdate(e, "0.1.9", dir, "falcon-aarch64-glibc"); err != nil {
		t.Fatal(err)
	}
	p := filepath.Join(dir, appid+".0_1_23.amr")
	data, err := os.ReadFile(p)
	if err != nil || !bytes.Equal(data, archive.Bytes()) {
		t.Fatal("wrong AMR")
	}
	if err := launcherUpdate(e, "0.1.9", dir, "falcon-aarch64-glibc"); err != nil || requests != 1 {
		t.Fatal("did not reuse verified AMR", err, requests)
	}
	data[0] ^= 1
	if err := os.WriteFile(p, data, 0600); err != nil {
		t.Fatal(err)
	}
	if err := launcherUpdate(e, "0.1.9", dir, "falcon-aarch64-glibc"); err != nil || requests != 2 {
		t.Fatal("did not replace corrupt AMR", err, requests)
	}
	e.Launcher.Hash = sum([]byte("damaged"))
	if err := launcherUpdate(e, "0.1.9", t.TempDir(), "falcon-aarch64-glibc"); err == nil {
		t.Fatal("accepted wrong digest")
	}
	e.Launcher.AppID = "unknown"
	if err := launcherUpdate(e, "0.1.9", t.TempDir(), "falcon-aarch64-glibc"); err == nil {
		t.Fatal("accepted wrong app")
	}
}

func TestOptionalCompressedTransport(t *testing.T) {
	// Transport validation is independent of the decoder, tested by the ARM64 install fixture.
	old := zstdReader
	defer func() { zstdReader = old }()
	zstdReader = func(r io.Reader) io.Reader { return r }
	t.Setenv("DENIAL_ACCEPT_ZSTD", "1")
	plain, short := []byte("canonical archive"), []byte("zstd")
	p := Part{Name: "program", Size: int64(len(plain)), Hash: sum(plain), Zstd: &Alternative{Hash: sum(short), Size: int64(len(short))}}
	shared := Part{Name: "shared", Size: 1, Hash: sum([]byte("x"))}
	block, _ := json.Marshal(Release{Protocol: 1, Sequence: 1, Profile: "test", Previous: strings.Repeat("0", 64), Parts: []Part{shared, p}})
	server := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, req *http.Request) {
		switch req.URL.Path {
		case "/" + p.Zstd.Hash + ".tar.zst":
			w.Write(short)
		case "/" + p.Hash + ".tar.gz":
			w.Write(plain)
		default:
			http.NotFound(w, req)
		}
	}))
	defer server.Close()
	envelope, _ := json.Marshal(Reply{Block: block, Hash: sum(block), Mirrors: []Mirror{{URL: server.URL, Pin: sum(server.Certificate().Raw)}}})
	base := t.TempDir()
	catalog, path := filepath.Join(base, "catalog"), filepath.Join(base, "dl")
	if err := os.WriteFile(catalog, envelope, 0600); err != nil {
		t.Fatal(err)
	}
	args := []string{"helper", "fetch", catalog, "program", path}
	if err := run(args); err != nil {
		t.Fatal(err)
	}
	if b, err := os.ReadFile(path + ".zst"); err != nil || string(b) != "zstd" {
		t.Fatal("missing verified Zstandard download", err)
	}
	if err := os.WriteFile(path+".zst", []byte("oops"), 0600); err != nil {
		t.Fatal(err)
	}
	if run([]string{"helper", "unpack-zstd", catalog, "program", path + ".zst"}) == nil {
		t.Fatal("accepted corrupted alternative")
	}
	if err := run(args); err != nil {
		t.Fatal(err)
	}
	if b, err := os.ReadFile(path); err != nil || !bytes.Equal(b, plain) {
		t.Fatal("gzip fallback failed", err)
	}
	t.Setenv("DENIAL_ACCEPT_ZSTD", "")
	args[4] = path + ".legacy"
	if err := run(args); err != nil {
		t.Fatal(err)
	}
	if b, err := os.ReadFile(args[4]); err != nil || !bytes.Equal(b, plain) {
		t.Fatal("legacy client did not get gzip", err)
	}
}

func TestPinnedKernelBuild(t *testing.T) {
	d := deviceIdentity{"aarch64", "5.10.160", []string{"vendor,board"}}
	r := Release{Protocol: 1, Arch: d.Arch, Kernel: d.Kernel, Compatible: d.Compatible[0], KernelBuild: "invalid-test-build"}
	if d.matches(r) {
		t.Fatal("accepted a different firmware build")
	}
	r.KernelBuild = ""
	if !d.matches(r) {
		t.Fatal("legacy release stopped matching")
	}
}

func TestInstallationLinks(t *testing.T) {
	root := t.TempDir()
	path := filepath.Join(root, "a b")
	if err := os.WriteFile(filepath.Join(root, "installation.links"), []byte("./a b\t../lib\n"), 0600); err != nil {
		t.Fatal(err)
	}
	if installationLinks(root, true) == nil {
		t.Fatal("missing link accepted")
	}
	if err := os.Symlink("../lib", path); err != nil {
		t.Fatal(err)
	}
	if err := installationLinks(root, true); err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink("../extra", filepath.Join(root, "extra")); err != nil {
		t.Fatal(err)
	}
	if installationLinks(root, true) == nil {
		t.Fatal("extra link accepted")
	}
}

func TestStalledBodyKeepsResumeOffset(t *testing.T) {
	server := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Write([]byte("abc"))
		w.(http.Flusher).Flush()
		select {
		case <-r.Context().Done():
		case <-time.After(3 * time.Second):
		}
	}))
	defer server.Close()
	mirror := Mirror{URL: server.URL, Pin: fmt.Sprintf("%x", sha256.Sum256(server.Certificate().Raw))}
	path := filepath.Join(t.TempDir(), "partial")
	err := downloadWithIdleTimeout(mirror, Part{Name: "runtime", Size: 6, Hash: sum([]byte("abcdef"))}, path, "test", 150*time.Millisecond)
	data, _ := os.ReadFile(path)
	if err == nil || !strings.Contains(err.Error(), "无响应") || string(data) != "abc" {
		t.Fatalf("%v: %q", err, data)
	}
}
