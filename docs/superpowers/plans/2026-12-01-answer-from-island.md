# Answer from the Island Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The owner answers Claude Code questions (permission, `AskUserQuestion`, plan approval, MCP elicitation) and Codex permission requests from the island.

**Architecture:** Each tool runs a command hook, `symbiodock-bridge --source claude|codex`, bundled in the app. The bridge forwards the hook payload over a user-only Unix socket to `AnswerServer` in the app and prints the decision the app sends back; if the app is not running it exits silently and the tool asks in the terminal. Parsing, response building, framing and config merging are pure code in `SymbiodockCore`.

**Tech Stack:** Swift 6, SwiftUI + AppKit, XcodeGen, `swift test`, `/usr/bin/expect` for the live experiment.

Spec: `docs/superpowers/specs/2026-12-01-answer-from-island-design.md`.

## Global Constraints

- macOS 14.0 minimum; Swift 6 strict concurrency; no new third-party dependency.
- UI text English only. Code, identifiers and comments English.
- Question text, titles and paths are user content: never logged at any level.
- Socket: `~/Library/Application Support/Symbiodock/answer.sock`, mode 0600, peer uid must equal `getuid()`.
- Bridge exits 0 with **no stdout** on every failure path (terminal fallback).
- Installer never changes, reorders or removes entries it did not write; backup before first write; atomic writes; invalid JSON → untouched.
- No change to `RimLight`, `CompactingRim` or the notch light effects.
- Each task ends: `swift test --package-path Packages/SymbiodockCore` green, app builds, commit, push to `main`.

---

### Task 1: Live experiment and fixtures (done 2026-12-01, results in spec §6)

Answers spec §6 before code depends on it. Uses a scratch project so this machine's real sessions are not affected (project-level `.claude/settings.json` applies only to sessions started in that folder).

**Files:**
- Create: `scripts/hook-probe.sh` (test hook: saves stdin, optionally sleeps, prints nothing)
- Create: `Packages/SymbiodockCore/Tests/SymbiodockCoreTests/Fixtures/Hooks/*.json` (captured payloads, user content replaced with neutral text)
- Modify: `CLAUDE.md` ("Doğrulanmamış varsayımlar": results)

- [x] **Step 1: Probe hook**

```bash
#!/bin/bash
# Records a hook payload for the answer-from-island experiment. Never prints to stdout.
dir="${HOOK_PROBE_DIR:?}"
mkdir -p "$dir"
cat > "$dir/$(date +%s%N)-$1.json"
sleep "${HOOK_PROBE_SLEEP:-0}"
```

- [x] **Step 2: Scratch project** in the session scratchpad with `.claude/settings.json` registering the probe for `PermissionRequest` (`*`), `PreToolUse` (`AskUserQuestion`) and `Elicitation`, `timeout: 120`, env `HOOK_PROBE_SLEEP=60`.

- [x] **Step 3: Drive an interactive `claude` with `expect`** in that folder: ask it to run `touch x` (permission), to call `AskUserQuestion` with two options, and to enter plan mode and exit it. For each, record: does the terminal dialog appear while the probe sleeps? After answering in the terminal (send `1`/Enter), is the probe process killed (check `pgrep -f hook-probe` immediately)? Repeat once with Vibe Island's user-level hooks present (they are, today) and note whether the tool waits for both.

- [x] **Step 4: Codex** — capture one `PermissionRequest` payload: `.codex/hooks.json` in a trusted scratch folder. Codex requires approval in `/hooks`; if it cannot be approved non-interactively, stop and ask the owner to approve it once.

- [x] **Step 5: Decide and record** in `CLAUDE.md` and in the spec §6: hook timeout (if the terminal dialog shows in parallel and answering there kills the hook → `timeout: 86400`; if the dialog only shows after the hook → `timeout: 600` and the card shows a countdown later), and whether Vibe Island's lines must be removed. If removal is needed, back up `~/.claude/settings.json` and `~/.codex/hooks.json` and remove only entries whose command contains `vibe-island` (owner approved; never delete the app).

