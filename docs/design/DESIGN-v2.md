# Halo design v2: "Eyeline"

> Everything in Halo comes from the camera.
> The notch is black glass, and the only light in the app is the halo: a warm gold that means
> *your eyes go here*. Everything else is quiet, native macOS 26.

Status: v2, 2026-11-25. Replaces v1 "Studio Manuscript" (`DESIGN.md`, kept for history; v1 renders are in
`renders/v1/`). Owner of this document and `Sources/Halo/Design/**`: design.
Renders: `renders/v2/`. Regenerate with `.build/debug/Halo --design-snapshot=DIR` (add
`--design-only=home|editor|settings|onboarding|launch|components` to render one set).

---

## 0. The verdict, and what changes

The founder rejected the UI twice for looking AI-made. v0 was stock SwiftUI. v1 swapped one template for
another: the 2025 "designer" template. v2 does three things:

1. **Type**: Apple's own faces, used carefully. SF Pro with its Expanded width as the voice, New York for the
   words you'll say out loud, and tabular digits instead of a mono font. Nothing is bundled.
2. **Look**: native macOS 26, done properly. True neutral greys, Liquid Glass only on floating controls,
   concentric corners, sentence case, almost no labels.
3. **One idea**: the camera notch. It appears in the launch animation, at the top of every window, in the
   Go live button and in the onboarding. It is the thing nobody else can own, because it's literally where
   Halo lives.

---

## 1. Research

About 50 sources. Each one says what it taught us, not just that it exists.

### 1.1 Why things read as AI-made in late 2026

- Inter is described as "the visual signature of *a model wrote this and nobody intervened*" because it is
  the statistical centre of modern UI in training data. The same piece lists Space Grotesk as the model's
  "edgy" default. Its suggested fixes are Fraunces, Instrument Serif, Geist, Satoshi, Clash, Söhne and
  similar. **That list of fixes is the new fingerprint**, so a guide written to escape the slop now
  produces it [1].
- Instrument Serif "went from a cool nod to the condensed serif beloved by DTC brands on Instagram to the
  default output of LLM-assisted and vibe-coded web design". Designers now say it looks lazy [2][3].
- Serifs and warm, bookish palettes are now how AI companies brand themselves (Claude, Perplexity). So
  warm paper with a serif reads as *AI company*, not *craft* [3][4].
- In 2026 type that looks algorithmic gets mocked, and type that is obviously hand-made gets shared [5].
- **Conclusion:** every free web font that is popular with designers is now suspect. AI-generated designs
  are web designs, built from Google Fonts. **Faces that exist only on Apple platforms (SF's width axis,
  New York) can't appear in a generated web mock**, so using them well reads as "made by people who know the
  Mac". The prohibition list in §3 follows from this.

### 1.2 What macOS 26 looks like when it's done right

