package source

import (
	"crypto/tls"
	"crypto/x509"
	"errors"
	"fmt"
	"io"
	"log"
	"maps"
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"testing"
	"time"
)

const (
	system     = "Nintendo - Game Boy Advance"
	folder     = "Named_Boxarts"
	treePath   = "/repos/libretro-thumbnails/Nintendo_-_Game_Boy_Advance/git/trees/HEAD:Named_Boxarts"
	githubGame = GitHubHost + "/Nintendo_-_Game_Boy_Advance/HEAD/Named_Boxarts/Advance%20Wars%20%28USA%29.png"
)

func TestMain(m *testing.M) {
	log.SetOutput(io.Discard)
	os.Exit(m.Run())
}

// upstream is a server standing in for a custom host, the GitHub API and the dat.
type upstream struct {
	*httptest.Server
	requests []*http.Request
	// responses maps paths to handlers. Other paths are not found.
	responses map[string]http.HandlerFunc
}

func newUpstream(t *testing.T) (*upstream, *Client) {
	t.Helper()
	u := &upstream{responses: map[string]http.HandlerFunc{}}
	u.Server = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		u.requests = append(u.requests, r)
		if respond := u.responses[r.URL.Path]; respond != nil {
			respond(w, r)
			return
		}
		http.NotFound(w, r)
	}))
	t.Cleanup(u.Close)

	client := NewClient(nil)
	client.CacheDir = t.TempDir()
	client.githubAPI = u.URL
	client.datURL = u.URL + "/dat"
	return u, client
}

func text(body string) http.HandlerFunc {
	return func(w http.ResponseWriter, _ *http.Request) { fmt.Fprint(w, body) }
}

func status(code int) http.HandlerFunc {
	return func(w http.ResponseWriter, _ *http.Request) { w.WriteHeader(code) }
}

func tree(entries ...string) http.HandlerFunc {
	return text(`{"tree": [` + strings.Join(entries, ",") + `]}`)
}

func image(path string) string {
	return fmt.Sprintf(`{"path": %q, "type": "blob", "mode": "100644", "sha": "image"}`, path)
}

func symlink(path, target string) string {
	return fmt.Sprintf(`{"path": %q, "type": "blob", "mode": "120000", "sha": %q}`, path, gitBlobSHA(target))
}

func checkList(t *testing.T, client *Client, want map[string]string) {
	t.Helper()
	listing, err := client.List(system, folder)
	if err != nil {
		t.Fatal(err)
	}
	if !maps.Equal(listing.URLs, want) {
		t.Errorf("got %q, want %q", listing.URLs, want)
	}
}

func TestListDirectory(t *testing.T) {
	u, client := newUpstream(t)
	client.Hosts = []string{u.URL + "/thumbnails"}
	u.responses["/thumbnails/"+system+"/"+folder+"/"] = text(`<a href="../">../</a>
		<a class="file" href="Advance%20Wars%20%28USA%29.png?size=1">Advance Wars</a>
		<A HREF='/elsewhere/Tom%20&amp;%20Jerry.png'>Tom</A>
		<a href="readme.txt">readme</a>`)

	base := u.URL + "/thumbnails/Nintendo%20-%20Game%20Boy%20Advance/Named_Boxarts/"
	checkList(t, client, map[string]string{
		"Advance Wars (USA)": base + "Advance%20Wars%20%28USA%29.png",
		"Tom & Jerry":        base + "Tom%20%26%20Jerry.png",
	})
}

func TestListGitHub(t *testing.T) {
	u, client := newUpstream(t)
	client.Hosts = []string{GitHubHost}
	u.responses[treePath] = tree(
		`{"path": "notes.txt", "type": "blob"}`,
		image("Advance Wars (USA).png"),
		symlink("Advance Wars (USA) (Rev 1).png", "Advance Wars (USA).png"),
		symlink("Advance Wars (USA) (Rev 2).png", "Advance Wars (USA) (Rev 1).png"),
		symlink("Elsewhere.png", "../Named_Snaps/Elsewhere.png"),
		symlink("Loop A.png", "Loop B.png"),
		symlink("Loop B.png", "Loop A.png"),
	)

	checkList(t, client, map[string]string{
		"Advance Wars (USA)":         githubGame,
		"Advance Wars (USA) (Rev 1)": githubGame,
		"Advance Wars (USA) (Rev 2)": githubGame,
	})
}

func TestGitBlobSHA(t *testing.T) {
	// the sha of a symlink to this file in the super nintendo repository
	if got := gitBlobSHA("Mega Man X (USA).png"); got != "1872585ccb97b05fa5fcf998d1c096f2c40923a9" {
		t.Errorf("got %s", got)
	}
}

func TestListUsesFirstHostWithImages(t *testing.T) {
	u, client := newUpstream(t)
	client.Hosts = []string{u.URL + "/empty", GitHubHost}
	u.responses["/empty/"+system+"/"+folder+"/"] = text("no links")
	u.responses[treePath] = tree(image("Advance Wars (USA).png"))
	checkList(t, client, map[string]string{"Advance Wars (USA)": githubGame})
}

