# CLAUDE.md — serpentine

Curvy-road motorcycle ride planner for iPhone. Favours plentiful turns, moderate posted speeds and low
traffic over minimum time; plans charge stops for a Zero SR/S; generates loops and out-and-back rides;
hands off to Apple Maps for voice navigation. **No subscription, no telemetry, no third-party runtime
dependencies in the app.** Owner: Paul Hubbard (pfh@phfactor.net). Solo project, self-hosted.

Read this file first. Then `docs/ROADMAP.md` for what to build next and `docs/DECISIONS.md` for why
things are the way they are. `sync.md` is the living parity matrix with the Android port and
`android-port-brief.md` is the retired scoping doc, history only — when this side ships something
user-visible, update sync.md's column. `FEASIBILITY.md` is the September 2026 research that started this and is
the reference for competitor and API facts; don't re-research what it already answers.

## Status (2026-09-18)

- Feasibility done. GraphHopper serving on axiom:8989 (first good import 2026-09-18); loops 35–200 ms.
- Donation-ware since 2026-10-27 (ADR-044): free app, no payment code anywhere in the client. The
  coffee link is **live** — `buymeacoffee.com/phfactor`, claimed 2026-12-04, linked from
  `about.html` and `support.html` and explained in `privacy.html` (it is a different company's site,
  so the policy says so). Still no payment code on either client: the ask is a link on the web.
- **The bike exists** (2026-10-29): a 2020 SR/S ZF14.4 Premium, pack replaced 2025, under 5000 mi.
  It is *not* the bike the defaults model — 14.4 kWh max / 12.2 nominal against the current SR/S's
  17.3 / 15.1, and 6.0 kW charging against 6.6. Catalogue entry `zero-srs-2020` added 2026-10-30.
  Measured difference on a 132 mi Ramona loop from 90 %: two stops and 188 min of charging against
  one stop and 93 min. The calibration ride is no longer blocked on hardware.
- serpentine-api (Go, `server/`) running on axiom:8990 via launchd, public at `/v1`: `point_to_point`,
  `loop` and `out_and_back` plans, loop scoring, charge stops (NREL), Apple Maps handoff, GPX, and
  `/v1/reach` — chargers ranked by the share of the pack it takes to get to each (ADR-034). Browser test page with a
  map at `https://serpentine.phfactor.net/v1/`, product page `/v1/about` (also `/` via Caddy), support
  `/v1/support`, privacy `/v1/privacy` (`server/web/`, embedded). The test page's map is vector
  tiles from our own tile server since 2026-11-16 (ADR-046; Memento `/services/tileserver.md`),
  under `/v1/tiles/…` so the page still talks to one host. **In production the Pi's Caddy answers
  `/v1/tiles/` itself** (`infra/caddy/serpentine.caddyfile`); the Go relay in `server/tiles.go`
  (`-tile-server`) serves the same four shapes for `make run` only. No OSM proxy, no tile cache.
  **A launchd agent on axiom cannot connect to another LAN machine** (macOS Local Network
  privacy): the same binary works from an SSH shell and gets "no route to host" under launchd.
  Anything new that serpentine-api must reach on the LAN needs a plan for that first.
- iOS app v0.9.0 in `ios/` (SwiftUI + MapKit, xcodegen; iPhone + iPad split view, Mac Catalyst planned): plan loop / out-and-back from location or
  search, charging, map + stats, Apple Maps handoff, GPX share, saved rides with rating/notes/last-ridden
  (ADR-033, local files under Application Support), "find a charger" for a low battery (ADR-034),
  pause a ride and carry on with the rest after a detour (ADR-035), errands on the way — up to six
  reorderable stops Apple Maps is actually told to stop at (ADR-047), **"Julian and back"** — an
  out-and-back to a named place, with a genuinely different way home (ADR-048), and on the Mac
  **"Save GPX to a folder…"** (ADR-049), because macOS's share sheet has no "Save to Files". `make -C ios build|test|run`.
  On TestFlight since 2026-09-18 (0.9.0 since 2026-12-04, ADR-052; 0.1.0 build 133 before that) as **"Serpentine EV"** (ASC app id 6813768490;
  home-screen name stays "Serpentine"), internal group "Internal" with automatic distribution. `make -C server test|run|deploy|logs`. No app code yet.
