package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"sort"
	"strings"
	"sync"
	"syscall"
	"time"
	"unicode"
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

// Keep relevant complete error lines, with identifiers and user content removed.
// Unmatched application output and arbitrary neighbouring lines stay on device.
var diagnosticEvent = regexp.MustCompile(`DENIAL_[A-Z_]+|(?i:segmentation fault|permission denied|out of memory|no space left|no such file|cannot open shared|not found|error|failed|failure|fatal|critical|warning|assertion|timed? ?out|refused|unavailable|unsupported|EGL_|GL_RENDERER|GL_VENDOR|GL_VERSION|renderer=|renderer:|A2DP|spa\.bluez|bluez5|wireplumber)|框架修复失败|镜像证书指纹不匹配|发布记录哈希校验失败|无法连接应用目录|此机型暂无适配版本|需要 ARM64|请先完成独立目录安装|未检测到已连接的 DRM|Mali 驱动校验失败|GPU 检查未通过|UPower 电池服务启动失败`)

var diagnosticRedactions = []struct {
	pattern *regexp.Regexp
	value   string
}{
	{regexp.MustCompile(`(?i)\b(?:authorization|bearer|password|passwd|token|cookie|secret|api[_-]?key|resumeToken|auth-cookie)\b["']?\s*[:=]?\s*(?:Bearer\s+|Basic\s+)?(?:"[^"]*"|'[^']*'|[^\s,;]+)`), "credential=<redacted>"},
	{regexp.MustCompile(`(?i)\b(?:https?|wss?|file|ftp|data)://[^\s<>"']+`), "<url>"},
	{regexp.MustCompile(`(?i)\bdata:[^\s<>"']+`), "<url>"},
	{regexp.MustCompile(`(?i)(?:[0-9a-f]{2}[:_-]){5}[0-9a-f]{2}`), "<bt-address>"},
	{regexp.MustCompile(`\b[0-9]{1,3}(?:\.[0-9]{1,3}){3}\b`), "<ip>"},
	{regexp.MustCompile(`(?i)\b[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\b|\b[0-9a-fA-F]{32,}\b`), "<identifier>"},
	{regexp.MustCompile(`[^\s<>"']+@[^\s<>"']+`), "<account>"},
	{regexp.MustCompile(`(?:/userdisk|/home|/root|/mnt|/media|/tmp)/[^\s<>"']*`), "<private-path>"},
	{regexp.MustCompile(`(?i)\b(?:alias|serial|hostname|user(?:name)?|title|device\.description|media\.name|application\.name)["']?\s*[:=]\s*(?:"[^"]*"|'[^']*'|.*)`), "identity=<redacted>"},
}

type diagnosticReport map[string][]string

var diagnosticIPv6 = regexp.MustCompile(`[0-9a-fA-F:]*:[0-9a-fA-F:]+(?:%[a-zA-Z0-9]+)?`)
var diagnosticNumber = regexp.MustCompile(`^[0-9]+$`)
var diagnosticAudioModule = regexp.MustCompile(`module-(?:bluetooth|bluez|alsa-sink|pipe-sink)`)
var diagnosticKernelEvent = regexp.MustCompile(`(?i)(mali|gpu|drm|deniald|epiphany|webkit|bluetooth|bluez|oom-kill|out of memory).*(error|fail|fault|hang|timeout|killed|reset|denied)|oom-kill|out of memory|killed process`)

func diagnosticText(value string) string {
	for _, rule := range diagnosticRedactions {
		value = rule.pattern.ReplaceAllString(value, rule.value)
	}
	value = diagnosticIPv6.ReplaceAllStringFunc(value, func(candidate string) string {
		address := strings.SplitN(candidate, "%", 2)[0]
		if net.ParseIP(address) != nil {
			return "<ip>"
		}
		return candidate
	})
	value = strings.Join(strings.FieldsFunc(value, func(c rune) bool { return !unicode.IsPrint(c) || unicode.IsSpace(c) }), " ")
	chars := []rune(value)
	if len(chars) > 256 {
		value = string(chars[:242]) + " <truncated>"
	}
	return value
}

