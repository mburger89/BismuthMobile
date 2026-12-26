import BismuthWire
import Foundation

/// What a tool card shows of a call. The name, the arguments and the reason come from a model or another program, so
/// they are spelled as the Mac's approval card spells them; the Mac sends them as they came.
public struct ToolCallText: Equatable, Sendable {
    /// A part of the arguments, small enough to draw as one text.
    public struct Piece: Equatable, Sendable, Identifiable {
        public let id: Int
        public let text: String
        /// The arguments beside the command or path, as JSON.
        public let isRest: Bool
        /// Goes on with the last line of the piece before it, which was too long to draw as one.
        public let continuesLine: Bool
    }

    /// What `preview` leaves out.
    public enum Omission: Equatable, Sendable {
        case lines(Int), characters(Int)

        public var words: String {
            switch self {
            case .lines(let count): "\(count.formatted()) more \(count == 1 ? "line" : "lines")"
            case .characters(let count): "\(count.formatted()) more \(count == 1 ? "character" : "characters")"
            }
        }
    }

    public static let spelledWarning = "Contains hidden characters, shown as codes."
    /// The Mac's words.
    public static let rightToLeftWarning = "Contains right-to-left text; the order may look different."

    private static let previewLines = 6
    /// About six lines of a phone: more would wrap on past the six, unseen and uncounted.
    private static let previewCharacters = 240
    private static let pieceLines = 20
    private static let pieceCharacters = 1_000

    /// A part of the arguments before it is cut for the screen.
    private struct Segment: Equatable {
        let shown: String
        let isRest: Bool
    }

    /// Names from a model or a server stand between quotes, so they cannot pass for the app's words.
    public let title: String
    /// The names in full, where the title had to cut one.
    public let longNames: String?
    /// How long those names are, apart from them, so that no name can push it out of sight.
    public let namesCount: String?
    /// The server runs outside the sandbox.
    public let unsandboxed: Bool
    public let reason: String?
    private let segments: [Segment]
    /// The first lines of the arguments, for an answered call.
    public let preview: [Piece]
    public let omission: Omission?
    public let warnings: [String]
    /// What stands by the buttons when the start of the arguments is above the screen, in the Mac's words.
    public let startsAboveNote: String

    /// The card's padding and what follows it at the foot of the chat: still under the buttons where the chat rests.
    private static let underButtons = 28.0
    private static let spacing = 8.0

    /// Whether the start of the arguments is out of sight while the buttons are on screen. From the heights as drawn,
    /// so that it holds at every text size; `viewport` 0 is not yet known.
    public static func startsAbove(arguments: Double, buttons: Double, viewport: Double) -> Bool {
        viewport > 0 && arguments + spacing + buttons + underButtons > viewport
    }

    public init(_ record: ToolBlockRecord) {
        let call = record.call
        let names = Self.names(record)
        title = Self.title(record)
        (longNames, namesCount) = Self.full(names)
        unsandboxed = record.origin?.unsandboxed == true
        reason = Self.reason(record)

        // As the Mac: a built-in call's command or path as it is, everything else as JSON.
        var rest = call.arguments
        var segments: [Segment] = []
        // The command or path as it came and as shown, so that the warning check does not spell it again.
        var headline: (raw: String, shown: String)?
        if record.origin == nil {
            for key in ["command", "path", "file_path", "url", "query"] {
                guard case .string(let value)? = rest[key], !value.isEmpty else { continue }
                rest[key] = nil
                let shown = VisibleText.marked(value, doublingBackslashes: true)
                segments.append(Segment(shown: shown, isRest: false))
                headline = (value, shown)
                break
            }
        }
        if !rest.isEmpty {
            let json = Self.pretty(rest)
            segments.append(Segment(shown: VisibleText.marked(json), isRest: !segments.isEmpty))
        }

        self.segments = segments
        let lines = segments.reduce(0) { $0 + $1.shown.split(separator: "\n", omittingEmptySubsequences: false).count }
        startsAboveNote = lines > 1 ? "\(lines.formatted()) lines, starts above" : "Starts above"
        (preview, omission) = Self.preview(segments)

        var warnings: [String] = []
        // As they came: JSON has spelled some of these characters before the card sees them.
        let named = [call.name, record.origin?.server ?? "", record.origin?.tool ?? ""]
        let others = named + Self.strings(.object(rest))
        let asked = record.askReason ?? ""
        if headline.map({ Self.spelled($0.raw, as: $0.shown) }) == true
            || others.contains(where: { !Self.isPlain($0) && Self.spelled($0, as: VisibleText.marked($0)) })
            || !Self.isPlain(asked) && Self.spelled(asked, as: VisibleText.spelledProse(asked)) {
            warnings.append(Self.spelledWarning)
        }
        let drawn = segments.map(\.shown) + [call.name, record.origin?.server ?? "", record.origin?.tool ?? ""]
        if drawn.contains(where: VisibleText.holdsRightToLeft) { warnings.append(Self.rightToLeftWarning) }
        self.warnings = warnings
    }

