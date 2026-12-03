import Foundation
import Testing
@testable import SymbiodockCore

struct ClaudeTranscriptInsightReaderTests {
    private func prompt(_ text: String) -> String {
        #"{"type":"user","message":{"role":"user","content":"\#(text)"},"timestamp":"2026-12-03T10:00:00.000Z"}"#
    }

    private func reply(
        tools: [(String, String)] = [], model: String = "claude-opus-5-5", effort: String? = "high",
        tokens: (Int, Int, Int)? = (2, 100_000, 28_000), time: String = "2026-12-03T10:01:00.000Z",
        sidechain: Bool = false
    ) -> String {
        let content = tools.map { name, input in
            #"{"type":"tool_use","id":"t","name":"\#(name)","input":\#(input)}"#
        }.joined(separator: ",")
        let usage = tokens.map {
            #","usage":{"input_tokens":\#($0.0),"cache_read_input_tokens":\#($0.1),"cache_creation_input_tokens":\#($0.2),"output_tokens":9}"#
        } ?? ""
        let effortField = effort.map { #","effort":"\#($0)""# } ?? ""
        return #"{"type":"assistant","isSidechain":\#(sidechain)\#(effortField),"timestamp":"\#(time)","message":{"model":"\#(model)","content":[\#(content)]\#(usage)}}"#
    }

    private func result() -> String {
        #"{"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"t","content":"ok"}]}}"#
    }

    private func read(_ lines: [String]) -> ClaudeTranscriptActivity {
        ClaudeTranscriptInsightReader.activity(inTail: Data(lines.joined(separator: "\n").utf8))
    }

    @Test func theLastToolCallIsTheStep() {
        let activity = read([
            prompt("fix it"),
            reply(tools: [("Read", #"{"file_path":"/a/b/Old.swift"}"#)]), result(),
            reply(tools: [("Edit", #"{"file_path":"/a/b/AgentsContent.swift"}"#)]), result(),
        ])
        #expect(activity.lastStep == AgentStep(kind: .edit, name: "Edit", detail: "AgentsContent.swift"))
    }

    @Test func aTurnWithoutToolsIsThinkingWhileWorking() {
        let activity = read([prompt("old"), reply(tools: [("Bash", #"{"command":"ls"}"#)]), result(), prompt("new")])
        #expect(activity.lastStep == nil)
        #expect(activity.insight(isWorking: true, hasExceeded: false).step == .thinking)
    }

    @Test func toolsBeforeThePromptDoNotCount() {
        let activity = read([
            reply(tools: [("Edit", #"{"file_path":"/x/One.swift"}"#)]), result(),
            prompt("next"),
            reply(tools: [("Bash", #"{"command":"swift test\nrm -rf nothing"}"#)]), result(),
        ])
        #expect(activity.editedFiles == 0)
        #expect(activity.commands == 1)
        #expect(activity.lastStep?.detail == "swift test")
    }

    @Test func theSummaryCountsDifferentFilesAndCommands() {
        let activity = read([
            prompt("go"),
            reply(tools: [("Edit", #"{"file_path":"/x/A.swift"}"#), ("Edit", #"{"file_path":"/x/A.swift"}"#)]),
            result(),
            reply(tools: [("Write", #"{"file_path":"/x/B.swift"}"#), ("Bash", #"{"command":"make"}"#)]),
            result(),
            reply(tools: [], time: "2026-12-03T10:05:00.000Z"),
        ])
        let insight = activity.insight(isWorking: false, hasExceeded: false)
        #expect(insight.step == nil)
        #expect(insight.lastTurn?.editedFiles == 2)
        #expect(insight.lastTurn?.commands == 1)
        #expect(insight.lastTurn?.endedAt == (try? Date("2026-12-03T10:05:00.000Z", strategy: .iso8601)))
    }

    @Test func aTurnThatOnlyRepliedHasNoSummary() {
        let activity = read([prompt("hi"), reply()])
        #expect(activity.insight(isWorking: false, hasExceeded: false).lastTurn == nil)
    }

    @Test func withoutTheTurnStartTheCountsAreNotWhole() {
        let activity = read([
            reply(tools: [("Edit", #"{"file_path":"/x/A.swift"}"#)]), result(),
            reply(tools: [("Read", #"{"file_path":"/x/Shot.png"}"#)]), result(),
        ])
        let turn = activity.insight(isWorking: false, hasExceeded: false).lastTurn
        #expect(turn?.isWhole == false)
        #expect(turn?.lastStep?.detail == "Shot.png")
    }

    @Test func modelEffortAndTokensComeFromTheLastReply() {
        let activity = read([
            prompt("go"),
            reply(model: "claude-sonnet-4-5", effort: "low", tokens: (1, 1, 1)),
            reply(model: "claude-opus-5-5", effort: "xhigh", tokens: (2, 100_000, 28_000)),
        ])
        #expect(activity.model == AgentModel(id: "claude-opus-5-5"))
        #expect(activity.effort == .xhigh)
        #expect(activity.contextTokens == 128_002)
    }

    @Test func syntheticRepliesAndSubagentsAreSkipped() {
        let activity = read([
            prompt("go"),
            reply(tools: [("Edit", #"{"file_path":"/x/Main.swift"}"#)], model: "claude-opus-5-5"),
            reply(tools: [("Bash", #"{"command":"sub"}"#)], model: "claude-haiku-4-5", sidechain: true),
            reply(model: "<synthetic>", effort: nil, tokens: (0, 0, 0)),
        ])
        #expect(activity.model?.id == "claude-opus-5-5")
        #expect(activity.lastStep?.name == "Edit")
        #expect(activity.contextTokens == 128_002)
    }

    @Test func anUnknownEffortIsLeftOut() {
        #expect(read([prompt("go"), reply(effort: "turbo")]).effort == nil)
    }

    @Test func cutAndForeignLinesAreSkipped() {
        let activity = read(["{\"type\":\"assist", "not json", prompt("go"), reply(tools: [("Grep", #"{"pattern":"row Height"}"#)])])
        #expect(activity.lastStep == AgentStep(kind: .search, name: "Grep", detail: "row Height"))
    }

    @Test func bookkeepingIsNotAPrompt() {
        let activity = read([
            prompt("real"),
            reply(tools: [("Edit", #"{"file_path":"/x/A.swift"}"#)]), result(),
            prompt("<local-command-stdout>done</local-command-stdout>"),
            reply(tools: [("Bash", #"{"command":"ls"}"#)]), result(),
        ])
        #expect(activity.editedFiles == 1)
        #expect(activity.commands == 1)
    }

    @Test func aSessionOnceAboveTheStandardWindowIsFound() {
        func lines(_ list: [String]) -> Data { Data(list.joined(separator: "\n").utf8) }
        #expect(ClaudeTranscriptInsightReader.exceedsStandardWindow(inLines: lines([
            prompt("go"), reply(tokens: (1, 300_000, 0)), reply(tokens: (1, 20_000, 0)),
        ])))
        #expect(!ClaudeTranscriptInsightReader.exceedsStandardWindow(inLines: lines([
            prompt("go"), reply(tokens: (1, 199_000, 0)),
            reply(tokens: (1, 300_000, 0), sidechain: true),
            reply(model: "<synthetic>", tokens: (0, 400_000, 0)), "{\"type\":\"assistant\",\"usage\"",
        ])))
    }

    @Test func emptyTailReadsNothing() {
        #expect(read([]) == ClaudeTranscriptActivity())
    }
}

struct AgentInsightTests {
    @Test func stepsPutToolCallsInAFewWords() {
        #expect(AgentStep.from(toolName: "WebFetch", input: ["url": "https://example.com/a?b"]).detail == "example.com")
        #expect(AgentStep.from(toolName: "Agent", input: ["description": "Find  the\nfields"]) ==
            AgentStep(kind: .agent, name: "Agent", detail: "Find the fields"))
        #expect(AgentStep.from(toolName: "mcp__claude-artifacts__publish_files", input: [:]) ==
            AgentStep(kind: .other, name: "claude-artifacts", detail: "publish_files"))
        #expect(AgentStep.from(toolName: "Skill", input: [:]) == AgentStep(kind: .other, name: "Skill", detail: ""))
        let long = String(repeating: "x", count: 500)
        #expect(AgentStep.from(toolName: "Bash", input: ["command": long]).detail.count == AgentStep.maximumDetail)
    }

    @Test func modelNamesReadLikeTheProduct() {
        #expect(AgentModel(id: "claude-opus-5-5").displayName == "Opus 5.5")
        #expect(AgentModel(id: "claude-3-5-haiku-20241022").displayName == "Haiku 3.5")
        #expect(AgentModel(id: "claude-sonnet-4-5-20250929").displayName == "Sonnet 4.5")
        #expect(AgentModel(id: "claude-opus-4-1[1m]").displayName == "Opus 4.1")
        #expect(AgentModel(id: "x-123").displayName == "X")
        #expect(AgentModel(id: "42").displayName == "42")
    }

    @Test func theWindowIsGuessedFromTheIdAndWhatTheSessionHeld() {
        let plain = AgentModel(id: "claude-opus-5-5")
        #expect(AgentContextUse.window(model: plain, tokens: 150_000, hasExceeded: false) == 200_000)
        #expect(AgentContextUse.window(model: plain, tokens: 235_000, hasExceeded: false) == 1_000_000)
        #expect(AgentContextUse.window(model: plain, tokens: 40_000, hasExceeded: true) == 1_000_000)
        #expect(AgentContextUse.window(model: AgentModel(id: "claude-opus-5-5[1m]"), tokens: 10, hasExceeded: false) == 1_000_000)
        #expect(AgentContextUse.window(model: nil, tokens: 10, hasExceeded: false) == 200_000)
    }

    @Test func nearTheLimitFromEightyPercent() {
        #expect(!AgentContextUse(tokens: 159_999, window: 200_000).isNearLimit)
        #expect(AgentContextUse(tokens: 160_000, window: 200_000).isNearLimit)
        #expect(AgentContextUse(tokens: 900_000, window: 200_000).fraction == 1)
    }

    @Test func effortLevels() {
        #expect(AgentEffort.low.level == 1)
        #expect(AgentEffort.high.level == 3)
        #expect(AgentEffort.max.level == 5)
    }

    @Test func labels() {
        let end = Date(timeIntervalSince1970: 1000)
        #expect(AgentLabels.lastTurn(AgentTurnSummary(editedFiles: 3, commands: 1, endedAt: end), now: end + 125)
            == "Edited 3 files · ran 1 command · 2m ago")
        #expect(AgentLabels.lastTurn(AgentTurnSummary(editedFiles: 0, commands: 4, endedAt: end), now: end + 5)
            == "Ran 4 commands · just now")
        #expect(AgentLabels.lastTurn(AgentTurnSummary(editedFiles: 0, commands: 0, endedAt: end), now: end) == nil)
        let read = AgentStep(kind: .read, name: "Read", detail: "Notes.md")
        #expect(AgentLabels.lastTurn(
            AgentTurnSummary(editedFiles: 5, commands: 2, lastStep: read, isWhole: false, endedAt: end), now: end + 130)
            == "Last: Read Notes.md · 2m ago")
        #expect(AgentLabels.lastTurn(
            AgentTurnSummary(editedFiles: 0, commands: 0, lastStep: read, endedAt: end), now: end)
            == "Last: Read Notes.md · just now")
        #expect(AgentLabels.tokens(850) == "850")
        #expect(AgentLabels.tokens(128_400) == "128k")
        #expect(AgentLabels.tokens(200_000) == "200k")
        #expect(AgentLabels.tokens(1_000_000) == "1M")
        #expect(AgentLabels.tokens(1_250_000) == "1.3M")
        #expect(AgentLabels.context(AgentContextUse(tokens: 128_000, window: 200_000)) == "Context 64% · 128k / 200k")
    }
}
