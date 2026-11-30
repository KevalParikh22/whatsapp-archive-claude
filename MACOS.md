# macOS setup guide

This guide takes you from a Mac without any of this installed to asking Claude about your WhatsApp
group messages. Everything runs on your own Mac.

When you're done:

- **OpenClaw** runs in the background, linked to your WhatsApp like WhatsApp Web.
- Every WhatsApp **group** message is saved to `~/WhatsAppArchive/messages.db`.
- OpenClaw is locked down, so it **never replies, reacts or sends anything** on WhatsApp.
- The **Claude desktop app** can read the saved messages, so you can ask things like
  "Summarize today's WhatsApp groups."

How it works and why each lockdown setting exists is covered in [README.md](README.md). This guide
is only the Mac steps. Windows users: see [WINDOWS.md](WINDOWS.md).

> **Note:** the Mac steps follow OpenClaw's macOS documentation and the tested Linux setup, which
> uses the same `setup.sh`. They haven't yet been run end to end on a real Mac. If something
> differs on yours, see [Troubleshooting](#troubleshooting).

---

## What you need

- macOS 13.5 (Ventura) or later, on Apple Silicon or Intel. That's the oldest version Node.js
  supports.
- Your Mac's login password, for installing developer tools.
- Your phone with WhatsApp, to scan a QR code once.
- A Claude account (claude.ai).
- About 20 minutes.

All commands go in **Terminal**: press ⌘ Space, type `Terminal`, press Return. Paste each command,
press Return, and wait for it to finish before the next one.

---

## Is it safe to run?

Yes for normal use, with a few things to know first. `install.sh` and `setup.sh` are plain text, so
you can read them before running them.

**What it changes** (only in your own macOS user account):

| Change | Backup / undo |
| --- | --- |
| OpenClaw settings in `~/.openclaw/openclaw.json` | Backed up as `openclaw.json.pre-wa-archive.<date>` first |
| Links the `wa-archive` plugin from `~/WhatsAppArchive/openclaw-plugin` | `openclaw plugins uninstall wa-archive` |
| Turns off "Proactive check" automations | `openclaw cron enable <id>` |
| Adds one connector entry to Claude's config, `~/Library/Application Support/Claude/claude_desktop_config.json` | Backed up as `claude_desktop_config.json.bak-<date>` first |
| Creates `~/WhatsAppArchive/messages.db` and an empty `group_names.json` | Delete them |

**What it does not do:**

- `setup.sh` doesn't use `sudo` or touch system files. Only the prerequisite installers, Homebrew
  or Apple's developer tools, ask for your password.
- It doesn't open network ports or upload your data anywhere.
- It never sends anything to WhatsApp.

**Safety nets built in:**

- `--dry-run` shows every change without making any.
- The script stops at the first error.
- Groups switch to archive mode only **after** it confirms the plugin loaded. If anything fails
  before that, groups stay mention-only.
- It's safe to run again: steps that are already done are left as they are.

**Before you run it, know that:**

- **It hasn't been run on a real Mac yet.** Start with `--dry-run`, and keep the backups until
  everything works.
- **The tool restrictions apply to your whole OpenClaw agent, not just WhatsApp.** If you also use
  OpenClaw for other things, its agent can no longer run shell commands, edit files, send
  messages or change automations anywhere. That's deliberate: it's what stops the agent from
  reconfiguring itself.
- **The gateway restarts once.** WhatsApp disconnects for a moment and reconnects.
- **The archive isn't encrypted by this project.** Turn on **FileVault** (System Settings →
  Privacy & Security → FileVault) so the disk is encrypted, and keep your Mac account
  password-protected.
- Only run it on a Mac and WhatsApp account you own, and remember that group members' messages are
  being saved.

---

## Quick install (one command)

Paste this into Terminal:

```bash
curl -fsSL https://raw.githubusercontent.com/KevalParikh22/whatsapp-archive-claude/main/install.sh | bash
```

