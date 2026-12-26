// tray-receive uses SSH only as a protected stream. No system accounts,
// command execution, PTY, forwarding, file paths, or filesystem operations
// requested by the peer. The parent validates the image and handles storage.
package main

import (
	"bytes"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/base64"
	"encoding/binary"
	"fmt"
	"io"
	"net"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"

	"golang.org/x/crypto/ssh"
)

// Optional short-lived diagnostics. Never log addresses, credentials, errors
// containing peer-supplied data, request bodies, commands or file names.
var progress = func(string) {}

func enableDiagnostics(dir string) {
	path := filepath.Join(dir, "connection.log")
	file, err := os.OpenFile(path, os.O_WRONLY|os.O_APPEND, 0)
	if err != nil {
		return
	}
	info, err := file.Stat()
	if err != nil || !info.Mode().IsRegular() || info.Mode().Perm() != 0600 || info.Size() > 32768 {
		file.Close()
		return
	}
	end := info.ModTime().Add(30 * time.Minute)
	var mu sync.Mutex
	left := 200
	progress = func(stage string) {
		mu.Lock()
		defer mu.Unlock()
		if left == 0 || time.Now().After(end) {
			return
		}
		fmt.Fprintln(file, time.Now().Format("15:04:05.000"), stage)
		left--
	}
}

const port = "52397"
const maxBytes = 24 << 20

type inbox struct {
	submit func([]byte) bool
	slots  chan struct{}
}

func config(dir string) (*ssh.ServerConfig, error) {
	key, err := os.ReadFile(filepath.Join(dir, "host"))
	if err != nil {
		return nil, err
	}
	signer, err := ssh.ParsePrivateKey(key)
	if err != nil {
		return nil, err
	}
	digest, err := os.ReadFile(filepath.Join(dir, "pair.digest"))
	if err != nil || len(digest) != sha256.Size {
		return nil, fmt.Errorf("missing pairing")
	}
	c := &ssh.ServerConfig{MaxAuthTries: 3, PasswordCallback: func(meta ssh.ConnMetadata, password []byte) (*ssh.Permissions, error) {
		actual := sha256.Sum256(password)
		if meta.User() != "tray" || subtle.ConstantTimeCompare(actual[:], digest) != 1 {
			progress("pairing rejected")
			return nil, fmt.Errorf("unpaired")
		}
		return &ssh.Permissions{}, nil
	}}
	c.AddHostKey(signer)
	return c, nil
}

// Both formats feed the same bounded, single-image validator in Tray.
// Keep v1 for shortcuts installed before direct file input was supported.
func readImage(r io.Reader, encoded bool) ([]byte, error) {
	if encoded {
		r = base64.NewDecoder(base64.StdEncoding, io.LimitReader(r, 36<<20))
	}
	data, err := io.ReadAll(io.LimitReader(r, maxBytes+1))
	if err != nil || len(data) == 0 || len(data) > maxBytes {
		return nil, fmt.Errorf("invalid image payload")
	}
	return data, nil
}

func (b *inbox) session(ch ssh.Channel, reqs <-chan *ssh.Request) {
	defer ch.Close()
	for req := range reqs {
		var msg struct{ Command string }
		if req.Type != "exec" || ssh.Unmarshal(req.Payload, &msg) != nil {
			req.Reply(false, nil)
			continue
		}
		command := strings.TrimSpace(msg.Command)
		switch command {
		case "tray-image-v1":
			progress("base64 image request")
		case "tray-image-v2":
			progress("binary image request")
		default:
			req.Reply(false, nil)
			continue
		}
		req.Reply(true, nil)
		go ssh.DiscardRequests(reqs)
		data, err := readImage(ch, command == "tray-image-v1")
		if err == nil {
			progress("payload received")
		}
		status := uint32(1)
		if err == nil && b.submit(data) {
			progress("delivered")
			status = 0
			io.WriteString(ch, "OK\n")
		} else {
			progress("image rejected or incomplete")
		}
		ch.SendRequest("exit-status", false, ssh.Marshal(struct{ Status uint32 }{status}))
		return
	}
}

