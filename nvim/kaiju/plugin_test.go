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
	"kaijuengine.com/matrix"
	"kaijuengine.com/platform/hid"
	"kaijuengine.com/platform/windowing"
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
		if err := w.client.ExecLua(`local h = package.loaded["inkstone.kaiju_host"]
return vim.env.KAIJU_MCP_PORT=="40303" and type(h)=="table" and h.token==... and type(h.channel)=="number" and h.channel>0`, &ok, key); err != nil || !ok {
			t.Fatal("MCP settings or host channel did not refresh", err)
		}
	}
	w.active = true
	if !w.IsFocusedOnInput() {
		t.Fatal("expected IsFocusedOnInput() == true while active with live client")
	}
	var yielded bool
	if err := w.client.ExecLua(`local h = package.loaded["inkstone.kaiju_host"]
return vim.rpcrequest(h.channel, "inkstone_yield_input", true)`, &yielded); err != nil || !yielded {
		t.Fatalf("inkstone_yield_input(true) failed: yielded=%v err=%v", yielded, err)
	}
	if w.IsFocusedOnInput() {
		t.Fatal("expected IsFocusedOnInput() == false while inkstone_yield_input is active")
	}
	if err := w.client.ExecLua(`local h = package.loaded["inkstone.kaiju_host"]
return vim.rpcrequest(h.channel, "inkstone_yield_input", false)`, &yielded); err != nil || !yielded {
		t.Fatalf("inkstone_yield_input(false) failed: yielded=%v err=%v", yielded, err)
	}
	if !w.IsFocusedOnInput() {
		t.Fatal("expected IsFocusedOnInput() == true after releasing inkstone_yield_input")
	}
	resume1 := w.PrepareForClose()
	if w.IsFocusedOnInput() {
		t.Fatal("expected IsFocusedOnInput() == false after PrepareForClose")
	}
	resume2 := w.PrepareForClose()
	resume1()
	if w.IsFocusedOnInput() {
		t.Fatal("expected IsFocusedOnInput() == false until nested PrepareForClose resumes")
	}
	resume2()
	if !w.IsFocusedOnInput() {
		t.Fatal("expected IsFocusedOnInput() == true after all PrepareForClose resume")
	}
	w.active = false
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
		if c.shape != "vertical" || c.percent != 25 || c.wait != 300*time.Millisecond || c.on != 450*time.Millisecond || c.off != 450*time.Millisecond || c.attrID <= 0 {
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

func TestCmdlineEditingModeAllowsChineseInput(t *testing.T) {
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
	if _, err := w.client.Input("/"); err != nil {
		t.Fatal(err)
	}
	wait("cmdline editing mode", func() bool {
		w.grid.Lock()
		defer w.grid.Unlock()
		return w.grid.editing
	})
	w.paste("中文")
	wait("pasted Chinese text in cmdline", func() bool {
		var cmd string
		if err := w.client.ExecLua(`return vim.fn.getcmdline()`, &cmd); err != nil {
			return false
		}
		return strings.Contains(cmd, "中文")
	})
	if _, err := w.client.Input("<Esc>"); err != nil {
		t.Fatal(err)
	}
	wait("exit cmdline editing mode", func() bool {
		w.grid.Lock()
		defer w.grid.Unlock()
		return !w.grid.editing
	})
}

func TestUnsavedChangesIgnoresTerminalAndScratchBuffers(t *testing.T) {
	exe, err := findNvim()
	if err != nil {
		if os.Getenv("KAIJU_NVIM") != "" {
			t.Fatal(err)
		}
		t.Skip(err)
	}
	dir := t.TempDir()
	filePath := filepath.Join(dir, "main.go")
	if err := os.WriteFile(filePath, []byte("package main\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	w := Workspace{cols: 80, rows: 25}
	args := []string{"--embed", "--clean", "-i", "NONE", "-n"}
	if err := w.attach(exe, dir, os.Environ(), args); err != nil {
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
	// Terminal buffer and modified nofile scratch buffer must NOT report unsaved changes.
	if err := w.client.ExecLua(`
		local sb = vim.api.nvim_create_buf(true, true)
		vim.bo[sb].buftype = "nofile"
		vim.api.nvim_buf_set_lines(sb, 0, -1, false, { "scratch" })
		vim.bo[sb].modified = true
		local tb = vim.api.nvim_create_buf(true, true)
		vim.api.nvim_buf_call(tb, function()
			vim.fn.jobstart({ "sh", "-c", "sleep 5" }, { term = true })
		end)
		vim.cmd("doautocmd OptionSet modified")
	`, nil); err != nil {
		t.Fatal(err)
	}
	time.Sleep(100 * time.Millisecond)
	if items := w.UnsavedChanges(); len(items) != 0 {
		t.Fatalf("expected no unsaved changes for scratch/terminal buffers, got %+v", items)
	}
	// Editing a real listed file reports its basename.
	if err := w.client.ExecLua(`local p = ...; vim.cmd("edit " .. vim.fn.fnameescape(p)); vim.api.nvim_buf_set_lines(0, 0, 1, false, { "package main // dirty" })`, nil, filePath); err != nil {
		t.Fatal(err)
	}
	wait("dirty real file reported", func() bool {
		items := w.UnsavedChanges()
		return len(items) == 1 && strings.Contains(items[0].Name, "main.go")
	})
	// Saving clears UnsavedChanges.
	if err := w.client.Command("write"); err != nil {
		t.Fatal(err)
	}
	wait("saved real file clears dirty state", func() bool {
		return len(w.UnsavedChanges()) == 0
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

func TestMouseButtonsAndScroll(t *testing.T) {
	type ev struct {
		button, action, mod string
		row, col            int
	}
	var events []ev
	send := func(button, action, mod string, row, col int) {
		events = append(events, ev{button, action, mod, row, col})
	}
	w := &Workspace{
		metrics: metrics{width: 8, height: 16},
		cols:    20,
		rows:    10,
		top:     24,
	}
	kb := hid.NewKeyboard()
	m := hid.NewMouse()
	win := &windowing.Window{}
	win.Mouse = m
	win.Keyboard = kb
	win.Navigation.Mode = func() windowing.ScrollMode { return windowing.PreferTouchpad }

	// Left-click with same-cell 2px jitter must NOT emit drag.
	m.SetPosition(16, 40, 160, 200) // x=16 (col 2), y=16 (row 1)
	m.SetDown(hid.MouseButtonLeft)
	w.handleMouse(&m, &kb, nil, send)
	m.EndUpdate()
	m.SetPosition(18, 42, 160, 200) // still col 2, row 1
	w.handleMouse(&m, &kb, nil, send)
	m.EndUpdate()
	m.SetUp(hid.MouseButtonLeft)
	w.handleMouse(&m, &kb, nil, send)
	m.EndUpdate()
	wantClick := []ev{
		{"left", "press", "", 1, 2},
		{"left", "release", "", 1, 2},
	}
	if len(events) != len(wantClick) || events[0] != wantClick[0] || events[1] != wantClick[1] {
		t.Fatalf("same-cell click events = %+v, want %+v", events, wantClick)
	}

	// Cross-cell drag emits drag only on cell change; releasing outside grid still emits clamped release.
	events = nil
	m.SetPosition(16, 40, 160, 200) // row 1, col 2
	m.SetDown(hid.MouseButtonLeft)
	w.handleMouse(&m, &kb, nil, send)
	m.EndUpdate()
	m.SetPosition(24, 56, 160, 200) // row 2, col 3
	w.handleMouse(&m, &kb, nil, send)
	m.EndUpdate()
	m.SetPosition(25, 57, 160, 200) // still row 2, col 3 (no extra drag)
	w.handleMouse(&m, &kb, nil, send)
	m.EndUpdate()
	m.SetPosition(25, 0, 160, 200) // y = -24 (outside top)
	m.SetUp(hid.MouseButtonLeft)
	w.handleMouse(&m, &kb, nil, send)
	m.EndUpdate()
	wantDrag := []ev{
		{"left", "press", "", 1, 2},
		{"left", "drag", "", 2, 3},
		{"left", "release", "", 0, 3},
	}
	if len(events) != len(wantDrag) {
		t.Fatalf("drag events = %+v, want %+v", events, wantDrag)
	}
	for i := range wantDrag {
		if events[i] != wantDrag[i] {
			t.Fatalf("drag event[%d] = %+v, want %+v", i, events[i], wantDrag[i])
		}
	}

	// Right-click and middle-click with Ctrl+Shift modifiers.
	events = nil
	kb.SetKeyDown(hid.KeyboardKeyLeftShift)
	kb.SetKeyDown(hid.KeyboardKeyLeftCtrl)
	m.SetPosition(8, 24, 160, 200) // row 0, col 1
	m.SetDown(hid.MouseButtonRight)
	m.SetUp(hid.MouseButtonRight)
	w.handleMouse(&m, &kb, nil, send)
	m.EndUpdate()
	m.SetDown(hid.MouseButtonMiddle)
	m.SetUp(hid.MouseButtonMiddle)
	w.handleMouse(&m, &kb, nil, send)
	m.EndUpdate()
	kb.SetKeyUp(hid.KeyboardKeyLeftShift)
	kb.SetKeyUp(hid.KeyboardKeyLeftCtrl)
	kb.EndUpdate()
	wantButtons := []ev{
		{"right", "press", "SC", 0, 1},
		{"right", "release", "SC", 0, 1},
		{"middle", "press", "SC", 0, 1},
		{"middle", "release", "SC", 0, 1},
	}
	if len(events) != len(wantButtons) {
		t.Fatalf("button events = %+v, want %+v", events, wantButtons)
	}
	for i := range wantButtons {
		if events[i] != wantButtons[i] {
			t.Fatalf("button event[%d] = %+v, want %+v", i, events[i], wantButtons[i])
		}
	}

	// Direct mouse wheel vertical and horizontal events.
	events = nil
	m.SetPosition(16, 40, 160, 200) // row 1, col 2
	m.SetScroll(1, 1)
	w.handleMouse(&m, &kb, nil, send)
	m.EndUpdate()
	m.SetScroll(-1, -2)
	w.handleMouse(&m, &kb, nil, send)
	m.EndUpdate()
	wantWheel := []ev{
		{"wheel", "up", "", 1, 2},
		{"wheel", "right", "", 1, 2},
		{"wheel", "down", "", 1, 2},
		{"wheel", "down", "", 1, 2},
		{"wheel", "left", "", 1, 2},
	}
	if len(events) != len(wantWheel) {
		t.Fatalf("wheel events = %+v, want %+v", events, wantWheel)
	}
	for i := range wantWheel {
		if events[i] != wantWheel[i] {
			t.Fatalf("wheel event[%d] = %+v, want %+v", i, events[i], wantWheel[i])
		}
	}

	// Navigation touchpad pan zeroes ScrollY/ScrollX yet still emits fractional and reversed scroll events.
	events = nil
	win.Mouse.SetPosition(16, 40, 160, 200) // row 1, col 2
	win.Mouse.SetScroll(0, 0.6)
	win.Touchpad.Push(hid.GestureEvent{
		ID:       1,
		Source:   hid.SourceTouchpad,
		Phase:    hid.GestureBegin,
		Fields:   hid.GesturePan,
		Position: matrix.NewVec2(16, 40),
		Pan:      matrix.NewVec2(0, 24), // +0.6 up
	}, matrix.NewVec2(0, 0.6))
	win.PrepareNavigation()
	if win.Mouse.ScrollY != 0 {
		t.Fatalf("expected PrepareNavigation to consume wheel into Navigation, got ScrollY=%v", win.Mouse.ScrollY)
	}
	w.handleMouse(&win.Mouse, &win.Keyboard, &win.Navigation, send)
	win.Mouse.EndUpdate()
	win.Touchpad.EndUpdate()
	if len(events) != 0 {
		t.Fatalf("expected 0 events for +0.6 fractional pan, got %+v", events)
	}
	win.Mouse.SetScroll(0, 0.6)
	win.Touchpad.Push(hid.GestureEvent{
		ID:       1,
		Source:   hid.SourceTouchpad,
		Phase:    hid.GestureUpdate,
		Fields:   hid.GesturePan,
		Position: matrix.NewVec2(16, 40),
		Pan:      matrix.NewVec2(0, 24), // +0.6 -> 1.2 => 1 wheel/up, rem 0.2
	}, matrix.NewVec2(0, 0.6))
	win.PrepareNavigation()
	w.handleMouse(&win.Mouse, &win.Keyboard, &win.Navigation, send)
	win.Mouse.EndUpdate()
	win.Touchpad.EndUpdate()
	// Direction reversal resets leftover +0.2 before accumulating -1.0 => 1 wheel/down.
	win.Mouse.SetScroll(0, -1.0)
	win.Touchpad.Push(hid.GestureEvent{
		ID:       1,
		Source:   hid.SourceTouchpad,
		Phase:    hid.GestureUpdate,
		Fields:   hid.GesturePan,
		Position: matrix.NewVec2(16, 40),
		Pan:      matrix.NewVec2(0, -40), // -1.0 => 1 wheel/down
	}, matrix.NewVec2(0, -1.0))
	win.PrepareNavigation()
	w.handleMouse(&win.Mouse, &win.Keyboard, &win.Navigation, send)
	win.Mouse.EndUpdate()
	win.Touchpad.EndUpdate()
	wantNav := []ev{
		{"wheel", "up", "", 1, 2},
		{"wheel", "down", "", 1, 2},
	}
	if len(events) != len(wantNav) {
		t.Fatalf("nav scroll events = %+v, want %+v", events, wantNav)
	}
	for i := range wantNav {
		if events[i] != wantNav[i] {
			t.Fatalf("nav scroll event[%d] = %+v, want %+v", i, events[i], wantNav[i])
		}
	}
}

func BenchmarkMouseScrollAccumulator(b *testing.B) {
	w := Workspace{
		metrics: metrics{width: 8, height: 16},
		cols:    120,
		rows:    40,
	}
	m := hid.NewMouse()
	kb := hid.NewKeyboard()
	m.SetPosition(16, 40, 160, 200)
	noop := func(string, string, string, int, int) {}
	b.ResetTimer()
	for i := 0; i < b.N; i++ {
		if i%2 == 0 {
			m.SetScroll(0, 0.4)
		} else {
			m.SetScroll(0, 0.8)
		}
		w.handleMouse(&m, &kb, nil, noop)
		m.EndUpdate()
	}
}
