package main

// The energy model (ADR-008, ADR-014, ADR-025). Conservative on purpose: being wrong here loses
// trust faster than a bad route. The bike-specific half lives in vehicle.go; these are the physics
// and the safety margin. Fit them to a real ride log when one exists.

const (
	// Physics and margins, not bike specs — the bike comes in the request (ADR-025).
	defaultSpeedKMH = 70.0 // when max_speed is missing

	// The drag model (ADR-054). These are priors, not fitted values; vehicle.dragArea solves CdA
	// against the bike's own highway figure, which absorbs most of the error in any of them.
	riderMassKG     = 320.0 // bike + rider + gear; the same figure climbKWhPerM assumes
	airDensityKGM3  = 1.20  // sea level, ~20 °C
	rollingCrr      = 0.017 // motorcycle tyres on asphalt
	driveEfficiency = 0.90  // motor + controller + belt
	auxiliaryW      = 200.0 // DC-DC, lights, controller
	gravity         = 9.81
	joulesPerWh     = 3600.0

	// The speeds the catalogue's two numbers are quoted at. 70 mph is where manufacturers quote a
	// highway range; a city range comes from a drive cycle averaging about 32 km/h with its stops.
	anchorHighwayKMH = 70 * 1.609344
	anchorCityKMH    = 32.0

	// Floors. minModelKMH keeps the per-hour auxiliary term from diverging as speed goes to zero,
	// and minDragArea keeps a rider's implausibly low highway figure from inverting the curve.
	minModelKMH = 8.0
	minDragArea = 0.05

	// Lifting ~320 kg (bike + rider + gear) 1 m is 0.00087 kWh; /0.85 drivetrain. Regen on
	// descents returns ~30 % of the potential energy.
	climbKWhPerM   = 0.00103
	descentKWhPerM = 0.00026

	consumptionMargin = 1.10 // on everything above

	chargeEfficiency = 0.90
	defaultStationKW = 6.6 // when NREL doesn't publish power
)

// energyProfile returns cumulative kWh at every polyline vertex, floored at zero (regen on an
// opening descent can't charge a full pack).
func energyProfile(v *vehicle, p *ghPath, cum []float64) []float64 {
	coords := p.Points.Coordinates
	speed := make([]float64, len(coords))
	for i := range speed {
		speed[i] = defaultSpeedKMH
	}
	for _, d := range p.Details["max_speed"] {
		if d.IsNum && d.Num > 0 {
			for i := d.From; i < d.To && i < len(speed); i++ {
				speed[i] = d.Num
			}
		}
	}
	// Road class and density come from the same path details the ADR-045 time allowance reads, so
	// a segment that the timing model calls a signalised arterial is charged for those signals here
	// too. Missing density is treated as rural by interruptionSPerKM, for the reason stated there.
	class := vertexStrings(p, "road_class", len(coords))
	density := vertexStrings(p, "urban_density", len(coords))

	out := make([]float64, len(coords))
	for i := 1; i < len(coords); i++ {
		dEle := 0.0
		if len(coords[i]) > 2 && len(coords[i-1]) > 2 {
			dEle = coords[i][2] - coords[i-1][2]
		}
		out[i] = out[i-1] + v.segmentKWh(cum[i]-cum[i-1], speed[i-1], dEle, class[i-1], density[i-1])
		if out[i] < 0 {
			out[i] = 0
		}
	}
	return out
}

// routeKWh is what this route costs the bike, start to finish. The same walk the charge planner
// does, when only the total is wanted.
func routeKWh(v *vehicle, p *ghPath) float64 {
	e := energyProfile(v, p, cumulativeKM(p.Points.Coordinates))
	if len(e) == 0 {
		return 0
	}
	return e[len(e)-1]
}
