package main

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"math"
	"strconv"
	"sync"
)

// profileVersion goes into the cache key: bump it whenever serpentine.json (the base profile on
// axiom) or the per-request model below changes meaning.
const profileVersion = "base-v0.2/req-v1"

// maxVia is what a resumed ride may pin the route to. Measured 2026-10-01 on a 71 km remainder:
// 7 via points let the curvy profile wander off and find its own bends between them, overshooting
// by 10 km; pinning tighter brings it back to the ride the rider was actually on. The cost is one
// GraphHopper leg each, which is cheap.
const maxVia = 24

// maxStops is held well under maxHandoffWaypoints (10): every stop is a forced waypoint and spends
// one of Apple's slots, and the slots left over are what hold the route to the roads we picked.
const maxStops = 6

type planRequest struct {
	Mode  string      `json:"mode"`
	Start *[2]float64 `json:"start"`
	End   *[2]float64 `json:"end,omitempty"`
	// Via: points the route must pass through, in order (ADR-035). Carrying on with a ride after a
	// detour is the reason this exists — the rest of the original route, sampled.
	Via [][2]float64 `json:"via,omitempty"`
	// Stops: places the rider actually gets off the bike — the errand ride. Unlike Via these
	// become forced handoff and GPX waypoints, because a route that merely passes a pharmacy
	// leaves Apple Maps free to drive past it (ADR-047).
	Stops      [][2]float64 `json:"stops,omitempty"`
	Turnaround *[2]float64  `json:"turnaround,omitempty"`
	DistanceM  float64      `json:"distance_m,omitempty"`
	DurationS  float64      `json:"duration_s,omitempty"`  // loop, out_and_back: ride time instead of distance
	MaxExtraS  *float64     `json:"max_extra_s,omitempty"` // point_to_point: seconds of detour allowed over the quickest route
	Style      string       `json:"style,omitempty"`       // point_to_point: "curvy" (default), "direct" (ADR-031) or "efficient" (ADR-034)
	HeadingDeg *float64     `json:"heading_deg,omitempty"`
	Seed       *int64       `json:"seed,omitempty"`
	// Variant picks among the distinct ways to a fixed destination, best-scoring first (ADR-055).
	// It is what Seed is to a loop: a loop varies by choosing a different turnaround, a ride to a
	// named place varies by choosing a different way there. The two never both apply, because a
	// seed exists to pick an endpoint and Variant exists when the endpoint is already named.
	Variant    int           `json:"variant,omitempty"`
	Twistiness *float64      `json:"twistiness,omitempty"`
	Avoid      []string      `json:"avoid,omitempty"`
	Charging   *chargingOpts `json:"charging,omitempty"`
	Vehicle    *vehicle      `json:"vehicle,omitempty"` // omitted = the Zero SR/S (ADR-025)
}

type badRequest struct{ msg string }

func (e *badRequest) Error() string { return e.msg }

func badf(format string, a ...any) error { return &badRequest{fmt.Sprintf(format, a...)} }

