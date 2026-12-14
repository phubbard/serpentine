# Calibration: turning the estimates into measurements

Three numbers in this project started as honest guesses that had never met a real ride. They are all
written to err in the safe direction, which is not the same as being right.

**Status: two rides logged (2026-11-06, 2026-12-12), none of the three constants changed yet.**
Both are written up below. The first confirmed the *structure* of the time allowance and showed the
remaining error runs optimistic; the second, a fast freeway run, found the allowance very nearly
right and the **energy** model 13 % optimistic before its safety margin — the first measurement it
has ever had at highway speed, and the margin covered the whole of it.

The two rides together say something neither says alone: **the energy model's error changes sign
with speed**, 31 % high in Eco city traffic and 13 % low at 50 mph average. That is the signature of
a wrong curve, not a wrong constant, which is why nothing has moved yet.

## What to record

Ride any loop the app plans, with the plan saved so the predicted figures survive, and record:

| | why |
|---|---|
| The plan's `id`, and its `time_s`, `free_flow_time_s`, `delay_s`, `distance_m`, `stats` | `stats` carries the road-class × urban-density kilometres the time allowance is computed from, so the fit can be solved rather than guessed at. Keep the whole JSON. |
| Wall-clock start and finish, and **time spent stopped** (fuel, coffee, photographs, lights at a level crossing) | The allowance models riding, not the rider. Moving time is what to compare; total time without the stops subtracted is useless. |
| Indicated SoC at start and finish, to the percent | The energy model's only real check. |
| Charge stops: arrival SoC, departure SoC, minutes on the plug, and the station's rated kW | Separates a wrong consumption figure from a wrong charge-rate assumption. |
| Weather, roughly: temperature, wind, wet or dry | A cold headwind will not be in the model and should not be fitted into it. |
| **Ride mode** (Eco / Sport / Rain / Custom) | Eco caps acceleration and raises regen, so it moves *both* numbers at once: the same roads come out slower *and* cheaper than in Sport. **The MBB log does name it** — `Changing riding mode to 4,  SanD` — and `calibrate_ride.py` reads it, so `--mode` is now only for a ride with no MBB log. (This row used to say the mode had to be written down by hand. It was wrong; the line was there all along.) |

A GPX track log at 1 Hz with `<time>` on every point is worth more than everything above put
together, and `tools/calibrate_ride.py` turns one into the whole fit:

```
tools/calibrate_ride.py ride.gpx --mbb <MBB>.bin --bms <BMS>.bin --pack-kwh 12.2
```

`--pack-kwh` is what turns an SoC drop into Wh/km; without it the tool prints the point drop and
stops. The MBB export is the `_6.bin` of a Zero log pull and the BMS is the `_10.bin` — read the
ASCII at offset 0x0d of each rather than trusting the numbers, which are slot indices.

It map-matches the track onto the production graph (`/match` on axiom:8989), so `road_class` and
`urban_density` come from the same source the planner uses, and prints measured delay per class
against the rates in `server/timing.go`. Given the Zero logs it also subtracts the time the bike
was keyed off and reads the SoC drop.

Two things that look like details and are not:

- **Map-match the track; do not re-plan the route.** The rates have to be fitted on the roads
  actually ridden. A ride the planner would not have chosen is the *most* informative kind, because
  it probes the classes where the desk estimate had least to go on.
- **Take distance, measured time and free-flow time from the same intervals.** Taking kilometres
  from the matched path and seconds from the track puts a different denominator under each and
  manufactures garbage — it produced a confident −84 s/km on one class and 70 s/km on a freeway
  before being caught. The tool does a single pass over track intervals for exactly this reason.

## First measured ride — 2026-11-06, San Diego, 42.6 km

The first ride logged against the model. A Beeline GPX at 1 Hz (3254 points, every one timestamped)
plus the bike's own MBB and BMS logs, **Eco mode**, Friday 15:00–16:14 local.

The bike log is what makes it a measurement rather than an anecdote. The track showed three stops
of 124 s, 106 s and 150 s between 23:07 and 23:11 UTC that could have been traffic signals; the MBB
log says `State change from RUN to STOP` at 23:07:05, `Hibernating for 3600 sec`, then `Board was
reset. Source: Hib Wake Pin` at 23:12:24. The bike was parked, and the Beeline — a separate device
with its own battery — kept logging. Without that, 6.2 minutes of parking would have been fitted
into the signal-delay rate.

Riding time, parking removed: **67.5 min against GraphHopper's 44.4 min free-flow, +52 %.** Our
allowance predicted 57.5 min, so it closes a bit over half the gap.

