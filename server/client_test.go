package main

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
)

func planReq(platform, build, install string) *http.Request {
	req := httptest.NewRequest(http.MethodPost, "/v1/plan", nil)
	req.RemoteAddr = "203.0.113.5:4321"
	if platform != "" {
		req.Header.Set(hdrPlatform, platform)
	}
	if build != "" {
		req.Header.Set(hdrBuild, build)
	}
	if install != "" {
		req.Header.Set(hdrInstall, install)
	}
	return req
}

func okHandler(w http.ResponseWriter, r *http.Request) { w.WriteHeader(http.StatusOK) }

// Nothing is turned away until a floor is set. This is the shipping configuration, and the test
// exists so that raising a floor is a deliberate act rather than a default someone inherits.
func TestNoFloorTurnsNobodyAway(t *testing.T) {
	s := &server{stats: newMetrics()}
	h := s.requireSupportedClient(okHandler)
	rec := httptest.NewRecorder()
	h(rec, planReq("ios", "1", ""))
	if rec.Code != http.StatusOK {
		t.Fatalf("with no floor configured every client plans; got %d", rec.Code)
	}
}

// A build under the floor gets 426, and the body says what it needs — an app cannot tell a rider
// "update" if the server only sends a status code.
func TestOldBuildIsTurnedAwayWithAdvice(t *testing.T) {
	s := &server{stats: newMetrics(), clients: clientPolicy{minBuild: map[string]int{"ios": 140}}}
	h := s.requireSupportedClient(okHandler)
	rec := httptest.NewRecorder()
	h(rec, planReq("ios", "139", ""))
	if rec.Code != http.StatusUpgradeRequired {
		t.Fatalf("build 139 under a floor of 140 should be 426, got %d", rec.Code)
	}
	var body upgradeRequired
	if err := json.Unmarshal(rec.Body.Bytes(), &body); err != nil {
		t.Fatalf("426 body should be the usual JSON: %v", err)
	}
	if body.MinBuild != 140 || body.YourBuild != 139 {
		t.Errorf("the body should name both builds, got min=%d yours=%d", body.MinBuild, body.YourBuild)
	}
	if body.Error == "" {
		t.Error("a 426 with no message leaves the app nothing to show")
	}
}

// An app built before ADR-053 sends a platform and no build. It is older than any floor worth
// setting, so it must fall under one — the whole point of a floor is to retire exactly those.
func TestAppWithNoBuildHeaderIsUnderEveryFloor(t *testing.T) {
	s := &server{stats: newMetrics(), clients: clientPolicy{minBuild: map[string]int{"ios": 1}}}
	h := s.requireSupportedClient(okHandler)
	rec := httptest.NewRecorder()
	h(rec, planReq("ios", "", ""))
	if rec.Code != http.StatusUpgradeRequired {
		t.Fatalf("a build-less app should be under a floor of 1, got %d", rec.Code)
	}
}

// The browser test page and curl send no platform at all, and are never gated: a floor is about
// retiring shipped apps, not about refusing anyone who isn't one.
func TestUnknownPlatformIsNeverGated(t *testing.T) {
	s := &server{stats: newMetrics(), clients: clientPolicy{minBuild: map[string]int{"ios": 999}}}
	h := s.requireSupportedClient(okHandler)
	for _, platform := range []string{"", "something-else"} {
		rec := httptest.NewRecorder()
		h(rec, planReq(platform, "", ""))
		if rec.Code != http.StatusOK {
			t.Errorf("platform %q should plan freely, got %d", platform, rec.Code)
		}
	}
}

// A floor on one platform says nothing about the other: the build numbers come from different
// repositories and counting different commits, so they are not comparable.
func TestFloorsArePerPlatform(t *testing.T) {
	s := &server{stats: newMetrics(), clients: clientPolicy{minBuild: map[string]int{"ios": 140}}}
	h := s.requireSupportedClient(okHandler)
	rec := httptest.NewRecorder()
	h(rec, planReq("android", "40", ""))
	if rec.Code != http.StatusOK {
		t.Fatalf("an iOS floor must not strand Android build 40, got %d", rec.Code)
	}
}

