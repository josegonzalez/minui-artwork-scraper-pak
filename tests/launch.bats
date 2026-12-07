#!/usr/bin/env bats

LIBRETRO_URL="https://thumbnails.libretro.com/Nintendo%20-%20Game%20Boy%20Advance/Named_Boxarts/Advance%20Wars%20%28USA%29.png"
GITHUB_URL="https://raw.githubusercontent.com/libretro-thumbnails/Nintendo_-_Game_Boy_Advance/HEAD/Named_Boxarts/Advance%20Wars%20%28USA%29.png"
CUSTOM_URL="https://mirror.example.com/thumbnails/Nintendo%20-%20Game%20Boy%20Advance/Named_Boxarts/Advance%20Wars%20%28USA%29.png"
RELATIVE_PATH="Nintendo%20-%20Game%20Boy%20Advance/Named_Boxarts/Advance%20Wars%20%28USA%29.png"
ROM_FOLDER="Game Boy Advance (GBA)"

setup() {
    export SDCARD_PATH="$BATS_TEST_TMPDIR/sdcard"
    export USERDATA_PATH="$BATS_TEST_TMPDIR/userdata"
    export LOGS_PATH="$BATS_TEST_TMPDIR/logs"
    export PLATFORM="h700"
    export FAKE_MATCHER_DIR="$BATS_TEST_TMPDIR/matcher"
    export FAKE_CURL_DIR="$BATS_TEST_TMPDIR/curl"
    export FAKE_PRESENTER_LOG="$BATS_TEST_TMPDIR/presenter.log"
    export FAKE_LIST_SELECTIONS="$BATS_TEST_TMPDIR/list-selections"
    export FAKE_GM_LOG="$BATS_TEST_TMPDIR/gm.log"
    export PATH="$BATS_TEST_DIRNAME/helpers/bin:$PATH"
    unset IS_NEXT SHARED_USERDATA_PATH FAKE_KEYBOARD_VALUE FAKE_KEYBOARD_EXIT FAKE_LIST_LOG

    mkdir -p "$SDCARD_PATH/Roms/$ROM_FOLDER" "$USERDATA_PATH" "$LOGS_PATH" "$FAKE_CURL_DIR" "$FAKE_MATCHER_DIR"
    touch "$FAKE_PRESENTER_LOG" "$FAKE_GM_LOG"

    ARTWORK_SCRAPER_SOURCE_ONLY=true
    # shellcheck source=../launch.sh
    . "$BATS_TEST_DIRNAME/../launch.sh"
    PAK_NAME="Artwork Scraper"
    export FAKE_CANCEL_FILE="$SCRAPE_CANCEL_FILE"
    unset FAKE_PRESENTER_EXIT FAKE_PRESENTER_ARGS_LOG FAKE_GM_CANCEL_AFTER
    rm -f "$SCRAPE_CANCEL_FILE" "$SCRAPE_PID_FILE"
}

teardown() {
    rm -f "$SCRAPE_CANCEL_FILE" "$SCRAPE_PID_FILE"
    rm -f /tmp/artwork-hosts /tmp/artwork-hosts.listing /tmp/artwork-matches /tmp/settings.list /tmp/settings-output /tmp/keyboard-output
    rm -f /tmp/action.list /tmp/action-output /tmp/cart-roms
    rm -f /tmp/image-width.list /tmp/image-width-output
    rm -f /tmp/images.list /tmp/images-output /tmp/confirm.list /tmp/confirm-output
    rm -f /tmp/screenscraper-account.list /tmp/screenscraper-account-output /tmp/choice.list /tmp/choice-output
    rm -rf /tmp/artwork-host-state
}

SCREENSCRAPER_URL="https://neoclone.screenscraper.fr/api2/mediaJeu.php?jeuid=3782&media=box-2D%28us%29&systemeid=12"

# use_screenscraper selects ScreenScraper, with developer credentials
use_screenscraper() {
    set_source screenscraper
    mkdir -p "$USERDATA_PATH/$PAK_NAME"
    echo "dev-id" >"$USERDATA_PATH/$PAK_NAME/screenscraper-dev-id"
    echo "dev-password" >"$USERDATA_PATH/$PAK_NAME/screenscraper-dev-password"
}

screenscraper_matches() {
    echo "$SDCARD_PATH/Artwork/.cache/matches/screenscraper/$ROM_FOLDER.$1.out.txt"
}

# make_fetchable URL lets the fake artwork-matcher download a ScreenScraper image
make_fetchable() {
    echo "$1" >>"$FAKE_MATCHER_DIR/available-urls"
}

# match_calls prints the number of times artwork-matcher matched roms, leaving out
# the images it downloaded
match_calls() {
    grep -vc -e "-fetch " "$FAKE_MATCHER_DIR/calls" || true
}

PICO8_FOLDER="Pico-8 (P8)"

# add_cart NAME [CONTENT] adds a cart to the PICO-8 folder
add_cart() {
    mkdir -p "$(dirname "$SDCARD_PATH/Roms/$PICO8_FOLDER/$1")"
    printf '%s' "${2:-cart:$1}" >"$SDCARD_PATH/Roms/$PICO8_FOLDER/$1"
}

cart_media_image() {
    echo "$SDCARD_PATH/Roms/$PICO8_FOLDER/.media/$1.png"
}

# add_rom PATH adds a rom, creating the subfolders in its path
add_rom() {
    mkdir -p "$(dirname "$SDCARD_PATH/Roms/$ROM_FOLDER/$1")"
    touch "$SDCARD_PATH/Roms/$ROM_FOLDER/$1"
}

# add_image PATH adds an image to the rom folder
add_image() {
    mkdir -p "$(dirname "$SDCARD_PATH/Roms/$ROM_FOLDER/$1")"
    echo "image" >"$SDCARD_PATH/Roms/$ROM_FOLDER/$1"
}

# select_items INDEX... queues the items the fake minui-list selects
select_items() {
    printf '%s\n' "$@" >"$FAKE_LIST_SELECTIONS"
}

# add_match ROM_NAME URL adds a line to the matches of the fake artwork-matcher
add_match() {
    printf '%s\t%s\n' "$1" "$2" >>"$FAKE_MATCHER_DIR/response"
}

make_available() {
    echo "$1" >>"$FAKE_CURL_DIR/available-urls"
}

last_message() {
    tail -n 1 "$FAKE_PRESENTER_LOG"
}

image_requests() {
    cat "$FAKE_CURL_DIR/requests"
}

matcher_calls() {
    wc -l <"$FAKE_MATCHER_DIR/calls" | tr -d ' '
}

saved_matches() {
    echo "$SDCARD_PATH/Artwork/.cache/matches/$ROM_FOLDER.$1.out.txt"
}

artwork_cache() {
    echo "$SDCARD_PATH/Artwork/$ROM_FOLDER/boxart/$1.png"
}

media_image() {
    echo "$SDCARD_PATH/Roms/$ROM_FOLDER/.media/$1.png"
}

@test "get_emu_name extracts the tag from the rom folder" {
    run get_emu_name "$ROM_FOLDER"
    [ "$output" = "GBA" ]
}

