package main

import (
	"context"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestShellExecution(t *testing.T) {
	root := t.TempDir()
	output, code := assistShell(context.Background(), root, "printf hello; printf error >&2; exit 7")
	if code != 7 || !strings.Contains(string(output), "helloerror") {
		t.Fatalf("%d %s", code, output)
	}
	output, code = assistShell(context.Background(), root, "head -c 100000 /dev/zero | tr '\\000' x")
	var fields map[string][]string
	if json.Unmarshal(output, &fields) != nil || code != 0 || len(fields["shell"]) > 48 || !strings.Contains(string(output), "truncated") {
		t.Fatalf("%d %s", code, output)
	}
	for _, line := range fields["shell"] {
		if len([]rune(line)) > 256 {
			t.Fatal("unbounded line")
		}
	}
	ctx, cancel := context.WithTimeout(context.Background(), 150*time.Millisecond)
	defer cancel()
	_, code = assistShell(ctx, root, "sleep 1; touch escaped")
	if code != 124 {
		t.Fatal(code)
	}
	time.Sleep(time.Second)
	if _, err := os.Stat(filepath.Join(root, "escaped")); !os.IsNotExist(err) {
		t.Fatal("child survived cancellation")
	}
}

func TestShellCommandValidation(t *testing.T) {
	for _, command := range []string{"", "x\ny", "echo \u202e", strings.Repeat("x", 513)} {
		if validShellCommand(command) {
			t.Fatal("accepted hidden/oversized command")
		}
	}
	if !validShellCommand("printf '中文'; echo $HOME") {
		t.Fatal("ordinary shell rejected")
	}
}

func TestShellChildHoldingOutputDoesNotBlockQueue(t *testing.T) {
	start := time.Now()
	_, code := assistShell(context.Background(), t.TempDir(), "sleep 5 &")
	if elapsed := time.Since(start); elapsed > 3*time.Second || code == 0 {
		t.Fatalf("expected bounded failure for inherited output, got %v, %d", elapsed, code)
	}
}
