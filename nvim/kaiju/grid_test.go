package inkstone

import "testing"

func BenchmarkGridRedrawPaint(b *testing.B) {
	g := newGrid(scaled(1))
	g.redraw([]any{"grid_resize", []any{1, 120, 40}})
	line := make([]any, 0, 120)
	for i := 0; i < 60; i++ {
		if i%5 == 0 {
			line = append(line, []any{"中", 0})
			line = append(line, []any{"", 0})
		} else {
			line = append(line, []any{"a", 0})
			line = append(line, []any{"b", 0})
		}
	}
	b.ResetTimer()
	for i := 0; i < b.N; i++ {
		g.redraw([]any{"grid_line", []any{1, i % 40, 0, line}})
		_ = g.paint()
	}
}