@test "listing_hosts lists github before libretro" {
    set_custom_host "https://mirror.example.com"
    run listing_hosts
    [ "$output" = "$(printf '%s\n' "https://mirror.example.com" "$GITHUB_HOST" "$LIBRETRO_HOST")" ]

    toggle_host github
    set_custom_host "$LIBRETRO_HOST"
    run listing_hosts
    [ "$output" = "$LIBRETRO_HOST" ]
}

@test "artwork_relative_path handles libretro urls" {
    run artwork_relative_path "$LIBRETRO_URL"
    [ "$status" -eq 0 ]
    [ "$output" = "$RELATIVE_PATH" ]
}

@test "artwork_relative_path handles github urls" {
    run artwork_relative_path "$GITHUB_URL"
    [ "$status" -eq 0 ]
    [ "$output" = "$RELATIVE_PATH" ]
}

@test "artwork_relative_path handles custom host urls" {
    run artwork_relative_path "$CUSTOM_URL"
    [ "$status" -eq 0 ]
    [ "$output" = "$RELATIVE_PATH" ]
}

@test "artwork_relative_path encodes spaces in the system name" {
    run artwork_relative_path "https://thumbnails.libretro.com/Nintendo - Game Boy Advance/Named_Snaps/Game.png"
    [ "$output" = "Nintendo%20-%20Game%20Boy%20Advance/Named_Snaps/Game.png" ]
}

@test "artwork_relative_path rejects unknown urls" {
    run artwork_relative_path "https://example.com/image.png"
    [ "$status" -ne 0 ]
    [ -z "$output" ]
}

@test "host_url builds libretro, github, and custom urls" {
    run host_url "https://thumbnails.libretro.com" "$RELATIVE_PATH"
    [ "$output" = "$LIBRETRO_URL" ]

    run host_url "$GITHUB_HOST" "$RELATIVE_PATH"
    [ "$output" = "$GITHUB_URL" ]

    run host_url "https://mirror.example.com/thumbnails" "$RELATIVE_PATH"
    [ "$output" = "$CUSTOM_URL" ]
}

@test "enabled_hosts defaults to libretro then github" {
    run enabled_hosts
    [ "${lines[0]}" = "$LIBRETRO_HOST" ]
    [ "${lines[1]}" = "$GITHUB_HOST" ]
    [ "${#lines[@]}" -eq 2 ]
}

@test "enabled_hosts puts the custom host first" {
    set_custom_host "https://mirror.example.com/thumbnails"
    run enabled_hosts
    [ "${lines[0]}" = "https://mirror.example.com/thumbnails" ]
    [ "${lines[1]}" = "$LIBRETRO_HOST" ]
    [ "${lines[2]}" = "$GITHUB_HOST" ]
}

@test "enabled_hosts skips disabled built-in hosts" {
    toggle_host libretro
    run enabled_hosts
    [ "$output" = "$GITHUB_HOST" ]

    toggle_host github
    run enabled_hosts
    [ -z "$output" ]

    toggle_host libretro
    run enabled_hosts
    [ "$output" = "$LIBRETRO_HOST" ]
}

@test "enabled_hosts does not repeat libretro when it is the custom host" {
    set_custom_host "$LIBRETRO_HOST/"
    run enabled_hosts
    [ "${lines[0]}" = "$LIBRETRO_HOST" ]
    [ "${lines[1]}" = "$GITHUB_HOST" ]
    [ "${#lines[@]}" -eq 2 ]
}

@test "set_custom_host trims whitespace and trailing slashes" {
    set_custom_host "  https://mirror.example.com/thumbnails//  "
    run get_custom_host
    [ "$output" = "https://mirror.example.com/thumbnails" ]
}

@test "set_custom_host clears the host when empty" {
    set_custom_host "https://mirror.example.com"
    set_custom_host ""
    run get_custom_host
    [ -z "$output" ]
    [ ! -f "$USERDATA_PATH/$PAK_NAME/custom-host" ]
}

@test "set_custom_host rejects invalid hosts" {
    run set_custom_host "mirror.example.com"
    [ "$status" -ne 0 ]
    run set_custom_host "https://"
    [ "$status" -ne 0 ]
    run set_custom_host "https://mirror example.com"
    [ "$status" -ne 0 ]
    run get_custom_host
    [ -z "$output" ]
}

@test "edit_custom_host saves the keyboard value" {
    export FAKE_KEYBOARD_VALUE="https://mirror.example.com/"
    run edit_custom_host
    [ "$status" -eq 0 ]
    [ "$(get_custom_host)" = "https://mirror.example.com" ]
    [ "$(last_message)" = "Custom host saved" ]
}

@test "edit_custom_host keeps the existing host on invalid input" {
    set_custom_host "https://mirror.example.com"
    export FAKE_KEYBOARD_VALUE="not a url"
    run edit_custom_host
    [ "$status" -ne 0 ]
    [ "$(get_custom_host)" = "https://mirror.example.com" ]
    [ "$(last_message)" = "Invalid host, it must start with http:// or https://" ]
}

@test "edit_custom_host keeps the existing host when cancelled" {
    set_custom_host "https://mirror.example.com"
    export FAKE_KEYBOARD_EXIT=2
    run edit_custom_host
    [ "$status" -ne 0 ]
    [ "$(get_custom_host)" = "https://mirror.example.com" ]
}

@test "settings_menu toggles the built-in hosts" {
    printf '2\n3\ncancel\n' >"$FAKE_LIST_SELECTIONS"
    run settings_menu
    [ "$status" -eq 0 ]
    [ -f "$USERDATA_PATH/$PAK_NAME/libretro-host-disabled" ]
    [ -f "$USERDATA_PATH/$PAK_NAME/github-host-disabled" ]
}

@test "get_minui_image_width defaults to 300 and ignores invalid widths" {
    width_file="$USERDATA_PATH/$PAK_NAME/minui-image-width"
    [ "$(get_minui_image_width)" = "300" ]

    mkdir -p "$USERDATA_PATH/$PAK_NAME"
    printf '400\r\n' >"$width_file"
    [ "$(get_minui_image_width)" = "400" ]

    echo "abc" >"$width_file"
    [ "$(get_minui_image_width)" = "300" ]

    echo "720" >"$width_file"
    [ "$(get_minui_image_width)" = "300" ]
}

@test "set_minui_image_width saves listed widths only" {
    width_file="$USERDATA_PATH/$PAK_NAME/minui-image-width"

    set_minui_image_width 500
    [ "$(cat "$width_file")" = "500" ]

    run set_minui_image_width 720
    [ "$status" -ne 0 ]
    [ "$(get_minui_image_width)" = "500" ]

    set_minui_image_width 300
    [ ! -f "$width_file" ]
    [ "$(get_minui_image_width)" = "300" ]
}

@test "settings_menu sets the minui image width" {
    select_items 5 4 cancel
    run settings_menu
    [ "$status" -eq 0 ]
    [ "$(get_minui_image_width)" = "400" ]
    [ "$(last_message)" = "MinUI image width set to 400" ]
}

@test "edit_minui_image_width keeps the width when cancelled" {
    set_minui_image_width 450
    select_items cancel
    run edit_minui_image_width
    [ "$status" -ne 0 ]
    [ "$(get_minui_image_width)" = "450" ]
    [ ! -f /tmp/image-width.list ]
}

@test "changing the hosts forgets saved matches" {
    mkdir -p "$SDCARD_PATH/Artwork/.cache/matches"

    touch "$(saved_matches boxart)"
    set_custom_host "https://mirror.example.com"
    [ ! -f "$(saved_matches boxart)" ]

    touch "$(saved_matches boxart)"
    set_custom_host "https://mirror.example.com"
    run set_custom_host "invalid"
    [ -f "$(saved_matches boxart)" ]

    toggle_host github
    [ ! -f "$(saved_matches boxart)" ]
}

@test "edit_github_token saves and clears the token without logging it" {
    export FAKE_KEYBOARD_VALUE=" ghp_secret "
    log="$(
        exec 2>&1
        set -x
        edit_github_token
        github_token_status
    )"
    [ "$(cat "$USERDATA_PATH/$PAK_NAME/github-token")" = "ghp_secret" ]
    [ "$(last_message)" = "GitHub token saved" ]
    [ ! -f /tmp/keyboard-output ]
    [[ "$log" == *"minui-keyboard"* ]]
    [[ "$log" != *"ghp_secret"* ]]

    export FAKE_KEYBOARD_VALUE=""
    run edit_github_token
    [ "$(last_message)" = "GitHub token cleared" ]
    [ ! -f "$USERDATA_PATH/$PAK_NAME/github-token" ]
}

@test "clear_url_cache removes matches and listings" {
    mkdir -p "$SDCARD_PATH/Artwork/.cache/matches" "$SDCARD_PATH/Artwork/.cache/listings"
    run clear_url_cache
    [ -z "$(ls "$SDCARD_PATH/Artwork/.cache")" ]
}

@test "fetch_artwork reports when no hosts are enabled" {
    toggle_host libretro
    toggle_host github
    add_rom "Advance Wars (USA).gba"

    run fetch_artwork "$ROM_FOLDER" boxart
    [ "$status" -ne 0 ]
    [ "$(last_message)" = "No thumbnail hosts enabled" ]
    [ ! -f "$FAKE_CURL_DIR/requests" ]
}

@test "fetch_artwork reports why matching failed" {
    add_rom "Advance Wars (USA).gba"
    echo 1 >"$FAKE_MATCHER_DIR/exit-code"
    echo "GitHub request limit reached" >"$FAKE_MATCHER_DIR/message"

    run fetch_artwork "$ROM_FOLDER" boxart
    [ "$status" -ne 0 ]
    [ "$(last_message)" = "GitHub request limit reached" ]
    [ ! -f "$SDCARD_PATH/Artwork/.cache/matches/$ROM_FOLDER.boxart.out.txt" ]
}

@test "fetch_artwork reports empty matches and does not cache them" {
    add_rom "Advance Wars (USA).gba"
    touch "$FAKE_MATCHER_DIR/response"

    run fetch_artwork "$ROM_FOLDER" boxart
    [ "$status" -ne 0 ]
    [ "$(last_message)" = "No artwork matches found for $ROM_FOLDER" ]
    [ ! -f "$SDCARD_PATH/Artwork/.cache/matches/$ROM_FOLDER.boxart.out.txt" ]

    run fetch_artwork "$ROM_FOLDER" boxart
    [ "$(matcher_calls)" -eq 2 ]
}

@test "fetch_artwork refetches a cached match file that only holds a newline" {
    add_rom "Advance Wars (USA).gba"
    mkdir -p "$SDCARD_PATH/Artwork/.cache/matches"
    ls -A "$SDCARD_PATH/Roms/$ROM_FOLDER" >"$SDCARD_PATH/Artwork/.cache/matches/$ROM_FOLDER.in.txt"
    echo >"$SDCARD_PATH/Artwork/.cache/matches/$ROM_FOLDER.boxart.out.txt"
    add_match "Advance Wars (USA).gba" "$GITHUB_URL"
    make_available "$GITHUB_URL"

    run fetch_artwork "$ROM_FOLDER" boxart
    [ "$status" -eq 0 ]
    [ "$(last_message)" = "Copied 1 images for 1 roms" ]
}

@test "fetch_artwork does not match hidden and non-rom files" {
    add_rom "Advance Wars (USA).gba"
    add_rom "map.txt"
    add_rom "Golden Sun (USA).gba.disabled"
    add_rom ".hidden.gba"
    add_match "Advance Wars (USA).gba" "$GITHUB_URL"
    make_available "$GITHUB_URL"

    run fetch_artwork "$ROM_FOLDER" boxart
    [ "$status" -eq 0 ]
    [ "$(cat "$SDCARD_PATH/Artwork/.cache/matches/$ROM_FOLDER.in.txt")" = "Advance Wars (USA).gba" ]
}

