package main

import (
	"bytes"
	"context"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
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
	"unicode/utf8"
)

// Shell jobs require the explicit session-wide remote-control consent.
// origin 可被 -ldflags -X 覆盖，因此这里用变量而不是常量。
var assistURL = origin + "/denial/assist/v1"

type assistView struct {
	ID      string `json:"id"`
	Code    string `json:"code,omitempty"`
	State   string `json:"state"`
	Task    string `json:"task,omitempty"`
	Job     string `json:"job,omitempty"`
	TTL     int    `json:"ttl"`
	Command string `json:"command,omitempty"`
	Shell   bool   `json:"shell,omitempty"`
}
type assistSession struct {
	assistView
	Key, Boot string
	Duration  int
	Until     int64
}

var jobPattern = regexp.MustCompile("^[0-9a-f]{16}$")
var codePattern = regexp.MustCompile("^[0-9]{4}$")
var offline = errors.New("协助服务未连接，请检查网络后重试")
var invalidSession = errors.New("协助状态异常，请结束后重新配对")

func (s assistSession) call(ctx context.Context, op string, result json.RawMessage) (assistView, error) {
	var v assistView
	bodyMap := map[string]any{"duration": s.Duration, "op": op, "key": s.Key, "task": s.Task, "job": s.Job, "command": s.Command, "result": result}
	if s.Shell {
		bodyMap["capabilities"] = []string{"shell-v1"}
	}
	body, err := json.Marshal(bodyMap)
	if err != nil {
		return v, err
	}
	req, err := http.NewRequestWithContext(ctx, "POST", assistURL, bytes.NewReader(body))
	if err != nil {
		return v, err
	}
	req.Header.Set("Content-Type", "application/json")
	c := client("")
	c.Timeout = 6 * time.Second
	defer c.CloseIdleConnections()
	resp, err := c.Do(req)
	if err != nil {
		return v, offline
	}
	defer resp.Body.Close()
	if resp.StatusCode != 200 {
		return v, offline
	}
	if json.NewDecoder(io.LimitReader(resp.Body, 8192)).Decode(&v) != nil {
		return v, invalidSession
	}
	if v.State == "closed" {
		return assistView{State: "closed"}, nil
	}
	maxTTL := 1800
	if s.Duration > 0 {
		maxTTL = s.Duration
	}
	if !jobPattern.MatchString(v.ID) || (s.ID != "" && s.ID != v.ID) || v.TTL < 1 || v.TTL > maxTTL {
		return v, invalidSession
	}
	switch v.State {
	case "waiting":
		if !codePattern.MatchString(v.Code) || v.Task != "" || v.Job != "" || (s.Duration == 0 && v.TTL > 300) {
			return v, invalidSession
		}
	case "pending", "running", "ready", "paused":
		if (s.Duration == 0 && v.Code != "") || (s.Duration != 0 && (!codePattern.MatchString(v.Code) || v.Code != s.Code)) || !jobPattern.MatchString(v.Job) || (v.Task != "hardware" && v.Task != "logs" && v.Task != "report" && v.Task != "shell") {
			return v, invalidSession
		}
		if v.Task == "shell" && (!s.Shell || !v.Shell || !validShellCommand(v.Command)) {
			return v, invalidSession
		}
	default:
		return v, invalidSession
	}
	return v, nil
}

func assistWrite(path string, data any) error {
	f, err := os.CreateTemp(filepath.Dir(path), ".new-")
	if err != nil {
		return err
	}
	defer os.Remove(f.Name())
	err = json.NewEncoder(f).Encode(data)
	if closeErr := f.Close(); err == nil {
		err = closeErr
	}
	if err != nil {
		return err
	}
	return os.Rename(f.Name(), path)
}

func assistRead(path, boot string) (assistSession, bool) {
	s, ok := assistStored(path)
	return s, ok && boot != "" && s.Boot == boot
}

// An old boot's ticket is valid only to revoke a previously shared report.
func assistStored(path string) (assistSession, bool) {
	var s assistSession
	data, _, err := diagnosticRead(path, 8192)
	ok := err == nil && json.Unmarshal(data, &s) == nil && digest.MatchString(s.Key) &&
		s.Boot != "" && s.Until > time.Now().Unix()
	return s, ok
}

