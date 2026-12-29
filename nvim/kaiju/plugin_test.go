package inkstone

import (
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
	"time"

	"kaijuengine.com/editor/editor_workspace_registry"
)

func TestEmbed(t *testing.T) {
	if _, ok := editor_workspace_registry.Get("inkstone"); !ok {
		t.Fatal("missing workspace")
	}
	exe, err := findNvim()
	if err != nil {
		if os.Getenv("KAIJU_NVIM") != "" {
			t.Fatal(err)
		}
		t.Skip(err)
	}
	root := filepath.Join(t.TempDir(), "Go 工程 with spaces")
	if err := os.Mkdir(root, 0755); err != nil {
		t.Fatal(err)
	}
	path := filepath.Join(root, "sample.go")
	if err := os.WriteFile(path, []byte("package sample\n"), 0644); err != nil {
		t.Fatal(err)
	}
	w := Workspace{cols: 80, rows: 25}
	args := []string{"--embed", "-i", "NONE", "sample.go"}
	if os.Getenv("INKSTONE_TEST_CONFIG") == "" {
		args = append(args, "--clean")
	}
	if err := w.attach(exe, root, append(os.Environ(), "XDG_STATE_HOME="+root+"/state", "XDG_CACHE_HOME="+root+"/cache"), args); err != nil {
		t.Fatal(err)
	}
	defer w.client.Close()
	wait := func(f func() bool) {
		t.Helper()
		for range 300 {
			if f() {
				return
			}
			time.Sleep(10 * time.Millisecond)
		}
		t.Fatal("timeout")
	}
	wait(func() bool { return len(w.grid.paint()) > 0 })
	for _, key := range []string{"local-test", ""} {
		if err := syncMCP(w.client, 40303, key); err != nil {
			t.Fatal(err)
		}
		var ok bool
		if err := w.client.ExecLua(`return vim.env.KAIJU_MCP_PORT=="40303" and package.loaded["inkstone.kaiju_host"].token==...`, &ok, key); err != nil || !ok {
			t.Fatal("MCP settings did not refresh", err)
		}
	}
	if os.Getenv("INKSTONE_TEST_CONFIG") != "" {
		var n int
		if err := w.client.ExecLua("return vim.fn.exists(':Kaiju')", &n); err != nil || n != 2 {
			t.Fatalf("Kaiju missing %d %v", n, err)
		}
		if _, err := w.client.Input("i"); err != nil {
			t.Fatal(err)
		}
		wait(func() bool { w.grid.Lock(); defer w.grid.Unlock(); return w.grid.editing })
		w.grid.Lock()
		c := w.grid.cursor
		w.grid.Unlock()
		if c != (cursorStyle{"vertical", 25, 300 * time.Millisecond, 450 * time.Millisecond, 450 * time.Millisecond}) {
			t.Fatalf("Inkstone insert cursor: %+v", c)
		}
		if _, err := w.client.Input("<Esc>"); err != nil {
			t.Fatal(err)
		}
		wait(func() bool { w.grid.Lock(); defer w.grid.Unlock(); return !w.grid.editing })
	}
	if _, err := w.client.Input("Go// test<Esc>"); err != nil {
		t.Fatal(err)
	}
	wait(func() bool { return len(w.UnsavedChanges()) == 1 })
	w.UnsavedChanges()[0].Save(func(err error) {
		if err != nil {
			t.Fatal(err)
		}
	})
	wait(func() bool { return len(w.UnsavedChanges()) == 0 })
	b, _ := os.ReadFile(path)
	if strings.ReplaceAll(string(b), "\r\n", "\n") != "package sample\n// test\n" {
		t.Fatalf("got %q", b)
	}
	if err := w.client.TryResizeUI(100, 30); err != nil {
		t.Fatal(err)
	}
	wait(func() bool { w.grid.paint(); return w.grid.pixels.Rect.Dx() == 100*w.width })
}

func TestDesktopPaths(t *testing.T) {
	for _, tt := range []struct{ platform, first string }{
		{"windows", "Program Files/Neovim/bin/nvim.exe"},
		{"darwin", "/opt/homebrew/bin/nvim"},
		{"linux", "User Space/.local/bin/nvim"},
	} {
		paths := nvimPaths(tt.platform, "User Space", "Program Files", "")
		if len(paths) == 0 || filepath.ToSlash(paths[0]) != tt.first {
			t.Errorf("%s: %v", tt.platform, paths)
		}
		if len(nvimPaths("windows", "", "", "")) != 0 {
			t.Fatal("relative Windows search path")
		}
	}
	t.Setenv("KAIJU_NVIM", filepath.Join(t.TempDir(), "not-installed"))
	if _, err := findNvim(); err == nil {
		t.Fatal("ignored bad override")
	}
}

