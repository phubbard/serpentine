# Go to market

Written 2026-12-04, the day three people at the Zero dealer asked for the app and asked to share it
with customers. That is the first pull from outside this house, and it changes the ordering of work
that `docs/ROADMAP.md` has carried since October. This file is the plan; the roadmap stays the
engineering queue and `docs/DECISIONS.md` stays the record of why.

**The headline: a public TestFlight link is the dealer channel, and it is three or four evenings of
work away. The App Store is not, and should not be rushed, because the charge model has met a real
bike exactly once.**

---

## 1. What actually happened, and what it is evidence of

Three people at a dealer wanted the app and wanted to hand it to customers. Read it carefully:

- **It is real demand, from the right people.** Not riders Paul recruited — staff who sell these
  bikes and field the question the app answers ("where can I actually ride this?"). Dealer staff are
  a channel, not a user segment: each one talks to every customer who walks in.
- **It settles the audience question** that has been open since October (`sync.md` open question 5).
  The app is "Serpentine EV", the server refuses any vehicle that isn't electric, and both existing
  testers ride petrol bikes — which had made EV-first look like a constraint to apologise for. At a
  Zero dealer it is the entire reason the app is interesting. **Decide EV-first, write the ADR, and
  stop carrying it as an open question.**
- **It is three people, once.** It is not a market test, and nothing here says a customer who
  installs it will use it twice. Treat it as permission to build the channel, not as validation of
  retention.

**The uncomfortable part.** If a dealer hands the app to a customer, the dealer's credibility is
attached to the charge plan. Today's energy model has been compared against one bike on one
42.6 km ride, in Eco, in traffic (ADR-045 addendum) — and the 76.6 Wh/km highway figure, the one that
decides "can I get to Julian and back", **has never been tested at all**. A stranded customer is the
dealer's problem before it is ours. This raises the priority of the calibration rides; it does not
lower the bar for shipping.

---

## 2. The shape of the plan

Four workstreams, in dependency order, not in parallel:

| # | Workstream | Blocked on | Who |
|---|---|---|---|
| A | Buy Me a Coffee live | Paul claiming the handle | Paul (15 min), then me |
| B | Public TestFlight beta | A few evenings of ASC paperwork + screenshots | Me, with Paul's ASC clicks |
| C | Calibration rides | Weather and a free Sunday | Paul rides, I fit |
| D | Android to parity | One unresolved design decision | Android session |

**A and B are independent of C.** Beta framing is honest about an uncalibrated model in a way an App
Store listing is not — so the beta ships first and the rides happen alongside it.
**GA is gated on C.** Android (D) is a second channel and should not hold up the first.

---

## 3. Workstream A — Buy Me a Coffee

**Status:** blocked, and has been since 2026-10-27. `buymeacoffee.com/phfactor` is unclaimed, so
`about.html`, `support.html` and `privacy.html` all say a donation page is coming rather than link a
404 (ADR-044).

**This one is Paul's, not mine** — I don't create accounts or sign up to services on your behalf.

1. Claim `buymeacoffee.com/phfactor`. If the handle is taken by the time you get there, pick the
   fallback and tell me what it is; nothing in the code assumes the string.
2. Tell me the URL. I change three sentences across the three pages, flip the privacy policy's Money
   section out of the future tense, and `make -C server deploy`. Fifteen minutes.

**Keep it a plain off-site link, not a widget.** A Buy Me a Coffee widget is third-party JavaScript,
and it would sit on a page whose whole argument is that it loads nothing from anywhere. The link is
the only form of the ask that survives the privacy claim intact.

**Expectation setting:** donation-ware on a free niche app returns approximately nothing, and that
was priced in when ADR-044 was written. The point of having it live before the dealer channel opens
is that the one moment someone feels like paying is the moment the app just saved their afternoon,
and today that moment hits a page saying "coming soon".

---

## 4. Workstream B — the public TestFlight beta

This is the dealer channel, and the mechanics fit the use case almost exactly.

**Why a public link is the right instrument.** Apple allows up to **10,000 external testers**,
invited by email *or* by a **public link that anyone can share** — Apple's own documentation warns
that anyone can pass the link on, which is precisely the behaviour we want from dealer staff. The
link can carry a tester cap and device/OS criteria, so there is a brake if it travels further than
expected.

**What it costs to open it:**

