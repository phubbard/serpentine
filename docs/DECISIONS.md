# Decisions

Short ADRs. Append new ones; amend old ones with a dated note rather than rewriting.

## ADR-001 · 2026-09-17 · GraphHopper, self-hosted, not Valhalla/OSRM/hosted API

GraphHopper 11 custom models expose `curvature`, `max_speed`, `urban_density`, `road_class`,
`surface`, `average_slope` as JSON rules; `round_trip` and alternatives are built in; Kurviger is
proof the stack works for this exact use. Valhalla has no curvature costing (C++ fork needed); OSRM
Lua profiles can't see way geometry. Hosted Kurviger API needs a paid GraphHopper plan plus an
unpublished add-on and on-screen attribution. Axiom has 128 GB, so self-hosting is free.

## ADR-002 · 2026-09-17 · Axiom hosts it; Caddy on the Pi 5 fronts it

Fleet per Memento: Pi 5 (8 GB) is serve-only at best, NAS (32 GB, weak CPU) is the fallback,
axiom is the only box with headroom next to a 71 GB LLM. Nothing new opens on the UCG-Max; one more
Caddy site block on the existing 443.

## ADR-003 · 2026-09-17 · LM (hybrid) preparation, not CH, not pure flexible

CH would freeze the weighting and forbid per-request `custom_model`. Pure flexible A* on 200–300 km
loops takes seconds-to-tens-of-seconds. LM gives ~10× over flexible while allowing per-request
models that only tighten (multipliers ≤ 1). Consequence: every rule in `serpentine.json` is a
penalty; "prefer curvy" is written as "penalise straight".

## ADR-004 · 2026-09-18 · Apple Maps handoff for voice nav; Ferrostar deferred

No third-party access to Apple's guidance engine or Siri voice exists. iOS 18.4 unified URL supports
repeated `waypoint=` and `start=N`. Cost: Apple re-routes between waypoints, treats each as a stop,
~13-stop UI cap. Ship this first; measure how often Apple leaves the intended road (Phase 0). Only if
that measurement is bad, add Ferrostar (BSD, custom route provider, AVSpeech voice) — which drags in
MapLibre and therefore self-hosted tiles to preserve the one-host rule. Mapbox Nav SDK rejected:
removed custom routing providers in v3 and bills per MAU.

## ADR-005 · 2026-09-18 · Out-and-back = two routes with an area penalty  *(tentative)*

GraphHopper OSS has no `avoid_edges`. Plan: route out to the turnaround; compute the return with a
per-request `custom_model` using `in_area_*` rules over a buffered polygon of the outbound polyline
(GraphHopper supports `areas` in custom models), `multiply_by 0.1` inside the buffer. Verify that
`areas` works in LM mode as a tightening rule; if not, fall back to a heading-constrained
alternative. Revisit after Phase 0.

## ADR-006 · 2026-09-18 · Phone talks to one host; server in Go; MapKit for display

Paul's privacy rule: an app talks to the service it is for and nothing else. So NREL, GraphHopper,
elevation all sit behind `serpentine.phfactor.net`, and the map on the phone is MapKit (no Mapbox,
no MapLibre tiles from a CDN). Server is Go for a single static binary with stdlib HTTP, matching
the no-dependencies stance; Python stays for tooling. *Tentative on Go vs Flask — Paul to confirm.*

## ADR-007 · 2026-09-18 · Custom model file is `serpentine.json`

GraphHopper ships a built-in `motorcycle.json` and refuses a user file with the same name
(`Custom model file name 'motorcycle.json' is already used for built-in profiles`). Profile name in
the API stays `motorcycle`.

## ADR-008 · 2026-09-18 · SR/S energy model assumptions

17.3 kWh max / 15.1 kWh nominal; 116 mi highway / 171 mi city; J1772 AC only, 6.6 kW stock, 12.6 kW
with the Rapid Charger module but assume 6.6 kW at public L2 (most pedestals are 32–40 A); Tesla
destination chargers usable via Tesla Tap Mini (not Superchargers); no CCS until Zero's 2027 option.
Charger filter: NREL `ev_connector_type` in {J1772, TESLA} and `ev_charging_level` Level 2. Twisty
consumption assumed between city and highway figures until a ride log says otherwise.

## ADR-009 · 2026-09-18 · Tune per request; `serpentine.json` is a base profile

Supersedes the "changing multipliers = restart" assumption in CLAUDE.md. GraphHopper 11 writes
`name|Profile.getVersion()` for every profile into the graph properties; the version hashes the
profile hints, which include the resolved custom model. On load, any mismatch throws `Profiles do not
match` — a full re-import (~25 min), not a restart. `profiles_lm[].preparation_profile` shares
landmarks but the served profile is still hashed, so it doesn't help.

So: `serpentine.json` is a conservative base (access, surface, road class, density, curvature,
speed) changed only when re-importing anyway. All tuning — twistiness slider, per-ride preferences,
the Phase 0 "rides Paul would choose" work — is a per-request `custom_model` that serpentine-api
layers on. LM allows that as long as every multiplier is ≤ 1. Cost: LM's heuristic gets looser the
more a request tightens, so queries slow down; measured headroom is large (loops 35–200 ms vs 3 s
target). v0.2 of the base (this import) splits `TRACK` out to 0.1.

## ADR-010 · 2026-09-18 · Loops: generate candidates and score, don't trust one round_trip

GraphHopper's `round_trip` builds a triangle of beeline vertices and snaps each to the nearest
drivable edge. Observed on the first import: 150 km requests return 163–349 km; from downtown SD
every east/south heading fails because a vertex lands in Mexico (outside the extract); seed 1 heading
45 snapped a vertex onto Marron Valley Road (a border track) that no weighting change routed around;
Ramona loops were good rides but crossed Clairemont on Genesee. serpentine-api will fan out ~6–12
seed × heading requests (each 35–200 ms), request `details`, score each on the share of
track/unpaved/city/trunk distance and on distance error, retry with a scaled `round_trip.distance`
to hit the target within ~10 %, and return the best. The scoring rules are serpentine's, not
GraphHopper's, and they're the natural home for the traffic proxy later.

*Amended 2026-09-18:* round_trip can leave **spurs** — ride up a road to a turning point and back
(Palomar loop: 4.2 km each way; see ADR-012). `pass_through` doesn't prevent it without turn costs.
Stats now carry `repeated_km` (road ridden more than once, sampled every 50 m, 60 m match) and loop
candidates pay 5 × its fraction, the same weight as dirt.

## ADR-011 · 2026-09-18 · Public endpoint without auth; path allowlist instead

`serpentine.phfactor.net` fronts GraphHopper with no basic auth (Paul's call). The app has no
accounts, and a secret baked into an app binary isn't a secret anyway. Cost control comes from
exposing only the endpoints the phone needs (`/route /info /health /nearest`); the `/maps` UI,
`/spt`, `/isochrone` and `/mvt` stay LAN-only. GraphHopper's own guards (`routing.max_visited_nodes`
3 M, `non_ch.max_waypoint_distance` 1000 km) bound any single request. Revisit if logs show abuse:
Caddy has no built-in rate limiter, so the next step would be limits inside serpentine-api (Phase 1),
which replaces GraphHopper as the upstream here.

## ADR-012 · 2026-09-18 · First Apple Maps handoff measurement: handoff is viable

Opened the demo ride's unified `/directions` URL (7 hand-picked junction waypoints, `avoid=tolls,highways`)
on iOS from Safari. Apple accepted all 7 as stops (reverse-geocoded to street addresses), honoured
`avoid=highways` as the default option (a 2 h 52 min highway option offered second), and its route was
**139 mi / 3 h 25 min against GraphHopper's 139.8 mi / 3.4 h** — distance agreement under 1 % means it
followed our roads, Sunrise Hwy included. With waypoints at junctions where Apple's fastest route would
diverge, the handoff reproduces our route. Phase 4 (Ferrostar) stays deferred.

Gotcha: an endpoint inside the mall's private lot made Apple warn "Walking required to reach
destination". Handoff source/destination/waypoints must sit on public, named roads; serpentine-api
should snap them to an edge whose `road_class` isn't SERVICE (or use the first named street on the
polyline). Still unmeasured: behaviour at 12–15 waypoints, and how the stops feel under voice
guidance on an actual ride.

Testing gotcha: `maps.apple.com` is a universal link. Tapped from another app (Notes, Messages, a
web page on another domain) it opens the Maps app; pasted into Safari's address bar, or loaded in a
tab already on maps.apple.com, it stays in Safari as the web map with no "Open in Maps" button, and
the web map's routing differs (3 h 15 min vs the app's 3 h 25 min for the same URL). Only the app
result counts. The iOS app uses `UIApplication.shared.open(url)`, which goes straight to Maps.

*2026-09-18, 10 waypoints:* the API's Palomar loop (10 waypoints) was accepted as 10 stops, but Apple
measured 81 mi vs our 88 mi (−8 %), against < 1 % on the demo. Suspected: the South Grade / East Grade
waypoints sit 1 km into roads that start near CA-76, so Apple reaches them and turns back instead of
climbing Palomar. To confirm from Apple's step list; if so, place waypoints mid-road for long roads.

*Resolved 2026-09-18:* wrong suspect. Routing a near-shortest path (distance_influence 2000) through
the same 10 waypoints gives 80.5 mi — Apple's 81. Apple followed every stop, the Palomar climb
included; the gap was **our** route riding a 4.2 km out-and-back spur around a round_trip turning
point on E Valley Pkwy / Valley Center Rd, which Apple rightly skipped. Fixed in scoring (ADR-010
amendment). Useful method: "shortest path through our waypoints" predicts Apple's distance, so
any leg where it's much shorter than ours is a place Apple will leave our route.

## ADR-013 · 2026-09-18 · Handoff waypoints go into each significant road, not at divergences

API.md's first plan was a divergence search: route the *fastest car* path between waypoints as a
stand-in for Apple, insert waypoints where it leaves ours. There is no car profile in the graph and
adding one costs a re-import (ADR-009), and the demo ride showed a simpler rule is enough: a waypoint
a short way *into* each road Apple must use forces it onto that road. serpentine-api puts one 1 km
into each named road ≥ 3 km (one per road even when a short differently-named bridge splits it),
skips anything within 2 km of the endpoints, and keeps the 10 longest. Source/destination move to
the first/last non-service road. If the on-road test shows Apple straying on connectors, add a car
profile at the next re-import and revisit the divergence search.

## ADR-014 · 2026-09-18 · Charging: NREL via developer.nlr.gov, conservative SR/S energy model

NREL moved: `developer.nrel.gov` no longer resolves (2026-09); the same API and api.data.gov keys
answer at `developer.nlr.gov`. The gateway ignores an `api_key` in a POST form body, so the key goes
in `X-Api-Key` (also keeps it out of URLs and logs). It lives in `~/serpentine-api/nrel.key` on
axiom (mode 600), passed with `-nrel-key-file`; never in the repo or Memento. NREL now publishes
per-connector `power_kw`, contradicting FEASIBILITY.md's "unverified" note — but the SR/S's 6.6 kW
onboard charger caps everything anyway.

Energy model (amends ADR-008): per-km consumption interpolated by posted speed between Zero's city
rating (171 mi on 15.1 kWh, ≤ 50 km/h) and highway rating (116 mi, ≥ 100 km/h); climbing at
0.00103 kWh/m (320 kg, 85 % drivetrain); descents regenerate 0.00026 kWh/m (~30 %); +10 % on
everything; plan against 15.1 kWh nominal, never the 17.3 maximum. First real number: the 142 km
Palomar loop estimates 14.4 kWh (95 % of the pack), which is very likely pessimistic — SRTM's 3,150 m
of ascent is noise-inflated and 30 % regen is low. Deliberately conservative until a ride log from
the Zero app calibrates it; being wrong the other way strands the rider.

Stop choice: furthest reachable site (fewest stops, longest legs), ties to more ports. Alternatives
considered for later: prefer sites with food/amenities (Phase 3), prefer higher-power sites when the
bike has the Rapid Charger module (12.6 kW).

*Amended 2026-09-18:* `chargers` is a selection, not the corridor. A 150 km loop from UTC has 173
usable sites within 2 mi; the response now carries each stop, up to 2 backups within 10 km of it
along the route (the stop's ports may be taken), and the 2 best alternates per 20 km, ranked on
ports, power, 24 h access and off-route distance, Tesla-only sites lower (adapter). Each has a
`role`; `energy.chargers_nearby` keeps the full count. UTC loop: 173 → 16. Calibration waits for
the bike, which arrives in a few weeks (early-to-mid October 2026) — until then the model stays
deliberately pessimistic.

### Addendum · 2026-12-13 · the highway figure has now met a ride, and the margin paid for it

A 54.6 km San Diego → Vista run on 2026-12-12 — a fast group ride, median 68.8 mph, 46 % of it above
70, peak 85.7, 93 % freeway by distance — is the first measurement this model has ever had at
highway speed. Write-up and the tables in `docs/calibration.md`.

**The physics term is 13 % optimistic.** Measured 4.88 kWh (SoC 80 → 40 on the 12.2 kWh nominal
pack) against 4.33 kWh pre-margin for the same matched route. As shipped, with
`consumptionMargin = 1.10`, the model predicts 4.76 kWh and lands within **3 %** of measured — which
reads like a success and is not one. The margin exists for the unknown; here it was spent covering a
modelling error, and `docs/calibration.md` has warned since it was written that "a margin that is
quietly absorbing a modelling error is a margin that is not there when it is needed". On this ride
there was nothing left on top. A slightly faster group, a headwind, or a cold pack would have put a
real charge plan short.

**The constants are not the problem; the shape is.** `kwhPerKM` interpolates linearly between city
and highway consumption **by posted speed**, and flattens at `highwaySpeedKMH = 100` km/h. Two
consequences met here at once: 41.2 km of this route is posted 104 km/h, so every one of those
kilometres is costed at the flat highway figure no matter how it is ridden; and drag goes as the
square of *actual* speed, which on a 65 mph road ridden at a median 68.8 and a p90 of 81.5 is
(81.5/70)² ≈ 1.36 on the aero term the highway figure is anchored to. The model has no way to
express "this road is posted 65 and this rider does 80", and above 100 km/h posted it has no room
left to rise at all.

**Taken with the 2026-11-06 ride, the error changes sign with speed.** That ride measured the
pre-margin physics **31 % high** in Eco at 23.5 mph average; this one measures it **13 % low** at
50 mph average. Neither ride is evidence for moving a constant — moving one to fit either would make
the other worse, which is the signature of a wrong curve rather than a wrong number. What they are
jointly evidence for is that the city and highway anchors are roughly right and the straight line
between them, capped at 100 km/h, is not.

**Nothing changed yet**, per the rule this project has kept since ADR-045's addendum: two rides, two
modes, two speed regimes, and no third point to pin a curve with. The next ride worth logging is a
sustained 70–80 mph run with no surface-street sections at all, which isolates the aero term from
everything else. Until then the honest statement is that the shipped model is accurate at highway
speed *and has no margin left there*, and that is what `docs/calibration.md` now says.

**Elevation behaved.** +422 m climb and −461 m descent over the route came to **+0.31 kWh** net,
positive despite net descent, because `climbKWhPerM` is four times `descentKWhPerM` (~30 % regen).
That asymmetry is working as designed and is not implicated in the 13 %.

## ADR-015 · 2026-09-18 · Out-and-back via a corridor penalty on the return (resolves ADR-005)

ADR-005's plan works: GraphHopper accepts a per-request `areas` MultiPolygon (±300 m rectangles
every 0.5 km along the outbound polyline) and a `multiply_by` rule on it under LM, in ~130 ms. The
multiplier matters: at 0.1 Julian → Ramona came home via Alpine (105 km against 36 out); at 0.3,
0.5 and 0.7 it took Old Julian Hwy at the same 35 km. 0.3 is the default — strong enough to prefer a
parallel road, weak enough not to force absurd detours; shared road is reported (`shared_km`)
rather than forbidden. The first and last 2 km are left out of the corridor because they are
shared by necessity. Turnarounds for distance-only requests are fanned out like loops (ADR-010)
and scored with an extra shared-road term. Known bias: the return is usually longer than the out
leg, so totals land 6–13 % over target after one rescale; a second rescale or an asymmetric radius
could tighten that if it matters on the road.

## ADR-016 · 2026-09-18 · Test-page map: caching raster proxy now, self-hosted vector tiles later