func TestDisplayScale(t *testing.T) {
	g := newGrid(scaled(1))
	g.redraw([]any{"grid_resize", []any{1, 72, 20}}, []any{"flush", []any{}})
	for _, s := range []float32{1, 1.25, 1.5, 2, 1} {
		m := scaled(s)
		g.setMetrics(m)
		if len(g.paint()) == 0 || g.pixels.Rect.Dx() != 72*m.width || g.pixels.Rect.Dy() != 20*m.height {
			t.Fatal("stale dimensions", s)
		}
	}
}

func TestFontSize(t *testing.T) {
	t.Setenv("KAIJU_NVIM_FONT_SIZE", "")
	wantDefault := metrics{width: 8, height: 17, baseline: 13, size: 13}
	if got := scaled(1); got != wantDefault {
		t.Fatalf("default scaled(1) = %+v, want %+v", got, wantDefault)
	}
	t.Setenv("KAIJU_NVIM_FONT_SIZE", "12")
	want12 := metrics{width: 8, height: 16, baseline: 12, size: 12}
	if got := scaled(1); got != want12 {
		t.Fatalf("12px scaled(1) = %+v, want %+v", got, want12)
	}
	for _, raw := range []string{"bad", "0", "99"} {
		if v, ok := parseFontSize(raw); ok || v != defaultFontSize {
			t.Fatalf("parseFontSize(%q) = (%v, %v), want (%v, false)", raw, v, ok, defaultFontSize)
		}
		t.Setenv("KAIJU_NVIM_FONT_SIZE", raw)
		if got := scaled(1); got != wantDefault {
			t.Fatalf("invalid %q scaled(1) = %+v, want %+v", raw, got, wantDefault)
		}
	}
}

func TestTerminalEditing(t *testing.T) {
	if runtime.GOOS == "windows" {
		if _, err := exec.LookPath("cat"); err != nil {
			t.Skip("cat unavailable on Windows")
		}
	}
	exe, err := findNvim()
	if err != nil {
		if os.Getenv("KAIJU_NVIM") != "" {
			t.Fatal(err)
		}
		t.Skip(err)
	}
	w := Workspace{cols: 80, rows: 25}
	args := []string{"--embed", "--clean", "-i", "NONE", "-n"}
	if err := w.attach(exe, t.TempDir(), os.Environ(), args); err != nil {
		t.Fatal(err)
	}
	defer w.client.Close()
	wait := func(desc string, f func() bool) {
		t.Helper()
		for range 300 {
			if f() {
				return
			}
			time.Sleep(10 * time.Millisecond)
		}
		t.Fatalf("timeout waiting for %s", desc)
	}
	var jid int
	if err := w.client.ExecLua(`local buf = vim.api.nvim_create_buf(false, true)
vim.api.nvim_set_current_buf(buf)
local id = vim.fn.jobstart({"cat"}, {term = true})
vim.cmd("startinsert")
return id`, &jid); err != nil {
		t.Fatal(err)
	}
	defer func() {
		_ = w.client.ExecLua(`local id = ...; if id > 0 then pcall(vim.fn.jobstop, id) end`, nil, jid)
	}()
	wait("terminal editing mode", func() bool {
		w.grid.Lock()
		defer w.grid.Unlock()
		return w.grid.editing
	})
	w.paste("中文")
	wait("pasted Chinese text in terminal buffer", func() bool {
		var lines []string
		if err := w.client.ExecLua(`return vim.api.nvim_buf_get_lines(0, 0, -1, false)`, &lines); err != nil {
			return false
		}
		return strings.Contains(strings.Join(lines, "\n"), "中文")
	})
	if _, err := w.client.Input(`<C-\><C-n>`); err != nil {
		t.Fatal(err)
	}
	wait("exit terminal editing mode", func() bool {
		w.grid.Lock()
		defer w.grid.Unlock()
		return !w.grid.editing
	})
}

func TestShutdownFlushesAndExitsCleanly(t *testing.T) {
	exe, err := findNvim()
	if err != nil {
		if os.Getenv("KAIJU_NVIM") != "" {
			t.Fatal(err)
		}
		t.Skip(err)
	}
	dir := t.TempDir()
	marker := filepath.Join(dir, "vim_leave_pre.ok")
	w := Workspace{cols: 80, rows: 25}
	args := []string{"--embed", "--clean", "-i", "NONE", "-n"}
	if err := w.attach(exe, dir, os.Environ(), args); err != nil {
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
	exited := w.exited
	w.shutdownClient()
	if exited == nil || !exited.Load() {
		t.Fatal("expected embedded Neovim to exit cleanly during shutdownClient")
	}
	b, err := os.ReadFile(marker)
	if err != nil || !strings.Contains(string(b), "ok") {
		t.Fatalf("expected VimLeavePre marker written, got %q err=%v", b, err)
	}
}
