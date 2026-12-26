import BismuthWire
import Testing
@testable import BismuthMobileKit

@Suite struct ToolCallTextTests {
    func text(_ arguments: [String: JSONValue], name: String = "run_shell", reason: String? = nil,
              origin: ToolOrigin? = nil) -> ToolCallText {
        let call = ToolCall(id: "1", name: name, arguments: arguments)
        return ToolCallText(ToolBlockRecord(call: call, status: .awaitingApproval, askReason: reason, origin: origin))
    }

    func joined(_ pieces: [ToolCallText.Piece]) -> String { pieces.map(\.text).joined(separator: "\n") }

    @Test func theCommandIsShownAsItIsAndTheRestAsJSON() {
        let shown = text(["command": .string("ls -la"), "timeout": .number(5)])
        #expect(shown.pieces().map(\.isRest) == [false, true])
        #expect(shown.pieces().first?.text == "ls -la")
        #expect(shown.pieces().last?.text == "{\n  \"timeout\" : 5\n}")
        #expect(shown.title == "run shell")
        #expect(shown.omission == nil && shown.warnings.isEmpty)
    }

    @Test func aCallWithoutArgumentsShowsNone() {
        #expect(text([:]).pieces().isEmpty)
    }

    /// The whole command is in `pieces`, however long, in pieces small enough to draw.
    @Test func allOfALongCommandIsThere() {
        let command = (1...5_000).map { "echo \($0)" }.joined(separator: "\n")
        let shown = text(["command": .string(command)])
        #expect(joined(shown.pieces()) == command)
        #expect(shown.pieces().allSatisfy { $0.text.count <= 1_000 && $0.text.split(separator: "\n").count <= 20 })
        #expect(Set(shown.pieces().map(\.id)).count == shown.pieces().count)
    }

    /// A line longer than a piece goes on in the next one, without splitting a spelling.
    @Test func aVeryLongLineKeepsEverything() {
        let command = String(repeating: "a", count: 997) + "\u{202E}" + String(repeating: "b", count: 5_000)
        let shown = text(["command": .string(command)])
        #expect(shown.pieces().count > 1)
        let whole = String(repeating: "a", count: 997) + "\\u{202E}" + String(repeating: "b", count: 5_000)
        #expect(shown.pieces().map(\.text).joined() == whole)
        #expect(shown.pieces().contains { $0.text.hasPrefix("\\u{202E}") })
    }

    @Test func onceAnsweredSixLinesAndTheNumberLeftOut() {
        let shown = text(["command": .string((1...10).map { "line \($0)" }.joined(separator: "\n"))])
        #expect(joined(shown.preview) == (1...6).map { "line \($0)" }.joined(separator: "\n"))
        #expect(shown.omission == .lines(4))
        #expect(shown.omission?.words == "4 more lines")
        #expect(ToolCallText.Omission.lines(1).words == "1 more line")
    }

    @Test func sixLinesLeaveNothingOut() {
        #expect(text(["command": .string("1\n2\n3\n4\n5\n6")]).omission == nil)
    }

    @Test func theOtherArgumentsCountAsLines() {
        let shown = text(["command": .string("1\n2\n3\n4\n5"), "timeout": .number(5)])
        #expect(shown.preview.map(\.isRest) == [false, true])
        #expect(shown.omission == .lines(2))
    }

    /// One long line would wrap past six on the screen: it is cut here, so that the cut is counted.
    @Test func aLongLineIsCountedInCharacters() {
        let shown = text(["command": .string(String(repeating: "x", count: 1_000))])
        #expect(joined(shown.preview) == String(repeating: "x", count: 240))
        #expect(shown.omission == .characters(760))
        #expect(shown.omission?.words == "760 more characters")
    }

    @Test func aLineCutPartWayCountsWithTheLinesAfterIt() {
        let shown = text(["command": .string("a\n" + String(repeating: "x", count: 500) + "\nrm x")])
        #expect(shown.omission == .lines(2))
    }

    @Test func hiddenCharactersAreSpelledOutAndWarnedOf() {
        let shown = text(["command": .string("cat a\u{202E}txt.sh")], reason: "Runs\u{200B} it.")
        #expect(joined(shown.pieces()) == "cat a\\u{202E}txt.sh")
        #expect(shown.reason == "Runs\\u{200B} it.")
        #expect(shown.warnings == [ToolCallText.spelledWarning])
    }

