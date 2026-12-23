# Resonance

An audio breathing pacer with an optional Polar H9 or H10 chest strap. Try **Preview one breath** without a strap, then **Start practice**. Connect a strap and wait for beat intervals to compare breathing rates. A pace suggestion is experimental. Resonance does not diagnose a condition or measure respiration.

[Open the web app](https://dunkymole.github.io/resonance/) · [Practice and calibration](docs/calibration.md) · [Feature status and verification](docs/status.md)

## Choose a platform

| Platform | Available in source | Getting started |
| --- | --- | --- |
| Web | Offline-capable pacer, live chart and calibration | Use Chrome on Windows, macOS or Android. Keep calibration in the foreground. |
| iPhone | Practice, comparison, adjustable splits, rechecks and optional overnight experiments | Generate the Xcode project on a Mac. Requires iOS 17 or later. |
| Android | Native pacer, live feedback and calibration | Open the Android project in Android Studio. Requires Android 12 or later. |

This repository contains development builds. Store availability and physical strap compatibility are separate from simulator and browser results. The hosted web app may be on an earlier revision.

## Run locally

**Web.** Run `python3 -m http.server 8000 --bind 127.0.0.1` at the repository root and open [localhost](http://127.0.0.1:8000/). Visit once online to cache the app. Remote Bluetooth access requires HTTPS. Use native iPhone for strap recording on iOS.

**iPhone.** Install Xcode and XcodeGen, then run `xcodegen generate` and `open Resonance.xcodeproj`. Select the Resonance scheme. For a physical device select your signing team and a unique bundle identifier. The [optional USB helper](tools/iphone.py) can build, install and launch on a paired phone. Run `python3 tools/iphone.py --check` for prerequisites. Keep signing details local. The [packaging workflow](.github/workflows/device.yml) produces an unsigned IPA for personal signing.

**Android.** Use Android SDK 37, Build Tools 37.0.0 and JDK 17 or later. Set `ANDROID_HOME` or configure the SDK in Android Studio. Run `cd android && ./gradlew :app:assembleDebug`. The APK is under `android/app/build/outputs/apk/debug/`.

## Data and privacy

No account or automatic cross-device sync. Calibration recordings remain in the native app or browser IndexedDB. Clearing site data deletes browser recordings. Overnight recording, optional microphone audio and journal entries are local to iPhone. Microphone audio is off by default for each night, and is never uploaded automatically. Exports may contain individual measurements and personal notes. Manage exported copies separately. Keep recordings, device identifiers, signing files and private logs out of the repository and issue tracker. Use synthetic fixtures only.

## Documentation

- [Practice, calibration and analysis](docs/calibration.md) covers sound, live feedback, troubleshooting and interpretation.
- [Platform status, test commands and roadmap](docs/status.md) separates implemented features from remaining checks and proposals.
- [Hardware index](hardware/README.md) links [sensor compatibility](hardware/compatibility.md), the [iPhone overnight guide](hardware/iphone-overnight.md) and [health-platform research](hardware/health-platforms.md).
- [Product overview](launch/index.html) is a static page. Open [the local preview](http://127.0.0.1:8000/launch/) while serving the repository.
- [Audio credits](SOUND-CREDITS.md) · [Contributing](CONTRIBUTING.md) · [Security](SECURITY.md) · [MIT license](LICENSE)
