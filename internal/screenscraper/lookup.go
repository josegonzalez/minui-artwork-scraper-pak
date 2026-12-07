package screenscraper

import (
	"encoding/json"
	"errors"
	"fmt"
	"log"
	"net/url"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/josegonzalez/minui-artwork-scraper-pak/internal/matcher"
)

var (
	searchTags = regexp.MustCompile(`\s*[(\[][^)\]]*[)\]]`)
	// subtitleSeparator separates a title from its subtitle, as in "Title: Subtitle"
	// or "Title : Subtitle"
	subtitleSeparator = regexp.MustCompile(`\s*:\s+`)
)

// Rom is a rom to look up.
type Rom struct {
	// Path is the rom's path relative to the rom folder.
	Path string
	// File is the rom's path on disk, read to hash it.
	File string
	// DisplayName is the name map.txt gives the rom, if any.
	DisplayName string
	// Tag is the tag of the rom folder.
	Tag string
	// System is the libretro system of the rom, and SystemID its ScreenScraper id.
	System   string
	SystemID int
}

type gameAnswer struct {
	ID     string  `json:"id"`
	Names  []name  `json:"noms"`
	Medias []Media `json:"medias"`
}

type name struct {
	Text string `json:"text"`
}

func (g gameAnswer) game() *Game {
	game := &Game{ID: g.ID}
	for _, media := range g.Medias {
		if media.URL = stripCredentials(media.URL); media.URL != "" {
			game.Medias = append(game.Medias, media)
		}
	}
	return game
}

// fatal reports whether an error stops every other lookup.
func fatal(err error) bool {
	for _, stop := range []error{ErrQuota, ErrDevCredentials, ErrMembersOnly, ErrClosed, ErrBlacklisted, ErrTooManyUnknown} {
		if errors.Is(err, stop) {
			return true
		}
	}
	return false
}

// LookupAll looks up roms, running as many lookups at once as the account allows. It
// returns the games found by rom path. The error joins the errors of the lookups
// that failed, and once an error stops the lookups, no other rom is looked up.
func (c *Client) LookupAll(roms []Rom) (map[string]*Game, error) {
	if c.hashes == nil {
		hashPath := ""
		if c.CacheDir != "" {
			hashPath = filepath.Join(c.CacheDir, "hashes.json")
		}
		c.hashes = loadHashCache(hashPath)
	}

	var (
		mu      sync.Mutex
		ready   = sync.NewCond(&mu)
		active  int
		stopped error
		errs    []error
		games   = map[string]*Game{}
		wait    sync.WaitGroup
	)
	for _, rom := range roms {
		mu.Lock()
		for active >= c.workers() && stopped == nil {
			ready.Wait()
		}
		if stopped != nil {
			mu.Unlock()
			break
		}
		active++
		mu.Unlock()

		wait.Add(1)
		go func() {
			defer wait.Done()
			game, err := c.lookupRetrying(rom)

			mu.Lock()
			defer mu.Unlock()
			active--
			switch {
			case err != nil && fatal(err):
				if stopped == nil {
					stopped = err
				}
			case err != nil:
				log.Printf("unable to look up %s: %v", rom.Path, err)
				errs = append(errs, err)
			case game != nil:
				games[rom.Path] = game
			}
			ready.Broadcast()
		}()
	}
	wait.Wait()

	return games, errors.Join(append([]error{stopped}, errs...)...)
}

// lookupRetrying looks up a rom, trying again once, one lookup at a time, when too
// many lookups were running.
func (c *Client) lookupRetrying(rom Rom) (*Game, error) {
	game, err := c.Lookup(rom)
	if !errors.Is(err, ErrThreads) {
		return game, err
	}

	c.throttle()
	time.Sleep(c.retryDelay)
	return c.Lookup(rom)
}

