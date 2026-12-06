//
//  GhosttyImplicitLinkDetectionTests.swift
//
//
//  Created by Codex on 2/26/26.
//

import Foundation
import Testing

@testable import SwiftTerm

final class GhosttyImplicitLinkDetectionTests: TerminalDelegate {
    func send(source: Terminal, data: ArraySlice<UInt8>) {
    }

    private func makeTerminal(for input: String) -> Terminal {
        let cols = max(256, input.count + 8)
        return Terminal(delegate: self, options: TerminalOptions(cols: cols, rows: 1))
    }

    private func assertImplicitMatch(input: String, expected: String) {
        let terminal = makeTerminal(for: input)
        terminal.feed(text: input)

        guard let expectedRange = input.range(of: expected) else {
            Issue.record("expected match not found in input: \(expected)")
            return
        }

        let expectedStart = input.distance(from: input.startIndex, to: expectedRange.lowerBound)
        let hitOffset = expectedStart + min(1, max(expected.count - 1, 0))
        let link = terminal.link(at: .buffer(Position(col: hitOffset, row: 0)), mode: .explicitAndImplicit)
        #expect(link == expected)
    }

    private func assertNoImplicitMatch(input: String) {
        let terminal = makeTerminal(for: input)
        terminal.feed(text: input)

        let colsToCheck = max(1, input.count)
        for col in 0..<colsToCheck {
            let link = terminal.link(at: .buffer(Position(col: col, row: 0)), mode: .explicitAndImplicit)
            #expect(link == nil)
        }
    }

    /// A line wrapped over thousands of rows and full of links finds the
    /// hovered one in a pass over the line: measuring every match from the
    /// line's start made the lookup quadratic, twice for each mouse move
    /// while Command is down.
    @Test func testImplicitLinkInALongLineOfLinks() {
        let terminal = Terminal(delegate: self, options: TerminalOptions(cols: 80, rows: 24, scrollback: 10_000))
        let rows = 2_000
        // Five 16-character links a row.
        terminal.feed(text: (0..<5 * rows).map { "https://ex.io/\($0 % 10) " }.joined())

        terminal.terminalLock.withLock {
#if DEBUG
            let candidatesBefore = terminal.testingImplicitLinkCandidates
#endif
            let middle = terminal.link(at: .buffer(Position(col: 2, row: rows / 2)), mode: .explicitAndImplicit)
            let last = terminal.link(at: .buffer(Position(col: 66, row: rows - 1)), mode: .explicitAndImplicit)
            #expect(middle == "https://ex.io/0")
            #expect(last == "https://ex.io/9")
#if DEBUG
            let candidates = terminal.testingImplicitLinkCandidates - candidatesBefore
            #expect(candidates == 2)
#endif
        }
    }