func TestListCache(t *testing.T) {
	u, client := newUpstream(t)
	client.Hosts = []string{GitHubHost}
	u.responses[treePath] = tree(image("Advance Wars (USA).png"))
	want := map[string]string{"Advance Wars (USA)": githubGame}

	checkList(t, client, want)
	checkList(t, client, want)
	if len(u.requests) != 1 {
		t.Errorf("a fresh listing was fetched again: %d requests", len(u.requests))
	}

	for _, age := range []time.Duration{48 * time.Hour, -48 * time.Hour} {
		modified := time.Now().Add(-age)
		if err := os.Chtimes(client.cachePath(GitHubHost, system, folder), modified, modified); err != nil {
			t.Fatal(err)
		}
		count := len(u.requests)
		checkList(t, client, want)
		if len(u.requests) != count+1 {
			t.Errorf("a listing with an age of %s was not fetched again", age)
		}
	}

	// an old listing is used when every host fails
	old := time.Now().Add(-48 * time.Hour)
	if err := os.Chtimes(client.cachePath(GitHubHost, system, folder), old, old); err != nil {
		t.Fatal(err)
	}
	u.responses[treePath] = status(http.StatusBadGateway)
	checkList(t, client, want)
}

func TestListMissingFolder(t *testing.T) {
	u, client := newUpstream(t)
	client.Hosts = []string{GitHubHost}
	if listing, err := client.List(system, folder); listing != nil || err != nil {
		t.Errorf("a folder missing on github is not an error: got %v, %v", listing, err)
	}

	// a custom host may not list its images
	client.Hosts = []string{u.URL}
	if _, err := client.List(system, folder); err == nil {
		t.Error("a custom host without a listing is an error")
	}
}

func TestListSkipsUnreachableServers(t *testing.T) {
	u, client := newUpstream(t)
	client.Hosts = []string{u.URL}
	u.Close()
	if _, err := client.List(system, folder); err == nil {
		t.Fatal("expected an error")
	}
	if len(client.unavailable) != 1 {
		t.Error("the server is not skipped")
	}
}

func TestToken(t *testing.T) {
	u, client := newUpstream(t)
	client.Token = "secret"
	client.Hosts = []string{u.URL + "/custom", GitHubHost}
	u.responses[treePath] = func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("Authorization") != "" {
			w.WriteHeader(http.StatusUnauthorized)
			return
		}
		tree(image("Advance Wars (USA).png"))(w, r)
	}

	checkList(t, client, map[string]string{"Advance Wars (USA)": githubGame})
	if !client.TokenRejected {
		t.Error("the token was not reported as rejected")
	}

	want := []string{"", "Bearer secret", ""}
	for index, request := range u.requests {
		if got := request.Header.Get("Authorization"); got != want[index] {
			t.Errorf("request %d to %s sent %q", index, request.URL, got)
		}
	}
}

func TestRateLimit(t *testing.T) {
	u, client := newUpstream(t)
	client.Hosts = []string{GitHubHost}
	u.responses[treePath] = func(w http.ResponseWriter, _ *http.Request) {
		w.Header().Set("X-RateLimit-Remaining", "0")
		w.WriteHeader(http.StatusForbidden)
	}
	for range 2 {
		if _, err := client.List(system, folder); !errors.Is(err, ErrRateLimit) {
			t.Errorf("got %v", err)
		}
	}
	if len(u.requests) != 1 {
		t.Errorf("github was asked again after reaching the limit: %d requests", len(u.requests))
	}
}

func TestExpiredCertificate(t *testing.T) {
	server := httptest.NewTLSServer(status(http.StatusOK))
	defer server.Close()
	roots := x509.NewCertPool()
	roots.AddCert(server.Certificate())

	newClient := func() *Client {
		client := NewClient(roots)
		client.CacheDir = t.TempDir()
		client.http.Transport.(*http.Transport).TLSClientConfig = &tls.Config{
			RootCAs: roots,
			Time:    func() time.Time { return time.Date(1960, 1, 1, 0, 0, 0, 0, time.UTC) },
		}
		return client
	}

	client := newClient()
	client.githubAPI = server.URL
	client.Hosts = []string{GitHubHost}
	if _, err := client.List(system, folder); !errors.Is(err, ErrClock) {
		t.Errorf("got %v, want a clock error", err)
	}

	// the certificate of a custom host may really be expired
	client = newClient()
	client.Hosts = []string{server.URL}
	if _, err := client.List(system, folder); err == nil || errors.Is(err, ErrClock) {
		t.Errorf("got %v, want another error", err)
	}
}

func TestArcadeTitles(t *testing.T) {
	u, client := newUpstream(t)
	if _, err := client.ArcadeTitles(); err == nil {
		t.Error("expected an error")
	}

	u.responses["/dat"] = text(`clrmamepro (
	name "FBNeo - Arcade Games"
)

game (
	name "'88 Games"
	releaseyear "1988"
	rom ( name 88games.zip size 758474 crc C1544E79 )
)

game (
	name "The \"Quoted\" Game"
	rom ( name quoted.zip size 1 crc 00000000 )
)
`)
	want := map[string]string{"88games": "'88 Games", "quoted": `The "Quoted" Game`}
	for range 2 {
		titles, err := client.ArcadeTitles()
		if err != nil {
			t.Fatal(err)
		}
		if !maps.Equal(titles, want) {
			t.Errorf("got %q, want %q", titles, want)
		}
	}
	if len(u.requests) != 2 {
		t.Errorf("the titles were not cached: %d requests", len(u.requests))
	}
}