// normalize validates and fills defaults so equal requests hash equally.
func (r *planRequest) normalize() error {
	if r.Start == nil {
		return badf("start is required")
	}
	if err := checkLonLat("start", *r.Start); err != nil {
		return err
	}
	if err := r.normalizeDuration(); err != nil {
		return err
	}
	switch r.Mode {
	case "point_to_point":
		if r.End == nil {
			return badf("end is required for point_to_point")
		}
		if err := checkLonLat("end", *r.End); err != nil {
			return err
		}
		r.DistanceM, r.HeadingDeg, r.Seed, r.Turnaround = 0, nil, nil, nil
		// GraphHopper slows roughly linearly in the number of legs, and a resumed ride only needs
		// enough points to hold the route to its original roads.
		if len(r.Via) > maxVia {
			return badf("at most %d via points", maxVia)
		}
		// Both put points in the middle of the route, for opposite reasons: via pins a resumed ride
		// to the roads it was already on, stops are errands to be announced. Mixing them would make
		// the order ambiguous and silently turn 16 route samples into 16 announced stops.
		if len(r.Stops) > 0 && len(r.Via) > 0 {
			return badf("stops and via cannot be combined")
		}
		if len(r.Stops) > maxStops {
			return badf("at most %d stops", maxStops)
		}
		for i, v := range r.Stops {
			if err := checkLonLat(fmt.Sprintf("stops[%d]", i), v); err != nil {
				return err
			}
		}
		for i, v := range r.Via {
			if err := checkLonLat(fmt.Sprintf("via[%d]", i), v); err != nil {
				return err
			}
		}
		if r.MaxExtraS != nil && (*r.MaxExtraS < 0 || *r.MaxExtraS > 7200) {
			return badf("max_extra_s must be between 0 and 7200")
		}
		switch r.Style {
		case "", "curvy":
			r.Style = "curvy"
		case "direct":
			// "Get me there" skips the curvy machinery: no detour budget, no twistiness, and no
			// alternatives — the errand ride's whole point is not detouring (ADR-055).
			r.MaxExtraS, r.Twistiness, r.Variant = nil, nil, 0
		case "efficient":
			// "Get me to a charger on what's left" (ADR-034): candidates scored by our own energy
			// model, not by time, so neither budget applies and a different way is not wanted.
			r.MaxExtraS, r.Twistiness, r.Variant = nil, nil, 0
		default:
			return badf(`style must be "curvy", "direct" or "efficient"`)
		}
	case "out_and_back":
		r.End = nil
		if r.Turnaround != nil {
			if err := checkLonLat("turnaround", *r.Turnaround); err != nil {
				return err
			}
			// The place is the brief: distance, heading and seed exist to *choose* a turnaround
			// and that is no longer the job (ADR-048). Variant takes over as the way to ask for
			// a different ride, by taking a different way out (ADR-055).
			r.DistanceM, r.HeadingDeg, r.Seed = 0, nil, nil
			break
		}
		if r.DistanceM < minLoopM || r.DistanceM > maxLoopM {
			return badf("out_and_back needs a turnaround or distance_m between 20000 and 500000")
		}
		r.Variant = 0 // the seed already varies this; two knobs would only split the cache
		r.normalizeHeadingSeed()
	case "loop":
		if r.DistanceM < minLoopM || r.DistanceM > maxLoopM {
			return badf("distance_m must be between 20000 and 500000 for a loop")
		}
		r.End, r.Turnaround = nil, nil
		r.Variant = 0
		r.normalizeHeadingSeed()
	default:
		return badf(`mode must be "loop", "out_and_back" or "point_to_point"`)
	}
	if r.Mode != "point_to_point" {
		r.MaxExtraS, r.Style, r.Via, r.Stops = nil, "", nil, nil
	}
	if r.Variant < 0 {
		r.Variant = 0
	}
	if r.Variant >= maxAlternatives {
		r.Variant = maxAlternatives - 1 // a client cannot mint unlimited cache entries
	}
	if err := r.normalizeCharging(); err != nil {
		return err
	}
	if r.Charging == nil && r.Style != "efficient" {
		r.Vehicle = nil // nothing to model, and it would only split the cache
	} else {
		// An efficient route is chosen by energy, so it needs a bike even with charging off.
		if r.Vehicle == nil {
			v := srs()
			r.Vehicle = &v
		}
		if err := r.Vehicle.normalize(); err != nil {
			return err
		}
	}
	if r.Twistiness == nil {
		t := 0.5
		if r.Style == "direct" {
			t = 0 // only recorded for the cache key; the direct profile has no curvature rules
		}
		r.Twistiness = &t
	}
	if *r.Twistiness < 0 || *r.Twistiness > 1 {
		return badf("twistiness must be between 0 and 1")
	}
	if r.Avoid == nil {
		r.Avoid = []string{"unpaved", "ferries"}
	}
	for _, a := range r.Avoid {
		if a != "unpaved" && a != "ferries" {
			return badf("avoid may contain only \"unpaved\" and \"ferries\"")
		}
	}
	return nil
}

// budgetSpeedKMH turns a time budget into a first distance guess. Deliberately low: serpentine's
// roads are slow, and a ride that comes in under the budget is fine while one that runs over is a
// broken promise. The plan is corrected against the route's own time afterwards (planForBudget),
// but only budgetTries times — so a first guess that is badly high can still hand back an overrun,
// which is exactly what 55 did once ADR-045 started charging rides for signals: a 30-minute
// request came back as a 31.4-minute ride. 42 km/h is the low end of the corrected range measured
// 2026-11-06 (town ~42, rural ~53), so the first guess now errs short and the loop grows it.
const budgetSpeedKMH = 42

