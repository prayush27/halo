# How Halo follows your voice

This is the long version of the README's [How it works](../README.md#how-it-follows-your-voice) section. All of the code lives in `Sources/HaloCore`, which has no UI dependencies. The numbers come from `swift run -c release HaloChecks`.

## The problem

The tracker gets a stream of recognizer updates and, after each one, has to answer one question: *which script word will the speaker say next?* The app scrolls to that word and highlights it.

That's harder than it sounds, because the input lies in several ways at once:

- **Partial results revise themselves.** The recognizer might send "I sit right under your", then "I sit right under you're camera", then a final "I sit right under your camera". The same words arrive many times, and earlier words change.
- **Words are wrong.** Homophones (*their/there*, *to/two*), near misses (*quarterly/quarter lee*), dropped words, inserted words, and truncated words in partials (*intern…* for *international*).
- **Formats differ.** The script says "$5M in 2026", and the recognizer hears "five million dollars in twenty twenty six".
- **People don't read in order.** They skip a sentence, re-read a line, restart mid-sentence, ad-lib for a while, and jump to the next paragraph because they're running long.

A follower that looks for the next expected word, fuzzily, moving forward only, handles a clean read and falls apart at the first skip. That's the "greedy fuzzy" baseline in the benchmark: 17.5 words of mean error, against Halo's 1.0.

## 1. Spoken form

The script and everything the recognizer hears go through the same canonicalizer, `SpokenForm`:

- Numbers, currency, percentages, ordinals and years become words: `$5` → `five dollars`, `2026` → `twenty twenty six`, `3rd` → `third`.
- Contractions and common abbreviations expand.
- Fillers (*um*, *uh*) are dropped from what's heard.
- Stage directions in `[brackets]` are skipped entirely. The speaker isn't expected to say them.

After this step, both sides are sequences of the same kind of token, and one script word may map to several tokens. The tracker works in token space and maps back to display words at the end.

## 2. Word similarity

Two tokens are compared with the maximum of four signals:

| Signal | Example | Score |
|---|---|---|
| Exact | `camera` / `camera` | 1.0 |
| Phonetic key (a compact Metaphone-style consonant skeleton) | `their` / `there`, `write` / `right` | 0.85 (0.7 for 1-letter keys) |
| Edit distance, bounded (1 edit up to 5 letters, 2 up to 8, 3 beyond) | `quarterly` / `quartely` | 1 − d / length |
| Truncated prefix (partials cut words off) | `intern` / `international` | 0.6 + 0.3 × prefix share |

Anything under 0.55 counts as no match. Similarities are cached per heard string, and the vocabulary is bucketed by length so that most pairs are never compared.

## 3. Weighting words

Matching *the* tells you almost nothing about where someone is; matching *quarterly* tells you a lot. Each script token gets an IDF weight computed over sentences:

```
idf(w)    = log(1 + S / df(w)) / log(1 + S)        S = sentences, df = sentences containing w
weight(w) = clamp(0.45 + 0.75 · idf(w), 0.45, 1.2)  stop words fixed at 0.3
```

A match contributes `weight × similarity`.

## 4. Alignment

On every update, the tracker rebuilds the **tail**: the last 12 heard tokens across segments. It rebuilds it from scratch because partials can revise earlier words.

It aligns that tail against a window of the script with **Smith–Waterman local alignment**, the dynamic program biologists use to find where a short read fits inside a long genome:

- match: `+ recency × weight × similarity`
- substitution (heard word ≠ script word): `− 0.15 × recency`
- heard gap (ad-lib or recognizer insertion): `− 0.35 × recency`
- script gap (dropped or skipped word): `− 0.30 × recency`
- recency = `exp(−age / 4)`, where age is how many tokens ago the word was heard

The recency weighting matters. An alignment is judged mostly by the last few words, so old evidence from before a skip doesn't anchor the tracker to the old spot.

Each cell carries bookkeeping along with the score: where the alignment starts, the number of matches, the matched weight, the matches *beyond* the current position, and the substitutions. The best cell per end position becomes a **candidate**: "the speaker's next word is `q`."

The cost is O(tail × window) with tiny constants, about 12 × 150 cells. One update on a 5,000-word script takes **0.065 ms on average and 0.096 ms at p99** on an M2.

## 5. Policy: when to move

The alignment proposes; a separate policy decides. Three alignments run so that a jump can never borrow matches that the current position already explains:

1. **Continuity**: the script from 12 tokens behind to 40 ahead. A candidate anchored at the current position may advance, if:
   - it has enough new evidence per word advanced (one stop word can move one word; bigger steps need content words or ≥3 agreeing matches);
   - it respects a rate cap: every word advanced needs a heard word, with an occasional dropped word allowed.
2. **Jump ahead / re-read behind**: the wide window, 60 tokens back to 90 ahead, with the region near the current position excluded. A jump needs:
   - ≥3 matched words, matched weight ≥1.9 and match density ≥0.6;
   - a score that beats the best local explanation by a clear margin;
   - a small distance penalty, larger backward than forward.
3. **Global re-acquire**: runs only if nothing local explains the latest words, which is what a paragraph skip looks like.
   - A bigram and skip-gram index over the whole script votes for diagonals (script index − heard index).
   - The top 4 candidates are aligned with stricter thresholds (≥4 matches, weight ≥2.6, density ≥0.65).
   - If two far-apart candidates score about the same (a repeated phrase), the tracker **waits for more words** instead of guessing.

A jump commits right away only if the evidence is strong (≥5 matches, high weight, high density). Otherwise it becomes **pending**, and the next update has to agree with it. The tracker keeps following locally in the meantime.

When nothing qualifies, the tracker **holds** and lowers its confidence. That's what happens during an ad-lib. In the "ad-lib 10 words" scenario, the highlight moves forward by at most 2 words across all 16 seeds.

Small backward moves are ignored, since they're usually just the recognizer revising a partial. A manual move (arrow keys, click) resets the tail with a barrier, so speech from before the move can't pull the tracker back.

## 6. Talking points (`PointsTracker`)

In points mode there's no script to align against. Each bullet is a set of keywords, and the speaker covers it in their own words.

- Points and speech are canonicalized, then lemmatized with `NLTagger` (*wasting* → *waste*), with stop words dropped. Keywords are IDF-weighted across the points, and generic presenter words (*talk*, *thing*, *today*) count less.
- Credit for a point is the weighted share of its keywords heard in a sliding window of recent speech. A keyword can be heard as an exact lemma, as a recognizer typo, or as a close `NLEmbedding` word neighbor (partial credit). When a sentence embedding is available, a semantic similarity score is added.
- The current point is preferred. A later point needs stronger evidence, and covering it marks the earlier uncovered ones as *skipped* (they stay visible). Speech that covers one point is consumed, so a single sentence can't check off two points.

Result: 95–100% of paraphrased points are checked off (84% with a noisy recognizer), with zero false check-offs in every gated scenario, including off-topic chatter and asides that reuse a point's words.

## The benchmark

`Sources/HaloChecks/Simulator.swift` turns a *speaker behavior* into recognizer output, using a deterministic seeded RNG:

- **Behaviors:** read a range, ad-lib, pause, manual move.
- **Recognizer noise:** about 10% substitutions (homophones and near misses), 4% drops and 2% insertions.
- **Partials:** cumulative, and they revise their last words.
- **Finals:** every 6–16 words.

Each word spoken carries the **ground-truth position**, and the tracker's answer is compared against it after every update.

Metrics per scenario:

- **mean |error|**: words between the tracker and the truth, over the whole run;
- **p95** and **≤2 words**: the same, outside the recovery windows right after a skip;
- **recover**: words spoken after a skip until the tracker is within 2 words of the truth;
- **drift**: the furthest the tracker moved forward during an ad-lib;
- **badjump**: updates more than 8 words off, outside recovery windows.

Each scenario has pass thresholds, and `HaloChecks` exits non-zero if any gated scenario fails, so CI catches regressions.

The two baselines in `Baselines.swift` run on the same scenarios and seeds:

- **naive exact**: looks for an exact match within the next 4 words;
- **greedy fuzzy, forward-only**: fuzzy word matching with ±5-word resync, written from descriptions of typical open-source followers rather than copied from any of them.

### Limits

- The recognizer is simulated. Real recognizers fail in correlated ways (accents, names, crosstalk) that a per-word noise model doesn't capture. Treat the numbers as a regression gate and a comparison between approaches, not as accuracy on your voice.
- The hardest case is a phrase that appears several times followed by a skip (p95 of 7 words). The ambiguity check makes the tracker wait instead of jumping to the wrong copy, which costs a few words of latency.
- The text normalization is tuned for English.
