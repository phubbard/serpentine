package main

import (
	"math"
	"sort"
	"strings"
)

// The bike, carried in the plan request (ADR-025). The app owns the garage; the server stays
// stateless, so a rider's hand-edited numbers behave exactly like a catalogue entry. Omitting it
// keeps the Zero SR/S behaviour every build before 2026-09-20 relied on.
//
// Consumption is Wh/km rather than a range claim, because ranges are quoted against speeds
// manufacturers no longer publish (ADR-020) and Wh/km is what the model actually needs.
type vehicle struct {
	Name           string   `json:"name,omitempty"`
	Kind           string   `json:"kind,omitempty"` // "electric" (default); "combustion" is not planned for yet
	UsableKWh      float64  `json:"usable_kwh,omitempty"`
	CityWhPerKM    float64  `json:"city_wh_per_km,omitempty"`
	HighwayWhPerKM float64  `json:"highway_wh_per_km,omitempty"`
	ACkW           float64  `json:"ac_kw,omitempty"`
	DCkW           float64  `json:"dc_kw,omitempty"`
	Connectors     []string `json:"connectors,omitempty"`
}

// srs is the bike this app was built around, and the default when a request names no vehicle:
// 15.1 kWh nominal, 171 mi city / 116 mi highway, 6.6 kW onboard, J1772 (ADR-008, ADR-014).
func srs() vehicle {
	return vehicle{
		Name: "Zero SR/S", Kind: "electric", UsableKWh: 15.1,
		CityWhPerKM:    15.1 / (171 * 1.609344) * 1000,
		HighwayWhPerKM: 15.1 / (116 * 1.609344) * 1000,
		ACkW:           6.6,
		// TESLA is here because today's behaviour assumes the Tap adapter for Tesla destination
		// chargers (ADR-014). Adapters are really a fact about the rider, not the bike (ADR-020),
		// so the app's garage will send what its owner actually carries.
		Connectors: []string{"J1772", "TESLA"},
	}
}

// NREL's connector vocabulary, verified against the API 2026-09-19. NACS is not a value it accepts:
// Tesla hardware is "TESLA", split by charging level (ADR-020).
var nrelConnectors = map[string]bool{"J1772": true, "J1772COMBO": true, "CHADEMO": true, "TESLA": true}

// dcConnector reports whether a connector is a DC fast one.
func dcConnector(c string) bool { return c == "J1772COMBO" || c == "CHADEMO" }

func (v *vehicle) normalize() error {
	if v.Kind == "" {
		v.Kind = "electric"
	}
	if v.Kind != "electric" {
		return badf(`vehicle kind %q is not supported yet; only "electric"`, v.Kind)
	}
	if v.Name == "" {
		v.Name = "your bike"
	}
	if v.UsableKWh <= 0 || v.UsableKWh > 60 {
		return badf("vehicle usable_kwh must be between 0 and 60")
	}
	if v.CityWhPerKM <= 0 || v.HighwayWhPerKM <= 0 {
		return badf("vehicle needs city_wh_per_km and highway_wh_per_km above zero")
	}
	if v.CityWhPerKM > 600 || v.HighwayWhPerKM > 600 {
		return badf("vehicle consumption above 600 Wh/km is not a motorcycle")
	}
	if v.ACkW < 0 || v.ACkW > 25 || v.DCkW < 0 || v.DCkW > 400 {
		return badf("vehicle charge rates are out of range")
	}
	if len(v.Connectors) == 0 {
		v.Connectors = []string{"J1772"}
	}
	for _, c := range v.Connectors {
		if !nrelConnectors[c] {
			return badf("connector %q is not one NREL knows: J1772, J1772COMBO, CHADEMO, TESLA", c)
		}
	}
	// Sorted so two requests naming the same bike hash to the same cache key.
	sort.Strings(v.Connectors)
	// A bike that can only fast-charge would be sent to Level 2 posts it cannot use — the LiveWire
	// ONE is exactly this case. Refuse rather than plan a ride that strands someone (ADR-025).
	if v.ACkW < 2 && !v.acConnectors() {
		return badf("%s charges too slowly on AC to plan Level 2 stops, and DC fast charging isn't planned yet", v.Name)
	}
	return nil
}

// acConnectors reports whether any of the bike's connectors is one we currently search for: Level 2
// AC. DC planning is the next step and will widen this (ADR-025).
func (v *vehicle) acConnectors() bool {
	for _, c := range v.Connectors {
		if !dcConnector(c) {
			return true
		}
	}
	return false
}

// acConnectors is the bike's Level 2 plugs, the ones station selection reads today.
func acConnectors(v *vehicle) []string {
	if v == nil {
		return nil
	}
	var out []string
	for _, c := range v.Connectors {
		if !dcConnector(c) {
			out = append(out, c)
		}
	}
	return out
}

// searchConnectors is what goes to NREL. Today only the AC ones, because station parsing reads
// Level 2 units; DC connectors are carried in the vehicle and ignored here until that changes.
func (v *vehicle) searchConnectors() string {
	var out []string
	for _, c := range v.Connectors {
		if !dcConnector(c) {
			out = append(out, c)
		}
	}
	if len(out) == 0 {
		out = []string{"J1772"}
	}
	return strings.Join(out, ",")
}

