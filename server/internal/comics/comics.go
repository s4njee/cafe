// Package comics reads CBZ archives: page order, page sizes and ComicInfo.xml.
//
// It replaces go-toolkit's image parser for CBZ (see docs/adr/0002): that parser
// panics on unrecognised entries such as Thumbs.db, sorts pages lexically
// ("10.jpg" before "2.jpg") and ignores ComicInfo.xml.
package comics

import (
	"archive/zip"
	"encoding/xml"
	"errors"
	"fmt"
	"image"
	_ "image/gif"  // page formats
	_ "image/jpeg" //
	_ "image/png"  //
	"io"
	"path"
	"sort"
	"strconv"
	"strings"
	"unicode"

	_ "golang.org/x/image/webp" // page format
)

// Page is one image in reading order.
type Page struct {
	Name   string // path inside the archive
	Width  int    // 0 if the format can't be decoded here (e.g. AVIF)
	Height int
	Size   int64
}

// Spread reports a landscape page, typically a double-page spread.
func (p Page) Spread() bool { return p.Width > 0 && p.Width > p.Height }

type Archive struct {
	zr    *zip.ReadCloser
	files map[string]*zip.File
	Pages []Page
	Info  *ComicInfo // nil if the archive has no ComicInfo.xml
	// CoverIndex is the FrontCover page from ComicInfo, else 0.
	CoverIndex int
}

var imageExts = map[string]bool{".jpg": true, ".jpeg": true, ".png": true, ".gif": true, ".webp": true, ".avif": true, ".bmp": true}

// ErrNoPages means the archive contains no images.
var ErrNoPages = errors.New("no images in archive")

// Open reads the archive's directory, filters out junk, orders pages naturally,
// reads each page's dimensions and parses ComicInfo.xml if present.
func Open(file string) (*Archive, error) {
	zr, err := zip.OpenReader(file)
	if err != nil {
		return nil, err
	}
	a := &Archive{zr: zr, files: map[string]*zip.File{}}
	var comicInfo *zip.File
	for _, f := range zr.File {
		if f.FileInfo().IsDir() || junk(f.Name) {
			continue
		}
		base := path.Base(f.Name)
		if strings.EqualFold(base, "ComicInfo.xml") && (comicInfo == nil || strings.Count(f.Name, "/") < strings.Count(comicInfo.Name, "/")) {
			comicInfo = f
			continue
		}
		if !imageExts[strings.ToLower(path.Ext(base))] {
			continue
		}
		a.files[f.Name] = f
		a.Pages = append(a.Pages, Page{Name: f.Name, Size: int64(f.UncompressedSize64)})
	}
	if len(a.Pages) == 0 {
		zr.Close()
		return nil, ErrNoPages
	}
	sort.SliceStable(a.Pages, func(i, j int) bool { return NaturalLess(a.Pages[i].Name, a.Pages[j].Name) })

	for i := range a.Pages {
		if cfg, err := a.decodeConfig(a.Pages[i].Name); err == nil {
			a.Pages[i].Width, a.Pages[i].Height = cfg.Width, cfg.Height
		}
	}
	if comicInfo != nil {
		if info, err := readComicInfo(comicInfo); err == nil {
			a.Info = info
			for _, p := range info.Pages {
				if strings.EqualFold(p.Type, "FrontCover") && p.Image >= 0 && p.Image < len(a.Pages) {
					a.CoverIndex = p.Image
					break
				}
			}
		}
	}
	return a, nil
}

func (a *Archive) Close() error { return a.zr.Close() }

func (a *Archive) decodeConfig(name string) (image.Config, error) {
	rc, err := a.files[name].Open()
	if err != nil {
		return image.Config{}, err
	}
	defer rc.Close()
	cfg, _, err := image.DecodeConfig(rc)
	return cfg, err
}

// OpenPage returns a reader for page n (0-based).
func (a *Archive) OpenPage(n int) (io.ReadCloser, Page, error) {
	if n < 0 || n >= len(a.Pages) {
		return nil, Page{}, fmt.Errorf("page %d out of range (0-%d)", n, len(a.Pages)-1)
	}
	p := a.Pages[n]
	rc, err := a.files[p.Name].Open()
	return rc, p, err
}

