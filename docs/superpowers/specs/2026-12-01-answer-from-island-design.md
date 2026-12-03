# Answer from the island — design

Date: 2026-12-01. Status: approved by the owner (architecture); the question card's look is
found by iterating on the running app.

## 1. Goal

The owner answers an AI agent's question from the island instead of the terminal.

- Claude Code: every question type a hook can answer — permission requests (Allow / Deny /
  Always allow), `AskUserQuestion` (single choice, multi choice, "Other" free text, up to 4
  questions), plan approval (`ExitPlanMode`, approve only), MCP elicitation forms.
- Codex: permission requests (Allow / Deny) only. Codex's own `request_user_input` cannot be
  answered by a hook.

Owner's words: "hook olsun. bütün soruları istiyorum her soruyu cevaplayabileyim"; scope B
("Claude Code + Codex izinleri").

## 2. Decisions that change earlier ones

- The "no hooks, nothing written into a tool's folders" rule (agents tab spec §2, later specs)
  is lifted for this feature only. Reading sessions stays read-only as before.
- "Answering a question from the island" (agents tab spec §2, out of scope) is now in scope.
- Hooks are installed automatically on every launch (owner chose B over an opt-in toggle).
- The island still never opens by itself. A waiting session shows the amber mark; hovering
  opens `Agents`, which shows the question card.

## 3. Out of scope

- Replying to an idle agent (a new user message). No hook can inject one.
- Rejecting a plan with feedback. The card offers `Answer in terminal` instead.
- Codex questions, Gemini, Copilot, OpenCode, Cursor, Aider.
- Bringing a specific terminal tab forward (unchanged).

## 4. Architecture

```
agent ──hook (command)──> symbiodock-bridge ──Unix socket──> AnswerServer (app)
                                  <──── decision JSON ────           │
                                                              AnswerQueue → Agents tab card
```

### 4.1 `symbiodock-bridge`

A small command-line target bundled at `Symbiodock.app/Contents/MacOS/symbiodock-bridge`.
Invoked as `symbiodock-bridge --source claude|codex`.

1. Reads the hook JSON from stdin (cap 1 MB).
2. Connects to `~/Library/Application Support/Symbiodock/answer.sock`.
   If the connection fails (app not running), exits 0 with no output: the tool shows its
   normal terminal prompt.
3. Sends one framed request (length-prefixed JSON: source + raw hook payload), waits for one
   framed reply, prints the reply's hook JSON to stdout, exits 0.
4. If the app closes the connection without a reply, exits 0 with no output (terminal
   fallback).

### 4.2 `HookInstaller` (app)

Runs on every launch, off the main thread.

- Claude Code, `~/.claude/settings.json`: adds command hooks for `PermissionRequest`
  (matcher `*`; it also carries `AskUserQuestion` and `ExitPlanMode`). `Elicitation` is not
  installed (2026-12-03): that hook runs before the terminal dialog, so the terminal could
  not show the form while the card waited. An `Elicitation` entry of ours left by an earlier
  version is removed on the next launch (only entries whose command is our bridge; foreign
  entries, key order and layout are kept; an event key only we created is removed too).
  `PreToolUse` is not used: while a `PreToolUse` hook waits, the terminal does not show the
  question (§6).
- Codex, `~/.codex/hooks.json`: adds a command hook for `PermissionRequest`.
- Our entries are recognised by the bridge path; other entries are never changed or reordered.
- Idempotent: nothing is written when our entries are already present and current. If the app
  moved, the command path is updated.
- Before the first write to a file, a backup is saved next to it
  (`settings.json.symbiodock-backup`). Writes are atomic (temp file + rename).
- If a file is not valid JSON, it is left untouched and the right-click menu shows a warning.
- Codex asks the user to approve a new or changed hook once in `/hooks`. The menu shows a
  one-line hint the first time.
- Hook `timeout`: Claude `PermissionRequest` 86400 s. The terminal dialog shows at the same
  time, so a long wait never blocks the owner (§6).
- Codex hook `timeout`: 60 s (2026-12-03). Codex runs the hook before its terminal approval,
  so a long timeout would hide the approval. With `--source codex` the bridge gives up by
  itself after 55 s without an answer (`HookConfigMerger.codexBridgeDeadline`, derived from the
  60 s): it closes the socket and exits 0 with no output, and Codex asks in the terminal. The
  app drops the pending question when the connection closes (no reply written); a late tap on
  the card does nothing. Claude has no deadline. Debug builds honour
  `SYMBIODOCK_BRIDGE_DEADLINE` (seconds) for tests.

