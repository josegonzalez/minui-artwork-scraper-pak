#!/bin/sh
PAK_DIR="$(dirname "$0")"
PAK_NAME="$(basename "$PAK_DIR")"
PAK_NAME="${PAK_NAME%.*}"

architecture=arm
if uname -m | grep -q '64'; then
    architecture=arm64
fi

# MinUI does not scale artwork, so images are resized to one of these widths
DEFAULT_MINUI_IMAGE_WIDTH=300
MINUI_IMAGE_WIDTHS="200 250 300 350 400 450 500 560 640"

# the certificates https connections are checked against
CA_BUNDLE="$PAK_DIR/certs/cacert.pem"

# thumbnail hosts, tried in order: custom host, libretro, github
LIBRETRO_HOST="https://thumbnails.libretro.com"
GITHUB_HOST="https://raw.githubusercontent.com/libretro-thumbnails"
# HEAD is each repository's default branch, as some use master and others main
GITHUB_BRANCH="HEAD"

# the regions ScreenScraper images can be preferred from, and the mix images it
# offers, matching artwork-matcher
SCREENSCRAPER_REGIONS="us eu jp wor fr de sp it uk br kr au asi cn tw"
SCREENSCRAPER_MIX_STYLES="mixrbv2 mixrbv1"
DEFAULT_SCREENSCRAPER_MIX_STYLE="mixrbv2"

# a host that fails this many downloads in a row without ever succeeding is
# skipped for the rest of the run
HOST_FAILURE_THRESHOLD=3

# the exit code of curl when a certificate check fails
CURL_CERTIFICATE_ERROR=60

# the exit code of artwork-matcher when some matches may be missing
MATCHER_INCOMPLETE=3

# the exit code of minui-presenter when the cancel button is pressed
PRESENTER_CANCELLED=2

# created when B is pressed during a scrape, which then stops
SCRAPE_CANCEL_FILE="/tmp/artwork-scrape-cancelled"
# the pid of the command a scrape is waiting on, killed when B is pressed
SCRAPE_PID_FILE="/tmp/artwork-scrape-pid"

setup_environment() {
    set -x
    rm -f "$LOGS_PATH/$PAK_NAME.txt"
    exec >>"$LOGS_PATH/$PAK_NAME.txt"
    exec 2>&1

    echo "$0" "$@"
    cd "$PAK_DIR" || exit 1
    mkdir -p "$USERDATA_PATH/$PAK_NAME"

    export PATH="$PAK_DIR/bin/$architecture:$PAK_DIR/bin/$PLATFORM:$PAK_DIR/bin:$PATH"
    export LD_LIBRARY_PATH="$PAK_DIR/lib/$architecture:$PAK_DIR/lib/$PLATFORM:$PAK_DIR/lib:$LD_LIBRARY_PATH"

    if [ "$DEVICE" = "rgsp" ]; then
        export RGXX_MODEL="RG34xx"
    fi
}

