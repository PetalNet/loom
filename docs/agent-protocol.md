# Connecting a Matrix agent to Loom

An agent can use an ordinary Matrix account and a Matrix SDK with end-to-end
encryption. It needs no Loom backend. Keep the message readable in Beeper and
Element. Send the examples below as message **content**, before room encryption.
Use your SDK for encryption, transaction IDs, retries and authenticated sync.

## What works

Loom reads [MSC4564](https://github.com/matrix-org/matrix-spec-proposals/pull/4564)
status in open chats. The account owner must mark the sender as an agent or
create a matching Matrix ID rule. A manual exclusion wins. Moving a room into
Agents, choosing a display name or including JSON grants no permissions.

1. Receive a request and retain its room, sender and event ID.
2. Send one `m.room.message` with a useful `body`. Retain the returned status
   event ID. Use `m.notice` for progress and coalesce frequent updates.
3. Edit that status in place. Send a separate `m.text` prompt for decisions.
4. Close each prompt by editing it. Finish the status and send a readable
   answer. Use a normal message for important results because many clients
   suppress notifications for edits and notices.

### Start a run

Attach the agent state object under `org.fluxchat.agent` (current unstable namespace) or `m.agent` (future stable) on `m.room.message` content, and inside `m.new_content` on `m.replace` edits. Loom reads both (`m.agent` takes precedence if both appear).

```json
{
  "msgtype": "m.notice",
  "body": "Running 128-thread contention suite (3 steps, 60%)",
  "org.fluxchat.agent": {
    "v": 1,
    "run": "$user_request_event_id",
    "state": "working",
    "step": "Running 128-thread contention suite",
    "steps": 3,
    "progress": 0.6,
    "model": "claude-sonnet-4-5",
    "context": 0.42,
    "cwd": "/workspace/ledger-service",
    "cost_usd": 0.08
  }
}
```

Use version 1 and include a stable `run` for every associated message. Loom
groups by room, sender and run. A missing run falls back to the message's own
event ID, which cannot associate a separate prompt with the run. IDs start
with `$` and contain 2–255 visible ASCII characters. The extension must be a
JSON object no larger than 8192 bytes. Unknown versions and states leave the
ordinary message intact.

| Field | Wire value | Meaning |
| --- | --- | --- |
| `v` | integer `1` | Required parser version |
| `run` | string | Request event ID |
| `state` | `working`, `waiting`, `done` or `failed` | Required run state |
| `step`, `steps` | string, nonnegative integer | Activity and number of steps observed so far |
| `progress`, `context` | numbers from 0 to 1 | Completion and fraction of model context consumed |
| `model`, `cwd` | strings | Optional model and working directory. Omit private paths |
| `cost_usd` | nonnegative number | Cumulative cost in USD |
| `result` | string | Optional one-line completion or failure summary |
| `choices` | array of key and label pairs | Options for a waiting prompt |

A progress fraction never implies a step total. Loom shows a count and
percentage when supplied. Opening the status above the composer reveals
available runtime details. The sender controls these claims.

### Edit the status

Send another `m.room.message` from the same account in the same room. Target
the **original status** even on subsequent edits. Include the complete updated
content. An accepted edit without the extension clears the previous status.

```json
{
  "msgtype": "m.notice",
  "body": "* Tests passed",
  "m.relates_to": {"rel_type": "m.replace", "event_id": "$status"},
  "m.new_content": {
    "msgtype": "m.notice",
    "body": "Tests passed",
    "org.fluxchat.agent": {
      "v": 1, "run": "$user_request_event_id", "state": "done",
      "steps": 5, "progress": 1, "result": "Tests passed"
    }
  }
}
```

### Ask for a decision

```json
{
  "msgtype": "m.text",
  "body": "Run the staging tests? React ✅ to run once or ❌ to skip.",
  "org.fluxchat.agent": {
    "v": 1, "run": "$user_request_event_id", "state": "waiting",
    "choices": [
      {"key": "❌", "label": "Skip"},
      {"key": "✅", "label": "Run once"}
    ]
  }
}
```

Provide unique, nonempty keys (up to 255 UTF-16 code units) and distinct
readable single-line labels of at most 160 Unicode code points. Loom hides
the entire list if a label would change during display sanitization. Plain text must describe the decision and its consequences.
Use a fresh event for a changed decision. A waiting prompt with valid choices
takes priority until closed, even after the main status finishes.

In a writable chat with reactions enabled, an explicit tap sends an
`m.reaction` on the **prompt**. Other clients can react with the same key.

```json
{
  "m.relates_to": {
    "rel_type": "m.annotation", "event_id": "$prompt", "key": "✅"
  }
}
```

The agent must verify the room, exact target ID, authorized responding account
and exact key against a still-open prompt. Never infer approval from a label,
a quoted reply or a reaction on another event. Atomically consume at most one
answer. Deduplicate redeliveries and ignore expired or superseded requests.
Update the prompt's own state with `m.replace` when answered or expired.
A local reaction confirms a selection. Wait for the agent to report execution.


### Permission prompts

For a permission decision, add a sibling object to the waiting message.
Keep the request, exact command and impact readable in the body too.

```json
{
  "dev.petalnet.loom.prompt": {
    "v": 1, "kind": "permission", "category": "Grant access",
    "command": "npm test", "cwd": "/workspace/example",
    "save_patterns": ["bash:npm test"], "allow_feedback": true
  }
}
```

Use ✅ for once, 🔁 for always and ❌ for deny in the advertised choices.
Only offer 🔁 with explicit nonempty save patterns. Loom shows the patterns
before selection. Commands and paths must be single-line display-safe text.
The client never executes a command.

With ❌ and feedback enabled, the user may send a denial with a note instead
of reacting. This is an encrypted message replying to the prompt event,
with a readable body and the following content field.

```json
{"dev.petalnet.loom.prompt_reply":{"v":1,"decision":"reject","key":"❌","message":"Use the local suite"}}
```

Validate the sender and reply target exactly as for a reaction. Treat the note
as feedback, never as authorization. Close the prompt after either response.

### Status in the Agents list

The inbox uses local room history without opening a chat or requesting more
events from the server. It scans up to 512 recent cached events and retains
up to 32 effective status messages per room. A missing status is inconclusive.
Keep each open decision on a separate event and edit it closed. A waiting
prompt takes priority over running work. The list also uses the latest
`result` as a summary when supplied.

### Notification delivery

Loom checks the local sender mark after decryption. Working updates stay
quiet. A waiting, done or failed status can alert when the account and room
rules permit it. Distinct prompt events can alert independently. Keep using
one event for progress edits so the client can suppress repeated updates
to the same state within the session.

The server and SDK can drop notices and edits before Loom receives them.
An edit also needs a locally cached original by the same sender. Use a fresh
`m.text` for decisions and important results. Unrecognized senders keep
ordinary message behavior and their edits stay silent.

## Optional run controls

Include `dev.petalnet.loom.run` alongside the status and repeat it in each
replacement. Omission withdraws the corresponding controls. Tool details and
checklists come from the actual arrays. A bare MSC4564 step count supplies
neither a checklist nor a total. Keep each list to 64 items or fewer.
Do not send credentials, private tool output or secrets.

The focused composer offers named models and slash command completions.
Use distinct IDs and labels with at most one active model. Selecting a command
fills the draft. Hold Send and choose Delivery to steer or queue typed text.
An ordinary tap uses the normal send path. Structured sends require encryption.
Validate the responding user, room, run and advertised values on receipt.
Use `diffs` for up to 32 unified patches. Each entry needs a file name, a text
patch of at most 32,768 UTF-16 code units and a status of `added`, `modified`,
`deleted` or `renamed`. Loom displays the patch for review without applying it.
List child sessions in the parent run’s `subagents` array. Each needs a
distinct `id`, a `title` and a status of `pending`, `running`, `completed`,
`error` or `cancelled`. The sheet links only to rooms already in the contact
list. A running child may supply its own `cancel_key`. After confirmation,
Loom reacts to the **parent status event** with that exact key. Keep these
keys unique across the parent, children and choices. Omit the key when the
bridge cannot target that child independently.

Set `controls.revert_supported` on each turn that can be restored. In encrypted
chats Loom can request a staged undo or clear that undo. The request replies
to the advertised turn. Check the requesting user's authorization and the
target before touching files. Report the result back to the room. Loom
does not commit a revert or delete Matrix history.

```json
{
  "dev.petalnet.loom.run": {
    "v": 1,
    "tools": [
      { "id": "t1", "name": "Read file", "status": "completed", "detail": "RateLimiter.swift", "ms": 300 },
      { "id": "t2", "name": "Run tests", "status": "running", "detail": "128-thread contention suite" }
    ],
    "todos": [
      { "content": "Isolate race in TokenBucketLimiter", "status": "completed" },
      { "content": "Run 128-thread contention suite", "status": "in_progress" }
    ],
    "diffs": [
      { "file": "Sources/Ledger/RateLimiter.swift", "status": "modified", "additions": 14, "deletions": 6, "patch": "@@ -42,11 +42,19 @@ ..." }
    ],
    "subagents": [
      { "id": "sub_1", "title": "Explore rate limiter callers", "status": "running", "room_id": "!child:example.com", "cost_usd": 0.02 }
    ],
    "controls": {
      "cancel_key": "🛑",
      "delivery": ["steer", "queue"],
      "models": [
        { "id": "anthropic/claude-sonnet-4-5#med", "label": "Sonnet · Med" },
        { "id": "anthropic/claude-sonnet-4-5#high", "label": "Sonnet · High", "active": true }
      ],
      "commands": [
        { "name": "plan", "description": "Switch to read-only planning" },
        { "name": "compact", "description": "Compact conversation context" },
        { "name": "undo", "description": "Revert last turn" }
      ],
      "revert_supported": true
    }
  }
}
```

- **Tool statuses:** `"streaming" | "running" | "completed" | "error"` (OpenCode `ToolState`).
- **Todo statuses:** `"pending" | "in_progress" | "completed" | "cancelled"` (OpenCode `todowrite`).
- **User control commands (Loom -> Agent):** Sent as normal encrypted `m.room.message` (with plain-text fallback) carrying `dev.petalnet.loom.control`:
  - Switch model/variant: `{ "v": 1, "action": "switch_model", "run": "$user_request_event_id", "model": "anthropic/claude-sonnet-4-5#high" }`
  - Steer vs Queue message: attach `dev.petalnet.loom.delivery: "steer" | "queue"` on the user's `m.room.message`
  - Cancel active run: `m.reaction` with `cancel_key` on the active status event
  - Stage or clear a turn undo: `{ "v": 1, "action": "revert_stage" | "revert_clear", "event_id": "$target_event_id" }`

---

## Native interactive messages

These require both a trusted agent and an encrypted room where the user
enabled **Interactive widgets**. The setting defaults to off. Send a complete
plain-text fallback with each message. No HTML or scripts are evaluated.
The header and its menu list widgets in the loaded conversation.

#### Message Schema
```json
{
  "msgtype": "m.text",
  "body": "Before I set up the project:\n1. How should portrait diffs wrap?\n- Auto-dedent hunks in portrait\n- Horizontal scroll only",
  "dev.petalnet.loom.ui": {
    "v": 1,
    "id": "diff-wrap-q",
    "rev": 1,
    "base_rev": null,
    "move": false,
    "piece": "questions",
    "title": "Portrait diff preferences",
    "data": {
      "questions": [
        {
          "id": "wrap",
          "header": "Wrapping",
          "question": "How should portrait diffs wrap?",
          "multi": false,
          "options": [
            { "label": "Auto-dedent hunks in portrait", "description": "Strips shared leading spaces on phones" },
            { "label": "Horizontal scroll only", "description": "Preserves raw file indentation" }
          ]
        }
      ]
    }
  }
}
```

### Native pieces and replies

All examples below are the `data` object. Labels and IDs must be nonempty,
single-line text without invisible formatting. Keep the combined extension
payload within 49,152 UTF-8 bytes. UI events are limited to 32,768 bytes.

| Piece | Data | Reply name and value |
| --- | --- | --- |
| questions | Up to 12 questions as above, each with 2–6 options. A single single-select submits on tap. Others have a review step. | `answers` with question IDs mapped to labels, or lists for multi-select |
| choices | One question without an ID. Set `other` to true for a free-text alternative. | `choice` with a label or list |
| form | Up to 16 fields, each with an ID, label, type and optional required flag. Types are text, toggle, select, number and date. Select takes a string array in options. | `submit` with a field map. Dates use YYYY-MM-DD |
| table | `{"columns":["Team","Count"],"rows":[["A",4],["B",2]]}` with up to 12 columns and 100 rows | Local filtering and sorting |
| cards, list | `{"items":[{"id":"item1","title":"Plan","detail":"Ready","actions":[{"id":"pick","label":"Choose"}]}]}` with up to 32 items | `action` with `{"item":"item1","action":"pick"}` |
| chart | `{"kind":"line","x":"day","series":[{"key":"n"}],"rows":[{"day":"Mon","n":1},{"day":"Tue","n":4}]}` | Local inspection. Use line, bar or area with 2–256 rows and up to six numeric series |
| diagram | `{"nodes":[{"id":"a","label":"Build"},{"id":"b","label":"Test"}],"edges":[{"from":"a","to":"b"}]}` | Native directed edges, up to 32 nodes and 48 edges |

For a docked question set, put an MSC4564 `waiting` status on the same
message as the `questions` payload, with no reaction choices. Keep its
plain-text question in the body. The current request appears above the
composer on the selected route. Update the status when the request closes.

Verified devices seal form drafts, question answers, table sort order and
the last sent summary in their local Matrix store. Nothing is sent to the
agent until submission. A different sender, room, widget ID, source event,
revision, title, kind or data starts fresh. Changing devices does too.
On unverified devices these controls work without persistent storage.

### Revisions

Scope each ID by room and agent account. Start with revision 1. To preserve
history, send a new message with the same ID and piece type, `rev` increased
by one, `base_rev` equal to the previous revision, and exactly one of `data`
or `patch`. A patch is an RFC 6902 array acting on the data object, with at
most 64 operations. An invalid operation rejects the entire update.
The first message remains the home unless an update sets `move: true`.
Earlier versions are read-only. A Matrix replacement may hide the original
data on reload, so include the full current data in `m.new_content` for edits.
Use follow-up messages for patches. Supply a full snapshot when history may
be unavailable.

#### Receiving User UI Events (Loom -> Agent)
Verify the responding user, room, target, schema and current revision. Deduplicate by `eid`.

When a user submits a choice, form, question set, or widget action, Loom sends an encrypted `m.room.message` reply (`m.in_reply_to: { event_id: "$home_event_id" }`) with both a readable `body` and structured metadata:

```json
{
  "msgtype": "m.text",
  "body": "Answered Portrait diff preferences: Wrapping = Auto-dedent hunks in portrait",
  "m.relates_to": {
    "m.in_reply_to": { "event_id": "$home_event_id" }
  },
  "dev.petalnet.loom.ui_event": {
    "v": 1,
    "ui_id": "diff-wrap-q",
    "rev": 1,
    "piece": "questions",
    "name": "answers",
    "value": { "wrap": "Auto-dedent hunks in portrait" },
    "text": "Wrapping = Auto-dedent hunks in portrait",
    "eid": "evt_01J..."
  }
}
```

---

### Tagging Deliverables (`dev.petalnet.loom.artifact`)
A trusted agent can tag a message or attachment for the chat’s Generated
widgets list. The latest numbered revision of each artifact in the loaded
timeline wins, scoped by sender and room. Tags are metadata and cannot
authorize a widget or run code. Open **Agents → Gallery** to search by
agent, text or title and filter by kind. Gallery reads loaded timelines in
batches of 20 rooms. Trusted run diffs appear without a tag. Native widgets
appear when the encrypted room has interactive widgets enabled. The inspector
uses the latest valid widget revision. Actions and form replies stay in the
source chat. Gallery cannot find items that have fallen outside loaded
history. Pinning follows the artifact ID across revisions. Saving a message
from its menu records a reference to that event. Neither action stores a
copy of the message in the address book. **Ask about this** prepares a reply
in the original room and leaves sending to the user.

```json
{
  "dev.petalnet.loom.artifact": {
    "v": 1,
    "id": "morning-digest",
    "rev": 2,
    "kind": "doc",
    "title": "Morning digest",
    "tags": ["daily"]
  }
}
```
Allowed `kind` values: `"pitch" | "research" | "mock" | "piece" | "doc" | "media" | "diff"`.

## Draft extensions

The following features are proposals. Missing capabilities default to off.
See [the inline prototype findings](inline-widget-spike.md) for the current
browser isolation and Android performance limits.

### Tier 2 True Inline Custom HTML Widgets (`custom_html`)

Gated by the user's `tier2_html` trust toggle (and optional `tier2_network` toggle, both off by default and configurable in Chat Settings or per-account rules). Scoped to **small bounded interactive widgets** rendered live inline in chat (plus listed in the chat header's `[layers N]` Generated Widgets sheet and expandable to full view).