// junk filters macOS resource forks, hidden files and OS thumbnails.
func junk(name string) bool {
	for _, part := range strings.Split(name, "/") {
		if part == "__MACOSX" || strings.HasPrefix(part, ".") {
			return true
		}
	}
	switch strings.ToLower(path.Base(name)) {
	case "thumbs.db", "desktop.ini":
		return true
	}
	return false
}

// NaturalLess compares strings treating digit runs as numbers, case-insensitively:
// "page2" < "page10".
func NaturalLess(a, b string) bool {
	a, b = strings.ToLower(a), strings.ToLower(b)
	for a != "" && b != "" {
		ca, cb := chunk(a), chunk(b)
		a, b = a[len(ca):], b[len(cb):]
		if ca == cb {
			continue
		}
		da, db := isDigit(ca), isDigit(cb)
		if da && db {
			na, nb := strings.TrimLeft(ca, "0"), strings.TrimLeft(cb, "0")
			if len(na) != len(nb) {
				return len(na) < len(nb)
			}
			if na != nb {
				return na < nb
			}
			return len(ca) < len(cb) // "01" before "1"
		}
		return ca < cb
	}
	return len(a) < len(b)
}

func isDigit(s string) bool { return s != "" && s[0] >= '0' && s[0] <= '9' }

func chunk(s string) string {
	digit := isDigit(s)
	for i, r := range s {
		if (r >= '0' && r <= '9') != digit {
			return s[:i]
		}
	}
	return s
}

// ComicInfo is the subset of the Anansi ComicInfo.xml schema we use.
type ComicInfo struct {
	Title       string `xml:"Title"`
	Series      string `xml:"Series"`
	Number      string `xml:"Number"`
	Volume      string `xml:"Volume"`
	Summary     string `xml:"Summary"`
	Year        int    `xml:"Year"`
	Writer      string `xml:"Writer"`
	Penciller   string `xml:"Penciller"`
	Publisher   string `xml:"Publisher"`
	LanguageISO string `xml:"LanguageISO"`
	Manga       string `xml:"Manga"` // Yes | YesAndRightToLeft | No | Unknown
	Pages       []struct {
		Image int    `xml:"Image,attr"`
		Type  string `xml:"Type,attr"`
	} `xml:"Pages>Page"`
}

// RightToLeft reports manga reading order.
func (c *ComicInfo) RightToLeft() bool { return c != nil && strings.EqualFold(c.Manga, "YesAndRightToLeft") }

func readComicInfo(f *zip.File) (*ComicInfo, error) {
	rc, err := f.Open()
	if err != nil {
		return nil, err
	}
	defer rc.Close()
	var info ComicInfo
	if err := xml.NewDecoder(io.LimitReader(rc, 1<<20)).Decode(&info); err != nil {
		return nil, err
	}
	return &info, nil
}

// GuessFromFilename derives series and issue number from a file name like
// "Sample Series 012.cbz" or "Saga #3.cbz" when there is no ComicInfo.
func GuessFromFilename(name string) (series, number string) {
	stem := strings.TrimSuffix(path.Base(name), path.Ext(name))
	stem = strings.TrimSpace(stem)
	i := len(stem)
	for i > 0 && unicode.IsDigit(rune(stem[i-1])) {
		i--
	}
	if i == len(stem) || i == 0 {
		return "", ""
	}
	num := strings.TrimLeft(stem[i:], "0")
	if num == "" {
		num = "0"
	}
	series = strings.TrimRight(strings.TrimSpace(stem[:i]), " #-_.")
	if _, err := strconv.Atoi(num); err != nil || series == "" {
		return "", ""
	}
	return series, num
}

// ReadEntry opens one entry of the archive without listing or measuring pages
// (the page list is already in the database). Closing the reader closes the archive.
func ReadEntry(file, name string) (io.ReadCloser, int64, error) {
	zr, err := zip.OpenReader(file)
	if err != nil {
		return nil, 0, err
	}
	for _, f := range zr.File {
		if f.Name == name {
			rc, err := f.Open()
			if err != nil {
				zr.Close()
				return nil, 0, err
			}
			return &entryReader{rc, zr}, int64(f.UncompressedSize64), nil
		}
	}
	zr.Close()
	return nil, 0, fmt.Errorf("entry %q not found", name)
}

type entryReader struct {
	io.ReadCloser
	zr *zip.ReadCloser
}

func (e *entryReader) Close() error {
	err := e.ReadCloser.Close()
	if cerr := e.zr.Close(); err == nil {
		err = cerr
	}
	return err
}