folder_has_roms() {
    folder="$1"

    for entry in "$folder"/*; do
        if [ ! -e "$entry" ]; then
            continue
        fi

        case "$entry" in
        *.txt) continue ;;
        esac

        return 0
    done

    return 1
}

populate_emus_list() {
    ls -A "$SDCARD_PATH/Roms" | sort >/tmp/emus

    touch /tmp/emus.list
    while read -r folder; do
        if folder_has_roms "$SDCARD_PATH/Roms/$folder"; then
            basename "$folder" >>/tmp/emus.list
        fi
    done </tmp/emus
    sed -i '/^[.]/d; /^APPS/d; /^PORTS/d' /tmp/emus.list

    # Add Settings and Cache Management options at the top
    echo "Settings" >/tmp/emus.list.tmp
    echo "Cache Management" >>/tmp/emus.list.tmp
    cat /tmp/emus.list >>/tmp/emus.list.tmp
    mv /tmp/emus.list.tmp /tmp/emus.list
}

main_screen() {
    minui_list_file="/tmp/minui-list"
    rm -f "$minui_list_file" "/tmp/minui-output"
    touch "$minui_list_file"

    if [ ! -f "/tmp/emus.list" ]; then
        show_message "Populating emus list" forever
        populate_emus_list
    fi

    killall minui-presenter >/dev/null 2>&1 || true
    minui-list --disable-auto-sleep --item-key "folders" --file "/tmp/emus.list" --format text --cancel-text "EXIT" --title "Artwork Scraper" --write-location /tmp/minui-output --write-value state
}

action_menu() {
    ROM_FOLDER="$1"

    rm -f /tmp/action.list /tmp/action-output
    if is_pico8_folder "$ROM_FOLDER"; then
        echo "Copy Cart Images" >>/tmp/action.list
    else
        echo "Download Boxart as Artwork" >>/tmp/action.list
        echo "Download Title as Artwork" >>/tmp/action.list
        echo "Download Screenshot as Artwork" >>/tmp/action.list
        if is_screenscraper_source; then
            echo "Download Mix as Artwork" >>/tmp/action.list
        fi
        system_tag="$(resolve_tag "$ROM_FOLDER")" || system_tag="none"
        echo "System: $system_tag" >>/tmp/action.list
    fi
    echo "Delete Artwork" >>/tmp/action.list

    killall minui-presenter >/dev/null 2>&1 || true
    minui-list --disable-auto-sleep --item-key "actions" --file "/tmp/action.list" --format text --cancel-text "BACK" --title "$ROM_FOLDER" --write-location /tmp/action-output --write-value state 1>&2

    if [ $? -ne 0 ]; then
        return 1
    fi

    output="$(cat /tmp/action-output)"
    selected_index="$(echo "$output" | jq -r '.selected')"
    selection="$(echo "$output" | jq -r ".actions[$selected_index].name")"

    echo "$selection"
    return 0
}

delete_menu() {
    ROM_FOLDER="$1"

    rm -f /tmp/delete.list /tmp/delete-output
    echo "Delete All Images" >/tmp/delete.list
    echo "Delete Individual Images" >>/tmp/delete.list

    killall minui-presenter >/dev/null 2>&1 || true
    minui-list --disable-auto-sleep --item-key "options" --file "/tmp/delete.list" --format text --cancel-text "BACK" --title "Delete $ROM_FOLDER Artwork" --write-location /tmp/delete-output --write-value state 1>&2

    if [ $? -ne 0 ]; then
        return 1
    fi

    output="$(cat /tmp/delete-output)"
    selected_index="$(echo "$output" | jq -r '.selected')"
    selection="$(echo "$output" | jq -r ".options[$selected_index].name")"

    echo "$selection"
    return 0
}

settings_dir() {
    echo "$USERDATA_PATH/$PAK_NAME"
}

get_custom_host() {
    custom_host_file="$(settings_dir)/custom-host"
    if [ -f "$custom_host_file" ]; then
        head -n 1 "$custom_host_file"
    fi
}

# forget_matches makes every emulator match again on its next scrape
forget_matches() {
    rm -f "$SDCARD_PATH/Artwork/.cache/matches/"*.out.txt
}

# set_custom_host saves a custom thumbnail host, or clears it when empty
set_custom_host() {
    value="$(printf '%s' "$1" | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//; s#/+$##')"
    custom_host_file="$(settings_dir)/custom-host"

    case "$value" in
    *[[:space:]]*) return 1 ;;
    "" | http://?* | https://?*) ;;
    *) return 1 ;;
    esac

    if [ "$value" = "$(get_custom_host)" ]; then
        return 0
    fi

    forget_matches
    if [ -z "$value" ]; then
        rm -f "$custom_host_file"
        return 0
    fi

    mkdir -p "$(settings_dir)"
    printf '%s\n' "$value" >"$custom_host_file"
}

# is_minui_image_width succeeds when a width is one of the MinUI image widths
is_minui_image_width() {
    for allowed_width in $MINUI_IMAGE_WIDTHS; do
        if [ "$1" = "$allowed_width" ]; then
            return 0
        fi
    done
    return 1
}

# get_minui_image_width prints the width MinUI images are resized to
get_minui_image_width() {
    width_file="$(settings_dir)/minui-image-width"
    width=""
    if [ -f "$width_file" ]; then
        width="$(head -n 1 "$width_file" | tr -d '[:space:]')"
    fi

    if is_minui_image_width "$width"; then
        echo "$width"
    else
        echo "$DEFAULT_MINUI_IMAGE_WIDTH"
    fi
}

# set_minui_image_width saves the width MinUI images are resized to
set_minui_image_width() {
    width_file="$(settings_dir)/minui-image-width"
    if ! is_minui_image_width "$1"; then
        return 1
    fi

    if [ "$1" = "$DEFAULT_MINUI_IMAGE_WIDTH" ]; then
        rm -f "$width_file"
        return 0
    fi

    mkdir -p "$(settings_dir)"
    echo "$1" >"$width_file"
}

# get_source prints where artwork comes from: libretro (the thumbnail hosts) or
# screenscraper
get_source() {
    if [ "$(head -n 1 "$(settings_dir)/source" 2>/dev/null | tr -d '[:space:]')" = "screenscraper" ]; then
        echo "screenscraper"
    else
        echo "libretro"
    fi
}

# set_source saves where artwork comes from. each source keeps its own matches, so
# switching back and forth matches nothing again.
set_source() {
    case "$1" in
    libretro)
        rm -f "$(settings_dir)/source"
        ;;
    screenscraper)
        mkdir -p "$(settings_dir)"
        echo "screenscraper" >"$(settings_dir)/source"
        ;;
    *) return 1 ;;
    esac
}

is_screenscraper_source() {
    [ "$(get_source)" = "screenscraper" ]
}

# source_name prints the name of the source shown in Settings
source_name() {
    if is_screenscraper_source; then
        echo "ScreenScraper"
    else
        echo "Libretro"
    fi
}

toggle_source() {
    if is_screenscraper_source; then
        set_source libretro
    else
        set_source screenscraper
    fi
}

# screenscraper_matches_directory prints where ScreenScraper matches are kept, apart
# from the libretro matches that change with the hosts
screenscraper_matches_directory() {
    echo "$SDCARD_PATH/Artwork/.cache/matches/screenscraper"
}

# forget_screenscraper_matches makes every emulator match again on its next
# ScreenScraper scrape. lookups stay cached, so matching again needs no requests.
forget_screenscraper_matches() {
    rm -f "$(screenscraper_matches_directory)/"*.out.txt
}

# screenscraper_softname prints the name ScreenScraper knows this pak by
screenscraper_softname() {
    version="$(jq -r '.version // empty' "$PAK_DIR/pak.json" 2>/dev/null)"
    echo "Artwork Scraper${version:+ $version}"
}

# has_screenscraper_dev_credentials succeeds when the developer id and password are
# saved. the credentials are only checked for, never read into a variable.
has_screenscraper_dev_credentials() {
    [ -s "$(settings_dir)/screenscraper-dev-id" ] && [ -s "$(settings_dir)/screenscraper-dev-password" ]
}

# get_screenscraper_region prints the ScreenScraper region to prefer, or nothing
get_screenscraper_region() {
    region="$(head -n 1 "$(settings_dir)/screenscraper-region" 2>/dev/null | tr -d '[:space:]')"
    for allowed_region in $SCREENSCRAPER_REGIONS; do
        if [ "$region" = "$allowed_region" ]; then
            echo "$region"
            return 0
        fi
    done
}

# set_screenscraper_region saves the region to prefer, or clears it for auto. images
# of the previous region are removed so they are not copied again.
set_screenscraper_region() {
    region="$1"
    if [ "$region" = "auto" ]; then
        region=""
    fi
    if [ -n "$region" ] && ! echo " $SCREENSCRAPER_REGIONS " | grep -q " $region "; then
        return 1
    fi
    if [ "$region" = "$(get_screenscraper_region)" ]; then
        return 0
    fi

    forget_screenscraper_matches
    for cached_images in "$SDCARD_PATH/Artwork/"*/screenscraper; do
        if [ -d "$cached_images" ]; then
            rm -rf "$cached_images"
        fi
    done

    if [ -z "$region" ]; then
        rm -f "$(settings_dir)/screenscraper-region"
        return 0
    fi
    mkdir -p "$(settings_dir)"
    echo "$region" >"$(settings_dir)/screenscraper-region"
}

# get_mix_style prints the ScreenScraper mix image downloaded as artwork
get_mix_style() {
    style="$(head -n 1 "$(settings_dir)/screenscraper-mix" 2>/dev/null | tr -d '[:space:]')"
    for allowed_style in $SCREENSCRAPER_MIX_STYLES; do
        if [ "$style" = "$allowed_style" ]; then
            echo "$style"
            return 0
        fi
    done
    echo "$DEFAULT_SCREENSCRAPER_MIX_STYLE"
}

# set_mix_style saves the mix image to download. each style is its own art type, so
# their matches and images are already kept apart.
set_mix_style() {
    if ! echo " $SCREENSCRAPER_MIX_STYLES " | grep -q " $1 "; then
        return 1
    fi
    if [ "$1" = "$DEFAULT_SCREENSCRAPER_MIX_STYLE" ]; then
        rm -f "$(settings_dir)/screenscraper-mix"
        return 0
    fi
    mkdir -p "$(settings_dir)"
    echo "$1" >"$(settings_dir)/screenscraper-mix"
}

is_host_enabled() {
    host_name="$1"
    [ ! -f "$(settings_dir)/$host_name-host-disabled" ]
}

toggle_host() {
    host_name="$1"
    marker="$(settings_dir)/$host_name-host-disabled"

    forget_matches
    mkdir -p "$(settings_dir)"
    if is_host_enabled "$host_name"; then
        touch "$marker"
    else
        rm -f "$marker"
    fi
}

# enabled_hosts prints the thumbnail hosts to try, one per line, in order
enabled_hosts() {
    custom_host="$(get_custom_host)"
    if [ -n "$custom_host" ]; then
        echo "$custom_host"
    fi

    if is_host_enabled libretro && [ "$custom_host" != "$LIBRETRO_HOST" ]; then
        echo "$LIBRETRO_HOST"
    fi

    if is_host_enabled github; then
        echo "$GITHUB_HOST"
    fi
}

# listing_hosts prints the thumbnail hosts to list artwork from, one per line, in
# order. github is listed before libretro, unlike when downloading images.
listing_hosts() {
    custom_host="$(get_custom_host)"
    if [ -n "$custom_host" ]; then
        echo "$custom_host"
    fi

    if is_host_enabled github; then
        echo "$GITHUB_HOST"
    fi

    if is_host_enabled libretro && [ "$custom_host" != "$LIBRETRO_HOST" ]; then
        echo "$LIBRETRO_HOST"
    fi
}

