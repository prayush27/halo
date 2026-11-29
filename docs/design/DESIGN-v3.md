# Halo design v3: Black Glass

The notch is the app. Halo's one real physical object is the black shape under the camera, so the whole identity goes into that shape and everything else steps back. Restraint is the brand: one black shape, white light for the spoken word, red only while live.

Grounding (see the research in the PR description): Dynamic Island morphs, Halide/Kino single-accent restraint, the Voice Memos playhead, Moonlitt's one-object hero, Raycast's keyboard-first list, Mercury's one-giant-number screens, Things' quiet native polish.

## Rules (non-negotiable)

1. **No uppercase labels, no monospace labels, no eyebrow text** in an accent color above titles. Sentence case everywhere.
2. **No card grids.** Scripts are a single list. Cards only where the card *is* an object (there are none right now).
3. **No pill buttons as the default control.** There is one primary action: the notch itself (and ⌘↩). Secondary actions are plain text buttons, icon buttons or menu items.
4. **No stat rows / dashboards.** One hero number per screen at most (SF Pro Rounded, tabular digits).
5. **No icon in front of every label.** Symbols only where they replace words (gear, plus, search).
6. **No marketing or demo-SaaS copy.** Verbs and facts. Sample scripts sound like real people (a toast, a lecture intro, a YouTube intro), not "Q3 product update".
7. **No bare fades.** Things move or scale as they appear. Content lags its container by 60–80 ms.
8. **Only system typefaces.** No bundled fonts.
9. **Text budget:** Home shows titles and durations. Going live shows zero words. The report is one number and three sentences.

## Palette

Dark-first. Light mode exists and is calm, but the notch is always black.

| Token | Dark | Light | Use |
|---|---|---|---|
| `glass` | #000000 | #000000 | The notch and every notch replica |
| `window` | #0E0E10 | #F4F3F0 | Window background |
| `raised` | #18181B | #FFFFFF | The rare raised surface (sheet, popover) |
| `hover` | #FFFFFF 5% | #000000 4% | Row hover |
| `selected` | #FFFFFF 8% | #000000 6% | Selected row |
| `hairline` | #FFFFFF 8% | #000000 8% | Separators (use sparingly; prefer spacing) |
| `ink` | #F5F5F2 | #1C1C1E | Primary text |
| `ink2` | #8C8C91 | #6E6E73 | Secondary text |
| `ink3` | #5A5A5F | #A1A1A6 | Tertiary, placeholders |
| `tally` | #FF3B2F | #FF3B2F | The ONLY accent: live state, recording dot, destructive |

Inside the notch (always on black):

| Token | Value | Use |
|---|---|---|
| `wordRead` | #FFFFFF 28% | Words already said |
| `wordAhead` | #FFFFFF 62% | Words coming up |
| `wordNow` | #FFFFFF + 6pt soft white bloom | The current word. No box, no underline, no yellow |
| `notchInk2` | #FFFFFF 45% | Timer, small status |

The old gold/yellow (`halo`, `cue`, `haloWash`) is retired. Covered talking points use `ink`/check glyph, not green.

## Type (all system)

| Role | Face | Size / weight | Notes |
|---|---|---|---|
| Script in the notch | SF Pro Display | 26pt Medium (20–40 adjustable) | tracking −0.4, line height 1.18 |
| Window title / script title | SF Pro Display | 22pt Semibold | tracking −0.3 |
| List row title | SF Pro Display | 15pt Semibold | |
| Body / UI | SF Pro Text | 13pt Regular | |
| Secondary | SF Pro Text | 12pt Regular, `ink2` | |
| Editor body | SF Pro Text | 17pt Regular, line height 1.5 | Writing surface; optional New York setting |
| Hero numbers | SF Pro Rounded | 64–96pt Semibold, `.monospacedDigit()` | wpm, run time on the report |
| Durations in lists | SF Pro Text | 13pt, `.monospacedDigit()`, `ink2` | |

Scale has big jumps (96 / 22 / 15 / 13). Don't add sizes between them.

## Motion

- **UI spring:** response 0.42, damping 0.82. Everything that isn't the notch.
- **Notch spring:** response 0.55, damping 0.72 (≈3% overshoot). Every notch shape change.
- Content enters 60–80 ms after its container settles, rising 4–6 pt as it fades in.
- Numbers roll (`.contentTransition(.numericText())`).
- Respect Reduce Motion: springs become 0.2 s ease, no bloom pulse, no blur.

