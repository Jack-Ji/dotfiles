//go:build !android

package inkstone

import (
	"context"
	"errors"
	"os"
	"testing"
	"time"

	"github.com/godbus/dbus/v5"
	"kaijuengine.com/engine"
	"kaijuengine.com/localization"
	"kaijuengine.com/platform/hid"
	"kaijuengine.com/platform/windowing"
)

func TestLinuxLayoutInput(t *testing.T) {
	exe, err := findNvim()
	if err != nil {
		t.Skip(err)
	}
	w := Workspace{cols: 80, rows: 25, active: true}
	w.Host = &engine.Host{Window: &windowing.Window{Keyboard: hid.NewKeyboard()}, Localization: localization.AmericanEnglish{}}
	if err := w.attach(exe, t.TempDir(), os.Environ(), []string{"--embed", "--clean", "-i", "NONE"}); err != nil {
		t.Fatal(err)
	}
	defer w.client.Close()
	kb := &w.Host.Window.Keyboard
	w.listenKeys(kb)
	kb.CommitText("iSTALE")
	w.unlistenKeys()
	kb.CommitText("iCLOSED")
	w.listenKeys(kb)
	defer w.unlistenKeys()
	w.listenKeys(kb)
	w.IsBlurred = true
	kb.CommitText("iBLURRED")
	w.IsBlurred = false
	kb.SetKeyDownUp(hid.KeyboardKeyI)
	kb.NativeKeyDown(hid.KeyboardKeyA)
	kb.CommitKeysym(0xfe51) // dead acute
	kb.CommitKeysym('e')
	kb.CommitText("中<")
	kb.NativeKeyDown(hid.KeyboardKeySpace)
	kb.CommitKeysym(' ')
	kb.NativeKeyDown(hid.KeyboardKeyLeftCtrl)
	kb.NativeKeyDown(hid.KeyboardKeyH) // remove the single space
	kb.SetKeyUp(hid.KeyboardKeyLeftCtrl)
	kb.NativeKeyDown(hid.KeyboardKeyEscape)
	w.input()
	var line string
	if err := w.client.ExecLua(`vim.wait(1000, function() return vim.api.nvim_get_current_line() == "é中<" and vim.fn.mode() == "n" end)
return vim.api.nvim_get_current_line()`, &line); err != nil || line != "é中<" {
		t.Fatalf("layout text and shortcuts: got %q, err=%v", line, err)
	}
}

func TestIBusInsert(t *testing.T) {
	if os.Getenv("KAIJU_TEST_IBUS") != "1" {
		t.Skip("requires an active Chinese IBus engine with zhongwen mapped to 中文")
	}
	exe, err := findNvim()
	if err != nil {
		t.Fatal(err)
	}
	w := Workspace{cols: 80, rows: 25, ime: openIME()}
	if w.ime == nil {
		t.Fatal("IBus unavailable")
	}
	defer w.closeIME()
	if err := w.attach(exe, t.TempDir(), os.Environ(), []string{"--embed", "--clean", "-i", "NONE", "-n"}); err != nil {
		t.Fatal(err)
	}
	defer w.client.Close()
	wait := func(edit bool, want string) {
		t.Helper()
		var line []byte
		var editing bool
		for range 200 {
			if edit {
				w.readCommits()
			}
			line, err = w.client.CurrentLine()
			if err != nil {
				t.Fatal(err)
			}
			w.grid.Lock()
			editing = w.grid.editing
			w.grid.Unlock()
			if editing == edit && string(line) == want {
				return
			}
			time.Sleep(10 * time.Millisecond)
		}
		t.Fatalf("editing=%v line=%q, want %v %q", editing, line, edit, want)
	}
	typeLetters := func(s string) {
		for _, r := range s {
			w.press(hid.KeyPress{Key: hid.KeyboardKeyA + int(r-'a')}, r)
		}
	}
	typeLetters("i")
	wait(true, "")
	w.ime.focus(true)
	w.ime.cursor(50, 50, 10, 20)
	time.Sleep(100 * time.Millisecond)
	typeLetters("zhongwen")
	w.press(hid.KeyPress{Key: hid.KeyboardKeySpace}, 0)
	wait(true, "中文")
	typeLetters("zh")
	w.press(hid.KeyPress{Key: hid.KeyboardKeyEscape}, 0)
	wait(true, "中文")
	w.press(hid.KeyPress{Key: hid.KeyboardKeyEscape}, 0)
	wait(false, "中文")
	w.imeFocus(false)
	typeLetters("x")
	wait(false, "中")
}

