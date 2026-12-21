package main

import (
	"context"
	"math"
	"sort"
	"sync"
)

// A→B with a detour budget. A rider going somewhere has a deadline, so "curvy" has a price cap:
// max_extra_s is how much longer than the quickest way they'll accept. We ask GraphHopper for the
// genuinely different ways there, score them, and keep the best one the budget allows (ADR-055).
//
// detourInfo tells the rider what the curves cost them.
type detourInfo struct {
	FastestS   float64 `json:"fastest_s"`   // the quick way, same avoid rules
	ExtraS     float64 `json:"extra_s"`     // what this route adds over it
	MaxExtraS  float64 `json:"max_extra_s"` // what they allowed
	Twistiness float64 `json:"twistiness"`  // what we could afford, <= the request's
	Fits       bool    `json:"fits"`        // false: even the quick way is all there is
	// reportOnly marks a block that exists only to carry WaysFound out of the planner; main reads
	// the count and drops the block rather than inventing a detour the rider never asked for.
	reportOnly bool
	// WaysFound is how many distinct routes were found, after any budget filter. The client shows
	// "another way there" only when this is above 1 — a button that returns the identical ride is
	// the very complaint that produced ADR-055.
	WaysFound int `json:"ways_found"`
}

// Alternatives, ADR-055. maxAlternatives is what we ask GraphHopper for; altExploration is the
// knob that actually unlocks them (1.2 returns one path, 1.5 returns three, above that costs
// latency and finds nothing more). altMaxShare lets two alternatives overlap by half: tighten it
// and the count drops, which is the right trade if "another way" reads as the same way again.
const (
	maxAlternatives = 3
	altMaxWeight    = 1.8
	altMaxShare     = 0.5
	altExploration  = 1.5
)

// alternativesFor returns the distinct ways from the first point to the last, best-scoring first.
// One GraphHopper call, whatever the budget: a detour budget filters this slice, it does not need
// a second round trip. The returned slice is never empty — if GraphHopper offers nothing else, it
// holds the one path it did offer.
func (s *server) alternativesFor(ctx context.Context, points [][2]float64, cm *customModel,
	twistiness float64) ([]ghPath, error) {
	if len(points) != 2 {
		// GraphHopper: "Currently alternative routes work only with start and end point. You tried
		// to use: 3 points" — a 400, verified against the production graph 2026-12-21. A resumed
		// ride carries up to 16 via samples (ADR-035) and an errand ride up to 6 stops (ADR-047),
		// so without this guard both shipped features would fail outright. One way there is the
		// honest answer for them anyway: the rider already said which roads to use.
		path, err := s.gh.route(ctx, ghRequest{Points: points, CustomModel: cm})
		if err != nil {
			return nil, err
		}
		return []ghPath{*path}, nil
	}
	paths, err := s.gh.routeAll(ctx, ghRequest{
		Points: points, CustomModel: cm,
		Algorithm: "alternative_route", AltMaxPaths: maxAlternatives,
		AltMaxWeight: altMaxWeight, AltMaxShare: altMaxShare, AltExploration: altExploration,
	})
	if err != nil {
		return nil, err
	}
	type scored struct {
		p     ghPath
		score float64
	}
	// The quickest of the candidates is what a detour is priced against.
	quickest := math.Inf(1)
	for i := range paths {
		if t := rideTimeOf(&paths[i]); t < quickest {
			quickest = t
		}
	}
	keep := make([]scored, 0, len(paths))
	for _, p := range paths {
		cum := cumulativeKM(p.Points.Coordinates)
		extra := 0.0
		if quickest > 0 {
			extra = (rideTimeOf(&p) - quickest) / quickest
		}
		keep = append(keep, scored{p, routeScore(computeStats(&p, cum), twistiness, extra)})
	}
	sort.SliceStable(keep, func(a, b int) bool { return keep[a].score < keep[b].score })
	out := make([]ghPath, len(keep))
	for i, k := range keep {
		out[i] = k.p
	}
	return out, nil
}

