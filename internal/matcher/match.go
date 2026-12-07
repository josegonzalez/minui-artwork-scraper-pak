// Package matcher matches rom filenames to libretro thumbnails.
package matcher

import (
	"maps"
	"path"
	"slices"
	"strings"
)

// minMatchScore is the score from 0 to 100 a title needs to be fuzzy matched.
const minMatchScore = 90

// arcadeTag is the tag whose roms are arcade rom sets named by their short name.
const arcadeTag = "FBN"

// Listing holds the thumbnails of a system.
type Listing struct {
	// Names are the thumbnail names in the order they were listed.
	Names []string
	// URLs maps thumbnail names to image urls.
	URLs map[string]string
}

// Add adds a thumbnail, keeping the existing url of a name that was already added.
func (l *Listing) Add(name, url string) {
	if _, exists := l.URLs[name]; exists {
		return
	}
	if l.URLs == nil {
		l.URLs = map[string]string{}
	}
	l.Names = append(l.Names, name)
	l.URLs[name] = url
}

// FilterRoms returns the files that are roms. Files are paths relative to the rom
// folder, and those inside hidden or disabled folders are left out.
func FilterRoms(files []string) []string {
	var roms []string
	for _, file := range files {
		file = strings.TrimSpace(file)
		if file == "" || !isRom(file) {
			continue
		}
		roms = append(roms, file)
	}
	return roms
}

// isRom reports whether a path relative to the rom folder is a rom.
func isRom(file string) bool {
	for segment := range strings.SplitSeq(file, "/") {
		if strings.HasPrefix(segment, ".") || strings.HasSuffix(segment, ".disabled") {
			return false
		}
	}
	name := path.Base(file)
	return name != "map.txt" && name != "neogeo.zip"
}

// ParseRoms parses lines of rom paths relative to the rom folder, each optionally
// followed by a tab and the display name map.txt gives the rom. It returns the roms, along with their display
// names. Roms map.txt hides, with a display name starting with a period, are left
// out.
func ParseRoms(lines []string) ([]string, map[string]string) {
	var files []string
	names := map[string]string{}
	for _, line := range lines {
		file, name, _ := strings.Cut(line, "\t")
		file, name = strings.TrimSpace(file), strings.TrimSpace(name)
		if strings.HasPrefix(name, ".") {
			continue
		}
		files = append(files, file)
		if name != "" {
			names[file] = name
		}
	}
	return FilterRoms(files), names
}

// NeedsArcadeTitles reports whether any of a tag's roms can only be matched through
// the titles of arcade short names.
func NeedsArcadeTitles(tag string, roms []string) bool {
	return tag == arcadeTag && slices.ContainsFunc(roms, func(rom string) bool { return isShortName(path.Base(rom)) })
}

// Match matches roms to thumbnails, returning a mapping of rom path to image url.
// Roms are paths relative to the rom folder, matched by their display name in names
// first, then by their filename. The listings are keyed by system, and arcadeTitles
// maps arcade short names to game titles.
func Match(tag string, roms []string, names map[string]string, listings map[string]*Listing, arcadeTitles map[string]string) map[string]string {
	systems := Systems(tag)

	// a name listed by several systems uses the image of the first system
	all := &Listing{}
	for _, system := range systems {
		if listing := listings[system]; listing != nil {
			for _, name := range listing.Names {
				all.Add(name, listing.URLs[name])
			}
		}
	}

	// display names are titles rather than arcade short names, even when they are a
	// single word
	matches := map[string]string{}
	aliases := map[string][]string{}
	var aliasNames []string
	for _, rom := range roms {
		if name := names[rom]; name != "" {
			alias := namedTitle(path.Base(rom), name)
			if aliases[alias] == nil {
				aliasNames = append(aliasNames, alias)
			}
			aliases[alias] = append(aliases[alias], rom)
		}
	}
	for alias, url := range matchSystems(aliasNames, systems, listings, all) {
		for _, rom := range aliases[alias] {
			matches[rom] = url
		}
	}

	// roms in different subfolders with the same filename are matched once
	paths := map[string][]string{}
	var files []string
	for _, rom := range roms {
		if matches[rom] != "" {
			continue
		}
		file := path.Base(rom)
		if paths[file] == nil {
			files = append(files, file)
		}
		paths[file] = append(paths[file], rom)
	}

	fileMatches := map[string]string{}
	if tag == arcadeTag {
		files = matchArcadeNames(files, all, arcadeTitles, fileMatches)
	}
	maps.Copy(fileMatches, matchSystems(files, systems, listings, all))
	for file, url := range fileMatches {
		for _, rom := range paths[file] {
			matches[rom] = url
		}
	}
	return matches
}

// matchSystems matches roms against the system of their file extension, then
// against every system, returning a mapping of rom filename to image url.
func matchSystems(roms, systems []string, listings map[string]*Listing, all *Listing) map[string]string {
	matches := map[string]string{}
	bySystem := map[string][]string{}
	for _, rom := range roms {
		if system := ExtensionSystem(rom, systems); system != "" {
			bySystem[system] = append(bySystem[system], rom)
		}
	}
	for system, systemRoms := range bySystem {
		if listing := listings[system]; listing != nil {
			for rom, name := range matchNames(systemRoms, listing.Names, true) {
				matches[rom] = listing.URLs[name]
			}
		}
	}

	unmatched := slices.DeleteFunc(slices.Clone(roms), func(rom string) bool { return matches[rom] != "" })
	for rom, name := range matchNames(unmatched, all.Names, true) {
		matches[rom] = all.URLs[name]
	}
	return matches
}

