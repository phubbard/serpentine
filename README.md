# serpentine

Curvy-road motorcycle ride planner for iPhone, iPad and Mac (Catalyst). Favours roads with plentiful turns, moderate speeds and
minimal traffic over minimum time; plans charge stops for electric bikes; generates loops and out-and-back
rides; hands off to Apple Maps for voice navigation. Free: no subscription, no in-app purchases, no
ads and no analytics — donation-supported (ADR-044). The app sends its build number and a random
install number it invents itself, used to rate-limit and nothing else (ADR-053); the
[privacy policy](https://serpentine.phfactor.net/v1/privacy) says exactly what that is and is not.

Plan by the time you have ("two hours on Saturday") — the question a rider can answer without
doing arithmetic, and the default — or by distance, by naming where you're going
("Julian and back", and it finds a different way home), or A→B with a detour budget — the
quick way plus however long you'll spend on better roads. For the trips that aren't about riding
(the helmet shop, the dealer), "just get me there" takes the freeway and still plans the charging.
Quoted times allow for the signals, junctions and tight corners on the roads it actually picked
rather than the free-flow figure most planners show — about a sixth more on a rural ride, closer to
a third through town (ADR-045). Status: routing engine and API running in-house; app v0.9.0 on
TestFlight for iPhone, iPad and Mac as "Serpentine EV". The 1.0.0 App Store records for both
platforms were submitted for App Store review on 2026-12-25, pointing at build 162 — Navigation +
Travel, review contact, age rating, copyright, and an App Privacy declaration published 2026-12-08
(three types, none linked to identity: the ADR-053 install id, precise location for "start from
here", and place search). The **public beta is open** and the join
link <https://testflight.apple.com/join/rDqaJ2Q1> is live, capped at 50 testers. Build 150 opened it
on 2026-12-21; build 162 followed on 2026-12-24 — approved for iOS, awaiting Beta App Review on Mac. Testing
needs Apple's free
**TestFlight** app and **iOS 18.4 or later** (so an iPhone XR/XS or newer that has actually been
updated); a tester whose device misses that is refused at the invitation and told nothing about why,
so the requirement has to travel with the link. Each build tests for 90 days from upload. Product page: <https://serpentine.phfactor.net/v1/about>; support:
<https://serpentine.phfactor.net/v1/support>; privacy policy: <https://serpentine.phfactor.net/v1/privacy>. `serpentine-api` plans
point-to-point rides, scored loops and out-and-backs with charge stops (plus backup chargers) and a
handoff to Apple Maps or Google Maps — Apple takes ten waypoints to Google's nine, so it holds the
ride to the planned roads a little more tightly; try it at
<https://serpentine.phfactor.net/v1/>. A ride with both ends fixed — go somewhere, or out and back
to a place you name — is planned by finding the genuinely different ways there and scoring them, so
the twistiness control chooses between real alternatives rather than nudging a cost function that
could never move the answer: Clairemont to Ramona comes back 49.7 km with almost no curvy road at
the bottom of the slider and 62.3 km with 6.1 km of it at the top (ADR-055). Where there is more
than one good way, the app offers another; where there is only one, it says nothing rather than
offering a button that returns the ride already on screen.

- `FEASIBILITY.md` — market survey, technical feasibility, costs, risks, sources (Sept 2026, competitor
  table amended Oct 2026)
- `server/` — serpentine-api (Go, stdlib only): loops, time budgets, per-bike charging against a local
  daily copy of every US public charger, with charger-reliability checks and tidied station names,
  Apple Maps handoff, GPX (`?for=all` carries route + charge stops; ADR-041), the
  vehicle catalog (`vehicles.json`, served at `/v1/vehicles`), browser test page
  with a map (vendored Leaflet and MapLibre GL, vector tiles from our own tile server)
- `infra/` — GraphHopper 11, two profiles in one whole-US graph (`motorcycle` for the curvy rides,
  `direct` for "just get me there"; ADR-031), docker-compose, Caddy site block, setup + smoke tests
- `demo/`, `tools/` — a hardwired demo ride, the script that routes it, `calibrate_ride.py`, which
  fits the ride-time and energy models against a logged GPX and the bike's own logs (including the
  BMS clock's offset from the GPS, which is not zero and is not recorded anywhere),
  `errand_ride.py`, which measures how much of a ride's curvy road survives having errands in it, and
  `arch_diagram.py`, which regenerates the architecture diagram in `docs/img/`
  (authored at 1024 px wide, the width WordPress serves; publish the `@2x` file)
- `ios/AppStore/screenshots/` — App Store screenshots: 6.9" (1320×2868), 6.5" (1284×2778), 13" iPad
  (2064×2752), Mac (2880×1800); `upload/` holds the opaque JPEGs ASC takes. `make -C ios
  screenshots-jpeg` converts the captures (6.5" is padded down from the 6.9" ones, never stretched);
  `make -C ios screenshots-upload` pushes every size to App Store Connect in filename order
- `ios/` — the SwiftUI app: a garage of bikes you can type your own numbers into — battery, charge
  rate, plugs, adapters, and consumption either as Wh per mile or as the range you actually get —
  one-tap demo rides on famous roads (ADR-043), "find a charger" when the battery is low (chargers ranked by the share
  of the pack needed to reach each, not by distance), errands on the way — up to six reorderable
  stops that Apple Maps is actually told to stop at (ADR-047), out and back to a place you name with
  a different way home (ADR-048), pause a ride mid-route and carry on
  with the rest after a charging detour, saved rides (star rating, notes, when you last
  rode it — kept on the device), place search showing each match's town, postcode and distance from the
  start, GPX export carrying the whole route and the charge stops in one file (verified against a
  Beeline Moto II on iPhone and Mac: a 97-mile loop imported within 0.1 mi of the plan), named for
  the ride and, on the Mac, saveable to a folder of your choosing (ADR-049), an About panel with the build
  stamp (date and commit) for bug reports
- `sync.md` — cross-platform parity matrix with the Android client, and the shared notes each side
  owes the other (`android-port-brief.md` beside it is the retired pre-port scoping doc, kept as
  history)
- `ios/tools/asc-release-prep.rb` (`make -C ios release-prep`) — fills the App Store Connect fields
  that gate a 1.0 submission: review contact details, the answerable age-rating questions, secondary
  category, which build the 1.0 records point at, the version string. Dry run unless `APPLY=1`, and
  idempotent, because it edits a live listing. App Privacy stays manual (not in the v1 API at all),
  and so does pressing Submit
- `marketing/` — print-ready collateral: a 4x6in dealer-counter card carrying the TestFlight QR and,
  beside it, the requirements a rider needs before the link is any use (iOS 18.4, Apple's TestFlight
  app), because whoever scans it is standing in a shop with nobody to ask
- `docs/` — roadmap, decisions (ADR-001..055, including what the charging research found and what it
  rules out), API contract, `calibration.md` (what the time and energy constants are still
  estimates of, and what two logged rides measured them at — between them they condemned the
  straight-line consumption curve, which ADR-054 replaced with aerodynamic drag), `privacy-label.md` (the App
  Store and Play privacy answers, derived from the code rather than the marketing), and `GTM.md`:
  how this gets from an internal TestFlight build to riders, written the day a Zero dealer asked
  for it
- `CLAUDE.md` — orientation for agents and future me: architecture, conventions, gotchas
