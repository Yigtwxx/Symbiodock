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

A small command-line target bundled at `Symbiodock.app/Contents/Helpers/symbiodock-bridge`.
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
  (matcher `*`), `PreToolUse` (matcher `AskUserQuestion`) and `Elicitation`.
- Codex, `~/.codex/hooks.json`: adds a command hook for `PermissionRequest`.
- Our entries are recognised by the bridge path; other entries are never changed or reordered.
- Idempotent: nothing is written when our entries are already present and current. If the app
  moved, the command path is updated.
- Before the first write to a file, a backup is saved next to it
  (`settings.json.symbiodock-backup`). Writes are atomic (temp file + rename).
- If a file is not valid JSON, it is left untouched and the right-click menu shows a warning.
- Codex asks the user to approve a new or changed hook once in `/hooks`. The menu shows a
  one-line hint the first time.
- Hook `timeout`: set after the race experiment (§6), default 600 s until then.

### 4.3 `AnswerServer` (app)

- Listens on the socket; the socket file is created with mode 0600 inside the user's
  Application Support folder; each connection's peer uid (`getpeereid`) must match the user.
- One connection = one pending question. Matched to a listed session by `session_id`
  (Claude Code) or `cwd` + process (Codex).
- When the bridge's connection closes (tool killed the hook, e.g. answered in terminal), the
  pending question is removed.

### 4.4 Core (`SymbiodockCore`, tested)

- `HookRequest`: parses the payload into a typed question:
  `permission(tool, input summary, suggestions)`, `askUserQuestion([Question])`,
  `planApproval(plan)`, `elicitation(message, schema)`.
- `HookResponse`: builds the exact JSON each tool expects:
  - permission allow / deny (with message) / always (echoes `permission_suggestions` as
    `updatedPermissions`);
  - `AskUserQuestion`: `permissionDecision: "allow"` + `updatedInput` = original questions +
    `answers` keyed by question text (multi choice joined with `", "`, "Other" sends the typed
    text);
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

## 6. To verify first (plan task 1)

1. While the bridge waits, does the terminal prompt also show? If the user answers in the
   terminal, is the hook killed (socket closes)? Sets the hook timeout and whether the card
   must follow the terminal.
2. With Vibe Island's blocking hooks on the same events, does one decision suffice, or does
   the tool wait for both? If both are waited for, Vibe Island's hook lines are removed from
   `~/.claude/settings.json` and `~/.codex/hooks.json` (backup first). The Vibe Island app is
   not deleted (owner paid for it); it may reinstall its hooks when launched.
3. Codex `PermissionRequest` payload on codex-cli 0.168.0 matches the documented fields.

## 7. Testing

- Core: unit tests for every request type and response shape, with payloads captured in
  experiment 1 as fixtures.
- Installer: tests on temp files (fresh, already installed, moved app, foreign entries kept,
  invalid JSON untouched).
- Bridge: end-to-end with a test socket server (reply, no app, early close).
- Live: the owner answers real Claude Code and Codex prompts from the island.