    @Test func testGhosttyStyleImplicitPositiveCases() {
        let cases: [(String, String)] = [
            ("hello https://example.com world", "https://example.com"),
            ("https://example.com/foo(bar) more", "https://example.com/foo(bar)"),
            ("https://example.com/foo(bar)baz more", "https://example.com/foo(bar)baz"),
            ("Link inside (https://example.com) parens", "https://example.com"),
            ("Link period https://example.com. More text.", "https://example.com"),
            ("Link trailing comma https://example.com, more text.", "https://example.com"),
            ("Link in double quotes \"https://example.com\" and more", "https://example.com"),
            ("Link in single quotes 'https://example.com' and more", "https://example.com"),
            ("some file with https://google.com https://duckduckgo.com links.", "https://google.com"),
            ("and links in it. links https://yahoo.com mailto:test@example.com ssh://1.2.3.4", "https://yahoo.com"),
            ("also match http://example.com non-secure links", "http://example.com"),
            ("match tel://+12123456789 phone numbers", "tel://+12123456789"),
            ("match tel:+18005551234 tel links", "tel:+18005551234"),
            ("match with query url https://example.com?query=1&other=2 and more text.", "https://example.com?query=1&other=2"),
            ("url with dashes [mode 2027](https://github.com/contour-terminal/terminal-unicode-core) for better unicode support", "https://github.com/contour-terminal/terminal-unicode-core"),
            ("dot.http://example.com", "http://example.com"),
            ("weird characters https://example.com/~user/?query=1&other=2#hash and more", "https://example.com/~user/?query=1&other=2#hash"),
            ("square brackets https://example.com/[foo] and more", "https://example.com/[foo]"),
            ("[13]:TooManyStatements: TempFile#assign_temp_file_to_entity has approx 7 statements [https://example.com/docs/Too-Many-Statements.md]", "https://example.com/docs/Too-Many-Statements.md"),
            ("match ftp://example.com ftp links", "ftp://example.com"),
            ("match file://example.com file links", "file://example.com"),
            ("match ssh://example.com ssh links", "ssh://example.com"),
            ("match git://example.com git links", "git://example.com"),
            ("/tmp/test.txt http://www.google.com", "/tmp/test.txt"),
            ("match news:comp.infosystems.www.servers.unix news links", "news:comp.infosystems.www.servers.unix"),
            ("Serving HTTP on :: port 8000 (http://[::]:8000/)", "http://[::]:8000/"),
            ("IPv6 address https://[2001:db8::1]:8080/path", "https://[2001:db8::1]:8080/path"),
            ("IPv6 address https://[2001:db8::1]:8080(foo)", "https://[2001:db8::1]:8080"),
            ("../example.py", "../example.py"),
            ("../example.py ", "../example.py "),
            ("first time ../example.py contributor ", "../example.py"),
            ("src/config/url.zig", "src/config/url.zig"),
            ("app/folder/file.rb:1", "app/folder/file.rb:1"),
            ("lib/ghostty/terminal.zig:42:10", "lib/ghostty/terminal.zig:42:10"),
            ("~/foo/bar.txt", "~/foo/bar.txt"),
            ("$HOME/src/config/url.zig", "$HOME/src/config/url.zig"),
            ("foo/$BAR/baz", "foo/$BAR/baz"),
            (".foo/bar/$VAR", ".foo/bar/$VAR"),
            (".config/ghostty/config", ".config/ghostty/config"),
            ("loaded from .local/share/ghostty/state.db now", ".local/share/ghostty/state.db"),
            ("  - shared/src/foo/SomeItem.m:12, shared/src/", "shared/src/foo/SomeItem.m:12"),
            ("foo.local/share", "foo.local/share"),
            ("2024/report.txt", "2024/report.txt"),
            ("./spaces-end.   ", "./spaces-end.   "),
            ("./space middle", "./space middle")
        ]

        for (input, expected) in cases {
            assertImplicitMatch(input: input, expected: expected)
        }
    }

    // A space segment must not continue into a word that starts a new path,
    // matching Ghostty's `(?!\.{0,2}\/)(?!~\/)` lookaheads.
    @Test func testAdjacentPathsAreSeparateMatches() {
        let cases: [(String, String)] = [
            ("cp /a/b ./c/d", "/a/b"),
            ("cp /a/b ./c/d", "./c/d"),
            ("cp /a/b ../c/d", "../c/d"),
            ("mv ~/x/y ~/z/w", "~/x/y"),
            ("mv ~/x/y ~/z/w", "~/z/w"),
            ("diff /tmp/a.txt /tmp/b.txt", "/tmp/a.txt"),
            ("diff /tmp/a.txt /tmp/b.txt", "/tmp/b.txt"),
            ("/tmp/test folder/file.txt", "/tmp/test folder/file.txt")
        ]

        for (input, expected) in cases {
            assertImplicitMatch(input: input, expected: expected)
        }
    }

    @Test func testSchemeURLWithLongTrailingPunctuation() {
        let url = "https://example.com/a/b/c"
        let input = url + String(repeating: ".", count: 20)

        assertImplicitMatch(input: input, expected: url)
    }

    @Test func testGhosttyStyleImplicitNoMatchCases() {
        let noMatchCases = [
            "example.com",
            "www.example.com",
            "input/output",
            "foo/bar",
            "$10/bar",
            "$10/$20",
            "$10/bar.txt",
            "foo/bar,baz.txt",
            "foo$BAR/baz.txt",
            "foo~/bar.txt",
            "// foo bar",
            "//foo"
        ]

        for input in noMatchCases {
            assertNoImplicitMatch(input: input)
        }
    }

