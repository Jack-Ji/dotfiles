//go:build !android

package inkstone

import (
	"context"
	"log/slog"
	"os"
	"os/exec"
	"strings"
	"time"

	"github.com/godbus/dbus/v5"
	"kaijuengine.com/platform/hid"
)

const (
	ibusName  = "org.freedesktop.IBus"
	inputPath = ibusName + ".InputContext."
	capFocus  = uint32(1 << 3)
	release   = uint32(1 << 30)
)

type ibusInput struct {
	conn     *dbus.Conn
	obj      dbus.BusObject
	events   chan *dbus.Signal
	active   bool
	position [4]int32
}

func openIME() inputMethod {
	setting := os.Getenv("KAIJU_NVIM_IME")
	if setting == "off" || setting != "ibus" && os.Getenv("IBUS_ADDRESS") == "" && os.Getenv("XMODIFIERS") != "@im=ibus" && os.Getenv("GTK_IM_MODULE") != "ibus" && os.Getenv("QT_IM_MODULE") != "ibus" {
		return nil
	}
	ctx, cancel := context.WithTimeout(context.Background(), time.Second)
	defer cancel()
	addr := os.Getenv("IBUS_ADDRESS")
	if addr == "" {
		b, err := exec.CommandContext(ctx, "ibus", "address").Output()
		if err != nil {
			return nil
		}
		addr = strings.TrimSpace(string(b))
	}
	if !strings.HasPrefix(addr, "unix:") {
		return nil
	}
	c, err := dbus.Connect(addr)
	if err != nil {
		slog.Warn("Inkstone: cannot connect to IBus")
		return nil
	}
	var path dbus.ObjectPath
	if err := c.Object(ibusName, "/org/freedesktop/IBus").CallWithContext(ctx, ibusName+".CreateInputContext", 0, "kaiju-inkstone").Store(&path); err != nil {
		c.Close()
		return nil
	}
	b := &ibusInput{conn: c, obj: c.Object(ibusName, path), events: make(chan *dbus.Signal, 64)}
	c.Signal(b.events)
	// Advertise focus only, so IBus draws preedit and lookup windows itself.
	if b.obj.CallWithContext(ctx, inputPath+"SetCapabilities", 0, capFocus).Err != nil {
		b.close()
		return nil
	}
	return b
}

func (b *ibusInput) close() {
	if b.conn == nil {
		return
	}
	b.focus(false)
	b.obj.Call(ibusName+".Service.Destroy", dbus.FlagNoReplyExpected)
	b.conn.Close()
	b.conn = nil
}

func (b *ibusInput) focus(active bool) {
	if b.conn == nil || b.active == active {
		return
	}
	b.active = active
	b.position = [4]int32{}
	if active {
		b.commits()
		b.obj.Call(inputPath+"FocusIn", dbus.FlagNoReplyExpected)
	} else {
		b.obj.Call(inputPath+"Reset", dbus.FlagNoReplyExpected)
		b.obj.Call(inputPath+"FocusOut", dbus.FlagNoReplyExpected)
	}
}

func (b *ibusInput) cursor(x, y, width, height int) {
	pos := [4]int32{int32(x), int32(y), int32(width), int32(height)}
	if !b.active || pos == b.position {
		return
	}
	b.position = pos
	b.obj.Call(inputPath+"SetCursorLocation", dbus.FlagNoReplyExpected, pos[0], pos[1], pos[2], pos[3])
}

func (b *ibusInput) commits() string {
	var text strings.Builder
	for {
		select {
		case s, ok := <-b.events:
			if !ok {
				return text.String()
			}
			if !b.active || s.Path != b.obj.Path() || s.Name != inputPath+"CommitText" || len(s.Body) != 1 {
				continue
			}
			v, ok := s.Body[0].(dbus.Variant)
			if !ok {
				continue
			}
			fields, _ := v.Value().([]any)
			if len(fields) >= 3 && fields[0] == "IBusText" {
				str, _ := fields[2].(string)
				text.WriteString(str)
			}
		default:
			return text.String()
		}
	}
}

// IBus uses X keysyms. Printable US-layout keysyms equal their ASCII codes.
var keysyms = map[hid.KeyboardKey]uint32{
	hid.KeyboardKeySpace: 0x20, hid.KeyboardKeyReturn: 0xff0d, hid.KeyboardKeyEnter: 0xff0d,
	hid.KeyboardKeyBackspace: 0xff08, hid.KeyboardKeyEscape: 0xff1b, hid.KeyboardKeyDelete: 0xffff,
	hid.KeyboardKeyTab: 0xff09, hid.KeyboardKeyLeft: 0xff51, hid.KeyboardKeyUp: 0xff52,
	hid.KeyboardKeyRight: 0xff53, hid.KeyboardKeyDown: 0xff54, hid.KeyboardKeyPageUp: 0xff55,
	hid.KeyboardKeyPageDown: 0xff56, hid.KeyboardKeyHome: 0xff50, hid.KeyboardKeyEnd: 0xff57,
	hid.KeyboardKeyLeftShift: 0xffe1, hid.KeyboardKeyRightShift: 0xffe2,
}

func (b *ibusInput) key(p hid.KeyPress, r rune) bool {
	if !b.active || p.Ctrl || p.Alt || p.Meta {
		return false
	}
	sym := keysyms[p.Key]
	if sym == 0 {
		if r < 32 || r > 126 {
			return false
		}
		sym = uint32(r)
	}
	var state uint32
	if p.Shift {
		state = 1
	}
	ctx, cancel := context.WithTimeout(context.Background(), 120*time.Millisecond)
	defer cancel()
	var consumed bool
	if err := b.obj.CallWithContext(ctx, inputPath+"ProcessKeyEvent", 0, sym, uint32(0), state).Store(&consumed); err != nil {
		b.close()
		slog.Warn("Inkstone: IBus unavailable, using direct input until next tab activation")
		return false
	}
	b.obj.Call(inputPath+"ProcessKeyEvent", dbus.FlagNoReplyExpected, sym, uint32(0), state|release)
	return consumed
}
