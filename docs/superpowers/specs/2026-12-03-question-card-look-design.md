# Question card look (A1) — design

Date: 2026-12-03. Follows `2026-12-01-answer-from-island-design.md` (Faz 13), which shipped a first, plain
card. The owner tried it live and did not like it: options sat side by side in two columns and the
look was "not very good". From three live mockups they chose **A (terminal list)** and then its
**A1 (soft colour)** variant, asked for a "Recommended" marker, and asked that the plan card offer the
same three choices as the terminal.

Chosen mockup (exact sizes and colours): `docs/superpowers/mockups/2026-12-03-question-card-a1.html`
(also published as a private artifact). Open it with `#perm`, `#multi` or `#plan` to see each type.

## 1. Scope

In:
- New look for the permission, choices and plan bodies of `QuestionCard`.
- Plan card: the terminal's three answers (auto mode or bypass permissions, manually approve edits,
  tell Claude what to change with an optional note).
- "Recommended" badge.
- Short "sent" confirmation after an answer.

Out:
- The elicitation form body (the `Elicitation` hook is no longer installed since 2026-12-03); it keeps
  its current look and compiles.
- Keyboard shortcuts for the numbered keys (the panel is not key unless a text field edits; the keys
  are labels and click targets only).
- Any change to answer delivery, the socket, the bridge, hooks or `PendingQuestions` rules, except the
  new plan answers in §4.

## 2. Layout (island body 600 × 138 pt, content 568 × 126 pt, padding 0 16 12)

Top to bottom, one column:

1. **Question line**, 20 pt: back chevron `‹` (10 pt wide, 45 % white, opens the list as today), then:
   - permission: amber attention dot + "Allow **Bash** to run this?" (tool name in orange `#FFB561`);
   - choices: header chip text in orange `#FF9F0A`, 8.5 pt bold, uppercase, 0.7 tracking, then the
     question (12.5 pt semibold), one line, truncated at the tail;
   - plan: amber dot + "Approve the plan?" + plan title (first heading or first line of the plan,
     11 pt, 50 % white, truncated).
