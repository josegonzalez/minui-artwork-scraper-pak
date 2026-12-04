package matcher

import (
	"math"
	"math/bits"
	"slices"
	"strings"
	"unicode"
)

// The scorers in this file give the same scores as the ones in RapidFuzz
// (https://github.com/rapidfuzz/RapidFuzz, MIT License, Copyright Max Bachmann), as
// used through thefuzz by the libretro-image-matching-server.

// pattern holds the positions of each character of a string, used to compare it
// with many other strings.
type pattern struct {
	length    int
	words     int
	positions map[rune][]uint64
}

func newPattern(s []rune) *pattern {
	p := &pattern{
		length:    len(s),
		words:     (len(s) + 63) / 64,
		positions: make(map[rune][]uint64, len(s)),
	}
	for index, r := range s {
		if p.positions[r] == nil {
			p.positions[r] = make([]uint64, p.words)
		}
		p.positions[r][index/64] |= 1 << (index % 64)
	}
	return p
}

// commonLength returns the length of the longest common subsequence with a string,
// using the bit-parallel algorithm by Hyyrö.
func (p *pattern) commonLength(s []rune) int {
	var buffer [4]uint64
	state := buffer[:0]
	for range p.words {
		state = append(state, math.MaxUint64)
	}

	for _, r := range s {
		positions := p.positions[r]
		if positions == nil {
			continue
		}
		carry := uint64(0)
		for word := range state {
			matches := state[word] & positions[word]
			var sum uint64
			sum, carry = bits.Add64(state[word], matches, carry)
			state[word] = sum | (state[word] - matches)
		}
	}

	length := 0
	for _, word := range state {
		length += bits.OnesCount64(^word)
	}
	return length
}

// distance returns the number of insertions and deletions between two strings.
func (p *pattern) distance(s []rune) int {
	return p.length + len(s) - 2*p.commonLength(s)
}

// similarity returns the score for a distance between strings with a total length.
func similarity(distance, total int) float64 {
	return 100 - 100*float64(distance)/float64(total)
}

// lengthDistance returns the lowest distance possible between strings of two lengths.
func lengthDistance(first, second int) int {
	return max(first-second, second-first)
}

// ratio returns the similarity with a string, from 0 to 100. A score that cannot be
// higher than the minimum is returned as 0 without comparing the strings.
func (p *pattern) ratio(s []rune, minimum float64) float64 {
	total := p.length + len(s)
	if total == 0 {
		return 100
	}
	if similarity(lengthDistance(p.length, len(s)), total) < minimum {
		return 0
	}
	return (1 - float64(p.distance(s))/float64(total)) * 100
}

// ratio returns the rounded similarity of two strings, from 0 to 100.
func ratio(first, second string) int {
	return roundScore(newPattern([]rune(first)).ratio([]rune(second), 0))
}

// roundScore rounds half to even, like Python.
func roundScore(score float64) int {
	return int(math.RoundToEven(score))
}

// processText lowercases a string and replaces everything but letters and numbers
// with spaces. Characters from the Latin-1 range are dropped when asciiOnly is set.
func processText(s string, asciiOnly bool) string {
	s = strings.Map(func(r rune) rune {
		switch {
		case asciiOnly && r >= 128 && r < 256:
			return -1
		case isAlphanumeric(r):
			return unicode.ToLower(r)
		}
		return ' '
	}, s)
	return strings.TrimSpace(s)
}

// fuzzyTitle is a title prepared for each scorer.
type fuzzyTitle struct {
	title  string
	plain  []rune
	sorted []rune
	tokens []string
}

func newFuzzyTitle(title string) *fuzzyTitle {
	tokens := strings.Fields(processText(title, true))
	slices.Sort(tokens)
	return &fuzzyTitle{
		title:  title,
		plain:  []rune(processText(title, false)),
		sorted: []rune(strings.Join(tokens, " ")),
		tokens: slices.Compact(slices.Clone(tokens)),
	}
}

// difference returns the sorted tokens that are only in the first list.
func difference(first, second []string) []string {
	var result []string
	for _, token := range first {
		if _, found := slices.BinarySearch(second, token); !found {
			result = append(result, token)
		}
	}
	return result
}

// tokenSetRatio compares the words of two titles based on their unique and common
// words. The words are not compared when that cannot give a score higher than the
// minimum.
func tokenSetRatio(first, second *fuzzyTitle, minimum float64) float64 {
	if len(first.tokens) == 0 || len(second.tokens) == 0 {
		return 0
	}

	onlyFirst := difference(first.tokens, second.tokens)
	onlySecond := difference(second.tokens, first.tokens)
	common := difference(first.tokens, onlyFirst)
	if len(common) > 0 && (len(onlyFirst) == 0 || len(onlySecond) == 0) {
		return 100
	}

	firstText := []rune(strings.Join(onlyFirst, " "))
	secondText := []rune(strings.Join(onlySecond, " "))
	commonLength := len([]rune(strings.Join(common, " ")))
	separator := 0
	if commonLength > 0 {
		separator = 1
	}

	firstLength := commonLength + separator + len(firstText)
	secondLength := commonLength + separator + len(secondText)
	score := 0.0
	if similarity(lengthDistance(len(firstText), len(secondText)), firstLength+secondLength) >= minimum {
		score = similarity(newPattern(firstText).distance(secondText), firstLength+secondLength)
	}
	if commonLength == 0 {
		return score
	}

	return max(
		score,
		similarity(separator+len(firstText), commonLength+firstLength),
		similarity(separator+len(secondText), commonLength+secondLength),
	)
}

// bestTitle returns the first title with the highest score, or nil when no title is
// close enough. Scorers are given the score to beat.
func bestTitle(titles []*fuzzyTitle, scorer func(*fuzzyTitle, float64) float64) *fuzzyTitle {
	var best *fuzzyTitle
	bestScore := minMatchScore - 1.0
	for _, title := range titles {
		if score := scorer(title, bestScore); score > bestScore {
			best, bestScore = title, score
		}
	}
	if roundScore(bestScore) < minMatchScore {
		return nil
	}
	return best
}

// fuzzyMatch returns the title that is close enough to a rom's title to be the same
// game, or nil.
func fuzzyMatch(title string, titles []*fuzzyTitle) *fuzzyTitle {
	query := newFuzzyTitle(title)

	plain := newPattern(query.plain)
	best := bestTitle(titles, func(t *fuzzyTitle, minimum float64) float64 {
		return plain.ratio(t.plain, minimum)
	})
	if best != nil {
		return best
	}

	sorted := newPattern(query.sorted)
	best = bestTitle(titles, func(t *fuzzyTitle, minimum float64) float64 {
		return sorted.ratio(t.sorted, minimum)
	})
	if best != nil {
		return best
	}

	// a title contained in another has a perfect score, so it is only accepted for
	// alternate names of the same game
	best = bestTitle(titles, func(t *fuzzyTitle, minimum float64) float64 {
		return tokenSetRatio(query, t, minimum)
	})
	if best != nil && isAlternateTitle(title, best.title) {
		return best
	}
	return nil
}