# artwork_relative_path converts an artwork url from any thumbnail host into a
# `<System Name>/<Named_Folder>/<file>` path, with the system name url-encoded
artwork_relative_path() {
    artwork_url="$1"

    case "$artwork_url" in
    "$GITHUB_HOST"/*)
        relative_path="$(printf '%s\n' "${artwork_url#"$GITHUB_HOST"/}" | sed -nE 's#^([^/]+)/[^/]+/(Named_(Boxarts|Snaps|Titles)/[^/]+)$#\1/\2#p')"
        system="${relative_path%%/*}"
        if [ -z "$relative_path" ] || [ -z "$system" ]; then
            return 1
        fi
        printf '%s/%s\n' "$(printf '%s' "$system" | sed 's/_/%20/g')" "${relative_path#*/}"
        ;;
    *)
        relative_path="$(printf '%s\n' "$artwork_url" | sed -nE 's#^[a-z]+://.*/([^/]+)/(Named_(Boxarts|Snaps|Titles)/[^/]+)$#\1/\2#p')"
        if [ -z "$relative_path" ]; then
            return 1
        fi
        printf '%s\n' "$relative_path" | sed 's/ /%20/g'
        ;;
    esac
}

# host_url builds the artwork url for a relative path on a thumbnail host
host_url() {
    host="$1"
    relative_path="$2"

    if [ "$host" = "$GITHUB_HOST" ]; then
        repo="$(printf '%s' "${relative_path%%/*}" | sed 's/%20/_/g; s/ /_/g')"
        printf '%s/%s/%s/%s\n' "$GITHUB_HOST" "$repo" "$GITHUB_BRANCH" "${relative_path#*/}"
    else
        printf '%s/%s\n' "$host" "$relative_path"
    fi
}

is_builtin_host_url() {
    case "$1" in
    "$LIBRETRO_HOST"/* | "$GITHUB_HOST"/*) return 0 ;;
    esac
    return 1
}

download_url() {
    url="$1"
    destination="$2"

    run_cancellable curl -fsSL --cacert "$CA_BUNDLE" --connect-timeout 10 --max-time 60 -o "$destination.tmp" "$url"
    exit_code=$?
    if [ "$exit_code" -eq 0 ]; then
        mv -f "$destination.tmp" "$destination"
        return 0
    fi

    rm -f "$destination.tmp"
    return "$exit_code"
}

# download_artwork tries each enabled host in order, tracking per-run host
# health in the state directory so hosts that are down are skipped
download_artwork() {
    destination="$1"
    artwork_url="$2"
    hosts_file="$3"
    state_dir="$4"

    relative_path="$(artwork_relative_path "$artwork_url")"
    if [ -n "$relative_path" ]; then
        index=0
        while IFS= read -r host; do
            index=$((index + 1))
            if [ -z "$host" ] || [ -f "$state_dir/$index.down" ]; then
                continue
            fi

            url="$(host_url "$host" "$relative_path")"
            download_url "$url" "$destination"
            exit_code=$?
            if [ "$exit_code" -eq 0 ]; then
                touch "$state_dir/$index.ok"
                return 0
            fi

            # a download stopped with B is not a failure of the host
            if scrape_cancelled; then
                return 1
            fi

            # the built-in hosts have valid certificates, so a failed check
            # usually means the device clock is wrong
            if [ "$exit_code" -eq "$CURL_CERTIFICATE_ERROR" ] && is_builtin_host_url "$url"; then
                touch "$state_dir/certificate-error"
            fi

            if [ ! -f "$state_dir/$index.ok" ]; then
                failures="$(cat "$state_dir/$index.failures" 2>/dev/null || echo 0)"
                failures=$((failures + 1))
                echo "$failures" >"$state_dir/$index.failures"
                if [ "$failures" -ge "$HOST_FAILURE_THRESHOLD" ]; then
                    echo "Skipping $host for the rest of this run after $failures failed downloads" 1>&2
                    touch "$state_dir/$index.down"
                fi
            fi
        done <"$hosts_file"
    fi

    return 1
}

# download_screenscraper_artwork downloads an image found on ScreenScraper through
# artwork-matcher, which adds the credentials, so that they are never logged. it is
# tracked as a single host, skipped for the rest of the run like the others.
download_screenscraper_artwork() {
    destination="$1"
    artwork_url="$2"
    state_dir="$3"

    if [ -f "$state_dir/screenscraper.down" ]; then
        return 1
    fi

    run_cancellable artwork-matcher -fetch "$artwork_url" -output "$destination" \
        -credentials "$(settings_dir)" -softname "$(screenscraper_softname)" -cacert "$CA_BUNDLE"
    exit_code=$?
    if [ "$exit_code" -eq 0 ]; then
        touch "$state_dir/screenscraper.ok"
        return 0
    fi

    # a download stopped with B is not a failure of the host
    if scrape_cancelled; then
        return 1
    fi

    if [ "$exit_code" -eq "$CURL_CERTIFICATE_ERROR" ]; then
        touch "$state_dir/certificate-error"
    fi

    if [ ! -f "$state_dir/screenscraper.ok" ]; then
        failures="$(cat "$state_dir/screenscraper.failures" 2>/dev/null || echo 0)"
        failures=$((failures + 1))
        echo "$failures" >"$state_dir/screenscraper.failures"
        if [ "$failures" -ge "$HOST_FAILURE_THRESHOLD" ]; then
            echo "Skipping ScreenScraper for the rest of this run after $failures failed downloads" 1>&2
            touch "$state_dir/screenscraper.down"
        fi
    fi
    return 1
}

has_matches() {
    [ -f "$1" ] && grep -q '[^[:space:]]' "$1"
}

# list_named_roms prints the roms in a rom folder and its subfolders, one per line,
# as paths relative to the rom folder. each is followed by a tab and its display
# name when the map.txt beside it gives it one.
list_named_roms() {
    list_named_roms_in "$SDCARD_PATH/Roms/$1" ""
}

# is_game_folder succeeds when a folder holds a cue or m3u named after it, which
# MinUI and NextUI show as a single game
is_game_folder() {
    folder_name="$(basename "$1")"
    [ -f "$1/$folder_name.cue" ] || [ -f "$1/$folder_name.m3u" ]
}

# list_named_roms_in prints the roms in a directory with the given prefix,
# descending into subfolders that are not games. it runs in a subshell so that its
# variables are kept apart from the directories it descends into.
list_named_roms_in() (
    directory="$1"
    prefix="$2"

    list_directory_entries "$directory" | while IFS= read -r line; do
        name="$(printf '%s\n' "$line" | cut -f1)"
        if [ -d "$directory/$name" ] && ! is_game_folder "$directory/$name"; then
            list_named_roms_in "$directory/$name" "$prefix$name/"
        else
            printf '%s%s\n' "$prefix" "$line"
        fi
    done
)

# list_directory_entries prints the entries of a directory, one per line, each
# followed by a tab and its display name when map.txt gives it one. files NextUI
# hides from the rom list are left out, along with the entries map.txt hides with
# a display name starting with a period.
list_directory_entries() {
    ls -A "$1" | sed -e '/^\./d' -e '/^map\.txt$/d' -e '/\.disabled$/d' |
        awk -v map_file="$1/map.txt" '
            BEGIN {
                while ((getline line <map_file) > 0) {
                    sub(/\r$/, "", line)
                    split_at = index(line, "\t")
                    if (split_at == 0) {
                        continue
                    }
                    name = substr(line, split_at + 1)
                    sub(/^[ \t]+/, "", name)
                    sub(/[ \t]+$/, "", name)
                    names[substr(line, 1, split_at - 1)] = name
                }
            }
            names[$0] ~ /^\./ { next }
            names[$0] != "" { print $0 "\t" names[$0]; next }
            { print }
        '
}

# list_roms prints the roms in a rom folder, one per line
list_roms() {
    list_named_roms "$1" | cut -f1
}

# detect_image_folder sets is_nextui, and image_folder to the folder name
# artwork is copied to: media for NextUI, res for MinUI
detect_image_folder() {
    is_nextui=false
    image_folder="res"
    if [ "$PLATFORM" = "h700" ]; then
        is_nextui=true
        image_folder="media"
    elif [ "$IS_NEXT" = "true" ] || [ "$IS_NEXT" = "yes" ]; then
        is_nextui=true
        image_folder="media"
    elif [ -f "$SHARED_USERDATA_PATH/minuisettings.txt" ]; then
        is_nextui=true
        image_folder="media"
    fi
}

# artwork_destination prints where the artwork of a rom, given as a path relative
# to the rom folder, is copied to: the image folder beside the rom, named after the
# full filename for MinUI, or the filename without its extension for NextUI.
# detect_image_folder must be called first.
artwork_destination() {
    rom_path="$2"
    rom_directory="$SDCARD_PATH/Roms/$1"
    case "$rom_path" in
    */*) rom_directory="$rom_directory/${rom_path%/*}" ;;
    esac
    rom_file="${rom_path##*/}"

    if [ "$is_nextui" = "true" ]; then
        rom_file="${rom_file%.*}"
    fi
    printf '%s/.%s/%s.png\n' "$rom_directory" "$image_folder" "$rom_file"
}