func TestIBusTransientTimeoutKeepsConnection(t *testing.T) {
	calls := 0
	b := &ibusInput{
		alive:  true,
		active: true,
		processFn: func(context.Context, uint32, uint32) (bool, error) {
			calls++
			if calls <= 2 {
				return false, context.DeadlineExceeded
			}
			return true, nil
		},
	}
	if b.key(hid.KeyPress{Key: hid.KeyboardKeyA}, 'a') {
		t.Fatal("1st timeout should fall back to direct input")
	}
	if !b.alive || !b.active || b.timeouts != 1 {
		t.Fatalf("after 1st timeout: alive=%v active=%v timeouts=%d", b.alive, b.active, b.timeouts)
	}
	if b.key(hid.KeyPress{Key: hid.KeyboardKeyB}, 'b') {
		t.Fatal("2nd timeout should fall back to direct input")
	}
	if !b.alive || !b.active || b.timeouts != 2 {
		t.Fatalf("after 2nd timeout: alive=%v active=%v timeouts=%d", b.alive, b.active, b.timeouts)
	}
	if !b.key(hid.KeyPress{Key: hid.KeyboardKeyC}, 'c') {
		t.Fatal("3rd call should succeed and be consumed")
	}
	if !b.alive || !b.active || b.timeouts != 0 {
		t.Fatalf("after success: alive=%v active=%v timeouts=%d", b.alive, b.active, b.timeouts)
	}
}

func TestIBusRepeatedTimeoutsDisconnectAndAutoReconnect(t *testing.T) {
	now := time.Unix(1000, 0)
	connects := 0
	failKeys := true
	b := &ibusInput{
		alive:  true,
		active: true,
		nowFn:  func() time.Time { return now },
		connectFn: func(time.Duration) (*dbus.Conn, dbus.BusObject, chan *dbus.Signal, error) {
			connects++
			return nil, nil, make(chan *dbus.Signal, 1), nil
		},
		processFn: func(context.Context, uint32, uint32) (bool, error) {
			if failKeys {
				return false, context.DeadlineExceeded
			}
			return true, nil
		},
	}
	for range ibusMaxTimeouts {
		b.key(hid.KeyPress{Key: hid.KeyboardKeyA}, 'a')
	}
	if b.alive || b.active {
		t.Fatalf("expected disconnect after %d timeouts: alive=%v active=%v", ibusMaxTimeouts, b.alive, b.active)
	}
	b.focus(true)
	if connects != 0 {
		t.Fatalf("reconnect should respect cooldown, got %d connects", connects)
	}
	now = now.Add(ibusRetryCooldown)
	failKeys = false
	b.focus(true)
	if connects != 1 || !b.alive || !b.active {
		t.Fatalf("expected reconnect after cooldown: connects=%d alive=%v active=%v", connects, b.alive, b.active)
	}
	if !b.key(hid.KeyPress{Key: hid.KeyboardKeyA}, 'a') {
		t.Fatal("expected key to work after reconnect")
	}
}

func TestIBusTransportErrorDisconnectsAndAutoReconnects(t *testing.T) {
	now := time.Unix(2000, 0)
	connects := 0
	b := &ibusInput{
		alive:  true,
		active: true,
		nowFn:  func() time.Time { return now },
		connectFn: func(time.Duration) (*dbus.Conn, dbus.BusObject, chan *dbus.Signal, error) {
			connects++
			return nil, nil, make(chan *dbus.Signal, 1), nil
		},
		processFn: func(context.Context, uint32, uint32) (bool, error) {
			return false, errors.New("EOF")
		},
	}
	if b.key(hid.KeyPress{Key: hid.KeyboardKeyA}, 'a') {
		t.Fatal("transport error should return false")
	}
	if b.alive || b.active {
		t.Fatalf("expected immediate disconnect on EOF: alive=%v active=%v", b.alive, b.active)
	}
	now = now.Add(ibusRetryCooldown - time.Millisecond)
	b.focus(true)
	if connects != 0 {
		t.Fatalf("expected cooldown to suppress reconnect, got %d", connects)
	}
	now = now.Add(time.Millisecond)
	b.focus(true)
	if connects != 1 || !b.alive || !b.active {
		t.Fatalf("expected reconnect after cooldown: connects=%d alive=%v active=%v", connects, b.alive, b.active)
	}
}
