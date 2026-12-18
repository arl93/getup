# Getup

An alarm you can only turn off by scanning a QR code or tapping an NFC tag you've stuck somewhere away from your bed.

## Build it (Mac with Xcode 26, iPhone on iOS 26+)

1. `brew install xcodegen`
2. Open `project.yml`, set `DEVELOPMENT_TEAM` to your Apple Team ID (or set it in Xcode afterwards).
3. In this folder run `xcodegen`, then `open Getup.xcodeproj`
4. Plug in your iPhone, pick it as the run target, press Run.
5. In the app: register a QR code (any QR works, print one) and/or an NFC sticker, pick time and days, tap **Arm alarm**.

### Free Apple account?
NFC tag reading needs a paid developer account. With a free one, delete the `entitlements:` block from `project.yml` and remove the NFC button code, or just use QR only.

## How it works

- Uses AlarmKit (iOS 26), so the alarm rings with the phone locked, silenced, or in a Focus, like the Clock app.
- iOS always lets you press Stop on those alarms, so Getup also schedules 20 backup alarms, one per minute after the wake time. Stop only silences one; the next rings a minute later.
- Scanning your registered code stops the ringing alarm and cancels the backups. Nothing else does.
- Only a hash of your code is stored.

## Limits

- Backup chain is for the next alarm only; it's re-created each time you scan or open the app and tap Re-arm. If you skip a day without scanning, the main repeating alarm still rings, but without the backups.
- Fail-safe: if you lose the code, the backups stop after 20 minutes.
- Written without a compiler available. Expect a few small AlarmKit API fixes on first build.