    @Test func testGhosttyStyleImplicitSpansWrappedRows() {
        let input = "https://example.com/this/is/a/wrapped/link"
        let terminal = Terminal(delegate: self, options: TerminalOptions(cols: 10, rows: 8))
        terminal.feed(text: input)

        let row0 = terminal.link(at: .buffer(Position(col: 2, row: 0)), mode: .explicitAndImplicit)
        #expect(row0 == input)

        let row1 = terminal.link(at: .buffer(Position(col: 2, row: 1)), mode: .explicitAndImplicit)
        #expect(row1 == input)

        let row2 = terminal.link(at: .buffer(Position(col: 2, row: 2)), mode: .explicitAndImplicit)
        #expect(row2 == input)
    }

    @Test func testWrappedPlainTextURLsWithEarlyWrapAndStyledTrailingSpaces() {
        // Repro from whisp#122: 81-col TUI output where cursor-positioned rows
        // (isWrapped == false) wrap plain-text URLs early (col 55 < 65) and pad
        // the right margin with ANSI-styled 0x20 spaces.
        let terminal = Terminal(delegate: self, options: TerminalOptions(cols: 81, rows: 10))
        let rows = [
            "  The generator (\u{1b}[4m\u{1b}[38;5;30mhttps://github.\u{1b}[0m",
            "  \u{1b}[4m\u{1b}[38;5;30mcom/postflightco/aeronautiql/blob/83f0166ca05e33d690a9bf4f945492dac2177148/s\u{1b}[0m",
            "  \u{1b}[4m\u{1b}[38;5;30mcripts/generate-1a1-render-index.py\u{1b}[0m) and (\u{1b}[4m\u{1b}[38;5;30mhttps://github.\u{1b}[0m\u{1b}[38;5;189m  \u{1b}[39m",
            "  \u{1b}[4m\u{1b}[38;5;30mcom/postflightco/aeronautiql/blob/83f0166ca05e33d690a9bf4f945492dac2177148/s\u{1b}[0m",
            "  \u{1b}[4m\u{1b}[38;5;30mcripts/regen-1a1-batch.sh\u{1b}[0m) both ran."
        ]
        terminal.feed(text: rows.joined(separator: "\r\n"))

        let expectedFirst = "https://github.com/postflightco/aeronautiql/blob/83f0166ca05e33d690a9bf4f945492dac2177148/scripts/generate-1a1-render-index.py"
        let expectedSecond = "https://github.com/postflightco/aeronautiql/blob/83f0166ca05e33d690a9bf4f945492dac2177148/scripts/regen-1a1-batch.sh"

        // First URL across rows 0, 1, and left half of row 2.
        #expect(terminal.link(at: .buffer(Position(col: 20, row: 0)), mode: .explicitAndImplicit) == expectedFirst)
        #expect(terminal.link(at: .buffer(Position(col: 10, row: 1)), mode: .explicitAndImplicit) == expectedFirst)
        #expect(terminal.link(at: .buffer(Position(col: 10, row: 2)), mode: .explicitAndImplicit) == expectedFirst)

        // Second URL across right half of row 2 (with styled trailing spaces), row 3, and row 4.
        #expect(terminal.link(at: .buffer(Position(col: 48, row: 2)), mode: .explicitAndImplicit) == expectedSecond)
        #expect(terminal.link(at: .buffer(Position(col: 10, row: 3)), mode: .explicitAndImplicit) == expectedSecond)
        #expect(terminal.link(at: .buffer(Position(col: 10, row: 4)), mode: .explicitAndImplicit) == expectedSecond)

        // Styled trailing spaces after `https://github.` on row 2 must not be clickable.
        #expect(terminal.link(at: .buffer(Position(col: 60, row: 2)), mode: .explicitAndImplicit) == nil)
    }