func (data diagnosticReport) add(field, value string) {
	value = diagnosticText(value)
	if value == "" {
		return
	}
	values := data[field]
	if len(values) == 0 || values[len(values)-1] != value {
		data[field] = append(values, value)
	}
}

func diagnosticError(err error) string {
	if os.IsNotExist(err) {
		return "missing"
	}
	if os.IsPermission(err) {
		return "permission_denied"
	}
	return "read_failed"
}

func diagnosticRead(path string, limit int64) ([]byte, os.FileInfo, error) {
	// Avoid blocking on a FIFO or following a log/snapshot replaced by a link.
	f, err := os.OpenFile(path, os.O_RDONLY|syscall.O_NOFOLLOW|syscall.O_NONBLOCK, 0)
	if err != nil {
		return nil, nil, err
	}
	defer f.Close()
	info, err := f.Stat()
	if err != nil {
		return nil, nil, err
	}
	if !info.Mode().IsRegular() {
		return nil, info, errors.New("not a regular file")
	}
	content, err := io.ReadAll(io.LimitReader(f, limit))
	if err == nil && info.Size() > limit && int64(len(content)) >= limit/8 {
		head := limit / 8
		content = append(content[:head], '\n')
		tail, tailErr := io.ReadAll(io.NewSectionReader(f, info.Size()-(limit-head), limit-head))
		content = append(content, tail...)
		if tailErr != nil {
			err = tailErr
		}
	}
	return content, info, err
}

func collectDiagnosticLog(data diagnosticReport, field, label, path string) {
	content, info, err := diagnosticRead(path, 131072)
	if err != nil {
		data.add("collection", label+" status="+diagnosticError(err))
		return
	}
	var lines []string
	for _, line := range strings.Split(string(content), "\n") {
		if diagnosticEvent.MatchString(line) {
			line = diagnosticText(line)
			if len(lines) == 0 || lines[len(lines)-1] != line {
				lines = append(lines, line)
			}
		}
	}
	matches := len(lines)
	if len(lines) > 20 {
		lines = append(lines[:4], lines[len(lines)-16:]...)
	}
	for _, line := range lines {
		data.add(field, label+" "+line)
	}
	data.add("collection", fmt.Sprintf("%s status=ok bytes=%d mtime=%s matches=%d omitted=%d sampled=%t", label,
		info.Size(), info.ModTime().UTC().Format(time.RFC3339), matches, matches-len(lines), info.Size() > 131072))
}

func collectDiagnosticLogs(data diagnosticReport, root string) {
	for _, source := range []struct{ field, path string }{
		{"session", "latest.log"}, {"session", "previous-session.log"},
		{"installer", "installer-task.log"}, {"installer", "manager.log"},
		{"browser", "run/denial-app-epiphany.log"}, {"browser", "run/epiphany-egl.log"},
		{"gpu", "run/settings-egl-check.log"}, {"gpu", "run/settings-app-gpu.log"},
		{"gpu", "run/settings-wgpu.log"}, {"gpu", "run/localsend_app-egl.log"},
		{"gpu", "run/piliplus-egl.log"}, {"gpu", "run/denial-app-fluffychat-egl.log"},
		{"session", "run/localsend_app.log"}, {"session", "run/piliplus.log"},
		{"session", "run/yetease-music.log"}, {"session", "run/denial-app-fluffychat.log"},
	} {
		collectDiagnosticLog(data, source.field, source.path, filepath.Join(root, source.path))
	}
	// Keep the most recent private audio runtime when an older desktop left logs.
	dirs, _ := filepath.Glob(filepath.Join(root, "run/pipewire.*"))
	sort.Slice(dirs, func(i, j int) bool {
		a, errA := os.Stat(dirs[i])
		b, errB := os.Stat(dirs[j])
		return errA == nil && (errB != nil || a.ModTime().After(b.ModTime()))
	})
	if len(dirs) == 0 {
		data.add("collection", "pipewire_logs status=missing")
	}
	if len(dirs) > 1 {
		dirs = dirs[:1]
	}
	for _, dir := range dirs {
		for _, name := range []string{"core.log", "pulse.log", "wireplumber.log"} {
			collectDiagnosticLog(data, "audio", "pipewire/"+name, filepath.Join(dir, name))
		}
	}
}

