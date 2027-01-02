package inkstone

import (
	"fmt"
	"log/slog"
	"os"
	"path/filepath"
	"runtime"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"github.com/neovim/go-client/nvim"
	"kaijuengine.com/editor"
	"kaijuengine.com/editor/editor_plugin"
	"kaijuengine.com/editor/editor_workspace"
	"kaijuengine.com/editor/editor_workspace/common_workspace"
	"kaijuengine.com/editor/editor_workspace_registry"
	"kaijuengine.com/engine/systems/events"
	"kaijuengine.com/engine/ui"
	"kaijuengine.com/platform/hid"
	"kaijuengine.com/platform/windowing"
	"kaijuengine.com/rendering"
	"kaijuengine.com/rendering/textures"
)

const (
	pluginKey     = "github.com/jack-ji/dotfiles/nvim/kaiju"
	inputYieldTTL = 5 * time.Second
)

type Plugin struct{}

func init() {
	editor.RegisterPlugin(pluginKey, &Plugin{})
	editor_workspace_registry.Register(&Workspace{})
}

func (*Plugin) Launch(editor_plugin.EditorInterface) error { return nil }

type Workspace struct {
	common_workspace.CommonWorkspace
	ime       inputMethod
	shiftTap  hid.KeyboardKey
	keyEvents []keyEvent
	stopKeys  func()
	metrics
	ed              editor_workspace.WorkspaceEditorInterface
	client          *nvim.Nvim
	grid            *grid
	tex             *rendering.Texture
	view            *ui.Image
	cols, rows, top int
	changed, exited *atomic.Bool
	dirtyMu         sync.Mutex
	dirtyFiles      []string
	active          bool
	mouse           mouseTrack
	onCloseID       events.Id
	projectRoot     string
	defaultFile     string
	nvimExe         string
	editorExe       string
	closingDepth    atomic.Int32
	yieldInputUntil atomic.Int64
	rebootPending   atomic.Bool
	rebootArmedAt   atomic.Int64
	requestCloseFn  func()
	launchRebootFn  func(nvimExe string, waitPID int, editorExe, projectRoot, workDir string) error
}

func (*Workspace) ID() string { return "inkstone" }

func (*Workspace) DisplayName() string { return "Inkstone" }

func (*Workspace) IsRequired() bool { return false }

func (*Workspace) Hotkeys() []common_workspace.HotKey { return nil }

func (w *Workspace) IsFocusedOnInput() bool {
	if !w.active || w.IsBlurred || w.client == nil {
		return false
	}
	if w.closingDepth.Load() > 0 {
		return false
	}
	if until := w.yieldInputUntil.Load(); until > 0 && time.Now().UnixNano() < until {
		return false
	}
	return true
}

func (w *Workspace) PrepareForClose() func() {
	var prev func()
	if w.Host != nil {
		prev = w.CommonWorkspace.PrepareForClose()
	}
	w.closingDepth.Add(1)
	return func() {
		if w.closingDepth.Add(-1) < 0 {
			w.closingDepth.Store(0)
		}
		if w.rebootPending.Load() && (w.Host == nil || !w.Host.Closing) {
			w.rebootPending.Store(false)
		}
		if prev != nil {
			prev()
		}
	}
}

func (w *Workspace) Initialize(ed editor_workspace.WorkspaceEditorInterface) error {
	w.ed = ed
	w.Host = ed.Host()
	if w.Host != nil {
		w.onCloseID = w.Host.OnClose.Add(w.onHostClose)
	}
	w.UiMan.Init(w.Host)
	w.UiMan.Suspend()
	return nil
}

func (w *Workspace) dimensions() (int, int) {
	win := w.Host.Window
	m := scaled(win.UIScale())
	if m != w.metrics {
		w.metrics = m
		if w.grid != nil {
			w.grid.setMetrics(m)
		}
	}
	w.top = int(win.ScalePixels(common_workspace.MenuBarHeight))
	if w.view != nil {
		w.view.Base().Layout().SetOffset(0, float32(w.top))
	}
	cw, ch := m.width, m.height
	return max(12, win.Width()/cw), max(3, (win.Height()-w.top-int(win.ScalePixels(common_workspace.StatusBarHeight)))/ch)
}