# is_pico8_folder succeeds when the rom folder is tagged as PICO-8
is_pico8_folder() {
    case "$1" in
    *"("*")"*) ;;
    *) return 1 ;;
    esac

    case "$(get_emu_name "$1" | tr '[:lower:]' '[:upper:]')" in
    P8 | PICO | PICO8) return 0 ;;
    esac
    return 1
}

# cart_image prints the image of a PICO-8 cart: the rom itself for a png cart,
# or the png cart beside a text cart
cart_image() {
    rom_path="$SDCARD_PATH/Roms/$1/$2"

    case "$2" in
    *.[pP][nN][gG])
        image="$rom_path"
        ;;
    *.[pP]8)
        image="$rom_path.png"
        ;;
    *)
        return 1
        ;;
    esac

    if [ ! -f "$image" ]; then
        return 1
    fi
    printf '%s\n' "$image"
}

# copy_cart_images copies PICO-8 carts, which are png images, over as their
# own artwork without resizing them
copy_cart_images() {
    ROM_FOLDER="$1"
    rom_list="/tmp/cart-roms"

    detect_image_folder
    list_roms "$ROM_FOLDER" >"$rom_list"

    copied_count=0
    rom_count="$(wc -l <"$rom_list" | tr -d ' ')"
    while IFS= read -r rom_name || [ -n "$rom_name" ]; do
        if scrape_cancelled; then
            rm -f "$rom_list"
            sync
            show_message "Stopped after copying $copied_count images" 4
            return 1
        fi

        source="$(cart_image "$ROM_FOLDER" "$rom_name")" || continue

        destination="$(artwork_destination "$ROM_FOLDER" "$rom_name")"
        mkdir -p "$(dirname "$destination")"
        if cp -f "$source" "$destination"; then
            copied_count=$((copied_count + 1))
        fi
    done <"$rom_list"

    rm -f "$rom_list"
    sync

    if [ "$copied_count" -eq 0 ]; then
        show_message "No cart images found in $ROM_FOLDER" 4
        return 1
    fi

    show_message "Copied $copied_count images for $rom_count roms" 4
}

# stop_downloading ends a fetch stopped with B while downloading images, which
# stay cached for the next run without being copied
stop_downloading() {
    rm -rf "$state_dir"
    sync
    show_message "Stopped after downloading $1/$2" 4
}