    /// Nothing but printable ASCII, tabs and line feeds: nearly every string, and none of these is ever spelled out.
    private static func isPlain(_ text: String) -> Bool {
        text.utf8.allSatisfy { $0 == 0x09 || $0 == 0x0A || (0x20...0x7E).contains($0) }
    }

    /// Every key and string of the arguments.
    private static func strings(_ value: JSONValue) -> [String] {
        switch value {
        case .string(let string): [string]
        case .array(let values): values.flatMap(strings)
        case .object(let object): object.flatMap { [$0.key] + strings($0.value) }
        case .null, .bool, .number: []
        }
    }

    /// The built-in tools the Mac has its own words for.
    private static let knownTools: Set<String> = [
        "run_shell", "Bash", "read_file", "Read", "list_directory", "LS", "Write", "Edit", "MultiEdit", "NotebookEdit",
        "web_open", "web_follow", "web_read", "WebFetch", "web_search", "WebSearch"
    ]
    /// The longest name a title shows, as on the Mac.
    private static let nameLimit = 40

    /// The names a title has to quote: the server and the tool of an MCP call, or a tool the app has no words for.
    private static func names(_ record: ToolBlockRecord) -> [String] {
        if let origin = record.origin { return [origin.server, origin.tool] }
        return knownTools.contains(record.call.name) || record.mcpStepName != nil ? [] : [record.call.name]
    }

    /// A name, spelled. It cannot close the quotes it is shown between.
    private static func spelledName(_ name: String) -> String {
        // By scalar: a combining mark on a quote makes it one character with it, which still closes the quotes.
        var out = String.UnicodeScalarView()
        for scalar in VisibleText.marked(name, oneLine: true, doublingBackslashes: true).unicodeScalars {
            if scalar == "\u{201C}" || scalar == "\u{201D}" {
                out.append(contentsOf: VisibleText.unicodeForm(scalar).unicodeScalars)
            } else {
                out.append(scalar)
            }
        }
        return String(out)
    }

    private static func quoted(_ name: String) -> String {
        let spelled = spelledName(name)
        let short = spelled.count <= nameLimit ? spelled : spelled.prefix(nameLimit - 1) + "\u{2026}"
        return "\u{201C}\(short)\u{201D}"
    }

    private static func title(_ record: ToolBlockRecord) -> String {
        let names = names(record).map(quoted).joined(separator: " \u{00B7} ")
        if record.origin != nil {
            // The waiting card asks as the Mac does; an answered one also says what it was about.
            guard record.status != .awaitingApproval, let summary = record.mcpArgumentSummary else { return names }
            return "\(names) \u{201C}\(spelledName(summary))\u{201D}"
        }
        if let step = record.mcpStepTitle { return VisibleText.marked(step, oneLine: true) }
        return names.isEmpty ? record.call.name.replacingOccurrences(of: "_", with: " ") : names
    }

    private static func full(_ names: [String]) -> (String?, String?) {
        let spelled = names.map(spelledName)
        guard spelled.contains(where: { $0.count > nameLimit }) else { return (nil, nil) }
        let full = spelled.map { "\u{201C}\($0)\u{201D}" }.joined(separator: " \u{00B7} ")
        // Scalars: one character can hold thousands of combining marks.
        let count = names.reduce(0) { $0 + $1.unicodeScalars.count }
        return (full, "\(names.count > 1 ? "Names" : "Name"): \(count.formatted()) characters")
    }