func collectDiagnostics(root, version, phase string) diagnosticReport {
	d, _ := readDevice() // Unknown device trees can still report the other probes.
	data := diagnosticReport{"launcher": {version}, "arch": {d.Arch}, "kernel": {d.Kernel}}
	data.add("collector", "schema=2 phase="+phase+" collected_at="+time.Now().UTC().Format(time.RFC3339))
	data.add("collector", "session="+os.Getenv("DENIAL_DIAGNOSTIC_SESSION"))
	data.add("collector", "stage="+os.Getenv("DENIAL_DIAGNOSTIC_STAGE")+" exit="+os.Getenv("DENIAL_DIAGNOSTIC_EXIT"))
	for _, value := range d.Compatible {
		data.add("compatible", value)
	}
	data.add("model", probeText("/proc/device-tree/model"))
	if phase != "hardware" {
		collectDiagnosticLogs(data, root)
	}
	if _, r, err := readRelease(filepath.Join(root, "current/catalog.json")); err == nil {
		data["framework"] = []string{r.Version}
	}
	for _, path := range []string{"/dev/dri/card0", "/dev/dri/renderD128", "/dev/mali0", "/dev/fb0", "/dev/video0", "/dev/snd/controlC0"} {
		if _, err := os.Stat(path); err == nil {
			data.add("devices", path+" present")
		} else {
			data.add("devices", path+" status="+diagnosticError(err))
		}
	}
	drivers, _ := filepath.Glob("/sys/class/drm/card*/device/driver")
	for _, path := range drivers {
		if target, err := os.Readlink(path); err == nil {
			data.add("drivers", filepath.Base(target))
		}
	}
	if osRelease, err := os.ReadFile("/etc/os-release"); err == nil {
		for _, line := range strings.Split(string(osRelease), "\n") {
			if strings.HasPrefix(line, "VERSION_ID=") || strings.HasPrefix(line, "ID=") {
				data.add("firmware", strings.TrimSpace(line))
			}
		}
	}
	for field, pattern := range map[string]string{"display": "/sys/class/drm/card*-*/modes", "input": "/sys/class/input/input*/name"} {
		paths, _ := filepath.Glob(pattern)
		for _, path := range paths {
			if value := probeText(path); value != "" && len(data[field]) < 24 {
				data.add(field, value)
			}
		}
	}
	for _, path := range []string{"/proc/asound/cards", "/proc/asound/pcm"} {
		data.add("audio", filepath.Base(path)+" "+probeText(path))
	}
	modules, _, err := diagnosticRead("/proc/modules", 32768)
	if err == nil {
		for _, line := range strings.Split(string(modules), "\n") {
			if strings.Contains(strings.ToLower(line), "mali") || strings.Contains(line, "bifrost") {
				data.add("gpu", "module "+line)
			}
		}
	}
	return data
}

// Child processes can leave stdout open. Bound both their lifetime and output.
type diagnosticOutput struct {
	content []byte
	total   int
}

func (out *diagnosticOutput) Write(b []byte) (int, error) {
	n := len(b)
	out.total += n
	out.content = append(out.content, b...)
	if len(out.content) > 32768 {
		out.content = append([]byte(nil), out.content[len(out.content)-32768:]...)
	}
	return n, nil
}

type diagnosticProbe struct {
	name string
	args []string
}

