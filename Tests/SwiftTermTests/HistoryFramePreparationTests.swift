#if os(macOS)
import AppKit
import Testing
@testable import SwiftTerm

/// Exercises the snapshot owner's real CG frame decision, including cases
/// where independent appearance changes and live output share one frame.
@MainActor
struct HistoryFramePreparationTests {
    private func prepare(_ view: TerminalView) -> TerminalView.PreparedFrame? {
        view.renderOwner.prepareFrame(viewState: FrameViewState(view: view))
    }

    private func makeView() -> TerminalView {
        let view = TerminalView(frame: CGRect(x: 0, y: 0, width: 640, height: 320))
        let rows = view.terminalDimensions.rows
        for index in 0..<(rows * 4) {
            view.feed(text: "line \(index)\r\n")
        }
        _ = prepare(view)
        view.scrollTo(row: 0)
        _ = prepare(view)
        view.withTerminal { terminal in
            #expect(terminal.buffer.yBase - terminal.buffer.yDisp >= terminal.rows)
            terminal.clearUpdateRange()
        }
        return view
    }

    @Test func liveSelectionChangesWithPendingTextDamageRepaintTheWholeGrid() throws {
        let view = TerminalView(
            frame: CGRect(x: 0, y: 0, width: 640, height: 320), font: nil,
            terminalOptions: TerminalOptions(cols: 80, rows: 10, scrollback: 40),
            initialGeometry: .grid(cols: 80, rows: 10), autoResizeGrid: false)
        view.configureForTmuxMirror()
        view.feed(text: "top\u{1b}[10;1Hbottom")
        _ = try #require(prepare(view))
        view.feed(text: "A")
        let small = try #require(prepare(view)?.region)
        #expect(small.height < view.bounds.height)
        view.selectAll()
        view.feed(text: "B")
        let selected = try #require(prepare(view))
        #expect(selected.region == view.bounds)
        view.selectNone()
        view.feed(text: "\u{1b}[10;1H")
        let cleared = try #require(prepare(view))
        #expect(cleared.region == view.bounds)
        view.feed(text: "C")
        #expect(try #require(prepare(view)?.region).height < view.bounds.height)
    }

    /// Compare the retained backing surface after partial paints to a clean
    /// repaint, including ink outside the cells that supplied the text.
    @Test func partialPaintPreservesOverhangingGlyphs() throws {
        let font = NSFont.monospacedSystemFont(ofSize: 16, weight: .regular)
        let cell = TerminalView.cellMetrics(font: font, backingScale: 2)
        let bounds = CGRect(x: 0, y: 0, width: cell.width * 24, height: cell.height * 14)
        let view = TerminalView(frame: bounds, font: font)
        view.configureForTmuxMirror()
        view.resize(cols: 24, rows: 14, preservingTerminalModes: true)

        func surface() throws -> CGContext {
            let bitmap = try #require(CGContext(
                data: nil, width: Int(bounds.width * 2), height: Int(bounds.height * 2),
                bitsPerComponent: 8, bytesPerRow: Int(bounds.width * 8),
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            bitmap.scaleBy(x: 2, y: 2)
            return bitmap
        }
        func paint(_ bitmap: CGContext, _ rect: CGRect) {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: bitmap, flipped: false)
            bitmap.saveGState()
            bitmap.clip(to: rect)
            view.draw(rect)
            bitmap.restoreGState()
            NSGraphicsContext.restoreGraphicsState()
        }

        let actual = try surface(), expected = try surface()
        let actualPixels = try #require(actual.data)
        let expectedPixels = try #require(expected.data)
        let bytes = actual.bytesPerRow * actual.height
        let start = "\u{1b}[7;1H"
        view.feed(text: "\u{1b}[?25l" + start + "abc")
        _ = try #require(prepare(view))
        paint(actual, bounds)
        func check(_ text: String, _ label: String, cursorRefresh: Bool = false) throws {
            view.feed(text: text)
            if cursorRefresh { view.updateCursorPosition() }
            let region = try #require(prepare(view)?.region)
            paint(actual, region)
            paint(expected, bounds)
            let mismatch = memcmp(actualPixels, expectedPixels, bytes) != 0
            #expect(!mismatch, "Partial paint differed on \(label)")
            if mismatch { memcpy(actualPixels, expectedPixels, bytes) }
        }

        try check(start + "Å", "accent above row")
        try check(start + "a", "accent erased", cursorRefresh: true)
        try check(start + "g\u{301}\u{30e}", "stacked accents")
        try check("\u{1b}[5;1H", "move above accents")
        try check("X", "unchanged glyph contributes from below")
        try check(start + "g\u{323}\u{324}\u{332}", "marks below row")
        try check("\u{1b}[8;1H", "move below marks")
        try check("Y", "unchanged glyph contributes from above")
        try check(start + "a", "erase marks", cursorRefresh: true)
        try check(start + "a" + String(repeating: "\u{302}", count: 8), "tall stack")
        try check("\u{1b}[4;1H", "move several rows above stack")
        try check("Z", "distant unchanged marks")
        try check(start + "a", "erase tall stack", cursorRefresh: true)

