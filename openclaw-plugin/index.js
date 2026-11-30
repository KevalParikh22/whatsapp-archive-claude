// wa-archive: read-only WhatsApp group archive for OpenClaw.
//
// 1. before_dispatch  -> archive the group message, then claim it ({handled:true})
//                        so the model never runs on WhatsApp traffic.
// 2. message_received -> archive with richer metadata (sender name, group subject).
// 3. message_sending  -> cancel EVERY outbound WhatsApp send (replies, automations,
//                        agent tools), and record the attempt for auditing.
//
// Claim hooks fail open (a thrown error lets the agent run), so every handler
// catches its own errors and always returns its blocking decision.

import { createRequire } from "node:module";
import { homedir } from "node:os";
import { join } from "node:path";
import { definePluginEntry } from "openclaw/plugin-sdk/plugin-entry";

const DB_PATH = join(homedir(), "WhatsAppArchive", "messages.db");
const CHANNEL = "whatsapp";

// OpenClaw runs on Node (CLI installs) or Bun (macOS menu bar app, Windows desktop app).
// Use Node's built-in node:sqlite when present, otherwise Bun's bun:sqlite. Both support
// exec() and prepare().run(...positional params), which is all this plugin uses.
const requireBuiltin = createRequire(import.meta.url);
function openSqlite(path) {
  try {
    const { DatabaseSync } = requireBuiltin("node:sqlite");
    if (typeof DatabaseSync === "function") return new DatabaseSync(path);
  } catch {}
  const { Database } = requireBuiltin("bun:sqlite");
  return new Database(path);
}

let db = null;
function getDb() {
  if (db) return db;
  const conn = openSqlite(DB_PATH);
  conn.exec(`
    PRAGMA journal_mode = WAL;
    PRAGMA busy_timeout = 5000;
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
  `);
  db = conn;
  return db;
}

function toMs(ts) {
  if (ts instanceof Date) return ts.getTime();
  const n = Number(ts);
  if (!Number.isFinite(n) || n <= 0) return Date.now();
  return n < 1e12 ? Math.round(n * 1000) : Math.round(n);
}

function localDate(ms) {
  // en-CA formats as YYYY-MM-DD in the Gateway's local time zone.
  return new Date(ms).toLocaleDateString("en-CA");
}

function groupJidFrom(...candidates) {
  for (const c of candidates) {
    if (typeof c !== "string") continue;
    const m = c.match(/(\d[\d-]*@g\.us)/);
    if (m) return m[1];
  }
  return null;
}

function str(v) {
  return typeof v === "string" && v.trim() ? v.trim() : null;
}

function archive({ source, chatJid, messageId, ts, senderId, senderName, groupName, body, media }) {
  const text = str(body) ?? (media ? "[media]" : null);
  if (!chatJid || !text) return;
  const tsMs = toMs(ts);
  const key = messageId ? `${chatJid}:${messageId}` : `${chatJid}:${tsMs}:${senderId ?? ""}:${text.slice(0, 80)}`;
  getDb()
    .prepare(`
      INSERT INTO wa_messages
        (message_key, ts_ms, date_local, chat_jid, group_name, sender_id, sender_name, body, media_json, source, captured_at_ms)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
      ON CONFLICT(message_key) DO UPDATE SET
        sender_name = COALESCE(wa_messages.sender_name, excluded.sender_name),
        group_name  = COALESCE(wa_messages.group_name,  excluded.group_name),
        sender_id   = COALESCE(wa_messages.sender_id,   excluded.sender_id),
        media_json  = COALESCE(wa_messages.media_json,  excluded.media_json)
    `)
    .run(
      key,
      tsMs,
      localDate(tsMs),
      chatJid,
      str(groupName),
      str(senderId),
      str(senderName),
      text,
      media ? JSON.stringify(media) : null,
      source,
      Date.now(),
    );
}

export default definePluginEntry({
  id: "wa-archive",
  name: "WhatsApp Archive (read-only)",
  description: "Archive WhatsApp group messages locally; never run the agent on or send to WhatsApp.",
  register(api) {
    const log = api.logger ?? console;
    const warn = (msg, err) => {
      try {
        log.warn?.(`[wa-archive] ${msg}: ${err?.message ?? err}`);
      } catch {}
    };

    // Archive + claim: the model never runs on WhatsApp messages.
    api.on("before_dispatch", (event, ctx) => {
      const channel = ctx?.channelId ?? event?.channel;
      if (channel !== CHANNEL) return undefined;
      try {
        const chatJid = groupJidFrom(ctx?.conversationId, event?.sessionKey, ctx?.sessionKey);
        if (chatJid) {
          archive({
            source: "before_dispatch",
            chatJid,
            messageId: event?.messageId ?? ctx?.messageId,
            ts: event?.timestamp,
            senderId: event?.senderId ?? ctx?.senderId,
            body: event?.content ?? event?.body,
          });
        }
      } catch (err) {
        warn("before_dispatch archive failed", err);
      }
      return { handled: true };
    });

    // Richer metadata (sender name, group subject) when the channel emits it.
    api.on("message_received", (event, ctx) => {
      try {
        if ((ctx?.channelId ?? CHANNEL) !== CHANNEL) return;
        const md = event?.metadata ?? {};
        const chatJid = groupJidFrom(ctx?.conversationId, event?.from, ctx?.sessionKey);
        if (!chatJid) return;
        archive({
          source: "message_received",
          chatJid,
          messageId: event?.messageId ?? ctx?.messageId,
          ts: event?.timestamp,
          senderId: md.senderE164 ?? md.senderId ?? event?.senderId,
          senderName: md.senderName ?? md.senderUsername,
          groupName: md.channelName ?? md.groupSubject ?? md.topicName,
          body: event?.content,
          media: Array.isArray(event?.media) && event.media.length ? event.media.map((m) => ({ kind: m.kind, contentType: m.contentType })) : null,
        });
      } catch (err) {
        warn("message_received archive failed", err);
      }
    });

    // Hard outbound block for WhatsApp, whatever tried to send.
    api.on("message_sending", (event, ctx) => {
      if (ctx?.channelId !== CHANNEL) return undefined;
      try {
        getDb()
          .prepare("INSERT INTO wa_outbound_blocked (blocked_at, to_target, session_key, content) VALUES (?, ?, ?, ?)")
          .run(new Date().toISOString(), String(event?.to ?? ""), ctx?.sessionKey ?? null, String(event?.content ?? "").slice(0, 2000));
      } catch (err) {
        warn("outbound audit failed", err);
      }
      return { cancel: true, cancelReason: "wa-archive: WhatsApp is read-only" };
    });
  },
});