#### Packaging (Zero Backend)
1. Build a single self-contained HTML document (`<!doctype html>...`, inlined CSS + JS, no external network assumptions unless `tier2_network` is advertised).
2. Encrypt and upload it to the Matrix homeserver (`POST /_matrix/media/v3/upload`) as a standard Matrix `EncryptedFile` (`mxc://`).
3. Send an `m.room.message` with readable fallback `body` and `dev.petalnet.loom.ui`:

```json
{
  "msgtype": "m.text",
  "body": "Canary threshold tuner (interactive widget / open in Loom to adjust error rate and p95 ceilings).",
  "dev.petalnet.loom.ui": {
    "v": 1,
    "id": "canary-tuner",
    "rev": 2,
    "base_rev": 1,
    "piece": "custom_html",
    "title": "Canary threshold tuner",
    "height_hint": 260,
    "bundle": {
      "url": "mxc://mx.example.com/AbCdEf123",
      "mimetype": "text/html",
      "v": "v2",
      "key": { "kty": "oct", "alg": "A256CTR", "k": "...", "ext": true, "key_ops": ["encrypt", "decrypt"] },
      "iv": "...",
      "hashes": { "sha256": "..." }
    },
    "data": {
      "errorRateMax": 0.05,
      "p95MsMax": 300,
      "health": 0.93
    }
  }
}
```

