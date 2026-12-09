package main

import (
	"context"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"syscall"
	"testing"
	"time"
)

func TestDiagnosticRedactionRetainsErrors(t *testing.T) {
	line := `Failed to load libwebkit2gtk-4.1.so.0 EGL_BAD_ALLOC renderer=Mali-G52 Authorization: Bearer topsecret token="abc def" password='private value' https://example.org/?token=other /userdisk/private/history dev_AA_BB_CC_DD_EE_FF 192.168.5.2 2001:db8::1 person@example.org`
	got := diagnosticText(line)
	for _, secret := range []string{"topsecret", "abc def", "private value", "example.org", "private/history", "AA_BB_CC_DD_EE_FF", "192.168.5.2", "2001:db8::1", "person@"} {
		if strings.Contains(got, secret) {
			t.Fatalf("leaked %q in %q", secret, got)
		}
	}
	for _, evidence := range []string{"libwebkit2gtk-4.1.so.0", "EGL_BAD_ALLOC", "renderer=Mali-G52"} {
		if !strings.Contains(got, evidence) {
			t.Fatalf("lost %q in %q", evidence, got)
		}
	}
	if len([]rune(diagnosticText(strings.Repeat("错", 400)))) > 256 {
		t.Fatal("unbounded diagnostic line")
	}
}

func TestDiagnosticLogsAndUnavailableSources(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "browser.log")
	if err := os.WriteFile(path, []byte("page content ignored\nFailed to open libmissing.so.1: No such file\nEGL_BAD_MATCH renderer=Mali\n"), 0600); err != nil {
		t.Fatal(err)
	}
	data := diagnosticReport{}
	collectDiagnosticLog(data, "browser", "browser", path)
	if len(data["browser"]) != 2 || !strings.Contains(data["browser"][0], "libmissing.so.1") {
		t.Fatal(data)
	}
	collectDiagnosticLog(data, "browser", "missing", filepath.Join(dir, "absent"))
	link := filepath.Join(dir, "link")
	if err := os.Symlink(path, link); err != nil {
		t.Fatal(err)
	}
	if _, _, err := diagnosticRead(link, 100); err == nil {
		t.Fatal("followed a log symlink")
	}
	fifo := filepath.Join(dir, "fifo")
	if err := syscall.Mkfifo(fifo, 0600); err != nil {
		t.Fatal(err)
	}
	if _, _, err := diagnosticRead(fifo, 100); err == nil {
		t.Fatal("accepted nonregular log")
	}
	if !strings.Contains(strings.Join(data["collection"], " "), "missing status=missing") {
		t.Fatal(data)
	}
}

func TestDiagnosticProbeTimeoutAndBluezAllowlist(t *testing.T) {
	ctx, cancel := context.WithTimeout(context.Background(), 50*time.Millisecond)
	defer cancel()
	start := time.Now()
	data := runDiagnosticProbe(ctx, diagnosticProbe{"pulse_info", []string{"sh", "-c", "sleep 10 & wait"}})
	if time.Since(start) > time.Second || !strings.Contains(strings.Join(data["collection"], " "), "status=timeout") {
		t.Fatal(data)
	}
	data = diagnosticReport{}
	collectProbeOutput(data, "bluez", `object path "/org/bluez/hci0/dev_AA_BB_CC_DD_EE_FF"
string "Alias"
variant string "failed private headset name"
string "Connected"
variant boolean true
string "ServicesResolved"
variant
boolean true
string "State"
variant string "active"`)
	output := strings.Join(data["audio"], " ")
	for _, evidence := range []string{"Connected boolean true", "ServicesResolved boolean true", `State string "active"`} {
		if !strings.Contains(output, evidence) {
			t.Fatal(output)
		}
	}
	if strings.Contains(output, "private") || strings.Contains(output, "AA_BB") {
		t.Fatal(output)
	}
}

