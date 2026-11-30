#!/usr/bin/env bash
# Set up the read-only WhatsApp archive on a new machine (Linux or macOS).
#
# Prerequisites (see README.md):
#   - This folder copied to ~/WhatsAppArchive
#   - OpenClaw installed and onboarded, with WhatsApp linked (openclaw channels login)
#   - python3 and the Claude desktop app
#
# Usage:  ~/WhatsAppArchive/setup.sh            apply everything
#         ~/WhatsAppArchive/setup.sh --dry-run  validate and show what would change, change nothing
set -euo pipefail

ARCHIVE_DIR="$HOME/WhatsAppArchive"
DRY_RUN=0
[[ "${1:-}" == "--dry-run" ]] && DRY_RUN=1

say()  { printf '\n\033[1m==> %s\033[0m\n' "$*"; }
warn() { printf '\033[33mWARN:\033[0m %s\n' "$*"; }
die()  { printf '\033[31mERROR:\033[0m %s\n' "$*" >&2; exit 1; }
run()  { if (( DRY_RUN )); then echo "[dry-run] $*"; else "$@"; fi; }

# ---------- checks ----------
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
[[ "$HERE" == "$ARCHIVE_DIR" ]] || die "Copy this folder to $ARCHIVE_DIR first (the plugin and connector use that path). Found it at $HERE."
for f in openclaw-plugin/index.js openclaw-plugin/openclaw.plugin.json whatsapp_mcp.py archive_db.py; do
  [[ -f "$ARCHIVE_DIR/$f" ]] || die "Missing $ARCHIVE_DIR/$f"
done

# Pick a working Python 3.9+ (on macOS prefer Homebrew; /usr/bin/python3 may be the Xcode stub).
PYTHON=""
for p in /opt/homebrew/bin/python3 /usr/local/bin/python3 "$(command -v python3 || true)" /usr/bin/python3; do
  [[ -n "$p" && -x "$p" ]] || continue
  if "$p" -c 'import sys, sqlite3; sys.exit(0 if sys.version_info >= (3, 9) else 1)' >/dev/null 2>&1; then
    PYTHON="$p"; break
  fi
done
[[ -n "$PYTHON" ]] || die "Python 3.9+ not found. macOS: 'brew install python' or 'xcode-select --install'. Linux: install python3."

