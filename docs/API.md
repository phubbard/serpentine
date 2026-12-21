# serpentine-api contract (phase 1)

All requests may send `X-Serpentine-Platform: ios | ipad | mac | android | web`. It is counted for
operations only (ADR-026) and anything unrecognised is tallied as `other`. A header rather than a
request field deliberately: the plan cache key hashes the request body, so a field there would split
the cache per platform for identical rides.

`POST /plan` and `POST /reach` additionally carry three headers (ADR-053). All are optional; the
test page and `curl` send none and are never gated.

| Header | Example | Meaning |
|---|---|---|
| `X-Serpentine-Build` | `139` | Monotonic build number. The **only** thing a version floor compares. |
| `X-Serpentine-Version` | `0.9.0` | Marketing version, for the message a blocked rider is shown. |
| `X-Serpentine-Install` | `3f2504e0-4f89-41d3-9a0c-0305e82c3301` | Per-install UUIDv4, generated on the device. |

**Build, not marketing version.** ADR-052 moved iOS from 0.1.0 to 0.9.0 in one release, so the
marketing version is a label, not an ordering. Build numbers are per repository (`git rev-list
--count`), so iOS 139 and Android 40 are not comparable and floors are set per platform.

A build below the platform's floor gets **`426 Upgrade Required`**:

```json
{"error": "this version of Serpentine is too old to plan rides; please update",
 "min_build": 140, "your_build": 139, "platform": "ios"}
```

Both floors are **0 today**, so nothing is turned away. A client that sends a known platform and no
build counts as build 0 and falls under any floor that is set — so **a client that omits
`X-Serpentine-Build` will be the first thing cut off** the day one is raised. Send it.

`X-Serpentine-Install` adds a second rate-limit bucket (ADR-030's limits, applied per install as
well as per address); it never replaces the address limit, because a client-supplied id can be
rotated. The server keeps only a salted hash, in memory, with a per-process salt. It must not be
sent on any other endpoint, must not be derived from a device identifier, and must not be counted.

Base: `https://serpentine.phfactor.net/v1` (LAN: `http://axiom:8990/v1`). JSON. **No auth**
(ADR-011). Coordinates are `[lon, lat]` everywhere (GraphHopper convention) **except** inside the
Maps URLs, which Apple and Google want as `lat,lon`. Implemented in `server/`; this file is the
contract the iOS app codes against — change both together.

Status: `point_to_point`, `loop`, `out_and_back`, `charging` and `POST /reach` implemented;
`POST /chargers` not built.

## POST /plan

```json
{
  "mode": "loop" | "point_to_point" | "out_and_back",
  "start": [-116.868, 33.042],
  "end": [-116.60, 33.08],          // point_to_point only
  "via": [[-116.7, 33.0]],          // point_to_point: points the route must pass through, in order
                                    //   (<= 24). Carrying on with a paused ride (ADR-035) is the
                                    //   reason this exists: the rest of its route, sampled.
  "stops": [[-117.135, 32.835]],    // point_to_point: errands. The route passes through these AND
                                    //   the rider is told to stop at each (<= 6, ADR-047).
                                    //   Exclusive with "via".
  "max_extra_s": 900,               // point_to_point: seconds of detour allowed over the quick way
                                    //   (0 – 7200); see "detour" in the response
  "style": "curvy",                 // point_to_point: "curvy" (default), "direct" — the errand ride:
                                    //   freeways allowed, fastest route, no detour budget — or
                                    //   "efficient": least energy, for the ride to a charger on a
                                    //   low battery (ADR-034). "efficient" defaults
                                    //   soc_min_arrival to 0 and plans no stops on the way.
  "turnaround": [-116.60, 33.08],   // out_and_back: optional; else chosen from distance_m.
                                    //   Naming one is "Julian and back" (ADR-048): the place is
                                    //   the whole brief, so distance_m, duration_s, heading_deg
                                    //   and seed are cleared before the request is hashed — send
                                    //   them and they are ignored, not honoured. The return leg
                                    //   avoids a corridor around the outbound one either way.
  "distance_m": 150000,             // loop, out_and_back (total, both legs): 20 000 – 500 000
  "duration_s": 7200,               // loop, out_and_back: time budget instead of distance_m
                                    //   (1800 – 28800); see "budget" in the response
  "heading_deg": 90,                // loop, out_and_back: optional; omitted = try 8 directions
  "seed": 7,                        // loop, out_and_back: optional, default 1; change it for another
  "variant": 1,                     // point_to_point, or out_and_back with a turnaround: which of
                                    //   the distinct ways there to take, 0 = best (ADR-055). What
                                    //   seed is to a loop. Cleared where it cannot apply, so the
                                    //   two never both count; out of range is clamped, not refused
  "twistiness": 0.5,                // 0..1, default 0.5 → per-request custom_model (ADR-009)
  "avoid": ["unpaved", "ferries"],  // default both; [] to allow them
  "charging": {                     // optional; omitted or enabled=false → no energy/chargers
    "enabled": true,
    "soc_start": 1.0,                // default 1.0
    "soc_min_arrival": 0.15,         // default 0.15 (0 when style is "efficient"); never plan below
                                     //   this. Must be < soc_start, so a rider at 15 % is refused
                                     //   unless they lower it or use "efficient".
    "charge_to": 0.9,                // default 0.9
    "reserve_for_backup": true       // default true: arrive able to reach another charger (ADR-023)
  },
  "vehicle": {                      // optional; omitted = the Zero SR/S. Ignored without `charging`.
    "name": "Can-Am Pulse",
    "kind": "electric",             // only "electric" so far
    "usable_kwh": 8.9,
    "city_wh_per_km": 55.3,         // what the model needs; ranges are quoted at speeds
    "highway_wh_per_km": 69.1,      //   manufacturers no longer publish (ADR-020)
    "ac_kw": 6.6,
    "dc_kw": 0,                     // carried, not yet planned for
    "connectors": ["J1772"]         // J1772, J1772COMBO, CHADEMO, TESLA — NREL's vocabulary
  }
}
```