func assistPrune(dir string) {
	locks, _ := filepath.Glob(filepath.Join(dir, "worker-*.lock"))
	for _, p := range locks {
		if fi, err := os.Lstat(p); err == nil && fi.Mode().IsRegular() && time.Since(fi.ModTime()) > 7*24*time.Hour {
			os.Remove(p)
		}
	}
	files, _ := filepath.Glob(filepath.Join(dir, "audit-*.json"))
	sort.Sort(sort.Reverse(sort.StringSlice(files)))
	var size int64
	for _, p := range files {
		fi, err := os.Lstat(p)
		if err != nil || !fi.Mode().IsRegular() {
			continue
		}
		size += fi.Size()
		if size > 10<<20 || time.Since(fi.ModTime()) > 7*24*time.Hour {
			os.Remove(p)
		}
	}
}

func assistCollect(root, version, task string) (json.RawMessage, error) {
	var data diagnosticReport
	switch task {
	case "hardware", "report":
		data = collectDiagnostics(root, version, task)
		for _, p := range []string{"/lib/ld-linux-aarch64.so.1", "/lib64/ld-linux-aarch64.so.1", "/usr/lib/libEGL.so", "/usr/lib/libGLESv2.so", "/dev/input", "/sys/class/bluetooth", "/sys/module/bluetooth"} {
			if _, err := os.Stat(p); err == nil {
				data.add("runtime", p+" present")
			} else {
				data.add("runtime", p+" "+diagnosticError(err))
			}
		}
		if task == "report" {
			restoreDiagnosticSnapshots(data, root)
		}
	case "logs":
		data = diagnosticReport{}
		collectDiagnosticLogs(data, root)
	default:
		return nil, invalidSession
	}
	return diagnosticPayload(data)
}

// The user approves one specific report before requesting a code. The
// operator receives immutable data and cannot select the initial task.
func shareReport(root, version, dir string, s assistSession) (assistView, error) {
	start := time.Now()
	output, err := assistCollect(root, version, "report")
	if err != nil {
		return assistView{}, err
	}
	result, err := json.Marshal(map[string]any{"exit": 0, "ms": time.Since(start).Milliseconds(), "output": output})
	if err != nil {
		return assistView{}, err
	}
	audit := filepath.Join(dir, fmt.Sprintf("audit-%019d-share.json", start.UnixNano()))
	entry := map[string]any{"duration": s.Duration, "task": "report", "actor": "device", "approvedAt": start.UTC(), "status": "local", "result": json.RawMessage(result)}
	if err := assistWrite(audit, entry); err != nil {
		return assistView{}, err
	}
	assistPrune(dir)
	v, err := s.call(context.Background(), "timed-share", result)
	if err != nil {
		return assistView{}, err
	}
	if v.State != "waiting" {
		return assistView{}, invalidSession
	}
	entry["session"] = v.ID
	entry["job"] = v.ID
	entry["status"] = "shared"
	if err := assistWrite(audit, entry); err != nil {
		_, _ = s.call(context.Background(), "close", nil)
		return assistView{}, err
	}
	return v, nil
}

// A single local, approved job can finish after the page closes. Never poll
// here for another task. Revocation removes the ticket and cancels the upload.
func assistOnce(root, version, job string) error {
	dir := filepath.Join(root, "assist")
	path := filepath.Join(dir, "ticket")
	boot := probeText("/proc/sys/kernel/random/boot_id")
	s, ok := assistRead(path, boot)
	if !ok || s.State != "pending" || !jobPattern.MatchString(job) || s.Job != job {
		return invalidSession
	}
	return assistExecute(root, version, s)
}

