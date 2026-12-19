# Contributing

Open an issue for a reproducible bug or a proposed change. For a timing or sensor problem, include the app revision, platform and OS version, audio route, and whether the phone was locked. Keep real session recordings and device identifiers private. A short synthetic packet fixture usually makes a better regression test.

Run `node tests/core.test.js` before opening a pull request. Follow the [platform test commands](docs/status.md) for each affected client. Shared JavaScript affects all three clients. Mark hardware observations separately. Changes to calibration criteria should explain their evidence, uncertainty and impact on previously saved data.

Contributions are distributed under the project's MIT license.

## Guidance sound quality

A cue named for an instrument should sound recognisably like someone playing it. Prefer a licensed recording of the real instrument. Preserve the details that identify it, such as the mallet strike and ringing tail of a bell. A generic MIDI-style imitation falls short even if every note and transition is timed correctly.

Before shipping a new or revised instrument, listen to two complete breaths with the background off. Compare the cue with a recording of the instrument, listen for an unbroken handoff in both directions, and check that you can tell inhale from exhale with your eyes closed. If a designed sound works well on its own terms, give it a name that describes what you hear.

## Updating audio credits

When adding, renaming, replacing, processing or retiring a sound, update [the audio credits manifest](App/sound-credits.json) in the same change. The web and iPhone apps both use it. Each bundled recording has one entry. List every guidance cue, background loop and completion sound that uses that recording, including uses that share the same audio file. Use the labels from the app and describe the processing that listeners hear. Check the original recording, creator, licence and any intermediate adaptations against the source links.

Regenerate the repository's [audio credits](SOUND-CREDITS.md) with `node tools/sound-credits.cjs`. Review the result, then run `node tools/sound-credits.cjs --check` and `node tests/credits.cjs` from the repository root. The latter uses the same Playwright and Chromium installation as the web tests. It checks the shipped assets, both apps' audio choices and the in-app disclosure. CI runs these checks for audio and credit changes.

