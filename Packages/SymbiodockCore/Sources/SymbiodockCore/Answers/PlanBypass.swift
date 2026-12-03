import Foundation

/// Whether a Claude Code session allows bypass permissions, so the plan card offers it (spec §4).
public enum PlanBypass {
    /// The transcript bytes to read from the end.
    public static let transcriptTailBytes = 1 << 20

    public static func isAllowed(transcriptTail: Data?, settings: [Data]) -> Bool {
        let permissions = settings.compactMap { data -> [String: Any]? in
            guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
            return object["permissions"] as? [String: Any]
        }
        if permissions.contains(where: { $0["disableBypassPermissionsMode"] as? String == "disable" }) { return false }
        if permissions.contains(where: { $0["defaultMode"] as? String == "bypassPermissions" }) { return true }
        guard let transcriptTail else { return false }
        let text = String(decoding: transcriptTail, as: UTF8.self)
        return text.range(of: #""permissionMode"\s*:\s*"bypassPermissions""#, options: .regularExpression) != nil
    }
}
