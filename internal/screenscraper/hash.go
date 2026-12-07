package screenscraper

import (
	"crypto/md5"
	"crypto/sha1"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"hash/crc32"
	"io"
	"log"
	"os"
	"path/filepath"
	"strings"
	"sync"
)

// maxHashSize is the size of the largest file that is hashed. Larger files, such as
// disc images, take too long to read on a handheld, and are identified by name.
const maxHashSize = 64 << 20

// unhashedExtensions are files that describe a game kept in other files, so their
// own hashes identify nothing.
var unhashedExtensions = map[string]bool{
	".ccd": true,
	".cue": true,
	".gdi": true,
	".m3u": true,
}

// romFile identifies a rom file to ScreenScraper.
type romFile struct {
	Name string
	// Folder is set for a game kept in a folder, which has no size or hashes.
	Folder bool
	Size   int64
	CRC    string
	MD5    string
	SHA1   string
}

type hashEntry struct {
	Size    int64  `json:"size"`
	ModTime int64  `json:"mtime"`
	CRC     string `json:"crc"`
	MD5     string `json:"md5"`
	SHA1    string `json:"sha1"`
}

// hashCache keeps the hashes of rom files by their absolute path, size and
// modification time, saving them after each file is hashed.
type hashCache struct {
	path    string
	mu      sync.Mutex
	entries map[string]hashEntry
}

func loadHashCache(path string) *hashCache {
	cache := &hashCache{path: path, entries: map[string]hashEntry{}}
	if path == "" {
		return cache
	}
	if content, err := os.ReadFile(path); err == nil {
		if err := json.Unmarshal(content, &cache.entries); err != nil {
			log.Printf("ignoring the hash cache: %v", err)
			cache.entries = map[string]hashEntry{}
		}
	}
	return cache
}

func (h *hashCache) get(path string, info os.FileInfo) (hashEntry, bool) {
	h.mu.Lock()
	defer h.mu.Unlock()
	entry, exists := h.entries[path]
	return entry, exists && entry.Size == info.Size() && entry.ModTime == info.ModTime().UnixNano()
}

func (h *hashCache) put(path string, entry hashEntry) {
	h.mu.Lock()
	defer h.mu.Unlock()
	h.entries[path] = entry
	if h.path == "" {
		return
	}

	content, err := json.Marshal(h.entries)
	if err == nil {
		err = writeFile(h.path, content)
	}
	if err != nil {
		log.Printf("unable to save the hash cache: %v", err)
	}
}

// identify returns what identifies a rom to ScreenScraper.
func (h *hashCache) identify(path string) (romFile, error) {
	info, err := os.Stat(path)
	if err != nil {
		return romFile{}, err
	}

	rom := romFile{Name: filepath.Base(path)}
	if info.IsDir() {
		rom.Folder = true
		return rom, nil
	}
	rom.Size = info.Size()
	if rom.Size > maxHashSize || unhashedExtensions[strings.ToLower(filepath.Ext(path))] {
		return rom, nil
	}

	entry, cached := h.get(path, info)
	if !cached {
		if entry, err = hashFile(path); err != nil {
			return romFile{}, err
		}
		entry.Size, entry.ModTime = info.Size(), info.ModTime().UnixNano()
		h.put(path, entry)
	}
	rom.CRC, rom.MD5, rom.SHA1 = entry.CRC, entry.MD5, entry.SHA1
	return rom, nil
}

// hashFile reads a file once for its crc32, md5 and sha1.
func hashFile(path string) (hashEntry, error) {
	file, err := os.Open(path)
	if err != nil {
		return hashEntry{}, err
	}
	defer file.Close()

	crc, md5Sum, sha1Sum := crc32.NewIEEE(), md5.New(), sha1.New()
	if _, err := io.Copy(io.MultiWriter(crc, md5Sum, sha1Sum), file); err != nil {
		return hashEntry{}, err
	}
	return hashEntry{
		CRC:  fmt.Sprintf("%08X", crc.Sum32()),
		MD5:  hex.EncodeToString(md5Sum.Sum(nil)),
		SHA1: hex.EncodeToString(sha1Sum.Sum(nil)),
	}, nil
}

// writeFile replaces a file with the given content, so that it is never left half
// written.
func writeFile(path string, content []byte) error {
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		return err
	}
	temporary := path + ".tmp"
	if err := os.WriteFile(temporary, content, 0o644); err != nil {
		return err
	}
	return os.Rename(temporary, path)
}
