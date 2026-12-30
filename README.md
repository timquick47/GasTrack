# GasTrack

A one-page phone app that works out how much gas to put back in the car.

1. **Before driving:** type the kms on the odometer and tap **Start**.
2. **At the gas station:** type the new kms and the price per litre on the pump.
3. The big number shows how much to put in, in dollars and litres:
   `(new kms − start kms) × L/100 km ÷ 100 × price per litre`.
4. Tap **Done, I filled up** to save it to the history.

Fuel economy (L/100 km) is set on the Setup tab (default 9.5).

## Where data is kept

Everything is saved only in the phone's browser (`localStorage`). Nothing is sent anywhere. Clearing the browser's website data erases the history.

## Running it

It's a single `index.html` with no build step. Open it in a browser, or serve it with GitHub Pages
(Settings → Pages → Deploy from branch → `main`, folder `/`). On a phone, use **Add to Home Screen** to open it like an app.

## Older version

`legacy/` holds the earlier shared family ledger (Supabase-based, never deployed). It isn't used by the current app.
