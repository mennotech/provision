// Package config loads and validates the PXE server configuration.
package config

import (
	"bytes"
	"errors"
	"fmt"
	"io"
	"io/fs"
	"log/slog"
	"net"
	"os"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"

	"gopkg.in/yaml.v3"
)

// DefaultPath is where the systemd unit expects the configuration.
const DefaultPath = "/etc/provision-pxe/config.yaml"

type Config struct {
	HTTP    HTTP    `yaml:"http"`
	TFTP    TFTP    `yaml:"tftp"`
	Storage Storage `yaml:"storage"`
	Menu    Menu    `yaml:"menu"`
	Log     Log     `yaml:"log"`
}

type HTTP struct {
	Listen    string `yaml:"listen"`
	Advertise string `yaml:"advertise"`
}

type TFTP struct {
	Listen     string `yaml:"listen"`
	MaxBlksize int    `yaml:"max_blksize"`
	SinglePort bool   `yaml:"single_port"`
	// BareNameDir, if set, is searched for a bare file name that isn't in
	// the TFTP root (for DHCP servers that send the boot file only as option 67).
	BareNameDir string `yaml:"bare_name_dir"`
}

type Storage struct {
	Root string `yaml:"root"`
}

type Menu struct {
	Title          string `yaml:"title"`
	TimeoutSeconds int    `yaml:"timeout_seconds"`
}

type Log struct {
	Level string `yaml:"level"`
}

// Default returns the configuration used for any setting the file leaves out.
func Default() Config {
	return Config{
		HTTP:    HTTP{Listen: ":80"},
		TFTP:    TFTP{Listen: ":69", MaxBlksize: 1468},
		Storage: Storage{Root: "/srv/provision"},
		Menu:    Menu{Title: "Mennotech Provisioning", TimeoutSeconds: 30},
		Log:     Log{Level: "info"},
	}
}

// Load reads the YAML file at path over the defaults and validates the result.
// Unknown keys are errors so that typos don't silently fall back to defaults.
func Load(path string) (*Config, error) {
	data, err := os.ReadFile(path)
	if err != nil {
		return nil, fmt.Errorf("config: %w", err)
	}
	cfg := Default()
	dec := yaml.NewDecoder(bytes.NewReader(data))
	dec.KnownFields(true)
	if err := dec.Decode(&cfg); err != nil && !errors.Is(err, io.EOF) {
		return nil, fmt.Errorf("config %s: %w", path, err)
	}
	if err := cfg.Validate(); err != nil {
		return nil, fmt.Errorf("config %s: %w", path, err)
	}
	return &cfg, nil
}

// hostRe limits http.advertise to a hostname or IPv4 address: it is written
// into GRUB's config, so it must not carry quotes, spaces or variables.
var hostRe = regexp.MustCompile(`^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$`)

// Validate checks every setting and that the storage directories are readable.
func (c *Config) Validate() error {
	var errs []error
	if err := checkListen(c.HTTP.Listen); err != nil {
		errs = append(errs, fmt.Errorf("http.listen: %w", err))
	} else if _, port, _ := net.SplitHostPort(c.HTTP.Listen); port != "80" {
		errs = append(errs, fmt.Errorf("http.listen: %q: must use port 80, GRUB's (http,host) device has no port", c.HTTP.Listen))
	}
	if c.HTTP.Advertise != "" && !hostRe.MatchString(c.HTTP.Advertise) {
		errs = append(errs, fmt.Errorf("http.advertise: %q is not a hostname or IPv4 address (no port, no scheme)", c.HTTP.Advertise))
	}
	if err := checkListen(c.TFTP.Listen); err != nil {
		errs = append(errs, fmt.Errorf("tftp.listen: %w", err))
	}
	if d := c.TFTP.BareNameDir; d != "" && (!fs.ValidPath(d) || d == ".") {
		errs = append(errs, fmt.Errorf("tftp.bare_name_dir: %q must be a relative path inside the TFTP root, e.g. debian-installer/amd64", d))
	}
	if c.TFTP.MaxBlksize < 513 || c.TFTP.MaxBlksize > 65464 {
		errs = append(errs, fmt.Errorf("tftp.max_blksize: %d is outside 513..65464", c.TFTP.MaxBlksize))
	}
	if c.Menu.TimeoutSeconds <= 0 {
		errs = append(errs, fmt.Errorf("menu.timeout_seconds: must be positive, got %d", c.Menu.TimeoutSeconds))
	}
	if strings.ContainsAny(c.Menu.Title, "'\"\\$\n\r\t") {
		errs = append(errs, errors.New("menu.title: must not contain quotes, backslashes, $ or control characters"))
	}
	if _, err := ParseLevel(c.Log.Level); err != nil {
		errs = append(errs, fmt.Errorf("log.level: %w", err))
	}
	if c.Storage.Root == "" {
		errs = append(errs, errors.New("storage.root: must be set"))
	} else {
		for _, dir := range []string{c.TFTPRoot(), c.ImagesRoot()} {
			if err := checkDir(dir); err != nil {
				errs = append(errs, fmt.Errorf("storage.root: %w", err))
			}
		}
		if d := c.TFTP.BareNameDir; d != "" && fs.ValidPath(d) && d != "." {
			if err := checkDirInRoot(c.TFTPRoot(), d); err != nil {
				errs = append(errs, fmt.Errorf("tftp.bare_name_dir: %w", err))
			}
		}
	}
	return errors.Join(errs...)
}

// TFTPRoot is the directory served over TFTP.
func (c *Config) TFTPRoot() string { return filepath.Join(c.Storage.Root, "tftp") }

// ImagesRoot is the directory served over HTTP under /images/ and scanned for the menu.
func (c *Config) ImagesRoot() string { return filepath.Join(c.Storage.Root, "images") }

// ParseLevel maps the log.level setting to a slog level.
func ParseLevel(s string) (slog.Level, error) {
	switch strings.ToLower(s) {
	case "debug":
		return slog.LevelDebug, nil
	case "info", "":
		return slog.LevelInfo, nil
	case "warn", "warning":
		return slog.LevelWarn, nil
	case "error":
		return slog.LevelError, nil
	}
	return 0, fmt.Errorf("unknown level %q (debug, info, warn, error)", s)
}

func checkListen(addr string) error {
	_, port, err := net.SplitHostPort(addr)
	if err != nil {
		return fmt.Errorf("%q: %w", addr, err)
	}
	n, err := strconv.Atoi(port)
	if err != nil || n < 1 || n > 65535 {
		return fmt.Errorf("%q: port must be 1..65535", addr)
	}
	return nil
}

func checkDir(path string) error {
	f, err := os.Open(path)
	if err != nil {
		return err
	}
	return checkOpenDir(f, path)
}

// checkDirInRoot checks dir below root with the same os.Root confinement the
// server uses, so a symlink leaving the root fails here rather than at boot time.
func checkDirInRoot(root, dir string) error {
	r, err := os.OpenRoot(root)
	if err != nil {
		return err
	}
	defer r.Close()
	f, err := r.Open(dir)
	if err != nil {
		return err
	}
	return checkOpenDir(f, filepath.Join(root, dir))
}

func checkOpenDir(f *os.File, path string) error {
	defer f.Close()
	st, err := f.Stat()
	if err != nil {
		return err
	}
	if !st.IsDir() {
		return fmt.Errorf("%s is not a directory", path)
	}
	if _, err := f.ReadDir(1); err != nil && !errors.Is(err, io.EOF) {
		return fmt.Errorf("%s is not readable: %w", path, err)
	}
	return nil
}
