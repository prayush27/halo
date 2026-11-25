# Halo design direction: "Studio Manuscript"

> The words you'll say are typeset like a manuscript. The app around them is built like broadcast equipment.
> Gold marks your place. Red means you're live. Nothing else gets colour.

Status: **superseded by DESIGN-v2.md** (v1, 2026-11-25). Owner of this document and of `Sources/Halo/Design/**`: design.
Renders: `docs/design/renders/v1/` (historical; the snapshot flag now renders v2).

---

## 0. The problem, stated honestly

The founder's verdict was "it looks like an AI made it." He's right, and the reasons can be listed:

| What the current UI does | Why it reads as generated |
|---|---|
| Default `NavigationSplitView`, plain `List`, `ContentUnavailableView` | It's the template every SwiftUI tutorial ships. No decision was made. |
| System-blue segmented control and system-blue "Start" | The default accent is what you get when nobody picked one. |
| SF Pro / SF Rounded everywhere, every weight | One family, no voice, no hierarchy between "interface" and "content". |
| Grey rounded `TextEditor` box with 10 pt padding | Reads as a form field, not as a place you write a speech. |
| Onboarding: glowing mark, centred title, **three SF Symbols in circles with captions** | The single most recognisable AI-generated layout (hero + 3 feature cards). |
| Radial gold glow behind everything, rounded pill buttons | "Everything glows" plus "capsule everything" are two more known tells. |
| Copy such as "Meet Halo", "Give it a try" | Throat-clearing welcome copy every generated app ships with. |

The prompter itself (black notch shape, gold current word) is good and stays. The rest of the app has to look
like it came from the same hands.

---

## 1. Research findings

### 1.1 What makes apps read as "AI slop"

Practitioner catalogues agree on the fingerprints. The worst is the combination **purple/blue gradient + Inter +
centred hero + three rounded cards** [1][2][3][4], which several authors trace to Tailwind/shadcn defaults and to
models reproducing the statistical average of their training data [3][5]. Other tells that apply to a Mac app [1][2]:

- **Colour:** an unchosen accent (system blue / Tailwind indigo); glow on every card; gradient text; glassmorphism
  on every panel; low-contrast pastel.
- **Type:** Inter or the system font for both display and body; uniform weights; Title Case everywhere; display
  faces used under 24 px.
- **Layout:** three equal cards; centre-everything composition; identical radii and card heights; dividers
  between every element; cards wrapped around everything.
- **Iconography:** generic symbols in tinted circles; emoji or ✨ as icons; mixed icon styles.
- **Motion:** fade-up on everything; one easing curve for every motion; endless looping animation; long
  animation on routine actions.
- **Copy:** "empower / unlock / seamless / supercharge / AI-powered"; welcome throat-clearing; slogans with no
  explanation; round-number fake stats.
- **Interaction:** missing hover/pressed/disabled states; default spinners, toasts and modals.

The common root: **no decisions**. Every tell is a default. The cure is to make specific, motivated choices and
apply them consistently.

### 1.2 What elite, human-made apps do instead

- **Things 3 (Cultured Code, two ADAs):** restraint as a process, colour reserved for meaning (yellow = Today,
  red = deadline), custom AppKit sheets, keyboard hints drawn as small keycaps, and a completion animation
  built in choreographed phases (fill, spring the check, settle) [6][7][8].
- **Halide / Spectre (Lux):** the app is built around one beloved object (the film camera) and gestures become
  muscle memory "like dials on a camera". Labels are tiny bold caps, values use monospaced digits, yellow marks
  only the active state, and they **swapped abstract labels (Short/Medium/Long) for real numbers (3s/5s/9s)** to
  keep the metaphor. A custom typeface gives the brand its voice [9][10][11].
- **Teenage Engineering:** constraint as aesthetic. Mono type everywhere, a tiny palette where orange is the
  single action colour, specs shown plainly as label + value pairs, and every function two presses away [12].
- **Flighty (ADA 2023):** borrows 50 years of airport departure-board design. One line per item, tabular
  numerals for times, a fixed colour per status, and layouts that change with the trip phase [13][14].
- **Linear (2024 and 2026 refreshes):** moved from cool blue-grey to a **less saturated warm grey** (too warm went
  muddy), dimmed the sidebar so content leads, used fewer and softer separators ("felt, not seen"), and dropped
  decorative icon backgrounds [15][16].
- **iA Writer:** the writing surface is the product. Fonts are chosen so a draft looks like a draft, and focus
  mode dims everything except the current sentence, which is the same idea as Halo's prompter [17][18].
- **(Not Boring) apps / Andy Works:** "game feel": redundant feedback (motion + sound + haptics), wind-up
  before payoff, and designed sounds instead of one stock click [19][20].
- **Rauno Freiberg, "Invisible Details of Interaction Design":** frequent actions get no animation, motion must
  be interruptible, things should appear from where they come from, and corners and edges are big targets [21].
- **Nothing OS:** monochrome plus one red, and a signature typeface used *sparingly* where it adds character
  without hurting readability. They pulled the dot font back from places it hurt legibility [22].