func assistExecute(root, version string, s assistSession) error {
	dir := filepath.Join(root, "assist")
	path := filepath.Join(dir, "ticket")
	boot, job := s.Boot, s.Job
	authorized := func() bool { current, valid := assistRead(path, boot); return valid && current.Key == s.Key }
	if !authorized() {
		return invalidSession
	}
	ctx, cancel := context.WithTimeout(context.Background(), 65*time.Second)
	defer cancel()
	if s.Shell {
		go func() {
			ticker := time.NewTicker(time.Second)
			defer ticker.Stop()
			for {
				select {
				case <-ctx.Done():
					return
				case <-ticker.C:
					v, e := s.call(ctx, "poll", nil)
					if e != nil || v.State == "closed" || v.State == "paused" || v.Job != s.Job {
						cancel()
						return
					}
				}
			}
		}()
	}
	go func() {
		t := time.NewTicker(200 * time.Millisecond)
		defer t.Stop()
		for {
			select {
			case <-ctx.Done():
				return
			case <-t.C:
				curr, valid := assistRead(path, boot)
				if !valid || curr.Key != s.Key {
					cancel()
					return
				}
			}
		}
	}()
	start := time.Now()
	audit := filepath.Join(dir, fmt.Sprintf("audit-%019d-%s.json", start.UnixNano(), job))
	entry := map[string]any{"session": s.ID, "job": job, "task": s.Task, "actor": "owner", "approvedAt": start.UTC(), "status": "approved"}
	if s.Task == "shell" {
		entry["command"] = s.Command
		entry["authorization"] = "session"
	}
	if err := assistWrite(audit, entry); err != nil {
		return err
	}
	assistPrune(dir)
	v, err := s.call(ctx, "approve", nil)
	if err != nil || v.State != "running" || v.Job != job || v.Task != s.Task || v.Command != s.Command {
		return invalidSession
	}
	if ctx.Err() != nil || !authorized() {
		return invalidSession
	}
	var output json.RawMessage
	exit := 0
	if s.Task == "shell" {
		output, exit = assistShell(ctx, root, s.Command)
	} else {
		output, err = assistCollect(root, version, s.Task)
	}
	if err != nil {
		exit = 1
		output = json.RawMessage(`{"collection":["failed"]}`)
	}
	result, err := json.Marshal(map[string]any{"exit": exit, "ms": time.Since(start).Milliseconds(), "output": output})
	if err != nil {
		return err
	}
	entry["result"] = json.RawMessage(result)
	entry["status"] = "local"
	if err := assistWrite(audit, entry); err != nil {
		return err
	}
	assistPrune(dir)
	for i := 0; i < 6; i++ {
		curr, valid := assistRead(path, boot)
		if !valid || curr.Key != s.Key {
			return invalidSession
		}
		reply, e := s.call(ctx, "finish", result)
		if e == nil {
			if reply.State != "ready" || reply.Job != job {
				return invalidSession
			}
			entry["status"] = "delivered"
			return assistWrite(audit, entry)
		}
		select {
		case <-ctx.Done():
			return ctx.Err()
		case <-time.After(time.Duration(i+1) * time.Second):
		}
	}
	return offline
}

