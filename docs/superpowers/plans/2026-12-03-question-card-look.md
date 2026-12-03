# Question Card Look (A1) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Give the island's question card the owner's chosen A1 look (terminal list, soft semantic colour), a "Recommended" badge, the terminal's three plan choices and a short "sent" confirmation.

**Architecture:** Pure rules (badge parsing, plan preview text, plan replies) live in `Packages/SymbiodockCore` with tests. The app keeps `QuestionGate` / `QuestionCard` and replaces the permission, choices and plan bodies with rows built from a new `QuestionRows.swift` (palette, number key, row, field row, footer). The confirmation is drawn by `QuestionGate`, because the card disappears the moment its question is answered.

**Tech Stack:** Swift 6, SwiftUI + AppKit, Swift Testing (`import Testing`), XcodeGen.

Spec: `docs/superpowers/specs/2026-12-03-question-card-look-design.md`. Mockup with exact sizes and colours: `docs/superpowers/mockups/2026-12-03-question-card-a1.html` (open in a browser; `#perm`, `#multi`, `#plan` pick the type).

## Global Constraints

- macOS 14.0 minimum; Swift 6 strict concurrency; no new third-party dependency.
- UI text English only. Code, identifiers and comments English.
- Question text, titles, paths, plan text and answers are user content: never logged at any level.
- No change to `RimLight`, `CompactingRim` or the notch light effects.
- No change to answer delivery, the socket, the bridge, hooks or `PendingQuestions` rules, except the plan answers.
- Island body 600 × 138 pt; card content 568 × 126 pt (padding 0 16 12).
- Colours: green `#30D158`, blue `#0A84FF`, orange `#FF9F0A`, red `#FF5F57` (Deny label `#FF7B74`), tool name `#FFB561`, link `rgba(122,182,255,.85)`, current page dot `#5EA8FF`, mint `#63E6A9`, amber `#FFD60A` only for attention.
- The answer sent back for a choice uses the option's original `label` (with any "(Recommended)" suffix).
- Each task ends: `swift test --package-path Packages/SymbiodockCore` green, app builds (`xcodegen generate && xcodebuild -project Symbiodock.xcodeproj -scheme Symbiodock -configuration Debug -derivedDataPath build build`), commit, push to `main`.

---

### Task 1: Live check of the plan replies (controller)

Run by the controller, not a subagent: it drives a real `claude` in Terminal.

**Files:**
- Modify: `docs/superpowers/specs/2026-12-03-question-card-look-design.md` (§4, replace the "Unverified" paragraph with the result)

- [ ] **Step 1: Probe hook.** In the session scratchpad, a project folder with `.claude/settings.json` registering a `PermissionRequest` hook (matcher `ExitPlanMode`) that runs a script printing a fixed reply chosen by an env var `PLAN_REPLY=accept|ask|keep`:
  - `accept`: `{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow","updatedInput":<tool_input>,"updatedPermissions":[{"type":"setMode","mode":"acceptEdits","destination":"session"}]}}}`
  - `ask`: the same with `"mode":"default"`
  - `keep`: `{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"deny","message":"Keep planning: use exponential backoff"}}}`
  The script reads stdin with `python3 -I` and echoes `tool_input` back. Quit Symbiodock first (`pkill -x Symbiodock`) so its own hook does not answer; restart it after the step.
- [ ] **Step 2:** For each reply, `open -a Terminal` a script that runs `claude --permission-mode plan` (and once more with `--dangerously-skip-permissions` then `/plan`) driven by `expect`: ask for a one-line plan ("plan: create file z"), let it call `ExitPlanMode`, capture the screen after the hook answers. Record: the mode shown in the status line afterwards (`accept edits on`, none, `bypass permissions on`), whether Claude stayed in plan mode for `keep` and quoted the note, and (with the hook removed) the exact choices the terminal's own plan dialog lists in default and in bypass sessions.
- [ ] **Step 3:** Write the result into spec §4. If a bypass session's dialog offers a bypass choice first, the spec's first plan row becomes that choice (`PlanMode.bypassPermissions`, mode string `bypassPermissions`, label copied from the terminal) **for bypass sessions only** (payload `permission_mode` before plan is not sent, so: show it when the session's last known mode, from the session file or the hook's `permission_mode` on earlier requests, was bypass; if no reliable signal exists, keep auto-accept and note it). Commit `docs: record how plan replies set the session mode` and push.

---

### Task 2: Core — recommended badge, plan preview, plan replies

**Files:**
- Create: `Packages/SymbiodockCore/Sources/SymbiodockCore/Answers/PlanPreview.swift`
- Modify: `Packages/SymbiodockCore/Sources/SymbiodockCore/Answers/HookQuestion.swift` (extension on `ChoiceQuestion.Option`)
- Modify: `Packages/SymbiodockCore/Sources/SymbiodockCore/Answers/HookResponse.swift`
- Modify: `Symbiodock/Island/Agents/QuestionCard.swift:331` (`.approvePlan` → `.approvePlan(.acceptEdits)` so the app still builds)
- Test: `Packages/SymbiodockCore/Tests/SymbiodockCoreTests/Answers/HookQuestionTests.swift`, `.../Answers/HookResponseTests.swift`, create `.../Answers/PlanPreviewTests.swift`