- **The public beta is open since 2026-12-21.** iOS and Mac both at **0.9.0 build 150**, distributed
  to the external group **"Beta testers"**, **approved by Beta App Review on both platforms**, and the
  public link is live and serving them — verified by loading it, which now shows the join flow
  instead of "This beta isn't accepting any new testers right now". Submitted 2026-12-20, the first such
  submission this app has ever made (Apple rate-limits TestFlight review submissions per 24 h, so
  it is not a step to iterate through). Public link `https://testflight.apple.com/join/rDqaJ2Q1`,
  live since 2026-09-19 but serving **no build at all** until now — three months in which handing it
  to anyone would have shown them an empty page. Tester cap set to **50** on the same day; it had
  been uncapped, and a link cannot be un-shared, so the cap is the only brake. The `## [0.9.0]`
  changelog was rewritten for a cold reader first (2809 of ASC's 4000 chars): it is what a dealer's
  customer reads after scanning a QR code, and it had been incremental notes aimed at someone who
  already ran build 135.
- **Read a build's group membership from the group side, never the build side.**
  `/v1/builds/<id>/betaGroups` reads empty even when the association exists and works — measured
  2026-12-20 while review was pending, and **again 2026-12-21 with both builds `APPROVED` and the
  public link live and serving them**. `/v1/betaGroups/<id>/builds` is the one that tells the truth:
  it listed `150, 150` for "Beta testers" as soon as review cleared. The note here on 2026-12-20
  blamed the emptiness on review being pending and said to re-check after approval, expecting it to
  fill — that was wrong, and acting on it would have meant re-adding a build that was already
  there. It is the **direction of the query**, not the timing. Per-build What to Test is a different
  resource and does read back immediately
  (`/v1/builds/<id>/betaBuildLocalizations`); the app-level `betaAppLocalizations.whatsNew` stays
  unset and that is correct, so don't chase it.
- GitHub: `git@github.com:phubbard/serpentine.git`, branch `main`.
- **Ride time is corrected, not GraphHopper's (ADR-045, 2026-11-06).** The engine reports free-flow:
  posted limit, no turn costs in the graph, no traffic data. Measured 36.6 mph against Beeline's
  26.1 on a Del Mar loop — twenty minutes on forty. `server/timing.go` adds an allowance per km of
  at-grade road, keyed on road class × urban density (arterial 36/24/5 s/km city/residential/rural,
  local 10/8/3) plus 12 s/km of curvy, nothing on grade-separated. Rural +16–20 %, town +23–30 %;
  Del Mar now 26.3 mph. **Everything** that quotes or spends a duration goes through `rideTimeS` —
  `time_s`, the turn list, charging, the A→B detour budget, `/v1/reach` — and it lands *before* the
  ADR-018 budget loop, which was the real casualty ("45 minutes" was buying a 65-minute ride).
  `budgetSpeedKMH` 55 → 42 for the same reason. `free_flow_time_s` and `delay_s` ride along in the
  response so the allowance can be refitted. Energy was never affected: it keys off `max_speed`,
  not travel speed. **The rates are still desk estimates** — see the calibration bullet below.
- **First ride logged 2026-11-06; no constant changed yet (ADR-045 addendum).** 42.6 km of San Diego
  at 1 Hz (Beeline GPX) plus the bike's MBB/BMS logs, map-matched to the production graph:
  **67.5 min riding against 44.4 free-flow (+52 %)**, where the allowance predicts 57.5 — so it
  closes half the gap and what's left is *optimistic*, the wrong direction per ADR-018. Structure
  confirmed (`freeway/residential` measured 1.2 s/km against a modelled 0; arterial rows ordered
  right, all wanting 1.3–2.0×). **Rates deliberately not retuned:** Friday rush hour, **Eco mode**,
  and 5.4 km of I-805 at 18 mph median (congestion we refuse to model) each inflate the ratios and
  one ride can't separate them. Energy measured 65 %→49 % SoC = 1.95 kWh ≈ 46 Wh/km against a
  modelled 2.81 — conservative *in Eco city traffic*, which the second ride below shows is not the
  same as conservative. `docs/calibration.md` has the table. Note the MBB log is what distinguishes
  a traffic light from a parked bike — a GPX alone cannot, and six minutes of parking would
  otherwise have been fitted into the signal rate.
- **Second ride 2026-12-12: the energy model is optimistic at speed, and the margin is all that
  saves it (ADR-014 addendum).** 54.6 km San Diego → Vista, a fast group ride — median 68.8 mph,
  46 % above 70, peak 85.7, **93 % freeway** — so the first measurement this project has ever had at
  highway speed. Time: **40.2 min against 39.0 free-flow, +3 %**, where the allowance would have
  added 83 s and the ride lost 71. Conservative at last, but two errors cancelling: the freeway rows
  measure *negative* delay (free-flow is 90 % of the posted limit and he sat above it) against
  1.96 km of arterial at 5.35× the modelled rate. Energy: **SoC 80→40 % = 4.88 kWh over 54.59 km =
  89.4 Wh/km**, against **4.33 kWh pre-margin (−13 %)** and 4.76 as shipped (−3 %). Landing within
  3 % is the bad news: it spent the whole of `consumptionMargin`, which exists for headwinds and
  cold packs, on a modelling error. **The constants aren't the problem, the curve is** — `kwhPerKM`
  is linear in *posted* speed and flat above 100 km/h, while drag goes as actual speed squared.
  Taken with 2026-11-06 the error **changes sign with speed** (+31 % high in Eco city, −13 % low at
  50 mph average), so fitting either ride breaks the other. `tools/calibrate_ride.py ride.gpx --mbb X.bin
  --bms Y.bin --pack-kwh 12.2` does the whole fit in one command.
- **The curve was replaced, not retuned (ADR-054, 2026-12-13).** Consumption is now
  `rolling + ½ρ·CdA·v²/η + P_aux/v` plus a stop-start term. **The catalogue and the garage are
  untouched**: `CdA` is *solved* so the curve still passes through the bike's `HighwayWhPerKM` at
  70 mph, and the stop-start term so it still passes through `CityWhPerKM` — both models honour the
  same two anchors and differ only between and beyond them. Solving CdA is also what makes it safe:
  sweeping Crr, mass, aux draw and drivetrain efficiency across plausible ranges moves the 80 mph
  prediction **under 2 %**, where a guessed CdA would have put that whole spread into every plan. The
  stop-start term is scaled by ADR-045's own signals-per-km table, so the time and energy models
  cannot disagree about how often a road stops you. **The near-miss worth knowing:** a drag curve fed
  plain posted speed predicts −22 % on the Vista ride, *worse* than the straight line's −11 %, because
  the old model's freeway conservatism was coming entirely from its 100 km/h clamp. Hence
  `aeroSpeedFactor = 1.15` on grade-separated road — not a speeding allowance but Jensen's
  inequality: that ride's freeway km averaged **0.99× posted with an RMS of 1.17×**, and drag needs
  the mean *square*. Vista is now −7 % pre-margin, **+3 %** with it. **The uncomfortable part, stated
  not buried:** a rural twisty loop (Palomar) comes out **11 % lower** than before — the straight
  line's over-prediction between the anchors coming off — and rural twisty is the app's core case and
  has still never been measured. Hedge with `consumptionMargin`, never by bending the curve.
- **The BMS clock is not the GPS clock.** It was **21 minutes behind** on the Vista ride, and nothing
  in the log says so: the first run aligned the discharge onto the wrong stretch of track and
  reported a confident 101 Wh/km with the last third of the ride consuming nothing. The tool now
  *fits* the offset (correlating SoC drop against distance; r = +0.97 at 21 min, below +0.35 outside
  ±4 min) and warns when r < 0.8. The MBB clock agreed with the GPS to the second, so a skew in one
  log is no reason to distrust the other. Also: **the MBB does record the ride mode**
  (`Changing riding mode to 4,  SanD`) — `calibration.md` claimed for five weeks that it was the one
  field a human had to write down.
- **Don't enable `turn_costs` hoping for better times.** Verified 2026-11-06: it buys OSM turn
  *restrictions* and a u-turn penalty, nothing else — a GraphHopper maintainer says it "does not
  necessarily produce more realistic travel times". There is no signal-delay model in GraphHopper.
  It costs a profile change, hence a 63-min re-import (ADR-009), plus slower prep and queries. Worth
  doing for route *legality* — an illegal turn makes Apple Maps silently re-route and breaks the
  handoff — but bundle it into the next re-import, and on that evidence, not this.
- **Errands are `stops`, never `via` (ADR-047, 2026-11-18).** `via` only shapes the route, so a plan
  whose errands were via points handed Apple `["Balboa Avenue", "Genesee Avenue"]` and would have
  driven the rider straight past the pharmacy and the grocery — measured against production. `stops`
  (<= 6, exclusive with `via`) are forced handoff *and* GPX waypoints. The two fields cannot be
  combined: a resumed ride's 16 via samples must not become 16 announced stops.
  The iOS half shipped the same day ("Stops on the way" on Go somewhere).
  **The fun half is designed, not built.** Measured four ways, the only construction that keeps it is
  the errands as a short direct chain plus a real `round_trip` for the rest — **106 %** of a plain
  loop's curvy km, against 54 % for one far waypoint (which is just an out-and-back: 52 of 142 km
  retraced) and 18 % for a detour budget. **`max_extra_s` cannot manufacture a detour** — offered 45
  min it spent 0.0/2.8/0.8 — because it only picks among paths between fixed endpoints. Needs a
  `ghPath` stitch, which nothing does yet. `tools/errand_ride.py` reproduces it. Sobering number:
  3.2 % curvy was the *ceiling* at 120 km from Clairemont, so check the region before promising.
