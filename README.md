# minui-artwork-scraper.pak

A MinUI app that scrapes artwork from the [Libretro Thumbnails Server](https://thumbnails.libretro.com/), the [`libretro-thumbnails`](https://github.com/libretro-thumbnails) GitHub repositories, a custom host, or [ScreenScraper](https://www.screenscraper.fr/) for your MinUI or NextUI device.

## Requirements

This pak is designed and tested on the following MinUI Platforms and devices:

- `my355`: Miyoo Flip
- `h700`: Anbernic RG XX family
- `tg5040`: Trimui Brick (formerly `tg3040`), Trimui Smart Pro
- `tg5050`: Trimui Smart Pro S

Use the correct platform for your device.

## Installation

1. Mount your MinUI SD card.
2. Download the latest release from Github. It will be named `Artwork.Scraper.pak.zip`.
3. Copy the zip file to `/Tools/$PLATFORM/Artwork Scraper.pak.zip`. Please ensure the new zip file name is `Artwork Scraper.pak.zip`, without a dot (`.`) between the words `Artwork` and `Scraper`.
4. Extract the zip in place, then delete the zip file.
5. Confirm that there is a `/Tools/$PLATFORM/Artwork Scraper.pak/launch.sh` file on your SD card.
6. Unmount your SD Card and insert it into your MinUI device.

## Usage

> [!IMPORTANT]
> If the zip file was not extracted correctly, the pak may show up under `Tools > Artwork`. Rename the folder to `Artwork Scraper.pak` to fix this.

Browse to `Tools > Artwork Scraper` and press `A` to enter the Pak. A list of emulator folders with roms inside will be populated, with "Settings" and "Cache Management" options at the top. Selecting an emulator and choosing an option to download artwork will match rom names to images on the device, and the matches will be cached to disk for later usage. Once the cache is populated, all the matched images will be downloaded and moved into the correct folder for either MinUI or NextUI.

- Images are downloaded from the enabled thumbnail hosts (see [Thumbnail hosts](#thumbnail-hosts)), or from ScreenScraper when it is the selected source (see [ScreenScraper](#screenscraper)), and cached locally to an `Artwork` directory.
- Roms are matched again when they are added to or removed from an emulator folder, when the folder's `map.txt` changes, when the system of the folder's tag changes, and when the thumbnail hosts are changed.
- If there are no matches for an emulator folder, a "No artwork matches found" message is shown and nothing is cached, so the next attempt matches the roms again.
- Press `B` (STOP) while artwork is being matched, downloaded or copied to stop and return to the list of emulator folders. Images that were already downloaded stay cached for the next run, but are not copied until then.
- By default, `snap` (image screenshots) are the art type downloaded, but `title` and `boxart` can also be used.
- Images are copied from the `Artwork` directory cache to the `.media` (NextUI) or `.res` (MinUI) folder.
- Roms in subfolders of an emulator folder, such as `Hacks` or `0-Z/A`, are scraped at every depth. Their images are copied to the `.media` or `.res` folder inside their own subfolder, and each subfolder's `map.txt` applies to the roms beside it. Subfolders do not get artwork of their own.
- A folder holding a `.cue` or `.m3u` with the same name, such as `Final Fantasy VII (USA)/Final Fantasy VII (USA).m3u`, is treated as a single game, and its image is copied beside the folder.
- Rom names do not need to be the same as image names, but matches will occasionally be incorrect. In such cases, you may delete the image manually in the correct `.media` (NextUI) or `.res` (MinUI) folder.
- NextUI will scale images appropriately for the screen in software.
- MinUI does not perform image scaling, and image scaling is performed during the copy step using `graphicsmagick`. Images are resized to 300px wide by default, which can be changed to a width between 200px and 640px from `Settings > MinUI image width`. Images that were already copied are resized to the new width the next time artwork is downloaded for their emulator, using the cached images without downloading them again. The width is not used on NextUI or for PICO-8 carts.

The "Delete Artwork" option removes artwork from the emulator folder and its subfolders, either all at once or one image at a time. Images in subfolders are listed with their subfolder, such as `Hacks/Advance Wars (USA).png`. NextUI folder backgrounds (`bg.png` and `bglist.png`) are kept.

> [!WARNING]
> Please note that it is currently not possible to exit out of the scraping process once it has started. You may need to power down your device to force-exit scraping.

### PICO-8

PICO-8 carts saved as `.p8.png` files are already images of the cart, so they are copied over as their own artwork instead of being downloaded. Emulator folders tagged `(P8)`, `(PICO)` or `(PICO8)` offer a single "Copy Cart Images" option in place of the download options.

- Carts in subfolders are copied too, to the image folder inside their own subfolder.
- Each `.p8.png` cart is copied unchanged to the `.media` (NextUI) or `.res` (MinUI) folder. Cart images are not resized on MinUI.
- A text cart (`.p8`) uses the `.p8.png` cart of the same name beside it, if there is one, and is skipped otherwise.
- Existing artwork is replaced each time, so changed carts update their images.
- No thumbnail hosts are used, so this works without a network connection.

### Custom emulator tags

Emulator folders are matched to systems through their tag, such as `GBA` in `Game Boy Advance (GBA)`. The action menu of an emulator folder shows the tag its roms are matched with as `System: GBA`, or `System: none` when the pak does not know the folder's tag. Selecting it lists the tags the pak knows along with their systems, such as `GB - Nintendo - Game Boy`, to match the folder's roms with instead. `None` removes the mapping.

Downloading artwork for a folder whose tag is unknown, such as `Game Boy (MYGB)`, asks for a system first. Pressing `B` or picking `None` cancels the download.

Mappings are saved on the SD card in `.userdata/$PLATFORM/Artwork Scraper/tag-map.txt`, which can also be edited by hand. Each line holds a folder tag and a known tag separated by a tab, such as `MYGB<TAB>GB`, and lines starting with `#` are ignored. A mapping applies to both sources, and also replaces the systems of a tag the pak knows, so a `GB` folder mapped to `SGB` is matched with both Game Boy and Game Boy Color images. Roms are matched again the next time artwork is downloaded after a folder's mapping changes.

### Sources

Artwork comes from one source at a time, picked with `Settings > Source`:

- **Libretro** (the default): the thumbnail hosts below.
- **ScreenScraper**: the [ScreenScraper](https://www.screenscraper.fr/) API (see [ScreenScraper](#screenscraper)).

Settings only lists the options of the selected source. Each source keeps its own matches and downloaded images, so switching back and forth does not match roms again or reuse the images of the other source.

### Thumbnail hosts

Images are downloaded from the following hosts, in order, until one of them has the image:

1. A custom host, if one is set.
2. The official [Libretro Thumbnails Server](https://thumbnails.libretro.com/).
3. The [`libretro-thumbnails`](https://github.com/libretro-thumbnails) GitHub repositories.

A custom host must use the same layout as the Libretro Thumbnails Server: `<host>/<System Name>/<Named_Boxarts|Named_Snaps|Named_Titles>/<file>.png`. For example, if the custom host is `https://example.com/thumbnails`, boxart for a GBA game is downloaded from `https://example.com/thumbnails/Nintendo - Game Boy Advance/Named_Boxarts/<file>.png`.

Certificates are checked for every `https://` host, including a custom host. A custom host with a self-signed certificate must be set as `http://` instead. If a "Secure connection failed" message is shown, check that the date and time on the device are correct.

The hosts can be changed from `Settings`:

- **Custom host**: Opens an on-screen keyboard to set the custom host. It must start with `http://` or `https://`. Saving an empty value clears it.
- **Libretro host**: Enables or disables the Libretro Thumbnails Server.
- **GitHub host**: Enables or disables the `libretro-thumbnails` GitHub repositories.

If a host fails three downloads in a row without downloading any image, it is skipped for the rest of that scrape. Hosts are tried again on the next scrape, so the Libretro Thumbnails Server is used again automatically once it is back online. As of this writing, the Libretro Thumbnails Server is offline (see [libretro-thumbnails#174](https://github.com/libretro-thumbnails/libretro-thumbnails/issues/174)), and images are downloaded from GitHub.

### Matching

The list of images for a system is fetched from the first of these hosts that has one, and cached for a day:

1. The custom host, if one is set. It must serve a directory listing for each folder. Roms are only matched to the images it lists.
2. The `libretro-thumbnails` GitHub repositories.
3. The Libretro Thumbnails Server.

Disabled hosts are skipped. A custom host that does not serve directory listings can still be used to download images, as long as the GitHub or Libretro host is enabled for matching.

Roms given a display name in the emulator folder's `map.txt`, with lines such as `mslug.zip<TAB>Metal Slug`, are matched by that name first, then by their filename. A display name without tags such as `(USA)` uses the tags of the filename to pick the image of the right region. Roms hidden in `map.txt` with a display name starting with a period are skipped.

The titles of arcade roms with short names, such as `sf2.zip`, are downloaded from the [`libretro-database`](https://github.com/libretro/libretro-database) GitHub repository, even when the GitHub host is disabled.

GitHub allows 60 requests for image lists per hour. To raise that limit, set a GitHub token from `Settings > GitHub token`, or save it on the SD card as `.userdata/$PLATFORM/Artwork Scraper/github-token`. The token does not need any permissions. Saving an empty value clears it.

### ScreenScraper

ScreenScraper looks up each rom by its hashes and name, and has artwork for some games the libretro thumbnails do not.

ScreenScraper needs developer credentials for every request. They are not included in the pak: request your own from [ScreenScraper](https://www.screenscraper.fr/), then enter them in `Settings > ScreenScraper account`. A ScreenScraper user account is optional, and can be entered there too. Without an account, ScreenScraper allows one request at a time and a limited number of requests per day, and may close the API to non-members when it is busy. An account raises those limits. If ScreenScraper rejects the account, artwork is scraped without it and a message is shown.

The credentials are saved on the SD card in `.userdata/$PLATFORM/Artwork Scraper/` as `screenscraper-dev-id`, `screenscraper-dev-password`, `screenscraper-username` and `screenscraper-password`, and can also be created there by hand. Saving an empty value clears one. They are never written to the logs.

With ScreenScraper as the source, `Settings` offers:

- **ScreenScraper account**: The developer ID and password, and the optional username and password.
- **Preferred region**: The region to pick images from when a rom's filename has no region tag such as `(USA)` or `(Europe)`. `auto` leaves the choice to the default order, `us`, `wor`, `eu`, `jp`, then any region. Changing it removes the ScreenScraper images that were already downloaded, so they are downloaded again for the new region.
- **Mix style**: The ScreenScraper mix image (a screenshot, box and logo combined into one image) used by "Download Mix as Artwork": `mixrbv2` (the default) or `mixrbv1`.

Roms are matched as follows:

- Each rom file up to 64 MB is identified by its CRC32, MD5 and SHA1, along with its name and size. Larger files, such as disc images, and playlists such as `.m3u` and `.cue` are identified by their name and size, and game folders by their name, as reading them would take too long.
- A rom ScreenScraper does not identify is searched for by its `map.txt` display name or its title, and matched the same way as the libretro thumbnails.
- ScreenScraper is asked about each rom once. Games that were found are cached until the URL cache is cleared, so every art type, mix style and region uses them without asking again. Roms ScreenScraper does not know are asked about again after a week.
- Roms are looked up as many at a time as the account allows, up to 4.
- When the daily request limit is reached, the images that were matched so far are downloaded, and the remaining roms are matched on the next scrape.

Emulator folders are matched to ScreenScraper systems through the same tags as the libretro thumbnails, including [custom emulator tags](#custom-emulator-tags). Systems ScreenScraper does not have, such as Quake, show a message instead.

### Cache Management

The "Cache Management" option appears at the top of the emulator list and allows you to manage the cached data:

- **Clear URL cache only**: Removes the cached mappings between ROM names and artwork URLs, along with the cached image lists and ScreenScraper lookups. This forces the scraper to match ROM names again.
- **Clear image cache only**: Removes all downloaded artwork images while preserving the URL mappings. This is useful if you want to re-download images without re-matching.
- **Clear all cache**: Removes both URL mappings and downloaded images, giving you a fresh start.

### Debug Logging

Debug logs will be written to the `$SDCARD_PATH/.userdata/$PLATFORM/logs/` folder.

## Development

Roms are matched by `artwork-matcher`, a [Go](https://go.dev/) binary in `cmd/artwork-matcher`. Go is required to build the pak and to run the tests. The shell script is tested with [bats](https://github.com/bats-core/bats-core) and linted with [shellcheck](https://www.shellcheck.net/).

```shell
# build artwork-matcher and download the other binaries
make build

# lint the go code, launch.sh and the test helpers
make lint

# run the test suite
make test
```

## H700 UI Compatibility

H700 uses the official AArch64 `minui-list-h700-nextui` and
`minui-presenter-h700-nextui` release assets. Those releases predate the RG SP's
`rgsp` device token, so the launcher sets the legacy `$RGXX_MODEL` hint to the
equivalent 720×480, stickless `RG34xx` profile. The real `$DEVICE` value remains
unchanged.

The H700 package intentionally does not bundle the TrimUI GraphicsMagick binary or
libraries. H700 is NextUI-only, so artwork is copied to `.media` and NextUI scales
it at display time.
