# Nightlight

A home-built glucose follower for iPhone, including iPhone Duo, with Home Screen and Lock Screen widgets.
It isn't made or endorsed by Dexcom.

**Use it as a second screen.** Keep Dexcom Follow installed with its alerts on, and confirm readings in the Dexcom app before treating.

## Install

You need a Mac with Xcode 27.1 or later, and a paid Apple Developer membership ($99 a year).

1. Open `Nightlight.xcodeproj`.
2. Click the blue Nightlight project icon, then **Signing & Capabilities**. Choose your team for the **Nightlight**, **NightlightWidget** and **NightlightTests** targets.
3. If Xcode says the identifier is taken, change `NL_BUNDLE_ID` in `Config/Nightlight.xcconfig`.
4. Pick an iPhone Duo simulator and press **Command-U** to run the tests. All should pass before you go on.
5. Connect the iPhone, turn on Developer Mode when it asks, choose the phone as the destination and press **Command-R**.
6. In the app, sign in with the Dexcom account on the phone that is sharing, not your Follow account. Share must be on with at least one follower.
7. Allow notifications and alarms, then open each alert in Settings and send its test with the phone locked, silent mode on and your Sleep Focus on.
8. Add the widget. For Liquid Glass, touch and hold the Home Screen, tap **Edit > Customize** and choose **Clear** or **Tinted**.

Without a paid membership, installs expire after 7 days. You must also delete the time-sensitive line and its `<true/>` from `Config/App.entitlements`.

## How alerts work

| Alert | Default | Repeats |
|---|---|---|
| Urgent low | 55 mg/dL or below, always on | 5 minutes, with a system alarm |
| Low | 70 mg/dL or below | 15 minutes |
| High | 250 mg/dL or above | 60 minutes |
| Very high | 300 mg/dL or above | 30 minutes |
| Falling fast | on | 30 minutes |
| Rising fast | off | 30 minutes |
| No data | 20 minutes without a reading | again at 50 and 110 minutes |

These are starting points. Set them with your care team. Snoozing a low never silences an urgent low, and snoozing a high never silences a very high.

## Critical alerts

Until Apple approves them, the Critical alert switch uses a system alarm, which also sounds through silent mode and Focus. To use true critical alerts, request the entitlement at https://developer.apple.com/contact/request/notifications-critical-alerts-entitlement/. After approval, set `NL_APP_ENTITLEMENTS` in `Config/Nightlight.xcconfig` to `Config/App-Critical.entitlements` and install again.

## Shared snooze

In Settings, open **Share with another phone**. Create a code on one phone and enter it on the other. Both need to be signed in to iCloud. Snoozing a low, high or very high quiets every phone. Urgent lows always need a snooze on each phone. If iCloud can't be reached, alerts sound as usual. Only snoozes and the names you enter are stored in iCloud.

If you move to TestFlight, first open the CloudKit Console and deploy the schema to production, or sharing won't work there.

## Limits

- **Background checking can stop.** The app plays silence to stay awake. Swiping it away, restarting the phone, or some games and calls can end that. The no-data warning is scheduled with iOS in advance, so it should still arrive after the app has closed, but not after the phone has been off.
- **The Dexcom connection is unofficial.** It is the Share interface that other home-built apps use. Dexcom can change it at any time.
- **Widgets can lag.** iOS limits how often they update. Each one shows the reading's age and marks it as old after 15 minutes.
- **Personal use only.** The background method isn't allowed in the App Store.

If Dexcom rejects the password, the app stops trying, because repeated failures could lock the sharing account.
