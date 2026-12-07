// Package screenscraper finds the artwork of roms on ScreenScraper.
//
// Every request carries the developer credentials, and the user's account when one
// is set. They are only ever added to requests to ScreenScraper, and never logged:
// urls are logged without their query, and errors never include a url.
package screenscraper

import (
	"bytes"
	"crypto/x509"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/josegonzalez/minui-artwork-scraper-pak/internal/source"
)

const (
	// DefaultBaseURL is the url of the ScreenScraper api.
	DefaultBaseURL = "https://api.screenscraper.fr/api2"
	// maxWorkers caps the lookups run at once, whatever the account allows.
	maxWorkers = 4
)

// The files in the settings folder that hold the credentials, one value each.
const (
	DevIDFile       = "screenscraper-dev-id"
	DevPasswordFile = "screenscraper-dev-password"
	UserFile        = "screenscraper-username"
	PasswordFile    = "screenscraper-password"
)

var (
	// ErrDevCredentials is returned when the developer credentials are rejected.
	ErrDevCredentials = errors.New("screenscraper rejected the developer credentials")
	// ErrUserCredentials is returned when the user's account is rejected.
	ErrUserCredentials = errors.New("screenscraper rejected the account")
	// ErrMembersOnly is returned when the api is closed to anonymous users.
	ErrMembersOnly = errors.New("screenscraper is closed to non-members")
	// ErrClosed is returned when the api is closed.
	ErrClosed = errors.New("screenscraper is closed")
	// ErrBlacklisted is returned when ScreenScraper refuses this software.
	ErrBlacklisted = errors.New("screenscraper refused this software")
	// ErrThreads is returned when too many requests are made at once.
	ErrThreads = errors.New("screenscraper thread limit reached")
	// ErrQuota is returned when the daily request quota is used up.
	ErrQuota = errors.New("screenscraper daily quota reached")
	// ErrTooManyUnknown is returned when too many unknown roms were looked up today.
	ErrTooManyUnknown = errors.New("screenscraper refused after too many unknown roms today")

	errNotFound = errors.New("not found")
)

// Credentials are the developer credentials needed for every request, and an
// optional user account.
type Credentials struct {
	DevID       string
	DevPassword string
	User        string
	Password    string
}

// ReadCredentials reads the credentials saved in a settings folder. Missing files
// are left empty.
func ReadCredentials(dir string) Credentials {
	read := func(name string) string {
		content, err := os.ReadFile(filepath.Join(dir, name))
		if err != nil {
			return ""
		}
		return strings.TrimSpace(string(content))
	}
	return Credentials{
		DevID:       read(DevIDFile),
		DevPassword: read(DevPasswordFile),
		User:        read(UserFile),
		Password:    read(PasswordFile),
	}
}

// Client looks up roms on ScreenScraper, caching what it finds on disk.
type Client struct {
	// BaseURL is the url of the api.
	BaseURL string
	// SoftName names this software to ScreenScraper.
	SoftName string
	// CacheDir is the directory lookups and rom hashes are cached in.
	CacheDir string
	// AccountRejected is set when the user's account was rejected, after which
	// requests are made without it.
	AccountRejected bool

	http        *http.Client
	retryDelay  time.Duration
	now         func() time.Time
	hashes      *hashCache
	mu          sync.Mutex
	credentials Credentials
	maxThreads  int
	throttled   bool
}

// NewClient returns a client that checks certificates against the given roots.
func NewClient(roots *x509.CertPool, credentials Credentials) *Client {
	return &Client{
		BaseURL:     DefaultBaseURL,
		SoftName:    "Artwork Scraper",
		http:        source.NewHTTPClient(roots),
		retryDelay:  2 * time.Second,
		now:         time.Now,
		credentials: credentials,
		maxThreads:  1,
	}
}

// HasDevCredentials reports whether the developer credentials are set.
func (c *Client) HasDevCredentials() bool {
	return c.credentials.DevID != "" && c.credentials.DevPassword != ""
}

// CheckAccount checks the user's account, when one is set, and reads the number of
// lookups it may run at once. A rejected account is dropped, and AccountRejected set.
func (c *Client) CheckAccount() error {
	if c.account() == "" {
		return nil
	}

	_, err := c.request("ssuserInfos.php", url.Values{})
	if errors.Is(err, ErrUserCredentials) {
		log.Print("screenscraper rejected the account, continuing without it")
		c.mu.Lock()
		c.credentials.User, c.credentials.Password = "", ""
		c.mu.Unlock()
		c.AccountRejected = true
		return nil
	}
	return err
}

