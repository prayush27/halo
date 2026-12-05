# Halo design v4: Light

v3 was right about restraint and wrong about richness: Home read as a notes app. v4 keeps every v3 rule (system type, black + white light + one red, no cards/pills/caps labels/stat tiles, no themes) and adds the thing v3 was missing: **a source of light**. A halo is a ring of light. Halo's camera is the light source of the whole app.

The rest of this doc is binding for every surface. Read v3 (DESIGN-v3.md) for the rules that still apply; v4 overrides it where they differ.

## The idea in one line

The camera lens sits at the top of the window like a real object; light falls from it onto your words. Going live, that light turns red and breathes with your voice.

## Never

- Gradient blobs, MeshGradient, purple/blue glows, sparkles, "AI" anything.
- Bundled or trendy fonts. Only SF Pro (Display/Text/Rounded) and New York.
- Uppercase or mono labels, eyebrow text, stat-tile rows, card grids, white rounded cards.
- Glass on content (rows, editor text, script). Glass on glass. More than one tinted control.
- Studio/broadcast theming or jargon.
- Motion that loops forever without meaning (the only loop is the live breath, driven by real mic level).

## Materials and depth

| Token | Value | Use |
|---|---|---|
| `void` | #050506 | Window background (deeper than v3's #0E0E10) |
| `stage` | radial light from the lens: white 7% at the lens → 0 at ~520 pt, `.plusLighter` | The light the camera casts on Home |
| `glass` | #000000 | The notch and every replica |
| `grain` | 2.5% monochrome noise, tiled, generated once in code | Over `void` so black reads as material, not a flat fill |
| `rim` | white 7%, 1 px, top edge only | The single highlight that separates layers (instead of cards) |
| `shadow` | two stacked: 1 pt @ 40% black + 24 pt @ 25% black | Under floating objects only |
| `ink` / `ink2` / `ink3` | #F5F5F2 / 56% / 32% white | Text |
| `tally` | #FF3B2F | Live, recording, destructive. The ONLY tinted control is Go live |

Liquid Glass (macOS 26 APIs): only on the navigation layer: the floating control cluster (Go live, Practice, more), the sidebar if used, the tour caption, transient HUDs. One `GlassEffectContainer` per cluster; `glassEffectID` morphs between states. `.buttonStyle(.glassProminent).tint(tally)` for Go live; `.buttonStyle(.glass)` for the rest.

## Type scale (system only, big jumps)

| Role | Face | Size / weight |
|---|---|---|
| Launch title "Halo" | SF Pro Display | 88 pt Semibold, tracking −2.5 |
| Script title on the stage | SF Pro Display | 40 pt Semibold, tracking −1 |
| Script text on the stage | SF Pro Display / user's prompter face | 24 pt Medium, light falloff |
| List row title | SF Pro Text | 14 pt Semibold |
| Body/UI | SF Pro Text | 13 pt |
| Secondary | SF Pro Text | 12 pt `ink2` |
| Hero number | SF Pro Rounded | 72 pt Semibold, monospaced digits |

## The lens (the hero object)

