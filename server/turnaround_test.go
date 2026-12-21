package main

import (
	"encoding/json"
	"testing"
)

// A named turnaround is the whole brief for an out-and-back (ADR-048): the distance budget, the
// heading and the seed all exist to *choose* a turnaround, so they are cleared. The clearing
// happens in normalize, which runs before cacheKey, so two requests that differ only in those
// fields are one cache entry — and the iOS app relies on that to not offer "another one" for a
// ride that cannot differ.
func TestTurnaroundClearsTheBudgetFieldsBeforeHashing(t *testing.T) {
	start := [2]float64{-117.2116, 32.867}
	julian := [2]float64{-116.6017, 33.0786}
	h := 90.0
	seed := int64(7)

	r := &planRequest{Mode: "out_and_back", Start: &start, Turnaround: &julian,
		DistanceM: 200000, HeadingDeg: &h, Seed: &seed}
	if err := r.normalize(); err != nil {
		t.Fatalf("normalize: %v", err)
	}
	if r.DistanceM != 0 || r.HeadingDeg != nil || r.Seed != nil {
		t.Errorf("budget fields survived: distance=%v heading=%v seed=%v", r.DistanceM, r.HeadingDeg, r.Seed)
	}
	if r.Turnaround == nil || *r.Turnaround != julian {
		t.Errorf("turnaround = %v, want %v", r.Turnaround, julian)
	}

	bare := &planRequest{Mode: "out_and_back", Start: &start, Turnaround: &julian}
	if err := bare.normalize(); err != nil {
		t.Fatalf("normalize bare: %v", err)
	}
	if got, want := r.cacheKey(), bare.cacheKey(); got != want {
		t.Errorf("cache keys differ (%s vs %s): a slider position would split the cache for an "+
			"identical ride", got, want)
	}
}

// Without a turnaround the budget still rules, and the seed still varies the ride.
func TestWithoutATurnaroundTheSeedStillCounts(t *testing.T) {
	start := [2]float64{-117.2116, 32.867}
	key := func(seed int64) string {
		r := &planRequest{Mode: "out_and_back", Start: &start, DistanceM: 150000, Seed: &seed}
		if err := r.normalize(); err != nil {
			t.Fatalf("normalize: %v", err)
		}
		if r.Seed == nil || *r.Seed != seed {
			t.Fatalf("seed %d was dropped", seed)
		}
		return r.cacheKey()
	}
	if key(1) == key(2) {
		t.Error("seeds 1 and 2 hash alike; \"another one\" would return the same ride")
	}
}

// A turnaround belongs to out_and_back alone; the other modes drop it rather than route to it.
func TestOtherModesDropTheTurnaround(t *testing.T) {
	start := [2]float64{-117.2116, 32.867}
	end := [2]float64{-116.6017, 33.0786}
	for _, m := range []string{"loop", "point_to_point"} {
		tr := end
		r := &planRequest{Mode: m, Start: &start, End: &end, Turnaround: &tr, DistanceM: 150000}
		if err := r.normalize(); err != nil {
			t.Fatalf("%s: normalize: %v", m, err)
		}
		if r.Turnaround != nil {
			t.Errorf("%s kept a turnaround", m)
		}
	}
}

// ADR-055: variant is what seed is to a loop, and the two must never both apply — a seed picks an
// endpoint, a variant picks the way to an endpoint already named. The client depends on this
// normalisation to decide which knob to turn, so pin it.
func TestVariantNormalisation(t *testing.T) {
	cases := []struct {
		name string
		body string
		want int
	}{
		{"A→B keeps its variant", `{"mode":"point_to_point","start":[-117.2,32.9],"end":[-116.8,33.0],"variant":2}`, 2},
		{"a named turnaround keeps it", `{"mode":"out_and_back","start":[-117.2,32.9],"turnaround":[-116.8,33.0],"variant":1}`, 1},
		{"direct has no other way", `{"mode":"point_to_point","start":[-117.2,32.9],"end":[-116.8,33.0],"style":"direct","variant":2}`, 0},
		{"efficient has no other way", `{"mode":"point_to_point","start":[-117.2,32.9],"end":[-116.8,33.0],"style":"efficient","variant":2}`, 0},
		{"a loop varies by seed", `{"mode":"loop","start":[-117.2,32.9],"distance_m":100000,"variant":2}`, 0},
		{"an unnamed out-and-back varies by seed", `{"mode":"out_and_back","start":[-117.2,32.9],"distance_m":100000,"variant":2}`, 0},
		{"out of range is clamped, not refused", `{"mode":"point_to_point","start":[-117.2,32.9],"end":[-116.8,33.0],"variant":99}`, maxAlternatives - 1},
		{"negative is clamped", `{"mode":"point_to_point","start":[-117.2,32.9],"end":[-116.8,33.0],"variant":-5}`, 0},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			var r planRequest
			if err := json.Unmarshal([]byte(c.body), &r); err != nil {
				t.Fatal(err)
			}
			if err := r.normalize(); err != nil {
				t.Fatalf("normalize: %v", err)
			}
			if r.Variant != c.want {
				t.Errorf("variant = %d, want %d", r.Variant, c.want)
			}
		})
	}
}

// A variant must change the cache key, or "another way there" would be served the first way back
// from the cache — the exact defect ADR-048 found with seeds on a named turnaround.
func TestVariantChangesTheCacheKey(t *testing.T) {
	key := func(variant int) string {
		r := planRequest{Mode: "point_to_point", Start: &[2]float64{-117.2, 32.9},
			End: &[2]float64{-116.8, 33.0}, Variant: variant}
		if err := r.normalize(); err != nil {
			t.Fatal(err)
		}
		return r.cacheKey()
	}
	if a, b := key(0), key(1); a == b {
		t.Errorf("variants 0 and 1 share cache key %s", a)
	}
}

// variantIndex clamps into what was actually found, so a client asking for a way that no longer
// exists gets the last one rather than a 500.
func TestVariantIndexClamps(t *testing.T) {
	r := planRequest{Variant: 5}
	for _, c := range []struct{ found, want int }{{0, 0}, {1, 0}, {3, 2}, {9, 5}} {
		if got := r.variantIndex(c.found); got != c.want {
			t.Errorf("variantIndex(%d) = %d, want %d", c.found, got, c.want)
		}
	}
}

// GraphHopper refuses alternative_route with more than two points ("Currently alternative routes
// work only with start and end point"), verified against the production graph. A resumed ride
// carries up to 16 via samples (ADR-035) and an errand ride up to 6 stops (ADR-047), so the
// alternatives path has to step aside for them or both features 400.
func TestAlternativesStepAsideForViaAndStops(t *testing.T) {
	for _, body := range []string{
		`{"mode":"point_to_point","start":[-117.2,32.9],"end":[-116.8,33.0],"via":[[-117.0,32.95]]}`,
		`{"mode":"point_to_point","start":[-117.2,32.9],"end":[-116.8,33.0],"stops":[[-117.0,32.95]]}`,
	} {
		var r planRequest
		if err := json.Unmarshal([]byte(body), &r); err != nil {
			t.Fatal(err)
		}
		if err := r.normalize(); err != nil {
			t.Fatalf("normalize: %v", err)
		}
		if n := len(r.points()); n == 2 {
			t.Errorf("%s normalised to 2 points; this test no longer guards anything", body)
		}
	}
}