// normalizeDuration converts a time budget into the distance the rest of the pipeline works in.
func (r *planRequest) normalizeDuration() error {
	if r.DurationS == 0 {
		return nil
	}
	if r.Mode == "point_to_point" {
		return badf("duration_s applies to loop and out_and_back only")
	}
	if r.DistanceM != 0 {
		return badf("give distance_m or duration_s, not both")
	}
	if r.DurationS < 1800 || r.DurationS > 28800 {
		return badf("duration_s must be between 1800 and 28800")
	}
	r.DurationS = math.Round(r.DurationS)
	r.DistanceM = math.Round(clamp(r.DurationS/3600*budgetSpeedKMH*1000, minLoopM, maxLoopM))
	return nil
}

func clamp(v, lo, hi float64) float64 { return math.Min(math.Max(v, lo), hi) }

// minLoopM/maxLoopM bound every generated ride, whether the rider asked in kilometres or in
// minutes. Named rather than repeated, so the validator, the budget rescale and the budget's
// "shortest ride available" note cannot drift apart.
//
// loopFloorSlackM is how far over minLoopM a round_trip may land before we stop calling the result
// the shortest ride available: GraphHopper overshoots round_trip.distance by 10–130 %
// (infra/README.md).
const (
	minLoopM        = 20_000.0
	maxLoopM        = 500_000.0
	loopFloorSlackM = 6_000.0
)

func (r *planRequest) normalizeHeadingSeed() {
	if r.HeadingDeg != nil {
		h := math.Mod(math.Mod(*r.HeadingDeg, 360)+360, 360)
		r.HeadingDeg = &h
	}
	if r.Seed == nil {
		one := int64(1)
		r.Seed = &one
	}
}

func (r *planRequest) normalizeCharging() error {
	c := r.Charging
	if c == nil || !c.Enabled {
		r.Charging = nil
		return nil
	}
	def := func(p **float64, v float64) {
		if *p == nil {
			*p = &v
		}
	}
	def(&c.SocStart, 1.0)
	// The reserve a normal ride should finish with — except on the ride to a charger, where
	// arriving nearly empty is the whole idea and a 15 % floor would refuse to plan at all for
	// exactly the rider who needs it most (ADR-034).
	if r.Style == "efficient" {
		def(&c.SocMinArrival, 0)
	}
	def(&c.SocMinArrival, 0.15)
	def(&c.ChargeTo, 0.9)
	for _, v := range []float64{*c.SocStart, *c.SocMinArrival, *c.ChargeTo} {
		if v < 0 || v > 1 {
			return badf("charging soc values must be between 0 and 1")
		}
	}
	if *c.SocMinArrival >= *c.SocStart || *c.SocMinArrival >= *c.ChargeTo {
		return badf("you're starting at %.0f%% and asking to never drop below %.0f%%; lower soc_min_arrival, "+
			"or use style \"efficient\" to find a charger you can still reach",
			*c.SocStart*100, *c.SocMinArrival*100)
	}
	return nil
}

func checkLonLat(field string, p [2]float64) error {
	if p[0] < -180 || p[0] > 180 || p[1] < -90 || p[1] > 90 {
		return badf("%s must be [lon, lat]", field)
	}
	return nil
}

// shape is what a request tells the operational counters: what kind of ride, never where (ADR-026).
func (r *planRequest) shape(cached bool, seconds float64, platform string) planShape {
	budget := "distance"
	if r.DurationS > 0 {
		budget = "time"
	}
	p := planShape{Mode: r.Mode, Budget: budget, Cached: cached, Seconds: seconds, Platform: platform}
	if r.Charging != nil {
		p.Charging = true
		p.Reserve = r.Charging.ReserveForBackup == nil || *r.Charging.ReserveForBackup
		if r.Vehicle != nil {
			def := srs()
			p.Custom = r.Vehicle.Name != def.Name || r.Vehicle.UsableKWh != def.UsableKWh
		}
	}
	return p
}

