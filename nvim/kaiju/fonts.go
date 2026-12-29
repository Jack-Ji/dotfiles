package inkstone

import (
	"context"
	"log/slog"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
	"time"

	"golang.org/x/image/font"
	"golang.org/x/image/font/gofont/gomono"
	"golang.org/x/image/font/opentype"
	"golang.org/x/image/font/sfnt"
	"golang.org/x/image/math/fixed"
)

func systemFonts() []string {
	switch runtime.GOOS {
	case "windows":
		root := os.Getenv("WINDIR")
		if root == "" {
			root = `C:\Windows`
		}
		dir := filepath.Join(root, "Fonts")
		return []string{filepath.Join(dir, "msyh.ttc"), filepath.Join(dir, "simhei.ttf"), filepath.Join(dir, "simsun.ttc")}
	case "darwin":
		return []string{"/System/Library/Fonts/PingFang.ttc", "/System/Library/Fonts/STHeiti Light.ttc", "/System/Library/Fonts/Supplemental/Songti.ttc"}
	default:
		paths := []string{"/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc", "/usr/share/fonts/google-noto-cjk/NotoSansCJK-Regular.ttc", "/usr/share/fonts/truetype/droid/DroidSansFallbackFull.ttf"}
		if _, err := os.Stat(paths[0]); err != nil {
			ctx, cancel := context.WithTimeout(context.Background(), time.Second)
			defer cancel()
			if b, err := exec.CommandContext(ctx, "fc-match", "-f", "%{file}", "monospace:lang=zh-cn:charset=4e2d").Output(); err == nil && len(b) > 0 {
				paths = append([]string{string(b)}, paths...)
			}
		}
		return paths
	}
}

func covers(f *opentype.Font, r rune) bool {
	id, err := f.GlyphIndex(nil, r)
	return err == nil && id != 0
}

// A TTC may put a Japanese or traditional face first. Prefer simplified
// Chinese regular faces when the collection exposes regional variants.
func readFont(path string, chinese bool) *opentype.Font {
	data, err := os.ReadFile(path)
	if err != nil {
		return nil
	}
	collection, err := opentype.ParseCollection(data)
	if err != nil {
		return nil
	}
	var best *opentype.Font
	score := -1
	for i := range collection.NumFonts() {
		f, err := collection.Font(i)
		if err != nil || chinese && (!covers(f, '中') || !covers(f, '文')) {
			continue
		}
		name, _ := f.Name(nil, sfnt.NameIDPostScript)
		family, _ := f.Name(nil, sfnt.NameIDFamily)
		rank := 0
		if strings.HasSuffix(family, " SC") || strings.Contains(strings.ToLower(name), "sc-") {
			rank += 4
		}
		if strings.Contains(name, "Regular") {
			rank += 2
		}
		if strings.Contains(name, "Mono") {
			rank++
		}
		if rank > score {
			best, score = f, rank
		}
	}
	return best
}

func gridFonts() []*opentype.Font {
	sources := make([]*opentype.Font, 0, 3)
	if path := os.Getenv("KAIJU_NVIM_FONT"); path != "" {
		if f := readFont(path, false); f != nil {
			sources = append(sources, f)
		} else {
			slog.Warn("Inkstone cannot load KAIJU_NVIM_FONT", "path", path)
		}
	}
	mono, _ := opentype.Parse(gomono.TTF)
	sources = append(sources, mono)
	if path := os.Getenv("KAIJU_NVIM_CJK_FONT"); path != "" {
		if f := readFont(path, true); f != nil {
			return append(sources, f)
		}
		slog.Warn("Inkstone cannot use KAIJU_NVIM_CJK_FONT for Chinese", "path", path)
	}
	if covers(sources[0], '中') && covers(sources[0], '文') {
		return sources
	}
	for _, path := range systemFonts() {
		if f := readFont(path, true); f != nil {
			return append(sources, f)
		}
	}
	slog.Warn("Inkstone found no usable Chinese font. Set KAIJU_NVIM_CJK_FONT to a local TTF, OTF or TTC file.")
	return sources
}

func (g *grid) faceFor(r rune) font.Face {
	if index, ok := g.glyphs[r]; ok {
		return g.faces[index]
	}
	for i, f := range g.sources {
		if covers(f, r) {
			g.glyphs[r] = i
			return g.faces[i]
		}
	}
	g.glyphs[r] = 0
	return g.faces[0]
}

func (g *grid) resizeFonts(m metrics) {
	for _, face := range g.faces {
		face.Close()
	}
	g.faces = g.faces[:0]
	size := m.size
	if size <= 0 {
		size = float64(m.baseline)
	}
	for _, f := range g.sources {
		face, _ := opentype.NewFace(f, &opentype.FaceOptions{Size: size, DPI: 72, Hinting: font.HintingFull})
		g.faces = append(g.faces, face)
	}
}

// Neovim reserves the following empty cell for a double-width character.
func (g *grid) drawCell(d *font.Drawer, text string, x, y int, wide bool) {
	for _, r := range text {
		d.Face = g.faceFor(r)
		if wide {
			if adv, ok := d.Face.GlyphAdvance(r); ok {
				x += max(0, (2*g.width-adv.Round())/2)
			}
		}
		break
	}
	d.Dot = fixed.P(x, y)
	d.DrawString(text)
}