func TestDiagnosticProcessNamesThroughLoader(t *testing.T) {
	for _, test := range []struct{ comm, cmdline, expected string }{
		{"deniald", "", "deniald"},
		{"ld-linux-aarch64", "/runtime/ld-linux-aarch64.so.1\x00--library-path\x00/runtime/lib\x00/current/deniald\x00--wayland", "deniald"},
		{"ld-linux-aarch64", "/runtime/ld-linux-aarch64.so.1\x00/opt/epiphany/bin/epiphany\x00", "epiphany"},
		{"WebKitWebProces", "", "WebKitWebProces"},
		{"other", "other\x00/userdisk/browser-history\x00", ""},
	} {
		if got := diagnosticProcessName(test.comm, []byte(test.cmdline)); got != test.expected {
			t.Fatalf("process %q: got %q, want %q", test.comm, got, test.expected)
		}
	}
}

func TestDiagnosticPayloadBoundsAndMetadata(t *testing.T) {
	data := diagnosticReport{"launcher": {"0.1.34"}, "arch": {"aarch64"}, "kernel": {"5.10.160"}, "collector": {"schema=2 phase=report", "session=example"}}
	for _, field := range []string{"audio", "gpu", "browser", "session", "collection", "current_audio", "current_gpu", "previous_audio", "previous_gpu"} {
		for i := 0; i < 60; i++ {
			data.add(field, strings.Repeat("错", 250))
			data.add(field, strings.Repeat("误", 250))
		}
	}
	payload, err := diagnosticPayload(data)
	if err != nil || len(payload) > 32000 {
		t.Fatal(len(payload), err)
	}
	if !strings.Contains(string(payload), "session=example") || !strings.Contains(string(payload), "report_truncated=true") {
		t.Fatal("lost collection identity or truncation status")
	}
	for field, lines := range data {
		if len(lines) > 48 {
			t.Fatal(field, len(lines))
		}
	}
}

func TestDiagnosticSnapshotRotationAndExitPriority(t *testing.T) {
	t.Setenv("DENIAL_DIAGNOSTIC_SESSION", "example-session")
	t.Setenv("DENIAL_LAUNCHER_VERSION", "0.1.34")
	t.Setenv("PATH", "/nonexistent")
	root := t.TempDir()
	if err := run([]string{"helper", "snapshot", root, "startup"}); err != nil {
		t.Fatal(err)
	}
	current := filepath.Join(root, "diagnostics/current.json")
	write := func(data diagnosticReport) {
		t.Helper()
		b, err := json.Marshal(data)
		if err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(current, b, 0600); err != nil {
			t.Fatal(err)
		}
	}
	write(diagnosticReport{"collector": {"schema=2 phase=running", "session=example-session"}, "gpu": {"gpu_fd=/dev/mali0"}, "audio": {"Default Sink: bluez_sink_<bt-address>"}})
	if err := saveDiagnosticSnapshot(root, "exit"); err != nil {
		t.Fatal(err)
	}
	exit, err := os.ReadFile(current)
	if err != nil || !strings.Contains(string(exit), "last_running gpu_fd=/dev/mali0") {
		t.Fatal(string(exit), err)
	}
	if err := saveDiagnosticSnapshot(root, "running"); err != nil {
		t.Fatal(err)
	}
	after, _ := os.ReadFile(current)
	if string(after) != string(exit) {
		t.Fatal("running capture overwrote exit")
	}
	t.Setenv("DENIAL_DIAGNOSTIC_SESSION", "second-session")
	if err := saveDiagnosticSnapshot(root, "startup"); err != nil {
		t.Fatal(err)
	}
	data := diagnosticReport{}
	restoreDiagnosticSnapshots(data, root)
	if !strings.Contains(strings.Join(data["previous_gpu"], " "), "gpu_fd=/dev/mali0") || len(data["snapshot"]) == 0 {
		t.Fatal(data)
	}
}