| Step | Detail | Notes |
|---|---|---|
| ~~Decide the version number~~ | **Decided 2026-12-04: 0.9.0 for the beta, 1.0.0 for GA** (ADR-052) | Beta App Review is per marketing version, so the number you pick is the number you review under. 0.1.0 reads as "barely started" to a customer; 1.0.0 spends the number before the model is calibrated. |
| External group + public link | ASC → TestFlight | Set a tester cap. Start it low — a few hundred — and raise it; you cannot un-share a link. |
| Beta App Review | First build of the marketing version | **Required**, automatic on adding the build to the group, roughly a day. Note Apple limits builds submitted to TestFlight review per 24 h, so don't plan to iterate through it. |
| Beta description + feedback email | ASC, required for external testing | The feedback email is the only support channel the beta has. Use one you'll actually read. |
| New screenshots | `about.html` and ASC | The plan-screen shot predates ADR-047, ADR-048 and ADR-049. House rule: the screenshot ships with the feature. `-screenshotPlan` + `simctl status_bar` does this without tapping. |
| App Privacy label | Technically a GA gate | **Answers are written and derived from the code: `docs/privacy-label.md`.** Two data types only — Precise Location and the ADR-053 install id, both App Functionality, neither linked nor tracking. Browser-only: the ASC API has no App Privacy resource (verified 2026-12-07). |

**The agreements trap, since it will bite again.** Signing and uploading are gated by two *different*
Apple agreements in two *different* places, and both report themselves as something else — the
Program License Agreement as a missing distribution certificate, the Free Apps Agreement as a
missing app. Both are currently accepted (build 133 uploaded clean). External TestFlight has a third
failure of the same family: a `BETA_CONTRACT_MISSING` error on submitting for Beta App Review.
If that appears, it is an agreement, not a bug.

**The 90-day clock.** External builds expire after 90 days. Opening this channel is a standing
commitment to ship a build roughly quarterly forever, or to let the dealer's customers watch the app
die on their phones. That is the real cost of this workstream, and it is worth it, but it should be
a decision rather than a discovery.

**What to tell the dealer.** They need three things, and only three:

1. **A link they can text or show.** The public TestFlight URL.
2. **Something physical.** A card with a QR code to that link — dealer counter, rider's pocket. I can
   produce the artwork; it costs nothing to print a few dozen.
3. **An answer to "what's it cost".** Nothing. No ads, no subscription, no account, no data
   collection. For a dealer this is a much easier sentence than any paid app gives them.

Worth saying plainly on the card and in the beta description: **this is a beta, the charging numbers
are conservative estimates, and the app is a planning tool, not a range guarantee.** That sentence
protects the dealer, which is the relationship worth protecting.

---

## 5. Workstream C — calibration, the GA gate

Unchanged in substance from `docs/calibration.md`, but now with a reason to hurry.

Two rides, both already specified:

1. **The same San Diego loop, in Sport, on a Sunday morning.** The 2026-11-07 ride was Friday rush
   hour in Eco with 5.4 km of congested I-805 — three confounds that one ride cannot separate. This
   ride removes all three at once and is the single highest-value hour available.
2. **One rural twisty ride.** `arterial/rural` has never been measured, and it is the road class the
   app actually sends people down.

**And one I'd now add, because of the dealer:** a **highway run at sustained speed**. The 76.6 Wh/km
figure has never been tested, and "can I get to X and back" with a freeway leg is exactly the
question a customer in a showroom asks. It is also the number whose error strands someone.

`tools/calibrate_ride.py ride.gpx --mbb X.bin --bms Y.bin --mode sport` does the fit. Log the MBB
file, not just the GPX — a GPX cannot tell a traffic light from a parked bike, and six minutes of
parking nearly got fitted into the signal-delay rate last time.

**Still open, and Paul's to answer:** is the BMS SoC percentage against 14.4 kWh max or 12.2 nominal?
Every energy number derived from the logs depends on it.

---

## 6. Workstream D — Android to parity

**Parity is done; distribution is not.** As of 2026-12-20 every row of `sync.md` is on Android's
`main` (0.9.0, same server, same wire), including the three that were open when this section was
first written: the voice-navigation handoff (answered 2026-10-05 — Google Maps with the server's
nine-waypoint URL, measured on a device), `stops`, the named turnaround, the ADR-051 tap targets,
demo rides, and the ADR-053 client headers. Nothing has shipped to anyone: the Android column has no
✅ because ✅ means the Play internal track, and the first upload has not been made.

Sequence from here, all of it Play Console work rather than code:

1. **Internal track** — the agreed ✅ bar. `make bundle` from a committed tree, drag the AAB in, add
   the dealer staff's Google account emails as testers. No review; installs in minutes. This is the
   fastest way to get the app onto a specific person's phone.
2. **Maps key** — add the Play app-signing SHA-1 (Setup → App signing) and the upload key's to the
   key's Android restriction, or every Play-delivered build gets a blank map.
3. **Declarations** — privacy URL, Data safety (`docs/play/data-safety.md`), content rating, no ads,
   18+. Open testing is where these become mandatory and where Play reviews the listing.
