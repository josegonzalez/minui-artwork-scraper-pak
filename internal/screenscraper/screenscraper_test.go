package screenscraper

import (
	"bytes"
	"errors"
	"fmt"
	"image"
	"image/color"
	"image/jpeg"
	"image/png"
	"log"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"
)

const (
	testDevID       = "dev-id-secret"
	testDevPassword = "dev-password-secret"
	testUser        = "user-secret"
	testPassword    = "password-secret"
)

// fakeAPI serves recorded ScreenScraper answers, recording the requests it gets.
type fakeAPI struct {
	t        *testing.T
	mu       sync.Mutex
	requests []url.URL
	handlers map[string]http.HandlerFunc
}

func (f *fakeAPI) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	f.mu.Lock()
	f.requests = append(f.requests, *r.URL)
	handler := f.handlers[filepath.Base(r.URL.Path)]
	f.mu.Unlock()
	if handler == nil {
		f.t.Errorf("unexpected request to %s", r.URL.Path)
		http.NotFound(w, r)
		return
	}
	handler(w, r)
}

// count returns the number of requests made to an endpoint.
func (f *fakeAPI) count(endpoint string) int {
	f.mu.Lock()
	defer f.mu.Unlock()
	count := 0
	for _, request := range f.requests {
		if filepath.Base(request.Path) == endpoint {
			count++
		}
	}
	return count
}

// last returns the query of the last request made to an endpoint.
func (f *fakeAPI) last(endpoint string) url.Values {
	f.mu.Lock()
	defer f.mu.Unlock()
	for i := len(f.requests) - 1; i >= 0; i-- {
		if filepath.Base(f.requests[i].Path) == endpoint {
			return f.requests[i].Query()
		}
	}
	f.t.Fatalf("no request to %s", endpoint)
	return nil
}

func fixture(t *testing.T, name string) []byte {
	t.Helper()
	content, err := os.ReadFile(filepath.Join("testdata", name))
	if err != nil {
		t.Fatal(err)
	}
	return content
}

func serve(content []byte) http.HandlerFunc {
	return func(w http.ResponseWriter, _ *http.Request) { w.Write(content) }
}

func status(code int, body string) http.HandlerFunc {
	return func(w http.ResponseWriter, _ *http.Request) {
		w.WriteHeader(code)
		fmt.Fprint(w, body)
	}
}

// newTestClient returns a client of a fake api, and captures the log, failing the
// test if a credential is ever logged.
func newTestClient(t *testing.T, handlers map[string]http.HandlerFunc) (*Client, *fakeAPI) {
	t.Helper()
	api := &fakeAPI{t: t, handlers: handlers}
	server := httptest.NewServer(api)
	t.Cleanup(server.Close)

	var logs bytes.Buffer
	log.SetOutput(&logs)
	t.Cleanup(func() {
		log.SetOutput(os.Stderr)
		for _, secret := range []string{testDevID, testDevPassword, testUser, testPassword} {
			if strings.Contains(logs.String(), secret) {
				t.Errorf("a credential was logged: %s", logs.String())
			}
		}
	})

	client := NewClient(nil, Credentials{DevID: testDevID, DevPassword: testDevPassword})
	client.BaseURL = server.URL + "/api2"
	client.SoftName = "Artwork Scraper test"
	client.CacheDir = t.TempDir()
	client.retryDelay = 0
	return client, api
}

