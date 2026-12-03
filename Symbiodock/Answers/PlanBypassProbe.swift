import Foundation
import SymbiodockCore

/// Reads the files that tell whether a Claude Code session allows bypass permissions (spec §4).
/// Read only: nothing is written, and no path or content is logged.
enum PlanBypassProbe {
    nonisolated static func isAllowed(for request: HookRequest) -> Bool {
        guard request.source == .claude, case .planApproval = request.question else { return false }
        var paths = [NSHomeDirectory() + "/.claude/settings.json"]
        if !request.cwd.isEmpty {
            paths.append(request.cwd + "/.claude/settings.json")
            paths.append(request.cwd + "/.claude/settings.local.json")
        }
        let settings = paths.compactMap { FileManager.default.contents(atPath: $0) }
        return PlanBypass.isAllowed(transcriptTail: transcriptTail(of: request), settings: settings)
    }

    /// The last `PlanBypass.transcriptTailBytes` of the session transcript; nil when unknown.
    private nonisolated static func transcriptTail(of request: HookRequest) -> Data? {
        guard let root = try? JSONSerialization.jsonObject(with: request.payload) as? [String: Any],
            let path = root["transcript_path"] as? String, !path.isEmpty,
            let handle = FileHandle(forReadingAtPath: path)
        else { return nil }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd() else { return nil }
        let count = UInt64(PlanBypass.transcriptTailBytes)
        guard (try? handle.seek(toOffset: size > count ? size - count : 0)) != nil else { return nil }
        return try? handle.readToEnd()
    }
}