GraphHopper's `/maps` UI loads tiles straight from tile.openstreetmap.org (`defaultTiles:
'OpenStreetMap'` in its config.js), which would hand every viewer's IP and viewport to a third party
and re-expose raw GraphHopper publicly — both against the one-host rule. Instead the test page draws
our own plan with Leaflet 1.9.4 (BSD-2, vendored from the npm tarball with integrity checked,
embedded at `/v1/static/`) over tiles from `/v1/tiles/{z}/{x}/{y}.png`: a disk cache on axiom that
fetches each tile once from OSM with an identifying User-Agent, ≤ 2 upstream connections,
single-flight per tile, serves stale on upstream failure, z ≤ 17. OSM sees axiom, never the viewer.
Tile paths are locations, so the request log records `/v1/tiles` without z/x/y. The page carries
OSM attribution.

It's a stopgap: the goal is self-hosted **vector** tiles (Protomaps PMTiles for California or
us-west, a few GB to low tens of GB; planet ~120 GB) rendered with vendored MapLibre GL, a
self-hosted style, glyphs and sprites — zero third-party requests ever, and the same stack Phase 4
(Ferrostar) would need. Roadmap item.

## ADR-017 · 2026-09-19 · No third party in the request path; minimal access log; privacy policy

Preparing the external-TestFlight privacy policy exposed two gaps between principle 1 and the
deployment. (1) Publicly, `serpentine.phfactor.net` was **Cloudflare-proxied** (orange cloud;
split-horizon DNS hid it on the LAN), so Cloudflare terminated TLS and could read every plan
request, start coordinates included, from any rider on cellular. Paul switched it to **DNS-only**
(grey cloud, CNAME → `webserver.phfactor.net`), like news/raven/ping: the home WAN IP was already
public through those, and small JSON gains nothing from a CDN. Cost: no Cloudflare DDoS absorption;
revisit with rate limits in serpentine-api if abused. (2) **Caddy's access log** kept full client IPs,
all headers and the test page's tile paths (map locations) under default retention. The site block now
filters it: IPs masked to /16 (v4) and /32 (v6), request/response headers and remote port dropped,
`/v1/tiles/z/x/y` collapsed to `/v1/tiles`, 30-day retention. Plan bodies were never logged.

The privacy policy lives at `https://serpentine.phfactor.net/v1/privacy` (`server/web/privacy.html`,
embedded) and describes exactly this: start point to our server, kept in memory ≤ 24 h
(`planCacheTTL`, tested against the page), route shape to NREL only when charging is on, Apple for
maps/search/navigation, truncated-IP 30-day access log. Any change to data flow must update the page.

## ADR-018 · 2026-09-19 · Time budgets are planned by correction, not by predicting speed

Riders have hours, not kilometres: "two hours on Saturday" is the real request. `duration_s` on a
`loop` or `out_and_back` now replaces `distance_m` (`docs/API.md`).

Predicting distance from a time budget needs a speed, and no single number works: the same two hours
buys 75 mi around Ramona and rather less on Palomar's switchbacks, and GraphHopper's motorcycle
speeds are themselves optimistic on tight roads. So the server doesn't try to be right first time. It
guesses low (`budgetSpeedKMH` = 55), plans, then rescales the distance by the ratio of the budget to
the *route's own* time and plans again — at most `budgetTries` (3) attempts, stopping as soon as the
ride lands inside the budget. The fan-out is cheap (35–200 ms a candidate), so worst case is about
three times a normal plan and comfortably inside the 60 s request timeout. Measured from Ramona:
90 min → 87 min ride, 2 h → 113 min, 4 h → 236 min.

Two rules make the result trustworthy. It aims at **97 % of the budget and prefers the longest ride
that still fits**, because finishing early is a mild disappointment and running over strands someone
in the dark. And with charging on, the budget counts **total** time — dwell and charger detours
included — so a ride needing a 90-minute stop shrinks rather than quietly costing 5½ hours; the
4-hour Ramona test came back 136 mi with one stop, 3 h 41 total.

The response's `budget` block (`target_s`, `total_s`, `fits`) exists so the app can say "1 h 52 of
2 h" without re-deriving anything, and so `fits: false` (shortest possible loop still too long)
is visible rather than silent.

Not done: the candidate *scoring* still uses the estimated distance, so a time-budget plan is scored
against a target that may be 10 % off. It matters little because the rescale fixes the winner, but if
time budgets become the common case, score against time directly. Calibrate `budgetSpeedKMH` from the
first real ride logs (ADR-014).

## ADR-019 · 2026-09-19 · A→B buys curves with a time budget; flat commutes have nothing to sell

Commute feedback ("given work and home, vary the route") starts with the simplest useful piece:
`point_to_point` plus `max_extra_s`, the detour the rider will accept over the quickest way.

The server can't ask GraphHopper for "curvy but no more than 15 minutes longer" — `twistiness` is a
priority multiplier, and how many minutes it costs depends entirely on the terrain between the two
points. So it measures instead: route the quick way as a baseline, then try the requested twistiness
and step it down (full, two thirds, one third) until one lands inside the cap, keeping the twistiest
that fits. Four routes at worst, each ~100–300 ms. The `detour` block reports `fastest_s`, `extra_s`
and the `twistiness` actually afforded, so the app can say what the curves cost.

**The measurement that matters is negative.** On the tester's real commute, downtown San Jose to
NVIDIA HQ in Santa Clara, every budget from 0 to 30 minutes returns the same 12-minute route with
0.1 km of curvy road. Los Gatos → NVIDIA is the same story. The valley is a street grid: there is no
better road to buy, so the budget is unspent. Where the terrain has something — Santa Cruz → NVIDIA
over CA 9 — the good roads are already on the fastest line (19 km of curves at +0 min) and the budget
adds a little more.

The consequence for the roadmap: **commute variety (slice 2) is only worth building for riders with
hills between home and work.** Route alternatives and day-rotation can't invent curves that the map
doesn't have. Before building it, ask the tester what their commute actually crosses; if it's valley
grid, the honest answer is that Serpentine has nothing to offer on that trip, and the feature should
target the weekend-ride-home case (a long way round, not a commute) instead.

## ADR-020 · 2026-09-19 · One bike becomes a garage: vehicles travel in the request

Serpentine was built around one bike. Both current TestFlight testers ride petrol bikes, and the app
is meant to cover LiveWire, the Zero lineup and Can-Am, so the SR/S constants in `energy.go` and the
hardcoded `J1772,TESLA` filter in `nrel.go` have to become data. Decisions, from an interview with
Paul on 2026-09-19:

**The app owns the garage; the server stays stateless.** Each plan request carries the resolved
vehicle — usable kWh, city/highway consumption, AC and DC power, connectors, or for a petrol bike its
tank and economy. A catalog is served at `/v1/vehicles` and cached by the app, but it is a
*convenience*, not an identity: a rider who edits the consumption of their catalog bike sends a
vehicle that differs, and the server treats it identically. This keeps the no-accounts rule intact
(nothing about the rider is stored), keeps the cache key honest (two bikes are two different plans),
and means a catalog fix ships without an app release. Omitting `vehicle` keeps today's SR/S
behaviour, so builds already in TestFlight keep working.

**Both catalog and custom**, because spec sheets are a decent start and always wrong for someone —
aftermarket packs, a Power Tank, a rider who has measured their own consumption.

**Flat charging rate for v1, and the assumption is stated in the UI.** A real DC curve tapers hard
above 80 %, so a flat rate flatters fast charging exactly where over-promising strands someone. The
honest fix is a per-bike curve; the honest v1 is a flat rate with the assumption printed next to the
estimate. Taper curves when a rider brings a log that contradicts us.

**Connector codes are not what you'd guess.** Verified against NREL 2026-09-19: the API accepts
`J1772`, `J1772COMBO` (CCS1), `CHADEMO`, `TESLA` and `NEMA*` — and **rejects `NACS` outright**. Tesla
hardware appears as `TESLA`, separated only by `ev_charging_level`, so "NACS" in our catalog has to
mean TESLA plus DC, not a connector filter of its own. DC records do carry `ev_dc_fast_num`,
`ev_network` and per-site connector lists, which is enough for stop selection. Zero adding DC fast
charging therefore lands as a catalog change, not an API change.

**Adapters are a fact about the rider, not the bike**, so they live on the phone: the garage entry
holds native connectors plus adapters owned, and the app sends the union. Setup asks once — bikes,
which chargers to show, adapters, consumption tweak.

**Petrol bikes are in.** Fuel stations come from `amenity=fuel` in the OSM extract we already import,
not from a third-party API: no key, no new host, principle 1 intact. It needs a small extraction pass
into a static index on axiom. The feature is also much smaller than charging — 150–250 miles of tank
and a five-minute fill means "warn when the ride outruns the tank", not a stop plan.

**Still open: charger reliability.** Dead units, ICEd or occupied bays, and LiveWire's documented
fussiness about which DC hardware it will actually charge from are the real failure mode, and NREL
publishes none of it. Options under discussion: requiring enough arrival charge to reach the backup
site (cheapest and needs no new data), a per-bike known-bad-network list in the catalog, Open Charge
Map as a second source, and anonymous "worked / didn't" reports — the last being the only way to get
real data at our scale, and the only one that adds server state. Not decided; see the roadmap.

## ADR-021 · 2026-09-19 · Charger reliability is per-stall, not per-network — so don't build a blocklist

Research into LiveWire's reputation for refusing DC chargers (ADR-020 left this open). The premise is
real and LiveWire admitted it: **service bulletin L1002** (2023-03-24) ships an onboard-charger
software update for 2021–2022 LiveWire ONE that "reduce[s] compatibility concerns at public level 3
charging stations… which may have previously displayed errors"
(<https://static.nhtsa.gov/odi/tsbs/2023/MC-10233719-0001.pdf>). Dealer-installed, US only, and
nothing equivalent exists for the 2020 Harley LiveWire. LiveWire's own FAQ tells riders to retry a
failed session "up to two more times", which is its own kind of admission.

**But the cause is probably mechanical, and that kills the feature I was about to propose.** The
error owners report is "Charge Port Lock Fault", cascading into an EVSE fault, and the workaround
that keeps working is to *lift the cable* so the connector seats and the lock can engage. A heavy DC
cable hanging off a motorcycle's small, high inlet tilts the plug enough to jam the locking pin; the
same failure is documented on a Chevy Bolt, diagnosed the same way, fixed the same way. Stations
appear to differ mainly in whether they demand a confirmed port latch before proceeding.

Owners say the rest directly: *"You are making the mistake of assuming a network is the same as a
charger… This model charger doesn't work yet. This one does. Same network."* Evidence bears it out —
Electrify America and ChargePoint each collect both failures and successes, and the single brand-level
claim against ABB is contradicted by a filmed ABB success on EVgo. **No source anywhere names a
failing hardware model number.**

So: **no per-bike, per-network blocklist.** It would encode a correlation the evidence rejects, be
unmaintainable, and libel networks that work fine. What the finding supports instead:

1. **Model gating, and it is inverted between platforms.** LiveWire ONE: CCS DC plus 120 V only, and
   J1772 L2 is useless to it. S2: L1/L2 only, no DC at all. Sending either to the other's charger type
   strands the rider. This is already in `vehicles.json` and must drive which stations we search.
2. **Budget retry time at every DC stop.** LiveWire's own advice is up to three attempts, and owners
   report 10–15 minutes just to start a session. A stop estimate assuming first-try success is wrong
   often enough to cost trust — the same reason ADR-014 keeps the energy model pessimistic.
3. **Prefer multi-stall sites.** "Move to the next stall" is the most effective mitigation in every
   source, and it needs no new data.
4. **If we ever warn, warn about the station, not the brand** — "this station model may not work",
   never "avoid ChargePoint".

Unresolved and not to be guessed at: no failing hardware model numbers, no LiveWire pack voltage (so
the minimum-station-voltage theory stays unverified), and no evidence on which CCS protocol version
any of these bikes implement. The broader reliability questions from ADR-020 — arrival reserve,
Open Charge Map, anonymous reports — are still Paul's to decide.

### ADR-021 amendment · 2026-09-19 · firmware timing counts as much as the lock; Zero's pack is too low-voltage for car DC

Further research corrected three things in the finding above.

**Bike-side firmware is as much the cause as the connector lock.** Energica publicly conceded the same
failure class and fixed it in firmware FW43 — "vehicle-to-charger interface issues may render that
charger useless for the customer", an "adjustment of the timing error threshold to save riders from
losing hook up", validated directly with ChargePoint, Electrify America, EVgo and Tesla
(<https://web.archive.org/web/20240905162042/https://www.energicamotor.com/us/global-charging-compatibility/>,
the live page now 404s). That is the same shape as LiveWire's L1002. Two manufacturers independently
shipping handshake-timing fixes means the mechanical lock is *a* cause, not *the* cause — weight them
equally. It also means the failure is partly a moving target: a bike's firmware version matters, and
we cannot know it.

**Why no Zero can use a car DC charger at all: the pack sits around 102 V** (96–118 V), against
CharIN's 200 V floor and a real hardware floor near 150 V on ABB and Alpitronic units — 50–100 V below
anything installed. Zero doesn't publish pack voltage; this is third-party (zerologs.bike, the
unofficial manual), so treat it as unverified but load-bearing: it explains both the dead CHAdeMO era
and why Zero's 2027 answer is a *fast-charge module*, not merely a port. Also withdrawn: the earlier
guess that DC sessions fault near 80 % because stations enforce a minimum current. CharIN sets that
floor at 1–5 A; a bike tapering to 20–30 A is nowhere near it.

**Two shippable, well-sourced warnings**, both Zero's own words: its J1772 adapter (the older
DS/DSR/FX/FXE/S/SR platform, not the SR/F, SR/S or DSR/X, which have real inlets) "does not support
charging stations that require such authentication", and the contactor opens above 50 °C, which blocks
charging after hard riding stacked onto repeated charges. The second matters to this app specifically:
a curvy-road planner routes exactly the kind of ride that arrives hot.

Two things not to repeat: the Zero community wiki's suggestion of a cheater plug to defeat GFCI trips
(unsafe, must never surface in the app), and a search-engine claim about "circuit harmonics" attributed
to Can-Am, whose own pages don't contain the word. Can-Am is too new and too rare to have any owner
reliability record at all — treat it as unknown, not as known-good.

### ADR-019 amendment · 2026-09-19 · commute mode parked: the rider doesn't commute

ADR-019 measured that a valley commute has no curves to offer and recommended asking the tester what
their commute crosses before building the variety machinery. The answer removed the question: *"Oh I
don't commute, I just go drive in the hills on weekends and free days. I'm only a few miles from HQ so
I drive a car for that."*

So the demand was never there either, and roughly 8 hours of planned work (commute slices 2 and 3) is
parked unbuilt. Slice 1 survives on its own merits as plain A→B with a detour budget. What this rider
actually does — hill rides on weekends and free days — is loops, out-and-backs and time budgets, all
of which shipped already.

Worth remembering as a pattern: "add a commute mode" arrived as a feature request, and two questions
(what does the route cross, and do you even ride it) turned it into a no. Ask both before building.

## ADR-022 · 2026-09-19 · Open Charge Map answers "does it work?", per station, and can veto a stop

NREL says a charger exists and what it has; it never says whether it works, and ADR-021 established
that the failure riders actually hit is per-station. Open Charge Map publishes exactly the missing
piece: an operational status, a last-verified date, and typed rider check-ins — including *failed to
charge (equipment not operational)*, *(equipment problem)*, *(not compatible with their vehicle)*,
*(needed an access card)* and *spot occupied by another vehicle*. That last pair is the compatibility
and contention data we concluded we had no source for.

**Scope, deliberately narrow.** Only when the rider asked for charging, and only for stops and their
backups — never the alternates, of which there can be dozens and to which nobody is being sent. The
server sends the coordinates of chargers it already chose, nothing about the rider, the device or the
rest of the route; the phone never talks to OCM. Results are cached 24 h. Any failure is silent and
non-fatal: no reliability data means the plan we shipped yesterday.

**It can veto.** A stop whose listing says not operational is dropped and the charge plan is made
again without it, once — bounded so a run of bad listings can't loop. Everything else is advisory and
surfaces as one plain sentence: riders reported trouble, reported temporarily unavailable, or not
confirmed working since a date. Stale beats silent: a charger last confirmed in 2019 is not the same
as a charger confirmed last month, and the rider should see the difference.

**What it cannot fix: coverage.** Measured on the day it went in — a Ramona loop's stop (La Jolla
CAINE Village, on tribal land) has *no OCM listing within 2 km*, while a Santa Cruz mountains loop got
status and a November 2025 verification date for every stop and backup. OCM is thinnest exactly where
this app is most useful and a dead charger hurts most: rural, far from anywhere, no second option.
So this raises the floor in populated areas and changes nothing in the back country. It is not a
substitute for the arrival-reserve rule, which remains the only mitigation that works everywhere.

The key lives on axiom at `~/serpentine-api/ocm.key` (mode 600), passed by the launchd job, never in
the repo, logs or Memento — same handling as NREL. Registered as the "Serpentine" application on
Paul's OCM account. The privacy policy and the support page were updated in the same change, per
ADR-017 and the rule in CLAUDE.md: the data flow changed, so the page that describes it changed.

## ADR-023 · 2026-09-19 · Arrive able to reach another charger (on by default, and a toggle)

ADR-021 found that the charging failure riders actually hit is per-stall — a dead unit, an occupied
bay, a handshake that won't complete — and that the mitigation they use is "move to the next one".
ADR-022 added Open Charge Map so we can sometimes *know* a charger is dead, but measured that its
coverage is thinnest exactly where being stranded is worst. So the only mitigation that works
everywhere is to keep enough charge in hand to go somewhere else.

A stop is now chosen only if, on arrival, the pack still holds `soc_min_arrival` **plus** the energy
to reach the nearest other usable site: off the route to the stop, along the route, off the route to
that site. Costed at the *highway* rate, because a reserve that assumes gentle riding is not a
reserve.

**On by default, with a toggle** ("Keep enough for a backup"). Default-on because the failure it
prevents is being stranded at dusk on Engineers Road and the cost is small; a toggle because a rider
who knows the area, or is chasing the longest possible legs, is entitled to overrule us. Requests
without the field get the safe behaviour, so builds already in TestFlight benefit without an update.

