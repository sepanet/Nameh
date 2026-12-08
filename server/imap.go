package main

import (
	"bufio"
	"crypto/tls"
	"errors"
	"fmt"
	"io"
	"log"
	"mime"
	"net"
	"net/mail"
	"regexp"
	"strconv"
	"strings"
	"sync"
	"time"
)

// Hub runs one watcher per (device, account).
type Hub struct {
	store *Store
	apns  *APNs

	mu       sync.Mutex
	watchers map[string][]chan struct{} // device token → stop channels
}

func NewHub(store *Store, apns *APNs) *Hub {
	return &Hub{store: store, apns: apns, watchers: map[string][]chan struct{}{}}
}

func (h *Hub) StartAll() {
	for _, d := range h.store.All() {
		h.Restart(d.Token)
	}
}

func (h *Hub) Count() int {
	h.mu.Lock()
	defer h.mu.Unlock()
	n := 0
	for _, w := range h.watchers {
		n += len(w)
	}
	return n
}

func (h *Hub) Stop(token string) {
	h.mu.Lock()
	defer h.mu.Unlock()
	for _, c := range h.watchers[token] {
		close(c)
	}
	delete(h.watchers, token)
}

func (h *Hub) Restart(token string) {
	h.Stop(token)
	d, ok := h.store.Get(token)
	if !ok {
		return
	}
	h.mu.Lock()
	defer h.mu.Unlock()
	for _, acc := range d.Accounts {
		stop := make(chan struct{})
		h.watchers[token] = append(h.watchers[token], stop)
		go h.watch(d, acc, stop)
	}
}

// watch keeps an IDLE connection open and pushes every new message; reconnects with backoff.
func (h *Hub) watch(d Device, acc Account, stop chan struct{}) {
	failures := 0
	var lastUID uint64
	for {
		select {
		case <-stop:
			return
		default:
		}
		err := h.session(d, acc, stop, &lastUID)
		select {
		case <-stop:
			return
		default:
		}
		if errors.Is(err, ErrGone) {
			log.Printf("device …%s is gone; removing it", tail(d.Token))
			h.store.Delete(d.Token)
			go h.Stop(d.Token)
			return
		}
		failures++
		wait := time.Duration(min(failures*15, 300)) * time.Second
		log.Printf("%s: %v (retry in %s)", acc.Email, err, wait)
		select {
		case <-stop:
			return
		case <-time.After(wait):
		}
		if err == nil {
			failures = 0
		}
	}
}

type conn struct {
	c   net.Conn
	r   *bufio.Reader
	tag int
}

func dial(acc Account) (*conn, error) {
	addr := net.JoinHostPort(acc.Host, strconv.Itoa(acc.Port))
	var c net.Conn
	var err error
	dialer := &net.Dialer{Timeout: 20 * time.Second}
	if acc.Security == "ssl" {
		c, err = tls.DialWithDialer(dialer, "tcp", addr, &tls.Config{ServerName: acc.Host})
	} else {
		c, err = dialer.Dial("tcp", addr)
	}
	if err != nil {
		return nil, err
	}
	cn := &conn{c: c, r: bufio.NewReader(c)}
	cn.c.SetDeadline(time.Now().Add(30 * time.Second))
	if _, err := cn.line(); err != nil { // greeting
		c.Close()
		return nil, err
	}
	if acc.Security == "startTLS" {
		if _, err := cn.cmd("STARTTLS"); err != nil {
			c.Close()
			return nil, err
		}
		t := tls.Client(c, &tls.Config{ServerName: acc.Host})
		if err := t.Handshake(); err != nil {
			c.Close()
			return nil, err
		}
		cn.c, cn.r = t, bufio.NewReader(t)
	}
	return cn, nil
}

func (cn *conn) line() (string, error) {
	s, err := cn.r.ReadString('\n')
	return strings.TrimRight(s, "\r\n"), err
}

var literal = regexp.MustCompile(`\{(\d+)\}$`)

// cmd sends a command and returns the untagged lines (literals appended inline).
func (cn *conn) cmd(command string) ([]string, error) {
	cn.tag++
	tag := fmt.Sprintf("P%d", cn.tag)
	cn.c.SetDeadline(time.Now().Add(60 * time.Second))
	if _, err := fmt.Fprintf(cn.c, "%s %s\r\n", tag, command); err != nil {
		return nil, err
	}
	var out []string
	for {
		l, err := cn.line()
		if err != nil {
			return out, err
		}
		if m := literal.FindStringSubmatch(l); m != nil {
			n, _ := strconv.Atoi(m[1])
			buf := make([]byte, n)
			if _, err := io.ReadFull(cn.r, buf); err != nil {
				return out, err
			}
			rest, _ := cn.line()
			l = l + "\n" + string(buf) + rest
		}
		if strings.HasPrefix(l, tag+" ") {
			status := strings.TrimPrefix(l, tag+" ")
			if strings.HasPrefix(strings.ToUpper(status), "OK") {
				return out, nil
			}
			return out, errors.New(status)
		}
		out = append(out, l)
	}
}