func assist(root, version, op string) error {
	durations := map[string]int{"assist-open-900": 900, "assist-open-3600": 3600, "assist-open-14400": 14400, "assist-open-43200": 43200, "assist-open-86400": 86400}
	duration := durations[op]
	if duration != 0 {
		op = "assist-open"
	} else if op != "assist-poll" && op != "assist-close" && !strings.HasPrefix(op, "assist-allow-") {
		return invalidSession
	}
	if _, err := managedRoot(root); err != nil {
		return err
	}
	dir := filepath.Join(root, "assist")
	if err := os.Mkdir(dir, 0700); err != nil && !os.IsExist(err) {
		return err
	}
	info, err := os.Lstat(dir)
	if err != nil || !info.IsDir() || info.Mode().Perm()&0077 != 0 || info.Sys().(*syscall.Stat_t).Uid != uint32(os.Geteuid()) {
		return invalidSession
	}
	path := filepath.Join(dir, "ticket")
	boot := probeText("/proc/sys/kernel/random/boot_id")
	s, valid := assistRead(path, boot)
	closed := assistView{State: "closed"}
	emit := func(v assistView) error { return json.NewEncoder(os.Stdout).Encode(v) }
	if boot == "" && op != "assist-close" {
		return invalidSession
	}
	// Move the local capability away from collectors before attempting
	// revocation. Retry only the close operation after an offline cancellation.
	revoked := path + ".revoke"
	if _, stored := assistStored(path); stored && (op == "assist-close" || !valid) {
		if err := os.Rename(path, revoked); err != nil {
			return err
		}
	}
	if old, ok := assistStored(revoked); ok {
		ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
		defer cancel()
		reply, err := old.call(ctx, "close", nil)
		if err != nil || reply.State != "closed" {
			return emit(assistView{State: "revoking", TTL: int(old.Until - time.Now().Unix())})
		}
		if err := os.Remove(revoked); err != nil {
			return err
		}
	} else if err := os.Remove(revoked); err != nil && !os.IsNotExist(err) {
		return err
	}
	if op == "assist-close" || !valid {
		if err := os.Remove(path); err != nil && !os.IsNotExist(err) {
			return err
		}
		if strings.HasPrefix(op, "assist-allow-") {
			return invalidSession
		}
		if op != "assist-open" {
			return emit(closed)
		}
	}
	lock, err := os.OpenFile(filepath.Join(dir, "lock"), os.O_RDWR|os.O_CREATE|syscall.O_NOFOLLOW, 0600)
	if err != nil {
		return err
	}
	defer lock.Close()
	if err := syscall.Flock(int(lock.Fd()), syscall.LOCK_NB|syscall.LOCK_EX); err != nil {
		if err != syscall.EWOULDBLOCK {
			return err
		}
		if !valid {
			return errors.New("上一项诊断正在结束，请稍后重试")
		}
		// A cached ticket may describe a previous job while the worker is busy.
		s.Command = ""
		s.TTL = int(s.Until - time.Now().Unix())
		s.State = "sending"
		return emit(s.assistView)
	}
	if op != "assist-poll" {
		assistPrune(dir)
	}
	switch {
	case strings.HasPrefix(op, "assist-allow-"):
		if op != "assist-allow-"+s.Job {
			return invalidSession
		}
		if s.State != "pending" || !jobPattern.MatchString(s.Job) {
			return invalidSession
		}
		exe, err := os.Executable()
		if err != nil {
			return err
		}
		cmd := exec.Command(exe, "assist-once", root, version, s.Job)
		cmd.ExtraFiles = []*os.File{lock}
		if err := startBackground(cmd); err != nil {
			return err
		}
		cmd.Process.Release()
		s.State = "sending"
		return emit(s.assistView)
	case op == "assist-open" || op == "assist-poll":
		var v assistView
		if !valid {
			k := make([]byte, 32)
			if _, err := rand.Read(k); err != nil {
				return err
			}
			s = assistSession{assistView: assistView{Shell: true}, Key: hex.EncodeToString(k), Boot: boot, Duration: duration}
			v, err = shareReport(root, version, dir, s)
		} else {
			v, err = s.call(context.Background(), "poll", nil)
		}
		if err != nil {
			return err
		}
		if v.State == "closed" {
			if err := os.Remove(path); err != nil && !os.IsNotExist(err) {
				return err
			}
			return emit(closed)
		}
		// This poll holds the job lock. An actual local task would have
		// returned "sending" above. Never replay an unconfirmed server job.
		if v.State == "running" {
			v.State = "failed"
			v.Command = ""
		}
		// Polling need not rewrite the private ticket if nothing changed.
		if valid && v.State == s.State && v.Job == s.Job && v.Task == s.Task {
			if err := startAssistWorker(root, version, s); err != nil {
				return err
			}
			return emit(v)
		}
		s.assistView = v
		until := time.Now().Unix() + int64(v.TTL)
		if !valid || s.Duration == 0 || until < s.Until {
			s.Until = until
		}
		if err := assistWrite(path, s); err != nil {
			if !valid {
				_, _ = s.call(context.Background(), "close", nil)
			}
			return err
		}
		if err := startAssistWorker(root, version, s); err != nil {
			return err
		}
		return emit(v)
	}
	return invalidSession
}

func validShellCommand(command string) bool {
	if !utf8.ValidString(command) || strings.TrimSpace(command) == "" || utf8.RuneCountInString(command) > 512 {
		return false
	}
	for _, c := range command {
		if unicode.IsControl(c) || unicode.Is(unicode.Cf, c) || c == '\u2028' || c == '\u2029' {
			return false
		}
	}
	return true
}

// Discard excess bytes while continuing to drain the pipe; never buffer an
// unbounded command output in the launcher process.
type shellOutput struct {
	sync.Mutex
	data      []byte
	truncated bool
}

func (b *shellOutput) Write(p []byte) (int, error) {
	b.Lock()
	defer b.Unlock()
	n := len(p)
	remaining := 4096 - len(b.data)
	if len(p) > remaining {
		p = p[:remaining]
		b.truncated = true
	}
	b.data = append(b.data, p...)
	return n, nil
}

