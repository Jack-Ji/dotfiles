package inkstone

import (
	"context"
	"fmt"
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

var symbolProbes = []rune{'⠋', '▸', '▾', '▎', '┃', '│', '─', '╭', '╮', '╰', '╯', '╱', '▁', '█', '░', '●', '✓', '✗', '↳', '⚠', '⚡', '✎', '◈', '⏱', '⏳'}

func symbolFonts() []string {
	switch runtime.GOOS {
	case "windows":
		root := os.Getenv("WINDIR")
		if root == "" {
			root = `C:\Windows`
		}
		dir := filepath.Join(root, "Fonts")
		return []string{filepath.Join(dir, "seguisym.ttf"), filepath.Join(dir, "consola.ttf")}
	case "darwin":
		return []string{"/System/Library/Fonts/Menlo.ttc", "/System/Library/Fonts/Apple Symbols.ttf"}
	default:
		return []string{
			"/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf",
			"/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
			"/usr/share/fonts/truetype/noto/NotoSansSymbols2-Regular.ttf",
			"/usr/share/fonts/truetype/noto/NotoSansSymbols-Regular.ttf",
			"/usr/share/fonts/TTF/DejaVuSansMono.ttf",
			"/usr/share/fonts/TTF/DejaVuSans.ttf",
			"/usr/share/fonts/noto/NotoSansSymbols2-Regular.ttf",
			"/usr/share/fonts/dejavu-sans-mono-fonts/DejaVuSansMono.ttf",
			"/usr/share/fonts/dejavu-sans-fonts/DejaVuSans.ttf",
		}
	}
}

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

func renderable(f *opentype.Font, r rune) bool {
	id, err := f.GlyphIndex(nil, r)
	if err != nil || id == 0 {
		return false
	}
	_, err = f.LoadGlyph(nil, id, fixed.I(16), nil)
	return err == nil
}

func uncoveredProbes(sources []*opentype.Font) []rune {
	var missing []rune
	for _, r := range symbolProbes {
		found := false
		for _, f := range sources {
			if renderable(f, r) {
				found = true
				break
			}
		}
		if !found {
			missing = append(missing, r)
		}
	}
	return missing
}

func fcMatchSymbol(r rune) string {
	ctx, cancel := context.WithTimeout(context.Background(), time.Second)
	defer cancel()
	query := fmt.Sprintf(":charset=%x:scalable=true", r)
	b, err := exec.CommandContext(ctx, "fc-match", "-f", "%{file}", query).Output()
	if err != nil {
		return ""
	}
	return strings.TrimSpace(string(b))
}

func appendSymbolFonts(sources []*opentype.Font, seen map[string]bool) []*opentype.Font {
	if path := os.Getenv("KAIJU_NVIM_SYMBOL_FONT"); path != "" {
		seen[path] = true
		if f := readFont(path, false); f != nil {
			sources = append(sources, f)
		} else {
			slog.Warn("Inkstone cannot load KAIJU_NVIM_SYMBOL_FONT", "path", path)
		}
	}
	addIfHelpful := func(path string) {
		if path == "" || seen[path] {
			return
		}
		seen[path] = true
		missing := uncoveredProbes(sources)
		if len(missing) == 0 {
			return
		}
		f := readFont(path, false)
		if f == nil {
			return
		}
		for _, r := range missing {
			if renderable(f, r) {
				sources = append(sources, f)
				return
			}
		}
	}
	for _, path := range symbolFonts() {
		if len(uncoveredProbes(sources)) == 0 {
			return sources
		}
		addIfHelpful(path)
	}
	if runtime.GOOS != "windows" && runtime.GOOS != "darwin" {
		for _, r := range uncoveredProbes(sources) {
			if len(uncoveredProbes(sources)) == 0 {
				break
			}
			// Re-check in case a previously added font already covered r.
			covered := false
			for _, f := range sources {
				if renderable(f, r) {
					covered = true
					break
				}
			}
			if covered {
				continue
			}
			addIfHelpful(fcMatchSymbol(r))
		}
	}
	return sources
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
	sources := make([]*opentype.Font, 0, 5)
	seen := make(map[string]bool)
	if path := os.Getenv("KAIJU_NVIM_FONT"); path != "" {
		seen[path] = true
		if f := readFont(path, false); f != nil {
			sources = append(sources, f)
		} else {
			slog.Warn("Inkstone cannot load KAIJU_NVIM_FONT", "path", path)
		}
	}
	mono, _ := opentype.Parse(gomono.TTF)
	sources = append(sources, mono)
	cjkAdded := false
	if path := os.Getenv("KAIJU_NVIM_CJK_FONT"); path != "" {
		seen[path] = true
		if f := readFont(path, true); f != nil {
			sources = append(sources, f)
			cjkAdded = true
		} else {
			slog.Warn("Inkstone cannot use KAIJU_NVIM_CJK_FONT for Chinese", "path", path)
		}
	}
	if !cjkAdded && (!covers(sources[0], '中') || !covers(sources[0], '文')) {
		for _, path := range systemFonts() {
			if f := readFont(path, true); f != nil {
				sources = append(sources, f)
				seen[path] = true
				cjkAdded = true
				break
			}
		}
		if !cjkAdded {
			slog.Warn("Inkstone found no usable Chinese font. Set KAIJU_NVIM_CJK_FONT to a local TTF, OTF or TTC file.")
		}
	}
	return appendSymbolFonts(sources, seen)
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
	if g.boldFace != nil {
		g.boldFace.Close()
		g.boldFace = nil
	}
	size := m.size
	if size <= 0 {
		size = float64(m.baseline)
	}
	for _, f := range g.sources {
		face, _ := opentype.NewFace(f, &opentype.FaceOptions{Size: size, DPI: 72, Hinting: font.HintingFull})
		g.faces = append(g.faces, face)
	}
	if g.boldSource != nil {
		g.boldFace, _ = opentype.NewFace(g.boldSource, &opentype.FaceOptions{Size: size, DPI: 72, Hinting: font.HintingFull})
	}
}

// Neovim reserves the following empty cell for a double-width character.
func (g *grid) drawCell(d *font.Drawer, text string, x, y int, wide, bold bool) {
	fauxBold := false
	for _, r := range text {
		d.Face = g.faceFor(r)
		if bold {
			if d.Face == g.faces[0] && g.boldFace != nil && g.boldSource != nil && covers(g.boldSource, r) {
				d.Face = g.boldFace
			} else {
				fauxBold = true
			}
		}
		if wide {
			if adv, ok := d.Face.GlyphAdvance(r); ok {
				x += max(0, (2*g.width-adv.Round())/2)
			}
		}
		break
	}
	d.Dot = fixed.P(x, y)
	d.DrawString(text)
	if fauxBold {
		d.Dot = fixed.P(x+1, y)
		d.DrawString(text)
	}
}