#### Sandbox, CSP & `@layer loom-theme` Injection
An iframe sandbox and CSP alone cannot guarantee offline operation. Require
verified navigation and network isolation on each supported platform before
enabling custom HTML. Always verify the frame source, capability, method and
revision. Revoke the capability when discarding the frame.

- **Web:** `<iframe sandbox="allow-scripts" referrerpolicy="no-referrer" allow="autoplay; fullscreen; picture-in-picture">` (opaque `null` origin; no `allow-same-origin`, `allow-forms`, `allow-popups`).
- **Android:** Isolated `WebView` enforcing offline/allowlist via `shouldInterceptRequest` + blocking top-level navigation via `shouldOverrideUrlLoading`.
- **CSP (offline default):** `default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; connect-src 'none'; img-src data: blob:; frame-src 'none'; form-action 'none'; base-uri 'none'; object-src 'none'`.
- **Theme injection:** Loom injects a `<style>` block inside **`@layer loom-theme { :root { --surface: ...; --ink: ...; --primary: ...; ... } }`** right after `<!doctype html>` so dark mode never flashes white while widget CSS outside `@layer` cleanly overrides defaults.

#### MCP-Apps JSON-RPC 2.0 `postMessage` Bridge (`PROTOCOL_VERSION = "2026-01-26"`)
Loom injects `<meta name="loom-bridge" content='{"capability":"<random>","hostOrigin":"...","protocolVersion":"2026-01-26"}'>`. Every `postMessage` MUST carry `{ "jsonrpc": "2.0", "capability": "<token>", ... }`.

