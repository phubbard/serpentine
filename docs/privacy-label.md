# App Privacy label — the answers, and why they are those answers

**Status: ready to enter. Not yet entered** (2026-12-07).

This is the App Store **App Privacy** label (ASC → the app → App Privacy) and the Play **Data
safety** form, derived from what the code actually does rather than from what the marketing says.
It lives in the repo for three reasons: the answers must be checkable against the code by whoever
reads them next, the same facts drive both stores, and **a published label is a promise** — the
same kind the Caddy logging incident broke in September, and the one place in this project where
being wrong is a compliance problem rather than a bug.

**It has to be filled in by hand, in a browser.** The App Store Connect API has no App Privacy
resource — verified 2026-12-07 against a valid token: `appDataUsages`, `appDataUsageCategories`
and `appDataUsagesPublishState` all 404 as non-existent paths, not as permission errors. There is
nothing to automate and no key that would help. Apple does allow the answers to be changed at any
time without an app update, which is the only reason this is cheap to get slightly wrong — but see
the maintenance rule at the bottom.

---

## 1. The facts it has to be true to

Established by reading the code on 2026-12-07, at `e12f6e6` / server `142-0f91d29`.

**What leaves the device, and to where:**

| What | To | On which call |
|---|---|---|
| Coordinates — start, end, `via`, `stops`, `turnaround` | `serpentine.phfactor.net` | `/v1/plan`, `/v1/reach` |
| Ride brief — distance or time budget, twistiness, direction | same | `/v1/plan` |
| Vehicle — catalogue id, or a custom bike's capacity, consumption and charge rate; state of charge | same | `/v1/plan` (when charging is on), `/v1/reach` |
| `X-Serpentine-Platform`, `-Build`, `-Version`, `-Install` | same | `/v1/plan`, `/v1/reach` only |
| A plan id, in the path | same | `/v1/plan/<id>.gpx` |
| A typed place-search query | **Apple**, via `MKLocalSearch` | never reaches our server |
| Map tile requests | **Apple**, via MapKit | never reaches our server |