- **The apps say which build they are and which install they are (ADR-053, 2026-12-07).** Three
  headers beside the ADR-038 platform one, on `/v1/plan` and `/v1/reach` only:
  `X-Serpentine-Build`, `X-Serpentine-Version`, `X-Serpentine-Install`. The gate compares **build**,
  never the marketing version — ADR-052 moved 0.1.0 → 0.9.0 in one release, so that string is a
  label, not an ordering — and build is per repository, so `-min-build-ios` and `-min-build-android`
  are separate flags, **both 0 today, gating nobody**. Under a floor it is `426` in middleware, not a
  field in the plan body, because plan responses are cached by `cacheKey` and a policy in a body
  would need a cache flush; it runs before the rate limiter so a refused client spends no budget.
  **No `max` version**, deliberately: a ceiling bricks the newest client every time the server lags a
  deploy, which is normal during a release — a blocklist of specific bad builds does that job.
  The install id is a device-made v4 UUID in `UserDefaults`, derived from **nothing** (not
  `identifierForVendor`, not the advertising id, not the hardware), and exists because an install
  cannot be identified retroactively: if the terms ever change, grandfathering early riders is only
  possible if the id already predates the need. The server keeps it as a salted hash it forgets at
  restart and uses it as an *additional* rate-limit bucket (cap `maxInstallBuckets = 50000`; past
  that, stop creating buckets) — the address limit still has the last word, because a client-supplied
  id can be rotated. **Nothing counts distinct installs and nothing may start to.** Not on the web
  page: a localStorage id would be a tracking cookie on the one page whose argument is that it stores
  nothing. `privacy.html` and `about.html` were rewritten the same day — the old sentence "nothing
  that identifies you or your device in the request" had become false.
- **"Julian and back" is `out_and_back` + `turnaround`, never A→B with a stop (ADR-048, 2026-11-30).**
  The server has taken a named turnaround since ADR-015 — only the client was missing, and the demo
  rides already sent one. Measured Clairemont → Julian: the right mode retraces **2.1 km of 202**,
  while `point_to_point` with Julian as a `stops` errand and `end` = home retraces **67.9 km of 160**,
  because each leg is separately optimal and nothing tells the second where the first went. That is
  what the ±300 m corridor penalty exists to stop. Naming a turnaround clears `distance_m`,
  `duration_s`, `heading_deg` and `seed` in `normalize`, *before* `cacheKey` hashes — so there is one
  cache entry per destination, and **"another one" cannot differ** (seeds 1 and 3 both returned
  `b97a203e60`). The app now hides that button for any fully specified ride, which also fixed the
  same long-standing defect on point-to-point. `server/turnaround_test.go` pins the normalisation
  the client depends on.
