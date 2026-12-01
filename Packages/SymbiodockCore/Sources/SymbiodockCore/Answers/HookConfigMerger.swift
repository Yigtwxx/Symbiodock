import Foundation

/// Pure merge of our hook entries into a Claude Code / Codex hooks config.
public enum HookConfigMerger {
    public struct Hook: Equatable, Sendable {
        public let event: String
        public let matcher: String?
        public let timeout: Int

        public init(event: String, matcher: String?, timeout: Int) {
            self.event = event
            self.matcher = matcher
            self.timeout = timeout
        }
    }

    public enum MergeError: Error, Equatable {
        case invalidJSON
        case unexpectedShape
    }

    public static let claudeHooks: [Hook] = [
        Hook(event: "PermissionRequest", matcher: "*", timeout: 86400),
        Hook(event: "Elicitation", matcher: nil, timeout: 86400),
    ]

    public static let codexHooks: [Hook] = [
        Hook(event: "PermissionRequest", matcher: nil, timeout: 86400),
    ]

    private static let marker = "symbiodock-bridge"

    /// Returns the new file bytes, or nil when nothing changes. Throws on invalid input.
    public static func merged(_ existing: Data?, hooks: [Hook], command: String) throws -> Data? {
        var root: [String: Any] = [:]
        if let existing, !existing.allSatisfy({ $0 == 0x20 || $0 == 0x0A || $0 == 0x0D || $0 == 0x09 }) {
            guard let parsed = try? JSONSerialization.jsonObject(with: existing) else {
                throw MergeError.invalidJSON
            }
            guard let object = parsed as? [String: Any] else { throw MergeError.unexpectedShape }
            root = object
        }
        var table: [String: Any] = [:]
        if let value = root["hooks"] {
            guard let object = value as? [String: Any] else { throw MergeError.unexpectedShape }
            table = object
        }
        var events: [String: [[String: Any]]] = [:]
        for (event, value) in table {
            guard let groups = value as? [[String: Any]] else { throw MergeError.unexpectedShape }
            events[event] = groups
        }

        if isCurrent(events, hooks: hooks, command: command) { return nil }

        for (event, groups) in events {
            events[event] = groups.compactMap(strippingOurs)
        }
        for hook in hooks {
            var group: [String: Any] = [
                "hooks": [["type": "command", "command": command, "timeout": hook.timeout] as [String: Any]]
            ]
            if let matcher = hook.matcher { group["matcher"] = matcher }
            events[hook.event, default: []].append(group)
        }

        root["hooks"] = events as [String: Any]
        return try JSONSerialization.data(
            withJSONObject: root,
            options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        )
    }

    private static func isOurs(_ hook: [String: Any]) -> Bool {
        (hook["command"] as? String)?.contains(marker) == true
    }

    private static func ourHooks(in group: [String: Any]) -> [[String: Any]] {
        (group["hooks"] as? [[String: Any]] ?? []).filter(isOurs)
    }

    /// Removes our hooks from a group; nil when nothing is left in it.
    private static func strippingOurs(_ group: [String: Any]) -> [String: Any]? {
        guard let inner = group["hooks"] as? [[String: Any]] else { return group }
        let kept = inner.filter { !isOurs($0) }
        if kept.count == inner.count { return group }
        if kept.isEmpty { return nil }
        var copy = group
        copy["hooks"] = kept
        return copy
    }

    private static func isCurrent(_ events: [String: [[String: Any]]], hooks: [Hook], command: String) -> Bool {
        let total = events.values.joined().reduce(0) { $0 + ourHooks(in: $1).count }
        guard total == hooks.count else { return false }
        return hooks.allSatisfy { hook in
            (events[hook.event] ?? []).contains { group in
                guard group["matcher"] as? String == hook.matcher else { return false }
                let ours = ourHooks(in: group)
                guard ours.count == 1, let entry = ours.first else { return false }
                return entry["command"] as? String == command && entry["timeout"] as? Int == hook.timeout
            }
        }
    }
}
