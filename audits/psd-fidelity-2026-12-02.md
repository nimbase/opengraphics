# PSD compositor fidelity audit: 04.psd

Date: 2026-12-02. Suites: 68, all passing.

## Why this audit exists

The 2026-10-05 audit pins the three committed fixtures: every pixel off by
more than 8 lies inside a text rect, so fidelity is a solved problem *on
those files*. This audit repeats the measurement on `tests/data/04.psd`
(untracked local file, real Photoshop, Dec 2025, 1764x1009 RGB8, 26 layers
including 3 text layers, a full-canvas SoftLight layer and a smart layer
with an Add Noise stack). It does not match, and the point of this document
is to say exactly which parts of the mismatch are understood.

## Measurement

Per pixel over the full canvas, `renderDocument(doc)` against the stored
composite. "Off" means any channel (including alpha) differs by more than 8.

| setup | exact match | pixels off by > 8 | worst delta |
| --- | --- | --- | --- |
| full render | 2% | 1,059,910 | 35 |
| full-canvas `sLit` layer hidden | 5% | 378,799 | (not re-measured) |
| all hidden layers forced visible | — | 1,613,920 | — |

Sample pixels (render vs stored): (10,10) 117,133,188 vs 100,115,178;
(500,500) 240,227,212 vs 236,221,202; (1700,900) 109,129,195 vs 93,114,186.
The render is systematically a few levels lighter almost everywhere.

## Attribution

**~681K pixels: the documented SoftLight split.** Layer 11 covers nearly
the whole canvas (`-110,-98,1914,1151`) in SoftLight at 46% opacity over an
Add Noise stack. Our SoftLight follows the W3C spec; Photoshop's is an
approximation of it, and the two disagree by small amounts that a
full-canvas layer at half opacity spreads over 38% of the canvas. Hiding
that one layer drops off8 from 1,059,910 to 378,799. The roadmap records
this as a deliberate divergence with an exhaustive differential pin; this
measurement quantifies its cost on a real file and does not reopen it.

**~86–262K pixels: text layers.** Inside `TySh` rects, the known composer
gap from the October audit (Photoshop's text composite is not a function of
the stored layer data). Layer 10 is a 1164x434 Difference-blend text layer.

**Residual clusters: unexplained, and not pursued further.** With SoftLight
hidden and text rects excluded, ~292K pixels still differ in three
localised regions (top band, right column, mid patch). Ruled out, in order:
layer effects (only layer 23 has any, all disabled but a color overlay),
raster and vector masks (layer 0's vector mask overscans the canvas, so it
is a no-op), knockout (all zero), Blend If (no blocks), advanced blending
(all defaults), group blending (every folder is pass-through), layer order
(validated by fixtures), hidden-layer handling (forcing layers 8/21 visible
makes the total *worse*, 1.6M, confirming both sides exclude them
correctly), and blend math (Normal is exact). A Normal stack over the
stored pixels at (10,10) cannot produce the stored value, so the file's
composite is inconsistent with its own stack there — stale composite or an
unknown Photoshop behavior, neither of which is actionable without
Photoshop as oracle. No renderer change follows from this section.

## Two bugs this analysis actually fixed

**Strict `SoLd` parsing missed every real smart stack.** The descriptor
sits 8 bytes into the block but the block carries 1–3 trailing bytes after
it, and `parseVersionedDescriptor` rejects trailing bytes. All four
`SoLd` blocks in this file failed to parse, so `filtersOfLayer` returned
none everywhere and the mask-mixing path could never trigger on a real
file. Both it and `placedIdOfLayer` now parse prefix-tolerant via
`parseBlockDescriptor` + `PlacedBlockPrefixLen`, with a regression test
carrying trailing bytes. Verified here: layer 11's Add Noise stack parses
and its placed id matches the `FEid` item exactly.

**Per-filter evaluation is declined, with the reasoning recorded.**
Photoshop stores smart-object pixels already filtered, so evaluating a
filter stack onto stored pixels would double-apply. The `FEid` unfiltered
source plus mask mixing is the correct render path and is implemented;
re-running filter algorithms has no fidelity payoff and no oracle. The
 Roadmap `## Still open` section carries this decision.