@test "list_named_roms adds display names from map.txt" {
    add_rom "aw.gba"
    add_rom "gs.gba"
    add_rom "plain.gba"
    add_rom "bios.gba"
    printf 'aw.gba\t Advance Wars \r\ngs.gba\t\nbios.gba\t.bios\nmissing.gba\tMissing\n' >"$SDCARD_PATH/Roms/$ROM_FOLDER/map.txt"

    run list_named_roms "$ROM_FOLDER"
    [ "$status" -eq 0 ]
    [ "$output" = "$(printf 'aw.gba\tAdvance Wars\ngs.gba\nplain.gba')" ]
}

@test "list_named_roms lists roms without a map.txt" {
    add_rom "aw.gba"
    add_rom "gs.gba"

    run list_named_roms "$ROM_FOLDER"
    [ "$output" = "$(printf 'aw.gba\ngs.gba')" ]
}

@test "list_roms leaves out roms hidden in map.txt" {
    add_rom "aw.gba"
    add_rom "bios.gba"
    printf 'aw.gba\tAdvance Wars\nbios.gba\t.bios\n' >"$SDCARD_PATH/Roms/$ROM_FOLDER/map.txt"

    run list_roms "$ROM_FOLDER"
    [ "$output" = "aw.gba" ]
}

@test "list_named_roms lists roms in subfolders with their own map.txt" {
    add_rom "top.gba"
    add_rom "Hacks/aw.gba"
    add_rom "0-Z/A/Advance Wars (USA).gba"
    printf 'aw.gba\tAdvance Wars\n' >"$SDCARD_PATH/Roms/$ROM_FOLDER/Hacks/map.txt"
    printf 'Hacks\tRom Hacks\ntop.gba\tTop Gear\n' >"$SDCARD_PATH/Roms/$ROM_FOLDER/map.txt"

    run list_named_roms "$ROM_FOLDER"
    [ "$status" -eq 0 ]
    [ "$output" = "$(printf '0-Z/A/Advance Wars (USA).gba\nHacks/aw.gba\tAdvance Wars\ntop.gba\tTop Gear')" ]
}

@test "list_named_roms skips hidden and disabled subfolders" {
    add_rom "aw.gba"
    add_rom ".Hidden/hidden.gba"
    add_rom "Old.disabled/old.gba"
    add_rom "Bios/bios.gba"
    add_rom ".media/aw.png"
    printf 'Bios\t.Bios\n' >"$SDCARD_PATH/Roms/$ROM_FOLDER/map.txt"

    run list_named_roms "$ROM_FOLDER"
    [ "$output" = "aw.gba" ]
}

@test "list_named_roms lists folders with a cue or m3u as one game" {
    add_rom "Final Fantasy VII (USA)/Final Fantasy VII (USA).m3u"
    add_rom "Final Fantasy VII (USA)/Final Fantasy VII (USA) (Disc 1).chd"
    add_rom "Hacks/Metal Gear Solid (USA)/Metal Gear Solid (USA).cue"
    add_rom "Hacks/Metal Gear Solid (USA)/Metal Gear Solid (USA).bin"
    printf 'Final Fantasy VII (USA)\tFF7\n' >"$SDCARD_PATH/Roms/$ROM_FOLDER/map.txt"

    run list_named_roms "$ROM_FOLDER"
    [ "$output" = "$(printf 'Final Fantasy VII (USA)\tFF7\nHacks/Metal Gear Solid (USA)')" ]
}

@test "fetch_artwork sends display names and matches again when map.txt changes" {
    add_rom "aw.gba"
    printf 'aw.gba\tAdvance Wars\n' >"$SDCARD_PATH/Roms/$ROM_FOLDER/map.txt"
    add_match "aw.gba" "$GITHUB_URL"
    make_available "$GITHUB_URL"

    run fetch_artwork "$ROM_FOLDER" boxart
    [ "$status" -eq 0 ]
    [ "$(cat "$SDCARD_PATH/Artwork/.cache/matches/$ROM_FOLDER.in.txt")" = "$(printf 'aw.gba\tAdvance Wars')" ]
    [ -f "$(media_image aw)" ]

    run fetch_artwork "$ROM_FOLDER" boxart
    [ "$(matcher_calls)" -eq 1 ]

    printf 'aw.gba\tAdvance Wars (USA)\n' >"$SDCARD_PATH/Roms/$ROM_FOLDER/map.txt"
    run fetch_artwork "$ROM_FOLDER" boxart
    [ "$status" -eq 0 ]
    [ "$(matcher_calls)" -eq 2 ]
}

@test "fetch_artwork falls back to github and copies images" {
    add_rom "Advance Wars (USA).gba"
    add_match "Advance Wars (USA).gba" "$LIBRETRO_URL"
    make_available "$GITHUB_URL"

    run fetch_artwork "$ROM_FOLDER" boxart
    [ "$status" -eq 0 ]
    [ "$(last_message)" = "Copied 1 images for 1 roms" ]
    [ -f "$(artwork_cache "Advance Wars (USA).gba")" ]
    [ "$(cat "$(media_image "Advance Wars (USA)")")" = "png:$GITHUB_URL" ]
    [ "$(image_requests)" = "$(printf '%s\n%s' "$LIBRETRO_URL" "$GITHUB_URL")" ]
}

@test "fetch_artwork tries the custom host first" {
    set_custom_host "https://mirror.example.com/thumbnails"
    add_rom "Advance Wars (USA).gba"
    add_match "Advance Wars (USA).gba" "$GITHUB_URL"
    make_available "$CUSTOM_URL"
    make_available "$GITHUB_URL"

    run fetch_artwork "$ROM_FOLDER" boxart
    [ "$status" -eq 0 ]
    [ "$(image_requests)" = "$CUSTOM_URL" ]
    [ "$(cat "$(media_image "Advance Wars (USA)")")" = "png:$CUSTOM_URL" ]
}

@test "fetch_artwork stops trying a host after repeated failures" {
    for game in A B C D E; do
        add_rom "$game.gba"
        url="$LIBRETRO_HOST/Nintendo%20-%20Game%20Boy%20Advance/Named_Boxarts/$game.png"
        add_match "$game.gba" "$url"
        make_available "$GITHUB_HOST/Nintendo_-_Game_Boy_Advance/HEAD/Named_Boxarts/$game.png"
    done

    run fetch_artwork "$ROM_FOLDER" boxart
    [ "$status" -eq 0 ]
    [ "$(last_message)" = "Copied 5 images for 5 roms" ]
    [ "$(image_requests | grep -c "^$LIBRETRO_HOST")" -eq "$HOST_FAILURE_THRESHOLD" ]
    [ "$(image_requests | grep -c "^$GITHUB_HOST")" -eq 5 ]
}

@test "fetch_artwork keeps using a host after a missing file once it has served images" {
    for game in A B C D E; do
        add_rom "$game.gba"
        url="$LIBRETRO_HOST/Nintendo%20-%20Game%20Boy%20Advance/Named_Boxarts/$game.png"
        add_match "$game.gba" "$url"
        if [ "$game" = "A" ] || [ "$game" = "E" ]; then
            make_available "$url"
        fi
    done
    toggle_host github

    run fetch_artwork "$ROM_FOLDER" boxart
    [ "$status" -eq 0 ]
    [ "$(last_message)" = "Copied 2 images for 5 roms (3 failed)" ]
    [ "$(image_requests | grep -c "^$LIBRETRO_HOST")" -eq 5 ]
    [ -f "$(media_image A)" ]
    [ -f "$(media_image E)" ]
    [ ! -f "$(media_image B)" ]
}

@test "fetch_artwork does not use a disabled host that was matched" {
    toggle_host libretro
    add_rom "Advance Wars (USA).gba"
    add_match "Advance Wars (USA).gba" "$LIBRETRO_URL"
    make_available "$LIBRETRO_URL"

    run fetch_artwork "$ROM_FOLDER" boxart
    [ "$status" -eq 0 ]
    [ "$(image_requests)" = "$GITHUB_URL" ]
    [ "$(last_message)" = "Copied 0 images for 1 roms (1 failed)" ]
}

@test "fetch_artwork reuses cached images and matches" {
    add_rom "Advance Wars (USA).gba"
    add_match "Advance Wars (USA).gba" "$GITHUB_URL"
    make_available "$GITHUB_URL"

    run fetch_artwork "$ROM_FOLDER" boxart
    [ "$status" -eq 0 ]
    rm -f "$FAKE_CURL_DIR/requests"

    run fetch_artwork "$ROM_FOLDER" boxart
    [ "$status" -eq 0 ]
    [ ! -f "$FAKE_CURL_DIR/requests" ]
    [ "$(last_message)" = "Copied 1 images for 1 roms" ]
}

@test "fetch_artwork refetches matches when the rom list changes" {
    add_rom "Advance Wars (USA).gba"
    add_match "Advance Wars (USA).gba" "$GITHUB_URL"
    make_available "$GITHUB_URL"
    run fetch_artwork "$ROM_FOLDER" boxart
    [ "$status" -eq 0 ]

    add_rom "Golden Sun (USA).gba"
    run fetch_artwork "$ROM_FOLDER" boxart
    [ "$status" -eq 0 ]
    [ "$(matcher_calls)" -eq 2 ]
    [ "$(last_message)" = "Copied 1 images for 2 roms" ]
}