### 4.3 `AnswerServer` (app)

- Listens on the socket; the socket file is created with mode 0600 inside the user's
  Application Support folder; each connection's peer uid (`getpeereid`) must match the user.
- One connection = one pending question. Matched to a listed session by `session_id`
  (Claude Code) or `cwd` + process (Codex).
- When the bridge's connection closes, the pending question is removed.
- Answering in the terminal does **not** kill the hook (§6). So for Claude Code the app also
  removes the question, and closes the bridge's connection without a reply, as soon as the
  session file leaves `waiting` (already watched with FSEvents). The same happens when the
  session disappears.

### 4.4 Core (`SymbiodockCore`, tested)

- `HookRequest`: parses the payload into a typed question:
  `permission(tool, input summary, suggestions)`, `askUserQuestion([Question])`,
  `planApproval(plan)`, `elicitation(message, schema)`.
- `HookResponse`: builds the exact JSON each tool expects:
  - permission allow / deny (with message) / always (echoes `permission_suggestions` as
    `updatedPermissions`);
  - `AskUserQuestion` (arrives as `PermissionRequest`): `decision.behavior: "allow"` +
    `updatedInput` = original questions + `answers` keyed by question text (multi choice
    joined with `", "`, "Other" sends the typed text);
  - plan approval: `allow` + `updatedInput`;
  - elicitation: `accept` + content / `decline`.
- `AnswerQueue`: pending questions ordered oldest first; the card shows the oldest.

## 5. Question card (look found by iteration)

- When the open `Agents` tab has a pending question, the whole tab becomes the card:
  question, option buttons, "Other" text field when allowed, page dots for several
  questions, and a back-to-list button.
- `Answer in terminal`: releases the hook with no decision and brings the host app forward.
- Free text: the panel becomes key only while the text field is being edited, then gives focus
  back.
- Question text is user content: never logged.

## 6. Experiment results (2026-12-01, Claude Code 2.1.333)

Run in a scratch project with a probe hook, driven by `expect` in a fresh Terminal window
(sessions started from inside a Claude Code session inherit its environment and behave
differently; the first attempts failed for that reason).

1. `PermissionRequest` (Bash, `default` mode): the terminal dialog appears at the same time as
   the hook starts. A hook reply (`allow`) closes the dialog ("Allowed by PermissionRequest
   hook"). Answering in the terminal applies the answer but does **not** kill the hook; it
   keeps running until its own end or the session's exit.
2. `AskUserQuestion` fires `PermissionRequest` even in `bypassPermissions` mode (the owner's
   default), together with the terminal question UI. `allow` + `updatedInput`
   (`questions` + `answers`) answers it: "Answered Claude's questions: Pick a color → Blue".
3. `AskUserQuestion` through `PreToolUse` also works, but the terminal UI only appears after
   the hook returns, so it is not used.
4. `ExitPlanMode` through `PermissionRequest` `allow` + `updatedInput` (= original
   `tool_input`): "Approved Claude's plan"; Claude continued and ran the plan.
5. Vibe Island's user-level hooks on the same events (app not running) did not delay
   anything. Its lines stay; the owner no longer uses it.
6. The owner's `permissions.defaultMode` is `bypassPermissions`: ordinary permission requests
   are rare for the owner; the questions to answer are mostly `AskUserQuestion` and plans.
7. Not verified: Codex (it requires approving a new hook in `/hooks` first; the owner checks it
   live; its hook and `Elicitation` run before the terminal prompt, hence the 60 s fallback and
   no `Elicitation` hook, §4.2), `Elicitation`, plan rejection, several questions in one `AskUserQuestion`.

Captured payloads (user content replaced): `Packages/SymbiodockCore/Tests/SymbiodockCoreTests/
Fixtures/Hooks/`.

## 7. Testing

- Core: unit tests for every request type and response shape, with the captured payloads
  as fixtures (Codex: a payload written from its documented schema).
- Installer: tests on temp files (fresh, already installed, moved app, foreign entries kept,
  invalid JSON untouched).
- Bridge: end-to-end with a test socket server (reply, no app, early close).
- Live: the owner answers real Claude Code and Codex prompts from the island.
