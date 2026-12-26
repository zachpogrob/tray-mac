package main

import (
	"bytes"
	"crypto/ed25519"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/pem"
	"net"
	"os"
	"path/filepath"
	"testing"
	"time"

	"golang.org/x/crypto/ssh"
)

func TestBinaryLimits(t *testing.T) {
	for _, n := range []int{0, maxBytes, maxBytes + 1} {
		data, err := readImage(bytes.NewReader(make([]byte, n)), false)
		if (err == nil) != (n == maxBytes) || (err == nil && len(data) != n) {
			t.Fatalf("wrong result for %d bytes", n)
		}
	}
}

func TestPairedReceiver(t *testing.T) {
	dir := t.TempDir()
	public, private, err := ed25519.GenerateKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	k, err := ssh.MarshalPrivateKey(private, "test")
	if err != nil {
		t.Fatal(err)
	}
	digest := sha256.Sum256([]byte("paired-test"))
	if err := os.WriteFile(filepath.Join(dir, "host"), pem.EncodeToMemory(k), 0600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "pair.digest"), digest[:], 0600); err != nil {
		t.Fatal(err)
	}
	cfg, err := config(dir)
	if err != nil {
		t.Fatal(err)
	}
	l, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer l.Close()
	_, nw, _ := net.ParseCIDR("127.0.0.0/8")
	got := make(chan []byte, 3)
	box := inbox{slots: make(chan struct{}, 4), submit: func(x []byte) bool { got <- x; return true }}
	go box.serve(l, cfg, nw)
	pk, _ := ssh.NewPublicKey(public)
	client := func(password string) (*ssh.Client, error) {
		return ssh.Dial("tcp", l.Addr().String(), &ssh.ClientConfig{User: "tray", Auth: []ssh.AuthMethod{ssh.Password(password)}, HostKeyCallback: ssh.FixedHostKey(pk), Timeout: time.Second})
	}
	if c, err := client("not-paired"); err == nil {
		c.Close()
		t.Fatal("unpaired")
	}
	for _, kind := range []string{"shell", "forward", "other", "args", "bad data", "valid", "binary"} {
		c, err := client("paired-test")
		if err != nil {
			t.Fatal(err)
		}
		if kind == "forward" {
			if _, err := c.Dial("tcp", "127.0.0.1:1"); err == nil {
				t.Fatal("forwarded")
			}
			c.Close()
			continue
		}
		s, err := c.NewSession()
		if err != nil {
			t.Fatal(err)
		}
		switch kind {
		case "shell":
			if s.Shell() == nil {
				t.Fatal("shell available")
			}
		case "other":
			if s.Run("other") == nil {
				t.Fatal("accepted other command")
			}
		case "args":
			if s.Run("tray-image-v2 file.png") == nil {
				t.Fatal("accepted arguments")
			}
		case "bad data":
			s.Stdin = bytes.NewBufferString("wrong!")
			if s.Run("tray-image-v1") == nil {
				t.Fatal("accepted bad encoding")
			}
		case "valid", "binary":
			img := make([]byte, 6300000)
			rand.Read(img)
			cmd := "tray-image-v2"
			s.Stdin = bytes.NewReader(img)
			if kind == "valid" {
				cmd = "tray-image-v1"
				s.Stdin = bytes.NewBufferString(base64.StdEncoding.EncodeToString(img))
			}
			if err := s.Run(cmd); err != nil {
				t.Fatal(err)
			}
			if !bytes.Equal(<-got, img) {
				t.Fatal("bytes changed")
			}
		}
		c.Close()
	}
	if len(got) != 0 {
		t.Fatal("unexpected submissions")
	}
}
