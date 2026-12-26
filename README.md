# RetroDeck: Spotify on retro DJ decks, for iPhone Duo

## Run
1. Create an app at developer.spotify.com/dashboard. Redirect URI: `retrodeck://callback`.
2. Put its Client ID in `project.yml` (`SPOTIFY_CLIENT_ID`), then `xcodegen generate` and open `RetroDeck.xcodeproj`.
3. Playback runs in the Spotify app. Open it and play anything once so a device is active. Premium is required.
4. No account yet? Tap "Try demo mode" on the sign-in screen.

## iPhone Duo
- Build with **Xcode 27.1**. Older SDKs letterbox the app. Add `DUO_SDK` to
  `SWIFT_ACTIVE_COMPILATION_CONDITIONS` so the fold comes from `reservedRegions(kind: .division)`.
- Layout follows the window and the fold, never the device: `stacked` (closed, or open and upright),
  `side` (closed, on its side), `console` (open, or book-folded: Deck A | fold | Deck B),
  `laptop` (horizontal fold: deck above, controls below).
- Debug harness: launch with `-demo -duo outer|outerLandscape|inner|innerBook|innerPortrait|innerLaptop`
  to render a pose at its measured usable size. The crease is drawn in red.

## Sound effects and sound-bar sync
- Eight synthesised pads (airhorn, scratch, siren, laser, brake, boom, clap, riser) play over Spotify and also move the sound bar. Pad volume is in Settings.
- Sound bar sources: **Simulated** (locked to playback position, with a ±300 ms sync offset for Bluetooth delay) or **Microphone** (real FFT with auto-gain; falls back to simulated if it hears nothing).

## Install on a phone
Needs an Apple ID signed in under Xcode › Settings › Accounts, then:
`xcodebuild -project RetroDeck.xcodeproj -scheme RetroDeck -destination 'generic/platform=iOS' -allowProvisioningUpdates DEVELOPMENT_TEAM=<team> PRODUCT_BUNDLE_IDENTIFIER=<your.id> build`

## Sign-in
"Connect Spotify" opens Spotify's login page (email, Facebook, Google, Apple). "Continue with Facebook" jumps straight to
Facebook through Spotify's own `/login/facebook` route and still returns a normal Spotify OAuth code, so the Spotify account
must be linked to Facebook. In the Spotify dashboard add redirect URI `retrodeck://callback` and add your account under
User Management (development-mode apps only work for listed users). Paste the Client ID on the sign-in screen, or set
`SPOTIFY_CLIENT_ID` in `project.yml`.

## TestFlight
Create the app in App Store Connect (bundle ID `com.krunalpatel.retrodeck`), then run `scripts/testflight.sh`.
