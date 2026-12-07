// Package source lists the thumbnails available on the thumbnail hosts.
package source

import (
	"crypto/tls"
	"crypto/x509"
	"errors"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"net/url"
	"strings"
	"time"
)

const (
	// GitHubHost serves the images of the libretro-thumbnails repositories.
	GitHubHost = "https://raw.githubusercontent.com/libretro-thumbnails"
	// LibretroHost is the official libretro thumbnails server.
	LibretroHost = "https://thumbnails.libretro.com"

	defaultGitHubAPI = "https://api.github.com"
	defaultDatURL    = "https://raw.githubusercontent.com/libretro/libretro-database/master/" +
		"metadat/fbneo-split/FBNeo%20-%20Arcade%20Games.dat"
)

var (
	// ErrClock is returned when a certificate is expired or not valid yet on a host
	// known to have valid certificates, which means the clock is wrong.
	ErrClock = errors.New("certificate is not valid at the current date and time")
	// ErrRateLimit is returned when the GitHub API request limit is reached.
	ErrRateLimit = errors.New("github request limit reached")

	errNotFound     = errors.New("not found")
	errUnauthorized = errors.New("unauthorized")
)

// Client fetches thumbnail listings, caching them on disk.
type Client struct {
	// Hosts are the thumbnail hosts to list, in order.
	Hosts []string
	// CacheDir is the directory listings are cached in.
	CacheDir string
	// Token is an optional GitHub token.
	Token string
	// TokenRejected is set when GitHub does not accept the token.
	TokenRejected bool

	githubAPI string
	datURL    string
	http      *http.Client
	// unavailable holds the error of each server that is skipped for the rest of
	// the run.
	unavailable map[string]error
}

// NewClient returns a client that checks certificates against the given roots.
func NewClient(roots *x509.CertPool) *Client {
	return &Client{
		githubAPI:   defaultGitHubAPI,
		datURL:      defaultDatURL,
		http:        NewHTTPClient(roots),
		unavailable: map[string]error{},
	}
}

// NewHTTPClient returns an http client that checks certificates against the given
// roots, or the certificates of the system when there are none.
func NewHTTPClient(roots *x509.CertPool) *http.Client {
	transport := http.DefaultTransport.(*http.Transport).Clone()
	transport.TLSClientConfig = &tls.Config{RootCAs: roots}
	transport.DialContext = (&net.Dialer{Timeout: 10 * time.Second}).DialContext
	return &http.Client{Transport: transport, Timeout: 60 * time.Second}
}

// IsExpired reports whether an error is a certificate that is expired or not valid
// yet, which on a host known to have valid certificates means the clock is wrong.
func IsExpired(err error) bool {
	var invalid x509.CertificateInvalidError
	return errors.As(err, &invalid) && invalid.Reason == x509.Expired
}

// get fetches a url. A server that cannot be reached is not tried again.
func (c *Client) get(rawURL, token string) ([]byte, error) {
	request, err := http.NewRequest(http.MethodGet, rawURL, nil)
	if err != nil {
		return nil, err
	}
	if token != "" {
		request.Header.Set("Authorization", "Bearer "+token)
	}

	server := request.URL.Host
	if err := c.unavailable[server]; err != nil {
		return nil, err
	}

	log.Printf("fetching %s", rawURL)
	response, err := c.http.Do(request)
	if err != nil {
		if c.isBuiltIn(request.URL) && IsExpired(err) {
			err = fmt.Errorf("%w: %w", ErrClock, err)
		}
		c.unavailable[server] = err
		return nil, err
	}
	defer response.Body.Close()

	switch {
	case response.StatusCode == http.StatusOK:
		return io.ReadAll(response.Body)
	case response.StatusCode == http.StatusNotFound:
		return nil, fmt.Errorf("%s: %w", rawURL, errNotFound)
	case response.StatusCode == http.StatusUnauthorized:
		return nil, fmt.Errorf("%s: %w", rawURL, errUnauthorized)
	case isRateLimited(response):
		c.unavailable[server] = ErrRateLimit
		return nil, ErrRateLimit
	}
	return nil, fmt.Errorf("%s returned status code %d", rawURL, response.StatusCode)
}

// isBuiltIn reports whether a url is on a server known to have valid certificates.
func (c *Client) isBuiltIn(u *url.URL) bool {
	for _, builtIn := range []string{c.githubAPI, c.datURL, LibretroHost} {
		if parsed, err := url.Parse(builtIn); err == nil && parsed.Host == u.Host {
			return true
		}
	}
	return false
}

// isRateLimited reports whether a response is a GitHub API rate limit error.
func isRateLimited(response *http.Response) bool {
	if response.StatusCode != http.StatusForbidden && response.StatusCode != http.StatusTooManyRequests {
		return false
	}
	return response.Header.Get("X-RateLimit-Remaining") == "0" || response.Header.Get("Retry-After") != ""
}

// quote escapes a url path segment.
func quote(segment string) string {
	return strings.ReplaceAll(url.QueryEscape(segment), "+", "%20")
}
