<#
.SYNOPSIS
  Set up the read-only WhatsApp archive on Windows (native OpenClaw Gateway).

.DESCRIPTION
  Windows counterpart of setup.sh. See WINDOWS.md for the full walkthrough.
  Prerequisites: this folder at %USERPROFILE%\WhatsAppArchive, OpenClaw installed
  and onboarded with WhatsApp linked, Python 3.9+, and the Claude desktop app.

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File "$HOME\WhatsAppArchive\setup.ps1" -DryRun
  powershell -ExecutionPolicy Bypass -File "$HOME\WhatsAppArchive\setup.ps1"
#>
[CmdletBinding()]
param([switch]$DryRun)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2

$ArchiveDir = Join-Path $HOME 'WhatsAppArchive'
$Utf8NoBom  = New-Object System.Text.UTF8Encoding($false)
$Stamp      = Get-Date -Format 'yyyyMMdd-HHmmss'
$TempFiles  = New-Object System.Collections.Generic.List[string]

function Say([string]$m)  { Write-Host ''; Write-Host "==> $m" -ForegroundColor Cyan }
function Warn([string]$m) { Write-Host "WARN: $m" -ForegroundColor Yellow }
function Die([string]$m)  { Write-Host "ERROR: $m" -ForegroundColor Red; Remove-Temp; exit 1 }

function New-TempFile([string]$ext, [string]$content) {
    $p = Join-Path ([IO.Path]::GetTempPath()) ("wa-archive-" + [guid]::NewGuid().ToString('N') + $ext)
    [IO.File]::WriteAllText($p, $content, $Utf8NoBom)   # no BOM: OpenClaw and Python read plain UTF-8
    $TempFiles.Add($p)
    return $p
}
function Remove-Temp { foreach ($f in $TempFiles) { Remove-Item -LiteralPath $f -ErrorAction SilentlyContinue } }