@test "fetch_artwork refetches the matches of every art type when the rom list changes" {
    add_rom "Advance Wars (USA).gba"
    add_match "Advance Wars (USA).gba" "$GITHUB_URL"
    make_available "$GITHUB_URL"
    run fetch_artwork "$ROM_FOLDER" boxart
    run fetch_artwork "$ROM_FOLDER" snap

    add_rom "Golden Sun (USA).gba"
    run fetch_artwork "$ROM_FOLDER" boxart
    run fetch_artwork "$ROM_FOLDER" snap
    [ "$(matcher_calls)" -eq 4 ]
}

@test "fetch_artwork checks certificates" {
    add_rom "Advance Wars (USA).gba"
    add_match "Advance Wars (USA).gba" "$GITHUB_URL"
    make_available "$GITHUB_URL"

    run fetch_artwork "$ROM_FOLDER" boxart
    [ "$status" -eq 0 ]
    [ "$(grep -vc -e "--cacert $CA_BUNDLE" "$FAKE_CURL_DIR/arguments")" -eq 0 ]
}

@test "fetch_artwork reports a wrong clock when certificate checks fail" {
    add_rom "Advance Wars (USA).gba"
    add_match "Advance Wars (USA).gba" "$GITHUB_URL"
    touch "$FAKE_CURL_DIR/certificate-fail"

    run fetch_artwork "$ROM_FOLDER" boxart
    [ "$status" -ne 0 ]
    [ "$(last_message)" = "Secure connection failed, check the date and time" ]
}

@test "fetch_artwork does not blame the clock for a custom host certificate" {
    set_custom_host "https://mirror.example.com/thumbnails"
    toggle_host libretro
    toggle_host github
    add_rom "Advance Wars (USA).gba"
    add_match "Advance Wars (USA).gba" "$CUSTOM_URL"
    touch "$FAKE_CURL_DIR/certificate-fail"

    run fetch_artwork "$ROM_FOLDER" boxart
    [ "$status" -eq 0 ]
    [ "$(last_message)" = "Copied 0 images for 1 roms (1 failed)" ]
}

@test "fetch_artwork uses incomplete matches without saving them" {
    echo 3 >"$FAKE_MATCHER_DIR/exit-code"
    add_rom "Advance Wars (USA).gba"
    add_match "Advance Wars (USA).gba" "$GITHUB_URL"
    make_available "$GITHUB_URL"

    run fetch_artwork "$ROM_FOLDER" boxart
    [ "$status" -eq 0 ]
    [ "$(last_message)" = "Copied 1 images for 1 roms" ]
    [ ! -f "$(saved_matches boxart)" ]
}

@test "fetch_artwork shows the message of successful matching" {
    echo "The GitHub token was rejected" >"$FAKE_MATCHER_DIR/message"
    add_rom "Advance Wars (USA).gba"
    add_match "Advance Wars (USA).gba" "$GITHUB_URL"
    make_available "$GITHUB_URL"

    run fetch_artwork "$ROM_FOLDER" boxart
    [ "$status" -eq 0 ]
    grep -q "The GitHub token was rejected" "$FAKE_PRESENTER_LOG"
    [ "$(last_message)" = "Copied 1 images for 1 roms" ]
}

@test "fetch_artwork works with the real artwork-matcher" {
    mkdir -p "$BATS_TEST_TMPDIR/bin" "$SDCARD_PATH/Artwork/.cache/listings"
    (cd "$BATS_TEST_DIRNAME/.." && go build -o "$BATS_TEST_TMPDIR/bin/artwork-matcher" ./cmd/artwork-matcher)
    export PATH="$BATS_TEST_TMPDIR/bin:$PATH"
    CA_BUNDLE=""

    # a cached listing, so that nothing is fetched
    printf '%s\t%s\n' "Advance Wars (USA)" "$GITHUB_URL" \
        >"$SDCARD_PATH/Artwork/.cache/listings/raw.githubusercontent.com_libretro-thumbnails.Nintendo - Game Boy Advance.Named_Boxarts.txt"
    add_rom "Advance Wars (U) [!].gba"
    add_rom "Unknown Game.gba"
    make_available "$GITHUB_URL"

    run fetch_artwork "$ROM_FOLDER" boxart
    [ "$status" -eq 0 ]
    [ "$(last_message)" = "Copied 1 images for 2 roms" ]
    [ "$(cat "$(media_image "Advance Wars (U) [!]")")" = "png:$GITHUB_URL" ]
}

# tag_map prints the saved tag mappings
tag_map() {
    cat "$USERDATA_PATH/$PAK_NAME/tag-map.txt"
}

@test "set_tag_mapping adds, replaces and removes mappings" {
    set_tag_mapping MYGB GB
    set_tag_mapping OTHER GBA
    [ "$(tag_map)" = "$(printf 'MYGB\tGB\nOTHER\tGBA')" ]

    set_tag_mapping MYGB GBC
    [ "$(tag_map)" = "$(printf 'OTHER\tGBA\nMYGB\tGBC')" ]

    set_tag_mapping MYGB ""
    [ "$(tag_map)" = "$(printf 'OTHER\tGBA')" ]

    # a mapping to the tag itself is the same as none
    set_tag_mapping OTHER OTHER
    [ "$(tag_map)" = "" ]
}

@test "set_tag_mapping replaces a hand-edited mapping with spaces around its tag" {
    mkdir -p "$USERDATA_PATH/$PAK_NAME"
    printf ' MYGB \tGB\n' >"$USERDATA_PATH/$PAK_NAME/tag-map.txt"

    set_tag_mapping MYGB GBC
    [ "$(tag_map)" = "$(printf 'MYGB\tGBC')" ]
}

@test "action_menu shows the system roms are matched with" {
    select_items cancel
    run action_menu "$ROM_FOLDER"
    grep -Fxq "System: GBA" /tmp/action.list

    select_items cancel
    run action_menu "Game Boy (MYGB)"
    grep -Fxq "System: none" /tmp/action.list

    set_tag_mapping MYGB GB
    select_items cancel
    run action_menu "Game Boy (MYGB)"
    grep -Fxq "System: GB" /tmp/action.list
    [ "$(tail -n 1 /tmp/action.list)" = "Delete Artwork" ]

    select_items cancel
    run action_menu "$PICO8_FOLDER"
    run grep -q "System:" /tmp/action.list
    [ "$status" -ne 0 ]
}

@test "pick_system saves the picked system of a folder" {
    export FAKE_LIST_LOG="$BATS_TEST_TMPDIR/lists"
    select_items 1
    pick_system "Game Boy (MYGB)"
    [ "$(tag_map)" = "$(printf 'MYGB\tGB')" ]
    [ "$(last_message)" = "System for MYGB set to GB" ]
    [ "$(cat "$FAKE_LIST_LOG")" = "$(printf '%s\n' "--- choices" "None" "GB - Nintendo - Game Boy" "GBA - Nintendo - Game Boy Advance" "GBC - Nintendo - Game Boy Color")" ]

    select_items cancel
    run pick_system "Game Boy (MYGB)"
    [ "$status" -ne 0 ]
    [ "$(tag_map)" = "$(printf 'MYGB\tGB')" ]

    select_items 0
    pick_system "Game Boy (MYGB)"
    [ "$(tag_map)" = "" ]
    [ "$(last_message)" = "System for MYGB cleared" ]
}

@test "pick_system keeps the selected folder of the main loop" {
    selection="Game Boy (MYGB)"
    select_items 2
    pick_system "$selection"
    [ "$selection" = "Game Boy (MYGB)" ]
}

@test "ensure_system asks for the system of an unknown tag" {
    export FAKE_LIST_LOG="$BATS_TEST_TMPDIR/lists"
    ensure_system "$ROM_FOLDER"
    [ ! -f "$FAKE_LIST_LOG" ]

    select_items cancel
    run ensure_system "Game Boy (MYGB)"
    [ "$status" -ne 0 ]

    select_items 0
    run ensure_system "Game Boy (MYGB)"
    [ "$status" -ne 0 ]

    select_items 1
    run ensure_system "Game Boy (MYGB)"
    [ "$status" -eq 0 ]
    [ "$(tag_map)" = "$(printf 'MYGB\tGB')" ]
}

@test "fetch_artwork passes the tag mappings to artwork-matcher" {
    add_rom "Advance Wars (USA).gba"
    add_match "Advance Wars (USA).gba" "$GITHUB_URL"
    make_available "$GITHUB_URL"

    run fetch_artwork "$ROM_FOLDER" boxart
    [ "$status" -eq 0 ]
    [[ "$(head -n 1 "$FAKE_MATCHER_DIR/calls")" == "-tag GBA "*" -tagmap $USERDATA_PATH/$PAK_NAME/tag-map.txt" ]]
}

@test "fetch_artwork matches again when the system of its tag changes" {
    ROM_FOLDER="Game Boy (MYGB)"
    set_tag_mapping MYGB GB
    add_rom "Advance Wars (USA).gba"
    add_match "Advance Wars (USA).gba" "$GITHUB_URL"
    make_available "$GITHUB_URL"

    run fetch_artwork "$ROM_FOLDER" boxart
    [ "$status" -eq 0 ]
    run fetch_artwork "$ROM_FOLDER" boxart
    [ "$(matcher_calls)" -eq 1 ]

    set_tag_mapping MYGB GBA
    run fetch_artwork "$ROM_FOLDER" boxart
    [ "$status" -eq 0 ]
    [ "$(matcher_calls)" -eq 2 ]
    [ "$(cat "$SDCARD_PATH/Artwork/.cache/matches/$ROM_FOLDER.tag")" = "GBA" ]
}

