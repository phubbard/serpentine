# Serpentine routing POC — in-house setup

Runs GraphHopper 11 with a custom motorcycle profile on **axiom** (M4 Max, 128 GB), fronted by the
existing Caddy on **webserver** (Pi 5). Nothing new opens on the UCG-Max.

## 1. On axiom

```sh
mkdir -p /Volumes/2TBSSD/serpentine/data/custom_models
cd /Volumes/2TBSSD/serpentine

# OSM extract (~3.2 GB). Re-download every few months for fresh data.
curl -L -o data/us-west-latest.osm.pbf https://download.geofabrik.de/north-america/us-west-latest.osm.pbf

# Config + profile from this repo
cp ~/code/claude-cowork/serpentine/infra/docker-compose.yml .
cp ~/code/claude-cowork/serpentine/infra/graphhopper/config.yml data/
cp ~/code/claude-cowork/serpentine/infra/graphhopper/custom_models/serpentine.json data/custom_models/

# Docker Desktop > Settings > Resources > Memory >= 24 GB (default 7.57 GB OOM-kills the import), then:
docker compose up -d
docker compose logs -f     # first run: import + urban density + LM prep, expect 30-60 min
```

Import is done when the log shows `Started server` / `Started application@...` (measured
2026-09-18: pass1 47 s, pass2 10 min, urban density 4.5 min, LM ~5 min — **~25 min total**). After
that `docker compose restart` loads `data/graph-cache/` from the SSD in seconds — *unless* the profile
changed (see gotchas).

If you'd rather not run Docker Desktop on a headless box: `brew install openjdk@21`, download
`graphhopper-web-11.0.jar` from the GitHub release, and run
`java -Xmx14g -jar graphhopper-web-11.0.jar server data/config.yml` from the same directory.
Same config, no VM memory ceiling to fight.

## 2. Smoke tests (from anywhere on the LAN)

```sh
# alive?
curl -s http://axiom:8989/health
curl -s http://axiom:8989/info | jq '.profiles, .encoded_values | keys'

# A->B, curvy: Julian to Ramona
curl -s -X POST http://axiom:8989/route -H 'Content-Type: application/json' -d '{
  "profile": "motorcycle",
  "points": [[-116.6019, 33.0786], [-116.8681, 33.0417]],
  "points_encoded": false,
  "instructions": true,
  "details": ["road_class", "max_speed", "curvature", "urban_density", "surface"]
}' | jq '.paths[0] | {distance, time, instructions: (.instructions | length)}'

# 150 km loop from Ramona, seeded so it's reproducible. POST uses "headings" (plural); "heading"
# is silently ignored. Downtown SD is a bad loop start: ocean west, Mexico (not in the extract) south,
# so headings 90-180 fail with "Could not find a valid point after 3 tries". Ramona heading 0 fails
# for most seeds too (vertex lands in roadless backcountry). Failures return in ~20 ms.
curl -s -X POST http://axiom:8989/route -H 'Content-Type: application/json' -d '{
  "profile": "motorcycle",
  "points": [[-116.868, 33.042]],
  "algorithm": "round_trip",
  "round_trip.distance": 150000,
  "round_trip.seed": 7,
  "headings": [90],
  "points_encoded": false
}' | jq '.paths[0] | {distance, time}'

# Same, but tighten the model per-request (LM mode allows multiply_by <= 1 only)
curl -s -X POST http://axiom:8989/route -H 'Content-Type: application/json' -d '{
  "profile": "motorcycle",
  "points": [[-116.6019, 33.0786], [-116.8681, 33.0417]],
  "custom_model": { "priority": [ { "if": "curvature >= 0.96", "multiply_by": "0.2" } ] }
}' | jq '.paths[0].distance'
```

Visual tuning: open `http://axiom:8989/maps/` in a browser, pick the `motorcycle` profile, expand
**Custom Model**, paste edits, drag points around. The box is a *per-request* model layered on top of
`serpentine.json`, and in LM mode it may only tighten (`multiply_by` ≤ 1). Keep the winning rules as a
per-request model (serpentine-api will send it); **do not** edit `serpentine.json` to tune — that
forces a full re-import (ADR-009).

## 3. Expose it (Pi 5 / Caddy)

Live since 2026-09-18 at `https://serpentine.phfactor.net`, no auth by decision. The block in
`caddy/serpentine.caddyfile` is the source of truth: it allowlists `/route /info /health /nearest` so
the `/maps` UI and the expensive `/spt` / `/isochrone` endpoints stay LAN-only. After editing it,
paste into `/etc/caddy/Caddyfile` on webserver and `sudo systemctl reload caddy`. Check:
`curl -s -o /dev/null -w '%{http_code}' https://serpentine.phfactor.net/maps/` should be 404.

The block also answers `/v1/tiles/` itself, from the tile server on the Pi (ADR-046), so that one
path never reaches axiom. Gotchas from putting it there (2026-11-16):

- **Replace the block, do not hand-paste, and validate a candidate before it goes live.** Copy
  `/etc/caddy/Caddyfile` to a temp directory with the new block spliced in, run
  `sudo -u caddy caddy validate --config <copy> --adapter caddyfile`, and only then move it into
  place and reload. A rejected candidate cost nothing; a rejected live file takes 443 down.
- **Validate as the `caddy` user, never with plain `sudo`.** As root, validation creates any log
  file the config names that does not exist yet, owned by root; the service then cannot open it
  and the reload fails.
