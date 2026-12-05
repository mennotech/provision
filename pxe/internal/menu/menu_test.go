package menu

import (
	"bytes"
	"flag"
	"io/fs"
	"log/slog"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"testing/fstest"
)

var update = flag.Bool("update", false, "rewrite the golden files in testdata/")

func file() *fstest.MapFile { return &fstest.MapFile{Data: []byte("x"), Mode: 0o644} }
func dir() *fstest.MapFile  { return &fstest.MapFile{Mode: fs.ModeDir | 0o755} }

func golden(t *testing.T, name string, got []byte) {
	t.Helper()
	p := filepath.Join("testdata", name)
	if *update {
		if err := os.WriteFile(p, got, 0o644); err != nil {
			t.Fatal(err)
		}
	}
	want, err := os.ReadFile(p)
	if err != nil {
		t.Fatalf("%v (run go test ./internal/menu -update to create it)", err)
	}
	if !bytes.Equal(got, want) {
		t.Errorf("%s differs from the output:\n--- got\n%s\n--- want\n%s", p, got, want)
	}
}

func TestMenus(t *testing.T) {
	cases := []struct {
		name     string
		fsys     fstest.MapFS
		warnings []string
	}{
		{"flat", fstest.MapFS{
			"memtest/boot.cfg":      file(),
			"Debian/13/boot.cfg":    file(),
			"Debian/13/linux":       file(),
			"Debian/12/boot.cfg":    file(),
			"Debian/notes.txt":      file(),
			"debian-old/boot.cfg":   file(),
			"README":                file(),
			"Debian/13/preseed.cfg": file(),
		}, nil},
		{"nested", fstest.MapFS{
			"Linux/Debian/13/boot.cfg":     file(),
			"Linux/Ubuntu/24.04/boot.cfg":  file(),
			"Tools/memtest/boot.cfg":       file(),
			"Tools/memtest/sub/x/boot.cfg": file(), // inside an entry: not scanned
		}, nil},
		{"empty", fstest.MapFS{
			"Empty":           dir(),
			"OnlyFiles/linux": file(),
			"Deep/er/still":   dir(),
			"Dir/boot.cfg":    dir(), // boot.cfg must be a file
		}, nil},
		{"invalid", fstest.MapFS{
			"Debian/13/boot.cfg":     file(),
			"bad name/boot.cfg":      file(),
			".hidden/boot.cfg":       file(),
			"Debian/x'y/boot.cfg":    file(),
			"Debian/$(cmd)/boot.cfg": file(),
			"memtest86+/boot.cfg":    file(),
		}, []string{"bad name", ".hidden", "Debian/x'y", "Debian/$(cmd)", "memtest86+"}},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			var logs bytes.Buffer
			logger := slog.New(slog.NewTextHandler(&logs, &slog.HandlerOptions{Level: slog.LevelWarn}))
			entries, err := Scan(c.fsys, logger)
			if err != nil {
				t.Fatal(err)
			}
			out := Render(entries, 30)
			golden(t, c.name+".cfg", out)
			for _, w := range c.warnings {
				if !strings.Contains(logs.String(), w) {
					t.Errorf("no warning for %q in:\n%s", w, logs.String())
				}
			}
			if c.warnings == nil && logs.Len() > 0 {
				t.Errorf("unexpected warnings:\n%s", logs.String())
			}
			// Local disk is always the default, and the first entry.
			s := string(out)
			if !strings.Contains(s, "\nset default=local\n") ||
				!strings.Contains(s, "menuentry 'Boot from local disk' --id local {\n\texit\n}") ||
				strings.Index(s, "menuentry") != strings.Index(s, "menuentry 'Boot from local disk'") {
				t.Errorf("local disk is not the first, default entry:\n%s", s)
			}
		})
	}
}

func TestStub(t *testing.T) {
	golden(t, "stub-auto.cfg", Stub("Mennotech Provisioning", ""))
	golden(t, "stub-advertise.cfg", Stub("Mennotech Provisioning", "pxe.example.net"))
}