| class/density | km | measured s/km | model s/km | ratio |
|---|---|---|---|---|
| arterial/residential | 24.45 | 34.7 | 24.5 | **1.42** |
| arterial/rural | 8.91 | 9.8 | 5.0 | **1.97** |
| arterial/city | 3.10 | 48.4 | 36.0 | **1.34** |
| local/residential | 0.38 | 9.0 | 8.0 | 1.12 |
| freeway/residential | 1.66 | 1.2 | 0 | — |
| freeway/rural | 3.77 | 69.9 | 0 | — |

**What this settles.** The *shape* is right. `freeway/residential` measured 1.2 s/km against a
modelled 0, which is the grade-separated rule confirmed. The three arterial rows order correctly
(city > residential > rural) and all three want the same correction to within a factor of 1.5,
which is what you want to see from a model whose structure is sound and whose scale is off.

**What it does not settle: the rates.** Every one of those ratios is an *upper* bound, for three
independent reasons, and the tool cannot separate them from one ride:

1. **Friday 15:00–16:14 is the worst hour of the week** on a San Diego arterial. We have no
   time-of-day input and never will (principle 1 forbids live traffic), so the rates have to
   represent a *typical* ride, not the peak. Fitting them here would make every Sunday ride read late.
2. **Eco mode** caps acceleration, and the launch from a signal is precisely what the per-km signal
   term is modelling. Some unknown share of the 1.42 is the ride mode.