// variantIndex clamps the requested variant into the candidates actually found, so asking for a
// fourth way where there are two returns the second rather than an error — the client learns how
// many there are from ways_found and stops offering the button, but a stale request shouldn't 500.
func (r *planRequest) variantIndex(n int) int {
	if n <= 0 {
		return 0
	}
	v := r.Variant
	if v < 0 {
		v = 0
	}
	if v >= n {
		v = n - 1
	}
	return v
}

func (r *planRequest) cacheKey() string {
	b, _ := json.Marshal(r)
	sum := sha256.Sum256(append([]byte(profileVersion+"\n"), b...))
	return hex.EncodeToString(sum[:8])
}

// customModelFor layers per-request tightening on the base profile (ADR-009). LM preparation only
// allows multiply_by <= 1, which every rule here is.
func customModelFor(twistiness float64, avoid []string) *customModel {
	f := func(x float64) string { return strconv.FormatFloat(x, 'f', 3, 64) }
	var rules []cmRule
	if twistiness > 0 {
		rules = append(rules,
			cmRule{If: "curvature >= 0.99", MultiplyBy: f(1 - 0.7*twistiness)},
			cmRule{ElseIf: "curvature >= 0.97", MultiplyBy: f(1 - 0.5*twistiness)},
			cmRule{ElseIf: "curvature >= 0.94", MultiplyBy: f(1 - 0.25*twistiness)},
		)
	}
	for _, a := range avoid {
		switch a {
		case "unpaved":
			rules = append(rules, cmRule{
				If:         "road_class == TRACK || surface == GRAVEL || surface == FINE_GRAVEL || surface == COMPACTED || surface == UNPAVED || surface == DIRT || surface == GROUND || surface == GRASS || surface == SAND",
				MultiplyBy: "0.01",
			})
		case "ferries":
			rules = append(rules, cmRule{If: "road_environment == FERRY", MultiplyBy: "0"})
		}
	}
	if len(rules) == 0 {
		return nil
	}
	return &customModel{Priority: rules}
}

type instructionOut struct {
	Text      string  `json:"text"`
	DistanceM float64 `json:"distance_m"`
	TimeS     float64 `json:"time_s"`
	Sign      int     `json:"sign"`
	Index     int     `json:"i"` // polyline index where the manoeuvre happens
}

type loopInfo struct {
	TargetM    float64 `json:"target_m"`
	HeadingDeg float64 `json:"heading_deg"`
	Seed       int64   `json:"seed"`
	Score      float64 `json:"score"`
	Candidates int     `json:"candidates"`
	Failed     int     `json:"failed"`
	RequestedM float64 `json:"requested_m"` // round_trip.distance actually sent for the winner
}

// budgetInfo answers "does this fit in the time I have?" for a duration_s request. TotalS includes
// charging when it was planned.
type budgetInfo struct {
	TargetS float64 `json:"target_s"`
	TotalS  float64 `json:"total_s"`
	Fits    bool    `json:"fits"`
	// Note explains a ride that came back far shorter than asked for — nearly always a bike that
	// needs a charge stop the budget can't hold (ADR-018 amendment).
	Note string `json:"note,omitempty"`
}

type planResult struct {
	ID   string `json:"id"`
	Mode string `json:"mode"`
	// Style of a point_to_point ride, echoed so a client can tell what it got back — carrying on
	// with a paused ride has to ask for the same kind of route it interrupted (ADR-035).
	Style     string  `json:"style,omitempty"`
	DistanceM float64 `json:"distance_m"`
	TimeS     float64 `json:"time_s"`
	// FreeFlowS is GraphHopper's own time and DelayS the allowance added to it (ADR-045). Reported
	// so the allowance can be refitted against a logged ride without re-deriving it, and so a bad
	// estimate can be told apart from a bad route.
	FreeFlowS    float64          `json:"free_flow_time_s"`
	DelayS       float64          `json:"delay_s"`
	AscendM      float64          `json:"ascend_m"`
	Polyline     [][]float64      `json:"polyline"`
	Roads        []road           `json:"roads"`
	Instructions []instructionOut `json:"instructions"`
	Stats        routeStats       `json:"stats"`
	Loop         *loopInfo        `json:"loop,omitempty"`
	Detour       *detourInfo      `json:"detour,omitempty"` // point_to_point with max_extra_s
	// WaysFound: how many genuinely different routes were found for a ride whose ends are both
	// fixed — an A→B, or an out-and-back to a named turnaround (ADR-055). The client offers
	// "another way there" only when this is above 1, so that the button can never return the
	// identical ride, which is the complaint ADR-055 came from. Absent where it means nothing:
	// a loop and an unnamed out-and-back vary by seed instead.
	WaysFound  int            `json:"ways_found,omitempty"`
	Budget     *budgetInfo    `json:"budget,omitempty"` // duration_s requests only
	OutAndBack *outBackInfo   `json:"out_and_back,omitempty"`
	Energy     *energySummary `json:"energy,omitempty"`   // charging requests only
	Chargers   []charger      `json:"chargers,omitempty"` // charging requests only
	Handoff    handoff        `json:"handoff"`
	GPXURL     string         `json:"gpx_url"`
}