- **Liquid Glass** is for the navigation layer that floats above content. Don't put it on content, don't
  stack glass on glass, and tint only the primary action ("when every element is tinted, nothing stands
  out"). Use the Regular variant almost always, and Clear only over rich media with bold content on
  top [6].
- **New design system**: type is "bolder and left-aligned" for key moments like onboarding and alerts.
  Corners come in three kinds: fixed, capsule and concentric (inner radius = outer radius − padding). On the
  Mac, large controls are capsules and mini/small/medium are rounded rectangles. Toolbar hierarchy comes
  "through layout and grouping" instead of decoration. Sidebars are inset glass, and content extends
  underneath them [7].
- **AppKit**: windows with toolbars get larger, concentric corners. There's `NSGlassEffectView` and
  `NSGlassEffectContainerView`, toolbar `style = .prominent` for the primary action, a new extra-large control
  size, and `prefersCompactControlSizeMetrics` for dense inspectors [8].
- **SwiftUI** (checked against the CLT SDK swiftinterface on this machine): `glassEffect(_:in:)`,
  `Glass.regular/.clear/.identity`, `.tint(_:)`, `.interactive(_:)`, `GlassEffectContainer(spacing:)`,
  `glassEffectID(_:in:)`, `glassEffectUnion(id:namespace:)`, `glassEffectTransition(.matchedGeometry|.materialize)`,
  `ButtonStyle.glass/.glassProminent`, `backgroundExtensionEffect()`, `ConcentricRectangle` /
  `.rect(corners: .concentric)` [9][10][11].
- Reviewers were split on Tahoe's glass: it works on iPhone but feels "cobbled together" on the Mac [12][13].
  The lesson is to use glass sparingly and keep content opaque and calm.

### 1.3 Typography sources

- SF Pro switches between Text and Display optical sizes automatically at 20 pt, with per-size tracking
  built in [14][15].
- SF has four widths. **Compressed** is "graphical and ideal as a Display style". **Expanded** has "a
  striking loose and open appearance" for display and small labels. "Two or three styles are more than enough
  to build a hierarchy". Photos Memories mixes Expanded Black with Light, and News uses Condensed headlines
  with Expanded bylines [16]. API: `NSFont.systemFont(ofSize:weight:width:)` (macOS 13+), verified in
  `NSFont.h`.
- **New York** is Apple's serif, in four optical sizes. It is "a traditional reading typeface at small
  sizes" that becomes "a more graphic, elegant design at larger sizes". You get it with
  `fontDescriptor.withDesign(.serif)` [17].
- **Licence**: the SF/NY licence download is for mock-ups. Apps should get the fonts through the system
  APIs and must not bundle the files. That's exactly what v2 does, so there's nothing to embed or
  license [18].

### 1.4 Apps that feel made by people

- **Flighty** (ADA 2023): "Those airport boards have one line per flight… they've had 50 years of figuring
  out what's important." They draw 20 concepts before choosing, and want the app to feel "almost boringly
  obvious" [19]. *Taken:* one line per script, the most important number first, and "obvious" as the bar.
- **Halide** (ADA 2022): the type comes from etching on camera bodies (custom face Halide Router), and the
  app is built around one physical object [20][21]. *Taken:* one object (the notch), and type chosen for a
  reason, not for a trend.
- **Things 3** (2 ADAs): "simple is hard". Every animation has a purpose, and the completion is
  choreographed in phases of about 500 ms [22][23]. *Taken:* a phased, purposeful launch, and calm
  everywhere else.
- **Linear 2026 refresh**: warmer but less saturated greys ("too warm went muddy"), navigation dimmed a
  few notches, fewer and softer separators, and no coloured icon backgrounds. "Don't compete for attention
  you haven't earned." "Structure should be felt, not seen." [24][25]. *Taken:* neutral greys, a dim
  sidebar, hairlines only where needed, and plain SF Symbols.
- **Family** (Benji Taylor): "We fly instead of teleport". Flows grow out of the element you acted on, and
  the "delight-impact curve" saves big moments for rare actions and keeps small ones for frequent
  actions [26]. *Taken:* the launch is the rare, big moment. The window blooms out of the notch, and Go live
  flies back up into it.
- **Rauno Freiberg**, "Invisible Details": animate by frequency, keep motion interruptible, keep things
  spatially consistent ("it's clear where it came from"), and morph fluidly [27].
  **Emil Kowalski**: under 300 ms, ease-out, and "never animate keyboard-initiated actions" [28].
  **WWDC23 "Animate with springs"**: give springs a duration and a bounce. Bounce 0 is the default, 0.15
  is brisk, more than 0.4 is too much for UI, and springs keep velocity when interrupted [29].
- **Arc / Dia**: the first launch turns the screen into a "black hole" with sound. The team "wanted to play
  with the feeling you get as a movie opens", and the onboarding was paced like a game [30][31]. Chrome is now
  copying the launch chime [32]. *Taken:* a launch can be an event when it's short, skippable and about the
  product, not the logo.
- **Teenage Engineering**: constraint is the aesthetic. TE uses mono type everywhere, *but that only works
  because it's their whole brand*. v1 copied the look without the reason [33].
  **Nothing OS 3** pulled its dot font back out of the UI for legibility and kept it for identity
  moments [34]. *Taken:* one expressive face, used rarely (SF Expanded only in the "voice" slot).
- **Granola**: deliberately ordinary ("feels a lot like Apple Notes"), calm, and "surprisingly
  unambitious" in scope. It stays invisible to the meeting [35][36]. *Taken:* Halo is also an invisible
  helper, so the app around it should be quiet.
- **(Not Boring) Camera**, MacStories Best Design runner-up 2025, and **Sequel 2.6**, Best Design winner,
  rebuilt "every screen" for Liquid Glass and gave each media type its own identity [37][38][39]. *Taken:* the
  2025–26 design winners are native-new-design apps with one strong idea each.
- **Apple Design Awards 2025–26**: winners include Tide Guide (Visuals & Graphics 2026), whose full-screen
  charts and sky-matched palette change with the time of day, and Moonlitt (Interaction 2026). Every winner
  has one idea it pushes all the way [40][41][42].
- **Store awards 2025**: Essayist was Mac App of the Year. MacStories picked Bloom as Best Mac App and Drafts
  as App of the Year [43][38].
- **Competitors**: Notchie ($29.99, voice scroll, "invisible during screen sharing") and Moody notch
  prompter [44][45]. Both are plain utility UI. Halo can win on feel.
- **Start screens**: Final Cut Pro shows projects as thumbnails, and the iPad version opens to a Projects
  screen (list plus preview) [46]. Pages and Keynote open to a gallery where "Blank" is just another page.
  *Taken:* "New" is a blank sheet in the same grid as your scripts, not a row of feature cards.
- **Apple HIG on launching**: the launch screen is "not an opportunity for artistic expression" and must
  not delay people [47]. *How we comply:* the animation is not a loading screen. It *is* the window
  appearing. It's interactive from frame 1 (any click or key skips it) and lasts 1.75 s, under Arc's.

Video note: the "video" sources here are WWDC sessions (219, 356, 310 for 2025, 10158 for 2023, 110381 for
2022), with transcripts read through developer.apple.com. Fetching YouTube didn't work in this environment,
so no YouTube transcripts were used. Search results describe Arc's and Dia's first-run sequences, but not
frame by frame.

---

## 2. Why v1 read as AI

| v1 did | Why it reads as generated |
|---|---|
| Instrument Serif + Instrument Sans + Newsreader + IBM Plex Mono | Four of the most-cited "AI designer" fonts in one app. |
| Warm paper `#F4F2ED` + gold accent | The AI-brand palette of 2025 (Claude, Perplexity). |
| Uppercase, letter-spaced mono micro-labels everywhere (RUNDOWN, WORDS, RUN TIME, FOLLOW) | The "spec sheet" look that generators add to make things feel technical. Nobody scans a label set in 10 pt caps. |
| Keycaps drawn next to every action, a tally lamp, a "console key" with a bevel | Fake hardware. A Mac shows shortcuts in menus. |
| "Studio" jargon: Rundown, Slate, On air, Take 1, "That's a wrap", "Enter, stage left" | A theme dressed on top of the product. Witty copy is a known tell, and the user has to translate it. |
| Numbered rows (01, 02, 03), timestamps in a gutter | Decoration pretending to be information. |
| Every surface a rounded card with a hairline and bevel | Uniform cards are the template. |

The root cause both times: **the look was picked to seem designed, not to serve the job.** The job is
"read while looking at the camera". v2 starts from the camera.

---

## 3. Hard rules

These are enforced in code review. If a screen breaks one, it isn't done.

### 3.1 Banned fonts
Inter, Inter Tight, Geist, Geist Mono, Instrument Serif, Instrument Sans, Newsreader, Fraunces, IBM Plex (all),
Space Grotesk, Space Mono, DM Sans, DM Serif, Satoshi, General Sans, Clash Display, Switzer, Cabinet Grotesk,
Manrope, Plus Jakarta, Outfit, Sora, Bricolage Grotesque, JetBrains Mono, Departure Mono, Commit Mono, Söhne,
Editorial New, Playfair, Cormorant, Lora, Roboto, Open Sans, Poppins, Montserrat. **No bundled fonts at all.**
`Resources/Fonts` is deleted.

### 3.2 Allowed fonts
SF Pro (all weights; widths Standard, Condensed, Expanded; Compressed only for one big number), New York,
SF Pro Rounded (prompter "Rounded" option only), SF Symbols. Verdana stays as the prompter "Legible" option
because it's a user choice for readability.

### 3.3 Labels and case
- **Sentence case everywhere.** No `.textCase(.uppercase)` anywhere in the app. No positive letter-spacing on
  any text.
- **No mono font.** Numbers that change use `.monospacedDigit()` on SF.
- **Don't label what's obvious.** "4:22" next to a script doesn't need "Run time". If a number really needs
  a label, put the value first (SF Semibold 15) and a sentence-case caption under it (`Readout`).
- At most **one caption per group**, and never a label above a single control.

### 3.4 Copy voice
Plain, short, specific, the way you'd say it to a friend.
- Banned words: wrap, take, slate, rundown, on air, cue, rack, stage, desk, studio, ship it, magic, seamless,
  supercharge, unlock, effortless, ✨.
- Buttons are verbs: "Go live", "Stop", "New script", "Import…", "Edit", "Set up the microphone".
- Status lines are sentences: "Hidden from screen share", "Keynote is open. Slides will follow along."
- No welcome throat-clearing ("Welcome to Halo!", "Let's get started"). No puns. No exclamation marks.

### 3.5 Banned patterns
Fake hardware (keycaps, lamps, LEDs, bevels, VU ladders, countdown leader film graphics); uppercase mono
labels; numbered lists of scripts; a hero followed by three equal feature cards; gradient text; colour glows
on cards; coloured icon tiles; glass on content; glass on glass; tinted glass on anything but the primary
action; more than one accent colour; red for "live".

### 3.6 Colour
Gold appears **only** where the user's eyes should go: the word being read, the line where you left off,
and the ring when you're live. If a screenshot has gold anywhere else, it's a bug.

---

## 4. Direction: "Eyeline"

**Halo is an invisible helper that lives at the camera.** So the app is quiet and native, and its one loud
idea is the notch.

**Signature: the notch is the doorway.**
- **Launch**: a ring of light draws itself around your real camera. The notch grows into the prompter, which
  says the first words of your last script. Then it blooms down into the Home window, and light spreads
  through it from the top centre (§7.1).
- **Every window** has a small black notch hanging from the middle of its top edge (`WindowNotch`). It's the
  prompter in miniature. On Home, hovering it drops it open into a live preview of your next line, and
  clicking it goes live (`renders/v2/home-notch-hover-*.png`).
- **Go live** is a little black notch capsule with a ring (`GoLiveButton`). When live, the ring lights gold.
- **Going live** reverses the launch: the window notch flashes, the line you're on flies up into it, and the
  real prompter drops from the hardware notch (§7.3).

**Character:** calm paper, black glass, one gold light. Content (your script) is typeset like a book (New
York). The chrome is the Mac itself (SF, glass, SF Symbols).

---

## 5. Typography

All type goes through `HaloType` / `.haloText(_:)` (`Sources/Halo/Design/Typography.swift`). Every style is
a system face.

| Style | Face | Size / weight | Extra tracking | Use |
|---|---|---|---|---|
| `.voice` | **SF Pro Expanded** | 30 Semibold | −0.6 | One per screen at most: wordmark, onboarding title alternative |
| `.hero` | SF Pro (Display) | 34 Bold | −0.9 | Onboarding title, report verdict |
| `.headline` | SF Pro | 26 Bold | −0.6 | Home "Continue" title, window titles |
| `.title` | SF Pro | 20 Bold | −0.3 | Section titles ("Scripts"), settings pane title |
| `.pageTitle` | **New York** | 30 Bold | −0.5 | The script's own title on the page |
| `.heading` | SF Pro | 15 Semibold | 0 | Group headings |
| `.body` / `.bodyStrong` | SF Pro | 13 / 13 Semibold | 0 | Interface text, row titles, buttons |
| `.caption` / `.slate` | SF Pro | 11.5 / 11.5 Medium | 0 | Metadata, captions (`.slate` is *not* uppercase any more) |
| `.readout` | SF Pro, tabular | 15 Semibold | 0 | A number that matters |
| `.bigNumber` | **SF Pro Expanded**, tabular | 34 Semibold | −0.8 | One big number (report, countdown) |
| `.manuscript` | **New York** | 19, line height ≈ 1.5 | 0 | The script |
| `.direction` | New York Italic | 19 | 0 | `[stage directions]` in a script |
| `.excerpt` | New York | 13.5 | 0 | First lines on a page thumbnail |

Rules: display sizes run tight (negative tracking); body never tracks. New York is only for *your words*
(script, its title, thumbnails). SF is for *the app*. Expanded is the one expressive move. If it shows up
twice on a screen, remove one.

**Why this reads as 0% AI.** (1) No generated design can use it: SF Expanded and New York aren't web fonts
and don't exist in the Google Fonts world those designs come from. (2) It's the opposite of v1's
"designer-font stack". (3) It's what the best 2025–26 Mac and iOS apps use (Flighty, Sequel, Apple's own
apps), and their craft shows in hierarchy, tracking and widths, not in the font file. (4) It's legible,
perfectly hinted, localised, follows Dynamic Type, and is free to use.

