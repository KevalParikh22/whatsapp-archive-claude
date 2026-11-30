#!/usr/bin/env bash
# One-command install for Linux and macOS.
#
#   curl -fsSL https://raw.githubusercontent.com/KevalParikh22/whatsapp-archive-claude/main/install.sh | bash
#   ...or, to only show what it would do:   ... | bash -s -- --dry-run
#
# Installs what's missing (git, Python, OpenClaw, Claude app on macOS), links WhatsApp,
# downloads this project to ~/WhatsAppArchive, creates the database and runs setup.sh.
# Safe to run again: anything already done is skipped.
set -euo pipefail

REPO_URL="https://github.com/KevalParikh22/whatsapp-archive-claude.git"
ARCHIVE_DIR="$HOME/WhatsAppArchive"
DRY_RUN=0
for a in "$@"; do [[ "$a" == "--dry-run" ]] && DRY_RUN=1; done

say()  { printf '\n\033[1m==> %s\033[0m\n' "$*"; }
ok()   { printf '    \033[32mok\033[0m %s\n' "$*"; }
warn() { printf '\033[33mWARN:\033[0m %s\n' "$*"; }
die()  { printf '\033[31mERROR:\033[0m %s\n' "$*" >&2; exit 1; }
doit() { if (( DRY_RUN )); then echo "    [dry-run] $*"; else "$@"; fi; }
# Interactive steps must read the keyboard, not this piped script.
tty_run() { if (( DRY_RUN )); then echo "    [dry-run] $*"; elif [[ -r /dev/tty ]]; then "$@" </dev/tty; else "$@"; fi; }

OS="$(uname -s)"
case "$OS" in Darwin|Linux) ;; *) die "Unsupported system: $OS. On Windows use install.ps1 (see WINDOWS.md)." ;; esac
(( DRY_RUN )) && echo "(dry run: nothing will be installed or changed)"

SUDO=""
if [[ "$OS" == "Linux" && "$(id -u)" != "0" ]]; then SUDO="sudo"; fi

