package matcher

import (
	"path"
	"slices"
	"strings"
)

// systemsByTag maps rom folder tags to libretro thumbnail systems. The roms of a
// tag whose emulator runs more than one system are matched against all of them.
var systemsByTag = map[string][]string{
	"PUAE":                     {"Commodore - Amiga"},
	"AMIGA":                    {"Commodore - Amiga"},
	"FBN":                      {"FBNeo - Arcade Games"},
	"CPC":                      {"Amstrad - CPC"},
	"ATARI":                    {"Atari - 2600"},
	"A2600":                    {"Atari - 2600"},
	"FIFTYTWOHUNDRED":          {"Atari - 5200"},
	"A5200":                    {"Atari - 5200"},
	"A7800":                    {"Atari - 7800"},
	"A800":                     {"Atari - 8-bit Family", "Atari - 5200"},
	"JAGUAR":                   {"Atari - Jaguar"},
	"LYNX":                     {"Atari - Lynx"},
	"COLECO":                   {"Coleco - ColecoVision"},
	"C64":                      {"Commodore - 64"},
	"COMMODORE":                {"Commodore - 64"},
	"PET":                      {"Commodore - PET"},
	"PLUS4":                    {"Commodore - Plus-4"},
	"VIC":                      {"Commodore - VIC-20"},
	"VIC20":                    {"Commodore - VIC-20"},
	"DOS":                      {"DOS"},
	"DOOM":                     {"DOOM"},
	"PRBOOM":                   {"DOOM"},
	"FDS":                      {"Nintendo - Family Computer Disk System"},
	"GW":                       {"Handheld Electronic Game"},
	"GB":                       {"Nintendo - Game Boy"},
	"GBA":                      {"Nintendo - Game Boy Advance"},
	"MGBA":                     {"Nintendo - Game Boy Advance"},
	"GBC":                      {"Nintendo - Game Boy Color"},
	"SGB":                      {"Nintendo - Game Boy", "Nintendo - Game Boy Color"},
	"INTELLIVISION":            {"Mattel - Intellivision"},
	"INTV":                     {"Mattel - Intellivision"},
	"MSX":                      {"Microsoft - MSX"},
	"NEOCD":                    {"SNK - Neo Geo CD"},
	"NGP":                      {"SNK - Neo Geo Pocket"},
	"NGPC":                     {"SNK - Neo Geo Pocket Color", "SNK - Neo Geo Pocket"},
	"NEOGEO":                   {"SNK - Neo Geo"},
	"N64":                      {"Nintendo - Nintendo 64"},
	"NDS":                      {"Nintendo - Nintendo DS"},
	"DSP":                      {"Nintendo - Nintendo DS"},
	"FC":                       {"Nintendo - Nintendo Entertainment System"},
	"ODYSSEY":                  {"Magnavox - Odyssey2"},
	"O2":                       {"Magnavox - Odyssey2"},
	"PKM":                      {"Nintendo - Pokemon Mini"},
	"QUAKE":                    {"Quake"},
	"SCUMMVM":                  {"ScummVM"},
	"SCUMMVMSA":                {"ScummVM"},
	"THIRTYTWOX":               {"Sega - 32X"},
	"32X":                      {"Sega - 32X"},
	"DC":                       {"Sega - Dreamcast"},
	"DC-DEADCAST":              {"Sega - Dreamcast"},
	"GG":                       {"Sega - Game Gear"},
	"MD":                       {"Sega - Mega Drive - Genesis"},
	"SMSU":                     {"Sega - Mega Drive - Genesis"},
	"GPGX":                     {"Sega - Mega Drive - Genesis", "Sega - Master System - Mark III", "Sega - Game Gear", "Sega - SG-1000", "Sega - Mega-CD - Sega CD"},
	"SMS":                      {"Sega - Master System - Mark III"},
	"SG1000":                   {"Sega - SG-1000"},
	"SEGACD":                   {"Sega - Mega-CD - Sega CD"},
	"SATURN":                   {"Sega - Saturn"},
	"SS":                       {"Sega - Saturn"},
	"PS":                       {"Sony - PlayStation"},
	"SWAN":                     {"Sony - PlayStation"},
	"PS-DEADSTATION-1":         {"Sony - PlayStation"},
	"PSP":                      {"Sony - PlayStation Portable"},
	"PSP-DEADSTATION-PORTABLE": {"Sony - PlayStation Portable"},
	"SGFX":                     {"NEC - PC Engine SuperGrafx"},
	"SGX":                      {"NEC - PC Engine SuperGrafx"},
	"SUPERGRAFX":               {"NEC - PC Engine SuperGrafx"},
	"SFC":                      {"Nintendo - Super Nintendo Entertainment System"},
	"SUPA":                     {"Nintendo - Super Nintendo Entertainment System"},
	"TIC":                      {"TIC-80"},
	"PCE":                      {"NEC - PC Engine - TurboGrafx 16"},
	"VB":                       {"Nintendo - Virtual Boy"},
	"SUPERVISION":              {"Watara - Supervision"},
	"WSC":                      {"Bandai - WonderSwan Color", "Bandai - WonderSwan"},
	"X68000":                   {"Sharp - X68000"},
	"3DO":                      {"The 3DO Company - 3DO"},
	"VECTREX":                  {"GCE - Vectrex"},
	"WASM":                     {"WASM-4"},
	"ARDENS":                   {"Arduboy Inc - Arduboy"},
}

// systemByExtension maps a file extension to its system, used to prefer that
// system's thumbnails when a tag maps to several systems.
var systemByExtension = map[string]string{
	".md":  "Sega - Mega Drive - Genesis",
	".gen": "Sega - Mega Drive - Genesis",
	".smd": "Sega - Mega Drive - Genesis",
	".sms": "Sega - Master System - Mark III",
	".gg":  "Sega - Game Gear",
	".sg":  "Sega - SG-1000",
	".chd": "Sega - Mega-CD - Sega CD",
	".cue": "Sega - Mega-CD - Sega CD",
	".iso": "Sega - Mega-CD - Sega CD",
	".ws":  "Bandai - WonderSwan",
	".wsc": "Bandai - WonderSwan Color",
	".ngp": "SNK - Neo Geo Pocket",
	".ngc": "SNK - Neo Geo Pocket Color",
	".a52": "Atari - 5200",
	".atr": "Atari - 8-bit Family",
	".atx": "Atari - 8-bit Family",
	".xex": "Atari - 8-bit Family",
	".xfd": "Atari - 8-bit Family",
	".car": "Atari - 8-bit Family",
	".cas": "Atari - 8-bit Family",
	".gb":  "Nintendo - Game Boy",
	".gbc": "Nintendo - Game Boy Color",
}

// Systems returns the thumbnail systems for a rom folder tag.
func Systems(tag string) []string {
	return systemsByTag[tag]
}

// extensionSystem returns the system of a rom's file extension when a tag maps to
// several systems, or an empty string.
func extensionSystem(game string, systems []string) string {
	if len(systems) < 2 {
		return ""
	}

	system := systemByExtension[strings.ToLower(path.Ext(game))]
	if !slices.Contains(systems, system) {
		return ""
	}
	return system
}
