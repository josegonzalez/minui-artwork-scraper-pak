package main

import (
	"crypto/x509"
	"errors"
	"fmt"
	"io"
	"log"
	"os"
	"path/filepath"
	"strings"

	"github.com/josegonzalez/minui-artwork-scraper-pak/internal/matcher"
	"github.com/josegonzalez/minui-artwork-scraper-pak/internal/screenscraper"
	"github.com/josegonzalez/minui-artwork-scraper-pak/internal/source"
)

// screenScraperURL is the url of the ScreenScraper api, replaced in tests.
var screenScraperURL = screenscraper.DefaultBaseURL

// newScreenScraperClient returns a ScreenScraper client using the credentials saved
// in a settings folder.
func newScreenScraperClient(roots *x509.CertPool, credentialsDir, softName string) *screenscraper.Client {
	client := screenscraper.NewClient(roots, screenscraper.ReadCredentials(credentialsDir))
	client.BaseURL = screenScraperURL
	client.SoftName = softName
	return client
}

// scrape describes the roms to match on ScreenScraper.
type scrape struct {
	// tag is the known tag the folder tag is matched with.
	tag string
	// folderTag is the tag of the rom folder, shown in messages.
	folderTag string
	artType   string
	region    string
	romDir    string
	lines     []string
	output    string
}

// matchScreenScraper looks up roms on ScreenScraper and writes the urls of their
// images. Lookups that were stopped by an error leave matches missing.
func matchScreenScraper(client *screenscraper.Client, s scrape, stdout io.Writer) int {
	if !client.HasDevCredentials() {
		fmt.Fprintln(stdout, "Set the ScreenScraper developer id and password in Settings")
		return exitFailure
	}

	paths, names := matcher.ParseRoms(s.lines)
	var roms []screenscraper.Rom
	for _, path := range paths {
		system, id := screenscraper.System(s.tag, filepath.Base(path))
		if id == 0 {
			continue
		}
		roms = append(roms, screenscraper.Rom{
			Path:        path,
			File:        filepath.Join(s.romDir, path),
			DisplayName: names[path],
			Tag:         s.tag,
			System:      system,
			SystemID:    id,
		})
	}
	if len(roms) == 0 && len(paths) > 0 {
		fmt.Fprintf(stdout, "ScreenScraper has no system for %s\n", s.folderTag)
		return exitFailure
	}

	games := map[string]*screenscraper.Game{}
	err := client.CheckAccount()
	if err == nil {
		games, err = client.LookupAll(roms)
	}

	var output strings.Builder
	matched := 0
	for _, rom := range roms {
		game := games[rom.Path]
		if game == nil {
			continue
		}
		if url := game.MediaURL(s.artType, screenscraper.RegionOrder(filepath.Base(rom.Path), s.region)); url != "" {
			fmt.Fprintf(&output, "%s\t%s\n", rom.Path, url)
			matched++
		}
	}

	var messages []string
	if client.AccountRejected {
		messages = append(messages, "The ScreenScraper account was rejected")
	}
	if err != nil {
		messages = append(messages, screenScraperMessage(err))
	}
	if len(messages) > 0 {
		fmt.Fprintln(stdout, strings.Join(messages, ". "))
	}

	// an error that stopped every lookup is shown rather than an empty match list
	if err != nil && matched == 0 {
		return exitFailure
	}
	if err := os.WriteFile(s.output, []byte(output.String()), 0o644); err != nil {
		log.Print(err)
		return exitFailure
	}
	if err != nil {
		return exitIncomplete
	}
	return exitSuccess
}

// screenScraperMessage returns the message to show when lookups failed.
func screenScraperMessage(err error) string {
	switch {
	case errors.Is(err, screenscraper.ErrDevCredentials):
		return "The ScreenScraper developer credentials were rejected"
	case errors.Is(err, screenscraper.ErrBlacklisted):
		return "ScreenScraper blocked this version of Artwork Scraper"
	case errors.Is(err, screenscraper.ErrMembersOnly):
		return "ScreenScraper is only open to members right now, set an account in Settings"
	case errors.Is(err, screenscraper.ErrClosed):
		return "ScreenScraper is closed, try again later"
	case errors.Is(err, screenscraper.ErrQuota):
		return "ScreenScraper daily limit reached, try again tomorrow"
	case errors.Is(err, screenscraper.ErrTooManyUnknown):
		return "Too many unknown roms on ScreenScraper today, try again tomorrow"
	case errors.Is(err, source.ErrClock):
		return "Secure connection failed, check the date and time"
	}
	return "Some roms could not be looked up on ScreenScraper"
}

// fetch downloads a ScreenScraper image, exiting like curl does when the clock is
// wrong.
func fetch(client *screenscraper.Client, url, output string) int {
	if !client.HasDevCredentials() {
		log.Print("the ScreenScraper developer credentials are not set")
		return exitFailure
	}
	if err := client.Fetch(url, output); err != nil {
		log.Printf("unable to download the image: %v", err)
		if errors.Is(err, source.ErrClock) {
			return exitCertificate
		}
		return exitFailure
	}
	return exitSuccess
}