**Measured on real rides the day it shipped.** A 190 km Ramona loop from full: identical plan, because
the stop already satisfied the rule. A 260 km loop from 60 %: the first stop moves from "Dgs Dgs Tp
Phf" to "Prp Oceanside" for **two extra minutes of charging** — same number of stops, same finishing
charge. A 300 km out-and-back from 50 %: identical. So the rule is nearly free around San Diego; it
mostly changes *which* charger is picked rather than adding stops. That is the good case, and it
won't hold everywhere: in thin country it will shorten legs and can add a stop.

Two honest edges. When a site has no neighbour at all within range, the rule cannot be satisfied and
we use it anyway rather than refusing to plan a ride — the summary then warns that there is no backup
near that stop. And when no stop satisfies the rule, the existing "no reachable charger" warning now
adds that turning the reserve off may help, so the rider can see the trade rather than guess at it.

## ADR-024 · 2026-09-19 · Mac Catalyst: the port was free, the toolbar was not

The app runs on the Mac, from the same source and the same App Store listing. What it took:
`SUPPORTS_MACCATALYST: YES`, `MACCATALYST_DEPLOYMENT_TARGET: 15.4` (the twin of our iOS 18.4 floor),
`DERIVE_MACCATALYST_PRODUCT_BUNDLE_IDENTIFIER: NO` so the bundle id stays `net.phfactor.serpentine`
on every platform, and an entitlements file. **Zero code changes to build.** The iPad split view did
the work: a sidebar and a big map is already a Mac layout.

Native Catalyst rather than "Designed for iPad", following mapbook's scar tissue: the compatibility
layer has TCC bugs (Contacts requests silently no-opping there), and location is the one permission
this app cannot do without. The entitlements are the sandbox, `personal-information.location` —
without it Catalyst TCC returns denied and the app never even appears in Privacy & Security — and
`network.client`, without which a sandboxed app reaches neither our server nor MapKit.

**The one real defect was the toolbar.** "Another", the button that asks for a different ride, is the
most used control in the app, and on the Mac it renders as a 28-point icon in the far top-right corner
of the window — present, but easy to miss entirely, which is how it was reported. Fixed three ways:
an explicit `ToolbarItem(placement: .primaryAction)` rather than a bare toolbar button, a ⌘R shortcut,
and, under `#if targetEnvironment(macCatalyst)`, a full-width "Another" button in the page beside
Navigate and Share GPX. Verified against the running Mac app: clicking it planned 97 mi where the
previous ride was 88 mi.

Release plumbing mirrors iOS: `make build-mac`, `archive-testflight-mac` and `upload-testflight-mac`
(Catalyst exports a `.pkg`, and `altool --type osx` takes it), with `ExportOptions-TestFlight-Mac.plist`.
The archive and export both succeed and sign. **Not yet uploaded:** macOS has to be enabled under App
Store Connect → App Information → platforms first, or Apple rejects the `.pkg`. And when both binaries
go up, `make testflight-notes MIN_BUILDS=2` — the `.pkg` processes slower than the `.ipa` — never in
parallel, because they share DerivedData and a parallel run has corrupted an export before.

## ADR-025 · 2026-09-20 · The bike rides in the request

