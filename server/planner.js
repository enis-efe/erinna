// Plant, woran Erinna dich heute erinnert, und baut das tägliche Briefing.
import { getDb, save, id } from "./store.js";
import { extract } from "./extract.js";
import { today, daysBetween, humanDate, addDays } from "./dates.js";

// Erinnerungsplan: an wie vielen Tagen vorher Erinna im Briefing erinnert (pro Kategorie).
export const EVENT_REMINDER_DAYS = [7, 2, 1, 0];
export const REMINDER_PLAN = {
  termin: [7, 2, 1, 0], gesundheit: [7, 2, 1, 0], uni: [14, 7, 3, 2, 1, 0], reise: [7, 2, 1, 0],
  geburtstag: [7, 1, 0], paket: [1, 0],
  // Fristen weit in der Zukunft nerven sonst jeden Tag: vorher nur punktuell, die letzte Woche täglich
  zahlung: [14, 7], frist: [30, 14, 7], vertrag: [60, 30, 14, 7],
};

const norm = (s) => s.toLowerCase().normalize("NFKD").replace(/[^a-z0-9äöüß ]/g, "").replace(/\s+/g, " ").trim();

function similar(a, b) {
  const A = new Set(norm(a).split(" ")), B = new Set(norm(b).split(" "));
  const inter = [...A].filter((w) => B.has(w)).length;
  return inter / Math.max(1, Math.min(A.size, B.size));
}

export async function ingest({ source = "manuell", sender = "", text = "", receivedAt, attachments = [], label }) {
  if (!text.trim() && !attachments.length) return { message: null, items: [] };
  const db = getDb();
  const message = {
    id: id(), source, sender,
    text: text.trim() || label || "(Anhang)",
    hasAttachment: attachments.length > 0,
    receivedAt: receivedAt || new Date().toISOString(),
  };
  db.messages.unshift(message);
  db.messages = db.messages.slice(0, 500);

  const found = await extract({ ...message, text: text.trim(), attachments });
  const created = addItems(found, { source, sender, messageId: message.id });
  message.itemIds = created.map((i) => i.id);
  save();
  return { message, items: created };
}

/** Fügt erkannte Einträge hinzu und führt Doppelte zusammen. Auch für Kalender- und Kontakt-Importe. */
export function addItems(found, { source, sender = "", messageId = null }) {
  const db = getDb();
  const created = [];
  for (const f of found) {
    // Gleicher Import (z. B. Kalender-UID) -> aktualisieren statt doppelt anlegen
    const byUid = f.uid && db.items.find((i) => i.uid === f.uid);
    // Doppelte zusammenführen: gleiche Art, ähnlicher Titel, noch offen, gleiches oder fehlendes Datum
    const dupe = byUid || db.items.find((i) => i.status === "open" && i.type === f.type && similar(i.title, f.title) >= 0.75 && (!i.date || !f.date || i.date === f.date));
    if (dupe) {
      if (!byUid) {
        dupe.mentions = (dupe.mentions || 1) + 1;
        dupe.sources = [...new Set([...(dupe.sources || [dupe.source]), source])];
      }
      if (byUid) Object.assign(dupe, { title: f.title, date: f.date, time: f.time, endTime: f.end_time ?? null });
      if (!dupe.date && f.date) { dupe.date = f.date; dupe.dateKind = f.date_kind; }
      if (!dupe.time && f.time) dupe.time = f.time;
      dupe.updatedAt = new Date().toISOString();
      created.push(dupe);
      continue;
    }
    const item = {
      id: id(),
      uid: f.uid || null,
      type: f.type,
      category: f.category || (f.type === "goal" ? "ziel" : f.type === "event" ? "termin" : "aufgabe"),
      title: f.title,
      details: f.details,
      date: f.date,
      time: f.time,
      endTime: f.end_time || null,
      dateKind: f.date_kind,
      recurrence: f.recurrence || "none",
      priority: f.priority,
      goalAmount: f.goal_amount_eur ?? null,
      confidence: f.confidence,
      quote: f.quote,
      source,
      sources: [source],
      sender,
      messageId,
      status: "open",
      snoozedUntil: null,
      mentions: 1,
      createdAt: new Date().toISOString(),
      updatedAt: new Date().toISOString(),
    };
    db.items.push(item);
    created.push(item);
  }
  save();
  return created;
}

