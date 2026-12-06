package matcher

import (
	"maps"
	"slices"
	"strings"
	"testing"
)

var (
	finalFantasy = []string{
		"Final Fantasy II (USA) (Rev 1)",
		"Final Fantasy II (USA)",
		"Final Fantasy III (USA) (Rev 1)",
		"Final Fantasy III (USA)",
		"Final Fantasy IV (Japan)",
		"Final Fantasy V (Japan)",
		"Final Fantasy VI (Japan)",
	}
	donkeyKong = []string{
		"Donkey Kong Country (Europe) (En,Fr,De) (Rev 1)",
		"Donkey Kong Country (Europe) (En,Fr,De)",
		"Donkey Kong Country (USA) (Rev 1)",
		"Donkey Kong Country (USA) (Rev 2)",
		"Donkey Kong Country (USA)",
		"Donkey Kong Country - Competition Cartridge (USA)",
		"Donkey Kong Country 2 - Diddy's Kong Quest (Germany) (En,De)",
		"Donkey Kong Country 2 - Diddy's Kong Quest (USA) (En,Fr) (Rev 1)",
		"Donkey Kong Country 2 - Diddy's Kong Quest (USA) (En,Fr)",
		"Donkey Kong Country 3 - Dixie Kong's Double Trouble! (USA) (En,Fr)",
	}
)

// newListings returns listings whose urls are "system/name".
func newListings(names map[string][]string) map[string]*Listing {
	listings := map[string]*Listing{}
	for system, systemNames := range names {
		listings[system] = &Listing{}
		for _, name := range systemNames {
			listings[system].Add(name, system+"/"+name)
		}
	}
	return listings
}

func checkMatches(t *testing.T, got, want map[string]string) {
	t.Helper()
	if !maps.Equal(got, want) {
		t.Errorf("got %q, want %q", got, want)
	}
}

func TestMatchSingleSystem(t *testing.T) {
	tests := []struct {
		name       string
		thumbnails []string
		// matches maps roms to thumbnail names, which are empty when not matched
		matches map[string]string
	}{
		{"exact thumbnails", finalFantasy, map[string]string{
			"Final Fantasy II (USA).sfc":         "Final Fantasy II (USA)",
			"Final Fantasy II (USA) (Rev 1).sfc": "Final Fantasy II (USA) (Rev 1)",
		}},
		{"sanitized name", []string{"Sonic _ Knuckles (Europe)", "Sonic _ Knuckles (USA)"}, map[string]string{
			"Sonic & Knuckles (USA).sfc": "Sonic _ Knuckles (USA)",
		}},
		{"short name before variants", []string{"Final Fantasy II", "Final Fantasy II (USA)"}, map[string]string{
			"Final Fantasy II (USA) (Rev A).sfc": "Final Fantasy II",
		}},
		{"closest variant", donkeyKong, map[string]string{
			"Donkey Kong Country (USA) (Rev A).sfc": "Donkey Kong Country (USA)",
			"Donkey Kong Country (Europe).sfc":      "Donkey Kong Country (Europe) (En,Fr,De)",
		}},
		{"fuzzy title", donkeyKong, map[string]string{
			"Donkey Kong Country 2 - Diddys Kong Quest (USA) (En,Fr).sfc": "Donkey Kong Country 2 - Diddy's Kong Quest (USA) (En,Fr)",
		}},
		{"arabic to roman numeral", finalFantasy, map[string]string{
			"Final Fantasy 2 (USA).sfc": "Final Fantasy II (USA)",
		}},
		{"missing sequels", append(slices.Clone(finalFantasy), donkeyKong...), map[string]string{
			"Final Fantasy 7 (USA).sfc":                           "",
			"Final Fantasy (USA).sfc":                             "",
			"Donkey Kong Country 4 - Diddys Kong Quest (USA).sfc": "",
		}},
		{"claimed title", []string{"Mega Man X (USA)"}, map[string]string{
			"Mega Man X (USA).sfc":  "Mega Man X (USA)",
			"Mega Man X9 (USA).sfc": "",
		}},
		{"lock-on variant", []string{"Sonic _ Knuckles (World)", "Sonic _ Knuckles + Sonic The Hedgehog (USA)"}, map[string]string{
			"Sonic & Knuckles (World) (Lock-on).bin": "Sonic _ Knuckles (World)",
		}},
		{"case and punctuation", []string{"WipEout 3 (USA) (Demo)", "Wipeout 3 (USA)", "Cyber Core (USA)"}, map[string]string{
			"WipEout 3 (USA).chd":  "Wipeout 3 (USA)",
			"Cyber-Core (USA).pce": "Cyber Core (USA)",
		}},
		{"short titles", []string{"R (Japan)", "Es (Japan) (Disc 1)"}, map[string]string{
			"R (Japan).chd":                 "R (Japan)",
			"Toys R Us Demo Disc (USA).chd": "",
		}},
		{"contained titles", []string{"Pro Wrestling (Japan)", "Pokemon (USA)", "Aero the Acro-Bat - Rascal Rival Revenge (USA)"}, map[string]string{
			"Zen-Nihon Pro Wrestling Jet (Japan).gb":      "",
			"Pokemon - Evolved Version (USA, Europe).gba": "",
			"Aero the Acro-Bat (USA).gba":                 "",
		}},
		{"alternate title", []string{"World Soccer _ Great Soccer _ Super Futebol (World)"}, map[string]string{
			"World Soccer (World).sms": "World Soccer _ Great Soccer _ Super Futebol (World)",
		}},
	}

	system := "Nintendo - Super Nintendo Entertainment System"
	for _, test := range tests {
		t.Run(test.name, func(t *testing.T) {
			want := map[string]string{}
			for rom, name := range test.matches {
				if name != "" {
					want[rom] = system + "/" + name
				}
			}
			roms := slices.Sorted(maps.Keys(test.matches))
			got := Match("SFC", roms, newListings(map[string][]string{system: test.thumbnails}), nil)
			checkMatches(t, got, want)
		})
	}
}