It works through Steps 1–6 below for you:

1. Installs Git and Python if missing: with Homebrew if you have it, otherwise Apple's Command Line
   Tools.
2. Installs OpenClaw with its official installer, then runs onboarding and shows the WhatsApp QR
   code.
3. Installs the Claude desktop app with Homebrew, if Homebrew is present and Claude isn't
   installed.
4. Downloads the project to `~/WhatsAppArchive`.
5. Creates the database, applies the lockdown, installs the plugin and connects Claude.
6. Also connects Claude Code, if it's installed.

Anything already done is skipped, so it's safe to run again, for example to update.

To preview it first without changing anything:

```bash
curl -fsSL https://raw.githubusercontent.com/KevalParikh22/whatsapp-archive-claude/main/install.sh | bash -s -- --dry-run
```

If a window pops up asking to install **Command Line Tools**, click **Install**, wait for it to
finish, then run the same command again.

When it finishes, jump to [Step 7: Restart Claude](#step-7-restart-claude). Prefer to do it by hand?
Follow Steps 1–6 below instead.

---

## Step 1: Install Git and Python

**Option A: Homebrew (recommended).** If you don't have Homebrew yet, install it from
https://brew.sh:

```bash
/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
```

When it finishes, it prints "Next steps" with one or two commands that add `brew` to your shell.
Run those, then:

```bash
brew install git python
```

**Option B: Apple's Command Line Tools.** These include `git` and `python3`, without Homebrew:

```bash
xcode-select --install
```

Click **Install** in the window that appears and wait for it to finish.

Check both:

```bash
git --version
```

```bash
python3 -c "import sqlite3, sys; print(sys.version.split()[0], 'sqlite', sqlite3.sqlite_version)"
```

You should see a Python version of 3.9 or newer. SQLite is built into Python, so there's nothing
else to install. The setup script creates the database for you; you never have to configure it.

---

## Step 2: Install OpenClaw

Run OpenClaw's official installer. It installs Node.js if needed, installs OpenClaw, then starts
setup ("onboarding"):

```bash
curl -fsSL https://openclaw.ai/install.sh | bash
```

During onboarding:

1. **Install the gateway as a background service.** On a Mac it runs as a launchd service.
2. **Pick any AI model provider.** OpenClaw needs one configured, even though this setup never lets
   it answer WhatsApp messages.
3. **Select WhatsApp** when asked about channels. This installs the WhatsApp plugin.

Open a new Terminal window, then check it:

```bash
openclaw --version
```

```bash
openclaw gateway status
```

If you skipped the service during onboarding:

```bash
openclaw onboard --install-daemon
```

<details>
<summary>Using the OpenClaw menu bar app (OpenClaw.app) instead?</summary>

OpenClaw.app needs macOS 26.2 or later and runs its own gateway with the Bun runtime instead of
Node.js. The `wa-archive` plugin supports Bun, but that combination hasn't been tested yet. The
Terminal install above is the recommended route. If you use the app, its command-line tool is at
`~/.openclaw/bin/openclaw`, and `setup.sh` finds it there.

</details>

---

## Step 3: Link WhatsApp

```bash
openclaw channels login --channel whatsapp
```

A QR code appears. On your phone, open WhatsApp → **Settings** → **Linked devices** → **Link a
device**, and scan it.

Check the connection. You should see `linked, running, connected`:

```bash
openclaw channels status --probe
```

---

## Step 4: Install the Claude desktop app

With Homebrew:

```bash
brew install --cask claude
```

Or download it from https://claude.ai/download and drag Claude into Applications. Open it and sign
in.

---

## Step 5: Get this project into your home folder

```bash
git clone https://github.com/KevalParikh22/whatsapp-archive-claude.git ~/WhatsAppArchive
```

> **Keep it at `~/WhatsAppArchive`.** Don't put it in Desktop, Documents, Downloads or iCloud
> Drive. macOS privacy protection guards those folders, and Claude's connector could be blocked
> from reading the database there.

---

## Step 6: Run the setup script

First a **dry run**. It checks everything and shows what it would change, without changing
anything:

```bash
~/WhatsAppArchive/setup.sh --dry-run
```

If that ends with `Done (dry run: nothing was changed)`, run it for real:

```bash
~/WhatsAppArchive/setup.sh
```

What the script does:

1. Backs up `~/.openclaw/openclaw.json` to `openclaw.json.pre-wa-archive.<date>`.
2. Locks OpenClaw down on WhatsApp:
   - DMs off, read receipts off, reactions off, automatic replies off.
   - Shell, automation, sending and file-writing tools denied for the agent.
   - Groups stay mention-only for now.
3. Installs the `wa-archive` plugin from `~/WhatsAppArchive/openclaw-plugin`.
4. Turns off any "Proactive check" automation, which could otherwise message you.
5. Restarts the gateway and **checks that the plugin loaded**. Only then does it switch groups to
   archive mode, where every message is saved and the agent never runs. If the plugin didn't load,
   the script stops and groups stay mention-only.
6. Creates the database, `~/WhatsAppArchive/messages.db`.
7. Adds the `whatsapp-archive` connector to Claude's config, after a backup.

---

## Step 7: Restart Claude

Closing the window isn't enough. With Claude in front, press **⌘ Q** (or choose Claude → Quit
Claude), then open it again.

