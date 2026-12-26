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
        #expect(shown.pieces.map(\.isRest) == [false, true])
        #expect(shown.pieces.first?.text == "ls -la")
        #expect(shown.pieces.last?.text == "{\n  \"timeout\" : 5\n}")
        #expect(shown.title == "run shell")
        #expect(shown.omission == nil && shown.warnings.isEmpty)
    }

    @Test func aCallWithoutArgumentsShowsNone() {
        #expect(text([:]).pieces.isEmpty)
    }

    /// The whole command is in `pieces`, however long, in pieces small enough to draw.
    @Test func allOfALongCommandIsThere() {
        let command = (1...5_000).map { "echo \($0)" }.joined(separator: "\n")
        let shown = text(["command": .string(command)])
        #expect(joined(shown.pieces) == command)
        #expect(shown.pieces.allSatisfy { $0.text.count <= 1_000 && $0.text.split(separator: "\n").count <= 20 })
        #expect(Set(shown.pieces.map(\.id)).count == shown.pieces.count)
    }

    /// A line longer than a piece goes on in the next one, without splitting a spelling.
    @Test func aVeryLongLineKeepsEverything() {
        let command = String(repeating: "a", count: 997) + "\u{202E}" + String(repeating: "b", count: 5_000)
        let shown = text(["command": .string(command)])
        #expect(shown.pieces.count > 1)
        let whole = String(repeating: "a", count: 997) + "\\u{202E}" + String(repeating: "b", count: 5_000)
        #expect(shown.pieces.map(\.text).joined() == whole)
        #expect(shown.pieces.contains { $0.text.hasPrefix("\\u{202E}") })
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
        #expect(joined(shown.pieces) == "cat a\\u{202E}txt.sh")
        #expect(shown.reason == "Runs\\u{200B} it.")
        #expect(shown.warnings == [ToolCallText.spelledWarning])
    }

    @Test func aHiddenCharacterInTheReasonOrTheNameAloneWarns() {
        #expect(text(["command": .string("ls")], reason: "a\u{200B}").warnings == [ToolCallText.spelledWarning])
        let named = text([:], name: "my_tool\u{202E}")
        #expect(named.title == "my tool\\u{202E}")
        #expect(named.warnings == [ToolCallText.spelledWarning])
    }

    @Test func anMCPCallShowsEveryArgumentAsJSONAndSpellsItsTitle() {
        let origin = ToolOrigin(server: "files\u{200B}", tool: "run", outsideContent: true, unsandboxed: false)
        let shown = text(["command": .string("a\u{202E}b")], name: "mcp__x__y", origin: origin)
        #expect(shown.title == "files\\u{200B} \u{00B7} run a\\u{202E}b")
        #expect(joined(shown.pieces) == "{\n  \"command\" : \"a\\u{202E}b\"\n}")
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
        #expect(joined(shown.pieces) == "echo\u{27E8}500 spaces\u{27E9}; rm x")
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
}
