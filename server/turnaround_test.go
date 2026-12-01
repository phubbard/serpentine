package main

import "testing"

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