func quote(s string) string {
	return `"` + strings.NewReplacer(`\`, `\\`, `"`, `\"`).Replace(s) + `"`
}

var uidNextRe = regexp.MustCompile(`(?i)UIDNEXT (\d+)`)

func (h *Hub) session(d Device, acc Account, stop chan struct{}, lastUID *uint64) error {
	cn, err := dial(acc)
	if err != nil {
		return err
	}
	defer cn.c.Close()
	go func() { <-stop; cn.c.Close() }()

	if _, err := cn.cmd("LOGIN " + quote(acc.Username) + " " + quote(acc.Password)); err != nil {
		return fmt.Errorf("login: %w", err)
	}
	lines, err := cn.cmd("SELECT INBOX")
	if err != nil {
		return err
	}
	for _, l := range lines {
		if m := uidNextRe.FindStringSubmatch(l); m != nil {
			next, _ := strconv.ParseUint(m[1], 10, 64)
			if *lastUID == 0 || next-1 < *lastUID {
				*lastUID = next - 1
			} else if next-1 > *lastUID {
				// Mail arrived while we were reconnecting.
				if err := h.notifyNew(cn, d, acc, lastUID); err != nil {
					return err
				}
			}
		}
	}
	log.Printf("watching %s for device …%s", acc.Email, tail(d.Token))

	for {
		cn.tag++
		tag := fmt.Sprintf("P%d", cn.tag)
		cn.c.SetDeadline(time.Now().Add(30 * time.Second))
		if _, err := fmt.Fprintf(cn.c, "%s IDLE\r\n", tag); err != nil {
			return err
		}
		if l, err := cn.line(); err != nil || !strings.HasPrefix(l, "+") {
			return fmt.Errorf("IDLE not accepted: %s %v", l, err)
		}
		// Renew IDLE every 25 minutes; servers drop it after ~30.
		cn.c.SetReadDeadline(time.Now().Add(25 * time.Minute))
		changed := false
		for !changed {
			l, err := cn.line()
			if err != nil {
				var ne net.Error
				if errors.As(err, &ne) && ne.Timeout() {
					break
				}
				return err
			}
			if strings.HasPrefix(l, "* ") && strings.HasSuffix(strings.ToUpper(l), " EXISTS") {
				changed = true
			}
		}
		cn.c.SetDeadline(time.Now().Add(30 * time.Second))
		if _, err := fmt.Fprintf(cn.c, "DONE\r\n"); err != nil {
			return err
		}
		for {
			l, err := cn.line()
			if err != nil {
				return err
			}
			if strings.HasPrefix(l, tag+" ") {
				break
			}
		}
		if changed {
			if err := h.notifyNew(cn, d, acc, lastUID); err != nil {
				return err
			}
		}
	}
}

var fetchUIDRe = regexp.MustCompile(`(?i)UID (\d+)`)

// notifyNew sends one notification per message with a UID above lastUID (at most 5 at once).
func (h *Hub) notifyNew(cn *conn, d Device, acc Account, lastUID *uint64) error {
	lines, err := cn.cmd(fmt.Sprintf("UID FETCH %d:* (UID FLAGS BODY.PEEK[HEADER.FIELDS (FROM SUBJECT)])", *lastUID+1))
	if err != nil {
		return err
	}
	type msg struct {
		uid           uint64
		from, subject string
		seen          bool
	}
	var found []msg
	for _, l := range lines {
		m := fetchUIDRe.FindStringSubmatch(l)
		if m == nil {
			continue
		}
		uid, _ := strconv.ParseUint(m[1], 10, 64)
		if uid <= *lastUID {
			continue // "n:*" always returns the last message
		}
		header := l
		if i := strings.Index(l, "\n"); i >= 0 {
			header = l[i+1:]
		}
		parsed, _ := mail.ReadMessage(strings.NewReader(header + "\r\n"))
		var from, subject string
		if parsed != nil {
			dec := new(mime.WordDecoder)
			subject, _ = dec.DecodeHeader(parsed.Header.Get("Subject"))
			if addr, err := mail.ParseAddress(parsed.Header.Get("From")); err == nil {
				from = addr.Name
				if from == "" {
					from = addr.Address
				}
			} else {
				from, _ = dec.DecodeHeader(parsed.Header.Get("From"))
			}
		}
		found = append(found, msg{uid, from, subject, strings.Contains(strings.ToUpper(l), `\SEEN`)})
	}
	for _, m := range found {
		if m.uid > *lastUID {
			*lastUID = m.uid
		}
	}
	unseen := found[:0]
	for _, m := range found {
		if !m.seen {
			unseen = append(unseen, m)
		}
	}
	if len(unseen) == 0 {
		return nil
	}
	account := acc.Name
	if account == "" {
		account = acc.Email
	}
	send := func(a Alert) error {
		a.Thread = acc.ID
		a.Sound = d.Sound
		err := h.apns.Send(d.Token, d.Sandbox, a)
		if err != nil && !errors.Is(err, ErrGone) {
			log.Printf("push to …%s failed: %v", tail(d.Token), err)
			return nil
		}
		return err
	}
	if len(unseen) > 5 {
		return send(Alert{Title: account, Body: fmt.Sprintf("%d new messages", len(unseen)),
			Data: map[string]string{"kind": "mail", "account": acc.ID}})
	}
	for _, m := range unseen {
		a := Alert{Title: account, Body: "New message", Data: map[string]string{"kind": "mail", "account": acc.ID}}
		if d.ShowPreview {
			a = Alert{Title: m.from, Subtitle: m.subject, Body: account,
				Data: map[string]string{"kind": "mail", "account": acc.ID, "uid_hint": strconv.FormatUint(m.uid, 10)}}
		}
		if err := send(a); err != nil {
			return err
		}
	}
	return nil
}
