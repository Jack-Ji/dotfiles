//go:build !android

package inkstone

import (
	"context"
	"errors"
	"log/slog"
	"os"
	"os/exec"
	"strings"
	"time"

	"github.com/godbus/dbus/v5"
	"kaijuengine.com/platform/hid"
)

const (
	ibusName           = "org.freedesktop.IBus"
	inputPath          = ibusName + ".InputContext."
	capFocus           = uint32(1 << 3)
	release            = uint32(1 << 30)
	ibusKeyTimeout     = 500 * time.Millisecond
	ibusConnectTimeout = 300 * time.Millisecond
	ibusMaxTimeouts    = 3
	ibusRetryCooldown  = 2 * time.Second
)

type ibusInput struct {
	conn        *dbus.Conn
	obj         dbus.BusObject
	events      chan *dbus.Signal
	alive       bool
	active      bool
	timeouts    int
	lastAttempt time.Time
	position    [4]int32
	connectFn   func(time.Duration) (*dbus.Conn, dbus.BusObject, chan *dbus.Signal, error)
	processFn   func(ctx context.Context, sym, state uint32) (bool, error)
	nowFn       func() time.Time
}

func connectIBus(timeout time.Duration) (*dbus.Conn, dbus.BusObject, chan *dbus.Signal, error) {
	ctx, cancel := context.WithTimeout(context.Background(), timeout)
	defer cancel()
	addr := os.Getenv("IBUS_ADDRESS")
	if addr == "" {
		b, err := exec.CommandContext(ctx, "ibus", "address").Output()
		if err != nil {
			return nil, nil, nil, err
		}
		addr = strings.TrimSpace(string(b))
	}
	if !strings.HasPrefix(addr, "unix:") {
		return nil, nil, nil, errors.New("invalid IBus address")
	}
	c, err := dbus.Connect(addr)
	if err != nil {
		return nil, nil, nil, err
	}
	var path dbus.ObjectPath
	if err := c.Object(ibusName, "/org/freedesktop/IBus").CallWithContext(ctx, ibusName+".CreateInputContext", 0, "kaiju-inkstone").Store(&path); err != nil {
		c.Close()
		return nil, nil, nil, err
	}
	obj := c.Object(ibusName, path)
	events := make(chan *dbus.Signal, 64)
	c.Signal(events)
	// Advertise focus only, so IBus draws preedit and lookup windows itself.
	if err := obj.CallWithContext(ctx, inputPath+"SetCapabilities", 0, capFocus).Err; err != nil {
		obj.Call(ibusName+".Service.Destroy", dbus.FlagNoReplyExpected)
		c.Close()
		return nil, nil, nil, err
	}
	return c, obj, events, nil
}

func openIME() inputMethod {
	setting := os.Getenv("KAIJU_NVIM_IME")
	if setting == "off" || setting != "ibus" && os.Getenv("IBUS_ADDRESS") == "" && os.Getenv("XMODIFIERS") != "@im=ibus" && os.Getenv("GTK_IM_MODULE") != "ibus" && os.Getenv("QT_IM_MODULE") != "ibus" {
		return nil
	}
	c, obj, events, err := connectIBus(time.Second)
	if err != nil {
		slog.Warn("Inkstone: cannot connect to IBus", "error", err)
		return nil
	}
	return &ibusInput{conn: c, obj: obj, events: events, alive: true}
}

func (b *ibusInput) now() time.Time {
	if b.nowFn != nil {
		return b.nowFn()
	}
	return time.Now()
}

func (b *ibusInput) callNoReply(method string, args ...any) {
	if b.obj != nil {
		b.obj.Call(method, dbus.FlagNoReplyExpected, args...)
	}
}

func (b *ibusInput) disconnect() {
	b.alive = false
	b.active = false
	b.timeouts = 0
	b.position = [4]int32{}
	if b.conn != nil {
		b.conn.Close()
		b.conn = nil
	}
	b.obj = nil
	b.events = nil
}

func (b *ibusInput) reconnect() bool {
	fn := b.connectFn
	if fn == nil {
		fn = connectIBus
	}
	c, obj, events, err := fn(ibusConnectTimeout)
	if err != nil {
		return false
	}
	b.conn = c
	b.obj = obj
	b.events = events
	b.alive = true
	b.timeouts = 0
	b.position = [4]int32{}
	slog.Info("Inkstone: IBus reconnected")
	return true
}

func (b *ibusInput) close() {
	b.focus(false)
	b.callNoReply(ibusName + ".Service.Destroy")
	b.disconnect()
}

func (b *ibusInput) focus(active bool) {
	if !active {
		if !b.alive || !b.active {
			b.active = false
			return
		}
		b.active = false
		b.position = [4]int32{}
		b.callNoReply(inputPath + "Reset")
		b.callNoReply(inputPath + "FocusOut")
		return
	}
	if !b.alive {
		now := b.now()
		if !b.lastAttempt.IsZero() && now.Sub(b.lastAttempt) < ibusRetryCooldown {
			return
		}
		b.lastAttempt = now
		if !b.reconnect() {
			return
		}
	}
	if b.active {
		return
	}
	b.active = true
	b.position = [4]int32{}
	b.commits()
	b.callNoReply(inputPath + "FocusIn")
}

func (b *ibusInput) cursor(x, y, width, height int) {
	pos := [4]int32{int32(x), int32(y), int32(width), int32(height)}
	if !b.alive || !b.active || pos == b.position {
		return
	}
	b.position = pos
	b.callNoReply(inputPath+"SetCursorLocation", pos[0], pos[1], pos[2], pos[3])
}

func (b *ibusInput) commits() string {
	if !b.alive || b.events == nil {
		return ""
	}
	var text strings.Builder
	for {
		select {
		case s, ok := <-b.events:
			if !ok {
				return text.String()
			}
			if !b.active || b.obj == nil || s.Path != b.obj.Path() || s.Name != inputPath+"CommitText" || len(s.Body) != 1 {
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
	if !b.alive || !b.active || p.Ctrl || p.Alt || p.Meta {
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
	ctx, cancel := context.WithTimeout(context.Background(), ibusKeyTimeout)
	defer cancel()
	var consumed bool
	var err error
	if b.processFn != nil {
		consumed, err = b.processFn(ctx, sym, state)
	} else {
		err = b.obj.CallWithContext(ctx, inputPath+"ProcessKeyEvent", 0, sym, uint32(0), state).Store(&consumed)
	}
	if err != nil {
		if errors.Is(err, context.DeadlineExceeded) {
			b.timeouts++
			if b.timeouts < ibusMaxTimeouts {
				slog.Warn("Inkstone: IBus key timeout, falling back to direct input", "error", err, "timeouts", b.timeouts)
				return false
			}
			slog.Warn("Inkstone: IBus unavailable after repeated timeouts, will auto-reconnect", "error", err, "timeouts", b.timeouts)
			b.disconnect()
			b.lastAttempt = b.now()
			return false
		}
		slog.Warn("Inkstone: IBus unavailable, will auto-reconnect", "error", err)
		b.disconnect()
		b.lastAttempt = b.now()
		return false
	}
	b.timeouts = 0
	b.callNoReply(inputPath+"ProcessKeyEvent", sym, uint32(0), state|release)
	return consumed
}