// nearestIdx is the polyline vertex closest to pt, which is how an off-route point (a charger, an
// errand stop) gets a position in route order.
func nearestIdx(coords [][]float64, pt [2]float64) int {
	best, bestKM := 0, math.Inf(1)
	for j, c := range coords {
		if d := haversineKM(c, pt[:]); d < bestKM {
			best, bestKM = j, d
		}
	}
	return best
}

// buildResult assembles the response. stations is nil unless charging was requested; turnIdx is
// the out-and-back turnaround's polyline index, or -1.
func buildResult(id, mode, style string, p *ghPath, loop *loopInfo, ob *outBackInfo, turnIdx int, stops [][2]float64, stations []nrelStation, co *chargingOpts, v *vehicle) *planResult {
	coords := p.Points.Coordinates
	cum := cumulativeKM(coords)
	// GraphHopper's figure is free-flow; this is what the ride actually takes (ADR-045). Everything
	// below quotes or spends rideS, never p.Time.
	freeFlowS := float64(p.Time) / 1000
	rideS := rideTimeS(p, cum)
	roads := roadsOf(p, cum)
	var (
		energy *energySummary
		sites  []charger
		forced []forcedWaypoint
	)
	if turnIdx >= 0 {
		forced = append(forced, forcedWaypoint{idx: turnIdx, pt: lonLat(coords[turnIdx]), label: turnaroundLabel})
	}
	// The stop the rider asked for, not the nearest vertex to it: Apple should send them to the
	// pharmacy door, and the polyline index is only for putting the stops in route order.
	for i, s := range stops {
		forced = append(forced, forcedWaypoint{idx: nearestIdx(coords, s), pt: s, label: stopLabel(i + 1)})
	}
	if co != nil {
		sites = sitesFromStations(stations, acConnectors(v))
		placeOnRoute(sites, coords, cum)
		var sum energySummary
		if style == "efficient" {
			// The ride to a charger already ends at one: cost it, don't plan stops along it.
			sum = energyOnly(v, energyProfile(v, p, cum), rideS, *co, sites)
		} else {
			sum = planCharging(v, sites, energyProfile(v, p, cum), rideS, *co)
			sum.ChargersNearby = len(sites)
		}
		energy = &sum
		for _, c := range sites {
			if c.Stop {
				forced = append(forced, forcedWaypoint{idx: c.idx, pt: c.LonLat, label: chargeLabel(c)})
			}
		}
		sites = selectChargers(sites)
	}
	ins := make([]instructionOut, 0, len(p.Instructions))
	scale := scaleInstructionS(freeFlowS, rideS)
	for _, i := range p.Instructions {
		ins = append(ins, instructionOut{Text: i.Text, DistanceM: math.Round(i.Distance), TimeS: math.Round(float64(i.Time) / 1000 * scale), Sign: i.Sign, Index: i.Interval[0]})
	}
	return &planResult{
		ID:           id,
		Mode:         mode,
		Style:        style,
		DistanceM:    math.Round(p.Distance),
		TimeS:        math.Round(rideS),
		FreeFlowS:    math.Round(freeFlowS),
		DelayS:       math.Round(rideS - freeFlowS),
		AscendM:      math.Round(p.Ascend),
		Polyline:     coords,
		Roads:        roads,
		Instructions: ins,
		Stats:        computeStats(p, cum),
		Loop:         loop,
		OutAndBack:   ob,
		Energy:       energy,
		Chargers:     sites,
		Handoff:      buildHandoff(p, cum, roads, forced, style == "direct"),
		GPXURL:       "/v1/plan/" + id + ".gpx",
	}
}