Defaults are filled before hashing, so a request with explicit defaults is the same plan (same `id`)
as one that omits them.

Response (200):

```json
{
  "id": "1f0c…",                    // stable hash of the normalised request + profile version
  "mode": "loop",
  "distance_m": 141800, "time_s": 8700, "ascend_m": 2400,
  "free_flow_time_s": 7400,         // the router's own figure, before the delay allowance
  "delay_s": 1300,                  // what ADR-045 added for signals, junctions and corners
  "polyline": [[lon, lat, ele], ...],
  "roads": [ { "name": "South Grade Road (CR S6)", "km": 11.2 }, ... ],      // in order, merged
  "instructions": [ { "text": "Turn left onto …", "distance_m": 1200, "time_s": 90, "sign": -2, "i": 812 } ],
  "stats": {
    "km": 141.8, "curvy_km": 28.0,
    "road_class_km": { "secondary": 80.1, "primary": 50.2, ... },
    "urban_density_km": { "rural": 120.0, "residential": 21.8 },
    "surface_km": { "asphalt": 130.0, "missing": 11.8 },
    "repeated_km": 2.2               // road ridden more than once, every pass counted (spurs)
  },
  "loop": {                          // loop mode only
    "target_m": 150000, "heading_deg": 315, "seed": 6, "score": -0.103,
    "candidates": 16, "failed": 6, "requested_m": 112500
  },
  "out_and_back": {                  // out_and_back mode only
    "target_m": 150000,              // absent when the rider named the turnaround (ADR-048):
                                     //   the place was the target. A client can tell the two
                                     //   kinds of out-and-back apart by this, including for a
                                     //   ride re-read from disk.
    "turnaround": [lon, lat], "heading_deg": 315,
    "out_km": 62.2, "back_km": 96.9, "shared_km": 2.7,   // shared: return within 300 m of the outbound
    "score": 0.214, "candidates": 9, "failed": 5
  },
  "energy": {                       // charging requests only
    "usable_kwh": 15.1, "kwh_est": 14.42, "soc_start": 0.6, "soc_min_arrival": 0.15, "charge_to": 0.9,
    "soc_end_est": 0.29, "feasible": true, "stops": 1, "charge_min": 98,
    "chargers_nearby": 173,          // every usable site in the 2 mi corridor
    "total_time_s": 13517,           // riding + charging + charger detours
    "warning": "..."                 // present when feasible is false
  },
  "chargers": [                      // charging requests only; a selection, in route order (see below)
    { "id": "nrel:282931", "name": "…", "lonlat": [lon, lat], "address": "…", "network": "ChargePoint Network",
      "ports": 10, "power_kw": 6.5,  // advertised, 0 = unpublished; the bike charges at ≤ 6.6
      "connectors": ["J1772", "TESLA"], "hours": "24 hours daily", "pricing": "…",
      "km_from_start": 55.3, "off_route_km": 0.0, "soc_arrival_est": 0.26,
      "stop": true, "role": "stop",  // "stop" | "backup" (≤ 2 within 10 km of a stop) | "alternate" (≤ 2 per 20 km)
      "dwell_min": 98 }
  ],
  "handoff": {
    "apple_maps_url": "https://maps.apple.com/directions?source=lat,lon&waypoint=…&destination=lat,lon&mode=driving&avoid=tolls,highways",
    "google_maps_url": "https://www.google.com/maps/dir/?api=1&origin=…&waypoints=…|…&destination=…&travelmode=driving&avoid=tolls,highways",
                                     // ≤ 9 waypoints, a subset of `waypoints` below (see "Google Maps" under Handoff waypoints)
    "source": [lon, lat], "destination": [lon, lat],
    "waypoints": [[lon, lat], ...],  // ≤ 10
    "waypoint_roads": ["Pala Road", "Turnaround", "Charge: <site name>", ...]   // forced stops always included
  },
  "style": "curvy",                 // point_to_point only: echoed so a client knows what it got
  "gpx_url": "/v1/plan/1f0c….gpx"
}
```

