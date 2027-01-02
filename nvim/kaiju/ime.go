package inkstone

import (
	"log/slog"

	"kaijuengine.com/platform/hid"
)

// The OS owns the candidate UI. Only committed text enters the buffer.
type inputMethod interface {
	focus(bool)
	cursor(x, y, width, height int)
	key(hid.KeyPress, rune) bool
	commits() string
	close()
}

func (w *Workspace) imeFocus(active bool) {
	if !active {
		w.shiftTap = hid.KeyBoardKeyInvalid
	}
	if w.ime == nil {
		return
	}
	w.ime.focus(active)
	if !active {
		return
	}
	w.grid.Lock()
	x, y := w.grid.x, w.grid.y
	w.grid.Unlock()
	win := w.Host.Window
	w.ime.cursor(win.X()+x*w.width, win.Y()+w.top+y*w.height, w.width, w.height)
	w.readCommits()
}

func (w *Workspace) readCommits() {
	if s := w.ime.commits(); s != "" {
		w.paste(s)
	}
}

func (w *Workspace) paste(text string) {
	if text == "" {
		return
	}
	if ok, err := w.client.Paste(text, true, -1); err != nil || !ok {
		slog.Warn("Inkstone could not insert text", "error", err)
	}
}

func (w *Workspace) closeIME() {
	if w.ime != nil {
		w.ime.close()
		w.ime = nil
	}
}

func (w *Workspace) Blur() {
	w.keyEvents = w.keyEvents[:0]
	w.resetMouse()
	w.imeFocus(false)
	w.CommonWorkspace.Blur()
}