if ! command -v openclaw >/dev/null 2>&1; then
  for d in "$HOME"/.nvm/versions/node/*/bin /opt/homebrew/bin /usr/local/bin "$HOME/.npm-global/bin" \
           "$HOME/.local/bin" "$HOME/.openclaw/bin" "$HOME/Library/pnpm" "$HOME/.local/share/pnpm"; do
    [[ -x "$d/openclaw" ]] && export PATH="$d:$PATH" && break
  done
fi
command -v openclaw >/dev/null 2>&1 || die "openclaw not found. Install and onboard OpenClaw first."
OC_CONFIG="$HOME/.openclaw/openclaw.json"
[[ -f "$OC_CONFIG" ]] || die "$OC_CONFIG not found. Run OpenClaw onboarding first."

case "$(uname -s)" in
  Darwin) CLAUDE_CONFIG="${CLAUDE_CONFIG:-$HOME/Library/Application Support/Claude/claude_desktop_config.json}" ;;
  *)      CLAUDE_CONFIG="${CLAUDE_CONFIG:-$HOME/.config/Claude/claude_desktop_config.json}" ;;
esac

# Run openclaw without colour codes (portable: no GNU-only sed escapes).
oc() {
  NO_COLOR=1 FORCE_COLOR=0 openclaw "$@" 2>&1 |
    "$PYTHON" -I -c 'import re, sys; sys.stdout.write(re.sub(r"\x1b\[[0-9;]*[A-Za-z]", "", sys.stdin.read()))'
}

say "OpenClaw $(openclaw --version 2>/dev/null | head -1)"
if oc channels status | grep -iE 'whatsapp.*linked' >/dev/null; then
  echo "WhatsApp is linked."
else
  warn "WhatsApp does not look linked yet. Run 'openclaw channels login' and scan the QR code, then re-run this script."
fi

# ---------- 1. backup ----------
STAMP="$(date +%Y%m%d-%H%M%S)"
say "Backing up OpenClaw config"
run cp -p "$OC_CONFIG" "$OC_CONFIG.pre-wa-archive.$STAMP"

# ---------- 2. lockdown (agent can't reply, send, run shell or reconfigure itself) ----------
say "Applying WhatsApp lockdown (groups stay mention-only until the plugin is verified)"
BATCH="$(mktemp)"; trap 'rm -f "$BATCH"' EXIT
cat > "$BATCH" <<'JSON'
[
  {"path": "channels.whatsapp.enabled", "value": true},
  {"path": "channels.whatsapp.dmPolicy", "value": "disabled"},
  {"path": "channels.whatsapp.groupPolicy", "value": "allowlist"},
  {"path": "channels.whatsapp.groupAllowFrom", "value": ["*"]},
  {"path": "channels.whatsapp.sendReadReceipts", "value": false},
  {"path": "channels.whatsapp.reactionLevel", "value": "off"},
  {"path": "channels.whatsapp.actions", "value": {"sendMessage": false, "reactions": false, "polls": false, "calls": false}},
  {"path": "channels.whatsapp.pluginHooks.messageReceived", "value": true},
  {"path": "messages.ackReactionScope", "value": "off"},
  {"path": "messages.groupChat.visibleReplies", "value": "message_tool"},
  {"path": "messages.groupChat.mentionPatterns", "value": ["@__never_trigger_openclaw__"]},
  {"path": "tools.deny", "value": ["group:messaging", "group:runtime", "group:automation", "group:sessions", "group:nodes", "group:ui", "write", "edit", "apply_patch"]}
]
JSON
if (( DRY_RUN )); then
  oc config set --batch-file "$BATCH" --dry-run
else
  oc config set --batch-file "$BATCH"
  oc config set 'channels.whatsapp.groups["*"].requireMention' true --strict-json
fi

# ---------- 3. archive plugin ----------
say "Installing the wa-archive OpenClaw plugin"
if (( DRY_RUN )); then
  echo "[dry-run] openclaw plugins install --link $ARCHIVE_DIR/openclaw-plugin --force"
  echo "[dry-run] openclaw config set plugins.entries.wa-archive.hooks.allowConversationAccess true"
else
  oc plugins install --link "$ARCHIVE_DIR/openclaw-plugin" --force
  oc config set plugins.entries.wa-archive.hooks.allowConversationAccess true --strict-json
fi

# ---------- 4. disable proactive automations that could message you ----------
say "Disabling 'Proactive check' automations"
JOBS="$(oc cron list --all --json || true)"
IDS="$(printf '%s' "$JOBS" | "$PYTHON" -I -c '
import json, sys
t = sys.stdin.read()
try:
    d = json.loads(t[t.index("{"):])
except Exception:
    sys.exit(0)
for j in d.get("jobs", []):
    if j.get("enabled") and str(j.get("name", "")).lower().startswith("proactive check"):
        print(j["id"])
')"
if [[ -z "$IDS" ]]; then echo "None enabled."; fi
for id in $IDS; do run openclaw cron disable "$id" >/dev/null && echo "Disabled $id"; done

# ---------- 5. restart + verify plugin, then switch groups to archive mode ----------
if (( DRY_RUN )); then
  say "[dry-run] would restart the gateway, verify the plugin hooks, then set requireMention=false"
else
  say "Restarting the OpenClaw gateway"
  oc gateway restart || warn "Gateway restart failed; start it with 'openclaw gateway start' and re-run."
  say "Verifying the plugin is loaded"
  ok=0
  for _ in $(seq 1 18); do
    if oc plugins inspect wa-archive --runtime --json | "$PYTHON" -I -c '
import json, sys
t = sys.stdin.read()
d = json.loads(t[t.index("{"):])
hooks = {h.get("name") for h in d.get("typedHooks", [])}
ok = d.get("plugin", {}).get("status") == "loaded" and {"before_dispatch", "message_sending"} <= hooks
sys.exit(0 if ok else 1)' 2>/dev/null; then ok=1; break; fi
    sleep 5
  done
  (( ok )) || die "wa-archive plugin did not load with its hooks. Groups were left mention-only (safe). Check: openclaw plugins inspect wa-archive --runtime --json"
  echo "Plugin loaded with before_dispatch and message_sending hooks."
  say "Switching groups to archive mode (every message is saved; the agent never runs on them)"
  oc config set 'channels.whatsapp.groups["*"].requireMention' false --strict-json
fi

# ---------- database (same schema the plugin uses; safe to repeat) ----------
say "Preparing the archive database"
if (( DRY_RUN )); then
  echo "[dry-run] $PYTHON -I $ARCHIVE_DIR/archive_db.py init"
else
  "$PYTHON" -I "$ARCHIVE_DIR/archive_db.py" init
fi

# ---------- 6. Claude desktop connector ----------
say "Adding the whatsapp-archive connector to Claude desktop ($CLAUDE_CONFIG)"
"$PYTHON" -I - "$CLAUDE_CONFIG" "$PYTHON" "$ARCHIVE_DIR/whatsapp_mcp.py" "$DRY_RUN" "$STAMP" <<'PY'
import json, os, shutil, sys
path, python, server, dry, stamp = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4] == "1", sys.argv[5]
cfg = {}
if os.path.exists(path):
    with open(path, encoding="utf-8") as f:
        cfg = json.load(f)
entry = {"command": python, "args": ["-I", server]}
if cfg.get("mcpServers", {}).get("whatsapp-archive") == entry:
    print("Already configured.")
    sys.exit(0)
cfg.setdefault("mcpServers", {})["whatsapp-archive"] = entry
if dry:
    print("[dry-run] would set mcpServers.whatsapp-archive =", json.dumps(entry))
    sys.exit(0)
os.makedirs(os.path.dirname(path), exist_ok=True)
if os.path.exists(path):
    shutil.copy2(path, f"{path}.bak-{stamp}")
tmp = path + ".tmp"
with open(tmp, "w", encoding="utf-8") as f:
    json.dump(cfg, f, indent=2)
os.chmod(tmp, 0o600)
os.replace(tmp, path)
print("Added mcpServers.whatsapp-archive.")
PY

say "Done$( (( DRY_RUN )) && echo ' (dry run: nothing was changed)')"
[[ -n "${WA_FROM_INSTALLER:-}" ]] && exit 0
cat <<EOF
Next:
  1. Fully quit and reopen the Claude desktop app so it loads the connector.
  2. Send a message in any WhatsApp group, then check it was saved:
       $PYTHON $ARCHIVE_DIR/archive_db.py status
  3. In a Claude chat ask: "Summarize today's WhatsApp groups."
EOF