func (w *Workspace) start() error {
	fs := w.ed.ProjectFileSystem()
	if fs == nil || !fs.IsValid() {
		return fmt.Errorf("open a Kaiju project first")
	}
	root, err := filepath.Abs(fs.Name())
	if err != nil {
		return err
	}
	exe, err := findNvim()
	if err != nil {
		return err
	}
	editorPath, err := os.Executable()
	if err != nil {
		return err
	}
	w.editorExe = cleanExecutablePath(editorPath)
	env := append(childEnv(exe), "KAIJU_EDITOR="+editorPath, "KAIJU_PROJECT="+root, "KAIJU_MCP_TOKEN=")
	w.defaultFile = ""
	if fs.Exists("src/game.go") {
		w.defaultFile = "src/game.go"
	}
	args := []string{"--embed"}
	if raw := os.Getenv("KAIJU_NVIM_FONT_SIZE"); raw != "" {
		if _, ok := parseFontSize(raw); !ok {
			slog.Warn("Inkstone invalid KAIJU_NVIM_FONT_SIZE, using default", "value", raw)
		}
	}
	w.cols, w.rows = w.dimensions()
	return w.attach(exe, root, env, args)
}

func (w *Workspace) attach(exe, root string, env, args []string) error {
	v, err := nvim.NewChildProcess(nvim.ChildProcessCommand(exe), nvim.ChildProcessArgs(args...), nvim.ChildProcessDir(root), nvim.ChildProcessEnv(env), nvim.ChildProcessServe(false))
	if err != nil {
		return err
	}
	if w.metrics.width == 0 {
		w.metrics = scaled(1)
	}
	w.projectRoot = root
	w.nvimExe = exe
	w.grid = newGrid(w.metrics)
	changed, exited := new(atomic.Bool), new(atomic.Bool)
	w.changed, w.exited = changed, exited
	if err = v.RegisterHandler("redraw", w.grid.redraw); err == nil {
		err = v.RegisterHandler("inkstone_changed", func(raw any) {
			switch val := raw.(type) {
			case bool:
				changed.Store(val)
				w.dirtyMu.Lock()
				if val {
					w.dirtyFiles = []string{"Inkstone buffers"}
				} else {
					w.dirtyFiles = nil
				}
				w.dirtyMu.Unlock()
			case []any:
				files := make([]string, 0, len(val))
				for _, item := range val {
					if s, ok := item.(string); ok && s != "" {
						files = append(files, s)
					}
				}
				w.dirtyMu.Lock()
				w.dirtyFiles = files
				w.dirtyMu.Unlock()
				changed.Store(len(files) > 0)
			}
		})
	}
	if err == nil {
		err = v.RegisterHandler("inkstone_yield_input", func(active bool) (bool, error) {
			if active {
				w.yieldInputUntil.Store(time.Now().Add(inputYieldTTL).UnixNano())
			} else {
				w.yieldInputUntil.Store(0)
			}
			return true, nil
		})
	}
	if err == nil {
		err = v.RegisterHandler("inkstone_reboot", w.handleReboot)
	}
	if err != nil {
		v.Close()
		return err
	}
	go func() { v.Serve(); exited.Store(true) }()
	if err = v.AttachUI(w.cols, w.rows, map[string]any{"rgb": true, "ext_linegrid": true}); err == nil {
		err = v.ExecLua(`local channel, root, default_file = ...
 vim.g.inkstone_kaiju_embedded = true
 local host = package.loaded["inkstone.kaiju_host"]
 if type(host) ~= "table" then
   host = {}
   package.loaded["inkstone.kaiju_host"] = host
 end
 host.channel = channel
 if vim.fn.has("macunix")==1 then
   for _,mode in ipairs({"n","i","x"}) do
     if vim.fn.maparg("<D-s>",mode)=="" then
       vim.keymap.set(mode,"<D-s>","<Cmd>update<CR>",{silent=true})
     end
     if vim.fn.maparg("<D-v>",mode)=="" then
       vim.keymap.set(mode,"<D-v>",function() vim.api.nvim_paste(vim.fn.getreg("+"),true,-1) end)
     end
   end
 end
 local ok_k, k = pcall(require, "inkstone.plugins.kaiju")
 local restored = false
 if ok_k and type(k) == "table" then
   if k.enable_embedded then k.enable_embedded() end
   if k.restore_embedded_session then restored = k.restore_embedded_session(root) == true end
 end
 if not restored and default_file ~= "" and vim.api.nvim_buf_get_name(0) == "" and not vim.bo.modified then
   pcall(vim.cmd.edit, default_file)
 end
 local function report()
   local names = {}
   for _, info in ipairs(vim.fn.getbufinfo({buflisted=1, bufmodified=1})) do
     local b = info.bufnr
     if vim.api.nvim_buf_is_valid(b) and vim.bo[b].buftype == "" then
       names[#names + 1] = info.name ~= "" and vim.fn.fnamemodify(info.name, ":t") or "[No Name]"
     end
   end
   vim.rpcnotify(channel,"inkstone_changed",names)
 end
 vim.api.nvim_create_autocmd({"BufUnload","BufDelete","BufWipeout","BufWritePost","TextChanged","TextChangedI"}, {callback=vim.schedule_wrap(report)})
 vim.api.nvim_create_autocmd("OptionSet", {pattern="modified", callback=vim.schedule_wrap(report)})
 report()`, nil, v.ChannelID(), root, w.defaultFile)
	}
	if err != nil {
		v.Close()
		return err
	}
	w.client = v
	return nil
}