    /// The Mac's words: an MCP call names its server first.
    private static func reason(_ record: ToolBlockRecord) -> String? {
        let asked = record.askReason.flatMap { $0.isEmpty ? nil : VisibleText.spelledProse($0) }
        guard let origin = record.origin else { return asked }
        let from = "From the \(quoted(origin.server)) MCP server."
        return asked.map { "\(from) \($0)" } ?? from
    }

    private static func pretty(_ arguments: [String: JSONValue]) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(arguments)).flatMap { String(bytes: $0, encoding: .utf8) } ?? ""
    }

    /// Whether a character that hides or changes the reading is gone from what is shown. Line breaks and tabs are no
    /// such characters, and the app's own `⟨ ⟩` are not counted.
    private static func spelled(_ raw: String, as shown: String) -> Bool {
        func count(_ text: String) -> Int {
            text.unicodeScalars.reduce(0) { total, scalar in
                switch scalar.value {
                case 0x09, 0x0A, 0x0D, 0x20...0x7E, 0x27E8, 0x27E9: total
                default: total + 1
                }
            }
        }
        // A lone carriage return is spelled out too; one before a line break is only how the line ends.
        func returns(_ text: String) -> Bool {
            var last: Unicode.Scalar = " "
            for scalar in text.unicodeScalars {
                if last == "\r", scalar != "\n" { return true }
                last = scalar
            }
            return last == "\r"
        }
        return count(shown) < count(raw) || returns(raw)
    }

    /// All of the arguments, in pieces small enough to draw.
    public func pieces() -> [Piece] {
        var pieces: [Piece] = []
        for segment in segments {
            var lines: [Substring] = []
            var size = 0
            var continuing = false
            func add(_ text: String) {
                pieces.append(Piece(id: pieces.count, text: text, isRest: segment.isRest, continuesLine: continuing))
                continuing = false
            }
            func flush() {
                if !lines.isEmpty { add(lines.joined(separator: "\n")) }
                lines = []
                size = 0
            }
            for var line in segment.shown.split(separator: "\n", omittingEmptySubsequences: false) {
                var length = line.count
                if length > Self.pieceCharacters {
                    flush()
                    var characters = Array(line)[...]
                    while characters.count > Self.pieceCharacters {
                        let head = Array(characters.prefix(Self.pieceCharacters + 10))
                        let end = VisibleText.cut(head, at: Self.pieceCharacters)
                        add(String(head[..<end]))
                        continuing = true
                        characters = characters.dropFirst(end)
                    }
                    line = Substring(String(characters))
                    length = characters.count
                }
                if lines.count == Self.pieceLines || size + length + 1 > Self.pieceCharacters { flush() }
                lines.append(line)
                size += length + 1
            }
            flush()
        }
        return pieces
    }

    private static func preview(_ segments: [Segment]) -> ([Piece], Omission?) {
        var shown: [Piece] = []
        var total = 0, whole = 0, room = previewCharacters, cutOff = 0
        var full = false
        for segment in segments {
            var lines: [String] = []
            for line in segment.shown.split(separator: "\n", omittingEmptySubsequences: false) {
                total += 1
                if full || whole == previewLines { continue }
                let length = line.count
                if length <= room {
                    lines.append(String(line))
                    room -= length
                    whole += 1
                } else {
                    let head = Array(line.prefix(room + 10))
                    let end = VisibleText.cut(head, at: room)
                    lines.append(String(head[..<end]))
                    cutOff = length - end
                    full = true
                }
            }
            if !lines.isEmpty {
                shown.append(Piece(id: shown.count, text: lines.joined(separator: "\n"), isRest: segment.isRest,
                                   continuesLine: false))
            }
        }
        let left = total - whole
        if left == 0 { return (shown, nil) }
        return (shown, left == 1 && cutOff > 0 ? .characters(cutOff) : .lines(left))
    }
}
