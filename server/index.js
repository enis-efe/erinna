// Erinna – Server: nimmt Nachrichten aus allen Quellen an, erkennt Aufgaben/Termine/Ziele,
// liefert die Web-App, ein Kalender-Abo und schickt täglich Push-Erinnerungen.
import express from "express";
import webpush from "web-push";
import fs from "node:fs";
import path from "node:path";
import { getDb, save, reset } from "./store.js";
import { ingest, digest, addItems, rollRecurring } from "./planner.js";
import { buildIcs } from "./ics.js";
import { extractorName, canReadFiles } from "./extract.js";
import { parseIcs, parseVcf } from "./importers.js";
import { pollMail, mailConfigured } from "./mail.js";
import { today, addDays } from "./dates.js";

process.env.TZ ||= "Europe/Berlin";
const PORT = Number(process.env.PORT || 3000);
const API_TOKEN = process.env.ERINNA_TOKEN || ""; // optional: schützt /api/ingest für Android-App, Kurzbefehle, Bots
const DATA_DIR = process.env.ERINNA_DATA_DIR || path.resolve("data");

// ---------- Web Push (VAPID-Schlüssel werden beim ersten Start erzeugt) ----------
const vapidFile = path.join(DATA_DIR, "vapid.json");
fs.mkdirSync(DATA_DIR, { recursive: true });
let vapid;
try { vapid = JSON.parse(fs.readFileSync(vapidFile, "utf8")); } catch {
  vapid = webpush.generateVAPIDKeys();
  fs.writeFileSync(vapidFile, JSON.stringify(vapid));
}
webpush.setVapidDetails("mailto:push@erinna.invalid", vapid.publicKey, vapid.privateKey);

async function pushAll(payload) {
  const db = getDb();
  const dead = [];
  await Promise.all(db.subscriptions.map(async (sub) => {
    try { await webpush.sendNotification(sub, JSON.stringify(payload)); }
    catch (e) { if (e.statusCode === 404 || e.statusCode === 410) dead.push(sub.endpoint); }
  }));
  if (dead.length) { db.subscriptions = db.subscriptions.filter((s) => !dead.includes(s.endpoint)); save(); }
  return db.subscriptions.length;
}

// ---------- App ----------
const app = express();
app.use(express.json({ limit: "20mb" })); // Fotos und PDFs kommen als Base64
app.use(express.static(path.resolve("public")));

const requireToken = (req, res, next) => {
  if (!API_TOKEN) return next();
  const t = req.get("authorization")?.replace(/^Bearer\s+/i, "") || req.get("x-telegram-bot-api-secret-token") || req.query.token;
  return t === API_TOKEN ? next() : res.status(401).json({ error: "Falscher oder fehlender Token" });
};

// Welche Quellen angebunden sind (für die Seitenleiste in der App)
function sourcesStatus() {
  const db = getDb();
  const count = (src) => db.items.filter((i) => i.status === "open" && (i.sources || [i.source]).includes(src)).length;
  const seen = (src) => db.messages.some((m) => m.source === src) || db.items.some((i) => i.source === src);
  return [
    { id: "WhatsApp", label: "WhatsApp", how: "Android-App liest neue Nachrichten", on: seen("WhatsApp") },
    { id: "Telegram", label: "Telegram", how: "Android-App oder Telegram-Bot", on: seen("Telegram") },
    { id: "SMS", label: "SMS & Signal", how: "Android-App", on: seen("SMS") || seen("Signal") },
    { id: "E-Mail", label: "E-Mail", how: mailConfigured() ? `Postfach wird alle 5 Min. gelesen${db.settings.mail?.error ? " (Fehler: " + db.settings.mail.error + ")" : ""}` : "Postfach per IMAP verbinden (siehe README)", on: mailConfigured() || seen("E-Mail") },
    { id: "Kalender", label: "Kalender", how: `${(db.settings.calendarUrls || []).length} Abo(s), .ics-Import`, on: seen("Kalender") },
    { id: "Kontakte", label: "Geburtstage", how: "Kontakte als .vcf importieren", on: seen("Kontakte") },
    { id: "Notizen", label: "Notizen", how: "Teilen-Menü, Kurzbefehl, Obsidian/Keep geplant", on: seen("Notizen") },
    { id: "Foto", label: "Fotos & Briefe", how: canReadFiles() ? "Foto oder Screenshot hochladen" : "braucht KI-Schlüssel", on: seen("Foto") },
    { id: "PDF", label: "PDFs & Verträge", how: canReadFiles() ? "Rechnung, Vertrag, Ticket hochladen" : "braucht KI-Schlüssel", on: seen("PDF") },
    { id: "Sprache", label: "Sprachnotiz", how: "Mikrofon-Knopf in der App", on: seen("Sprache") },
  ].map((x) => ({ ...x, count: count(x.id) }));
}

