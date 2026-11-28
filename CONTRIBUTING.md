# Contributing

Open an issue for a reproducible bug or a proposed change. For a timing or sensor problem, include the app revision, iOS version, audio route, and whether the phone was locked. Keep real session exports, device identifiers, and personal notes private. A short synthetic packet fixture usually makes a better regression test.

Run `node tests/core.test.js` before opening a pull request. For native changes, generate the Xcode project and run the Resonance scheme's tests on an iPhone simulator. Mark hardware observations separately. Changes to calibration criteria should explain their evidence, uncertainty and impact on previously saved data.

Contributions are distributed under the project's MIT license.