To check the connector loaded, open **Claude → Settings → Developer**. `whatsapp-archive` should
show as running. You can also start a new chat and open the tools menu (the **+** or slider icon in
the message box).

---

## Step 8: Test it end to end

1. **Send a message** in any WhatsApp group, from your phone or ask someone. Wait a minute.

2. **Check it was saved:**

   ```bash
   python3 ~/WhatsAppArchive/archive_db.py status
   ```

   It shows how many messages each group has. The count should go up with each new group message,
   and "Outbound sends blocked" should stay at 0.

3. **Ask Claude** in a new chat:
   - "Which WhatsApp groups do you have access to?"
   - "Show me today's WhatsApp messages."
   - "Summarize today's WhatsApp groups with key topics, decisions and action items."

   The first time, Claude asks for permission to use the tool. Choose **Always allow**.

4. **Confirm nothing was sent.** No reply, reaction or blue tick should appear in the group.

---

## Optional: use it in Claude Code (terminal)

`setup.sh` only connects the Claude **desktop app**. The quick installer also connects Claude Code
if it's installed. To do it by hand:

1. Install Claude Code if you don't have it, then open a new Terminal window:

   ```bash
   curl -fsSL https://claude.ai/install.sh | bash
   ```

2. Add the connector. `--scope user` makes it available in every folder:

   ```bash
   claude mcp add --scope user whatsapp-archive -- python3 -I ~/WhatsAppArchive/whatsapp_mcp.py
   ```

   If you installed Python with Homebrew, use its path so Claude Code uses the same Python:
   replace `python3` with `"$(brew --prefix)/bin/python3"`.

3. Check it. `whatsapp-archive` should show **Connected**:

   ```bash
   claude mcp list
   ```

4. Start `claude` and ask, for example, "Summarize today's WhatsApp groups." Inside Claude Code,
   `/mcp` shows the connector and its tools.

To remove it later:

```bash
claude mcp remove whatsapp-archive --scope user
```

---

## Keep your Mac awake

WhatsApp messages only reach OpenClaw while your Mac is awake and online. Messages sent while it
sleeps are delivered when it wakes up, but a Mac that's asleep or offline for a long time can be
logged out of WhatsApp Linked devices. If that happens, run Step 3 again.

To stop a desktop Mac sleeping, go to **System Settings → Energy**. On a laptop, go to **Battery →
Options**, plugged in. Turn on **Prevent automatic sleeping when the display is off**. The exact
wording varies by macOS version.

