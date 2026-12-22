# Preserve Mac display callbacks on unchanged batches, 2026-12-22

Candidate on top of 14G.6A and the 14G.6C experiment. Supersedes the recommendation to skip all unchanged grid paints. A caret-only change could omit viewWillDraw entirely, leaving the active input recorder waiting. A real cursor-cell invalidation preserved all 95 callbacks in an isolated AppKit window. Reuse caret geometry, enclose fractional boundaries and keep the original full synchronized repaint for visible diagonal box strokes (U+2571–U+2573). Both exceptions came from retained pixel mismatches.

- 18 focused checks and serial Swift tests passed (2,128 reported, 30 skips, plus 150 XCTest). Whisp 5d39c6e4 built against the candidate on macOS, iOS Simulator and visionOS Simulator.
- Zero mismatches across 21,349 controlled bitmap steps and the synthetic CLI comparison. At simulated 60 Hz the renderer used 78% less CPU for typing and 52–57% less for streaming than 8ada3c1. Tests repeated in reverse order with two fonts. These are renderer measurements, excluding transport and actual display.
- Compare signed private baseline and final builds in a visible MBP window before integration or pinning. No field acceptance or release claim. Avoid the no-paint intermediate build.