---

## 6. Colour, material, shape, motion, icons

### 6.1 Colour (`HaloColor`, Theme.swift)
| Token | Light | Dark | Use |
|---|---|---|---|
| `canvas` | #F5F5F7 | #161618 | Window background |
| `page` | #FFFFFF | #1E1E21 | Script page, thumbnails |
| `raised` | #FFFFFF | #2C2C30 | Grouped panels, popovers |
| `well` | black 5.5% | white 7% | Tracks, fields, secondary buttons |
| `ink` / `inkSecondary` / `inkTertiary` | #1D1D1F / #6E6E73 / #A1A1A6 | #F5F5F7 / #A1A1A8 / #6C6C72 | Text |
| `hairline` | black 8% | white 8% | Only where structure needs saying |
| `notch` | #000 | #000 | The notch, Go live (+ `notchEdge` white 13% in dark) |
| `halo` | #FFB929 | #FFC94D | **The only accent.** Reading word, left-off mark, live ring |
| `haloInk` | #9A6400 | #FFCC66 | Gold text on paper ("Continue where you left off") |
| `haloWash` | gold 15% | gold 16% | Left-off line highlight, selection |
| `covered` / `skipped` | #23883F / #B86A00 | #5FD37E / #FFA23A | Talking-point states only |
| `danger` | system red | system red | Delete. (Live is **not** red.) |

