<p align="center"><img src="docs/media/icon.png" width="128" alt="Halo app icon"></p>

<h1 align="center">Halo</h1>

<p align="center"><b>A teleprompter that sits under your MacBook's camera and follows your voice.</b></p>

<p align="center">On-device speech tracking · hidden from most screen shares · free and open source</p>

<p align="center">
  <a href="https://github.com/prayush27/halo/releases/latest"><img src="https://img.shields.io/github/v/release/prayush27/halo?style=flat-square&label=release" alt="Latest release"></a>
  <a href="https://github.com/prayush27/halo/actions/workflows/ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/prayush27/halo/ci.yml?branch=main&style=flat-square&label=benchmark" alt="CI"></a>
  <img src="https://img.shields.io/badge/macOS-26%2B-black?style=flat-square&logo=apple" alt="macOS 26 or later">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue?style=flat-square" alt="MIT license"></a>
</p>

<p align="center">
  <a href="#install">Install</a> · <a href="#how-it-follows-your-voice">How it works</a> · <a href="#benchmark">Benchmark</a> · <a href="#privacy">Privacy</a> · <a href="#building-from-source">Build</a>
</p>

<p align="center"><img src="docs/media/demo.gif" width="760" alt="Halo's prompter under the notch, highlighting each word as the speaker reaches it"></p>
<p align="center"><sub>The real prompter, rendered frame by frame while Halo's built-in speech simulator reads the welcome script (<code>--demo --record-demo</code>).</sub></p>

When you read notes off a second window, everyone on the call can tell: your eyes are somewhere else. Halo puts the script right under the camera, so reading it looks like eye contact. It listens on your Mac, lights up the word you're on, and keeps your place when you skip a sentence, go back, or wander off script and come back.

## Install