// errNoLoop means every candidate failed: the start is near the edge of the map or in roadless country.
var errNoLoop = errors.New("no loop found from this start; try another heading or a start further from the coast or border")

type loopTry struct {
	heading float64
	seed    int64
	distM   float64
	path    *ghPath
	stats   routeStats
	score   float64
	err     error
}

// planLoop fans out seed x heading round trips, scores them and returns the best (ADR-010).
func (s *server) planLoop(ctx context.Context, r *planRequest, cm *customModel) (*ghPath, *loopInfo, error) {
	var headings []float64
	if r.HeadingDeg != nil {
		h := *r.HeadingDeg
		headings = []float64{h, math.Mod(h+330, 360), math.Mod(h+30, 360)}
	} else {
		headings = []float64{0, 45, 90, 135, 180, 225, 270, 315}
	}
	seeds := []int64{*r.Seed, *r.Seed + 1}
	// round_trip overshoots its distance by 10-130 %; ask for less, then correct the winner.
	firstDist := r.DistanceM * 0.75

	var tries []*loopTry
	for _, h := range headings {
		for _, sd := range seeds {
			tries = append(tries, &loopTry{heading: h, seed: sd, distM: firstDist})
		}
	}
	s.runTries(ctx, *r.Start, tries, cm, r.DistanceM)

	var best *loopTry
	failed := 0
	for _, t := range tries {
		if t.err != nil {
			failed++
			continue
		}
		if best == nil || t.score < best.score {
			best = t
		}
	}
	if best == nil {
		for _, t := range tries {
			var ge *ghError
			if !errors.As(t.err, &ge) {
				return nil, nil, t.err // engine trouble, not geography
			}
		}
		return nil, nil, errNoLoop
	}
	n := len(tries)

	targetKM := r.DistanceM / 1000
	if math.Abs(best.stats.KM-targetKM)/targetKM > 0.10 {
		retry := &loopTry{heading: best.heading, seed: best.seed, distM: best.distM * targetKM / best.stats.KM}
		s.runTries(ctx, *r.Start, []*loopTry{retry}, cm, r.DistanceM)
		n++
		if retry.err != nil {
			failed++
		} else if retry.score < best.score {
			best = retry
		}
	}
	return best.path, &loopInfo{
		TargetM: r.DistanceM, HeadingDeg: best.heading, Seed: best.seed, Score: math.Round(best.score*1000) / 1000,
		Candidates: n, Failed: failed, RequestedM: math.Round(best.distM),
	}, nil
}

const loopConcurrency = 4

func (s *server) runTries(ctx context.Context, start [2]float64, tries []*loopTry, cm *customModel, targetM float64) {
	sem := make(chan struct{}, loopConcurrency)
	var wg sync.WaitGroup
	for _, t := range tries {
		wg.Add(1)
		sem <- struct{}{}
		go func(t *loopTry) {
			defer wg.Done()
			defer func() { <-sem }()
			req := ghRequest{
				Points:      [][2]float64{start},
				Algorithm:   "round_trip",
				RTDistance:  math.Round(t.distM),
				RTSeed:      t.seed,
				Headings:    []float64{t.heading},
				CustomModel: cm,
			}
			t.path, t.err = s.gh.route(ctx, req)
			if t.err == nil {
				t.stats = computeStats(t.path, cumulativeKM(t.path.Points.Coordinates))
				// A loop shouldn't ride any road twice: spurs cost as much as dirt.
				t.score = loopScore(t.stats, targetM/1000) + 5*t.stats.RepeatedKM/t.stats.KM
			}
		}(t)
	}
	wg.Wait()
}

// points is the sequence GraphHopper routes through: start, any via points in order, then the end.
// A ride being carried on after a detour is start + the rest of its original route (ADR-035).
func (r *planRequest) points() [][2]float64 {
	pts := make([][2]float64, 0, len(r.Via)+len(r.Stops)+2)
	pts = append(pts, *r.Start)
	pts = append(pts, r.Stops...)
	pts = append(pts, r.Via...)
	if r.End != nil {
		pts = append(pts, *r.End)
	}
	return pts
}
