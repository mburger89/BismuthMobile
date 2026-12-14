import BismuthWire
import Foundation

/// The slash-command list the composer offers while the text is a bare `/word`.
public enum SlashCommands {
    /// Commands whose name starts with what was typed after the `/`. Empty unless the whole text is `/` plus
    /// non-space characters, so ordinary messages and finished commands show nothing.
    public static func matches(_ text: String, in commands: [RemoteCommandInfo]) -> [RemoteCommandInfo] {
        guard text.hasPrefix("/"), !text.contains(where: \.isWhitespace) else { return [] }
        let typed = text.dropFirst().lowercased()
        return commands.filter { bare($0.name).lowercased().hasPrefix(typed) }
    }

    /// The text to put in the box for a picked command: the command, and a space when it takes an argument.
    public static func completion(for command: RemoteCommandInfo) -> String {
        "/" + bare(command.name) + (command.takesArgument ? " " : "")
    }

    private static func bare(_ name: String) -> String { name.hasPrefix("/") ? String(name.dropFirst()) : name }
}

/// The task card as the edit sheet holds it: plain text fields, turned into the edits the Mac understands.
public struct TaskCardDraft: Equatable, Sendable {
    public var goal: String
    /// One plan item per line.
    public var plan: String
    public var now: String
    public var next: String

    public init(_ card: TaskCard) {
        goal = card.goal?.text ?? ""
        plan = card.plan.map(\.text).joined(separator: "\n")
        now = card.now?.text ?? ""
        next = card.next?.text ?? ""
    }

    /// Only the parts that differ from `card`.
    public func edits(against card: TaskCard) -> [CardEdit] {
        let before = TaskCardDraft(card)
        var edits: [CardEdit] = []
        if goal != before.goal { edits.append(.goal(goal)) }
        if plan != before.plan {
            edits.append(.plan(plan.split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }))
        }
        if now != before.now { edits.append(.now(now)) }
        if next != before.next { edits.append(.next(next)) }
        return edits
    }
}

/// Lets a scanner report one code at a time: after a code is taken no more are, until `reset()` (pairing failed).
public struct ScanGate: Sendable {
    private var taken = false
    public init() {}

    public mutating func accept() -> Bool {
        if taken { return false }
        taken = true
        return true
    }

    public mutating func reset() { taken = false }
}