The v1 names (`cue`, `cueInk`, `cueWash`, `tally`, `keyTop`…) still compile and map onto these.

### 6.2 Material
- Liquid Glass (`.haloGlass(in:)`) is **only** for floating toolbar controls (back, search, settings,
  mode switch, follow menu, the hidden-from-share pill) and the sidebar. In real windows use the system
  sidebar and toolbar (they're glass automatically). Group neighbouring glass in `GlassEffectContainer`.
- Content is opaque: canvas, white pages with a soft paper shadow (`haloSurface(.page)`).
- The notch is black glass: pure black with a 1 px top highlight. It's the only dark object in light mode.

### 6.3 Shape
Use concentric corners. Window 16 (system). Sidebar inset 8, radius 12. Cards and panels 14. Pages and
thumbnails 12. Rows 10. Small controls 8. Large buttons are capsules. Prefer `ConcentricRectangle()` for
anything nested in a container.

### 6.4 Motion (`HaloMotion`)
| Token | Curve | Use |
|---|---|---|
| `snap` | spring 0.24 s, bounce 0 | Toggles, segmented thumb, hover lifts |
| `settle` | spring 0.38 s, bounce 0.08 | Popovers, the prompter dropping, sidebar moves |
| `stage` | spring 0.55 s, bounce 0.14 | Home → editor zoom, onboarding scenes |
| `bloom` | spring 0.62 s, bounce 0.12 | Launch bloom, Go live fly-up |
| `ignite` / `cool` | easeOut 0.12 / easeIn 0.35 | The ring lighting up / going out |

Don't animate typing, selecting a row, menus, or anything triggered from the keyboard. Every animation goes
through `HaloMotion.respecting(_:)`, which honours Reduce Motion.

### 6.5 Icons
SF Symbols only, medium weight, in ink or secondary ink. No coloured tiles. Mode icons:
`text.alignleft` (Script), `list.bullet` (Talking points). Status: `eye.slash` (hidden), `play.rectangle`
(slides), `mic`, `waveform` (follow voice). The only custom drawing is the **ring**.

---

## 7. Screens

All coordinates are in points. Pixel references are in `renders/v2/`, and the mockup source is
`Sources/Halo/Design/Mockups.swift`.

### 7.1 Launch animation (every cold launch)

Total **1.75 s**. It skips on any click or key (jump to the end with a 0.15 s crossfade). With Reduce Motion
on, the ring appears already drawn, the window fades in over 0.25 s at its final frame, and there's no
bloom. It doesn't play on reopen (Dock click while running) or on `--`-flag debug runs. There's a setting,
"Play opening animation", on by default. Sound: optional, off by default (a single soft tone at ring
completion, ≤ 0.4 s, if we ever add it).

Timeline (`LaunchTimeline` in Mockups.swift. All phases are pure functions of `t`, so
`TimelineView(.animation)` drives it exactly as rendered):

```
t (s)  0.00      0.06–0.46          0.44–0.86             0.80–1.42                 0.94–1.28        1.16–1.61     1.75
       │ screen  │ RING draws       │ NOTCH grows into    │ BLOOM: the black pill   │ LIGHT spreads  │ HOME content │ done
       │ as-is   │ clockwise around │ the prompter        │ drops & expands into    │ from the ring: │ fades up 10pt│
       │         │ the real camera, │ 196×32 → 480×108,   │ the Home window rect    │ gold edge,     │ (easeOut)    │
       │         │ gold, glow spills│ "Good morning,      │ (spring), radius 24→16, │ paper behind   │ ring hands   │
       │         │ below the notch  │ everyone." appears, │ gold rim on its edge,   │ it (soft radial│ off to the   │
       │         │ (easeInOut)      │ "Good" in gold      │ ring rides down to the  │ reveal from    │ window notch │
       │         │                  │ (spring)            │ window notch, 20→11 pt  │ top-centre)    │              │
```

Key frames (`renders/v2/launch-*.png`):
1. `t=0.26`: ring half-drawn around the camera, warm glow under the notch.
2. `t=0.46`: ring complete and glowing.
3. `t=0.72`: the notch has grown into the prompter, showing "**Good** morning, everyone." (the last script's
   first words, with the first word in gold).
4. `t=0.94`: a black window-sized slab with a gold rim, ring at its top centre (the most dramatic frame).
5. `t=1.12`: light spreads down from the ring, with a gold leading edge and paper behind it.
6. `t=1.75`: the Home window, at rest.

```
  ┌──────────────── menu bar ──────╮(◯)╭─────────────────┐     frame 2: ring around the camera
                                    ╰──╯
  ┌──────────────── menu bar ─╮ Good morning, everyone. ╭──┐   frame 3: the notch is the prompter
                              ╰─────────────────────────╯
            ╭────────────────────(◯)─────────────────────╮       frame 4: black slab, gold rim
            │                                            │
            │                  (black)                   │
            ╰────────────────────────────────────────────╯
```

**Implementation** (App/ owner): a borderless, transparent `NSWindow` covering `screen.frame` at level
`.statusBar + 1`, `sharingType = .none`, `ignoresMouseEvents = false` (to catch the skip click), and
`collectionBehavior = [.canJoinAllSpaces, .stationary]`. Its content is a `TimelineView(.animation)` drawing
`LaunchFrame` *without* the wallpaper and menu bar (those are only for renders), with the target rect = the
Home window's frame converted to view coordinates. At `t ≥ 1.16`, order the real Home window front at exactly
that frame (alpha 0 → 1 over 0.2 s), then close the launch window at 1.75. Use the real notch geometry from
`NSScreen.auxiliaryTopLeftArea/RightArea` (on a display without a notch, the ring draws at the menu bar's top
centre and the "notch" is a 196×32 black pill that grows from nothing).

### 7.2 Home (shown after the launch, before the editor)

Window 1180×780 (min 980×640), full-size content, transparent titlebar.

```
 ● ● ●                         ╭──(◯)──╮                     (◉ Hidden from screen share) (⌕) (⚙)   ← glass
                               ╰───────╯  ← window notch: hover = prompter preview, click = Go live
  ┌──────────────────────────────────────────┐   Continue where you left off      ← haloInk 13 Medium
  │ Good morning, everyone. Thanks for…      │   Q3 product update                ← .headline
  │ [smile — slide 1]                        │   For the leadership sync on Thursday
  │▍Over the next ten minutes I'll show you… │   4:22      612      41%           ← .readout
  │ Signups doubled after the redesign.      │   Run time  Words    Read so far
  │                (New York 18, page)       │   [ ◯ Go live ⌘↩ ]  [ Edit ]
  └──────────────────────────────────────────┘   ▶ Keynote is open. Slides will follow along.
                                                  🎙 MacBook Pro Microphone
  Scripts                                                                       Recent ⌄
  ┌────────┐ ┌────────┐ ┌ ─ ─ ─ ─┐ ┌────────┐ ┌────────┐
  │|Start  │ │ • ──── │   ⇩ Drop  │ We star…│ │ • Why… │    ← 196×128 sheets, 5 columns, gap 22/26
  │      + │ │ •──  + │ │ a file  │ │        │ │ • Sign…│
  └────────┘ └────────┘ └ ─ ─ ─ ─┘ └────────┘ └────────┘
  New script New talking Import     Investor   All-hands
  ⌘N         points ⇧⌘N  Keynote,…  2:26 · Yesterday
  …more sheets (scrolls)
```

- **Continue** is the most recently edited script that isn't finished. The page shows ~5 lines around where
  you left off. The left-off line gets `haloWash` plus a gold `CueMark` in the margin. With no scripts, the
  hero becomes a blank sheet ("Start typing" with a blinking caret) and the copy "Paste a script, or type
  one. Halo will read along with you."
- **Readouts**: run time, words, % read (or points covered for talking points). No labels anywhere else.
- **Status lines** only appear when true: slide sync ("Keynote is open…" / "PowerPoint is open…"), mic
  name. When the overlay *isn't* hidden from capture, the toolbar pill turns `skipped` orange: "Visible
  in screen share. Check".
- **Sheets**: "New script", "New talking points", and Import (dashed, drop target for .key/.pptx/.docx/.txt)
  come first, followed by recent scripts. Click → opens the editor with a **zoom from the sheet**
  (`matchedGeometryEffect` / `.navigationTransition(.zoom)`-style, `HaloMotion.stage`). Right-click → Rename,
  Duplicate, Delete. Hover → sheet lifts 2 pt (shadow grows); no scale.
- **Window notch hover** (`home-notch-hover-*.png`): after 250 ms of hover the notch drops open
  (`HaloMotion.settle`) into a 452 pt mini prompter showing the Continue script's next two lines, with
  "Click to go live ⌘↩" in its footer. Mouse-out closes it immediately.
- Keyboard: ⌘N new script, ⇧⌘N talking points, ⌘O import, ⌘↩ go live with Continue, arrows + ↩ to open a
  sheet, ⌘F search.

### 7.3 Editor ("the general screen")

```
 ● ● ● ┌──────────────────┐ (‹) Scripts      ╭─(◯)─╮      (≡ Script | ☰ Talking points) (〰 Follow voice ⌄) [◯ Go live ⌘↩]
       │ ⌕ Search         │                  ╰─────╯
       │▓Q3 product update│          Q3 product update                       ← New York Bold 30
       │ 4:22 Good morni… │          For the leadership sync on Thursday      ← SF 13 secondary (editable)
       │ Investor call…   │
       │ 2:26 We started… │          Good morning, everyone. Thanks for…      ← New York 19 / 1.5
       │ …                │          [smile — slide 1]                        ← New York Italic, tertiary
       │                  │        ▍ Over the next ten minutes I'll show…     ← left-off caret (gold)
       │ ◉ Hidden from    │          …
       │   screen share   │                612 words · About 4 min · Edited 2 min ago   ← caption, bottom centre
       └──────────────────┘
```

- Sidebar: the system inset glass sidebar (`NavigationSplitView` sidebar or `NSSplitViewController`), 268 pt.
  Rows are `RundownRow` (v2): title, then "4:22 · first line…". No numbering. Selected = neutral fill. A live
  script shows a lit `TallyLight` (now a small gold ring) after its title.
- The page is full-bleed white (`HaloColor.page`), with the text column ≤ 640 pt centred under the toolbar.
  It doesn't sit on a card.
- The toolbar uses system toolbar items (glass automatically on 26): back to Home (‹ Scripts), the mode
  switch (`HaloSegmented` or a native segmented `Picker`), a follow-mode menu (Voice / Steady / Manual,
  with SF Symbols), and **Go live** as the prominent item (`GoLiveButton`).
- No transport bar at the bottom, no readouts row. Words and length are a single caption at the bottom
  centre.
- **Go live transition**: the window notch lights (ring gold, `ignite`). The paragraph at the caret lifts
  (scale 0.97, opacity → 0) and moves up toward the window notch (`bloom`). At the same moment the real
  prompter drops from the hardware notch (`settle`). The window doesn't hide. While live, the toolbar Go live
  button shows "0:41 Stop ⌘." and the reading position is mirrored as a gold caret in the page margin.

### 7.4 Settings
Window 820×600 (`renders/v2/settings-*.png`). An inset sidebar of panes with SF Symbols (no coloured tiles):
**Prompter, Voice, Slides, Shortcuts, Privacy**. The pane title is `.title`. Groups are `haloSurface(.panel)`
with 44 pt rows separated by inset hairlines, a label on the left and a native control on the right
(Slider, `HaloSegmented` compact, `Toggle(...).toggleStyle(.halo)` = native small switch). The Prompter pane
starts with a live preview (MiniPrompter over a stand-in wallpaper).
- Prompter: Text size, Typeface (Rounded / Serif / Legible), Width, Show elapsed time, Mirror text for a
  beam-splitter glass, Position (Calibrate…), Play opening animation.
- Voice: Microphone (popup + dot meter `HaloLevelMeter`), Follow (Voice / Steady / Manual), Pace (wpm).
- Slides: Follow Keynote / PowerPoint; slide notes import.
- Shortcuts: rows with the shortcut as plain text on the right ("⌥ Space"), click to record.
- Privacy: Hidden from screen share (status + "Check now"), microphone and speech permissions.

### 7.5 Onboarding (4 scenes, `renders/v2/onboarding-1-*.png`)
Window 780×480. The prompter hangs from the top centre of the window like the real one. Text is
left-aligned at the bottom: title `.hero`, body SF 15 secondary, page dots on the left, Skip (quiet) and
one primary button on the right.
1. "Your script, right under the camera." / "Halo follows your voice word by word, so your eyes stay on the
   lens. Nobody watching your screen share can see it." → **Set up the microphone**
2. Microphone: permission request, then a live dot meter. "Say something." → "We can hear you." → **Continue**
3. Try it: the prompter in the window plays a 2-line sample. Reading it out loud moves the gold word. →
   **Continue**
4. Hidden check: run the invisibility check inline. Result: "Hidden from screen share." (green
   `eye.slash`) → **Start writing** (opens Home).
No countdown film leader. The ring countdown (`CountdownLeader`) is only used for the optional 3-2-1
before going live.

### 7.6 Rehearsal report
A sheet over the editor (not a separate themed window). Top: verdict in `.hero`, e.g. "4:12, 22 seconds
under." Then three `.bigNumber` readouts value-first (Time, Pace "142 wpm", Fillers "6"). Then the script
in New York with skipped passages underlined in `skipped` and fillers marked inline in tertiary. Buttons:
**Done** (primary), "Rehearse again" (secondary). Empty: "Nothing recorded yet. Go live once and the report
shows up here."

### 7.7 Menu bar menu
A template ring icon (unlit = outline ring; live = filled gold ring via a non-template image). The menu uses
native `NSMenu` items with SF Symbols, sentence case:
```
Go live with "Q3 product update"     ⌘↩
Stop                                  ⌘.      (when live)
────────────
Recent ▸  (5 scripts)
Follow ▸  Voice · Steady · Manual
────────────
Hidden from screen share ✓
Open Halo                             ⌘0
Settings…                             ⌘,
Quit Halo                             ⌘Q
```
No custom-drawn header with a tally light.

### 7.8 Invisibility result
A small sheet, 420 pt wide, with the result as one line in `.title` and an SF Symbol:
- `eye.slash` green: "Hidden from screen share." / "We took a screenshot the way Zoom does, and Halo
  wasn't in it."
- `eye` orange (`skipped`): "Visible in screen share." / one sentence on why, plus **Fix it** (primary).
- Permission needed: "Halo needs Screen Recording permission to check." / **Open System Settings**.
Show the captured thumbnail beside it, at 1/4 size, on a page surface.

### 7.9 Prompter overlay chrome (keep the black notch and gold word)
The prompter itself is liked, so its body doesn't change. Only the chrome around it follows v2:
- The ears and footer use SF 10.5–11 (tabular digits for time). **No mono, no caps, no tracking.**
- Live indicator = the lit ring (`HaloRing(lit: true, size: 9)`), not a red dot.
- Footer text in white at 42%: "Following your voice" / "Steady pace" / "Paused".
- Talking points: covered = `covered` green check, skipped = `skipped` amber dash. Current point is white, and
  the active word stays gold.
- Hover controls (pause, back, faster or slower) are SF Symbols on a white 10% capsule, not on glass (it's
  already black glass).

---

## 8. Components (Sources/Halo/Design)

| File | What |
|---|---|
| `Theme.swift` | `HaloColor`, `HaloSpace`, `HaloRadius`, `HaloElevation`, `HaloMotion`, `HaloFormat` (+ `aboutLength`) |
| `Typography.swift` | `HaloType` (`sf`, `expanded`, `compressed`, `serif`, `numeric`; v1 names mapped), `HaloTextStyle`, `.haloText`, `HaloFonts` (no-op) |
| `Components.swift` | v1 names restyled: `TallyLight` (= `LiveDot`), `Keycap` (= `ShortcutHint`, plain text), `SlateLabel` (sentence case), `Readout` (value-first), `GoLiveButton` (notch capsule), `NotchButtonStyle` (= `ConsoleKeyStyle`), `HaloButtonStyle` (capsules), `HaloSegmented`, `HaloToggleStyle` (native switch), `haloSurface`, `HaloRule`, `CueMark` (gold caret), `ModeGlyph` (SF Symbols), `HaloLevelMeter` (dots), `RundownRow` (= `ScriptRow`), `StageDirection` (= `EmptyState`), `CountdownLeader` (ring) |
| `Signature.swift` | `HaloRing`, `WindowNotch`, `MiniPrompter`, `ScriptPage`, `BlankPage`, `PageCaption`, `StatusItem`, `.haloGlass(in:)`, `GlassIconButton`, `\.haloSnapshot` |
| `Mockups.swift` | `HomeMock`, `EditorMockV2`, `SettingsMock`, `OnboardingMock`, `LaunchTimeline`, `LaunchFrame`, `Wallpaper` |
| `DesignPreview.swift` | `--design-snapshot=DIR` renderer, `ComponentSheet`, `Sample` content |

Snapshots capture real windows (`NSHostingView` + `cacheDisplay`) at 2×. `cacheDisplay` can't capture
Liquid Glass (glass samples the window server), so with `\.haloSnapshot` set, `.haloGlass` draws a static
approximation. In the running app it's real `glassEffect`.

---

## 9. Guidance for the implementers (do this in order)

1. **Global sweep (1 hour):** remove every `.textCase(.uppercase)` and positive `.tracking(...)` outside
   Design. Replace hard-coded broadcast copy with §3.4 copy (Rundown → Scripts, "ON AIR" → the live ring + time,
   "That's a wrap" → "Done", "Empty stage…" → "No scripts yet", "Cut" menu item → "Stop"). Change
   `MainWindow` background to `HaloColor.canvasNS`.
2. **App/**: add the launch window (§7.1), then show **Home first**. Home and Editor live in the same main
   window. Use a `NavigationStack`-style switch with the zoom transition from a sheet, and ‹ Scripts to go back.
   Keep `EditorSnapshots` working and add `--snapshot-home`.
3. **Editor/**: build from `EditorMockV2`. Drop the transport bar and the numbered rundown. Use the system
   sidebar and toolbar (glass for free). Put `GoLiveButton` in the toolbar. The NSTextView uses
   `HaloType.nsManuscript(19)` (now New York), with line height 1.5 and `HaloColor.ink`, and selection colour
   `haloWash`.
4. **Onboarding/**: rebuild the four scenes per §7.5. Delete the cold-open/film-leader visuals.
   `HaloMotion.reduceMotion` is declared in OnboardingView.swift today; move it into Theme.swift when you
   touch that file (and delete the extension there).
5. **Settings/**, **Rehearsal/**, **Integrations/InvisibilityResultView**: per §7.4, §7.6, §7.8. Use
   `haloSurface(.panel)` groups and native controls.
6. **Overlay/**: chrome only, per §7.9. `HaloPalette.accent` already matches the halo gold. Point `HaloPalette`
   at `HaloColor` names when convenient.
7. **StatusMenu**: native menu per §7.7. The menu bar icon is the ring.
8. Before calling a screen done: render it in light and dark, put it next to the v2 render, and check §3
   line by line.

---

## References

1. Banning Inter: why font defaults are the slop tell. https://aiskill.market/blog/banning-inter-the-font-tell
2. "Why is this font suddenly everywhere?" (Instrument Serif). https://www.inkl.com/news/why-is-this-font-suddenly-everywhere
3. Why AI brands are obsessed with serif fonts. https://www.creativebloq.com/design/fonts-typography/why-ai-brands-are-obsessed-with-serif-fonts · https://www.monotype.com/de/node/7630
4. AI has come for serif fonts. https://agtechdata.uga.edu/ai-has-come-for-serif-fonts/
5. Designers are punishing AI fonts in 2026. https://www.whatfontis.com/blog/designers-are-punishing-ai-fonts-in-2026-and-its-making-type-more-human/
6. WWDC25 "Meet Liquid Glass". https://developer.apple.com/videos/play/wwdc2025/219/
7. WWDC25 "Get to know the new design system". https://developer.apple.com/videos/play/wwdc2025/356/
8. WWDC25 "Build an AppKit app with the new design". https://developer.apple.com/videos/play/wwdc2025/310/
9. GlassEffectContainer docs. https://developer.apple.com/documentation/swiftui/glasseffectcontainer
10. glassEffectID(_:in:) docs. https://developer.apple.com/documentation/swiftui/view/glasseffectid(_:in:)
11. Morphing glass with glassEffectID. https://www.createwithswift.com/morphing-glass-effect-elements-into-one-another-with-glasseffectid/ · LiquidGlassReference https://github.com/conorluddy/LiquidGlassReference
12. MacRumors macOS Tahoe review. https://www.macrumors.com/2025/08/01/macos-tahoe-review
13. Macworld: Tahoe prioritises productivity over Liquid Glass. https://www.macworld.com/article/2862474/macos-tahoe-prioritizes-productivity-over-liquid-glass.html
14. HIG Typography. https://developer.apple.com/design/human-interface-guidelines/typography
15. WWDC20 "The details of UI typography". https://developer.apple.com/videos/play/wwdc2020/10175/
16. WWDC22 "Meet the expanded San Francisco font family". https://developer.apple.com/videos/play/wwdc2022/110381/
17. New York (2019 typeface). https://en.wikipedia.org/wiki/New_York_(2019_typeface) · Apple fonts https://developer.apple.com/fonts/
18. Apple forums: using SF in apps. https://developer.apple.com/forums/thread/719561 · https://developer.apple.com/forums/thread/767436
19. Behind the Design: Flighty. https://developer.apple.com/news/?id=970ncww4
20. Developer Spotlight: Halide Mark II. https://developer.apple.com/news/?id=wezczlc6
21. PetaPixel on Halide's custom type. https://petapixel.com/2017/05/31/halide-new-ios-camera-app-made-ex-apple-ex-twitter-duo
22. MacStories: Things 3, beauty and delight. https://www.macstories.net/reviews/things-3-beauty-and-delight-in-a-task-manager/
23. Cultured Code. https://culturedcode.com/
24. Linear: behind the latest design refresh (2026). https://linear.app/now/behind-the-latest-design-refresh
25. Linear: how we redesigned the Linear UI (2024). https://linear.app/now/how-we-redesigned-the-linear-ui
26. Benji Taylor, "Family Values". https://benji.org/family-values
27. Rauno Freiberg, "Invisible Details of Interaction Design". https://rauno.me/craft/interaction-design
28. Emil Kowalski, "Great animations". https://emilkowal.ski/ui/great-animations
29. WWDC23 "Animate with springs". https://developer.apple.com/videos/play/wwdc2023/10158/
30. Arc first launch ("black hole"). https://uxdesign.cc/why-the-arc-browser-is-the-chrome-replacement-ive-been-waiting-for-1e0a05da9fc9
31. Inverse: The Browser Company design interview. https://www.inverse.com/input/design/the-browser-company-arc-design-interview
32. Chrome adds an onboarding soundtrack (Arc/Dia precedent). https://piunikaweb.com/2026/11/19/google-is-giving-chrome-an-onboarding-soundtrack/
33. Teenage Engineering: constraints as aesthetic. https://blakecrosley.com/guides/design/teenage-engineering
34. Nothing OS 3.0 hands-on (dot font pulled back). https://beebom.com/nothing-os-3-0-hands-on-review
35. Platformer: Granola interview. https://platformer.news/granola-chris-pedregal-interview
36. Granola design philosophy (Sam Stephenson). https://www.cognitiverevolution.ai/calm-ai-for-crazy-days-inside-granola-s-design-philosophy-with-co-founder-sam-stephenson-newsletter/
37. Daring Fireball on (Not Boring) Camera. https://daringfireball.net/2025/10/not_boring_camera_and_adobe_project_indigo
38. MacStories Selects 2025. https://www.macstories.net/stories/macstories-selects-2025-recognizing-the-best-apps-of-the-year/
39. Sequel (App Store, 2.6 Liquid Glass redesign). https://apps.apple.com/us/app/sequel-media-tracker/id1630746993 · MacStories on Sequel 2.0 https://www.macstories.net/reviews/sequel-2-0-an-iphone-and-ipad-media-tracker-that-strikes-an-elegant-balance-between-form-and-function/
40. Apple Design Awards 2025. https://developer.apple.com/design/awards/2025/
41. Apple Design Awards 2026 winners. https://www.apple.com/newsroom/2026/06/apple-reveals-winners-of-the-2026-apple-design-awards/ · https://9to5mac.com/2026/06/02/apple-reveals-apple-design-awards-app-and-game-winners-for-2026/
42. Tide Guide's ADA (sky-matched palette). https://forbes.es/en/nautik-magazine/946677/this-is-the-tide-app-that-apple-just-awarded-a-prize-to/
43. App Store Awards 2025. https://www.apple.com/newsroom/2025/12/apple-unveils-the-winners-of-the-2025-app-store-awards · https://mobilesyrup.com/2025/12/04/vancouvers-essayist-wins-mac-app-of-the-year/
44. heise: Notchie notch teleprompter. https://heise.de/-11225629
45. Moody notch prompter. https://www.producthunt.com/products/moody-notch-prompter
46. Final Cut Pro browser (projects as thumbnails). https://support.apple.com/guide/final-cut-pro/verd00d3ae7/mac
47. HIG Launching. https://developer.apple.com/design/human-interface-guidelines/launching · HIG Onboarding https://developer.apple.com/design/human-interface-guidelines/onboarding
