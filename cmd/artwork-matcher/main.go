// Command artwork-matcher matches the roms of an emulator to thumbnail urls.
//
// Matches are written to a file as tab-separated rom paths and image urls. Rom paths
// are relative to the rom folder, so that roms in subfolders are matched by their
// filename. A message for the user, if any, is printed to stdout, and logs to
// stderr.
package main

import (
	"crypto/x509"
	"errors"
	"flag"
	"fmt"
	"io"
	"log"
	"os"
	"strings"

	"github.com/josegonzalez/minui-artwork-scraper-pak/internal/matcher"
	"github.com/josegonzalez/minui-artwork-scraper-pak/internal/screenscraper"
	"github.com/josegonzalez/minui-artwork-scraper-pak/internal/source"
)

const (
	exitSuccess = 0
	// exitFailure means no matches were written.
	exitFailure = 1
	exitUsage   = 2
	// exitIncomplete means matches were written, but some may be missing.
	exitIncomplete = 3
	// exitCertificate means a download failed because the clock is wrong. It is the
	// exit code of curl when a certificate check fails.
	exitCertificate = 60
)

const (
	sourceLibretro      = "libretro"
	sourceScreenScraper = "screenscraper"
)

var foldersByType = map[string]string{
	"boxart": "Named_Boxarts",
	"snap":   "Named_Snaps",
	"title":  "Named_Titles",
}

func main() {
	os.Exit(run(os.Args[1:], os.Stdout, os.Stderr))
}

func run(args []string, stdout, stderr io.Writer) int {
	log.SetOutput(stderr)
	log.SetFlags(0)

	flags := flag.NewFlagSet("artwork-matcher", flag.ContinueOnError)
	flags.SetOutput(stderr)
	tag := flags.String("tag", "", "tag of the rom folder, such as GBA")
	artType := flags.String("type", "snap", "artwork type: boxart, snap or title")
	romsFile := flags.String("roms", "", "file with a rom path relative to the rom folder per line, optionally followed by a tab and its display name")
	hostsFile := flags.String("hosts", "", "file with a thumbnail host per line, in the order to list them")
	outputFile := flags.String("output", "", "file to write matches to")
	cacheDir := flags.String("cache", "", "directory to cache listings in")
	caFile := flags.String("cacert", "", "file with the certificates to check hosts against")
	tokenFile := flags.String("token", "", "file with a GitHub token, ignored when it does not exist")
	sourceName := flags.String("source", sourceLibretro, "where artwork comes from: libretro or screenscraper")
	credentialsDir := flags.String("credentials", "", "folder with the ScreenScraper credential files")
	romDir := flags.String("romdir", "", "rom folder the rom paths are relative to, read to hash roms for ScreenScraper")
	region := flags.String("region", "", "ScreenScraper region to prefer, after the regions of a rom")
	softName := flags.String("softname", "Artwork Scraper", "name ScreenScraper knows this software by")
	fetchURL := flags.String("fetch", "", "download this ScreenScraper image to -output instead of matching")
	tagMapFile := flags.String("tagmap", "", "file mapping a custom tag to a known tag per line, separated by a tab, ignored when it does not exist")
	listTags := flags.Bool("tags", false, "print the known tags and their systems instead of matching")
	resolve := flags.Bool("resolve", false, "print the known tag -tag is matched with instead of matching, exiting 1 when there is none")
	if err := flags.Parse(args); err != nil {
		return exitUsage
	}

	if *listTags {
		for _, known := range matcher.KnownTags() {
			fmt.Fprintf(stdout, "%s\t%s\n", known, strings.Join(matcher.Systems(known), ", "))
		}
		return exitSuccess
	}

	// roms are matched with the known tag their folder's tag is mapped to
	matchTag := matcher.ResolveTag(*tag, readTagMap(*tagMapFile))
	if *resolve {
		fmt.Fprintln(stdout, matchTag)
		if !matcher.IsKnownTag(matchTag) {
			return exitFailure
		}
		return exitSuccess
	}

	roots, err := readCertificates(*caFile)
	if err != nil {
		log.Print(err)
		return exitFailure
	}

	if *fetchURL != "" {
		client := newScreenScraperClient(roots, *credentialsDir, *softName)
		return fetch(client, *fetchURL, *outputFile)
	}

	switch *sourceName {
	case sourceLibretro:
	case sourceScreenScraper:
		if !screenscraper.IsArtType(*artType) {
			log.Printf("unknown artwork type %q", *artType)
			return exitUsage
		}
		lines, err := readLines(*romsFile)
		if err != nil {
			log.Print(err)
			return exitFailure
		}
		client := newScreenScraperClient(roots, *credentialsDir, *softName)
		client.CacheDir = *cacheDir
		return matchScreenScraper(client, scrape{
			tag: matchTag, folderTag: *tag, artType: *artType, region: *region, romDir: *romDir, lines: lines, output: *outputFile,
		}, stdout)
	default:
		log.Printf("unknown source %q", *sourceName)
		return exitUsage
	}

	folder := foldersByType[*artType]
	if folder == "" {
		log.Printf("unknown artwork type %q", *artType)
		return exitUsage
	}

	lines, err := readLines(*romsFile)
	if err != nil {
		log.Print(err)
		return exitFailure
	}
	hosts, err := readLines(*hostsFile)
	if err != nil {
		log.Print(err)
		return exitFailure
	}

	client := source.NewClient(roots)
	client.Hosts = hosts
	client.CacheDir = *cacheDir
	if token, err := readLines(*tokenFile); err == nil && len(token) > 0 {
		client.Token = token[0]
	}

	roms, names := matcher.ParseRoms(lines)
	matches, err := match(client, matchTag, folder, roms, names)

	var messages []string
	if client.TokenRejected {
		messages = append(messages, "The GitHub token was rejected")
	}
	if matches == nil {
		messages = append(messages, failureMessage(err))
	}
	if len(messages) > 0 {
		fmt.Fprintln(stdout, strings.Join(messages, ". "))
	}
	if matches == nil {
		return exitFailure
	}

	var output strings.Builder
	for _, rom := range roms {
		if url := matches[rom]; url != "" {
			fmt.Fprintf(&output, "%s\t%s\n", rom, url)
		}
	}
	if err := os.WriteFile(*outputFile, []byte(output.String()), 0o644); err != nil {
		log.Print(err)
		return exitFailure
	}

	if err != nil {
		return exitIncomplete
	}
	return exitSuccess
}