// Settings can change while the Inkstone tab is hidden. Keep the key off the
// command line and out of the environment inherited by language servers.
func syncMCP(v *nvim.Nvim, port int32, token string) error {
	return v.ExecLua(`local port, token, channel = ...
 local host = package.loaded["inkstone.kaiju_host"]
 if type(host) ~= "table" then
   host = {}
   package.loaded["inkstone.kaiju_host"] = host
 end
 host.token = token
 if type(channel) == "number" and channel > 0 then
   host.channel = channel
 end
 vim.env.KAIJU_MCP_PORT = port
 local k = package.loaded["inkstone.plugins.kaiju"]
 if k and k.refresh then k.refresh() end`, nil, strconv.Itoa(int(port)), token, v.ChannelID())
}

func (w *Workspace) Open() {
	w.active = true
	w.closingDepth.Store(0)
	w.yieldInputUntil.Store(0)
	w.shiftTap = hid.KeyBoardKeyInvalid
	if w.ime == nil {
		w.ime = openIME()
	}
	w.UiMan.EnableUpdate()
	if w.rebootPending.Load() && w.closingDepth.Load() == 0 && !w.IsBlurred && (w.Host == nil || !w.Host.Closing) {
		if armedAt := w.rebootArmedAt.Load(); armedAt > 0 && time.Since(time.Unix(0, armedAt)) > rebootCancelGrace {
			w.rebootPending.Store(false)
		}
	}
	if w.client == nil {
		if err := w.start(); err != nil {
			slog.Error("Inkstone startup failed", "error", err)
			return
		}
	}
	if runtime.GOOS == "linux" {
		w.listenKeys(&w.Host.Window.Keyboard)
	}
	m := w.ed.Settings().MCP
	token := ""
	if m.Enabled {
		token = m.APIKey
	}
	if err := syncMCP(w.client, m.Port, token); err != nil {
		slog.Warn("Inkstone MCP refresh failed", "error", err)
	}
	if w.view != nil {
		w.view.Base().Entity().Activate()
	}
}

