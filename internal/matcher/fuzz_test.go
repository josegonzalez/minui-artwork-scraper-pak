package matcher

import (
	"strings"
	"testing"
)

// The expected scores are the ones thefuzz returns.
func TestRatio(t *testing.T) {
	long := strings.Repeat("abcdefghij", 10)
	tests := []struct {
		first, second string
		want          int
	}{
		{"", "", 100},
		{"abc", "", 0},
		{"this is a test", "this is a test!", 97},
		{"a certain string", "cetain", 55},
		{long, long, 100},
		{long, long[:50], 67},
	}
	for _, test := range tests {
		if got := ratio(test.first, test.second); got != test.want {
			t.Errorf("%q and %q: got %d, want %d", test.first, test.second, got, test.want)
		}
	}
}

func TestTokenSetRatio(t *testing.T) {
	tests := []struct {
		first, second string
		want          int
	}{
		{"fuzzy was a bear", "fuzzy fuzzy was a bear", 100},
		{"fuzzy was a bear but not a dog", "fuzzy was a bear", 100},
		{"fuzzy was a bear but not a dog", "fuzzy was a bear but not a cat", 92},
		{"fuzzy", "", 0},
	}
	for _, test := range tests {
		got := roundScore(tokenSetRatio(newFuzzyTitle(test.first), newFuzzyTitle(test.second), 0))
		if got != test.want {
			t.Errorf("%q and %q: got %d, want %d", test.first, test.second, got, test.want)
		}
	}
}

func TestProcessText(t *testing.T) {
	if got := processText(" Pokémon_Red! ", false); got != "pokémon red" {
		t.Errorf("got %q", got)
	}
	if got := processText("Pokémon", true); got != "pokmon" {
		t.Errorf("got %q", got)
	}
}
