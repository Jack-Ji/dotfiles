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

func TestWideCursorAndDecorations(t *testing.T) {
	g := newGrid(scaled(1))
	if g.bg.R != 0x1c || g.bg.G != 0x1e || g.bg.B != 0x26 {
		t.Fatalf("expected Inkstone default bg #1c1e26, got #%02x%02x%02x", g.bg.R, g.bg.G, g.bg.B)
	}
	g.redraw(
		[]any{"grid_resize", []any{1, 8, 3}},
		[]any{"hl_attr_define", []any{20, map[string]any{"foreground": 0x1c1e26, "background": 0x8eb2ff}, map[string]any{}, []any{}}},
		[]any{"hl_attr_define", []any{21, map[string]any{"foreground": 0x1c1e26, "background": 0xe5c07b}, map[string]any{}, []any{}}},
		[]any{"hl_attr_define", []any{22, map[string]any{"foreground": 0xd8dee9, "undercurl": true, "special": 0xf7768e}, map[string]any{}, []any{}}},
		[]any{"hl_attr_define", []any{23, map[string]any{"foreground": 0x4fd6be, "underline": true, "bold": true}, map[string]any{}, []any{}}},
		[]any{"hl_attr_define", []any{24, map[string]any{"foreground": 0x9aa5ce, "strikethrough": true}, map[string]any{}, []any{}}},
		[]any{"mode_info_set", []any{true, []any{
			map[string]any{"cursor_shape": "block", "cell_percentage": 100, "attr_id": 20},
			map[string]any{"cursor_shape": "horizontal", "cell_percentage": 20, "attr_id": 21},
		}}},
		[]any{"mode_change", []any{"normal", 0}},
		[]any{"grid_line", []any{1, 0, 0, []any{[]any{"中", 0}, []any{"", 0}, []any{"a", 22}, []any{"b", 23}, []any{"c", 24}}}},
		[]any{"grid_cursor_goto", []any{1, 0, 0}},
		[]any{"flush", []any{}},
	)
	g.paint()
	// Wide block cursor covers BOTH column 0 and continuation column 1.
	px0 := g.pixels.NRGBAAt(0, 0)
	px1 := g.pixels.NRGBAAt(g.width+g.width-1, 0)
	if px0.R != 0x8e || px0.G != 0xb2 || px0.B != 0xff || px1.R != 0x8e || px1.G != 0xb2 || px1.B != 0xff {
		t.Fatalf("expected wide block cursor across both cells, got left=#%02x%02x%02x right=#%02x%02x%02x", px0.R, px0.G, px0.B, px1.R, px1.G, px1.B)
	}
	// Undercurl special color #f7768e appears in cell 2.
	foundCurl := false
	for x := 2 * g.width; x < 3*g.width; x++ {
		for y := g.baseline; y < g.height; y++ {
			p := g.pixels.NRGBAAt(x, y)
			if p.R == 0xf7 && p.G == 0x76 && p.B == 0x8e {
				foundCurl = true
				break
			}
		}
	}
	if !foundCurl {
		t.Fatal("expected red #f7768e undercurl pixels in cell 2")
	}
	// Underline appears in cell 3 (#4fd6be).
	foundUL := false
	for x := 3 * g.width; x < 4*g.width; x++ {
		for y := g.baseline; y < g.height; y++ {
			p := g.pixels.NRGBAAt(x, y)
			if p.R == 0x4f && p.G == 0xd6 && p.B == 0xbe {
				foundUL = true
				break
			}
		}
	}
	if !foundUL {
		t.Fatal("expected teal #4fd6be underline pixels in cell 3")
	}
	// Horizontal bar cursor on wide char spans both cells.
	g.redraw([]any{"mode_change", []any{"operator", 1}}, []any{"flush", []any{}})
	g.paint()
	barPx := g.pixels.NRGBAAt(g.width+g.width-1, g.height-1)
	if barPx.R != 0xe5 || barPx.G != 0xc0 || barPx.B != 0x7b {
		t.Fatalf("expected wide horizontal cursor #e5c07b on 2nd cell, got #%02x%02x%02x", barPx.R, barPx.G, barPx.B)
	}
	// hl_attr_define updating a non-cursor cell style marks that row dirty.
	g.redraw([]any{"grid_cursor_goto", []any{1, 2, 0}}, []any{"flush", []any{}})
	g.paint()
	g.redraw([]any{"hl_attr_define", []any{22, map[string]any{"foreground": 0xd8dee9, "undercurl": true, "special": 0x9ece6a}, map[string]any{}, []any{}}}, []any{"flush", []any{}})
	if !g.dirty[0] {
		t.Fatal("expected row 0 marked dirty when used hl_attr_define changes")
	}
}
