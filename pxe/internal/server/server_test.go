package server

import (
	"bytes"
	"context"
	"crypto/rand"
	"encoding/binary"
	"io"
	"log/slog"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"testing"
	"time"

	"github.com/pin/tftp/v3"

	"github.com/mennotech/provision/pxe/internal/config"
	"github.com/mennotech/provision/pxe/internal/menu"
)

type fixture struct {
	srv    *Server
	cfg    *config.Config
	grub   []byte // tftp/debian-installer/amd64/grubx64.efi
	kernel []byte // images/Debian/13/linux
}

func write(t *testing.T, path string, data []byte) {
	t.Helper()
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path, data, 0o644); err != nil {
		t.Fatal(err)
	}
}

func randomBytes(t *testing.T, n int) []byte {
	b := make([]byte, n)
	rand.Read(b)
	return b
}

func newFixture(t *testing.T, opts ...func(*config.Config)) *fixture {
	t.Helper()
	base := t.TempDir()
	root := filepath.Join(base, "srv")
	f := &fixture{grub: randomBytes(t, 300_000), kernel: randomBytes(t, 200_000)}
	write(t, filepath.Join(root, "tftp/debian-installer/amd64/grubx64.efi"), f.grub)
	write(t, filepath.Join(root, "images/Debian/13/linux"), f.kernel)
	write(t, filepath.Join(root, "images/Debian/13/boot.cfg"), []byte("linux ${img}/linux\n"))
	write(t, filepath.Join(base, "secret"), []byte("outside the root"))
	for _, l := range []struct{ target, link string }{
		{"../../secret", "images/escape"},
		{"../../../../secret", "tftp/debian-installer/amd64/escape"},
		{"linux", "images/Debian/13/vmlinuz"}, // inside the root: allowed
	} {
		if err := os.Symlink(l.target, filepath.Join(root, l.link)); err != nil {
			t.Fatal(err)
		}
	}
	cfg := config.Default()
	cfg.Storage.Root = root
	for _, o := range opts {
		o(&cfg)
	}
	if err := cfg.Validate(); err != nil {
		t.Fatal(err)
	}
	logger := slog.New(slog.NewTextHandler(io.Discard, nil))
	srv, err := New(&cfg, logger)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { srv.Close() })
	f.srv, f.cfg = srv, &cfg
	return f
}

func TestHTTP(t *testing.T) {
	f := newFixture(t)
	ts := httptest.NewServer(f.srv.Handler())
	defer ts.Close()
	client := &http.Client{CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}

	get := func(path string, hdr ...string) (*http.Response, []byte) {
		t.Helper()
		req, err := http.NewRequest("GET", ts.URL+path, nil)
		if err != nil {
			t.Fatal(err)
		}
		for i := 0; i+1 < len(hdr); i += 2 {
			req.Header.Set(hdr[i], hdr[i+1])
		}
		resp, err := client.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		defer resp.Body.Close()
		body, _ := io.ReadAll(resp.Body)
		return resp, body
	}

	if resp, body := get("/healthz"); resp.StatusCode != 200 || string(body) != "ok\n" {
		t.Errorf("/healthz: %d %q", resp.StatusCode, body)
	}
	for _, p := range []string{"/images/Debian/13/linux", "/images/Debian/13/vmlinuz"} {
		resp, body := get(p)
		if resp.StatusCode != 200 || !bytes.Equal(body, f.kernel) {
			t.Errorf("%s: status %d, %d bytes", p, resp.StatusCode, len(body))
		}
	}
	if resp, body := get("/images/Debian/13/linux", "Range", "bytes=10-19"); resp.StatusCode != 206 || !bytes.Equal(body, f.kernel[10:20]) {
		t.Errorf("range: status %d, body %x", resp.StatusCode, body)
	}

	for _, p := range []string{
		"/images/Debian/13/missing",
		"/images/Debian/13/",
		"/images/Debian/13",
		"/images/",
		"/images/escape",
		"/images/../secret",
		"/images/%2e%2e/%2e%2e/secret",
		"/images/Debian/13/../../../secret",
		"/tftp/debian-installer/amd64/grubx64.efi",
		"/",
	} {
		resp, body := get(p)
		if resp.StatusCode == 200 || strings.Contains(string(body), "outside the root") {
			t.Errorf("%s: status %d, body %q", p, resp.StatusCode, body)
		}
	}

	resp, body := get(menu.MenuPath)
	if resp.StatusCode != 200 {
		t.Fatalf("menu: status %d", resp.StatusCode)
	}
	if cl := resp.Header.Get("Content-Length"); cl != strconv.Itoa(len(body)) {
		t.Errorf("menu: Content-Length %q, body %d bytes", cl, len(body))
	}
	if !strings.Contains(string(body), "set img=(http,${pxe_server})/images/Debian/13\n") {
		t.Errorf("menu lacks the Debian/13 entry:\n%s", body)
	}

	// A new directory shows up on the next request, without a restart.
	write(t, filepath.Join(f.cfg.ImagesRoot(), "Tools/memtest/boot.cfg"), []byte("x"))
	if _, body := get(menu.MenuPath); !strings.Contains(string(body), "submenu 'Tools'") {
		t.Errorf("new entry not listed:\n%s", body)
	}
}