// match matches roms to image urls, using their display names first. An error is
// returned along with the matches when some may be missing, and without any when no
// thumbnails could be listed.
func match(client *source.Client, tag, folder string, roms []string, names map[string]string) (map[string]string, error) {
	var errs []error
	listings := map[string]*matcher.Listing{}
	for _, system := range matcher.Systems(tag) {
		listing, err := client.List(system, folder)
		if err != nil {
			errs = append(errs, err)
		} else if listing != nil {
			listings[system] = listing
		}
	}
	if len(listings) == 0 && len(errs) > 0 {
		return nil, errors.Join(errs...)
	}

	var arcadeTitles map[string]string
	if matcher.NeedsArcadeTitles(tag, roms) {
		var err error
		if arcadeTitles, err = client.ArcadeTitles(); err != nil {
			errs = append(errs, err)
		}
	}
	return matcher.Match(tag, roms, names, listings, arcadeTitles), errors.Join(errs...)
}

// failureMessage returns the message to show when no thumbnails could be listed.
func failureMessage(err error) string {
	switch {
	// a response from GitHub means its certificate was valid, so the clock is right
	case errors.Is(err, source.ErrRateLimit):
		return "GitHub request limit reached, try again in an hour"
	case errors.Is(err, source.ErrClock):
		return "Secure connection failed, check the date and time"
	}
	return "Unable to fetch the list of artwork"
}

// readTagMap reads the tag mappings of a file, which are empty when it does not
// exist. Lines that are not a mapping to a known tag are logged and skipped.
func readTagMap(path string) map[string]string {
	if path == "" {
		return nil
	}
	lines, err := readLines(path)
	if err != nil {
		if !errors.Is(err, os.ErrNotExist) {
			log.Print(err)
		}
		return nil
	}

	tagMap, ignored := matcher.ParseTagMap(lines)
	for _, line := range ignored {
		log.Printf("ignoring tag mapping %q: expected a tag, a tab and a known tag", line)
	}
	return tagMap
}

// readLines returns the lines of a file that are not blank, without surrounding
// whitespace.
func readLines(path string) ([]string, error) {
	content, err := os.ReadFile(path)
	if err != nil {
		return nil, err
	}

	var lines []string
	for line := range strings.Lines(string(content)) {
		if line = strings.TrimSpace(line); line != "" {
			lines = append(lines, line)
		}
	}
	return lines, nil
}

// readCertificates reads a file of PEM certificates. The certificates of the system
// are used when there is no path.
func readCertificates(path string) (*x509.CertPool, error) {
	if path == "" {
		return nil, nil
	}

	content, err := os.ReadFile(path)
	if err != nil {
		return nil, err
	}
	roots := x509.NewCertPool()
	if !roots.AppendCertsFromPEM(content) {
		return nil, fmt.Errorf("%s does not contain any certificates", path)
	}
	return roots, nil
}
