import Foundation

/// What the end of a Claude Code transcript says about the current turn and the model,
/// before the session's state decides what of it is shown.
public struct ClaudeTranscriptActivity: Equatable, Sendable {
    /// The last tool call since the last prompt; nil when the turn has called none.
    public var lastStep: AgentStep?
    /// Different files edited or written since the last prompt.
    public var editedFiles = 0
    /// Shell commands run since the last prompt.
    public var commands = 0
    /// The last prompt was found in the tail: the counts cover the whole turn.
    public var sawTurnStart = false
    /// When the last reply was written.
    public var lastReplyAt: Date?
    public var model: AgentModel?
    public var effort: AgentEffort?
    /// What the last reply's request held: its input, cached and cache-written tokens.
    public var contextTokens: Int?

    public init() {}

    /// What the island shows: the step while working, the turn's summary otherwise.
    /// `hasExceeded`: the session once held more than the standard window.
    public func insight(isWorking: Bool, hasExceeded: Bool) -> AgentInsight {
        var insight = AgentInsight(model: model, effort: effort)
        if isWorking {
            insight.step = lastStep ?? .thinking
        } else if let lastReplyAt, lastStep != nil {
            insight.lastTurn = AgentTurnSummary(
                editedFiles: editedFiles, commands: commands, lastStep: lastStep,
                isWhole: sawTurnStart, endedAt: lastReplyAt)
        }
        if let contextTokens {
            insight.context = AgentContextUse(
                tokens: contextTokens,
                window: AgentContextUse.window(
                    model: model, tokens: contextTokens, hasExceeded: hasExceeded))
        }
        return insight
    }
}

/// Reads `ClaudeTranscriptActivity` from a transcript's end. Spec:
/// `2026-12-03-live-step-design.md`, section 3.
public enum ClaudeTranscriptInsightReader {
    /// The same tail the question reader takes.
    public static let tailSize = ClaudeTranscriptPromptReader.tailSize

    private static let assistantMarker = Data("\"type\":\"assistant\"".utf8)
    private static let userMarker = Data("\"type\":\"user\"".utf8)
    private static let toolResultMarker = Data("\"tool_result\"".utf8)
    private static let editTools: Set<String> = ["Edit", "MultiEdit", "Write", "NotebookEdit"]

    /// Walks the lines from the end: tool calls are gathered back to the last prompt, the
    /// model, effort and token count are taken from the last reply that has them. Lines
    /// that are cut off or are not JSON, and a subagent's lines, are skipped.
    public static func activity(inTail data: Data) -> ClaudeTranscriptActivity {
        var activity = ClaudeTranscriptActivity()
        var reachedPrompt = false
        var editedPaths = Set<String>()

        for line in data.split(separator: UInt8(ascii: "\n")).reversed() {
            let isAssistant = line.range(of: assistantMarker) != nil
            // Tool results are the bulk of the user lines and never a prompt: not parsed.
            let maybePrompt = !reachedPrompt && line.range(of: userMarker) != nil
                && line.range(of: toolResultMarker) == nil
            guard isAssistant || maybePrompt,
                  let object = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                  object["isSidechain"] as? Bool != true
            else { continue }

            switch object["type"] as? String {
            case "assistant":
                guard let message = object["message"] as? [String: Any] else { continue }
                let modelID = message["model"] as? String
                // Claude Code writes its own notices as replies of a made-up model.
                if modelID == "<synthetic>" { continue }
                if activity.lastReplyAt == nil {
                    activity.lastReplyAt = (object["timestamp"] as? String).flatMap(timestamp)
                }
                if activity.model == nil, let modelID, !modelID.isEmpty {
                    activity.model = AgentModel(id: modelID)
                }
                if activity.effort == nil, let effort = object["effort"] as? String {
                    activity.effort = AgentEffort(rawValue: effort)
                }
                if activity.contextTokens == nil, let usage = message["usage"] as? [String: Any] {
                    activity.contextTokens = tokens(inUsage: usage)
                }
                guard !reachedPrompt, let content = message["content"] as? [[String: Any]] else { continue }
                for item in content.reversed() where item["type"] as? String == "tool_use" {
                    guard let name = item["name"] as? String else { continue }
                    let input = item["input"] as? [String: Any] ?? [:]
                    if activity.lastStep == nil {
                        activity.lastStep = AgentStep.from(toolName: name, input: input)
                    }
                    if editTools.contains(name),
                       let path = (input["file_path"] ?? input["notebook_path"]) as? String {
                        editedPaths.insert(path)
                    } else if name == "Bash" {
                        activity.commands += 1
                    }
                }
            case "user":
                if isPrompt(object) { reachedPrompt = true }
            default:
                continue
            }
            if reachedPrompt, activity.model != nil, activity.effort != nil, activity.contextTokens != nil {
                break
            }
        }
        activity.editedFiles = editedPaths.count
        activity.sawTurnStart = reachedPrompt
        return activity
    }

    /// Whether any reply in `data` held more than the standard context window. For a whole
    /// transcript read in pieces: the caller feeds it whole lines (a piece cut at its last
    /// newline). Lines that are cut off, a subagent's and Claude Code's own are skipped.
    public static func exceedsStandardWindow(inLines data: Data) -> Bool {
        for line in data.split(separator: UInt8(ascii: "\n"))
        where line.range(of: assistantMarker) != nil && line.range(of: usageMarker) != nil {
            guard let object = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                  object["isSidechain"] as? Bool != true,
                  let message = object["message"] as? [String: Any],
                  message["model"] as? String != "<synthetic>",
                  let usage = message["usage"] as? [String: Any]
            else { continue }
            if tokens(inUsage: usage) > AgentContextUse.standardWindow { return true }
        }
        return false
    }

    private static let usageMarker = Data("\"usage\"".utf8)

    /// What a request held: its input, cached and cache-written tokens.
    private static func tokens(inUsage usage: [String: Any]) -> Int {
        ["input_tokens", "cache_read_input_tokens", "cache_creation_input_tokens"]
            .reduce(0) { $0 + ((usage[$1] as? Int) ?? 0) }
    }

    /// A user record that the user wrote: not a tool result, not Claude Code's own notes.
    private static func isPrompt(_ object: [String: Any]) -> Bool {
        if object["isMeta"] as? Bool == true || object["isCompactSummary"] as? Bool == true {
            return false
        }
        guard let message = object["message"] as? [String: Any] else { return false }
        if let text = message["content"] as? String {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return !trimmed.isEmpty && !trimmed.hasPrefix("<local-command") && !trimmed.hasPrefix("<command-")
        }
        if let items = message["content"] as? [[String: Any]] {
            return !items.isEmpty && !items.contains { $0["type"] as? String == "tool_result" }
        }
        return false
    }

    /// "2026-11-15T20:42:20.696Z", with or without the fraction.
    private static func timestamp(_ string: String) -> Date? {
        if let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(string) {
            return date
        }
        return try? Date.ISO8601FormatStyle().parse(string)
    }
}