- **A matcher's arguments split on whitespace.** `path_regexp` with a literal space inside a
  character class is cut in two and the second half fails to compile. Write `\x20`.
- **A launchd agent on axiom cannot connect to other LAN machines** (macOS Local Network
  privacy). Symptom: the service's outbound request fails in a couple of milliseconds with "no
  route to host" while the same binary run from an SSH shell works. Daemons, root and
  terminal-launched processes are exempt; an unsigned binary would need re-approving in System
  Settings after every build. This is why the tile path is served on the Pi and not relayed by
  serpentine-api.
- **`make deploy` reported "service did not come back up" on a deploy that worked** (2026-12-07).
  The liveness pre-check ran `pgrep` in the same breath as `launchctl bootstrap` and lost the race
  with the exec: `launchctl print` showed `state = running`, `/v1/health` served the new version
  stamp, and the process was ten seconds old. The target already had a patient ten-second health
  check two lines further down — the flaky pre-check was aborting before the good check ever ran.
  It now polls for five seconds like everything else. **Before re-running a deploy that reports
  failure, check `/v1/health`'s version stamp**: a redeploy of an already-live binary is another
  bootout, and that is the window ADR-030's retry loop exists for.
- After any change, compare the deployed block with the repo file byte for byte and check a live
  request for each path shape, including the ones that must 404.

## 4. What's deliberately not here yet

- Charger stops (NREL `nearby-route` on the returned polyline) — client side, next step.
- Out-and-back with a different return road — needs an `avoid_edges`-style penalty on the outbound
  path; GraphHopper OSS doesn't expose that directly, so it's either two routes with a per-request
  custom model penalising the first leg's area, or a small server-side patch.
- Real traffic. `urban_density` is the stand-in — and as of ADR-045 it is a stand-in that is
  actually used: serpentine-api costs every at-grade kilometre for signals and junctions at a rate
  keyed on `urban_density` × `road_class`, because the engine's own time is free-flow.
- Apple Maps handoff URL builder — trivial, belongs in the app.

## Gotchas (each cost real time)

- **`turn_costs` is not a traffic-signal model, whatever the name suggests.** Checked against
  GraphHopper's docs and forum, 2026-11-06, before spending an hour of re-import on it. Enabling it
  does exactly two things: OSM turn *restrictions* are respected, and u-turns are either forbidden or
  cost `u_turn_costs`. A maintainer's words: it "does not necessarily produce more realistic travel
  times (except the fact that the routes no longer involve forbidden turns)". There is no finite
  per-turn penalty exposed and no signal delay anywhere in the engine — so it fixes nothing about the
  optimistic times that ADR-045 exists to correct. It also isn't free: it's part of the profile, which
  GraphHopper hashes into the graph (ADR-009), so switching it on is a **full 63-minute re-import**,
  and it makes both preparation and queries slower.
  It is still worth doing one day, for the reason the name doesn't advertise: without it a route may
  contain an illegal turn, and Apple Maps then silently re-routes around it, which quietly breaks the
  handoff. Bundle it into the next re-import for *that*, not for timing.

- **Docker Desktop VM memory.** Default cap was 7.57 GB; the container sat at 92 % and would have
  been OOM-killed mid-import. Settings > Resources > Memory ≥ 24 GB, Apply & Restart, then
  `rm -rf data/graph-cache` before re-running — a partial import is not trustworthy.
- **`motorcycle.json` is a reserved name.** GraphHopper ships a built-in custom model with that
  name and exits with `Custom model file name 'motorcycle.json' is already used for built-in
  profiles`. Ours is `serpentine.json`; the API profile is still called `motorcycle`.
- **Corrupt SRTM tiles after an interrupted run.** Symptom: `Could not parse OSM file` caused by
  `Unexpected end of ZLIB input stream` on `/data/elevation/demNNNNNN`. GraphHopper caches tiles
  from `srtm.kurviger.de` without checksumming, so a killed download poisons every later start.
  `rm -rf data/elevation data/graph-cache` and restart. If a *different* tile fails next time,
  delete just that file.
- **`graph.dataaccess.default_type: RAM` never writes the graph.** It stays in the JVM only;
  `data/graph-cache/` is never created and every restart re-imports. Use `RAM_STORE` (GraphHopper's
  default: in memory, flushed to disk). Check with `du -sh data/graph-cache` after an import.
- **Any profile change = full re-import.** GraphHopper 11 stores `name|hash` for every profile in the
  graph, the hash covers the custom model contents, and a mismatch aborts startup with `Profiles do
  not match … delete /data/graph-cache`. `preparation_profile` does not avoid this. Tune per request.
- **Round-trip loops: `headings`, not `heading`,** in POST bodies. With the wrong key every heading
  gives the same result. Loops overshoot the requested distance by 10–130 % (150 km asked → 163–349 km)
  and GraphHopper snaps its triangle vertices to any drivable edge, tracks included (seed 1 from SD
  ran ~20 km of Marron Valley Road on the border). The weighting can't fix that; serpentine-api must
  generate several seed × heading candidates and score them on the returned `details`.
- **Timing reference (M4 Max, 16 vCPU to Docker):** pass1 47 s, pass2 10 min (~200 SRTM tiles),
  urban density 4.5 min, LM ~5 min: ~25 min. Loops 35–200 ms, A→B < 100 ms.

## Memory budget on axiom

`-Xmx14g` is generous for US-West; expect ~8-10 GB resident once serving. With gpt-oss-120b loaded at
128k context (~71 GB) there's still ~40 GB headroom. Lower to `-Xmx10g` if you want more room for models.