// namedTitle returns the name a rom is matched by when it has a display name. The
// display name is given the tags of the rom filename when it has none, so that the
// right variant is picked, and the extension of the rom filename.
func namedTitle(rom, name string) string {
	if len(gameTags(name)) == 0 {
		for _, group := range tagGroup.FindAllString(stripExtension(rom), -1) {
			name += " " + group
		}
	}
	if index := strings.LastIndexByte(rom, '.'); index >= 0 && consistsOf(rom[index+1:], isWord) {
		name += rom[index:]
	}
	return name
}

// matchArcadeNames matches arcade short names through their titles, adding to
// matches. Short names are never fuzzy matched, as that picks unrelated games. The
// roms that are not short names are returned.
func matchArcadeNames(roms []string, listing *Listing, arcadeTitles, matches map[string]string) []string {
	var remaining []string
	titles := map[string]string{}
	for _, rom := range roms {
		if !isShortName(rom) {
			remaining = append(remaining, rom)
		} else if title, exists := arcadeTitles[stripExtension(rom)]; exists {
			titles[rom] = title
		}
	}

	// thumbnails of titles with a colon use either an underscore or a dash
	for _, colon := range []string{": ", " - "} {
		aliases := map[string][]string{}
		for rom, title := range titles {
			if matches[rom] == "" {
				alias := strings.ReplaceAll(title, ": ", colon) + ".zip"
				aliases[alias] = append(aliases[alias], rom)
			}
		}

		names := make([]string, 0, len(aliases))
		for alias := range aliases {
			names = append(names, alias)
		}
		for alias, name := range matchNames(names, listing.Names, false) {
			for _, rom := range aliases[alias] {
				matches[rom] = listing.URLs[name]
			}
		}
	}
	return remaining
}

// matchNames matches roms to thumbnail names, returning a mapping of rom filename to
// thumbnail name.
func matchNames(roms, names []string, fuzzy bool) map[string]string {
	matches := map[string]string{}
	if len(roms) == 0 {
		return matches
	}

	thumbnails := make(map[string]bool, len(names))
	namesByTitle := make(map[string][]string, len(names))
	namesByKey := make(map[string][]string, len(names))
	var titles []string
	for _, name := range names {
		thumbnails[name] = true
		title := matchTitle(name)
		if namesByTitle[title] == nil {
			titles = append(titles, title)
		}
		namesByTitle[title] = append(namesByTitle[title], name)
		key := titleKey(title)
		namesByKey[key] = append(namesByKey[key], name)
	}

	// match the thumbnail names RetroArch looks up, then the closest variant of the
	// same title. titles matched here are left out of fuzzy matching.
	claimed := map[string]bool{}
	var unmatched []string
	for _, rom := range roms {
		match := thumbnailName(rom)
		if !thumbnails[match] {
			match = shortThumbnailName(rom)
		}
		if !thumbnails[match] {
			variants := namesByKey[titleKey(romTitle(rom))]
			if len(variants) == 0 {
				unmatched = append(unmatched, rom)
				continue
			}
			match = bestVariant(rom, variants)
		}

		matches[rom] = match
		claimed[matchTitle(match)] = true
	}

	if !fuzzy || len(unmatched) == 0 {
		return matches
	}

	// titles with different numbers are different games in a series, so only titles
	// with the same numbers are fuzzy matched
	titlesByNumbers := map[string][]*fuzzyTitle{}
	for _, title := range titles {
		if !claimed[title] && isFuzzyCandidate(title) {
			numbers := titleNumbers(title)
			titlesByNumbers[numbers] = append(titlesByNumbers[numbers], newFuzzyTitle(title))
		}
	}

	for _, rom := range unmatched {
		title := romTitle(rom)
		if match := fuzzyMatch(title, titlesByNumbers[titleNumbers(title)]); match != nil {
			matches[rom] = bestVariant(rom, namesByTitle[match.title])
		}
	}
	return matches
}

// bestVariant picks the thumbnail whose tags best match the tags of a rom.
//
// Candidates sharing the most tags with the rom win, then those with the fewest tags
// the rom does not have. Ties are broken by the similarity of the full names, then
// alphabetically.
func bestVariant(rom string, candidates []string) string {
	name := thumbnailName(rom)
	tags := gameTags(name)

	best := ""
	var bestScore [3]int
	for _, candidate := range slices.Sorted(slices.Values(candidates)) {
		shared, extra := 0, 0
		for tag := range gameTags(candidate) {
			if tags[tag] {
				shared++
			} else {
				extra++
			}
		}

		score := [3]int{shared, -extra, ratio(name, candidate)}
		if best == "" || slices.Compare(score[:], bestScore[:]) > 0 {
			best, bestScore = candidate, score
		}
	}
	return best
}
