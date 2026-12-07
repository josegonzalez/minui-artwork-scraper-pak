package main

import (
	"bytes"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/tls"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/pem"
	"errors"
	"fmt"
	"io"
	"log"
	"math/big"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/josegonzalez/minui-artwork-scraper-pak/internal/screenscraper"
)

func screenScraperFixture(t *testing.T, name string) []byte {
	t.Helper()
	content, err := os.ReadFile(filepath.Join("..", "..", "internal", "screenscraper", "testdata", name))
	if err != nil {
		t.Fatal(err)
	}
	return content
}

// screenScraperRun describes a run of the command against a fake ScreenScraper.
type screenScraperRun struct {
	tag         string
	tagMap      string
	artType     string
	roms        map[string]string
	credentials map[string]string
	handler     http.HandlerFunc
}

// runScreenScraper runs the command with the ScreenScraper source, returning its exit
// code, message, matches and the endpoints that were called.
func runScreenScraper(t *testing.T, test screenScraperRun) (int, string, string, []string) {
	t.Helper()
	var endpoints []string
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		endpoints = append(endpoints, filepath.Base(r.URL.Path))
		test.handler(w, r)
	}))
	defer server.Close()
	previous := screenScraperURL
	screenScraperURL = server.URL + "/api2"
	defer func() { screenScraperURL = previous }()

	directory := t.TempDir()
	path := func(name string) string { return filepath.Join(directory, name) }
	var list strings.Builder
	for rom, content := range test.roms {
		if err := os.MkdirAll(filepath.Dir(path("roms/"+rom)), 0o755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(path("roms/"+rom), []byte(content), 0o644); err != nil {
			t.Fatal(err)
		}
		list.WriteString(rom + "\n")
	}
	if err := os.WriteFile(path("roms.txt"), []byte(list.String()), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.MkdirAll(path("settings"), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path("settings/tag-map.txt"), []byte(test.tagMap), 0o644); err != nil {
		t.Fatal(err)
	}
	for name, content := range test.credentials {
		if err := os.WriteFile(path("settings/"+name), []byte(content), 0o600); err != nil {
			t.Fatal(err)
		}
	}

	artType := test.artType
	if artType == "" {
		artType = "boxart"
	}
	var stdout, stderr bytes.Buffer
	code := run([]string{
		"-source", "screenscraper", "-tag", test.tag, "-type", artType, "-roms", path("roms.txt"),
		"-romdir", path("roms"), "-credentials", path("settings"), "-cache", path("cache"), "-output", path("output"),
		"-tagmap", path("settings/tag-map.txt"),
	}, &stdout, &stderr)

	output, err := os.ReadFile(path("output"))
	if err != nil && !errors.Is(err, os.ErrNotExist) {
		t.Fatal(err)
	}
	if strings.Contains(stderr.String(), "secret") {
		t.Errorf("a credential was logged: %s", stderr.String())
	}
	return code, stdout.String(), string(output), endpoints
}

var devCredentials = map[string]string{
	screenscraper.DevIDFile:       "dev-secret\n",
	screenscraper.DevPasswordFile: "dev-password-secret\n",
}

func withAccount() map[string]string {
	credentials := map[string]string{
		screenscraper.UserFile:     "user-secret",
		screenscraper.PasswordFile: "password-secret",
	}
	for name, content := range devCredentials {
		credentials[name] = content
	}
	return credentials
}

func TestRunScreenScraper(t *testing.T) {
	game := screenScraperFixture(t, "jeuInfos.json")
	code, message, output, endpoints := runScreenScraper(t, screenScraperRun{
		tag:         "GBA",
		roms:        map[string]string{"Advance Wars (USA).gba": "rom"},
		credentials: devCredentials,
		handler:     func(w http.ResponseWriter, _ *http.Request) { w.Write(game) },
	})
	want := "Advance Wars (USA).gba\thttps://neoclone.screenscraper.fr/api2/mediaJeu.php?jeuid=3782&media=box-2D%28us%29&systemeid=12\n"
	if code != exitSuccess || message != "" || output != want {
		t.Errorf("got %d, %q, %q", code, message, output)
	}
	if strings.Join(endpoints, ",") != "jeuInfos.php" {
		t.Errorf("called %v without an account", endpoints)
	}
}

func TestRunScreenScraperMix(t *testing.T) {
	game := screenScraperFixture(t, "jeuInfos.json")
	code, _, output, _ := runScreenScraper(t, screenScraperRun{
		tag:         "GBA",
		artType:     "mixrbv1",
		roms:        map[string]string{"Hacks/Advance Wars (Europe).gba": "rom"},
		credentials: devCredentials,
		handler:     func(w http.ResponseWriter, _ *http.Request) { w.Write(game) },
	})
	if code != exitSuccess || !strings.HasPrefix(output, "Hacks/Advance Wars (Europe).gba\t") || !strings.Contains(output, "media=mixrbv1%28eu%29") {
		t.Errorf("got %d, %q", code, output)
	}
}

func TestRunScreenScraperWithoutDevCredentials(t *testing.T) {
	code, message, output, endpoints := runScreenScraper(t, screenScraperRun{
		tag:         "GBA",
		roms:        map[string]string{"Game.gba": "rom"},
		credentials: map[string]string{screenscraper.DevIDFile: "dev-secret"},
		handler:     http.NotFound,
	})
	if code != exitFailure || message != "Set the ScreenScraper developer id and password in Settings\n" || output != "" || len(endpoints) != 0 {
		t.Errorf("got %d, %q, %q, %v", code, message, output, endpoints)
	}
}

func TestRunScreenScraperWithoutSystem(t *testing.T) {
	code, message, _, _ := runScreenScraper(t, screenScraperRun{
		tag:         "QUAKE",
		roms:        map[string]string{"pak0.pak": "rom"},
		credentials: devCredentials,
		handler:     http.NotFound,
	})
	if code != exitFailure || message != "ScreenScraper has no system for QUAKE\n" {
		t.Errorf("got %d, %q", code, message)
	}
}

func TestRunScreenScraperWithMappedTag(t *testing.T) {
	game := screenScraperFixture(t, "jeuInfos.json")
	code, message, output, _ := runScreenScraper(t, screenScraperRun{
		tag:         "MYGBA",
		tagMap:      "MYGBA\tGBA\n",
		roms:        map[string]string{"Advance Wars (USA).gba": "rom"},
		credentials: devCredentials,
		handler:     func(w http.ResponseWriter, _ *http.Request) { w.Write(game) },
	})
	want := "Advance Wars (USA).gba\thttps://neoclone.screenscraper.fr/api2/mediaJeu.php?jeuid=3782&media=box-2D%28us%29&systemeid=12\n"
	if code != exitSuccess || message != "" || output != want {
		t.Errorf("got %d, %q, %q", code, message, output)
	}
}

func TestRunScreenScraperWithoutSystemForMappedTag(t *testing.T) {
	code, message, _, _ := runScreenScraper(t, screenScraperRun{
		tag:         "MYQUAKE",
		tagMap:      "MYQUAKE\tQUAKE\n",
		roms:        map[string]string{"pak0.pak": "rom"},
		credentials: devCredentials,
		handler:     http.NotFound,
	})
	if code != exitFailure || message != "ScreenScraper has no system for MYQUAKE\n" {
		t.Errorf("got %d, %q", code, message)
	}
}

func TestRunScreenScraperQuotaBeforeAnyMatch(t *testing.T) {
	code, message, output, _ := runScreenScraper(t, screenScraperRun{
		tag:         "GBA",
		roms:        map[string]string{"Advance Wars (USA).gba": "rom"},
		credentials: devCredentials,
		handler: func(w http.ResponseWriter, _ *http.Request) {
			w.WriteHeader(430)
		},
	})
	if code != exitFailure || message != "ScreenScraper daily limit reached, try again tomorrow\n" || output != "" {
		t.Errorf("got %d, %q, %q", code, message, output)
	}
}

func TestRunScreenScraperIncomplete(t *testing.T) {
	game := screenScraperFixture(t, "jeuInfos.json")
	code, message, output, _ := runScreenScraper(t, screenScraperRun{
		tag:         "GBA",
		roms:        map[string]string{"Advance Wars (USA).gba": "found", "Broken (USA).gba": "fails"},
		credentials: devCredentials,
		handler: func(w http.ResponseWriter, r *http.Request) {
			if strings.HasPrefix(r.URL.Query().Get("romnom"), "Broken") {
				w.WriteHeader(http.StatusInternalServerError)
				return
			}
			w.Write(game)
		},
	})
	if code != exitIncomplete || message != "Some roms could not be looked up on ScreenScraper\n" || !strings.HasPrefix(output, "Advance Wars (USA).gba\t") {
		t.Errorf("got %d, %q, %q", code, message, output)
	}
}

func TestRunScreenScraperRejectedAccount(t *testing.T) {
	game := screenScraperFixture(t, "jeuInfos.json")
	code, message, output, endpoints := runScreenScraper(t, screenScraperRun{
		tag:         "GBA",
		roms:        map[string]string{"Advance Wars (USA).gba": "rom"},
		credentials: withAccount(),
		handler: func(w http.ResponseWriter, r *http.Request) {
			if strings.HasSuffix(r.URL.Path, "ssuserInfos.php") {
				w.WriteHeader(http.StatusForbidden)
				fmt.Fprint(w, "Erreur de login : Vérifier les identifiants utilisateurs !")
				return
			}
			if r.URL.Query().Has("ssid") {
				t.Errorf("the rejected account was sent")
			}
			w.Write(game)
		},
	})
	if code != exitSuccess || message != "The ScreenScraper account was rejected\n" || output == "" {
		t.Errorf("got %d, %q, %q", code, message, output)
	}
	if strings.Join(endpoints, ",") != "ssuserInfos.php,jeuInfos.php" {
		t.Errorf("called %v", endpoints)
	}
}

func TestRunScreenScraperRejectedDevCredentials(t *testing.T) {
	code, message, output, _ := runScreenScraper(t, screenScraperRun{
		tag:         "GBA",
		roms:        map[string]string{"Advance Wars (USA).gba": "rom"},
		credentials: devCredentials,
		handler: func(w http.ResponseWriter, _ *http.Request) {
			w.WriteHeader(http.StatusForbidden)
			fmt.Fprint(w, "Erreur de login : Vérifier vos identifiants développeur !")
		},
	})
	if code != exitFailure || message != "The ScreenScraper developer credentials were rejected\n" || output != "" {
		t.Errorf("got %d, %q, %q", code, message, output)
	}
}

func TestRunRejectsScreenScraperTypesForLibretro(t *testing.T) {
	var output bytes.Buffer
	if code := run([]string{"-type", "mixrbv2"}, &output, &output); code != exitUsage {
		t.Errorf("got %d", code)
	}
	if code := run([]string{"-source", "elsewhere"}, &output, &output); code != exitUsage {
		t.Errorf("got %d", code)
	}
	if code := run([]string{"-source", "screenscraper", "-type", "poster"}, &output, &output); code != exitUsage {
		t.Errorf("got %d", code)
	}
}

// runFetch runs the command to download an image, returning its exit code.
func runFetch(t *testing.T, baseURL, mediaURL, caFile string, credentials map[string]string) (int, string) {
	t.Helper()
	previous := screenScraperURL
	screenScraperURL = baseURL
	defer func() { screenScraperURL = previous }()

	directory := t.TempDir()
	for name, content := range credentials {
		if err := os.WriteFile(filepath.Join(directory, name), []byte(content), 0o600); err != nil {
			t.Fatal(err)
		}
	}
	output := filepath.Join(directory, "image.png")
	var stdout, stderr bytes.Buffer
	code := run([]string{"-fetch", mediaURL, "-output", output, "-credentials", directory, "-cacert", caFile}, &stdout, &stderr)
	if strings.Contains(stderr.String(), "secret") {
		t.Errorf("a credential was logged: %s", stderr.String())
	}
	content, _ := os.ReadFile(output)
	return code, string(content)
}

func TestFetch(t *testing.T) {
	image := screenScraperFixture(t, "media.png")
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Query().Get("devid") != "dev-secret" {
			t.Errorf("the credentials were not added")
		}
		if r.URL.Query().Get("media") == "ss(wor)" {
			w.Write(image)
			return
		}
		fmt.Fprint(w, "NOMEDIA")
	}))
	defer server.Close()
	baseURL := server.URL + "/api2"

	if code, content := runFetch(t, baseURL, baseURL+"/mediaJeu.php?jeuid=1&media=ss%28wor%29", "", devCredentials); code != exitSuccess || content != string(image) {
		t.Errorf("got %d, %d bytes", code, len(content))
	}
	if code, content := runFetch(t, baseURL, baseURL+"/mediaJeu.php?jeuid=1&media=box-2D%28jp%29", "", devCredentials); code != exitFailure || content != "" {
		t.Errorf("got %d, %q", code, content)
	}
	if code, _ := runFetch(t, baseURL, baseURL+"/mediaJeu.php?jeuid=1&media=ss%28wor%29", "", nil); code != exitFailure {
		t.Errorf("got %d without credentials", code)
	}
}

