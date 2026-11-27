#!/usr/bin/env python3
"""Summarize one day of archived WhatsApp group messages.

Messages are written to messages.db (table wa_messages) by the OpenClaw
`wa-archive` plugin in ./openclaw-plugin. This script only reads the database
and writes a Markdown digest to ./summaries; it never touches WhatsApp.

Usage: summarize_today.py [YYYY-MM-DD]   (defaults to today, local time)
"""
import glob
import json
import os
import shutil
import sqlite3
import subprocess
import sys
from collections import defaultdict
from datetime import datetime

BASE_DIR = os.path.expanduser("~/WhatsAppArchive")
DB_PATH = os.path.join(BASE_DIR, "messages.db")
SUMMARY_DIR = os.path.join(BASE_DIR, "summaries")
CLAUDE_FALLBACKS = [
    os.path.expanduser("~/.local/bin/claude"),
    "/opt/homebrew/bin/claude",
    "/usr/local/bin/claude",
] + sorted(glob.glob(os.path.expanduser("~/.nvm/versions/node/*/bin/claude")), reverse=True)

# Optional readable group names, shared with the connector: {"<jid>@g.us": "Name"}
try:
    with open(os.path.join(BASE_DIR, "group_names.json"), encoding="utf-8") as _f:
        GROUP_NAMES = json.load(_f)
except (FileNotFoundError, ValueError):
    GROUP_NAMES = {}


def find_claude():
    path = shutil.which("claude")
    if path:
        return path
    for candidate in CLAUDE_FALLBACKS:
        if os.access(candidate, os.X_OK):
            return candidate
    sys.exit("claude CLI not found on PATH; install Claude Code first.")


def load_messages(day):
    if not os.path.exists(DB_PATH):
        return []
    conn = sqlite3.connect(f"file:{DB_PATH}?mode=ro", uri=True)
    try:
        has_table = conn.execute(
            "SELECT 1 FROM sqlite_master WHERE type='table' AND name='wa_messages'"
        ).fetchone()
        if not has_table:
            return []
        return conn.execute(
            """SELECT chat_jid, group_name, COALESCE(sender_name, sender_id, 'Unknown'), body, ts_ms
               FROM wa_messages WHERE date_local = ? ORDER BY ts_ms, id""",
            (day,),
        ).fetchall()
    finally:
        conn.close()


def main():
    day = sys.argv[1] if len(sys.argv) > 1 else datetime.now().strftime("%Y-%m-%d")
    rows = load_messages(day)
    if not rows:
        print(f"No WhatsApp group messages recorded for {day}.")
        return

    grouped = defaultdict(list)
    names = {}
    for jid, group_name, sender, body, ts_ms in rows:
        names.setdefault(jid, GROUP_NAMES.get(jid) or group_name or jid)
        when = datetime.fromtimestamp(ts_ms / 1000).strftime("%H:%M")
        grouped[jid].append(f"[{when}] {sender}: {body}")

    blocks = [
        f"=== GROUP: {names[jid]} ({len(msgs)} messages) ===\n" + "\n".join(msgs)
        for jid, msgs in grouped.items()
    ]
    prompt = (
        f"Summarize the WhatsApp group conversations from {day} below.\n"
        "Create one Markdown section per group (use the group name as the heading).\n"
        "For each group include:\n"
        "- **Key Topics** (bullet points)\n"
        "- **Decisions Made**\n"
        "- **Action Items & Owners**\n"
        "Be concise and factual, omit small talk, and write 'None' for empty sections.\n"
        "Output only the summary.\n\n" + "\n\n".join(blocks)
    )

    # Prompt goes over stdin so long days don't hit the argv size limit.
    result = subprocess.run(
        [find_claude(), "-p", "--model", "sonnet"],
        input=prompt,
        capture_output=True,
        text=True,
    )
    if result.returncode != 0 or not result.stdout.strip():
        sys.exit(f"claude failed (exit {result.returncode}): {result.stderr.strip()[:500]}")

    os.makedirs(SUMMARY_DIR, exist_ok=True)
    out_file = os.path.join(SUMMARY_DIR, f"{day}.md")
    with open(out_file, "w", encoding="utf-8") as f:
        f.write(
            f"# WhatsApp Daily Digest — {day}\n\n"
            f"_{len(rows)} messages across {len(grouped)} group(s)._\n\n"
            + result.stdout.strip()
            + "\n"
        )

    # Notify locally only (never touches WhatsApp).
    if os.environ.get("DISPLAY") or os.environ.get("WAYLAND_DISPLAY"):
        subprocess.run(["notify-send", "WhatsApp Daily Digest Ready", f"Saved to {out_file}"], check=False)
        subprocess.run(["xdg-open", out_file], check=False)

    print(f"Summary saved to {out_file}")


if __name__ == "__main__":
    main()