func runDiagnosticProbe(ctx context.Context, probe diagnosticProbe) diagnosticReport {
	data := diagnosticReport{}
	path, err := exec.LookPath(probe.args[0])
	if err != nil {
		data.add("collection", probe.name+" status=missing_command")
		return data
	}
	cmd := exec.CommandContext(ctx, path, probe.args[1:]...)
	cmd.Env = append(os.Environ(), "LC_ALL=C")
	cmd.SysProcAttr = &syscall.SysProcAttr{Setpgid: true}
	cmd.Cancel = func() error { return syscall.Kill(-cmd.Process.Pid, syscall.SIGKILL) }
	cmd.WaitDelay = 200 * time.Millisecond
	var output diagnosticOutput
	cmd.Stdout, cmd.Stderr = &output, &output
	err = cmd.Run()
	status := "ok"
	if ctx.Err() != nil {
		status = "timeout"
	} else if err != nil {
		status = "failed"
	} else if output.total == 0 {
		status = "empty"
	}
	exitCode := -1
	if cmd.ProcessState != nil {
		exitCode = cmd.ProcessState.ExitCode()
	}
	data.add("collection", fmt.Sprintf("%s status=%s exit=%d bytes=%d truncated=%t", probe.name, status,
		exitCode, output.total, output.total > len(output.content)))
	collectProbeOutput(data, probe.name, string(output.content))
	return data
}

func collectProbeOutput(data diagnosticReport, name, output string) {
	property := ""
	for _, line := range strings.Split(output, "\n") {
		line = strings.TrimSpace(line)
		keep := false
		switch name {
		case "pulse_info":
			keep = strings.HasPrefix(line, "Server Name:") || strings.HasPrefix(line, "Server Version:") || strings.HasPrefix(line, "Default Sink:")
		case "pulse_sinks":
			fields := strings.Fields(line)
			keep = len(fields) >= 4 && diagnosticNumber.MatchString(fields[0])
		case "pulse_cards":
			keep = strings.HasPrefix(line, "Card #") || strings.HasPrefix(line, "Name:") || strings.HasPrefix(line, "Active Profile:") || strings.HasPrefix(line, "a2dp") || strings.HasPrefix(line, "headset")
		case "pulse_modules":
			keep = diagnosticAudioModule.MatchString(line)
		case "bluealsa":
			keep = strings.HasPrefix(line, "hci") || strings.HasPrefix(line, "A2DP") || strings.HasPrefix(line, "SCO")
			if i := strings.Index(line, "["); i >= 0 {
				line = line[:i] + "[headset]"
			}
		case "bluez":
			if strings.HasPrefix(line, "object path \"/org/bluez/") || line == `string "org.bluez.MediaEndpoint1"` || line == `string "org.bluez.MediaTransport1"` {
				keep = true
			}
			if strings.HasPrefix(line, "string ") {
				property = ""
				for _, key := range []string{"Connected", "Paired", "ServicesResolved", "Powered", "State", "Codec"} {
					if line == `string "`+key+`"` {
						property = key
					}
				}
			} else if property != "" && (strings.HasPrefix(line, "variant ") || strings.HasPrefix(line, "boolean ") || strings.HasPrefix(line, "byte ")) {
				line = property + " " + strings.TrimSpace(strings.TrimPrefix(line, "variant"))
				keep = true
				property = ""
			}
		case "kernel_events":
			keep = diagnosticKernelEvent.MatchString(line)
		}
		if keep || name != "bluez" && name != "kernel_events" && diagnosticEvent.MatchString(line) {
			field := "audio"
			if name == "kernel_events" {
				field = "session"
			}
			data.add(field, name+" "+line)
		}
	}
}

func diagnosticProcessName(comm string, cmdline []byte) string {
	// Explicit dynamic-loader launches retain the loader's comm/exe name.
	for _, candidate := range append([]string{comm}, strings.Split(string(cmdline), "\x00")...) {
		name := filepath.Base(candidate)
		if name == "deniald" || name == "epiphany" || strings.HasPrefix(name, "WebKit") {
			return name
		}
	}
	return ""
}