// Lookup finds the game of a rom by its hashes, name and size, then by searching for
// its title. It returns nil without an error when ScreenScraper does not know it.
func (c *Client) Lookup(rom Rom) (*Game, error) {
	if c.hashes == nil {
		c.hashes = loadHashCache("")
	}
	file, err := c.hashes.identify(rom.File)
	if err != nil {
		return nil, err
	}

	path := c.lookupPath(rom, file)
	if game, cached := c.readLookup(path); cached {
		return game, nil
	}

	game, err := c.identify(rom, file)
	if errors.Is(err, errNotFound) {
		game, err = c.search(rom)
	}
	if err != nil {
		return nil, err
	}
	c.writeLookup(path, game)
	return game, nil
}

// identify looks up a rom with jeuInfos.php.
func (c *Client) identify(rom Rom, file romFile) (*Game, error) {
	params := url.Values{}
	params.Set("systemeid", strconv.Itoa(rom.SystemID))
	params.Set("romnom", file.Name)
	if file.Folder {
		params.Set("romtype", "dossier")
	} else {
		params.Set("romtype", "rom")
		params.Set("romtaille", strconv.FormatInt(file.Size, 10))
	}
	if file.CRC != "" {
		params.Set("crc", file.CRC)
		params.Set("md5", file.MD5)
		params.Set("sha1", file.SHA1)
	}

	body, err := c.request("jeuInfos.php", params)
	if err != nil {
		return nil, err
	}
	var answer struct {
		Response struct {
			Game gameAnswer `json:"jeu"`
		} `json:"response"`
	}
	if err := json.Unmarshal(body, &answer); err != nil {
		return nil, fmt.Errorf("jeuInfos.php: %w", err)
	}
	if answer.Response.Game.ID == "" {
		return nil, errNotFound
	}
	return answer.Response.Game.game(), nil
}

// search looks for a rom's title with jeuRecherche.php, picking a result the same way
// thumbnails are matched.
func (c *Client) search(rom Rom) (*Game, error) {
	term := rom.DisplayName
	if term == "" {
		term = strings.TrimSuffix(filepath.Base(rom.Path), filepath.Ext(rom.Path))
	}
	term = strings.TrimSpace(searchTags.ReplaceAllString(term, ""))
	if term == "" {
		return nil, nil
	}

	params := url.Values{}
	params.Set("systemeid", strconv.Itoa(rom.SystemID))
	params.Set("recherche", term)
	body, err := c.request("jeuRecherche.php", params)
	if errors.Is(err, errNotFound) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}

	var answer struct {
		Response struct {
			Games []gameAnswer `json:"jeux"`
		} `json:"response"`
	}
	if err := json.Unmarshal(body, &answer); err != nil {
		return nil, fmt.Errorf("jeuRecherche.php: %w", err)
	}

	listing := &matcher.Listing{}
	for index, game := range answer.Response.Games {
		if game.ID == "" {
			continue
		}
		for _, name := range game.Names {
			if name.Text != "" {
				listing.Add(name.Text, strconv.Itoa(index))
			}
		}
	}
	if len(listing.Names) == 0 {
		return nil, nil
	}

	names := map[string]string{}
	if rom.DisplayName != "" {
		names[rom.Path] = rom.DisplayName
	}
	match := matcher.Match(rom.Tag, []string{rom.Path}, names, map[string]*matcher.Listing{rom.System: listing}, nil)[rom.Path]
	if index, err := strconv.Atoi(match); err == nil {
		return answer.Response.Games[index].game(), nil
	}
	if index := subtitledMatch(term, answer.Response.Games); index >= 0 {
		return answer.Response.Games[index].game(), nil
	}
	return nil, nil
}

// subtitledMatch returns the index of the only game whose title, without its
// subtitle, is the searched title, such as "Advance Wars 2 - Black Hole Rising" for
// "Advance Wars 2". It returns -1 when no game or several games are.
func subtitledMatch(term string, games []gameAnswer) int {
	key := matcher.TitleKey(term)
	if key == "" {
		return -1
	}

	found := -1
	for index, game := range games {
		for _, name := range game.Names {
			title, _, hasSubtitle := strings.Cut(subtitleSeparator.ReplaceAllString(name.Text, " - "), " - ")
			if !hasSubtitle || matcher.TitleKey(title) != key {
				continue
			}
			if found >= 0 && found != index {
				return -1
			}
			found = index
		}
	}
	return found
}
