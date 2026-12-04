package source

import (
	"fmt"
	"log"
	"regexp"
	"strings"

	"github.com/josegonzalez/minui-artwork-scraper-pak/internal/matcher"
)

var (
	datGame     = regexp.MustCompile(`(?ms)^game \($(.*?)^\)`)
	datGameName = regexp.MustCompile(`(?m)^\s*name "((?:[^"\\]|\\.)*)"`)
	datRomName  = regexp.MustCompile(`(?m)^\s*rom \( name (\S+)\.zip `)
)

// ArcadeTitles returns the game titles of arcade short names such as sf2, from the
// FinalBurn Neo dat.
func (c *Client) ArcadeTitles() (map[string]string, error) {
	path := c.cachePath("FBNeo - Arcade Games.dat")
	if titles := readCache(path, false); titles != nil {
		return titles.URLs, nil
	}

	titles, err := c.fetchArcadeTitles()
	if err == nil {
		writeCache(path, titles)
		return titles.URLs, nil
	}

	log.Printf("unable to fetch arcade titles: %v", err)
	if titles := readCache(path, true); titles != nil {
		return titles.URLs, nil
	}
	return nil, err
}

func (c *Client) fetchArcadeTitles() (*matcher.Listing, error) {
	body, err := c.get(c.datURL, "")
	if err != nil {
		return nil, err
	}

	titles := parseDat(string(body))
	if len(titles.Names) == 0 {
		return nil, fmt.Errorf("%s did not list any games", c.datURL)
	}
	return titles, nil
}

// parseDat parses a clrmamepro dat into a listing of short names and game titles.
func parseDat(text string) *matcher.Listing {
	titles := &matcher.Listing{}
	for _, game := range datGame.FindAllStringSubmatch(text, -1) {
		name := datGameName.FindStringSubmatch(game[1])
		rom := datRomName.FindStringSubmatch(game[1])
		if name != nil && rom != nil {
			titles.Add(rom[1], strings.ReplaceAll(name[1], `\"`, `"`))
		}
	}
	return titles
}