**Interfaces:**
- Produces: `ChoiceQuestion.Option.isRecommended: Bool`, `ChoiceQuestion.Option.displayLabel: String`; `PlanPreview(plan: String, maxLines: Int = 8)` with `title: String?`, `lines: [String]`; `PlanMode` (`.acceptEdits`, `.askEachEdit`, plus `.bypassPermissions` only if Task 1 recorded it); `HookAnswer.approvePlan(PlanMode)` replacing `HookAnswer.approvePlan`.

- [ ] **Step 1: Failing tests.**

`HookQuestionTests.swift` (add):

```swift
    @Test func recommendedSuffixBecomesABadge() {
        let marked = ChoiceQuestion.Option(label: "Redis (Recommended)", description: nil)
        #expect(marked.isRecommended)
        #expect(marked.displayLabel == "Redis")
        #expect(marked.label == "Redis (Recommended)")
        let tight = ChoiceQuestion.Option(label: "SQLite(recommended) ", description: nil)
        #expect(tight.isRecommended)
        #expect(tight.displayLabel == "SQLite")
    }

    @Test func recommendedOnlyCountsAsASuffix() {
        let mid = ChoiceQuestion.Option(label: "Recommended setup", description: nil)
        #expect(!mid.isRecommended)
        #expect(mid.displayLabel == "Recommended setup")
        let bare = ChoiceQuestion.Option(label: "(Recommended)", description: nil)
        #expect(!bare.isRecommended)
        #expect(bare.displayLabel == "(Recommended)")
    }
```

`PlanPreviewTests.swift`:

```swift
import Testing
@testable import SymbiodockCore

struct PlanPreviewTests {
    @Test func headingBecomesTheTitleAndMarkdownIsStripped() {
        let preview = PlanPreview(plan: """
            # Add retries to the **upload** client

            1. Wrap `upload()` in a retry loop
            2. Retry only on __timeouts__
            - Note it in the README
            > keep it small
            ---
            """)
        #expect(preview.title == "Add retries to the upload client")
        #expect(preview.lines == [
            "1. Wrap upload() in a retry loop",
            "2. Retry only on timeouts",
            "• Note it in the README",
            "keep it small",
        ])
    }

    @Test func withoutAHeadingTheFirstLineIsTheTitle() {
        let preview = PlanPreview(plan: "Create z\nthen check it")
        #expect(preview.title == "Create z")
        #expect(preview.lines == ["then check it"])
    }

    @Test func emptyPlanHasNoTitle() {
        let preview = PlanPreview(plan: "  \n\n")
        #expect(preview.title == nil)
        #expect(preview.lines.isEmpty)
    }

    @Test func linesAreCapped() {
        let plan = "# T\n" + (1...20).map { "\($0). step" }.joined(separator: "\n")
        #expect(PlanPreview(plan: plan, maxLines: 8).lines.count == 8)
    }
}
```

`HookResponseTests.swift`: replace `approvePlanEchoesToolInput` and the `.approvePlan` in the mismatch test (line ~95, use `.approvePlan(.acceptEdits)`), and add:

```swift
    @Test(arguments: [(PlanMode.acceptEdits, "acceptEdits"), (PlanMode.askEachEdit, "default")])
    func approvePlanSetsTheMode(mode: PlanMode, expected: String) throws {
        let req = try request("claude-permission-exitplanmode")
        let decision = try decision(object(HookResponse.json(for: .approvePlan(mode), to: req)))
        #expect(decision["behavior"] as? String == "allow")
        let input = try #require(decision["updatedInput"] as? [String: Any])
        #expect(input["planFilePath"] as? String == "/Users/example/.claude/plans/example-plan.md")
        let permissions = try #require(decision["updatedPermissions"] as? [[String: Any]])
        #expect(permissions.count == 1)
        #expect(permissions[0]["type"] as? String == "setMode")
        #expect(permissions[0]["mode"] as? String == expected)
        #expect(permissions[0]["destination"] as? String == "session")
    }

    @Test func keepPlanningDeniesWithTheNote() throws {
        let req = try request("claude-permission-exitplanmode")
        let decision = try decision(object(HookResponse.json(for: .deny(message: "Use backoff"), to: req)))
        #expect(decision["behavior"] as? String == "deny")
        #expect(decision["message"] as? String == "Use backoff")
    }
```

- [ ] **Step 2:** `swift test --package-path Packages/SymbiodockCore --filter "HookQuestion|HookResponse|PlanPreview"` → FAIL (missing members).

- [ ] **Step 3: Implement.**

`HookQuestion.swift`, after `ChoiceQuestion`:

```swift
extension ChoiceQuestion.Option {
    /// Claude marks the option it suggests by ending the label with "(Recommended)".
    public var isRecommended: Bool { strippedRecommendation != nil }

    /// The label to show: without the "(Recommended)" suffix. Answers keep using `label`,
    /// because the agent matches answers by label.
    public var displayLabel: String { strippedRecommendation ?? label }

    private var strippedRecommendation: String? {
        guard let range = label.range(
            of: #"\s*\(recommended\)\s*$"#, options: [.regularExpression, .caseInsensitive])
        else { return nil }
        let rest = label[..<range.lowerBound].trimmingCharacters(in: .whitespaces)
        return rest.isEmpty ? nil : rest
    }
}
```

`PlanPreview.swift`:

