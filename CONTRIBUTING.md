# Contributing to Halo

Thanks for helping. Halo is a small project, so a few things keep it manageable.

## Reporting bugs

Use the bug report form. Include your macOS version, your Mac (with or without a notch, external display or webcam), and which follow mode you were in. For screen-share problems, run **Prompter → Check if Halo is hidden** and paste the copied report.

Voice-follow bugs are much easier to fix with the script (or a similar one) and a description of what you said: "skipped the second paragraph", "ad-libbed for a bit", and so on.

## Before a pull request

- For anything bigger than a small fix, open an issue first so we can agree on the approach.
- Run the checks. They must all pass:

  ```sh
  swift run -c release HaloChecks
  ```

- If you change `ScriptTracker` or `PointsTracker`, include the benchmark numbers from before and after in the PR. If you fix a tracking bug, add a scenario for it in `Sources/HaloChecks/Scenarios.swift`.
- Keep `HaloCore` free of AppKit/SwiftUI. Everything in it should be testable from `HaloChecks`.

## Project layout

| Path | What's there |
|---|---|
| `Sources/HaloCore` | Tokenizer, spoken-form normalization, `ScriptTracker`, `PointsTracker` |
| `Sources/Halo` | The app: overlay, editor, speech engines, slide sync, settings, rehearsal |
| `Sources/HaloChecks` | Unit checks, speaker/recognizer simulator, baselines, benchmark |
| `docs/` | [Algorithm](docs/ALGORITHM.md), [screen-share compatibility](docs/compatibility.md), design notes |

## Handy flags

`--demo` replaces the microphone with a simulated speaker, `--fake-notch` pretends your display has a notch, `--capture-visible` lets screenshots see the prompter, and `--self-test` runs the hidden check from the command line.
