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

    /// `Elicitation` is not installed: that hook runs before the terminal dialog, so the
    /// terminal could not show it. Entries of ours left by older versions are removed.
    public static let claudeHooks: [Hook] = [
        Hook(event: "PermissionRequest", matcher: "*", timeout: 86400),
    ]

    /// Codex runs this hook before its terminal approval, so it must end soon: the hook is
    /// killed after `codexHookTimeout`, and the bridge gives up by itself `codexBridgeDeadline`
    /// seconds in (a margin before the kill) so Codex falls back to its terminal prompt.
    public static let codexHookTimeout = 60
    public static let codexBridgeDeadline = codexHookTimeout - 5

    public static let codexHooks: [Hook] = [
        Hook(event: "PermissionRequest", matcher: nil, timeout: codexHookTimeout),
    ]

    private static let marker = "symbiodock-bridge"

    private typealias Member = OrderedJSON.Member
    /// A group is an object; its members stay in the owner's order.
    private typealias Group = [Member]

    /// Returns the new file bytes, or nil when nothing changes. Throws on invalid input.
    ///
    /// Only our own entries are added, replaced or removed. Everything else keeps its order,
    /// its number literals and, when the file was pretty-printed by Claude Code
    /// (`JSON.stringify(…, null, 2)`) or Foundation, its exact lines; whether the file ended
    /// with a newline is kept.
    public static func merged(_ existing: Data?, hooks: [Hook], command: String) throws -> Data? {
        var root: [Member] = []
        var layout = OrderedJSON.Layout.javaScript
        var endsWithNewline = true
        if let existing, !existing.allSatisfy({ $0 == 0x20 || $0 == 0x0A || $0 == 0x0D || $0 == 0x09 }) {
            let parsed: (value: OrderedJSON, layout: OrderedJSON.Layout)
            do {
                parsed = try OrderedJSON.parseWithLayout(existing)
            } catch {
                throw MergeError.invalidJSON
            }
            guard let members = parsed.value.members else { throw MergeError.unexpectedShape }
            root = members
            layout = parsed.layout
            endsWithNewline = existing.last == 0x0A
        }
        var table: [Member] = []
        if let value = root.first(where: { $0.key == "hooks" })?.value {
            guard let members = value.members else { throw MergeError.unexpectedShape }
            table = members
        }
        var events: [(event: String, groups: [Group])] = []
        for member in table {
            guard case .array(let items) = member.value, let groups = objects(items) else {
                throw MergeError.unexpectedShape
            }
            events.append((member.key, groups))
        }

        if isCurrent(events, hooks: hooks, command: command) { return nil }

        // Events that held only our entries and are not installed any more disappear whole.
        var removedEvents: Set<String> = []
        for index in events.indices {
            let before = events[index].groups
            events[index].groups = before.compactMap(strippingOurs)
            if events[index].groups.isEmpty, !before.isEmpty,
               !hooks.contains(where: { $0.event == events[index].event }) {
                removedEvents.insert(events[index].event)
            }
        }
        events.removeAll { removedEvents.contains($0.event) }
        for hook in hooks {
            var group: Group = []
            if let matcher = hook.matcher { group.append(Member("matcher", .string(matcher))) }
            group.append(Member("hooks", .array([.object([
                Member("type", .string("command")),
                Member("command", .string(command)),
                Member("timeout", .number(String(hook.timeout))),
            ])])))
            if let index = events.firstIndex(where: { $0.event == hook.event }) {
                events[index].groups.append(group)
            } else {
                events.append((hook.event, [group]))
            }
        }

        // Existing events keep their place; new ones are inserted where no line changes.
        var newTable = table.filter { !removedEvents.contains($0.key) }
        for (event, groups) in events {
            let value = OrderedJSON.array(groups.map { .object($0) })
            if let index = newTable.firstIndex(where: { $0.key == event }) {
                newTable[index].value = value
            } else {
                newTable = inserting(Member(event, value), into: newTable)
            }
        }
        if let index = root.firstIndex(where: { $0.key == "hooks" }) {
            root[index].value = .object(newTable)
        } else {
            root = inserting(Member("hooks", .object(newTable)), into: root)
        }

        var text = OrderedJSON.object(root).serialized(layout)
        if endsWithNewline { text += "\n" }
        return Data(text.utf8)
    }

    /// Adds a multi-line member so that no existing line of a pretty-printed file changes:
    /// last when the current last value closes on its own line (the new value's closing line
    /// then follows the old one, which only gains a comma's worth of new line), else first.
    private static func inserting(_ member: Member, into members: [Member]) -> [Member] {
        switch members.last?.value {
        case .object(let inner) where !inner.isEmpty: return members + [member]
        case .array(let inner) where !inner.isEmpty: return members + [member]
        default: return [member] + members
        }
    }

    /// The items as objects, or nil when one is not an object.
    private static func objects(_ items: [OrderedJSON]) -> [Group]? {
        var result: [Group] = []
        for item in items {
            guard let members = item.members else { return nil }
            result.append(members)
        }
        return result
    }

    private static func value(_ key: String, in object: [Member]) -> OrderedJSON? {
        object.first { $0.key == key }?.value
    }

    private static func string(_ key: String, in object: [Member]) -> String? {
        if case .string(let text) = value(key, in: object) { return text }
        return nil
    }

    private static func innerHooks(_ group: Group) -> [Group]? {
        guard case .array(let items) = value("hooks", in: group) else { return nil }
        return objects(items)
    }

    private static func isOurs(_ hook: [Member]) -> Bool {
        string("command", in: hook)?.contains(marker) == true
    }

    private static func ourHooks(in group: Group) -> [[Member]] {
        (innerHooks(group) ?? []).filter(isOurs)
    }

    /// Removes our hooks from a group; nil when nothing is left in it.
    private static func strippingOurs(_ group: Group) -> Group? {
        guard let inner = innerHooks(group) else { return group }
        let kept = inner.filter { !isOurs($0) }
        if kept.count == inner.count { return group }
        if kept.isEmpty { return nil }
        var copy = group
        if let index = copy.firstIndex(where: { $0.key == "hooks" }) {
            copy[index].value = .array(kept.map { .object($0) })
        }
        return copy
    }

    private static func timeout(of hook: [Member]) -> Double? {
        if case .number(let literal) = value("timeout", in: hook) { return Double(literal) }
        return nil
    }

    private static func isCurrent(
        _ events: [(event: String, groups: [Group])], hooks: [Hook], command: String
    ) -> Bool {
        let total = events.flatMap(\.groups).reduce(0) { $0 + ourHooks(in: $1).count }
        guard total == hooks.count else { return false }
        return hooks.allSatisfy { hook in
            (events.first { $0.event == hook.event }?.groups ?? []).contains { group in
                guard string("matcher", in: group) == hook.matcher else { return false }
                let ours = ourHooks(in: group)
                guard ours.count == 1, let entry = ours.first else { return false }
                return string("command", in: entry) == command && timeout(of: entry) == Double(hook.timeout)
            }
        }
    }
}