// planAtoB routes point_to_point. Without max_extra_s it is a single route at the requested
// twistiness, exactly as before.
func (s *server) planAtoB(ctx context.Context, r *planRequest, cm *customModel) (*ghPath, *detourInfo, error) {
	points := r.points()
	if r.Style == "efficient" {
		// Lowest energy, not lowest time (ADR-034): the ride to a charger on a nearly flat battery.
		path, err := s.planEfficient(ctx, r, points)
		return path, nil, err
	}
	if r.Style == "direct" {
		// The errand ride (ADR-031): GraphHopper's own fastest route on the direct profile, which is
		// the only place freeways aren't punished. No detour budget — the whole point is not detouring.
		path, err := s.gh.route(ctx, ghRequest{Points: points, Profile: "direct"})
		return path, nil, err
	}
	// Alternatives, not a tightened cost (ADR-055). The old ladder stepped the twistiness
	// multiplier down until a route fit the budget, which assumed the multiplier moved the route
	// at all — measured at 50 km it does not, because LM only allows tightening and the argmin
	// between two fixed points rarely shifts. One alternative_route call costs about what one
	// route call costs and returns paths that are actually different.
	twist := 0.0
	if r.Twistiness != nil {
		twist = *r.Twistiness
	}
	// The quick way, with the rider's own surface and ferry exclusions, is the baseline a detour
	// budget is measured against — and GraphHopper returns it as the first alternative.
	alts, err := s.alternativesFor(ctx, points, cm, twist)
	if err != nil {
		return nil, nil, err
	}
	fastestS := math.Inf(1)
	for i := range alts {
		if t := rideTimeOf(&alts[i]); t < fastestS {
			fastestS = t
		}
	}
	if r.MaxExtraS != nil {
		// The budget filters the ranking; it does not re-rank. Keeping the order means "another
		// way there" steps through them in the same descending quality the rider saw first.
		budgetS := fastestS + *r.MaxExtraS
		within := alts[:0:0]
		for i := range alts {
			if rideTimeOf(&alts[i]) <= budgetS {
				within = append(within, alts[i])
			}
		}
		if len(within) > 0 {
			alts = within
		}
		// If nothing fits, the quickest way is still a ride: keep the full ranking and let the
		// variant clamp to it, rather than failing a request the rider can perfectly well use.
	}
	best := &alts[r.variantIndex(len(alts))]
	info := &detourInfo{
		FastestS:   math.Round(fastestS),
		ExtraS:     math.Round(rideTimeOf(best) - fastestS),
		Twistiness: twist,
		Fits:       true,
		WaysFound:  len(alts),
	}
	if r.MaxExtraS == nil {
		// No budget asked for, so no detour block in the response (docs/API.md). The count still
		// travels: main attaches it to the plan, where it means the same thing in every mode.
		return best, &detourInfo{WaysFound: len(alts), reportOnly: true}, nil
	}
	info.MaxExtraS = *r.MaxExtraS
	return best, info, nil
}

// The errand profile is the only base without freeway penalties baked in, so an efficient route
// starts there and tightens (ADR-009 allows only tightening under LM). Each model below is a guess
// at what saves energy; which one actually wins is decided by the energy model, not by this list.
//
// Measured San Diego → Ramona 2026-10-01: fastest is 57.0 km / 971 m climb (~6.1 kWh), while pushing
// off the freeway gives 60.2 km / 1048 m (~4.8 kWh). Longer, higher, and a fifth cheaper — because
// Wh/km at 50 km/h is far below Wh/km at 100. Distance is not the metric; energy is.
func fptr(x float64) *float64 { return &x }

// Built once, not per request: planEfficient and the reach list have to be able to point at the
// *same* model, or the percentage the list promises isn't the one the route is scored against.
// Treat as read-only.
var efficientCandidates = []*customModel{
	nil, // the plain fastest route: on a short flat hop it is often also the cheapest
	{
		DistanceInfluence: fptr(90),
		Priority: []cmRule{
			{If: "road_class == MOTORWAY", MultiplyBy: "0.4"},
			{ElseIf: "road_class == TRUNK", MultiplyBy: "0.7"},
			{If: "max_speed > 90", MultiplyBy: "0.6"},
			{ElseIf: "max_speed > 70", MultiplyBy: "0.85"},
			{If: "average_slope > 6", MultiplyBy: "0.5"},
			{ElseIf: "average_slope > 3", MultiplyBy: "0.75"},
		},
	},
	{
		DistanceInfluence: fptr(160),
		Priority: []cmRule{
			{If: "road_class == MOTORWAY", MultiplyBy: "0.15"},
			{ElseIf: "road_class == TRUNK", MultiplyBy: "0.4"},
			{If: "max_speed > 90", MultiplyBy: "0.35"},
			{ElseIf: "max_speed > 70", MultiplyBy: "0.7"},
			{If: "average_slope > 6", MultiplyBy: "0.25"},
			{ElseIf: "average_slope > 3", MultiplyBy: "0.6"},
		},
	},
}

func efficientModels() []*customModel { return efficientCandidates }

// reachModel is the single model used to price every charger in the list (ADR-034). It is one of
// the candidates planEfficient scores, so the route a rider gets after tapping is never worse than
// the percentage the list promised them.
func reachModel() *customModel { return efficientCandidates[1] }

// planEfficient routes the candidates in parallel and returns the one our energy model says costs
// least. Three GraphHopper calls, which is what makes this affordable per tapped charger but not
// per row of a list.
func (s *server) planEfficient(ctx context.Context, r *planRequest, points [][2]float64) (*ghPath, error) {
	models := efficientModels()
	paths := make([]*ghPath, len(models))
	errs := make([]error, len(models))

	var wg sync.WaitGroup
	for i, cm := range models {
		wg.Add(1)
		go func(i int, cm *customModel) {
			defer wg.Done()
			paths[i], errs[i] = s.gh.route(ctx, ghRequest{Points: points, Profile: "direct", CustomModel: cm})
		}(i, cm)
	}
	wg.Wait()

	best, bestKWh, firstErr := (*ghPath)(nil), math.Inf(1), error(nil)
	for i, p := range paths {
		if errs[i] != nil {
			if firstErr == nil {
				firstErr = errs[i]
			}
			continue
		}
		if kwh := routeKWh(r.Vehicle, p); kwh < bestKWh {
			best, bestKWh = p, kwh
		}
	}
	if best == nil {
		return nil, firstErr
	}
	return best, nil
}