// writeRom writes a rom file and returns a rom to look it up.
func writeRom(t *testing.T, path, content string) Rom {
	t.Helper()
	file := filepath.Join(t.TempDir(), path)
	if err := os.MkdirAll(filepath.Dir(file), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(file, []byte(content), 0o644); err != nil {
		t.Fatal(err)
	}
	return Rom{Path: path, File: file, Tag: "GBA", System: "Nintendo - Game Boy Advance", SystemID: 12}
}

func TestLookupSendsHashesAndName(t *testing.T) {
	client, api := newTestClient(t, map[string]http.HandlerFunc{"jeuInfos.php": serve(fixture(t, "jeuInfos.json"))})
	rom := writeRom(t, "Advance Wars (USA).gba", "rom")

	game, err := client.Lookup(rom)
	if err != nil || game == nil || game.ID != "3782" {
		t.Fatalf("got %+v, %v", game, err)
	}

	query := api.last("jeuInfos.php")
	want := map[string]string{
		"devid": testDevID, "devpassword": testDevPassword, "softname": "Artwork Scraper test", "output": "json",
		"systemeid": "12", "romnom": "Advance Wars (USA).gba", "romtype": "rom", "romtaille": "3",
		"crc": "79520FA1", "md5": "5f397a1e588cfe96b4aa4bab7a5b1d44", "sha1": "a1e17a20e93e5da710685444df3ad038ac66e2c9",
	}
	for key, value := range want {
		if query.Get(key) != value {
			t.Errorf("%s = %q, want %q", key, query.Get(key), value)
		}
	}
	if query.Has("ssid") || query.Has("sspassword") {
		t.Errorf("sent an account without one: %v", query)
	}
	for _, media := range game.Medias {
		if strings.Contains(media.URL, "devid") || strings.Contains(media.URL, "softname") || strings.Contains(media.URL, "ssid") {
			t.Errorf("credentials kept in %s", media.URL)
		}
	}
}

func TestLookupIdentifiesLargeFilesPlaylistsAndFolders(t *testing.T) {
	client, api := newTestClient(t, map[string]http.HandlerFunc{"jeuInfos.php": serve(fixture(t, "jeuInfos.json"))})

	large := writeRom(t, "Large (USA).iso", "")
	if err := os.Truncate(large.File, maxHashSize+1); err != nil {
		t.Fatal(err)
	}
	playlist := writeRom(t, "Disc Game (USA).m3u", "disc 1")
	folder := writeRom(t, "Folder Game (USA)/Folder Game (USA).cue", "track")
	folder.Path, folder.File = "Folder Game (USA)", filepath.Dir(folder.File)

	for _, test := range []struct {
		rom      Rom
		romType  string
		size     string
		romName  string
		hashless bool
	}{
		{large, "rom", fmt.Sprint(maxHashSize + 1), "Large (USA).iso", true},
		{playlist, "rom", "6", "Disc Game (USA).m3u", true},
		{folder, "dossier", "", "Folder Game (USA)", true},
	} {
		if _, err := client.Lookup(test.rom); err != nil {
			t.Fatal(err)
		}
		query := api.last("jeuInfos.php")
		if query.Get("romtype") != test.romType || query.Get("romtaille") != test.size || query.Get("romnom") != test.romName || query.Has("crc") {
			t.Errorf("%s: got %v", test.rom.Path, query)
		}
	}
}

func TestHashCacheReusesHashesOfUnchangedFiles(t *testing.T) {
	directory := t.TempDir()
	cachePath := filepath.Join(directory, "hashes.json")
	romPath := filepath.Join(directory, "game.gba")
	if err := os.WriteFile(romPath, []byte("first"), 0o644); err != nil {
		t.Fatal(err)
	}
	modified := time.Now().Add(-time.Hour)
	if err := os.Chtimes(romPath, modified, modified); err != nil {
		t.Fatal(err)
	}

	first, err := loadHashCache(cachePath).identify(romPath)
	if err != nil {
		t.Fatal(err)
	}

	// the same size and time keep the cached hashes, even after the cache is reloaded
	if err := os.WriteFile(romPath, []byte("other"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.Chtimes(romPath, modified, modified); err != nil {
		t.Fatal(err)
	}
	cached, err := loadHashCache(cachePath).identify(romPath)
	if err != nil || cached.CRC != first.CRC {
		t.Errorf("got %+v, %v, want the hashes of %+v", cached, err, first)
	}

	// a changed time hashes the file again
	if err := os.Chtimes(romPath, time.Now(), time.Now()); err != nil {
		t.Fatal(err)
	}
	changed, err := loadHashCache(cachePath).identify(romPath)
	if err != nil || changed.CRC == first.CRC {
		t.Errorf("got %+v, %v, want new hashes", changed, err)
	}
}

func TestLookupCachesHitsAndMisses(t *testing.T) {
	client, api := newTestClient(t, map[string]http.HandlerFunc{
		"jeuInfos.php":     status(http.StatusNotFound, "Erreur : Rom/Iso/Dossier non trouvée !"),
		"jeuRecherche.php": serve(fixture(t, "jeuRecherche-empty.json")),
	})
	now := time.Now()
	client.now = func() time.Time { return now }
	rom := writeRom(t, "Unknown Game (USA).gba", "rom")

	for range 2 {
		if game, err := client.Lookup(rom); game != nil || err != nil {
			t.Fatalf("got %+v, %v", game, err)
		}
	}
	if api.count("jeuInfos.php") != 1 || api.count("jeuRecherche.php") != 1 {
		t.Errorf("a miss was looked up again: %v", api.requests)
	}

	now = now.Add(missLifetime + time.Hour)
	if _, err := client.Lookup(rom); err != nil {
		t.Fatal(err)
	}
	if api.count("jeuInfos.php") != 2 {
		t.Errorf("an expired miss was not looked up again")
	}

	// a game that was found is kept however old it is
	api.handlers["jeuInfos.php"] = serve(fixture(t, "jeuInfos.json"))
	found := writeRom(t, "Advance Wars (USA).gba", "rom")
	if _, err := client.Lookup(found); err != nil {
		t.Fatal(err)
	}
	now = now.Add(365 * 24 * time.Hour)
	if game, err := client.Lookup(found); err != nil || game == nil || game.ID != "3782" {
		t.Errorf("got %+v, %v", game, err)
	}
	if api.count("jeuInfos.php") != 3 {
		t.Errorf("a cached game was looked up again")
	}
}

func TestLookupDoesNotCacheErrors(t *testing.T) {
	client, api := newTestClient(t, map[string]http.HandlerFunc{"jeuInfos.php": status(430, "quota")})
	rom := writeRom(t, "Advance Wars (USA).gba", "rom")

	if _, err := client.Lookup(rom); !errors.Is(err, ErrQuota) {
		t.Fatalf("got %v", err)
	}
	api.handlers["jeuInfos.php"] = serve(fixture(t, "jeuInfos.json"))
	if game, err := client.Lookup(rom); err != nil || game == nil {
		t.Errorf("got %+v, %v", game, err)
	}
	if api.count("jeuInfos.php") != 2 {
		t.Errorf("an error was cached")
	}
}

func TestLookupSearchesWhenNotFound(t *testing.T) {
	client, api := newTestClient(t, map[string]http.HandlerFunc{
		"jeuInfos.php":     status(http.StatusNotFound, "Erreur : Rom/Iso/Dossier non trouvée !"),
		"jeuRecherche.php": serve(fixture(t, "jeuRecherche.json")),
	})

	for _, test := range []struct {
		path, displayName, term, want string
	}{
		{"Advance Wars (USA) [!].gba", "", "Advance Wars", "3782"},
		{"Hacks/aw2.gba", "Advance Wars 2", "Advance Wars 2", "3773"},
		{"Advance Wars Returns (Hack).gba", "", "Advance Wars Returns", "490250"},
		{"Advance (USA).gba", "", "Advance", ""},
	} {
		rom := writeRom(t, test.path, test.path)
		rom.DisplayName = test.displayName
		game, err := client.Lookup(rom)
		if err != nil {
			t.Fatal(err)
		}
		if term := api.last("jeuRecherche.php").Get("recherche"); term != test.term {
			t.Errorf("%s: searched %q, want %q", test.path, term, test.term)
		}
		got := ""
		if game != nil {
			got = game.ID
		}
		if got != test.want {
			t.Errorf("%s: got %q, want %q", test.path, got, test.want)
		}
	}
}

func TestSubtitledMatchNeedsASingleGame(t *testing.T) {
	games := []gameAnswer{
		{ID: "1", Names: []name{{"Game 2 - First Subtitle"}, {"Game 2: First Subtitle"}}},
		{ID: "2", Names: []name{{"Game 2 : Second Subtitle"}}},
		{ID: "3", Names: []name{{"Other : Subtitle"}}},
	}
	for term, want := range map[string]int{"Game 2": -1, "Game II": -1, "Other": 2, "Game": -1, "": -1} {
		if got := subtitledMatch(term, games); got != want {
			t.Errorf("%q: got %d, want %d", term, got, want)
		}
	}
	if got := subtitledMatch("Game 2", games[:1]); got != 0 {
		t.Errorf("got %d, want the game with two names", got)
	}
}

func TestStatusErrors(t *testing.T) {
	for _, test := range []struct {
		status int
		body   string
		want   error
	}{
		{http.StatusNotFound, "", errNotFound},
		{http.StatusUnauthorized, "", ErrMembersOnly},
		{http.StatusForbidden, "Erreur de login : Vérifier vos identifiants développeur !", ErrDevCredentials},
		{http.StatusForbidden, "Erreur de login : Vérifier les identifiants utilisateurs !", ErrUserCredentials},
		{http.StatusLocked, "", ErrClosed},
		{http.StatusUpgradeRequired, "", ErrBlacklisted},
		{http.StatusTooManyRequests, "", ErrThreads},
		{430, "", ErrQuota},
		{431, "", ErrTooManyUnknown},
	} {
		if got := statusError(test.status, []byte(test.body)); !errors.Is(got, test.want) {
			t.Errorf("%d: got %v, want %v", test.status, got, test.want)
		}
	}
	if got := statusError(http.StatusInternalServerError, nil); got == nil || fatal(got) {
		t.Errorf("got %v", got)
	}
}

func TestRequestErrorsHoldNoCredentials(t *testing.T) {
	client := NewClient(nil, Credentials{DevID: testDevID, DevPassword: testDevPassword, User: testUser, Password: testPassword})
	client.BaseURL = "http://127.0.0.1:1/api2"
	_, err := client.request("jeuInfos.php", url.Values{})
	if err == nil {
		t.Fatal("expected an error")
	}
	for _, secret := range []string{testDevID, testDevPassword, testUser, testPassword} {
		if strings.Contains(err.Error(), secret) {
			t.Errorf("credentials in %q", err)
		}
	}
}

func TestCheckAccount(t *testing.T) {
	t.Run("without an account", func(t *testing.T) {
		client, api := newTestClient(t, map[string]http.HandlerFunc{})
		if err := client.CheckAccount(); err != nil || api.count("ssuserInfos.php") != 0 {
			t.Errorf("got %v, %d requests", err, api.count("ssuserInfos.php"))
		}
	})

	t.Run("rejected account", func(t *testing.T) {
		client, api := newTestClient(t, map[string]http.HandlerFunc{
			"ssuserInfos.php": status(http.StatusForbidden, "Erreur de login : Vérifier les identifiants utilisateurs !"),
			"jeuInfos.php":    serve(fixture(t, "jeuInfos.json")),
		})
		client.credentials.User, client.credentials.Password = testUser, testPassword
		if err := client.CheckAccount(); err != nil || !client.AccountRejected {
			t.Fatalf("got %v, rejected %t", err, client.AccountRejected)
		}
		if query := api.last("ssuserInfos.php"); query.Get("ssid") != testUser || query.Get("sspassword") != testPassword {
			t.Errorf("the account was not sent: %v", query)
		}
		if _, err := client.Lookup(writeRom(t, "Advance Wars (USA).gba", "rom")); err != nil {
			t.Fatal(err)
		}
		if query := api.last("jeuInfos.php"); query.Has("ssid") || query.Has("sspassword") {
			t.Errorf("the rejected account was sent again: %v", query)
		}
	})

	t.Run("accepted account", func(t *testing.T) {
		client, _ := newTestClient(t, map[string]http.HandlerFunc{
			"ssuserInfos.php": serve([]byte(`{"response": {"ssuser": {"id": "user", "maxthreads": "3", "requeststoday": "5", "maxrequestsperday": "20000"}}}`)),
		})
		client.credentials.User, client.credentials.Password = testUser, testPassword
		if err := client.CheckAccount(); err != nil || client.AccountRejected || client.workers() != 3 {
			t.Errorf("got %v, rejected %t, %d workers", err, client.AccountRejected, client.workers())
		}
	})
}

// countingHandler serves a game while recording the most lookups served at once.
type countingHandler struct {
	mu      sync.Mutex
	active  int
	highest int
	body    []byte
}

func (h *countingHandler) ServeHTTP(w http.ResponseWriter, _ *http.Request) {
	h.mu.Lock()
	h.active++
	h.highest = max(h.highest, h.active)
	h.mu.Unlock()
	time.Sleep(20 * time.Millisecond)
	h.mu.Lock()
	h.active--
	h.mu.Unlock()
	w.Write(h.body)
}

func romsToLookUp(t *testing.T, count int) []Rom {
	var roms []Rom
	for i := range count {
		roms = append(roms, writeRom(t, fmt.Sprintf("Game %d (USA).gba", i), fmt.Sprint(i)))
	}
	return roms
}

func TestLookupAllRunsUpToTheAllowedLookups(t *testing.T) {
	for threads, want := range map[string]int{"1": 1, "3": 3, "10": maxWorkers} {
		body := bytes.Replace(fixture(t, "jeuInfos.json"), []byte(`"maxthreads": "1"`), []byte(`"maxthreads": "`+threads+`"`), 1)
		handler := &countingHandler{body: body}
		client, _ := newTestClient(t, map[string]http.HandlerFunc{"jeuInfos.php": handler.ServeHTTP})

		games, err := client.LookupAll(romsToLookUp(t, 12))
		if err != nil || len(games) != 12 {
			t.Fatalf("got %d games, %v", len(games), err)
		}
		if handler.highest != want {
			t.Errorf("maxthreads %s: ran %d lookups at once, want %d", threads, handler.highest, want)
		}
	}
}

func TestLookupAllRetriesOneAtATimeAfterTooManyLookups(t *testing.T) {
	body := bytes.Replace(fixture(t, "jeuInfos.json"), []byte(`"maxthreads": "1"`), []byte(`"maxthreads": "4"`), 1)
	var mu sync.Mutex
	limited := false
	client, api := newTestClient(t, map[string]http.HandlerFunc{"jeuInfos.php": func(w http.ResponseWriter, r *http.Request) {
		mu.Lock()
		first := !limited && r.URL.Query().Get("romnom") == "Game 3 (USA).gba"
		limited = limited || first
		mu.Unlock()
		if first {
			status(http.StatusTooManyRequests, "")(w, r)
			return
		}
		w.Write(body)
	}})

	games, err := client.LookupAll(romsToLookUp(t, 8))
	if err != nil || len(games) != 8 {
		t.Fatalf("got %d games, %v", len(games), err)
	}
	if client.workers() != 1 || api.count("jeuInfos.php") != 9 {
		t.Errorf("%d workers, %d requests", client.workers(), api.count("jeuInfos.php"))
	}
}

func TestLookupAllStopsOnErrorsThatStopEveryLookup(t *testing.T) {
	var mu sync.Mutex
	served := 0
	client, api := newTestClient(t, map[string]http.HandlerFunc{"jeuInfos.php": func(w http.ResponseWriter, r *http.Request) {
		mu.Lock()
		served++
		over := served > 2
		mu.Unlock()
		if over {
			status(430, "quota")(w, r)
			return
		}
		w.Write(fixture(t, "jeuInfos.json"))
	}})

	games, err := client.LookupAll(romsToLookUp(t, 6))
	if !errors.Is(err, ErrQuota) || len(games) != 2 {
		t.Errorf("got %d games, %v", len(games), err)
	}
	if api.count("jeuInfos.php") != 3 {
		t.Errorf("kept looking up roms after the quota was reached: %d requests", api.count("jeuInfos.php"))
	}
}

func TestLookupAllContinuesAfterOtherErrors(t *testing.T) {
	client, _ := newTestClient(t, map[string]http.HandlerFunc{"jeuInfos.php": func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Query().Get("romnom") == "Game 1 (USA).gba" {
			status(http.StatusInternalServerError, "")(w, r)
			return
		}
		w.Write(fixture(t, "jeuInfos.json"))
	}})

	games, err := client.LookupAll(romsToLookUp(t, 3))
	if err == nil || fatal(err) || len(games) != 2 {
		t.Errorf("got %d games, %v", len(games), err)
	}
}

func TestRegionOrder(t *testing.T) {
	for _, test := range []struct {
		rom, preferred string
		want           string
	}{
		{"Game (USA).gba", "", "us,wor,eu,jp,ss"},
		{"Game (Europe) (En,Fr).gba", "", "eu,us,wor,jp,ss"},
		{"Game (Japan, USA).gba", "fr", "jp,us,fr,wor,eu,ss"},
		{"Game (Spain).gba", "", "sp,us,wor,eu,jp,ss"},
		{"Game.gba", "de", "de,us,wor,eu,jp,ss"},
		{"Game.gba", "nowhere", "us,wor,eu,jp,ss"},
	} {
		if got := strings.Join(RegionOrder(test.rom, test.preferred), ","); got != test.want {
			t.Errorf("%s, %s: got %s, want %s", test.rom, test.preferred, got, test.want)
		}
	}
}

func TestMediaURL(t *testing.T) {
	client, _ := newTestClient(t, map[string]http.HandlerFunc{"jeuInfos.php": serve(fixture(t, "jeuInfos.json"))})
	game, err := client.Lookup(writeRom(t, "Advance Wars (USA).gba", "rom"))
	if err != nil {
		t.Fatal(err)
	}

	for _, test := range []struct {
		artType string
		regions []string
		want    string
	}{
		{"boxart", []string{"us", "eu"}, "media=box-2D%28us%29"},
		{"boxart", []string{"eu", "us"}, "media=box-2D%28eu%29"},
		{"snap", []string{"us", "eu"}, "media=ss%28wor%29"},
		{"title", []string{"jp", "fr"}, "media=sstitle%28cn%29"},
		{"mixrbv1", []string{"wor"}, "media=mixrbv1%28wor%29"},
		{"mixrbv2", []string{"eu"}, "media=mixrbv2%28eu%29"},
	} {
		if got := game.MediaURL(test.artType, test.regions); !strings.Contains(got, test.want) {
			t.Errorf("%s %v: got %s, want %s", test.artType, test.regions, got, test.want)
		}
	}

	jpegFirst := &Game{Medias: []Media{
		{Type: "ss", Parent: "jeu", Region: "us", Format: "jpg", URL: "jpg"},
		{Type: "ss", Parent: "jeu", Region: "us", Format: "png", URL: "png"},
		{Type: "ss", Parent: "rom", Region: "eu", Format: "png", URL: "rom"},
	}}
	if got := jpegFirst.MediaURL("snap", []string{"eu", "us"}); got != "png" {
		t.Errorf("got %s, want the png of the game", got)
	}
	if got := jpegFirst.MediaURL("boxart", []string{"us"}); got != "" {
		t.Errorf("got %s for a missing type", got)
	}
}

func TestStripCredentials(t *testing.T) {
	got := stripCredentials("https://neoclone.screenscraper.fr/api2/mediaJeu.php?devid=a&devpassword=b&softname=c&ssid=d&sspassword=e&systemeid=12&jeuid=3782&media=ss(wor)")
	want := "https://neoclone.screenscraper.fr/api2/mediaJeu.php?jeuid=3782&media=ss%28wor%29&systemeid=12"
	if got != want {
		t.Errorf("got %s, want %s", got, want)
	}
}

func TestIsScreenScraperURL(t *testing.T) {
	for rawURL, want := range map[string]bool{
		"https://neoclone.screenscraper.fr/api2/mediaJeu.php?jeuid=1": true,
		"https://screenscraper.fr/image.png":                          true,
		"http://neoclone.screenscraper.fr/api2/mediaJeu.php":          false,
		"https://evilscreenscraper.fr/api2/mediaJeu.php":              false,
		"https://example.com/x.screenscraper.fr/":                     false,
		"https://user@neoclone.screenscraper.fr/":                     false,
		"https://screenscraper.fr.example.com/":                       false,
	} {
		if got := IsScreenScraperURL(rawURL); got != want {
			t.Errorf("%s: got %t", rawURL, got)
		}
	}
}

func encodeImage(t *testing.T, encode func(*bytes.Buffer, image.Image) error) []byte {
	t.Helper()
	picture := image.NewRGBA(image.Rect(0, 0, 4, 4))
	picture.Set(1, 1, color.RGBA{R: 255, A: 255})
	var buffer bytes.Buffer
	if err := encode(&buffer, picture); err != nil {
		t.Fatal(err)
	}
	return buffer.Bytes()
}

func TestFetch(t *testing.T) {
	pngImage := encodeImage(t, func(b *bytes.Buffer, i image.Image) error { return png.Encode(b, i) })
	jpegImage := encodeImage(t, func(b *bytes.Buffer, i image.Image) error { return jpeg.Encode(b, i, nil) })
	client, api := newTestClient(t, map[string]http.HandlerFunc{"mediaJeu.php": func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Query().Get("media") {
		case "ss(wor)":
			w.Write(pngImage)
		case "fanart":
			w.Write(jpegImage)
		default:
			fmt.Fprint(w, "NOMEDIA")
		}
	}})
	client.credentials.User, client.credentials.Password = testUser, testPassword
	output := filepath.Join(t.TempDir(), "image.png")
	mediaURL := client.BaseURL + "/mediaJeu.php?jeuid=3782&media=ss%28wor%29&systemeid=12"

	if err := client.Fetch(mediaURL, output); err != nil {
		t.Fatal(err)
	}
	if content, _ := os.ReadFile(output); !bytes.Equal(content, pngImage) {
		t.Errorf("the png was not saved as is")
	}
	query := api.last("mediaJeu.php")
	for key, want := range map[string]string{"devid": testDevID, "devpassword": testDevPassword, "ssid": testUser, "sspassword": testPassword, "jeuid": "3782"} {
		if query.Get(key) != want {
			t.Errorf("%s = %q, want %q", key, query.Get(key), want)
		}
	}

	if err := client.Fetch(client.BaseURL+"/mediaJeu.php?jeuid=3782&media=fanart", output); err != nil {
		t.Fatal(err)
	}
	content, _ := os.ReadFile(output)
	converted, err := png.Decode(bytes.NewReader(content))
	if err != nil {
		t.Fatalf("the jpeg was not converted: %v", err)
	}
	switch converted.(type) {
	case *image.RGBA, *image.NRGBA:
	default:
		t.Errorf("converted to %T, want 8 bits per channel", converted)
	}

	missing := filepath.Join(t.TempDir(), "missing.png")
	if err := client.Fetch(client.BaseURL+"/mediaJeu.php?jeuid=3782&media=box-2D%28jp%29", missing); !errors.Is(err, ErrNoMedia) {
		t.Errorf("got %v", err)
	}
	if _, err := os.Stat(missing); !errors.Is(err, os.ErrNotExist) {
		t.Errorf("a file was written for a missing image")
	}
}

func TestFetchRefusesOtherURLs(t *testing.T) {
	client, api := newTestClient(t, map[string]http.HandlerFunc{})
	for _, rawURL := range []string{
		"https://example.com/image.png",
		"http://neoclone.screenscraper.fr/api2/mediaJeu.php?jeuid=1",
		client.BaseURL + "/mediaJeu.php?jeuid=1&devid=other",
		client.BaseURL + "/mediaJeu.php?jeuid=1&ssid=other",
	} {
		if err := client.Fetch(rawURL, filepath.Join(t.TempDir(), "image.png")); err == nil {
			t.Errorf("%s was fetched", rawURL)
		}
	}
	if len(api.requests) != 0 {
		t.Errorf("made requests: %v", api.requests)
	}
}

func TestReadCredentials(t *testing.T) {
	directory := t.TempDir()
	for name, content := range map[string]string{DevIDFile: " dev \n", DevPasswordFile: "pass word\n", UserFile: "user"} {
		if err := os.WriteFile(filepath.Join(directory, name), []byte(content), 0o600); err != nil {
			t.Fatal(err)
		}
	}
	want := Credentials{DevID: "dev", DevPassword: "pass word", User: "user"}
	if got := ReadCredentials(directory); got != want {
		t.Errorf("got %+v, want %+v", got, want)
	}
}

func TestSystem(t *testing.T) {
	for _, test := range []struct {
		tag, rom string
		want     int
	}{
		{"GBA", "Game.gba", 12},
		{"GPGX", "Game.gg", 21},
		{"GPGX", "Game.bin", 1},
		{"WSC", "Game.ws", 45},
		{"PS", "Game (USA)", 57},
		{"QUAKE", "pak0.pak", 0},
		{"NOPE", "Game.zip", 0},
	} {
		if _, got := System(test.tag, test.rom); got != test.want {
			t.Errorf("%s %s: got %d, want %d", test.tag, test.rom, got, test.want)
		}
	}
}
