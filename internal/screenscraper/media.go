package screenscraper

import (
	"net/url"
	"regexp"
	"slices"
	"strings"
)

// mediaTypes maps artwork types to ScreenScraper media types.
var mediaTypes = map[string]string{
	"boxart":  "box-2D",
	"title":   "sstitle",
	"snap":    "ss",
	"mixrbv1": "mixrbv1",
	"mixrbv2": "mixrbv2",
}

// MixStyles are the mix images that can be downloaded.
var MixStyles = []string{"mixrbv2", "mixrbv1"}

// defaultRegions are the regions tried after those of a rom and the preferred one.
var defaultRegions = []string{"us", "wor", "eu", "jp", "ss"}

// regionsByTag maps the region tags of rom filenames to ScreenScraper regions, as
// listed by regionsListe.php.
var regionsByTag = map[string]string{
	"asia":           "asi",
	"australia":      "au",
	"brazil":         "br",
	"canada":         "ca",
	"china":          "cn",
	"europe":         "eu",
	"france":         "fr",
	"germany":        "de",
	"italy":          "it",
	"japan":          "jp",
	"korea":          "kr",
	"netherlands":    "nl",
	"russia":         "ru",
	"spain":          "sp",
	"sweden":         "se",
	"taiwan":         "tw",
	"uk":             "uk",
	"united kingdom": "uk",
	"usa":            "us",
	"world":          "wor",
}

// Regions are the regions that can be preferred.
var Regions = []string{"us", "eu", "jp", "wor", "fr", "de", "sp", "it", "uk", "br", "kr", "au", "asi", "cn", "tw"}

// credentialKeys are the query parameters of a media url that hold credentials or
// describe the software, which are added again for each download.
var credentialKeys = []string{"devid", "devpassword", "softname", "ssid", "sspassword", "output"}

var tagGroup = regexp.MustCompile(`\(([^()]*)\)`)

// Media is an image of a game.
type Media struct {
	Type   string `json:"type"`
	Parent string `json:"parent"`
	Region string `json:"region"`
	Format string `json:"format"`
	URL    string `json:"url"`
}

// Game is a game found on ScreenScraper, with media urls that hold no credentials.
type Game struct {
	ID     string  `json:"id"`
	Medias []Media `json:"medias"`
}

// IsArtType reports whether an artwork type can be downloaded from ScreenScraper.
func IsArtType(artType string) bool {
	return mediaTypes[artType] != ""
}

// stripCredentials removes the credentials from a media url. An empty string is
// returned for a url that cannot be parsed, so that it is never kept.
func stripCredentials(rawURL string) string {
	parsed, err := url.Parse(rawURL)
	if err != nil {
		return ""
	}
	query := parsed.Query()
	for _, key := range credentialKeys {
		query.Del(key)
	}
	parsed.RawQuery = query.Encode()
	return parsed.String()
}

// RegionOrder returns the regions to pick media from for a rom: those of its region
// tags, then the preferred region, then the default regions.
func RegionOrder(rom, preferred string) []string {
	var regions []string
	add := func(region string) {
		if region != "" && !slices.Contains(regions, region) {
			regions = append(regions, region)
		}
	}

	for _, group := range tagGroup.FindAllStringSubmatch(rom, -1) {
		for tag := range strings.SplitSeq(group[1], ",") {
			add(regionsByTag[strings.ToLower(strings.TrimSpace(tag))])
		}
	}
	if slices.Contains(Regions, preferred) {
		add(preferred)
	}
	for _, region := range defaultRegions {
		add(region)
	}
	return regions
}

// MediaURL returns the url of a game's image of an artwork type, from the first of
// the regions that has one, then from any region. A png is preferred over other
// formats of the same region.
func (g *Game) MediaURL(artType string, regions []string) string {
	mediaType := mediaTypes[artType]
	var candidates []Media
	for _, media := range g.Medias {
		if media.Type == mediaType && media.Parent == "jeu" && media.URL != "" {
			candidates = append(candidates, media)
		}
	}

	pick := func(matches func(Media) bool) string {
		found := ""
		for _, media := range candidates {
			if !matches(media) {
				continue
			}
			if media.Format == "png" {
				return media.URL
			}
			if found == "" {
				found = media.URL
			}
		}
		return found
	}

	for _, region := range regions {
		if found := pick(func(media Media) bool { return media.Region == region }); found != "" {
			return found
		}
	}
	return pick(func(Media) bool { return true })
}
