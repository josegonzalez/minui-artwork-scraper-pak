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
    export IMAGE_MATCHER_URL="https://matcher.test"
    export FAKE_CURL_DIR="$BATS_TEST_TMPDIR/curl"
    export FAKE_PRESENTER_LOG="$BATS_TEST_TMPDIR/presenter.log"
    export FAKE_LIST_SELECTIONS="$BATS_TEST_TMPDIR/list-selections"
    export PATH="$BATS_TEST_DIRNAME/helpers/bin:$PATH"
    unset IS_NEXT SHARED_USERDATA_PATH FAKE_KEYBOARD_VALUE FAKE_KEYBOARD_EXIT

    mkdir -p "$SDCARD_PATH/Roms/$ROM_FOLDER" "$USERDATA_PATH" "$LOGS_PATH" "$FAKE_CURL_DIR"
    touch "$FAKE_PRESENTER_LOG"

    ARTWORK_SCRAPER_SOURCE_ONLY=true
    # shellcheck source=../launch.sh
    . "$BATS_TEST_DIRNAME/../launch.sh"
    PAK_NAME="Artwork Scraper"
}

teardown() {
    rm -f /tmp/artwork-hosts /tmp/settings.list /tmp/settings-output /tmp/keyboard-output
    rm -rf /tmp/artwork-host-state
}

add_rom() {
    touch "$SDCARD_PATH/Roms/$ROM_FOLDER/$1"
}

# add_match ROM_NAME URL adds a line to the fake matching server response
add_match() {
    printf '%s\t%s\n' "$1" "$2" >>"$FAKE_CURL_DIR/matcher-response"
}

make_available() {
    echo "$1" >>"$FAKE_CURL_DIR/available-urls"
}

last_message() {
    tail -n 1 "$FAKE_PRESENTER_LOG"
}

image_requests() {
    grep -v "^$IMAGE_MATCHER_URL" "$FAKE_CURL_DIR/requests" || true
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

@test "fetch_artwork reports when no hosts are enabled" {
    toggle_host libretro
    toggle_host github
    add_rom "Advance Wars (USA).gba"

    run fetch_artwork "$ROM_FOLDER" boxart
    [ "$status" -ne 0 ]
    [ "$(last_message)" = "No thumbnail hosts enabled" ]
    [ ! -f "$FAKE_CURL_DIR/requests" ]
}

@test "fetch_artwork reports an unreachable matching server" {
    add_rom "Advance Wars (USA).gba"
    touch "$FAKE_CURL_DIR/matcher-fail"

    run fetch_artwork "$ROM_FOLDER" boxart
    [ "$status" -ne 0 ]
    [ "$(last_message)" = "Unable to reach the artwork matching server" ]
    [ ! -f "$SDCARD_PATH/Artwork/.cache/matches/$ROM_FOLDER.boxart.out.txt" ]
}

@test "fetch_artwork reports empty matches and does not cache them" {
    add_rom "Advance Wars (USA).gba"
    touch "$FAKE_CURL_DIR/matcher-response"

    run fetch_artwork "$ROM_FOLDER" boxart
    [ "$status" -ne 0 ]
    [ "$(last_message)" = "No artwork matches found for $ROM_FOLDER" ]
    [ ! -f "$SDCARD_PATH/Artwork/.cache/matches/$ROM_FOLDER.boxart.out.txt" ]

    run fetch_artwork "$ROM_FOLDER" boxart
    [ "$(grep -c "^$IMAGE_MATCHER_URL" "$FAKE_CURL_DIR/requests")" -eq 2 ]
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

@test "fetch_artwork does not send hidden and non-rom files to the matching server" {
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

@test "fetch_artwork tries a server-returned custom mirror url last" {
    mirror_url="https://server-mirror.example.com/Nintendo%20-%20Game%20Boy%20Advance/Named_Boxarts/Advance%20Wars%20%28USA%29.png"
    add_rom "Advance Wars (USA).gba"
    add_match "Advance Wars (USA).gba" "$mirror_url"
    make_available "$mirror_url"

    run fetch_artwork "$ROM_FOLDER" boxart
    [ "$status" -eq 0 ]
    [ "$(image_requests)" = "$(printf '%s\n%s\n%s' "$LIBRETRO_URL" "$GITHUB_URL" "$mirror_url")" ]
    [ "$(last_message)" = "Copied 1 images for 1 roms" ]
}

@test "fetch_artwork does not use a disabled host returned by the server" {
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
    [ "$(grep -c "^$IMAGE_MATCHER_URL" "$FAKE_CURL_DIR/requests")" -eq 2 ]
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
    [ "$(grep -c "^$IMAGE_MATCHER_URL" "$FAKE_CURL_DIR/requests")" -eq 4 ]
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
