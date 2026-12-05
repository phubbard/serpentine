# Serpentine — Android port brief (retired 2026-12-05)

**This document is history. Don't plan from it.** It was the scoping doc written on 2026-10-05, the
day before the Android client started, and it did its job: the port exists, phases 0–3 are done, and
every question it left open has been answered. Keeping it current would mean maintaining a second,
worse copy of two documents that now say it better.

**If you are the Android instance, read these instead:**

- [`~/code/serpentine-android/CLAUDE.md`](../../serpentine-android/CLAUDE.md) — the Android client's
  own principles, layout, build, wire-format traps, emulator loop and scar tissue. **Start here.**
- [`docs/API.md`](docs/API.md) — the server contract. The real spec for both clients.
- [`sync.md`](sync.md) — the parity matrix. A feature isn't done until its row says so.
- [`CLAUDE.md`](CLAUDE.md) — the product's principles and the shared scar tissue.
- [`docs/DECISIONS.md`](docs/DECISIONS.md) — the ADR log.

## What it got right, and where that lives now

The framing was the valuable part and it held: **this is a client port, not an app port.** Curvy
routing, loop generation and scoring, the energy model, charge-stop selection, charger reliability,
the handoff URLs and GPX all live in `serpentine-api` and are platform-agnostic. The Android client
is a second client against a stable HTTP contract — roughly `ios/Serpentine/Views/` and
`ios/Serpentine/Model/` — and anything that isn't presentation is a server change, made once, serving
both clients. That is now principle 2 of the Android repo's own CLAUDE.md.

Its nine "known gotchas" were all either absorbed or overtaken:

| Gotcha | Where it lives now |
|---|---|
| `[lon, lat]` on the wire, `lat,lon` in Maps URLs | sync.md "Shared data model"; Android CLAUDE.md "Wire format" |
| The navigation handoff is the real risk | **Measured, not reasoned about** — Android CLAUDE.md scar tissue, and the Δ note in sync.md. Nine waypoints, `dir_action=navigate`, no origin, `avoid` set by what the route uses |
| `charging` needs `"enabled": true` | sync.md "Shared data model"; Android CLAUDE.md "Wire format" (`encodeDefaults`) |
| `soc_min_arrival` is 0.15 and the check is `>=` | sync.md "Shared data model" |
| Saved rides store the answer, not the request (ADR-033) | sync.md "Keeping rides" |
| Rate limits are real; handle 429 and `Retry-After` | sync.md "Server (shared)" |
| Attribution is a licence condition, not a nicety (ADR-032) | sync.md "Shell" |
| Play Data safety must say "no data collected" | **Superseded.** Choosing Google's Maps and Places SDKs made that answer untrue; `docs/play/data-safety.md` in the Android repo carries the honest one |
| Charging estimates are cautious and unvalidated | Android CLAUDE.md principle 5. Still true, and still the gate on shipping to riders |

Two smaller things worth keeping, now folded into the Android repo's CLAUDE.md rather than left here:
**no HTTP disk cache** — nothing about a planned ride should touch disk except what the rider
explicitly saved — and **coarse location is not enough**, because the reach radius is meaningless
without a real fix.

## What it got wrong

Its central open question — *"do not pick a map stack on day one, ask Paul"* — was right to ask and
is long since answered. Paul chose the **Google Maps SDK and Places SDK** on 2026-10-05, the same day.
The consequences were larger than the brief anticipated and are recorded in sync.md's Resolved
section: `server/web/privacy.html` carries an Android paragraph blunter than the Apple one, Play's
Data safety form can no longer claim no collection, and Places text search is billed per request, so
the key needs a daily quota cap. Everything else in principle 1 survived intact — no analytics, no
crash SDK, no ad network, no font CDN, and location stays the platform `LocationManager` rather than
Google's fused-location SDK.

Its stack table was half right. Compose, Material 3, Hilt and kotlinx.serialization are what
shipped; **Retrofit and Room are not** — the client uses OkHttp directly and plain files, which is
the house stdlib-over-dependencies rule applied properly. It also sketched a project layout that no
longer matches: `model/` is deliberately free of Android imports so its tests run on the JVM in a
second, which is the single most useful thing to know about the codebase and is not in the sketch.
Read the layout in the Android repo.
