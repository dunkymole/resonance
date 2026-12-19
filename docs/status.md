# Platform status and next checks

[Project index](../README.md) · [Calibration guide](calibration.md) · [Overnight protocol](../hardware/iphone-overnight.md)

## What works in this checkout

| Capability | iPhone | Native Android | Web |
| --- | --- | --- | --- |
| Audio preview, paced practice, holds and optional live chart | Implemented | Implemented | Implemented |
| Polar H9/H10 beat intervals and five-rate comparison | Implemented | Implemented | Chrome with Web Bluetooth, foreground only |
| Adjustable calibration split, locked practice pace and optional three-rate recheck | Implemented | Equal calibration phases | Equal calibration phases |
| Silent recording, H10 motion, fit reuse, check-ins, weekly summaries and JSON export | Experimental, off by default | Deferred | Deferred |
| Posture-based heart comparisons | Disabled pending validation | Deferred | Deferred |
| Cross-device sync, health-platform access and CSV import | Absent | Absent | Absent |

A successful simulator run establishes software behavior with fixtures. It cannot verify a physical sensor, establish a medical result or demonstrate store readiness.

## Repeat the checks

Use synthetic fixtures. Share the revision, OS, steps, expected behavior and pass or fail. Keep exports and identifiers off the issue tracker.

### Web

Install Playwright 1.56.1 in a development environment, then install its Chromium browser. Run from the repository root.

```sh
node tests/core.test.js
node tests/chart.cjs
node tools/sound-credits.cjs --check
node tests/credits.cjs
node tests/web.cjs
```

The browser suite exercises the web app and theme checks. Also inspect the static overview at narrow and desktop widths. Confirm the main action opens the pacer.

### iPhone

Generate the project with XcodeGen. Select an available iPhone simulator and run Test on the Resonance scheme. For the command line, set `SIMULATOR_ID` to the simulator UUID.

```sh
xcodegen generate
xcodebuild test -scheme Resonance -destination "platform=iOS Simulator,id=$SIMULATOR_ID" -parallel-testing-enabled NO
```

The native suite includes synthetic eight-hour replay, signal gaps, timing drift, recovery and check-in linkage. UI tests launch the app for guided practice, saved pace selection and overnight review. Check physical Bluetooth, locked delivery and accessibility separately.

### Android

From `android/`, build the debug app and instrumentation with Gradle. With a disposable emulator selected, run the custom fixture runner.

```sh
./gradlew :app:assembleDebug :app:assembleDebugAndroidTest :app:lintDebug
adb -e install -r -t app/build/outputs/apk/debug/app-debug.apk
adb -e install -r -t app/build/outputs/apk/androidTest/debug/app-debug-androidTest.apk
adb -e shell am instrument -w org.dunkymole.resonance.test/org.dunkymole.resonance.CoreVerification
```

Look for the runner's pass message covering calibration, heart-rate parsing, quality, comparison and retest. The local JVM unit-test task has no separate test sources.

## Acceptance and roadmap

These are engineering checks and proposals. The linked issues track scope independently of implementation status.

1. **First session and recovery** ([#2](https://github.com/dunkymole/resonance/issues/2), [#3](https://github.com/dunkymole/resonance/issues/3)). Verify the first audible cue, phase marker, pause and resume, large type, screen reader and reduced motion. On each native platform, lose the strap during a trial, reconnect and confirm earlier work survives. Verify incomplete trials cannot win. Repeat through lock and audio route changes. Confirm a saved result reopens without a strap.
2. **Optional overnight recording** ([#5](https://github.com/dunkymole/resonance/issues/5), [#6](https://github.com/dunkymole/resonance/issues/6)). Follow the short recovery, long locked recording and timed position protocols in the overnight guide. An H9 supplies intervals only. Keep ambiguous and missing positions visible.
3. **Journal and alignment** ([#7](https://github.com/dunkymole/resonance/issues/7), [#8](https://github.com/dunkymole/resonance/issues/8)). Check skip, zero, blank, edit, deletion, travel and interrupted recordings. Verify linkage across midnight and inspect synthetic exports. Confirm rejected windows have no scores. Require a documented export format and synthetic examples before adding CSV.
4. **Usability and distribution** ([#4](https://github.com/dunkymole/resonance/issues/4)). Verify whether people can follow sound alone and whether strap users can repeat a comparison unaided. Assess repeat use and support effort before extending scope. Before listing any build, check signing, name clearance, permissions, data disclosures, support, accessible screenshots and review instructions. Keep the overview accurate for each available platform.
5. **Deferred integrations** ([#1](https://github.com/dunkymole/resonance/issues/1)). Establish a concrete need before adding sync or health permissions. Keep local practice independent. Evaluate explicit one-session export first, with denial, revocation, duplicate prevention and deletion tests. A passive recheck suggestion would need comparable clean practice histories and validated criteria.