// --- consumption (ADR-054) -----------------------------------------------------------------
//
// Consumption is drag plus rolling plus a per-hour auxiliary draw, not a straight line between the
// bike's two catalogue numbers. The straight line was measured wrong in both directions on the same
// bike: 31 % high in Eco city traffic (2026-11-06) and 13 % low on a 93 %-freeway run at a median
// 68.8 mph (2026-12-12), which is a wrong curve rather than a wrong constant. It also flattened
// above 100 km/h posted, so it had nothing left to say about the speeds that cost the most.
//
// The catalogue still drives everything. Nothing new is asked of a rider or of vehicles.json:
// CdA is *solved* so the curve passes through HighwayWhPerKM at the speed that figure is quoted
// at, and the stop-start term is solved so it passes through CityWhPerKM. Both the old model and
// this one honour the same two anchors; they differ between them, and decisively above them.
//
// Solving CdA rather than guessing it is what makes this robust. Whatever is wrong in the rolling
// and auxiliary priors is absorbed into CdA so that the anchor still holds, and the extrapolation
// barely moves: sweeping Crr 0.014-0.020, mass 290-350 kg, aux 120-300 W and efficiency 0.85-0.90
// moves the predicted 80 mph consumption by under 2 % (docs/calibration.md).

// aeroSpeedFactor is applied on grade-separated road, and it is not a speeding allowance.
//
// Drag needs the *mean square* speed; a route only knows one representative speed per segment. On
// the 2026-12-12 ride the freeway kilometres averaged 0.99x the posted limit and had an RMS of
// 1.17x it — the slow patches at ramps and in traffic pull the mean down to the sign while the
// cruising stretches keep dominating v². Feeding a mean into a square therefore under-charges every
// freeway, by about a third of the aero term. 1.15 is that gap, rounded down, from one ride.
//
// Deliberately not applied at grade: there the gap between posted and ridden runs the other way
// (0.40x posted measured on the same ride's arterials) and stopStartWhPerKM already carries the
// cost of the interruptions that cause it.
const aeroSpeedFactor = 1.15

// rollingWhPerKM is rolling resistance and drivetrain loss: constant with speed.
func rollingWhPerKM() float64 {
	return rollingCrr * riderMassKG * gravity * 1000 / joulesPerWh / driveEfficiency
}

// auxWhPerKM is the hotel load — DC-DC, lights, controller — spread over the distance it is
// covering. It is per *hour*, so it matters in town and vanishes on a motorway.
func auxWhPerKM(speedKMH float64) float64 {
	return auxiliaryW / (math.Max(speedKMH, minModelKMH) / 3.6) * 1000 / joulesPerWh
}

// dragArea is CdA in m², solved from the bike's own highway figure. Clamped: a rider may type a
// highway consumption so low that the physics has no room for any frontal area at all, and a
// negative CdA would make consumption *fall* with speed.
func (v *vehicle) dragArea() float64 {
	vh := anchorHighwayKMH / 3.6
	budget := v.HighwayWhPerKM - rollingWhPerKM() - auxWhPerKM(anchorHighwayKMH)
	cda := budget / (0.5 * airDensityKGM3 * vh * vh * 1000 / joulesPerWh / driveEfficiency)
	return math.Max(cda, minDragArea)
}

// cruiseWhPerKM is what steady riding at this speed costs, with no interruptions.
func (v *vehicle) cruiseWhPerKM(speedKMH float64) float64 {
	s := math.Max(speedKMH, minModelKMH)
	vms := s / 3.6
	aero := 0.5 * airDensityKGM3 * v.dragArea() * vms * vms * 1000 / joulesPerWh / driveEfficiency
	return rollingWhPerKM() + aero + auxWhPerKM(s)
}

// stopStartWhPerKM is the energy a full city arterial's interruptions cost, per kilometre: the
// kinetic energy thrown away slowing for a signal and not recovered by regen, plus the cost of
// getting back up to speed. Solved from the bike's city figure, so a rider's own number sets it.
//
// anchorCityKMH is the average speed of a city drive cycle *including* its stops, which is lower
// than the speed the bike actually cruises at between them. That makes this term absorb a little
// of the aero it should have charged separately — it errs high, which is the safe direction here,
// and the 2026-11-06 ride implied ~17.6 Wh/km against the 19.7 this derives for the SR/S.
func (v *vehicle) stopStartWhPerKM() float64 {
	return math.Max(0, v.CityWhPerKM-v.cruiseWhPerKM(anchorCityKMH))
}

// consumptionWhPerKM is the whole curve for one segment: cruise at the segment's speed, plus the
// interruption cost scaled by the SAME signals-per-kilometre claim that drives the ADR-045 time
// allowance. Sharing that table is the point — the two models can never disagree about how often
// a road makes you stop, and one logged ride recalibrates both.
func (v *vehicle) consumptionWhPerKM(speedKMH float64, roadClass, density string) float64 {
	speed := speedKMH
	if delayGroup(roadClass) == "" {
		speed *= aeroSpeedFactor
	}
	stops := interruptionSPerKM(roadClass, density) / delaySPerKM["arterial"]["city"]
	return v.cruiseWhPerKM(speed) + v.stopStartWhPerKM()*stops
}

func (v *vehicle) segmentKWh(km, speedKMH, dEleM float64, roadClass, density string) float64 {
	e := km * v.consumptionWhPerKM(speedKMH, roadClass, density) / 1000
	if dEleM > 0 {
		e += dEleM * climbKWhPerM
	} else {
		e += dEleM * descentKWhPerM // negative: regen
	}
	return e * consumptionMargin
}

// chargeMinutes to go from socFrom to socTo at a station advertising stationKW (0 = unknown).
// Flat rate, deliberately: a real curve tapers, and the assumption is stated in the app (ADR-020).
func (v *vehicle) chargeMinutes(socFrom, socTo, stationKW float64) float64 {
	if socTo <= socFrom {
		return 0
	}
	kw := v.ACkW
	if stationKW > 0 {
		kw = math.Min(kw, stationKW)
	} else {
		kw = math.Min(kw, defaultStationKW)
	}
	if kw <= 0 {
		return 0
	}
	return (socTo - socFrom) * v.UsableKWh / (kw * chargeEfficiency) * 60
}