app.get("/api/status", (req, res) => {
  const db = getDb();
  res.json({
    extractor: extractorName(), canReadFiles: canReadFiles(), items: db.items.length, messages: db.messages.length,
    subscriptions: db.subscriptions.length, settings: db.settings, vapidPublicKey: vapid.publicKey, sources: sourcesStatus(),
  });
});

app.get("/api/items", (req, res) => { rollRecurring(); res.json(getDb().items); });
app.get("/api/messages", (req, res) => res.json(getDb().messages.slice(0, 100)));
app.get("/api/digest", (req, res) => res.json(digest()));

// Eingang für alle Quellen: Android-Benachrichtigungen, Teilen-Menü, iOS-Kurzbefehl, Mail-Weiterleitung ...
app.post("/api/ingest", requireToken, async (req, res) => {
  const { source, sender, text, receivedAt } = req.body || {};
  if (!text) return res.status(400).json({ error: "text fehlt" });
  const result = await ingest({ source, sender, text, receivedAt });
  res.json(result);
});

// Dateien: Foto/Screenshot (Brief, Strafzettel, Chat), PDF (Rechnung, Vertrag, Ticket), .ics (Kalender), .vcf (Kontakte)
app.post("/api/upload", requireToken, async (req, res) => {
  const { filename = "", mediaType = "", data, text = "" } = req.body || {};
  if (!data) return res.status(400).json({ error: "data fehlt" });
  const name = filename.toLowerCase();
  const raw = () => Buffer.from(data, "base64").toString("utf8");
  if (name.endsWith(".ics") || mediaType === "text/calendar") {
    const items = addItems(parseIcs(raw()), { source: "Kalender" });
    return res.json({ items, note: `${items.length} Termine aus dem Kalender übernommen` });
  }
  if (name.endsWith(".vcf") || /vcard/.test(mediaType)) {
    const items = addItems(parseVcf(raw()), { source: "Kontakte" });
    return res.json({ items, note: `${items.length} Geburtstage übernommen` });
  }
  if (/^image\/(png|jpe?g|gif|webp)$/.test(mediaType) || mediaType === "application/pdf") {
    if (!canReadFiles()) return res.status(422).json({ error: "Fotos und PDFs kann Erinna nur mit KI-Schlüssel lesen (ANTHROPIC_API_KEY setzen)." });
    const source = mediaType === "application/pdf" ? "PDF" : "Foto";
    const result = await ingest({ source, sender: filename, text, label: filename || source, attachments: [{ mediaType: mediaType === "image/jpg" ? "image/jpeg" : mediaType, data }] });
    return res.json(result);
  }
  if (mediaType.startsWith("text/") || name.endsWith(".txt") || name.endsWith(".md")) {
    return res.json(await ingest({ source: "Notizen", sender: filename, text: raw() }));
  }
  res.status(415).json({ error: "Dateityp wird noch nicht unterstützt" });
});

