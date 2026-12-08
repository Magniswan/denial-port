package main

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"time"
)

func newerVersion(target, current string) bool {
	a, errA := versionParts(target)
	b, errB := versionParts(current)
	if errA != nil || errB != nil {
		return false
	}
	for i := range a {
		if a[i] != b[i] {
			return a[i] > b[i]
		}
	}
	return false
}

func describeUpdates(reply Reply, release Release, current, launcher, family string) error {
	var notices []string
	target := reply.Launcher
	if target.ABI == "" {
		target.ABI = "falcon-aarch64-glibc"
	}
	if target.ABI == family && target.AppID == "8001779591038452" && digest.MatchString(target.Hash) &&
		target.Size > 0 && newerVersion(target.Version, launcher) {
		notices = append(notices, "安装器可更新至 "+target.Version)
	}
	if current != "" {
		_, installed, err := readRelease(filepath.Join(current, "catalog.json"))
		if err != nil || installed.Profile != release.Profile {
			notices = append(notices, "可用框架 "+release.Version)
		} else if newerVersion(release.Version, installed.Version) {
			notices = append(notices, "框架可更新至 "+release.Version)
		}
	} else {
		notices = append(notices, "可安装框架 "+release.Version)
	}
	if len(notices) == 0 {
		notices = append(notices, "已是最新版本")
	}
	fmt.Println(strings.Join(notices, " · "))
	return nil
}

func probeText(path string) string {
	f, err := os.Open(path)
	if err != nil {
		return ""
	}
	defer f.Close()
	b, _ := io.ReadAll(io.LimitReader(f, 192))
	return strings.Join(strings.Fields(strings.Trim(string(b), "\x00\r\n ")), " ")
}

// Send matched diagnostic fragments only. Other log content can contain
// documents, URLs, environment variables and account information.
var diagnosticEvent = regexp.MustCompile(`DENIAL_SESSION_(?:FATAL (?:unsupported device|unrecognized miniapp guardian chain|key/backlight profile unavailable)|[A-Z_]+)(?: (?:guardian|runner|miniapp|pid)=[0-9]+)*|DENIAL_TASK [a-z]+ [a-z0-9.-]+|(?i:segmentation fault|permission denied|out of memory|no space left on device|no such file or directory|error while loading shared libraries|failed to initialize (?:egl|drm|gbm|vulkan)|unsupported device|connection refused|connection timed out|certificate has expired)|[A-Za-z0-9_+.-]+\.so(?:\.[0-9]+)*: cannot open shared object file|框架修复失败|镜像证书指纹不匹配|发布记录哈希校验失败|无法连接应用目录|此机型暂无适配版本`)

func logEvents(path string) []string {
	f, err := os.Open(path)
	if err != nil {
		return nil
	}
	defer f.Close()
	info, err := f.Stat()
	if err != nil || !info.Mode().IsRegular() {
		return nil
	}
	head, _ := io.ReadAll(io.LimitReader(f, 16384))
	if info.Size() > int64(len(head)) {
		offset := info.Size() - 131072
		if offset < int64(len(head)) {
			offset = int64(len(head))
		}
		tail, _ := io.ReadAll(io.NewSectionReader(f, offset, 131072))
		head = append(append(head, '\n'), tail...)
	}
	var events []string
	for _, event := range diagnosticEvent.FindAllString(string(head), -1) {
		if len(events) == 0 || events[len(events)-1] != event {
			events = append(events, event)
		}
	}
	if len(events) > 48 {
		events = append(events[:12], events[len(events)-36:]...)
	}
	return events
}

func sendDiagnostics(root, version string) error {
	d, _ := readDevice() // Unknown device trees can still report the other probes.
	data := map[string][]string{"launcher": {version}, "arch": {d.Arch}, "kernel": {d.Kernel},
		"compatible": d.Compatible, "model": {probeText("/proc/device-tree/model")},
		"session": logEvents(filepath.Join(root, "latest.log")), "installer": logEvents(filepath.Join(root, "installer-task.log"))}
	if _, r, err := readRelease(filepath.Join(root, "current/catalog.json")); err == nil {
		data["framework"] = []string{r.Version}
	}
	for _, path := range []string{"/dev/dri/card0", "/dev/dri/renderD128", "/dev/mali0", "/dev/fb0", "/dev/video0", "/dev/snd/controlC0"} {
		if _, err := os.Stat(path); err == nil {
			data["devices"] = append(data["devices"], path)
		}
	}
	drivers, _ := filepath.Glob("/sys/class/drm/card*/device/driver")
	for _, path := range drivers {
		if target, err := os.Readlink(path); err == nil {
			data["drivers"] = append(data["drivers"], filepath.Base(target))
		}
	}
	if osRelease, err := os.ReadFile("/etc/os-release"); err == nil {
		for _, line := range strings.Split(string(osRelease), "\n") {
			if strings.HasPrefix(line, "VERSION_ID=") || strings.HasPrefix(line, "ID=") {
				data["firmware"] = append(data["firmware"], strings.TrimSpace(line))
			}
		}
	}
	for field, pattern := range map[string]string{"display": "/sys/class/drm/card*-*/modes", "input": "/sys/class/input/input*/name"} {
		paths, _ := filepath.Glob(pattern)
		for _, path := range paths {
			if value := probeText(path); value != "" && len(data[field]) < 24 {
				data[field] = append(data[field], value)
			}
		}
	}
	for key, values := range data {
		if len(values) == 0 {
			delete(data, key)
		}
	}
	payload, err := json.Marshal(data)
	if err != nil {
		return err
	}
	c := client("")
	c.Timeout = 12 * time.Second
	resp, err := c.Post(origin+"/denial/v1/reports", "application/json", bytes.NewReader(payload))
	if err != nil {
		return errors.New("诊断上报失败，请检查网络后重试")
	}
	defer resp.Body.Close()
	var receipt struct{ ID string }
	if resp.StatusCode != 201 || json.NewDecoder(io.LimitReader(resp.Body, 512)).Decode(&receipt) != nil ||
		!regexp.MustCompile("^[a-f0-9]{16}$").MatchString(receipt.ID) {
		return fmt.Errorf("诊断上报失败（HTTP %d）", resp.StatusCode)
	}
	fmt.Println("诊断编号 " + receipt.ID)
	return nil
}
