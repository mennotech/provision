package server

import (
	"bytes"
	"context"
	"errors"
	"io"
	"log/slog"
	"net"
	"strings"
	"time"

	"github.com/pin/tftp/v3"

	"github.com/mennotech/provision/pxe/internal/menu"
)

// udpNetwork listens on IPv4 only unless the address is an IPv6 literal: PXE
// clients are IPv4, and a dual-stack socket would see them as mapped addresses.
func udpNetwork(addr string) string {
	host, _, _ := net.SplitHostPort(addr)
	if ip := net.ParseIP(host); ip != nil && ip.To4() == nil {
		return "udp6"
	}
	return "udp4"
}

// openTFTP returns the generated stub for StubPath and files from tftp/ otherwise.
func (s *Server) openTFTP(filename string) (io.ReadSeekCloser, error) {
	name := strings.TrimLeft(filename, "/")
	if name == menu.StubPath {
		return nopCloser{bytes.NewReader(s.stub)}, nil
	}
	f, _, err := openRegular(s.tftp, name)
	if err != nil {
		return nil, err
	}
	return f, nil
}

type nopCloser struct{ io.ReadSeeker }

func (nopCloser) Close() error { return nil }

func (s *Server) tftpRead(filename string, rf io.ReaderFrom) error {
	start := time.Now()
	client := ""
	if ot, ok := rf.(tftp.OutgoingTransfer); ok {
		a := ot.RemoteAddr()
		client = a.String()
	}
	r, err := s.openTFTP(filename)
	if err != nil {
		lvl := slog.LevelWarn
		if expectedMiss(filename) {
			lvl = slog.LevelDebug
		}
		s.log.Log(context.Background(), lvl, "tftp", "client", client, "path", filename, "status", "not found", "err", err)
		return errors.New("file not found")
	}
	defer r.Close()
	n, err := rf.ReadFrom(r)
	attrs := []any{"client", client, "path", filename, "bytes", n, "duration", time.Since(start).Round(time.Millisecond)}
	switch {
	case err != nil && n == 0 && strings.Contains(err.Error(), "code="):
		// UEFI firmware asks for the size first, then aborts and asks again.
		s.log.Debug("tftp", append(attrs, "status", "aborted by client", "err", err)...)
	case err != nil:
		s.log.Warn("tftp", append(attrs, "status", "failed", "err", err)...)
	default:
		s.log.Info("tftp", append(attrs, "status", "ok")...)
	}
	return nil
}

// expectedMiss reports TFTP requests that GRUB and shim make on every boot
// and that are normally absent: per-machine configs, module lists, fonts,
// locales, shim's fallback/MOK manager and its optional revocation and
// certificate files.
func expectedMiss(filename string) bool {
	name := strings.TrimLeft(filename, "/")
	base := name[strings.LastIndex(name, "/")+1:]
	switch {
	case strings.HasPrefix(base, "grub.cfg-"),
		strings.Contains(name, "/x86_64-efi/"),
		strings.Contains(name, "/locale/"),
		strings.Contains(name, "/fonts/"),
		strings.HasSuffix(base, ".lst"),
		strings.HasSuffix(base, ".mod"),
		strings.HasSuffix(base, ".pf2"),
		strings.HasPrefix(base, "revocations_") && strings.HasSuffix(base, ".efi"),
		strings.HasPrefix(base, "shim_certificate") && strings.HasSuffix(base, ".efi"),
		base == "fbx64.efi", base == "mmx64.efi":
		return true
	}
	return false
}
