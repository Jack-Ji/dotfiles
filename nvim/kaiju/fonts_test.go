package inkstone

import (
	"os"
	"strings"
	"testing"

	"golang.org/x/image/font/sfnt"
	"golang.org/x/image/math/fixed"
)

func TestChineseFallback(t *testing.T) {
	t.Setenv("KAIJU_NVIM_FONT", "")
	g := newGrid(scaled(1))
	if len(g.sources) < 2 {
		if os.Getenv("KAIJU_NVIM_CJK_FONT") != "" {
			t.Fatal("configured Chinese font unavailable")
		}
		t.Skip("no system Chinese font")
	}
	name, _ := g.sources[1].Name(nil, sfnt.NameIDPostScript)
	t.Log("fallback", name)
	if strings.HasPrefix(name, "NotoSansMonoCJK") && strings.Contains(os.Getenv("KAIJU_NVIM_CJK_FONT"), "NotoSansCJK-Regular.ttc") && !strings.Contains(strings.ToLower(name), "cjksc") {
		t.Fatal("expected simplified Chinese font")
	}
	for _, scale := range []float32{1, 1.25, 1.5, 2} {
		g.setMetrics(scaled(scale))
		if g.faceFor('a') != g.faces[0] {
			t.Fatal("code font changed")
		}
		for _, r := range "中文工程，校验。简体字" {
			face := g.faceFor(r)
			if face == g.faces[0] {
				t.Fatalf("%c missing", r)
			}
			box, _, _, _, ok := face.Glyph(fixed.P(0, g.baseline), r)
			if !ok || box.Empty() || box.Dx() > g.width*2 {
				t.Fatalf("glyph %c at %v: %v", r, scale, box)
			}
		}
	}
}

func TestSymbolFallback(t *testing.T) {
	t.Setenv("KAIJU_NVIM_FONT", "")
	t.Setenv("KAIJU_NVIM_SYMBOL_FONT", "")
	g := newGrid(scaled(1))
	const symbols = "⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏▸▾▎┃│─╭╮╰╯╱▁█░●○■◆◈★⚠⚡✎✓✗→↳⏱⏳"
	for _, scale := range []float32{1, 1.5} {
		g.setMetrics(scaled(scale))
		for _, r := range symbols {
			face := g.faceFor(r)
			idx := g.glyphs[r]
			if !covers(g.sources[idx], r) {
				t.Fatalf("symbol U+%04X (%c) fell back to font without glyph", r, r)
			}
			box, _, _, _, ok := face.Glyph(fixed.P(0, g.baseline), r)
			if !ok || box.Empty() {
				t.Fatalf("symbol U+%04X (%c) at %v failed to rasterize: ok=%v box=%v", r, r, scale, ok, box)
			}
		}
	}
}

func BenchmarkFontFaceForMixed(b *testing.B) {
	g := newGrid(scaled(1))
	sample := []rune("func handleMouse() { /* 中文注释与符号 */ } ⠋▸●→✓")
	b.ResetTimer()
	for i := 0; i < b.N; i++ {
		_ = g.faceFor(sample[i%len(sample)])
	}
}