- [x] **Step 6: Commit** fixtures, probe and notes: `test(agents): capture hook payloads for answering from the island`.

---

### Task 2: Core request parsing and response building

**Files:**
- Create: `Packages/SymbiodockCore/Sources/SymbiodockCore/Answers/HookQuestion.swift`
- Create: `Packages/SymbiodockCore/Sources/SymbiodockCore/Answers/HookResponse.swift`
- Test: `Packages/SymbiodockCore/Tests/SymbiodockCoreTests/Answers/HookQuestionTests.swift`
- Test: `Packages/SymbiodockCore/Tests/SymbiodockCoreTests/Answers/HookResponseTests.swift`
- Create: `Packages/SymbiodockCore/Tests/SymbiodockCoreTests/Fixtures/Hooks/codex-permission-bash.json` (from Codex's documented schema: `session_id, transcript_path, cwd, hook_event_name, model, turn_id, permission_mode, tool_name: "Bash", tool_input: {command, description}`)
- Modify: `Packages/SymbiodockCore/Package.swift` (test target `resources: [.copy("Fixtures")]`; load with `Bundle.module`)
- Existing fixtures (captured live): `claude-permission-bash.json`, `claude-permission-askuserquestion.json`, `claude-permission-exitplanmode.json`

**Interfaces:**
- Produces:

```swift
public enum HookSource: String, Sendable, Codable { case claude, codex }

public struct ChoiceQuestion: Sendable, Equatable {
    public let question: String
    public let header: String?
    public let options: [Option]       // Option: label, description?
    public let multiSelect: Bool
}

public enum HookQuestion: Sendable, Equatable {
    case permission(toolName: String, summary: String, canAlwaysAllow: Bool)
    case choices([ChoiceQuestion])
    case planApproval(plan: String)
    case elicitation(server: String, message: String, fields: [ElicitationField])
}

public struct HookRequest: Sendable {
    public let source: HookSource
    public let sessionID: String
    public let cwd: String
    public let question: HookQuestion
    public let raw: [String: Any]      // original payload, needed to echo inputs back
    public static func parse(source: HookSource, payload: Data) -> HookRequest?
}

public enum HookAnswer: Sendable, Equatable {
    case allow, alwaysAllow, deny(message: String?)
    case choices([String: [String]])   // question text → selected labels or typed "Other" text
    case approvePlan
    case form([String: String]), declineForm
}

public enum HookResponse {
    /// nil means "no decision": the bridge prints nothing and the tool asks in the terminal.
    public static func json(for answer: HookAnswer, to request: HookRequest) -> Data?
}
```

- Rules:
  - `PermissionRequest` + `tool_name == "AskUserQuestion"` → `.choices` (`PreToolUse` is not installed).
  - `PermissionRequest` + `tool_name == "ExitPlanMode"` → `.planApproval` (plan from `tool_input.plan`, empty string if absent).
  - `PermissionRequest` otherwise → `.permission`; `summary` = `tool_input.command` ?? `tool_input.file_path` ?? tool name; `canAlwaysAllow` = non-empty `permission_suggestions` (Codex: always false).
  - `Elicitation` with `mode == "form"` → `.elicitation`; `mode == "url"` → nil (not supported, terminal).
  - Responses (exact shapes from spec §4.4):

```swift
// permission allow
["hookSpecificOutput": ["hookEventName": "PermissionRequest", "decision": ["behavior": "allow"]]]
// always allow: decision["updatedPermissions"] = raw["permission_suggestions"]
// deny: decision = ["behavior": "deny", "message": message ?? "Denied from Symbiodock"]
// choices (PermissionRequest):
["hookSpecificOutput": ["hookEventName": "PermissionRequest", "decision": ["behavior": "allow",
  "updatedInput": ["questions": raw tool_input.questions, "answers": [question: labels.joined(", ")]]]]]
// plan: PermissionRequest allow + "updatedInput": raw tool_input
// form: ["hookSpecificOutput": ["hookEventName": "Elicitation", "action": "accept", "content": form]]
// declineForm: action "decline"
```

  - An answer that does not fit the question (e.g. `.approvePlan` for a permission) returns nil.

- [ ] **Step 1: Failing tests** — one per fixture from Task 1 for `parse` (type, summary, options, multiSelect), plus: unknown event → nil, malformed JSON → nil, url elicitation → nil. For `json`: decode the output with `JSONSerialization` and assert each key path above, including `answers` joined with `", "` for multi choice, "Other" text passed through, always-allow echoing suggestions, mismatched answer → nil.
- [ ] **Step 2:** `swift test --package-path Packages/SymbiodockCore --filter Hook` → FAIL (types missing).
- [ ] **Step 3:** Implement with `JSONSerialization` (payloads are open-ended; `Codable` would drop unknown keys we must echo).
- [ ] **Step 4:** Tests PASS; full suite PASS.
- [ ] **Step 5: Commit** `feat(core): parse agent hook questions and build answers`.

---

### Task 3: Core framing and hook config merging

**Files:**
- Create: `Packages/SymbiodockCore/Sources/SymbiodockCore/Answers/AnswerFrame.swift`
- Create: `Packages/SymbiodockCore/Sources/SymbiodockCore/Answers/HookConfigMerger.swift`
- Test: `.../Answers/AnswerFrameTests.swift`, `.../Answers/HookConfigMergerTests.swift`

**Interfaces:**
- Produces:

```swift
public enum AnswerFrame {
    public static let maxLength = 1 << 20
    /// 4-byte big-endian length + body.
    public static func encode(_ body: Data) -> Data
    /// Returns the body and the bytes consumed, or nil if incomplete; throws if length > maxLength.
    public static func decode(_ buffer: Data) throws -> (body: Data, consumed: Int)?
}

public struct BridgeEnvelope: Codable, Sendable { public let source: HookSource; public let payload: Data }

public enum HookConfigMerger {
    public struct Hook: Equatable { public let event: String; public let matcher: String?; public let timeout: Int }
    public static let claudeHooks: [Hook]   // PermissionRequest "*"; timeout 86400 (Elicitation no longer installed, 2026-12-03)
    public static let codexHooks: [Hook]    // PermissionRequest nil; timeout 60 (2026-12-03)
    /// Returns the new file bytes, or nil when nothing changes. Throws on invalid JSON.
    /// Ours = any hook whose "command" contains "symbiodock-bridge".
    public static func merged(_ existing: Data?, hooks: [Hook], command: String) throws -> Data?
}
```

- Merge rules: keep every foreign group and hook in order; remove our stale entries (other path or timeout); append ours as `{"matcher": m, "hooks": [{"type": "command", "command": command, "timeout": t}]}` (no `matcher` key when nil); keep all other top-level keys; output pretty-printed with sorted keys only if the input was empty, otherwise `JSONSerialization` `.prettyPrinted` + `.withoutEscapingSlashes`.
- Timeout: 86400 s for Claude; Codex 60 s with a 55 s bridge deadline (spec §4.2, 2026-12-03).

- [ ] **Step 1: Failing tests** — frame round trip, split buffer returns nil until complete, oversize throws. Merger: nil/empty file → creates `hooks`; already current → nil; moved app path → replaced; foreign Vibe Island entries on the same events kept and still first; unrelated top-level keys kept; invalid JSON throws.
- [ ] **Step 2:** Run → FAIL. **Step 3:** Implement. **Step 4:** Run → PASS.
- [ ] **Step 5: Commit** `feat(core): frame bridge messages and merge hook configs`.

---

### Task 4: `symbiodock-bridge` tool

**Files:**
- Create: `SymbiodockBridge/main.swift`
- Modify: `project.yml` (new `SymbiodockBridge` tool target depending on `SymbiodockCore`; app embeds it with `copy: destination: executables`, same pattern as `MediaRemoteAdapterTestClient`; product name `symbiodock-bridge`)
- Create: `scripts/bridge-e2e.sh`

**Interfaces:**
- Consumes: `AnswerFrame`, `BridgeEnvelope`, `HookSource`.
- Produces: executable at `Symbiodock.app/Contents/MacOS/symbiodock-bridge`; the socket path helper `AnswerSocket.path` (put in core: `Answers/AnswerSocket.swift`, `~/Library/Application Support/Symbiodock/answer.sock`).

- [ ] **Step 1:** `main.swift`: parse `--source`; read stdin up to `AnswerFrame.maxLength` (over → exit 0 silently); `socket(AF_UNIX, SOCK_STREAM)`, `connect` to `AnswerSocket.path` (fail → exit 0); write `AnswerFrame.encode(JSONEncoder().encode(envelope))`; read until one frame decodes; write body to stdout only if non-empty; on EOF/error exit 0 silently. No logging of payloads.
- [ ] **Step 2:** `scripts/bridge-e2e.sh`: starts a Python `-I` Unix-socket server on a temp path (env override `SYMBIODOCK_ANSWER_SOCKET` honoured by `AnswerSocket.path` in Debug only) and checks three cases: reply → stdout equals reply; no server → empty stdout, exit 0; server closes without reply → empty stdout, exit 0.
- [ ] **Step 3:** `xcodegen generate && xcodebuild ... build`, run `scripts/bridge-e2e.sh` → `3/3 ok`.
- [ ] **Step 4: Commit** `feat(agents): add the symbiodock-bridge hook command`.

---

### Task 5: `AnswerServer` and `HookInstaller` in the app

**Files:**
- Create: `Symbiodock/Answers/AnswerServer.swift`
- Create: `Symbiodock/Answers/HookInstaller.swift`
- Create: `Symbiodock/Answers/PendingQuestions.swift`
- Modify: `Symbiodock/App/AppDelegate.swift` (start both after launch)

**Interfaces:**
- Consumes: `AnswerFrame`, `BridgeEnvelope`, `HookRequest.parse`, `HookResponse.json`, `HookConfigMerger`.
- Produces:

```swift
@MainActor final class PendingQuestions: ObservableObject {
    struct Item: Identifiable { let id: UUID; let request: HookRequest; let received: Date }
    @Published private(set) var items: [Item]          // oldest first
    func answer(_ id: UUID, with answer: HookAnswer)   // sends JSON, closes connection, removes
    func release(_ id: UUID)                           // no decision → terminal; removes
    func item(forSession sessionID: String) -> Item?
}
```

- `AnswerServer`: creates the folder (0700), unlinks a stale socket, binds, `chmod 0600`, listens on a background queue; per connection: `getpeereid` uid check (mismatch → close), read one frame, `HookRequest.parse` (nil → close = terminal), add to `PendingQuestions`; watch the fd with a `DispatchSource` read source so EOF removes the item. Answering in the terminal does not kill the hook: when a Claude Code session with a pending item leaves `needsInput` or disappears from `AgentSessionCoordinator`'s sessions, call `release` (closes the connection without a reply).
- `HookInstaller.installAll()`: off main thread; command = `"\"<bundle>/Contents/MacOS/symbiodock-bridge\" --source claude"` (and `codex`); for each file: read, `merged`, if non-nil and no `*.symbiodock-backup` exists write the backup, then write atomically; on throw set `HookInstaller.warning` (shown as a disabled menu item `Hooks: settings file unreadable`). Codex: first successful install also sets a one-time menu hint `Approve Symbiodock in Codex /hooks`.
- Debug only: `SYMBIODOCK_SKIP_HOOKS=1` skips installation.

- [ ] **Step 1:** Implement the three files and wire into `AppDelegate`.
- [ ] **Step 2:** Build; run the app; `scripts/bridge-e2e.sh`-style check against the real socket: pipe `Fixtures/Hooks/<permission>.json` into the built bridge, confirm the item appears (Debug log line `pending: 1`, no content), then quit the app and confirm the bridge exits 0 silently.
- [ ] **Step 3:** Confirm `~/.claude/settings.json` and `~/.codex/hooks.json` now contain our entries, foreign entries unchanged (`diff` against the backups shows only additions).
- [ ] **Step 4: Commit** `feat(agents): receive hook questions and install the hooks`.

---

### Task 6: Question card in the `Agents` tab (first version)

The look is iterated with the owner after this task; this version must be functional and plain.

**Files:**
- Create: `Symbiodock/Island/Agents/QuestionCard.swift`
- Modify: `Symbiodock/Island/Agents/AgentsContent.swift` (show the card instead of the list when `PendingQuestions.items` is non-empty and the user has not chosen "back to list")
- Modify: `Symbiodock/Window/OverlayPanel.swift` (`canBecomeKey` true only while a text field is editing)
- Modify: `Packages/SymbiodockCore/Sources/SymbiodockCore/Agents/AgentSessionBoard.swift` only if needed so a session with a pending question ranks as `needsInput` even when the session file has not yet said `waiting`.

**Interfaces:**
- Consumes: `PendingQuestions`, `HookQuestion`, `HookAnswer`, `HostApp.bringForward(pid:)`.

- Card content per type:
  - `.permission`: tool name, summary (one line, middle-truncated), buttons `Allow`, `Always allow` (if `canAlwaysAllow`), `Deny`.
  - `.choices`: one question per page (dots when more than one), option buttons (toggle when `multiSelect`), `Other…` text field, `Submit` after the last page.
  - `.planApproval`: first lines of the plan, `Approve`, `Answer in terminal`.
  - `.elicitation`: message, one text field per field, `Submit`, `Decline`.
  - Always: session title + pet at top, `Answer in terminal` (release + bring host app forward), back-to-list chevron.
- [ ] **Step 1:** Implement; demo env `SYMBIODOCK_DEMO_QUESTION=permission|choices|plan|form` (Debug) feeds `PendingQuestions` from fixtures without a socket.
- [ ] **Step 2:** Offscreen renders `expanded-question-<type>.png` via the existing debug render path; inspect each.
- [ ] **Step 3:** Live: in a scratch folder run `claude`, ask it to `touch x`; hover the island; press `Allow`; the file appears and the terminal never needed input. Repeat with an `AskUserQuestion`.
- [ ] **Step 4: Commit** `feat(agents): answer agent questions from the island`.

---

### Task 7: Docs and owner checklist

- [x] Update `CLAUDE.md` `Durum` and roadmap (new phase "Faz 13 — Adadan cevap"), record what was verified live and what was not.
- [x] Manual checklist at the end of this file (below), commit `docs: record answering from the island`, push, stop and hand the checklist to the owner.

## Manual checklist (owner)

1. Claude Code permission → `Allow` from the island; command runs.
2. Same with `Deny`; Claude reports it was denied.
3. `Always allow`; the next identical command does not ask.
4. `AskUserQuestion` single choice, multi choice, and `Other…` with typed text.
5. Several questions in one `AskUserQuestion` (paging).
6. Plan approval `Approve`; `Answer in terminal` brings the terminal forward and the terminal dialog works.
7. Answer in the terminal while the card is shown; the card disappears.
8. Quit Symbiodock; questions are asked in the terminal as before.
9. Codex permission `Allow` / `Deny` (after approving the hook once in `/hooks`; the hook has a 60 s timeout and the bridge falls back after 55 s).
9a. Codex: answer nothing for 60 s → the approval appears in the terminal and the card disappears.
10. Two sessions waiting at once; oldest first, the other follows.
11. Typing in `Other…` does not steal focus permanently; the island still drags and hovers normally.
12. Back chevron to the list, then tap the asking row: the card comes back. Collapse and hover again: the card is there.
13. Type in a field and move the pointer off the island: it stays open; finish with Esc, Enter and a button: each time the next keystrokes go to the terminal without a click, and the island does not flicker visibly.
