// Package menu scans the images/ tree and renders the GRUB configuration.
package menu

import (
	"io/fs"
	"log/slog"
	"regexp"
	"slices"
	"strings"
)

// BootFile marks a directory as a boot entry.
const BootFile = "boot.cfg"

// maxDepth bounds the scan, which also stops symlink loops.
const maxDepth = 8

// nameRe is the set of directory names that need no quoting in GRUB syntax.
var nameRe = regexp.MustCompile(`^[A-Za-z0-9._-]+$`)

// Entry is a boot entry (a directory with boot.cfg) or a submenu.
type Entry struct {
	Name     string  // directory name, used as the label
	Path     string  // slash-separated path below images/, e.g. "Debian/13"
	Children []Entry // set for submenus, nil for boot entries
}

// IsBoot reports whether the entry boots something rather than opening a submenu.
func (e Entry) IsBoot() bool { return e.Children == nil }

// Scan walks the images/ tree in fsys. A directory with boot.cfg is a boot
// entry, a directory containing entries is a submenu, and anything else is
// skipped. Directories with names outside [A-Za-z0-9._-] or starting with a
// dot are skipped with a warning.
func Scan(fsys fs.FS, logger *slog.Logger) ([]Entry, error) {
	return scanDir(fsys, ".", 0, logger)
}

func scanDir(fsys fs.FS, dir string, depth int, logger *slog.Logger) ([]Entry, error) {
	des, err := fs.ReadDir(fsys, dir)
	if err != nil {
		return nil, err
	}
	var out []Entry
	for _, de := range des {
		name := de.Name()
		p := name
		if dir != "." {
			p = dir + "/" + name
		}
		// Stat follows symlinks (within the root); regular files are not menu items.
		st, err := fs.Stat(fsys, p)
		if err != nil {
			logger.Warn("menu: skipping unreadable path", "path", p, "err", err)
			continue
		}
		if !st.IsDir() {
			continue
		}
		if strings.HasPrefix(name, ".") || !nameRe.MatchString(name) {
			logger.Warn("menu: skipping directory with unsupported name (allowed: A-Z a-z 0-9 . _ -, no leading dot)", "path", p)
			continue
		}
		if bst, err := fs.Stat(fsys, p+"/"+BootFile); err == nil && bst.Mode().IsRegular() {
			out = append(out, Entry{Name: name, Path: p})
			continue
		}
		if depth+1 >= maxDepth {
			logger.Warn("menu: skipping directory nested too deep", "path", p, "max_depth", maxDepth)
			continue
		}
		children, err := scanDir(fsys, p, depth+1, logger)
		if err != nil {
			logger.Warn("menu: skipping unreadable directory", "path", p, "err", err)
			continue
		}
		if len(children) == 0 {
			logger.Debug("menu: skipping directory without entries", "path", p)
			continue
		}
		out = append(out, Entry{Name: name, Path: p, Children: children})
	}
	slices.SortStableFunc(out, func(a, b Entry) int {
		if c := strings.Compare(strings.ToLower(a.Name), strings.ToLower(b.Name)); c != 0 {
			return c
		}
		return strings.Compare(a.Name, b.Name)
	})
	return out, nil
}