@test "fetch_artwork matches a mapped tag with the real artwork-matcher" {
    mkdir -p "$BATS_TEST_TMPDIR/bin" "$SDCARD_PATH/Artwork/.cache/listings"
    (cd "$BATS_TEST_DIRNAME/.." && go build -o "$BATS_TEST_TMPDIR/bin/artwork-matcher" ./cmd/artwork-matcher)
    export PATH="$BATS_TEST_TMPDIR/bin:$PATH"
    CA_BUNDLE=""

    printf '%s\t%s\n' "Advance Wars (USA)" "$GITHUB_URL" \
        >"$SDCARD_PATH/Artwork/.cache/listings/raw.githubusercontent.com_libretro-thumbnails.Nintendo - Game Boy Advance.Named_Boxarts.txt"
    ROM_FOLDER="Game Boy Advance (MYGBA)"
    add_rom "Advance Wars (USA).gba"
    make_available "$GITHUB_URL"

    run resolve_tag "$ROM_FOLDER"
    [ "$status" -ne 0 ]
    [ "$output" = "MYGBA" ]

    set_tag_mapping MYGBA GBA
    run resolve_tag "$ROM_FOLDER"
    [ "$status" -eq 0 ]
    [ "$output" = "GBA" ]

    run fetch_artwork "$ROM_FOLDER" boxart
    [ "$status" -eq 0 ]
    [ "$(last_message)" = "Copied 1 images for 1 roms" ]
    [ "$(cat "$(media_image "Advance Wars (USA)")")" = "png:$GITHUB_URL" ]
}

@test "fetch_artwork resizes images for minui" {
    export PLATFORM="tg5040"
    add_rom "Advance Wars (USA).gba"
    add_match "Advance Wars (USA).gba" "$GITHUB_URL"
    make_available "$GITHUB_URL"

    run fetch_artwork "$ROM_FOLDER" boxart
    [ "$status" -eq 0 ]
    [ -f "$SDCARD_PATH/Roms/$ROM_FOLDER/.res/Advance Wars (USA).gba.png" ]
    [ "$(last_message)" = "Copied 1 images for 1 roms" ]
    [[ "$(tail -n 1 "$FAKE_GM_LOG")" == *" -resize 300 "* ]]
}

@test "fetch_artwork resizes cached images to a new minui image width" {
    export PLATFORM="tg5040"
    add_rom "Advance Wars (USA).gba"
    add_match "Advance Wars (USA).gba" "$GITHUB_URL"
    make_available "$GITHUB_URL"

    run fetch_artwork "$ROM_FOLDER" boxart
    [ "$status" -eq 0 ]
    requests="$(image_requests)"

    set_minui_image_width 400
    run fetch_artwork "$ROM_FOLDER" boxart
    [ "$status" -eq 0 ]
    [ "$(image_requests)" = "$requests" ]
    [ "$(wc -l <"$FAKE_GM_LOG" | tr -d ' ')" -eq 2 ]
    [[ "$(tail -n 1 "$FAKE_GM_LOG")" == *" -resize 400 "* ]]
    [ "$(last_message)" = "Copied 1 images for 1 roms" ]
}

@test "fetch_artwork does not resize images for nextui" {
    set_minui_image_width 400
    add_rom "Advance Wars (USA).gba"
    add_match "Advance Wars (USA).gba" "$GITHUB_URL"
    make_available "$GITHUB_URL"

    run fetch_artwork "$ROM_FOLDER" boxart
    [ "$status" -eq 0 ]
    [ "$(cat "$(media_image "Advance Wars (USA)")")" = "png:$GITHUB_URL" ]
    [ ! -s "$FAKE_GM_LOG" ]
}

@test "fetch_artwork copies images into subfolders for nextui" {
    add_rom "Hacks/Advance Wars (USA).gba"
    add_rom "Hacks/Empty/.keep"
    add_match "Hacks/Advance Wars (USA).gba" "$GITHUB_URL"
    make_available "$GITHUB_URL"

    run fetch_artwork "$ROM_FOLDER" boxart
    [ "$status" -eq 0 ]
    [ "$(last_message)" = "Copied 1 images for 1 roms" ]
    [ "$(cat "$SDCARD_PATH/Artwork/.cache/matches/$ROM_FOLDER.in.txt")" = "Hacks/Advance Wars (USA).gba" ]
    [ -f "$(artwork_cache "Hacks/Advance Wars (USA).gba")" ]
    [ "$(cat "$SDCARD_PATH/Roms/$ROM_FOLDER/Hacks/.media/Advance Wars (USA).png")" = "png:$GITHUB_URL" ]
    [ ! -d "$SDCARD_PATH/Roms/$ROM_FOLDER/.media" ]
}

@test "fetch_artwork copies images into subfolders for minui" {
    export PLATFORM="tg5040"
    add_rom "0-Z/A/Advance Wars (USA).gba"
    add_match "0-Z/A/Advance Wars (USA).gba" "$GITHUB_URL"
    make_available "$GITHUB_URL"

    run fetch_artwork "$ROM_FOLDER" boxart
    [ "$status" -eq 0 ]
    [ -f "$SDCARD_PATH/Roms/$ROM_FOLDER/0-Z/A/.res/Advance Wars (USA).gba.png" ]
}

@test "fetch_artwork copies the image of a game folder beside it" {
    add_rom "Dr. Mario (USA)/Dr. Mario (USA).m3u"
    add_match "Dr. Mario (USA)" "$GITHUB_URL"
    make_available "$GITHUB_URL"

    run fetch_artwork "$ROM_FOLDER" boxart
    [ "$status" -eq 0 ]
    [ -f "$(media_image "Dr")" ]
    [ ! -d "$SDCARD_PATH/Roms/$ROM_FOLDER/Dr. Mario (USA)/.media" ]

    export PLATFORM="tg5040"
    run fetch_artwork "$ROM_FOLDER" boxart
    [ -f "$SDCARD_PATH/Roms/$ROM_FOLDER/.res/Dr. Mario (USA).png" ]
}

@test "fetch_artwork matches roms in subfolders with the real artwork-matcher" {
    mkdir -p "$BATS_TEST_TMPDIR/bin" "$SDCARD_PATH/Artwork/.cache/listings"
    (cd "$BATS_TEST_DIRNAME/.." && go build -o "$BATS_TEST_TMPDIR/bin/artwork-matcher" ./cmd/artwork-matcher)
    export PATH="$BATS_TEST_TMPDIR/bin:$PATH"
    CA_BUNDLE=""

    printf '%s\t%s\n' "Advance Wars (USA)" "$GITHUB_URL" \
        >"$SDCARD_PATH/Artwork/.cache/listings/raw.githubusercontent.com_libretro-thumbnails.Nintendo - Game Boy Advance.Named_Boxarts.txt"
    add_rom "Hacks/aw.gba"
    printf 'aw.gba\tAdvance Wars\n' >"$SDCARD_PATH/Roms/$ROM_FOLDER/Hacks/map.txt"
    add_rom "0-Z/A/Advance Wars (U) [!].gba"
    make_available "$GITHUB_URL"

    run fetch_artwork "$ROM_FOLDER" boxart
    [ "$status" -eq 0 ]
    [ "$(last_message)" = "Copied 2 images for 2 roms" ]
    [ -f "$SDCARD_PATH/Roms/$ROM_FOLDER/Hacks/.media/aw.png" ]
    [ -f "$SDCARD_PATH/Roms/$ROM_FOLDER/0-Z/A/.media/Advance Wars (U) [!].png" ]
}

@test "delete_all_images removes artwork in subfolders and keeps backgrounds" {
    add_image ".media/top.png"
    add_image ".media/bg.png"
    add_image "Hacks/.media/aw.png"
    add_image "Hacks/.media/bglist.png"
    add_image "0-Z/A/.res/aw.gba.png"
    add_image "Hacks/aw.png"
    mkdir -p "$SDCARD_PATH/Artwork/$ROM_FOLDER/boxart/Hacks"
    select_items 0

    run delete_all_images "$ROM_FOLDER"
    [ "$status" -eq 0 ]
    [ "$(last_message)" = "All images deleted" ]
    [ ! -e "$SDCARD_PATH/Roms/$ROM_FOLDER/.media/top.png" ]
    [ -f "$SDCARD_PATH/Roms/$ROM_FOLDER/.media/bg.png" ]
    [ ! -e "$SDCARD_PATH/Roms/$ROM_FOLDER/Hacks/.media/aw.png" ]
    [ -f "$SDCARD_PATH/Roms/$ROM_FOLDER/Hacks/.media/bglist.png" ]
    [ ! -d "$SDCARD_PATH/Roms/$ROM_FOLDER/0-Z/A/.res" ]
    [ -f "$SDCARD_PATH/Roms/$ROM_FOLDER/Hacks/aw.png" ]
    [ ! -d "$SDCARD_PATH/Artwork/$ROM_FOLDER" ]
}