    @Test func aHiddenCharacterInTheReasonOrTheNameAloneWarns() {
        #expect(text(["command": .string("ls")], reason: "a\u{200B}").warnings == [ToolCallText.spelledWarning])
        let named = text([:], name: "my_tool\u{202E}")
        #expect(named.title == "\u{201C}my_tool\\u{202E}\u{201D}")
        #expect(named.warnings == [ToolCallText.spelledWarning])
    }

    @Test func anMCPCallShowsEveryArgumentAsJSONAndSpellsItsTitle() {
        let origin = ToolOrigin(server: "files\u{200B}", tool: "run", outsideContent: true, unsandboxed: false)
        let shown = text(["command": .string("a\u{202E}b")], name: "mcp__x__y", origin: origin)
        #expect(shown.title == "\u{201C}files\\u{200B}\u{201D} \u{00B7} \u{201C}run\u{201D}")
        #expect(joined(shown.pieces()) == "{\n  \"command\" : \"a\\u{202E}b\"\n}")
        #expect(shown.warnings == [ToolCallText.spelledWarning])
    }

    /// The warning the Mac's approval card shows, under the same condition.
    @Test func rightToLeftTextHasTheMacsWarning() {
        let warnings = text(["command": .string("echo \u{05D0}")]).warnings
        #expect(warnings == ["Contains right-to-left text; the order may look different."])
    }

    @Test func ordinaryTextIsNotWarnedOf() {
        let command = "echo 'é 日本 👨\u{200D}👩' \\\n  done\t# x"
        let shown = text(["command": .string(command)], reason: "Line one.\r\nNo\u{00A0}break.")
        #expect(shown.warnings.isEmpty)
    }

    @Test func longRunsOfBlanksAreMarked() {
        let shown = text(["command": .string("echo" + String(repeating: " ", count: 500) + "; rm x")])
        #expect(joined(shown.pieces()) == "echo\u{27E8}500 spaces\u{27E9}; rm x")
    }

    /// The words beside the buttons count every line of what is shown, as the Mac's do.
    @Test func theNoteCountsAllTheLines() {
        let long = (1...300).map { "echo \($0)" }.joined(separator: "\n")
        #expect(text(["command": .string(long)]).startsAboveNote == "300 lines, starts above")
        #expect(text(["command": .string("1\n2"), "timeout": .number(5)]).startsAboveNote == "5 lines, starts above")
        #expect(text(["command": .string(String(repeating: "x", count: 9_000))]).startsAboveNote == "Starts above")
    }

    /// Above when the arguments and the buttons, with what is under the buttons, are taller than what can be seen.
    @Test func theStartIsAboveOnlyWhenItCannotBeSeenWithTheButtons() {
        #expect(!ToolCallText.startsAbove(arguments: 500, buttons: 50, viewport: 600))
        #expect(ToolCallText.startsAbove(arguments: 520, buttons: 50, viewport: 600))
        #expect(!ToolCallText.startsAbove(arguments: 520, buttons: 50, viewport: 0))
    }

    func record(_ name: String, _ arguments: [String: JSONValue], status: ToolStatus = .done, reason: String? = nil,
                origin: ToolOrigin? = nil) -> ToolBlockRecord {
        ToolBlockRecord(call: ToolCall(id: "1", name: name, arguments: arguments), status: status, askReason: reason,
                        origin: origin)
    }

    let files = ToolOrigin(server: "files", tool: "write", outsideContent: false, unsandboxed: false)

    /// JSON escapes these before the card sees them: the warning is for what came, not for the JSON.
    @Test(arguments: ["a\u{1B}b", "a\u{0}b", "a\rb"])
    func aCharacterTheJSONEscapesIsStillWarnedOf(value: String) {
        #expect(text(["body": .string(value)], origin: files).warnings == [ToolCallText.spelledWarning])
        let deep = text(["deep": .array([.object([value: .bool(true)])])], origin: files)
        #expect(deep.warnings == [ToolCallText.spelledWarning])
        #expect(text(["command": .string("ls"), "extra": .string(value)]).warnings == [ToolCallText.spelledWarning])
    }

    @Test func ordinaryLineBreaksInAnArgumentAreNotWarnedOf() {
        #expect(text(["body": .string("a\r\nb\tc")], origin: files).warnings.isEmpty)
    }