func collectSessionProbes(data diagnosticReport) {
	ctx, cancel := context.WithTimeout(context.Background(), 1500*time.Millisecond)
	defer cancel()
	probes := []diagnosticProbe{
		{"pulse_info", []string{"pactl", "info"}}, {"pulse_sinks", []string{"pactl", "list", "short", "sinks"}},
		{"pulse_cards", []string{"pactl", "list", "cards"}}, {"pulse_modules", []string{"pactl", "list", "short", "modules"}},
		{"bluealsa", []string{"bluealsa-aplay", "-l"}},
		{"bluez", []string{"dbus-send", "--system", "--reply-timeout=1000", "--print-reply", "--dest=org.bluez", "/", "org.freedesktop.DBus.ObjectManager.GetManagedObjects"}},
		{"kernel_events", []string{"dmesg"}},
	}
	results := make([]diagnosticReport, len(probes))
	var workers sync.WaitGroup
	for i, probe := range probes {
		workers.Add(1)
		go func(i int, probe diagnosticProbe) {
			defer workers.Done()
			results[i] = runDiagnosticProbe(ctx, probe)
		}(i, probe)
	}
	workers.Wait()
	for _, result := range results {
		for field, lines := range result {
			for _, line := range lines {
				data.add(field, line)
			}
		}
	}
	processes, _ := filepath.Glob("/proc/[0-9]*/comm")
	matched := 0
	for _, path := range processes {
		dir := filepath.Dir(path)
		cmdline, _, _ := diagnosticRead(filepath.Join(dir, "cmdline"), 4096)
		name := diagnosticProcessName(probeText(path), cmdline)
		if name == "" {
			continue
		}
		matched++
		if matched > 24 {
			data.add("collection", "session_processes truncated=true")
			break
		}
		data.add("gpu", "process="+name+" pid="+filepath.Base(dir))
		fds, fdErr := os.ReadDir(filepath.Join(dir, "fd"))
		if fdErr != nil {
			data.add("collection", "process="+name+" gpu_fds status="+diagnosticError(fdErr))
		}
		gpuFDs := 0
		for _, fd := range fds {
			target, _ := os.Readlink(filepath.Join(dir, "fd", fd.Name()))
			if target == "/dev/mali0" || strings.HasPrefix(target, "/dev/dri/") {
				data.add("gpu", "process="+name+" pid="+filepath.Base(dir)+" gpu_fd="+target)
				gpuFDs++
			}
		}
		if fdErr == nil {
			data.add("collection", fmt.Sprintf("process=%s gpu_fds status=ok examined=%d matched=%d", name, len(fds), gpuFDs))
		}
		maps, _, mapErr := diagnosticRead(filepath.Join(dir, "maps"), 131072)
		if mapErr != nil {
			data.add("collection", "process="+name+" gpu_maps status="+diagnosticError(mapErr))
		} else {
			data.add("collection", fmt.Sprintf("process=%s gpu_maps status=ok bytes=%d sampled=%t", name, len(maps), len(maps) >= 131072))
		}
		libraries := map[string]bool{}
		for _, line := range strings.Split(string(maps), "\n") {
			for _, library := range []string{"libmali.so", "libmali_hook.so", "swrast_dri.so", "libvulkan_lvp.so", "libEGL.so"} {
				if strings.Contains(line, library) && !libraries[library] {
					data.add("gpu", "process="+name+" mapped="+library)
					libraries[library] = true
				}
			}
		}
	}
	data.add("collection", fmt.Sprintf("session_processes status=ok matched=%d", matched))
}

func diagnosticPayload(data diagnosticReport) ([]byte, error) {
	// Stay within the deployed 32 KiB endpoint and 48 x 256 character fields.
	for field, values := range data {
		if len(values) > 48 {
			data[field] = append(append([]string{}, values[:8]...), values[len(values)-39:]...)
			data[field] = append(data[field], fmt.Sprintf("omitted_lines=%d", len(values)-47))
		}
	}
	for {
		payload, err := json.Marshal(data)
		if err != nil || len(payload) <= 32000 {
			return payload, err
		}
		field, largest := "", 0
		for key, lines := range data {
			if len(lines) < 3 || key == "collector" || key == "snapshot" {
				continue
			}
			encoded, _ := json.Marshal(lines)
			if len(encoded) > largest || len(encoded) == largest && key < field {
				field, largest = key, len(encoded)
			}
		}
		if field == "" {
			return nil, errors.New("诊断报告超过大小限制")
		}
		data[field] = append(data[field][:1], data[field][2:]...)
		if !strings.Contains(strings.Join(data["collector"], " "), "report_truncated=true") {
			data.add("collector", "report_truncated=true")
		}
	}
}

