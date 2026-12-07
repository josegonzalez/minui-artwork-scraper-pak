package matcher

import (
	"regexp"
	"strconv"
	"strings"
	"unicode"
	"unicode/utf8"
)

// minFuzzyTitleLength is the number of letters and digits a title needs to be
// fuzzy matched, as shorter titles are contained in too many other titles.
const minFuzzyTitleLength = 4

var (
	parenthesisTag = regexp.MustCompile(`[\s\p{Z}]*\([^)]*\)`)
	bracketTag     = regexp.MustCompile(`[\s\p{Z}]*\[[^\]]*\]`)
	tagGroup       = regexp.MustCompile(`\(([^)]*)\)|\[([^\]]*)\]`)
	romanNumeral   = regexp.MustCompile(`^X{0,3}(?:IX|IV|V?I{0,3})$`)

	// alternateTitleSeparator separates the alternate names of a game, such as
	// "Tennis Ace _ Super Tennis" or "Davis Cup Tennis ~ Davis Cup World Tour".
	alternateTitleSeparator = regexp.MustCompile(`[\s\p{Z}]+[_~/][\s\p{Z}]+`)

	commonRenames = strings.NewReplacer("Megaman", "Mega Man")
)

// isAlphanumeric reports whether a rune is a letter or number in any script.
func isAlphanumeric(r rune) bool {
	return unicode.IsLetter(r) || unicode.IsNumber(r)
}

// isWord reports whether a rune is a letter, number or underscore.
func isWord(r rune) bool {
	return r == '_' || isAlphanumeric(r)
}

// consistsOf reports whether a string is not empty and only has matching runes.
func consistsOf(s string, match func(rune) bool) bool {
	return s != "" && strings.IndexFunc(s, func(r rune) bool { return !match(r) }) < 0
}

// isSanitized reports whether RetroArch replaces a character with an underscore in
// thumbnail filenames.
func isSanitized(r rune) bool {
	return strings.ContainsRune("&*/:`\"<>?\\|", r)
}

// replaceSanitized replaces the characters not allowed in thumbnail filenames.
func replaceSanitized(s string, replacement rune) string {
	return strings.Map(func(r rune) rune {
		if isSanitized(r) {
			return replacement
		}
		return r
	}, s)
}

// stripExtension removes the file extension from a rom filename, along with the
// ".1" romm adds to duplicate files such as "Mega Man X4 (USA).1.chd".
func stripExtension(game string) string {
	index := strings.LastIndexByte(game, '.')
	if index < 0 || !consistsOf(game[index+1:], isWord) {
		return game
	}

	stem := game[:index]
	duplicate := strings.LastIndexByte(stem, '.')
	if duplicate > 0 && stem[duplicate-1] == ')' && consistsOf(stem[duplicate+1:], unicode.IsDigit) {
		return stem[:duplicate]
	}
	return stem
}

// scrubName removes the tags in parentheses and brackets from a name.
func scrubName(name string) string {
	name = parenthesisTag.ReplaceAllString(name, "")
	name = bracketTag.ReplaceAllString(name, "")
	return strings.TrimSpace(commonRenames.Replace(name))
}

// mapWords replaces each run of word characters and hyphens in a string. Hyphens
// are included so that words such as X-Men are not seen as numerals.
func mapWords(s string, replace func(string) string) string {
	var result strings.Builder
	start := -1
	for index, r := range s {
		if isWord(r) || r == '-' {
			if start < 0 {
				start = index
			}
			continue
		}
		if start >= 0 {
			result.WriteString(replace(s[start:index]))
			start = -1
		}
		result.WriteRune(r)
	}
	if start >= 0 {
		result.WriteString(replace(s[start:]))
	}
	return result.String()
}

// romanToInt converts a roman numeral made of I, V and X to an integer.
func romanToInt(numeral string) int {
	values := map[byte]int{'I': 1, 'V': 5, 'X': 10}
	total := 0
	for index := range len(numeral) {
		value := values[numeral[index]]
		if index+1 < len(numeral) && value < values[numeral[index+1]] {
			total -= value
		} else {
			total += value
		}
	}
	return total
}