    /// A name cannot close its quotes and go on in the app's words.
    @Test func namesAreQuotedAsTheMacQuotesThem() {
        let origin = ToolOrigin(server: "a\u{201D} b", tool: "read", outsideContent: false, unsandboxed: false)
        #expect(text([:], origin: origin).title == "\u{201C}a\\u{201D} b\u{201D} \u{00B7} \u{201C}read\u{201D}")
        #expect(text([:], name: "Starts above").title == "\u{201C}Starts above\u{201D}")
        #expect(text(["command": .string("ls")]).title == "run shell")
    }

    @Test func aLongNameIsCutInTheTitleAndShownInFullUnderIt() {
        let long = String(repeating: "n", count: 90)
        let shown = text([:], name: long)
        #expect(shown.title == "\u{201C}" + String(repeating: "n", count: 39) + "\u{2026}\u{201D}")
        #expect(shown.longNames == "\u{201C}\(long)\u{201D}")
        #expect(shown.namesCount == "Name: 90 characters")
        #expect(text([:]).longNames == nil)
    }

    /// The waiting card asks as the Mac does; the answered one also says what it was about, quoted.
    @Test func theArgumentSummaryIsOnlyOnAnAnsweredCallAndQuoted() {
        let answered = ToolCallText(record("x", ["path": .string("a.txt")], origin: files))
        #expect(answered.title == "\u{201C}files\u{201D} \u{00B7} \u{201C}write\u{201D} \u{201C}a.txt\u{201D}")
    }

    @Test func anMCPReasonNamesItsServerFirst() {
        #expect(text([:], origin: files).reason == "From the \u{201C}files\u{201D} MCP server.")
        let asked = text([:], reason: "Deletes.", origin: files)
        #expect(asked.reason == "From the \u{201C}files\u{201D} MCP server. Deletes.")
    }

    @Test func aServerOutsideTheSandboxIsTagged() {
        let origin = ToolOrigin(server: "s", tool: "t", outsideContent: false, unsandboxed: true)
        #expect(text([:], origin: origin).unsandboxed)
        #expect(!text([:], origin: files).unsandboxed)
        #expect(!text([:]).unsandboxed)
    }

    @Test func onlyThePiecesThatGoOnWithALineAreMarked() {
        let command = "a\n" + String(repeating: "x", count: 2_500) + "\nb"
        let pieces = text(["command": .string(command)]).pieces()
        #expect(pieces.map(\.continuesLine) == [false, false, true, true])
        #expect(pieces.map(\.text).first == "a")
    }

    @MainActor @Test func aCallIsBuiltOnceAndItsPiecesOnlyWhenAskedFor() {
        let cache = ToolCallTextCache()
        var call = record("run_shell", ["command": .string("ls")])
        for _ in 1...3 { _ = cache.text("t1", call) }
        #expect(cache.builds == 1)
        #expect(cache.pieceBuilds == 0)
        for _ in 1...3 { _ = cache.pieces("t1", call) }
        #expect(cache.builds == 1)
        #expect(cache.pieceBuilds == 1)
        call.result = "done"
        call.status = .failed
        _ = cache.pieces("t1", call)
        #expect(cache.builds == 2)
        #expect(cache.pieceBuilds == 2)
        cache.clear()
        _ = cache.text("t1", call)
        #expect(cache.builds == 3)
    }

    /// The count stands apart from the names, so that no name is long enough to push it out of sight.
    @Test func theCountIsNotPartOfTheNames() {
        let tool = String(repeating: "n", count: 600)
        let origin = ToolOrigin(server: "s", tool: tool, outsideContent: false, unsandboxed: false)
        let shown = text([:], origin: origin)
        #expect(shown.namesCount == "Names: 601 characters")
        #expect(shown.longNames?.contains("characters") == false)
        #expect(text([:]).namesCount == nil)
    }

    @MainActor @Test func callsThatAreGoneAreDropped() {
        let cache = ToolCallTextCache()
        let call = record("run_shell", ["command": .string("ls")])
        _ = cache.text("t1", call)
        _ = cache.text("t2", call)
        cache.keep(["t1", "a1"])
        _ = cache.text("t1", call)
        #expect(cache.builds == 2)
        _ = cache.text("t2", call)
        #expect(cache.builds == 3)
    }
}
