package source

import (
	"crypto/sha1"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"html"
	"log"
	"net/url"
	"regexp"
	"strings"

	"github.com/josegonzalez/minui-artwork-scraper-pak/internal/matcher"
)

// gitSymlinkMode is the git tree mode of a symlink. GitHub serves a symlink's
// contents, which is only the name of the file it points to.
const gitSymlinkMode = "120000"

var linkHref = regexp.MustCompile(`(?is)<a\s[^>]*?href\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+))`)

// List returns the thumbnails of a system from the first host that lists any. The
// folder is the thumbnail folder, such as Named_Boxarts.
//
// When every host fails, an older cached listing is used. The listing is nil without
// an error when a built-in host does not have the folder.
func (c *Client) List(system, folder string) (*matcher.Listing, error) {
	var errs []error
	missing := false
	for _, host := range c.Hosts {
		path := c.cachePath(host, system, folder)
		if listing := readCache(path, false); listing != nil {
			return listing, nil
		}

		list := c.listDirectory
		if host == GitHubHost {
			list = c.listGitHub
		}
		listing, err := list(host, system, folder)
		if err == nil {
			writeCache(path, listing)
			return listing, nil
		}

		log.Printf("unable to list %s on %s: %v", system, host, err)
		errs = append(errs, err)
		// a custom host may serve images without listing them, so only the
		// built-in hosts can tell that there are none
		if errors.Is(err, errNotFound) && (host == GitHubHost || host == LibretroHost) {
			missing = true
		}
	}

	for _, host := range c.Hosts {
		if listing := readCache(c.cachePath(host, system, folder), true); listing != nil {
			return listing, nil
		}
	}
	if missing {
		return nil, nil
	}
	return nil, errors.Join(errs...)
}

// listDirectory lists the images linked from a directory listing.
func (c *Client) listDirectory(host, system, folder string) (*matcher.Listing, error) {
	baseURL := fmt.Sprintf("%s/%s/%s/", host, quote(system), quote(folder))
	body, err := c.get(baseURL, "")
	if err != nil {
		return nil, err
	}

	listing := &matcher.Listing{}
	for _, link := range linkHref.FindAllStringSubmatch(string(body), -1) {
		href, _, _ := strings.Cut(html.UnescapeString(link[1]+link[2]+link[3]), "?")
		filename, err := url.PathUnescape(href[strings.LastIndexByte(href, '/')+1:])
		if err != nil {
			continue
		}
		if name, isImage := strings.CutSuffix(filename, ".png"); isImage {
			listing.Add(name, baseURL+quote(filename))
		}
	}

	if len(listing.Names) == 0 {
		return nil, fmt.Errorf("%s did not list any images", baseURL)
	}
	return listing, nil
}

type treeEntry struct {
	Path string `json:"path"`
	Mode string `json:"mode"`
	Type string `json:"type"`
	SHA  string `json:"sha"`
}

// listGitHub lists the images in a libretro-thumbnails GitHub repository.
func (c *Client) listGitHub(host, system, folder string) (*matcher.Listing, error) {
	repository := quote(strings.ReplaceAll(system, " ", "_"))
	body, err := c.getGitHub(fmt.Sprintf("%s/repos/libretro-thumbnails/%s/git/trees/HEAD:%s", c.githubAPI, repository, folder))
	if err != nil {
		return nil, err
	}

	var tree struct {
		Entries   []treeEntry `json:"tree"`
		Truncated bool        `json:"truncated"`
	}
	if err := json.Unmarshal(body, &tree); err != nil {
		return nil, err
	}
	if tree.Truncated {
		log.Printf("the github listing of %s is truncated", system)
	}

	var images []treeEntry
	for _, entry := range tree.Entries {
		if entry.Type == "blob" && strings.HasSuffix(entry.Path, ".png") {
			images = append(images, entry)
		}
	}

	listing := &matcher.Listing{}
	targets := resolveSymlinks(images)
	for _, image := range images {
		if target := targets[image.Path]; target != "" {
			imageURL := fmt.Sprintf("%s/%s/HEAD/%s/%s", host, repository, folder, quote(target))
			listing.Add(strings.TrimSuffix(image.Path, ".png"), imageURL)
		}
	}

	if len(listing.Names) == 0 {
		return nil, fmt.Errorf("%s/%s does not contain any images", repository, folder)
	}
	return listing, nil
}

// getGitHub fetches a GitHub API url, continuing without the token if it is rejected.
func (c *Client) getGitHub(apiURL string) ([]byte, error) {
	body, err := c.get(apiURL, c.Token)
	if c.Token != "" && errors.Is(err, errUnauthorized) {
		log.Print("github rejected the token, continuing without it")
		c.Token = ""
		c.TokenRejected = true
		return c.get(apiURL, "")
	}
	return body, err
}

// resolveSymlinks returns the file each image in a GitHub listing points to.
//
// A symlink's blob holds the path it points to, so a symlink to a file in the same
// folder has the same sha as a blob holding that file's name, and can be followed
// from the listing alone. Symlinks that point anywhere else, or that loop, are left
// out.
func resolveSymlinks(images []treeEntry) map[string]string {
	pathsBySHA := make(map[string]string, len(images))
	symlinks := map[string]string{}
	for _, image := range images {
		pathsBySHA[gitBlobSHA(image.Path)] = image.Path
		if image.Mode == gitSymlinkMode {
			symlinks[image.Path] = image.SHA
		}
	}

	targets := make(map[string]string, len(images))
	for _, image := range images {
		path := image.Path
		// a chain longer than the number of symlinks is a loop
		for range len(symlinks) {
			sha, isSymlink := symlinks[path]
			if !isSymlink {
				break
			}
			path = pathsBySHA[sha]
		}
		if _, isSymlink := symlinks[path]; path != "" && !isSymlink {
			targets[image.Path] = path
		}
	}
	return targets
}

// gitBlobSHA returns the sha git gives a blob with the given content.
func gitBlobSHA(content string) string {
	sum := sha1.Sum(fmt.Appendf(nil, "blob %d\x00%s", len(content), content))
	return hex.EncodeToString(sum[:])
}
