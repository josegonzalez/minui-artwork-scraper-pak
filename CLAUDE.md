# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Overview

MinUI Artwork Scraper is a shell script-based application, with a Go binary for matching, packaged as a MinUI `.pak` for handheld gaming devices. It automatically downloads game artwork from the Libretro Thumbnails Server, the `libretro-thumbnails` GitHub repositories, a user-configured custom host, or ScreenScraper, based on ROM names.

## Key Commands

### Development

```bash
# Clean build artifacts
make clean

# Build artwork-matcher and download the other binaries and the CA bundle
make build

# Create a distributable zip package
make release

# Update version in pak.json
make bump-version RELEASE_VERSION=x.x.x

# Push to device via ADB
make push PUSH_SDCARD_PATH=/mnt/SDCARD PUSH_PLATFORM=tg5040

# Vet the Go code, and lint launch.sh and test helpers with shellcheck
make lint

# Run the Go and bats test suites
make test
```

### Testing

Go tests live beside the code in `cmd/` and `internal/`. Shell tests live in `tests/launch.bats` and use [bats](https://github.com/bats-core/bats-core). They source `launch.sh` with `ARTWORK_SCRAPER_SOURCE_ONLY=true` so functions load without running `setup_environment` or `main`, and put fake `artwork-matcher`, `curl`, `minui-list`, `minui-presenter`, `minui-keyboard`, and `gm` binaries from `tests/helpers/bin/` on the `PATH`.

To test on a device, you need:

1. A tg5040 platform device (Trimui Brick/Smart Pro) connected via ADB
2. Run `make push` to deploy
3. Launch from the Tools menu in MinUI

## Architecture

### Core Components

1. **launch.sh** - Main entry point that:
   - Environment setup (PATH, LD_LIBRARY_PATH for platform binaries)
   - Sets up environment variables and paths
   - Manages UI through `minui-list` and `minui-presenter`
   - Handles artwork fetching and caching
   - Runs `artwork-matcher` to match ROMs to artwork
   - Image downloading from the enabled thumbnail hosts (custom, Libretro, GitHub), skipping a host for the rest of a run after 3 failed downloads with no success
   - A `source` setting picks the Libretro hosts (default) or ScreenScraper. With ScreenScraper, images are downloaded through `artwork-matcher -fetch`, tracked as a single host, and a "Download Mix as Artwork" action is added
   - Progress screens use `show_progress`, which shows a `STOP` button on B. Pressing it kills the running `artwork-matcher` or `curl` (started through `run_cancellable`) and returns to the emulator list
   - Image processing and placement in `.res` (MinUI) or `.media` (NextUI) folders
   - PICO-8 folders (tagged `P8`, `PICO` or `PICO8`) get a "Copy Cart Images" action instead, which copies `.p8.png` carts unchanged as their own artwork without matching or downloading
   - Other folders get a `System: <tag>` action that maps the folder's tag to a known tag, saved in `tag-map.txt`. Downloading for a folder whose tag is unknown and unmapped asks for a system first

2. **artwork-matcher** (`cmd/artwork-matcher`) - Go binary, standard library only, ported from `libretro-image-matching-server`
   - `internal/matcher`: matches ROM filenames to thumbnail names
   - `internal/source`: lists thumbnails from the custom, GitHub and Libretro hosts, and caches the listings
   - `internal/screenscraper`: looks up ROMs on ScreenScraper (`jeuInfos.php`, then `jeuRecherche.php` matched with `internal/matcher`), hashing files up to 64 MB, and downloads its images. Folder tags map to ScreenScraper systems through the libretro system names of `matcher.Systems`
   - `-source screenscraper` matches with ScreenScraper, reading the credentials from the files in `-credentials` and hashing ROMs under `-romdir`. `-fetch <url> -output <file>` downloads one ScreenScraper image, adding the credentials, converting jpeg to png, and exiting 60 like curl when the clock is wrong
   - `-tagmap <file>` maps folder tags to known tags (`MYGB<TAB>GB` per line) before looking up systems, for both sources. A mapping also overrides a known tag. `-tags` prints the known tags with their systems, and `-resolve` prints the tag `-tag` is matched with, exiting 1 when it is not a known tag
   - Input: ROM paths relative to the emulator folder, one per line, each optionally followed by a tab and its `map.txt` display name, which is matched before the filename. ROMs in subfolders are matched by their filename
   - Output: Tab-delimited file with ROM name to artwork URL mappings. Messages for the user go to stdout, logs to stderr
   - Exit codes: 0 complete, 1 no listing available, 2 invalid usage, 3 some matches may be missing (used for the run, but not cached)

3. **Caching Strategy**
   - Match cache: `$SDCARD_PATH/Artwork/.cache/matches/`, cleared when the thumbnail hosts change. A folder's matches are dropped when its rom list or the tag it resolves to (saved as `{ROM_FOLDER}.tag`) changes. ScreenScraper matches are in its `screenscraper/` subfolder, cleared when the preferred region changes
   - ScreenScraper lookups and ROM hashes: `$SDCARD_PATH/Artwork/.cache/screenscraper/`, games kept until the URL cache is cleared, misses retried after a week
   - Thumbnail listings: `$SDCARD_PATH/Artwork/.cache/listings/`, fetched again after a day
   - Downloaded images: `$SDCARD_PATH/Artwork/{ROM_FOLDER}/{ART_TYPE}/` (`{ROM_FOLDER}/screenscraper/{ART_TYPE}/` for ScreenScraper), in the same subfolders as their ROMs
   - User configuration: `$USERDATA_PATH/Artwork Scraper/` (`source`, `custom-host`, `libretro-host-disabled`, `github-host-disabled`, `github-token`, `minui-image-width`, `screenscraper-dev-id`, `screenscraper-dev-password`, `screenscraper-username`, `screenscraper-password`, `screenscraper-region`, `screenscraper-mix`, `tag-map.txt`). `launch.sh` runs with `set -x`, so never put the GitHub token or the ScreenScraper credentials in a variable or argument, and `artwork-matcher` never logs a url or error holding them

4. **Platform Detection**
   - Supports `arm` and `arm64` architectures
   - Platform-specific binaries in `bin/{architecture}/` and `bin/{platform}/`
   - Supports `h700`, `my355`, `tg5040`, and `tg5050`
   - H700 uses official `h700-nextui` helper release assets
   - RG SP is scoped to the helpers' equivalent `rg34xx` UI profile for 720x480 rendering

### External Dependencies

- **GitHub API**: lists the thumbnails in the `libretro-thumbnails` repositories
- **libretro-database**: the FinalBurn Neo dat with the titles of arcade short names
- **Image Sources**: A custom host (same layout as the Libretro Thumbnails Server), the Libretro Thumbnails Server (`https://thumbnails.libretro.com`), and the `libretro-thumbnails` GitHub repositories (`https://raw.githubusercontent.com/libretro-thumbnails/<System_Name>/HEAD/...`)
- **ScreenScraper API** (`https://api.screenscraper.fr/api2`): needs user-supplied developer credentials, with an optional user account
- **Platform Tools**: `minui-list`, `minui-presenter`, `minui-keyboard`, `gm` (GraphicsMagick) - UI and image processing

### Key Environment Variables

- `$SDCARD_PATH` - Root path of SD card
- `$USERDATA_PATH` - User data directory (`.userdata/$PLATFORM/`)
- `$LOGS_PATH` - Debug log location
- `$PLATFORM` - Current device platform (e.g., `tg5040`)

### Image Processing

- MinUI requires images to be resized (uses `graphicsmagick`), to 300px wide by default or a width picked from `MINUI_IMAGE_WIDTHS` in Settings
- NextUI handles scaling in software
- Supported art types: `snap` (default), `title`, `boxart`, and with ScreenScraper `mixrbv2` or `mixrbv1`

### Dependencies

`artwork-matcher` is built with Go. External files downloaded during build:

- Mozilla CA bundle (`certs/cacert.pem`) - Certificates every HTTPS connection is checked against
- `jq` (v1.7.1) - JSON processing
- `minui-list` (v0.15.4) - Terminal UI list component
- `minui-presenter` (v0.13.4) - Message display component
- `minui-keyboard` (v0.11.0) - On-screen keyboard used to enter a custom thumbnail host
- `graphicsmagick` (`gm`) - Image resizing (expected on device)

### Directory Structure

- `bin/`: Platform-specific binaries (artwork-matcher and jq for ARM/ARM64)
- `cmd/`, `internal/`: Go source of `artwork-matcher`
- `bin/{platform}/`: Platform tools (`minui-list`, `minui-presenter`, `minui-keyboard`, and where needed `gm`)
- `tests/`: bats tests and fake binaries in `tests/helpers/bin/`
- `lib/tg5040/`: Shared libraries (libjpeg, libpng, libz)

### Image Processing Flow

1. User selects emulator via `minui-list`
2. Script reads ROMs from the emulator directory and its subfolders at every depth, along with their display names from the `map.txt` beside them, leaving out ROMs and folders it hides. A folder with a `.cue` or `.m3u` of the same name is a single ROM
3. Runs `artwork-matcher` with the ROM names
4. Downloads images to local cache (`.cache/minui_artwork_scraper/`)
5. Copies/scales images to the image folder beside each ROM, inside its subfolder:
   - MinUI: `.res/` folders, scaled to the MinUI image width (300px by default)
   - NextUI: `.media/` folders without scaling
6. PICO-8 folders skip steps 3-4: each `.p8.png` cart (or the `.p8.png` beside a `.p8` text cart) is copied unchanged to `.res/` or `.media/`

### Configuration

- Art type selection stored in `.userdata/$PLATFORM/.minui_artwork_scraper/.arttype`
- Options: snap (default), title, boxart
- Debug logs written to `.userdata/$PLATFORM/logs/minui_artwork_scraper.log`

## Development Notes

- The application runs in MinUI's environment with specific PATH requirements
- All user interaction happens through MinUI's presenter tools
- Error handling includes user-friendly messages via `minui-presenter`
- The script handles both MinUI and NextUI folder structures
- Platform detection is hardcoded to `tg5040` - extending to other platforms requires binary additions

## Release Process

1. Run `make release` to create distribution package
2. Creates `dist/Artwork Scraper.pak.zip` containing all necessary files
3. Version is automatically bumped if `RELEASE_VERSION` is provided
4. GitHub Actions handles attestation and artifact upload
