# Halo screen-share compatibility

Halo asks macOS to keep the prompter out of screen captures (`NSWindow.sharingType = .none`). Apple doesn't guarantee this: there is [no public API that prevents screen capture](https://developer.apple.com/forums/thread/792152), and the behavior has changed between macOS versions. So instead of promising it, this table lists what we and users have actually tested. **Test before you present.**

**Wording we use:** "Hidden from most screen shares. Run *Am I Hidden?* before you present."

## How to test

1. **In Halo:** menu bar icon → *Am I Hidden? Run Self-Test* (or the eye-slash button in the editor toolbar). Halo takes one ScreenCaptureKit screenshot of the prompter's area and reports **Hidden ✅**, **Visible ⚠️** or **Inconclusive ❔**. Click *Copy Report* to get a table row.
2. **In the real app:** start a share (whole screen, then a single window) and check from a second device or a recording that the prompter doesn't show up, including while it scrolls. Zoom has a known bug where a hidden window [flickers into the share](https://community.zoom.com/meetings-2/flickering-window-in-the-screen-capture-of-zoom-mac-desktop-client-when-nswindowsharingnone-is-set-35876) when it updates, so watch for at least 30 seconds.

The self-test can also run without the UI: `Halo.app/Contents/MacOS/Halo --self-test [--out result.json]`. Exit codes: 0 hidden, 1 visible, 2 inconclusive, 3 needs permission, 4 failed. It needs Screen Recording permission for whichever process is "responsible" (Halo when launched from Finder or `open`; your terminal when run directly).

### How the self-test works

- A checkerboard **control** window that is deliberately shareable (`.readOnly`) is placed exactly over the prompter and captured. If the pattern isn't found, the capture didn't see that area and the result is **Inconclusive**, not Hidden.
- The same checkerboard is then shown with the **prompter's own sharing setting** and window level, and captured again with `SCScreenshotManager.captureImage` using a display filter, the way Zoom, Meet and Teams capture a full screen.
- If fewer than 2% of the sampled pixels match the pattern, the result is **Hidden**. Otherwise it's **Visible**.
- The report also says whether ScreenCaptureKit still *lists* the hidden window (title and position metadata), separately from whether its pixels appear.

What it does **not** cover: `AVCaptureScreenInput` (ffmpeg and older recorders) and the deprecated `CGDisplayStream`. Both were reported to still capture hidden windows on macOS 26 ([Sidekick PR #1](https://github.com/therealharpaljadeja/sidekick/pull/1)).

### Self-test result format

```
Halo invisibility self-test — Hidden ✅
A screenshot of this display taken the way screen-sharing apps do it did not contain the prompter.
macOS 27.0.1 · display "Built-in Retina Display" · hide-from-share setting on
Test-pattern pixels captured: 0.0%  ·  control: 100.0%
Hidden window still listed in ScreenCaptureKit's window list: yes (metadata only)

| 2026-11-25 | macOS 27.0.1 | Halo self-test (ScreenCaptureKit display screenshot) | Hidden ✅ | test 0% / control 100%, listed in SCK window list: yes |
```

## Self-test results by macOS version

| Date | macOS | Test | Result | Notes |
|---|---|---|---|---|
| 2026-11-25 | macOS 27.0.1 | Halo self-test (ScreenCaptureKit display screenshot) | Not run: Screen Recording permission not granted | Run on the dev machine before permission was granted |

## Per-app matrix

Fill in one row per app, share mode and macOS version. Leave a cell as "—" until someone has actually tested it.

| App (version) | Capture setting | Share mode | macOS 26.x | macOS 27.x | Tested on | Notes |
|---|---|---|---|---|---|---|
| Zoom | Advanced capture with window filtering | Entire screen | — | — | — | Recommended Zoom setting |
| Zoom | Advanced capture **without** window filtering | Entire screen | — | — | — | Expected visible |
| Zoom | any | Single window | — | — | — | Overlay is never part of a window share |
| Google Meet (Chrome) | — | Entire screen | — | — | — | |
| Google Meet (Safari) | — | Entire screen | — | — | — | |
| Microsoft Teams | — | Entire screen | — | — | — | |
| Slack huddles | — | Entire screen | — | — | — | |
| Loom | — | Full screen | — | — | — | |
| OBS (macOS Screen Capture source) | — | Display | — | — | — | |
| QuickTime Player | — | Screen recording | — | — | — | |
| macOS Screenshot (⇧⌘5) | — | Record entire screen | — | — | — | |
| Cap | — | Display | — | — | — | |
| ffmpeg (`avfoundation`) | — | Display | — | — | — | Uses AVCaptureScreenInput; reported visible on 26.x |

## Guidance shown in the app

- **Safest:** share a single window (your slides, browser or app) instead of the whole screen.
- **Zoom:** Settings → Share Screen → Advanced → Screen capture mode → **Advanced capture with window filtering**. Avoid "Advanced capture without window filtering", which shows overlay windows.
- If the self-test says **Visible** and "Hide from screen share" is on, don't share your entire screen on that macOS version, and please report it with *Copy Report*.
