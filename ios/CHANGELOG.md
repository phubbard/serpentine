# Changelog

User-facing notes; `make testflight-notes` copies the `## [X.Y.Z]` section for the current
`MARKETING_VERSION` into TestFlight's What to Test (markdown is stripped). Write bullets for riders.

## [Unreleased]

## [0.1.0]

- **"Julian and back."** Out and back now takes a destination: tap **Ride somewhere and back**,
  search for where you're going, and Serpentine finds the good roads out there and brings you home
  a different way — avoiding the roads you've just ridden wherever there's another road to use. The
  place sets how long the ride is, so the distance slider steps out of the way. Leave the
  destination off and it still picks a turnaround for you from a distance or a time.

  Worth knowing: planning this as "Go somewhere" with a stop at the far end gives you two separate
  trips down the same best road. From San Diego to Julian that's about forty miles ridden twice.
  This mode is the one that knows where you've been.

- Errands, without a second app. On "Go somewhere" there's now a **Stops on the way** list: add the
  pharmacy, the ATM, the school, and Serpentine routes through them in the order you set — drag to
  reorder, because which order is right is your call and the cold shopping goes last. "Finish where
  I started" saves you searching for your own address. Charging is planned around the stops, and the
  GPX carries them so a Beeline counts them down.

  The part that matters is that **Apple Maps is now told to stop at each one.** Until this build a
  route through a pharmacy handed Apple two road names and nothing else, so it would have ridden you
  straight past the shop. Up to six stops.

- Riding a 2020–22 Zero SR/S? It's in the garage now as **Zero SR/S ZF14.4 Premium** — a different
  bike from today's SR/S: 12.2 kWh of usable battery against 15.1, and the Premium's 6 kW charger.
  On a 132-mile loop from 90% that's two charge stops and over three hours plugged in, where the
  newer bike wants one stop and ninety minutes. Pick yours under Garage, and correct the numbers
  there if you've measured your own.

- Search results carry the postcode now — "Rancho Palos Verdes, CA 90275" — which is often the only
  thing telling two same-named places apart. And with location switched off, distances are measured
  from the start you already picked instead of coming up blank.

- New here, or just want to see what it does? Tap **Ride a famous road** under Start. It plans the
  Tail of the Dragon, the Million Dollar Highway, the Beartooth Highway and five more, with no
  location and nothing to fill in — two taps from opening the app to a real planned ride. They're
  planned exactly like your own rides, so what you see is the real thing, and the ride starts where
  the road does rather than where you are.

- Sending a ride to a Beeline or a GPS is one button again. Share GPX now hands over a single file
  holding the whole route and your charge stops, and the device asks what to do with it — say
  **Turn-by-turn**. Tap "Sending it to a Beeline or GPS?" under the button if you want the rest.

  The three-way picker is gone, and good riddance: tested against a real Beeline, sharing only the
  charge stops turned a 44-mile curvy loop into 28 miles at 84% freeway, because three points isn't
  a route and the device fills in the rest. The full file came back within a tenth of a mile of the
  ride we planned. Your charge stops still arrive as waypoints it counts down.

- Stopped part-way? Tap pause on a ride and Serpentine remembers the part you haven't ridden. Go and
  charge — or eat, or go home and come back tomorrow — then "Carry on with this ride" appears at the
  top of the plan screen. It picks up from wherever you are then, not from the spot you stopped at,
  so the miles you rode to reach a charger aren't ridden a second time. The rest follows the roads of
  the ride you were on.

  On a loop the start and the finish are the same place, so pausing right next to either leaves
  Serpentine guessing. It shows you how it split the ride — tap "Not right" if it got it wrong.