python_ok() { "$1" -c 'import sys, sqlite3; sys.exit(0 if sys.version_info >= (3, 9) else 1)' >/dev/null 2>&1; }
find_python() {
  for p in /opt/homebrew/bin/python3 /usr/local/bin/python3 "$(command -v python3 || true)" /usr/bin/python3; do
    [[ -n "$p" && -x "$p" ]] && python_ok "$p" && { echo "$p"; return 0; }
  done
  return 1
}
add_openclaw_to_path() {
  command -v openclaw >/dev/null 2>&1 && return 0
  for d in "$HOME"/.nvm/versions/node/*/bin /opt/homebrew/bin /usr/local/bin "$HOME/.npm-global/bin" \
           "$HOME/.local/bin" "$HOME/.openclaw/bin" "$HOME/Library/pnpm" "$HOME/.local/share/pnpm"; do
    [[ -x "$d/openclaw" ]] && export PATH="$d:$PATH" && return 0
  done
  return 1
}

# ---------------------------------------------------------------- 1. git + python
say "1/6 Git and Python 3.9+"
need_git=0; command -v git >/dev/null 2>&1 || need_git=1
need_py=0; find_python >/dev/null || need_py=1
if (( need_git || need_py )); then
  if [[ "$OS" == "Darwin" ]]; then
    if command -v brew >/dev/null 2>&1; then
      doit brew install git python
    else
      echo "    Installing Apple's Command Line Tools (includes git and python3). A window will open: click Install."
      doit xcode-select --install || true
      (( DRY_RUN )) || die "When the Command Line Tools installation finishes, run this installer again."
    fi
  elif command -v apt-get >/dev/null 2>&1; then
    doit $SUDO apt-get update -y
    doit $SUDO apt-get install -y git python3 curl
  elif command -v dnf >/dev/null 2>&1; then
    doit $SUDO dnf install -y git python3 curl
  elif command -v pacman >/dev/null 2>&1; then
    doit $SUDO pacman -Sy --noconfirm git python curl
  else
    die "Please install git and Python 3.9+ with your package manager, then run this again."
  fi
fi
if (( ! DRY_RUN )); then
  command -v git >/dev/null 2>&1 || die "git is still missing."
  PYTHON="$(find_python)" || die "Python 3.9+ with sqlite3 is still missing."
else
  PYTHON="$(find_python || echo python3)"
fi
ok "git $(git --version 2>/dev/null | awk '{print $3}'), python $("$PYTHON" -c 'import sys,sqlite3;print(sys.version.split()[0],"(sqlite",sqlite3.sqlite_version+")")' 2>/dev/null || echo '?')"

# ---------------------------------------------------------------- 2. OpenClaw
say "2/6 OpenClaw"
if add_openclaw_to_path; then
  ok "$(openclaw --version 2>/dev/null | head -1)"
else
  echo "    Installing OpenClaw with its official installer (installs Node.js too if needed)."
  echo "    During onboarding: install the gateway service, pick any AI model provider, and select WhatsApp."
  if (( DRY_RUN )); then
    echo "    [dry-run] curl -fsSL https://openclaw.ai/install.sh | bash"
  else
    tmp="$(mktemp)"; curl -fsSL https://openclaw.ai/install.sh -o "$tmp"
    tty_run bash "$tmp"; rm -f "$tmp"
    add_openclaw_to_path || die "OpenClaw installed but isn't on PATH yet. Open a new terminal and run this installer again."
  fi
fi
if (( ! DRY_RUN )) && [[ ! -f "$HOME/.openclaw/openclaw.json" ]]; then
  echo "    Running OpenClaw onboarding (pick any AI model provider; select WhatsApp; install the gateway service)."
  tty_run openclaw onboard --install-daemon
fi

# ---------------------------------------------------------------- 3. WhatsApp
say "3/6 WhatsApp link"
if command -v openclaw >/dev/null 2>&1 && openclaw channels status 2>&1 | grep -iE 'whatsapp.*linked' >/dev/null; then
  ok "WhatsApp is linked"
else
  echo "    A QR code will appear. On your phone: WhatsApp > Settings > Linked devices > Link a device."
  tty_run openclaw channels login --channel whatsapp
fi

# ---------------------------------------------------------------- 4. Claude
say "4/6 Claude"
if [[ "$OS" == "Darwin" ]]; then
  if [[ -d "/Applications/Claude.app" || -d "$HOME/Applications/Claude.app" ]]; then
    ok "Claude desktop app installed"
  elif command -v brew >/dev/null 2>&1; then
    doit brew install --cask claude
  else
    warn "Install the Claude desktop app from https://claude.ai/download, then run this again or just restart Claude after setup."
  fi
else
  if [[ -d "$HOME/.config/Claude" ]]; then ok "Claude desktop config folder found"
  else warn "No Claude desktop app found. On Linux you can use Claude Code instead (https://claude.ai/install.sh); setup will register the connector there if 'claude' is installed."
  fi
fi

# ---------------------------------------------------------------- 5. project files
say "5/6 Project files in $ARCHIVE_DIR"
if [[ -d "$ARCHIVE_DIR/.git" ]]; then
  doit git -C "$ARCHIVE_DIR" pull --ff-only
elif [[ -d "$ARCHIVE_DIR" ]]; then
  # Folder exists (e.g. an old messages.db): add the code without touching your data files.
  doit git -C "$ARCHIVE_DIR" init -q
  doit git -C "$ARCHIVE_DIR" remote add origin "$REPO_URL"
  doit git -C "$ARCHIVE_DIR" fetch -q origin main
  doit git -C "$ARCHIVE_DIR" checkout -q -f -B main origin/main
else
  doit git clone -q "$REPO_URL" "$ARCHIVE_DIR"
fi
[[ -f "$ARCHIVE_DIR/setup.sh" ]] && ok "code ready" || { (( DRY_RUN )) && echo "    (code not downloaded in dry run)"; }

# ---------------------------------------------------------------- 6. setup
say "6/6 Setup (lockdown, plugin, database, Claude connector)"
if [[ -f "$ARCHIVE_DIR/setup.sh" ]] && command -v openclaw >/dev/null 2>&1 && [[ -f "$HOME/.openclaw/openclaw.json" ]]; then
  if (( DRY_RUN )); then WA_FROM_INSTALLER=1 bash "$ARCHIVE_DIR/setup.sh" --dry-run; else WA_FROM_INSTALLER=1 bash "$ARCHIVE_DIR/setup.sh"; fi
elif (( DRY_RUN )); then
  echo "    [dry-run] bash $ARCHIVE_DIR/setup.sh"
else
  die "Setup can't run yet: OpenClaw or its config is missing. Finish OpenClaw onboarding, then run this installer again."
fi

# Claude Code CLI (optional): register the connector for your user if claude is installed.
if command -v claude >/dev/null 2>&1; then
  if claude mcp get whatsapp-archive >/dev/null 2>&1; then
    ok "Claude Code already has the whatsapp-archive connector"
  else
    doit claude mcp add --scope user whatsapp-archive -- "$PYTHON" -I "$ARCHIVE_DIR/whatsapp_mcp.py"
  fi
fi

say "All done$( (( DRY_RUN )) && echo ' (dry run)')"
cat <<EOF
Next:
  1. Quit Claude completely and open it again.
  2. Send a message in a WhatsApp group, then check:  $PYTHON ~/WhatsAppArchive/archive_db.py status
  3. Ask Claude: "Summarize today's WhatsApp groups."
EOF