fetch_artwork() {
    ROM_FOLDER="$1" ART_TYPE="${2:-snap}" REFRESH_CACHE="${3:-false}"
    artwork_source="$(get_source)"
    cache_directory="$SDCARD_PATH/Artwork/.cache/matches"
    artwork_directory="$SDCARD_PATH/Artwork/$ROM_FOLDER/$ART_TYPE"
    # ScreenScraper matches and images are kept apart, so that switching sources
    # never reuses the images of the other one
    if [ "$artwork_source" = "screenscraper" ]; then
        cache_directory="$(screenscraper_matches_directory)"
        artwork_directory="$SDCARD_PATH/Artwork/$ROM_FOLDER/screenscraper/$ART_TYPE"
    fi
    rom_file="$cache_directory/$ROM_FOLDER.in.txt"
    artwork_file="$cache_directory/$ROM_FOLDER.$ART_TYPE.out.txt"
    hosts_file="/tmp/artwork-hosts"
    state_dir="/tmp/artwork-host-state"
    emu_name="$(get_emu_name "$ROM_FOLDER")"

    if [ "$artwork_source" = "screenscraper" ]; then
        if ! has_screenscraper_dev_credentials; then
            show_message "Set the ScreenScraper developer id and password in Settings" 4
            return 1
        fi
    else
        enabled_hosts >"$hosts_file"
        if [ ! -s "$hosts_file" ]; then
            show_message "No thumbnail hosts enabled" 4
            return 1
        fi
    fi

    mkdir -p "$cache_directory"
    mkdir -p "$artwork_directory"

    # drop the matches of every art type when the rom list or its display names
    # changed since the last fetch, as they share the rom list
    list_named_roms "$ROM_FOLDER" >"$rom_file.new"
    if [ -f "$rom_file" ] && cmp -s "$rom_file" "$rom_file.new"; then
        rm -f "$rom_file.new"
    else
        mv -f "$rom_file.new" "$rom_file"
        rm -f "$cache_directory/$ROM_FOLDER."*.out.txt
    fi

    # drop them too when the folder's tag is matched with another known tag, after
    # its mapping changed
    tag_file="$cache_directory/$ROM_FOLDER.tag"
    resolve_tag "$ROM_FOLDER" >"$tag_file.new"
    if [ -f "$tag_file" ] && cmp -s "$tag_file" "$tag_file.new"; then
        rm -f "$tag_file.new"
    else
        mv -f "$tag_file.new" "$tag_file"
        rm -f "$cache_directory/$ROM_FOLDER."*.out.txt
    fi

    if [ "$REFRESH_CACHE" = "true" ] || ! has_matches "$artwork_file"; then
        # new matches are only saved when complete, so that the next run tries again
        rm -f "$artwork_file"
        new_matches="/tmp/artwork-matches"
        rm -f "$new_matches"
        if [ "$artwork_source" = "screenscraper" ]; then
            matcher_message="$(run_cancellable artwork-matcher -source screenscraper -tag "$emu_name" \
                -type "$ART_TYPE" -roms "$rom_file" -romdir "$SDCARD_PATH/Roms/$ROM_FOLDER" \
                -output "$new_matches" -credentials "$(settings_dir)" \
                -region "$(get_screenscraper_region)" -softname "$(screenscraper_softname)" \
                -cache "$SDCARD_PATH/Artwork/.cache/screenscraper" -cacert "$CA_BUNDLE" \
                -tagmap "$(tag_map_file)")"
        else
            listing_hosts >"$hosts_file.listing"
            matcher_message="$(run_cancellable artwork-matcher -tag "$emu_name" -type "$ART_TYPE" \
                -roms "$rom_file" -hosts "$hosts_file.listing" -output "$new_matches" \
                -cache "$SDCARD_PATH/Artwork/.cache/listings" -cacert "$CA_BUNDLE" \
                -token "$(settings_dir)/github-token" -tagmap "$(tag_map_file)")"
        fi
        exit_code=$?
        if scrape_cancelled; then
            rm -f "$new_matches"
            show_message "Stopped while matching artwork" 4
            return 1
        fi

        if [ "$exit_code" -eq 0 ]; then
            mv -f "$new_matches" "$artwork_file"
        elif [ "$exit_code" -eq "$MATCHER_INCOMPLETE" ]; then
            artwork_file="$new_matches"
        else
            show_message "${matcher_message:-Unable to match artwork}" 4
            return 1
        fi

        if [ -n "$matcher_message" ]; then
            show_message "$matcher_message" 4
        fi

        sync
    fi

    if ! has_matches "$artwork_file"; then
        rm -f "$artwork_file"
        show_message "No artwork matches found for $ROM_FOLDER" 4
        return 1
    fi

    rm -rf "$state_dir"
    mkdir -p "$state_dir"

    processed_count=0
    failed_count=0
    match_count="$(grep -c '[^[:space:]]' "$artwork_file")"
    rom_count="$(wc -l <"$rom_file" | tr -d ' ')"
    show_progress "Ensuring artwork is cached"
    while IFS= read -r line || [ -n "$line" ]; do
        if scrape_cancelled; then
            stop_downloading "$processed_count" "$match_count"
            return 1
        fi

        rom_name="$(printf '%s\n' "$line" | cut -f1)"
        artwork_url="$(printf '%s\n' "$line" | cut -f2)"
        if [ -z "$line" ] || [ -z "$rom_name" ] || [ -z "$artwork_url" ]; then
            continue
        fi

        processed_count=$((processed_count + 1))
        destination="$artwork_directory/$rom_name.png"
        if [ -f "$destination" ] && [ "$REFRESH_CACHE" = "false" ]; then
            continue
        fi

        mkdir -p "$(dirname "$destination")"
        if [ "$artwork_source" = "screenscraper" ]; then
            download_screenscraper_artwork "$destination" "$artwork_url" "$state_dir"
        else
            download_artwork "$destination" "$artwork_url" "$hosts_file" "$state_dir"
        fi
        downloaded=$?
        if [ "$downloaded" -ne 0 ]; then
            # the image being downloaded when B was pressed was not downloaded
            if scrape_cancelled; then
                stop_downloading "$((processed_count - 1))" "$match_count"
                return 1
            fi

            echo "Failed to download $rom_name image" 1>&2
            failed_count=$((failed_count + 1))
        fi

        if [ $((processed_count % 10)) -eq 0 ]; then
            show_progress "Downloaded $processed_count/$match_count"
        fi
    done <"$artwork_file"

    clock_error=false
    if [ -f "$state_dir/certificate-error" ] && ! ls "$state_dir"/*.ok >/dev/null 2>&1; then
        clock_error=true
    fi

    rm -rf "$state_dir"
    sync

    detect_image_folder
    image_width="$(get_minui_image_width)"

    show_progress "Copying images to '$ROM_FOLDER' .$image_folder folder"
    copied_count=0
    while IFS= read -r line || [ -n "$line" ]; do
        # images are copied whole, so that no half-written image is left behind
        if scrape_cancelled; then
            sync
            show_message "Stopped after copying $copied_count images" 4
            return 1
        fi

        rom_name="$(printf '%s\n' "$line" | cut -f1)"
        filename="${rom_name##*/}"
        if [ -z "$rom_name" ] || [ -z "${filename%.*}" ]; then
            continue
        fi

        source="$artwork_directory/$rom_name.png"
        if [ ! -f "$source" ]; then
            continue
        fi

        destination="$(artwork_destination "$ROM_FOLDER" "$rom_name")"
        mkdir -p "$(dirname "$destination")"
        if [ "$is_nextui" = "true" ]; then
            if cp -f "$source" "$destination"; then
                copied_count=$((copied_count + 1))
            fi
        else
            if gm convert "$source" -resize "$image_width" "$destination"; then
                copied_count=$((copied_count + 1))
            fi
        fi
    done <"$artwork_file"

    sync

    if [ "$clock_error" = "true" ]; then
        show_message "Secure connection failed, check the date and time" 4
        return 1
    fi

    message="Copied $copied_count images for $rom_count roms"
    if [ "$failed_count" -gt 0 ]; then
        message="$message ($failed_count failed)"
    fi
    show_message "$message" 4
}

get_emu_name() {
    EMU_FOLDER="$1"

    echo "$EMU_FOLDER" | sed 's/.*(\([^)]*\)).*/\1/'
}

show_message() {
    message="$1"
    seconds="$2"

    if [ -z "$seconds" ]; then
        seconds="forever"
    fi

    killall minui-presenter >/dev/null 2>&1 || true
    echo "$message" 1>&2
    if [ "$seconds" = "forever" ]; then
        minui-presenter --message "$message" --timeout -1 &
    else
        minui-presenter --message "$message" --timeout "$seconds"
    fi
}

# show_progress shows a message in the background until the next one, with a
# STOP button that stops the scrape in progress
show_progress() {
    message="$1"

    killall minui-presenter >/dev/null 2>&1 || true
    echo "$message" 1>&2
    (
        presenter_exit=0
        minui-presenter --message "$message" --timeout 0 --cancel-show --cancel-text "STOP" || presenter_exit=$?
        # a presenter replaced by the next message is killed rather than cancelled
        if [ "$presenter_exit" -eq "$PRESENTER_CANCELLED" ]; then
            cancel_scrape
        fi
    ) &
}

# cancel_scrape stops the scrape in progress, killing the command it waits on
cancel_scrape() {
    touch "$SCRAPE_CANCEL_FILE"
    if [ -f "$SCRAPE_PID_FILE" ]; then
        kill "$(cat "$SCRAPE_PID_FILE")" >/dev/null 2>&1 || true
    fi
}

scrape_cancelled() {
    [ -f "$SCRAPE_CANCEL_FILE" ]
}

# run_cancellable runs a command that cancel_scrape can kill, returning its exit
# code, or 143 without running it when the scrape is already stopped
run_cancellable() {
    if scrape_cancelled; then
        return 143
    fi

    "$@" &
    pid=$!
    echo "$pid" >"$SCRAPE_PID_FILE"
    # B may have been pressed before the pid was written
    if scrape_cancelled; then
        kill "$pid" >/dev/null 2>&1 || true
    fi

    wait "$pid"
    exit_code=$?
    rm -f "$SCRAPE_PID_FILE"
    return "$exit_code"
}

confirm_action() {
    message="$1"

    rm -f /tmp/confirm.list /tmp/confirm-output
    echo "Yes" >/tmp/confirm.list
    echo "No" >>/tmp/confirm.list

    killall minui-presenter >/dev/null 2>&1 || true
    minui-list --disable-auto-sleep --item-key "choices" --file "/tmp/confirm.list" --format text --cancel-text "CANCEL" --title "$message" --write-location /tmp/confirm-output --write-value state

    if [ $? -ne 0 ]; then
        return 1
    fi

    output="$(cat /tmp/confirm-output)"
    selected_index="$(echo "$output" | jq -r '.selected')"
    selection="$(echo "$output" | jq -r ".choices[$selected_index].name")"

    if [ "$selection" = "Yes" ]; then
        return 0
    else
        return 1
    fi
}

# image_folders prints the .res and .media folders in a rom folder and its
# subfolders, leaving out those inside hidden folders
image_folders() {
    find "$1" -type d -name '.*' -prune | while IFS= read -r folder; do
        case "${folder##*/}" in
        .res | .media) printf '%s\n' "$folder" ;;
        esac
    done | sort
}