`sign` is GraphHopper's turn code (-3 sharp left … 0 straight … 3 sharp right, 4 finish, 5 via, 6
roundabout). `i` indexes `polyline`.

Errors: `{"error": "..."}` with 400 (bad request / not implemented), 422 (the engine couldn't route
it — point off the map, or no loop from this start), 502 (routing engine or charger data down), 503
(charging requested but the server has no NREL key). An infeasible charge plan is still a 200:
`energy.feasible` is false and `energy.warning` says why.

The iOS app opens `apple_maps_url` with `UIApplication.shared.open` (it goes straight to Maps; see
ADR-012 for why pasting it into Safari behaves differently).

## GET / (test page)

`https://serpentine.phfactor.net/v1/` (trailing slash) is a self-contained browser test UI for loops
and out-and-backs — start presets / my location / lat,lon, distance, twistiness, direction, EV toggle with
starting charge — showing the route on a map and tappable Apple Maps / Google Maps / GPX links. Embedded in
the binary from `server/web/index.html`; a CSP forbids loading anything from another host.

## GET /tiles/… and /static/…

Map support for the test page (ADR-046). `/tiles/` serves our own vector tile server's data under
this host's name and answers exactly four shapes, 404 for anything else. On the public host the
Pi's Caddy answers these itself; a dev run of serpentine-api relays the same shapes when started
with `-tile-server` and 404s them all without it:

- `/tiles/{z}/{x}/{y}.mvt` — vector tiles, z ≤ 15 (clients overzoom); 204 where the map is empty
- `/tiles/styles/{light,dark,white,grayscale,black}.json` — MapLibre styles. They name the tile
  server's own address, so a client must re-point `glyphs`, `sprite` and the vector source at
  `/tiles/` itself, as the test page does
- `/tiles/fonts/{fontstack}/{range}.pbf` — glyphs
- `/tiles/sprites/v4/{name}[@2x].{json,png}` — icons

Vendored Leaflet, MapLibre GL and the Leaflet binding are under `/static/`. Not used by the apps,
which draw with MapKit and Google Maps. The earlier `/tiles/{z}/{x}/{y}.png` raster proxy
(ADR-016) is gone.

## GET /plan/{id}.gpx[?for=all|waypoints|route|track]

`for` picks what goes in the file. Omitted means `track`, which is what a bare `.gpx` has always
been, so existing clients are unaffected. **A client with a rider in front of it should ask for
`all`** (ADR-041).

| `for` | Contents | What a device does with it |
|---|---|---|
| `all` | `<wpt>` (start, stops, finish) + `<trk>` | **The one to send.** Offers every import mode, and keeps the ride. |
| `waypoints` | `<wpt>` (start, stops, finish) | Stops without a path. The device invents the roads between them. |
| `route` | `<wpt>` (stops + backups) + `<rte>` | A sparse corridor, map-matched; road choices altered. Superseded by `all`. |
| `track` | `<trk>`, decimated to ~30 m | The path alone, no charge stops. The historical default. |

