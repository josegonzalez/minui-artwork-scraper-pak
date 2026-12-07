package main

import (
	"bytes"
	"errors"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"testing"

	"github.com/josegonzalez/minui-artwork-scraper-pak/internal/matcher"
	"github.com/josegonzalez/minui-artwork-scraper-pak/internal/source"
)

// runMatcher runs the command with a custom host, returning its exit code, message
// and matches.
func runMatcher(t *testing.T, tag, roms string, handler http.HandlerFunc) (int, string, string) {
	t.Helper()
	return runMatcherWithTagMap(t, tag, "", roms, handler)
}

// runMatcherWithTagMap runs the command like runMatcher, with a tag map file holding
// the given mappings.
func runMatcherWithTagMap(t *testing.T, tag, tagMap, roms string, handler http.HandlerFunc) (int, string, string) {
	t.Helper()
	server := httptest.NewServer(handler)
	defer server.Close()

	directory := t.TempDir()
	path := func(name string) string { return filepath.Join(directory, name) }
	for name, content := range map[string]string{"roms": roms, "hosts": server.URL + "\n", "tag-map.txt": tagMap} {
		if err := os.WriteFile(path(name), []byte(content), 0o644); err != nil {
			t.Fatal(err)
		}
	}

	var stdout, stderr bytes.Buffer
	code := run([]string{
		"-tag", tag, "-type", "boxart", "-roms", path("roms"), "-hosts", path("hosts"),
		"-cache", path("cache"), "-token", path("token"), "-output", path("output"),
		"-tagmap", path("tag-map.txt"),
	}, &stdout, &stderr)

	output, err := os.ReadFile(path("output"))
	if err != nil && !errors.Is(err, os.ErrNotExist) {
		t.Fatal(err)
	}
	return code, stdout.String(), strings.ReplaceAll(string(output), server.URL, "")
}

func serveGame(w http.ResponseWriter, _ *http.Request) {
	fmt.Fprint(w, `<a href="Gunpey%20%28Japan%29.png">Gunpey</a>`)
}

func TestRun(t *testing.T) {
	code, message, output := runMatcher(t, "GBA", "map.txt\nGunpey (Japan).gba\nOther.gba\n", serveGame)
	want := "Gunpey (Japan).gba\t/Nintendo%20-%20Game%20Boy%20Advance/Named_Boxarts/Gunpey%20%28Japan%29.png\n"
	if code != exitSuccess || message != "" || output != want {
		t.Errorf("got %d, %q, %q", code, message, output)
	}
}

func TestRunWithSubfolders(t *testing.T) {
	code, message, output := runMatcher(t, "GBA", "Hacks/map.txt\nHacks/Gunpey (Japan).gba\n", serveGame)
	want := "Hacks/Gunpey (Japan).gba\t/Nintendo%20-%20Game%20Boy%20Advance/Named_Boxarts/Gunpey%20%28Japan%29.png\n"
	if code != exitSuccess || message != "" || output != want {
		t.Errorf("got %d, %q, %q", code, message, output)
	}
}

func TestRunWithDisplayNames(t *testing.T) {
	code, message, output := runMatcher(t, "GBA", "gp.gba\tGunpey\nhidden.gba\t.Gunpey\n", serveGame)
	want := "gp.gba\t/Nintendo%20-%20Game%20Boy%20Advance/Named_Boxarts/Gunpey%20%28Japan%29.png\n"
	if code != exitSuccess || message != "" || output != want {
		t.Errorf("got %d, %q, %q", code, message, output)
	}
}

func TestRunWithoutListings(t *testing.T) {
	code, message, output := runMatcher(t, "GBA", "Gunpey (Japan).gba\n", http.NotFound)
	if code != exitFailure || message != "Unable to fetch the list of artwork\n" || output != "" {
		t.Errorf("got %d, %q, %q", code, message, output)
	}
}

func TestRunIncomplete(t *testing.T) {
	code, _, output := runMatcher(t, "WSC", "Gunpey (Japan).ws\n", func(w http.ResponseWriter, r *http.Request) {
		if strings.Contains(r.URL.Path, "Color") {
			http.NotFound(w, r)
			return
		}
		serveGame(w, r)
	})
	if code != exitIncomplete || !strings.HasPrefix(output, "Gunpey (Japan).ws\t") {
		t.Errorf("got %d, %q", code, output)
	}
}