- **Panic (Playdate, Nova, Transmit):** a single confident colour and an off-kilter, human personality ("just to
  make you smile") [23].
- **Apple Design Awards 2025** (CapWords, Watch Duty, Speechify, Feather…): every winner has one idea it executes
  thoroughly, not a feature list [24].
- **Notch / Dynamic Island apps (NotchNook, Alcove, DynamicNotch):** the win is the *morph*. Content grows
  out of the hardware edge, so it feels physically attached [25].

### 1.3 Broadcast & studio equipment (Halo's native metaphor)

- **Tally lights:** red = on air / program, green = preview / next, amber = recording (least standardised).
  Red has meant "live" since the first studio lamps and is universally understood [26][27][28].
- **VU meters:** standardised ballistics. The needle reaches 99% in ~300 ms with ≤1.5% overshoot, so it tracks
  perceived loudness rather than transient peaks [29][30]. We use 300 ms for every level display.
- **Film slates and Academy leader:** mono stencil-style labels (SCENE / TAKE / ROLL) and the 3-2-1 countdown
  with a sweep, both instantly read as "about to record".
- **Rundowns:** broadcast scripts run as numbered slugs with a running-time column. That's exactly how a
  speaker thinks about a set of scripts ("how long is this?").

### 1.4 Typography for on-screen reading, and font licensing

- **Newsreader** (Production Type, commissioned by Google Fonts) was designed for on-screen, long-form reading
  and has an **optical-size axis (6–72)**, so text cuts at 17 pt and display cuts at 30+ pt come from one file. OFL [31][32].
- **Instrument Serif / Instrument Sans** (Instrument, by Rodrigo Fuenzalida & Jordan Egstad): condensed
  display serif and a variable grotesk (wght 400–700, **wdth 75–100**). Designed as a pair, OFL [33][34][35].
- **IBM Plex Mono:** an industrial-heritage mono (iA's Duospace is built on Plex) with clear tabular numerals.
  OFL with Reserved Font Name "Plex", which only matters if we *modify* the font. We don't [18].
- **Line length:** 45–90 characters, ideally around 66 [36]. The manuscript column caps at 620 pt, about 66 characters of
  17 pt Newsreader.
- **SwiftPM font shipping:** resources declared on the target land in `<Package>_<Target>.bundle`; register with
  `CTFontManagerRegisterFontsForURL(url, .process, …)` before first use, because `Font.custom` can't see bundle
  fonts by itself [37][38]. The generated `Bundle.module` looks for the bundle **next to** the `.app` and
  `fatalError`s if it isn't there, so Halo locates the bundle itself (see §9).

**Rejected fonts:** Inter (the #1 slop tell), Geist (reads as "Vercel template" in 2026), Space Grotesk (reads as
"crypto landing page"), JetBrains Mono (reads as "developer tool"), Fraunces (its wonky soft serif is already a
cliché on generated landing pages), Departure Mono (charming, but a pixel face would turn the instrument into a
toy; reconsider for a single Easter egg).

---

## 2. Three concepts

### A. "Broadcast" (the control room)
Pure black console, mono everywhere, tally red/green, VU needles, slate typography, LED readouts.
**+** Unmistakable, coherent with the black notch. **−** Cold. Writing a 600-word speech in a control
room is unpleasant, and an all-mono interface fights long-form text. Risks cosplay.

### B. "Paper & Ink" (the editorial manuscript)
Cream paper, serif everything, red-pencil marginalia, drop caps, an author's study.
**+** Beautiful for writing, very human. **−** Drifts from the black prompter, has no sense of "performance",
and serif-everything is itself a trend tell ("heavy serif for every headline").

### C. "Instrument" (Teenage Engineering hardware)
Aluminium grey, one orange, zero radii, mono labels, grid-of-cells settings, chunky physical keys.
**+** Bold, very memorable. **−** Orange is foreign to Halo's gold. Zero-radius brutalism looks harsh next to the
soft notch curve, and it's a borrowed identity, not ours.

### ✅ Recommended: **"Studio Manuscript"**, which is B's page inside A's console, with C's discipline

The **content** (your script) is a typeset manuscript on warm paper in Newsreader, because that's where you
spend minutes writing and reading. The **chrome** around it behaves like well-made studio hardware: a dark
console key to go live, a real tally lamp, mono silkscreen labels, keycaps, a rundown with running times.
**Colour is semantic and almost absent**: gold = your place (it *is* the prompter's current-word gold), red = on
air, mint/amber = points covered/skipped. That's the whole palette.

It's coherent with the prompter: the prompter is the "monitor" and the editor is the "script desk", both from the
same studio. The memorable moments are physical (the lamp lighting, the key, the leader countdown), not
decorative.

---

## 3. Anti-slop rules (enforced in review)

**Do**
1. Use colour only for meaning: **cue gold** (current position, active script, caret, next step),
   **tally red** (live, nothing else, never errors), **mint/amber** (points covered/skipped). Everything else
   is ink on paper.
2. Keep three voices of type with strict jobs: **Instrument Serif** speaks (titles, onboarding, empty states,
   ≥ 20 pt), **Instrument Sans** operates (all UI text), **Newsreader** is what you say (manuscript),
   **Plex Mono** labels and counts (slate labels, numbers, timecode, keycaps).
3. Use real numbers over adjectives: "4:22", "612 words", "142 wpm", not "Medium length".
4. Build depth from a hairline plus a 1 px top bevel. Only floating things (prompter, popovers) get shadows.
5. Vary radii with intent: chips 4, controls 7, rows 8, panels 12, page 14.
6. Give every control hover, pressed, disabled and focus states. Show shortcuts as `Keycap`s.
7. Animate only what changes state, with springs that are interruptible. Selection, menus and typing get no
   animation.
8. Write like a stage manager: short, specific, dry, warm.
9. Left-align text by default. Centre only single short lines (empty states, onboarding hero line).
10. Draw brand glyphs ourselves (tally, cue mark, mode glyphs). SF Symbols are fine for utility icons at text
    size, monochrome.

**Don't**
1. No system blue, no `.borderedProminent`, no `.segmented` pickers, no default green switches.
2. No purple/blue or any decorative gradients. The only gradients are physical: lamp glass, key bevel.
3. No glows except the lit tally lamp and the cue LED on a switch. No radial "aura" backgrounds.
4. No icons in tinted circles, no rows of three feature cards, no carousel onboarding.
5. No ✨, no emoji in UI, no "AI-powered", "seamless", "supercharge", "unlock", "effortless", "magic".
6. No Inter, SF Rounded or Verdana in the chrome. (The prompter's own font choices are its own concern.)
7. No `ContentUnavailableView` and no "No items" empty states: write a stage direction instead.
8. No Title Case In Labels. Sentence case, except slate labels (mono caps by design).
9. No capsule/pill buttons. Capsules are reserved for nothing.
10. No full-bleed blur/vibrancy panels as decoration. The sidebar is a solid console colour.

---

## 4. Colour tokens

All tokens live in `HaloColor` (dynamic `NSColor` providers, no asset catalog). Hex = sRGB.

| Token | Light | Dark | Use |
|---|---|---|---|
| `canvas` | `#F4F2ED` | `#0F0E0C` | window background |
| `chrome` | `#EAE7E0` | `#0A0908` | console: sidebar, transport bar |
| `page` | `#FCFBF8` | `#171613` | manuscript page, selected row |
| `raised` | `#FFFFFF` | `#24221E` | segmented thumb, keycaps, secondary buttons |
| `well` | `#E4E0D7` | `#070706` | recessed tracks, fields, meters |
| `ink` | `#1A1814` | `#EFEBE3` | primary text, primary button fill |
| `inkSecondary` | `#5E5950` | `#A29C91` | secondary text |
| `inkTertiary` | `#8E887D` | `#6D685F` | labels, metadata, stage directions |
| `inkInverse` | `#FCFBF8` | `#12110F` | text on ink fill |
| `hairline` | ink 10% | white 7.5% | borders, rules |
| `hairlineStrong` | ink 18% | white 14% | hover borders, unchecked toggles |
| `bevel` | white 90% | white 7% | 1 px top highlight |
| `cue` | `#F5B83D` | `#FFCC6B` | gold fill (= prompter current word in dark) |
| `cueInk` | `#8F5C00` | `#FFCC6B` | gold as text on paper (AA contrast) |
| `cueWash` | cue 18% | cue 12% | text selection, faint highlights |
| `onCue` | `#1C1405` | `#1C1405` | text on gold |
| `tally` | `#E0321C` | `#FF4632` | live, and only live |
| `tallyOff` | `#5A231B` | `#4D1C15` | unlit lamp glass |
| `covered` | `#1E8650` | `#73E09E` | point covered |
| `skipped` | `#B0630A` | `#FF9E33` | point skipped / pace warning |
| `danger` | `#9E2A1E` | `#F08A7E` | destructive actions (not tally red) |
| `keyTop`→`keyBottom` | `#2A2723`→`#1B1916` | `#3A3631`→`#2A2723` | the console key (dark in both modes) |
| `liveKeyTop`→`Bottom` | `#3D1410`→`#260B08` | `#3A1310`→`#240B08` | key while on air |

The prompter keeps `HaloPalette` (Overlay/PrompterStyle.swift). `HaloColor.cue` in dark equals
`HaloPalette.accent` exactly, so editor and prompter share the gold.

---

## 5. Typography

Bundled in `Resources/Fonts` (all SIL OFL 1.1, licences in `Resources/Fonts/licenses/`):

| Family | File(s) | Role |
|---|---|---|
| Instrument Serif | `InstrumentSerif-Regular/Italic.ttf` | display voice (≥ 20 pt only) |
| Instrument Sans | `InstrumentSans-Variable.ttf` (wght 400–700, wdth 75–100) | all UI |
| Newsreader | `Newsreader-Variable.ttf`, `-Italic-Variable.ttf` (wght 200–800, opsz 6–72) | manuscript |
| IBM Plex Mono | `IBMPlexMono-Regular/Medium/SemiBold.ttf` | labels, numerals, timecode, keycaps |

Scale (`HaloTextStyle`, apply with `.haloText(_)`):

| Style | Face | Size / tracking / leading | Used for |
|---|---|---|---|
| `hero` | Instrument Serif | 46 / −0.6 / tight | onboarding scene lines |
| `headline` | Instrument Serif | 32 / −0.3 | report title, onboarding titles |
| `title` | Instrument Serif | 28 / −0.2 | script title on the page, empty-state line |
| `heading` | Instrument Sans SemiBold | 15 / −0.1 | settings & report section heads |
| `body` | Instrument Sans | 13 / +2 leading | interface text |
| `bodyStrong` | Instrument Sans Medium | 13 | row titles, button labels |
| `caption` | Instrument Sans | 11.5 | footers, help |
| `slate` | Plex Mono Medium, CAPS | 10 / +1.1 | silkscreen labels: RUNDOWN, RUN TIME |
| `readout` | Plex Mono Medium | 15 | numbers: 612, 4:22 |
| `numeric` | Plex Mono | 11.5 | inline numbers, gutter times |
| `manuscript` | Newsreader opsz≈17 | 17 / 1.5 line height, max 620 pt measure | the script |
| `direction` | Newsreader Italic | 17 | `[stage directions]`, asides |

Builders: `HaloType.display/ui/manuscript/mono(size, weight)` (SwiftUI `Font`) and `nsDisplay/nsUI/
nsManuscript/nsMono` (AppKit `NSFont`, for an `NSTextView` manuscript editor). Each falls back to a matching
system face if a font is missing.

---

## 6. Space, shape, depth

- **Grid:** 4 pt. `HaloSpace` = 2, 4, 8, 12, 16, 24, 32, 48. `HaloSpace.measure` = 620.
- **Radii:** `HaloRadius.chip` 4 · `control` 7 · `row` 8 · `panel` 12 · `page` 14. Always `.continuous`.
- **Depth:** surfaces are `chrome` < `canvas` < `page` < `raised`. Separation comes from a 1 px `hairline` and
  a 1 px `bevel` on raised/machined items. Shadows only for floating windows/popovers
  (`HaloElevation.floatingShadow`) and the console key's 1.5 pt contact shadow.
- **Windows:** `fullSizeContentView`, transparent titlebar, traffic lights sitting on the console (sidebar).

---

## 7. Motion

| Token | Value | For |
|---|---|---|
| `HaloMotion.snap` | spring(response 0.26, damping 0.86) | toggles, segmented thumb, key release |
| `settle` | spring(0.42, 0.82) | panels, popovers, prompter drop |
| `stage` | spring(0.55, 0.78) | onboarding scene changes (once per session) |
| `ignite` | easeOut 90 ms | lamp on (near-instant, like a filament) |
| `bloom` | easeOut 420 ms | lamp glow catching up |
| `cool` | easeIn 280 ms | lamp off (slower than on) |
| `ballistics` | easeOut 300 ms | every level meter (VU standard) |
| `hover` | easeOut 120 ms | hover fills/borders |

Rules: press-down is instant (no animation), release springs back. Nothing loops forever except the live
tally bloom, which may breathe very slightly (opacity ±10%, 2.4 s) only while live. Wrap optional motion in
`HaloMotion.respecting(_:)` (honours Reduce Motion). Things appear from where they come from: the prompter
from the notch, popovers from their button, a new script row from the `+`.

**Sound (optional, recommended):** a soft relay *clack* on Go live, a lower one on stop. Off by default if
the user has "Play user interface sound effects" off.

---

## 8. Iconography

- **Drawn, owned glyphs:** `TallyLight`, `CueMark` (the teleprompter cue wedge), `ModeGlyph.script` (three
  rules, last short) and `.points` (three bullets), the Halo ring mark (existing `HaloMark`, minus the aura glow).
- **SF Symbols** only for utilities (import, slides, eye/hidden check, gear), at text size, `.medium`
  weight, monochrome `inkSecondary`, never in circles or tinted squares.
- **Menu bar icon:** keep the ring-and-lens template image; while live, swap to a filled variant (template
  images can't be red; show live state by a filled ring plus the menu's tally row).

---

## 9. Copy voice: the stage manager

Calm, specific, a little dry. Knows the show. Never gushes.

| Instead of | Write |
|---|---|
| Meet Halo | Your script, right under the camera. |
| Give it a try | Read this out loud. |
| Allow Microphone (Halo listens to keep your place) | Sound check. Say anything; watch the meter. |
| No script selected | Nothing on the desk. Pick a script, or start a new one. |
| Start / Stop | Go live / Cut |
| Restart | From the top |
| You're all set! 🎉 | You're on. |
| Something went wrong | Lost the mic. Plug it back in, or switch inputs in Settings. |
| Hidden from screen share ✅ | Hidden. Zoom, Meet and QuickTime can't see it. |

**Banned:** seamless, effortless, supercharge, unlock, empower, magic, AI-powered, revolutionary, "Let's",
"Oops", exclamation marks (one per app, max), emoji.

---

## 10. Screen specs

### 10.1 Main window: the script desk

```
┌─ chrome (268) ──────────────┬─ canvas ─────────────────────────────────────────────────────────┐
│ ● ● ●                       │ SCRIPT 03 · EDITED 2 MIN AGO        Import…  Follow slides  Am I hidden? │
│ Halo                 [⌘][N] │ ┌─ page ─────────────────────────────────────────────────────┐ │
│                             │ │        Q3 product update              (Instrument Serif 28) │ │
│ RUNDOWN    5 SCRIPTS · 8:39 │ │        For the leadership sync · Thursday   (subtitle, opt.) │ │
│ 01 Welcome to Halo     0:51 │ │                                                             │ │
│    ≡ Script · 118 words     │ │  0:00   Good morning, everyone. Thanks for making the time… │ │
│ 02 Investor call…      2:26 │ │         [smile — slide 1]                     (italic, ink3) │ │
│▸03 Q3 product update   4:22 │ │  0:09 ▸ Over the next ten minutes I'll show you what we…    │ │
│    ≡ Script · 612 words     │ │  0:24   Signups doubled after the redesign…                 │ │
│ 04 All-hands points      —  │ │                                                             │ │
│    ⁝ Talking points · 6     │ └─────────────────────────────────────────────────────────────┘ │
│                             ├──────────────────────────────────────────────────────────────────┤
│ ◉ Hidden from screen  Check │ [≡ Script | ⁝ Talking points]  WORDS 612  RUN TIME 4:22  FOLLOW [Voice|Steady|Manual]   [● GO LIVE ⌘↩] │
└─────────────────────────────┴──────────────────────────────────────────────────────────────────┘
```
Reference render: `renders/design-editor-light.png`, `renders/design-editor-dark.png`.

- **Window:** 1120×680 default, min 820×520. `fullSizeContentView`, transparent titlebar, hidden title.
  Background `canvas`. No `NavigationSplitView` chrome. Use an `HStack` with a 1 px `HaloRule(vertical:)`
  (or a split view with `.navigationSplitViewStyle` hidden + custom sidebar background `chrome`).
- **Sidebar = rundown** (`chrome`, 268 pt): wordmark "Halo" in `HaloType.display(26)` with a
  `Keycap("⌘","N")` acting as the New button (hover → `raised` fill). Header row: `SlateLabel("Rundown")` +
  right-aligned `SlateLabel("5 scripts · 8:39")` (total run time). Rows: `RundownRow` (index, title, mode
  glyph, detail, run time; selected = page-coloured row + gold `CueMark` outside the left edge; live = lit tally
  replaces the index). No selection animation. Right-click: Duplicate, Rename, Delete (danger colour).
  Drag to reorder (the index renumbers, as on a real rundown). Footer: hidden-from-share status with an unlit
  or lit lamp and a cue-ink "Check" link that runs the invisibility check.
- **Title strip** (52 pt): left `SlateLabel("Script 03 · edited 2 min ago")`; right three quiet compact
  buttons: Import…, Follow slides (becomes "Following Keynote · slide 4" with a small green *preview* dot when
  synced), Am I hidden?
- **Manuscript page** (`haloSurface(.page)`, 28 pt side margins from window): title field in `.title` style
  (plain, no border; placeholder "Untitled" in `inkTertiary`), optional subtitle line in `HaloType.ui(12.5)`
  `inkTertiary`. Body: an `NSTextView` (not `TextEditor`) with `HaloType.nsManuscript(17)`, line height 1.5,
  max measure 620, text inset leaves a **64 pt gutter** on the left.
  - **Gutter = running time** (signature feature): at the first line of each paragraph, the cumulative time at
    140 wpm in `HaloType.mono(10.5)` `inkTertiary`, right-aligned. This is the broadcast rundown timing column
    applied to the page.
  - `[bracketed]` lines are restyled live as `direction` (Newsreader italic, `inkTertiary`), no gutter time.
  - While live, the paragraph the prompter is on gets the gold `CueMark` in the gutter and a `cueInk`
    time. It follows the speaker without scrolling the editor unless the user opts in.
  - Caret colour `cueInk`; selection `cueWash`.
  - Talking-points mode: each line becomes a point with a hollow 6 pt ring in the gutter (filled `covered`
    when covered during a live session, amber outline when skipped); gutter shows "P1, P2…" in mono.
  - Help text is gone from the top; on an empty page show placeholder copy inside the page in `direction`
    style: *"Write what you'll say. Lines in [brackets] are notes to yourself. Halo won't wait for them."*
- **Transport bar** (72 pt, `chrome`, hairline on top): `HaloSegmented` mode switch with mode glyphs;
  `Readout("Words", …)` and `Readout("Run time", …)` (in points mode: `Readout("Points", "6")`); Follow as a
  compact `HaloSegmented` (Voice / Steady / Manual) under a `SlateLabel("Follow")`; trailing
  **`GoLiveButton`**. While live it shows ON AIR + timecode; clicking stops ("Cut"), and ⌘↩ while live =
  "From the top". Slide-sync status, when active, sits as a slate line above the readouts, not as a separate
  row.
- **Drop target:** dragging a file over the window draws a 1.5 pt dashed `cue` border inside the page with
  the direction line *"Drop it. Halo will pull the speaker notes."*

### 10.2 Onboarding: "Cold open" (not three cards)

The onboarding is the product. One dark window (560×520, `canvas` dark forced), no page dots and no Continue
spam. Four **scenes**, each with a slate in the top-left corner like a film slate:
`SC 1 · TAKE 1`. The prompter itself (a scaled `PrompterSurface`) hangs from the top edge of the window as if
it were the notch, and it is the illustration in every scene.

```
┌──────────────────[ prompter hangs from the top edge ]─────────────────┐
│ SC 1 · TAKE 1                                              Skip ⎋     │
│                                                                       │
│           Your script, right under the camera.        (hero, serif)   │
│     Read from here and it looks like you're looking at them.  (body)  │
│                                                                       │
│                    [ Read this out loud ]  (cue button)               │
└───────────────────────────────────────────────────────────────────────┘
```

1. **SC 1 · Cold open.** The window opens black. The prompter **drops** out of the top edge (`settle`), and the
   first line of the sample appears with the gold word. Hero line: "Your script, right under the camera." One
   cue button: **Read this out loud**, which moves to scene 2.
2. **SC 2 · Sound check.** Hero: "Sound check." Body: "Say anything. Halo listens on this Mac and nowhere
   else." A big `HaloLevelMeter` (24 segments) sits under the prompter. Pressing **Allow the mic** triggers the
   system prompt, and the meter comes alive with your voice (VU ballistics). When the level has crossed 30% for half a
   second, a slate reads `LEVEL OK` in `covered` and the scene advances itself. Secondary quiet link:
   "Rather not. Use steady scroll."
3. **SC 3 · Rehearsal.** The prompter shows three short lines; *you read them* and the gold word follows you
   in real time. Each finished line ticks a mono counter `1/3 → 3/3`. Underneath, small: "Lose your place? Just
   keep talking. Halo catches up." If speech isn't available, it auto-scrolls instead.
4. **SC 4 · You're on.** `CountdownLeader` 3-2-1 with sweep (the only time it's shown by default), then the
   tally lamp in the corner lights, the hero reads "You're on." with two choices: **Write my first script**
   (primary) / **Keep the welcome script** (quiet). A `Keycap("⌘","↩")` hint reads "Go live from anywhere".

Rules: `stage` spring between scenes, content slides 24 pt in the reading direction, ⎋ skips at any time,
Back is ⌘[ (no visible Back button except a quiet one on scene 2).

### 10.3 Settings: "The rack"

One window (560 × auto), `canvas`. No `Form(.grouped)` look. A live `AnimatedPreview` at the top on a dark
well, like a monitor in a rack. Sections are **rack units**: a `SlateLabel` header (e.g. `FOLLOW`,
`TYPE`, `DISPLAY`, `SESSION`, `PRIVACY`), then rows on a single `haloSurface(.panel)` per section with
hairline rules between rows.

```
┌─────────────────────────────────────────────────────────┐
│ ▓▓▓▓▓▓▓▓▓▓  live prompter preview (dark well)  ▓▓▓▓▓▓▓▓ │
│ FOLLOW                                                   │
│ ┌──────────────────────────────────────────────────────┐ │
│ │ Mode              [Voice | Steady | Manual]          │ │
│ │ Steady speed      ──────●──────  142 wpm             │ │
│ │ Language          English (US) ⌄                     │ │
│ └──────────────────────────────────────────────────────┘ │
│ Halo follows you word by word and waits when you pause.  │  ← caption, ink3
│ TYPE                                                     │
│ ┌──────────────────────────────────────────────────────┐ │
│ │ Typeface   [Rounded | Serif | Legible]               │ │
│ │ Size       ───●────────  28 pt                        │ │
│ │ Mirror text (for beam-splitter glass)        [▪•]    │ │
│ └──────────────────────────────────────────────────────┘ │
└─────────────────────────────────────────────────────────┘
```
- Labels `body`, values `numeric` (mono), switches `.toggleStyle(.halo)`, pickers → `HaloSegmented`
  where ≤ 4 options, otherwise a menu button styled `haloSecondary` with a mono value.
- Sliders: keep the system slider but tint with `.tint(HaloColor.ink)` (never blue); value readout in mono.
- Privacy row shows a `TallyLight`-style status dot: lit **green** is *not* used. Use plain text "Hidden"
  in `covered` with the last check time in mono.

### 10.4 Rehearsal report: "The tape"

480×600, `canvas`, transparent titlebar.

```
REHEARSAL · TAKE 3 · 25 NOV 14:02
Q3 product update                                 (headline serif 32)
┌ panel ──────────────┬──────────────┬──────────────┐
│ RUN TIME            │ PACE         │ FILLERS      │
│ 4:41                │ 151 wpm      │ 7            │
│ +0:19 over estimate │ a touch fast │ 1.5 / min    │
└─────────────────────┴──────────────┴──────────────┘
PACE OVER TIME
┌ well ────────────────────────────────────────────┐
│   ╭─╮   ╭──╮            (ink line; comfortable band 120–160 shaded cueWash) │
│ ──╯  ╰──╯    ╰───                                │
│ 0:00            2:00            4:00             │
└──────────────────────────────────────────────────┘
“um” 4   “like” 2   “so” 1          (chips: mono counts, radius 4)
Stays on this Mac.                     [From the top]  [Done]
```
- One headline in serif; numbers big in `readout`; the three stats are **one** panel split by vertical hairlines,
  not three cards. Notes in `caption`; warnings use `skipped` colour text, never red.
- Script adherence / points covered replaces FILLERS's neighbour when relevant; skipped points listed as
  direction-styled lines: *"Skipped: hiring plan for the platform team."*
- "Take N" counts rehearsals per script, the way a slate does.

### 10.5 Menu bar menu

```
● ON AIR · Q3 product update   04:12     ← only while live (tally-coloured dot via attributed title)
─────────────────────────────
Go live                         ⌘↩      (or "Cut  ⌘." while live)
From the top
─────────────────────────────
Scripts…                        ⌘0
Follow my slides                ✓
Am I hidden?
─────────────────────────────
Settings…                       ⌘,
Quit Halo                       ⌘Q
```
- Standard `NSMenu` (native menus are correct here), but titles follow the copy voice. The live header item
  uses an attributed title: `HaloType.nsMono(12, .medium)` for timecode, a red ● (U+25CF) in `tally`.

### 10.6 Empty states (`StageDirection`)

| Where | Slate | Line (serif italic) | Note | Actions |
|---|---|---|---|---|
| No scripts | EMPTY STAGE | Enter, stage left: your first script. | Write it here, paste it, or drop a Keynote file on this window. | New script · Import… |
| No selection | NOTHING ON THE DESK | Pick a script from the rundown. | (none) | (none) |
| Empty points list | NO POINTS YET | One idea per line. Say them however you like. | Halo ticks each one off as you cover it. | (none) |
| No report yet | NO TAPE | Nothing recorded yet. | Go live and talk it through. The report appears when you cut. | (none) |
| Slides not found | NO SLIDES | Keynote isn't open. | Open your deck and Halo will follow along. | Open Keynote |

---

## 11. Component reference (`Sources/Halo/Design/`)

| Component | API | Notes |
|---|---|---|
| `HaloDesign.launch()` | called once in `applicationDidFinishLaunching` | registers fonts; handles `--design-snapshot=DIR` |
| `HaloFonts` | `.register()`, `.report()`, `.allFamiliesAvailable` | locates `Halo_Halo.bundle` itself |
| `HaloColor` | static `Color` tokens; `dynamic(light:dark:)`, `dynamicNS(...)` | see §4 |
| `HaloType` | `display/ui/manuscript/mono(...) -> Font`; `ns…` → `NSFont` | variable axes set explicitly |
| `HaloTextStyle` + `.haloText(_)` | `.hero .headline .title .heading .body .bodyStrong .caption .slate .readout .numeric .manuscript .direction` | font + tracking + leading |
| `HaloSpace`, `HaloRadius`, `HaloElevation`, `HaloMotion`, `HaloFormat` | constants / helpers | §6–7; `HaloFormat.runTime`, `.timecode`, `.estimatedRunTime(words:)` |
| `GoLiveButton` | `(isLive:, elapsed:, shortcutHint:, action:)` | console key + lamp + keycaps |
| `ConsoleKeyStyle` | `ButtonStyle(live:)` | for any other console key |
| `TallyLight` | `(isLive:, size:)` | ignite / bloom / cool |
| `HaloButtonStyle` | `.haloPrimary .haloSecondary .haloQuiet .haloCue`, or `HaloButtonStyle(kind:, compact:)` | hover/pressed/disabled built in |
| `HaloSegmented<V>` | `(selection: Binding<V>, options: [.init(value, "Label", glyph: .script)], compact:)` | sliding thumb |
| `HaloToggleStyle` | `.toggleStyle(.halo)` | switch with cue LED |
| `Keycap` | `Keycap("⌘", "↩", onDark:)` | shortcut hints |
| `SlateLabel` | `SlateLabel("Run time", color:)` | mono caps label |
| `Readout` | `Readout("Words", "612", valueColor:)` | label + mono value, numeric transition |
| `.haloSurface(_)` | `.page .panel .well .chrome` | surfaces |
| `HaloRule` | `HaloRule(vertical:)` | 1 px hairline |
| `CueMark` | `(size:, color:)` | gold cue wedge |
| `ModeGlyph` | `(kind: .script/.points, size:)` | drawn mode icons, use `.foregroundStyle` |
| `HaloLevelMeter` | `(level: Float, segments:, segmentSize:)` | VU-ballistic LED ladder |
| `RundownRow` | `(index:, title:, mode:, detail:, runTime:, selected:, live:)` | sidebar row |
| `StageDirection` | `(slate:, line:, note:) { actions }` | empty states |
| `CountdownLeader` | `(number:, progress:, size:)` | stateless 3-2-1 leader |
| `DesignBoard`, `ComponentSheet`, `EditorMock` | views | reference compositions |

---

## 12. Implementation notes for the screen engineer

1. **Fonts are registered at launch** by `HaloDesign.launch()` (first line of `applicationDidFinishLaunching`).
   Don't use `Font.custom("Instrument Sans", …)`: use `HaloType`, which sets variable axes explicitly and falls
   back cleanly.
2. **Resource bundle:** `Package.swift` declares `resources: [.copy("../../Resources/Fonts")]` on the Halo target
   (SwiftPM prints a harmless "Found unhandled resource" note because the folder sits outside the target
   directory; the copy works and is verified). `scripts/bundle.sh` copies `Halo_Halo.bundle` into
   `Halo.app/Contents/Resources/`. **Never call `Bundle.module`**: its generated accessor looks next to
   the .app and traps.
3. **Dark-only windows** (onboarding) should set `.environment(\.colorScheme, .dark)` *and*
   `window.appearance = NSAppearance(named: .darkAqua)` so dynamic `NSColor`s resolve dark.
4. **Manuscript editor:** use an `NSTextView` wrapper so you get gutter drawing (`NSRulerView` or a custom
   overlay), live `[direction]` styling via `NSTextStorage` attributes, caret colour (`insertionPointColor =
   HaloColor.dynamicNS(...)`), and `selectedTextAttributes` = cueWash. `TextEditor` can do none of these well.
5. **Window chrome:** `titlebarAppearsTransparent = true`, `titleVisibility = .hidden`, `.fullSizeContentView`;
   put the traffic lights over the `chrome` sidebar; give the content a 52 pt title strip so nothing sits under them.
6. **Verify visually:** `swift run Halo --design-snapshot=/tmp/halo-design` (or the bundled app binary) writes
   `design-board-{light,dark}.png`, `design-editor-*.png` and `design-components-*.png` and prints the font report.
   `ImageRenderer` doesn't render `ScrollView` contents, so the mocks use plain stacks.
7. **The prompter** (Overlay/) keeps its own palette. If its "Serif" option should match the manuscript, point it at
   `HaloType.nsManuscript(size, weight: 500)`. That's a later change for whoever owns Overlay.
8. Remove from the old UI: radial gold aura backgrounds, `PillButtonStyle`, `Feature` circles,
   `ContentUnavailableView`, `.borderedProminent`, `.pickerStyle(.segmented)`, SF Rounded in chrome.

---

## Sources

1. Anti AI-slop ban list (ux-skill wiki): https://github.com/Laith0003/ux-skill/wiki/Anti-AI-slop-ban-list
2. How to detect AI slop in your design: https://github.com/Laith0003/ux-skill/wiki/How-to-detect-AI-slop-in-your-design
3. AI slop aesthetics (skill wiki): https://skill-wiki.github.io/atom/frontend-design/anti-pattern-ai-slop-aesthetics
4. Kosta Canatselis, "Spot the slop": https://world.hey.com/kostac/spot-the-slop-a-ui-designer-s-guide-to-fixing-ai-defaults-4c448c9c
5. "Why every AI-built website looks the same (blame Tailwind's indigo-500)": https://dev.to/alanwest/why-every-ai-built-website-looks-the-same-blame-tailwinds-indigo-500-3h2p
6. Things design study: https://blakecrosley.com/blog/design-study-things
7. MacStories, "Things 3: Beauty and Delight": https://www.macstories.net/?p=48965
8. Apple, Meet the Developer: Cultured Code: https://apps.apple.com/us/story/id1462498106
9. Lux, "A Spectre retrospective, part 2: design": https://lux.camera/a-spectre-retrospective-part-2-design/
10. Lux, "Introducing Halide": https://www.lux.camera/introducing-halide/
11. Halide design guide: https://blakecrosley.com/guides/design/halide
12. Teenage Engineering design guide: https://blakecrosley.com/guides/design/teenage-engineering
13. Apple, Behind the Design: Flighty: https://developer.apple.com/news/?id=970ncww4
14. Flighty design guide: https://blakecrosley.com/guides/design/flighty
15. Linear, "Behind the latest design refresh": https://linear.app/now/behind-the-latest-design-refresh
16. Linear, "How we redesigned the Linear UI": https://linear.app/now/how-we-redesigned-the-linear-ui
17. iA, "In search of the perfect writing font": https://ia.net/topics/in-search-of-the-perfect-writing-font
18. TNW on iA Duospace (built on IBM Plex): https://thenextweb.com/news/ia-writers-new-duospaced-font-is-great-for-drafts-and-its-free
19. (Not Boring), "The most satisfying checkbox": https://notbor.ing/words/the-most-satisfying-checkbox
20. (Not Boring), "No more boring apps": https://notbor.ing/words/no-more-boring-apps
21. Rauno Freiberg, "Invisible details of interaction design": https://rauno.me/craft/interaction-design
22. Nothing brand guidelines overview: https://madegooddesigns.com/nothing-brand-guidelines/
23. Domus, "Playdate: a Game Boy for the Netflix era": https://domusweb.it/en/design/gallery/2022/06/24/playdate-a-game-boy-designed-for-the-netflix-era.html
24. Apple Newsroom, 2025 Apple Design Award winners: https://www.apple.com/newsroom/2025/06/apple-unveils-winners-and-finalists-of-the-2025-apple-design-awards/
25. MacStories, NotchNook and MediaMate: https://www.macstories.net/reviews/notchnook-and-mediamate-two-apps-to-add-a-dynamic-island-to-the-mac/
26. Wikipedia, Tally light: https://en.wikipedia.org/wiki/Tally_light
27. Lawo glossary, tally lamp: https://confluence.lawo.com/glossary/t/tally-lamp
28. Ross Video, the role of tally light systems: https://www.rossvideo.com/blog/the-crucial-role-of-tally-light-systems-in-live-broadcasting/
29. Sound On Sound, "VU meters: virtually useless or very useful?": https://www.soundonsound.com/sound-advice/vu-meters-virtually-useless-or-very-useful
30. ESP, VU meter ballistics: https://www.sound-au.com/project55.htm
31. Production Type, Newsreader: https://productiontype.com/family/newsreader
32. Newsreader source (GitHub): https://www.github.com/productiontype/Newsreader
33. Instrument Sans (GitHub): https://github.com/Instrument/instrument-sans
34. Instrument Serif (Fontsource, OFL-1.1): https://fontsource.org/fonts/instrument-serif/about
35. Google Fonts, Instrument Sans: https://fonts.google.com/specimen/Instrument+Sans/about
36. Butterick's Practical Typography, line length: https://practicaltypography.com/line-length.html
37. Christian Tietze, "Ship custom fonts within a Swift package": https://christiantietze.de/posts/2024/03/ship-custom-fonts-within-a-swift-package/
38. Apple Developer Forums, custom fonts in Swift packages: https://developer.apple.com/forums/thread/652636
39. NN/g, onboarding tutorials (why carousels get skipped): https://www.nngroup.com/articles/onboarding-tutorials/
40. UX Planet, "Mobile onboarding: interact, don't tell": https://uxplanet.org/mobile-onboarding-interact-don-t-tell-f0c35da2b2b4

Font files were downloaded from the official Google Fonts repository (`github.com/google/fonts/tree/main/ofl/…`),
unmodified, with their `OFL.txt` copied to `Resources/Fonts/licenses/`.
