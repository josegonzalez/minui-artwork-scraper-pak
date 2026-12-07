package matcher

import (
	"slices"
	"strings"
)

// KnownTags returns the rom folder tags that map to thumbnail systems, sorted.
func KnownTags() []string {
	tags := make([]string, 0, len(systemsByTag))
	for tag := range systemsByTag {
		tags = append(tags, tag)
	}
	slices.Sort(tags)
	return tags
}

// IsKnownTag reports whether a rom folder tag maps to thumbnail systems.
func IsKnownTag(tag string) bool {
	_, ok := systemsByTag[tag]
	return ok
}

// ParseTagMap parses lines mapping a custom rom folder tag to a known tag,
// separated by a tab. Lines starting with # are comments. Lines that are not a
// custom and a known tag separated by a tab are returned as ignored. A later line
// for the same tag replaces an earlier one.
func ParseTagMap(lines []string) (map[string]string, []string) {
	tagMap := map[string]string{}
	var ignored []string
	for _, line := range lines {
		line = strings.TrimSpace(line)
		if line == "" || strings.HasPrefix(line, "#") {
			continue
		}

		tag, target, found := strings.Cut(line, "\t")
		tag, target = strings.TrimSpace(tag), strings.TrimSpace(target)
		if !found || tag == "" || !IsKnownTag(target) {
			ignored = append(ignored, line)
			continue
		}
		tagMap[tag] = target
	}
	return tagMap, ignored
}

// ResolveTag returns the known tag a rom folder tag is mapped to, or the tag
// itself when it is not mapped.
func ResolveTag(tag string, tagMap map[string]string) string {
	if target, ok := tagMap[tag]; ok {
		return target
	}
	return tag
}
