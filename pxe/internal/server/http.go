package server

import (
	"fmt"
	"io"
	"io/fs"
	"log/slog"
	"net/http"
	"os"
	"strings"
	"time"

	"github.com/mennotech/provision/pxe/internal/menu"
)

// rootFS adapts an os.Root to fs.FS (os.Root.FS needs Go 1.25).
type rootFS struct{ r *os.Root }

func (f rootFS) Open(name string) (fs.File, error) {
	if !fs.ValidPath(name) {
		return nil, &fs.PathError{Op: "open", Path: name, Err: fs.ErrInvalid}
	}
	return f.r.Open(name)
}

// Handler serves /healthz, the generated menu, and regular files under /images/.
func (s *Server) Handler() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /healthz", func(w http.ResponseWriter, _ *http.Request) {
		w.Header().Set("Content-Type", "text/plain; charset=utf-8")
		io.WriteString(w, "ok\n")
	})
	mux.HandleFunc("GET "+menu.MenuPath, s.serveMenu)
	mux.HandleFunc("GET /images/", s.serveImage)
	mux.HandleFunc("/", http.NotFound)
	return s.logRequests(mux)
}

func (s *Server) serveMenu(w http.ResponseWriter, _ *http.Request) {
	entries, err := menu.Scan(rootFS{s.images}, s.log)
	if err != nil {
		s.log.Error("menu: scanning images", "err", err)
		http.Error(w, "menu unavailable", http.StatusInternalServerError)
		return
	}
	body := menu.Render(entries, s.cfg.Menu.TimeoutSeconds)
	// Buffered with an explicit length: GRUB's HTTP client doesn't do chunked encoding well.
	w.Header().Set("Content-Type", "text/plain; charset=utf-8")
	w.Header().Set("Content-Length", fmt.Sprint(len(body)))
	w.Header().Set("Cache-Control", "no-store")
	w.Write(body)
}

func (s *Server) serveImage(w http.ResponseWriter, r *http.Request) {
	name := strings.TrimPrefix(r.URL.Path, "/images/")
	f, st, err := openRegular(s.images, name)
	if err != nil {
		http.NotFound(w, r)
		return
	}
	defer f.Close()
	http.ServeContent(w, r, st.Name(), st.ModTime(), f)
}

type statusRecorder struct {
	http.ResponseWriter
	status int
	bytes  int64
}

func (r *statusRecorder) WriteHeader(code int) {
	if r.status == 0 {
		r.status = code
	}
	r.ResponseWriter.WriteHeader(code)
}

func (r *statusRecorder) Write(b []byte) (int, error) {
	if r.status == 0 {
		r.status = http.StatusOK
	}
	n, err := r.ResponseWriter.Write(b)
	r.bytes += int64(n)
	return n, err
}

func (s *Server) logRequests(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		start := time.Now()
		rec := &statusRecorder{ResponseWriter: w}
		next.ServeHTTP(rec, r)
		if rec.status == 0 {
			rec.status = http.StatusOK
		}
		lvl := slog.LevelInfo
		switch {
		case r.URL.Path == "/healthz":
			lvl = slog.LevelDebug
		case rec.status >= 400:
			lvl = slog.LevelWarn
		}
		s.log.Log(r.Context(), lvl, "http", "client", r.RemoteAddr, "method", r.Method, "path", r.URL.Path,
			"status", rec.status, "bytes", rec.bytes, "duration", time.Since(start).Round(time.Millisecond))
	})
}
