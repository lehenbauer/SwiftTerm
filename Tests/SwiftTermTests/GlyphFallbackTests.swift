//
//  GlyphFallbackTests.swift
//  SwiftTermTests
//
//  Covers the host glyph-fallback hook: candidate selection against the
//  requested face, run batching, style stability, cache invalidation, and
//  caret parity.
//

import Foundation
import Testing
@testable import SwiftTerm

#if os(macOS)
import AppKit

/// A provider that claims a configurable scalar set and hands out one stable
/// font instance, the way the contract requires.
private final class MockFallbackProvider: TerminalGlyphFallbackProvider, @unchecked Sendable {
    var claimed: Set<UInt32>
    var policy: TerminalGlyphPlacementPolicy
    var generation: UInt64 = 1
    let font: NSFont

    init (claiming scalars: Set<UInt32>,
          policy: TerminalGlyphPlacementPolicy = TerminalGlyphPlacementPolicy(placement: .icon)) {
        claimed = scalars
        self.policy = policy
        font = NSFont(name: "Apple Symbols", size: 12)
            ?? NSFont(name: "Zapf Dingbats", size: 12)
            ?? NSFont.systemFont(ofSize: 12)
    }

    func placementPolicy (for scalar: Unicode.Scalar) -> TerminalGlyphPlacementPolicy? {
        claimed.contains(scalar.value) ? policy : nil
    }

    func fallbackFont (forPointSize size: CGFloat) -> CTFont? {
        font as CTFont
    }
}

@Suite("GlyphFallback")
@MainActor
struct GlyphFallbackTests {
    @Test func preparedRowsFollowSnapshotAndLayoutLifetime() throws {
        let view = makeView(cols: 40)
        let cache = view.coreGraphicsRenderCache
        var snapshot = TerminalSnapshot()
        var builds = 0
        func draw(_ absolute: Int = 0) throws -> (ViewLineInfo, CTLine?) {
            view.withTerminal { terminal in
                _ = snapshot.refresh(terminal: terminal, viewState: FrameViewState(view: view),
                                     selection: .empty, deferBidiTypesetting: false)
            }
            let row = try #require(snapshot.rows.first)
            let context = try #require(snapshot.renderContext)
            cache.prepareRows(count: 4, context: context)
            return cache.prepareRow(row, absoluteRow: absolute, viewportRow: 0,
                                    context: context, hasKittyPlacements: false) {
                builds += 1
                return view.textBuilder.buildAttributedString(row: row, absoluteRow: absolute, context: context)
            }
        }

        let text = "│ prepared text e\u{301} and cells"
        view.feed(text: text)
        let original = try draw()
        let hit = try draw()
        #expect(builds == 1)
        #expect(hit.1 != nil && hit.1 === original.1)
        #expect(hit.0.boxDrawings.map(\.column) == [0])
        #expect(hit.0.segments[0].utf16ToCellOrdinal == original.0.segments[0].utf16ToCellOrdinal)
        #expect(!(hit.0.segments[0].attributedString is NSMutableAttributedString))

        weak var previous = snapshot.rows.first
        snapshot = TerminalSnapshot()
        #expect(previous == nil)
        _ = try draw()
        #expect(builds == 2)
        view.feed(text: "\r" + text)
        let rewrite = try draw()
        #expect(builds == 3)
        #expect(rewrite.1 === hit.1)
        view.feed(text: "\rX")
        let edited = try draw()
        #expect(builds == 4)
        #expect(edited.0.boxDrawings.isEmpty)
        #expect(edited.1 !== rewrite.1)
        _ = try draw(1)
        #expect(builds == 5)
        cache.clearColors()
        _ = try draw(1)
        #expect(builds == 6)
        cache.discardRowLayouts()
        _ = try draw(1)
        _ = try draw(1)
        #expect(builds == 7)
    }

