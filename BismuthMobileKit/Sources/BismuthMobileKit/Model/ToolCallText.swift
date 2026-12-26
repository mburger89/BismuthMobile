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
    private struct Segment {
        let raw: String
        let shown: String
        let isRest: Bool
    }

    public let title: String
    public let reason: String?
    /// All of the arguments.
    public let pieces: [Piece]
    /// Their first lines, for an answered call.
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
        let rawTitle = record.mcpStepTitle ?? call.name
        title = record.mcpStepTitle.map { VisibleText.marked($0, oneLine: true) }
            ?? VisibleText.spelledLine(call.name).replacingOccurrences(of: "_", with: " ")
        let rawReason = record.askReason ?? ""
        reason = rawReason.isEmpty ? nil : VisibleText.spelledProse(rawReason)

        // As the Mac: a built-in call's command or path as it is, everything else as JSON.
        var rest = call.arguments
        var segments: [Segment] = []
        if record.origin == nil {
            for key in ["command", "path", "file_path", "url", "query"] {
                guard case .string(let value)? = rest[key], !value.isEmpty else { continue }
                rest[key] = nil
                let shown = VisibleText.marked(value, doublingBackslashes: true)
                segments.append(Segment(raw: value, shown: shown, isRest: false))
                break
            }
        }
        if !rest.isEmpty {
            let json = Self.pretty(rest)
            segments.append(Segment(raw: json, shown: VisibleText.marked(json), isRest: !segments.isEmpty))
        }

        pieces = Self.pieces(segments)
        let lines = segments.reduce(0) { $0 + $1.shown.split(separator: "\n", omittingEmptySubsequences: false).count }
        startsAboveNote = lines > 1 ? "\(lines.formatted()) lines, starts above" : "Starts above"
        (preview, omission) = Self.preview(segments)

        var warnings: [String] = []
        if Self.spelled(rawTitle, as: title) || Self.spelled(rawReason, as: reason ?? "")
            || segments.contains(where: { Self.spelled($0.raw, as: $0.shown) }) {
            warnings.append(Self.spelledWarning)
        }
        let drawn = segments.map(\.shown) + [call.name, record.origin?.server ?? "", record.origin?.tool ?? ""]
        if drawn.contains(where: VisibleText.holdsRightToLeft) { warnings.append(Self.rightToLeftWarning) }
        self.warnings = warnings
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

    private static func pieces(_ segments: [Segment]) -> [Piece] {
        var pieces: [Piece] = []
        for segment in segments {
            var lines: [Substring] = []
            var size = 0
            func add(_ text: String) { pieces.append(Piece(id: pieces.count, text: text, isRest: segment.isRest)) }
            func flush() {
                if !lines.isEmpty { add(lines.joined(separator: "\n")) }
                lines = []
                size = 0
            }
            for var line in segment.shown.split(separator: "\n", omittingEmptySubsequences: false) {
                var length = line.count
                if length > pieceCharacters {
                    flush()
                    var characters = Array(line)[...]
                    while characters.count > pieceCharacters {
                        let head = Array(characters.prefix(pieceCharacters + 10))
                        let end = VisibleText.cut(head, at: pieceCharacters)
                        add(String(head[..<end]))
                        characters = characters.dropFirst(end)
                    }
                    line = Substring(String(characters))
                    length = characters.count
                }
                if lines.count == pieceLines || size + length + 1 > pieceCharacters { flush() }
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
                shown.append(Piece(id: shown.count, text: lines.joined(separator: "\n"), isRest: segment.isRest))
            }
        }
        let left = total - whole
        if left == 0 { return (shown, nil) }
        return (shown, left == 1 && cutOff > 0 ? .characters(cutOff) : .lines(left))
    }
}