// Only a well-formed UUID becomes a bucket key. Anything else is ignored rather than hashed,
// so junk — or a probe — cannot occupy the table.
func TestOnlyAWellFormedInstallIDIsAccepted(t *testing.T) {
	good := "3f2504e0-4f89-41d3-9a0c-0305e82c3301"
	if c := readClient(planReq("ios", "1", good)); c.Install != good {
		t.Errorf("a valid v4 should be kept, got %q", c.Install)
	}
	for _, bad := range []string{
		"", "not-a-uuid", "3f2504e04f8941d39a0c0305e82c3301",
		"3f2504e0-4f89-41d3-9a0c-0305e82c330", "3f2504e0-4f89-41d3-9a0c-0305e82c33zz",
		"3f2504e0:4f89:41d3:9a0c:0305e82c3301",
	} {
		if c := readClient(planReq("ios", "1", bad)); c.Install != "" {
			t.Errorf("%q should be ignored, got %q", bad, c.Install)
		}
	}
}

// The id is a key, never a record. Two processes hash the same install differently, so nothing
// derived here survives a restart or means anything outside this run (ADR-030's rule).
func TestInstallKeyIsDerivedNotStored(t *testing.T) {
	id := "3f2504e0-4f89-41d3-9a0c-0305e82c3301"
	a, b := newLimiter(), newLimiter()
	ka, ok := a.installKey(id)
	if !ok {
		t.Fatal("a valid id should produce a key")
	}
	again, _ := a.installKey(id)
	if ka != again {
		t.Error("the same id in one process must land in the same bucket")
	}
	if kb, _ := b.installKey(id); ka == kb {
		t.Error("two processes must not agree on a key, or it would be an identifier")
	}
	if _, ok := a.installKey(""); ok {
		t.Error("no id means no bucket, not a shared one")
	}
	// It must also not collide with the address keyspace, or one would spend the other's budget.
	req := httptest.NewRequest(http.MethodPost, "/v1/plan", nil)
	req.RemoteAddr = id + ":1234"
	if a.clientKey(req) == ka {
		t.Error("install and address keys must be separated")
	}
}

// The case an address limit cannot see: a dealer's wifi, where every rider shares one address.
// Each install carries its own budget, so one enthusiastic rider cannot throttle the room.
func TestTwoInstallsBehindOneAddressGetTheirOwnBudget(t *testing.T) {
	s := &server{stats: newMetrics(), limits: newLimiter()}
	s.limits.perMinute = 0 // no refill: the burst is all anyone gets, so the test is deterministic
	h := s.limitPlans(okHandler)

	first := "3f2504e0-4f89-41d3-9a0c-0305e82c3301"
	second := "11111111-2222-4333-8444-555555555555"
	for i := 0; i < planBurst; i++ {
		rec := httptest.NewRecorder()
		h(rec, planReq("ios", "1", first))
		if rec.Code != http.StatusOK {
			t.Fatalf("plan %d of the burst should be allowed, got %d", i+1, rec.Code)
		}
	}
	// The shared address is spent now, so the second rider is refused — by the address limit,
	// which is the protection that existed before ADR-053 and still has the last word.
	rec := httptest.NewRecorder()
	h(rec, planReq("ios", "1", second))
	if rec.Code != http.StatusTooManyRequests {
		t.Fatalf("the shared address budget should still bite, got %d", rec.Code)
	}
}

// An install id is client-supplied, so one abuser can mint a fresh one per request. Past the cap
// the table stops growing and the address limit carries on alone.
func TestRotatingInstallIDsCannotGrowTheTableForever(t *testing.T) {
	l := newLimiter()
	for i := 0; i < maxInstallBuckets+50; i++ {
		if ok, _ := l.allowCapped(uint64(i)); !ok {
			t.Fatalf("a fresh key should be allowed its first token (i=%d)", i)
		}
	}
	l.mu.Lock()
	n := len(l.buckets)
	l.mu.Unlock()
	if n > maxInstallBuckets {
		t.Errorf("the table grew to %d, past the cap of %d", n, maxInstallBuckets)
	}
}
