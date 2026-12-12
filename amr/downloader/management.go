package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io/fs"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"strings"
	"syscall"
	"time"
)

type Change struct {
	Component string `json:"component"`
	Version   string `json:"version"`
	Title     string `json:"title"`
	Text      string `json:"text"`
}

var regexpLauncher = regexp.MustCompile(`^8001779591038452\.(0|[1-9][0-9]*)_(0|[1-9][0-9]*)_(0|[1-9][0-9]*)\.amr$`)

// These paths contain installed programs, old releases and disposable caches.
// HOME files and configuration stay outside this list.
var removable = map[string]bool{"current": true, "releases": true, "packages": true,
	"shared": true, "downloads": true, "run": true, "cache": true, "services": true,
	"browse-catalog.json": true, "available-apps.json": true, "use-installed-release": true}

func managedRoot(root string) (uint64, error) {
	resolved, err := filepath.EvalSymlinks(root)
	if err != nil || !filepath.IsAbs(root) || filepath.Clean(root) != root || resolved != root || len(root) < 8 {
		return 0, errors.New("安装目录不安全，已停止操作")
	}
	info, err := os.Lstat(root)
	if err != nil {
		return 0, err
	}
	st := info.Sys().(*syscall.Stat_t)
	if !info.IsDir() || st.Uid != uint32(os.Geteuid()) {
		return 0, errors.New("安装目录权限异常")
	}
	mounts, err := os.ReadFile("/proc/self/mountinfo")
	if err != nil {
		return 0, err
	}
	for _, line := range strings.Split(string(mounts), "\n") {
		fields := strings.Fields(line)
		if len(fields) < 5 {
			continue
		}
		path := strings.NewReplacer(`\040`, " ", `\011`, "\t", `\012`, "\n", `\134`, `\`).Replace(fields[4])
		if strings.HasPrefix(path, root+string(filepath.Separator)) {
			return 0, errors.New("安装目录包含挂载点，请退出桌面后重试")
		}
	}
	return uint64(st.Dev), nil
}

type spaceInfo struct {
	Used        int64  `json:"used"`
	Reclaimable int64  `json:"reclaimable"`
	Retained    int64  `json:"retained"`
	Available   uint64 `json:"available"`
}

func storage(root string) (spaceInfo, error) {
	var result spaceInfo
	dev, err := managedRoot(root)
	if err != nil {
		return result, err
	}
	type inode struct {
		bytes          int64
		links, removed uint64
		directory      bool
	}
	seen := map[[2]uint64]*inode{}
	err = filepath.WalkDir(root, func(path string, entry fs.DirEntry, err error) error {
		if err != nil {
			return err
		}
		info, err := entry.Info() // Lstat: never follow symlinks outside this installation.
		if err != nil {
			return err
		}
		st := info.Sys().(*syscall.Stat_t)
		if uint64(st.Dev) != dev {
			return errors.New("安装目录包含挂载点，无法准确统计")
		}
		key := [2]uint64{uint64(st.Dev), uint64(st.Ino)}
		i := seen[key]
		if i == nil {
			i = &inode{bytes: st.Blocks * 512, links: uint64(st.Nlink), directory: info.IsDir()}
			seen[key] = i
			result.Used += i.bytes
		}
		rel, err := filepath.Rel(root, path)
		if err != nil {
			return err
		}
		if removable[strings.Split(rel, string(filepath.Separator))[0]] {
			i.removed++
		}
		return nil
	})
	if err != nil {
		return result, err
	}
	for _, i := range seen {
		if i.removed > 0 && (i.directory || i.removed >= i.links) {
			result.Reclaimable += i.bytes
		}
	}
	result.Retained = result.Used - result.Reclaimable
	var stat syscall.Statfs_t
	if err := syscall.Statfs(root, &stat); err != nil {
		return result, err
	}
	result.Available = stat.Bavail * uint64(stat.Bsize)
	return result, nil
}

func uninstall(root string, purge bool) error {
	dev, err := managedRoot(root)
	if err != nil {
		return err
	}
	if purge {
		config, err := os.ReadFile(filepath.Join(root, "hardware.conf"))
		if err != nil && !os.IsNotExist(err) {
			return err
		}
		for _, line := range strings.Split(string(config), "\n") {
			if strings.HasPrefix(line, "DENIAL_PERSIST_DIR=") && strings.TrimPrefix(line, "DENIAL_PERSIST_DIR=") != root {
				return errors.New("个人数据使用了外部目录，请选择保留数据卸载")
			}
		}
	}
	entries, err := os.ReadDir(root)
	if err != nil {
		return err
	}
	var targets []string
	for _, entry := range entries {
		name := entry.Name()
		keep := name == "install.lock" || name == "launch.lock" || name == ".migration-complete" ||
			name == "manager.log" || name == "manager-status.json" || name == "manager-details.json" ||
			name == "manager-catalog.json" || name == "launcher-updates" || strings.HasPrefix(name, ".fetch-")
		if !removable[name] && (!purge || keep) {
			continue
		}
		path := filepath.Join(root, name)
		// Complete the bounded preflight before deleting anything. Refuse mounted
		// trees and never traverse a symlink to another app or external HOME.
		if err := filepath.WalkDir(path, func(_ string, item fs.DirEntry, err error) error {
			if err != nil {
				return err
			}
			info, err := item.Info()
			if err != nil {
				return err
			}
			if uint64(info.Sys().(*syscall.Stat_t).Dev) != dev {
				return errors.New("目录包含挂载点，已停止卸载")
			}
			return nil
		}); err != nil {
			return err
		}
		targets = append(targets, path)
	}
	// UPower may outlive the desktop. Stop our instance and remove only its
	// own bus-config bind mount before removing its installed executable.
	for _, candidate := range []string{"current/services/upower-service.sh", "services/upower-service.sh"} {
		script, err := filepath.EvalSymlinks(filepath.Join(root, candidate))
		if os.IsNotExist(err) {
			continue
		}
		if err != nil {
			return err
		}
		if !strings.HasPrefix(script, root+"/") {
			return errors.New("电池服务路径异常，已停止卸载")
		}
		state := filepath.Join(root, "services/upower-state")
		if config, err := os.ReadFile(filepath.Join(root, "hardware.conf")); err == nil {
			for _, line := range strings.Split(string(config), "\n") {
				if strings.HasPrefix(line, "DENIAL_PERSIST_DIR=/") {
					state = filepath.Join(strings.TrimPrefix(line, "DENIAL_PERSIST_DIR="), "services/upower-state")
				}
			}
		}
		ctx, cancel := context.WithTimeout(context.Background(), 12*time.Second)
		cmd := exec.CommandContext(ctx, "/bin/sh", script, "disable")
		cmd.Env = append(os.Environ(), "DENIAL_UPOWER_STATE="+state)
		output, err := cmd.CombinedOutput()
		cancel()
		if err != nil {
			return fmt.Errorf("无法停止 Denial 电池服务：%s", strings.TrimSpace(string(output)))
		}
		break
	}
	if err := updateWelcome(root, "welcome-off", ""); err != nil {
		return err
	}
	for _, path := range targets {
		if err := os.RemoveAll(path); err != nil {
			return err
		}
	}
	// Prevent re-importing old private-slot data after a deliberate purge.
	marker, err := os.CreateTemp(root, ".migration-marker-")
	if err != nil {
		return err
	}
	defer os.Remove(marker.Name())
	if err := marker.Close(); err != nil {
		return err
	}
	if err := os.Rename(marker.Name(), filepath.Join(root, ".migration-complete")); err != nil {
		return err
	}
	if purge {
		fmt.Println("Denial 已卸载，本目录个人数据已清除")
	} else {
		fmt.Println("Denial 已卸载，个人数据已保留")
	}
	return nil
}

func history(path string) error {
	e, _, err := readRelease(path)
	items := []Change{}
	if err == nil {
		for _, item := range e.Changelog {
			if len(items) >= 24 {
				break
			}
			if (item.Component != "launcher" && item.Component != "framework") || len(item.Text) > 1200 ||
				len(item.Title) > 120 || item.Text == "" {
				continue
			}
			if _, err := versionParts(item.Version); err != nil {
				continue
			}
			items = append(items, item)
		}
	}
	return json.NewEncoder(os.Stdout).Encode(map[string]interface{}{"changelog": items, "online": false})
}

func applyLauncher(root, script, filename string) error {
	if _, err := managedRoot(root); err != nil {
		return err
	}
	if !regexpLauncher.MatchString(filename) {
		return errors.New("无效的启动器更新文件")
	}
	cli, err := exec.LookPath("miniapp_cli")
	if err != nil {
		return errors.New("固件没有提供启动器安装接口")
	}
	dir := filepath.Join(root, "launcher-updates")
	info, err := os.Lstat(dir)
	if err != nil || !info.IsDir() {
		return errors.New("启动器更新目录异常")
	}
	data, err := os.ReadFile(script)
	if err != nil {
		return err
	}
	copyPath := filepath.Join(dir, "apply.sh")
	copy, err := os.CreateTemp(dir, ".apply-")
	if err != nil {
		return err
	}
	defer os.Remove(copy.Name())
	_, writeErr := copy.Write(data)
	closeErr := copy.Close()
	if writeErr != nil {
		return writeErr
	}
	if closeErr != nil {
		return closeErr
	}
	if err := os.Rename(copy.Name(), copyPath); err != nil {
		return err
	}
	cmd := exec.Command("/bin/sh", copyPath, cli, filepath.Join(dir, filename))
	// The installer must survive Falcon replacing its running slot. os/exec
	// closes inherited lock/DRM/input descriptors; setsid separates cancellation.
	cmd.SysProcAttr = &syscall.SysProcAttr{Setsid: true}
	if err := cmd.Start(); err != nil {
		return err
	}
	if err := cmd.Process.Release(); err != nil {
		return err
	}
	fmt.Println("启动器已校验，正在安装，完成后会重新打开")
	return nil
}

// The shortcut is evaluated only when the owner opens the launcher. No
// firmware files are changed. A boot change invalidates prior approvals.
func startupCompatibility(board, kernel, initPath, slot string) string {
	if board != "rockchip,rk3562-orange-v10" || kernel != "5.10.160" {
		return "unknown"
	}
	info, err := os.Lstat(initPath)
	if err != nil || !info.Mode().IsRegular() || info.Size() > 65536 {
		return "unknown"
	}
	script, err := os.ReadFile(initPath)
	if err != nil || sum(script) != "ff627473ef7bdb2804c896419e3ded6e5d39ec1172ac73c1fdc195f588c38d9f" {
		return "unknown"
	}
	if info, err := os.Lstat(filepath.Dir(slot)); !os.IsNotExist(err) && (err != nil || !info.IsDir()) {
		return "occupied"
	}
	if _, err := os.Lstat(slot); !os.IsNotExist(err) {
		return "occupied"
	}
	return "recognized"
}

func welcomeState(root, boot string) string {
	if boot == "" {
		return "unavailable"
	}
	data, _, err := diagnosticRead(filepath.Join(root, "assist-welcome.json"), 512)
	if os.IsNotExist(err) {
		return "off"
	}
	var previous string
	if err != nil || json.Unmarshal(data, &previous) != nil {
		return "unavailable"
	}
	if previous == sum([]byte(boot)) {
		return "on"
	}
	return "due"
}

func updateWelcome(root, op, boot string) error {
	if _, err := managedRoot(root); err != nil {
		return err
	}
	path := filepath.Join(root, "assist-welcome.json")
	if op == "welcome-off" {
		if err := os.Remove(path); err != nil && !os.IsNotExist(err) {
			return err
		}
		return nil
	}
	state := welcomeState(root, boot)
	if state == "unavailable" || (op == "welcome-seen" && state != "due") {
		return errors.New("无法保存启动偏好")
	}
	return assistWrite(path, sum([]byte(boot)))
}

func manage(a []string) (bool, error) {
	if len(a) == 3 {
		switch a[1] {
		case "welcome-on", "welcome-off", "welcome-seen":
			return true, updateWelcome(a[2], a[1], probeText("/proc/sys/kernel/random/boot_id"))
		case "storage":
			result, err := storage(a[2])
			if err != nil {
				return true, err
			}
			return true, json.NewEncoder(os.Stdout).Encode(result)
		case "uninstall", "purge":
			return true, uninstall(a[2], a[1] == "purge")
		case "history":
			return true, history(a[2])
		}
	}
	if len(a) == 5 && a[1] == "apply-launcher" {
		return true, applyLauncher(a[2], a[3], a[4])
	}
	return false, nil
}