- **A ride with both ends fixed now varies by taking a different way there (ADR-055, 2026-12-21).**
  A beta tester reported "Go somewhere" repeating itself. Two causes: the twistiness slider stayed
  live under "Just get me there", where `normalize` nils it out *before* `cacheKey` hashes, so every
  position returned one cached object; and twistiness could not move an A→B route at any scale,
  because an LM custom model may only tighten (ADR-009) — it penalises straight roads and never
  rewards curvy ones. A→B and a named turnaround now ask GraphHopper for the genuinely different
  ways and score them. **The unlock is `alternative_route.max_exploration_factor`**: at its default
  GraphHopper returns ONE path and no error, even San Diego → LA where I-5 and I-15 are both
  obvious; 1.5 returns three in 161 ms. `variant` is what `seed` is to a loop, `ways_found` rides on
  the plan, and the app shows "another way" only when it is above 1 — four miles of street grid has
  one way and a button that returns the ride on screen *is* the original bug. **Two traps, both
  measured:** alternatives are a **two-point** feature (a 3-point request is a 400, so resumed rides
  and errand rides fall back to one route, or both shipped features break), and `routeScore` needs a
  **price for time** — without it the curviest route won at every setting and twistiness 0 returned
  an 80-minute ride with a 62-minute one available, worse than what it replaced. Now
  twistiness 0 → 49.7 km / 0.2 km curvy, twistiness 1 → 62.3 km / 6.1 km.
- Rate limits (ADR-030): 24 plans in flight, 20/min per caller (burst 8), 429 + Retry-After. Measured
  ceiling ~16 plans/s at 32 concurrent. `make -C server deploy` retries the launchd bootstrap: doing
  it immediately after a bootout fails with "Input/output error" and leaves the service down.
- Ops dashboard: `http://axiom:8990/stats` (LAN only — Caddy proxies `/v1/*` and `/`, so `/stats`
  404s from outside). Counters only, hourly, kept in `~/serpentine-api/stats.db` via the `sqlite3`
  CLI and restored at startup (ADR-026, ADR-027). `SIGKILL` loses up to 5 minutes of counts.
- Shared agent memory: Memento page `/projects/serpentine.md` at `http://webserver:8321/mcp` (see
  Memento section). Keep it in sync with major status changes.

## Repository layout

```
CLAUDE.md            this file
README.md            one-paragraph public description
FEASIBILITY.md       market + technical research, costs, risks, sources (Sept 2026)
docs/
  ROADMAP.md         phases with acceptance criteria — the work queue
  DECISIONS.md       ADR-style log; append, never rewrite history
  API.md             the serpentine server API contract (phase 1); the iOS app codes against this
infra/
  README.md          axiom + Pi 5 runbook, smoke tests, gotchas
  docker-compose.yml GraphHopper 11 on axiom
  graphhopper/config.yml, custom_models/serpentine.json
  caddy/serpentine.caddyfile   Pi 5 site block
demo/
  utc-ramona-sunrise.json  hardwired demo ride (UTC → Ramona → Julian → Sunrise Hwy S1 → Alpine → UTC)
tools/
  demo_route.py      routes a demo through GraphHopper; prints roads, GPX/GeoJSON, Apple/Google Maps URLs
server/              Go API in front of GraphHopper (+ NREL later): main.go, plan.go (loops),
                     score.go, handoff.go (Apple Maps), gh.go; Makefile deploys to axiom via launchd
ios/                 SwiftUI app: project.yml (xcodegen), Makefile, Serpentine/ (API/, Model/, Views/),
                     SerpentineTests/ (decodes real API fixtures), tools/ (TestFlight notes, icon)
```

## Architecture

```
iPhone app (SwiftUI, MapKit)
   │  HTTPS, one host only: serpentine.phfactor.net
   ▼
Caddy on webserver (Pi 5, .3)          ← the house's only internet-facing host, 80/443 only
   │  reverse_proxy
   ▼
serpentine-api on axiom (Mac Studio M4 Max, 128 GB, .7)   ← phase 1, Go, :8990
   ├─► GraphHopper 11, :8989, Docker, whole-US graph (ADR-029), profiles "motorcycle" (the app) and
   │     "direct" (the errand ride, ADR-031), both LM/hybrid
   ├─► NREL AFDC: the whole US fetched once a day into ~/serpentine-api/stations.json (ADR-028);
   │     corridor search is local. Key only on axiom, X-Api-Key. Per-plan calls are the fallback.
   └─► (later) elevation, HPMS AADT

The test page's map is the one thing Caddy answers without axiom: /v1/tiles/ goes to the tile
server on the Pi itself (PMTiles planet, ADR-046). The apps do not use it: they draw with MapKit
and Google Maps.
```

Principles that constrain every design choice here:

1. **The phone talks to serpentine.phfactor.net and nothing else.** No Mapbox, no analytics, no font CDN,
   no NREL key on device. Map display is MapKit (Apple, free, already on the phone). This is Paul's
   house privacy rule (`/skills/privacy-and-third-party-policy.md` in Memento) and it is not negotiable.
   **On Android it reads "one host plus Google's map and place search"** — Paul chose the Maps and
   Places SDKs on 2026-10-05, because Android ships no equivalent of MapKit and self-hosting tiles for
   a phone client was more work than the port could carry. That is the whole exception, and it cost
   something: `server/web/privacy.html` carries an Android paragraph blunter than the Apple one,
   because Google's SDKs report on their own account, and Play's Data safety form cannot claim "no
   data collected". Everything else holds on both clients — no analytics, no crash SDK, no ad network,
   no font CDN, and location stays the platform provider rather than Google's fused-location SDK.
2. **Routing cost is data-driven and tuned per request.** `infra/graphhopper/custom_models/serpentine.json`
   is the baked-in *base* profile; **editing it forces a full re-import (~25 min)** because GraphHopper
   hashes every profile into the graph (ADR-009). Tuning lives in the per-request `custom_model`
   (serpentine-api sends it), which in LM mode may only tighten (multipliers ≤ 1). Fold tuned rules
   into the base file only when re-importing anyway (new OSM extract, new encoded value).
2b. **Energy is not distance, and not time.** For an EV the dominant term is speed: the SR/S burns
   80.9 Wh/km on a highway against 54.9 in town, and climbing costs ~1 kWh per 1000 m. A longer,
   slower route is routinely the cheaper one — measured San Diego → Ramona, 60.2 km off the freeway
   beat 57.0 km on it by a fifth of the energy. Anything that ranks chargers or picks a frugal route
   must score candidates with the real energy model (ADR-034); no distance heuristic gets this right.

3. **Two profiles, one graph.** `motorcycle` is the app: curvy, rural, moderate speed. `direct`
   (ADR-031) is the errand — freeways fine, fastest route — because a per-request model can only
   tighten the base profile's freeway penalties, never lift them. Measured Ramona → Orange County:
   123 mi/173 min curvy against 90 mi/101 min direct.
4. **The energy model is conservative.** SR/S: 17.3 kWh max / 15.1 nominal, 116 mi highway / 171 mi
   city, **J1772 AC only**, 6.6 kW stock (12.6 kW with Rapid Charger — assume 6.6 at public L2).
   No CCS until Zero's 2027 option. A charge stop is 1–2 h. Being wrong here loses trust faster than
   a bad route.
5. **Voice nav is Apple Maps handoff first.** Unified URL `https://maps.apple.com/directions?…` with
   repeated `waypoint=`, `mode=driving`, and `avoid=tolls,highways` **on curvy rides only** — a
   `direct` ride drops the avoid list, or Apple would dodge the freeway we just routed onto (ADR-031), `start=N`. Apple re-routes between
   waypoints and announces each as a stop; ~13-stop cap observed in UI, unconfirmed for URL. In-app
   turn-by-turn (Ferrostar, BSD) is phase 4 and only if handoff proves inadequate — it would add
   MapLibre, which violates principle 1 unless tiles are self-hosted.
6. **Free, donation-supported (ADR-044).** No price, no subscription, no IAP, no paid tier, and no
   payment code in the app — the ask is a Buy Me a Coffee link on the web pages only. Server cost
   must still stay flat: cache routes, no live traffic, no per-request third-party billing. With no
   revenue to defend, privacy is the product's distinguishing claim and the shop window leads with
   it.

## Working on this repo

### Conventions (Paul's, verified across his other repos)

- Direct, technically fluent communication. Concrete recommendations, caveats flagged. No hedging.
- **Stdlib over dependencies.** Go: `net/http`, `encoding/json`, no frameworks. Swift: Foundation,
  SwiftUI, MapKit, CoreLocation — no SPM packages until a decision in `docs/DECISIONS.md` says so.
- Python is acceptable for one-off tooling (analysis scripts, profile tuning), not for the server.
- Commits: imperative subject, body explains *why*. Build number for iOS = `git rev-list --count HEAD`.
- No secrets in the repo, ever. `*.env`, `*.local.xcconfig`, `.p8`, tokens → gitignored. The root
  `.gitignore` covers `*.env`, `data/`, `*.osm.pbf`, `graph-cache/`; `ios/.gitignore` covers
  `Serpentine.local.xcconfig`, `Build.gen.xcconfig`, the generated `.xcodeproj` and `build/`.
- No cloud CI. Everything builds and ships from the dev Mac via Makefile. Copy
  `apple-deployment-playbook.md` from `~/code/mapbook/` into `ios/` when that phase starts and follow it.
- **Ship a feature, update the shop window.** `server/web/about.html` is the public product page
  (`/` and `/v1/about`); `server/web/support.html` answers questions about what the app does. A
  user-visible feature isn't done until both say the truth about it — and the page's screenshots come
  from the build that shipped the feature, not an older one. Same for `README.md` and `docs/API.md`.
- Write scar tissue down: every gotcha that cost more than 10 minutes goes in `infra/README.md`
  (ops) or `docs/DECISIONS.md` (design). Future agents read those before touching anything.

### Apple specifics (from `/projects/apple-developer-account.md`, Memento)

- Simulator names repeat across runtimes (two "iPhone 16"s); the Makefile pins `SIM_OS` too.
  `make -C ios test SIM_DEVICE="iPhone 16" SIM_OS=18.4` checks the deployment floor.