        // AppKit may paint the newest snapshot for both outstanding clips.
        view.requestFullDisplayRefresh()
        view.submitFrameDraw(try #require(prepare(view)))
        paint(actual, bounds)
        let first = try batch(view, "\u{1b}[2;1HÅ")
        view.submitFrameDraw(first)
        let quiet = try #require(prepare(view))
        #expect(quiet.region == nil)
        view.submitFrameDraw(quiet)
        let second = try batch(view, "\u{1b}[12;1HB")
        view.submitFrameDraw(second)
        for frame in [first, second] {
            let clip = try #require(frame.region)
            #expect(clip.height < bounds.height)
            paint(actual, clip)
        }
        paint(expected, bounds)
        #expect(memcmp(actualPixels, expectedPixels, bytes) == 0)
    }

    @Test func cursorRefreshPreservesDamageUntilTheNextFrame() throws {
        let view = TerminalView(frame: CGRect(x: 0, y: 0, width: 640, height: 320))
        let start = "\u{1b}[7;1H"
        view.feed(text: start + "abc")
        _ = try #require(prepare(view))
        view.feed(text: start + "Å")
        let accent = try #require(prepare(view)?.region)
        #expect(accent.height == 3 * view.cellDimension.height)
        view.feed(text: start + "a")
        view.updateCursorPosition()
        #expect(try #require(prepare(view)?.region) == accent)
        view.feed(text: start + "b")
        #expect(try #require(prepare(view)?.region).height == 2 * view.cellDimension.height)
    }

    @Test func plainEditsRemainLocalWithAccentsElsewhere() throws {
        let view = TerminalView(frame: CGRect(x: 0, y: 0, width: 640, height: 320))
        view.feed(text: "a\u{301}\u{30e}\u{1b}[8;1Hplain")
        _ = try #require(prepare(view))
        view.feed(text: "X")
        let changed = try #require(prepare(view)?.region)
        #expect(changed.height <= 2 * view.cellDimension.height)
    }