# artwork_image_names prints the names of the artwork images in an image folder.
# the folder backgrounds NextUI keeps beside them are not artwork.
artwork_image_names() {
    for image in "$1"/*.png; do
        if [ ! -f "$image" ]; then
            continue
        fi

        image_name="${image##*/}"
        case "$image_name" in
        bg.png | bglist.png) continue ;;
        esac
        printf '%s\n' "$image_name"
    done
}

delete_all_images() {
    ROM_FOLDER="$1"

    confirm_action "Delete all artwork for $ROM_FOLDER?"
    if [ $? -ne 0 ]; then
        show_message "Deletion cancelled" 2
        return 1
    fi

    show_message "Deleting all images..." forever

    # Delete from cache
    rm -rf "$SDCARD_PATH/Artwork/$ROM_FOLDER"

    # Delete from the .res and .media folders of the rom folder and its subfolders,
    # removing the folders that are left empty
    image_folders "$SDCARD_PATH/Roms/$ROM_FOLDER" | while IFS= read -r folder; do
        artwork_image_names "$folder" | while IFS= read -r image_name; do
            rm -f "$folder/$image_name"
        done

        if [ -z "$(ls -A "$folder")" ]; then
            rmdir "$folder"
        fi
    done

    # Delete cache files
    rm -f "$SDCARD_PATH/Artwork/.cache/matches/$ROM_FOLDER.in.txt"
    rm -f "$SDCARD_PATH/Artwork/.cache/matches/$ROM_FOLDER."*.out.txt
    rm -f "$(screenscraper_matches_directory)/$ROM_FOLDER.in.txt"
    rm -f "$(screenscraper_matches_directory)/$ROM_FOLDER."*.out.txt

    sync
    show_message "All images deleted" 3
    return 0
}

select_images_to_delete() {
    ROM_FOLDER="$1"
    base_directory="$SDCARD_PATH/Roms/$ROM_FOLDER"
    detect_image_folder

    # list the images as paths relative to the rom folder, without the image folder
    rm -f /tmp/images.list /tmp/images-output
    image_folders "$base_directory" | while IFS= read -r folder; do
        case "$folder" in
        */."$image_folder") ;;
        *) continue ;;
        esac

        relative_directory="${folder#"$base_directory"}"
        relative_directory="${relative_directory%/*}"
        relative_directory="${relative_directory#/}"
        artwork_image_names "$folder" | while IFS= read -r image_name; do
            printf '%s%s\n' "${relative_directory:+$relative_directory/}" "$image_name"
        done
    done | sort >/tmp/images.list

    if [ ! -s /tmp/images.list ]; then
        show_message "No images found" 2
        return 1
    fi

    killall minui-presenter >/dev/null 2>&1 || true
    minui-list --disable-auto-sleep --item-key "images" --file "/tmp/images.list" --format text --cancel-text "BACK" --title "Select image to delete" --write-location /tmp/images-output --write-value state

    if [ $? -ne 0 ]; then
        return 1
    fi

    output="$(cat /tmp/images-output)"
    selected_index="$(echo "$output" | jq -r '.selected')"
    selection="$(echo "$output" | jq -r ".images[$selected_index].name")"

    if [ -n "$selection" ]; then
        delete_single_image "$ROM_FOLDER" "$selection"
    fi
}

# delete_single_image deletes an image, given as a path relative to the rom folder
# without the image folder, along with its downloaded copies
delete_single_image() {
    ROM_FOLDER="$1"
    IMAGE_NAME="$2"

    confirm_action "Delete $IMAGE_NAME?"
    if [ $? -ne 0 ]; then
        show_message "Deletion cancelled" 2
        return 1
    fi

    show_message "Deleting image..." forever

    image_directory=""
    case "$IMAGE_NAME" in
    */*) image_directory="${IMAGE_NAME%/*}/" ;;
    esac
    image_file="${IMAGE_NAME##*/}"
    image_stem="${image_file%.png}"
    detect_image_folder

    # Delete from cache (all art types of every source)
    for art_type in snap title boxart screenscraper/snap screenscraper/title screenscraper/boxart screenscraper/mixrbv2 screenscraper/mixrbv1; do
        cache_directory="$SDCARD_PATH/Artwork/$ROM_FOLDER/$art_type/$image_directory"
        rm -f "$cache_directory$image_file"

        # NextUI images are named without the extension of the rom, unlike the
        # downloaded copies
        if [ "$is_nextui" != "true" ]; then
            continue
        fi
        for cached_image in "$cache_directory$image_stem".*.png; do
            cached_name="${cached_image##*/}"
            cached_name="${cached_name%.png}"
            if [ -f "$cached_image" ] && [ "${cached_name%.*}" = "$image_stem" ]; then
                rm -f "$cached_image"
            fi
        done
    done

    # Delete from rom folders
    base_directory="$SDCARD_PATH/Roms/$ROM_FOLDER"
    rm -f "$base_directory/$image_directory.res/$image_file"
    rm -f "$base_directory/$image_directory.media/$image_file"

    sync
    show_message "Image deleted" 2
    return 0
}

clear_url_cache() {
    show_message "Clearing URL cache..." forever
    rm -rf "$SDCARD_PATH/Artwork/.cache/matches" "$SDCARD_PATH/Artwork/.cache/listings" "$SDCARD_PATH/Artwork/.cache/screenscraper"
    sync
    show_message "URL cache cleared" 2
}

clear_image_cache() {
    show_message "Clearing image cache..." forever
    # Remove all cached images but keep the directory structure
    find "$SDCARD_PATH/Artwork" -type f -name "*.png" -exec rm {} \; || true
    sync
    show_message "Image cache cleared" 2
}

clear_all_cache() {
    show_message "Clearing all cache..." forever
    rm -rf "$SDCARD_PATH/Artwork/.cache"
    # Remove all cached images but keep the directory structure
    find "$SDCARD_PATH/Artwork" -type f -exec rm {} \; || true
    sync
    show_message "All cache cleared" 2
}

cache_menu() {
    # Create cache menu options
    cat >/tmp/cache_menu.list <<EOF
Clear URL cache only
Clear image cache only
Clear all cache
EOF

    killall minui-presenter >/dev/null 2>&1 || true
    minui-list --disable-auto-sleep --item-key "cache_options" --file "/tmp/cache_menu.list" --format text --cancel-text "BACK" --title "Cache Management" --write-location /tmp/cache-output --write-value state

    exit_code=$?
    if [ "$exit_code" -ne 0 ]; then
        rm -f /tmp/cache_menu.list /tmp/cache-output
        return 1
    fi

    output="$(cat /tmp/cache-output)"
    selected_index="$(echo "$output" | jq -r '.selected')"
    selection="$(echo "$output" | jq -r ".cache_options[$selected_index].name")"

    rm -f /tmp/cache_menu.list /tmp/cache-output

    case "$selection" in
    "Clear URL cache only")
        clear_url_cache
        ;;
    "Clear image cache only")
        clear_image_cache
        ;;
    "Clear all cache")
        clear_all_cache
        ;;
    esac
    return 0
}

host_status() {
    if is_host_enabled "$1"; then
        echo "enabled"
    else
        echo "disabled"
    fi
}

edit_custom_host() {
    rm -f /tmp/keyboard-output

    killall minui-presenter >/dev/null 2>&1 || true
    if ! minui-keyboard --disable-auto-sleep --title "Custom thumbnail host" --initial-value "$(get_custom_host)" --write-location /tmp/keyboard-output; then
        return 1
    fi

    value="$(cat /tmp/keyboard-output 2>/dev/null)"
    if ! set_custom_host "$value"; then
        show_message "Invalid host, it must start with http:// or https://" 3
        return 1
    fi

    if [ -n "$(get_custom_host)" ]; then
        show_message "Custom host saved" 2
    else
        show_message "Custom host cleared" 2
    fi
    return 0
}