// normalizeNumerals replaces the standalone uppercase roman numerals from 1 to 39
// in a title with arabic numbers.
func normalizeNumerals(title string) string {
	return mapWords(title, func(word string) string {
		if !romanNumeral.MatchString(word) {
			return word
		}
		return strconv.Itoa(romanToInt(word))
	})
}

// titleNumbers returns the standalone numbers in a title, in order, separated by
// commas.
func titleNumbers(title string) string {
	var numbers []string
	mapWords(normalizeNumerals(title), func(word string) string {
		if consistsOf(word, unicode.IsDigit) {
			numbers = append(numbers, word)
		}
		return word
	})
	return strings.Join(numbers, ",")
}

// matchTitle returns the title used to match a rom or thumbnail name. Tags are
// removed and roman numerals are replaced with arabic numbers, so
// "Final Fantasy 2 (USA)" and "Final Fantasy II (USA)" share a title.
func matchTitle(name string) string {
	return normalizeNumerals(scrubName(name))
}

// romTitle returns the title used to match a rom filename.
func romTitle(game string) string {
	return matchTitle(stripExtension(game))
}

// titleKey returns the key used to compare titles. Case and punctuation are
// ignored, so "Sonic & Knuckles" and "SONIC _ KNUCKLES" share a key.
func titleKey(title string) string {
	title = strings.ReplaceAll(strings.ToLower(title), "ß", "ss")
	words := strings.FieldsFunc(title, func(r rune) bool { return !isAlphanumeric(r) })
	return strings.Join(words, " ")
}

// TitleKey returns the key a name is compared by: its title without tags, with
// arabic numbers, ignoring case and punctuation.
func TitleKey(name string) string {
	return titleKey(matchTitle(name))
}

// isAlternateTitle reports whether the shorter title is one of the alternate names
// of the longer. Alternates of a single word are skipped, as "Sonic _ Knuckles" is
// one game rather than "Sonic".
func isAlternateTitle(first, second string) bool {
	shorter, longer := first, second
	if utf8.RuneCountInString(first) > utf8.RuneCountInString(second) {
		shorter, longer = second, first
	}

	shorterKey := titleKey(shorter)
	for _, alternate := range alternateTitleSeparator.Split(longer, -1) {
		key := titleKey(alternate)
		if strings.Contains(key, " ") && key == shorterKey {
			return true
		}
	}
	return false
}

// isFuzzyCandidate reports whether a thumbnail title is long enough to be fuzzy
// matched.
func isFuzzyCandidate(title string) bool {
	count := 0
	for _, r := range title {
		if isAlphanumeric(r) {
			count++
		}
	}
	return count >= minFuzzyTitleLength
}

// thumbnailName returns the thumbnail name RetroArch looks up for a rom filename.
func thumbnailName(game string) string {
	return replaceSanitized(stripExtension(game), '_')
}

// shortThumbnailName returns the title-only thumbnail name RetroArch looks up for a
// rom filename, or an empty string when the rom has no parenthesis.
func shortThumbnailName(game string) string {
	name := thumbnailName(game)
	index := strings.Index(name, " (")
	if index <= 0 {
		return ""
	}
	return name[:index]
}

// gameTags returns the lowercased tags inside of the parentheses and brackets of a
// name.
func gameTags(name string) map[string]bool {
	tags := map[string]bool{}
	for _, group := range tagGroup.FindAllStringSubmatch(name, -1) {
		for tag := range strings.SplitSeq(group[1]+group[2], ",") {
			tag = strings.ToLower(strings.TrimSpace(tag))
			if tag != "" {
				tags[tag] = true
			}
		}
	}
	return tags
}

// isShortName reports whether a rom filename is an arcade short name such as
// "sf2.zip".
func isShortName(game string) bool {
	return !strings.ContainsAny(stripExtension(game), " (")
}