// startServe runs Serve on loopback listeners and returns the TFTP address
// and a function that stops the server and returns Serve's result.
func startServe(t *testing.T, f *fixture) (string, func() error) {
	t.Helper()
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	pc, err := net.ListenPacket("udp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithCancel(context.Background())
	done := make(chan error, 1)
	go func() { done <- f.srv.Serve(ctx, ln, pc) }()
	stop := func() error {
		cancel()
		select {
		case err := <-done:
			return err
		case <-time.After(10 * time.Second):
			t.Fatal("Serve did not return after cancel")
			return nil
		}
	}
	t.Cleanup(func() { cancel() })
	return pc.LocalAddr().String(), stop
}

func TestTFTP(t *testing.T) {
	f := newFixture(t)
	addr, stop := startServe(t, f)

	c, err := tftp.NewClient(addr)
	if err != nil {
		t.Fatal(err)
	}
	c.SetBlockSize(1400)
	recv := func(name string) ([]byte, error) {
		wt, err := c.Receive(name, "octet")
		if err != nil {
			return nil, err
		}
		var buf bytes.Buffer
		_, err = wt.WriteTo(&buf)
		return buf.Bytes(), err
	}

	got, err := recv("debian-installer/amd64/grubx64.efi")
	if err != nil || !bytes.Equal(got, f.grub) {
		t.Errorf("grubx64.efi: err %v, %d bytes", err, len(got))
	}
	// GRUB asks for its config with a leading slash.
	got, err = recv("/" + menu.StubPath)
	if err != nil || !bytes.Equal(got, menu.Stub(f.cfg.Menu.Title, "")) {
		t.Errorf("grub.cfg: err %v, got:\n%s", err, got)
	}
	for _, name := range []string{
		"debian-installer/amd64/missing.efi",
		"grubx64.efi", // bare names aren't redirected unless tftp.bare_name_dir is set
		"debian-installer/amd64",
		"debian-installer/amd64/escape",
		"../secret",
		"debian-installer/../../secret",
	} {
		if got, err := recv(name); err == nil {
			t.Errorf("%s: expected an error, got %d bytes", name, len(got))
		}
	}

	if err := stop(); err != nil {
		t.Errorf("Serve returned %v after shutdown", err)
	}
}

// TestTFTPBareNameDir covers shim asking for /grubx64.efi when the DHCP server
// sent the boot file only as option 67.
func TestTFTPBareNameDir(t *testing.T) {
	f := newFixture(t, func(c *config.Config) { c.TFTP.BareNameDir = "debian-installer/amd64" })
	addr, stop := startServe(t, f)
	defer stop()
	c, err := tftp.NewClient(addr)
	if err != nil {
		t.Fatal(err)
	}
	recv := func(name string) ([]byte, error) {
		wt, err := c.Receive(name, "octet")
		if err != nil {
			return nil, err
		}
		var buf bytes.Buffer
		_, err = wt.WriteTo(&buf)
		return buf.Bytes(), err
	}
	for _, name := range []string{"grubx64.efi", "/grubx64.efi", "debian-installer/amd64/grubx64.efi"} {
		if got, err := recv(name); err != nil || !bytes.Equal(got, f.grub) {
			t.Errorf("%s: err %v, %d bytes", name, err, len(got))
		}
	}
	// Only bare names are redirected, and the root checks still apply.
	for _, name := range []string{"missing.efi", "escape", "x/grubx64.efi"} {
		if got, err := recv(name); err == nil {
			t.Errorf("%s: expected an error, got %d bytes", name, len(got))
		}
	}
}

// TestTFTPBlksizeCap sends a raw read request asking for an 8192-byte block
// and checks that the option acknowledgement caps it at max_blksize.
func TestTFTPBlksizeCap(t *testing.T) {
	f := newFixture(t)
	addr, stop := startServe(t, f)
	defer stop()

	// Replies come from a new port, so use an unconnected socket.
	lc, err := net.ListenPacket("udp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer lc.Close()
	var rrq bytes.Buffer
	binary.Write(&rrq, binary.BigEndian, uint16(1))
	for _, s := range []string{"debian-installer/amd64/grubx64.efi", "octet", "blksize", "8192", "tsize", "0"} {
		rrq.WriteString(s)
		rrq.WriteByte(0)
	}
	srvAddr, _ := net.ResolveUDPAddr("udp4", addr)
	if _, err := lc.WriteTo(rrq.Bytes(), srvAddr); err != nil {
		t.Fatal(err)
	}
	lc.SetReadDeadline(time.Now().Add(5 * time.Second))
	buf := make([]byte, 1024)
	n, from, err := lc.ReadFrom(buf)
	if err != nil {
		t.Fatal(err)
	}
	if op := binary.BigEndian.Uint16(buf[:2]); op != 6 {
		t.Fatalf("expected OACK (6), got opcode %d", op)
	}
	opts := map[string]string{}
	fields := strings.Split(strings.TrimSuffix(string(buf[2:n]), "\x00"), "\x00")
	for i := 0; i+1 < len(fields); i += 2 {
		opts[fields[i]] = fields[i+1]
	}
	if opts["blksize"] != strconv.Itoa(f.cfg.TFTP.MaxBlksize) {
		t.Errorf("blksize = %q, want %d", opts["blksize"], f.cfg.TFTP.MaxBlksize)
	}
	if opts["tsize"] != strconv.Itoa(len(f.grub)) {
		t.Errorf("tsize = %q, want %d", opts["tsize"], len(f.grub))
	}
	// Abort like UEFI firmware does after a size probe.
	lc.WriteTo([]byte{0, 5, 0, 8, 'a', 'b', 'o', 'r', 't', 0}, from)
}

func TestExpectedMiss(t *testing.T) {
	for name, want := range map[string]bool{
		"/debian-installer/amd64/grub/grub.cfg-01-52-54-00-12-34-56": true,
		"/debian-installer/amd64/grub/x86_64-efi/command.lst":        true,
		"debian-installer/amd64/revocations_sbat.efi":                true,
		"debian-installer/amd64/shim_certificate_0.efi":              true,
		"debian-installer/amd64/grubx64.efi":                         false,
		"debian-installer/amd64/bootnetx64.efi":                      false,
	} {
		if got := expectedMiss(name); got != want {
			t.Errorf("expectedMiss(%q) = %v, want %v", name, got, want)
		}
	}
}
