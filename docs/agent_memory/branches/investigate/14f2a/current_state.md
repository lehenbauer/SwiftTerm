# Mac Core Graphics viewport layouts | 2026-12-21

Private qualification candidate based on 4507b1fa. Only macOS Core Graphics reuses long layouts. Every requested paint, current segment geometry, and all glyph and background passes still run. Reuse requires matching layout input and renderer context. Retain one line per viewport slot, up to 256 slots, 9–512 UTF-16 units and at most 32 glyph runs per entry. Hide, occlusion, detachment and shutdown discard the entries.

- Swift build and serial full tests passed, 2,114 Swift Testing and 150 XCTest. Optimized WhispMac and debug iOS and visionOS simulator builds passed with a private local SwiftTerm package.
- Four optimized AppKit runs in original/candidate/candidate/original order agreed on 25 bitmap comparisons including forced hidden draw, reattach, selection, theme, scroll, Unicode, font and replay. The 80×55 JetBrains Mono Nerd Font Mono fixture changed one row and forced a full draw 400 times. Mean process CPU over that loop fell from 1.943 to 0.847 seconds.
- With 32 synthetic terminals, incremental live heap averaged about 461 KiB per shown pane and 17 KiB hidden. Forced drawing while hidden did not restore the allocation. Six replacements kept the difference stable. This is workload-specific.
- Before the final context-generation guard, the user verified typing, selection, scrolling and hide/show on an uninstrumented build. Whole Whisp client CPU averaged 18.9%, 14.8%, 18.0% of a core over three 45-second runs. Focus varied and a shell split closed before the last sample. Use as directional evidence only. Final guard qualified by automated tests and native fixtures.
- Both apps returned to ordinary builds. No published revision or dependency pin change in this experiment.