- Driving the simulator: short taps don't flip a `Toggle`; use a ~0.2 s tap.
- **After an Xcode update, `xcrun simctl` hangs rather than failing**, and `make test` dies with
  "Unable to find a device matching the provided destination specifier". The real cause is one line
  further up the log: `CoreSimulator is out of date. Current version (1171.7.0) is older than build
  version (1174.9.2)` — Xcode updated but its system components did not, so
  `/Library/Developer/PrivateFrameworks/CoreSimulator.framework` is stale. Fix is
  `sudo xcodebuild -runFirstLaunch` (needs a password, so an agent cannot do it); the next `simctl`
  prints "detected version change … removing the stale service" and works. Seen 2026-10-17 on Xcode
  27.1, and again 2026-11-03 with 1174.9.2 against 1174.21.0 — it recurs on every Xcode update.
  Note what this does *not* break: a device archive never loads the simulator, so
  `make upload-testflight` succeeds throughout — it just prints "Simulator device support disabled"
  and carries on. A green TestFlight upload is therefore no evidence the test run still works.
  **`runFirstLaunch` is only half the fix.** After it, `simctl list` showed the iOS 27.0 runtime and
  its devices, but `xcodebuild` still failed with "The iOS 27.0 simulator runtime is not available".
  Booting the target device once by UDID (`xcrun simctl boot <udid>`) cleared it and `make test` has
  worked since. Don't read the second error as the first one not being fixed.
- TestFlight signing uses **Xcode's signed-in Apple ID** (Account Holder mints the distribution
  cert). That session expires silently, and does it mid-session: build 74 signed fine and build 76,
  two hours later, did not. It has shown two different faces, both meaning "sign in again under
  Xcode → Settings → Accounts":
  - "Unable to log in with account" then "No profiles for 'net.phfactor.serpentine' were found"
  - `exportArchive No signing certificate "iOS Distribution" found` / "No 'iOS Distribution'
    signing certificate matching team ID NSR65JVW9F with a private key was found" / "Add a new
    account in Accounts settings". Don't read anything into `security find-identity` here: the
    distribution cert is cloud-managed and **never** sits in the keychain, working or not
    (`/skills/apple-testflight-signing-auth.md` in Memento), so its absence proves nothing.
  The archive survives the failed export, so after signing in, re-running `make upload-testflight`
  is quick and the build number does not move.
  **Read the line above it before believing any of that.** On 2026-11-18 build 127 failed the export
  with the same `No "iOS Distribution" signing certificate ... matching team ID NSR65JVW9F` text, and
  the session was fine. The real cause was one line earlier: `error: exportArchive Unable to process
  request - PLA Update available` / "your team's Account Holder, Paul HUBBARD, must agree to the
  latest Program License Agreement". Apple invalidates cloud signing until the updated agreement is
  accepted at developer.apple.com, and then reports it as a missing certificate. Only the Account
  Holder can accept it, in a browser — no key, no CLI, and no agent can do it. Same shape as the
  CoreSimulator trap above: the second error is the symptom, the first names the cause.
- **Signing and uploading are blocked by two different agreements, in two different places.**
  Learned the hard way on build 128 (2026-11-18). The **Program License Agreement** at
  developer.apple.com gates *signing*: until it is accepted, `exportArchive` fails. The **Free Apps
  Agreement** under App Store Connect → Business gates *uploading*: with it unsigned, `altool`
  returns `403 FORBIDDEN.REQUIRED_AGREEMENTS_MISSING_OR_EXPIRED`. Accepting the first makes the
  export succeed and tells you nothing about the second. Allow a few minutes for acceptance to
  reach the upload API. Do **not** sign the Paid Apps Agreement: it stays "New" by design (ADR-044,
  no payment code anywhere) and signing it would mean handing over legal-entity and banking details
  for a free app.
- **`altool` reports an agreement block as a missing app.** Without `--apple-id` it looks the app up
  by bundle ID, that lookup returns nothing while an agreement is outstanding, and it says
  `Unable to find Apple ID for Bundle ID 'net.phfactor.serpentine' ... Either create this app in App
  Store Connect first`. The app exists; it has since September. `make upload-testflight` now passes
  `--apple-id $(ASC_APP_ID)` so the real 403 surfaces instead of a scary falsehood about the
  listing. `SIGN_WITH_KEY=1` signs with the ASC API key instead, but the App Manager key gets
  "Cloud signing permission error" (cloud-managed distribution certs need an Admin-role key).
- **`CLLocationUpdate.liveUpdates()` ends on its own, and ending is not an error.** On the Mac the
  stream yields an update or two and terminates in about three seconds — no throw, so a `catch`
  never sees it. Any `for await` over it needs a path for falling out of the loop, or the UI sits
  on whatever "looking…" state it set (ADR-050, 2026-12-02). A Mac's fix is also routinely coarser
  than 200 m, so an accuracy gate that suits a phone rejects everything a desktop can offer.
  `locationd` logs the whole sequence under `#LocationUpdates`, and **`log` is a zsh builtin** —
  `log show` silently does nothing from the shell, so call `/usr/bin/log` or half an hour goes on
  believing there is no logging.
- **A Catalyst save or open panel that never draws is a missing entitlement, not broken SwiftUI.**
  Without `com.apple.security.files.user-selected.read-write` the panel's XPC service refuses to
  show: the app goes modal, the sidebar greys out, nothing appears, and the window must be
  force-quit. No error in the app, none in `log show` (ADR-049, 2026-12-02). Cost two hours and a
  wrong fix — `fileExporter` was moved off the `List` row first, on the theory that the row was the
  problem. Same shape as the CoreSimulator and PLA traps above: the visible symptom names the wrong
  cause. Note also that full-screen computer-use hides the panel's host process before each capture,
  so the panel looks absent even when it is there; `screencapture` from a shell sees it.