```swift
import Foundation

/// What the plan card shows of a plan: a title and its first lines, without markdown marks.
public struct PlanPreview: Sendable, Equatable {
    public let title: String?
    public let lines: [String]

    public init(plan: String, maxLines: Int = 8) {
        var rows: [(text: String, isHeading: Bool)] = []
        for raw in plan.split(whereSeparator: \.isNewline) {
            var line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.allSatisfy({ $0 == "-" || $0 == "*" || $0 == "_" }) { continue }
            var isHeading = false
            if line.hasPrefix("#") {
                line = String(line.drop { $0 == "#" }).trimmingCharacters(in: .whitespaces)
                isHeading = true
            } else if line.hasPrefix(">") {
                line = String(line.dropFirst()).trimmingCharacters(in: .whitespaces)
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
                line = "• " + line.dropFirst(2)
            }
            for mark in ["**", "__", "`"] { line = line.replacingOccurrences(of: mark, with: "") }
            if !line.isEmpty { rows.append((line, isHeading)) }
        }
        let titleIndex = rows.firstIndex { $0.isHeading } ?? (rows.isEmpty ? nil : 0)
        title = titleIndex.map { rows[$0].text }
        lines = Array(rows.enumerated().filter { $0.offset != titleIndex }.map(\.element.text).prefix(maxLines))
    }
}
```

`HookResponse.swift`:

```swift
/// How the session continues after an approved plan; mirrors the terminal's plan choices.
public enum PlanMode: Sendable, Equatable {
    case acceptEdits, askEachEdit

    var permissionMode: String {
        switch self {
        case .acceptEdits: "acceptEdits"
        case .askEachEdit: "default"
        }
    }
}
```

Change `case approvePlan` to `case approvePlan(PlanMode)` in `HookAnswer`, and the reply:

```swift
        case (.planApproval, .approvePlan(let mode)):
            return permission([
                "behavior": "allow",
                "updatedInput": input,
                "updatedPermissions": [["type": "setMode", "mode": mode.permissionMode, "destination": "session"]],
            ])
```

(If Task 1 recorded a bypass choice, add `case bypassPermissions` → `"bypassPermissions"` and one more test argument.)

`QuestionCard.swift:331`: `onAnswer(.approvePlan(.acceptEdits))`.

- [ ] **Step 4:** Filtered tests PASS; full `swift test --package-path Packages/SymbiodockCore` PASS; app builds.
- [ ] **Step 5: Commit** `feat(core): add plan modes, plan preview and recommended options`, push.

---

### Task 3: App — rows, permission and choices cards in the A1 look

**Files:**
- Create: `Symbiodock/Island/Agents/QuestionRows.swift`
- Modify: `Symbiodock/Island/Agents/QuestionCard.swift` (shell: drop the top bar, pass a `CardContext` to bodies; rewrite `PermissionBody`, `ChoicesBody`; delete `QuestionTitle`, `OptionButton` if unused; keep `FormBody` compiling with its old look)
- Modify: `Symbiodock/Island/Agents/IslandTextField.swift` (add `var isBare = false`: no well background and no border, for fields inside rows)
- Modify: `Symbiodock/App/DebugRender.swift` (add a `recommended` demo render)
- Modify: `Symbiodock/Answers/DemoQuestions.swift` (a choices demo whose first option is `"Redis (Recommended)"`, demo name `recommended`)

**Interfaces:**
- Consumes: `ChoiceQuestion.Option.displayLabel`, `.isRecommended` (Task 2).
- Produces (used by Task 4): `QuestionPalette`, `RowTone`, `QuestionRow`, `QuestionFieldRow`, `QuestionLine`, `QuestionFooter`, `CardContext`, `SubmitButton`.

Layout and every size come from spec §2–§3; the mockup shows them drawn.

- [ ] **Step 1: `QuestionRows.swift`.**

```swift
import SwiftUI
import SymbiodockCore

/// The question card's colours (spec §3). Amber stays the attention colour only.
enum QuestionPalette {
    static let green = Color(red: 0x30 / 255, green: 0xD1 / 255, blue: 0x58 / 255)
    static let blue = Color(red: 0x0A / 255, green: 0x84 / 255, blue: 0xFF / 255)
    static let orange = Color(red: 1, green: 0x9F / 255, blue: 0x0A / 255)
    static let red = Color(red: 1, green: 0x5F / 255, blue: 0x57 / 255)
    static let denyLabel = Color(red: 1, green: 0x7B / 255, blue: 0x74 / 255)
    static let toolName = Color(red: 1, green: 0xB5 / 255, blue: 0x61 / 255)
    static let link = Color(red: 122 / 255, green: 182 / 255, blue: 1).opacity(0.85)
    static let pageDot = Color(red: 0x5E / 255, green: 0xA8 / 255, blue: 1)
    static let mint = Color(red: 0x63 / 255, green: 0xE6 / 255, blue: 0xA9 / 255)
    static let badgeOnSelected = Color(red: 0x7C / 255, green: 0xE8 / 255, blue: 0x9A / 255)
    static let amber = Color(red: 1, green: 0xD6 / 255, blue: 0x0A / 255)
}

enum RowTone {
    case green, blue, orange, red

    var color: Color {
        switch self {
        case .green: QuestionPalette.green
        case .blue: QuestionPalette.blue
        case .orange: QuestionPalette.orange
        case .red: QuestionPalette.red
        }
    }
}

