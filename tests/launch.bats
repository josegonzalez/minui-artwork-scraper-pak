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
    export PATH="$BATS_TEST_DIRNAME/helpers/bin:$PATH"
    unset IS_NEXT SHARED_USERDATA_PATH FAKE_KEYBOARD_VALUE FAKE_KEYBOARD_EXIT

    mkdir -p "$SDCARD_PATH/Roms/$ROM_FOLDER" "$USERDATA_PATH" "$LOGS_PATH" "$FAKE_CURL_DIR" "$FAKE_MATCHER_DIR"
    touch "$FAKE_PRESENTER_LOG"

    ARTWORK_SCRAPER_SOURCE_ONLY=true
    # shellcheck source=../launch.sh
    . "$BATS_TEST_DIRNAME/../launch.sh"
    PAK_NAME="Artwork Scraper"
}

teardown() {
    rm -f /tmp/artwork-hosts /tmp/artwork-hosts.listing /tmp/artwork-matches /tmp/settings.list /tmp/settings-output /tmp/keyboard-output
    rm -f /tmp/action.list /tmp/action-output /tmp/cart-roms
    rm -rf /tmp/artwork-host-state
}

PICO8_FOLDER="Pico-8 (P8)"

# add_cart NAME [CONTENT] adds a cart to the PICO-8 folder
add_cart() {
    mkdir -p "$SDCARD_PATH/Roms/$PICO8_FOLDER"
    printf '%s' "${2:-cart:$1}" >"$SDCARD_PATH/Roms/$PICO8_FOLDER/$1"
}

cart_media_image() {
    echo "$SDCARD_PATH/Roms/$PICO8_FOLDER/.media/$1.png"
}

add_rom() {
    touch "$SDCARD_PATH/Roms/$ROM_FOLDER/$1"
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
    printf '1\n2\ncancel\n' >"$FAKE_LIST_SELECTIONS"
    run settings_menu
    [ "$status" -eq 0 ]
    [ -f "$USERDATA_PATH/$PAK_NAME/libretro-host-disabled" ]
    [ -f "$USERDATA_PATH/$PAK_NAME/github-host-disabled" ]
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

@test "fetch_artwork resizes images for minui" {
    export PLATFORM="tg5040"
    add_rom "Advance Wars (USA).gba"
    add_match "Advance Wars (USA).gba" "$GITHUB_URL"
    make_available "$GITHUB_URL"

    run fetch_artwork "$ROM_FOLDER" boxart
    [ "$status" -eq 0 ]
    [ -f "$SDCARD_PATH/Roms/$ROM_FOLDER/.res/Advance Wars (USA).gba.png" ]
    [ "$(last_message)" = "Copied 1 images for 1 roms" ]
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
    [ "$(wc -l </tmp/action.list | tr -d ' ')" -eq 4 ]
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