func assistShell(parent context.Context, root, command string) (json.RawMessage, int) {
	if !validShellCommand(command) {
		return json.RawMessage(`{"shell":["invalid command"]}`), 1
	}
	ctx, cancel := context.WithTimeout(parent, 30*time.Second)
	defer cancel()
	cmd := exec.Command("/bin/sh", "-c", command)
	// A descendant can retain stdout after the shell exits. Bound the wait
	// for pipe EOF so cancellation always releases the assist job lock.
	cmd.WaitDelay = time.Second
	cmd.Dir = root
	cmd.SysProcAttr = &syscall.SysProcAttr{Setpgid: true}
	b := &shellOutput{}
	cmd.Stdout = b
	cmd.Stderr = b
	status := 0
	if err := cmd.Start(); err != nil {
		return json.RawMessage(`{"shell":["cannot start shell"]}`), 1
	}
	done := make(chan struct{})
	go func() {
		select {
		case <-ctx.Done():
			syscall.Kill(-cmd.Process.Pid, syscall.SIGKILL)
		case <-done:
		}
	}()
	err := cmd.Wait()
	close(done)
	syscall.Kill(-cmd.Process.Pid, syscall.SIGKILL)
	if err != nil {
		status = 1
		if e, ok := err.(*exec.ExitError); ok && e.ExitCode() >= 0 {
			status = e.ExitCode()
		}
	}
	if ctx.Err() != nil {
		status = 124
	}
	text := strings.ToValidUTF8(string(b.data), "�")
	// Bound both line length and count to the result protocol limits.
	lines := []string{}
	for _, line := range strings.Split(text, "\n") {
		runes := []rune(line)
		for len(runes) > 256 {
			lines = append(lines, string(runes[:256]))
			runes = runes[256:]
		}
		lines = append(lines, string(runes))
	}
	if len(lines) > 47 {
		lines = lines[:47]
		b.truncated = true
	}
	if b.truncated {
		lines = append(lines, "[output truncated]")
	}
	if ctx.Err() != nil {
		if len(lines) >= 48 {
			lines = lines[:47]
		}
		lines = append(lines, "[stopped: timeout or authorization ended]")
	}
	output, _ := json.Marshal(map[string]any{"shell": lines})
	return output, status
}

func startAssistWorker(root, version string, s assistSession) error {
	if !s.Shell {
		return nil
	}
	// A page refresh should not spawn a redundant worker every five seconds.
	path := filepath.Join(root, "assist", "worker-"+s.ID+".lock")
	lock, err := os.OpenFile(path, os.O_RDWR|os.O_CREATE|syscall.O_NOFOLLOW, 0600)
	if err != nil {
		return err
	}
	err = syscall.Flock(int(lock.Fd()), syscall.LOCK_NB|syscall.LOCK_EX)
	lock.Close()
	if err == syscall.EWOULDBLOCK {
		return nil
	}
	if err != nil {
		return err
	}
	// The child takes the persistent lock itself, including concurrent starts.
	exe, err := os.Executable()
	if err != nil {
		return err
	}
	cmd := exec.Command(exe, "assist-worker", root, version, s.ID)
	cmd.SysProcAttr = &syscall.SysProcAttr{Setsid: true}
	if err := startBackground(cmd); err != nil {
		return errors.New("无法启动后台协助，请重试或撤销授权")
	}
	return cmd.Process.Release()
}

// One detached worker serves the explicitly authorized session, including when
// Falcon closes. It never reuses a ticket from an earlier boot or session.
func assistWorker(root, version, id string) error {
	if !jobPattern.MatchString(id) {
		return invalidSession
	}
	dir := filepath.Join(root, "assist")
	lock, err := os.OpenFile(filepath.Join(dir, "worker-"+id+".lock"), os.O_RDWR|os.O_CREATE|syscall.O_NOFOLLOW, 0600)
	if err != nil {
		return err
	}
	defer lock.Close()
	if syscall.Flock(int(lock.Fd()), syscall.LOCK_NB|syscall.LOCK_EX) != nil {
		return nil
	}
	boot := probeText("/proc/sys/kernel/random/boot_id")
	for {
		s, ok := assistRead(filepath.Join(dir, "ticket"), boot)
		if !ok || s.ID != id || !s.Shell {
			return nil
		}
		v, err := s.call(context.Background(), "poll", nil)
		if err == nil && v.State == "closed" {
			return nil
		}
		if err == nil && v.State == "pending" {
			s.assistView = v
			jobLock, e := os.OpenFile(filepath.Join(dir, "lock"), os.O_RDWR|os.O_CREATE|syscall.O_NOFOLLOW, 0600)
			if e != nil {
				return e
			}
			if syscall.Flock(int(jobLock.Fd()), syscall.LOCK_NB|syscall.LOCK_EX) == nil {
				_ = assistExecute(root, version, s)
			}
			jobLock.Close()
		}
		time.Sleep(time.Second)
	}
}