Drawn in code, top-centre of the main window, hanging from the title bar edge:
- The notch shape (v3 `NotchShape`) in `glass`, ~210×36 collapsed.
- Inside it, right of centre like the real hardware: a camera lens 9 pt across — concentric radial gradients (black rim, deep blue-black iris #0B0F1A, a smaller dark pupil), one tiny off-centre specular dot (white 70%, 1.5 pt) and a faint second reflection. It must look like glass, not a cartoon.
- A tiny LED beside the lens: off (white 6%) normally; green (#30D158) while the camera records in Practice — this mirrors the real hardware LED, so it is the one allowed non-red colour, and only then.
- Light: the `stage` radial falls from the lens down over the window. Lines nearer the lens read brighter (the preview text uses the falloff).
- Pointer parallax: the lens specular moves ±1.5 pt opposite the pointer; the light cone shifts ≤8 pt. Springs (response 0.6, damping 0.85). Off with Reduce Motion.
- Live: the light turns red at 5% and breathes with the real mic level (scale 1 → 1.04). Not a loop: no voice, no breath.

## Motion

- UI spring 0.42/0.82; notch open 0.42/0.8, close 0.4/1.0 (v0.3 values).
- Content lags container 60–80 ms, rising 4–6 pt, de-blurring from 6 pt to 0 (blur-to-sharp replaces bare fades).
- Glass materializes (`glassEffectTransition(.materialize)`), never fades.
- Reduce Motion: 0.2 s crossfades, no parallax, no blur, no breath.

## Launch (≤ 1.6 s, every cold launch; full version first launch + after update, 0.6 s short version otherwise)

1. 0.00 — The window is `void`. The lens is already there (the notch shape at the top). Nothing else.
2. 0.05–0.35 — The lens wakes: the specular dot fades up and the `stage` light blooms down from it (ease-out), like a lamp warming.
3. 0.20–1.05 — "Halo" assembles in the light, under the lens: per-glyph `TextRenderer`, ~70 ms stagger, each glyph blur(8→0) + opacity + rise 10 pt on a snappy spring, weight settling Light→Semibold.
4. 1.00–1.20 — One specular sweep crosses the word once (masked linear highlight), as if the lens light passed over it.
5. 1.15–1.60 — Hand-off: the title shrinks and rises toward the title bar while the stage content (preview, list, glass cluster) rises in with blur-to-sharp, staggered 40 ms; the glass cluster materializes last.
Any key or click jumps to the end. Reduce Motion: 0.25 s crossfade. Must also render frame-by-frame via `--snapshot-launch=DIR` for review.

## Home (the main window, ~1040×680, resizable)

Layout, not cards:
- **Top centre:** the lens.
- **Stage (centre-left, the big area):** the selected script, typeset large in the light: title 40 pt, then the first ~5 lines at 24 pt with the light falloff (brightest near the lens). The first word carries the white luminance highlight + bloom (it's the product). Under the title, one quiet line of metadata: "1:20 · 212 words · practised 3 times" (ink2, 12 pt).
- **Library (a quiet column on the left, ~260 pt):** script titles (14 pt Semibold) + duration, no previews, no separators; hover = 5% fill, selected = 8% fill with the `rim`. A plain "New script" text button at the top; search by typing. Practice takes for the selected script appear under it as a small film strip of real video thumbnails (first frame of each take, 16:10, 6 pt continuous corners, date under it) — real content, not decoration. No takes: nothing (no empty-state art).
- **Glass cluster (bottom centre, floating 24 pt above the edge):** `Go live` (glassProminent, tally, ⌘↩) · `Practice` (glass, camera symbol, ⌥⌘↩) · `Edit` (glass) · `…` (glass, menu). Morphs with `glassEffectID` when a session starts (Go live → Stop with the timer).
- **Top right:** settings gear only.
- Grain over everything; `rim` on the library column edge.
- Every target the tour needs is tagged with `.tourAnchor(TourStop)` (see Tour).

## First-run tour (after the first launch animation, once; Help ▸ Replay tour)

A spotlight over the real Home window: the window dims (black 58%), a hole with continuous corners springs (response 0.5, damping 0.82) from target to target; one glass caption with one sentence and a quiet "Skip tour". Steps advance when the user *does the thing* (with a plain "Next" fallback):
1. **The lens.** "Your script lives up here, right under your camera." → the real hardware notch on their screen opens for 1.5 s showing "Hello." (the wow moment), then closes. Advance on click.
2. **Your scripts.** "Everything you write is kept here." Advance on click.
3. **Write.** "Type or paste anything. Halo follows your voice, not a timer." Advance on Next.
4. **Go live.** "Press ⌘↩ here, or ⌃⌥⌘P from any app." Advance when they press it (it really goes live with the welcome script for 4 s with the simulated speaker, then stops).
5. **Practice.** "⌥⌘↩ films a run so you can watch yourself back." Advance on Next.
Finish: the dim lifts with a soft bloom from the lens; "You're ready." in the notch for 1.2 s.
Settings gets a TipKit popover the second time Home opens (system TipKit look, not restyled).

## Other surfaces

Editor, Settings, the rehearsal report and Practice playback adopt: `void` + grain, the lens at the top where the window has one, the type scale above, glass only for their floating controls, blur-to-sharp entrances. No new layouts beyond that.
