package inkstone

import (
	"errors"
	"fmt"
	"log/slog"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strconv"
	"strings"
	"time"
)

const (
	rebootCancelGrace = 2 * time.Second
	rebootHelperLua   = `local script_path = arg[0]
local pid = tonumber(arg[1])
local editor_exe = arg[2] or ""
local project_root = arg[3] or ""
local work_dir = arg[4] or ""

local function cleanup()
  if script_path and script_path ~= "" then
    pcall(vim.uv.fs_unlink, script_path)
  end
end

local function is_alive(p)
  if not p or p <= 0 then
    return false
  end
  local ok, _, err_name = vim.uv.kill(p, 0)
  if not ok then
    return err_name == "EPERM"
  end
  local f = io.open("/proc/" .. tostring(p) .. "/stat", "r")
  if f then
    local stat = f:read("*a") or ""
    f:close()
    local rparen = stat:match(".*()%)")
    if rparen then
      local state = stat:sub(rparen + 2, rparen + 2)
      if state == "Z" or state == "X" then
        return false
      end
    end
  end
  return true
end

if editor_exe == "" then
  cleanup()
  os.exit(1)
end

local deadline = vim.uv.now() + 15000
while is_alive(pid) do
  if vim.uv.now() >= deadline then
    cleanup()
    os.exit(1)
  end
  vim.uv.sleep(50)
end

vim.uv.sleep(150)

local launch_args = {}
if project_root ~= "" then
  launch_args[#launch_args + 1] = "-openproject=" .. project_root
end

local opts = {
  args = launch_args,
  detached = true,
  stdio = { nil, nil, nil },
}
if work_dir ~= "" then
  opts.cwd = work_dir
end

local handle = vim.uv.spawn(editor_exe, opts, function() end)
if handle and handle.unref then
  pcall(function() handle:unref() end)
end
cleanup()
os.exit(handle and 0 or 1)
`
)

func cleanExecutablePath(raw string) string {
	p := strings.TrimSpace(raw)
	if runtime.GOOS == "linux" {
		p = strings.TrimSuffix(p, " (deleted)")
	}
	return p
}

func (w *Workspace) resolveRebootEditorExe() (string, error) {
	raw := w.editorExe
	if strings.TrimSpace(raw) == "" {
		exe, err := os.Executable()
		if err != nil {
			return "", fmt.Errorf("resolve editor executable: %w", err)
		}
		raw = exe
	}
	p := cleanExecutablePath(raw)
	if p == "" {
		return "", errors.New("editor executable path is empty")
	}
	info, err := os.Stat(p)
	if err != nil {
		return "", fmt.Errorf("editor executable unavailable: %w", err)
	}
	if info.IsDir() {
		return "", fmt.Errorf("editor executable path is a directory: %s", p)
	}
	return p, nil
}

func (w *Workspace) resolveRebootNvimExe() (string, error) {
	if p := strings.TrimSpace(w.nvimExe); p != "" {
		return p, nil
	}
	return findNvim()
}

func (w *Workspace) handleReboot() (map[string]any, error) {
	if w.Host == nil && w.requestCloseFn == nil {
		return map[string]any{"ok": false, "error": "editor host unavailable"}, nil
	}
	if w.Host != nil && w.Host.Closing {
		return map[string]any{"ok": false, "error": "editor is already closing"}, nil
	}
	if _, err := w.resolveRebootEditorExe(); err != nil {
		return map[string]any{"ok": false, "error": err.Error()}, nil
	}
	if _, err := w.resolveRebootNvimExe(); err != nil {
		return map[string]any{"ok": false, "error": err.Error()}, nil
	}
	if !w.rebootPending.CompareAndSwap(false, true) {
		return map[string]any{"ok": false, "error": "reboot is already pending"}, nil
	}
	w.rebootArmedAt.Store(time.Now().UnixNano())

	if w.requestCloseFn != nil {
		w.requestCloseFn()
		return map[string]any{"ok": true}, nil
	}
	host := w.Host
	host.RunOnMainThread(func() {
		if host == nil || host.Closing {
			return
		}
		if host.Window != nil && host.Window.OnCloseRequest != nil {
			host.Window.OnCloseRequest()
			return
		}
		host.Close()
	})
	return map[string]any{"ok": true}, nil
}

func (w *Workspace) onHostClose() {
	w.shutdownClient()
	if w.rebootPending.Swap(false) {
		w.startRebootHelper()
	}
}

func (w *Workspace) startRebootHelper() {
	nvimExe, err := w.resolveRebootNvimExe()
	if err != nil {
		slog.Error("Inkstone reboot aborted: nvim not found", "error", err)
		return
	}
	editorExe, err := w.resolveRebootEditorExe()
	if err != nil {
		slog.Error("Inkstone reboot aborted: editor executable invalid", "error", err)
		return
	}
	workDir, err := os.Getwd()
	if err != nil || strings.TrimSpace(workDir) == "" {
		workDir = filepath.Dir(editorExe)
	}
	launcher := w.launchRebootFn
	if launcher == nil {
		launcher = launchRebootHelper
	}
	if err := launcher(nvimExe, os.Getpid(), editorExe, w.projectRoot, workDir); err != nil {
		slog.Error("Inkstone reboot helper failed to start", "error", err)
	}
}

func launchRebootHelper(nvimExe string, waitPID int, editorExe, projectRoot, workDir string) error {
	f, err := os.CreateTemp("", "inkstone-kaiju-reboot-*.lua")
	if err != nil {
		return fmt.Errorf("create reboot helper script: %w", err)
	}
	scriptPath := f.Name()
	if _, err := f.WriteString(rebootHelperLua); err != nil {
		_ = f.Close()
		_ = os.Remove(scriptPath)
		return fmt.Errorf("write reboot helper script: %w", err)
	}
	if err := f.Close(); err != nil {
		_ = os.Remove(scriptPath)
		return fmt.Errorf("close reboot helper script: %w", err)
	}
	if err := os.Chmod(scriptPath, 0o600); err != nil && runtime.GOOS != "windows" {
		_ = os.Remove(scriptPath)
		return fmt.Errorf("chmod reboot helper script: %w", err)
	}
	cmd := exec.Command(nvimExe, "-l", scriptPath, strconv.Itoa(waitPID), editorExe, projectRoot, workDir)
	cmd.Stdin = nil
	cmd.Stdout = nil
	cmd.Stderr = nil
	detachCmd(cmd)
	if err := cmd.Start(); err != nil {
		_ = os.Remove(scriptPath)
		return fmt.Errorf("start reboot helper: %w", err)
	}
	return nil
}