func (b *inbox) serve(l net.Listener, cfg *ssh.ServerConfig, network *net.IPNet) {
	for {
		conn, err := l.Accept()
		if err != nil {
			return
		}
		progress("incoming connection")
		peer, ok := conn.RemoteAddr().(*net.TCPAddr)
		if !ok || !network.Contains(peer.IP) {
			progress("outside local subnet")
			conn.Close()
			continue
		}
		select {
		case b.slots <- struct{}{}:
		default:
			conn.Close()
			continue
		}
		go func() {
			defer func() { conn.Close(); <-b.slots }()
			// Leave time for the first iOS trust prompt.
			conn.SetDeadline(time.Now().Add(45 * time.Second))
			server, channels, requests, err := ssh.NewServerConn(conn, cfg)
			if err != nil {
				switch {
				case strings.Contains(err.Error(), "no common algorithm"):
					progress("SSH negotiation failed")
				case strings.Contains(err.Error(), "timeout"):
					progress("SSH handshake timeout")
				default:
					progress("SSH handshake closed")
				}
				return
			}
			progress("authenticated")
			defer server.Close()
			conn.SetDeadline(time.Now().Add(20 * time.Second))
			go ssh.DiscardRequests(requests)
			for c := range channels {
				if c.ChannelType() != "session" {
					c.Reject(ssh.Prohibited, "unsupported")
					continue
				}
				ch, reqs, err := c.Accept()
				if err == nil {
					b.session(ch, reqs)
				}
				return
			}
		}()
	}
}

var listenMode = "wifi"

func localNetwork() *net.IPNet {
	if listenMode == "test" {
		return &net.IPNet{IP: net.IPv4(127, 0, 0, 1), Mask: net.CIDRMask(8, 32)}
	}
	iface, err := net.InterfaceByName("en0")
	if err != nil || iface.Flags&net.FlagUp == 0 {
		return nil
	}
	addrs, _ := iface.Addrs()
	for _, a := range addrs {
		if ip, ok := a.(*net.IPNet); ok && ip.IP.To4() != nil && ip.IP.IsPrivate() {
			return ip
		}
	}
	return nil
}

func main() {
	if len(os.Args) != 2 && len(os.Args) != 3 {
		os.Exit(2)
	}
	enableDiagnostics(os.Args[1])
	cfg, err := config(os.Args[1])
	if err != nil {
		os.Exit(3)
	}
	parent := os.Getppid()
	var mu sync.Mutex
	b := inbox{slots: make(chan struct{}, 4), submit: func(data []byte) bool {
		mu.Lock()
		defer mu.Unlock()
		if binary.Write(os.Stdout, binary.BigEndian, uint32(len(data))) != nil {
			os.Exit(5)
		}
		if _, err := io.Copy(os.Stdout, bytes.NewReader(data)); err != nil {
			os.Exit(5)
		}
		var ack [1]byte
		if _, err := io.ReadFull(os.Stdin, ack[:]); err != nil {
			os.Exit(5)
		}
		return ack[0] == 1
	}}
	var active *net.IPNet
	var l net.Listener
	for parent != 1 && os.Getppid() == parent {
		ip := localNetwork()
		if ip != nil && len(os.Args) == 3 && os.Args[2] != ip.IP.String() {
			ip = nil
		}
		if active != nil && (ip == nil || ip.String() != active.String()) {
			l.Close()
			active = nil
		}
		if ip != nil && active == nil {
			l, err = net.Listen("tcp4", net.JoinHostPort(ip.IP.String(), port))
			if err != nil {
				os.Exit(4)
			}
			progress("listening")
			active = ip
			go b.serve(l, cfg, ip)
		}
		time.Sleep(3 * time.Second)
	}
}
