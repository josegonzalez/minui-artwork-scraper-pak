package matcher

import (
	"maps"
	"slices"
	"testing"
)

// checkStrings runs a function on each key of a mapping and compares the results.
func checkStrings(t *testing.T, function func(string) string, expected map[string]string) {
	t.Helper()
	for input, want := range expected {
		if got := function(input); got != want {
			t.Errorf("%q: got %q, want %q", input, got, want)
		}
	}
}

func TestStripExtension(t *testing.T) {
	checkStrings(t, stripExtension, map[string]string{
		"Advance Wars (USA).gba":                    "Advance Wars (USA)",
		"Mega Man X4 (USA).1.chd":                   "Mega Man X4 (USA)",
		"Virtua Striker 2 Ver. 2000.1 (Europe).chd": "Virtua Striker 2 Ver. 2000.1 (Europe)",
		"Dr. Mario (USA)":                           "Dr. Mario (USA)",
		"sf2.zip":                                   "sf2",
	})
}

func TestScrubName(t *testing.T) {
	checkStrings(t, scrubName, map[string]string{
		"Advance Wars (USA)":        "Advance Wars",
		"Megaman Zero [!] (Europe)": "Mega Man Zero",
		"Namco Gallery Vol.2":       "Namco Gallery Vol.2",
	})
}

func TestNormalizeNumerals(t *testing.T) {
	checkStrings(t, normalizeNumerals, map[string]string{
		"Final Fantasy II":                  "Final Fantasy 2",
		"Final Fantasy V":                   "Final Fantasy 5",
		"Final Fantasy VI":                  "Final Fantasy 6",
		"Mega Man X":                        "Mega Man 10",
		"Romance of the Three Kingdoms XIV": "Romance of the Three Kingdoms 14",
		"Street Fighter II Turbo":           "Street Fighter 2 Turbo",
		"Ys I & II":                         "Ys 1 & 2",
		"X-Men":                             "X-Men",
		"Zelda DX":                          "Zelda DX",
		"Mega Man X2":                       "Mega Man X2",
		"Final Fantasy vi":                  "Final Fantasy vi",
	})
}

func TestTitleNumbers(t *testing.T) {
	checkStrings(t, titleNumbers, map[string]string{
		"Donkey Kong Country 2 - Diddy's Kong Quest": "2",
		"Final Fantasy II":                           "2",
		"Ys I & 2":                                   "1,2",
		"Sonic 3D Blast":                             "",
		"Mega Man X2":                                "",
		"Pac-Man":                                    "",
	})
}

func TestRomTitle(t *testing.T) {
	checkStrings(t, romTitle, map[string]string{
		"Final Fantasy II (USA) (Rev 1).sfc": "Final Fantasy 2",
		"Mega Man X4 (USA).1.chd":            "Mega Man X4",
	})
}

func TestTitleKey(t *testing.T) {
	checkStrings(t, titleKey, map[string]string{
		"Sonic & Knuckles": "sonic knuckles",
		"Sonic _ Knuckles": "sonic knuckles",
		"SEGA Smash Pack":  "sega smash pack",
		"Cyber-Core":       "cyber core",
		"Pokémon Straße":   "pokémon strasse",
	})
}

func TestThumbnailName(t *testing.T) {
	checkStrings(t, thumbnailName, map[string]string{
		"Final Fantasy II (USA).sfc":  "Final Fantasy II (USA)",
		"Sonic & Knuckles (USA).md":   "Sonic _ Knuckles (USA)",
		"a*b/c:d`e\"f<g>h?i\\j|k.zip": "a_b_c_d_e_f_g_h_i_j_k",
	})
}

func TestShortThumbnailName(t *testing.T) {
	checkStrings(t, shortThumbnailName, map[string]string{
		"Final Fantasy II (USA) (Rev 1).sfc": "Final Fantasy II",
		"Sonic & Knuckles (USA).md":          "Sonic _ Knuckles",
		"Final Fantasy II.sfc":               "",
		"(Prototype) Game.sfc":               "",
	})
}

func TestGameTags(t *testing.T) {
	got := slices.Sorted(maps.Keys(gameTags("Game (USA, Europe) (En,Fr) (Rev 1) [!]")))
	want := []string{"!", "en", "europe", "fr", "rev 1", "usa"}
	if !slices.Equal(got, want) {
		t.Errorf("got %q, want %q", got, want)
	}
	if tags := gameTags("Game"); len(tags) != 0 {
		t.Errorf("got %v, want no tags", tags)
	}
}

func TestIsAlternateTitle(t *testing.T) {
	tests := []struct {
		first, second string
		want          bool
	}{
		{"Tennis Ace", "Tennis Ace _ Super Tennis", true},
		{"Davis Cup Tennis ~ Davis Cup World Tour", "Davis Cup World Tour", true},
		{"F-16 Fighter", "F-16 Fighting Falcon _ F-16 Fighter _ F16 Falcon Fighter", true},
		{"Sonic", "Sonic _ Knuckles", false},
		{"Pro Wrestling", "Zen-Nihon Pro Wrestling Jet", false},
		{"Pokemon", "Pokemon - Evolved Version", false},
	}
	for _, test := range tests {
		if got := isAlternateTitle(test.first, test.second); got != test.want {
			t.Errorf("%q and %q: got %v", test.first, test.second, got)
		}
	}
}

func TestIsFuzzyCandidate(t *testing.T) {
	for title, want := range map[string]bool{"Gunpey": true, "R": false, "Es": false, "Y.s": false} {
		if got := isFuzzyCandidate(title); got != want {
			t.Errorf("%q: got %v", title, got)
		}
	}
}

func TestIsShortName(t *testing.T) {
	for rom, want := range map[string]bool{
		"sf2.zip":                   true,
		"Metal Slug (NGM-2010).zip": false,
		"Street Fighter II.zip":     false,
	} {
		if got := isShortName(rom); got != want {
			t.Errorf("%q: got %v", rom, got)
		}
	}
}
