import Foundation

/// What a session is doing right now and what it runs on, as its transcript tells it.
/// Spec: `2026-12-03-live-step-design.md`.
public struct AgentInsight: Equatable, Sendable {
    /// The turn's latest step; nil when the session is not on a turn.
    public var step: AgentStep?
    /// What the last turn did; nil while a turn runs.
    public var lastTurn: AgentTurnSummary?
    public var model: AgentModel?
    public var effort: AgentEffort?
    public var context: AgentContextUse?

    public init(
        step: AgentStep? = nil, lastTurn: AgentTurnSummary? = nil, model: AgentModel? = nil,
        effort: AgentEffort? = nil, context: AgentContextUse? = nil
    ) {
        self.step = step
        self.lastTurn = lastTurn
        self.model = model
        self.effort = effort
        self.context = context
    }
}

/// The kind of a step, which picks its mark and colour.
public enum AgentStepKind: Hashable, Sendable {
    case edit, command, read, search, agent, web, thinking, other
}

/// One tool call, put in a few words.
public struct AgentStep: Hashable, Sendable {
    public let kind: AgentStepKind
    /// The tool's short name: "Edit", "Bash".
    public let name: String
    /// What it works on: a file name, a command, a pattern; empty when nothing fits.
    public let detail: String

    public init(kind: AgentStepKind, name: String, detail: String) {
        self.kind = kind
        self.name = name
        self.detail = detail
    }

    /// A turn that has begun and has not called a tool yet.
    public static let thinking = AgentStep(kind: .thinking, name: "Thinking", detail: "")

    /// The longest detail kept; the view cuts it shorter to its width.
    static let maximumDetail = 160

    /// The step a `tool_use` stands for.
    public static func from(toolName name: String, input: [String: Any]) -> AgentStep {
        func string(_ key: String) -> String { (input[key] as? String) ?? "" }
        func fileName(_ key: String) -> String {
            let path = string(key)
            return path.isEmpty ? "" : (path as NSString).lastPathComponent
        }
        switch name {
        case "Edit", "MultiEdit", "Write":
            return AgentStep(kind: .edit, name: name, detail: oneLine(fileName("file_path")))
        case "NotebookEdit":
            return AgentStep(kind: .edit, name: name, detail: oneLine(fileName("notebook_path")))
        case "Read":
            return AgentStep(kind: .read, name: name, detail: oneLine(fileName("file_path")))
        case "Bash":
            return AgentStep(kind: .command, name: name, detail: firstLine(string("command")))
        case "Grep", "Glob":
            return AgentStep(kind: .search, name: name, detail: oneLine(string("pattern")))
        case "Agent", "Task":
            return AgentStep(kind: .agent, name: "Agent", detail: oneLine(string("description")))
        case "WebFetch":
            let host = URL(string: string("url"))?.host() ?? ""
            return AgentStep(kind: .web, name: name, detail: oneLine(host))
        case "WebSearch":
            return AgentStep(kind: .web, name: name, detail: oneLine(string("query")))
        default:
            // "mcp__<server>__<tool>": the server names the step, the tool details it.
            let parts = name.components(separatedBy: "__")
            if parts.count >= 3, parts[0] == "mcp" {
                return AgentStep(
                    kind: .other, name: oneLine(parts[1]),
                    detail: oneLine(parts[2...].joined(separator: "__")))
            }
            return AgentStep(kind: .other, name: oneLine(name), detail: "")
        }
    }

    /// The text on one line, its runs of white space made single, cut to the longest kept.
    static func oneLine(_ text: String) -> String {
        let words = text.split(whereSeparator: { $0.isWhitespace || $0.isNewline })
        return String(words.joined(separator: " ").prefix(maximumDetail))
    }

    /// The first line that has something on it, on one line.
    private static func firstLine(_ text: String) -> String {
        let line = text.split(whereSeparator: \.isNewline)
            .first { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        return oneLine(line.map(String.init) ?? "")
    }
}

/// What a finished turn did.
public struct AgentTurnSummary: Equatable, Sendable {
    /// How many different files it edited or wrote.
    public let editedFiles: Int
    /// How many shell commands it ran.
    public let commands: Int
    /// Its last tool call.
    public let lastStep: AgentStep?
    /// The turn's start was in the part of the transcript read, so the counts are whole.
    /// When it was not, only the last step is told.
    public let isWhole: Bool
    /// When its last reply was written.
    public let endedAt: Date

    public init(
        editedFiles: Int, commands: Int, lastStep: AgentStep? = nil, isWhole: Bool = true, endedAt: Date
    ) {
        self.editedFiles = editedFiles
        self.commands = commands
        self.lastStep = lastStep
        self.isWhole = isWhole
        self.endedAt = endedAt
    }
}

/// The model a session runs on.
public struct AgentModel: Equatable, Sendable {
    /// As the transcript has it: "claude-opus-5-5".
    public let id: String

    public init(id: String) {
        self.id = id
    }

    /// "claude-opus-5-5" → "Opus 5.5", "claude-3-5-haiku-20241022" → "Haiku 3.5". An id
    /// with no family word is shown as it is.
    public var displayName: String {
        var name = id.lowercased()
        if let bracket = name.firstIndex(of: "[") { name = String(name[..<bracket]) }
        if name.hasPrefix("claude-") { name.removeFirst("claude-".count) }
        let parts = name.split(separator: "-").map(String.init)
        guard let family = parts.first(where: { !$0.isEmpty && $0.allSatisfy(\.isLetter) }) else {
            return id
        }
        // A date suffix (eight digits) is not part of the version.
        let version = parts.filter { !$0.isEmpty && $0.count <= 2 && $0.allSatisfy(\.isNumber) }
        let word = family.prefix(1).uppercased() + family.dropFirst()
        return version.isEmpty ? word : "\(word) \(version.joined(separator: "."))"
    }

    /// The id asks for the long context window: "…[1m]" or "…-1m".
    public var asksForLongContext: Bool {
        let lowered = id.lowercased()
        return lowered.contains("[1m]") || lowered.hasSuffix("-1m")
    }
}

/// How hard the model is asked to think, as Claude Code records it per turn.
public enum AgentEffort: String, CaseIterable, Sendable {
    case low, medium, high, xhigh, max

    /// 1 for `low` up to 5 for `max`: how many of the five bars are lit.
    public var level: Int { (Self.allCases.firstIndex(of: self) ?? 0) + 1 }
}

/// How full a session's context window is.
public struct AgentContextUse: Equatable, Sendable {
    public static let standardWindow = 200_000
    public static let longWindow = 1_000_000
    /// From here on the line takes the compaction colour.
    public static let nearLimit = 0.8

    public let tokens: Int
    public let window: Int

    public init(tokens: Int, window: Int) {
        self.tokens = max(tokens, 0)
        self.window = max(window, 1)
    }

    /// 0 to 1.
    public var fraction: Double { min(Double(tokens) / Double(window), 1) }
    public var isNearLimit: Bool { fraction >= Self.nearLimit }

    /// The window the files do not state, guessed: the long one if the model id asks for
    /// it, or the session has held more than the standard window (`hasExceeded`, which the
    /// caller remembers), or holds it now; the standard one otherwise.
    public static func window(model: AgentModel?, tokens: Int, hasExceeded: Bool) -> Int {
        model?.asksForLongContext == true || hasExceeded || tokens > standardWindow
            ? longWindow : standardWindow
    }
}