A Beeline asks on import — Turn-by-turn, Breadcrumb or Waypoints only — and builds that menu from
what the file holds, so one file can serve every intent. What the contents decide is how much of the
route survives, and that is brutal: measured 2026-10-21, 3 waypoints turned a 44 mi curvy loop into
28.0 mi at 84 % highways, ~12 route points gave 41.7 of 43 mi at 31 % highways, and 2,255 trackpoints
reproduced a 96.8 mi loop as 96.7 with no highway warning at all. Send `all`.

422 if `waypoints` is asked for on a ride with no charge stops, since that file would import as an
empty ride. `all` is never refused — it is the ride.



The plan's track as GPX 1.1 with elevation, for Kurviger/Garmin users. Served from an in-memory
cache (24 h, 500 plans); 404 after that — request the plan again.

## GET /rides

The demo-ride catalogue (ADR-043): a short list of roads worth knowing, which the app plans in one
tap. Same shape of thing as `/vehicles` — static, embedded, cached an hour.

```json
{ "version": "2026-10-26",
  "rides": [ { "id": "tail-of-the-dragon", "name": "Tail of the Dragon",
               "road": "US 129, Deals Gap", "region": "North Carolina / Tennessee",
               "country": "US", "blurb": "318 curves in 11 miles. …",
               "mode": "point_to_point",
               "start": [-83.91812, 35.46659], "end": [-84.01045, 35.55729] } ] }
```

`mode` decides which geometry field is present: `point_to_point` has `end`, `out_and_back` has
`turnaround`, `loop` has `distance_m`. A client turns an entry straight into a `/plan` body.

Most entries are `point_to_point`, which looks odd for a there-and-back ride and is not: a famous
road is usually the *only* road, and `out_and_back` routes the return through a corridor penalty
that forbids retracing, so it refuses these roads outright.

**`country` is on every entry and a client must filter on it.** Every entry says `US` today because
the graph is US-only; a build in the field when that changes must not offer a ride it cannot plan.

## POST /reach

"I'm low — where can I actually get to?" (ADR-034). Public chargers the bike can use, **sorted by the
share of the pack the ride there would take**, not by distance. Shares the plan rate limiter: one
call costs several routes.

```json
{
  "start": [-116.868, 33.042],
  "soc": 0.18,                      // required, 0..1 — the rider's own reading
  "vehicle": { },                   // optional; omitted = the Zero SR/S
  "limit": 10                       // optional, 1..10
}
```

```json
{
  "soc_start": 0.18,
  "usable_kwh": 15.1,
  "range_km_est": 45.0,             // best case: the whole remaining pack at city consumption, flat.
                                    //   Also the search radius — road distance is never shorter than
                                    //   the straight line, so nothing beyond it is reachable.
  "nearby": 395,                    // usable sites inside that radius; `options` is a shortlist
  "options": [
    {
      "id": "nrel:12345", "name": "Walmart 1700", "lonlat": [-117.04, 33.02],
      "address": "…", "network": "Electrify America",
      "ports": 1, "power_kw": 7.0, "connectors": ["J1772"], "hours": "24 hours daily",
      "straight_km": 18.4,          // as the crow flies, for sanity-checking the route
      "distance_m": 22100,          // the minimum-energy route we would ride
      "time_s": 1200, "ascend_m": 228,
      "kwh_est": 1.81,
      "soc_needed": 0.12,           // fraction of the whole pack — the sort key
      "soc_arrival_est": 0.03,
      "reachable": true,            // soc_needed <= soc
      "charge_min": 142,            // to 80 %, at this site's power
      "reliability": { }            // Open Charge Map, best few only (ADR-022)
    }
  ],
  "warning": "…"                    // present when nothing is in range, or the best arrives nearly empty
}
```

The shortlist keeps the best site per ~1 km patch (by ports, power and hours), because a downtown
search otherwise returns ten parking garages in three blocks. When nothing is within `range_km_est`
the search widens once and every option comes back `reachable: false` — the nearest charger is still
worth knowing when you are deciding whether to call a trailer.

Tapping one is an ordinary `POST /plan` with `"style": "efficient"`, which returns the minimum-energy
route with the map, Apple Maps handoff and GPX a plan always carries.


## GET /health

`{"ok": true, "version": "13-a0f5c3b", "graphhopper": "11.0", "graph_data_date": "…", "graph_import_date": "…", "chargers": true}`;
503 with `"ok": false` if GraphHopper is unreachable.

## Loop generation (ADR-010)