- Mac screenshots: size the Catalyst window to 1440×900 points (`osascript -e 'tell application
  "System Events" to tell process "Serpentine" to set size of window 1 to {1440, 900}'`) and capture it
  with `screencapture -o -x -l <CGWindowID>` — on a Retina display that lands exactly on 2880×1800, the
  largest size ASC takes. Window captures carry an alpha channel, so convert as for iOS.
- App Store screenshots without tapping: Debug builds accept `-screenshotPlan` (add `-outAndBack`)
  as launch arguments and plan the Ramona charging ride on launch: `xcrun simctl launch <udid>
  net.phfactor.serpentine -screenshotPlan`. Clean status bar: `xcrun simctl status_bar <udid> override
  --time 9:41 --batteryState charged --batteryLevel 100`. Charging plans take ~30 s; wait for map tiles.
  ASC rejects alpha: `sips -s format jpeg` into `upload/`.
- Spotlight indexes every `Serpentine.app` under `ios/build/` and a search then offers several
  identical binaries. `ios/build/.metadata_never_index` stops it; `make unindex` recreates the flag
  because a clean deletes the directory it lives in. Existing index entries survive the flag, so
  clearing them means deleting the artifacts too. `make -C ios run-mac` launches the dev Mac build
  from the one canonical path; TestFlight installs the real one into `/Applications` (ADR-032 note).
- Commit before `make upload-testflight`: a dirty tree makes the scheme stamp build N+1 while the
  Makefile (and `testflight-notes`) expect N. **"Dirty" means `git status --porcelain`, which counts
  untracked files** — `project.yml` runs exactly that and adds 1. Measured 2026-12-24: two untracked
  files that had been sitting there all session (`marketing/`, `ios/tools/make-qr.swift`) made a
  clean-looking tree stamp **162** when `git rev-list --count HEAD` said 161, and `testflight-notes`
  then polled 21 minutes for a build that was never going to exist before failing. Reading
  `git status --short` and seeing only `??` lines is *not* a clean tree for this purpose. Both
  platforms get the same wrong number, so the pair stays intact — the fix is to pass the real number
  (`make testflight-notes BUILD_NUMBER=162`), not to re-cut. Check ASC for what actually landed
  (`/v1/builds?filter[app]=…&sort=-uploadedDate`) rather than assuming the Makefile's arithmetic won.
- **Nothing else may commit to this repo while a release is being cut.** The build number is
  `git rev-list --count HEAD`, so *any* commit between the iOS upload and the Catalyst one splits the
  pair. Seen 2026-12-20: iOS stamped 0.9.0+149, a docs-only commit landed from another session
  **34 seconds later**, and the Catalyst archive stamped 0.9.0+150 — identical app code, different
  build numbers, and `testflight-notes` takes a single `--build`. The fix is to re-cut the earlier
  platform at the new number (an archive is ~90 s) and leave the orphan build in TestFlight; there is
  no way to delete one. The two uploads already have to run sequentially because they share
  DerivedData, so the window is a couple of minutes wide and a concurrent agent session is enough to
  hit it. Check `git rev-list --count HEAD` before *and* after, not just before.
- `ios/CHANGELOG.md`'s `## [0.1.0]` section is what testers read, and ASC truncates What to Test at
  **4000 characters** (the script warns). It crossed that between builds 74 and 76 and reached 4874
  by build 97, so for twenty-odd builds the oldest entries were being dropped silently. Pruned back
  to 3979 at build 99 (the original launch list went: all of it is on the product page and none of
  it was still news). Newest first is deliberate — the new feature always survives — but 3979 leaves
  21 characters of headroom, so **prune at every release**, not when it next overflows. Measure what
  actually ships by stripping markdown the way `tools/set-testflight-notes.rb` does, not by `wc -c`
  on the section.

- **The public join page lags the ASC beta description.** Changed it 2026-12-21 (the app-level
  `betaAppLocalizations.description`, one PATCH): the API reads the new text back immediately, and
  `testflight.apple.com/join/<code>` still served the old one minutes later, with
  `Cache-Control: no-cache` and with a cache-busting query. That is Apple's cache, not ours — don't
  read it as a failed write and don't PATCH again. Verify the change against
  `/v1/betaAppLocalizations/<id>`, and treat the join page as eventually consistent.
- Team ID `NSR65JVW9F` (paid individual). Bundle ID: **`net.phfactor.serpentine`** — chosen once,
  never changed ("pick it like a tattoo"). Display name can change; bundle ID cannot.
- Automatic signing, `-allowProvisioningUpdates`, xcconfig with gitignored `.local.xcconfig`
  holding `DEVELOPMENT_TEAM`, `APP_STORE_KEY_ID`, `APP_STORE_ISSUER_ID`. xcconfig comments are
  `//`, never `#`.
- `GENERATE_INFOPLIST_FILE: NO`, maintained Info.plist with `ITSAppUsesNonExemptEncryption=false`,
  `LSApplicationCategoryType=public.app-category.navigation`, `PrivacyInfo.xcprivacy` for
  required-reason APIs. Location usage strings are mandatory (CoreLocation for "start from here").
- TestFlight via `make upload-testflight` + `tools/set-testflight-notes.rb` (copy verbatim from
  mapbook/BMLogger). App Manager-role ASC key or beta-group distribution 403s.