@test "select_images_to_delete lists images in subfolders and deletes their downloaded copies" {
    add_image ".media/top.png"
    add_image ".media/bg.png"
    add_image "Hacks/.media/aw.png"
    add_image "Hacks/.res/aw.gba.png"
    add_image ".Hidden/.media/hidden.png"
    mkdir -p "$SDCARD_PATH/Artwork/$ROM_FOLDER/boxart/Hacks"
    touch "$SDCARD_PATH/Artwork/$ROM_FOLDER/boxart/Hacks/aw.gba.png"
    touch "$SDCARD_PATH/Artwork/$ROM_FOLDER/boxart/Hacks/aw.v2.gba.png"
    touch "$SDCARD_PATH/Artwork/$ROM_FOLDER/boxart/aw.gba.png"
    select_items 0 0

    run select_images_to_delete "$ROM_FOLDER"
    [ "$status" -eq 0 ]
    [ "$(last_message)" = "Image deleted" ]
    [ "$(cat /tmp/images.list)" = "$(printf 'Hacks/aw.png\ntop.png')" ]
    [ ! -e "$SDCARD_PATH/Roms/$ROM_FOLDER/Hacks/.media/aw.png" ]
    [ -f "$SDCARD_PATH/Roms/$ROM_FOLDER/Hacks/.res/aw.gba.png" ]
    [ ! -e "$SDCARD_PATH/Artwork/$ROM_FOLDER/boxart/Hacks/aw.gba.png" ]
    [ -f "$SDCARD_PATH/Artwork/$ROM_FOLDER/boxart/Hacks/aw.v2.gba.png" ]
    [ -f "$SDCARD_PATH/Artwork/$ROM_FOLDER/boxart/aw.gba.png" ]
}

@test "select_images_to_delete deletes images in subfolders for minui" {
    export PLATFORM="tg5040"
    add_image "Hacks/.res/aw.gba.png"
    add_image "Hacks/.media/aw.png"
    mkdir -p "$SDCARD_PATH/Artwork/$ROM_FOLDER/snap/Hacks"
    touch "$SDCARD_PATH/Artwork/$ROM_FOLDER/snap/Hacks/aw.gba.png"
    select_items 0 0

    run select_images_to_delete "$ROM_FOLDER"
    [ "$status" -eq 0 ]
    [ "$(cat /tmp/images.list)" = "Hacks/aw.gba.png" ]
    [ ! -e "$SDCARD_PATH/Roms/$ROM_FOLDER/Hacks/.res/aw.gba.png" ]
    [ ! -e "$SDCARD_PATH/Artwork/$ROM_FOLDER/snap/Hacks/aw.gba.png" ]
}

@test "is_pico8_folder accepts the PICO-8 tags" {
    is_pico8_folder "Pico-8 (P8)"
    is_pico8_folder "Pico-8 (pico8)"
    is_pico8_folder "Pico-8 (PICO)"
    run is_pico8_folder "$ROM_FOLDER"
    [ "$status" -ne 0 ]
    run is_pico8_folder "P8"
    [ "$status" -ne 0 ]
}

@test "action_menu offers to copy cart images for PICO-8 folders" {
    echo 0 >"$FAKE_LIST_SELECTIONS"
    run action_menu "$PICO8_FOLDER"
    [ "$status" -eq 0 ]
    [ "$output" = "Copy Cart Images" ]
    [ "$(cat /tmp/action.list)" = "$(printf '%s\n' "Copy Cart Images" "Delete Artwork")" ]

    echo 0 >"$FAKE_LIST_SELECTIONS"
    run action_menu "$ROM_FOLDER"
    [ "$output" = "Download Boxart as Artwork" ]
    [ "$(wc -l </tmp/action.list | tr -d ' ')" -eq 5 ]
}

@test "cart_image finds the image of png and text carts" {
    add_cart "game.p8.png"
    add_cart "GAME.P8.PNG"
    add_cart "other.p8"
    add_cart "other.p8.png"
    add_cart "lonely.p8"
    add_cart "game.zip"
    add_cart "game.zip.png"

    run cart_image "$PICO8_FOLDER" "game.p8.png"
    [ "$output" = "$SDCARD_PATH/Roms/$PICO8_FOLDER/game.p8.png" ]
    run cart_image "$PICO8_FOLDER" "GAME.P8.PNG"
    [ "$output" = "$SDCARD_PATH/Roms/$PICO8_FOLDER/GAME.P8.PNG" ]
    run cart_image "$PICO8_FOLDER" "other.p8"
    [ "$output" = "$SDCARD_PATH/Roms/$PICO8_FOLDER/other.p8.png" ]
    run cart_image "$PICO8_FOLDER" "lonely.p8"
    [ "$status" -ne 0 ]
    run cart_image "$PICO8_FOLDER" "game.zip"
    [ "$status" -ne 0 ]
}

@test "copy_cart_images copies carts as is for nextui" {
    add_cart "game.p8.png"
    add_cart "other.p8"
    add_cart "other.p8.png"
    add_cart "lonely.p8"

    run copy_cart_images "$PICO8_FOLDER"
    [ "$status" -eq 0 ]
    [ "$(last_message)" = "Copied 3 images for 4 roms" ]
    cmp "$SDCARD_PATH/Roms/$PICO8_FOLDER/game.p8.png" "$(cart_media_image game.p8)"
    [ "$(cat "$(cart_media_image other)")" = "cart:other.p8.png" ]
    [ "$(cat "$(cart_media_image other.p8)")" = "cart:other.p8.png" ]
    [ ! -f "$(cart_media_image lonely)" ]
    [ ! -f "$FAKE_CURL_DIR/requests" ]
    [ ! -f "$FAKE_MATCHER_DIR/calls" ]
}

@test "copy_cart_images works with no hosts enabled" {
    toggle_host libretro
    toggle_host github
    add_cart "game.p8.png"

    run copy_cart_images "$PICO8_FOLDER"
    [ "$status" -eq 0 ]
    [ "$(last_message)" = "Copied 1 images for 1 roms" ]
}

@test "copy_cart_images overwrites existing artwork" {
    add_cart "game.p8.png" "old"
    run copy_cart_images "$PICO8_FOLDER"

    add_cart "game.p8.png" "new"
    run copy_cart_images "$PICO8_FOLDER"
    [ "$status" -eq 0 ]
    [ "$(cat "$(cart_media_image game.p8)")" = "new" ]
}

@test "copy_cart_images does not resize carts for minui" {
    export PLATFORM="tg5040"
    mkdir -p "$BATS_TEST_TMPDIR/bin"
    printf '#!/bin/sh\nexit 1\n' >"$BATS_TEST_TMPDIR/bin/gm"
    chmod +x "$BATS_TEST_TMPDIR/bin/gm"
    export PATH="$BATS_TEST_TMPDIR/bin:$PATH"
    add_cart "game.p8.png"

    run copy_cart_images "$PICO8_FOLDER"
    [ "$status" -eq 0 ]
    cmp "$SDCARD_PATH/Roms/$PICO8_FOLDER/game.p8.png" "$SDCARD_PATH/Roms/$PICO8_FOLDER/.res/game.p8.png.png"
}

@test "copy_cart_images reports when there are no carts" {
    add_cart "lonely.p8"

    run copy_cart_images "$PICO8_FOLDER"
    [ "$status" -ne 0 ]
    [ "$(last_message)" = "No cart images found in $PICO8_FOLDER" ]
}

@test "copy_cart_images copies carts in subfolders" {
    add_cart "game.p8.png"
    add_cart "Demos/demo.p8.png"
    add_cart "Demos/Jams/jam.p8"
    add_cart "Demos/Jams/jam.p8.png"

    run copy_cart_images "$PICO8_FOLDER"
    [ "$status" -eq 0 ]
    [ "$(last_message)" = "Copied 4 images for 4 roms" ]
    [ -f "$(cart_media_image game.p8)" ]
    [ "$(cat "$SDCARD_PATH/Roms/$PICO8_FOLDER/Demos/.media/demo.p8.png")" = "cart:Demos/demo.p8.png" ]
    [ "$(cat "$SDCARD_PATH/Roms/$PICO8_FOLDER/Demos/Jams/.media/jam.png")" = "cart:Demos/Jams/jam.p8.png" ]
    [ -f "$SDCARD_PATH/Roms/$PICO8_FOLDER/Demos/Jams/.media/jam.p8.png" ]
}

@test "show_progress shows a STOP button and stops the scrape when B is pressed" {
    export FAKE_PRESENTER_ARGS_LOG="$BATS_TEST_TMPDIR/presenter-args.log"
    export FAKE_PRESENTER_EXIT="$PRESENTER_CANCELLED"

    show_progress "Downloaded 10/20"
    wait
    [ "$(last_message)" = "Downloaded 10/20" ]
    [[ "$(cat "$FAKE_PRESENTER_ARGS_LOG")" == *"--timeout 0 --cancel-show --cancel-text STOP"* ]]
    scrape_cancelled
}

@test "show_progress does not stop the scrape when its message is replaced" {
    export FAKE_PRESENTER_EXIT=143

    show_progress "Downloaded 10/20"
    wait
    ! scrape_cancelled
}

@test "run_cancellable returns the exit code of its command" {
    run run_cancellable sh -c 'exit 7'
    [ "$status" -eq 7 ]
    [ ! -f "$SCRAPE_PID_FILE" ]
}

@test "cancel_scrape kills the command run_cancellable waits on" {
    (
        until [ -f "$SCRAPE_PID_FILE" ]; do sleep 0.1; done
        cancel_scrape
    ) &
    SECONDS=0
    run run_cancellable sleep 30
    wait
    [ "$status" -eq 143 ]
    [ "$SECONDS" -lt 10 ]
    scrape_cancelled
}