---

## Everyday use

Ask Claude in any chat:

- "Summarize today's WhatsApp groups."
- "What did the Project Team group discuss yesterday?"
- "Search WhatsApp for 'invoice' in the last 7 days."
- "Any new WhatsApp messages since 2 pm?"

More prompts and tips are in [README.md → Using it in Claude](README.md#using-it-in-claude).

### Give groups readable names

Groups show as IDs like `120363...@g.us` until you name them. Ask Claude "list my WhatsApp groups"
to see the IDs. Then edit the names file in TextEdit:

```bash
open -e ~/WhatsAppArchive/group_names.json
```

Use the format from `group_names.example.json`, for example
`{ "120363000000000000@g.us": "Project Team" }`. Save, and Claude uses the new names right away.

---

## Troubleshooting

| Problem | Fix |
| --- | --- |
| `command not found: brew` after installing Homebrew | Run the "Next steps" commands Homebrew printed, or open a new Terminal window. On Apple Silicon, Homebrew lives in `/opt/homebrew/bin`. |
| `command not found: openclaw` | Open a new Terminal window. If you use OpenClaw.app, try `~/.openclaw/bin/openclaw --version`. |
| `python3` asks to install developer tools | That's Apple's placeholder. Click **Install** (Step 1, Option B), or run `brew install python`. |
| Gateway not running | `openclaw gateway status`, then `openclaw gateway install`. `launchctl list \| grep -i openclaw` shows whether the launchd service exists. |
| WhatsApp not connected | `openclaw channels status --probe`. If it isn't linked, run `openclaw channels login --channel whatsapp` again. |
| Setup says the plugin didn't load | `openclaw plugins inspect wa-archive --runtime --json` should list `before_dispatch`, `message_received` and `message_sending`. Fix the reported error, then re-run `setup.sh`. |
| No messages saved | Check the Mac didn't sleep (see [Keep your Mac awake](#keep-your-mac-awake)) and run `openclaw channels status --probe`. Right after a gateway restart, WhatsApp can take a few minutes. Only **group** messages are saved, not DMs. |
| Claude doesn't show `whatsapp-archive` | Quit Claude with ⌘ Q and reopen it. Check that `~/Library/Application Support/Claude/claude_desktop_config.json` has a `whatsapp-archive` entry. |
| Connector shows an error | Read the logs in `~/Library/Logs/Claude/` (`mcp.log` and `mcp-server-whatsapp-archive.log`). |
| "Operation not permitted" errors | The folder is probably in Desktop, Documents, Downloads or iCloud Drive. Move it to `~/WhatsAppArchive` and re-run `setup.sh`. |

---

## Updating

Run the quick installer again; it pulls the latest code and re-applies the setup. Or by hand:

```bash
cd ~/WhatsAppArchive && git pull
```

```bash
openclaw plugins reload wa-archive
```

Then quit (⌘ Q) and reopen Claude if `whatsapp_mcp.py` changed.

## Undo / uninstall

1. **Set groups back to mention-only** first, so the agent can't start reading groups once the
   plugin is gone:

   ```bash
   openclaw config set 'channels.whatsapp.groups["*"].requireMention' true --strict-json
   ```

2. Remove the plugin and restart the gateway:

   ```bash
   openclaw plugins uninstall wa-archive
   ```

   ```bash
   openclaw gateway restart
   ```

3. Remove the `"whatsapp-archive"` entry from Claude's config, then quit (⌘ Q) and reopen Claude:

   ```bash
   open -e "$HOME/Library/Application Support/Claude/claude_desktop_config.json"
   ```

4. If you added it to Claude Code, remove it there too:

   ```bash
   claude mcp remove whatsapp-archive --scope user
   ```

5. Optional: delete `~/WhatsAppArchive`. This **permanently deletes the saved messages**.

Your previous OpenClaw config is saved as `~/.openclaw/openclaw.json.pre-wa-archive.*`.