/// Who asked, passed from the card shell to every body.
struct CardContext {
    let tool: AgentTool
    let title: String
    /// "2 of 3" when several questions wait; nil for one.
    let queue: String?
    let onTerminal: () -> Void
    let onBack: () -> Void
}

/// The 20 pt line on top: back chevron, then the type's own content.
struct QuestionLine<Content: View>: View {
    let context: CardContext
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack(spacing: 6) {
            Button(action: context.onBack) {
                Text("‹").font(.system(size: 16)).foregroundStyle(.white.opacity(0.45))
                    .frame(width: 10, height: 20).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Back to the list")
            content()
        }
        .font(.system(size: 12.5, weight: .semibold))
        .lineLimit(1)
        .frame(height: 20)
    }
}

/// The amber "needs you" dot.
struct AttentionDot: View {
    var body: some View {
        Circle().fill(QuestionPalette.amber).frame(width: 6, height: 6)
            .shadow(color: QuestionPalette.amber.opacity(0.8), radius: 3)
    }
}

/// The numbered key at the start of a row.
struct NumberKey: View {
    let number: Int
    let tone: RowTone
    /// Permission and plan keys carry their tone; choice keys only once picked.
    let isTinted: Bool
    let isSelected: Bool

    var body: some View {
        Text("\(number)")
            .font(.system(size: 9, weight: .semibold, design: .monospaced))
            .foregroundStyle(isSelected ? Color(red: 0.02, green: 0.07, blue: 0.12) : isTinted ? tone.color : .white.opacity(0.6))
            .frame(width: 14, height: 14)
            .background(isSelected ? tone.color : .clear, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            .overlay {
                if !isSelected {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .strokeBorder(isTinted ? tone.color.opacity(0.6) : .white.opacity(0.22), lineWidth: 1)
                }
            }
    }
}

struct RecommendedBadge: View {
    let onSelectedRow: Bool

    var body: some View {
        Text("Recommended")
            .font(.system(size: 8.5, weight: .bold))
            .tracking(0.2)
            .foregroundStyle(onSelectedRow ? QuestionPalette.badgeOnSelected : QuestionPalette.green)
            .padding(.horizontal, 5)
            .frame(height: 13)
            .background(QuestionPalette.green.opacity(0.12), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(QuestionPalette.green.opacity(0.45), lineWidth: 1)
            }
            .fixedSize()
    }
}

/// The selected-row look: tone gradient and a glowing 2 pt bar at the left edge.
private struct SelectedBackground: View {
    let tone: RowTone

    var body: some View {
        ZStack(alignment: .leading) {
            LinearGradient(
                colors: [tone.color.opacity(0.30), tone.color.opacity(0.05)], startPoint: .leading, endPoint: .trailing)
            Capsule().fill(tone.color).frame(width: 2).padding(.vertical, 3)
                .shadow(color: tone.color, radius: 4)
        }
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

/// One answer: key, label, optional badge, description. Clicking it answers or picks.
struct QuestionRow: View {
    let number: Int
    let label: String
    let description: String?
    let tone: RowTone
    let height: CGFloat
    var isTinted = true
    var isSelected = false
    var isRecommended = false
    var showsCheck = false
    var labelColor: Color = .white
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                NumberKey(number: number, tone: tone, isTinted: isTinted, isSelected: isSelected)
                Text(label)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(labelColor)
                    .fixedSize()
                if isRecommended { RecommendedBadge(onSelectedRow: isSelected) }
                if let description, !description.isEmpty {
                    Text(description)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.white.opacity(0.42))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Spacer(minLength: 0)
                if showsCheck {
                    Text("✓").font(.system(size: 11, weight: .bold)).foregroundStyle(QuestionPalette.pageDot)
                }
            }
            .padding(.leading, 6)
            .padding(.trailing, 8)
            .frame(height: height)
            .background {
                if isSelected {
                    SelectedBackground(tone: tone)
                } else if isHovered {
                    RoundedRectangle(cornerRadius: 6, style: .continuous).fill(tone.color.opacity(0.10))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityLabel(isRecommended ? "\(label), recommended" : label)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// A row that is a text field: "Something else…" or the plan note.
struct QuestionFieldRow<Trailing: View>: View {
    let number: Int
    let tone: RowTone
    let height: CGFloat
    let placeholder: String
    let fieldID: String
    @Binding var text: String
    var isSelected: Bool
    let onSubmit: () -> Void
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 7) {
            NumberKey(number: number, tone: tone, isTinted: isSelected, isSelected: isSelected)
            IslandTextField(text: $text, placeholder: placeholder, fieldID: fieldID, onSubmit: onSubmit, isBare: true)
                .frame(height: height)
            trailing()
        }
        .padding(.leading, 6)
        .padding(.trailing, 4)
        .frame(height: height)
        .background { if isSelected { SelectedBackground(tone: tone) } }
    }
}

/// Green when it can send (spec §3).
struct SubmitButton: View {
    let title: String
    var color: Color = QuestionPalette.green
    let isEnabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(isEnabled ? Color(red: 0.02, green: 0.08, blue: 0.04) : .white.opacity(0.35))
                .padding(.horizontal, 11)
                .frame(height: 20)
                .background(isEnabled ? color : .white.opacity(0.12), in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .fixedSize()
    }
}

/// The 21 pt bottom line: who asked, pages, `Answer in terminal`, and the body's button.
struct QuestionFooter<Trailing: View>: View {
    let context: CardContext
    var pages: (current: Int, count: Int)? = nil
    var onPage: (Int) -> Void = { _ in }
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 6) {
            AgentPet(tool: context.tool, state: .needsInput(prompt: nil), size: 14)
                .accessibilityHidden(true)
            Text(context.title).font(.system(size: 10, weight: .semibold)).foregroundStyle(.white.opacity(0.85))
                .lineLimit(1)
            Text(context.tool.displayName).font(.system(size: 10)).foregroundStyle(.white.opacity(0.5))
                .lineLimit(1).fixedSize()
            if let pages, pages.count > 1 {
                HStack(spacing: 3) {
                    ForEach(0..<pages.count, id: \.self) { index in
                        Circle().fill(index == pages.current ? QuestionPalette.pageDot : .white.opacity(0.25))
                            .frame(width: 4, height: 4)
                            .contentShape(Rectangle().inset(by: -3))
                            .onTapGesture { onPage(index) }
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Question \(pages.current + 1) of \(pages.count)")
            }
            Spacer(minLength: 6)
            if let queue = context.queue {
                Text(queue).font(.system(size: 10, weight: .medium).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.45)).fixedSize()
            }
            Button(action: context.onTerminal) {
                Text("Answer in terminal ↗").font(.system(size: 10, weight: .medium))
                    .foregroundStyle(QuestionPalette.link).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .fixedSize()
            trailing()
        }
        .padding(.leading, 16)
        .frame(height: 21)
    }
}

/// A list that scrolls and fades at the bottom when it holds more than fits.
struct QuestionList<Content: View>: View {
    let overflows: Bool
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 0) { content() }
        }
        .scrollDisabled(!overflows)
        .mask {
            LinearGradient(
                stops: [.init(color: .black, location: 0), .init(color: .black, location: overflows ? 0.75 : 1),
                        .init(color: .black.opacity(overflows ? 0.2 : 1), location: 1)],
                startPoint: .top, endPoint: .bottom)
        }
        .padding(.leading, 10)
    }
}
```

- [ ] **Step 2: `IslandTextField`:** add `var isBare = false`; when true skip the `.background(QuestionStyle.well…)` and the stroke overlay (keep the horizontal padding at 0 instead of 8). Update the memberwise use sites (default keeps today's look).

- [ ] **Step 3: Card shell** in `QuestionCard.swift`: remove `topBar`; `body` becomes

```swift
    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
    }

    private var context: CardContext {
        CardContext(
            tool: tool, title: title, queue: count > 1 ? "\(position) of \(count)" : nil,
            onTerminal: onTerminal, onBack: onBack)
    }
