// Kalender-Abo (iCalendar). Google Kalender, Apple Kalender und Outlook können diese URL abonnieren.
import { getDb } from "./store.js";
import { EVENT_REMINDER_DAYS, REMINDER_PLAN } from "./planner.js";

export const CATEGORY_EMOJI = { termin: "📅", gesundheit: "🩺", uni: "🎓", reise: "✈️", geburtstag: "🎂", paket: "📦", zahlung: "💶", frist: "⏰", vertrag: "📄", ziel: "🎯", aufgabe: "✅" };

const esc = (s = "") => String(s).replace(/\\/g, "\\\\").replace(/;/g, "\;").replace(/,/g, "\\,").replace(/\n/g, "\\n");
const stamp = (d = new Date()) => d.toISOString().replace(/[-:]/g, "").replace(/\.\d{3}/, "");
const fold = (line) => line.match(/.{1,73}/g).join("\r\n ");

export function buildIcs() {
  const lines = ["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//Erinna//KI-Organizer//DE", "CALSCALE:GREGORIAN", "X-WR-CALNAME:Erinna", "X-WR-TIMEZONE:Europe/Berlin"];
  for (const it of getDb().items) {
    if (!it.date || it.status === "dismissed" || it.source === "Kalender") continue; // Kalender-Importe nicht zurückspiegeln
    const d = it.date.replace(/-/g, "");
    lines.push("BEGIN:VEVENT", `UID:${it.id}@erinna`, `DTSTAMP:${stamp()}`);
    if (it.time) {
      const t = it.time.replace(":", "") + "00";
      const [h, m] = it.time.split(":").map(Number);
      const end = it.endTime ? it.endTime.replace(":", "") + "00" : `${String(h + 1 > 23 ? 23 : h + 1).padStart(2, "0")}${String(m).padStart(2, "0")}00`;
      lines.push(`DTSTART;TZID=Europe/Berlin:${d}T${t}`, `DTEND;TZID=Europe/Berlin:${d}T${end}`);
    } else {
      const next = new Date(it.date + "T12:00:00");
      next.setDate(next.getDate() + 1);
      lines.push(`DTSTART;VALUE=DATE:${d}`, `DTEND;VALUE=DATE:${next.toISOString().slice(0, 10).replace(/-/g, "")}`);
    }
    const prefix = (CATEGORY_EMOJI[it.category] || "") + " ";
    lines.push(fold(`SUMMARY:${esc(prefix + it.title)}`));
    lines.push(fold(`DESCRIPTION:${esc(`Erkannt aus ${it.source}${it.sender ? ` (${it.sender})` : ""}: „${it.quote}“`)}`));
    if (it.status === "done") lines.push("STATUS:CANCELLED");
    if (it.recurrence === "yearly") lines.push("RRULE:FREQ=YEARLY");
    if (it.type !== "goal") {
      for (const days of (REMINDER_PLAN[it.category] || EVENT_REMINDER_DAYS).filter((x) => x > 0)) {
        lines.push("BEGIN:VALARM", "ACTION:DISPLAY", `DESCRIPTION:${esc(it.title)}`, `TRIGGER:-P${days}D`, "END:VALARM");
      }
    }
    lines.push("END:VEVENT");
  }
  lines.push("END:VCALENDAR");
  return lines.join("\r\n") + "\r\n";
}