func TestMatchPrefersExtensionSystem(t *testing.T) {
	listings := newListings(map[string][]string{
		"Sega - Mega Drive - Genesis":     {"Sonic The Hedgehog (USA, Europe)", "Shikinjou (Japan)"},
		"Sega - Master System - Mark III": {"Sonic The Hedgehog (USA, Europe, Brazil)"},
		"Sega - Game Gear":                {"Sonic The Hedgehog (USA, Europe, Brazil)", "Shikinjou (Japan) (En)"},
	})
	want := map[string]string{
		"Sonic The Hedgehog (USA, Europe).md":          "Sega - Mega Drive - Genesis/Sonic The Hedgehog (USA, Europe)",
		"Sonic The Hedgehog (USA, Europe, Brazil).sms": "Sega - Master System - Mark III/Sonic The Hedgehog (USA, Europe, Brazil)",
		"Sonic The Hedgehog (USA, Europe, Brazil).GG":  "Sega - Game Gear/Sonic The Hedgehog (USA, Europe, Brazil)",
		"Sonic The Hedgehog (USA).bin":                 "Sega - Mega Drive - Genesis/Sonic The Hedgehog (USA, Europe)",
		"Shikinjou (Japan).gg":                         "Sega - Game Gear/Shikinjou (Japan) (En)",
	}
	checkMatches(t, Match("GPGX", slices.Sorted(maps.Keys(want)), listings, nil), want)
}

func TestMatchFallsBackToOtherSystems(t *testing.T) {
	listings := newListings(map[string][]string{
		"Bandai - WonderSwan Color": {"Final Fantasy (Japan)"},
		"Bandai - WonderSwan":       {"Gunpey (Japan)"},
	})
	want := map[string]string{
		"Gunpey (Japan).wsc":       "Bandai - WonderSwan/Gunpey (Japan)",
		"Final Fantasy (Japan).ws": "Bandai - WonderSwan Color/Final Fantasy (Japan)",
	}
	checkMatches(t, Match("WSC", slices.Sorted(maps.Keys(want)), listings, nil), want)
}

func TestMatchArcadeNames(t *testing.T) {
	system := "FBNeo - Arcade Games"
	listings := newListings(map[string][]string{system: {
		"'88 Games",
		"64th. Street - A Detective Story (World)",
		"Sengoku (NGH-017)(US)",
		"Metal Slug - Super Vehicle-001",
	}})
	titles := map[string]string{
		"88games":  "'88 Games",
		"64street": "64th. Street: A Detective Story (World)",
		"sengoku2": "Sengoku 2 / Sengoku Denshou 2",
	}
	roms := []string{
		"88games.zip", "64street.zip", "sengoku2.zip", "notindat.zip",
		"Metal Slug - Super Vehicle-001 (NGM-2010).zip",
	}
	checkMatches(t, Match("FBN", roms, listings, titles), map[string]string{
		"88games.zip":  system + "/'88 Games",
		"64street.zip": system + "/64th. Street - A Detective Story (World)",
		"Metal Slug - Super Vehicle-001 (NGM-2010).zip": system + "/Metal Slug - Super Vehicle-001",
	})
}

func TestNeedsArcadeTitles(t *testing.T) {
	if !NeedsArcadeTitles("FBN", []string{"sf2.zip"}) {
		t.Error("short names need arcade titles")
	}
	if NeedsArcadeTitles("FBN", []string{"Street Fighter II.zip"}) || NeedsArcadeTitles("GBA", []string{"sf2.zip"}) {
		t.Error("only arcade short names need arcade titles")
	}
}

func TestBestVariantTieIsAlphabetical(t *testing.T) {
	for _, candidates := range [][]string{{"Game (B)", "Game (A)"}, {"Game (A)", "Game (B)"}} {
		if got := bestVariant("Game.zip", candidates); got != "Game (A)" {
			t.Errorf("got %q", got)
		}
	}
}

func TestFilterRoms(t *testing.T) {
	files := strings.Split("map.txt,neogeo.zip,.hidden,,Game.gba.disabled,Game.gba", ",")
	if got := FilterRoms(files); !slices.Equal(got, []string{"Game.gba"}) {
		t.Errorf("got %q", got)
	}
}

func TestSystems(t *testing.T) {
	if got := Systems("WSC"); !slices.Equal(got, []string{"Bandai - WonderSwan Color", "Bandai - WonderSwan"}) {
		t.Errorf("got %q", got)
	}
	if len(Systems("EASYRPG")) != 0 || len(Systems("NOPE")) != 0 {
		t.Error("tags without thumbnails have no systems")
	}
}