# secret_status prints whether a secret is saved in a settings file, without
# reading it
secret_status() {
    if [ -s "$(settings_dir)/$1" ]; then
        echo "set"
    else
        echo "none"
    fi
}

github_token_status() {
    secret_status github-token
}

# edit_secret saves a secret typed on the keyboard to a settings file, or clears it
# when empty. every command is logged, so the secret is only moved between files and
# never held in a variable. surrounding whitespace is trimmed, and inner spaces kept.
edit_secret() {
    secret_file="$(settings_dir)/$1"
    title="$2"
    rm -f /tmp/keyboard-output

    killall minui-presenter >/dev/null 2>&1 || true
    if ! minui-keyboard --disable-auto-sleep --title "$title" --write-location /tmp/keyboard-output; then
        return 1
    fi

    mkdir -p "$(settings_dir)"
    head -n 1 /tmp/keyboard-output | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' >"$secret_file"
    rm -f /tmp/keyboard-output

    if grep -q '[^[:space:]]' "$secret_file"; then
        show_message "$title saved" 2
    else
        rm -f "$secret_file"
        show_message "$title cleared" 2
    fi
    return 0
}

edit_github_token() {
    edit_secret github-token "GitHub token"
}

# screenscraper_account_menu edits the ScreenScraper developer credentials, needed
# for every request, and the optional user account
screenscraper_account_menu() {
    while true; do
        {
            echo "Developer ID: $(secret_status screenscraper-dev-id)"
            echo "Developer password: $(secret_status screenscraper-dev-password)"
            echo "Username: $(secret_status screenscraper-username)"
            echo "Password: $(secret_status screenscraper-password)"
        } >/tmp/screenscraper-account.list

        killall minui-presenter >/dev/null 2>&1 || true
        if ! minui-list --disable-auto-sleep --item-key "account" --file "/tmp/screenscraper-account.list" --format text --cancel-text "BACK" --title "ScreenScraper account" --write-location /tmp/screenscraper-account-output --write-value state; then
            rm -f /tmp/screenscraper-account.list /tmp/screenscraper-account-output
            return 0
        fi

        output="$(cat /tmp/screenscraper-account-output)"
        selected_index="$(echo "$output" | jq -r '.selected')"
        selection="$(echo "$output" | jq -r ".account[$selected_index].name")"

        case "$selection" in
        "Developer ID:"*)
            edit_secret screenscraper-dev-id "ScreenScraper developer ID"
            ;;
        "Developer password:"*)
            edit_secret screenscraper-dev-password "ScreenScraper developer password"
            ;;
        "Username:"*)
            edit_secret screenscraper-username "ScreenScraper username"
            ;;
        "Password:"*)
            edit_secret screenscraper-password "ScreenScraper password"
            ;;
        esac
    done
}

# choose_from_list shows a list of options, printing the one that was picked
choose_from_list() {
    title="$1"
    shift

    rm -f /tmp/choice.list
    printf '%s\n' "$@" >/tmp/choice.list
    choose_from_file "$title"
}

# choose_from_file shows the options in /tmp/choice.list, printing the one that
# was picked
choose_from_file() {
    title="$1"

    rm -f /tmp/choice-output
    killall minui-presenter >/dev/null 2>&1 || true
    if ! minui-list --disable-auto-sleep --item-key "choices" --file "/tmp/choice.list" --format text --cancel-text "BACK" --title "$title" --write-location /tmp/choice-output --write-value state 1>&2; then
        rm -f /tmp/choice.list /tmp/choice-output
        return 1
    fi

    output="$(cat /tmp/choice-output)"
    selected_index="$(echo "$output" | jq -r '.selected')"
    echo "$output" | jq -r ".choices[$selected_index].name"
    rm -f /tmp/choice.list /tmp/choice-output
}

# tag_map_file prints the file mapping custom emulator tags to known tags
tag_map_file() {
    echo "$(settings_dir)/tag-map.txt"
}

# resolve_tag prints the known tag the roms of a folder are matched with, failing
# when its tag is neither known nor mapped to a known tag
resolve_tag() {
    artwork-matcher -resolve -tag "$(get_emu_name "$1")" -tagmap "$(tag_map_file)"
}

# set_tag_mapping maps a folder tag to a known tag, or removes its mapping when
# the known tag is empty or the tag itself
set_tag_mapping() {
    mapped_tag="$1" mapped_target="$2"
    map_file="$(tag_map_file)"

    mkdir -p "$(settings_dir)"
    if [ -f "$map_file" ]; then
        # keys are compared without surrounding spaces, like artwork-matcher does
        awk -F '\t' -v tag="$mapped_tag" '{ key = $1; gsub(/^ +| +$/, "", key) } key != tag' "$map_file" >"$map_file.tmp"
        mv -f "$map_file.tmp" "$map_file"
    fi

    if [ -n "$mapped_target" ] && [ "$mapped_target" != "$mapped_tag" ]; then
        printf '%s\t%s\n' "$mapped_tag" "$mapped_target" >>"$map_file"
    fi
}

# pick_system asks which known tag the roms of a folder are matched with. it runs
# in the main shell, so its variables are kept apart from the selected folder
pick_system() {
    folder_tag="$(get_emu_name "$1")"

    rm -f /tmp/choice.list
    {
        echo "None"
        artwork-matcher -tags | awk -F '\t' '{ print $1 " - " $2 }'
    } >/tmp/choice.list
    system_choice="$(choose_from_file "System for $folder_tag")" || return 1

    if [ "$system_choice" = "None" ]; then
        set_tag_mapping "$folder_tag" ""
        show_message "System for $folder_tag cleared" 2
        return 0
    fi

    system_tag="${system_choice%% - *}"
    set_tag_mapping "$folder_tag" "$system_tag"
    show_message "System for $folder_tag set to $system_tag" 2
}

# ensure_system succeeds when the roms of a folder can be matched, asking for a
# system first when its tag is unknown
ensure_system() {
    if resolve_tag "$1" >/dev/null; then
        return 0
    fi

    pick_system "$1" || return 1
    resolve_tag "$1" >/dev/null
}

edit_screenscraper_region() {
    # shellcheck disable=SC2086
    region="$(choose_from_list "Preferred region" auto $SCREENSCRAPER_REGIONS)" || return 1
    if ! set_screenscraper_region "$region"; then
        return 1
    fi
    show_message "Preferred region set to $region" 2
}

edit_mix_style() {
    # shellcheck disable=SC2086
    style="$(choose_from_list "Mix style" $SCREENSCRAPER_MIX_STYLES)" || return 1
    if ! set_mix_style "$style"; then
        return 1
    fi
    show_message "Mix style set to $style" 2
}

edit_minui_image_width() {
    rm -f /tmp/image-width.list /tmp/image-width-output
    for width in $MINUI_IMAGE_WIDTHS; do
        echo "$width" >>/tmp/image-width.list
    done

    killall minui-presenter >/dev/null 2>&1 || true
    if ! minui-list --disable-auto-sleep --item-key "widths" --file "/tmp/image-width.list" --format text --cancel-text "BACK" --title "MinUI image width" --write-location /tmp/image-width-output --write-value state; then
        rm -f /tmp/image-width.list /tmp/image-width-output
        return 1
    fi

    output="$(cat /tmp/image-width-output)"
    selected_index="$(echo "$output" | jq -r '.selected')"
    selection="$(echo "$output" | jq -r ".widths[$selected_index].name")"
    rm -f /tmp/image-width.list /tmp/image-width-output

    if ! set_minui_image_width "$selection"; then
        return 1
    fi

    show_message "MinUI image width set to $selection" 2
    return 0
}

