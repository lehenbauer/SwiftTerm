# Prepared Mac Core Graphics rows | 2026-12-21

Whisp d01d138d pins SwiftTerm 10dabb490e49ab2da7d254159b9ff2b70fa18c7d. The Mac renderer reuses prepared text, the cell map and up to 32 box-drawing items when the same snapshot row, revision, position and render inputs still apply. They share the existing layout's bounds and lifetime. A miss rebuilds row information and still checks for an identical layout. Every requested region is painted. No changes to Metal, UIKit or transport.

## Verification

- Swift build and serial tests passed locally. Swift Testing reported 2,116 tests, including 30 skip notices, and XCTest ran 150 with zero failures. The focused run passed 56 tests. An optimized private Mac build and iOS and visionOS simulator builds passed.
- The public fork revision resolved in four clean downstream checkouts. WhispMac, iOS simulator and visionOS simulator built. Four measured-font checks and five native Sidebar cases passed.
- On the M5 MacBook Pro, the original and candidate optimized Mac objects matched at all 25 bitmap checkpoints in one synthetic fixture and 36 in another. Cases included text edits, scrolling, mixed scripts, selection, theme, fonts, resize, appearance changes, forced hidden drawing and reattachment.
- At 80 × 55, six launches per build averaged 2.118 → 1.128 ms of process CPU for one edit with full repaint. Replaying identical content took 2.186 → 2.219 ms, full rewrites 4.988 → 5.017 ms and a one-row clip 0.120 → 0.123 ms. A separate four-launch comparison rotating through 17 edited rows averaged 2.954 → 2.199 ms. The 38-row case saved 9% and the 55-row case cost 2% more. These are feed and drawing costs.
- With 32 synthetic panes and six rounds of replacement, heap cost averaged about 84 KiB extra per visible pane and under 4 KiB hidden, detached or closed.
- Three 45-second live samples of the foreground client averaged 14.11%, 8.75% and 9.37% of one core across original, candidate and restored original. The baseline varied substantially. These samples cannot isolate a percentage improvement for the application.
- The WebAssembly browser job still fails at TerminalInspection.swift lines 164 and 186, reproduced in the preceding revision's job. Simulator compilation does not establish device behavior.
- Optimized builds restarted on two Macs. Signatures, dependency checkouts, client and helper paths, helper revisions and bridge listeners were verified. The second foreground comparison went from 8.18% to 8.75% of one core over 45 seconds each. Total CPU showed no consistent change. No human visual check on this revision yet.

## Additional experiment

An isolated release-mode prototype retained the Core Text run attributes too. All eight synthetic runs per fixture produced identical bitmap hashes. It saved about 0.14 ms per full redraw with one edited row and 0.086 ms with 17 edited rows, with about 86 KiB additional live heap per visible test pane. The latter gain is under 4% of drawing CPU for that case. This prototype remains outside the pin.