    private func batchView() throws -> TerminalView {
        let view = TerminalView(
            frame: CGRect(x: 0, y: 0, width: 640, height: 320), font: nil,
            terminalOptions: TerminalOptions(cols: 80, rows: 20, scrollback: 40),
            initialGeometry: .grid(cols: 80, rows: 20), autoResizeGrid: false)
        view.configureForTmuxMirror()
        view.feed(text: "\u{1b}[?25l\u{1b}[7;1Hready")
        view.submitFrameDraw(try #require(prepare(view)))
        return view
    }

    private func batch(_ view: TerminalView, _ text: String) throws -> TerminalView.PreparedFrame {
        view.feed(text: "\u{1b}[?2026h" + text + "\u{1b}[?2026l")
        return try #require(prepare(view))
    }

    @Test func synchronizedMirrorSubmitsOnlyRevisedRowsAndKeepsFullNotification() throws {
        let view = try batchView()
        view.notifyUpdateChanges = true
        let first = try batch(view, "\u{1b}[7;1HX")
        let height = view.cellDimension.height
        #expect(try #require(first.region).height == 3 * height)
        #expect(first.mainEffects.rangeChanged == FrameChangedRange(start: 0, end: 19))
        view.submitFrameDraw(first)
        let bottom = try batch(view, "\u{1b}[20;1HY")
        #expect(try #require(bottom.region).height == 2 * height)
        view.submitFrameDraw(bottom)
        let top = try batch(view, "\u{1b}[1;1HZ")
        #expect(try #require(top.region).height == 2 * height)
    }

    @Test func ordinaryTerminalKeepsFullSynchronizedRedraw() throws {
        let view = TerminalView(frame: CGRect(x: 0, y: 0, width: 640, height: 320))
        view.feed(text: "ready")
        view.submitFrameDraw(try #require(prepare(view)))
        let frame = try batch(view, "X")
        #expect(frame.region == view.bounds)
    }

    @Test func synchronizedMirrorRequiresConsecutiveSubmissions() throws {
        let view = try batchView()
        let abandoned = try batch(view, "X")
        #expect(try #require(abandoned.region).height < view.bounds.height)
        let next = try batch(view, "\u{1b}[14;1HY")
        #expect(next.region == view.bounds)
        view.submitFrameDraw(next)
        view.feed(text: "\u{1b}[3;1HZ")
        view.updateCursorPosition()
        let afterCursor = try batch(view, "\u{1b}[10;1HA")
        #expect(afterCursor.region == view.bounds)
        view.submitFrameDraw(afterCursor)
        let recovered = try batch(view, "B")
        #expect(try #require(recovered.region).height < view.bounds.height)
    }

    @Test func interruptedBatchCannotNarrowEvenWithAFollowingCompleteBatch() throws {
        let view = try batchView()
        view.feed(text: "\u{1b}[?2026hA")
        view.withTerminal { $0.expireSynchronizedOutput() }
        let ended = try batch(view, "B")
        #expect(ended.region == view.bounds)
        view.submitFrameDraw(ended)
        let next = try batch(view, "C")
        #expect(try #require(next.region).height < view.bounds.height)
        view.submitFrameDraw(next)
        view.feed(text: "\u{1b}[?2026hD")
        view.withTerminal { $0.updatePixelGeometry(cellWidth: 17, cellHeight: 31) }
        #expect(try #require(prepare(view)).region == view.bounds)
    }

    @Test func synchronizedCursorUpdatesKeepDisplayCallbacksWithCellDamage() throws {
        let view = try batchView()
        view.notifyUpdateChanges = true
        let caret = try #require(view.caretView)
        let cell = try #require(view.cellDimension)
        for (row, col, visible) in [(7, 2, true), (12, 7, true), (12, 7, false), (8, 1, true)] {
            let show = visible ? "h" : "l"
            let frame = try batch(view, "\u{1b}[39m\u{1b}[49m\u{1b}[0m\u{1b}[\(row);\(col)H\u{1b}[?25\(show)")
            #expect(frame.mainEffects.rangeChanged == FrameChangedRange(start: 0, end: 19))
            view.applyFrameSideEffects(frame.mainEffects)
            view.updateCursorPosition(from: frame.cursor, rowCount: frame.cursorRowCount)
            view.submitFrameDraw(frame)
            #expect(frame.region == caret.frame.integral.intersection(view.bounds))
            #expect((caret.superview === view) == visible)
            #expect(caret.frame.origin.x == CGFloat(col - 1) * cell.width)
            #expect(caret.frame.origin.y == view.frame.height - CGFloat(row) * cell.height)
        }
        let empty = try batch(view, "")
        #expect(empty.region == caret.frame.integral.intersection(view.bounds))
        view.submitFrameDraw(empty)
        let edit = try batch(view, "A")
        #expect(try #require(edit.region).height == 3 * cell.height)
    }

    @Test func synchronizedDiagonalStrokesKeepFullGridUntilErased() throws {
        let view = try batchView()
        for stroke in ["╱", "╲", "╳"] {
            for text in ["\u{1b}[6;2H" + stroke, "\u{1b}[6;2H", "\u{1b}[7;1H!", "\u{1b}[6;1H\u{1b}[2K"] {
                let frame = try batch(view, text)
                #expect(frame.region == view.bounds)
                view.submitFrameDraw(frame)
            }
            let next = try batch(view, "A")
            #expect(try #require(next.region).height < view.bounds.height)
            view.submitFrameDraw(next)
        }
    }

    @Test func quietPreparationsPreserveOnlySubmittedRows() throws {
        let view = try batchView()
        view.notifyUpdateChanges = true
        for n in [0, 1, 2, 0] {
            for _ in 0..<n {
                let quiet = try #require(prepare(view))
                #expect(quiet.region == nil)
                view.submitFrameDraw(quiet)
            }
            let frame = try batch(view, "\u{1b}[8;2HA")
            #expect(try #require(frame.region).height == 3 * view.cellDimension.height)
            #expect(frame.mainEffects.rangeChanged == FrameChangedRange(start: 0, end: 19))
            view.submitFrameDraw(frame)
        }

        // Preparing without submitting a changed frame must still invalidate
        // the baseline, even when a quiet tick follows it.
        _ = try batch(view, "\u{1b}[16;1HD")
        let quiet = try #require(prepare(view))
        #expect(quiet.region == nil)
        view.submitFrameDraw(quiet)
        let next = try batch(view, "\u{1b}[4;1HE")
        #expect(next.region == view.bounds)
    }

    @Test func quietPreparationCannotAcknowledgeChangedSnapshot() throws {
        let view = try batchView()
        view.feed(text: "\u{1b}[12;1HX")
        view.withTerminal { $0.clearUpdateRange() }
        for _ in 0..<2 {
            let quiet = try #require(prepare(view))
            #expect(quiet.region == nil)
            view.submitFrameDraw(quiet)
        }
        let next = try batch(view, "\u{1b}[3;1HY")
        #expect(next.region == view.bounds)
        view.submitFrameDraw(next)
        let recovered = try batch(view, "Z")
        #expect(try #require(recovered.region).height == 3 * view.cellDimension.height)
    }

    @Test func cursorOnlyBatchCannotHideUnsubmittedOrPendingTextDamage() throws {
        let view = try batchView()
        _ = try batch(view, "X")
        let afterDrop = try batch(view, "")
        #expect(afterDrop.region == view.bounds)
        view.submitFrameDraw(afterDrop)
        view.feed(text: "\u{1b}[10;1HY")
        let pending = try batch(view, "\u{1b}[3;1H")
        #expect(try #require(pending.region).height == 3 * view.cellDimension.height)
        view.submitFrameDraw(pending)
        view.selectAll()
        let selection = try batch(view, "")
        #expect(selection.region == view.bounds)
        view.submitFrameDraw(selection)
        let whileSelected = try batch(view, "")
        #expect(whileSelected.region == view.bounds)
    }

    @Test func synchronizedMirrorKeepsUncertainAndExplicitDamage() throws {
        let view = try batchView()
        func full(_ text: String) throws {
            let frame = try batch(view, text)
            #expect(frame.region == view.bounds)
            view.submitFrameDraw(frame)
        }
        view.requestFullDisplayRefresh()
        try full("")
        view.withTerminal { $0.refresh(startRow: 7, endRow: 7) }
        try full("\u{1b}[8;1H")
        try full("\u{1b}[1;1HX\u{1b}[19;1HY")
        try full("\u{1b}[4;1HX\u{1b}[12;1HY") // Eleven rows with padding.
        view.withTerminal { $0.refresh(startRow: 2, endRow: 4) }
        try full("Z")
        view.requestFullDisplayRefresh()
        try full("R")
        try full("\u{1b}[20;1H\r\nS")
        try full("g\u{301}\u{30e}")
        try full("\u{1b}[20;1H\u{1b}[2K")
        view.selectAll()
        try full("A")
        view.selectNone()
        try full("B")
        try full("\u{1b}[?1049hC")
        try full("\u{1b}[?1049lD")
    }

    @Test func unrelatedLiveOutputHasNoHistoryRegion() throws {
        let view = makeView()
        let before = view.visibleRowsText(0..<view.terminalDimensions.rows)
        view.feed(text: "unseen live output")
        let frame = try #require(prepare(view))
        #expect(frame.region == nil)
        #expect(view.visibleRowsText(0..<view.terminalDimensions.rows) == before)
    }

    @Test func selectionChangeAndUnrelatedOutputStillRepaint() throws {
        let view = makeView()
        view.withTerminal { terminal in
            view.selection.setSelection(
                start: Position(col: 0, row: terminal.buffer.yDisp),
                end: Position(col: 4, row: terminal.buffer.yDisp))
        }
        view.feed(text: "unseen live output")
        let frame = try #require(prepare(view))
        #expect(frame.region == view.bounds)
    }

    @Test func explicitRefreshAndLiveOutputStillRepaint() throws {
        let view = makeView()
        view.requestFullDisplayRefresh()
        view.feed(text: "unseen live output")
        let frame = try #require(prepare(view))
        #expect(frame.region == view.bounds)
    }

    @Test func changedLiveRowOverlappingViewportStillRepaints() throws {
        let view = makeView()
        let bottom = view.withTerminal { $0.buffer.yBase }
        view.scrollTo(row: bottom - 2)
        _ = prepare(view)
        view.feed(text: "\u{1b}[1;1HX")
        let frame = try #require(prepare(view))
        #expect(frame.region == view.bounds)
    }

    @Test func capacityTrimAtOldestHistoryRowRepaintsChangedViewport() throws {
        let view = TerminalView(
            frame: CGRect(x: 0, y: 0, width: 640, height: 320), font: nil,
            terminalOptions: TerminalOptions(cols: 80, rows: 10, scrollback: 40),
            initialGeometry: .grid(cols: 80, rows: 10), autoResizeGrid: false)
        for index in 0..<100 { view.feed(text: "line \(index)\r\n") }
        view.scrollTo(row: 0)
        _ = prepare(view)
        let before = view.visibleRowsText(0..<10)
        let anchor = view.withTerminal { $0.buffer.linesTop }
        view.feed(text: "another line\r\n")
        let frame = try #require(prepare(view))
        #expect(view.withTerminal { $0.buffer.yDisp == 0 && $0.buffer.linesTop > anchor })
        #expect(view.visibleRowsText(0..<10) != before)
        #expect(frame.region == view.bounds)
    }

    @Test func frozenFrameCannotConsumePendingHistoryRefresh() throws {
        let view = makeView()
        view.feed(text: "\u{1b}[?2026h")
        view.requestFullDisplayRefresh()
        view.feed(text: "unseen live output")
        #expect(prepare(view) == nil)
        view.feed(text: "\u{1b}[?2026l")
        let frame = try #require(prepare(view))
        #expect(frame.region == view.bounds)
    }
}
#endif
