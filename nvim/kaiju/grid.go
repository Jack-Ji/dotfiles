package inkstone

import (
	"image"
	"image/color"
	"image/draw"
	"math"
	"os"
	"strconv"
	"strings"
	"sync"
	"time"

	"golang.org/x/image/font"
	"golang.org/x/image/font/gofont/gomonobold"
	"golang.org/x/image/font/opentype"
)

const defaultFontSize = 13.0

func parseFontSize(raw string) (float64, bool) {
	raw = strings.TrimSpace(raw)
	if raw == "" {
		return defaultFontSize, true
	}
	v, err := strconv.ParseFloat(raw, 64)
	if err != nil || math.IsNaN(v) || math.IsInf(v, 0) || v < 8 || v > 36 {
		return defaultFontSize, false
	}
	return v, true
}

type metrics struct {
	width, height, baseline int
	size                    float64
}

func scaled(scale float32) metrics {
	if scale <= 0 {
		scale = 1
	}
	base, _ := parseFontSize(os.Getenv("KAIJU_NVIM_FONT_SIZE"))
	px := base * float64(scale)
	round := func(n float64) int { return max(1, int(math.Round(n))) }
	w := max(round(px*0.625), int(math.Ceil(px*0.6)))
	h := round(px * 1.3)
	b := round(px)
	return metrics{width: w, height: h, baseline: b, size: px}
}

type cell struct {
	text string
	hl   int
}
type grid struct {
	sync.Mutex
	metrics
	sources          []*opentype.Font
	boldSource       *opentype.Font
	glyphs           map[rune]int
	cols, rows, x, y int
	lines            [][]cell
	dirty            []bool
	styles           map[int]map[string]any
	fg, bg           color.RGBA
	pixels           *image.NRGBA
	faces            []font.Face
	boldFace         font.Face
	ready            bool
	editing          bool
	modes            []cursorStyle
	mode             int
	cursor           cursorStyle
	since            time.Time
	hidden           bool
}

func newGrid(m metrics) *grid {
	boldSrc, _ := opentype.Parse(gomonobold.TTF)
	g := &grid{
		sources:    gridFonts(),
		boldSource: boldSrc,
		glyphs:     make(map[rune]int),
		styles:     make(map[int]map[string]any),
		fg:         color.RGBA{0xd8, 0xde, 0xe9, 255},
		bg:         color.RGBA{0x1c, 0x1e, 0x26, 255},
	}
	g.setMetrics(m)
	return g
}

func (g *grid) setMetrics(m metrics) {
	g.Lock()
	defer g.Unlock()
	g.metrics = m
	g.resizeFonts(m)
	g.markAll()
	g.ready = true
}

func num(v any) int {
	switch n := v.(type) {
	case int64:
		return int(n)
	case uint64:
		return int(n)
	case int:
		return n
	}
	return 0
}

func rgb(v any, d color.RGBA) color.RGBA {
	if v == nil || num(v) < 0 {
		return d
	}
	n := num(v)
	return color.RGBA{byte(n >> 16), byte(n >> 8), byte(n), 255}
}

func (g *grid) markAll() {
	for i := range g.dirty {
		g.dirty[i] = true
	}
}

func (g *grid) redraw(events ...[]any) {
	g.Lock()
	defer g.Unlock()
	for _, e := range events {
		for _, raw := range e[1:] {
			a := raw.([]any)
			switch e[0] {
			case "mode_info_set":
				g.setCursorModes(a)
			case "mode_change":
				g.mode = num(a[1])
				g.resetCursor()
				g.editing = a[0] == "insert" || a[0] == "replace" || a[0] == "vreplace" || a[0] == "terminal" ||
					a[0] == "cmdline_normal" || a[0] == "cmdline_insert" || a[0] == "cmdline_replace"
			case "flush":
				g.ready = true
			case "default_colors_set":
				g.fg = rgb(a[0], g.fg)
				g.bg = rgb(a[1], g.bg)
				g.markAll()
			case "hl_attr_define":
				id := num(a[0])
				g.styles[id], _ = a[1].(map[string]any)
				if id > 0 {
					if id == g.cursor.attrID && g.y < len(g.dirty) {
						g.dirty[g.y] = true
					}
					for ry, line := range g.lines {
						if g.dirty[ry] {
							continue
						}
						for _, c := range line {
							if c.hl == id {
								g.dirty[ry] = true
								break
							}
						}
					}
				}
			case "grid_resize":
				g.cols, g.rows = num(a[1]), num(a[2])
				g.lines = make([][]cell, g.rows)
				g.dirty = make([]bool, g.rows)
				for y := range g.lines {
					g.lines[y] = make([]cell, g.cols)
				}
				g.markAll()
			case "grid_clear":
				for _, l := range g.lines {
					clear(l)
				}
				g.markAll()
			case "grid_cursor_goto":
				if g.y < g.rows {
					g.dirty[g.y] = true
				}
				g.y, g.x = num(a[1]), num(a[2])
				g.resetCursor()
			case "grid_line":
				y, x, id := num(a[1]), num(a[2]), 0
				for _, item := range a[3].([]any) {
					c := item.([]any)
					if len(c) > 1 {
						id = num(c[1])
					}
					repeat := 1
					if len(c) > 2 {
						repeat = num(c[2])
					}
					for range repeat {
						if x < g.cols {
							g.lines[y][x] = cell{c[0].(string), id}
						}
						x++
					}
				}
				g.dirty[y] = true
			case "grid_scroll":
				top, end, left, right, dy := num(a[1]), num(a[2]), num(a[3]), num(a[4]), num(a[5])
				for i := range end - top {
					y := top + i
					if dy < 0 {
						y = end - 1 - i
					}
					dst := g.lines[y][left:right]
					if y+dy >= top && y+dy < end {
						copy(dst, g.lines[y+dy][left:right])
					} else {
						clear(dst)
					}
					g.dirty[y] = true
				}
			}
		}
	}
}

