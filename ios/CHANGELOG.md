# Changelog

User-facing notes; `make testflight-notes` copies the `## [X.Y.Z]` section for the current
`MARKETING_VERSION` into TestFlight's What to Test (markdown is stripped). Write bullets for riders.

## [Unreleased]

## [0.9.0]

- **Share GPX is easier to hit.** The share button, the Mac's save button and the "sending it to a
  Beeline?" link were stacked two points apart, so reaching for Share GPX often opened the help page
  instead. Share is now the full-width button, help is a **?** beside it, and on the Mac the save
  button has a row of its own.

- **"Use my location" no longer sticks on "Finding you…" on the Mac.** It would ask permission and
  then sit there for good, because a Mac's fix is usually coarser than the app was willing to
  accept and it had no way to say so. A coarse start is now used — it picks the same roads — and if
  nothing arrives within fifteen seconds it says it couldn't find you rather than spinning.

- **On the Mac, a ride can now be saved to a folder.** Share GPX was the only way out, and on macOS
  the share sheet has no "Save to Files" — so there was no way to hand the file to a desktop app
  like Beeline's. There's now a **Save GPX to a folder…** button beside it. Files are named for the
  ride too ("93 mi loop from Clairemont"), rather than a long number, so you can find them again.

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
