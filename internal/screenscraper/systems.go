package screenscraper

import "github.com/josegonzalez/minui-artwork-scraper-pak/internal/matcher"

// systemIDs maps libretro thumbnail systems to ScreenScraper systems, so that rom
// folder tags are mapped once, in the matcher. The ids come from systemesListe.php.
// Systems ScreenScraper does not have, such as Quake, are left out.
var systemIDs = map[string]int{
	"Amstrad - CPC":                                  65,
	"Arduboy Inc - Arduboy":                          263,
	"Atari - 2600":                                   26,
	"Atari - 5200":                                   40,
	"Atari - 7800":                                   41,
	"Atari - 8-bit Family":                           43,
	"Atari - Jaguar":                                 27,
	"Atari - Lynx":                                   28,
	"Bandai - WonderSwan":                            45,
	"Bandai - WonderSwan Color":                      46,
	"Coleco - ColecoVision":                          48,
	"Commodore - 64":                                 66,
	"Commodore - Amiga":                              64,
	"Commodore - PET":                                240,
	"Commodore - Plus-4":                             99,
	"Commodore - VIC-20":                             73,
	"DOOM":                                           290,
	"DOS":                                            135,
	"FBNeo - Arcade Games":                           75,
	"GCE - Vectrex":                                  102,
	"Handheld Electronic Game":                       52,
	"Magnavox - Odyssey2":                            104,
	"Mattel - Intellivision":                         115,
	"Microsoft - MSX":                                113,
	"NEC - PC Engine - TurboGrafx 16":                31,
	"NEC - PC Engine SuperGrafx":                     105,
	"Nintendo - Family Computer Disk System":         106,
	"Nintendo - Game Boy":                            9,
	"Nintendo - Game Boy Advance":                    12,
	"Nintendo - Game Boy Color":                      10,
	"Nintendo - Nintendo 64":                         14,
	"Nintendo - Nintendo DS":                         15,
	"Nintendo - Nintendo Entertainment System":       3,
	"Nintendo - Pokemon Mini":                        211,
	"Nintendo - Super Nintendo Entertainment System": 4,
	"Nintendo - Virtual Boy":                         11,
	"SNK - Neo Geo":                                  142,
	"SNK - Neo Geo CD":                               70,
	"SNK - Neo Geo Pocket":                           25,
	"SNK - Neo Geo Pocket Color":                     82,
	"ScummVM":                                        123,
	"Sega - 32X":                                     19,
	"Sega - Dreamcast":                               23,
	"Sega - Game Gear":                               21,
	"Sega - Master System - Mark III":                2,
	"Sega - Mega Drive - Genesis":                    1,
	"Sega - Mega-CD - Sega CD":                       20,
	"Sega - SG-1000":                                 109,
	"Sega - Saturn":                                  22,
	"Sharp - X68000":                                 79,
	"Sony - PlayStation":                             57,
	"Sony - PlayStation Portable":                    61,
	"TIC-80":                                         222,
	"The 3DO Company - 3DO":                          29,
	"WASM-4":                                         262,
	"Watara - Supervision":                           207,
}

// System returns the libretro system and ScreenScraper system id of a rom in a rom
// folder with the given tag, preferring the system of its file extension. The id is
// 0 when ScreenScraper has none of the tag's systems.
func System(tag, rom string) (string, int) {
	systems := matcher.Systems(tag)
	if system := matcher.ExtensionSystem(rom, systems); systemIDs[system] != 0 {
		return system, systemIDs[system]
	}
	for _, system := range systems {
		if id := systemIDs[system]; id != 0 {
			return system, id
		}
	}
	return "", 0
}