Coordinates are **not** rounded before sending on `/v1/plan`, so this is precise location.
(`/v1/reach`'s *cache key* rounds to ~100 m, but the request carries the real position.)

**What the server keeps:**

- **The plan, for 24 hours, in memory** (`planCacheTTL`, `server/main.go`). Keyed on a hash of the
  request; the value is the whole route, so this is retained location data. Nothing on disk. Lost
  on restart.
- **Hourly counters, on disk** (`~/serpentine-api/stats.db`). Aggregate only — the table is keyed
  on the truncated hour and every other column is an integer count. No per-request rows, no
  coordinates, no identifiers. The install id never reaches it, by design (ADR-053).
- **The install id as a per-process salted hash, in memory**, as a rate-limit bucket key. The salt
  is fresh per process, so the key means nothing outside the run and the raw id is never stored.
- **Caddy access log, 30 days** (`infra/caddy/serpentine.caddyfile`): IP masked to /16 (v4) and
  /32 (v6), headers dropped, `remote_port` dropped. Request bodies are never logged, by Caddy or
  by serpentine-api — so coordinates are not in the log. serpentine-api's own log line records the
  mode and the distance in km, nothing locational.
- **Nothing else.** No analytics, no crash reporter, no ad network, no third-party SDK of any kind
  (CLAUDE.md principle 1). Saved rides, ratings, notes and last-ridden dates are local files under
  Application Support and are never transmitted.

---

## 2. App Store — the answers, in the order ASC asks them

**Does your app collect any data? → Yes.** (It would be nice to answer No. The 24-hour plan cache
is why we cannot: see §3.)

Two data types, and only two.

### Location → Precise Location

| Question | Answer |
|---|---|
| Used for tracking? | **No** |
| Linked to the user's identity? | **No** |
| Purposes | **App Functionality** only |

Nothing else — not Analytics, not Product Personalization, not Developer's Advertising.

### Identifiers → User ID

| Question | Answer |
|---|---|
| Used for tracking? | **No** |
| Linked to the user's identity? | **No** |
| Purposes | **App Functionality** only |

That is ADR-053's install id. See §3 for why it is filed under *User ID* and not *Device ID*.

### Everything else: No

Contact Info, Health & Fitness, Financial Info, Contacts, User Content, Browsing History,
**Search History**, Usage Data, Diagnostics, Purchases, Sensitive Info, Other Data — all **not
collected**. There is no account, no payment code (ADR-044), no analytics and no crash SDK.

### Tracking

**The app does no tracking** and must never ask for ATT permission. Nothing is linked with
third-party data, nothing goes to a data broker, there is no advertising identifier and no ad
network. `NSUserTrackingUsageDescription` must stay absent from Info.plist.

---

## 3. The three calls that required judgment

Recorded because the next person to read the label will wonder, and because if any of these is
wrong it is wrong in a way that matters.

**1. Precise Location is declared as collected, because of our own 24-hour cache.** Apple's
definition of "collect" is transmitting data off the device in a way that lets you access it *for
longer than necessary to service the request in real time*. A plan sits in server memory for up to
24 hours and the plan contains the route, so the start point is retained well past real time.
Without that cache the honest answer would be No. **This is the single technical fact standing
between the app and a "Data Not Collected" label**, which is worth knowing before anyone shortens
the TTL for unrelated reasons — and worth not pretending about, since the cache is good for riders
and for the server's cost.

**2. The install id is *User ID*, not *Device ID*.** Apple defines Device ID as a *device-level*
id — the advertising identifier or similar. The install id is deliberately not device-level: it is
a v4 UUID the app invents, stored in `UserDefaults`, which iOS clears on delete, so reinstalling
makes a new one and it is shared with nothing else on the phone. Apple's *User ID* definition
covers an "assigned user ID … that can be used to identify a particular user or account", which is
what this is in effect, there being one install per rider. If Apple's review ever disagrees, the
correction is a dropdown and the substance is unchanged.

**3. Search History is not declared, because the query never reaches us.** Place search is
`MKLocalSearch` — the typed string goes to Apple and is answered by Apple. Apple's own guidance is
that a developer is not responsible for disclosing data **Apple** collects, but must declare data
the app collects *through* an Apple framework. We collect none of it: no query is logged, stored
or forwarded, and the only thing that reaches our server is the coordinate the rider then picks,
which is already declared under Location. Map tiles are the same story.

**Not declared, and deliberately: the bike.** Capacity, consumption, charge rate and state of
charge are transmitted and sit in the plan cache, but Apple has no category for equipment
telemetry and these describe a motorcycle, not a person. "Other Data" was considered and rejected.
If Paul would rather over-declare, "Other Data → App Functionality, not linked, no tracking" is
the entry; it costs one more row on the public label and nothing else.

---

## 4. One residual worth fixing, separately

The Caddy log collapses `/v1/tiles/z/x/y` to `/v1/tiles` precisely because a tile path is a map
location. It does **not** collapse `/v1/plan/<id>.gpx`, so a GPX download leaves a plan id in the
30-day log. The id is a hash and reveals nothing by itself — but for the 24 hours the plan is
cached it is a pointer to a route, sitting next to a /16-masked address. After 24 hours it points
at nothing.

This changes no answer above (Location is already declared) and nobody is harmed by it today, with
traffic at nil. It is still inconsistent with the reasoning that produced the tile rule, and the
fix is one line of the same shape:

```
request>uri regexp ^/v1/plan/.*\.gpx$ /v1/plan.gpx
```

**Do not apply it to the repo file alone.** The Pi's `/etc/caddy/Caddyfile` and
`infra/caddy/serpentine.caddyfile` must stay identical and be verified from a live request —
repo-only drift is exactly what made "deployed and verified 2026-09-18" false for two weeks.

---

## 5. Play Data safety — the same facts, a different form

Mostly identical, with one real divergence: **Android is "one host plus Google's map and place
search"** (CLAUDE.md principle 1). The Maps and Places SDKs report on their own account, so the
Android form cannot claim what the Apple one can, and `server/web/privacy.html` already carries a
blunter Android paragraph for that reason.

- **Location → Approximate + Precise**: collected, not shared, App functionality. Required.
- **App activity / Other actions** or the install id as an identifier: declare ADR-053's install id
  under the identifier wording Play offers; purpose **App functionality / Fraud prevention**.
- **Encrypted in transit: Yes.** HTTPS only, one host.
- **Can users request deletion?** There is nothing to delete that outlives the request — the
  honest answer is that no data is retained in a form tied to a person. Say so plainly rather than
  claiming a deletion flow that does not exist.
- **Google's SDKs**: whatever the Maps/Places SDK terms require Paul to declare. Derive that from
  Google's documentation, not from this file.

---

## 6. Maintenance rule

The label is only cheap to change while nobody has relied on it. Revisit it whenever any of these
moves, and treat a change here as part of the same commit, the way a screenshot ships with its
feature:

- a new field in a `/v1/plan` or `/v1/reach` request
- anything written to disk on the server that was previously in memory
- `planCacheTTL`, in either direction
- any new third-party anything on either client
- the install id gaining a second use, or anything beginning to count installs

The last one is the one to watch. ADR-053 says nothing counts distinct installs and nothing may
start to; the day that stops being true, this label is wrong and so is `privacy.html`.