4. **Open testing** — a public opt-in link anyone can use, the Play equivalent of TestFlight's
   public link. The first open-testing release goes through Play review (hours to a few days).
   Paul's Play account predates November 2023, so the "12 testers for 14 days" gate on production
   does not apply; it never applied to testing tracks.

**One GTM consequence worth deciding deliberately.** Android uses Google's Maps and Places SDKs, so
Play's Data safety form **cannot** say "no data collected" — those SDKs report IP, device model, a
pseudonymous identifier and map interactions on their own account. Privacy is the product's
distinguishing claim. Either the Android listing states that difference plainly, or the claim gets
quietly weaker on one platform while the other advertises it. **State it plainly.** An honest
asterisk is worth more than a claim a reader can catch you on.

---

## 7. Measurement, and why there is almost none

There is no analytics in the app and there never will be (CLAUDE.md principle 1). That is the
product, so it is not up for revision — but it should be said out loud that **this plan runs
substantially blind**. What exists:

- `/stats` on axiom: hourly counters, by platform header, no identity. Plans per day is the one real
  usage signal.
- TestFlight: tester count and session counts from Apple.
- Buy Me a Coffee: the only direct signal that someone valued it.
- The feedback email.

Plans-per-day crossing from "all of it is Paul testing" to a number he didn't cause is the metric
that matters. Today that number is effectively zero, so any movement is signal.

---

## 8. Sequencing

Dates are mine, not commitments, and they assume evenings rather than days.

**This week (to 2026-12-11)**
- Paul: claim the Buy Me a Coffee handle (15 min). *Unblocks everything in A.*
- Me: BMC links live across the three pages + deploy.
- Me: new screenshots from the current build, product page and ASC.
- Me: ADR deciding EV-first, closing `sync.md` open question 5.
- ~~Decide the beta version number~~ — done, 0.9.0 (ADR-052).

**Next week (to 2026-12-18)**
- Beta description, feedback email, App Privacy label (answers ready in `docs/privacy-label.md`; Paul enters them — browser-only).
- External group, public link with a low cap, first Beta App Review submission.
- Paul: calibration ride 1 (Sport, Sunday morning).

**Late December**
- Dealer kit: QR card artwork, and the one-paragraph "what it is, what it costs, what it doesn't
  promise".
- Hand the link to the dealer. *This is the GTM milestone.*
- Paul: calibration ride 2 (rural twisty) and the highway run.
- Me: refit or deliberately confirm the time and energy constants.

**January**
- Android: answer the handoff question, then Play internal.
- Watch the feedback email and `/stats`. Fix what riders actually hit.

**GA, late January at the earliest**
- Gated on: both calibration rides done and the constants settled; two to three weeks of external
  TestFlight with no stranding report; screenshots and privacy label current.
- Then App Store submission as 1.0.0.

---

## 9. App Store specifics, for when GA comes

Mostly simple, because of decisions already made:

- **No account, no login, no IAP, no payment code** (ADR-044) — so no demo account, no subscription
  disclosure, no Paid Apps Agreement. **Do not sign the Paid Apps Agreement**; it stays "New" by
  design, and signing it would mean handing over legal-entity and banking details for a free app.
- **No background location.** The app asks for when-in-use, once, to answer "start from here". This
  skips the entire background-location justification burden that catches navigation apps — Apple may
  demand a written justification, and Google Play requires a declaration form and a demo video. Worth
  saying explicitly in the App Review notes that location is one-shot and when-in-use only.
- **Purpose strings must be present and meaningful**, and the app must degrade gracefully when
  location is denied — a known rejection cause. It does: location-denied falls back to searching for
  a start, and since ADR-050 a failed fix says so instead of spinning.
- **ASO is the only discovery lever**, and "Serpentine EV" is not what anyone searches for. The
  subtitle and keyword fields do the work: *electric motorcycle*, *route planner*, *curvy roads*,
  *twisty*, *charging*, *Zero*. Worth real thought before submission, because unlike the dealer
  channel, the App Store is strangers typing words.

---

## 10. What I would not do

- **Don't delay the beta for calibration.** "Beta, estimates are conservative" is an honest frame
  that a 1.0 listing does not give you. Shipping the beta now is what gets riders onto the thing
  while the model is being fixed.
- **Don't open the external link wide on day one.** Cap it low. The link cannot be un-shared, the
  server has never served a crowd (the 16 plans/s ceiling was measured synthetically, and real
  traffic to date is nil), and nothing watches the watcher if the Pi dies.
- **Don't add analytics to measure this.** Obviously. But it will be tempting the first time a
  question comes up that `/stats` can't answer.
- **Don't broaden to petrol bikes to chase a bigger market.** The dealer pull is EV-shaped. Fuel
  stops are a real feature with a real cost, and nothing yet says anyone wants it.
- **Don't let Android hold the iOS beta.** Two channels, different clocks.