    @Test func preparedRowsFollowScrollingLines() throws {
        let view = makeView(cols: 40)
        let cache = view.coreGraphicsRenderCache
        let snapshot = TerminalSnapshot()
        var builds = 0

        func paint() throws -> [String] {
            view.withTerminal { terminal in
                _ = snapshot.refresh(terminal: terminal, viewState: FrameViewState(view: view),
                                     selection: .empty, deferBidiTypesetting: false)
            }
            let context = try #require(snapshot.renderContext)
            cache.prepareRows(count: snapshot.rowCount, context: context)
            return snapshot.rows.enumerated().map { index, row in
                let absolute = snapshot.yDisp + index
                let (info, _) = cache.prepareRow(row, absoluteRow: absolute, viewportRow: index,
                                                 linesTop: snapshot.linesTop,
                                                 context: context, hasKittyPlacements: false) {
                    builds += 1
                    return view.textBuilder.buildAttributedString(row: row, absoluteRow: absolute, context: context)
                }
                return info.segments.map { $0.attributedString.string }.joined().trimmingCharacters(in: .whitespaces)
            }
        }

        func line(_ n: Int) -> String { "scrolling line \(n)" }
        view.feed(text: (0..<4).map(line).joined(separator: "\r\n"))
        #expect(try paint() == (0..<4).map(line))
        #expect(builds == 4)
        // Older history is prepended at negative logical positions.
        let inserted = view.withTerminal { terminal in
            terminal.prependScrollbackCapture(byteArray: Array("older line one\r\nolder line two".utf8)[...])
        }
        #expect(inserted == 2)
        view.scrollTo(row: 0)
        #expect(try paint() == ["older line one", "older line two", line(0), line(1)])
        #expect(snapshot.linesTop == -2)
        #expect(builds == 6)
        view.scrollTo(row: 2)
        #expect(try paint() == (0..<4).map(line))
        #expect(builds == 8)
        builds = 0

        // Mix a scroll and an in-place edit in one frame. Only two lines survive.
        view.feed(text: "\r\n" + line(4) + "\u{1b}[2;1Hchanged line two\u{1b}[K\u{1b}[4;1H")
        #expect(try paint() == [line(1), "changed line two", line(3), line(4)])
        #expect(builds == 2)
        // Cross the scrollback limit and recycle the storage several times.
        for n in 5...36 {
            view.feed(text: "\r\n" + line(n))
            let visible = try paint()
            if n >= 6 { #expect(visible == ((n - 3)...n).map(line)) }
        }
        #expect(snapshot.linesTop > 0)
        #expect(builds == 34)
        // One frame can also scroll several rows.
        view.feed(text: "\r\n" + line(37) + "\r\n" + line(38))
        #expect(try paint() == (35...38).map(line))
        #expect(builds == 36)
    }

    @Test func preparedRowsRespectDynamicContentAndPolicy() throws {
        let view = makeView(cols: 48)
        let provider = MockFallbackProvider(claiming: [Self.nerdIcon])
        view.glyphFallbackProvider = provider
        view.feed(text: "glyph \u{EA61} │ \u{1b}[5mblinking\u{1b}[0m cells")
        let snapshot = TerminalSnapshot()
        view.withTerminal { terminal in
            _ = snapshot.refresh(terminal: terminal, viewState: FrameViewState(view: view),
                                 selection: .empty, deferBidiTypesetting: false)
        }
        let row = try #require(snapshot.rows.first)
        let cache = view.coreGraphicsRenderCache
        var style = SnapshotStyle.empty
        func rebuilt(kitty: Bool = false, count: Int = 4) -> Bool {
            let context = SnapshotRenderContext(viewState: FrameViewState(view: view), style: style,
                                                ansiColors: snapshot.ansiColors, cols: 48)
            cache.prepareRows(count: count, context: context)
            var built = false
            _ = cache.prepareRow(row, absoluteRow: 0, viewportRow: 0, context: context,
                                 hasKittyPlacements: kitty) {
                built = true
                return view.textBuilder.buildAttributedString(row: row, absoluteRow: 0, context: context)
            }
            return built
        }
        #expect(rebuilt())
        #expect(!rebuilt())
        provider.generation += 1
        #expect(rebuilt())
        style.textBlinkVisible = false
        #expect(rebuilt())
        #expect(!rebuilt())
        style.commandActive = true
        #expect(rebuilt())
        style.linkHighlightRange = [.init(row: 0, range: 0..<5)]
        #expect(rebuilt())
        #expect(rebuilt())
        style.linkHighlightRange = nil
        style.selectionActive = true
        style.selectionEnd = Position(col: 4, row: 0)
        #expect(rebuilt())
        #expect(rebuilt())
        style.selectionActive = false
        #expect(rebuilt())
        #expect(!rebuilt())
        #expect(rebuilt(kitty: true))
        #expect(rebuilt())
        row.images = [SnapshotImage(TerminalView.AppleImage(
            image: NSImage(size: NSSize(width: 1, height: 1)), width: 1, height: 1, onCol: 0))]
        #expect(rebuilt())
        #expect(rebuilt())
        row.images.removeAll()
        #expect(rebuilt())
        #expect(rebuilt(count: 0))
        #expect(rebuilt(count: 0))
        #expect(rebuilt())
        for (text, cacheable) in [(String(repeating: "─", count: 32), true),
                                  (String(repeating: "─", count: 33), false),
                                  ("a full block █ with text", false),
                                  ("a wide 字 with text", false)] {
            view.feed(text: "\r\u{1b}[2K" + text)
            view.withTerminal { terminal in
                _ = snapshot.refresh(terminal: terminal, viewState: FrameViewState(view: view),
                                     selection: .empty, deferBidiTypesetting: false)
            }
            #expect(rebuilt())
            #expect(rebuilt() == !cacheable)
        }
    }

    @Test func viewportLayoutChecksCompleteInput() {
        let cache = CoreGraphicsRenderCache()
        cache.prepareRows(count: 300, contextIdentity: 1)
        let text = NSMutableAttributedString(string: "0123456789", attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)])
        let run = ViewLineSegment(column: 0, columnWidth: 1, characterCount: text.length,
                                  attributedString: text, utf16ToCellOrdinal: Array(0..<text.length))
        func draw() -> CTLine {
            cache.singleSegmentLine(row: 0, segments: [run])!
        }
        let original = draw()
        #expect(original === draw())
        text.replaceCharacters(in: NSRange(location: 8, length: 1), with: "Z")
        let edited = draw()
        #expect(original !== edited)
        text.addAttribute(.foregroundColor, value: NSColor.orange, range: NSRange(location: 7, length: 3))
        let colored = draw()
        #expect(edited !== colored)
        text.addAttribute(.font, value: NSFont.systemFont(ofSize: 16), range: NSRange(location: 9, length: 1))
        let changedFace = draw()
        #expect(colored !== changedFace)
        #expect(changedFace === draw())
        #expect(cache.singleSegmentLine(row: 256, segments: [run]) == nil)
        #expect(cache.singleSegmentLine(row: 255, segments: [run]) != nil)
        #expect(cache.singleSegmentLine(row: 0, segments: [run, run]) == nil)
        #expect(changedFace !== draw())
        let fresh = draw()
        cache.prepareRows(count: 1, contextIdentity: 1)
        #expect(fresh !== draw())
        text.mutableString.setString("12345678")
        #expect(cache.singleSegmentLine(row: 0, segments: [run]) == nil)
        text.mutableString.setString(String(repeating: "a", count: 513))
        #expect(cache.singleSegmentLine(row: 0, segments: [run]) == nil)
        #expect(cache.singleSegmentLine(row: 0, segments: []) == nil)
    }

    @Test func equalFontDescriptorsDoNotAliasDifferentFacesInsideARow() throws {
        let cache = CoreGraphicsRenderCache()
        cache.prepareRows(count: 1, contextIdentity: 1)
        let first = CTFontCreateWithName("Menlo-Regular" as CFString, 13, nil)
        let second = CTFontCreateWithGraphicsFont(CTFontCopyGraphicsFont(first, nil), 13, nil, nil)
        // Foundation can intern attributed runs. Test the font retained at
        // the layout boundary, then simulate a renderer generation change.
        var suppliedFonts: [NSFont] = []
        func draw(_ face: CTFont, _ value: String) throws -> CTLine {
            let text = NSMutableAttributedString(string: value, attributes: [
                .font: NSFont.systemFont(ofSize: 13)])
            text.addAttribute(.font, value: face, range: NSRange(location: 8, length: 1))
            suppliedFonts.append(try #require(text.attribute(.font, at: 8, effectiveRange: nil) as? NSFont))
            let run = ViewLineSegment(column: 0, columnWidth: 1, characterCount: text.length,
                                      attributedString: text, utf16ToCellOrdinal: Array(0..<text.length))
            return try #require(cache.singleSegmentLine(row: 0, segments: [run]))
        }
        let original = try draw(first, "01234567\u{00c5}9")
        let repeated = try draw(first, "01234567\u{00c5}9")
        #expect(original === repeated)
        let replaced = try draw(second, "01234567\u{00c5}9")
        if suppliedFonts[0] !== suppliedFonts[2] { #expect(replaced !== original) }
        cache.prepareRows(count: 1, contextIdentity: 2)
        let regenerated = try draw(second, "01234567\u{00c5}9")
        #expect(regenerated !== replaced)
        let canonicallyEqual = try draw(second, "01234567\u{212b}9")
        #expect(canonicallyEqual !== regenerated)
    }

    @Test func sameReplayReusesLayoutAndProviderReplacementInvalidatesIt() throws {
        let view = makeView(cols: 40)
        let cache = view.coreGraphicsRenderCache
        let text = "test fallback \u{EA61} for longer rows"
        let provider = MockFallbackProvider(claiming: [Self.nerdIcon])
        view.glyphFallbackProvider = provider
        view.feed(text: text)
        func render() throws -> CTLine {
            let segments = try renderFirstRow(view).segments
            let context = SnapshotRenderContext(viewState: FrameViewState(view: view),
                                                style: .empty,
                                                ansiColors: view.withTerminal { $0.ansiColors },
                                                cols: 40)
            cache.prepareRows(count: 4, contextIdentity: context.identity)
            return try #require(cache.singleSegmentLine(row: 0, segments: segments))
        }
        let original = try render()
        view.feed(text: "\r" + text)
        let replay = try render()
        #expect(original === replay)
        provider.generation += 1
        let regenerated = try render()
        #expect(regenerated !== replay)
        view.glyphFallbackProvider = nil
        let regular = try render()
        #expect(regular !== original)
        view.glyphFallbackProvider = provider
        let restored = try render()
        #expect(restored !== regular)
        view.feed(text: "\u{1b}[2J")
        let cleared = try render()
        #expect(cleared !== restored)
    }

    @Test func viewportLayoutsExpireOnVisibilityChangesAndShutdown() throws {
        let view = makeView(cols: 40)
        view.feed(text: "test visible layout lifetime")
        let segments = try renderFirstRow(view).segments
        let cache = view.coreGraphicsRenderCache
        func render() throws -> CTLine {
            cache.prepareRows(count: 4, contextIdentity: 1)
            return try #require(cache.singleSegmentLine(row: 0, segments: segments))
        }
        #expect(!view.canRetainRowLayouts)
        view.frameDriver.setWindowAttachedOnMain(true)
        view.frameDriver.setVisibilityOnMain(visible: true)
        let original = try render()
        let same = try render()
        #expect(original === same)
        view.frameDriver.setVisibilityOnMain(visible: false)
        let afterOcclusion = try render()
        #expect(original !== afterOcclusion)
        view.viewDidHide()
        let afterHiding = try render()
        #expect(afterOcclusion !== afterHiding)
        cache.clearColors()
        let afterPalette = try render()
        #expect(afterHiding !== afterPalette)
        #expect(view.updateUiClosed())
        #expect(cache.singleSegmentLine(row: 0, segments: segments) == nil)
    }

    @Test func denseRunLimitDoesNotKeepThePreviousLayout() throws {
        let cache = CoreGraphicsRenderCache()
        cache.prepareRows(count: 1, contextIdentity: 1)
        let text = NSMutableAttributedString(string: String(repeating: "X", count: 64),
                                             attributes: [.font: NSFont.systemFont(ofSize: 12)])
        let run = ViewLineSegment(column: 0, columnWidth: 1, characterCount: text.length,
                                  attributedString: text, utf16ToCellOrdinal: Array(0..<text.length))
        func render() throws -> CTLine {
            try #require(cache.singleSegmentLine(row: 0, segments: [run]))
        }
        let original = try render()
        for i in stride(from: 1, to: text.length, by: 2) {
            text.addAttribute(.font, value: NSFont.boldSystemFont(ofSize: 12), range: NSRange(location: i, length: 1))
        }
        let dense = try render()
        let denseAgain = try render()
        #expect(CFArrayGetCount(CTLineGetGlyphRuns(dense)) > 32)
        #expect(dense !== denseAgain)
        text.setAttributes([.font: NSFont.systemFont(ofSize: 12)], range: NSRange(location: 0, length: text.length))
        let restored = try render()
        #expect(original !== restored)
    }

    /// A Nerd Font codepoint the default monospaced system font does not have.
    static let nerdIcon: UInt32 = 0xEA61

    private func makeView (cols: Int = 12, rows: Int = 4) -> TerminalView {
        TerminalView(frame: .zero, font: nil,
                     options: TerminalOptions(cols: cols, rows: rows, scrollback: 20))
    }

    private func renderFirstRow (_ view: TerminalView) throws -> ViewLineInfo {
        let snapshot = TerminalSnapshot()
        view.withTerminal { terminal in
            _ = snapshot.refresh(terminal: terminal, viewState: FrameViewState(view: view),
                                 selection: SnapshotSelectionState(selection: view.selection),
                                 deferBidiTypesetting: false)
        }
        let row = try #require(snapshot.rows.first)
        let context = SnapshotRenderContext(viewState: FrameViewState(view: view),
                                            snapshot: snapshot)
        return view.textBuilder.buildAttributedString(row: row,
                                                      absoluteRow: snapshot.firstRow,
                                                      context: context)
    }

    private func attributes (at index: Int, in info: ViewLineInfo)
        -> [NSAttributedString.Key: Any]
    {
        let joined = NSMutableAttributedString()
        for segment in info.segments {
            joined.append(segment.attributedString)
        }
        return joined.attributes(at: index, effectiveRange: nil)
    }

    // MARK: Resolver primitives

    @Test func baseScalarAcceptsSingleAndVariationSelector() {
        #expect(GlyphFallbackResolver.baseScalar(of: "\u{EA61}")?.value == Self.nerdIcon)
        #expect(GlyphFallbackResolver.baseScalar(of: "\u{2665}\u{FE0E}")?.value == 0x2665)
        #expect(GlyphFallbackResolver.baseScalar(of: "A")?.value == 0x41)
        // Multi-scalar clusters that are not base+VS are never candidates.
        #expect(GlyphFallbackResolver.baseScalar(of: "🇺🇸") == nil)
        #expect(GlyphFallbackResolver.baseScalar(of: "e\u{301}") == nil)
    }

    @Test func fontHasGlyphIsADirectQuery() {
        let menlo = NSFont(name: "Menlo", size: 12)!
        #expect(GlyphFallbackResolver.fontHasGlyph(menlo, scalar: "A"))
        #expect(!GlyphFallbackResolver.fontHasGlyph(menlo, scalar: Unicode.Scalar(Self.nerdIcon)!))
        // Supplementary-plane scalars go through as surrogate pairs.
        let emoji = NSFont(name: "Apple Color Emoji", size: 12)!
        #expect(GlyphFallbackResolver.fontHasGlyph(emoji, scalar: "\u{1F600}"))
        #expect(!GlyphFallbackResolver.fontHasGlyph(menlo, scalar: "\u{F0001}"))
    }

    // MARK: Selection

    @Test func claimedMissingScalarUsesFallbackFont() throws {
        let view = makeView()
        let provider = MockFallbackProvider(claiming: [Self.nerdIcon])
        view.glyphFallbackProvider = provider
        view.feed(text: "\u{EA61}")

        let info = try renderFirstRow(view)
        let attrs = attributes(at: 0, in: info)
        #expect((attrs[.font] as? NSFont) === provider.font)
        #expect(attrs[SwiftTermGlyphPolicyKey] as? TerminalGlyphPlacementPolicy == provider.policy)
        // No text-presentation selector is appended to a fallback run.
        let scalars = info.segments.first?.attributedString.string.unicodeScalars
        #expect(scalars?.first?.value == Self.nerdIcon)
        #expect(scalars?.contains { $0.value == 0xFE0E } == false)
    }

    @Test func primaryFontKeepsPriority() throws {
        let view = makeView()
        let provider = MockFallbackProvider(claiming: [0x41]) // "A", which the primary has
        view.glyphFallbackProvider = provider
        view.feed(text: "A")

        let attrs = attributes(at: 0, in: try renderFirstRow(view))
        #expect((attrs[.font] as? NSFont) !== provider.font)
        #expect(attrs[SwiftTermGlyphPolicyKey] == nil)
    }

    @Test func unclaimedPrivateUseScalarIsUntouched() throws {
        let view = makeView()
        view.glyphFallbackProvider = MockFallbackProvider(claiming: [Self.nerdIcon])
        view.feed(text: "\u{E999}")

        let attrs = attributes(at: 0, in: try renderFirstRow(view))
        #expect(attrs[SwiftTermGlyphPolicyKey] == nil)
    }

    @Test func nilProviderLeavesOutputUnchanged() throws {
        let plainView = makeView()
        plainView.feed(text: "\u{EA61}x")
        let baseline = try renderFirstRow(plainView)
        let baselineAttrs = attributes(at: 0, in: baseline)
        #expect(baselineAttrs[SwiftTermGlyphPolicyKey] == nil)
        #expect((baselineAttrs[.font] as? NSFont) === plainView.font)
    }

    @Test func boldItalicCellsUseRegularFallbackFaceAndKeepDecorations() throws {
        let view = makeView()
        let provider = MockFallbackProvider(claiming: [Self.nerdIcon])
        view.glyphFallbackProvider = provider
        view.feed(text: "\u{1b}[1;3;4;31m\u{EA61}")

        let attrs = attributes(at: 0, in: try renderFirstRow(view))
        // The fallback face is the provider's regular face for every style.
        #expect((attrs[.font] as? NSFont) === provider.font)
        #expect(attrs[.underlineStyle] != nil)
        let red = attrs[.foregroundColor] as? NSColor

        // Same SGR on a plain cell: the fallback must not change the color
        // mapping (bold maps ANSI 31 to the bright variant in both cases).
        let plainView = makeView()
        plainView.feed(text: "\u{1b}[1;31mx")
        let plainRed = attributes(at: 0, in: try renderFirstRow(plainView))[.foregroundColor] as? NSColor
        #expect(red == plainRed)
    }

    @Test func consecutiveIconsBatchAndBoundariesFlush() throws {
        let view = makeView()
        let provider = MockFallbackProvider(claiming: [Self.nerdIcon])
        view.glyphFallbackProvider = provider
        view.feed(text: "\u{EA61}\u{EA61}x")

        let info = try renderFirstRow(view)
        let joined = NSMutableAttributedString()
        for segment in info.segments {
            joined.append(segment.attributedString)
        }
        var range = NSRange()
        let first = joined.attributes(at: 0, effectiveRange: &range)
        #expect((first[.font] as? NSFont) === provider.font)
        #expect(range.length == 2)
        let after = joined.attributes(at: 2, effectiveRange: nil)
        #expect((after[.font] as? NSFont) !== provider.font)
        #expect(after[SwiftTermGlyphPolicyKey] == nil)
        // Column bookkeeping: every cell contributed exactly one UTF-16 unit,
        // so the UTF-16 to cell map is the identity.
        #expect(info.segments.allSatisfy { segment in
            segment.utf16ToCellOrdinal == Array(0..<segment.attributedString.length)
        })
    }

    // MARK: Placement policy fit

    /// Synthetic metrics: cell 10x20, baseline 4 from the bottom, primary-font
    /// icon height 14.
    private func policyFit (ink: CGRect, placement: TerminalGlyphPlacementPolicy.Placement,
                            columnWidth: Int = 1, maximumCellWidth: Int? = nil,
                            relativeBounds: CGRect? = nil) -> GlyphSlotFit {
        let metrics = GlyphMetrics(inkBounds: ink, horizontalAdvance: ink.width,
                                   fontSize: 12, fitInkSizeScale: 1)
        let policy = TerminalGlyphPlacementPolicy(placement: placement,
                                                  maximumCellWidth: maximumCellWidth,
                                                  relativeBounds: relativeBounds)
        return GlyphSlotFit.calculate(metrics: metrics, policy: policy,
                                      columnWidth: columnWidth,
                                      cellDimension: CGSize(width: 10, height: 20),
                                      baselineFromBottom: 4,
                                      iconHeight: 14,
                                      renderingScale: 1)
    }

    @Test func oneColumnIconIsLimitedToIconHeightAndCentered() {
        let fit = policyFit(ink: CGRect(x: 0, y: -2, width: 8, height: 30), placement: .icon)
        #expect(abs(fit.scale - 14.0 / 30.0) < 0.001)
        // Vertically centered: scaled ink center lands on the cell's midline.
        let inkCenterFromBaseline = (-2 + 15) * fit.scale
        #expect(abs(fit.dy - (10 - 4 - inkCenterFromBaseline)) < 0.001)
    }

    @Test func fittingIconIsNeverUpscaledAndIsCentered() {
        let fit = policyFit(ink: CGRect(x: 1, y: 0, width: 6, height: 10), placement: .icon)
        #expect(fit.scale == 1)
        #expect(abs(fit.dx - 1) < 0.001)  // (10 - 6) / 2 minus the ink origin of 1
        #expect(abs(fit.dy - 1) < 0.001)  // midline 10, baseline 4, ink center 5
    }

    @Test func coverIgnoresTheIconHeightLimit() {
        let icon = policyFit(ink: CGRect(x: 0, y: 0, width: 10, height: 18), placement: .icon)
        #expect(abs(icon.scale - 14.0 / 18.0) < 0.001)
        let cover = policyFit(ink: CGRect(x: 0, y: 0, width: 10, height: 18), placement: .cover)
        #expect(cover.scale == 1)
    }

    @Test func coverEnlargesASmallGlyphToFillTheSlot() {
        // Unlike icon, cover may upscale: min(10/5, 20/8) = 2.
        let fit = policyFit(ink: CGRect(x: 0, y: 0, width: 5, height: 8), placement: .cover)
        #expect(abs(fit.scale - 2) < 0.001)
        #expect(fit.isUniform)
    }

    @Test func stretchFillsBothAxesExactly() {
        let fit = policyFit(ink: CGRect(x: 0, y: 2, width: 5, height: 8), placement: .stretch)
        #expect(abs(fit.scaleX - 2) < 0.001)      // 10 / 5
        #expect(abs(fit.scaleY - 2.5) < 0.001)    // 20 / 8
        // The scaled box spans the whole slot, so no horizontal centering slack.
        #expect(abs(fit.dx) < 0.001)
    }

    @Test func twoColumnIconUsesItsFullSlot() {
        let fit = policyFit(ink: CGRect(x: 0, y: 0, width: 18, height: 16),
                            placement: .icon, columnWidth: 2)
        // 18 fits inside 2 cells (20) and the icon-height limit is one-column only.
        #expect(fit.scale == 1)
        #expect(abs(fit.dx - 1) < 0.001)
    }

    @Test func maximumCellWidthCapsTheSlot() {
        let fit = policyFit(ink: CGRect(x: 0, y: 0, width: 18, height: 10),
                            placement: .explicitWidth, columnWidth: 2, maximumCellWidth: 1)
        #expect(abs(fit.scale - 10.0 / 18.0) < 0.001)
    }

    @Test func groupedGlyphsShareTheGroupFrame() {
        // Two group members whose ink differs but whose relative bounds place
        // them in the same virtual box must get the same scale.
        let tall = policyFit(ink: CGRect(x: 0, y: 0, width: 8, height: 24),
                             placement: .grouped, columnWidth: 1,
                             relativeBounds: CGRect(x: 0, y: 0, width: 1, height: 1))
        let short = policyFit(ink: CGRect(x: 0, y: 0, width: 8, height: 12),
                              placement: .grouped, columnWidth: 1,
                              relativeBounds: CGRect(x: 0, y: 0, width: 1, height: 0.5))
        #expect(abs(tall.scale - short.scale) < 0.001)
    }

    // MARK: Cache invalidation

    @Test func providerGenerationIsPartOfContextIdentity() {
        let view = makeView()
        let provider = MockFallbackProvider(claiming: [Self.nerdIcon])

        let bareContext = SnapshotRenderContext(viewState: FrameViewState(view: view),
                                                style: .empty,
                                                ansiColors: view.withTerminal { $0.ansiColors },
                                                cols: 80)
        view.glyphFallbackProvider = provider
        let withProvider = SnapshotRenderContext(viewState: FrameViewState(view: view),
                                                 style: .empty,
                                                 ansiColors: view.withTerminal { $0.ansiColors },
                                                 cols: 80)
        #expect(bareContext.identity != withProvider.identity)

        provider.generation += 1
        let bumped = SnapshotRenderContext(viewState: FrameViewState(view: view),
                                           style: .empty,
                                           ansiColors: view.withTerminal { $0.ansiColors },
                                           cols: 80)
        #expect(withProvider.identity != bumped.identity)
    }

    // MARK: Caret

    @Test func caretOverAnIconCarriesTheFallbackFont() throws {
        let view = makeView()
        let provider = MockFallbackProvider(claiming: [Self.nerdIcon])
        view.glyphFallbackProvider = provider
        view.feed(text: "\u{EA61}\u{1b}[1D")

        let snapshot = TerminalSnapshot()
        view.withTerminal { terminal in
            _ = snapshot.refresh(terminal: terminal, viewState: FrameViewState(view: view),
                                 selection: SnapshotSelectionState(selection: view.selection),
                                 deferBidiTypesetting: false)
        }
        let renderData = try #require(snapshot.cursor?.renderData)
        #expect((renderData.attributes[.font] as? NSFont) === provider.font)
        #expect(renderData.attributes[SwiftTermGlyphPolicyKey] != nil)
    }
}
#endif
