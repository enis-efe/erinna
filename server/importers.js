// Importe, die ohne KI funktionieren: Kalender (.ics / Abo-URL) und Kontakte-Geburtstage (.vcf).
import { today } from "./dates.js";

function unfold(text) {
  return text.replace(/\r\n/g, "\n").replace(/\n[ \t]/g, "");
}
const unesc = (s = "") => s.replace(/\\n/gi, "\n").replace(/\\,/g, ",").replace(/\;/g, ";").replace(/\\\\/g, "\\");

function parseDateTime(value) {
  // 20261203, 20261203T101500, 20261203T091500Z
  const m = value.match(/^(\d{4})(\d{2})(\d{2})(?:T(\d{2})(\d{2})(\d{2})?(Z)?)?/);
  if (!m) return { date: null, time: null };
  if (!m[4]) return { date: `${m[1]}-${m[2]}-${m[3]}`, time: null };
  let dt = new Date(+m[1], +m[2] - 1, +m[3], +m[4], +m[5]);
  if (m[7]) dt = new Date(Date.UTC(+m[1], +m[2] - 1, +m[3], +m[4], +m[5]));
  const pad = (n) => String(n).padStart(2, "0");
  return { date: `${dt.getFullYear()}-${pad(dt.getMonth() + 1)}-${pad(dt.getDate())}`, time: `${pad(dt.getHours())}:${pad(dt.getMinutes())}` };
}

/** Liest Termine aus einer iCalendar-Datei. Nur kommende Termine (ab heute, max. 1 Jahr). */
export function parseIcs(text, ref = today()) {
  const out = [];
  const limit = `${+ref.slice(0, 4) + 1}${ref.slice(4)}`;
  for (const block of unfold(text).split("BEGIN:VEVENT").slice(1)) {
    const body = block.split("END:VEVENT")[0];
    const get = (key) => {
      const m = body.match(new RegExp(`^${key}(?:;[^:\\n]*)?:(.*)$`, "m"));
      return m ? m[1].trim() : null;
    };
    const start = get("DTSTART");
    if (!start) continue;
    const s = parseDateTime(start);
    const e = get("DTEND") ? parseDateTime(get("DTEND")) : { time: null };
    const rrule = get("RRULE") || "";
    const recurrence = /FREQ=YEARLY/.test(rrule) ? "yearly" : /FREQ=MONTHLY/.test(rrule) ? "monthly" : /FREQ=WEEKLY/.test(rrule) ? "weekly" : "none";
    if (!s.date || (recurrence === "none" && (s.date < ref || s.date > limit))) continue;
    const title = unesc(get("SUMMARY") || "Termin");
    const desc = unesc(get("DESCRIPTION") || "");
    const location = unesc(get("LOCATION") || "");
    const all = `${title} ${desc}`;
    const category = /geburtstag|birthday/i.test(all) ? "geburtstag"
      : /arzt|praxis|zahn/i.test(all) ? "gesundheit"
      : /klausur|vorlesung|prüfung|seminar/i.test(all) ? "uni"
      : /flug|zug|hotel/i.test(all) ? "reise" : "termin";
    out.push({
      uid: "ics:" + (get("UID") || `${s.date}-${title}`),
      type: "event", category, title, details: [location, desc].filter(Boolean).join(" · "),
      date: s.date, time: s.time, end_time: e.time, date_kind: "exact",
      recurrence: category === "geburtstag" && recurrence === "none" ? "yearly" : recurrence,
      priority: "normal", goal_amount_eur: null, confidence: 1,
      quote: location ? `${title} (${location})` : title,
    });
  }
  return out;
}

/** Liest Geburtstage aus einer vCard-Datei (Kontakte-Export vom Handy, Google oder iCloud). */
export function parseVcf(text, ref = today()) {
  const out = [];
  for (const card of unfold(text).split("BEGIN:VCARD").slice(1)) {
    const fn = card.match(/^FN(?:;[^:\n]*)?:(.*)$/m)?.[1]?.trim();
    const bday = card.match(/^BDAY(?:;[^:\n]*)?:(.*)$/m)?.[1]?.trim();
    if (!fn || !bday) continue;
    // 1999-03-14, 19990314, --0314
    const m = bday.match(/^(?:(\d{4})|--)-?(\d{2})-?(\d{2})/);
    if (!m) continue;
    const y = +ref.slice(0, 4);
    let date = `${y}-${m[2]}-${m[3]}`;
    if (date < ref) date = `${y + 1}-${m[2]}-${m[3]}`;
    const age = m[1] ? +date.slice(0, 4) - +m[1] : null;
    out.push({
      uid: `vcf:${fn}:${m[2]}${m[3]}`,
      type: "event", category: "geburtstag", title: `Geburtstag ${unesc(fn)}`,
      details: age ? `wird ${age}` : "", date, time: null, end_time: null, date_kind: "exact",
      recurrence: "yearly", priority: "normal", goal_amount_eur: null, confidence: 1,
      quote: age ? `${unesc(fn)} wird ${age}` : unesc(fn),
    });
  }
  return out;
}