```

and `content` passes `context:` to `PermissionBody` and `ChoicesBody` (`PlanBody` keeps its old look until Task 4, but gets the old top bar inlined like `FormBody` so it still shows who asked; FormBody keeps its signature and gets the old top bar inlined as its own first row, so it still shows who asked).

- [ ] **Step 4: `PermissionBody`:**

```swift
private struct PermissionBody: View {
    let toolName: String
    let summary: String
    let canAlwaysAllow: Bool
    let context: CardContext
    let onAnswer: (HookAnswer) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            QuestionLine(context: context) {
                AttentionDot()
                (Text("Allow ") + Text(toolName).foregroundColor(QuestionPalette.toolName) + Text(" to run this?"))
                    .foregroundStyle(.white)
                    .truncationMode(.tail)
            }
            HStack(spacing: 7) {
                Text("$").foregroundStyle(QuestionPalette.orange)
                Text(summary).foregroundStyle(Color(red: 0.96, green: 0.90, blue: 0.86))
                    .lineLimit(1).truncationMode(.middle)
            }
            .font(.system(size: 10.5, design: .monospaced))
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 20, maxHeight: 20, alignment: .leading)
            .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .padding(.leading, 16)
            .padding(.top, 1)
            .padding(.bottom, 3)
            QuestionList(overflows: false) {
                QuestionRow(number: 1, label: "Allow", description: "Run it once", tone: .green, height: 20) {
                    onAnswer(.allow)
                }
                if canAlwaysAllow {
                    QuestionRow(
                        number: 2, label: "Always allow", description: "Don’t ask again for this", tone: .blue,
                        height: 20
                    ) { onAnswer(.alwaysAllow) }
                }
                QuestionRow(
                    number: canAlwaysAllow ? 3 : 2, label: "Deny", description: "Tell \(context.tool.displayName) no",
                    tone: .red, height: 20, labelColor: QuestionPalette.denyLabel
                ) { onAnswer(.deny(message: nil)) }
            }
            Spacer(minLength: 0)
            QuestionFooter(context: context) { EmptyView() }
        }
    }
}
```

- [ ] **Step 5: `ChoicesBody`:** keep its state and rules (`picks`, `others`, `values`, `otherBinding`, `toggle`, `allAnswered`, `advance`) unchanged; replace `body` and `dots`:

```swift
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            QuestionLine(context: context) {
                if let header = question.header, !header.isEmpty {
                    Text(header.uppercased())
                        .font(.system(size: 8.5, weight: .bold)).tracking(0.7)
                        .foregroundStyle(QuestionPalette.orange).fixedSize()
                }
                Text(question.question).foregroundStyle(.white).truncationMode(.tail)
            }
            QuestionList(overflows: question.options.count + 1 > 4) {
                ForEach(Array(question.options.enumerated()), id: \.offset) { index, option in
                    let picked = picks[page].contains(index)
                    QuestionRow(
                        number: index + 1, label: option.displayLabel, description: option.description, tone: .blue,
                        height: 21, isTinted: false, isSelected: picked, isRecommended: option.isRecommended,
                        showsCheck: question.multiSelect && picked
                    ) { toggle(index) }
                }
                QuestionFieldRow(
                    number: question.options.count + 1, tone: .blue, height: 21, placeholder: "Something else…",
                    fieldID: "choice-other", text: otherBinding,
                    isSelected: !others[page].trimmingCharacters(in: .whitespaces).isEmpty, onSubmit: advance
                ) { EmptyView() }
            }
            QuestionFooter(
                context: context, pages: (page, questions.count), onPage: { page = $0 }
            ) {
                SubmitButton(
                    title: isLast ? "Submit ↵" : "Next ↵",
                    isEnabled: isLast ? allAnswered : !values(page).isEmpty, action: advance)
            }
        }
    }
