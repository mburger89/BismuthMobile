import Foundation

/// A reply split into prose and fenced code blocks, so the screen can show code as monospaced cards.
public enum MarkdownSegment: Equatable, Sendable {
    case prose(String)
    case code(language: String?, text: String)

    /// Splits at ``` fences. A fence that is never closed (a reply still streaming) runs to the end.
    public static func parse(_ text: String) -> [MarkdownSegment] {
        var segments: [MarkdownSegment] = []
        var prose: [Substring] = []
        var code: [Substring] = []
        var language: String?
        var inCode = false
        func flushProse() {
            let joined = prose.joined(separator: "\n").trimmingCharacters(in: .newlines)
            if !joined.isEmpty { segments.append(.prose(joined)) }
            prose = []
        }
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                if inCode {
                    segments.append(.code(language: language, text: code.joined(separator: "\n")))
                    code = []
                    inCode = false
                } else {
                    flushProse()
                    let tag = trimmed.dropFirst(3).trimmingCharacters(in: .whitespaces)
                    language = tag.isEmpty ? nil : tag
                    inCode = true
                }
            } else if inCode {
                code.append(line)
            } else {
                prose.append(line)
            }
        }
        if inCode { segments.append(.code(language: language, text: code.joined(separator: "\n"))) } else { flushProse() }
        return segments
    }
}

extension ToolBlockRecord {
    /// The call's arguments on a few short lines (`key: value`), for the tool card.
    public var argumentLines: [String] {
        call.arguments.keys.sorted().map { key in
            let value: String
            switch call.arguments[key] {
            case .string(let text)?: value = text
            case .number(let number)?: value = number.rounded() == number ? String(Int(number)) : String(number)
            case .bool(let flag)?: value = flag ? "true" : "false"
            case .null?, nil: value = "null"
            case let other?: value = (try? String(data: RemoteProtocol.makeEncoder().encode(other), encoding: .utf8)) ?? ""
            }
            return "\(key): \(value)"
        }
    }
}