func (w *Workspace) Close() {
	w.unlistenKeys()
	w.active = false
	w.yieldInputUntil.Store(0)
	w.resetMouse()
	w.closeIME()
	if w.view != nil {
		w.view.Base().Entity().Deactivate()
	}
	w.UiMan.Suspend()
}

func (w *Workspace) shutdownClient() {
	w.unlistenKeys()
	w.closeIME()
	v, exited, root := w.client, w.exited, w.projectRoot
	w.client = nil
	if v == nil {
		return
	}
	if exited == nil || !exited.Load() {
		done := make(chan struct{})
		go func() {
			defer close(done)
			_ = v.ExecLua(`local root = ...
 local k = package.loaded["inkstone.plugins.kaiju"]
 if type(k) == "table" and type(k.prepare_host_shutdown) == "function" then
   pcall(k.prepare_host_shutdown, root)
 end
 vim.schedule(function() pcall(vim.cmd, "qa!") end)`, nil, root)
			deadline := time.Now().Add(1500 * time.Millisecond)
			for exited != nil && !exited.Load() && time.Now().Before(deadline) {
				time.Sleep(15 * time.Millisecond)
			}
		}()
		select {
		case <-done:
		case <-time.After(2 * time.Second):
		}
	}
	_ = v.Close()
}

func (w *Workspace) Shutdown() {
	if w.Host != nil && w.onCloseID != 0 {
		w.Host.OnClose.Remove(w.onCloseID)
		w.onCloseID = 0
	}
	w.shutdownClient()
	w.UiMan.Shutdown()
	if w.tex != nil {
		w.Host.TextureCache().ForceRemoveTexture(w.tex.Key, textures.TextureFilterNearest)
	}
	*w = Workspace{}
}

func (w *Workspace) UnsavedChanges() []editor_workspace.PendingChange {
	if w.client == nil || w.exited.Load() {
		return nil
	}
	w.dirtyMu.Lock()
	files := append([]string(nil), w.dirtyFiles...)
	w.dirtyMu.Unlock()
	if len(files) == 0 {
		return nil
	}
	v := w.client
	label := strings.Join(files, ", ")
	return []editor_workspace.PendingChange{{Name: label, Save: func(done func(error)) {
		if err := v.Command("wall"); err != nil {
			done(err)
			return
		}
		var unnamed int
		if err := v.ExecLua(`local n = 0
for _, info in ipairs(vim.fn.getbufinfo({buflisted=1, bufmodified=1})) do
  if vim.api.nvim_buf_is_valid(info.bufnr) and vim.bo[info.bufnr].buftype == "" and info.name == "" then
    n = n + 1
  end
end
return n`, &unnamed); err != nil {
			done(err)
			return
		}
		if unnamed > 0 {
			done(fmt.Errorf("%d unnamed buffer(s) still have unsaved changes", unnamed))
			return
		}
		done(nil)
	}}}
}

func (w *Workspace) Update(float64) {
	if w.rebootPending.Load() && w.closingDepth.Load() == 0 && !w.IsBlurred && (w.Host == nil || !w.Host.Closing) {
		if armedAt := w.rebootArmedAt.Load(); armedAt > 0 && time.Since(time.Unix(0, armedAt)) > rebootCancelGrace {
			w.rebootPending.Store(false)
		}
	}
	if w.client == nil {
		return
	}
	if w.exited.Load() {
		w.unlistenKeys()
		w.closeIME()
		go w.client.Close()
		w.client = nil
		if w.view != nil {
			w.view.Base().Entity().Deactivate()
		}
		slog.Info("Neovim exited. Reopen Inkstone to restart.")
		return
	}
	cols, rows := w.dimensions()
	if cols != w.cols || rows != w.rows {
		w.cols, w.rows = cols, rows
		if err := w.client.TryResizeUI(cols, rows); err != nil {
			slog.Warn("Neovim resize", "error", err)
		}
	}
	if !w.IsBlurred && !ui.AnyInputFocused() && w.Host.Window.IsFocused() {
		w.input()
	} else {
		w.keyEvents = w.keyEvents[:0]
		w.imeFocus(false)
	}
	if err := w.draw(); err != nil {
		slog.Error("Inkstone texture", "error", err)
	}
}

