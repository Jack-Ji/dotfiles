package inkstone

import (
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
	"sync/atomic"
	"testing"
	"time"
)

func TestCleanExecutablePath(t *testing.T) {
	p := filepath.Join(t.TempDir(), "kaijuengine.com")
	if got := cleanExecutablePath("  " + p + "  "); got != p {
		t.Fatalf("cleanExecutablePath trimmed = %q, want %q", got, p)
	}
	deleted := p + " (deleted)"
	got := cleanExecutablePath(deleted)
	if runtime.GOOS == "linux" {
		if got != p {
			t.Fatalf("cleanExecutablePath linux deleted = %q, want %q", got, p)
		}
	} else {
		if got != deleted {
			t.Fatalf("cleanExecutablePath non-linux = %q, want %q", got, deleted)
		}
	}
}

func TestRebootRPCFlowAndCancel(t *testing.T) {
	exe, err := findNvim()
	if err != nil {
		if os.Getenv("KAIJU_NVIM") != "" {
			t.Fatal(err)
		}
		t.Skip(err)
	}
	dir := t.TempDir()
	fakeEditor := filepath.Join(dir, "kaijuengine.com")
	if err := os.WriteFile(fakeEditor, []byte("bin"), 0o755); err != nil {
		t.Fatal(err)
	}
	marker := filepath.Join(dir, "vim_leave_pre.ok")

	var closeCalls atomic.Int32
	var launchCalls atomic.Int32
	var gotNvim, gotEditor, gotRoot, gotWork string
	var markerAtLaunch bool

	w := Workspace{
		cols:      80,
		rows:      25,
		editorExe: filepath.Join(dir, "missing-editor"),
		requestCloseFn: func() {
			closeCalls.Add(1)
		},
		launchRebootFn: func(nvimExe string, _ int, editorExe, projectRoot, workDir string) error {
			launchCalls.Add(1)
			gotNvim = nvimExe
			gotEditor = editorExe
			gotRoot = projectRoot
			gotWork = workDir
			if b, err := os.ReadFile(marker); err == nil && strings.Contains(string(b), "ok") {
				markerAtLaunch = true
			}
			return nil
		},
	}
	args := []string{"--embed", "--clean", "-i", "NONE", "-n"}
	if err := w.attach(exe, dir, os.Environ(), args); err != nil {
		t.Fatal(err)
	}
	if err := syncMCP(w.client, 40303, ""); err != nil {
		t.Fatal(err)
	}
	if err := w.client.ExecLua(`local marker = ...
vim.api.nvim_create_autocmd("VimLeavePre", {
  callback = function()
    vim.fn.writefile({ "ok" }, marker)
  end,
})`, nil, marker); err != nil {
		t.Fatal(err)
	}

	// Missing editor executable must fail without arming reboot or requesting close.
	var res map[string]any
	if err := w.client.ExecLua(`local h = package.loaded["inkstone.kaiju_host"]
return vim.rpcrequest(h.channel, "inkstone_reboot")`, &res); err != nil {
		t.Fatalf("inkstone_reboot RPC failed: %v", err)
	}
	if ok, _ := res["ok"].(bool); ok {
		t.Fatalf("expected ok=false for missing editorExe, got %+v", res)
	}
	if w.rebootPending.Load() || closeCalls.Load() != 0 {
		t.Fatalf("expected no pending reboot or close call, pending=%v closeCalls=%d", w.rebootPending.Load(), closeCalls.Load())
	}

	// Valid editor executable arms rebootPending and triggers requestCloseFn once.
	w.editorExe = fakeEditor
	res = nil
	if err := w.client.ExecLua(`local h = package.loaded["inkstone.kaiju_host"]
return vim.rpcrequest(h.channel, "inkstone_reboot")`, &res); err != nil {
		t.Fatalf("inkstone_reboot RPC failed: %v", err)
	}
	if ok, _ := res["ok"].(bool); !ok {
		t.Fatalf("expected ok=true, got %+v", res)
	}
	if !w.rebootPending.Load() || closeCalls.Load() != 1 {
		t.Fatalf("expected pending=true and closeCalls=1, got pending=%v closeCalls=%d", w.rebootPending.Load(), closeCalls.Load())
	}

	// Duplicate request while pending must be rejected.
	res = nil
	if err := w.client.ExecLua(`local h = package.loaded["inkstone.kaiju_host"]
return vim.rpcrequest(h.channel, "inkstone_reboot")`, &res); err != nil {
		t.Fatalf("duplicate inkstone_reboot RPC failed: %v", err)
	}
	if ok, _ := res["ok"].(bool); ok {
		t.Fatalf("expected ok=false for duplicate reboot, got %+v", res)
	}
	if closeCalls.Load() != 1 {
		t.Fatalf("duplicate reboot must not re-trigger close, got %d", closeCalls.Load())
	}

	// Cancelling close via PrepareForClose resume clears rebootPending so shutdown does not relaunch.
	resume := w.PrepareForClose()
	resume()
	if w.rebootPending.Load() {
		t.Fatal("expected PrepareForClose resume to clear rebootPending when host is not closing")
	}

	// Re-arm and complete onHostClose: shutdownClient must flush VimLeavePre before launching helper.
	res = nil
	if err := w.client.ExecLua(`local h = package.loaded["inkstone.kaiju_host"]
return vim.rpcrequest(h.channel, "inkstone_reboot")`, &res); err != nil {
		t.Fatalf("re-arm inkstone_reboot RPC failed: %v", err)
	}
	if ok, _ := res["ok"].(bool); !ok {
		t.Fatalf("expected ok=true on re-arm, got %+v", res)
	}
	w.onHostClose()
	if launchCalls.Load() != 1 {
		t.Fatalf("expected launchRebootFn called once, got %d", launchCalls.Load())
	}
	if !markerAtLaunch {
		t.Fatal("expected shutdownClient (VimLeavePre) to finish before launchRebootFn runs")
	}
	if gotNvim != exe || gotEditor != fakeEditor || gotRoot != dir || gotWork == "" {
		t.Fatalf("unexpected launch args: nvim=%q editor=%q root=%q work=%q", gotNvim, gotEditor, gotRoot, gotWork)
	}
}

