package matcher

import (
	"maps"
	"slices"
	"testing"
)

func TestKnownTags(t *testing.T) {
	tags := KnownTags()
	if !slices.IsSorted(tags) || len(tags) != len(systemsByTag) {
		t.Errorf("got %v", tags)
	}
	if !slices.Contains(tags, "GBA") || !IsKnownTag("GBA") || IsKnownTag("MYGB") {
		t.Errorf("GBA should be known and MYGB unknown")
	}
}

func TestParseTagMap(t *testing.T) {
	tagMap, ignored := ParseTagMap([]string{
		"# custom emulators",
		"MYGB\tGB",
		"  SPACED \t GBA  ",
		"GB\tSGB",
		"TWICE\tGB",
		"TWICE\tGBC",
		"NOTAB GB",
		"\tGB",
		"UNKNOWN\tNOPE",
		"",
	})

	want := map[string]string{"MYGB": "GB", "SPACED": "GBA", "GB": "SGB", "TWICE": "GBC"}
	if !maps.Equal(tagMap, want) {
		t.Errorf("got %v, want %v", tagMap, want)
	}
	wantIgnored := []string{"NOTAB GB", "GB", "UNKNOWN\tNOPE"}
	if !slices.Equal(ignored, wantIgnored) {
		t.Errorf("ignored %q, want %q", ignored, wantIgnored)
	}
}

func TestResolveTag(t *testing.T) {
	tagMap := map[string]string{"MYGB": "GB", "GB": "SGB"}
	tests := map[string]string{
		"MYGB":  "GB",
		"GB":    "SGB",
		"GBA":   "GBA",
		"OTHER": "OTHER",
	}
	for tag, want := range tests {
		if got := ResolveTag(tag, tagMap); got != want {
			t.Errorf("ResolveTag(%q) = %q, want %q", tag, got, want)
		}
	}
	if got := ResolveTag("MYGB", nil); got != "MYGB" {
		t.Errorf("got %q without a tag map", got)
	}
}