| Direction | Method | Purpose |
|---|---|---|
| Widget -> Loom | `ui/initialize` | Handshake; returns `{ hostContext: { theme, styles, loomTheme, visible, past }, input: { data, uiId, rev, state, outcome } }` |
| Widget -> Loom | `ui/notifications/initialized` | Signals widget is ready |
| Widget -> Loom | `ui/notifications/size-changed` | `{ height }` (clamped `24..1600px`, loop-guarded) to resize inline slot smoothly |
| Widget -> Loom | `loom/editor` | `{ top, bottom }` of focused input so Loom scrolls the chat cleanly above the mobile keyboard |
| Widget -> Loom | `loom/event` | `{ name, value, text }` -> sends encrypted Matrix reply (`dev.petalnet.loom.ui_event`) + draws Loom echo line (refused on past revisions) |
| Widget -> Loom | `loom/state` | `{ value }` -> debounced local persistence keyed by `(room_id, ui_id, sha256(bundle))` |
| Widget -> Loom | `ui/message` | `{ content: [{ type: "text", text }] }` -> prefills Loom's composer without sending |
| Widget -> Loom | `ui/open-link` | `{ url }` (`http:`/`https:` only) -> opens via Loom's link handler |
| Widget -> Loom | `loom/error` | `{ message }` -> collapses into quiet `PieceError` fallback |
| Loom -> Widget | `ui/notifications/tool-input` | `{ arguments }` -> pushes updated `data`/revision live without reloading the frame |
| Loom -> Widget | `ui/notifications/host-context-changed` | Live light/dark theme, reduced-motion, visibility, or `past` state change |
| Loom -> Widget | `loom/snapshot` | Requests `data:image/svg+xml;...` snapshot (<= 2 MB) before off-screen virtualization |