func (w *Workspace) draw() error {
	dirty := w.grid.paint()
	if len(dirty) == 0 {
		return nil
	}
	img := w.grid.pixels
	width, height := img.Rect.Dx(), img.Rect.Dy()
	if w.tex != nil && width == w.tex.Width && height == w.tex.Height {
		return w.tex.WriteRegions(w.Host.Window.GpuInstance.PrimaryDevice(), img, dirty)
	}
	cache := w.Host.TextureCache()
	t, err := cache.InsertRawTexture(textures.GenerateUniqueTextureKey, append([]byte(nil), img.Pix...), width, height, textures.TextureFilterNearest)
	if err != nil {
		return err
	}
	if w.view == nil {
		w.view = w.UiMan.Add().ToImage()
		w.view.Init(t)
		panel := w.view.Base().ToPanel()
		panel.DontFitContent()
		panel.SetSortKey(-1)
	} else {
		w.view.SetTexture(t)
		cache.ForceRemoveTexture(w.tex.Key, textures.TextureFilterNearest)
	}
	w.tex = t
	l := w.view.Base().Layout()
	l.Scale(float32(width), float32(height))
	l.SetOffset(0, float32(w.top))
	return nil
}

var special = map[hid.KeyboardKey]string{
	hid.KeyboardKeyReturn:    "CR",
	hid.KeyboardKeyEnter:     "CR",
	hid.KeyboardKeyEscape:    "Esc",
	hid.KeyboardKeyTab:       "Tab",
	hid.KeyboardKeyBackspace: "BS",
	hid.KeyboardKeyDelete:    "Del",
	hid.KeyboardKeyUp:        "Up",
	hid.KeyboardKeyDown:      "Down",
	hid.KeyboardKeyLeft:      "Left",
	hid.KeyboardKeyRight:     "Right",
	hid.KeyboardKeyHome:      "Home",
	hid.KeyboardKeyEnd:       "End",
	hid.KeyboardKeyPageUp:    "PageUp",
	hid.KeyboardKeyPageDown:  "PageDown",
	hid.KeyboardKeySpace:     "Space",
}

type keyEvent struct {
	press hid.KeyPress
	text  rune
}

// Linux XKB commits can arrive without a HID key (or after a dead key).
// Preserve their order with shortcuts, deferring all RPCs to Update.
func (w *Workspace) listenKeys(kb *hid.Keyboard) {
	if w.stopKeys != nil {
		return
	}
	id := kb.AddTextKeyCallback(func(key int, state hid.KeyState) {
		if (state != hid.KeyStateDown && state != hid.KeyStatePressedAndReleased) || !w.IsFocusedOnInput() {
			return
		}
		// XKB commits printable keys (including Space), except Ctrl chords.
		shift := key == hid.KeyboardKeyLeftShift || key == hid.KeyboardKeyRightShift
		functionKey := key >= hid.KeyboardKeyF1 && key <= hid.KeyboardKeyF12
		if kb.NativeText() && !kb.HasCtrl() && !shift && !functionKey && (special[key] == "" || key == hid.KeyboardKeySpace) {
			return
		}
		p := hid.KeyPress{Key: key, Shift: kb.HasShift(), Ctrl: kb.HasCtrl(), Alt: kb.HasAlt(), Meta: kb.HasMeta()}
		w.keyEvents = append(w.keyEvents, keyEvent{press: p})
	}, func(text string) {
		if !w.IsFocusedOnInput() {
			return
		}
		p := hid.KeyPress{Key: hid.KeyBoardKeyInvalid, Shift: kb.HasShift(), Alt: kb.HasAlt(), Meta: kb.HasMeta()}
		for _, r := range text {
			w.keyEvents = append(w.keyEvents, keyEvent{press: p, text: r})
		}
	})
	w.stopKeys = func() { kb.RemoveKeyCallback(id) }
}

