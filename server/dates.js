// Hilfsfunktionen für Datumsrechnung (lokale Zeit, Europe/Berlin auf dem Server einstellen: TZ=Europe/Berlin)
export const pad = (n) => String(n).padStart(2, "0");
export const isoDate = (d) => `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`;
export const today = (now = new Date()) => isoDate(now);

export function addDays(iso, n) {
  const [y, m, d] = iso.split("-").map(Number);
  const dt = new Date(y, m - 1, d + n);
  return isoDate(dt);
}

export function daysBetween(fromIso, toIso) {
  const [a, b] = [fromIso, toIso].map((s) => {
    const [y, m, d] = s.split("-").map(Number);
    return Date.UTC(y, m - 1, d);
  });
  return Math.round((b - a) / 86400000);
}

const WEEKDAYS = ["Sonntag", "Montag", "Dienstag", "Mittwoch", "Donnerstag", "Freitag", "Samstag"];
const MONTHS = ["Januar", "Februar", "März", "April", "Mai", "Juni", "Juli", "August", "September", "Oktober", "November", "Dezember"];

export function humanDate(iso, ref = today()) {
  const diff = daysBetween(ref, iso);
  if (diff === 0) return "heute";
  if (diff === 1) return "morgen";
  if (diff === 2) return "übermorgen";
  if (diff === -1) return "gestern";
  const [y, m, d] = iso.split("-").map(Number);
  const dt = new Date(y, m - 1, d);
  const base = `${WEEKDAYS[dt.getDay()].slice(0, 2)}., ${d}. ${MONTHS[m - 1]}`;
  if (diff > 0 && diff < 7) return `${WEEKDAYS[dt.getDay()]} (in ${diff} Tagen)`;
  return y === Number(ref.slice(0, 4)) ? base : `${base} ${y}`;
}

export { WEEKDAYS, MONTHS };
