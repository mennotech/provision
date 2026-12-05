package config

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func storage(t *testing.T) string {
	t.Helper()
	root := t.TempDir()
	for _, d := range []string{"tftp", "images"} {
		if err := os.Mkdir(filepath.Join(root, d), 0o755); err != nil {
			t.Fatal(err)
		}
	}
	return root
}

func writeConfig(t *testing.T, body string) string {
	t.Helper()
	p := filepath.Join(t.TempDir(), "config.yaml")
	if err := os.WriteFile(p, []byte(body), 0o644); err != nil {
		t.Fatal(err)
	}
	return p
}

func TestLoadValid(t *testing.T) {
	root := storage(t)
	cfg, err := Load(writeConfig(t, `
http:
  listen: "127.0.0.1:80"
  advertise: pxe.example.net
tftp:
  max_blksize: 1024
storage:
  root: `+root+`
menu:
  timeout_seconds: 5
log:
  level: debug
`))
	if err != nil {
		t.Fatal(err)
	}
	if cfg.HTTP.Listen != "127.0.0.1:80" || cfg.HTTP.Advertise != "pxe.example.net" ||
		cfg.TFTP.MaxBlksize != 1024 || cfg.Menu.TimeoutSeconds != 5 {
		t.Errorf("unexpected config: %+v", cfg)
	}
	// Unset keys keep their defaults.
	if cfg.TFTP.Listen != ":69" || cfg.Menu.Title != "Mennotech Provisioning" {
		t.Errorf("defaults not applied: %+v", cfg)
	}
	if cfg.ImagesRoot() != filepath.Join(root, "images") {
		t.Errorf("ImagesRoot = %s", cfg.ImagesRoot())
	}
}

func TestLoadBareNameDir(t *testing.T) {
	root := storage(t)
	os.MkdirAll(filepath.Join(root, "tftp/debian-installer/amd64"), 0o755)
	cfg, err := Load(writeConfig(t, "tftp:\n  bare_name_dir: debian-installer/amd64\nstorage:\n  root: "+root+"\n"))
	if err != nil {
		t.Fatal(err)
	}
	if cfg.TFTP.BareNameDir != "debian-installer/amd64" {
		t.Errorf("BareNameDir = %q", cfg.TFTP.BareNameDir)
	}
	if Default().TFTP.BareNameDir != "" {
		t.Error("bare_name_dir must be off by default")
	}
}

func TestLoadOnlyRoot(t *testing.T) {
	root := storage(t)
	if _, err := Load(writeConfig(t, "storage:\n  root: "+root+"\n")); err != nil {
		t.Fatal(err)
	}
}

func TestLoadInvalid(t *testing.T) {
	root := storage(t)
	file := filepath.Join(t.TempDir(), "file")
	os.WriteFile(file, nil, 0o644)
	// A symlink in tftp/ to a real directory outside the TFTP root.
	if err := os.Symlink(t.TempDir(), filepath.Join(root, "tftp", "outside")); err != nil {
		t.Fatal(err)
	}
	noImages := t.TempDir()
	os.Mkdir(filepath.Join(noImages, "tftp"), 0o755)

	cases := []struct {
		name, yaml, want string
	}{
		{"unknown key", "htp:\n  listen: ':80'\n", "field htp not found"},
		{"bad yaml", "http: [\n", "yaml"},
		{"listen without port", "http:\n  listen: '0.0.0.0'\n", "http.listen"},
		{"listen port zero", "tftp:\n  listen: ':0'\n", "tftp.listen"},
		{"listen port text", "http:\n  listen: ':http'\n", "http.listen"},
		{"http port not 80", "http:\n  listen: ':8080'\n", "must use port 80"},
		{"advertise with port", "http:\n  advertise: '10.0.0.1:8080'\n", "http.advertise"},
		{"advertise with quote", "http:\n  advertise: \"a'b\"\n", "http.advertise"},
		{"advertise with variable", "http:\n  advertise: '$x'\n", "http.advertise"},
		{"bare_name_dir absolute", "tftp:\n  bare_name_dir: /debian-installer/amd64\n", "tftp.bare_name_dir"},
		{"bare_name_dir escapes", "tftp:\n  bare_name_dir: ../x\n", "tftp.bare_name_dir"},
		{"bare_name_dir missing", "tftp:\n  bare_name_dir: debian-installer/amd64\n", "tftp.bare_name_dir"},
		{"bare_name_dir symlink out of root", "tftp:\n  bare_name_dir: outside\n", "tftp.bare_name_dir"},
		{"blksize too small", "tftp:\n  max_blksize: 512\n", "tftp.max_blksize"},
		{"blksize too large", "tftp:\n  max_blksize: 70000\n", "tftp.max_blksize"},
		{"timeout zero", "menu:\n  timeout_seconds: 0\n", "menu.timeout_seconds"},
		{"title with quote", "menu:\n  title: \"it's\"\n", "menu.title"},
		{"log level", "log:\n  level: verbose\n", "log.level"},
		{"missing root", "storage:\n  root: /nonexistent/provision\n", "storage.root"},
		{"root is a file", "storage:\n  root: " + file + "\n", "storage.root"},
		{"missing images", "storage:\n  root: " + noImages + "\n", "images"},
		{"empty root", "storage:\n  root: ''\n", "storage.root: must be set"},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			body := c.yaml
			if !strings.Contains(body, "storage:") {
				body += "storage:\n  root: " + root + "\n"
			}
			_, err := Load(writeConfig(t, body))
			if err == nil {
				t.Fatalf("expected an error containing %q", c.want)
			}
			if !strings.Contains(err.Error(), c.want) {
				t.Errorf("error %q does not mention %q", err, c.want)
			}
		})
	}
}

func TestLoadMissingFile(t *testing.T) {
	if _, err := Load(filepath.Join(t.TempDir(), "nope.yaml")); err == nil {
		t.Fatal("expected an error")
	}
}
