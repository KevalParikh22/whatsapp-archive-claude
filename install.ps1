# One-command install for Windows 10/11 (PowerShell).
#
#   iwr -useb https://raw.githubusercontent.com/KevalParikh22/whatsapp-archive-claude/main/install.ps1 | iex
#
# Dry run (shows what it would do, changes nothing):
#   $env:WA_DRY_RUN = '1'; iwr -useb https://raw.githubusercontent.com/KevalParikh22/whatsapp-archive-claude/main/install.ps1 | iex
#
# Installs what's missing (Git, Python, OpenClaw, Claude desktop) with winget and the official
# OpenClaw installer, links WhatsApp, downloads this project to %USERPROFILE%\WhatsAppArchive,
# creates the database and runs setup.ps1. Safe to run again: finished steps are skipped.
# No administrator rights needed; winget may show its own license prompts.

& {
    $ErrorActionPreference = 'Stop'
    $RepoUrl    = 'https://github.com/KevalParikh22/whatsapp-archive-claude.git'
    $ArchiveDir = Join-Path $HOME 'WhatsAppArchive'
    $DryRun     = ($env:WA_DRY_RUN -eq '1') -or ($args -contains '-DryRun')

    function Say([string]$m)  { Write-Host ''; Write-Host "==> $m" -ForegroundColor Cyan }
    function Ok([string]$m)   { Write-Host "    ok $m" -ForegroundColor Green }
    function Warn([string]$m) { Write-Host "WARN: $m" -ForegroundColor Yellow }
    function Fail([string]$m) { throw $m }
    function Refresh-Path {
        $env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' + [Environment]::GetEnvironmentVariable('Path', 'User')
    }
    # These helpers take everything from $args and declare NO parameters on purpose: with a declared
    # parameter such as $exe, PowerShell would bind a short flag like winget's '-e' to it ('-e' is a
    # prefix of '-exe'), and the command would break.
    #
    # Run: start a native command with the console attached, so license prompts, onboarding questions
    # and the WhatsApp QR code are visible and interactive. Call it as a statement, never capture it.
    # In dry run it only prints the command.
    function Run {
        $exe = $args[0]
        $rest = @($args | Select-Object -Skip 1)
        if ($DryRun) { Write-Host ('    [dry-run] ' + ($args -join ' ')); return }
        $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
        try { & $exe @rest } finally { $ErrorActionPreference = $old }
    }
    # Quiet: run a native command and capture its output (for checks only, never interactive).
    function Quiet {
        $exe = $args[0]
        $rest = @($args | Select-Object -Skip 1)
        $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
        try { $out = & $exe @rest 2>&1 | ForEach-Object { "$_" } | Out-String; return @{ Code = $LASTEXITCODE; Out = $out } }
        catch { return @{ Code = 1; Out = "$_" } }
        finally { $ErrorActionPreference = $old }
    }
    function Find-Python {
        $cands = New-Object System.Collections.Generic.List[object]
        $py = Get-Command py.exe -ErrorAction SilentlyContinue
        if ($py) { $cands.Add(@($py.Source, '-3')) }
        foreach ($n in @('python.exe', 'python3.exe')) {
            foreach ($c in @(Get-Command $n -All -ErrorAction SilentlyContinue)) {
                if ($c.Source -notmatch '\\WindowsApps\\') { $cands.Add(@($c.Source)) }
            }
        }
        foreach ($c in $cands) {
            $pre = @($c | Select-Object -Skip 1)
            $r = Quiet $c[0] @pre -c 'import sys, sqlite3; sys.exit(1) if sys.version_info < (3, 9) else print(sys.executable)'
            if ($r.Code -eq 0 -and $r.Out.Trim()) { return ($r.Out.Trim() -split "`r?`n")[-1].Trim() }
        }
        return $null
    }
    function Find-OpenClaw {
        $p = "$env:APPDATA\npm\openclaw.cmd"
        if (Test-Path -LiteralPath $p) { return $p }
        foreach ($n in @('openclaw.cmd', 'openclaw.exe', 'openclaw')) {
            $c = Get-Command $n -ErrorAction SilentlyContinue
            if ($c) { return $c.Source }
        }
        $d = Join-Path $HOME '.openclaw\bin\openclaw.cmd'
        if (Test-Path -LiteralPath $d) { return $d }
        return $null
    }

    try {
        if ($DryRun) { Write-Host '(dry run: nothing will be installed or changed)' -ForegroundColor Yellow }
        $winget = Get-Command winget.exe -ErrorAction SilentlyContinue

        # Heads-up: OpenClaw needs to create a symbolic link when it loads the plugin (step 6), which
        # Windows only allows with Developer Mode on. setup.ps1 tests this for real before changing anything.
        if ($env:OS -eq 'Windows_NT') {
            $devKey = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\AppModelUnlock'
            $devMode = (Get-ItemProperty -Path $devKey -Name AllowDevelopmentWithoutDevLicense -ErrorAction SilentlyContinue).AllowDevelopmentWithoutDevLicense -eq 1
            if (-not $devMode) {
                Warn 'Developer Mode looks OFF. Step 6 needs it (OpenClaw creates a symbolic link to load the plugin).'
                Write-Host '      Turn it on now while this runs:  start ms-settings:developers  > Developer Mode: On.'
                Write-Host '      If step 6 then says links are blocked, open a NEW PowerShell window and run this installer again.'
            } else { Ok 'Developer Mode is on (needed for step 6)' }
        }

        # ------------------------------------------------------------ 1. Git + Python
        Say '1/6 Git and Python 3.9+'
        if (-not (Get-Command git.exe -ErrorAction SilentlyContinue)) {
            if (-not $winget) { Fail "Git is missing and winget isn't available. Install Git from https://git-scm.com/download/win, then run this again." }
            Run winget install -e --id Git.Git
            Refresh-Path
        }
        $Python = Find-Python
        if (-not $Python) {
            if (-not $winget) { Fail "Python is missing and winget isn't available. Install Python from https://www.python.org/downloads/windows/ (tick 'Add python.exe to PATH'), then run this again." }
            Run winget install -e --id Python.Python.3.12 --scope user
            Refresh-Path
            $Python = Find-Python
        }
        if (-not $DryRun) {
            if (-not (Get-Command git.exe -ErrorAction SilentlyContinue)) { Fail 'Git still not found. Open a new PowerShell window and run this again.' }
            if (-not $Python) { Fail "Python 3.9+ still not found. Open a new PowerShell window and run this again. If 'python' opens the Microsoft Store, turn off App execution aliases (see WINDOWS.md)." }
        }
        if (-not $Python) { $Python = 'python' }
        Ok "git and Python ready ($Python)"

        # ------------------------------------------------------------ 2. OpenClaw
        Say '2/6 OpenClaw'
        $OpenClaw = Find-OpenClaw
        if ($OpenClaw) { Ok ((Quiet $OpenClaw --version).Out.Trim()) }
        else {
            Write-Host '    Installing OpenClaw with its official installer (installs Node.js if needed).'
            Write-Host '    During onboarding: install the gateway service, pick any AI model provider, and select WhatsApp.'
            Run powershell.exe -NoProfile -ExecutionPolicy Bypass -Command 'iwr -useb https://openclaw.ai/install.ps1 | iex'
            Refresh-Path
            $OpenClaw = Find-OpenClaw
            if (-not $OpenClaw -and -not $DryRun) { Fail 'OpenClaw installed but not found yet. Open a new PowerShell window and run this again.' }
        }
        $ocConfig = Join-Path $HOME '.openclaw\openclaw.json'
        if ($OpenClaw -and -not (Test-Path -LiteralPath $ocConfig)) {
            Write-Host '    Running OpenClaw onboarding (pick any AI model provider, select WhatsApp, install the gateway service).'
            Run $OpenClaw onboard --install-daemon
        }

        # ------------------------------------------------------------ 3. WhatsApp
        Say '3/6 WhatsApp link'
        $linked = $false
        if ($OpenClaw) { $linked = ((Quiet $OpenClaw channels status).Out -match '(?i)whatsapp.*linked') }
        if ($linked) { Ok 'WhatsApp is linked' }
        else {
            Write-Host '    A QR code will appear. On your phone: WhatsApp > Settings > Linked devices > Link a device.'
            if ($OpenClaw) { Run $OpenClaw channels login --channel whatsapp }
            else { Write-Host '    [dry-run] openclaw channels login --channel whatsapp' }
        }

        # ------------------------------------------------------------ 4. Claude desktop
        Say '4/6 Claude desktop app'
        $claudeInstalled = (Test-Path "$env:LOCALAPPDATA\AnthropicClaude") -or
                           [bool](Get-ChildItem "$env:LOCALAPPDATA\Packages" -Directory -Filter '*Claude*' -ErrorAction SilentlyContinue) -or
                           (Test-Path "$env:APPDATA\Claude")
        if (-not $claudeInstalled -and $winget) { $claudeInstalled = ((Quiet winget list -e --id Anthropic.Claude).Code -eq 0) }
        if ($claudeInstalled) { Ok 'Claude desktop app installed (it gets connected to your messages in step 6)' }
        elseif ($winget) { Run winget install -e --id Anthropic.Claude }
        else { Warn 'Install the Claude desktop app from https://claude.ai/download.' }

        # ------------------------------------------------------------ 5. project files
        Say "5/6 Project files in $ArchiveDir"
        if (Test-Path -LiteralPath (Join-Path $ArchiveDir '.git')) {
            Run git -C $ArchiveDir pull --ff-only
        } elseif (Test-Path -LiteralPath $ArchiveDir) {
            # Folder exists (e.g. an old messages.db): add the code without touching your data files.
            Run git -C $ArchiveDir init -q
            Run git -C $ArchiveDir remote add origin $RepoUrl
            Run git -C $ArchiveDir fetch -q origin main
            Run git -C $ArchiveDir checkout -q -f -B main origin/main
        } else {
            Run git clone -q $RepoUrl $ArchiveDir
        }
        $setup = Join-Path $ArchiveDir 'setup.ps1'
        if (Test-Path -LiteralPath $setup) { Ok 'code ready' } elseif ($DryRun) { Write-Host '    (code not downloaded in dry run)' }
        else { Fail "Download failed: $setup not found." }

        # ------------------------------------------------------------ 6. setup
        Say '6/6 Setup (lockdown, plugin, database, Claude connector)'
        if ((Test-Path -LiteralPath $setup) -and $OpenClaw -and (Test-Path -LiteralPath $ocConfig)) {
            $setupArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $setup)
            if ($DryRun) { $setupArgs += '-DryRun' }
            $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
            $env:WA_FROM_INSTALLER = '1'
            try { & powershell.exe @setupArgs; $code = $LASTEXITCODE }
            finally { $ErrorActionPreference = $old; Remove-Item Env:WA_FROM_INSTALLER -ErrorAction SilentlyContinue }
            if ($code -ne 0) { Fail 'setup.ps1 reported an error (see above). Fix it and run this installer again.' }
        } elseif ($DryRun) { Write-Host "    [dry-run] powershell -ExecutionPolicy Bypass -File $setup" }
        else { Fail "Setup can't run yet: OpenClaw or its config is missing. Finish OpenClaw onboarding, then run this again." }

        # Claude Code CLI (optional): register the connector for your user if claude is installed.
        if (Get-Command claude -ErrorAction SilentlyContinue) {
            if ((Quiet claude mcp get whatsapp-archive).Code -eq 0) { Ok 'Claude Code already has the whatsapp-archive connector' }
            else { Run claude mcp add --scope user whatsapp-archive '--' $Python -I (Join-Path $ArchiveDir 'whatsapp_mcp.py') }
        }

        Say ('All done' + $(if ($DryRun) { ' (dry run)' } else { '' }))
        Write-Host 'Next:'
        Write-Host '  1. Quit Claude completely (tray icon > Quit) and open it again.'
        Write-Host "  2. Send a message in a WhatsApp group, then check:  & `"$Python`" `"$ArchiveDir\archive_db.py`" status"
        Write-Host "  3. Ask Claude: `"Summarize today's WhatsApp groups.`""
        # Typing 'openclaw' yourself runs npm's openclaw.ps1, which a Restricted execution policy blocks.
        # This installer avoids it by calling openclaw.cmd; offer the one-time fix for manual use.
        $policy = "$(Get-ExecutionPolicy)"
        if ($policy -in @('Restricted', 'AllSigned', 'Undefined')) {
            Write-Host ''
            Write-Host "Tip: PowerShell's execution policy ($policy) blocks typing 'openclaw' commands yourself." -ForegroundColor Yellow
            Write-Host '  Allow local scripts for your account (one time):  Set-ExecutionPolicy -Scope CurrentUser -ExecutionPolicy RemoteSigned'
            Write-Host "  Or type 'openclaw.cmd' instead of 'openclaw'."
        }
    } catch {
        Write-Host ''
        Write-Host "ERROR: $($_.Exception.Message)" -ForegroundColor Red
        Write-Host 'Nothing after this step was changed. See WINDOWS.md > Troubleshooting.' -ForegroundColor Red
    }
} @args
