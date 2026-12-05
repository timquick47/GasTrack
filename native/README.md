# GasTrack for iPhone

Native SwiftUI app for iPhone, iOS 17 and up. The web app and the existing family ledger remain unchanged. This app uses the existing Supabase Auth and ledger endpoints; the publishable client key does not grant administrative access.

## Build and checks

On macOS with Xcode 26 or newer, install XcodeGen, then run from this directory:

```sh
swift test
xcodegen generate
open GasTrack.xcodeproj
```

The unsigned iOS build command is in the repository workflow. For an iPhone build select the owner's Apple development team and connect a phone. Before inviting family, create the App Store Connect record, sign an archive, upload to TestFlight and complete Apple's beta review for external testers. Do not use a public invitation link by default. Do not share Apple passwords or export credentials into the repo.

## How it works

1. Sign in with your existing GasTrack account or create one and verify your email. Create one family ledger or join with its private invite; generate a fresh code for each person. In Settings, set your L/100 km and current CAD/L. The defaults are examples, not a live fuel-price feed.
2. On each participating iPhone, explicitly enable automatic trips and allow notifications, Always Location and Precise Location as prompted. The algorithm requires sustained valid fixes above 10 km/h and looks for three minutes of stationary fixes to avoid counting traffic stops. A detected trip remains a private draft until the person taps “I drove.” A signed-in person can also log a missed trip manually.
3. Shared entries include date, kilometres, fuel inputs, estimated cost and any optional note, never raw GPS. The app records payments already made; it does not move money. Weeks run Sunday to Saturday in Eastern time. Confirmed entries saved offline retry on open/refresh, with a stable ID to avoid double billing.
4. Turn tracking off to stop access, or revoke Location in iOS Settings. A force-quit, denied permission, poor GPS or a long callback gap can miss or truncate a trip. There is no guarantee of tracking if iOS suspends delivery. Each phone must opt in; do not enable it remotely for someone else.

## Gate before launch

- On a real iPhone: verify the permission flow and status after permission denial, Always, and approximate-only; drive a measured short and long route with the screen locked; check cold start, stoplights, parking, re-opening, force-quit and restarts, battery use on a normal day, and notifications when the app is backgrounded. Use the UI only when parked.
- Use two approved test accounts plus an isolated account: verify confirmation, passenger discard, manual entry, one-use invites, sync after reconnect, isolation, weekly boundaries and payment totals. Review whether public sign-up email delivery is production-ready. Do not create accounts or send invites to family without consent.
- Before public distribution, separately implement and verify in-app account deletion, support/privacy details and App Store disclosures for account and ledger data. Decide retention/access for former members. No public launch is implied by an unsigned build or a TestFlight upload.

## Windows: private iPhone trial

Phone-only installation from GitHub is not supported. The private native-ios Actions run packages an unsigned arm64 device IPA. Download the GasTrack-iPhone-Trial artifact as a ZIP while signed into GitHub and extract GasTrack-iPhone-Trial.ipa. On Windows, follow the [AltStore Classic guide](https://faq.altstore.io/altstore-classic/how-to-install-altstore-windows), then import the IPA from Files in AltStore on the iPhone. Only the phone owner should sign in and enable Developer Mode, which reduces device security. A development install must be refreshed within seven days. No account credentials should be emailed or pasted into chat. This is not a signed release or a substitute for the real-drive test.