1. Download **[Halo.zip](https://github.com/prayush27/halo/releases/latest/download/Halo.zip)** from the latest release, unzip it, and drag **Halo** to Applications.
2. Open it once. macOS will block it because it isn't notarized (that needs a $99/year Apple developer account, and Halo is a free student project). Go to **System Settings → Privacy & Security**, scroll down, and click **Open Anyway** next to Halo. Or, in Terminal:

   ```sh
   xattr -dr com.apple.quarantine /Applications/Halo.app
   ```

3. Allow the microphone and speech recognition when Halo asks. That's it.

**Requires** macOS 26 (Tahoe) or later on Apple silicon. Intel Macs can [build from source](#building-from-source). Every release lists the SHA-256 of `Halo.zip`, and the source is right here if you'd rather build it yourself.

## Using it

1. Pick a script from the list (the notch above it opens into a preview), write a new one with <kbd>⌘</kbd><kbd>N</kbd>, or import one (text, Markdown, Word, RTF, PDF, HTML, PowerPoint or Keynote notes).
2. Press <kbd>⌘</kbd><kbd>↩</kbd>, or click the notch, to go live. The prompter grows out of the real notch and taps three times on the trackpad to count you in.
3. Start talking. The word you're on glows; stop, and it waits.
4. Press <kbd>⌃</kbd><kbd>⌥</kbd><kbd>⌘</kbd><kbd>P</kbd> from any app to put it away. It shows your time and pace for a moment, then tucks back into the notch.

| Shortcut (works in any app, even with Zoom in front) | Action |
|---|---|
| <kbd>⌃</kbd><kbd>⌥</kbd><kbd>⌘</kbd><kbd>P</kbd> | Start / stop the prompter |
| <kbd>⌃</kbd><kbd>⌥</kbd><kbd>⌘</kbd><kbd>Space</kbd> | Pause / resume |
| <kbd>⌃</kbd><kbd>⌥</kbd><kbd>⌘</kbd><kbd>↑</kbd> / <kbd>↓</kbd> | Back / forward a sentence |
| <kbd>⌃</kbd><kbd>⌥</kbd><kbd>⌘</kbd><kbd>R</kbd> | Restart from the top |

All of them can be changed in Settings.

## What it does

- **Follows your voice, word by word.** It recovers when you skip ahead, re-read a line, restart mid-sentence or ad-lib, and it ignores stage directions like `[pause]`.
- **Talking-points mode.** Write bullets instead of a script. Halo checks each one off when you've covered it *in your own words*.
- **Hidden from most screen shares**, with a built-in self-test (*Prompter → Check if Halo is hidden*) instead of a promise. See [the caveat](#will-people-on-my-call-really-not-see-it).
- **Follows your slides.** While a Keynote or PowerPoint slideshow is playing, the prompter jumps to that slide's presenter notes.
- **Rehearsal report.** Your pace as one number, a pace strip over the run, and three plain sentences about what to fix: running long, speeding up, filler words, skipped parts.
- **Practice on camera.** Film a run (<kbd>⌥</kbd><kbd>⌘</kbd><kbd>↩</kbd>) and watch it back next to your script: click any word to jump there, with filler words and pauses marked on the timeline. Videos stay in `~/Movies/Halo`.
- **Fits your setup.** Notch, external display or external webcam: pick a display and drag the prompter to sit right under your camera.

<p align="center">
  <img src="docs/media/home.png" width="49%" alt="Home: the script library beside a preview of the selected script, under the notch, with Go live, Practice and Edit">
  <img src="docs/media/editor.png" width="49%" alt="The script editor, with Script and Talking points tabs and stage directions in brackets">
</p>
<p align="center">
  <img src="docs/media/practice.png" width="98%" alt="Practice playback: the filmed run beside the script, a timeline with pauses and look-aways marked, and the pace in words per minute">
</p>
<p align="center">
  <img src="docs/media/settings.png" width="49%" alt="Settings with a live preview of the smaller two-line prompter">
  <img src="docs/media/report.png" width="49%" alt="Rehearsal report: one number, a pace strip and three sentences">
</p>

## How it follows your voice

Speech recognizers don't produce a clean stream of words. Partial results revise earlier words, homophones slip in (*their* for *there*), numbers come back as digits or words, and people don't read scripts in order. A follower that looks for the next expected word drifts the first time any of that happens, and never comes back.

Halo treats following as **local sequence alignment**, the same family of algorithms used to align DNA reads:

```
mic ─▶ on-device recognizer ─▶ partial / final text
                                     │
                       spoken-form normalization   "$5" → five dollars, "2026" → twenty twenty six,
                                     │             contractions, abbreviations, fillers dropped
                                     ▼
              last ~12 heard words (rebuilt every update, since partials change)
                                     │
        recency-weighted Smith–Waterman against a window of the script (60 back, 90 ahead)
        word similarity = max(exact, edit-distance ratio, phonetic key, truncated prefix)
        each script word weighted by IDF, so "the" counts little and "quarterly" counts a lot
                                     │
                    policy: advance freely next to the current position;
                    a jump elsewhere needs ≥3 matched words, high density and confirmation
                                     │
              nothing nearby explains it? a bigram index over the whole script proposes
              far candidates (paragraph skips), checked by the same alignment, stricter
                                     ▼
                         position + confidence ─▶ prompter
```

Each update costs well under a millisecond, so it runs on every partial result. The full write-up, with the reasons behind each threshold, is in **[docs/ALGORITHM.md](docs/ALGORITHM.md)**. All of this lives in `HaloCore`, which has no UI code and is tested on its own.

## Benchmark

`HaloChecks` replays 17 speaker behaviors through a simulated recognizer (about 10% substituted words, 4% dropped, 2% inserted, homophones, partial results that revise themselves, and finals every 6–16 words). Every scenario runs on 16 seeds, and the error is measured against the true position after every word.

| Follower (same scenarios, same seeds) | Mean error (words) | Updates within 2 words | Scenarios passed |
|---|---:|---:|---:|
| **Halo `ScriptTracker`** | **1.02** | **96%** | **17 / 17** |
| Greedy fuzzy, forward-only (typical open-source approach) | 17.48 | 81% | 6 / 17 |
| Exact match within the next 4 words | 72.69 | 19% | 0 / 17 |

<details>
<summary>Per-scenario results</summary>

| Scenario | Mean error | p95 | Within 2 words | Words to recover (mean / worst) |
|---|---:|---:|---:|---:|
| Straight read | 0.39 | 2 | 99% | n/a |
| Skip a sentence | 1.07 | 3 | 94% | 4.1 / 5 |
| Skip a paragraph | 2.22 | 2 | 96% | 5.1 / 6 |
| Skip two paragraphs | 4.39 | 2 | 95% | 4.7 / 6 |
| Ad-lib 10 words, then return | 0.49 | 2 | 98% | n/a |
| Ad-lib using words from the script | 0.39 | 2 | 98% | n/a |
| Re-read the previous sentence | 0.54 | 2 | 95% | 3.0 / 4 |
| Go back a paragraph | 2.30 | 2 | 97% | 4.4 / 5 |
| Restart mid-sentence | 0.43 | 2 | 98% | 2.1 / 3 |
| Script with a repeated phrase | 0.52 | 2 | 97% | n/a |
| Repeated phrase, then skip ahead | 1.16 | 7 | 87% | 5.1 / 7 |
| Numbers and contractions | 0.35 | 2 | 99% | n/a |
| Noisy recognizer (20% errors) | 0.71 | 3 | 94% | n/a |
| Batched partial results | 0.31 | 2 | 99% | n/a |
| Pause mid-read | 0.47 | 2 | 97% | n/a |
| Manual move, then read | 0.41 | 2 | 99% | n/a |
| Long script (5,000 words) | 1.24 | 2 | 98% | 4.0 / 4 |

Mean error includes the words right after a skip; p95 and "within 2 words" exclude those recovery windows.

</details>

**Speed:** on a 5,007-word script, one update takes 0.065 ms on average and 0.096 ms at p99 (budget: 2 ms), release build, Apple M2, macOS 27.0.1.

**Talking points:** on paraphrased speech run through the same recognizer model, 95–100% of points are checked off (84% under a noisy recognizer) with zero false check-offs in every gated scenario.

Reproduce it:

```sh
swift run -c release HaloChecks        # full benchmark, 16 seeds, includes baselines
swift run -c release HaloChecks --quick
```

CI runs the benchmark on every push and fails if any scenario regresses.

**Known weak spots.** A phrase that appears several times in the script, followed by a skip, is the hardest case (p95 of 7 words before it settles). The benchmark's recognizer is simulated; real recognizers fail in messier ways, so treat these numbers as a regression gate, not a promise.

## Privacy

Halo makes **no network requests**. There's no account, no analytics and no update check. Speech recognition runs on your Mac (Apple's `SpeechAnalyzer`, or `SFSpeechRecognizer` pinned to `requiresOnDeviceRecognition`), and audio is never saved.

| Permission | Why | When it's asked |
|---|---|---|
| Microphone | To hear you while the prompter is live | The first time you go live with voice follow on |
| Speech Recognition | To turn your voice into words, on-device | Same time |
| Automation (Keynote, PowerPoint) | To read the presenter notes of the slide on screen | Only if you turn on slide follow or import notes |
| Screen Recording | To take one test capture for the hidden-from-share self-test. Nothing is saved or sent | Only when you run the self-test |

Scripts are stored as JSON in `~/Library/Application Support/Halo`.

## FAQ

#### Will people on my call really not see it?
Halo asks macOS to keep its window out of screen captures (`NSWindow.sharingType = .none`). Apps that capture through ScreenCaptureKit generally respect that, but Apple doesn't guarantee it, the behavior has changed between macOS versions, and older capture paths (ffmpeg, `AVCaptureScreenInput`) are known to ignore it. So instead of promising it, Halo ships a self-test that takes a screenshot the way screen-sharing apps do and checks whether the prompter shows up. **Run it before you present.** Results and known exceptions are in [docs/compatibility.md](docs/compatibility.md). And it obviously can't hide anything from a camera pointed at your screen.

#### Why macOS 26 only?
Halo uses Apple's newer on-device speech APIs and SwiftUI features that shipped with macOS 26.

#### My Mac doesn't have a notch.
It works on any display. Pick the display in Settings and drag the prompter so it sits under your webcam.

#### Which languages does it support?
Any language your Mac's on-device speech recognizer supports. The text normalization (numbers, contractions) is tuned for English.

#### Is this for reading answers in interviews?
No. Halo is for talks, demos, recordings and presentations you wrote yourself. It doesn't generate or suggest anything; it only shows the script you wrote.

## Building from source

You need macOS 26 and the Xcode 26 command line tools (Swift 6.2). No Xcode project is required.

```sh
git clone https://github.com/prayush27/halo.git
cd halo
scripts/bundle.sh            # builds build/Halo.app (ad-hoc signed)
open build/Halo.app
swift run -c release HaloChecks   # tests + benchmark
```

```
Sources/
  HaloCore/     pure logic: tokenizer, spoken-form normalization, ScriptTracker, PointsTracker (no UI)
  Halo/         the app: notch overlay, editor, speech engines, slide sync, settings, rehearsal report
  HaloChecks/   unit checks, the scenario simulator, baselines and the benchmark
```

Useful flags for development: `--demo` (simulated speaker instead of the mic), `--fake-notch`, `--capture-visible`, `--self-test`, and `--demo --record-demo=DIR` with `scripts/demo-gif.sh` to regenerate the GIF above.

## Contributing

Bug reports with your macOS version and setup are the most useful thing right now, especially screen-share results from the self-test. For anything bigger than a small fix, open an issue first. See [CONTRIBUTING.md](CONTRIBUTING.md).

## Acknowledgments

[Textream](https://github.com/f/textream) and the other open-source notch prompters showed that the notch is the right place for a script. The tracker builds on the Smith–Waterman local alignment algorithm (1981) and standard IDF weighting.

## License

Halo is available under the [MIT license](LICENSE). Made by [Prayush Desai](https://prayushdesai.com), a CS student at UW–Madison.
