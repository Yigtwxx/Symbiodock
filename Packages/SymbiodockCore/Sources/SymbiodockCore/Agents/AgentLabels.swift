import Foundation

/// The words the Agents tab uses.
public enum AgentLabels {
    /// 30 → "<1m", 125 → "2m", 3840 → "1h 4m".
    public static func duration(_ interval: TimeInterval) -> String {
        guard interval.isFinite, interval >= 60 else { return "<1m" }
        // Clamp first: Int(_:) traps for a huge finite value (ten years of minutes is plenty).
        let minutes = Int(min(interval / 60, 5_256_000))
        return minutes < 60 ? "\(minutes)m" : "\(minutes / 60)h \(minutes % 60)m"
    }

    public static func status(_ state: AgentRowState, since: Date, now: Date) -> String {
        let elapsed = duration(now.timeIntervalSince(since))
        switch state {
        case .needsInput: return "Needs input"
        case .working: return "Working \(elapsed)"
        case .compacting: return "Compacting"
        case .finished: return "Done \(elapsed)"
        case .running: return "Running"
        case .idle: return "Idle \(elapsed)"
        }
    }

    /// A subagent's trailing text: how long it has run, or `Done`.
    public static func branchStatus(_ subagent: AgentSubagent, now: Date) -> String {
        subagent.isFinished ? "Done" : duration(now.timeIntervalSince(subagent.since))
    }

    /// What VoiceOver reads for a line below a row.
    public static func branchDescription(_ branch: AgentBranch, now: Date) -> String {
        switch branch {
        case .subagent(let subagent):
            subagent.isFinished
                ? "Subagent \(subagent.title), done"
                : "Subagent \(subagent.title), working \(branchStatus(subagent, now: now))"
        case .more(let count):
            "\(count) more subagents"
        }
    }

    /// "Edited 3 files · ran 4 commands · 2m ago". When the counts are not whole, or the
    /// turn did neither, its last step: "Last: Read Notes.md · 2m ago". Nil with neither.
    public static func lastTurn(_ turn: AgentTurnSummary, now: Date) -> String? {
        let elapsed = now.timeIntervalSince(turn.endedAt)
        let when = elapsed < 60 ? "just now" : "\(duration(elapsed)) ago"
        var parts: [String] = []
        if turn.isWhole, turn.editedFiles > 0 {
            parts.append("edited \(turn.editedFiles) \(turn.editedFiles == 1 ? "file" : "files")")
        }
        if turn.isWhole, turn.commands > 0 {
            parts.append("ran \(turn.commands) \(turn.commands == 1 ? "command" : "commands")")
        }
        guard let first = parts.first else {
            guard let step = turn.lastStep else { return nil }
            let what = step.detail.isEmpty ? step.name : "\(step.name) \(step.detail)"
            return "Last: \(what) · \(when)"
        }
        parts[0] = first.prefix(1).uppercased() + first.dropFirst()
        parts.append(when)
        return parts.joined(separator: " · ")
    }

    /// 850 → "850", 128_400 → "128k", 1_000_000 → "1M", 1_250_000 → "1.3M".
    public static func tokens(_ count: Int) -> String {
        if count < 1000 { return "\(max(count, 0))" }
        if count < 999_500 { return "\(Int((Double(count) / 1000).rounded()))k" }
        let millions = Double(count) / 1_000_000
        let rounded = (millions * 10).rounded() / 10
        return rounded == rounded.rounded() ? "\(Int(rounded))M" : "\(rounded)M"
    }

    /// "Context 64% · 128k / 200k".
    public static func context(_ use: AgentContextUse) -> String {
        let percent = Int((use.fraction * 100).rounded(.down))
        return "Context \(percent)% · \(tokens(use.tokens)) / \(tokens(use.window))"
    }

    /// "1 needs input · 2 working"; nil when both counts are zero.
    public static func summary(needsInput: Int, working: Int) -> String? {
        var parts: [String] = []
        if needsInput > 0 { parts.append("\(needsInput) needs input") }
        if working > 0 { parts.append("\(working) working") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
