# Mac partial repaint and glyph overhang

When a glyph extends above its row, drawing or erasing the row can leave the
retained bitmap different from a full repaint. Conversely, clearing a row
can remove ink contributed by an unchanged neighbor. Tests reproduced both
cases in the Core Graphics path at the SwiftTerm revision used by Whisp
1.0.184 (`5d92346653e0cc4413ffb850335f807fcafbfb9d`).

## Behavior

The Mac snapshot records possible overhang as it copies a row. It remembers
old and new ink through cursor snapshot refreshes until frame preparation.
A changed row with a non-ASCII scalar gets room above as well as the
existing space below. A changed row with multi-scalar text gets a full
viewport paint because stacked marks can cross multiple rows. Unchanged
neighbors and more distant multi-scalar rows can contribute under the
existing clip in their original order. Unrelated ordinary edits can still
request a small rectangle.

The scalar classification is a conservative rule for the cases exercised,
not a measurement of every font's ink. Unusual fonts with ASCII overhang
or single scalars extending multiple rows remain unproven. The change leaves
terminal update notifications, synchronized-output refresh policy, UIKit
and Metal drawing alone.

## Verification

The new retained-bitmap test failed four assertions on the previous renderer.
The focused HistoryFramePreparationTests suite passes all ten tests, including
erasure through a cursor update and a plain edit with unrelated accents.

The optimized Studio AppKit fixture uses a hidden window with simulated
visibility. It clips each draw to the prepared region and compares the
result to a full paint of the same snapshot. A mismatch resets the retained
pixels to the reference so one failure cannot contaminate later counts.
The comparisons exclude the separate caret view. Inputs are synthetic.

| Matched frames | Frames per renderer | Old mismatches | New mismatches |
| --- | ---: | ---: | ---: |
| System monospace, ordinary edits and neighbors | 4,676 | 262 | 0 |
| Synchronized output and mixed transitions | 6,741 | 0 | 0 |
| Bundled JetBrains Mono Nerd Font Mono, 12 and 16 pt at 2× | 3,882 | 40 | 0 |

System tests include four font sizes, neighboring edits at 1× and 2×,
history, selection, alternate screens, resize and bidirectional text.
Bundled tests include all printable non-space ASCII scalars and tall
combining marks. The counts describe deliberate stress cases.

## Cost

On an 80 × 55 grid, the median thread CPU time for preparation and drawing
a bottom edit rose from 47.4 to 53.7 µs. With an unchanged complex mark
elsewhere it rose from 49.0 to 64.9 µs. Changing the complex mark itself
took 957.7 µs versus 661.1 µs in the single such frame per launch.
The ordinary stress fixtures requested 354 full paints, up from 258.
The synchronized and mixed fixtures kept 5,915 full paints and 84 steps
without a paint. A synchronized bottom edit still requested 55 rows.

Timings use four launches per version in ABBA BAAB order, dropping the
first 127 frames of each launch before taking medians. They exclude input
parsing, transport, scheduling and onscreen presentation. Live performance
and arbitrary font coverage remain open.

## Integration checks

The debug package build and serial suite passed. Swift Testing reported
2,120 tests in 205 suites with 30 skips logged. XCTest reported 150 tests
with zero failures. WhispMac, Whisp in the iOS simulator configuration and
WhispVision in the visionOS simulator configuration built against an
isolated copy of the candidate. No running application was replaced.
