# Windows setup guide

This guide takes you from a fresh Windows 10 or 11 PC to asking Claude about your WhatsApp group
messages. Everything runs on your own PC.

When you're done:

- **OpenClaw** runs in the background, linked to your WhatsApp like WhatsApp Web.
- Every WhatsApp **group** message is saved to `C:\Users\<you>\WhatsAppArchive\messages.db`.
- OpenClaw is locked down, so it **never replies, reacts or sends anything** on WhatsApp.
- The **Claude desktop app** can read the saved messages, so you can ask things like
  "Summarize today's WhatsApp groups."

How it works and why each lockdown setting exists is covered in [README.md](README.md). This guide
is only the Windows steps.

> **Note:** these steps were written from OpenClaw's Windows documentation and the tested
> Linux setup. They haven't yet been run end to end on a Windows PC. If something differs on
> your machine, see [Troubleshooting](#troubleshooting).

---

## What you need

- Windows 10 (version 1809 or later) or Windows 11, with permission to install apps.
- Your phone with WhatsApp, to scan a QR code once.
- A Claude account (claude.ai).
- **Developer Mode** switched on. It's a Windows setting that lets OpenClaw create the symbolic link
  it needs to load the plugin. [Step 0](#step-0-turn-on-developer-mode) shows how.
- About 20 minutes.

All commands go in **PowerShell**. Open it with: Start menu → type `PowerShell` → **Windows
PowerShell**. You don't need "Run as administrator" unless a step says so. Paste each command,
press Enter, and wait for it to finish before the next one.

---

## Is it safe to run?

Yes for normal use, with a few things to know first. `setup.ps1` is plain text, so you can open it
in Notepad and read it before running it.

**What it changes** (only in your own Windows user account):

| Change | Backup / undo |
| --- | --- |
| OpenClaw settings in `C:\Users\<you>\.openclaw\openclaw.json` | Backed up as `openclaw.json.pre-wa-archive.<date>` first |
| Links the `wa-archive` plugin from your `WhatsAppArchive` folder | `openclaw plugins uninstall wa-archive` |
| Turns off "Proactive check" automations | `openclaw cron enable <id>` |
| Adds one connector entry to Claude's config | Backed up as `claude_desktop_config.json.bak-<date>` first |
| Creates an empty `group_names.json` | Delete it |

**What it does not do:**

- The scripts don't need administrator rights. Switching on Developer Mode may ask for an admin password once.
- It doesn't install software or touch system files.
- It doesn't change your PC's execution policy; `-Bypass` applies to that one run only.
- It doesn't open network ports or upload your data anywhere.
- It never sends anything to WhatsApp.

**Safety nets built in:**

- `-DryRun` shows every change without making any.
- The script stops at the first error.
- Groups switch to archive mode only **after** it confirms the plugin loaded. If anything fails
  before that, groups stay mention-only.
- It's safe to run again: steps that are already done are left as they are.

**Before you run it, know that:**

- **It hasn't been run on a real Windows PC yet.** It passed PowerShell's parser, a full dry run
  and config tests using PowerShell 7 on Linux. Start with `-DryRun`, and keep the backups until
  everything works.
- **The tool restrictions apply to your whole OpenClaw agent, not just WhatsApp.** If you also use
  OpenClaw for other things, its agent can no longer run shell commands, edit files, send
  messages or change automations anywhere. That's deliberate: it's what stops the agent from
  reconfiguring itself.
- **It needs Windows Developer Mode on.** Developer Mode lets programs you run create symbolic links
  without administrator rights, which OpenClaw needs to load plugins from a folder. It also allows
  installing apps from outside the Microsoft Store. Leave it on: if it's switched off later, the
  plugin stops loading the next time the gateway restarts.
- **The gateway restarts once.** WhatsApp disconnects for a moment and reconnects. New messages
  can take a few minutes to arrive afterwards.
- **The archive isn't encrypted.** `messages.db` is a normal file in your user folder. Anyone who
  can sign in to your Windows account can read it, so keep your account password-protected.
- Only run it on a PC and WhatsApp account you own, and remember that group members' messages are
  being saved.

---

## Quick install (one command)

**First, turn on Developer Mode** ([Step 0](#step-0-turn-on-developer-mode)), then open a **new**
PowerShell window. Without it, the install stops at step 6 with a "symbolic links" message; it
changes nothing before stopping.

Then paste:

```powershell
iwr -useb https://raw.githubusercontent.com/KevalParikh22/whatsapp-archive-claude/main/install.ps1 | iex
```

It works through Steps 1–6 below for you:

1. Installs whatever is missing with `winget`: Git, Python, OpenClaw (with Node.js) and the Claude
   desktop app. Accept winget's license prompts when asked.
2. Runs OpenClaw onboarding and shows the WhatsApp QR code to scan.
3. Downloads the project to `C:\Users\<you>\WhatsAppArchive`.
4. Creates the database, applies the lockdown, installs the plugin and connects Claude.
5. Also connects Claude Code, if it's installed.

Anything already done is skipped, so it's safe to run again, for example to update. The installer
itself doesn't need administrator rights (switching on Developer Mode may ask for an admin password
once). It never closes your PowerShell window, even on errors.

To preview it first without changing anything:

```powershell
$env:WA_DRY_RUN = '1'; iwr -useb https://raw.githubusercontent.com/KevalParikh22/whatsapp-archive-claude/main/install.ps1 | iex
```

```powershell
Remove-Item Env:WA_DRY_RUN
```

If it stops and says to open a new PowerShell window, that's normal after installing Git or Python.
Open a new window and run the same command again.

When it finishes, jump to [Step 7: Restart Claude](#step-7-restart-claude). Prefer to do it by hand?
Follow Steps 1–6 below instead.

---

## Step 0: Turn on Developer Mode

OpenClaw creates a *symbolic link* every time it loads a plugin from a folder. Windows only allows
that for normal accounts when **Developer Mode** is on. Without it, plugin loading fails with
`EPERM: operation not permitted, symlink`.

1. Open the setting directly:

   ```powershell
   start ms-settings:developers
   ```

   Or: Settings → search for "developer" → **For developers**.
2. Switch **Developer Mode** **On** and confirm. Windows may ask for an administrator password.
3. **Close PowerShell and open a new window.** Windows that were already open keep the old
   permissions.

On a company PC where this is locked, ask IT to turn on Developer Mode, or to give your account the
**Create symbolic links** right.

---

## Step 1: Install Git and Python

`winget` comes with Windows 10/11:

```powershell
winget install -e --id Git.Git
```

```powershell
winget install -e --id Python.Python.3.12
```

**Close PowerShell and open a new window** so it picks up the new programs. Then check both:

```powershell
git --version
```

```powershell
py -3 -c "import sqlite3, sys; print(sys.version.split()[0], 'sqlite', sqlite3.sqlite_version)"
```

You should see something like `3.12.8 sqlite 3.45.3`. SQLite is built into Python, so there's
nothing else to install. The setup script creates the database for you; you never have to configure
it.

<details>
<summary>No winget, or <code>python</code> opens the Microsoft Store?</summary>

- Install Python from https://www.python.org/downloads/windows/. On the first installer screen,
  tick **"Add python.exe to PATH"**.
- Install Git from https://git-scm.com/download/win and keep the default options.
- If typing `python` opens the Microsoft Store, go to Settings → Apps → Advanced app settings →
  **App execution aliases** and turn off `python.exe` and `python3.exe`. The setup script uses
  the real Python either way.

</details>

---

## Step 2: Install OpenClaw

Run OpenClaw's official Windows installer. It installs Node.js if needed, installs OpenClaw, then
starts setup ("onboarding"):

```powershell
iwr -useb https://openclaw.ai/install.ps1 | iex
```

During onboarding:

1. **Install the gateway as a service.** It runs in the background as a Windows Scheduled Task.
2. **Pick any AI model provider.** OpenClaw needs one configured, even though this setup never lets
   it answer WhatsApp messages.
3. **Select WhatsApp** when asked about channels. This installs the WhatsApp plugin.

Close PowerShell, open a new window, and check it:

```powershell
openclaw --version
```

```powershell
openclaw gateway status
```

If you skipped the service during onboarding, install it now:

```powershell
openclaw gateway install
```

If PowerShell says **"running scripts is disabled on this system"** when you type `openclaw`, its
execution policy is blocking npm's `openclaw.ps1` wrapper. The installer isn't affected, because it
calls `openclaw.cmd` directly. To type `openclaw` yourself, either allow local scripts for your
account (one time):

```powershell
Set-ExecutionPolicy -Scope CurrentUser -ExecutionPolicy RemoteSigned
```

or type `openclaw.cmd` instead of `openclaw`, which the policy doesn't block:

```powershell
openclaw.cmd --version
```

---

## Step 3: Link WhatsApp

```powershell
openclaw channels login --channel whatsapp
```

A QR code appears. On your phone, open WhatsApp → **Settings** → **Linked devices** → **Link a
device**, and scan it.

Check the connection. You should see `linked, running, connected`:

```powershell
openclaw channels status --probe
```

---

## Step 4: Install the Claude desktop app

Download Claude for Windows from https://claude.ai/download, install it and sign in.

---

## Step 5: Get this project into your user folder

The folder **must** be `C:\Users\<you>\WhatsAppArchive`, because the plugin and the connector both
use that path:

```powershell
git clone https://github.com/KevalParikh22/whatsapp-archive-claude.git "$HOME\WhatsAppArchive"
```

<details>
<summary>Downloaded the ZIP from GitHub instead?</summary>

1. Extract it, rename the extracted folder to `WhatsAppArchive`, and move it into `C:\Users\<you>\`.
2. Unblock the files, because Windows marks downloaded scripts as untrusted:

```powershell
Get-ChildItem -Recurse "$HOME\WhatsAppArchive" | Unblock-File
```

</details>

---

## Step 6: Run the setup script

First a **dry run**. It checks everything and shows what it would change, without changing
anything:

```powershell
powershell -ExecutionPolicy Bypass -File "$HOME\WhatsAppArchive\setup.ps1" -DryRun
```

If that ends with `Done (dry run: nothing was changed)`, run it for real:

```powershell
powershell -ExecutionPolicy Bypass -File "$HOME\WhatsAppArchive\setup.ps1"
```

`-ExecutionPolicy Bypass` applies to this one run only. It doesn't change your PC's settings.

What the script does:

1. Backs up `C:\Users\<you>\.openclaw\openclaw.json` to `openclaw.json.pre-wa-archive.<date>`.
2. Locks OpenClaw down on WhatsApp:
   - DMs off, read receipts off, reactions off, automatic replies off.
   - Shell, automation, sending and file-writing tools denied for the agent.
   - Groups stay mention-only for now.
3. Installs the `wa-archive` plugin from `WhatsAppArchive\openclaw-plugin`.
4. Turns off any "Proactive check" automation, which could otherwise message you.
5. Restarts the gateway and **checks that the plugin loaded**. Only then does it switch groups to
   archive mode, where every message is saved and the agent never runs. If the plugin didn't load,
   the script stops and groups stay mention-only.
6. Adds the `whatsapp-archive` connector to Claude's config, after a backup:
   - `%APPDATA%\Claude\claude_desktop_config.json`
   - also the Microsoft Store copy of that file, if one exists

---

## Step 7: Restart Claude

Closing the window isn't enough. **Quit** Claude from the system tray: right-click the Claude
icon near the clock → **Quit**. Then open it again.

To check the connector loaded, open **Settings → Developer** in Claude. `whatsapp-archive` should
show as running. You can also start a new chat and open the tools menu (the **+** or slider icon
in the message box).

---

## Step 8: Test it end to end

1. **Send a message** in any WhatsApp group, from your phone or ask someone. Wait a minute.

2. **Check it was saved:**

   ```powershell
   py -3 "$HOME\WhatsAppArchive\archive_db.py" status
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

`setup.ps1` only connects the Claude **desktop app**. To ask about your messages from
**Claude Code** in PowerShell too, register the same connector once for your Windows user.

1. Install Claude Code if you don't have it, then open a new PowerShell window:

   ```powershell
   irm https://claude.ai/install.ps1 | iex
   ```

2. Add the connector. `--scope user` makes it available in every folder:

   ```powershell
   claude mcp add --scope user whatsapp-archive '--' py -3 -I "$HOME\WhatsAppArchive\whatsapp_mcp.py"
   ```

   `'--'` is quoted on purpose: older Windows PowerShell can swallow a bare `--` before it reaches
   `claude`. Everything after it is the command that starts the connector.

   If `py` isn't available (Python installed without the launcher), use the full path to
   `python.exe` instead:

   ```powershell
   $py = (Get-Command python.exe).Source
   claude mcp add --scope user whatsapp-archive '--' $py -I "$HOME\WhatsAppArchive\whatsapp_mcp.py"
   ```

3. Check it. `whatsapp-archive` should show **Connected**:

   ```powershell
   claude mcp list
   ```

4. Start `claude` and ask, for example, "Summarize today's WhatsApp groups." Approve the tool when
   asked. Inside Claude Code, `/mcp` shows the connector and its tools.

To remove it later:

```powershell
claude mcp remove whatsapp-archive --scope user
```

---

## Everyday use

Ask Claude in any chat:

- "Summarize today's WhatsApp groups."
- "What did the Project Team group discuss yesterday?"
- "Search WhatsApp for 'invoice' in the last 7 days."
- "Any new WhatsApp messages since 2 pm?"

### Give groups readable names

Groups show as IDs like `120363...@g.us` until you name them. Ask Claude "list my WhatsApp groups"
to see the IDs. Then edit the names file:

```powershell
notepad "$HOME\WhatsAppArchive\group_names.json"
```

Use the format from `group_names.example.json`, for example
`{ "120363000000000000@g.us": "Project Team" }`. Save, and Claude uses the new names right away.

---

## Troubleshooting

| Problem | Fix |
| --- | --- |
| `openclaw` is not recognized | Open a new PowerShell window. Still missing? Run it by full path: `& "$env:APPDATA\npm\openclaw.cmd" --version`. |
| "running scripts is disabled" | Run `Set-ExecutionPolicy -Scope CurrentUser -ExecutionPolicy RemoteSigned` once, or type `openclaw.cmd` instead of `openclaw` (Step 2). Always run `setup.ps1` with `-ExecutionPolicy Bypass` as shown. |
| `python` opens the Microsoft Store | Turn off the App execution aliases (Step 1), or use `py -3`. |
| Gateway not running | `openclaw gateway status --json`, then `openclaw gateway install`. In Task Scheduler, check that **OpenClaw Gateway** is enabled. |
| WhatsApp not connected | `openclaw channels status --probe`. If it isn't linked, run `openclaw channels login --channel whatsapp` again. |
| Setup says the plugin didn't load | `openclaw plugins inspect wa-archive --runtime --json` should list `before_dispatch`, `message_received` and `message_sending`. Fix the reported error, then re-run `setup.ps1`. |
| No messages saved | Right after a gateway restart, WhatsApp can take a few minutes to deliver to linked devices. Check `openclaw channels status --probe`. Only **group** messages are saved, not DMs. |
| Claude doesn't show `whatsapp-archive` | Quit Claude from the tray and reopen it. Check `%APPDATA%\Claude\claude_desktop_config.json` has a `whatsapp-archive` entry. If Claude came from the Microsoft Store, check the copy under `%LOCALAPPDATA%\Packages\<Claude package>\LocalCache\Roaming\Claude\` too. |
| Connector shows an error | Read the logs in `%APPDATA%\Claude\logs\` (`mcp.log` and `mcp-server-whatsapp-archive.log`). |
| Antivirus blocks something | Allow `node.exe` (OpenClaw) and `python.exe` (the connector). Both only read and write files in your user folder. |
| Step 4 says Claude is installed, but Claude isn't connected | That's expected: step 4 only checks that the app is installed. The connection to your messages is added in **step 6**, so if step 6 failed, fix that and run the installer again. |
| `EPERM: operation not permitted, symlink ...` while installing the plugin | See [the section below](#eperm-operation-not-permitted-symlink-during-plugin-install). |

### "EPERM: operation not permitted, symlink" during plugin install

**What it means.** Each time OpenClaw loads a plugin from a folder, it creates a symbolic link
(`node_modules\openclaw`) inside `C:\Users\<you>\.openclaw\tmp`. Windows blocks that for normal
accounts unless **Developer Mode** is on. This happens inside OpenClaw before the plugin's own code
runs, so it isn't a problem with the plugin files.

`setup.ps1` now tests this before changing anything. If links are blocked, it stops with this advice.
Groups stay mention-only, so OpenClaw isn't reading or archiving them.

**1. Turn on Developer Mode.** This was the fix on a real Windows PC.

1. Run `start ms-settings:developers` and switch **Developer Mode** **On**. See
   [Step 0](#step-0-turn-on-developer-mode).
2. **Close PowerShell and open a new window.** Already-open windows keep the old permissions.
3. Restart the gateway so it picks up the change too:

   ```powershell
   openclaw gateway restart
   ```

4. Run the installer again. It skips everything already done:

   ```powershell
   iwr -useb https://raw.githubusercontent.com/KevalParikh22/whatsapp-archive-claude/main/install.ps1 | iex
   ```

**2. Company PC with Developer Mode locked.** Ask IT to turn it on, or to give your account the
**Create symbolic links** right: Local Security Policy → User Rights Assignment → *Create symbolic
links*.

**3. Still EPERM with Developer Mode on?** Then something else is blocking it:

- **Security software.** Go to Windows Security → Virus & threat protection → Ransomware protection
  → **Controlled folder access**, and allow `node.exe` (its path is shown by
  `(Get-Command node).Source`). On a company PC, ask IT.
- **The gateway's background task (last resort).** The gateway runs as a Scheduled Task with a
  restricted logon. To test whether that's the cause:
  1. Run `openclaw gateway stop`, then `openclaw gateway run`, and leave that window open.
  2. In a **new** window, run `openclaw plugins reload wa-archive`.

  If that works, open Task Scheduler, find **OpenClaw Gateway**, and go to Properties → General →
  **Run only when user is logged on** → OK. Then right-click it → End, then Run.

---

## Updating

```powershell
cd "$HOME\WhatsAppArchive"; git pull
```

```powershell
openclaw plugins reload wa-archive
```

Then quit and reopen Claude if `whatsapp_mcp.py` changed.

## Undo / uninstall

1. **Set groups back to mention-only** first, so the agent can't start reading groups once the
   plugin is gone:

   ```powershell
   '[{"path":"channels.whatsapp.groups[\"*\"].requireMention","value":true}]' | Out-File -Encoding ascii "$env:TEMP\wa-undo.json"
   openclaw config set --batch-file "$env:TEMP\wa-undo.json"
   ```

2. Remove the plugin and restart the gateway:

   ```powershell
   openclaw plugins uninstall wa-archive
   openclaw gateway restart
   ```

3. Remove the `"whatsapp-archive"` entry from Claude's config, then quit and reopen Claude:

   ```powershell
   notepad "$env:APPDATA\Claude\claude_desktop_config.json"
   ```

4. If you added it to Claude Code, remove it there too:

   ```powershell
   claude mcp remove whatsapp-archive --scope user
   ```

5. Optional: delete `C:\Users\<you>\WhatsAppArchive`. This **permanently deletes the saved
   messages**.

Your previous OpenClaw config is saved as `C:\Users\<you>\.openclaw\openclaw.json.pre-wa-archive.*`.

---

## Appendix: OpenClaw running inside WSL2

Use this only if your OpenClaw gateway runs in WSL2 (Linux on Windows) instead of natively. In that
case the archive lives inside Linux:

1. In your WSL terminal, follow the **Linux** steps in [README.md](README.md), including
   `setup.sh`. Ignore its Claude desktop step: that config is the Linux one, which the Windows
   Claude app doesn't read.
2. On Windows, add the connector to `%APPDATA%\Claude\claude_desktop_config.json` so Claude starts
   it through WSL. Replace `<linux-user>` with your WSL username:

   ```json
   {
     "mcpServers": {
       "whatsapp-archive": {
         "command": "wsl.exe",
         "args": ["-e", "python3", "-I", "/home/<linux-user>/WhatsAppArchive/whatsapp_mcp.py"]
       }
     }
   }
   ```

   If WhatsAppArchive isn't in your default WSL distro, add `"-d", "<distro name>"` before `"-e"`.
   `wsl -l -v` lists your distros.
3. Quit and reopen Claude.

OpenClaw's **Windows Hub** app runs its own app-managed WSL gateway. This guide assumes the
PowerShell install from Step 2 instead.