// Kalender-Abos (Google: "Privatadresse im iCal-Format", Uni-Stundenplan, Outlook) regelmäßig einlesen
async function syncCalendars() {
  const urls = getDb().settings.calendarUrls || [];
  let total = 0;
  for (const url of urls) {
    try {
      const r = await fetch(url.replace(/^webcal:/, "https:"));
      if (!r.ok) throw new Error("HTTP " + r.status);
      total += addItems(parseIcs(await r.text()), { source: "Kalender" }).length;
    } catch (e) { console.warn("[erinna] Kalender-Abo fehlgeschlagen:", url, e.message); }
  }
  return total;
}
app.post("/api/sources/calendar", async (req, res) => {
  const url = String(req.body?.url || "").trim();
  if (!/^(https?|webcal):\/\//.test(url)) return res.status(400).json({ error: "Bitte eine https:// oder webcal:// Adresse angeben" });
  const s = getDb().settings;
  s.calendarUrls = [...new Set([...(s.calendarUrls || []), url])];
  save();
  const n = await syncCalendars();
  res.json({ ok: true, imported: n });
});
app.post("/api/sources/mail/check", async (req, res) => res.json(await pollMail()));

// Telegram-Bot-Webhook: Nachrichten an den Bot (oder weitergeleitete Nachrichten) landen hier.
app.post("/webhooks/telegram", requireToken, async (req, res) => {
  const msg = req.body?.message || req.body?.channel_post;
  const text = msg?.text || msg?.caption;
  if (text) {
    const fwd = msg.forward_origin?.sender_user?.first_name || msg.forward_from?.first_name;
    await ingest({ source: "Telegram", sender: fwd || msg.from?.first_name || "", text, receivedAt: new Date((msg.date || Date.now() / 1000) * 1000).toISOString() });
  }
  res.json({ ok: true });
});

app.patch("/api/items/:id", (req, res) => {
  const item = getDb().items.find((i) => i.id === req.params.id);
  if (!item) return res.status(404).end();
  const { status, snoozeDays, title, date, time } = req.body || {};
  if (status) item.status = status;
  if (snoozeDays) item.snoozedUntil = addDays(today(), Number(snoozeDays));
  if (title !== undefined) item.title = title;
  if (date !== undefined) item.date = date || null;
  if (time !== undefined) item.time = time || null;
  item.updatedAt = new Date().toISOString();
  save();
  res.json(item);
});

app.put("/api/settings", (req, res) => {
  const s = getDb().settings;
  if (req.body?.digestTime && /^\d{2}:\d{2}$/.test(req.body.digestTime)) s.digestTime = req.body.digestTime;
  if (typeof req.body?.name === "string") s.name = req.body.name.slice(0, 40);
  save();
  res.json(s);
});

app.post("/api/push/subscribe", (req, res) => {
  const sub = req.body;
  if (!sub?.endpoint) return res.status(400).end();
  const db = getDb();
  if (!db.subscriptions.some((s) => s.endpoint === sub.endpoint)) db.subscriptions.push(sub);
  save();
  res.json({ ok: true });
});

app.post("/api/push/test", async (req, res) => {
  const d = digest();
  const n = await pushAll({ title: d.title, body: d.body, url: "/" });
  res.json({ sent: n, digest: d });
});

app.post("/api/demo/reset", async (req, res) => {
  reset();
  await seed();
  res.json({ ok: true });
});

app.get("/calendar.ics", (req, res) => {
  res.type("text/calendar; charset=utf-8").send(buildIcs());
});

// ---------- Regelmäßige Abrufe ----------
setInterval(syncCalendars, 60 * 60_000);
setInterval(pollMail, 5 * 60_000);
if (mailConfigured()) setTimeout(pollMail, 3000);

// ---------- Tägliches Briefing ----------
setInterval(async () => {
  const db = getDb();
  const now = new Date();
  const hhmm = `${String(now.getHours()).padStart(2, "0")}:${String(now.getMinutes()).padStart(2, "0")}`;
  if (hhmm >= db.settings.digestTime && db.settings.lastDigestDate !== today()) {
    db.settings.lastDigestDate = today();
    save();
    const d = digest();
    const n = await pushAll({ title: d.title, body: d.body, url: "/" });
    console.log(`[erinna] Briefing an ${n} Gerät(e) geschickt: ${d.title}`);
  }
}, 30_000);

// ---------- Demo-Daten beim ersten Start ----------
async function seed() {
  const t = today();
  const dm = (n) => { const [, m, d] = addDays(t, n).split("-"); return `${Number(d)}.${Number(m)}.`; };
  const ics = (n) => addDays(t, n).replace(/-/g, "");
  const samples = [
    { source: "WhatsApp", sender: "Papa", text: "Ja, wir müssen Reifen wechseln. Am besten diese Woche noch." },
    { source: "Telegram", sender: "Mama", text: "Du musst noch Wasser holen gehen!" },
    { source: "Notizen", sender: "", text: `${dm(3)} Arzttermin um 10:15 bei Dr. Weber` },
    { source: "Notizen", sender: "", text: "Ziel: Auto kaufen bis November, 30.000 Euro" },
    { source: "E-Mail", sender: "Stadtwerke Langen", text: `Betreff: Ihre Rechnung\n\nRechnung Nr. 4711: Bitte zahlen Sie 84,20 € bis zum ${dm(9)}` },
    { source: "E-Mail", sender: "DHL", text: `Betreff: Ihre Sendung kommt\n\nIhre Sendung wird voraussichtlich am ${dm(1)} zugestellt.` },
    { source: "E-Mail", sender: "Lufthansa", text: `Betreff: Buchungsbestätigung\n\nDein Flug LH1300 nach Istanbul am ${dm(21)} um 07:35` },
    { source: "E-Mail", sender: "McFit", text: `Betreff: Deine Mitgliedschaft\n\nKündigungsfrist für deine Mitgliedschaft endet am ${dm(40)}` },
    { source: "WhatsApp", sender: "Lisa", text: "Treffen am Samstag um 19:30 bei mir, bring Getränke mit" },
    { source: "WhatsApp", sender: "Ali", text: "Bro, hast du GTA schon durch? 😂" },
  ];
  for (const s of samples) await ingest(s);
  addItems(parseIcs([
    "BEGIN:VCALENDAR",
    "BEGIN:VEVENT", "UID:demo-pruefung", `DTSTART:${ics(2)}T090000`, `DTEND:${ics(2)}T110000`, "SUMMARY:Prüfung Wirtschaftsinformatik", "LOCATION:Frankfurt UAS", "END:VEVENT",
    "BEGIN:VEVENT", "UID:demo-vorlesung", `DTSTART:${ics(-1)}T140000`, `DTEND:${ics(-1)}T153000`, "RRULE:FREQ=WEEKLY", "SUMMARY:Vorlesung Datenbanken", "LOCATION:Gebäude 4", "END:VEVENT",
    "BEGIN:VEVENT", "UID:demo-schicht", `DTSTART:${ics(4)}T080000`, `DTEND:${ics(4)}T140000`, "SUMMARY:Schicht", "END:VEVENT",
    "END:VCALENDAR",
  ].join("\r\n")), { source: "Kalender" });
  const [, bm, bd] = addDays(t, 10).split("-");
  addItems(parseVcf(`BEGIN:VCARD\nFN:Mama\nBDAY:1975-${bm}-${bd}\nEND:VCARD\nBEGIN:VCARD\nFN:Ali\nBDAY:--${addDays(t, 25).slice(5).replace("-", "")}\nEND:VCARD`), { source: "Kontakte" });
  rollRecurring();
}

if (!getDb().messages.length && process.env.ERINNA_SEED !== "0") await seed();

app.listen(PORT, () => {
  console.log(`\n  Erinna läuft auf http://localhost:${PORT}`);
  console.log(`  Erkennung: ${extractorName()}`);
  console.log(`  Kalender-Abo: http://localhost:${PORT}/calendar.ics\n`);
});
