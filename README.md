# WhatsApp Archive for Claude

Read-only WhatsApp group archive. OpenClaw listens to your WhatsApp groups and saves every
message to a local SQLite database. Claude reads that database through a small connector, so
you can ask Claude "summarize today's WhatsApp groups" at any time.

Nothing is ever sent to WhatsApp: no replies, no reactions, no read receipts.

Works on **Linux and macOS**. **Windows users: follow [WINDOWS.md](WINDOWS.md)** (PowerShell setup script included). Tested on Linux with OpenClaw 2026.11.10, Python 3.14 and the
Claude desktop app. The macOS steps in `setup.sh` haven't been tested on a Mac yet; reports welcome.

**Privacy:** your messages never leave your machine except when you ask Claude about them. The
archive (`messages.db`), any summaries and `group_names.json` are git-ignored and never part of
this repository.

---

## How it works

```
WhatsApp groups
      │
      ▼
OpenClaw gateway (linked WhatsApp account)
      │
      ├─ wa-archive plugin (openclaw-plugin/index.js)
      │    • before_dispatch  → saves the message, then marks it "handled",
      │                         so the AI agent never runs on WhatsApp messages
      │    • message_received → adds the sender's name to the saved message
      │    • message_sending  → cancels ANY outbound WhatsApp send and logs the attempt
      │
      ▼
~/WhatsAppArchive/messages.db   (table wa_messages)
      │
      ▼
whatsapp_mcp.py  (read-only MCP connector, started by the Claude app)
      │   tools: list_groups · get_messages · search_messages
      ▼
Claude desktop app (Chat tab, and Claude Code sessions)
```

1. **Capture.** OpenClaw's WhatsApp channel receives every group message. Groups are set to
   `requireMention: false` only so that every message reaches the plugin.
2. **Store and block.** The plugin writes the message to `messages.db` and claims it, so OpenClaw's
   agent never runs. A second hook cancels anything that tries to send to WhatsApp, as a backstop.
3. **Read.** When you ask Claude about WhatsApp, the app starts `whatsapp_mcp.py`. It opens the
   database read-only and returns the messages. Claude then summarizes or answers.

### What was locked down, and why

| Setting | Why |
| --- | --- |
| `tools.deny`: `group:runtime`, `group:automation`, `group:messaging`, `group:sessions`, `group:nodes`, `group:ui`, `write`, `edit`, `apply_patch` | Denying only the `message` tool wasn't enough. The agent could run shell commands (`exec`) and edit its own automations and config. That actually happened during setup. |
| "Proactive check" automation disabled | It ran every 30 minutes and announced results to the owner, so it could message you on WhatsApp. |
| `dmPolicy: disabled`, `sendReadReceipts: false`, `reactionLevel: off`, `actions.*: false`, `ackReactionScope: off`, `visibleReplies: message_tool` | No DMs, no blue ticks, no reactions, no automatic replies. |
| Plugin `before_dispatch` claim | With mention-only groups, @mentions and replies to your own messages still triggered the agent. Now nothing does. |
| Plugin `message_sending` cancel | Final guard: any WhatsApp send from any source is cancelled and recorded in `wa_outbound_blocked`. |

---

## Files

| Path | What it is |
| --- | --- |
| `openclaw-plugin/` | The `wa-archive` OpenClaw plugin (`index.js`, `openclaw.plugin.json`, `package.json`). Installed linked, so edits take effect after `openclaw plugins reload wa-archive`. |
| `whatsapp_mcp.py` | Read-only MCP connector for Claude. Python standard library only. |
| `messages.db` | The archive (SQLite, WAL mode). Created by the plugin on the first message. |
| `group_names.json` | Optional readable names for groups, created by `setup.sh` (git-ignored). Format: see `group_names.example.json`. Use `list_groups` in Claude to find each group's JID. |
| `setup.sh` | One-command setup for Linux and macOS. |
| `setup.ps1`, `WINDOWS.md` | Windows setup script and step-by-step guide. |
| `summarize_today.py` | Optional manual one-off: writes `summaries/YYYY-MM-DD.md` using the `claude` CLI. Not scheduled. |

### Database

```sql
wa_messages(id, message_key UNIQUE, ts_ms, date_local, chat_jid, group_name,
            sender_id, sender_name, body, media_json, source, captured_at_ms)
wa_outbound_blocked(id, blocked_at, to_target, session_key, content)
```

`date_local` is the message's own date in local time. `wa_outbound_blocked` should stay empty. Any
row in it means something tried to send to WhatsApp and was stopped.

---

## Set up on another machine

### 1. Prerequisites

| What | Why |
| --- | --- |
| Git and Python 3.9+ | Clone the repo; run the connector and `setup.sh` |
| Node.js 24+ | Runs OpenClaw. The OpenClaw installer adds it if missing. |
| OpenClaw + its WhatsApp plugin | Receives the WhatsApp messages |
| Claude desktop app | Where you ask about your messages |
| Claude Code CLI (optional) | Only for `summarize_today.py` |

**SQLite needs no install.** Python's `sqlite3` module is built in, and the plugin uses Node's
built-in `node:sqlite`. You don't need the `sqlite3` command-line tool.

#### a. Git and Python

macOS. Installs Apple's Command Line Tools, which include `git` and `python3`. Or install both
with Homebrew: `brew install git python`.

```bash
xcode-select --install
```

Ubuntu / Debian:

```bash
sudo apt update && sudo apt install -y git python3
```

Check that Python's SQLite works. It should print a version like `3.45.1`:

```bash
python3 -c "import sqlite3; print(sqlite3.sqlite_version)"
```

