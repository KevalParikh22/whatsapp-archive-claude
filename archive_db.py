#!/usr/bin/env python3
"""Create and check the WhatsApp archive database.

  python3 archive_db.py init     create ~/WhatsAppArchive/messages.db (safe to run again)
  python3 archive_db.py status   show where it is, how many messages per group, last activity

On Windows use:  py -3 archive_db.py status

The OpenClaw `wa-archive` plugin writes messages into this database; the Claude
connector (whatsapp_mcp.py) reads it. Nothing else is needed: SQLite is built into
Python and Node.js. The schema below must stay identical to openclaw-plugin/index.js.
"""
import json
import os
import sqlite3
import sys
from datetime import datetime

BASE_DIR = os.path.expanduser("~/WhatsAppArchive")
DB_PATH = os.path.join(BASE_DIR, "messages.db")
NAMES_PATH = os.path.join(BASE_DIR, "group_names.json")

SCHEMA = """
CREATE TABLE IF NOT EXISTS wa_messages (
  id             INTEGER PRIMARY KEY AUTOINCREMENT,
  message_key    TEXT UNIQUE NOT NULL,
  ts_ms          INTEGER NOT NULL,
  date_local     TEXT NOT NULL,
  chat_jid       TEXT NOT NULL,
  group_name     TEXT,
  sender_id      TEXT,
  sender_name    TEXT,
  body           TEXT NOT NULL,
  media_json     TEXT,
  source         TEXT NOT NULL,
  captured_at_ms INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_wa_date_chat ON wa_messages(date_local, chat_jid);
CREATE TABLE IF NOT EXISTS wa_outbound_blocked (
  id          INTEGER PRIMARY KEY AUTOINCREMENT,
  blocked_at  TEXT NOT NULL,
  to_target   TEXT,
  session_key TEXT,
  content     TEXT
);
"""


def init():
    os.makedirs(BASE_DIR, exist_ok=True)
    existed = os.path.exists(DB_PATH)
    conn = sqlite3.connect(DB_PATH)
    try:
        conn.execute("PRAGMA journal_mode = WAL")
        conn.executescript(SCHEMA)
        conn.commit()
        n = conn.execute("SELECT COUNT(*) FROM wa_messages").fetchone()[0]
    finally:
        conn.close()
    if not os.path.exists(NAMES_PATH):
        with open(NAMES_PATH, "w", encoding="utf-8") as f:
            f.write("{}\n")
    print(("Database ready" if existed else "Database created") + f": {DB_PATH} ({n} messages)")
    return 0


def status():
    if not os.path.exists(DB_PATH):
        print(f"No database yet at {DB_PATH}. Run: archive_db.py init")
        return 1
    try:
        with open(NAMES_PATH, encoding="utf-8") as f:
            names = json.load(f)
    except (FileNotFoundError, ValueError):
        names = {}
    conn = sqlite3.connect(f"file:{DB_PATH}?mode=ro", uri=True)
    try:
        tables = {r[0] for r in conn.execute("SELECT name FROM sqlite_master WHERE type='table'")}
        if "wa_messages" not in tables:
            print(f"{DB_PATH} exists but has no wa_messages table. Run: archive_db.py init")
            return 1
        size_kb = sum(os.path.getsize(p) for p in (DB_PATH, DB_PATH + "-wal") if os.path.exists(p)) // 1024
        total = conn.execute("SELECT COUNT(*) FROM wa_messages").fetchone()[0]
        today = datetime.now().strftime("%Y-%m-%d")
        print(f"Database: {DB_PATH} ({size_kb} KB)")
        print(f"Messages: {total} total")
        rows = conn.execute(
            """SELECT chat_jid, MAX(group_name), COUNT(*), SUM(date_local = ?), MAX(ts_ms)
               FROM wa_messages GROUP BY chat_jid ORDER BY MAX(ts_ms) DESC""",
            (today,),
        ).fetchall()
        if rows:
            print("Groups:")
            for jid, gname, n, n_today, last in rows:
                label = names.get(jid) or gname or "(unnamed)"
                print(f"  {label:<28} {n_today or 0:>5} today {n:>7} total   last {datetime.fromtimestamp(last / 1000):%Y-%m-%d %H:%M}   {jid}")
        else:
            print("No messages yet. Send a message in a WhatsApp group and check again in a minute.")
        blocked = conn.execute("SELECT COUNT(*) FROM wa_outbound_blocked").fetchone()[0] if "wa_outbound_blocked" in tables else 0
        if blocked:
            print(f"WARNING: {blocked} outbound WhatsApp send(s) were attempted and blocked (see table wa_outbound_blocked).")
        else:
            print("Outbound sends blocked: 0 (nothing tried to send to WhatsApp)")
    finally:
        conn.close()
    return 0


if __name__ == "__main__":
    cmd = sys.argv[1] if len(sys.argv) > 1 else "status"
    if cmd == "init":
        sys.exit(init())
    if cmd == "status":
        sys.exit(status())
    print(__doc__)
    sys.exit(2)
