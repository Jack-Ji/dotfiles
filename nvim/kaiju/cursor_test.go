package inkstone

import (
	"testing"
	"time"
)

func TestCursorBlink(t *testing.T) {
	g := newGrid(scaled(1))
	g.redraw([]any{"grid_resize", []any{1, 3, 2}}, []any{"mode_info_set", []any{true, []any{map[string]any{"cursor_shape": "vertical", "cell_percentage": 25, "blinkwait": 300, "blinkon": 450, "blinkoff": 450}}}}, []any{"mode_change", []any{"insert", 0}}, []any{"flush", []any{}})
	g.paint()
	if g.pixels.NRGBAAt(0, 0).R != g.fg.R || g.pixels.NRGBAAt(4, 0).R != g.bg.R {
		t.Fatal("expected narrow insert cursor")
	}
	for _, v := range []struct {
		ms     int
		hidden bool
	}{{299, false}, {300, true}, {749, true}, {750, false}, {1200, true}} {
		g.blink(g.since.Add(time.Duration(v.ms) * time.Millisecond))
		if g.hidden != v.hidden {
			t.Fatalf("hidden at %dms: %v", v.ms, g.hidden)
		}
	}
	g.since = time.Now().Add(-500 * time.Millisecond)
	if rects := g.paint(); len(rects) != 1 || rects[0].Dy() != g.height || g.pixels.NRGBAAt(0, 0).R != g.bg.R {
		t.Fatal("blink should restore only the cursor row")
	}
	g.redraw([]any{"grid_cursor_goto", []any{1, 1, 1}}, []any{"flush", []any{}})
	g.paint()
	if g.hidden || g.pixels.NRGBAAt(g.width, g.height).R != g.fg.R {
		t.Fatal("cursor movement should reset blink")
	}
}