#### b. OpenClaw

The official installer works on macOS and Linux. It installs Node if needed, installs OpenClaw,
and starts onboarding:

```bash
curl -fsSL https://openclaw.ai/install.sh | bash
```

During onboarding:

- Install the gateway as a background service. If you skipped it, run
  `openclaw onboard --install-daemon`.
- Pick any AI model provider. OpenClaw needs one configured, even though this setup never lets the
  agent answer WhatsApp messages.
- Select **WhatsApp** when asked about channels. This installs the WhatsApp plugin.

Already manage Node yourself? You can install with npm instead. On npm 11.15 or older, leave out
`--allow-scripts=openclaw`.

```bash
npm install -g openclaw@latest --allow-scripts=openclaw
```

```bash
openclaw onboard --install-daemon
```

More options: https://docs.openclaw.ai/install

#### c. Link WhatsApp

Run this, then on your phone open WhatsApp → Settings → **Linked devices** → **Link a device** and
scan the QR code:

```bash
openclaw channels login --channel whatsapp
```

If the WhatsApp plugin wasn't installed during onboarding, the login command offers to install it.
You can also install it yourself with `openclaw plugins install @openclaw/whatsapp`.

Confirm the connection. Look for `linked, running, connected`:

```bash
openclaw channels status --probe
```

#### d. Claude

- **Claude desktop app** for macOS or Windows: https://claude.ai/download. Sign in with your Claude
  account.
- **Claude Code CLI** (optional, only for `summarize_today.py`):

```bash
curl -fsSL https://claude.ai/install.sh | bash
```

### 2. Get the code into `~/WhatsAppArchive`

The plugin and connector both read `~/WhatsAppArchive/messages.db`, so the folder must live there:

```bash
git clone https://github.com/KevalParikh22/whatsapp-archive-claude.git ~/WhatsAppArchive
```

Moving to a new machine and want your old messages? Copy `messages.db` (and `group_names.json`)
across as well.

### 3. Run the setup

```bash
~/WhatsAppArchive/setup.sh --dry-run
```

```bash
~/WhatsAppArchive/setup.sh
```

The dry run validates every OpenClaw setting and changes nothing. The real run does the following:

1. Backs up `~/.openclaw/openclaw.json` to `openclaw.json.pre-wa-archive.<timestamp>`.
2. Applies the lockdown settings. Groups stay mention-only for now.
3. Installs and enables the `wa-archive` plugin, linked from `openclaw-plugin/`.
4. Disables any enabled "Proactive check" automations.
5. Restarts the gateway and checks that the plugin loaded with its hooks. Only then does it switch
   groups to `requireMention: false`. If the plugin fails to load, it stops and leaves groups
   mention-only.
6. Adds `whatsapp-archive` to the Claude desktop config, after a backup:
   - Linux: `~/.config/Claude/claude_desktop_config.json`
   - macOS: `~/Library/Application Support/Claude/claude_desktop_config.json`

### 4. Restart the Claude app and test

1. Fully quit and reopen the Claude desktop app.
2. Send a message in any WhatsApp group.
3. In a new Claude chat, ask "Which WhatsApp groups do you have access to?" Allow the tool when
   asked; **Always allow** saves you the prompt next time.

To configure it by hand instead, copy the settings shown in `setup.sh` and add this to the Claude
desktop config:

```json
{ "mcpServers": { "whatsapp-archive": { "command": "/usr/bin/python3",
  "args": ["-I", "/home/<you>/WhatsAppArchive/whatsapp_mcp.py"] } } }
```

---

## Daily use

Ask in any Claude chat:

- "Summarize today's WhatsApp groups with key topics, decisions and action items."
- "What did the Project Team group discuss yesterday?"
- "Search WhatsApp for 'invoice' in the last 7 days."
- "Any new WhatsApp messages since 14:00?"

## Checks and troubleshooting

| Question | Command |
| --- | --- |
| Is WhatsApp connected? | `openclaw channels status --probe` (look for `linked, running, connected`) |
| Is the plugin loaded? | `openclaw plugins inspect wa-archive --runtime --json` (expect `before_dispatch`, `message_received`, `message_sending`) |
| How many messages are saved? | `python3 -c "import sqlite3;print(sqlite3.connect('$HOME/WhatsAppArchive/messages.db').execute('select count(*) from wa_messages').fetchone())"` |
| Did the agent run on a message? | In the gateway log, a handled message shows `cause=completed:before_dispatch_handled`. Logs are in `~/.openclaw/logs/`. |
| Connector errors in the Claude app | Linux: `~/.config/Claude/logs/`; macOS: `~/Library/Logs/Claude/`. Look at `mcp.log` and `mcp-server-whatsapp-archive.log`. |

Notes:

- Messages sent before the plugin was installed weren't saved. OpenClaw doesn't keep message text.
- After a gateway restart, WhatsApp can take a few minutes to deliver new messages to the linked device.
- If the plugin is disabled while groups are `requireMention: false`, OpenClaw's agent would read
  group messages again. The tool denials still stop it from sending, but don't leave it that way.
  Set `requireMention` back to `true` first.

## Undo

Set groups back to mention-only first:

```bash
openclaw config set 'channels.whatsapp.groups["*"].requireMention' true --strict-json
```

Then remove the plugin and restart the gateway:

```bash
openclaw plugins uninstall wa-archive
```

```bash
openclaw gateway restart
```

Finally, remove the `whatsapp-archive` entry from the Claude desktop config. Your previous OpenClaw
config is saved as `~/.openclaw/openclaw.json.pre-wa-archive*`.

## License

MIT. See [LICENSE](LICENSE).