func saveDiagnosticSnapshot(root, phase string) error {
	if phase != "startup" && phase != "running" && phase != "exit" {
		return errors.New("无效诊断阶段")
	}
	dir := filepath.Join(root, "diagnostics")
	if err := os.MkdirAll(dir, 0700); err != nil {
		return err
	}
	if info, err := os.Lstat(dir); err != nil || !info.IsDir() {
		return errors.New("无效诊断目录")
	}
	lock, err := os.OpenFile(filepath.Join(dir, "capture.lock"), os.O_CREATE|os.O_WRONLY|syscall.O_NOFOLLOW, 0600)
	if err != nil {
		return err
	}
	defer lock.Close()
	if err := syscall.Flock(int(lock.Fd()), syscall.LOCK_EX); err != nil {
		return err
	}
	current := filepath.Join(dir, "current.json")
	var previous diagnosticReport
	if content, _, err := diagnosticRead(current, 32768); err == nil {
		_ = json.Unmarshal(content, &previous)
	}
	session := "session=" + os.Getenv("DENIAL_DIAGNOSTIC_SESSION")
	sameSession := false
	for _, line := range previous["collector"] {
		sameSession = sameSession || line == session
	}
	if phase != "startup" && (!sameSession || strings.Contains(strings.Join(previous["collector"], " "), "phase=exit")) {
		return nil
	}
	data := collectDiagnostics(root, os.Getenv("DENIAL_LAUNCHER_VERSION"), phase)
	collectSessionProbes(data)
	if phase == "exit" && sameSession {
		// Retain renderer/route evidence from before the desktop process died.
		for _, field := range []string{"gpu", "audio", "collector"} {
			lines := previous[field]
			if len(lines) > 20 {
				lines = lines[len(lines)-20:]
			}
			for _, line := range lines {
				data.add(field, "last_running "+line)
			}
		}
	}
	payload, err := diagnosticPayload(data)
	if err != nil {
		return err
	}
	file, err := os.CreateTemp(dir, ".snapshot-")
	if err != nil {
		return err
	}
	defer os.Remove(file.Name())
	if _, err = file.Write(payload); err == nil {
		err = file.Sync()
	}
	closeErr := file.Close()
	if err != nil {
		return err
	}
	if closeErr != nil {
		return closeErr
	}
	if phase == "startup" {
		if err := os.Rename(current, filepath.Join(dir, "previous.json")); err != nil && !os.IsNotExist(err) {
			return err
		}
	}
	return os.Rename(file.Name(), current)
}

func restoreDiagnosticSnapshots(data diagnosticReport, root string) {
	for _, name := range []string{"previous", "current"} {
		content, _, err := diagnosticRead(filepath.Join(root, "diagnostics", name+".json"), 32768)
		if err != nil {
			data.add("collection", "snapshot_"+name+" status="+diagnosticError(err))
			continue
		}
		var saved diagnosticReport
		if json.Unmarshal(content, &saved) != nil {
			data.add("collection", "snapshot_"+name+" status=invalid_json")
			continue
		}
		for _, field := range []string{"collector", "framework", "devices", "drivers", "session", "browser", "audio", "gpu", "collection"} {
			for _, line := range saved[field] {
				target := name + "_" + field
				if field == "collector" || field == "framework" || field == "devices" || field == "drivers" {
					target = "snapshot"
					line = name + " " + field + " " + line
				}
				data.add(target, line)
			}
		}
		data.add("collection", "snapshot_"+name+" status=ok")
	}
}

func sendDiagnostics(root, version string) error {
	data := collectDiagnostics(root, version, "report")
	restoreDiagnosticSnapshots(data, root)
	payload, err := diagnosticPayload(data)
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