---

#### Private Capability Handshake (`#472` `dev.petalnet.loom.hello`)
Subject to [#472](https://github.com/PetalNet/loom/issues/472), the client would send an Olm-encrypted `to-device` `dev.petalnet.loom.hello` to trusted agents when opening or updating a chat's UI/sandbox settings:

```json
{
  "agent_capabilities": {
    "msc4564": true,
    "tier1": ["questions", "choices", "form", "table", "cards", "list", "chart", "diagram"],
    "tier2_html": true,
    "tier2_network": false,
    "bridge_protocol": "2026-01-26",
    "gallery": true
  }
}
```

Agents should inspect `agent_capabilities` before generating Tier 1/Tier 2 UI so they never waste tokens emitting widgets for a room or user that has them disabled (and fall back cleanly to plain Markdown when absent).

## Usage reports

Attach `dev.petalnet.loom.quota` beside a valid agent status in an encrypted
room. Include it in the effective `m.new_content` on every edit that should
keep the report. It shares the 49,152-byte extension limit. Only send account
information to rooms whose members are authorized to see it. Never include
credentials, email addresses, or raw provider account IDs.

```json
{
  "msgtype": "m.notice",
  "body": "Primary has reached its five-hour limit.",
  "org.fluxchat.agent": {"v":1,"state":"waiting","run":"$request"},
  "dev.petalnet.loom.quota": {
    "v": 1, "provider": "anthropic", "pool_id": "cl_e4a504c81618d29e",
    "label": "Claude Primary", "status": "exhausted",
    "checked_at": 1798874400000,
    "windows": [
      {"id":"5h","label":"Five hours","remaining_pct":0,
       "resets_at":1798879800000,"window_sec":18000}
    ],
    "actions": [
      {"kind":"switch_pool","key":"switch:backup","label":"Switch to Backup",
       "target_pool_id":"cl_f2d8e021427ab410","target_remaining_pct":94}
    ]
  }
}
```

Use the same opaque pool ID for agents sharing an account. The newest
reading supplies the balances. Status is `ok`, `warning`, `exhausted` or
`unknown`. Times are Unix milliseconds except for `window_sec`. A report
from before a reset cannot establish the new balance. Omit unknown data.
For actual spend use `credits` with `unit: "usd"`, numeric `spend` and
`cap` (explicit null means uncapped), optional `estimate` and `period_label`.
For a credit bucket use `unit: "credits"` and `remaining`. Optional `session`
includes `model`, `variant`, `cost_usd`, `cwd` and `context` with `used_tokens`,
`max_tokens`, `instructions_tokens` and `conversation_tokens`.

Offer an action only when the backend can execute it. For low or exhausted quota, the
switch control sends the advertised key as an encrypted annotation on
the original status event. Check the reacting user, room, current event,
current pool and outstanding choice again on the host. Expire superseded
choices and reject replays. Resolve the key from the configured allowlist.
Do not interpret a reaction as a shell command. Publish a fresh report on
success. Receipt of the reaction alone does not confirm an account switch.
