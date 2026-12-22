# Mac Core Graphics scrolling, 2026-12-22

Whisp tested 7932404, which includes the 225960e synchronized output changes. Keep full invalidation when the history anchor changes. The layout ring follows absolute history positions, including negative ones when Whisp prepends a capture. A move between snapshot slots requires an identical retained buffer-line identity token and matching generation. Refresh the weak snapshot owner and local revision on each move. The existing context, text, image, bidirectional layout, selection and link checks still apply. No pixel copies or Metal changes.

## Qualification

- A paired 80 × 55 synthetic Codex 0.179.0 stream had 72 full scrolling paints. Prepared layout builds dropped from 3,960 to 600 and new single-segment Core Text lines from 3,242 to 501. The same 3,360 lines kept their identities and generations across moves. Partial paint counts were unchanged.
- The original regression rebuilt all 140 rows in the scroll, edit and trim sequence. The first candidate kept the original snapshot owner when a row moved. A round trip through older history built 10 layouts instead of eight. Both counts are covered in GlyphFallbackTests.
- 63 focused tests passed. Serial Swift tests reported 2,129 cases with 30 skips, plus 150 XCTest cases. The previous 21,349 controlled steps and 95 native callbacks passed. The new mixed scrolling fixture matched a cache-cleared reference on 2,856 candidate frames across two fonts and two scales. Whisp 5d39c6e4 compiled against identical candidate sources for Mac, iOS Simulator and visionOS Simulator.
- Optimized paired replay used the same synthetic input for all three versions in forward and reverse order. At simulated 60 Hz streaming renderer thread CPU fell 30.4% with system mono and 43.2% with JetBrains Mono from 225960e, or 71.4% and 72.0% from 8ada3c1. All 20,472 checked repaints across versions and 20, 60 and 120 Hz matched the independent cache-cleared view. Timing includes frame preparation, cursor updates, submission and drawing. It excludes parsing, reference rendering, transport and presentation.

## Synchronized output

Only completed batches on the Mac Core Graphics mirror path qualify. Keep observer ranges unchanged and narrow drawing only when the previous damage was submitted to AppKit. Preserve paragraph and overhang expansion and the ten-row cap. An unchanged batch still needs a real, pixel-enclosed cursor repaint so the input recorder receives its display callback. The earlier no-paint prototype could report a false typing stall after 250 ms. Keep the conservative fallback for diagonal strokes, stacked ink, scrolling and uncertain damage.

## Field check

The M5 MacBook Pro ran two private optimized Whisp 5d39c6e4 clients with identical numeric probes comparing 8ada3c1 to 7932404. The original helper and bridge remained running. The tester reported smooth typing, scrolling and selection on both. The original signed client was restored. No release was made.

In the first five consecutive seconds with 20–40 paints per second during each manual pass, 140/140 baseline draws and 20/137 candidate draws covered all 55 rows. At 50–120 paints per second during scrolling, almost every draw was full in both builds. Mean paint CPU was 3.53 ms and 1.00 ms, respectively. These are post-hoc activity bands. Content and scrolling speed differed. The quiet foreground comparison averaged about 9% of one CPU core in each client. Do not extrapolate the renderer delta to total CPU or battery life.