@test "run_cancellable does not run its command once the scrape is stopped" {
    touch "$SCRAPE_CANCEL_FILE"
    run run_cancellable touch "$BATS_TEST_TMPDIR/ran"
    [ "$status" -eq 143 ]
    [ ! -f "$BATS_TEST_TMPDIR/ran" ]
}

@test "download_artwork does not try the next host after a stopped download" {
    echo 1 >"$FAKE_CURL_DIR/cancel-after"
    enabled_hosts >/tmp/artwork-hosts
    mkdir -p /tmp/artwork-host-state

    run download_artwork "$BATS_TEST_TMPDIR/image.png" "$LIBRETRO_URL" /tmp/artwork-hosts /tmp/artwork-host-state
    [ "$status" -ne 0 ]
    [ "$(image_requests)" = "$LIBRETRO_URL" ]
    [ ! -f /tmp/artwork-host-state/1.failures ]
}

@test "fetch_artwork stops while matching without saving matches" {
    add_rom "Advance Wars (USA).gba"
    add_match "Advance Wars (USA).gba" "$GITHUB_URL"
    make_available "$GITHUB_URL"
    touch "$FAKE_MATCHER_DIR/cancel"

    run fetch_artwork "$ROM_FOLDER" boxart
    [ "$status" -eq 1 ]
    [ "$(last_message)" = "Stopped while matching artwork" ]
    [ ! -f "$SDCARD_PATH/Artwork/.cache/matches/$ROM_FOLDER.boxart.out.txt" ]
    [ ! -f /tmp/artwork-matches ]
    [ ! -f "$FAKE_CURL_DIR/requests" ]
}

@test "fetch_artwork stops while downloading without copying images" {
    for game in A B; do
        add_rom "$game.gba"
        url="$GITHUB_HOST/Nintendo_-_Game_Boy_Advance/HEAD/Named_Boxarts/$game.png"
        add_match "$game.gba" "$url"
        make_available "$url"
    done
    toggle_host libretro
    echo 1 >"$FAKE_CURL_DIR/cancel-after"

    run fetch_artwork "$ROM_FOLDER" boxart
    [ "$status" -eq 1 ]
    [ "$(last_message)" = "Stopped after downloading 1/2" ]
    [ "$(image_requests | wc -l | tr -d ' ')" -eq 1 ]
    [ -f "$(artwork_cache A.gba)" ]
    [ ! -d "$SDCARD_PATH/Roms/$ROM_FOLDER/.media" ]
    [ ! -d /tmp/artwork-host-state ]
}

@test "fetch_artwork does not count a stopped download as downloaded or failed" {
    for game in A B; do
        add_rom "$game.gba"
        add_match "$game.gba" "$GITHUB_HOST/Nintendo_-_Game_Boy_Advance/HEAD/Named_Boxarts/$game.png"
    done
    toggle_host libretro
    echo 1 >"$FAKE_CURL_DIR/cancel-after"

    run fetch_artwork "$ROM_FOLDER" boxart
    [ "$status" -eq 1 ]
    [ "$(last_message)" = "Stopped after downloading 0/2" ]
    [ "$(image_requests | wc -l | tr -d ' ')" -eq 1 ]
}

@test "fetch_artwork stops while copying images" {
    export PLATFORM="tg5040"
    export FAKE_GM_CANCEL_AFTER=1
    for game in A B; do
        add_rom "$game.gba"
        url="$GITHUB_HOST/Nintendo_-_Game_Boy_Advance/HEAD/Named_Boxarts/$game.png"
        add_match "$game.gba" "$url"
        make_available "$url"
    done
    toggle_host libretro

    run fetch_artwork "$ROM_FOLDER" boxart
    [ "$status" -eq 1 ]
    [ "$(last_message)" = "Stopped after copying 1 images" ]
    [ -f "$SDCARD_PATH/Roms/$ROM_FOLDER/.res/A.gba.png" ]
    [ ! -f "$SDCARD_PATH/Roms/$ROM_FOLDER/.res/B.gba.png" ]
}

@test "copy_cart_images stops when the scrape is stopped" {
    add_cart "game.p8.png"
    touch "$SCRAPE_CANCEL_FILE"

    run copy_cart_images "$PICO8_FOLDER"
    [ "$status" -eq 1 ]
    [ "$(last_message)" = "Stopped after copying 0 images" ]
    [ ! -f "$(cart_media_image game.p8)" ]
    [ ! -f /tmp/cart-roms ]
}

@test "get_source defaults to libretro and toggles to screenscraper" {
    [ "$(get_source)" = "libretro" ]
    [ "$(source_name)" = "Libretro" ]

    toggle_source
    [ "$(get_source)" = "screenscraper" ]
    [ "$(source_name)" = "ScreenScraper" ]

    toggle_source
    [ "$(get_source)" = "libretro" ]
    [ ! -f "$USERDATA_PATH/$PAK_NAME/source" ]

    run set_source elsewhere
    [ "$status" -ne 0 ]
}

@test "settings_menu lists the settings of the selected source" {
    export FAKE_LIST_LOG="$BATS_TEST_TMPDIR/lists"
    select_items 0 cancel
    run settings_menu
    [ "$status" -eq 0 ]
    [ "$(get_source)" = "screenscraper" ]

    expected="$(printf '%s\n' "--- settings" "Source: Libretro" "Custom host: none" "Libretro host: enabled" \
        "GitHub host: enabled" "GitHub token: none" "MinUI image width: 300" \
        "--- settings" "Source: ScreenScraper" "ScreenScraper account" "Preferred region: auto" \
        "Mix style: mixrbv2" "MinUI image width: 300")"
    [ "$(cat "$FAKE_LIST_LOG")" = "$expected" ]
}

@test "switching sources keeps the matches of both" {
    add_rom "Advance Wars (USA).gba"
    add_match "Advance Wars (USA).gba" "$GITHUB_URL"
    make_available "$GITHUB_URL"
    run fetch_artwork "$ROM_FOLDER" boxart
    [ "$status" -eq 0 ]

    use_screenscraper
    rm -f "$FAKE_MATCHER_DIR/response"
    add_match "Advance Wars (USA).gba" "$SCREENSCRAPER_URL"
    make_fetchable "$SCREENSCRAPER_URL"
    run fetch_artwork "$ROM_FOLDER" boxart
    [ "$status" -eq 0 ]
    [ "$(match_calls)" -eq 2 ]

    set_source libretro
    run fetch_artwork "$ROM_FOLDER" boxart
    use_screenscraper
    run fetch_artwork "$ROM_FOLDER" boxart
    [ "$(match_calls)" -eq 2 ]
    [ -f "$(saved_matches boxart)" ]
    [ -f "$(screenscraper_matches boxart)" ]
}

@test "changing the hosts leaves screenscraper matches alone" {
    mkdir -p "$(dirname "$(screenscraper_matches boxart)")"
    touch "$(screenscraper_matches boxart)"

    toggle_host github
    set_custom_host "https://mirror.example.com"
    [ -f "$(screenscraper_matches boxart)" ]
}

@test "screenscraper_account_menu saves secrets without logging them" {
    export FAKE_LIST_LOG="$BATS_TEST_TMPDIR/lists"
    export FAKE_KEYBOARD_VALUE="  pass word  "
    select_items 1 cancel
    log="$(
        exec 2>&1
        set -x
        screenscraper_account_menu
    )"
    [ "$(cat "$USERDATA_PATH/$PAK_NAME/screenscraper-dev-password")" = "pass word" ]
    [ "$(last_message)" = "ScreenScraper developer password saved" ]
    [ ! -f /tmp/keyboard-output ]
    [[ "$log" == *"minui-keyboard"* ]]
    [[ "$log" != *"pass word"* ]]
    grep -q "Developer password: set" "$FAKE_LIST_LOG"
    grep -q "Username: none" "$FAKE_LIST_LOG"

    export FAKE_KEYBOARD_VALUE=""
    select_items 1 cancel
    run screenscraper_account_menu
    [ "$(last_message)" = "ScreenScraper developer password cleared" ]
    [ ! -f "$USERDATA_PATH/$PAK_NAME/screenscraper-dev-password" ]
}

@test "screenscraper_account_menu edits every credential" {
    for index in 0 2 3; do
        export FAKE_KEYBOARD_VALUE="value-$index"
        select_items "$index" cancel
        run screenscraper_account_menu
        [ "$status" -eq 0 ]
    done
    [ "$(cat "$USERDATA_PATH/$PAK_NAME/screenscraper-dev-id")" = "value-0" ]
    [ "$(cat "$USERDATA_PATH/$PAK_NAME/screenscraper-username")" = "value-2" ]
    [ "$(cat "$USERDATA_PATH/$PAK_NAME/screenscraper-password")" = "value-3" ]
}

@test "has_screenscraper_dev_credentials needs both developer credentials" {
    run has_screenscraper_dev_credentials
    [ "$status" -ne 0 ]

    mkdir -p "$USERDATA_PATH/$PAK_NAME"
    echo "dev-id" >"$USERDATA_PATH/$PAK_NAME/screenscraper-dev-id"
    run has_screenscraper_dev_credentials
    [ "$status" -ne 0 ]

    echo "dev-password" >"$USERDATA_PATH/$PAK_NAME/screenscraper-dev-password"
    has_screenscraper_dev_credentials
}