func (w *Workspace) unlistenKeys() {
	if w.stopKeys != nil {
		w.stopKeys()
		w.stopKeys = nil
	}
	w.keyEvents = nil
}

func (w *Workspace) input() {
	win := w.Host.Window
	kb := &win.Keyboard
	w.grid.Lock()
	editing := w.grid.editing
	w.grid.Unlock()
	w.imeFocus(editing)
	if w.stopKeys == nil {
		for _, p := range kb.KeyPresses() {
			w.keyEvents = append(w.keyEvents, keyEvent{press: p})
		}
	}
	for _, event := range w.keyEvents {
		p := event.press
		if p.Key == hid.KeyboardKeyLeftShift || p.Key == hid.KeyboardKeyRightShift {
			if editing {
				w.shiftTap = p.Key
			}
			continue
		}
		w.shiftTap = hid.KeyBoardKeyInvalid
		if event.text != 0 {
			w.press(p, event.text)
			continue
		}
		if p.Key == hid.KeyboardKeyV && p.Ctrl && p.Shift && !p.Alt && !p.Meta {
			w.paste(win.ClipboardContents())
			continue
		}
		var modifiers hid.Keyboard
		if p.Shift {
			modifiers.SetKeyDown(hid.KeyboardKeyLeftShift)
		}
		r := w.Host.Localization.KeyToRune(&modifiers, p.Key)
		w.press(p, r)
	}
	w.keyEvents = w.keyEvents[:0]
	// Only forward a standalone Shift tap to the input method. Shifted
	// punctuation and capital letters must not toggle the engine.
	if w.shiftTap != hid.KeyBoardKeyInvalid && kb.KeyUp(w.shiftTap) {
		if editing && w.ime != nil {
			w.ime.key(hid.KeyPress{Key: w.shiftTap}, 0)
			w.readCommits()
		}
		w.shiftTap = hid.KeyBoardKeyInvalid
	}
	w.handleMouse(&win.Mouse, kb, &win.Navigation, func(b, a, mod string, row, col int) {
		if err := w.client.InputMouse(b, a, mod, 0, row, col); err != nil {
			slog.Warn("Neovim mouse", "error", err)
		}
	})
}

type mouseTrack struct {
	down    [3]bool
	row     [3]int
	col     [3]int
	scrollX float32
	scrollY float32
}

var mouseButtons = [3]struct {
	id   int
	name string
}{
	{hid.MouseButtonLeft, "left"},
	{hid.MouseButtonMiddle, "middle"},
	{hid.MouseButtonRight, "right"},
}

func mouseModifiers(kb *hid.Keyboard) string {
	if kb == nil {
		return ""
	}
	mod := ""
	if kb.HasShift() {
		mod += "S"
	}
	if kb.HasCtrl() {
		mod += "C"
	}
	if kb.HasAlt() {
		mod += "A"
	}
	if kb.HasMeta() {
		mod += "D"
	}
	return mod
}

func clampCell(x, y, cw, ch, cols, rows int) (row, col int, inside bool) {
	inside = x >= 0 && y >= 0 && x < cols*cw && y < rows*ch
	col = min(max(x/cw, 0), cols-1)
	row = min(max(y/ch, 0), rows-1)
	return row, col, inside
}