settings_menu() {
    while true; do
        custom_host="$(get_custom_host)"
        region="$(get_screenscraper_region)"
        # only the settings of the selected source are shown
        {
            echo "Source: $(source_name)"
            if is_screenscraper_source; then
                echo "ScreenScraper account"
                echo "Preferred region: ${region:-auto}"
                echo "Mix style: $(get_mix_style)"
            else
                echo "Custom host: ${custom_host:-none}"
                echo "Libretro host: $(host_status libretro)"
                echo "GitHub host: $(host_status github)"
                echo "GitHub token: $(github_token_status)"
            fi
            echo "MinUI image width: $(get_minui_image_width)"
        } >/tmp/settings.list

        killall minui-presenter >/dev/null 2>&1 || true
        if ! minui-list --disable-auto-sleep --item-key "settings" --file "/tmp/settings.list" --format text --cancel-text "BACK" --title "Settings" --write-location /tmp/settings-output --write-value state; then
            rm -f /tmp/settings.list /tmp/settings-output
            return 0
        fi

        output="$(cat /tmp/settings-output)"
        selected_index="$(echo "$output" | jq -r '.selected')"
        selection="$(echo "$output" | jq -r ".settings[$selected_index].name")"

        case "$selection" in
        "Source:"*)
            toggle_source
            ;;
        "ScreenScraper account")
            screenscraper_account_menu
            ;;
        "Preferred region:"*)
            edit_screenscraper_region
            ;;
        "Mix style:"*)
            edit_mix_style
            ;;
        "Custom host:"*)
            edit_custom_host
            ;;
        "Libretro host:"*)
            toggle_host libretro
            ;;
        "GitHub host:"*)
            toggle_host github
            ;;
        "GitHub token:"*)
            edit_github_token
            ;;
        "MinUI image width:"*)
            edit_minui_image_width
            ;;
        esac
    done
}

cleanup() {
    rm -f /tmp/stay_awake
    rm -f /tmp/emus
    rm -f /tmp/emus.list
    rm -f /tmp/minui-output
    rm -f /tmp/action.list
    rm -f /tmp/action-output
    rm -f /tmp/delete.list
    rm -f /tmp/delete-output
    rm -f /tmp/confirm.list
    rm -f /tmp/confirm-output
    rm -f /tmp/images.list
    rm -f /tmp/images-output
    rm -f /tmp/settings.list
    rm -f /tmp/settings-output
    rm -f /tmp/keyboard-output
    rm -f /tmp/image-width.list
    rm -f /tmp/image-width-output
    rm -f /tmp/screenscraper-account.list
    rm -f /tmp/screenscraper-account-output
    rm -f /tmp/choice.list
    rm -f /tmp/choice-output
    rm -f /tmp/artwork-hosts
    rm -f /tmp/artwork-hosts.listing
    rm -f /tmp/artwork-matches
    rm -rf /tmp/artwork-host-state
    rm -f /tmp/cart-roms
    rm -f "$SCRAPE_CANCEL_FILE"
    rm -f "$SCRAPE_PID_FILE"
    killall minui-presenter >/dev/null 2>&1 || true
}

main() {
    echo "1" >/tmp/stay_awake
    trap "cleanup" EXIT INT TERM HUP QUIT

    if [ "$PLATFORM" = "tg3040" ] && [ -z "$DEVICE" ]; then
        export DEVICE="brick"
        export PLATFORM="tg5040"
    fi

    allowed_platforms="h700 my355 tg5040 tg5050"
    if ! echo "$allowed_platforms" | grep -q "$PLATFORM"; then
        show_message "$PLATFORM is not a supported platform" 2
        return 1
    fi

    if ! command -v minui-list >/dev/null 2>&1; then
        show_message "minui-list not found" 2
        return 1
    fi

    if ! command -v minui-presenter >/dev/null 2>&1; then
        show_message "minui-presenter not found" 2
        return 1
    fi

    if ! command -v minui-keyboard >/dev/null 2>&1; then
        show_message "minui-keyboard not found" 2
        return 1
    fi

    if ! command -v artwork-matcher >/dev/null 2>&1; then
        show_message "artwork-matcher not found" 2
        return 1
    fi

    chmod +x "$PAK_DIR/bin/$architecture/artwork-matcher"
    chmod +x "$PAK_DIR/bin/$architecture/jq"
    chmod +x "$PAK_DIR/bin/$PLATFORM/minui-list"
    chmod +x "$PAK_DIR/bin/$PLATFORM/minui-presenter"
    chmod +x "$PAK_DIR/bin/$PLATFORM/minui-keyboard"

    while true; do
        main_screen
        exit_code=$?
        # exit codes: 2 = back button, 3 = menu button
        if [ "$exit_code" -ne 0 ]; then
            break
        fi

        output="$(cat /tmp/minui-output)"
        selected_index="$(echo "$output" | jq -r '.selected')"
        selection="$(echo "$output" | jq -r ".folders[$selected_index].name")"

        if [ -z "$selection" ]; then
            show_message "No selection made" forever
            continue
        fi

        if [ "$selection" = "Settings" ]; then
            settings_menu
            continue
        fi

        # Handle Cache Management selection
        if [ "$selection" = "Cache Management" ]; then
            cache_menu
            # Refresh the emus list to ensure it's up to date
            rm -f /tmp/emus.list
            continue
        fi

        # Show action menu
        action=$(action_menu "$selection")
        if [ $? -ne 0 ]; then
            continue
        fi

        case "$action" in
        "System:"*)
            pick_system "$selection"
            continue
            ;;
        "Download "*)
            # roms of an unknown tag are only matched once a system is picked
            if ! ensure_system "$selection"; then
                continue
            fi
            ;;
        esac

        # a scrape stopped with B only stops itself
        rm -f "$SCRAPE_CANCEL_FILE"
        if [ "$action" = "Download Boxart as Artwork" ]; then
            show_progress "Fetching boxart images for $selection"
            fetch_artwork "$selection" "boxart"
        elif [ "$action" = "Download Title as Artwork" ]; then
            show_progress "Fetching title images for $selection"
            fetch_artwork "$selection" "title"
        elif [ "$action" = "Download Screenshot as Artwork" ]; then
            show_progress "Fetching screenshot images for $selection"
            fetch_artwork "$selection" "snap"
        elif [ "$action" = "Download Mix as Artwork" ]; then
            show_progress "Fetching mix images for $selection"
            fetch_artwork "$selection" "$(get_mix_style)"
        elif [ "$action" = "Copy Cart Images" ]; then
            show_progress "Copying cart images for $selection"
            copy_cart_images "$selection"
        elif [ "$action" = "Delete Artwork" ]; then
            delete_option=$(delete_menu "$selection")
            if [ $? -eq 0 ]; then
                if [ "$delete_option" = "Delete All Images" ]; then
                    delete_all_images "$selection"
                elif [ "$delete_option" = "Delete Individual Images" ]; then
                    select_images_to_delete "$selection"
                fi
            fi
        fi
    done
}

# set ARTWORK_SCRAPER_SOURCE_ONLY to load the functions without running the pak
if [ -z "$ARTWORK_SCRAPER_SOURCE_ONLY" ]; then
    setup_environment "$@"
    main "$@"
fi