// Only the host thread paints. The RPC reader updates cells independently.
func (g *grid) paint() []image.Rectangle {
	g.Lock()
	defer g.Unlock()
	g.blink(time.Now())
	if !g.ready || g.cols == 0 {
		return nil
	}
	g.ready = false
	cw, ch := g.width, g.height
	bounds := image.Rect(0, 0, g.cols*cw, g.rows*ch)
	if g.pixels == nil || g.pixels.Rect != bounds {
		g.pixels = image.NewNRGBA(bounds)
	}
	var dirty []image.Rectangle
	d := font.Drawer{Dst: g.pixels}
	for y, line := range g.lines {
		if !g.dirty[y] {
			continue
		}
		g.dirty[y] = false
		rect := image.Rect(0, y*ch, bounds.Max.X, (y+1)*ch)
		if n := len(dirty); n > 0 && dirty[n-1].Max.Y == rect.Min.Y {
			dirty[n-1].Max.Y = rect.Max.Y
		} else {
			dirty = append(dirty, rect)
		}
		blockCursorRow := y == g.y && !g.hidden && (g.cursor.shape == "" || g.cursor.shape == "block")
		cursorWide := blockCursorRow && g.x >= 0 && g.x+1 < len(line) && line[g.x+1].text == ""
		for pass := range 2 {
			for x, c := range line {
				s := g.styles[c.hl]
				fg, bg := rgb(s["foreground"], g.fg), rgb(s["background"], g.bg)
				if s["reverse"] == true {
					fg, bg = bg, fg
				}
				isCursorCell := blockCursorRow && x == g.x
				if isCursorCell {
					cfg, cbg, styled := g.cursorColors(fg, bg)
					if styled {
						fg, bg = cfg, cbg
					} else {
						fg, bg = bg, fg
					}
				}
				wide := x+1 < len(line) && line[x+1].text == ""
				if pass == 0 {
					if cursorWide && x == g.x+1 {
						continue
					}
					span := 1
					if isCursorCell && cursorWide {
						span = 2
					}
					draw.Draw(g.pixels, image.Rect(x*cw, y*ch, (x+span)*cw, (y+1)*ch), image.NewUniform(bg), image.Point{}, draw.Src)
				} else {
					if c.text != "" && c.text != " " {
						d.Src = image.NewUniform(fg)
						g.drawCell(&d, c.text, x*cw, y*ch+g.baseline, wide, s["bold"] == true)
					}
					if s != nil {
						g.drawDecorations(s, fg, x, y, wide)
					}
				}
			}
		}
	}
	g.drawBar()
	return dirty
}

func (g *grid) drawDecorations(s map[string]any, fg color.RGBA, x, y int, wide bool) {
	hasUndercurl := s["undercurl"] == true
	hasUnderline := s["underline"] == true || s["underdouble"] == true || s["underdotted"] == true || s["underdashed"] == true
	hasStrike := s["strikethrough"] == true
	if !hasUndercurl && !hasUnderline && !hasStrike {
		return
	}
	cw, ch := g.width, g.height
	x0 := x * cw
	span := 1
	if wide {
		span = 2
	}
	x1 := x0 + span*cw
	dec := rgb(s["special"], fg)
	thick := max(1, int(math.Round(g.size/13.0)))
	if hasUndercurl {
		baseY := min(y*ch+ch-1-thick, y*ch+g.baseline+max(1, (ch-g.baseline)/2))
		wave := [6]int{0, 1, 1, 0, -1, -1}
		for px := x0; px < x1; px++ {
			wy := min(y*ch+ch-thick, max(y*ch, baseY+wave[px%len(wave)]))
			draw.Draw(g.pixels, image.Rect(px, wy, px+1, wy+thick), image.NewUniform(dec), image.Point{}, draw.Src)
		}
	} else if hasUnderline {
		ulY := min(y*ch+ch-thick, y*ch+g.baseline+max(1, (ch-g.baseline)/2))
		if s["underdotted"] == true || s["underdashed"] == true {
			period, on := 2, 1
			if s["underdashed"] == true {
				period, on = 4, 2
			}
			for px := x0; px < x1; px++ {
				if px%period < on {
					draw.Draw(g.pixels, image.Rect(px, ulY, px+1, ulY+thick), image.NewUniform(dec), image.Point{}, draw.Src)
				}
			}
		} else {
			draw.Draw(g.pixels, image.Rect(x0, ulY, x1, ulY+thick), image.NewUniform(dec), image.Point{}, draw.Src)
			if s["underdouble"] == true && ulY-2*thick >= y*ch {
				draw.Draw(g.pixels, image.Rect(x0, ulY-2*thick, x1, ulY-thick), image.NewUniform(dec), image.Point{}, draw.Src)
			}
		}
	}
	if hasStrike {
		stY := max(y*ch, y*ch+g.baseline-max(1, int(math.Round(g.size*0.32))))
		draw.Draw(g.pixels, image.Rect(x0, stY, x1, min(y*ch+ch, stY+thick)), image.NewUniform(dec), image.Point{}, draw.Src)
	}
}
