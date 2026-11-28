# Resonance

A personal iPhone audio pacer with optional Polar H10 beat recording and guided training-pace comparison. Sessions stay on the phone until you explicitly share an export. No account, subscription or runtime network dependency.

## Run

### Install from Windows with a free Apple Account

Download the artifact from the latest successful [Package iPhone app run](https://github.com/dunkymole/resonance/actions/workflows/device.yml) while signed in to GitHub. Extract the ZIP to get `Resonance.ipa`. This is an unsigned arm64 iPhone build. The GitHub runner supplies the Mac and Xcode build tools.

Follow [AltStore Classic's Windows installation guide](https://faq.altstore.io/altstore-classic/how-to-install-altstore-windows) to set up AltServer on your PC and AltStore Classic on your phone. Transfer the IPA to Files on the phone, open My Apps in AltStore Classic, tap + and select the IPA. Personal signing uses your Apple Account on your devices. With a free account, refresh the app through AltServer within seven days. Compatibility with the specific iOS 27.2.1 phone and H10 requires an on-device test.

### Build from source

On a Mac with Xcode and Homebrew:

```sh
brew install xcodegen
xcodegen generate
open Resonance.xcodeproj
```

Select the Resonance target, choose your signing team, set a unique bundle identifier if necessary, and run on a paired iPhone with Developer Mode enabled. The deployment target is iOS 17. For the target iPhone 15 Plus running iOS 27.2.1, use Xcode with compatible device support. An unsigned simulator build checks compilation; test audio routes, screen lock and physical BLE separately.

Without Xcode, Node can run the same DSP code and generate a five-minute cue track:

```sh
node tests/core.test.js
node tools/preview.js practice.wav
```

## Use

Tap Start practice. Rising pitch cues inhalation and falling pitch cues exhalation. Settings are saved automatically, with holds initially zero. Wear the H10, then tap Connect H10 to subscribe to its heart-rate measurements. The prototype connects to the first advertising Polar H10 nearby; use with one available strap. Packet freshness and reported electrode contact are indicators of reception quality.

Calibration starts with one minute settling and two minutes breathing normally. Five two-minute trials descend from 6.5 to 4.5 breaths/min in steps of 0.5. Four two-minute rests separate them. Each trial uses equal inhale and exhale durations and zero holds. Stop or skip a rate whenever needed. Rate comfort from 1 to 5 during the next rest or after finishing. The pacer never uses incoming beats to change its rate.

## Architecture and evidence

After reviewing a calibration, use the repeat button on another day. It repeats two or three promising comfortable rates in reverse presentation order, with the same settling, baseline and rest periods. This helps check whether the first day's result depends on which rate came first.

SwiftUI, AVAudioPlayer with an AVAudioSession playback category, Core Bluetooth central mode, and a bundled JavaScriptCore module shared with the development tests. Audio is pre-rendered per stage; screen refresh timers only drive the optional visual and haptic cues. Polar documents RR support on H10. Its SDK would also provide ECG and acceleration; this prototype needs only standard Heart Rate Service notifications (180D/2A37). The phone connects natively.

- [Polar SDK 9.0.0, checked 28 November 2026](https://github.com/polarofficial/polar-ble-sdk/releases/tag/9.0.0)
- [Polar H10 feature matrix](https://github.com/polarofficial/polar-ble-sdk/blob/master/documentation/products/PolarH10.md)
- [Bluetooth Heart Rate Service](https://www.bluetooth.com/wp-content/uploads/Files/Specification/HTML/HRS_v1.0/out/en/index-en.html)
- [Apple playback category](https://developer.apple.com/documentation/avfaudio/avaudiosession/category-swift.struct/playback)
- [Apple background Bluetooth processing](https://developer.apple.com/library/archive/documentation/NetworkingInternetWeb/Conceptual/CoreBluetooth_concepts/CoreBluetoothBackgroundProcessingForIOSApps/PerformingTasksWhileYourAppIsInTheBackground.html)
- [Primary experimental protocol](https://doi.org/10.1007/s10484-025-09687-0)
- [Primary study using the same five two-minute paces](https://doi.org/10.14814/phy2.14295)
- [Practical protocol specifying two-minute rests](https://doi.org/10.3389/fnins.2020.570400)
- [Primary test–retest study of pace stability](https://doi.org/10.1038/s41598-021-87867-8)

The primary studies used two-minute trials and independent respiration measurements. Two-minute rests follow the published practical guide; some experiments used consecutive trials. The settling time, comfort scale, quality thresholds and two-day decision rule are product choices. They have not been validated together. The H10 intervals alone cannot confirm how you breathed or establish a medically definitive resonance frequency.

## Data and interpretation

Share a session as UTF-8 JSON. Each stage records its commanded pattern, duration, outcome, interruption status, and original raw packets with payload hex, monotonic arrival time, playback position and integer RR values in units of 1/1024 second. Multiple intervals in one notification are kept oldest first. No BPM-derived or replacement intervals are generated. Cleaned observations and flagged intervals are separate. Notes can contain sensitive information and are included in the export.

Beat positions are approximated backwards from each notification's arrival. Bluetooth delivery latency and batching limit accuracy. Artifact flags include lost contact, intervals outside 0.3–2.5 s, and changes over 35% from the recent median. A gap exceeding three seconds between notifications, a malformed packet, skipped or interrupted trial, fewer than 40 accepted beats, less than 85% duration coverage, or more than 10% flagged intervals disqualifies a comparison. An H10 notification carries no packet sequence counter; some losses are undetectable.

Amplitude is peak-to-peak bpm from a floating-mean sinusoidal fit at the commanded frequency. Concentration is the fraction of summed least-squares spectral power from 0.04–0.30 Hz within one trial-frequency bin of the command. It is descriptive, with limited resolution in a two-minute trial. Results include comfort and coverage. The two most recent calibration days must agree; on each, a candidate must beat another comfortable eligible rate on both measures (over 10% amplitude and 5 percentage points concentration). These margins are heuristics, not statistical confidence intervals. Exported results support independent inspection.

## Verification

Node tests use explicitly synthetic development fixtures. The app has no simulated sensor mode. CI runs a hosted iPhone Simulator test that starts practice, feeds a labelled test fixture into the recording callback, pauses and resumes, stops, and inspects the actual saved JSON. Physical acceptance requires a real device: listen through a locked session, pause/resume and unplug headphones, verify RR while locked, disconnect and reconnect the strap, skip a trial, rate comfort, export JSON, and compare packet counts and timestamps with an independent recording. Hardware verification is outstanding.

MIT licensed. Contributions should include reproducible steps and synthetic or anonymised test data.