- **Signing is headless since 2026-10-01 (ADR-036)**: `SIGNING_KEY_ID` in the local xcconfig is an
  **Admin**-role ASC key used only for provisioning, because only Admin may mint cloud-managed
  distribution certs. Uploads and notes stay on the App Manager `APP_STORE_KEY_ID`. This replaced the
  Xcode Apple ID session, whose silent mid-session expiry is still described above — `SIGN_WITH_KEY=0`
  falls back to it. Keys live in `~/.appstoreconnect/private_keys/`, mode 600, never in the repo.
- Minimum iOS **18.4** — required for the unified Maps URL with waypoints. Don't support older.

### Infra specifics

- Axiom hosts GraphHopper in Docker Desktop. **Docker Desktop's VM memory must be ≥ 80 GB** for the
  whole-US graph (7.57 GB OOM-killed the first us-west import; 24 GB was enough for us-west alone).
  Compose sets `-Xmx48g`. Resident size while serving is ~19 GB.
- Custom model file **must not be named `motorcycle.json`** — GraphHopper ships a built-in with that
  name and refuses the clash. Ours is `serpentine.json`; the API profile name is still `motorcycle`.
- Corrupt SRTM tiles from an interrupted run (`Unexpected end of ZLIB input stream` on
  `/data/elevation/demNNNNNN`) → `rm -rf data/elevation data/graph-cache` and restart. Tiles come
  from `srtm.kurviger.de`.
- Whole-US import is **63 min** on the M4 Max (pass2 19 min over 161.7 M ways, subnetworks 46 s,
  landmarks 29.5 min), producing a 13 GB graph from an 11.3 GB extract: 70.5 M nodes, 87 M edges.
  us-west was ~25 min. Much longer than that means swapping — check Docker's VM memory first.
  **Import into a second container writing a different `graph.location` while the live one serves**
  (ADR-029): the swap is a compose edit and a restart, not an hours-long outage. Each import writes a
  new `graph-cache-*` directory and the old ones stay for rollback — the live one is named in
  `config.yml`. Two profiles take 64 min and 17 GB (landmarks run in parallel: 36.7 min for `direct`,
  40 min for `motorcycle`); a second pass over the same extract halves pass 2 because it is still in
  the page cache.
- `graph.dataaccess.default_type` must be `RAM_STORE`; plain `RAM` never writes `graph-cache/` and
  every restart re-imports.
- Round trips: POST key is `headings` (plural); `heading` is silently ignored. Downtown SD can't loop
  east/south (Mexico is outside the extract); Ramona can't loop due north. Loops overshoot distance 10–130 % and can snap vertices
  onto tracks — serpentine-api must generate and score several candidates.
- `bind_host: 0.0.0.0` in `config.yml`: port 8989 and the `/maps` tuning UI are open to the whole
  LAN. Fine, but the LAN is a public /24 (`204.128.136.0/24`) — anything that does "is this a
  private network?" checks will be confused (SABnzbd was). `https://serpentine.phfactor.net` is live
  (2026-09-18), **no auth by decision**. The repo's `infra/caddy/serpentine.caddyfile` allowlists
  `/route /info /health /nearest` (everything else → 404). Keep the Pi's `/etc/caddy/Caddyfile`
  block identical to the repo file — and check *all* of it, not the part you came to look at.
  "Deployed and verified 2026-09-18" was recorded here for weeks and was only half true: the
  routing was live, the filtered `log` block above it never was, so the site logged full client
  IPs, request and response headers and un-collapsed tile paths (which are map locations) while
  the published privacy policy promised truncated addresses and 30-day retention. Found and
  fixed 2026-10-03 by reading the deployed file rather than trusting the note. The block is now
  spliced in whole and verified from a live request: `remote_ip`/`client_ip` masked, headers and
  `remote_port` gone, `/v1/tiles/z/x/y` collapsed to `/v1/tiles`. The 2,459 records collected under
  the old format (18 Sep – 4 Oct) were deleted on 2026-10-04 rather than left to age out, because
  they were gathered under a promise that wasn't being kept.
- GraphHopper request shape (POST `/route`): `points` are `[lon, lat]`, `profile: "motorcycle"`,
  `algorithm: "round_trip"` + `round_trip.distance` (m) + `round_trip.seed` + `headings` for loops,
  `custom_model` for per-request tightening, `details: ["curvature","max_speed","urban_density",
  "road_class","surface"]` to get per-segment attributes back for scoring/diagnostics.

### Memento (shared agent memory)

Streamable-HTTP MCP at `http://webserver.phfactor.net:8321/mcp`, bearer token in
`~/.config/memento/agents-shared.env` on the Mac (`MEMENTO_AGENTS_SHARED_TOKEN`; Claude Code has it
registered at user scope as `memento`). Read `/projects/serpentine.md`, `/infrastructure/webserver.md`,
`/infrastructure/llm-inference-host.md`, `/skills/apple-release-pipeline.md`,
`/skills/privacy-and-third-party-policy.md` before large changes. Writes go propose → review → apply
via `memory_execute`; keep the serpentine page a prose summary ≤ ~2000 tokens, one subject.

## What "done" looks like for the POC

A `curl` to `https://serpentine.phfactor.net/route` returns a 150 km seeded loop from San Diego
that a rider would recognise as a good ride (Palomar / Mesa Grande / 79 / 76 territory), in < 3 s,
and `open "https://maps.apple.com/directions?…"` built from its waypoints starts Siri voice nav that
mostly follows the intended roads. After that, phases 1–3 in `docs/ROADMAP.md`.
