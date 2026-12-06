package source

import (
	"bufio"
	"log"
	"os"
	"path/filepath"
	"strings"
	"time"

	"github.com/josegonzalez/minui-artwork-scraper-pak/internal/matcher"
)

// cacheLifetime is how long a cached listing is used without fetching it again.
const cacheLifetime = 24 * time.Hour

// cachePath returns the file a listing is cached in.
func (c *Client) cachePath(parts ...string) string {
	name := strings.Join(parts, ".")
	if _, rest, found := strings.Cut(name, "://"); found {
		name = rest
	}
	name = strings.Map(func(r rune) rune {
		if strings.ContainsRune(`/\:*?"<>|`, r) {
			return '_'
		}
		return r
	}, name)
	return filepath.Join(c.CacheDir, name+".txt")
}

// readCache reads a cached listing, or returns nil when there is none. Listings
// older than the cache lifetime are only read when stale is set.
func readCache(path string, stale bool) *matcher.Listing {
	info, err := os.Stat(path)
	if err != nil {
		return nil
	}

	// a file from the future means the clock was changed, so its age is unknown
	age := time.Since(info.ModTime())
	if !stale && (age > cacheLifetime || age < -time.Minute) {
		return nil
	}

	file, err := os.Open(path)
	if err != nil {
		return nil
	}
	defer file.Close()

	listing := &matcher.Listing{}
	scanner := bufio.NewScanner(file)
	for scanner.Scan() {
		if name, value, found := strings.Cut(scanner.Text(), "\t"); found {
			listing.Add(name, value)
		}
	}
	if scanner.Err() != nil || len(listing.Names) == 0 {
		return nil
	}
	return listing
}

// writeCache caches a listing. Failures are only logged, as the listing can still be
// used.
func writeCache(path string, listing *matcher.Listing) {
	var content strings.Builder
	for _, name := range listing.Names {
		content.WriteString(name + "\t" + listing.URLs[name] + "\n")
	}

	err := os.MkdirAll(filepath.Dir(path), 0o755)
	if err == nil {
		err = os.WriteFile(path+".tmp", []byte(content.String()), 0o644)
	}
	if err == nil {
		err = os.Rename(path+".tmp", path)
	}
	if err != nil {
		log.Printf("unable to cache listing: %v", err)
	}
}
