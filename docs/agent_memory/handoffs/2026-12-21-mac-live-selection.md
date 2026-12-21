# Mac live selection and output

Whisp 2dd1e12a pins SwiftTerm 49badf761026d594a253ab94dd703e9ebdc98337.

## Cause and correction

At the bottom of a Core Graphics terminal a pending text interval took precedence over a change to selection, highlighted links, blinking text or the palette. A one-row write could leave the other 54 rows displaying stale selection colors. The history and appearance-only paths already account for this. The live Mac path now repaints the viewport for the mixed case and keeps the text range reported to observers. Metal and UIKit are unchanged.

## Evidence

- The new regression failed at both selection assertions on the old renderer. The corrected implementation passed 86 focused tests. The serial package run reported 2,117 Swift Testing cases with 30 skipped tests and 150 XCTest cases with zero failures.
- The Studio AppKit fixture applied each prepared region to a retained bitmap and compared it to a full paint after each frame. Both 89f8a94 and 10dabb4 had two mismatches in 377 mixed frames and 24 in 109 selection-heavy frames. The correction had zero in both. Full paints increased from 269 to 271 and from 61 to 85 respectively. The bitmap excludes the separate caret subview.
- Another 450 bottom-row edits were split equally before, during and after a stable selection. All matched the reference. None caused a full redraw.
- These are synthetic correctness checks. The separate experiments narrowing cursor and synchronized-output updates are excluded. Measuring their potential benefit needs a visible, active client.
- Whisp built for macOS, iOS simulator and visionOS simulator using both the local candidate and the published pin. Four fresh dependency checkouts resolved the exact revision. Whisp's native Mac press and drag fixture passed 70 checks against the pinned debug library. All five selected Sidebar cases, four font checks and 14 pin tests passed.
- Optimized builds restarted on both Macs. The source revision, dependency checkout, code signature, executable paths, helper and bridge listeners checked out on each. The sessions were locked, so visual acceptance remains open.
- The WebAssembly browser job still fails at TerminalInspection.swift lines 164 and 186 with Embedded Swift encoder and decoder errors. Confirmed in both the previous and current pin workflows.