func TestLaunchRebootHelperEndToEnd(t *testing.T) {
	exe, err := findNvim()
	if err != nil {
		if os.Getenv("KAIJU_NVIM") != "" {
			t.Fatal(err)
		}
		t.Skip(err)
	}
	tmp := t.TempDir()
	t.Setenv("TMPDIR", tmp)
	t.Setenv("TEMP", tmp)
	t.Setenv("TMP", tmp)

	stopFile := filepath.Join(tmp, "stop")
	outFile := filepath.Join(tmp, "launched.txt")
	projectRoot := filepath.Join(tmp, "Kaiju Game")
	waitScript := filepath.Join(tmp, "waiter.lua")
	waitCode := `local stop = arg[1]
local deadline = vim.uv.now() + 10000
while vim.uv.now() < deadline do
  if vim.uv.fs_stat(stop) then os.exit(0) end
  vim.uv.sleep(25)
end
os.exit(1)
`
	if err := os.WriteFile(waitScript, []byte(waitCode), 0o600); err != nil {
		t.Fatal(err)
	}
	waitCmd := exec.Command(exe, "-l", waitScript, stopFile)
	if err := waitCmd.Start(); err != nil {
		t.Fatal(err)
	}
	defer func() {
		_ = os.WriteFile(stopFile, []byte("done"), 0o644)
		_ = waitCmd.Wait()
	}()

	// Target stub executable prints its received arguments and exits cleanly.
	var stub string
	if runtime.GOOS == "windows" {
		stub = filepath.Join(tmp, "stub_editor.cmd")
		content := "@echo off\r\necho %*> \"" + outFile + "\"\r\n"
		if err := os.WriteFile(stub, []byte(content), 0o755); err != nil {
			t.Fatal(err)
		}
	} else {
		stub = filepath.Join(tmp, "stub_editor.sh")
		content := "#!/bin/sh\nprintf '%s\\n' \"$@\" > '" + strings.ReplaceAll(outFile, "'", "'\\''") + "'\n"
		if err := os.WriteFile(stub, []byte(content), 0o755); err != nil {
			t.Fatal(err)
		}
	}

	if err := launchRebootHelper(exe, waitCmd.Process.Pid, stub, projectRoot, tmp); err != nil {
		t.Fatalf("launchRebootHelper failed: %v", err)
	}

	// Target must not run while the waited PID is still alive.
	time.Sleep(300 * time.Millisecond)
	if _, err := os.Stat(outFile); err == nil {
		t.Fatal("reboot target started before waited process exited")
	}

	// Signal waited process to exit.
	if err := os.WriteFile(stopFile, []byte("go"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := waitCmd.Wait(); err != nil {
		t.Fatalf("waiter exited with error: %v", err)
	}

	deadline := time.Now().Add(10 * time.Second)
	var data []byte
	for time.Now().Before(deadline) {
		b, err := os.ReadFile(outFile)
		if err == nil && strings.TrimSpace(string(b)) != "" {
			data = b
			break
		}
		time.Sleep(50 * time.Millisecond)
	}
	wantArg := "-openproject=" + projectRoot
	if !strings.Contains(string(data), wantArg) {
		t.Fatalf("expected launched target output to contain %q, got %q", wantArg, string(data))
	}

	// Wait briefly for the helper to unlink its temporary script.
	deadline = time.Now().Add(3 * time.Second)
	for time.Now().Before(deadline) {
		matches, _ := filepath.Glob(filepath.Join(tmp, "inkstone-kaiju-reboot-*.lua"))
		if len(matches) == 0 {
			return
		}
		time.Sleep(50 * time.Millisecond)
	}
	matches, _ := filepath.Glob(filepath.Join(tmp, "inkstone-kaiju-reboot-*.lua"))
	t.Fatalf("temporary reboot helper script(s) were not cleaned up: %v", matches)
}