/** Wiederkehrende Einträge (Geburtstage) auf das nächste Datum schieben. */
export function rollRecurring(ref = today()) {
  let changed = false;
  for (const i of getDb().items) {
    if (!i.date || !i.recurrence || i.recurrence === "none") continue;
    while (i.date < ref) {
      if (i.recurrence === "yearly") { const [y, m, d] = i.date.split("-"); i.date = `${+y + 1}-${m}-${d}`; }
      else if (i.recurrence === "monthly") { const [y, m, d] = i.date.split("-").map(Number); const dt = new Date(y, m, d); i.date = `${dt.getFullYear()}-${String(dt.getMonth() + 1).padStart(2, "0")}-${String(dt.getDate()).padStart(2, "0")}`; }
      else if (i.recurrence === "weekly") i.date = addDays(i.date, 7);
      else break;
      if (i.status === "done") i.status = "open";
      changed = true;
    }
  }
  if (changed) save();
}

// Liefert für ein Element, ob und warum Erinna heute daran erinnert.
export function reminderFor(item, ref = today()) {
  if (item.status !== "open") return null;
  if (item.snoozedUntil && item.snoozedUntil > ref) return null;
  const days = item.date ? daysBetween(ref, item.date) : null;

  if (item.type === "event") {
    if (days === null || days < 0) return null;
    const plan = REMINDER_PLAN[item.category] || EVENT_REMINDER_DAYS;
    if (plan.includes(days) || (days <= 2 && item.category !== "paket")) {
      const when = humanDate(item.date, ref) + (item.time ? ` um ${item.time}` : "");
      return { level: days <= 1 ? "urgent" : "soon", text: `${item.title} ${when}`, days };
    }
    return null;
  }
  if (item.type === "goal") {
    let text = `Dein Ziel: ${item.title}`;
    if (days !== null && days >= 0) {
      text += ` (noch ${days} Tage)`;
      if (item.goalAmount) {
        const months = Math.max(1, Math.ceil(days / 30.4));
        text += `, das sind ca. ${Math.ceil(item.goalAmount / months).toLocaleString("de-DE")} € pro Monat`;
      }
    }
    return { level: "goal", text, days };
  }
  // Aufgaben: jeden Tag, bis sie erledigt sind
  if (days !== null && days < 0) return { level: "urgent", text: `${item.title} · überfällig seit ${-days} ${-days === 1 ? "Tag" : "Tagen"}`, days };
  if (days !== null && days > 7 && !(REMINDER_PLAN[item.category] || [14, 7]).includes(days)) return null;
  if (days !== null) return { level: days <= 1 ? "urgent" : days <= 7 ? "soon" : "normal", text: `${item.title} · ${item.dateKind === "deadline" ? "bis " : ""}${humanDate(item.date, ref)}`, days };
  const age = daysBetween(item.createdAt.slice(0, 10), ref);
  return { level: "normal", text: age > 0 ? `${item.title} · offen seit ${age} ${age === 1 ? "Tag" : "Tagen"}` : item.title, days };
}

export function digest(ref = today()) {
  rollRecurring(ref);
  const db = getDb();
  const rows = db.items
    .map((item) => ({ item, r: reminderFor(item, ref) }))
    .filter((x) => x.r);
  const order = { urgent: 0, soon: 1, normal: 2, goal: 3 };
  rows.sort((a, b) => order[a.r.level] - order[b.r.level] || (a.r.days ?? 999) - (b.r.days ?? 999));
  const todos = rows.filter((x) => x.item.type !== "goal");
  const goals = rows.filter((x) => x.item.type === "goal");
  const hour = new Date().getHours();
  const hello = hour < 11 ? "Guten Morgen" : hour < 18 ? "Hi" : "Guten Abend";
  const name = db.settings.name ? `, ${db.settings.name}` : "";
  let title, body;
  if (!todos.length && !goals.length) {
    title = `${hello}${name}! Heute ist nichts offen.`;
    body = "Genieß den Tag. Ich sage Bescheid, sobald etwas reinkommt.";
  } else {
    title = todos.length
      ? `${hello}${name}! Heute ${todos.length === 1 ? "steht 1 Sache" : `stehen ${todos.length} Sachen`} an.`
      : `${hello}${name}! Denk an dein Ziel.`;
    body = [...todos, ...goals].slice(0, 4).map((x) => x.r.text).join(" · ");
  }
  return { date: ref, title, body, rows: rows.map((x) => ({ id: x.item.id, type: x.item.type, level: x.r.level, text: x.r.text })) };
}