func TestRunUnsupportedTag(t *testing.T) {
	code, message, output := runMatcher(t, "NOPE", "Game.zip\n", serveGame)
	if code != exitSuccess || message != "" || output != "" {
		t.Errorf("got %d, %q, %q", code, message, output)
	}
}

func TestRunWithMappedTag(t *testing.T) {
	tagMap := "# custom emulators\nMYGBA\tGBA\nOTHER\tNOPE\n"
	code, message, output := runMatcherWithTagMap(t, "MYGBA", tagMap, "Gunpey (Japan).gba\n", serveGame)
	want := "Gunpey (Japan).gba\t/Nintendo%20-%20Game%20Boy%20Advance/Named_Boxarts/Gunpey%20%28Japan%29.png\n"
	if code != exitSuccess || message != "" || output != want {
		t.Errorf("got %d, %q, %q", code, message, output)
	}
}

func TestRunWithMappedKnownTag(t *testing.T) {
	// a mapping replaces the systems of a known tag
	code, message, output := runMatcherWithTagMap(t, "GB", "GB\tGBA\n", "Gunpey (Japan).gba\n", serveGame)
	want := "Gunpey (Japan).gba\t/Nintendo%20-%20Game%20Boy%20Advance/Named_Boxarts/Gunpey%20%28Japan%29.png\n"
	if code != exitSuccess || message != "" || output != want {
		t.Errorf("got %d, %q, %q", code, message, output)
	}
}

func TestRunTags(t *testing.T) {
	var stdout, stderr bytes.Buffer
	if code := run([]string{"-tags"}, &stdout, &stderr); code != exitSuccess {
		t.Fatalf("got %d: %s", code, stderr.String())
	}
	lines := strings.Split(strings.TrimSuffix(stdout.String(), "\n"), "\n")
	if len(lines) != len(matcher.KnownTags()) {
		t.Errorf("got %d tags, want %d", len(lines), len(matcher.KnownTags()))
	}
	for _, want := range []string{"GBA\tNintendo - Game Boy Advance", "SGB\tNintendo - Game Boy, Nintendo - Game Boy Color"} {
		if !slices.Contains(lines, want) {
			t.Errorf("missing %q in %q", want, stdout.String())
		}
	}
}

func TestRunResolve(t *testing.T) {
	tagMap := filepath.Join(t.TempDir(), "tag-map.txt")
	if err := os.WriteFile(tagMap, []byte("MYGB\tGB\nBROKEN\tNOPE\n"), 0o644); err != nil {
		t.Fatal(err)
	}

	tests := []struct {
		args []string
		code int
		want string
	}{
		{[]string{"-tag", "MYGB", "-tagmap", tagMap}, exitSuccess, "GB\n"},
		{[]string{"-tag", "GBA", "-tagmap", tagMap}, exitSuccess, "GBA\n"},
		{[]string{"-tag", "GBA"}, exitSuccess, "GBA\n"},
		{[]string{"-tag", "OTHER", "-tagmap", tagMap}, exitFailure, "OTHER\n"},
		{[]string{"-tag", "BROKEN", "-tagmap", tagMap}, exitFailure, "BROKEN\n"},
		{[]string{"-tag", "MYGB", "-tagmap", tagMap + ".missing"}, exitFailure, "MYGB\n"},
	}
	for _, test := range tests {
		var stdout, stderr bytes.Buffer
		code := run(append([]string{"-resolve"}, test.args...), &stdout, &stderr)
		if code != test.code || stdout.String() != test.want {
			t.Errorf("%v: got %d, %q", test.args, code, stdout.String())
		}
	}
}

func TestRunUsage(t *testing.T) {
	var output bytes.Buffer
	if code := run([]string{"-type", "poster"}, &output, &output); code != exitUsage {
		t.Errorf("got %d", code)
	}
}

func TestFailureMessage(t *testing.T) {
	for want, err := range map[string]error{
		"Secure connection failed, check the date and time":  fmt.Errorf("github: %w", source.ErrClock),
		"GitHub request limit reached, try again in an hour": errors.Join(source.ErrClock, source.ErrRateLimit),
		"Unable to fetch the list of artwork":                errors.New("timeout"),
	} {
		if got := failureMessage(err); got != want {
			t.Errorf("got %q, want %q", got, want)
		}
	}
}
