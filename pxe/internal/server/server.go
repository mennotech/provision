// Package server serves boot files over TFTP and HTTP.
package server

import (
	"context"
	"errors"
	"fmt"
	"io/fs"
	"log/slog"
	"net"
	"net/http"
	"os"
	"time"

	"github.com/pin/tftp/v3"

	"github.com/mennotech/provision/pxe/internal/config"
	"github.com/mennotech/provision/pxe/internal/menu"
)

// shutdownTimeout bounds how long in-flight HTTP downloads may take to finish.
const shutdownTimeout = 30 * time.Second

// Server holds both read-only roots and the generated GRUB stub.
type Server struct {
	cfg    *config.Config
	log    *slog.Logger
	tftp   *os.Root
	images *os.Root
	stub   []byte
}

// New opens the storage roots. os.Root refuses paths that leave the root,
// including through symlinks.
func New(cfg *config.Config, logger *slog.Logger) (*Server, error) {
	t, err := os.OpenRoot(cfg.TFTPRoot())
	if err != nil {
		return nil, err
	}
	i, err := os.OpenRoot(cfg.ImagesRoot())
	if err != nil {
		t.Close()
		return nil, err
	}
	return &Server{
		cfg:    cfg,
		log:    logger,
		tftp:   t,
		images: i,
		stub:   menu.Stub(cfg.Menu.Title, cfg.HTTP.Advertise),
	}, nil
}

// Close releases the storage roots.
func (s *Server) Close() error {
	return errors.Join(s.tftp.Close(), s.images.Close())
}

// Run listens on the configured addresses and serves until ctx is cancelled.
func (s *Server) Run(ctx context.Context) error {
	ln, err := net.Listen("tcp", s.cfg.HTTP.Listen)
	if err != nil {
		return fmt.Errorf("http: %w", err)
	}
	pc, err := net.ListenPacket(udpNetwork(s.cfg.TFTP.Listen), s.cfg.TFTP.Listen)
	if err != nil {
		ln.Close()
		return fmt.Errorf("tftp: %w", err)
	}
	return s.Serve(ctx, ln, pc)
}

// Serve serves HTTP on ln and TFTP on pc until ctx is cancelled or a listener
// fails, then stops both and waits for in-flight transfers.
func (s *Server) Serve(ctx context.Context, ln net.Listener, pc net.PacketConn) error {
	hs := &http.Server{
		Handler:           s.Handler(),
		ReadHeaderTimeout: 10 * time.Second,
		ErrorLog:          slog.NewLogLogger(s.log.Handler(), slog.LevelWarn),
	}
	ts := tftp.NewServer(s.tftpRead, nil)
	ts.SetBlockSize(s.cfg.TFTP.MaxBlksize)
	if s.cfg.TFTP.SinglePort {
		ts.EnableSinglePort()
	}

	errc := make(chan error, 2)
	go func() {
		err := hs.Serve(ln)
		if errors.Is(err, http.ErrServerClosed) {
			err = nil
		}
		errc <- wrap("http", err)
	}()
	go func() { errc <- wrap("tftp", ts.Serve(pc)) }()
	s.log.Info("listening", "http", ln.Addr().String(), "tftp", pc.LocalAddr().String(),
		"root", s.cfg.Storage.Root, "single_port", s.cfg.TFTP.SinglePort)

	var err error
	pending := 2
	select {
	case <-ctx.Done():
		s.log.Info("shutting down")
	case err = <-errc:
		pending--
		if err == nil {
			err = errors.New("a listener stopped unexpectedly")
		}
		s.log.Error("stopping after listener failure", "err", err)
	}

	sctx, cancel := context.WithTimeout(context.Background(), shutdownTimeout)
	defer cancel()
	if serr := hs.Shutdown(sctx); serr != nil {
		s.log.Warn("http shutdown", "err", serr)
	}
	ts.Shutdown()
	for ; pending > 0; pending-- {
		<-errc
	}
	// Only now: in single-port mode Serve still uses pc while transfers drain.
	pc.Close()
	return err
}

func wrap(name string, err error) error {
	if err == nil {
		return nil
	}
	return fmt.Errorf("%s: %w", name, err)
}

// openRegular opens a regular file below root; anything else is not found.
func openRegular(root *os.Root, name string) (*os.File, os.FileInfo, error) {
	if name == "" || !fs.ValidPath(name) {
		return nil, nil, fs.ErrNotExist
	}
	f, err := root.Open(name)
	if err != nil {
		return nil, nil, err
	}
	st, err := f.Stat()
	if err != nil {
		f.Close()
		return nil, nil, err
	}
	if !st.Mode().IsRegular() {
		f.Close()
		return nil, nil, fs.ErrNotExist
	}
	return f, st, nil
}
