# Changelog

User-facing notes; `make testflight-notes` copies the `## [X.Y.Z]` section for the current
`MARKETING_VERSION` into TestFlight's What to Test (markdown is stripped). Write bullets for riders.

## [Unreleased]

## [0.9.0]

Serpentine plans motorcycle rides worth riding — plenty of corners, moderate speed limits, light
traffic — rather than the quickest way there. If you ride electric it plans the charge stops too.
When you're ready, it hands the route to Apple Maps for voice navigation.

This is the first public beta. Everything below works; please tell me what doesn't.

**Three things to try first**

- **Ride a famous road.** Under Start, with no setup and nothing to type: the Tail of the Dragon,
  the Million Dollar Highway, the Beartooth and five more. Two taps from opening the app to a real
  planned ride, built exactly the way your own rides are.

- **Plan a loop.** Say how long you've got — an afternoon, two hours — or set a distance instead,
  and it finds a route that leaves from where you are and brings you back the interesting way.
  Don't like it? "Another one" gives you a different ride.

- **Ride somewhere and back.** Name a place and it finds the good roads out and a genuinely
  different way home, instead of sending you down the same road twice. Where there's more than one
  good way there, "Another" shows you the next one.

**Also in here**

- Stops on the way — pharmacy, ATM, lunch — routed in the order you choose, and Apple Maps is
  actually told to stop at each one.
- Charge planning for electric bikes, with a garage you can correct: battery, charger speed, plugs,
  and your own measured consumption if you have it. The 2020–22 Zero SR/S ZF14.4 is its own entry,
  because it is a genuinely different bike from today's SR/S.
- Find a charger when you are low, ranked by how much of the pack it costs to reach each one.
- Pause a ride, take a detour, carry on with the rest.
- Save a ride, rate it, note what it was like, see when you last rode it.
- Going somewhere specific? The twistiness control now picks between real alternative routes, so
  turning it up genuinely spends time on better roads rather than nudging the same one.
- Hand off to Apple Maps for voice navigation, or to Google Maps if that's where you live.
- Send the route to a Beeline or any GPS as GPX. On the Mac, Save GPX to a folder.
- Runs on iPhone, iPad and Mac.

**What it costs, and what it keeps**

Nothing — no subscription, no account, no ads, and none of those are coming. The app talks to one
server, which is a Mac in my house, and to nothing else. No analytics, no ad network, no crash
reporter, no third-party SDKs. Routes are held in memory for a day and never written to disk, and
your saved rides never leave your phone. If you end up liking it there is a Buy Me a Coffee link on
the website, and that is the entire ask.

**Please read this part**

The range and charging numbers come from a model, and they are deliberately cautious. Only two
rides have been measured against real battery data so far, and the roads this app likes best —
quiet, twisty and rural — are the ones measured least. **Treat it as a planning tool, not a range
guarantee.** Leave yourself margin.

Wrong turns, bad routes, a stop that was not there, or a number that did not match what your bike
actually did: the Feedback button in TestFlight reaches me directly, and a number that was wrong is
the single most useful thing you can send.
