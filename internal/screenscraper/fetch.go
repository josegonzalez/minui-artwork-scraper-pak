package screenscraper

import (
	"bytes"
	"errors"
	"fmt"
	"image"
	"image/draw"
	"image/jpeg"
	"image/png"
	"net/url"
	"strings"
)

var (
	pngSignature  = []byte("\x89PNG\r\n\x1a\n")
	jpegSignature = []byte{0xff, 0xd8, 0xff}
)

// ErrNoMedia is returned when ScreenScraper answers a download with something that
// is not an image, such as NOMEDIA.
var ErrNoMedia = errors.New("screenscraper did not return an image")

// IsScreenScraperURL reports whether a url is an https url on ScreenScraper, the only
// urls credentials are sent to.
func IsScreenScraperURL(rawURL string) bool {
	parsed, err := url.Parse(rawURL)
	if err != nil || parsed.Scheme != "https" || parsed.User != nil {
		return false
	}
	host := strings.ToLower(parsed.Hostname())
	return host == "screenscraper.fr" || strings.HasSuffix(host, ".screenscraper.fr")
}

// Fetch downloads a media url found by a lookup to a png file, adding the
// credentials. Urls that are not on ScreenScraper, or that already hold credentials,
// are refused. Jpeg images are converted, as NextUI only shows png images.
func (c *Client) Fetch(rawURL, output string) error {
	if !IsScreenScraperURL(rawURL) && !strings.HasPrefix(rawURL, c.BaseURL+"/") {
		return errors.New("not a ScreenScraper url")
	}
	parsed, err := url.Parse(rawURL)
	if err != nil {
		return errors.New("invalid url")
	}
	query := parsed.Query()
	for _, key := range credentialKeys {
		if query.Has(key) {
			return fmt.Errorf("the url already holds %s", key)
		}
	}

	c.authenticate(query)
	parsed.RawQuery = query.Encode()
	body, err := c.get(parsed.String(), "mediaJeu.php")
	if err != nil {
		return err
	}

	switch {
	case bytes.HasPrefix(body, pngSignature):
	case bytes.HasPrefix(body, jpegSignature):
		decoded, err := jpeg.Decode(bytes.NewReader(body))
		if err != nil {
			return fmt.Errorf("unable to read the jpeg image: %w", err)
		}
		// a jpeg decodes to YCbCr, which png would save with 16 bits per channel
		rgba := image.NewNRGBA(decoded.Bounds())
		draw.Draw(rgba, rgba.Bounds(), decoded, decoded.Bounds().Min, draw.Src)
		var converted bytes.Buffer
		if err := png.Encode(&converted, rgba); err != nil {
			return err
		}
		body = converted.Bytes()
	default:
		return fmt.Errorf("%w: %.40q", ErrNoMedia, body)
	}
	return writeFile(output, body)
}