    @Test func testEarlyWrappedURLsInWideTerminalWithoutUnderline() {
        // Fixed-width ~78-col TUI card inside a 140-col pane (threshold = 112),
        // without ANSI underline styling.
        let terminal = Terminal(delegate: self, options: TerminalOptions(cols: 140, rows: 12))
        let rows = [
            "  See https://github.",
            "  com/postflightco/aeronautiql/blob/83f0166ca05e33d690a9bf4f945492dac2177148/s",
            "  cripts/generate-1a1-render-index.py for details.",
            "",
            "  Mid-segment wrap: https://github.com/org/repo/blo",
            "  b/83f0166/scripts/foo.py done."
        ]
        terminal.feed(text: rows.joined(separator: "\r\n"))

        let expectedThreeLine = "https://github.com/postflightco/aeronautiql/blob/83f0166ca05e33d690a9bf4f945492dac2177148/scripts/generate-1a1-render-index.py"
        #expect(terminal.link(at: .buffer(Position(col: 10, row: 0)), mode: .explicitAndImplicit) == expectedThreeLine)
        #expect(terminal.link(at: .buffer(Position(col: 10, row: 1)), mode: .explicitAndImplicit) == expectedThreeLine)
        #expect(terminal.link(at: .buffer(Position(col: 10, row: 2)), mode: .explicitAndImplicit) == expectedThreeLine)

        let expectedMidSegment = "https://github.com/org/repo/blob/83f0166/scripts/foo.py"
        #expect(terminal.link(at: .buffer(Position(col: 25, row: 4)), mode: .explicitAndImplicit) == expectedMidSegment)
        #expect(terminal.link(at: .buffer(Position(col: 5, row: 5)), mode: .explicitAndImplicit) == expectedMidSegment)
    }

    @Test func testThreeLineURLWithDotlessTailResolvesFromEveryRow() {
        // Row 1 and Row 2 contain no `.` and no scheme; clicking row 2 must
        // walk back through row 1 to row 0 and strip row 2's 2-space indent.
        let terminal = Terminal(delegate: self, options: TerminalOptions(cols: 80, rows: 8))
        let rows = [
            "  Issue: https://github.com/postflightco/whisp/commit/abcdef0123456789abcdef01",
            "  23456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789ab/i",
            "  ssues/12345 done"
        ]
        terminal.feed(text: rows.joined(separator: "\r\n"))

        let expected = "https://github.com/postflightco/whisp/commit/abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789ab/issues/12345"
        #expect(terminal.link(at: .buffer(Position(col: 12, row: 0)), mode: .explicitAndImplicit) == expected)
        #expect(terminal.link(at: .buffer(Position(col: 12, row: 1)), mode: .explicitAndImplicit) == expected)
        #expect(terminal.link(at: .buffer(Position(col: 4, row: 2)), mode: .explicitAndImplicit) == expected)
    }

    @Test func testHeuristicJoinDoesNotOverstitchShortURLProseStackedURLsOrRealWrapSpaces() {
        // 1. Short complete URL followed by plain English prose on the next line.
        let proseTerminal = Terminal(delegate: self, options: TerminalOptions(cols: 80, rows: 6))
        proseTerminal.feed(text: "Docs: https://example.com/guide\r\nNextParagraph starts here")
        #expect(proseTerminal.link(at: .buffer(Position(col: 10, row: 0)), mode: .explicitAndImplicit) == "https://example.com/guide")
        #expect(proseTerminal.link(at: .buffer(Position(col: 2, row: 1)), mode: .explicitAndImplicit) == nil)

        // 2. Two explicit URLs stacked on consecutive rows even when row 0 fills to the right edge.
        let stackedTerminal = Terminal(delegate: self, options: TerminalOptions(cols: 40, rows: 6))
        stackedTerminal.feed(text: "https://example.com/alpha/beta/gamma-one\r\nhttps://example.com/delta/epsilon")
        #expect(stackedTerminal.link(at: .buffer(Position(col: 5, row: 0)), mode: .explicitAndImplicit) == "https://example.com/alpha/beta/gamma-one")
        #expect(stackedTerminal.link(at: .buffer(Position(col: 5, row: 1)), mode: .explicitAndImplicit) == "https://example.com/delta/epsilon")

        // 3. Real terminal wrap (isWrapped == true) with a real leading space at col 0 of row 1.
        let realWrapTerminal = Terminal(delegate: self, options: TerminalOptions(cols: 19, rows: 4))
        realWrapTerminal.feed(text: "https://example.com hello")
        #expect(realWrapTerminal.link(at: .buffer(Position(col: 5, row: 0)), mode: .explicitAndImplicit) == "https://example.com")
        #expect(realWrapTerminal.link(at: .buffer(Position(col: 2, row: 1)), mode: .explicitAndImplicit) == nil)
    }
}