3. **`freeway/rural` is congestion, not structure.** That row is 5.4 km of I-805 ("Jacob Dekema
   Freeway", posted 104–106 km/h) ridden at a median 18 mph at 16:05 on a Friday. It contributes
   4.4 min of the 10 min residual all by itself, and it is the one thing here we deliberately refuse
   to model. Do not let it pull the arterial rates up.

So: **the rates were not revised on this ride.** What it establishes is that they are not
over-corrected — the suspicion that prompted the class × density split in ADR-045 — and that the
error that remains is in the optimistic direction, which is the wrong direction per ADR-018.

**Next:** the same loop in Sport on a Sunday morning, which separates causes 1 and 2 at a stroke,
and one rural-twisty ride, where `arterial/rural` carries the kilometres instead of 8.9 of them.

## Second measured ride — 2026-12-12, San Diego → Vista, 54.6 km

A fast group ride, and the first thing this project has ever logged at highway speed. Beeline GPX at
1 Hz (2216 points), both bike logs, Saturday 10:25–11:06 local. **Mode 4 "SanD"** — a custom mode,
read off the MBB, not Eco.

| | |
|---|---|
| distance | 54.59 km / 33.9 mi, 41.2 min |
| speed | median 68.8 mph (5 s smoothed), p90 81.5, max 85.7; **46 % of the ride above 70 mph** |
| road mix | 51.4 km freeway, 2.0 km arterial/residential, 1.0 km arterial/city — **93 % grade-separated** |
| elevation | 113 m → 74 m, +422 m climb / −461 m descent |

### Ride time: +3 %, and two errors cancelling

**40.2 min measured against 39.0 min free-flow.** The allowance would have added 83 s; the ride lost
71 s. That is the first time it has come out on the conservative side, and the reason is that almost
all of this ride is road the allowance correctly charges nothing for.

| class/density | km | measured s/km | model s/km | ratio |
|---|---|---|---|---|
| freeway/rural | 26.01 | −1.2 | 0 | — |
| freeway/residential | 24.70 | −6.4 | 0 | — |
| arterial/residential | 1.96 | 128.5 | 24.0 | **5.35** |
| arterial/city | 1.00 | 31.8 | 36.0 | 0.88 |
| freeway/city | 0.66 | −33.8 | 0 | — |

The negative freeway rows are not a defect. Free-flow is 90 % of the posted limit, and this rider
sat at or above the limit, so the engine's own estimate was already a little pessimistic — which is
the grade-separated rule confirmed again, now on 51 km instead of 1.7.

The `arterial/residential` row is 1.96 km ridden at 11.2 mph and should not be fitted to. **On a
group ride the MBB cannot tell a regroup from a traffic light**: the bike stays keyed on while a
group waits at an on-ramp, so `off_intervals` sees nothing and the wait lands in the signal-delay
rate — the same failure the MBB log was introduced to prevent for parking. Fit arterial rates from
solo rides.

### Energy: the first highway measurement, and the margin paid for it

**SoC 80 % → 40 % = 4.88 kWh** of the 12.2 kWh nominal pack over 54.59 km: **89.4 Wh/km**
(144 Wh/mi). Integer SoC is ±2.2 Wh/km over this distance, so the number is real.

Against the model, for the route actually ridden rather than against a catalogue figure:

| | kWh | Wh/km | vs measured |
|---|---|---|---|
| model, physics only | 4.33 | 79.2 | **−13 %** |
| model as shipped (×1.10 margin) | 4.76 | 87.2 | −3 % |
| **measured** | **4.88** | **89.4** | — |

The shipped model is within 3 %, and that is the bad news rather than the good news: it got there by
spending the whole of `consumptionMargin`. The margin is for the unknown — a headwind, a cold pack,
a pillion — and on this ride there was none of it left. A slightly faster group strands somebody.

**Why, structurally.** `kwhPerKM` interpolates linearly between city and highway consumption by
**posted** speed and flattens at `highwaySpeedKMH = 100` km/h. 41.2 km of this route is posted
104 km/h, so every one of those kilometres is priced at the flat highway figure however it is
ridden; and drag goes as the square of *actual* speed, which at a p90 of 81.5 mph on a 65 mph road
is (81.5/70)² ≈ 1.36 on the aero term that figure is anchored to. Above 100 km/h posted the curve
has nowhere left to go.

By speed band, which is the same point measured rather than argued:

| band | km | Wh/km |
|---|---|---|
| ≥ 60 mph | 39.9 | **98** |
| 20–60 mph | 11.7 | 84 |
| < 20 mph | 3.1 | — (under one SoC point) |

**The capacity question does not rescue it.** If SoC is a percentage of the 14.4 kWh maximum rather
than the 12.2 nominal, measured becomes 5.76 kWh and the model looks *worse*, not better. That
unresolved question moved the November result toward agreement and moves this one away; the
conclusion here is robust to it either way.

**Elevation behaved.** +422 m / −461 m netted **+0.31 kWh** — positive despite net descent, because
climb costs four times what descent returns. Working as designed, and not implicated in the 13 %.

### The gotcha that nearly ruined this: the BMS clock

**The BMS RTC was 21 minutes behind the GPS and the MBB.** Nothing in the log says so. The first run
of `calibrate_ride.py` silently aligned the ride's discharge onto the wrong stretch of track and
reported **101 Wh/km with the last third of the ride consuming nothing at all** — a plausible-looking
number with an obvious tell that is only obvious once you are looking for it.

The tool now fits the offset instead of assuming it, by correlating SoC drop against distance
covered: on this ride r = +0.97 at 21 min and below +0.35 everywhere outside ±4 min, so it is not a
delicate fit. It prints the offset and warns loudly if r < 0.8. The MBB clock, for what it is worth,
agreed with the GPS to the second — so a skew in one log is no reason to distrust the other.

`soc_records` also now gates on the min/max/mean cell millivolts at payload offsets 14/16/18 being
sane. The entry scan is a byte hunt for `0xb2` framing and turns up false positives; one of them
claimed 65520 mV per cell and an in-range SoC, which the old percent-only filter let straight
through.

### What to log next

A sustained 70–80 mph run with **no** surface-street sections, solo. That isolates the aero term
from everything else and gives the third point a curve needs. Two rides at two speeds in two modes
cannot pin a curve, and fitting a constant to either one would make the other worse.

## 1. The ride-time allowance (ADR-045)

**Current values**, in `server/timing.go` — seconds of delay per kilometre:

| | city | residential | rural |
|---|---|---|---|
| arterial (trunk/primary/secondary/tertiary) | 36 | 24 | 5 |
| local streets | 10 | 8 | 3 |

plus 12 s/km over curvy road (curvature < 0.94), and nothing at all on grade-separated road.

**How to fit it.** `delay_s` is linear in the per-class kilometres, so each logged ride gives one
equation:

```
moving_time − free_flow_time_s  =  Σ (km in class c at density d) × rate[c][d]  +  curvy_km × rate_curvy
```

Two or three rides with genuinely different mixes — one urban, one rural-twisty, one mixed — are
enough to pin the rates that matter rather than solving a seven-unknown system from one ride. Fit
the arterial row first: it carries most of the error and most of the kilometres.

**What good looks like.** Predicted within ~10 % of moving time, and **biased late rather than
early** — ADR-018's rule is that coming in under is fine and running over is a broken promise, so a
tie goes to the slower estimate.

**Superseded external check.** Beeline quoted 26.1 mph for a 26.5 mi route around Del Mar on
2026-11-06, against our 26.3 mph for a 23.2 mi loop in the same area, and that agreement was the
only evidence the allowance had. The ride above measured the same corridor directly at **23.5 mph
including signals**, so the Beeline number is now the less reliable of the two: it was a different
route, and it is still **not known** whether their figure is traffic-aware. Two planners agreeing
was never calibration — it is two desk estimates landing in the same decade.

## 2. `budgetSpeedKMH` (ADR-018)

**Current value: 42 km/h**, in `server/plan.go`. It is only the *first* distance guess for a
`duration_s` request; `planForBudget` then rescales against the route's own corrected time, up to
three attempts. It still matters, because a guess that is badly high can run out of attempts while
still overrunning — which is exactly what 55 did once rides started being charged for signals.

**How to fit it.** Nothing to measure directly. Once the time allowance is fitted, take the low end
of the corrected average speed across a spread of real plans and use that. Low on purpose: the loop
grows a short ride happily and shrinks a long one grudgingly.

**Known rough edge.** The shortest loop the API will plan is 20 km (`minLoopM`), and in town 20 km
is over half an hour once the allowance is applied — so the shortest budget the API accepts, 30
minutes, can be unsatisfiable. The plan reports this in `budget.note` rather than overrunning
silently or routing below the documented minimum. If it turns out to annoy anyone, the fix is to
lower `minLoopM`, which is a loop-quality question, not a timing one.

## 3. The energy model (ADR-008, ADR-014)

**Current values**, in `server/energy.go` and the catalogue entry `zero-srs-2020`:

- `climbKWhPerM = 0.00103`, `descentKWhPerM = 0.00026` (~30 % regen)
- `consumptionMargin = 1.10`, `chargeEfficiency = 0.90`
- the 2020 SR/S at 14.4 kWh max / 12.2 nominal, 6.0 kW AC, J1772 only

The desk estimate for the 2020 bike is roughly 47 / 77 Wh/km city / highway, and the catalogue note
already suspects it of being about 5 % optimistic.

**How to fit it.** `SoC_start − SoC_finish` times usable kWh is the measured consumption. Compare it
with the plan's `energy` figure *before* `consumptionMargin` is applied, so the physics and the
safety margin are fitted separately — a margin that is quietly absorbing a modelling error is a
margin that is not there when it is needed. Climb and descent terms need a ride with real elevation
to separate them from the flat consumption rate; a flat ride cannot do it.

**What good looks like.** Predicted consumption within ~10 % of measured, and the margin still
intact on top. Per principle 4 this one is conservative on purpose: being wrong here loses trust
faster than a bad route, and an optimistic charge plan strands somebody.

**First measurement, 2026-11-06 (Eco).** The BMS logs SoC as integer percent every ~185 s, at
payload offset 20 of its type-`0x4b` record. Over the ride: **65 % → 49 %, 16 points**, which on the
12.2 kWh nominal pack is **1.95 kWh** over 42.6 km — about **46 Wh/km**.

The model predicts 2.81 kWh for the same route, or 2.55 kWh with `consumptionMargin` removed. So the
physics term alone is **~31 % high**, and the model as shipped is ~44 % high.

**This is not a reason to loosen it.** Four things have to be resolved first, and all of them push
the same way:

- **Eco mode** raises regen and caps acceleration. A Sport-mode ride on these roads would consume
  materially more, and Sport is what the model has to be safe for.
- **23.5 mph average with constant stop-start** is the most regen-favourable riding there is. Zero's
  161 mi city rating comes from a standardised cycle, not from Friday traffic.
- **Which capacity SoC is a percentage of** is unconfirmed. Against the 14.4 kWh max rather than the
  12.2 nominal, measured becomes 2.30 kWh and the pre-margin error drops to ~11 %. That single
  unresolved question moves the answer by a third.
- **Integer percent** on a 12.2 kWh pack is ±0.12 kWh per point, and the last 6.5 min of the ride
  went unlogged (SoC sat at 49 from 23:55), so the true drop may be 17 points.

The asymmetry matters: an over-cautious energy model costs somebody a charge stop they didn't need,
and an optimistic one leaves them on the hard shoulder. **Loosening it needs several rides including
Sport and sustained highway.**

**Retired by the 2026-12-12 ride:** this section used to end "the 76.6 Wh/km highway figure has still
never met a real ride at all". It has now, and it came out **optimistic** — the physics term 13 %
under measured, with the safety margin absorbing all of it. Read the paragraphs above with that in
mind: everything they say about the model being too cautious is about Eco-mode city riding, and the
sign reverses at speed.

**One tooling gap:** `/match` returned 2D coordinates, so the climb and descent terms could not be
checked here. Request elevation from the match endpoint before fitting those.

## Where the answers go

- New constants → the files above, with the measured basis in the comment, *not* a bare number.
- The reasoning and the measurement → a note on ADR-045 (time) or ADR-014 (energy) in
  `docs/DECISIONS.md`. Append; don't rewrite.
- The one-line status → `CLAUDE.md`, and the Memento page `/projects/serpentine.md`.
- Anything that cost more than ten minutes to find out → `infra/README.md`.