```

(`Back` between pages is replaced by tapping a page dot.) Add `let context: CardContext` to its `init`.

- [ ] **Step 6: Renders.** `DemoQuestions`: add demo `recommended` (one `AskUserQuestion`, header "Database", options `"Redis (Recommended)"`, `"SQLite"`, `"Postgres"` with the mockup's descriptions). `DebugRender`: add it to the question renders. Build, run the render path as the existing ones do (see `DebugRender.swift`), open `build/render/expanded-question-{permission,choices,pages,recommended}.png` and compare with the mockup at 2×: rows stacked, colours as spec §3, nothing clipped at the bottom.

- [ ] **Step 7:** Full core tests PASS, app builds with no new warnings. **Commit** `feat(agents): draw the question card as a coloured terminal list`, push.

---

### Task 4: App — plan card, keep-planning note, sent confirmation

**Files:**
- Modify: `Symbiodock/Island/Agents/QuestionCard.swift` (`PlanBody`, `QuestionGate`)
- Create: `Symbiodock/Island/Agents/SentConfirmation.swift`
- Modify: `Symbiodock/Answers/DemoQuestions.swift`, `Symbiodock/App/DebugRender.swift` (renders `plan-note`, `sent`)

**Interfaces:**
- Consumes: `PlanPreview`, `PlanMode`, `HookAnswer.approvePlan(_:)` (Task 2); `QuestionLine`, `QuestionRow`, `QuestionFieldRow`, `QuestionFooter`, `QuestionList`, `SubmitButton`, `AttentionDot`, `CardContext`, `QuestionPalette` (Task 3).

- [ ] **Step 1: `PlanBody`:**

```swift
private struct PlanBody: View {
    let plan: String
    let context: CardContext
    let onAnswer: (HookAnswer) -> Void

    @State private var isWritingNote = false
    @State private var note = ""

    private var preview: PlanPreview { PlanPreview(plan: plan) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            QuestionLine(context: context) {
                AttentionDot()
                Text("Approve the plan?").foregroundStyle(.white).fixedSize()
                if let title = preview.title {
                    Text(title).font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.5))
                        .truncationMode(.tail)
                }
            }
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(preview.lines.enumerated()), id: \.offset) { _, line in planLine(line) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 28)
            .padding(.leading, 16)
            .padding(.bottom, 2)
            QuestionList(overflows: false) {
                QuestionRow(
                    number: 1, label: "Yes, auto-accept edits", description: "Claude edits without asking",
                    tone: .green, height: 18
                ) { onAnswer(.approvePlan(.acceptEdits)) }
                QuestionRow(
                    number: 2, label: "Yes, ask before each edit", description: "You approve every change",
                    tone: .blue, height: 18
                ) { onAnswer(.approvePlan(.askEachEdit)) }
                if isWritingNote {
                    QuestionFieldRow(
                        number: 3, tone: .orange, height: 18, placeholder: "Tell Claude what to change…",
                        fieldID: "plan-note", text: $note, isSelected: true, onSubmit: keepPlanning
                    ) {
                        SubmitButton(title: "Send ↵", color: QuestionPalette.orange, isEnabled: true, action: keepPlanning)
                    }
                    .onExitCommand { isWritingNote = false; note = "" }
                } else {
                    QuestionRow(
                        number: 3, label: "No, keep planning", description: "Tell Claude what to change",
                        tone: .orange, height: 18
                    ) { isWritingNote = true }
                }
            }
            Spacer(minLength: 0)
            QuestionFooter(context: context) { EmptyView() }
        }
    }

    /// A numbered step's number is orange.
    private func planLine(_ line: String) -> some View {
        let number = line.prefix { $0.isNumber || $0 == "." }
        let hasNumber = number.count > 1 && number.last == "."
        return (Text(hasNumber ? String(number) + " " : "").foregroundColor(QuestionPalette.orange)
            + Text(hasNumber ? line.dropFirst(number.count).trimmingCharacters(in: .whitespaces) : line))
            .font(.system(size: 10))
            .foregroundStyle(.white.opacity(0.72))
            .lineLimit(1)
            .frame(height: 14, alignment: .leading)
    }

    private func keepPlanning() {
        let text = note.trimmingCharacters(in: .whitespacesAndNewlines)
        onAnswer(.deny(message: text.isEmpty ? "Keep planning." : text))
    }
}
```

The note field takes focus when it appears: if `IslandTextField` has no focus hook, add `var focusOnAppear = false` to `TextFieldRepresentable` that calls `window?.makeFirstResponder(field)` after the view is in a window (same path a click takes, so `beginTextInput` runs).

- [ ] **Step 2: `SentConfirmation.swift`:**

```swift
import SwiftUI

