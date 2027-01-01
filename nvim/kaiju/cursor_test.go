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

func TestCursorModeAttrColor(t *testing.T) {
	g := newGrid(scaled(1))
	g.redraw(
		[]any{"grid_resize", []any{1, 4, 2}},
		[]any{"hl_attr_define", []any{10, map[string]any{"foreground": 0x1c1e26, "background": 0x8eb2ff}, map[string]any{}, []any{}}},
		[]any{"hl_attr_define", []any{11, map[string]any{"foreground": 0x1c1e26, "background": 0x9ece6a}, map[string]any{}, []any{}}},
		[]any{"mode_info_set", []any{true, []any{
			map[string]any{"cursor_shape": "block", "cell_percentage": 100, "attr_id": 10, "blinkwait": 0, "blinkon": 0, "blinkoff": 0},
			map[string]any{"cursor_shape": "vertical", "cell_percentage": 25, "attr_id": 11, "blinkwait": 0, "blinkon": 0, "blinkoff": 0},
		}}},
		[]any{"mode_change", []any{"normal", 0}},
		[]any{"flush", []any{}},
	)
	g.paint()
	px := g.pixels.NRGBAAt(0, 0)
	if px.R != 0x8e || px.G != 0xb2 || px.B != 0xff {
		t.Fatalf("expected normal block cursor #8eb2ff, got #%02x%02x%02x", px.R, px.G, px.B)
	}
	g.redraw([]any{"mode_change", []any{"insert", 1}}, []any{"flush", []any{}})
	g.paint()
	px = g.pixels.NRGBAAt(0, 0)
	if px.R != 0x9e || px.G != 0xce || px.B != 0x6a {
		t.Fatalf("expected insert bar cursor #9ece6a, got #%02x%02x%02x", px.R, px.G, px.B)
	}
	g.redraw(
		[]any{"hl_attr_define", []any{11, map[string]any{"foreground": 0x1c1e26, "background": 0xf7768e}, map[string]any{}, []any{}}},
		[]any{"flush", []any{}},
	)
	if !g.dirty[0] {
		t.Fatal("updating active cursor attr_id should mark cursor row dirty")
	}
	g.paint()
	px = g.pixels.NRGBAAt(0, 0)
	if px.R != 0xf7 || px.G != 0x76 || px.B != 0x8e {
		t.Fatalf("expected repainted cursor #f7768e, got #%02x%02x%02x", px.R, px.G, px.B)
	}
}