func (w *Workspace) handleMouse(m *hid.Mouse, kb *hid.Keyboard, nav *windowing.Navigation, send func(button, action, mod string, row, col int)) {
	cw, ch := w.width, w.height
	if cw <= 0 || ch <= 0 || w.cols <= 0 || w.rows <= 0 {
		return
	}
	x, y := int(m.SX), int(m.SY)-w.top
	row, col, inside := clampCell(x, y, cw, ch, w.cols, w.rows)
	mod := mouseModifiers(kb)

	for i, b := range mouseButtons {
		if inside && m.Pressed(b.id) {
			send(b.name, "press", mod, row, col)
			w.mouse.down[i] = true
			w.mouse.row[i] = row
			w.mouse.col[i] = col
		} else if w.mouse.down[i] && m.Held(b.id) && (row != w.mouse.row[i] || col != w.mouse.col[i]) {
			send(b.name, "drag", mod, row, col)
			w.mouse.row[i] = row
			w.mouse.col[i] = col
		}
		if w.mouse.down[i] && (m.Released(b.id) || (!m.Pressed(b.id) && !m.Held(b.id))) {
			send(b.name, "release", mod, row, col)
			w.mouse.down[i] = false
		}
	}

	srow, scol := row, col
	var dx, dy float32
	if inside {
		dx += m.ScrollX
		dy += m.ScrollY
	}
	if nav != nil {
		if g, ok := nav.Take(w, inside); ok {
			if !inside {
				srow, scol, _ = clampCell(int(g.Anchor[0]), int(g.Anchor[1])-w.top, cw, ch, w.cols, w.rows)
			}
			dy += float32(g.Pan[1]) / 40.0
			dx += -float32(g.Pan[0]) / 40.0
		}
	}
	if dy != 0 {
		if (dy > 0 && w.mouse.scrollY < 0) || (dy < 0 && w.mouse.scrollY > 0) {
			w.mouse.scrollY = 0
		}
		w.mouse.scrollY += dy
	}
	if dx != 0 {
		if (dx > 0 && w.mouse.scrollX < 0) || (dx < 0 && w.mouse.scrollX > 0) {
			w.mouse.scrollX = 0
		}
		w.mouse.scrollX += dx
	}
	for steps := 0; steps < 8; steps++ {
		if w.mouse.scrollY >= 1 {
			send("wheel", "up", mod, srow, scol)
			w.mouse.scrollY -= 1
		} else if w.mouse.scrollY <= -1 {
			send("wheel", "down", mod, srow, scol)
			w.mouse.scrollY += 1
		} else {
			break
		}
	}
	for steps := 0; steps < 8; steps++ {
		if w.mouse.scrollX >= 1 {
			send("wheel", "right", mod, srow, scol)
			w.mouse.scrollX -= 1
		} else if w.mouse.scrollX <= -1 {
			send("wheel", "left", mod, srow, scol)
			w.mouse.scrollX += 1
		} else {
			break
		}
	}
}

func (w *Workspace) resetMouse() {
	if w.client != nil && (w.exited == nil || !w.exited.Load()) {
		for i, b := range mouseButtons {
			if w.mouse.down[i] {
				if err := w.client.InputMouse(b.name, "release", "", 0, w.mouse.row[i], w.mouse.col[i]); err != nil {
					slog.Warn("Neovim mouse release", "error", err)
				}
			}
		}
	}
	w.mouse = mouseTrack{}
}

func (w *Workspace) press(p hid.KeyPress, r rune) {
	if w.ime != nil {
		consumed := w.ime.key(p, r)
		w.readCommits()
		if consumed {
			return
		}
	}
	keys := keyNotation(p, r)
	if keys == "" {
		return
	}
	if _, err := w.client.Input(keys); err != nil {
		slog.Warn("Neovim input", "error", err)
	}
}

func keyNotation(p hid.KeyPress, r rune) string {
	name := special[p.Key]
	if p.Key >= hid.KeyboardKeyF1 && p.Key <= hid.KeyboardKeyF12 {
		name = fmt.Sprintf("F%d", p.Key-hid.KeyboardKeyF1+1)
	}
	mod := ""
	if name == "" {
		if r < 32 {
			return ""
		}
		if r == '<' {
			name = "lt"
		} else if !p.Ctrl && !p.Alt && !p.Meta {
			return string(r)
		} else {
			name = string(r)
		}
	} else if p.Shift {
		mod += "S-"
	}
	if p.Ctrl {
		mod += "C-"
	}
	if p.Alt {
		mod += "M-"
	}
	if p.Meta {
		mod += "D-"
	}
	return "<" + mod + name + ">"
}
