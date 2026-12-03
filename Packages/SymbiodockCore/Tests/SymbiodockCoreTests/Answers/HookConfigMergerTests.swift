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
        ])
        #expect(HookConfigMerger.codexHooks == [
            .init(event: "PermissionRequest", matcher: nil, timeout: 60),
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
        // Elicitation is no longer installed.
        let hooks = try #require(out["hooks"] as? [String: Any])
        #expect(hooks["Elicitation"] == nil)
    }

    @Test func alreadyCurrentReturnsNil() throws {
        let first = try merge(nil, hooks: HookConfigMerger.claudeHooks, command: command)
        #expect(try HookConfigMerger.merged(first, hooks: HookConfigMerger.claudeHooks, command: command) == nil)
    }

    @Test func codexEntryWithOldTimeoutIsReplaced() throws {
        let old = json("""
        {"hooks": {"PermissionRequest": [{"hooks": [
          {"type": "command", "command": "\(command)", "timeout": 86400}]}]}}
        """)
        let out = try root(merge(old, hooks: HookConfigMerger.codexHooks, command: command))
        let permission = try groups(out, "PermissionRequest")
        #expect(permission.count == 1)
        #expect((permission[0]["hooks"] as? [[String: Any]])?.first?["timeout"] as? Int == 60)
    }

    @Test func ourElicitationEntryIsRemovedAndForeignOneStays() throws {
        let existing = json("""
        {"hooks": {
          "Elicitation": [
            {"hooks": [{"type": "command", "command": "echo foreign"}]},
            {"hooks": [{"type": "command", "command": "\(command)", "timeout": 86400}]}
          ],
          "PermissionRequest": [{"matcher": "*", "hooks": [
            {"type": "command", "command": "\(command)", "timeout": 86400}]}]
        }}
        """)
        let out = try merge(existing, hooks: HookConfigMerger.claudeHooks, command: command)
        let parsed = try root(out)
        let elicitation = try groups(parsed, "Elicitation")
        #expect(elicitation.count == 1)
        #expect(commands(elicitation[0]) == ["echo foreign"])
        #expect(commands(try groups(parsed, "PermissionRequest")[0]) == [command])
        let keys = try OrderedJSON.parse(out)["hooks"]?.members?.map(\.key)
        #expect(keys == ["Elicitation", "PermissionRequest"])
        #expect(try HookConfigMerger.merged(out, hooks: HookConfigMerger.claudeHooks, command: command) == nil)
    }

    @Test func eventOnlyWeCreatedIsRemovedWhole() throws {
        let existing = json("""
        {"model": "opus", "hooks": {
          "Stop": [],
          "Elicitation": [{"hooks": [{"type": "command", "command": "\(command)", "timeout": 86400}]}],
          "PermissionRequest": [{"matcher": "*", "hooks": [
            {"type": "command", "command": "\(command)", "timeout": 86400}]}]
        }}
        """)
        let out = try merge(existing, hooks: HookConfigMerger.claudeHooks, command: command)
        let keys = try OrderedJSON.parse(out)["hooks"]?.members?.map(\.key)
        // A foreign event that was already empty stays; ours is gone.
        #expect(keys == ["Stop", "PermissionRequest"])
        #expect(try HookConfigMerger.merged(out, hooks: HookConfigMerger.claudeHooks, command: command) == nil)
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
        #expect((out["hooks"] as? [String: Any])?["Elicitation"] == nil)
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

    // MARK: - The owner's text is kept

    /// Claude Code's own layout: `JSON.stringify(settings, null, 2)` plus a newline (Node output).
    static let claudeSettings = #"""
    {
      "$schema": "https://json.schemastore.org/claude-code-settings.json",
      "model": "opus",
      "env": {
        "MAX_THINKING_TOKENS": "31999",
        "ratio": 1.5
      },
      "permissions": {
        "allow": [
          "Bash(git status)",
          "Read(~/.claude/**)"
        ],
        "deny": [],
        "defaultMode": "bypassPermissions"
      },
      "hooks": {
        "Stop": [
          {
            "matcher": "",
            "hooks": [
              {
                "type": "command",
                "command": "/opt/vibe/bridge --source claude",
                "timeout": 30
              }
            ]
          }
        ],
        "PermissionRequest": [
          {
            "matcher": "*",
            "hooks": [
              {
                "type": "command",
                "command": "echo \"mine\" é"
              }
            ]
          }
        ]
      },
      "statusLine": {
        "type": "command",
        "command": "~/.claude/statusline.sh",
        "padding": 0
      },
      "alwaysThinkingEnabled": true
    }

    """#

    private func lines(_ text: String) -> [String] {
        text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    }

    private func lines(_ data: Data) -> [String] { lines(String(decoding: data, as: UTF8.self)) }

    /// Whether every original line is still there, in order: `diff` then shows additions only.
    private func onlyAdds(_ original: [String], _ new: [String]) -> Bool {
        var rest = new[...]
        for line in original {
            guard let found = rest.firstIndex(of: line) else { return false }
            rest = rest[(found + 1)...]
        }
        return true
    }

    @Test func javaScriptLayoutGetsAdditionsOnly() throws {
        let original = json(Self.claudeSettings)
        let out = try merge(original, hooks: HookConfigMerger.claudeHooks, command: command)
        #expect(onlyAdds(lines(Self.claudeSettings), lines(out)))
        #expect(lines(out).count > lines(Self.claudeSettings).count)
        let text = String(decoding: out, as: UTF8.self)
        #expect(text.hasSuffix("}\n") && !text.hasSuffix("\n\n"))
        let parsed = try root(out)
        #expect(commands(try groups(parsed, "PermissionRequest")[1]) == [command])
        #expect(try HookConfigMerger.merged(out, hooks: HookConfigMerger.claudeHooks, command: command) == nil)
    }

    @Test func missingHooksTableIsAddedWithoutChangingALine() throws {
        // The last member is a scalar: appending would add a comma to its line.
        let original = "{\n  \"model\": \"opus\",\n  \"alwaysThinkingEnabled\": true\n}"
        let out = try merge(json(original), hooks: HookConfigMerger.claudeHooks, command: command)
        #expect(onlyAdds(lines(original), lines(out)))
        #expect(!String(decoding: out, as: UTF8.self).hasSuffix("\n"))
        let keys = try OrderedJSON.parse(out).members?.map(\.key)
        #expect(keys == ["hooks", "model", "alwaysThinkingEnabled"])
    }

    @Test func foundationLayoutGetsAdditionsOnly() throws {
        let object: [String: Any] = [
            "hooks": ["Stop": [["hooks": [["type": "command", "command": "/x/y --stop"]]]]],
            "zeta": ["path": "/a/b"],
        ]
        let original = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
        let out = try merge(original, hooks: HookConfigMerger.codexHooks, command: command)
        #expect(onlyAdds(lines(original), lines(out)))
        #expect(String(decoding: out, as: UTF8.self).contains(#""command" : "\/Applications\/"#))
    }

    @Test func foreignKeyOrderAndNumberLiteralsAreKept() throws {
        let existing = json(#"""
        {"zeta": 1.0, "alpha": {"y": 1e3, "x": -0},
         "hooks": {"Stop": [{"hooks": [{"command": "z", "type": "command", "timeout": 3.50}]}]}}
        """#)
        let out = try merge(existing, hooks: HookConfigMerger.claudeHooks, command: command)
        let value = try OrderedJSON.parse(out)
        #expect(value.members?.map(\.key) == ["zeta", "alpha", "hooks"])
        #expect(value["zeta"] == .number("1.0"))
        #expect(value["alpha"] == .object([.init("y", .number("1e3")), .init("x", .number("-0"))]))
        #expect(value["hooks"]?.members?.map(\.key) == ["Stop", "PermissionRequest"])
        let stop = OrderedJSON.array([.object([.init("hooks", .array([.object([
            .init("command", .string("z")), .init("type", .string("command")), .init("timeout", .number("3.50")),
        ])]))])])
        #expect(value["hooks"]?["Stop"] == stop)
    }

    @Test func ourGroupIsWrittenInClaudeCodesKeyOrder() throws {
        let out = try OrderedJSON.parse(merge(nil, hooks: HookConfigMerger.claudeHooks, command: command))
        guard case .array(let groups) = out["hooks"]?["PermissionRequest"], let group = groups.first else {
            Issue.record("no group")
            return
        }
        #expect(group.members?.map(\.key) == ["matcher", "hooks"])
        guard case .array(let inner) = group["hooks"] else {
            Issue.record("no hooks")
            return
        }
        #expect(inner.first?.members?.map(\.key) == ["type", "command", "timeout"])
    }

    @Test func duplicateKeysAreNotRewritten() {
        #expect(throws: HookConfigMerger.MergeError.invalidJSON) {
            try HookConfigMerger.merged(
                json(#"{"hooks": {}, "hooks": {}}"#), hooks: HookConfigMerger.claudeHooks, command: command)
        }
    }

    @Test func newFileEndsWithNewline() throws {
        let out = try merge(nil, hooks: HookConfigMerger.claudeHooks, command: command)
        #expect(String(decoding: out, as: UTF8.self).hasSuffix("}\n"))
    }
}