@test "set_screenscraper_region forgets screenscraper matches and images" {
    screenscraper_image="$SDCARD_PATH/Artwork/$ROM_FOLDER/screenscraper/boxart/aw.gba.png"
    libretro_image="$SDCARD_PATH/Artwork/$ROM_FOLDER/boxart/aw.gba.png"
    mkdir -p "$(dirname "$screenscraper_image")" "$(dirname "$libretro_image")" "$(dirname "$(screenscraper_matches boxart)")"
    touch "$screenscraper_image" "$libretro_image" "$(screenscraper_matches boxart)"
    mkdir -p "$SDCARD_PATH/Artwork/.cache/screenscraper/12"
    touch "$SDCARD_PATH/Artwork/.cache/screenscraper/12/lookup.json"

    [ -z "$(get_screenscraper_region)" ]
    set_screenscraper_region eu
    [ "$(get_screenscraper_region)" = "eu" ]
    [ ! -e "$screenscraper_image" ]
    [ ! -e "$(screenscraper_matches boxart)" ]
    [ -f "$libretro_image" ]
    [ -f "$SDCARD_PATH/Artwork/.cache/screenscraper/12/lookup.json" ]

    # setting the same region again keeps everything
    mkdir -p "$(dirname "$screenscraper_image")"
    touch "$screenscraper_image"
    set_screenscraper_region eu
    [ -f "$screenscraper_image" ]

    run set_screenscraper_region mars
    [ "$status" -ne 0 ]
    [ "$(get_screenscraper_region)" = "eu" ]

    set_screenscraper_region auto
    [ -z "$(get_screenscraper_region)" ]
    [ ! -f "$USERDATA_PATH/$PAK_NAME/screenscraper-region" ]
}

@test "settings_menu sets the preferred region and mix style" {
    set_source screenscraper
    [ "$(get_mix_style)" = "mixrbv2" ]

    select_items 2 1 3 1 cancel
    run settings_menu
    [ "$status" -eq 0 ]
    [ "$(get_screenscraper_region)" = "us" ]
    [ "$(get_mix_style)" = "mixrbv1" ]
    [ "$(last_message)" = "Mix style set to mixrbv1" ]

    set_mix_style mixrbv2
    [ ! -f "$USERDATA_PATH/$PAK_NAME/screenscraper-mix" ]
    run set_mix_style poster
    [ "$status" -ne 0 ]
}

@test "action_menu offers mix images only with screenscraper" {
    select_items cancel
    run action_menu "$ROM_FOLDER"
    run grep -q "Download Mix as Artwork" /tmp/action.list
    [ "$status" -ne 0 ]

    set_source screenscraper
    select_items 3
    run action_menu "$ROM_FOLDER"
    [ "$status" -eq 0 ]
    [ "$output" = "Download Mix as Artwork" ]
}

@test "fetch_artwork asks for screenscraper developer credentials" {
    set_source screenscraper
    add_rom "Advance Wars (USA).gba"

    run fetch_artwork "$ROM_FOLDER" boxart
    [ "$status" -ne 0 ]
    [ "$(last_message)" = "Set the ScreenScraper developer id and password in Settings" ]
    [ ! -f "$FAKE_MATCHER_DIR/calls" ]
}

@test "fetch_artwork matches and downloads with screenscraper" {
    use_screenscraper
    set_screenscraper_region eu
    add_rom "Hacks/Advance Wars (USA).gba"
    add_match "Hacks/Advance Wars (USA).gba" "$SCREENSCRAPER_URL"
    make_fetchable "$SCREENSCRAPER_URL"

    run fetch_artwork "$ROM_FOLDER" boxart
    [ "$status" -eq 0 ]
    [ "$(last_message)" = "Copied 1 images for 1 roms" ]

    call="$(head -n 1 "$FAKE_MATCHER_DIR/calls")"
    [[ "$call" == "-source screenscraper -tag GBA -type boxart "* ]]
    [[ "$call" == *"-romdir $SDCARD_PATH/Roms/$ROM_FOLDER "* ]]
    [[ "$call" == *"-credentials $USERDATA_PATH/$PAK_NAME "* ]]
    [[ "$call" == *"-region eu "* ]]
    [[ "$call" == *"-cache $SDCARD_PATH/Artwork/.cache/screenscraper "* ]]
    [[ "$call" == *"-tagmap $USERDATA_PATH/$PAK_NAME/tag-map.txt" ]]
    [ -f "$(screenscraper_matches boxart)" ]
    [ ! -f "$(saved_matches boxart)" ]

    [ "$(cat "$FAKE_MATCHER_DIR/fetches")" = "$SCREENSCRAPER_URL" ]
    [[ "$(tail -n 1 "$FAKE_MATCHER_DIR/calls")" == *"-credentials $USERDATA_PATH/$PAK_NAME -softname "* ]]
    [ ! -f "$FAKE_CURL_DIR/requests" ]
    [ -f "$SDCARD_PATH/Artwork/$ROM_FOLDER/screenscraper/boxart/Hacks/Advance Wars (USA).gba.png" ]
    [ ! -d "$SDCARD_PATH/Artwork/$ROM_FOLDER/boxart" ]
    [ "$(cat "$SDCARD_PATH/Roms/$ROM_FOLDER/Hacks/.media/Advance Wars (USA).png")" = "png:$SCREENSCRAPER_URL" ]
}

@test "fetch_artwork downloads mix images as their own art type" {
    use_screenscraper
    add_rom "Advance Wars (USA).gba"
    add_match "Advance Wars (USA).gba" "$SCREENSCRAPER_URL"
    make_fetchable "$SCREENSCRAPER_URL"

    run fetch_artwork "$ROM_FOLDER" "$(get_mix_style)"
    [ "$status" -eq 0 ]
    [[ "$(head -n 1 "$FAKE_MATCHER_DIR/calls")" == *"-type mixrbv2 "* ]]
    [ -f "$(screenscraper_matches mixrbv2)" ]
    [ -f "$SDCARD_PATH/Artwork/$ROM_FOLDER/screenscraper/mixrbv2/Advance Wars (USA).gba.png" ]
}

@test "fetch_artwork reports a wrong clock for screenscraper downloads" {
    use_screenscraper
    add_rom "Advance Wars (USA).gba"
    add_match "Advance Wars (USA).gba" "$SCREENSCRAPER_URL"
    echo 60 >"$FAKE_MATCHER_DIR/fetch-exit-code"

    run fetch_artwork "$ROM_FOLDER" boxart
    [ "$status" -ne 0 ]
    [ "$(last_message)" = "Secure connection failed, check the date and time" ]
}

@test "fetch_artwork skips screenscraper after failed downloads" {
    use_screenscraper
    for rom in A B C D; do
        add_rom "$rom (USA).gba"
        add_match "$rom (USA).gba" "$SCREENSCRAPER_URL&rom=$rom"
    done

    run fetch_artwork "$ROM_FOLDER" boxart
    [ "$status" -eq 0 ]
    [ "$(wc -l <"$FAKE_MATCHER_DIR/fetches" | tr -d ' ')" -eq 3 ]
    [ "$(last_message)" = "Copied 0 images for 4 roms (4 failed)" ]
}

@test "select_images_to_delete deletes screenscraper copies" {
    add_image ".media/aw.png"
    for art_type in boxart mixrbv2; do
        mkdir -p "$SDCARD_PATH/Artwork/$ROM_FOLDER/screenscraper/$art_type"
        touch "$SDCARD_PATH/Artwork/$ROM_FOLDER/screenscraper/$art_type/aw.gba.png"
    done
    select_items 0 0

    run select_images_to_delete "$ROM_FOLDER"
    [ "$status" -eq 0 ]
    [ ! -e "$SDCARD_PATH/Artwork/$ROM_FOLDER/screenscraper/boxart/aw.gba.png" ]
    [ ! -e "$SDCARD_PATH/Artwork/$ROM_FOLDER/screenscraper/mixrbv2/aw.gba.png" ]
}

@test "delete_all_images removes screenscraper matches" {
    matches_directory="$SDCARD_PATH/Artwork/.cache/matches/screenscraper"
    mkdir -p "$matches_directory"
    touch "$matches_directory/$ROM_FOLDER.in.txt" "$(screenscraper_matches boxart)" "$matches_directory/Other (GB).boxart.out.txt"
    select_items 0

    run delete_all_images "$ROM_FOLDER"
    [ "$status" -eq 0 ]
    [ ! -e "$matches_directory/$ROM_FOLDER.in.txt" ]
    [ ! -e "$(screenscraper_matches boxart)" ]
    [ -f "$matches_directory/Other (GB).boxart.out.txt" ]
}

@test "clear_url_cache removes screenscraper lookups and matches" {
    mkdir -p "$SDCARD_PATH/Artwork/.cache/screenscraper/12" "$SDCARD_PATH/Artwork/.cache/matches/screenscraper"
    run clear_url_cache
    [ -z "$(ls "$SDCARD_PATH/Artwork/.cache")" ]
}

@test "screenscraper_softname includes the pak version" {
    PAK_DIR="$BATS_TEST_TMPDIR/pak"
    mkdir -p "$PAK_DIR"
    echo '{"version": "1.2.3"}' >"$PAK_DIR/pak.json"
    [ "$(screenscraper_softname)" = "Artwork Scraper 1.2.3" ]

    rm "$PAK_DIR/pak.json"
    [ "$(screenscraper_softname)" = "Artwork Scraper" ]
}