GraphHopper's `round_trip` makes a triangle of snapped vertices, overshoots distance by 10–130 % and
can snap onto tracks or fail near the coast/border. The API requests 75 % of the target from 16
candidates (8 headings × 2 seeds, or the requested heading ±30° × 2 seeds), scores each (lower is
better) —

```
5·track+service+unpaved + 2·city + 0.5·residential + 2·motorway+trunk − 1·curvy + 2·|km−target|/target
```

(each term a fraction of route length) — then rescales the winner's `round_trip.distance` once if
it is still more than 10 % off. Measured on axiom: 100–330 ms, within 3–7 % of target.

## Out and back (ADR-015)

Candidate turnarounds sit `distance_m / 2 / 1.3` from the start on 8 bearings (the seed rotates the
fan by 22.5°), or the requested heading ±30°, or the given `turnaround`. Each is routed out, then
back with a per-request GraphHopper `areas` penalty: ±300 m rectangles along the outbound polyline
(first and last 2 km excluded) at `multiply_by 0.3`. Scored like loops plus 3 × the fraction of the
return that repeats the outbound; the winner is rescaled once. The turnaround is a forced handoff
waypoint. Measured: 70–650 ms, 2.7–16 km shared, totals 6–13 % over target (the return is usually
the longer leg).

## Handoff waypoints (ADR-013)

One waypoint 1 km into each named road of ≥ 3 km on our route (mid-road if 1 km in is too close to
an endpoint), one per road, none within 2 km of
the endpoints, at most 10 (longest roads kept). Apple has to drive that road to reach the stop.
Source and destination move to the first/last non-service road so Apple never says "walking
required". Verified by hand on the demo ride (ADR-012); the ≥ 12-waypoint cap is still unmeasured.

**Google Maps** takes nine waypoints, not ten. Measured 2026-10-05 (Maps 26.39 on Android): given
ten it keeps the first nine and says nothing, so the end of the ride loses its pin. `google_maps_url`
therefore carries at most nine — when there are ten, the one standing for the shortest road is left
out, and forced stops (turnaround, charge stops) never are. `waypoints` and `waypoint_roads` still
list all ten, as Apple gets them.

Its `avoid` is `tolls,highways` on a ride that uses no motorway or trunk road, `tolls` on one that
does, and absent on a `direct` ride. Asking Google to avoid highways on a ride with two miles of I-8
in it sent it seven miles round to dodge the stretch we chose (100 mi against our 93).

The URL names an `origin`, which suits a browser; with one, the Google Maps app only previews. The
Android app removes `origin` and adds `dir_action=navigate`, which starts guidance from wherever
the rider is.

## Charge stops (ADR-014)

NREL `nearby-route` (2 mi corridor; public, open, Level 2, J1772 or Tesla) is called once per plan.
Pedestals within 150 m merge into one site. Energy is summed along the polyline (see ADR-014 for the
model); when the pack would end below `soc_min_arrival`, the stop is the furthest site still
reachable above it, charged to `charge_to` at `min(advertised kW, 6.6)`, up to 3 stops. The route
itself is not re-routed through the charger; the charger becomes a handoff waypoint and Apple routes
the detour. Detours are costed as 2 × off-route distance. The response returns stops, backups and
alternates rather than every site (urban corridors have hundreds); ranking favours more ports, full
power, 24 h access, J1772 over Tesla-only, and closeness to the route.

## Time budgets (`duration_s`)

`duration_s` replaces `distance_m` for `loop` and `out_and_back`: "I have two hours". Sending both is
a 400, as is `duration_s` on `point_to_point`.

The server converts the budget into a first distance at `budgetSpeedKMH` (42 km/h — serpentine's roads
are slow, and the figure is deliberately at the low end of the corrected range), plans, then corrects
the distance against the winning route's own `time_s`, allowance included (ADR-045).
At most three plans (`budgetTries`); it stops early once the ride lands inside the budget. It aims at
97 % of the budget and prefers the longest ride that still fits: finishing early is fine, running over
is a broken promise.

With `charging` on, the budget covers **total** time — riding plus charging dwell plus charger
detours — so a ride that needs a 90-minute stop shrinks until the stop fits.

The response carries a `budget` block on these requests:

```json
"budget": { "target_s": 7200, "total_s": 6759, "fits": true }
```