# ---------------------------------------------------------------- checks
$here = (Resolve-Path -LiteralPath $PSScriptRoot).Path.TrimEnd('\')
if ($here -ne $ArchiveDir.TrimEnd('\')) {
    Die "Put this folder at $ArchiveDir first (the plugin and connector use that path). Found it at $here."
}
foreach ($f in @('openclaw-plugin\index.js', 'openclaw-plugin\openclaw.plugin.json', 'whatsapp_mcp.py', 'archive_db.py')) {
    if (-not (Test-Path -LiteralPath (Join-Path $ArchiveDir $f))) { Die "Missing $ArchiveDir\$f" }
}

# Python 3.9+ (skip the Microsoft Store 'python' alias stubs in WindowsApps)
function Find-Python {
    $candidates = New-Object System.Collections.Generic.List[object]
    $py = Get-Command py.exe -ErrorAction SilentlyContinue
    if ($py) { $candidates.Add(@($py.Source, '-3')) }
    foreach ($name in @('python.exe', 'python3.exe')) {
        foreach ($c in @(Get-Command $name -All -ErrorAction SilentlyContinue)) {
            if ($c.Source -notmatch '\\WindowsApps\\') { $candidates.Add(@($c.Source)) }
        }
    }
    $probe = 'import sys, sqlite3; sys.exit(1) if sys.version_info < (3, 9) else print(sys.executable)'
    foreach ($cand in $candidates) {
        $exe = $cand[0]
        $pre = @($cand | Select-Object -Skip 1)
        try {
            $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
            $out = & $exe @pre -c $probe 2>$null
            $code = $LASTEXITCODE
            $ErrorActionPreference = $old
            if ($code -eq 0 -and $out) { return ([string]($out | Select-Object -Last 1)).Trim() }
        } catch { $ErrorActionPreference = $old }
    }
    return $null
}
$Python = Find-Python
if (-not $Python) { Die "Python 3.9+ not found. Install it from https://www.python.org/downloads/windows/ (tick 'Add python.exe to PATH') or run: winget install -e --id Python.Python.3.12" }

# OpenClaw: prefer npm's openclaw.cmd (works even when PowerShell blocks openclaw.ps1)
function Find-OpenClaw {
    $paths = @("$env:APPDATA\npm\openclaw.cmd")
    foreach ($p in $paths) { if (Test-Path -LiteralPath $p) { return $p } }
    foreach ($name in @('openclaw.cmd', 'openclaw.exe', 'openclaw')) {
        $c = Get-Command $name -ErrorAction SilentlyContinue
        if ($c) { return $c.Source }
    }
    $desktop = Join-Path $HOME '.openclaw\bin\openclaw.cmd'
    if (Test-Path -LiteralPath $desktop) { return $desktop }
    return $null
}
$OpenClaw = Find-OpenClaw
if (-not $OpenClaw) { Die "openclaw not found. Install it first: iwr -useb https://openclaw.ai/install.ps1 | iex   (see WINDOWS.md)" }

$OcConfig = Join-Path $HOME '.openclaw\openclaw.json'
if (-not (Test-Path -LiteralPath $OcConfig)) { Die "$OcConfig not found. Run 'openclaw onboard --install-daemon' first." }

# Run openclaw, return @{ Code; Out } with colour codes stripped. Never throws on stderr output.
function Invoke-OC {
    $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    $env:NO_COLOR = '1'; $env:FORCE_COLOR = '0'
    try {
        $out = & $OpenClaw @args 2>&1 | ForEach-Object { "$_" } | Out-String
        $code = $LASTEXITCODE
    } finally { $ErrorActionPreference = $old }
    $out = [regex]::Replace($out, "\x1b\[[0-9;]*[A-Za-z]", '')
    return @{ Code = $code; Out = $out }
}
function Invoke-OCChecked {
    $r = Invoke-OC @args
    Write-Host $r.Out.TrimEnd()
    if ($r.Code -ne 0) { Die "openclaw $($args -join ' ') failed (exit $($r.Code))." }
    return $r
}
function Set-OCBatch([string]$json, [switch]$Validate) {
    $file = New-TempFile '.json' $json
    if ($Validate) { [void](Invoke-OCChecked config set --batch-file $file --dry-run) }
    else { [void](Invoke-OCChecked config set --batch-file $file) }
}
function Invoke-Py([string]$source) {
    # Python helpers run from a temp file: avoids PowerShell 5.1 quoting problems with -c.
    # Pipeline input (if any) is passed to the helper's stdin.
    $file = New-TempFile '.py' $source
    $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try {
        $out = @($input | & $Python -I $file @args 2>&1 | ForEach-Object { "$_" })
        $exit = $LASTEXITCODE
    } finally { $ErrorActionPreference = $old }
    return @{ Code = $exit; Out = ($out -join "`n") }
}

Say "OpenClaw: $((Invoke-OC --version).Out.Trim())   Python: $Python"
if ($DryRun) { Write-Host '(dry run: nothing will be changed)' -ForegroundColor Yellow }

$status = Invoke-OC channels status
if ($status.Out -match '(?i)whatsapp.*linked') { Write-Host 'WhatsApp is linked.' }
else { Warn "WhatsApp does not look linked yet. Run 'openclaw channels login --channel whatsapp' and scan the QR code, then re-run this script." }

# OpenClaw creates a symbolic link (node_modules\openclaw) every time it loads a plugin from a folder.
# Windows only lets normal accounts create symlinks when Developer Mode is on (or from an elevated
# window), so test that up front, before anything is changed.
function Test-SymlinkAllowed {
    $base   = [IO.Path]::GetTempPath()
    $id     = [guid]::NewGuid().ToString('N')
    $target = Join-Path $base "wa-symlink-target-$id"   # empty folder made just for this test
    $link   = Join-Path $base "wa-symlink-test-$id"
    [void](New-Item -ItemType Directory -Path $target)
    $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try {
        # Test with Node (the runtime OpenClaw uses); Windows PowerShell 5.1's own New-Item may not
        # honour Developer Mode. Fall back to Python, which does.
        $node = Get-Command node.exe -ErrorAction SilentlyContinue
        if (-not $node) { $node = Get-Command node -ErrorAction SilentlyContinue }
        if ($node) { & $node.Source -e "require('fs').symlinkSync(process.argv[1], process.argv[2], 'dir')" $target $link 2>$null | Out-Null }
        else { & $Python -I -c "import os, sys; os.symlink(sys.argv[1], sys.argv[2], target_is_directory=True)" $target $link 2>$null | Out-Null }
        return [bool](Test-Path -LiteralPath $link)
    } catch {
        return $false
    } finally {
        $ErrorActionPreference = $old
        # Delete only the link itself (never follow it), then the empty test folder.
        try { if (Test-Path -LiteralPath $link) { [IO.Directory]::Delete($link) } } catch {}
        try { [IO.Directory]::Delete($target) } catch {}
    }
}
function Show-SymlinkHelp {
    Write-Host ''
    Write-Host 'Windows is not allowing symbolic links for your account. OpenClaw needs one to load the archive plugin.' -ForegroundColor Yellow
    Write-Host ''
    Write-Host 'Fix (one time):'
    Write-Host '  1. Turn on Developer Mode. Run:  start ms-settings:developers'
    Write-Host '     and switch "Developer Mode" On. (Or: Settings > search "developer" > For developers.)'
    Write-Host '  2. Close this window and open a NEW PowerShell window. Open windows keep the old permissions.'
    Write-Host '  3. In the new window run:  openclaw gateway restart'
    Write-Host '  4. Run the installer again.'
    Write-Host ''
    Write-Host 'Company PC and Developer Mode is locked? Ask IT to turn it on, or to give your account the'
    Write-Host '"Create symbolic links" right. Details: WINDOWS.md > Troubleshooting > "EPERM ... symlink".'
}

Say 'Checking Windows allows symbolic links (needed to load the plugin)'
if (Test-SymlinkAllowed) { Write-Host 'Symbolic links are allowed.' }
elseif ($DryRun) { Show-SymlinkHelp; Warn 'Symbolic links are blocked: the real run would stop here.' }
else { Show-SymlinkHelp; Die 'Symbolic links are blocked. Nothing has been changed yet.' }

try {
    # ------------------------------------------------------------ 1. backup
    Say 'Backing up OpenClaw config'
    $backup = "$OcConfig.pre-wa-archive.$Stamp"
    if ($DryRun) { Write-Host "[dry-run] copy $OcConfig -> $backup" }
    else { Copy-Item -LiteralPath $OcConfig -Destination $backup; Write-Host "Saved $backup" }

    # ------------------------------------------------------------ 2. lockdown
    Say 'Applying WhatsApp lockdown (groups stay mention-only until the plugin is verified)'
    $lockdown = @'
[
  {"path": "channels.whatsapp.enabled", "value": true},
  {"path": "channels.whatsapp.dmPolicy", "value": "disabled"},
  {"path": "channels.whatsapp.groupPolicy", "value": "allowlist"},
  {"path": "channels.whatsapp.groupAllowFrom", "value": ["*"]},
  {"path": "channels.whatsapp.groups[\"*\"].requireMention", "value": true},
  {"path": "channels.whatsapp.sendReadReceipts", "value": false},
  {"path": "channels.whatsapp.reactionLevel", "value": "off"},
  {"path": "channels.whatsapp.actions", "value": {"sendMessage": false, "reactions": false, "polls": false, "calls": false}},
  {"path": "channels.whatsapp.pluginHooks.messageReceived", "value": true},
  {"path": "messages.ackReactionScope", "value": "off"},
  {"path": "messages.groupChat.visibleReplies", "value": "message_tool"},
  {"path": "messages.groupChat.mentionPatterns", "value": ["@__never_trigger_openclaw__"]},
  {"path": "tools.deny", "value": ["group:messaging", "group:runtime", "group:automation", "group:sessions", "group:nodes", "group:ui", "write", "edit", "apply_patch"]}
]
'@
    Set-OCBatch $lockdown -Validate:$DryRun

    # ------------------------------------------------------------ 3. plugin
    Say 'Installing the wa-archive OpenClaw plugin'
    $pluginDir = Join-Path $ArchiveDir 'openclaw-plugin'
    if ($DryRun) {
        Write-Host "[dry-run] openclaw plugins install --link `"$pluginDir`" --force"
        Write-Host '[dry-run] openclaw config set plugins.entries.wa-archive.hooks.allowConversationAccess true'
    } else {
        $inst = Invoke-OC plugins install --link $pluginDir --force
        Write-Host $inst.Out.TrimEnd()
        if ($inst.Code -ne 0) {
            if ($inst.Out -match '(?i)EPERM' -and $inst.Out -match '(?i)symlink|junction') {
                Show-SymlinkHelp
                Write-Host 'Your groups are still mention-only, so nothing is being read or archived yet.' -ForegroundColor Yellow
                Write-Host ''
                Write-Host 'Already did all that? Then security software or the gateway task is blocking it:'
                Write-Host '  - Windows Security > Ransomware protection > Controlled folder access: allow node.exe (or ask IT).'
                Write-Host '  - Last resort: see WINDOWS.md > Troubleshooting for running the gateway under your own login.'
                Die 'Plugin could not be loaded (Windows EPERM creating a symbolic link).'
            }
            Die "openclaw plugins install failed (exit $($inst.Code))."
        }
        Set-OCBatch '[{"path": "plugins.entries.wa-archive.hooks.allowConversationAccess", "value": true}]'
    }

    # ------------------------------------------------------------ 4. proactive automations
    Say "Disabling 'Proactive check' automations"
    $jobs = Invoke-OC cron list --all --json
    $ids = (($jobs.Out) | Invoke-Py @'
import json, sys
t = sys.stdin.read()
try:
    d = json.loads(t[t.index("{"):])
except Exception:
    sys.exit(0)
for j in d.get("jobs", []):
    if j.get("enabled") and str(j.get("name", "")).lower().startswith("proactive check"):
        print(j["id"])
'@).Out -split "`n" | Where-Object { $_.Trim() }
    if (-not $ids) { Write-Host 'None enabled.' }
    foreach ($id in $ids) {
        $id = $id.Trim()
        if ($DryRun) { Write-Host "[dry-run] openclaw cron disable $id" }
        else { [void](Invoke-OCChecked cron disable $id); Write-Host "Disabled $id" }
    }

    # ------------------------------------------------------------ 5. restart, verify, archive mode
    if ($DryRun) {
        Say '[dry-run] would restart the gateway, verify the plugin hooks, then set requireMention=false'
    } else {
        Say 'Restarting the OpenClaw gateway'
        $r = Invoke-OC gateway restart
        Write-Host $r.Out.TrimEnd()
        if ($r.Code -ne 0) { Warn "Gateway restart failed. Start it with 'openclaw gateway install' or 'openclaw gateway start', then re-run." }

        Say 'Verifying the plugin is loaded'
        $verify = @'
import json, sys
t = sys.stdin.read()
d = json.loads(t[t.index("{"):])
hooks = {h.get("name") for h in d.get("typedHooks", [])}
ok = d.get("plugin", {}).get("status") == "loaded" and {"before_dispatch", "message_sending"} <= hooks
sys.exit(0 if ok else 1)
'@
        $ok = $false
        for ($i = 0; $i -lt 24; $i++) {
            $insp = Invoke-OC plugins inspect wa-archive --runtime --json
            if ($insp.Code -eq 0 -and (($insp.Out | Invoke-Py $verify).Code -eq 0)) { $ok = $true; break }
            Start-Sleep -Seconds 5
        }
        if (-not $ok) { Die "wa-archive plugin did not load with its hooks. Groups were left mention-only (safe). Check: openclaw plugins inspect wa-archive --runtime --json" }
        Write-Host 'Plugin loaded with before_dispatch and message_sending hooks.'

        Say 'Switching groups to archive mode (every message is saved; the agent never runs on them)'
        Set-OCBatch '[{"path": "channels.whatsapp.groups[\"*\"].requireMention", "value": false}]'
    }

    # ------------------------------------------------------------ 6. Claude desktop connector
    # ------------------------------------------------------------ database (same schema the plugin uses)
    Say 'Preparing the archive database'
    $dbTool = Join-Path $ArchiveDir 'archive_db.py'
    if ($DryRun) { Write-Host "[dry-run] $Python -I $dbTool init" }
    else {
        $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
        try { & $Python -I $dbTool init 2>&1 | ForEach-Object { Write-Host "$_" }; $dbExit = $LASTEXITCODE }
        finally { $ErrorActionPreference = $old }
        if ($dbExit -ne 0) { Die 'Could not create the archive database.' }
    }

    # Classic installer: %APPDATA%\Claude. Microsoft Store / MSIX installs keep a private copy
    # under %LOCALAPPDATA%\Packages\<Claude package>\LocalCache\Roaming\Claude, so update it too.
    $targets = New-Object System.Collections.Generic.List[string]
    $targets.Add((Join-Path $env:APPDATA 'Claude\claude_desktop_config.json'))
    foreach ($pkg in @(Get-ChildItem -Path (Join-Path $env:LOCALAPPDATA 'Packages') -Directory -Filter '*Claude*' -ErrorAction SilentlyContinue)) {
        $roam = Join-Path $pkg.FullName 'LocalCache\Roaming\Claude'
        if (Test-Path -LiteralPath $roam) { $targets.Add((Join-Path $roam 'claude_desktop_config.json')) }
    }
    $merge = @'
import json, os, shutil, sys
path, python, server, dry, stamp = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4] == "1", sys.argv[5]
cfg = {}
if os.path.exists(path):
    with open(path, encoding="utf-8-sig") as f:
        text = f.read().strip()
        cfg = json.loads(text) if text else {}
entry = {"command": python, "args": ["-I", server]}
if cfg.get("mcpServers", {}).get("whatsapp-archive") == entry:
    print("Already configured: " + path)
    sys.exit(0)
cfg.setdefault("mcpServers", {})["whatsapp-archive"] = entry
if dry:
    print("[dry-run] would set mcpServers.whatsapp-archive in " + path + " = " + json.dumps(entry))
    sys.exit(0)
os.makedirs(os.path.dirname(path), exist_ok=True)
if os.path.exists(path):
    shutil.copy2(path, path + ".bak-" + stamp)
tmp = path + ".tmp"
with open(tmp, "w", encoding="utf-8") as f:
    json.dump(cfg, f, indent=2)
os.replace(tmp, path)
print("Added mcpServers.whatsapp-archive to " + path)
'@
    $server = Join-Path $ArchiveDir 'whatsapp_mcp.py'
    foreach ($t in $targets) {
        Say "Adding the whatsapp-archive connector to Claude desktop ($t)"
        $r = Invoke-Py $merge $t $Python $server ([int][bool]$DryRun) $Stamp
        Write-Host $r.Out
        if ($r.Code -ne 0) { Die "Could not update $t" }
    }

    Say ("Done" + $(if ($DryRun) { ' (dry run: nothing was changed)' } else { '' }))
    if ($env:WA_FROM_INSTALLER) { return }
    Write-Host @"
Next:
  1. Quit Claude completely (tray icon > Quit) and open it again so it loads the connector.
  2. Send a message in any WhatsApp group, then check it was saved:
       & "$Python" "$ArchiveDir\archive_db.py" status
  3. In a Claude chat ask: "Summarize today's WhatsApp groups."
"@
} finally {
    Remove-Temp
}
