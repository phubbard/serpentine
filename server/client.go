package main

import (
	"crypto/sha256"
	"encoding/binary"
	"net/http"
	"strconv"
	"strings"
)

// What an app tells us about itself, and the two things we do with it (ADR-053).
//
// Three headers beside the X-Serpentine-Platform that /stats already counts:
//
//	X-Serpentine-Build    monotonic build number — the only thing a version gate compares
//	X-Serpentine-Version  marketing version, for the message a blocked rider is shown
//	X-Serpentine-Install  per-install UUIDv4, generated on the device
//
// Build rather than marketing version, because ADR-052 moved the marketing version from
// 0.1.0 to 0.9.0 in one release: it is a label chosen for riders, not an ordering. Build is
// `git rev-list --count`, monotonic by construction. It is also per repository — iOS counts
// its commits, Android counts its own — so iOS build 139 and Android build 40 are not
// comparable and a floor is set per platform.
//
// The install id exists for one reason: so a promise made to early riders can still be kept
// if the terms ever change. You cannot identify an install retroactively, so the id has to
// predate the need for it. It is not analytics and must not become any — nothing counts
// distinct installs, nothing writes one down, and the only form the server keeps is a
// salted hash in memory, the same shape the address limiter already uses (ADR-030).
const (
	hdrPlatform = "X-Serpentine-Platform"
	hdrBuild    = "X-Serpentine-Build"
	hdrVersion  = "X-Serpentine-Version"
	hdrInstall  = "X-Serpentine-Install"
)

// clientInfo is what a request says about the app that sent it. Every field is optional: the
// browser test page sends none of it, and an app built before ADR-053 sends only the platform.
type clientInfo struct {
	Platform string
	Build    int
	Version  string
	Install  string // validated UUID; empty when absent or malformed
}

// readClient reads the headers without trusting any of them. Everything here is client-supplied
// and therefore a claim, not a fact: the install id can be rotated by anyone who wants to, which
// is why it only ever *adds* a limit and never replaces the address one.
func readClient(r *http.Request) clientInfo {
	c := clientInfo{
		Platform: strings.ToLower(strings.TrimSpace(r.Header.Get(hdrPlatform))),
		Version:  strings.TrimSpace(r.Header.Get(hdrVersion)),
	}
	if !knownPlatforms[c.Platform] {
		c.Platform = ""
	}
	if n, err := strconv.Atoi(strings.TrimSpace(r.Header.Get(hdrBuild))); err == nil && n > 0 {
		c.Build = n
	}
	if len(c.Version) > 32 { // a label we may echo; cap it rather than reflect anything long
		c.Version = c.Version[:32]
	}
	if id := strings.TrimSpace(r.Header.Get(hdrInstall)); validUUID(id) {
		c.Install = strings.ToLower(id)
	}
	return c
}

// validUUID checks the shape, not the version nibble: both platforms mint v4s, and the id is a
// bucket key rather than a credential, so the only job here is to reject junk before it reaches
// a map key.
func validUUID(s string) bool {
	if len(s) != 36 {
		return false
	}
	for i := 0; i < 36; i++ {
		ch := s[i]
		if i == 8 || i == 13 || i == 18 || i == 23 {
			if ch != '-' {
				return false
			}
			continue
		}
		isHex := (ch >= '0' && ch <= '9') || (ch >= 'a' && ch <= 'f') || (ch >= 'A' && ch <= 'F')
		if !isHex {
			return false
		}
	}
	return true
}

// clientPolicy is the version floor, per platform. Zero means no floor, which is what ships
// today: the field exists so a floor can be raised later without an app change, not because
// anything is being turned away now.
//
// A known platform that sends no build counts as build 0, so it falls below any floor at all.
// That is deliberate: an app old enough to predate ADR-053 is older than any floor worth
// setting. Requests with no platform — the browser test page, curl — are never gated.
type clientPolicy struct {
	minBuild map[string]int
}

// tooOld reports the floor and whether this client is under it.
func (p clientPolicy) tooOld(c clientInfo) (int, bool) {
	if len(p.minBuild) == 0 || c.Platform == "" {
		return 0, false
	}
	min := p.minBuild[c.Platform]
	if min <= 0 {
		return 0, false
	}
	return min, c.Build < min
}

type upgradeRequired struct {
	Error     string `json:"error"`
	MinBuild  int    `json:"min_build"`
	YourBuild int    `json:"your_build"`
	Platform  string `json:"platform"`
}

// requireSupportedClient turns away an app below the floor with 426, the status that means
// exactly this. It runs before the rate limiter so an outdated client does not spend a rider's
// budget on requests that were never going to be answered.
func (s *server) requireSupportedClient(next http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		c := readClient(r)
		if min, old := s.clients.tooOld(c); old {
			// Counted as a bad request: it is a 4xx the app caused, and a counter of its own
			// would mean a new column in the hourly table, its migration and the dashboard.
			// Worth adding the day a floor is actually set and someone wants to watch it fall.
			s.stats.failure("bad")
			writeJSON(w, http.StatusUpgradeRequired, upgradeRequired{
				Error:     "this version of Serpentine is too old to plan rides; please update",
				MinBuild:  min,
				YourBuild: c.Build,
				Platform:  c.Platform,
			})
			return
		}
		next(w, r)
	}
}

// installKey hashes an install id into the same keyspace the address limiter uses, with a domain
// separator so an install can never collide with an address. The salt is fresh per process, so
// the key is meaningless outside this run and the raw id is never kept.
func (l *limiter) installKey(id string) (uint64, bool) {
	if id == "" {
		return 0, false
	}
	sum := sha256.Sum256(append(append(l.salt[:], "install:"...), id...))
	return binary.BigEndian.Uint64(sum[:8]), true
}
