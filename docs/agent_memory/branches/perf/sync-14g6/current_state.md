# Synchronized mirror repaint candidate, 2026-12-22

Based on 8ada3c1. Only Mac Core Graphics mirrors can narrow a completed synchronized batch. Use the previous snapshot only when the view submitted its damage to AppKit. Keep the original notification range. Expand revised rows for paragraphs and neighbors, with at most ten rows after expansion. Preserve full damage when uncertain, including no revisions, expiry or explicit refresh.

- All 15 focused tests passed. Full serial Swift run passed (2,125 reported with 30 skips, plus 150 XCTest). Whisp 5d39c6e4 built for macOS, iOS Simulator and visionOS Simulator against the local source.
- Optimized retained versus full paint checks had zero pixel mismatches in 11,417 paired steps, 3,882 bundled-font steps and 174 extra steps including sixel and expiry. AppKit covered both disjoint edits in 20/20 paired submission checks.
- An isolated CLI replay with synthetic output had 3,364 matched paint pairs across two fonts and three grouping rates. At simulated 60 Hz, preparation plus drawing CPU fell 35–40% for typing and 50–58% for streaming. No whole-client CPU claim. Empty batches still request full repaint.
- Hold off on promoting or changing the Whisp pin until a visible client comparison. Check cursor motion, exposure and scrollback in addition to CPU. The native cursor is separate from the terminal bitmap.
