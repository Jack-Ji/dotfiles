package inkstone

import (
	"image"
	"image/color"
	"image/draw"
	"time"
)

type cursorStyle struct {
	shape         string
	percent       int
	attrID        int
	wait, on, off time.Duration
}

func (g *grid) setCursorModes(a []any) {
	g.modes = nil
	if a[0] == true {
		for _, raw := range a[1].([]any) {
			info, _ := raw.(map[string]any)
			shape, _ := info["cursor_shape"].(string)
			ms := func(key string) time.Duration { return time.Duration(num(info[key])) * time.Millisecond }
			g.modes = append(g.modes, cursorStyle{shape, num(info["cell_percentage"]), num(info["attr_id"]), ms("blinkwait"), ms("blinkon"), ms("blinkoff")})
		}
	}
	g.resetCursor()
}

func (g *grid) cursorColors(cellFg, cellBg color.RGBA) (fg, bg color.RGBA, styled bool) {
	if g.cursor.attrID > 0 {
		if cs := g.styles[g.cursor.attrID]; cs != nil && (cs["background"] != nil || cs["foreground"] != nil) {
			cfg, cbg := rgb(cs["foreground"], cellBg), rgb(cs["background"], cellFg)
			if cs["reverse"] == true {
				cfg, cbg = cbg, cfg
			}
			return cfg, cbg, true
		}
	}
	return cellBg, cellFg, false
}

func (g *grid) resetCursor() {
	g.cursor = cursorStyle{}
	if g.mode >= 0 && g.mode < len(g.modes) {
		g.cursor = g.modes[g.mode]
	}
	g.since = time.Now()
	g.hidden = false
	if g.y < len(g.dirty) {
		g.dirty[g.y] = true
	}
}

func (g *grid) blink(now time.Time) {
	c := g.cursor
	elapsed := now.Sub(g.since) - c.wait
	hidden := c.on > 0 && c.off > 0 && elapsed >= 0 && elapsed%(c.on+c.off) < c.off
	if hidden != g.hidden && g.y < len(g.dirty) {
		g.hidden = hidden
		g.dirty[g.y] = true
		g.ready = true
	}
}

func (g *grid) drawBar() {
	if g.hidden || g.x >= g.cols || g.y >= g.rows {
		return
	}
	p := min(100, max(1, g.cursor.percent))
	x, y := g.x*g.width, g.y*g.height
	r := image.Rect(x, y, x+g.width, y+g.height)
	switch g.cursor.shape {
	case "vertical":
		r.Max.X = x + max(1, (g.width*p+50)/100)
	case "horizontal":
		if g.y < len(g.lines) && g.x+1 < len(g.lines[g.y]) && g.lines[g.y][g.x+1].text == "" {
			r.Max.X = x + 2*g.width
		}
		r.Min.Y = r.Max.Y - max(1, (g.height*p+50)/100)
	default:
		return
	}
	barColor := g.fg
	if _, cbg, styled := g.cursorColors(g.fg, g.bg); styled {
		barColor = cbg
	}
	draw.Draw(g.pixels, r, image.NewUniform(barColor), image.Point{}, draw.Src)
}