`fits` is false when even the shortest correction ran over (rare: a 30-minute budget in an area whose
shortest loop is longer, or charging that can't be avoided). Show the ride anyway; it's the best
available, and `total_s` says what it really costs. An optional `note` explains the two cases worth
explaining: a ride that came back far shorter than asked for, and a ride already at the 20 km floor
that still runs over — in town 20 km can take more than half an hour.

## How `time_s` is worked out (ADR-045)

`time_s` is **not** the routing engine's figure. The engine reports free-flow time: the posted limit,
with nothing for the signal at the end of the block, no turn costs in the graph, and no traffic data
anywhere (that last is deliberate — see principle 6 in `CLAUDE.md`). Measured against one independent
app on a San Diego corridor, that ran 36.6 mph where the real answer was near 26.

So `time_s` = `free_flow_time_s` + `delay_s`, where the allowance is built from the route's own
geometry: seconds per kilometre of at-grade road, at a rate set by road class and urban density
together, plus a surcharge over curvy kilometres. Grade-separated road gets nothing. Typical effect:
**+16–20 % on a rural ride, +23–30 % in town.**

Three consequences for a client:

- `instructions[].time_s` carries the same correction, scaled proportionally, so the turn list still
  sums to `time_s`. Per-manoeuvre delay would need junction detail the server doesn't fetch.
- `energy.total_time_s`, `detour.fastest_s`/`extra_s` and `/v1/reach`'s per-charger `time_s` are all
  corrected too. There is no endpoint left that quotes free-flow time as an answer.
- `free_flow_time_s` and `delay_s` are reported for diagnostics: they let a logged ride be used to
  refit the allowance, and they let a bad estimate be told apart from a bad route. A client has no
  reason to show either.

The rates are honest estimates that have **not** been fitted to a logged ride yet; they err late
rather than early on purpose. `docs/calibration.md` says what to measure.

## Another way there (`variant`, `ways_found`) and detour budgets (`max_extra_s`)

A ride with both ends fixed is planned by asking GraphHopper for the genuinely **different** ways
there, scoring them and keeping the best (ADR-055). One routing call, whatever the budget. This
replaced tightening the cost function and hoping the shortest path moved, which it does not: a
per-request custom model may only tighten under LM (ADR-009), so `twistiness` could penalise
straight roads but never reward curvy ones, and the argmin between two fixed points rarely shifted.

Every plan whose ends are both fixed carries the count at the top level:

```json
"ways_found": 3
```

Ask for a different one with `variant`, 0-based, best-scoring first. **Show a "another way there"
control only when `ways_found` is above 1** — four miles across a street grid has exactly one way
and no amount of asking invents a second, and a control that returns the ride already on screen is
the defect ADR-055 came from. Absent for a loop and an unnamed out-and-back, which vary by `seed`.

Scoring prices the detour: a longer way costs `(2 - 1.5 × twistiness) × (its time − the quickest
time) / the quickest time`, so twistiness 0 returns the quick way and 1 pays for corners. Measured
Clairemont → Ramona: twistiness 0 gives 49.7 km with 0.2 km of curvy road, twistiness 1 gives
62.3 km with 6.1 km.

With `max_extra_s`, the budget filters that ranking (it does not re-rank, so "another way" keeps
stepping through them in the order the rider first saw). If nothing fits, the ranking stands and the
quickest way is still a ride.

```json
"detour": { "fastest_s": 1440, "extra_s": 120, "max_extra_s": 900, "twistiness": 0.9,
            "fits": true, "ways_found": 3 }
```

The `detour` block appears only when `max_extra_s` was sent; `ways_found` is on the plan itself, so
an out-and-back to a named turnaround can answer the same question without one. `extra_s` near zero
means the quick way already *is* the best road — common in a flat street grid, where a detour budget
buys nothing at all (measured San Jose → Santa Clara: 0.1 km of curvy road whatever the budget).

## Charger reliability (`reliability`)

Charge stops and their backups carry what Open Charge Map knows, when it has a listing within 250 m
(ADR-022). Absent means OCM has nothing there — common in rural areas — not that the charger is fine.

```json
"reliability": {
  "operational": true,
  "status": "Operational",
  "last_confirmed": "2025-11-11",
  "stale": false,
  "recent_failures": 0,
  "note": "One rider reported trouble charging here in the last year."
}
```

`note` is a single sentence to show as-is, present only when there is something to say. A stop whose
listing is *not* operational never reaches the client: it is dropped and the stops are planned again
without it.

## The bike (`vehicle`)

The app owns the garage; the server is stateless, so every charging request carries the bike it is
planning for (ADR-025). A catalogue entry and a rider's hand-edited numbers are the same thing here.
Omitting `vehicle` keeps the Zero SR/S the app was built around, so older builds are unaffected.

Consumption is **Wh/km, not a range claim**: manufacturers quote ranges against test speeds they no
longer publish, and Wh/km is what the model consumes. To convert a published range: `usable_kWh /
(miles × 1.609) × 1000`.

The two figures are **anchors on a drag curve**, not the ends of a straight line (ADR-054). The server
solves CdA so that `highway_wh_per_km` is reproduced at 70 mph, and a stop-start term so that
`city_wh_per_km` is reproduced on a signalised arterial; between and beyond them consumption follows
`rolling + ½ρ·CdA·v²/η + P_aux/v`. Two logged rides measured the old straight line 31 % high in city
traffic and 13 % low at highway speed. **Nothing in the request changed** — the same two numbers drive
it, so a garage built against an earlier build keeps working and means the same thing.

`connectors` uses NREL's vocabulary — `J1772`, `J1772COMBO` (CCS1), `CHADEMO`, `TESLA`. There is no
NACS value; Tesla hardware is `TESLA`, separated by charging level. Adapters belong to the rider, not
the bike, so the app sends the union of what the bike takes and what its owner carries.

**DC is carried but not yet planned.** `dc_kw` and DC connectors are stored and validated, but station
selection still reads Level 2 units, so a bike that can *only* fast-charge is refused rather than sent
to posts it cannot use:

```json
{"error": "LiveWire ONE charges too slowly on AC to plan Level 2 stops, and DC fast charging isn't planned yet"}
```

## The errand ride (`style: "direct"`)

`point_to_point` has two shapes. The default, `curvy`, is the app: better roads within a detour
budget. `direct` is for getting somewhere — the helmet shop, the dealer, the airport — so a rider
doesn't need a second app for the trips that aren't about riding (ADR-031).

`direct` routes on GraphHopper's **`direct` profile** rather than `motorcycle`. That is a separate
profile baked into the graph, not a per-request tweak, because the motorcycle profile penalises
motorways to 0.15, trunk roads to 0.35, anything over 105 km/h to 0.5 and straight edges to 0.3 —
about 0.02 for a freeway — and LM preparation only lets a request *tighten* those (ADR-009). No
request can lift them.

It ignores `max_extra_s` and `twistiness` (there is no detour to budget for), and the Apple Maps
handoff drops `avoid=tolls,highways`: routing onto a freeway and then telling Apple to avoid freeways
would send the rider somewhere else entirely. Charging is unchanged — stops are still planned, and
`energy.total_time_s` still counts the charging against the trip.

## Carrying on with a paused ride (`via`)

A rider who stops part-way — usually to reach a charger (ADR-034) — resumes by planning a
point-to-point ride from wherever they now are, through the rest of the original route, to its
finish. The app samples 16 via points from the remainder and sends the original `style` and
`twistiness` back, so the resumed leg rides like the one it continues.

Via points matter more than they look. Measured 2026-10-01 on a 71 km remainder: 7 via points held 8
of the original 14 named roads, 16 held 11. With too few, the curvy profile finds its own bends
between the pins — a good ride, but not the one that was interrupted.

The rejoin point is chosen by the app as the nearest vertex of what is *left*, never the spot the
ride was put down: routing back there would ride the detour to the charger twice.

## Errands (`stops`)

`stops` are places the rider gets off the bike: the route passes through them in the order given,
**and** each becomes a forced waypoint in the Apple Maps handoff and a waypoint in the GPX, so the
rider is actually told to stop. At most 6.

That distinction is the whole reason the field exists. `via` only shapes the route, so a plan whose
errands were via points handed Apple `["Balboa Avenue", "Genesee Avenue"]` and would have driven
straight past both errands (measured 2026-11-18, ADR-047). The two fields are therefore **mutually
exclusive**: a resumed ride's 16 via samples must not become 16 announced stops.

Each stop costs one of Apple's ten waypoint slots, and the rest are what hold the route to the roads
we chose — so a plan with 6 stops has 4 left for its roads.

`max_extra_s` is **not** how you make an errand ride fun: measured, it spends essentially none of
whatever it is offered, because a detour budget only picks among paths between fixed endpoints.
See ADR-047 for the four constructions and what they measured.