First step of the garage (ADR-020's design, now built server-side). `energy.go` held the Zero SR/S as
package constants: 15.1 kWh, its two range figures, 6.6 kW, and a hardcoded `J1772,TESLA` search in
`nrel.go`. Those are now a `vehicle` in the plan request, and the energy model is methods on it.

**Stateless, per Paul's preference for keeping state in the request rather than the server.** The app
owns the garage; the server never learns who rides what. A catalogue bike and a hand-edited one are
indistinguishable here, which is what makes "the spec sheet is wrong for my bike" a first-class case
instead of a support problem. It also keeps the cache honest: two bikes are two plans, because the
vehicle is part of the cache key — and `connectors` is sorted during validation so the same bike
listed in a different order doesn't split the cache.

**Consumption is Wh/km, not a range claim.** Manufacturers quote ranges at test speeds they no longer
publish (ADR-020), so a range is not a number a model can use without inventing the speed behind it.
Wh/km is what `segmentKWh` actually consumes, and converting a published range is one line of
arithmetic the app can do once.

**Omitting the vehicle keeps the SR/S**, so builds already in TestFlight are unaffected — verified
against the live engine: the same Ramona loop returns 117 mi, one stop, 110 minutes, ending at 46 %,
exactly as before the refactor. The default keeps `TESLA` alongside `J1772` because today's behaviour
assumes the Tap adapter (ADR-014); when the app's garage ships, adapters come from the rider.

**A bike that can only fast-charge is refused, not planned.** The LiveWire ONE takes ~1.4 kW on AC —
LiveWire says outright it "is not compatible with Level 2 Charging" (ADR-021) — so sending it to a
J1772 post would be a plan that strands someone. Until DC station selection exists, that request gets
a 400 saying so in plain words. Carrying `dc_kw` and DC connectors through validation now means DC
planning is the only missing piece rather than a redesign.

Still to come: the app's garage UI (catalogue picker, custom bikes, adapters, the setup flow), DC
station selection and its charge maths, and petrol bikes with fuel stops from our own OSM extract.

## ADR-026 · 2026-09-20 · Operational stats: counters only, LAN-only, no rider in them

Paul wants a dashboard to watch the system. The risk is obvious: "analytics" is how privacy promises
die, and `/v1/privacy` currently says plans are never logged and nothing about a rider is kept. This
design is written so that stays true.

**What is collected: counters, never events.** In-memory tallies in serpentine-api, bucketed by hour:

- Plans by mode, by budget (distance / time), charging on or off, reserve on or off, default bike or
  a rider's own. *Not which bike* — a rare model plus an area is a fingerprint.
- Outcomes: served, served-from-cache, 4xx by reason, 5xx by upstream. Cache hit rate.
- Latency as a histogram (fixed buckets → p50/p95), not per-request timings.
- Upstreams: GraphHopper failures, NREL failures, OCM lookups / hits / misses / failures, and how
  often a stop was replanned because a charger was reported dead.
- Charge plans: feasible vs not, stop counts, how often "no backup nearby" fired.
- Tile proxy: requests and cache hit rate. Process: version, uptime, graph import date.

**What is never collected**, and this list belongs in the code as well as here: coordinates of any
kind, polylines, distances or durations of an individual ride, IP addresses, user agents, request or
response bodies, timestamps finer than the hour bucket. A counter cannot be de-anonymised into a
rider's Saturday, which is the whole point.

**LAN-only, by construction rather than by password.** The dashboard lives at `/stats` and
`/stats.json` — *outside* the `/v1/*` prefix. The Pi's Caddy proxies `/v1/*` and `/`, and everything
else hits its catch-all 404, so these paths are unreachable from the internet without anyone
remembering to protect them. Paul reads them at `http://axiom:8990/stats` on the LAN. No auth to
leak, no token to rotate, and no public numbers for anyone to scrape.

**Retention: 7 days of hourly buckets in memory** (~168 rows, kilobytes), lost on restart, which is
acceptable for "is it healthy". If longer history proves useful, the hourly aggregate — never raw
events — can be appended to `~/serpentine-api/stats.jsonl` and rotated at 90 days, matching the
access log's retention (ADR-017).

**The dashboard is a static embedded page**, same rules as the rest of `server/web/`: no external
scripts, fonts or CDNs, one fetch of `/stats.json`, bars and sparklines drawn with CSS. It should
answer at a glance: is it up, is GraphHopper healthy, how many rides today, how slow is the slowest
decile, what's failing, and are the charger sources answering.

The privacy policy needs one sentence added when this ships — not because counters are personal data,
but because the page says what the server keeps, and it will then keep something new.

## ADR-027 · 2026-09-20 · Stats persist in SQLite, driven by the sqlite3 CLI

ADR-026's counters lived in memory, so every deploy erased the week. Paul asked for SQLite, which is
the right shape — a queryable file he can open with anything — but every Go SQLite driver is a
dependency, and this server is deliberately stdlib-only (CLAUDE.md).

**So: SQLite through `/usr/bin/sqlite3`.** One row per hour, written every five minutes and again on
shutdown; exec cost is irrelevant at that rate. It ships with macOS (3.54 on axiom, with `-json`
output, which is how rows are read back). Zero dependencies, and the result is an ordinary
`~/serpentine-api/stats.db` that `sqlite3`, Datasette or a spreadsheet can read. If in-process
queries are ever wanted, swapping in a pure-Go driver is a contained change behind `statsStore` —
and it would need its own ADR, because it would be this repo's first Go dependency.

Counters are restored into memory at startup, so the dashboard's week spans restarts. Hours are
**upserted whole**, never incremented, so a flush is idempotent and a crash costs at most the last
few minutes. Retention is 90 days, swept on each save, matching the access log (ADR-017).

The schema is all `INTEGER` but for the hour key and the latency histogram, and a test walks
`pragma_table_info` asserting exactly that: no text column can appear that might one day hold a
coordinate, a route or a rider.

**Two bugs this found, both only visible by actually restarting the thing.** The final flush ran in a
goroutine that raced process exit and lost the write; it is now synchronous in `main`. And my first
attempt to verify used `pkill -f "serpentine-api$"`, which matched nothing because the command line
ends in its flags — so an earlier "it doesn't work" reading was the test being wrong, not the code.
Verified properly: two plans, SIGTERM, the row lands in the database, launchd restarts, the dashboard
reads 2 again and counting continues on top.

Accepted limits: a `SIGKILL` (or `launchctl kickstart -k`) skips the flush and loses up to five
minutes of counts, which is the right trade for counters that exist to answer "is it healthy".

### ADR-015 amendment · 2026-09-20 · "Another one" was only ever two rides

Tester report: from UTC with "any direction", out-and-back always went towards Poway, across half a
dozen presses of "another one". Two causes, both in `planOutBack`.

**The seed rotation had a period of two.** The fan of eight candidate bearings was rotated by
`mod((seed-1) × 22.5, 45)`, which yields 0, 22.5, 0, 22.5… — so there were exactly two candidate sets
in existence, and "another one" alternated between the same two rides forever. Measured before the
fix: seeds 1–6 produced NE, N, NE, N, NE, N, with byte-identical turnarounds. Now the rotation walks
a golden-ratio sequence across the 45° gap, so successive seeds genuinely differ.

**And the winner was always the single best candidate**, which is deterministic for a given start:
from UTC the valley roads fill a distance target far better than city streets, so northeast won every
time. The seed now picks from the candidates scoring within 25 % of the best, so "another one" means
another *ride*, not the same ride recomputed. Measured after: seeds 1–6 give NE 45°, NE 29°, SE 146°,
NE 38°, N 339°, NE 46° — six different rides, including one heading southeast.

Worth keeping in mind for the rest of the scoring: south from UTC *does* route (29–33 mi in the same
70 minutes, versus 46 mi north-east), it is simply slower going, and southwest is the Pacific and is
correctly refused. The bias towards the hills is real and mostly right; what was wrong was pretending
it was the only answer.

## ADR-028 · 2026-09-20 · The country's chargers live here now

Checking readiness for a public post turned up the binding constraint: NREL's key allows **1,000
requests an hour** (verified from the response headers: `x-ratelimit-limit: 1000`). Every charging
plan made one `nearby-route` call, so sixteen charging plans a minute would break charging for
everyone, testers included. That is a low ceiling to discover after telling a few thousand riders to
try it.

The whole country is **one request**: 81,864 public stations, 260 MB of JSON. So serpentine-api now
fetches that daily into `~/serpentine-api/stations.json` (121 MB as we store it) and does the corridor
search itself — grid buckets of ~11 km, then exact distance to the thinned polyline, returning the
same shape and the same `OffRouteKM` in km that the API returned. Nothing downstream can tell the
difference: the Ramona loop that used to plan 117 mi with one stop at La Jolla CAINE Village, 110
minutes of charging, ending at 46 %, plans exactly that from local data.

What this buys beyond the rate limit: a plan no longer fails because someone else's API is down or
slow, latency drops by a network round trip, and **connector filtering becomes per-bike** — station
selection now reads the vehicle's own Level 2 plugs (ADR-025) instead of a hardcoded `J1772,TESLA`.

Failure behaviour is deliberately boring. No local copy, or a copy that won't load, falls back to the
per-plan API call — which is how the first deploy behaved when the bulk URL was wrong (`/v1/.json`
instead of `/v1.json`), and riders saw nothing. A refresh returning fewer than a thousand stations is
refused rather than believed, because an API hiccup shouldn't empty the country. The file is written
to a temp name and renamed, so a torn write can't replace good data. Serving from a copy older than a
week logs a warning.

Not done: the data is public-station only and inherits NREL's own staleness; Open Charge Map still
answers "does it actually work" per stop (ADR-022), and that one is still a live call, though its
24-hour cache makes it far less of a cliff.

## ADR-029 · 2026-09-20 · The whole United States, imported without an outage

Coverage was us-west, which makes the app useless to most of the riders a public post would reach.
With Docker's VM raised to 80 GB, the whole-country extract imports comfortably.

**Measured, not estimated.** The 11.3 GB `us-latest` extract imported in **63 minutes** on the M4 Max
— pass 2 over 161.7 M ways in 19 min, subnetworks in 46 s, 16 landmarks in 29.5 min — producing a
13 GB graph of 70.5 M nodes and 87 M edges. Resident size while serving is ~19 GB, against 4.8 GB for
us-west. My estimate beforehand was two to three hours, so the machine beat it by half.

**No outage.** The import ran in a second container writing `graph-cache-conus`, with its own config
(identical but for the extract, the graph directory and thread counts raised for 16 cores), while the
us-west container kept serving on 8989. The swap was a compose edit and a restart: seconds. This is
now the documented way to re-import, because a base-profile change means a full rebuild (ADR-009) and
that shouldn't take the service down for an hour.

**It is more than CONUS.** Geofabrik's `us` extract includes Alaska, Hawaii and the territories — one
of the landmarks landed at Prudhoe Bay — so the bounding box spans 18°N to 71°N. The public pages now
say "all 50 states" rather than "the western United States".

**Verification was the interesting part.** A bare `round_trip` call against the new graph failed for
Ramona, Deals Gap and Ouray, which looked like a serious regression — until the same call failed
identically against the *old* us-west graph. Single round-trip requests are simply flaky; serpentine-api
already fans out 16 candidates and tolerates failures, which is why riders never see it. Tested
properly through the planner, the profile finds exactly the roads it should nationwide: **US 129 at
Deals Gap** (the Tail of the Dragon, 54.9 km of curves in an 88-mile loop), **US 550 and CO 145 out of
Ouray**, **Seven Lakes Drive** at Bear Mountain, **VT 100** at Stowe. San Diego is unchanged.

The us-west extract and its graph cache are kept on disk for rollback. Worth remembering: Mexico and
Canada are still outside the extract, so rides near either border still can't cross.

## ADR-030 · 2026-09-21 · Rate limits sized by load test, not by guesswork

Before pointing a subreddit at an unauthenticated planner on a home connection, we measured what it
can actually take. `ab` on the cached path: **164 req/s, p95 76 ms**. Unique 260 km loops — the
expensive path, 16 GraphHopper routes each — through the public URL:

| concurrency | throughput | median | p95 | errors |
|---|---|---|---|---|
| 4 | 6 plans/s | 0.3 s | — | 0 |
| 16 | 12 plans/s | 1.1 s | 1.5 s | 0 |
| 32 | 16 plans/s | 1.8 s | 2.8 s | 0 |

At 16 concurrent, GraphHopper sat at **1280 % CPU** — 12.8 of axiom's 16 cores. So a plan costs about
1.3 core-seconds, the machine saturates near 16 concurrent, and beyond that it degrades linearly
rather than collapsing. That is a kinder failure mode than expected, and it means limits are about
keeping latency honest, not about preventing a crash.

Two limits, both shedding with 429 and `Retry-After` rather than queueing:

- **24 plans in flight**, about 1.5× the saturation point, with a 2-second grace period to absorb a
  burst. Past that, "busy planning other rides".
- **20 plans per minute per caller, burst 8.** A rider plans a handful of rides in a sitting; a script
  plans thousands. Verified live: 16 rapid requests → 8 served, 8 refused.

**Callers are identified by a salted hash, never an address.** The salt is generated per process, so
the keys mean nothing outside a single run and nothing in memory can be turned back into an IP — the
same instinct as ADR-017. `X-Forwarded-For` is spoofable, so a determined abuser can spread themselves
across keys; the in-flight cap is what actually protects the machine, and the per-caller budget is
what stops honest enthusiasm.

Both refusals are counted and shown on the dashboard, because a limit nobody can see is a limit
nobody will tune.

**Scar tissue from getting here.** Three separate edits in this change were silently skipped when a
multi-edit script aborted partway, and the third one — never constructing the limiter — meant the
middleware passed everything through while looking correct in review. Only testing the *behaviour*
caught it. Related: `make deploy` did `launchctl bootout` immediately followed by `bootstrap`, which
launchd rejects with "Bootstrap failed: 5: Input/output error" if it is still tearing the old job
down; that left the service dead until the next deploy. It now retries the bootstrap and fails loudly
if the process is not running afterwards.

## ADR-031 · 2026-09-29 · A second profile for the rides that aren't rides

Paul wanted to ride to a helmet shop in Orange County without switching to another app: freeways
fine, fastest route, charging stops still planned. Reasonable, and it exposed a hard limit.

**Why it needed a second profile.** `serpentine.json` penalises motorways to 0.15, trunk to 0.35,
over-105 km/h to 0.5 and straight edges to 0.3 — a freeway segment lands near 0.02 of normal priority.
Per-request custom models may only tighten under LM (ADR-009), so nothing a request can say will lift
a penalty. The graph now carries a second profile, `direct`: access and surface rules only,
`distance_influence: 0`, car speeds without the curvy profile's `max_speed * 0.9` conservatism. That
costs one re-import and a second landmark set, done in a parallel container as ADR-029 established.

**The handoff is the part that would actually have hurt.** The Apple Maps URL has always carried
`avoid=tolls,highways`, which is right for a ride and catastrophic for an errand: we would route the
rider onto the freeway, hand Apple a URL telling it to avoid freeways, and Apple would send them
somewhere else entirely. `direct` drops the avoid list. There is a test for exactly this, because it
is the kind of bug that looks fine in every unit test of the routing.

**What stays the same:** charging. Stops are planned as ever and `total_time_s` counts them, which is
what "optimise for time including charging" means for a bike that has to stop for an hour.

In the app it's a toggle on "Go somewhere" — *Just get me there* — which hides the detour budget,
because a detour budget on an errand is a contradiction.

A note for later: for a pure errand, Apple Maps knows about traffic and we do not. Our value on these
trips is the charging plan and staying in one app. If riders start reporting that our errand routes
are slower than Apple's, believe them — the answer is to hand the destination straight to Apple when
no charge stop is needed, not to try to out-route a live traffic feed.

### ADR-031 amendment · 2026-09-29 · measured, and one thing riders should know

Live on the whole-US graph, Ramona → Orange County: **123 mi / 173 min** on the motorcycle profile,
which routes primary and trunk roads and never touches a freeway, against **90 mi / 101 min** direct,
which takes I-5. Seventy-two minutes and thirty-three miles, exactly the gap that used to send a rider
to another app.

Import cost for the second profile: 64 minutes and 17 GB, landmarks running in parallel (36.7 min for
`direct`, 40 for `motorcycle`). Pass 2 took 8m48s rather than 19 because the extract was still in the
page cache. No outage — parallel container, then a restart.

**The number worth showing a rider:** that errand starting at 50 % charge plans one stop and comes out
at **222 minutes total** — 101 riding, the rest sitting at a 6.6 kW post. The routing saved 72 minutes
and the charging gave back two hours. For errands specifically, starting full is worth more than any
routing we can do, and the app should probably say so when it plans a direct ride with a stop in it.

## ADR-032 · 2026-09-29 · The About panel is where the attribution lives

Catalyst gave us the stock About panel: an icon and a version string. Replaced with our own, reached
from the app menu on the Mac and from a row on the plan screen everywhere else (iPhone and iPad have
no menu bar, and the content isn't Mac-specific).

**The reason it matters beyond polish:** the routing is OpenStreetMap data under ODbL and the charger
status is Open Charge Map under CC BY-SA 4.0. Both licences ask for attribution, and until now the
app credited neither — the web pages did, the app didn't. The panel names every source: Apple for
maps and navigation, OpenStreetMap for roads, NASA SRTM for elevation, the DOE's Alternative Fuels
Data Center for charger locations, Open Charge Map for whether they work. `NSHumanReadableCopyright`
in the bundle now carries the OSM credit too, so Finder's Get Info and any stock panel are right.

It also restates the privacy position where a rider will actually look — one host, no account, no
tracking, start point not kept — with links to the policy and support pages, and repeats the warning
that charging data can be stale.

## Note · 2026-09-29 · Spotlight offered four Serpentines and no way to choose

Paul searched for the app and got several identical-looking binaries. All were build products:
`build/DerivedData` (iOS simulator and Catalyst), two `.xcarchive`s, and an orphaned
`build/DerivedDataMac` left over from the Catalyst experiment, which used an ad-hoc
`-derivedDataPath` instead of the Makefile's.

`build/.metadata_never_index` tells Spotlight to leave the tree alone, and `make unindex` recreates it
because it has to live *inside* the directory a clean deletes. The stale artifacts were removed —
existing index entries survive the flag, so the fix is flag plus delete. `make run-mac` now builds and
launches the Catalyst app from the one canonical path, so "which one do I run" has an answer:
`make -C ios run-mac` for a dev build, and TestFlight installs the real one into `/Applications`.

Xcode's own `~/Library/Developer/Xcode/DerivedData` still gets indexed; `touch
~/Library/Developer/Xcode/DerivedData/.metadata_never_index` fixes that machine-wide, but it is
outside this repo so it is a suggestion rather than something the Makefile does.

## ADR-033 · 2026-09-29 · Saved rides keep the answer, not the question

A ride planner that forgets every ride is a toy. Saved rides (ROADMAP phase 2) give a rider somewhere
to keep the good ones: a star rating, notes, and when they last rode it. The same list holds rides
already ridden and rides saved to ride later — the two are distinguished by whether `lastRiddenAt` is
set, not by living in separate places.

**Store the plan, not the request.** The tempting design is to keep the `PlanRequest` and replan on
open: a few hundred bytes instead of ~100 KB. Rejected. A saved ride must be the ride that was saved,
and a replan can return something different after a graph re-import, a scoring change, or a charger
going dark — silently, with no way for the rider to tell. Storing the server's answer also means the
list works with no signal, which matters on the kind of road this app sends people down. The cost is
measured: an 87-mile charging loop is 108 KB on disk, so a hundred saved rides is about 10 MB.

`PlanResult` and everything under it therefore became `Codable` rather than `Decodable`, round-tripping
through the same snake_case coder pair the API uses. The wire format is now also the storage format,
which is a constraint worth knowing about: a field removed from the API is a field that stops loading
from old saved rides.

**Layout:** `Application Support/SavedRides/index.json` holds the summaries and is read at launch;
`plans/<uuid>.json` holds one plan each and is read only when a ride is opened. A list that loaded a
polyline per row would get slower with every ride kept. The plan file is written before the index
entry, so the failure mode is a stray file rather than a row pointing at nothing.

**Saving is explicit.** Auto-saving every plan as history was considered and dropped: "Another" is the
most-used control in the app, and the list would fill with rejected loops. The rider taps Save.

Local only, no iCloud in v1, and nothing here is ever sent anywhere — consistent with the app having
no account and one network peer (principle 1). A ride's notes are the most personal thing the app
holds, so this is not a place to get clever later without a decision.

## ADR-034 · 2026-10-01 · Reach: sorted by battery, not by distance

A rider low on charge has a different question from a rider planning a Sunday. Not "what's nearest"
but "what can I still get to", and the two give different answers often enough that the distinction
is the whole feature. Measured from Ramona on a Zero FX at 20 %:

| charger | road distance | climb | energy |
|---|---|---|---|
| Poway Unified | 21.6 km | 221 m | 1.42 kWh |
| Safari Park | 19.3 km | 159 m | 1.45 kWh |

The nearer, flatter one costs more. The FX burns 68.7 Wh/km on fast roads against 38.4 in town, and
Safari Park is reached on faster roads. Sorted by distance a rider picks the wrong one, and on a
near-flat battery there is no second attempt.

**`POST /v1/reach`** prices candidates by routing each one for real and walking the same energy model
that plans charge stops, then sorts by the fraction of the pack the ride would take. Ten routes per
request, four at a time, behind the plan rate limiter (ADR-030) — it must not be the cheap way around
it. Cached for three minutes against a start rounded to ~100 m and a charge rounded to 5 %, because a
wandering GPS fix would otherwise re-route ten chargers a second.

**The search radius is a bound, not a guess.** Road distance is never shorter than the straight line,
so nothing beyond the pack's best-case range (city consumption, flat, margin included) can be reached.
When *nothing* is in range the search widens once and marks everything out of range: "the nearest is
7.6 km away and needs 6 % when you have 5 %" tells a rider to ride gently, and an empty screen tells
them nothing.

**`style: "efficient"`** on a point-to-point plan returns the minimum-energy route as an ordinary
plan, so the ride view draws it with no special cases. It routes three candidates on the `direct`
profile — plain fastest, plus two that penalise motorways, high posted speeds and steep climbs — and
returns whichever our own energy model says costs least. Three, rather than one heuristic, because
the heuristics disagree: pushing off the freeway made a San Diego → Ramona route longer (57.0 → 60.2
km) and higher (971 → 1048 m) and still a fifth cheaper. Verified against the live graph on
2026-10-01 that LM accepts `distance_influence` and `average_slope` in a per-request model; every
multiplier is ≤ 1, as ADR-009 requires. The model that prices the list is one of the three, so the
route a rider gets after tapping is never worse than the percentage the list promised — there is a
test asserting exactly that, by identity rather than by equality.

Two things only real data showed:

**Density.** Downtown San Diego has 395 usable sites inside the range of a flat battery, and the ten
nearest were ten parking garages in three blocks, every one reading "needs 0 %". The list now keeps
the best site per kilometre-wide patch, by the existing `siteQuality`. Out in the country, where this
feature actually matters, sites are tens of kilometres apart and it changes nothing.

**The reserve rule turned on its owner.** `soc_min_arrival` defaults to 15 % and the check is `>=`,
so a rider at 15 % was refused outright — exactly the rider this is for. Arriving nearly empty is the
point of a ride to a charger, so efficient routes default that reserve to zero, and the error text
for everyone else now says what to do instead of naming a field.

**No charge stops on the way.** The destination is a charger. Planning a stop en route meant telling
a rider to charge 0.5 km away in order to reach the charger they had just chosen, and turned a
twenty-minute ride into an eight-hour headline. Efficient routes report energy and feasibility and
plan no stops; "you will not make it" stays loud, because it is the one thing the rider can act on.

Nothing about this is stored. The charge level is typed by the rider, used for one request, and never
written down — same position as every other number in this app (ADR-017).

## ADR-035 · 2026-10-01 · Putting a ride down and picking it up again

Paul's observation, and an obvious one once said: a rider half-way round a loop is exactly the rider
who needs ADR-034. Find a charger, detour to it, charge — and then what? Before this, the ride was
gone and the only way back was to plan a new one from the charger, which is not the ride they were on.

**Pause stores the geometry, not a plan.** What's kept is the part of the polyline not yet ridden,
split at the vertex nearest the rider. It can't be kept as a plan because resuming has to be routed
fresh: a rider who detoured eight miles to a charger is not where they stopped, and a stored plan
would start in the wrong place.

**Resuming rejoins ahead, not back.** The rejoin point is the nearest vertex of what's *left*, not
the spot the ride was put down. Routing back to the pause point would ride the detour twice — once
to the charger and once back — which is the obvious implementation and the wrong one.

**Via points, because the profile wanders.** `POST /plan` now takes `via` on a point-to-point ride
(≤ 24, ADR-009's tighten-only rules unchanged). Measured 2026-10-01 on a 71 km remainder: seven via
points held 8 of the original 14 named roads, sixteen held 11. Left looser the curvy profile does its
job too well and finds its own bends between the pins, which is a nice ride but not the one that was
interrupted. The app samples 16. The response now echoes `style` too, so a resumed leg can ask for
the same kind of route it is continuing.

**One paused ride, not a list.** A rider has one bike and is on one ride. It is kept in Application
Support and survives the app being killed, which is the normal way this ends — the phone dies, which
is why they are at a charger in the first place.

**The loop ambiguity is real and is surfaced, not hidden.** On a loop the start and the finish are
the same place, so a rider standing near either gives a split the app cannot decide: it has no
odometer and does not track where anyone has been. It resolves towards "the whole ride is still
ahead", because offering a ride already done is a smaller harm than telling someone half-way round
that they have finished. The split is shown when pausing — *"21 mi ridden, 66 mi to go"* — with a
one-tap way to say it is wrong. Fixing this properly needs breadcrumbs, which means tracking where a
rider has been, which this app deliberately does not do (ADR-017).

Nothing here goes near the server beyond one more plan request. The paused ride lives on the device.

## ADR-036 · 2026-10-01 · Headless signing with an Admin ASC key

Releases depended on a GUI login. `xcodebuild` provisioned using the Apple ID signed into Xcode →
Settings → Accounts, and that session expires silently and mid-session: build 74 signed and uploaded,
build 76 two hours later failed to export. The fix is always "sign in again", which needs a password
and a 2FA code, which means no release can complete without a human free at that moment. With builds
increasingly shipped from a session rather than by hand, that is the wrong dependency.

An **Admin-role App Store Connect API key** provisions headlessly. Only Admin may use cloud-managed
distribution certificates — the existing App Manager key gets "Cloud signing permission error" — so
this needed a second key rather than a permission change on the first. Verified 2026-10-01 by
exporting the build-76 archive with it: `EXPORT SUCCEEDED`, no cloud-signing error.

**The two keys do different jobs on purpose.** `SIGNING_KEY_ID` (Admin) is touched only by the
provisioning step. `APP_STORE_KEY_ID` (App Manager) keeps doing uploads and release notes, which is
every routine operation. Least privilege for the common path, and revoking the Admin key leaves
uploads working.

**What this costs.** A `.p8` on disk that grants Admin on the whole developer account to anyone who
copies it. Admin can manage users, which is a persistence mechanism: someone with the file could add
an account and keep access after the key is revoked. The alternative — a manually created, non-cloud
distribution certificate kept in the login keychain — avoids the powerful secret entirely and was
offered, at the cost of annual certificate and profile renewal and a private key that must be backed
up or the app cannot be built from a new Mac. Paul chose the key. Revocation is immediate from Users
and Access → Integrations, and because it is a separate named key, revoking it does not disturb
uploads.

Two pieces of hygiene found while doing this, both fixed: `*.p8` was not actually in `.gitignore`
despite CLAUDE.md claiming it since the first build, and the App Manager key was `-rw-r--r--` on
disk. Nothing was exposed — the keys live outside the repo — but neither should have been true with
a higher-privilege key about to land beside them.

`SIGN_WITH_KEY=0` still falls back to the Xcode session, for a machine with no key installed.

## ADR-037 · 2026-10-03 · A watcher that doesn't share fate with what it watches

Planning the public beta turned up the obvious gap: there was no monitoring of any kind. The stats
dashboard is LAN-only counters, and the first notice of an outage would have been a tester's email.
At fourteen plans a week that is tolerable; with strangers it is not.

**It runs on the Pi, not on axiom.** Everything serpentine serves lives on axiom — the API,
GraphHopper, the station data. A health check there would go quiet at exactly the moment it was
needed. The Pi is a separate machine that is already always-on and already internet-facing.

**It is a systemd timer, not a Prefect automation**, even though Prefect is running on that Pi and
already drives ntfy for tgn-whisperer. Same reasoning one level up: a monitor hosted by a scheduler
fails silently when the scheduler wedges, and nothing announces that alerting has stopped. A
`oneshot` service on a two-minute timer has no shared dependency beyond systemd itself.

**Two checks, because they break separately.** The LAN API (`axiom:8990/v1/health`) says whether the
service and GraphHopper are alive; the public URL says whether Caddy, TLS, DNS and the WAN are. A
rider only experiences the second, but the first says which half to look at. It also alerts when
charger data goes unavailable, which is a silent degradation — plans keep working while charge stops
quietly stop appearing.

**Three strikes, then state changes only.** One dropped packet should not wake anyone, and a
six-hour outage should send one message rather than a hundred and eighty. Recovery sends one more,
so "no alerts" never has to mean "I hope it is fine". Verified end to end before deploying: healthy
is silent, the third consecutive failure sends one high-priority alert naming which check failed,
further failures are silent, and recovery sends exactly one message.

ntfy matches what tgn-whisperer already does, and `serpentine-alerts` is Paul's own topic. **The
topic is public and guessable**, so anyone who tries the name can read the alerts and publish to
them. Nothing sent carries rider data — status, which check failed, and a version string — but
treat it as world-readable, and know that a spoofed "Serpentine is back" is possible. A random topic
name or an ntfy token would fix both if that ever matters.

Still missing: nothing watches the watcher. If the Pi dies, there are no alerts and no notice of
their absence. A dead-man's-switch service is the usual answer and is not worth adding yet, because
a Pi that is down also takes the site down, which is noticed another way.

## ADR-038 · 2026-10-07 · Counting platforms without counting devices

With two clients now — Apple and Android — "which app is this worth building for" became a question
the dashboard could not answer. Clients send `X-Serpentine-Platform: ios | ipad | mac | android | web`
and the server keeps a tally per hour alongside the existing mode and budget counters.

**A header, not a request field.** The plan cache key is a SHA of the marshalled request, so a
`platform` field in the body would split the cache four ways for rides that are otherwise identical —
four GraphHopper fan-outs where one would do. The header never reaches the cache key.

**Allowlisted, because the value comes from a stranger.** The header is client-supplied, so without a
fixed set of accepted values anyone could mint a new map key per request and grow the bucket without
bound. Unrecognised values are counted as `other`, which is also where `curl` and anything that
doesn't send the header lands.

**It stays a count, not a fingerprint** (ADR-026): one word in, one increment out. No device
identifier, no OS version, no model. The privacy page says so in the same words it uses for the
existing counters, because the rule hasn't changed — only the number of categories.

**The migration is the interesting part.** `CREATE TABLE IF NOT EXISTS` does nothing to the database
that already exists on axiom, so columns added to the schema would never have appeared there and
every flush would have failed on "no such column". `addColumns` runs one `ALTER TABLE ... ADD COLUMN`
per column, each in its own `sqlite3` invocation because the CLI abandons the rest of a batch after
the first error, and after the first run every one of them fails with "duplicate column name", which
is the expected and ignored outcome. There is a test that builds a pre-platform database, opens it
with the current code, and checks the counts round-trip — verified to fail without the migration.

The `addTo` guard now walks maps as well as ints, because `Platform` is a map and the previous
reflective test would have let a missing merge through silently.

## ADR-039 · 2026-10-14 · GPX shaped for a device that cannot search

Paul is considering a Beeline Moto II. It is a 53 mm display with four buttons, no GPS of its own,
and — the fact that drives everything here — **no POI search of any kind**. It cannot find a charger,
and when it reroutes it re-plans with its own EV-unaware engine. Of our three export paths, only GPX
reaches it: Apple and Google handoff open a phone app. So the GPX exporter stops being a convenience
and becomes the whole contract with that device.

**This app owns the plan; the Beeline displays it.** Every choice below follows from that.

**One intent per file.** Beeline picks its import mode from what a file contains, in the order
track → route → waypoints — a file holding a `<trk>` is treated as a track whatever else is in it.
So `?for=` emits three separate files rather than one rich one. Note that GPX 1.1's schema order
(`metadata?`, `wpt*`, `rte*`, `trk*`) is a different thing from that precedence, and reordering XML
to steer the mode would be both invalid and futile.

**Charge stops are the only `<wpt>`.** In waypoints-only mode every waypoint becomes a routing
via-point, so a shaping point would bend the route and clutter the device's editor. Backups appear in
the `route` file only, where they are markers rather than via-points: the device cannot add a charger
mid-ride but a waypoint can be skipped with the side buttons, so a thin margin is worth a skippable
marker — and is worth *not* having in the file where it would route the rider through it.

**The waypoint name is the one channel onto the device's screen**, so it leads with what decides a
rider's next move and the numbers never give way:

    El Capitan — 8x 6.5kW — 112 min — arrive 18%

43 characters against a ~45 budget. When a site name is too long the name truncates and the facts
survive, because "Ramona Shopping Sun…" is still recognisable and "25 mi" cut in half is not. The
`<cmt>` carries arrival and departure charge plus what the next leg costs; `<desc>` always carries
the address, because Beeline reads addresses into its editor and keeps them on re-export.

**Defaults are unchanged.** A bare `.gpx` is still a track. Changing that would silently alter every
existing Share GPX on both clients — and a track remains the right lingua franca for Kurviger,
Garmin and Calimoto, which are not going away.

**Sizes, measured rather than assumed.** Beeline's 4 MB limit is hard, so the writer refuses an
oversize file rather than shipping one that cannot be opened. A real 107.8 km loop has 1,714 polyline
points — about 16 per km — so the 500 km ceiling is roughly 8,000 points, which lands near half a
megabyte. A real charging loop exported at 413 B / 1.5 KB / 154 KB for the three variants. The limit
is nowhere near binding; the refusal exists for the case that is not a real ride.

Still to build on the app side, from the same contract: a mode picker in the share sheet, help text
naming the Beeline app versions that offer the mode picker at all (iOS 3.4.2295+, Android 4.2.5277+),
a warning over ~25 waypoints, and plain words that a device reroute throws our charge plan away —
the re-plan-from-here half of that already exists as pause and carry on (ADR-035).

These are device facts from Paul's research, not from a Beeline we have tested against. The exporter
is written to the contract; nothing here is confirmed on hardware, and the checklist in that contract
is the acceptance test when a device arrives.

## ADR-040 · 2026-10-21 · A waypoints file has to be a ride, not a list of stops

First contact with real hardware. Paul has a Beeline Moto II (the motorcycle is still to come, which
turns out not to matter: the device contract is a file-format question and nothing in it needs a
bike). Three findings, in rising order of how wrong we were.

**A one-stop ride imported as "0.0 miles".** ADR-039 decided that charge stops are the only `<wpt>`,
reasoning that in waypoints-only mode every waypoint is a routing via-point, so a shaping point
would bend the route. That is true and it missed the obvious: a route needs endpoints before there
is anything to bend. A loop with one charge stop exported as a single `<wpt>`, and one point has no
length and no direction. The device was right.

The waypoints file now carries **start, then the stops in route order, then finish**. Both ends come
from the handoff, which has already moved them onto public road via `publicEndpoints` — a charger
car park or a driveway is a bad place to ask a device to begin. The middle is read back out of the
handoff's *forced* waypoints, which are by construction exactly the charge stops and an
out-and-back's turnaround, already sorted into route order; the labels they carry (`chargeLabel`,
`turnaroundLabel`) are now shared constants, because a literal in two places would drift and
silently empty the file again. On a loop the finish repeats the start, which is what closes it.

Road-shaping waypoints still stay out, for ADR-039's original reason, which was never wrong — each
is a via-point the rider has to press past, and pinning roads is the route file's job. The turnaround
is in because an out-and-back without it is a different ride.

**The explainer described a menu that wasn't there.** A ride the battery covers outright has no
charge stops, so the server refuses a waypoints export (correctly — the file would be empty) and the
menu shows two items. The help sheet went on listing three and recommending the missing one. Reported
from TestFlight build 99 as two separate pieces of feedback, which is the system working. `GPXHelpView`
now takes the kinds the menu is actually offering, so the two cannot disagree, and says plainly why
the third is absent.

**Route mode re-routes harder than expected, and that is still open.** A 43 mi / 1h13 curvy
out-and-back imported as 41.7 mi / 1h 3m and **31 % highways** — on a route built to avoid them,
with straight chords drawn across terrain where our `<rte>` points are sparse. Consistent with what
ADR-039 predicted qualitatively, much worse quantitatively. If it holds up, "start with Charge
stops" is the wrong advice for a curvy-road app, because that mode gives the device even less to go
on and it will route its own way between stops; Exact path may be the only mode that preserves the
product, at the cost of turn prompts. One observation, and the import mode was inferred rather than
recorded, so nothing is changed on that basis yet. The test that settles it is importing all three
exports of *one* ride with at least one charge stop and comparing distance, time and highway share
against ours.

The lesson worth keeping: ADR-039 was written from research and reasoned carefully to a conclusion
that one import disproved in ten seconds. Device contracts are cheap to test and expensive to assume.

## ADR-041 · 2026-10-21 · One file. The device has a better picker than ours

Six imports into a real Beeline Moto II, hours after ADR-040, and the premise under ADR-039 is gone.

**The device asks.** ADR-039 held that a Beeline picks its import mode from a file's contents, in the
order track → route → waypoints, and that "a file holding a `<trk>` is treated as a track whatever
else is in it", so one file could not serve two intents and three files were "the only honest lever".
It does not work that way. On import it shows a dialog — **Turn-by-turn** ("Popular, best for road"),
**Breadcrumb** ("Best for off-road"), **Waypoints only** ("Best for manual editing") — and it builds
that menu from what the file holds. A waypoints-only file offered two options; a file with a track
*and* waypoints offered all three. Contents decide what is *available*; the rider decides what is
*done*. Those are two axes and ADR-039 collapsed them into one.

**And fidelity is all about point count.** Measured, same rides, Turn-by-turn each time:

	charge stops   3 points       44 mi → 28.0 mi, 84 % highways   a different ride that touches a charger
	route outline  ~12 points     43 mi → 41.7 mi, 31 % highways   recognisable, quietly altered
	track + stops  2,255 points   96.8 mi → 96.7 mi, no warning    the ride

Three pins over a 44-mile loop is not a route, it is a hint, and the device fills the gap with
freeway. Our own copy was telling riders to "start with Charge stops" — the mode that deletes the
ride — because ADR-039 reasoned from "waypoints become via-points, so you get turn-by-turn between
them" without asking what happens *between* them.

**So: one file, `?for=all`** — the track and the charge stops together — and the app shares that and
nothing else. The three-way picker is gone; the device asks better than we did, and the help sheet
now just says which answer to give. `waypoints`, `route` and `track` stay in the API because they are
published and another client may want them, and a bare `.gpx` is still the track, unchanged since the
first build.

**Waypoints do survive a Turn-by-turn import** — the device showed "Waypoint 1 / 1" while navigating
an imported ride. That was recorded wrongly first: the pre-ride sheet showed tolls and ferries and no
stops, and was read as proof they had been dropped, when the sheet is paginated and only one page had
been looked at. The help text shipped and corrected within the hour. A reminder that "I looked and it
wasn't there" is a claim about where you looked.

**Two smaller findings.** A device may report "turn directions unavailable" for a short stretch —
0.2 mi of 96.7 in our case — where our track passes within 19 m of a charger that sits in a car park
it cannot route through. Harmless, and not worth moving the route for. And the device's riding
estimate ran 20 % *longer* than ours on the same roads (3h22 against 2h49), which is the opposite
direction from the ETA warning we print; that warning is about charging dwell and is still true
against our total, but our riding estimate is the optimistic one and nobody has ridden either yet.

ADR-039 is not withdrawn: its file shapes, its naming budget, its size limits and its "charge stops
are not shaping points" all survived contact. What failed was every sentence about what the device
would do with them — reasoned carefully, confidently, and from research. Three of its device claims
have now been falsified in a single evening of testing that cost about an hour.

## ADR-042 · 2026-10-21 · Keep the waypoint names a Beeline won't show

A waypoint named exactly `Park` — no numbers, no punctuation, nothing to truncate — imported into a
Beeline and navigated as **"Waypoint 1 / 1"**. The name is not surfaced.

That falsifies the last unchecked claim in ADR-039: *"the waypoint name is the one channel we have
into the device's own screen"*. It is the reason `wptName` packs ports, power, dwell and arrival
charge into a 45-character budget and truncates the site name rather than the numbers, on the
argument that "Ramona Shopping Sun…" is still recognisable while "25 mi" cut in half is not. That
reasoning is sound and it is answering a question the Beeline never asks.

Caveat worth keeping: every screenshot so far is the **phone app**, not the 53 mm display on the
bars, which no test has seen. If the app doesn't carry the name the device almost certainly doesn't,
but that is inference.

**The names stay.** They cost about forty bytes each in a 155 KB file, and Kurviger, Calimoto, Garmin
and anything else reading GPX do show them — the exporter has never been Beeline-only, and ADR-039's
`<desc>`-carries-the-address decision rests on the same reasoning. Deleting work because one device
ignores it would be optimising for the device we happen to own.

What changes is what we say. The help sheet claimed "how much of the detail it shows varies", which
was a hedge written when we didn't know; it now says plainly that a Beeline numbers the stops rather
than naming them, so the dwell and the arrival charge stay on the phone. A rider who expects to read
the plan off the bars and finds "Waypoint 1 / 1" has been told something false by us, and that is the
failure worth preventing.

**Confirmed later the same evening, by driving the Mac Catalyst build directly.** Importing the same
`Park` file as Turn-by-turn and dumping the route preview's whole accessibility tree gives exactly
five elements — `"1.9 mi"`, `"7 min"`, `Route-Motorcycle`, `Save`, `Go`. The name is not on another
page or scrolled out of view; it is not in the user interface at all. That is a stronger claim than
the one made above from a screenshot, and it is the form this kind of finding should take: an
inventory, not a look.

The vendor's own wording, from the dialog's "How does this work?" links, since our help text has to
sit beside it without contradicting it: Turn-by-turn *"creates a route with turn by turn directions,
matched to the closest suitable roads and trails"*; Breadcrumb *"shows the shape of the trail to
follow, not necessarily on roads or paths"*. Our copy says the same things in plainer words, so it
stands.

That "matched to the closest suitable roads" also explains a result that looks alarming and is not:
the 1.11 mi test loop imported as 1.9 mi, 71 % long, on both the phone and the Mac. Fidelity was
within 0.1 mi over 96.8 miles and is terrible over one, because the fixture doubles back along a
single street and 33 points do not constrain a matcher that would rather go round the block than
make a U-turn. An artifact of a toy route; real rides are long and do not retrace themselves. Worth
knowing before someone tests with a short loop and concludes the exporter is broken.

The three-option dialog appears identically on the Mac build, so none of this is phone-specific.

Running tally for the evening: of ADR-039's device claims, the mode-precedence rule, the
"waypoints-only is best for a Beeline" recommendation, the "charge stops are the only waypoints"
shape and now the name-as-a-channel argument have all been wrong. Its file shapes, size limits and
schema ordering have all been right. The pattern is not subtle — what we could test locally we got
right, and what we reasoned about a device we had never touched we got wrong, every time.

## ADR-043 · 2026-10-26 · Demo rides, and the roads that refuse an out-and-back

The product page names US 129 at Deals Gap and US 550 out of Ouray as if you could ask for them.
You could not. And a rider who has just installed the app, before granting location or typing
anything, is looking at an empty form and a disabled button — the worst possible first screen for
something whose whole pitch is "it knows the good roads".

So: a short catalogue at `GET /v1/rides`, embedded like `vehicles.json`, planned in one tap.

**An entry is a road, not a town.** Picking "Deals Gap" and planning a loop in the vicinity would be
worse than having no feature at all, because the app would have named the road and then not ridden
it. Each entry carries both ends.

**The mode had to change, and the reason is interesting.** The first draft made every entry an
`out_and_back`, which seemed obvious: ride the famous road, come home. Every one of them failed, and
two failed in a way that looked like bad coordinates. ADR-015 routes an out-and-back's return
through a ±300 m corridor penalty, because out-and-back means *different roads on the way home*. But
a famous road is very often the **only** road — the Dragon, Palomar South Grade, the Million Dollar
Highway — so the mode designed to avoid retracing refuses precisely the roads this catalogue exists
for. They are `point_to_point` now, which is also how riders describe them: Ouray to Silverton, Red
Lodge to Cooke City.

**Verification is the part that earned its keep.** `tools/check_rides.py` plans every entry against a
live server and asserts the result *contains the road the entry names*. That check is not optional
decoration: the first run scored **3 of 8**. Two entries would not plan at all, three planned
perfectly well and quietly rode somewhere else — town streets in Robbinsville instead of the
Cherohala Skyway — and one was riding the right road under the wrong name. None of that is visible
from the JSON, and a unit test cannot see it either; only a real plan against a real graph can.
Endpoints now come from geocoded towns rather than my guesses at where a road ends, because
"Cannot find point" is what you get for putting a coordinate thirty metres into the trees.

Structural checks live in `parseRideCatalog` and run at **startup**, so a malformed catalogue fails
the deploy rather than the rider's first screen. It rejects swapped lon/lat — everything here is
`[lon, lat]` and a swapped pair is usually still a valid point somewhere useless — a turnaround on
top of its start, an end in another state, and modes the app cannot plan.

**`country` is on every entry from the first one**, while all eight say `US`. The graph is US-only
today and Paul's riders on BikeSocial are not; an entry added before its graph exists cannot plan at
all. Free now, annoying later.

## ADR-044 · 2026-10-27 · Free and donation-supported, and what that makes the product

**Decision.** Serpentine is free. No price, no subscription, no in-app purchase, no paid tier, no
trial, nothing held back. The only ask is a **Buy Me a Coffee** link, and it lives on the web pages
— `about.html` and `support.html` — not in the app. Principle 6 in CLAUDE.md, "one-time purchase",
is replaced.

**What prompted it.** Paul read that LiveWire sold **358 motorcycles** last year (WSJ, 2026-10-27,
as relayed — I have not read the piece). Two honest corrections to the inference, neither of which
changes the conclusion: the bike this app was built around is a **Zero**, not a LiveWire, and Zero's
volumes are larger though it publishes none; and Serpentine plans perfectly good rides for a petrol
bike, since charging is a toggle. But the number is the right order of magnitude for the question it
answers. An electric-motorcycle-first route planner is priced into a market of a few thousand new
bikes a year across all brands, minus the riders who don't plan rides, minus the ones who won't pay
for an app. There is no price that makes that a business, and *pretending* there is costs real work:
a paid tier means receipts, refunds, tax, App Store pricing matrices, a support obligation measured
in money, and a reason to hold features back so a free tier looks thin.

**What free buys that money wouldn't.** Everything downstream gets cheaper. No feature has to be
reserved for a paid tier, so the product can simply be good. The UK — a real audience, since Paul is
in front of BikeSocial's riders — stops being a pricing, VAT and refund question and becomes purely
an engineering one (a 2.04 GB graph and the Type 2 connector vocabulary; see the UK notes). And the
thing that is actually distinctive stops competing with revenue for the top of the page.

**So privacy is now the pitch, and the shop window leads with it.** Every competitor in
FEASIBILITY.md is a subscription with an account, which means a user database. Serpentine has no
account to create, which is a stronger claim than a promise not to misuse one. `about.html` gained a
Privacy section making the specific, checkable claims rather than the vague ones: one host and it's
Paul's own Mac; a plan lives in memory for up to 24 h (`planCacheTTL`) and is never written to disk
or logged; the access log keeps half an IPv4 (`ip_mask 16 32`) for 30 days (`roll_keep_for 720h`)
and no routes; the rate limiter keys on a salted hash whose salt is fresh per process
(`server/limiter.go`); saved rides never leave the device; the charger lookups go out from the
server with nothing about the rider attached. Each of those was re-read in the code and the
Caddyfile before being printed on the page — the lesson of the 2026-10-03 log incident is that a
published privacy claim is a thing to verify, not to remember. The section also states what is *not*
ours to promise: the map and place search are Apple's, and search terms go to Apple.

**The link is off-site and the app contains no payment code.** Two reasons, and only one of them is
Apple's. The first is principle 1: a Buy Me a Coffee *widget* is third-party JavaScript on a page
that currently loads nothing from anywhere, and it would be tracking the visitor while the page next
to it promises there is none. A plain link costs nothing until it is clicked, and then the visitor
has chosen. The second is that Apple's rules on tips and donations — IAP for tips, the anti-steering
guidelines, and whatever the 2025 US injunction left of them — are a thicket **[unverified; check
before any in-app ask]**, and we do not have to enter it: `AboutView` already links to
`serpentine.phfactor.net`, so the path from app to coffee exists without the app taking a position.
If the link ever moves into the app, that is a new decision with homework attached.

**What this does not change.** Server cost still has to stay flat — more so, because there is now
no revenue line at all to set against it. The rate limits of ADR-030 are the budget, caching still
matters, and "no per-request third-party billing" survives from the old principle 6 intact. Free is
not a reason to be careless with somebody else's bandwidth or with Paul's electricity.

**The risk worth naming.** Donations fund approximately nothing; the realistic income is zero and
the correct expectation is zero. This decision is an admission that the project is a hobby that
other people may use, and it should be re-read as such the next time a feature is justified by "it
would help us sell it". Nothing is being sold.

**Note, 2026-10-30: the link is pending, not live.** `buymeacoffee.com/phfactor` is unclaimed, so
the three pages say a donation page is coming instead of linking a 404. The pages shipped in that
state deliberately — a live page that says "Pay once" is worse than one that says the ask isn't
ready, and a dead donate button is worse than both. The privacy policy's Money section is written
in the future tense to match, because a policy describing a link that does not exist is the same
kind of untrue as the Caddy log block that promised masked addresses for two weeks while logging
full ones (`infra/README.md`, found 2026-10-03). When the handle is claimed, the edit is
three sentences and a deploy.

## ADR-045 · 2026-11-06 · Ride time is free-flow plus an allowance, not GraphHopper's number

**Context.** Paul planned a ~25 mi loop around Del Mar / Carmel Valley and compared it with the
same corner of San Diego in Beeline's app. Serpentine said 25 mi in 41 min; Beeline said 26.5 mi in
61 min. That is **36.6 mph against 26.1 mph** — a twenty-minute gap on a forty-minute ride, which a
6 % difference in distance cannot explain.

The cause is that we were passing GraphHopper's time through untouched (`plan.go`,
`TimeS: math.Round(float64(p.Time)/1000)`), and GraphHopper's time is free-flow. Three things
compound, all pushing the same way:

1. `infra/graphhopper/custom_models/serpentine.json` sets speed to
   `min(car_average_speed, max_speed * 0.9)` — a posted-limit through speed.
2. **`turn_costs` is absent from `infra/graphhopper/config.yml`**, so junctions and turns cost
   nothing.
3. We hold no traffic data at all, which is principle 6 working as designed, not a bug.

Reproduced 2026-11-06 on a University City loop: 23.0 mi in 44 min claimed, with **1.75 mi of
Clairemont Mesa Blvd at 42.1 mph** and **2.0 mi of Sunset Cliffs Blvd at 44.9 mph** — straight-
through speeds on roads with a light every few hundred metres. That loop measured 78 % primary +
secondary and 74 % built-up. The error concentrates in town: a 120 km Ramona loop claimed 40.8 mph
at 82 % rural, against 29.4 mph for an urban loop at 12.5 % rural.

ADR-018 anticipated this in writing — "GraphHopper's motorcycle speeds are themselves optimistic on
tight roads", and "calibrate `budgetSpeedKMH` from the first real ride logs" — and then nothing was
done about it for seven weeks.

**What this broke.** Not mainly the number on the screen. ADR-018 plans a `duration_s` request to
97 % of the budget *measured in GraphHopper seconds*, so "I have 45 minutes" was buying a ride that
really took 65. The time budget is the one feature whose entire promise is the figure that was
wrong, and it failed in the direction that gets a rider home late. Charging inherited it too, since
`planCharging` was handed free-flow seconds as the ride time.

Energy did **not** inherit it: `energyProfile` keys consumption off `max_speed`, not off the travel
speed, so the charge plan was never corrupted by the optimistic clock — and a rider really
averaging 26 mph burns less than the model assumes. That one errs safe.

**Decision.** Correct in serpentine-api, in `server/timing.go`. `rideTimeS` = GraphHopper's
free-flow seconds plus a delay allowance, and *everything* that quotes a duration or spends one
against a budget goes through it: `time_s`, the turn list, the charging ride time, the A→B detour
budget, and the per-charger times in `/v1/reach`. It lands before the ADR-018 budget loop, not on
the way to the screen, because the budget was the real casualty.

The allowance is structural rather than one global multiplier, so each term names a cause that can
be checked against a ride log on its own:

- **Interruptions** — signals, stop signs, cross traffic, pedestrians — at a rate keyed on road
  class *and* urban density together. Arterials (trunk/primary/secondary/tertiary) get
  36 / 24 / 5 s per km at city / residential / rural density; local streets get 10 / 8 / 3.
  Grade-separated road gets nothing. The two axes are needed because the error lives where the
  *modelled speed is high and the interruptions frequent* — a city arterial signed 50 mph that
  GraphHopper rides at 45. A residential street is already modelled near its real speed, so
  charging it the arterial rate would count the same slowness twice.
- **Corners** — 12 s per km of curvy road (curvature < 0.94, the same threshold `computeStats`
  uses), for the ADR-018 term: the posted limit is not achievable through a tight sequence.

Measured against the live graph, 2026-11-06: a Del Mar 40 km loop goes 32.4 → **26.3 mph**, against
Beeline's 26.1 for the same area. Ramona 120 km goes 42.5 → 35.6 mph; Palomar 200 km 37.0 → 32.0.
Rural rides gain 16–20 %, town 23–30 %.

`budgetSpeedKMH` drops **55 → 42**. It was the first distance guess for a time budget, tuned against
free-flow time, and once rides were charged for signals it was high enough that the three-attempt
correction loop could still hand back an overrun — a 30-minute request came back as a 31.4-minute
ride. 42 km/h is the low end of the corrected range, so the first guess now errs short and the loop
grows it.

**Rejected: enabling `turn_costs`.** It does not do what the name suggests. Verified against
GraphHopper's own docs and forum 2026-11-06: enabling it means exactly two things — OSM turn
*restrictions* are respected, and u-turns are forbidden or cost `u_turn_costs`. A maintainer states
plainly that it "does not necessarily produce more realistic travel times (except the fact that the
routes no longer involve forbidden turns)". There is no traffic-signal delay model in GraphHopper
and no finite per-turn penalty exposed. So it would buy us no accuracy here, while costing a profile
change — which ADR-009 says is hashed into the graph, i.e. a **63-minute full re-import** — plus
slower preparation and slower queries.

It remains worth doing *for a different reason*: without it our routes may contain illegal turns,
which Apple Maps then silently re-routes around, quietly breaking the handoff of principle 5. That
is a route-legality decision to take on its own evidence, bundled into the next re-import rather
than run for its own sake. **Not yet investigated: how often our routes actually contain a
restricted turn.**

**The part that is not settled.** The rates above are desk estimates — roughly 2 signals/km on a San
Diego city arterial times a mean control delay near 18 s — and **have never been fitted to a logged
ride**. They are honest about their own direction (early is fine, late is a broken promise) and they
match one independent app on one corridor, which is not calibration. `docs/calibration.md` says what
to measure. The response now carries `free_flow_time_s` and `delay_s` alongside `time_s` precisely
so the allowance can be refitted from a logged ride without re-deriving any of this, and so a bad
estimate can be told apart from a bad route.

**A correction worth recording**, because it nearly went in as a justification: the first cut keyed
the rate on urban density alone, and when a University City reproduction then read 22.6 mph against
Beeline's 26.1 for Del Mar, that looked like over-correction. It wasn't — those are different roads.
Measured on all three fixtures the two models land within 2–5 minutes of each other over a two-hour
ride. The class × density split stayed because it is the physically right shape and it separates
routes the simpler model conflates, not because it fixed a gap it never fixed.

### Addendum · 2026-11-07 · first logged ride: structure confirmed, rates unchanged

A 42.6 km San Diego ride was logged at 1 Hz (Beeline GPX, every point timestamped) with the bike's
own MBB and BMS logs, and map-matched onto the production graph. Full write-up and the per-class
table in `docs/calibration.md`; `tools/calibrate_ride.py` reproduces it in one command.

Riding time **67.5 min against 44.4 min free-flow, +52 %**. This allowance predicted 57.5 min, so it
closes somewhat over half the gap and the residual is **optimistic** — the wrong direction per
ADR-018. The shape held up: `freeway/residential` measured 1.2 s/km against a modelled 0, confirming
the grade-separated rule, and the three arterial rows ordered correctly and all wanted a correction
of the same rough size (1.3–2.0×).

**The rates were still not changed**, because every ratio from this ride is an upper bound and one
ride cannot separate the causes: it was Friday 15:00–16:14, the worst hour of the week on a San
Diego arterial; it was ridden in **Eco**, which caps exactly the signal launch the per-km term
models; and 5.4 km of it was I-805 at a median 18 mph, which is congestion we deliberately refuse to
model and which alone accounts for 4.4 of the 10 min residual. We have no time-of-day input and
never will, so these rates must represent a typical ride — fitting them to this one would make every
Sunday morning read late.

What this does retire is the claim above that the rates "match one independent app on one corridor,
which is not calibration". That agreement is now the weaker evidence: the corridor has been measured
directly and reads 23.5 mph including signals.

The MBB log earned its place. Three apparent signal stops of 124 s, 106 s and 150 s were one parking
event — `State change from RUN to STOP`, `Hibernating for 3600 sec`, `Board was reset. Source: Hib
Wake Pin` — with the Beeline logging through it on its own battery. Six minutes of parking would
otherwise have been fitted into the signal-delay rate. **A GPX alone cannot tell a traffic light
from a coffee stop; the bike can.**

### Addendum · 2026-12-13 · second ride: the allowance is right on a freeway, for a reason

The 2026-12-12 San Diego → Vista ride (54.6 km, 93 % freeway, median 68.8 mph) measured **40.2 min
against 39.0 min free-flow, +3 %**. This allowance would have added 83 s; the ride actually lost
71 s. Within noise, and on the conservative side of it — the first time that has been true.

That is a weaker result than it looks, because it is two large errors cancelling. The freeway rows
measured **negative** delay — −1.2 s/km rural, −6.4 s/km residential — which is not a defect: the
free-flow baseline is 90 % of the posted limit and this rider sat at or above the limit, so the
engine's own number was already slightly pessimistic. Against that, 1.96 km of `arterial/residential`
ridden at 11.2 mph measured 128.5 s/km against a modelled 24.0, a ratio of **5.35**. The two happen
to net out over 40 minutes.

So what this ride confirms is the part that was already confirmed — **nothing on grade-separated
road** — now on 51 km of it rather than 1.7, and at speed. It says almost nothing new about the
arterial rates, because it contains two kilometres of arterial. One caveat is new and belongs to
group riding specifically: **the MBB cannot tell a regroup from a traffic light.** The bike stays
keyed on while a group waits at an on-ramp, so `off_intervals` sees nothing and that time lands in
the signal-delay rate exactly as parking would have before the MBB log was used at all. The 5.35
above may be entirely genuine signal delay, or may be four bikes waiting for a fifth. Log solo rides
when the intent is to fit arterial rates.

## ADR-046 · 2026-11-16 · The test page's map comes from our own tile server, through this host

ADR-016 called its cached OpenStreetMap rasters a stopgap, and the replacement now exists: a
whole-planet Protomaps PMTiles archive on the Pi at `tiles.phfactor.net`, built the same day for
this page, fiber-map and MapMyFriends (Memento `/services/tileserver.md`). It serves vector tiles,
five MapLibre styles, glyphs and sprites, updates itself monthly, and answers browsers only when
their page is on phfactor.net.

**Decision.** The test page draws a vector basemap with MapLibre GL 5.24.1, added to the existing
Leaflet map as one layer through `@maplibre/maplibre-gl-leaflet` 0.1.4, so the route line and the
markers are untouched. Both are vendored and embedded like Leaflet. The page does **not** talk to
`tiles.phfactor.net`. `/v1/tiles/…` in serpentine-api relays four shapes to it — tiles, styles,
glyphs, sprites — and the page rewrites the style it receives so that every URL in it points back
at `/v1/tiles/`. `tiles.go` shrank from a disk cache with single-flight fetching to a relay; the
`-tile-cache` and `-tile-upstream` flags became `-tile-server`.

**Why relay, when the tile server would have accepted the page directly.** Loading from
`tiles.phfactor.net` was one line of JavaScript and it is what fiber-map does. But the rule here is
one host (principle 1), the page's CSP says `connect-src 'self'` and a test asserts the page names
no other host. A second hostname, even our own, would have meant loosening all three and
re-wording the privacy page to explain why two is still one. The relay costs two LAN hops of about
a millisecond each and keeps the sentence true as written. It also means the Caddy block needed no
change: `/v1/*` already reaches the API and the access log already collapses `/v1/tiles/…`.

**What the relay does not pass on.** It builds a fresh request with our User-Agent, `Accept-Encoding`
and the caller's `If-None-Match`, and nothing else: no address, Origin, Referer or cookie
(asserted in `TestTileRelayPassesTilesThroughUntouched`). Responses come back with five headers;
the tile server's CORS header is dropped. Tiles are relayed still gzipped rather than unpacked and
repacked. Paths outside the four shapes, a zoom past 15 or an x/y outside its level get 404 and
never reach the tile server. The archive itself and the TileJSON are not relayed: the first is
140 GB, the second names the tile server's address.

**No cache.** ADR-016 cached because OSM's policy asks for it and because every miss was a request
to someone else. Neither applies to our own server on the same LAN, and a 30-day cache would have
served tiles a monthly update had already replaced. The tile server sets `Cache-Control` and
`ETag`; browsers do the caching.

**The CSP gained two words, on one page.** MapLibre decodes tiles in a worker it starts from a
`blob:` URL and passes images as blobs, so the test page's policy adds `worker-src blob:`,
`child-src blob:` and `blob:` under `img-src`. A blob worker inherits the page's policy, so its
fetches are still held to `'self'`. The product, privacy and support pages keep the stricter
policy; a test checks that neither policy names a host or allows `eval`.

**Consequences.**
- OpenStreetMap's servers are no longer contacted by anything in this project. Before, they saw
  one request per tile from axiom. The privacy page's test-page paragraph says so.
- The page now depends on the Pi's tile service as well as axiom. If it is down the route still
  draws, on a blank map, and the browser console says why. Plans, GPX and the apps are unaffected.
- The dashboard's "tiles / cached" pair became "map tiles / served": asked for, and answered
  200, 204 or 304. Same two columns in `stats.db`, so no migration.
- `~/serpentine-api/tiles` on axiom, the old raster cache, is no longer read. It can be deleted.
- MapLibre GL stays on 5.x: 6.x is ESM-only with a separate worker file, which a page with plain
  script tags and no build step cannot load.
- The dark colour scheme gets the tile server's real dark style, chosen when the map is first
  drawn.
- Not done here: the apps. The relay already serves everything MapLibre Native would need, but
  replacing MapKit or the Google Maps SDK is its own decision (principle 5, sync.md).

**Amended the same day, after the first deploy: in production the relay is Caddy's, not ours.**
The relay shipped, the health check passed, and every map request came back 502 in 2 ms. The same
binary started from an SSH shell on axiom fetched the style without complaint. The difference is
macOS Local Network privacy: a launchd *agent* may not open a connection to another machine on
the LAN until someone approves it in System Settings, while daemons, root and anything started
from a terminal or SSH are exempt. serpentine-api had never needed the LAN before; GraphHopper is
on localhost and NREL and Open Charge Map are on the internet. Approving it by hand would work
until the next build, since the binary is unsigned and each one is a new identity to the system.

So `/v1/tiles/` is now answered on the Pi, by a `handle_path` in the site block that proxies tiles
to `pmtiles` on loopback and serves styles, glyphs and sprites from `/srv/tiles/www`
(`infra/caddy/serpentine.caddyfile`). That is where the tile server lives, so the detour through
axiom is gone and the map no longer depends on axiom at all. The page did not change: same URLs,
one host, same CSP, and the access log already collapsed `/v1/tiles/…`. The launchd job no longer
passes `-tile-server`. The Go relay stays for `make run`, where it works because a dev run starts
from a terminal, and its tests stay as the written specification of the four shapes. The two
implementations must be kept in step by hand. Where they differ today: Caddy does not range-check
x and y (pmtiles answers an out-of-range tile with some other tile, which is harmless), and it
proxies the caller's headers to `pmtiles`, which is our own process on the same machine, runs
with `--quiet` and keeps no log.

Two smaller scars from the same hour, both in `infra/README.md`: a Caddyfile matcher's arguments
split on whitespace, so a regular expression with a literal space in it is silently cut in two
(use `\x20`); and `sudo caddy validate` creates any new log file as root, which makes the next
reload fail, so validate as the `caddy` user. In both cases the guard that validates a candidate
config before it replaces the live one is what kept the site up.

## ADR-047 · 2026-11-18 · The errand ride can be fun, but not by stretching it

**Context.** Paul asked for errands with a ride attached: a start, one or two places he has to go
(pharmacy, ATM, grocery, school), and the best ride those stops allow. The API looked ready —
`point_to_point` already takes `via` points in order (ADR-035) and a detour budget (`max_extra_s`,
ADR-019), and nothing forbids `end` equal to `start`. Three measurements against production said
otherwise, and two of them killed a design.

**The handoff was broken, and that is the part that matters.** Only a turnaround and charge stops
became forced handoff waypoints, so a route through two errands handed Apple Maps
`["Balboa Avenue", "Genesee Avenue"]` — roads, picked by length — and Apple would have driven the
rider **straight past the pharmacy and the grocery**. A point the route passes through is not a
point the rider is told to stop at. This is the ADR-031 class of bug: correct in every routing unit
test, useless on the road. Fixed here, and `server/stops_test.go` fails without the fix.

**A detour budget cannot manufacture a detour.** Offered 45 minutes on three errand layouts, the
budget spent **0.0, 2.8 and 0.8 minutes**. `max_extra_s` chooses among paths between fixed
endpoints; riding out to a canyon and back is pure cost in that cost function with no reward, so it
never does it. The Ramona run is the clearest: 99.7 km through the best motorcycling country in the
county returned **0.34 km of curvy road and 29.6 km retraced**, because home → errand → home on a
chain is an out-and-back on SR-67. ADR-031 called a detour budget on an errand a contradiction and
hid the control; it was righter than its own reasoning.

**So the fun has to be generated, not budgeted.** Four constructions, same house in Clairemont, the
same two errands, 120 km target, twistiness 0.9. `tools/errand_ride.py` reproduces all of it:

| construction | curvy road | retraced | keeps |
|---|---|---|---|
| plain loop, no errands (the ceiling) | 3.48 km (3.2 %) | 3.5 km | — |
| **errands direct, then a real `round_trip`** | **3.68 km (3.2 %)** | **3.2 km** | **106 %** |
| errands + one scored far turnaround | 1.86 km (1.3 %) | 51.7 km | 54 % |
| errands with a detour budget (the chain) | 0.64 km (2.7 %) | 2.6 km | 18 % |

**Decision.** Errands are *stops*, not via points, and the fun is a stitched loop.

`stops` is a new field on `point_to_point`: points the route passes through **and** which become
forced handoff and GPX waypoints. Capped at 6, because each one spends a slot out of Apple's ten and
what is left is what holds the route to the roads we picked. It is deliberately exclusive with
`via` — both insert mid-route points, for opposite reasons, and mixing them would silently turn a
resumed ride's 16 route samples into 16 announced stops.

The ride itself is **the errands as a short direct chain, then the remaining budget handed to the
loop generator**, whose `round_trip` is the only thing here that produces a genuine circuit. It
measured at 106 % of a plain loop's curvy kilometres, so **the errands cost nothing**. Starting the
loop from the last errand rather than from home costs nothing either: 102.5 km at 3.1 % against
109.1 km at 3.2 %. The price is a path stitch in the server — joining two `ghPath`s, their
coordinates, instructions, details and cumulative distances — which nothing in the tree does yet,
and the reason this ADR stops at the design.

**Rejected: insert one far waypoint and score the candidates.** This was the first proposal of the
session and the measurement refuted it. A single distant via point makes an out-and-back and scores
like one: 54 % of the curvy road and **52 of 142 km retraced**. It also exposed a second problem —
from Clairemont six of eight candidate bearings are unroutable (ocean to the west and southwest,
Mexico to the south, nothing reachable 48 km east), so candidate generation needs the fallback that
`round_trip` already has internally. Reinventing `out_and_back` and then getting `out_and_back`'s
numbers is the whole lesson.

**What is not settled.**

* **The regional ceiling, which is the uncomfortable one.** 3.2 % curvy is the *best* any
  construction managed at 120 km from Clairemont, and a 40 km loop from the same house did better
  at 7.7 %. The feature works; San Diego's suburbs are the limit. Nothing should promise a fun
  errand ride without checking what is in reach of the rider's own house.
* **Opening hours.** Plan ninety minutes of riding and arrive at 21:05 at a pharmacy that shut at
  21:00, and we have broken the kind of promise ADR-014 says loses riders fastest. OSM
  `opening_hours` is too patchy to claim. The cheap honest version is to show the arrival time at
  each stop and let the rider judge.
* **Stop names.** `stops` carries coordinates only, so a GPX waypoint reads `Stop: 2` rather than
  "Grocery". Names would read better on a device, and they are the rider's own words about where
  they go; the server has no use for them today, so it does not get them.
* **Errand order.** Stops are visited in the order given. Which order is right is rider knowledge —
  ice cream last, cash before the farmers' market, school at 15:10 — not something to infer. With
  two or three stops there are only 2–6 permutations, so brute-forcing them is cheap once there is
  a reason to.

## ADR-048 · 2026-11-30 · "Julian and back": the rider names the turnaround

**Context.** "I want to go to Julian and back" is the most ordinary ride there is, and the app
could not ask for it. The plan screen offered three things: a loop, an out-and-back sized by a
distance or time budget with the turnaround left to the server, and a one-way A→B. None of them is
"go to that place, and come home a different way".

The server has been able to do it since ADR-015. `out_and_back` takes an optional `turnaround`, and
when it is given, the return leg is routed against a custom model that penalises a ±300 m corridor
around the outbound polyline. The comment in `server/outback.go` that records the tuning of that
multiplier cites Julian → Ramona as the case it was fitted on. Only the client was missing — the
demo rides (ADR-043) already send a turnaround, so even the wire path was proven.

**Decision.** The out-and-back mode takes an optional destination, and naming one replaces the
distance budget. `Planner.namedTurnaround` is the switch; `distance_m`, `duration_s`, `heading_deg`
and `seed` are all dropped from the request when it is on.

**Why those four fields go.** They are not merely redundant, they are the server's means of
*choosing* a turnaround, which is no longer its job. `planRequest.normalize` has always cleared
them for exactly that reason, and it does so before `cacheKey` hashes the request — so a client
that sent them anyway would split the plan cache across slider positions for an identical ride. The
client now matches the server rather than relying on being cleaned up, and `server/turnaround_test.go`
pins the behaviour the client depends on.

**Measured, Clairemont → Julian, twistiness 0.6.** The naive alternative is worth recording because
it looks right and is badly wrong:

| construction | km | repeated | curvy |
|---|---|---|---|
| **`out_and_back`, turnaround = Julian** | 202.1 | **2.1 km** | 18.3 km |
| `point_to_point`, Julian as a `stops` errand, end = home | 159.7 | **67.9 km** | 6.6 km |
| `out_and_back`, 130 km heading east (what the app could ask before) | 122.6 | 5.3 km | 9.1 km |

Routing out and back as two independent legs retraces 68 km — 43 % of the ride — because each leg
is separately optimal and nothing tells the second one where the first went. That is the whole
reason the corridor model exists, and it is why "go somewhere, then finish where I started" is not
a substitute for this mode. The real ride is the one riders know: out over Poway and Ramona on CA
67, back through Descanso and Alpine on Olde Highway 80.

**"Another one" is withdrawn where it would lie.** With a named turnaround there is one candidate,
so the seed is normalised away and a replan returns the identical plan id — verified against
production, seeds 1 and 3 both gave `b97a203e60`. The button is now hidden whenever the ride is
fully specified, which also covers point-to-point, where it had the same defect and had simply not
been noticed: an A→B ride has fixed ends and never had a seed either.

**One destination property, two modes.** `Planner.destination` feeds both "go somewhere" and the
turnaround, so switching between them keeps the place the rider just searched for. Each mode sends
its own wire field — `end` or `turnaround`, never both.

**What is not settled.**

* **The return can be much longer than the outbound.** Julian came back 122 km against 80 out. That
  is the corridor doing its job, but a rider who wanted to be home by dark may not want it, and
  there is no way to ask for "different, but not *that* different". The 0.3 multiplier is a single
  global knob; exposing it is cheap, justifying a number for it is not.
* **A saved ride cannot show the name.** The response carries the turnaround's coordinates, not its
  name, so the title reads "There and back" rather than "Julian and back". The absent `target_m` is
  what distinguishes the two kinds of out-and-back after a round trip through disk.
* **Nothing checks the place is reachable.** Name somewhere 600 km away and you get a 1200 km ride
  with no warning, because the distance bounds that guard a budgeted out-and-back do not apply when
  the rider picked the far end themselves.

## ADR-049 · 2026-12-02 · The Mac can save a GPX to a folder, and needs an entitlement to

**Context.** On the Mac, Share GPX was the only way out of the app, and it could not reach the one
place a rider wants the file: Beeline's desktop app. Reported from a real attempt, with the path
the share sheet's Copy had produced —
`~/Library/Containers/net.phfactor.serpentine/Data/tmp/serpentine-ccc9f0e4f78c02b7-all.gpx`.

Two separate things were wrong, and only the first is Apple's.

**"Save to Files" does not exist on macOS.** That row in the iOS share sheet is an extension of
Files.app. The Mac share sheet lists *sharing services* — verified on screen: AirDrop, Mail, Notes,
Messages, Shortcuts, Reminders, Copy, and whatever extensions are installed. Nothing in that list
writes a file into a folder. So the share sheet on Catalyst could do everything except the only
thing that was being asked of it.

**Copying the path cannot be made to work.** The temporary file lives inside our sandbox container.
The container is `drwx------` and the path is perfectly real, but the system refuses it to another
sandboxed app, and Beeline is one. No amount of correcting the path fixes that: only the rider can
grant a location outside the container, which is what a save panel is for.

**Decision.** A "Save GPX to a folder…" button on Mac Catalyst only — iOS already has Save to
Files — presenting SwiftUI's `fileExporter` over a `GPXDocument`.

**The entitlement is the whole fix, and it fails silently without it.** The app is sandboxed
(`com.apple.security.app-sandbox`, required for Catalyst) and had no
`com.apple.security.files.user-selected.read-write`. Without it the save panel's XPC service will
not draw: the app goes modal, the sidebar greys out, no panel ever appears, and the window has to
be force-quit. There is no error, in the app or in the system log. Two hours of this looked like a
broken `fileExporter` — the placement was moved from the `List` row to the view body on that theory
— and it was an entitlement the whole time. The entitlement grants exactly the file the rider picks
in the panel: no folder, no scope beyond that one choice, nothing read. Apple offers no write-only
variant.

**Verified end to end**, not inferred: with the entitlement the panel opens on "Save As: 15 mi
ride" / "Where: Desktop", and Save wrote `~/Desktop/15 mi ride.gpx` — 34,973 bytes, 516 track
points, the charge-stop waypoint present, readable by any app.

**The file is named for the ride now.** `serpentine-ccc9f0e4f78c02b7-all.gpx` told a rider nothing
in Beeline's open dialog or their Downloads folder. The server's GPX is written as
`<ride title>.gpx` — "93 mi loop from Clairemont" — in a per-plan subdirectory of tmp, so a
readable name cannot collide with another ride's. The save panel offers the same name, and so does
a Mail attachment.

**`com.topografix.gpx` is declared in our Info.plist**, as an exported type only. It happens to be
registered on this Mac by some other app, which is not something to depend on. Exported, not
imported, and with no `CFBundleDocumentTypes` entry: this is a claim to *write* GPX, not an offer
to open one, and Serpentine does not read GPX.

**What is not settled.**

* **A ride whose name is generic saves as one.** A famous-road ride has no start name and no
  destination, so the title falls back to "15 mi ride" rather than "Tail of the Dragon". The road
  name is in the plan; the title helper does not look at it.
* **No drag and drop.** Dragging the ride straight onto Beeline's window is the obvious Mac
  gesture and is not wired up.

## ADR-050 · 2026-12-02 · "Finding you…" forever: the live-updates stream ends, and that is an answer

**Context.** On the Mac, "Use my location" showed the permission dialog and then sat on "Finding
you…" indefinitely. Reported from the shipping build; reproduced immediately.

**What was actually happening.** `LocationProvider.locate()` consumed
`CLLocationUpdate.liveUpdates()` in a `for try await` loop with two exits: a denial, and a fix
better than 200 m. There was no third. When the stream *ends* — which is not an error, so nothing
is thrown and the `catch` never runs — the loop simply falls through, `locate()` returns, and
`state` is still `.locating`. The start row renders `.locating` as "Finding you…", so it says that
for the rest of the session with nothing further coming.

`locationd`'s own log makes the sequence plain, from a single known pid:

```
16:03:39.479  #LocationUpdates successfully created
16:03:39.501  #LocationUpdates yielding an Update
16:03:42.493  #LocationUpdates yielding an Update
16:03:42.495  #LocationUpdates terminating
```

Three seconds, two updates, done. There is no error and no denial anywhere in it.

**And the accuracy gate never opened.** With the fix in place the start row stayed on "Finding
you…" through both updates and only resolved *after* the stream terminated — which can only be the
post-loop fallback, because an update better than 200 m returns the moment it arrives. So on this
Mac every fix offered was coarser than 200 m. Both defects pointed the same way: a desktop with no
Wi-Fi scan worth the name gets a coarse fix or none, and the code accepted neither.

**Decision.**

* **The stream ending produces a result.** The best fix seen is used if there is one, and `.failed`
  if there is not.
* **A coarse fix is kept rather than discarded.** Under 200 m still returns straight away, as on
  the phone. Anything worse is held as a candidate and used when the stream ends. A start point a
  few hundred metres out picks the same roads; "Finding you…" picks nothing. Invalid fixes
  (negative `horizontalAccuracy`) are still ignored.
* **Fifteen seconds and then say so.** The stream could equally stay open and silent, which the old
  code had no answer for either. The attempt now races a sleep.
* **`.failed` is shown.** It used to fall through to "No start chosen", which reads as if the tap
  never registered. It now says "Couldn't find you. Try again, or search for a start."

**Verified** on the Mac: the start resolves to "My location" and a loop planned from it comes back
through Genesee Avenue and Del Mar Heights Road — the right neighbourhood, 99 mi.

**What is not settled.**

* **The timeout path is not exercised.** This Mac answers in about three seconds, so the fifteen
  second branch has never actually fired here.
* **How coarse is coarse is unknown.** `locationd` logs the values as `<private>`, so the inference
  above is from timing, not from a number. Whether a Mac on Ethernet alone gets 300 m or 30 km is
  untested, and a 30 km "start" would plan a ride from the wrong town without saying so.
* **iPhone behaviour is unchanged in practice** — a phone has GPS and returns under 200 m on the
  first or second update — but the fallback now applies there too, so a phone indoors with a poor
  fix will quietly start the ride from a coarser point than before.

## ADR-051 · 2026-12-04 · Share is the only full-width target; help is an icon beside it

**Context.** Reported from use on the Mac: reaching for Share GPX opened the help sheet instead,
often enough to be the normal outcome rather than a slip.

Reading the view explains it. `shareRow` put three controls in one `List` row inside a
`VStack(spacing: 2)`: the `ShareLink`, the Mac's "Save GPX to a folder…", and a
`Button("Sending it to a Beeline or GPS?")` styled `.plain` at `.footnote`. Three consequences
compounded:

* **Two points of separation.** Apple's own minimum target is 44 points square; a footnote text
  button is roughly 16 points tall, and it sat two points below the control above it. A pointer or
  thumb aimed at the bottom half of Share GPX lands in the gap or past it.
* **No borders, so no visible edges.** `.buttonStyle(.plain)` on secondary grey text reads as a
  caption, not a control, so there was nothing on screen saying where one target stopped and the
  next began. The rider could not aim at what they could not see.
* **Three stacked targets in one row.** Vertical stacking puts every miss on the trajectory of the
  next control. Horizontal separation does not: overshooting a button sideways hits nothing.

**Decision.** Share GPX is the only full-width target in the row, as a `.bordered` button with its
own vertical padding. Help becomes a `questionmark.circle` icon to its trailing side, in a 44-point
frame with an explicit `.contentShape(.rect)` so the whole box is live and not just the glyph. The
Mac's save button gets a row of its own, also `.bordered`, ten points below rather than two.

The help text is not lost: it moves to `accessibilityLabel` and `.help`, so VoiceOver reads
"Sending it to a Beeline or GPS?" and the Mac shows it as a tooltip. The same sheet opens.

**Why an icon and not a smaller text button.** A `?` beside a share control is a convention a rider
has met everywhere, and it costs no width, which is what let Share GPX become full-width. The
alternative — keeping the sentence and giving it a bigger tap area — would have taken a third row and
still invited the same confusion between a caption and a control.

**What this does not claim.** The old layout was never measured; the 44-point figure is Apple's
guidance, and the miss rate came from one rider's experience on one platform. iPhone was likely
affected too — the same two points separate the same controls there — but that was not reported and
has not been tested, so treat the iPhone improvement as inference rather than a fix to a known fault.

**Scar tissue worth keeping.** A row of stacked, borderless, footnote-sized controls is a mis-tap
generator, and the symptom presents as "the wrong thing opened" rather than as a layout bug — which
is why this reached a build. When a control is reported as hard to hit, read the spacing and the
button style before the gesture handling.

## ADR-052 · 2026-12-04 · 0.9.0 for the public beta, 1.0.0 for GA

**Context.** The app has been 0.1.0 since the first TestFlight upload in September, across 133
builds. Opening an external TestFlight group (see `docs/GTM.md`) puts the version number in front of
strangers — dealer customers — rather than two friends who know what it is.

Beta App Review is **per marketing version**: the first build of a version goes to review, later
builds of the same version do not. So the number chosen here is the number the beta is reviewed
under, and changing it later costs another review cycle.

**Decision.** 0.9.0 for the public beta. 1.0.0 is reserved for App Store GA, which is gated on the
calibration rides.

**Why not stay on 0.1.0.** It is accurate about the development history and actively misleading about
the product. A rider handed a link by a dealer reads "0.1.0" as "barely started, expect it to break",
which undersells an app that has shipped fifty-odd ADRs' worth of behaviour. The number is marketing
copy whether or not it was chosen as such.

**Why not go straight to 1.0.0.** The energy model has met a real bike once (ADR-045 addendum), in
Eco, in traffic, and the highway consumption figure has never been tested at all. 1.0.0 is a claim
of readiness we cannot support while a wrong charge plan can strand someone. It also spends the
number: there is exactly one chance to call something 1.0, and it is worth more after calibration.

0.9.0 says "nearly there, and knowingly not finished", which is both true and the right frame for a
beta tester deciding how much to trust a range estimate.

**The coupling that will break this if forgotten.** `tools/set-testflight-notes.rb` copies the
`## [X.Y.Z]` section of `ios/CHANGELOG.md` matching `MARKETING_VERSION`. Bumping the version without
renaming the heading means the script finds no section and the release notes go out empty — silently,
in the same family as the 4000-character truncation. Both were changed together here:
`ios/project.yml` and the `## [0.1.0]` heading.

**Consequence to expect on the next upload.** The first 0.9.0 build triggers Beta App Review again,
roughly a day, even though 0.1.0 builds have been flowing for months. Budget for it rather than
reading it as a fault.

**What is not settled.** The changelog section carried over from 0.1.0 reads as incremental notes to
people who already use the app ("Share GPX is easier to hit"), not as an introduction for someone
who just scanned a QR code at a dealer. Before the external group opens, that section wants
rewriting as "what this is", not "what changed". Noted, not done.

## ADR-053 · 2026-12-07 · The apps say which build they are and which install they are

**Context.** Two things the server cannot currently do, and one deadline.

It cannot tell an old app from a new one. Every client is anonymous beyond
`X-Serpentine-Platform`, so there is no way to retire a build whose API contract has moved, and no
way to tell a rider "update" — they just get an error they cannot act on. TestFlight hides this,
because external builds expire after 90 days and stale clients die on their own. An App Store
install does not expire, so this becomes real at GA, not at beta.

It cannot tell two riders apart behind one address. ADR-030's limiter keys on the forwarded
address, which is the right default and wrong in both directions for the case now arriving: a
dealer's wifi puts every rider on one address, where they throttle each other, and a phone changes
address with the cell it is on, where the limit stops applying at all.

**The deadline is the public TestFlight link.** An install cannot be identified retroactively.
Installs that predate an install id are indistinguishable from each other forever. If the free app
ever acquires a paid tier, the only way to honour "people who were here first keep what they had"
is for the id to already exist. Adding it in a later release grandfathers nobody.

**Decision.** Three headers on the two planning calls, beside the platform header that already
exists:

| Header | Meaning |
|---|---|
| `X-Serpentine-Build` | monotonic build number — the only thing a version gate compares |
| `X-Serpentine-Version` | marketing version, for the message a blocked rider is shown |
| `X-Serpentine-Install` | per-install UUIDv4, generated on the device |

A version floor per platform (`-min-build-ios`, `-min-build-android`, both 0 and inert today)
answers `426 Upgrade Required` with a body naming the floor and the client's own build, so the app
can say something useful. The install id adds a **second** rate-limit bucket; it never replaces the
address one.

**Gate on the build number, not the marketing version.** ADR-052 moved this app from 0.1.0 to 0.9.0
in a single release. The marketing version is a label chosen for riders and is not ordered; the
build is `git rev-list --count`, monotonic by construction. It is also per repository — iOS counts
its commits, Android counts its own — so iOS 139 and Android 40 are not comparable and the floor is
per platform. A known platform sending no build counts as build 0 and falls under any floor, which
is correct: an app that predates this ADR is older than any floor worth setting.

**No `max` version.** A ceiling would brick the newest client whenever the server lagged a deploy,
which is a normal state during a release. A blocklist of specific bad builds does the real job and
has no such failure mode. Not built; noted as the shape to use.

**Enforced in middleware, never in a response body.** Plan responses are cached by `cacheKey`, so a
policy baked into a body would need a cache flush to change. The gate runs before the rate limiter
too: an outdated client should not spend a rider's budget on requests that were never going to be
answered.

**What the install id is, and what it must never become.** A random v4 UUID made on the device,
derived from nothing — not `identifierForVendor`, not the advertising id, not the hardware — so it
links to nothing else and cannot be recomputed by anyone. It lives in `UserDefaults`, which iOS
clears on delete, so it is per *install*, not per device. The server keeps only a salted hash, in
memory, with a per-process salt it throws away at restart, exactly as ADR-030's address limiter
already does. Nothing counts distinct installs, nothing writes one to disk, and nothing ties one to
a route, a place or a saved ride. It rides on the two planning calls only; the catalogues and the
GPX download do not need it, and sending an identifier on a request that has no use for it is the
habit this app exists to avoid.

**It costs the privacy label, and that is the real price.** A stable per-install identifier sent
with every planning request is an identifier in Apple's taxonomy and must be declared. The App
Privacy label was still unfilled when this was decided (`docs/GTM.md`), so the honest declaration
goes in with it rather than as an amendment — which is why this landed before the label and not
after. `privacy.html` now says plainly what the id is, what it is for, and that it is not analytics.

**Not on the web page.** On `/v1/` an install id would be a `localStorage` identifier — a tracking
cookie, consent-triggering for EU visitors — on the one page whose whole argument is that it loads
and stores nothing. The test page stays on the address limit, and its "version" is the server's own
build, which the server already knows.

**The table has to be bounded.** An install id is client-supplied, so an abuser can mint a fresh
one per request, and an unbounded map keyed on attacker-controlled values is a memory exhaustion
bug, not a rate limiter. Past `maxInstallBuckets` the server stops creating install buckets and
falls back to the address limit — the protection that existed before this ADR and still has the
last word.

**What is not done.** No payment code, no tier, no entitlement, and no decision that there will
ever be one — this is the hook, not the feature (ADR-044 still stands: free, donation-supported).
The app shows the server's 426 message like any other error rather than a dedicated update screen.
And `/stats` gained no new counter: a blocked client is counted as a bad request, because a counter
of its own means a column, a migration and a dashboard change, which is worth doing the day a floor
is actually set and someone wants to watch it fall.

## ADR-054 · 2026-12-13 · Consumption is drag, not a straight line between two catalogue numbers

`kwhPerKM` interpolated linearly between the bike's city and highway consumption by posted speed,
and flattened above `highwaySpeedKMH = 100`. Two logged rides on the same bike measured it wrong in
both directions: **31 % high** in Eco city traffic (2026-11-06) and **13 % low** on a 93 %-freeway
run at a median 68.8 mph (2026-12-12). An error that changes sign is a wrong curve, not a wrong
constant — fitting either ride would have broken the other.

The geometry says why, and says it without any measurement at all. Real consumption is dominated by
drag, which goes as the square of speed. A straight line drawn between two points on a convex curve
lies **above** it between them and **below** it beyond them. That is exactly the pattern measured:
over-prediction in town, under-prediction at speed. Above 100 km/h the line was also clamped flat,
so the model had nothing to say about the speeds that cost the most.

**Consumption is now physics:**

```
Wh/km = rolling + ½·ρ·CdA·v²/η + P_aux/v  +  stop-start(road class × urban density)
```

**The catalogue still drives all of it, and nothing new is asked of a rider.** `CdA` is *solved* so
the curve passes through `HighwayWhPerKM` at 70 mph, the speed that figure is quoted at;
`stopStartWhPerKM` is solved so it passes through `CityWhPerKM` at a city cycle's average speed.
Both the old model and this one honour the same two anchors — they differ between them, and
decisively beyond them. The garage, `vehicles.json` and the API are untouched.

**Solving CdA rather than guessing it is what makes this safe.** The rolling, auxiliary and
efficiency priors are desk estimates like everything else here, but any error in them is absorbed
into CdA so that the anchor still holds, and the extrapolation barely moves: sweeping Crr
0.014–0.020, mass 290–350 kg, auxiliary 120–300 W and drivetrain efficiency 0.85–0.90 moves the
predicted 80 mph consumption by **under 2 %**. A guessed CdA would have put that whole spread
straight into every plan.

**The stop-start term shares ADR-045's table.** The energy cost of interruptions is scaled by
`interruptionSPerKM`, the same signals-per-kilometre claim that drives the ride-time allowance,
normalised to the city-arterial row the catalogue's city figure describes. The two models therefore
cannot disagree about how often a road makes you stop, and one logged ride recalibrates both. The
derived figure is an independent check on itself: 19.7 Wh/km for the 2020 SR/S against the
~17.6 Wh/km the 2026-11-06 ride implied.

**`aeroSpeedFactor = 1.15` on grade-separated road, and it is not a speeding allowance.** This is
the one place the change could have been a regression, and nearly was: a drag curve fed plain posted
speed predicts **−22 %** on the Vista ride, *worse* than the straight line's −11 %, because the old
model's accidental conservatism at 104 km/h came entirely from its clamp. The cause is Jensen's
inequality. Drag needs the mean *square* speed; a route knows one representative speed per segment.
Measured on that ride, the freeway kilometres averaged **0.99× the posted limit and had an RMS of
1.17×** it — ramps and traffic pull the mean down to the sign while the cruising stretches keep
dominating v². Feeding a mean into a square under-charges every freeway by about a third of its aero
term. 1.15 is that gap, rounded down. It is deliberately **not** applied at grade, where the gap runs
the other way (0.40× posted measured on the same ride's arterials) and the stop-start term already
carries the cost of the interruptions causing it.

**What it does to real plans.** On the Vista ride: 4.56 kWh pre-margin against a measured 4.88
(−7 %), and 5.02 with `consumptionMargin` (+3 %) — the first time the model has been on the safe
side at highway speed, where the straight line spent its entire margin to land at −2 %. On the
142 km Palomar loop, the app's own kind of ride, consumption falls **11 %** (10.72 → 9.59 kWh for an
SR/S; the 3109 m of climbing contributes 2.39 kWh under either model) and the plan is unchanged at
one stop.

**That 11 % is the uncomfortable part and is stated rather than buried.** Rural twisty road is this
app's core case and has still never been measured — `arterial/rural` was unmeasured before this
change and remains so. The fall is not a tuning choice; it is the straight line's known
over-prediction between the anchors being removed, in the direction the 2026-11-06 ride measured.
But it is a *more optimistic* number on unmeasured ground, which is the direction ADR-018 and
principle 4 both warn about. If that is to be hedged before a rural ride is logged, the lever is
`consumptionMargin`, not the curve: the margin now covers real uncertainty again instead of silently
paying for a modelling error.

**Not done.** `delayCurvySPerKM` is deliberately *not* folded into the stop-start term, although
slowing for a corner and accelerating out of it is the same kinetic loss as a signal. A corner is
taken at a far higher speed than a stop, so the ½mv² thrown away is a fraction of a signal's, and
nothing has measured it — a rural twisty ride is the one that would. Also not done: no per-rider pace
setting, no air density by elevation or temperature, no headwind, no
drafting, and no change to the climb and descent constants, which this ride found behaving as
designed (+422 m / −461 m netted +0.31 kWh, positive despite net descent, because climb costs four
times what regen returns). `aeroSpeedFactor` rests on one ride and should be the first thing a
second highway ride revisits.

## ADR-055 · 2026-12-21 · Another way there: A→B picks among real alternatives, not a tightened cost

A beta tester reported that "Go somewhere" returns the same ride no matter how the controls are set.
Investigating it turned up one bug of ours and one structural limit that has been there since A→B
shipped.

**The bug.** With "Just get me there" on, `normalize` nils `twistiness` out ("skips the curvy
machinery", `plan.go`) and `cacheKey` is hashed *afterwards*, so every slider position mapped to one
cache entry: twistiness 0.1 and 0.9 both returned plan `084d102235`, the same stored object. The
slider sat outside the `if !planner.directRoute` block that already hides "Extra time". Fixed by
hiding it; that is a UI defect, not this decision.

**The limit, which is the real subject.** Twistiness barely moves a point-to-point route at any
scale, because a per-request custom model may only *tighten* under LM (ADR-009): it can penalise
straight roads, never reward curvy ones, so between two fixed endpoints the argmin usually does not
shift. Measured Clairemont → Ramona, ~50 km: twistiness 0.1 and 0.9 return identical routes, and with
45 minutes allowed the server reports `{"twistiness": 0.9, "fits": true, "extra_s": 0}` — it applied
the full value, confirmed it fit, and the optimum did not move. ADR-047 measured the same for the
detour budget ("offered 45 min it spent 0.0/2.8/0.8"); this is that 0.0 at a different scale. The
`detourSteps` ladder in `atob.go` is therefore stepping between models that mostly return one path.

**The decision: ask GraphHopper for alternative paths and score them, rather than bending the cost
function and hoping the shortest path moves.** `algorithm=alternative_route` works under Landmarks —
GraphHopper's own error message lists it as one of the three LM-compatible algorithms — but it is
useless at its defaults, and the reason is one undocumented-in-our-notes knob:

| `alternative_route.max_exploration_factor` | paths | time |
|---|---|---|
| 1.2 (near default) | **1** | 131 ms |
| **1.5** | **3** | **161 ms** |
| 2.0 | 3 | 248 ms |
| 3.0 | 3 | 380 ms |

Below ~1.5 it silently returns a single path and looks like "there are no alternatives here". That is
what made this look impossible: `alternative_route` with `max_weight_factor` and `max_share_factor`
alone returns one path even for **San Diego → Los Angeles**, where I-5 and I-15 are both obvious.
Nothing errors; you simply get one route. Above 1.5 the extra exploration buys no extra paths on this
pair, only latency, so 1.5 is the setting.

**What the alternatives are worth**, Clairemont → Ramona, `max_paths=3`, `max_weight_factor=1.8`,
`max_share_factor=0.5`:

| path | distance | time | curvy share | dominant class |
|---|---|---|---|---|
| 0 (what we return today) | 49.7 km | 46 min | **2.0 %** | primary |
| 1 | 62.8 km | 58 min | 1.7 % | primary |
| 2 | 62.3 km | 61 min | **21.4 %** | **secondary**, tertiary |

Path 2 is ten times curvier than the one the app returns, for 12.6 km and 15 minutes — exactly the
ride this product exists to find, and today's A→B can never offer it, at any slider setting. Note
that path 1 is longer *and* straighter: alternatives must be **scored, never ranked by distance**, so
this reuses `score.go` rather than inventing a second notion of a good ride.

**Consequence: the detour budget finally means something.** `max_extra_s` stops being a knob that
cannot act and becomes the filter that chooses among real candidates — score the alternatives, keep
those within `fastest_s + max_extra_s`, return the best-scoring one. `detourSteps` and the
tighten-and-hope ladder go away for the alternatives path; `twistiness` becomes the weighting in the
score rather than a multiplier we hope changes the argmin.

**Costs and risks.** Three paths instead of one is ~160 ms against ~130, so this is cheaper than the
up-to-four sequential routes `detourSteps` can already cost today. `alternative_route` is not
available for the `direct` style and must not be: the errand ride's whole point is not detouring.
`max_share_factor=0.5` lets alternatives overlap by half, which on a short urban ride will often
still yield one path — the 4-mile Jacobs Hall case that started this has no alternative to find, and
no amount of exploration invents one. The honest UI consequence is that "Go somewhere" over a few
miles will keep returning one route, and the app should stop implying otherwise.

**Not done, and deliberately.** No change to loops or out-and-backs: `round_trip` already generates
and scores several candidates, which is this same principle, and ADR-048's named turnaround is
deterministic *by design* so "another one" cannot differ. No re-import — this is per-request, so
ADR-009's 63-minute penalty does not apply. No change to the base profile. The ADR-047 `ghPath`
stitch stays unbuilt and is now probably unnecessary for A→B, though it is still the only answer for
the errand ride's "fun half".

**Addendum, same day, from building it.** Two things the decision above did not anticipate, both
found by measurement rather than review.

*Alternatives are a two-point feature.* GraphHopper answers a three-point `alternative_route` with
`400: "Currently alternative routes work only with start and end point. You tried to use: 3
points"`. A resumed ride carries up to 16 `via` samples (ADR-035) and an errand ride up to 6 `stops`
(ADR-047), so routing those through the new path would have 400'd two shipped features outright.
`alternativesFor` now falls back to a single route whenever it is not handed exactly two points,
which is the honest answer for both anyway: the rider has already said which roads to use.
`ways_found` is then 1 and the client offers nothing.

*Scoring a route needs a price for time, which scoring a loop did not.* `loopScore` is anchored by
`2·|KM − targetKM|/targetKM`; an A→B ride has no target distance, and dropping that term left
nothing opposing the curvy reward — so the curviest alternative won at every setting, and
twistiness 0 returned an 80-minute ride with a 62-minute one on the table. That is worse than the
behaviour being replaced. `routeScore` adds `(2 − 1.5·twistiness) × (time − quickest)/quickest`, so
the price of a detour falls as the rider asks for more corners. Measured Clairemont → Ramona on the
production graph: **twistiness 0 → 49.7 km with 0.2 km of curvy road; twistiness 1 → 62.3 km with
6.1 km.** The slider moves the route by thirty times its curvy distance, where before it did not
move it at all.

Worth stating plainly, because it is the second time in this project a scoring change has been
caught by a sweep rather than by reading: the first implementation passed every test and was a
regression. Nothing asserted that a rider asking for the quick way gets it.
