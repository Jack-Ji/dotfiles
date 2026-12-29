//go:build !android

package inkstone

import (
	"os"
	"testing"
	"time"

	"kaijuengine.com/platform/hid"
)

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
