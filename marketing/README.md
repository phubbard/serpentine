# marketing

Print-ready collateral. Not served by anything — these are files you send to a printer.

## dealer-card.html

A 4×6in card for a dealer's counter: what the app does, the TestFlight QR, and the requirements a
rider has to meet before the link is any use to them (an iPhone that has been updated to iOS 18.4,
Apple's free TestFlight app). Those requirements have to travel with the link, because the person
scanning the code is standing in a shop with no one to ask.

Print at **Actual Size** — the page size is set in the CSS, and "Fit to page" will rescale it.

The card deliberately does not promise range figures. See the calibration bullets in `CLAUDE.md`:
rural twisty is the app's core case and the least measured one.

## testflight-qr.png

Regenerate if the join link ever changes:

```
swift ios/tools/make-qr.swift "https://testflight.apple.com/join/rDqaJ2Q1" marketing/testflight-qr.png 1200
```

Correction level H (30 % recoverable), so it still scans over a crease or a thumb. Check what it
actually encodes before printing a few hundred — a QR is unreadable to a human, so a wrong one looks
exactly like a right one.