2. **Detail** (only some types):
   - permission: command chip, 20 pt high, inset 16 pt left, monospaced 10.5 pt, 6 % white fill,
     radius 6, a leading orange `$`; one line, middle-truncated (as today's summary);
   - plan: up to the first lines of the plan text, 28 pt high, 10 pt / 14 pt line, 72 % white, numbers
     of numbered steps in orange; scrolls if longer; markdown markers (`#`, `**`, backticks) stripped.
3. **Option list**, fills the rest, inset 10 pt left, scrolls with a bottom fade when it overflows.
   Row heights: choices 21 pt, permission 20 pt, plan 18 pt.
4. **Footer**, 21 pt, inset 16 pt left: pet 14 pt, session title (85 % white, semibold), tool name
   (50 % white), page dots when there is more than one question, flexible space,
   `Answer in terminal ↗` (light blue `rgba(122,182,255,.85)`), and for choices the `Next` /
   `Submit` button (no `↵`: the panel has the keyboard only while a field edits, so Return would reach the
   terminal and pick its highlighted choice; owner chose this, 2026-12-03).

## 3. Rows and colour

Each row: number key (14 × 14 pt, radius 4, 1 pt border, monospaced 9 pt), label (11.5 pt semibold),
optional badge, description (10.5 pt, 42 % white, tail-truncated). Hover: row background = row tone at
10 %. Every row has a tone:

| Card | Row 1 | Row 2 | Row 3 | Other / extra |
|---|---|---|---|---|
| Permission | Allow — green `#30D158` | Always allow — blue `#0A84FF` | Deny — red `#FF5F57` (label `#FF7B74`) | `Always allow` row only when today's `canAlwaysAllow` |
| Plan | Yes, and use auto mode — green (bypass sessions: Yes, bypass permissions — green) | Yes, manually approve edits — blue | Tell Claude what to change — orange `#FF9F0A` | — |
| Choices | blue for every option | | | "Something else…" field row, blue |

- Permission and plan rows: key border = tone at 60 %, key digit = tone. Labels stay white (Deny red).
- Choices rows: keys neutral (22 % white border) until selected.
- **Selected row** (choices; also the note row of the plan): background gradient tone 30 % → 5 %,
  2 pt bar at the left edge in the tone with a soft glow, key filled with the tone and a dark digit;
  multi-select also shows a blue `✓` at the row's end.
- Permission and plan rows answer on click (no selection step), as today.
- "Something else…" row: key with the next number, inline text field (placeholder "Something else…").
  Typing selects the row and, in single select, clears the picked option (today's rule).
- Submit button: 20 pt, radius 10; disabled = 12 % white fill, 35 % white text; enabled = green
  `#30D158` fill, near-black text. Label `Next` before the last page, `Submit` on it.
- Page dots: 4 pt, 25 % white, current one blue `#5EA8FF`.
- Amber `#FFD60A` stays only the attention colour (dot, tab dot, "1 question").

### Recommended badge

If an option label ends with `(Recommended)` (case-insensitive, optional space before it), the suffix
is removed from the shown label and a badge follows the label: text "Recommended", 8.5 pt bold, green
`#30D158`, 12 % green fill, 1 pt inset green stroke at 45 %, radius 5, 13 pt high. On a selected row the
text is `#7CE89A`. The answer sent back uses the **original** label (with the suffix), because Claude
matches answers by label. Parsing lives in core (`HookQuestion` options gain `isRecommended` and a
`displayLabel`; tests cover suffix forms and a label that only contains the word mid-text).

## 4. Plan answers

The plan card offers the terminal's three choices. Hook replies (Claude Code hooks reference,
"PermissionRequest decision" and "Permission update entries"):

| Choice | Reply |
|---|---|
| Yes, and use auto mode | `allow` + `updatedInput` (echoed `tool_input`) + `updatedPermissions: [{type: setMode, mode: auto, destination: session}]` |
| Yes, bypass permissions (bypass sessions only, replaces auto mode) | the same with `mode: bypassPermissions` |
| Yes, manually approve edits | the same with `mode: default` |
| Tell Claude what to change | `deny` + `message`: the typed note, or "Keep planning." when empty |

Clicking "Tell Claude what to change" turns that row into a field ("Tell Claude what to change…") with an
orange `Send ↵` button; Return sends; Esc returns to the rows.

`HookAnswer` gains `.approvePlan(mode:)` with `PlanMode.auto | .bypassPermissions | .askEachEdit`, replacing
`.approvePlan`; `.deny(message:)` already covers keep planning. Core tests decode each reply.

**Checked live (2026-12-03, Claude Code 2.1.335, `expect` in a clean Terminal, a project hook
answering `ExitPlanMode`).** The terminal's plan dialog offers:

- normal session: `1. Yes, and use auto mode`, `2. Yes, manually approve edits`, `3. Tell Claude what to change`;
- session started with bypass allowed: `1. Yes, and switch to BYPASS PERMISSIONS (no further prompts) for this
  session`, then the same 2 and 3 (no auto mode).

The hook's reply closes the dialog, and the session's mode afterwards (the transcript's
`permission-mode` entries) is exactly the `setMode` sent: `acceptEdits`, `default`, `auto` and
`bypassPermissions` were each seen, in both kinds of session. `deny` + `message` keeps the session in
`plan` and Claude receives the note as the tool result. So the card mirrors the terminal: the first
row is auto mode, or bypass permissions when the session allows bypass (owner, 2026-12-03: "bende
bypass permissions olduğu için yes, bypass yazıyor bunu da ekleyelim eğer kullanıcı o özelliği
açmışsa o şekilde çıksın").

Bypass is taken as allowed when any of these holds (read once when the question arrives, read only):
the session's transcript tail (last 1 MB) has a `"permissionMode":"bypassPermissions"` entry (Claude
Code writes the mode on every user message, so a session started with the bypass flag shows it too,
unless it went straight into plan mode); `permissions.defaultMode` is `bypassPermissions` in `~/.claude/settings.json` or the project's
`.claude/settings.json` / `.claude/settings.local.json`. A `permissions.disableBypassPermissionsMode`
of `"disable"` in any of them turns it off. If none can be read, the auto mode row shows.

## 5. Sent confirmation

After any answer the card body is replaced for 0.9 s by a centred mint check (28 pt circle `#63E6A9`
with a soft glow), "Sent to <tool>" (13 pt semibold) and under it the answer in one line (10.5 pt, 55 % white); then the next
question shows, or the list returns. Reduce Motion: no scale, fade only. The answer is sent
immediately, before the confirmation; the confirmation is display only.

## 6. Code shape

- `QuestionCard.swift` keeps the gate, the card shell and the four bodies; the row view, key, badge and
  colour tones move to `Symbiodock/Island/Agents/QuestionRows.swift` so neither file grows past
  ~450 lines. Colours are named constants in one place (`QuestionPalette`).
- `IslandTextField` is reused for "Something else…" and the plan note.
- Core: `HookQuestion` recommended parsing, plan title extraction and markdown stripping for the
  preview (pure, tested), `HookAnswer.approvePlan(mode:)` and its JSON.

## 7. Verification

- Core tests for the badge parsing, plan preview text and the three plan replies.
- Offscreen renders `build/render/expanded-question-{permission,choices,pages,plan,plan-note,
  recommended,sent}.png`, compared by eye with the mockup.
- Live (owner): each card type from a real Claude session; keep planning with a note reaches Claude;
  the mode after each plan choice (§4).
