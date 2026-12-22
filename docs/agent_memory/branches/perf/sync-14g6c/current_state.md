# Unchanged synchronized mirror grids, 2026-12-22

Stacked on perf/sync-14g6 at de86f20. The original small-span change remains separately testable. This revision distinguishes unknown damage from verified unchanged visible rows, omits just the redundant Mac Core Graphics grid invalidation, and still delivers the cursor and main effects. No parsing shortcuts or protocol-specific byte matching.

The Studio passed 17 focused checks, the serial suite (2,127 reported with 30 skips and 150 XCTest cases), and downstream Whisp 5d39c6e4 builds for Mac and both simulators. Zero bitmap mismatches in 15,473 controlled paired steps and a 3,406-paint CLI comparison against de86f20. In a separate offscreen AppKit window all 80 cursor checks passed. The 20 pending edits or exposures still painted, the 60 cursor-only steps caused no grid paint.

A separate identical-stream three-build replay at simulated 60 Hz reduced renderer thread CPU for typing by 79–80% and streaming by 49–57% versus 8ada3c1, using two fonts and reversed run order. This excludes transport, input processing, system compositing and the rest of the application. Await visible-window validation before either branch is integrated or pinned.
