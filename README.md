# Resonance

## Windows, Android and macOS

Open [Resonance in Chrome](https://dunkymole.github.io/resonance/) and use the browser's install option to keep it as an app. Visit once online to cache the pacer. Wear the Polar H9 or H10 and choose **Connect strap** to pair it. On iPhone use the native app below for strap recording. The web app shares the native app's cue generator, RR parser, calibration protocol and analysis. Practice uses the strap for live feedback. Calibration recordings are stored in IndexedDB on this browser so you can compare days. Clearing site data removes those recordings.

Use the web app in the foreground for calibration. Lock-screen cue playback and background Bluetooth delivery depend on the browser and device; physical testing is outstanding. Spoken transitions depend on browser support. No accounts or cross-device sync.

For local development, serve the repository root on localhost, for example with `python -m http.server 8000`, then open `http://localhost:8000`. Remote Bluetooth access requires HTTPS. [Chrome Bluetooth platform support](https://developer.chrome.com/docs/capabilities/bluetooth)

A personal iPhone audio pacer with optional Polar H9 or H10 beat recording and guided training-pace comparison. Calibration recordings stay on the phone for comparison. No account, subscription or runtime network dependency.

## Run

Choose **Tide**, **Dusk**, **Dune** or **Slopstrap** from the theme selector. The app remembers your choice on this device. Slopstrap adapts [Mike Lacher’s visual style](https://slopstrap.mikelacher.com/) using local theme styles for offline practice.

### Listen and see the next phase

Choose soft bells, Shore wash, warm keys or rainstick. Shore wash layers two low, sustained chords underneath the water. The brighter chord guides inhale and the deeper chord guides exhale. The default 4/6 breath follows one continuous ten-second passage at its recorded speed. Rainstick uses a brighter cascade of beads for inhale and a lower, darker cascade for exhale. Each tilt starts on the phase change and settles into the next breath. Pair any guidance cue with a babbling stream, ocean waves, soft rain, rainforest birds and insects, or silence. Open **Audio credits** at the foot of the web app to see which recordings power each cue and background. The repository carries the same [recording credits and licences](SOUND-CREDITS.md). Background volume is independent of the cue. Use **Preview one breath** to try the combination before recording. A marker travels clockwise around the pacer once per breath. Each arc shows how much of the cycle belongs to inhale, exhale or a hold. The marker pauses with the audio. When Reduce Motion is enabled on your device, the dial stays still and the phase word changes with the audio.

Soft bells with a quiet stream is the default. [Eerola et al.](https://doi.org/10.3389/fpsyg.2013.00487) studied how musical cues influence perceived emotion. [Alvarsson et al.](https://doi.org/10.3390/ijerph7031036) compared a recording of water and birds with environmental noise after a stressor. These studies informed the design. They did not test the app’s particular recordings or establish a best cue.

Set the background to **None** to hear the guidance cue on its own. Warm keys play three piano notes. Soft bells use two glockenspiel strikes with a ringing tail. In the web app, changing the tone during a preview restarts the selected mix. Select **Preview one breath** beside Start to hear the selected mix. Enable the optional completion sound for a single soft bell at the end of a full practice.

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

Tap Start practice to begin directly with the selected cue. Breathe in on the higher bell and out on the lower bell. A deeper bell marks a hold. Settings are saved automatically, with holds initially zero. Wear the H9 or H10 and tap **Connect strap**. The native app connects to the first nearby H9 or H10 advertising the Bluetooth Heart Rate Service. Packet freshness and reported electrode contact are indicators of reception quality.

During practice with a connected strap, the live chart appears below the breathing dial and playback controls. It plots heart rate in beats per minute and HRV in milliseconds against elapsed session time. HRV uses RMSSD over a rolling 30-second window of clean, consecutive RR intervals. The two traces have separate scales. Gaps mark missing or interrupted measurements, and HRV warms up again after a break. You can practise without a strap.

In Windows Chrome, choose your H10 in the browser. If Windows also offers to add or pair the strap, accept the prompt for your H10 and let pairing finish. Then reconnect in Resonance if needed. Chrome grants the site device access, while Windows handles pairing for encrypted communication. Polar documents Secure mode as enabled by default on firmware 4.3.2. [Polar firmware note](https://support.polar.com/en/updates/polar-h10-43-firmware-update)

The strap panel shows the current heart rate in beats per minute. If the signal goes quiet, it shows connection guidance and keeps listening. To isolate a persistent failure, close Resonance and try the same strap in [Google’s heart-rate notification sample](https://googlechrome.github.io/samples/web-bluetooth/notifications.html?service=heart_rate&characteristic=heart_rate_measurement). [Polar H10 troubleshooting](https://support.polar.com/en/troubleshooting-polar-h9-h10-heart-rate-sensor)

Practice and sound previews work without a strap. On a supported device, the strap adds live heart rate and HRV during practice. Calibration becomes available once the strap supplies beat intervals. A saved practice pace can still be used with the strap disconnected. Calibration starts with one minute settling and two minutes breathing normally. Five two-minute trials descend from 6.5 to 4.5 breaths/min in steps of 0.5. Four two-minute rests separate them. Each trial uses equal inhale and exhale durations and zero holds. Stop or skip a rate whenever needed. Rate comfort from 1 to 5 during the next rest or after finishing. The pacer never uses incoming beats to change its rate.

## Architecture and evidence

After reviewing a calibration, use the repeat button on another day. It repeats two or three promising comfortable rates in reverse presentation order, with the same settling, baseline and rest periods. This helps check whether the first day's result depends on which rate came first.

SwiftUI, AVAudioPlayer with an AVAudioSession playback category, Core Bluetooth central mode, and a bundled JavaScriptCore module shared with the development tests. Audio is pre-rendered per stage; screen refresh timers only drive visual guidance and optional haptic cues. Polar documents heart rate and RR intervals for both the H9 and H10. Resonance reads standard Heart Rate Service notifications (180D/2A37). H9 discovery is covered by a browser fixture; physical H9 recording has not been verified. The phone connects natively.

- [Polar SDK 9.0.0, checked 28 November 2026](https://github.com/polarofficial/polar-ble-sdk/releases/tag/9.0.0)
- [Polar H9 features](https://github.com/polarofficial/polar-ble-sdk/blob/master/documentation/products/PolarH9.md) and [supported Bluetooth service](https://support.polar.com/e_manuals/h9-heart-rate-sensor/polar-h9-user-manual-english/technical-specifications.htm)
- [Polar H10 feature matrix](https://github.com/polarofficial/polar-ble-sdk/blob/master/documentation/products/PolarH10.md)
- [Bluetooth Heart Rate Service](https://www.bluetooth.com/wp-content/uploads/Files/Specification/HTML/HRS_v1.0/out/en/index-en.html)
- [Apple playback category](https://developer.apple.com/documentation/avfaudio/avaudiosession/category-swift.struct/playback)
- [Apple background Bluetooth processing](https://developer.apple.com/library/archive/documentation/NetworkingInternetWeb/Conceptual/CoreBluetooth_concepts/CoreBluetoothBackgroundProcessingForIOSApps/PerformingTasksWhileYourAppIsInTheBackground.html)
- [Primary experimental protocol](https://doi.org/10.1007/s10484-025-09687-0)
- [Primary study using the same five two-minute paces](https://doi.org/10.14814/phy2.14295)
- [Practical protocol specifying two-minute rests](https://doi.org/10.3389/fnins.2020.570400)
- [Primary test–retest study of pace stability](https://doi.org/10.1038/s41598-021-87867-8)

The primary studies used two-minute trials and independent respiration measurements. Two-minute rests follow the published practical guide; some experiments used consecutive trials. The settling time, comfort scale, quality thresholds and two-day decision rule are product choices. They have not been validated together. Heart-rate intervals alone cannot confirm how you breathed or establish a medically definitive resonance frequency.

## Data and interpretation

Each saved calibration stage records its commanded pattern, duration, outcome, interruption status, and original raw packets with payload hex, monotonic arrival time, playback position and integer RR values in units of 1/1024 second. Multiple intervals in one notification are kept oldest first. No BPM-derived or replacement intervals are generated. Cleaned observations and flagged intervals are separate.

Beat positions are approximated backwards from each notification's arrival. Bluetooth delivery latency and batching limit accuracy. Artifact flags include lost contact, intervals outside 0.3–2.5 s, and changes over 35% from the recent median. A gap exceeding three seconds between notifications, a malformed packet, skipped or interrupted trial, fewer than 40 accepted beats, less than 85% duration coverage, or more than 10% flagged intervals disqualifies a comparison. A heart-rate notification carries no packet sequence counter; some losses are undetectable.

Amplitude is peak-to-peak bpm from a floating-mean sinusoidal fit at the commanded frequency. Concentration is the fraction of summed least-squares spectral power from 0.04–0.30 Hz within one trial-frequency bin of the command. It is descriptive, with limited resolution in a two-minute trial. Results include comfort and coverage. The two most recent calibration days must agree; on each, a candidate must beat another comfortable eligible rate on both measures (over 10% amplitude and 5 percentage points concentration). These margins are heuristics, not statistical confidence intervals.

## Verification

Node tests use explicitly synthetic development fixtures. The app has no simulated sensor mode. CI runs a hosted iPhone Simulator test that checks live practice with a synthetic strap fixture and verifies local calibration recording. Physical acceptance requires a real device: listen through a locked session, pause/resume and unplug headphones, verify RR while locked, disconnect and reconnect the strap, skip a trial, rate comfort, and verify that Calibration recognizes the saved trial after reopening the app. Hardware verification is outstanding.

MIT licensed. Contributions should include reproducible steps and synthetic or anonymised test data.

