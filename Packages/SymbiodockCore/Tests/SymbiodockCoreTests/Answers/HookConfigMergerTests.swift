import Foundation
import Testing
@testable import SymbiodockCore

struct HookConfigMergerTests {
    private let command = "/Applications/Symbiodock.app/Contents/MacOS/symbiodock-bridge claude"

    private func root(_ data: Data?) throws -> [String: Any] {
        let data = try #require(data)
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func groups(_ root: [String: Any], _ event: String) throws -> [[String: Any]] {
        let hooks = try #require(root["hooks"] as? [String: Any])
        return try #require(hooks[event] as? [[String: Any]])
    }

    private func commands(_ group: [String: Any]) -> [String] {
        (group["hooks"] as? [[String: Any]] ?? []).compactMap { $0["command"] as? String }
    }

    private func merge(_ existing: Data?, hooks: [HookConfigMerger.Hook], command: String) throws -> Data {
        let result = try HookConfigMerger.merged(existing, hooks: hooks, command: command)
        return try #require(result)
    }

    private func json(_ text: String) -> Data { Data(text.utf8) }

    @Test func constantsMatchSpec() {
        #expect(HookConfigMerger.claudeHooks == [
            .init(event: "PermissionRequest", matcher: "*", timeout: 86400),
            .init(event: "Elicitation", matcher: nil, timeout: 86400),
        ])
        #expect(HookConfigMerger.codexHooks == [
            .init(event: "PermissionRequest", matcher: nil, timeout: 86400),
        ])
    }

    @Test(arguments: [nil, Data(), Data("  \n".utf8)])
    func createsHooksFromNothing(existing: Data?) throws {
        let out = try root(merge(existing, hooks: HookConfigMerger.claudeHooks, command: command))
        let permission = try groups(out, "PermissionRequest")
        #expect(permission.count == 1)
        #expect(permission[0]["matcher"] as? String == "*")
        let hook = try #require((permission[0]["hooks"] as? [[String: Any]])?.first)
        #expect(hook["type"] as? String == "command")
        #expect(hook["command"] as? String == command)
        #expect(hook["timeout"] as? Int == 86400)
        let elicitation = try groups(out, "Elicitation")
        #expect(elicitation[0]["matcher"] == nil)
    }

    @Test func alreadyCurrentReturnsNil() throws {
        let first = try merge(nil, hooks: HookConfigMerger.claudeHooks, command: command)
        #expect(try HookConfigMerger.merged(first, hooks: HookConfigMerger.claudeHooks, command: command) == nil)
    }

    @Test func movedAppPathIsReplaced() throws {
        let old = try merge(
            nil, hooks: HookConfigMerger.claudeHooks, command: "/old/symbiodock-bridge claude")
        let out = try root(merge(old, hooks: HookConfigMerger.claudeHooks, command: command))
        let permission = try groups(out, "PermissionRequest")
        #expect(permission.count == 1)
        #expect(commands(permission[0]) == [command])
    }

    @Test func changedTimeoutIsReplaced() throws {
        let stale = json("""
        {"hooks": {"PermissionRequest": [{"matcher": "*", "hooks": [
          {"type": "command", "command": "\(command)", "timeout": 30}]}]}}
        """)
        let out = try root(merge(stale, hooks: HookConfigMerger.claudeHooks, command: command))
        let permission = try groups(out, "PermissionRequest")
        #expect(permission.count == 1)
        #expect((permission[0]["hooks"] as? [[String: Any]])?.first?["timeout"] as? Int == 86400)
    }

    @Test func foreignEntriesSurviveInOrderBeforeOurs() throws {
        let existing = json("""
        {"model": "opus", "hooks": {
          "PermissionRequest": [
            {"matcher": "", "hooks": [{"type": "command", "command": "/x/vibe-island-bridge --source claude", "timeout": 86400}]},
            {"hooks": [{"type": "command", "command": "echo mine"}]}
          ],
          "Stop": [{"hooks": [{"type": "command", "command": "vibe-island stop"}]}]
        }}
        """)
        let out = try root(merge(existing, hooks: HookConfigMerger.claudeHooks, command: command))
        #expect(out["model"] as? String == "opus")
        let permission = try groups(out, "PermissionRequest")
        #expect(permission.count == 3)
        #expect(commands(permission[0]) == ["/x/vibe-island-bridge --source claude"])
        #expect(commands(permission[1]) == ["echo mine"])
        #expect(commands(permission[2]) == [command])
        #expect(try groups(out, "Stop").count == 1)
        #expect(try groups(out, "Elicitation").count == 1)
    }

    @Test func staleHookInSharedGroupKeepsForeignSibling() throws {
        let existing = json("""
        {"hooks": {"PermissionRequest": [{"matcher": "*", "hooks": [
          {"type": "command", "command": "keep-me"},
          {"type": "command", "command": "/old/symbiodock-bridge claude", "timeout": 5}]}]}}
        """)
        let out = try root(merge(existing, hooks: HookConfigMerger.claudeHooks, command: command))
        let permission = try groups(out, "PermissionRequest")
        #expect(permission.count == 2)
        #expect(commands(permission[0]) == ["keep-me"])
        #expect(commands(permission[1]) == [command])
    }

    @Test func duplicateOursAreCollapsed() throws {
        let one = try merge(nil, hooks: HookConfigMerger.codexHooks, command: command)
        var parsed = try root(one)
        var hooks = try #require(parsed["hooks"] as? [String: Any])
        let group = try groups(parsed, "PermissionRequest")
        hooks["PermissionRequest"] = group + group
        parsed["hooks"] = hooks
        let doubled = try JSONSerialization.data(withJSONObject: parsed)
        let out = try root(merge(doubled, hooks: HookConfigMerger.codexHooks, command: command))
        #expect(try groups(out, "PermissionRequest").count == 1)
    }

    @Test func outputIsDeterministic() throws {
        let a = try merge(nil, hooks: HookConfigMerger.claudeHooks, command: command)
        let b = try merge(nil, hooks: HookConfigMerger.claudeHooks, command: command)
        #expect(a == b)
        #expect(!String(decoding: a, as: UTF8.self).contains("\\/"))
    }

    @Test func invalidShapesThrow() {
        for text in ["{not json", "[]", "{\"hooks\": []}", "{\"hooks\": {\"PermissionRequest\": {}}}"] {
            #expect(throws: (any Error).self) {
                try HookConfigMerger.merged(json(text), hooks: HookConfigMerger.claudeHooks, command: command)
            }
        }
    }
}