## Sound and haptics

- Trackpad haptics (`NSHapticFeedbackManager`): `.levelChange` on the 3-tick count-in and on speed-dial detents, `.alignment` when a dragged prompter snaps under the camera.
- Four sounds at most, all soft and short, synthesized or system (no bundled sound files unless tiny): select, go live (a soft breath), count-in tick, end. All off with one setting; off by default if system "Play user interface sound effects" is off.

## Surfaces

### Home (the main window)
- ~880×600, dark, transparent titlebar (traffic lights only), no sidebar.
- **Top center:** a 1:1 replica of the notch, ~200×34 collapsed. When a script is selected it springs open (notch spring) into a preview of that script's first lines exactly as they'll look live. Clicking it (or ⌘↩) goes live.
- **Below:** one column of scripts. Rows 56 pt: title (15 Semibold) and first line (12 `ink2`) on the left, duration (tabular, `ink2`) on the right. Hover = `hover` fill, selected = `selected` fill, corner radius 8 continuous. No separators.
- **Typing anywhere** filters the list (Raycast). ↑/↓ moves selection, Return goes live, ⌘N new script, ⌘E or double-click edits.
- **Titlebar right:** gear (settings) and plus (new). Nothing else. The "hidden from screen share" state shows as a small eye-slash glyph only if it's *off* or unverified (an exception, not a badge).
- Empty state: no illustration. The notch replica opens and shows "Write something, then say it out loud." with a "New script" text button.

### Editor
- Same window. Opening a script slides the list away (UI spring) and the editor takes the full width; the notch replica stays at the top as the go-live control.
- Plain writing surface: title in 22 Semibold, body 17 SF Pro Text, measure ~640 pt, generous top margin. Stage directions `[like this]` in `ink3`, same face, not italic serif.
- Script / talking points is a quiet segmented text toggle under the title, not a pill bar. Follow mode lives in a menu, not the toolbar.
- Footer: one line, `ink3`: "612 words · about 4 min". Nothing else.

### The notch prompter (live)
- Go live: notch replica dips 3% (press), window dims. The prompter grows out of the real notch (notch spring), text arrives 80 ms later.
- Three-tick haptic count-in, each tick pulses the notch's lower edge.
- Tally: a 6 pt #FF3B2F dot at the left shoulder. Only color on screen.
- Words: read = 28% white, ahead = 62% white, now = 100% white with a soft bloom. The highlight moves by luminance only.
- Lines scroll continuously; lines leaving the top blur (0→4 pt) and fade.
- Silence: the shape breathes (1.5% scale, 3 s period) instead of a warning label.
- Status text is minimal: elapsed time in `notchInk2` tabular at the right shoulder. No "Following your voice" label (voice follow is the default; show a small label only for manual/steady modes).
- End: the shape retracts into the notch, then a compact pill under the notch shows "3:42 · 138 wpm" for 3 s.

### Rehearsal report
- One hero number (96 pt Rounded, "138 wpm"), a single pace strip (Voice Memos style: bar height = pace, gaps = pauses, faint ticks at paragraph breaks), three plain sentences. No tiles.

### Settings
- A small window, not an iOS grouped list. Four or five controls with plain labels, laid out on a simple grid with right-aligned labels like classic Mac preference panes:
  - Text size (slider, previewed live in a mini notch at the top of the window)
  - Follow: voice / steady / manual (text segmented)
  - Speed (detented dial or slider with haptics; only for steady)
  - Hide from screen share (checkbox) + "Check now" text button
  - Mirror text (checkbox)
- Advanced (microphone, language, shortcuts, slides) behind a single "More…" disclosure.

### Onboarding
- No carousel, no big headline + two buttons. The real notch grows and says "Say: Hello, Halo." When the user says it (or clicks "Skip"), the words light up and the notch says "That's it." Then the mic/speech permission prompts happen in context.

### Launch animation
- Keep it short (< 1.2 s) or drop it: the notch shape grows, a single white word blooms, the window rises in. No logo lockups or wordmarks.

### Menu bar icon
- A simple template glyph (a notch outline). Red dot overlay while live.