func (c *Client) account() string {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.credentials.User
}

// authenticate adds the credentials to a query.
func (c *Client) authenticate(query url.Values) {
	c.mu.Lock()
	defer c.mu.Unlock()
	query.Set("devid", c.credentials.DevID)
	query.Set("devpassword", c.credentials.DevPassword)
	query.Set("softname", c.SoftName)
	if c.credentials.User != "" {
		query.Set("ssid", c.credentials.User)
		query.Set("sspassword", c.credentials.Password)
	}
}

// request calls an api endpoint, returning the body of a successful response.
func (c *Client) request(endpoint string, params url.Values) ([]byte, error) {
	query := url.Values{}
	for key, values := range params {
		query[key] = values
	}
	log.Printf("screenscraper %s %s", endpoint, query.Encode())
	query.Set("output", "json")
	c.authenticate(query)

	body, err := c.get(c.BaseURL+"/"+endpoint+"?"+query.Encode(), endpoint)
	if err != nil {
		return nil, err
	}
	c.readUser(body)
	return body, nil
}

// get fetches a url holding credentials. The url is never part of an error.
func (c *Client) get(rawURL, name string) ([]byte, error) {
	request, err := http.NewRequest(http.MethodGet, rawURL, nil)
	if err != nil {
		return nil, fmt.Errorf("%s: invalid request", name)
	}
	request.Header.Set("User-Agent", c.SoftName)

	response, err := c.http.Do(request)
	if err != nil {
		var urlErr *url.Error
		if errors.As(err, &urlErr) {
			err = urlErr.Err
		}
		// ScreenScraper has valid certificates, so an expired one means the clock is wrong
		if source.IsExpired(err) {
			return nil, fmt.Errorf("%s: %w: %w", name, source.ErrClock, err)
		}
		return nil, fmt.Errorf("%s: %w", name, err)
	}
	defer response.Body.Close()

	body, err := io.ReadAll(response.Body)
	if err != nil {
		return nil, fmt.Errorf("%s: %w", name, err)
	}
	if response.StatusCode == http.StatusOK {
		return body, nil
	}
	return nil, fmt.Errorf("%s: %w", name, statusError(response.StatusCode, body))
}

// statusError returns the error of an unsuccessful response.
func statusError(status int, body []byte) error {
	switch status {
	case http.StatusNotFound:
		return errNotFound
	case http.StatusUnauthorized:
		return ErrMembersOnly
	case http.StatusForbidden:
		// the developer and user credentials are rejected with the same status
		if bytes.Contains(bytes.ToLower(body), []byte("utilisateur")) {
			return ErrUserCredentials
		}
		return ErrDevCredentials
	case http.StatusLocked:
		return ErrClosed
	case http.StatusUpgradeRequired:
		return ErrBlacklisted
	case http.StatusTooManyRequests:
		return ErrThreads
	case 430:
		return ErrQuota
	case 431:
		return ErrTooManyUnknown
	}
	return fmt.Errorf("status code %d", status)
}

// readUser reads the limits of the account from a response, if it has them.
func (c *Client) readUser(body []byte) {
	var answer struct {
		Response struct {
			User *struct {
				MaxThreads        string `json:"maxthreads"`
				RequestsToday     string `json:"requeststoday"`
				MaxRequestsPerDay string `json:"maxrequestsperday"`
			} `json:"ssuser"`
		} `json:"response"`
	}
	if json.Unmarshal(body, &answer) != nil || answer.Response.User == nil {
		return
	}

	user := answer.Response.User
	log.Printf("screenscraper requests today: %s of %s", user.RequestsToday, user.MaxRequestsPerDay)
	if threads, err := strconv.Atoi(user.MaxThreads); err == nil && threads > 0 {
		c.mu.Lock()
		c.maxThreads = threads
		c.mu.Unlock()
	}
}

// workers returns the number of lookups to run at once.
func (c *Client) workers() int {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.throttled {
		return 1
	}
	return min(max(c.maxThreads, 1), maxWorkers)
}

// throttle runs one lookup at a time for the rest of the run.
func (c *Client) throttle() {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.throttled = true
}