/// Shown for a moment after an answer (spec §5); display only, the answer is already sent.
struct SentConfirmation: View {
    let answer: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    var body: some View {
        HStack(spacing: 11) {
            Text("✓").font(.system(size: 14, weight: .heavy)).foregroundStyle(Color(red: 0.02, green: 0.13, blue: 0.08))
                .frame(width: 28, height: 28)
                .background(QuestionPalette.mint, in: Circle())
                .shadow(color: QuestionPalette.mint.opacity(0.55), radius: 10)
            VStack(alignment: .leading, spacing: 1) {
                Text("Sent to Claude").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                Text(answer).font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .opacity(shown ? 1 : 0)
        .scaleEffect(shown || reduceMotion ? 1 : 0.96)
        .onAppear { withAnimation(.easeOut(duration: 0.18)) { shown = true } }
        .accessibilityElement(children: .combine)
    }
}
```

"Sent to Claude" uses the asking tool's name (`"Sent to \(tool.displayName)"`); pass it in.

- [ ] **Step 3: `QuestionGate`:** add `@State private var sent: (id: UUID, text: String, tool: AgentTool)?` (use the item id type `PendingQuestions` already uses). `onAnswer` becomes: compute a short text for the answer (`allow` → "Allow", `alwaysAllow` → "Always allow", `deny(nil)` → "Deny", `deny(msg)` on a plan → "Keep planning", `choices` → the picked values joined with ", " in question order, `approvePlan(.acceptEdits)` → "Approve, auto-accept edits", `.askEachEdit` → "Approve, ask before each edit"), call `questions.answer(item.id, with:)` first, then set `sent`; a `.task(id: sent?.id)` sleeps 0.9 s and clears it. While `sent` is set the gate shows `SentConfirmation` (with `.transition(.opacity)`) instead of the next card or the list. The text is user content: never log it.

- [ ] **Step 4: Renders.** Demos `plan-note` (plan demo rendered with `isWritingNote` true via a Debug-only initial value) and `sent`. Open `expanded-question-{plan,plan-note,sent}.png`, compare with the mockup's plan view.

- [ ] **Step 5: Live, without a real agent:** `SYMBIODOCK_DEMO_QUESTION=plan` launch, click row 3, type, press Return: the confirmation shows ~0.9 s, then the list (demo item removed). No crash; `pkill -x Symbiodock`.

- [ ] **Step 6:** Core tests PASS, build clean. **Commit** `feat(agents): offer the terminal's plan choices and confirm answers`, push.

---

### Task 4b: Plan rows mirror the terminal; bypass row when the session allows it

Added after Task 1's live check (spec §4, "Checked live"). The terminal offers `Yes, and use auto mode` (or, when the session allows bypass, `Yes, and switch to BYPASS PERMISSIONS …`), `Yes, manually approve edits`, `Tell Claude what to change`. The card's first row was "auto-accept edits"; it becomes auto mode or bypass.

**Files:**
- Create: `Packages/SymbiodockCore/Sources/SymbiodockCore/Answers/PlanBypass.swift`, test `Packages/SymbiodockCore/Tests/SymbiodockCoreTests/Answers/PlanBypassTests.swift`
- Modify: `Packages/SymbiodockCore/Sources/SymbiodockCore/Answers/HookResponse.swift` (`PlanMode`), `.../Tests/.../HookResponseTests.swift`
- Create: `Symbiodock/Answers/PlanBypassProbe.swift` (reads the files; app target)
- Modify: `Symbiodock/Answers/AnswerServer.swift` (probe on the connection queue before the main-queue add), `Symbiodock/Answers/PendingQuestions.swift` (`Item.allowsBypass`, `add(_:connection:allowsBypass:)`, `addDemo(_:allowsBypass:)`), `Symbiodock/Island/Agents/QuestionCard.swift` (`PlanBody` rows, pass the flag from `QuestionGate`), `Symbiodock/Island/Agents/SentConfirmation.swift` (summary texts), `Symbiodock/Answers/DemoQuestions.swift` + `Symbiodock/App/DebugRender.swift` (demo `plan-bypass`)

**Interfaces:**
- Produces: `PlanMode { auto, bypassPermissions, askEachEdit }` (replaces `acceptEdits`); `PlanBypass.isAllowed(transcriptTail: Data?, settings: [Data]) -> Bool`; `PendingQuestions.Item.allowsBypass: Bool`.

- [ ] **Step 1: Failing core tests.**

`HookResponseTests.swift`: the mode test's arguments become `[(PlanMode.auto, "auto"), (.bypassPermissions, "bypassPermissions"), (.askEachEdit, "default")]`; the mismatch test uses `.approvePlan(.auto)`.

`PlanBypassTests.swift`:

```swift
import Foundation
import Testing
@testable import SymbiodockCore

struct PlanBypassTests {
    private func json(_ text: String) -> Data { Data(text.utf8) }

    @Test func transcriptWithABypassMessageAllowsIt() {
        let tail = json(#"{"type":"user","permissionMode":"bypassPermissions"}"# + "\n" + #"{"type":"permission-mode","permissionMode":"plan"}"#)
        #expect(PlanBypass.isAllowed(transcriptTail: tail, settings: []))
    }

    @Test func defaultModeInSettingsAllowsIt() {
        let settings = json(#"{"permissions":{"defaultMode":"bypassPermissions"}}"#)
        #expect(PlanBypass.isAllowed(transcriptTail: nil, settings: [json("{}"), settings]))
    }

    @Test func disabledInAnySettingsWins() {
        let tail = json(#"{"permissionMode":"bypassPermissions"}"#)
        let off = json(#"{"permissions":{"disableBypassPermissionsMode":"disable"}}"#)
        #expect(!PlanBypass.isAllowed(transcriptTail: tail, settings: [off]))
    }

    @Test func nothingKnownMeansNo() {
        #expect(!PlanBypass.isAllowed(transcriptTail: nil, settings: []))
        #expect(!PlanBypass.isAllowed(transcriptTail: json(#"{"permissionMode":"plan"}"#), settings: [json("not json")]))
    }

    @Test func spacedJSONStillCounts() {
        let tail = json(#"{"permissionMode": "bypassPermissions"}"#)
        #expect(PlanBypass.isAllowed(transcriptTail: tail, settings: []))
    }
}
```

- [ ] **Step 2:** `swift test --package-path Packages/SymbiodockCore --filter "PlanBypass|HookResponse"` → FAIL.

- [ ] **Step 3: Core.** `PlanMode`:

```swift
/// How the session continues after an approved plan; mirrors the terminal's plan choices (spec §4).
public enum PlanMode: Sendable, Equatable {
    case auto, bypassPermissions, askEachEdit

    var permissionMode: String {
        switch self {
        case .auto: "auto"
        case .bypassPermissions: "bypassPermissions"
        case .askEachEdit: "default"
        }
    }
}
```

`PlanBypass.swift`:

```swift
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
```

- [ ] **Step 4: Probe (app).** `PlanBypassProbe.isAllowed(for request: HookRequest) -> Bool`, `nonisolated`, synchronous, read only:
  - only for `.planApproval` and `request.source` Claude (else `false`);
  - transcript: `transcript_path` string from the request's JSON `payload`; read at most `PlanBypass.transcriptTailBytes` from the end with `FileHandle` (seek to `max(0, size - n)`); missing file → nil;
  - settings: `~/.claude/settings.json`, `<cwd>/.claude/settings.json`, `<cwd>/.claude/settings.local.json` (skip unreadable);
  - never log contents or paths.
  In `AnswerServer`'s `onRequest` (connection queue, before `DispatchQueue.main.async`): `let allowsBypass = PlanBypassProbe.isAllowed(for: request)` and pass it to `pending.add(request, connection: connection, allowsBypass: allowsBypass)`. `PendingQuestions.Item` gains `let allowsBypass: Bool` (default `false` in `addDemo`).

- [ ] **Step 5: Card.** `QuestionGate` passes `item.allowsBypass` down to `PlanBody` (through `QuestionCard`). Rows (heights, tones unchanged):
  1. green — bypass allowed: label `Yes, bypass permissions`, description `No further prompts this session`, answer `.approvePlan(.bypassPermissions)`; otherwise label `Yes, and use auto mode`, description `Auto mode for this session`, answer `.approvePlan(.auto)`.
  2. blue — `Yes, manually approve edits`, description `You approve every edit`, `.approvePlan(.askEachEdit)`.
  3. orange — `Tell Claude what to change`, description `Keep planning with a note`; the note field as today (placeholder `Tell Claude what to change…`, `Send ↵`, Esc closes).
  `AnswerSummary`: `.auto` → `Approve, auto mode`; `.bypassPermissions` → `Approve, bypass permissions`; `.askEachEdit` → `Approve, manually approve edits`.

- [ ] **Step 6: Renders.** Demo `plan-bypass` (same plan payload, `allowsBypass: true`). Render `expanded-question-{plan,plan-bypass,plan-note}.png`, look at each: row texts fit on one line at 18 pt, nothing clipped.

- [ ] **Step 7:** Full core tests, app build clean. **Commit** `feat(agents): mirror the terminal's plan choices, bypass when allowed`, push.

---

### Task 5: Docs and owner checklist (controller)

- [ ] Update `CLAUDE.md` `Durum` (new bullet "Soru kartı A1 (2026-12-03)": what was verified offscreen and live, what was not) and the Faz 13 roadmap note; append the checklist below to this file; commit `docs: record the question card look`; push; stop and hand the checklist to the owner.

## Manual checklist (owner)

1. A real permission: green `Allow`, blue `Always allow`, red `Deny`; each works from the island.
2. `AskUserQuestion` with a recommended option: green `Recommended` badge; the answer reaches Claude.
3. Single and multi choice, `Something else…` typed, two pages with the dots and `Next ↵` / `Submit ↵`.
4. Plan in a bypass session (yours): first row `Yes, bypass permissions` → status line shows bypass permissions on. In a session without bypass: `Yes, and use auto mode` → auto mode on.
5. Plan: `Yes, manually approve edits` → edits ask again.
6. Plan: `Tell Claude what to change` with a note → Claude keeps planning and uses the note; Esc in the note field returns to the rows.
7. After each answer the green "Sent" check shows briefly, then the list or the next question.
8. At 1× the text is readable and nothing is clipped at the bottom of the island.