// expiredCertificate returns a certificate for 127.0.0.1 that expired yesterday, and
// a file trusting it.
func expiredCertificate(t *testing.T) (tls.Certificate, string) {
	t.Helper()
	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	template := &x509.Certificate{
		SerialNumber:          big.NewInt(1),
		Subject:               pkix.Name{CommonName: "expired"},
		NotBefore:             time.Now().Add(-48 * time.Hour),
		NotAfter:              time.Now().Add(-24 * time.Hour),
		IPAddresses:           []net.IP{net.ParseIP("127.0.0.1")},
		KeyUsage:              x509.KeyUsageDigitalSignature | x509.KeyUsageCertSign,
		ExtKeyUsage:           []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth},
		BasicConstraintsValid: true,
		IsCA:                  true,
	}
	der, err := x509.CreateCertificate(rand.Reader, template, template, &key.PublicKey, key)
	if err != nil {
		t.Fatal(err)
	}

	caFile := filepath.Join(t.TempDir(), "ca.pem")
	if err := os.WriteFile(caFile, pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: der}), 0o644); err != nil {
		t.Fatal(err)
	}
	return tls.Certificate{Certificate: [][]byte{der}, PrivateKey: key}, caFile
}

func TestFetchWithWrongClock(t *testing.T) {
	certificate, caFile := expiredCertificate(t)
	server := httptest.NewUnstartedServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		w.Write(screenScraperFixture(t, "media.png"))
	}))
	server.TLS = &tls.Config{Certificates: []tls.Certificate{certificate}}
	// the failed handshake would otherwise be logged to the output of the command
	server.Config.ErrorLog = log.New(io.Discard, "", 0)
	server.StartTLS()
	defer server.Close()

	baseURL := server.URL + "/api2"
	if code, _ := runFetch(t, baseURL, baseURL+"/mediaJeu.php?jeuid=1", caFile, devCredentials); code != exitCertificate {
		t.Errorf("got %d, want %d", code, exitCertificate)
	}
}
