package screenscraper

import (
	"crypto/sha1"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"log"
	"os"
	"path/filepath"
	"time"
)

// missLifetime is how long a rom ScreenScraper does not know is not looked up again.
// Games that were found are kept until the cache is cleared.
const missLifetime = 7 * 24 * time.Hour

// lookupEntry is a cached lookup. A nil game is a rom that was not found.
type lookupEntry struct {
	Time time.Time `json:"time"`
	Game *Game     `json:"game"`
}

// lookupPath returns where the lookup of a rom is cached, or an empty string when
// lookups are not cached.
func (c *Client) lookupPath(rom Rom, file romFile) string {
	if c.CacheDir == "" {
		return ""
	}
	key := fmt.Sprintf("%s\x00%t\x00%d\x00%s\x00%s\x00%s\x00%s", file.Name, file.Folder, file.Size, file.CRC, file.MD5, file.SHA1, rom.DisplayName)
	sum := sha1.Sum([]byte(key))
	return filepath.Join(c.CacheDir, fmt.Sprint(rom.SystemID), hex.EncodeToString(sum[:])+".json")
}

// readLookup returns a cached lookup, and whether there is one that is still valid.
func (c *Client) readLookup(path string) (*Game, bool) {
	if path == "" {
		return nil, false
	}
	content, err := os.ReadFile(path)
	if err != nil {
		return nil, false
	}

	var entry lookupEntry
	if err := json.Unmarshal(content, &entry); err != nil {
		return nil, false
	}
	if entry.Game == nil && c.now().Sub(entry.Time) > missLifetime {
		return nil, false
	}
	return entry.Game, true
}

func (c *Client) writeLookup(path string, game *Game) {
	if path == "" {
		return
	}
	content, err := json.Marshal(lookupEntry{Time: c.now(), Game: game})
	if err == nil {
		err = writeFile(path, content)
	}
	if err != nil {
		log.Printf("unable to cache a lookup: %v", err)
	}
}
