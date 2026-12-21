(function(){
// Hilfsfunktionen für Datumsrechnung (lokale Zeit, Europe/Berlin auf dem Server einstellen: TZ=Europe/Berlin)
const pad = (n) => String(n).padStart(2, "0");
const isoDate = (d) => `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`;
const today = (now = new Date()) => isoDate(now);

function addDays(iso, n) {
  const [y, m, d] = iso.split("-").map(Number);
  const dt = new Date(y, m - 1, d + n);
  return isoDate(dt);
}

function daysBetween(fromIso, toIso) {
  const [a, b] = [fromIso, toIso].map((s) => {
    const [y, m, d] = s.split("-").map(Number);
    return Date.UTC(y, m - 1, d);
  });
  return Math.round((b - a) / 86400000);
}

const WEEKDAYS = ["Sonntag", "Montag", "Dienstag", "Mittwoch", "Donnerstag", "Freitag", "Samstag"];
const MONTHS = ["Januar", "Februar", "März", "April", "Mai", "Juni", "Juli", "August", "September", "Oktober", "November", "Dezember"];

function humanDate(iso, ref = today()) {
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


const MONTH_IDX = Object.fromEntries(MONTHS.map((m, i) => [m.toLowerCase(), i]));
MONTH_IDX["maerz"] = 2;
MONTH_IDX["jan"] = 0; MONTH_IDX["feb"] = 1; MONTH_IDX["apr"] = 3; MONTH_IDX["aug"] = 7;
MONTH_IDX["sep"] = 8; MONTH_IDX["sept"] = 8; MONTH_IDX["okt"] = 9; MONTH_IDX["nov"] = 10; MONTH_IDX["dez"] = 11;

const TASK_TRIGGERS = /\b(müssen|muss|musst|müsst|sollten|sollst|solltest|nicht vergessen|vergiss nicht|denk dran|denk daran|bitte|todo|to-do|erledigen|kannst du|könntest du|kannst du mal)\b/i;
const EVENT_TRIGGERS = /(termin|arzt|zahnarzt|prüfung|klausur|meeting|treffen|geburtstag|hochzeit|abgabe|vorstellungsgespräch|interview|flug|abflug|zug\b|ice\b|hotel|check-in|zustellung|zugestellt|geliefert|lieferung|vorlesung)/i;
const PAY_TRIGGERS = /(rechnung|zahlbar|fällig|überweis|mahnung|offenen betrag|lastschrift)/i;
const DEADLINE_TRIGGERS = /(frist|spätestens|kündig|einreichen|widerruf|rücksendung|abholen bis|probeabo|testphase endet)/i;
// Einkaufen, Besorgen, Mitbringen ("Bring Milch mit", "Wasser holen", "Getränke besorgen")
const SHOPPING_TRIGGERS = /einkauf|(?<!ver)kaufen\b|\bkauf(?:e|st)?\b(?!\s+(?:dir|euch)\b)|besorg|mitbring|\bbring(?:st)?\b.*\bmit\b|supermarkt|getränke|(?:wasser|milch|brot|brötchen|eier|obst|gemüse|lebensmittel)\s+(?:holen|kaufen|besorgen)|\bhol(?:e|st)?\b.*\b(?:wasser|milch|brot|brötchen|eier|obst|gemüse|lebensmittel)\b/i;
// Einkauf als Aufgabe auch ohne Signalwort wie "bitte" oder "muss": Aufforderung oder kurze Notiz
const SHOPPING_TASK = new RegExp([
  /^(?:bitte\s+)?bring(?:st)?\b.*\bmit\b/.source, // "Bring Milch mit", "Bringst du Brot mit?"
  /^(?:bitte\s+)?(?:kauf|besorg)(?:e|st)?\b(?!\s+(?:dir|euch)\b)/.source, // "Kauf bitte Milch", "Besorg noch Wasser"
  /^(?:bitte\s+)?hol(?:e|st)?\b.*\b(?:wasser|milch|brot|brötchen|eier|getränke|obst|gemüse|lebensmittel)\b/.source, // "Hol bitte Brötchen"
  // kurze Notiz "Wasser für morgen holen", "Milch kaufen" (nicht "Ich war einkaufen", "Das kann man online kaufen")
  /^(?!(?:ich|wir|er|sie|es|ihr|du|man|wer|was|wo|wie|warum|wann)\b)(?![^.!?]*\b(?:kann|können|könnte|soll|sollte|will|wollen|möchte|würde|hab|habe|hat|haben|war|waren|wäre|ist|sind|wird|werden)\b)[^.!?]{2,60}\b(?:kaufen|einkaufen|besorgen|mitbringen|holen)[\s!.]*$/.source,
  /^einkauf(?:en|sliste|szettel)?\s*:/.source, // "Einkaufsliste: Milch, Eier"
].join("|"), "i");
const SHOPPING_IMPERATIVE = /^(?:bitte\s+)?(?:bring(?:st)?|kauf(?:e|st)?|besorg(?:e|st)?|hol(?:e|st)?)\b/i;
const SHOPPING_ADS = /\b(?:günstig|angebot|angebote|rabatt|sparen|spare|gratis|kostenlos|shop|gutschein|deal|sale|bestellen|newsletter|abonnieren|abmelden)\b|%/i;

const CATEGORY_RULES = [
  ["geburtstag", /geburtstag|bday/i],
  ["gesundheit", /arzt|zahnarzt|physio|impf|rezept|praxis|dr\./i],
  ["uni", /klausur|prüfung|vorlesung|seminar|abgabe|rückmeldung|semester|moodle|uni\b|hochschule/i],
  ["reise", /flug|abflug|boarding|zug\b|ice\b|bahn|hotel|check-in|mietwagen|buchung/i],
  ["paket", /paket|sendung|zustellung|zugestellt|geliefert|lieferung|dhl|dpd|hermes|packstation/i],
  ["zahlung", PAY_TRIGGERS],
  ["vertrag", /vertrag|kündig|abo\b|probeabo|mitgliedschaft|laufzeit/i],
  ["frist", DEADLINE_TRIGGERS],
  // nur für Aufgaben: "Treffen am Samstag, bring Getränke mit" bleibt ein Termin
  ["einkauf", SHOPPING_TRIGGERS, "task"],
];

function categorize(type, text) {
  if (type === "goal") return "ziel";
  for (const [cat, re, onlyType] of CATEGORY_RULES) if ((!onlyType || onlyType === type) && re.test(text)) return cat;
  return type === "event" ? "termin" : "aufgabe";
}
const GOAL_TRIGGERS = /\b(ziel|ziele|will bis|möchte bis|sparen auf)\b/i;
const FILLER = /^(ja|jo|ok|okay|also|und|noch|mal|bitte|dann|auch|unbedingt|heute|morgen|du|wir|ihr|ich|dein|deine|ihre|mein|meine|die|der|das|den)\b[\s,]*/i;

function lastDayOfMonth(year, monthIdx) {
  return isoDate(new Date(year, monthIdx + 1, 0));
}

function findDate(text, refDate) {
  const [ry, rm, rd] = refDate.split("-").map(Number);
  const ref = new Date(ry, rm - 1, rd);
  const t = text.toLowerCase();
  let m;

  // 13.06. / 13.06.2027 / 13.6.27 – aber keine Uhrzeit am Satzende wie "um 19.30."
  const numeric = /\b(\d{1,2})\.(\d{1,2})\.(\d{2,4})?/g;
  while ((m = numeric.exec(t))) {
    const day = +m[1], mon = +m[2] - 1;
    if (day < 1 || day > 31 || mon < 0 || mon > 11) continue;
    let year = m[3] ? +m[3] : ry;
    if (year < 100) year += 2000;
    let iso = isoDate(new Date(year, mon, day));
    if (!m[3] && iso < refDate) iso = isoDate(new Date(year + 1, mon, day));
    const kind = /\bbis\b/.test(t.slice(Math.max(0, m.index - 12), m.index)) ? "deadline" : "exact";
    return { date: iso, kind };
  }
  // 13. Juni
  if ((m = t.match(/\b(\d{1,2})\.\s*(januar|februar|märz|maerz|april|mai|juni|juli|august|september|oktober|november|dezember)\b/))) {
    let iso = isoDate(new Date(ry, MONTH_IDX[m[2]], +m[1]));
    if (iso < refDate) iso = isoDate(new Date(ry + 1, MONTH_IDX[m[2]], +m[1]));
    return { date: iso, kind: "exact" };
  }
  // bis November / bis Ende November
  if ((m = t.match(/\bbis\s+(?:ende\s+)?(januar|februar|märz|maerz|april|mai|juni|juli|august|september|oktober|november|dezember)\b(?:\s+(\d{4}))?/))) {
    const mi = MONTH_IDX[m[1]];
    let year = m[2] ? +m[2] : ry;
    let iso = lastDayOfMonth(year, mi);
    if (!m[2] && iso < refDate) iso = lastDayOfMonth(year + 1, mi);
    return { date: iso, kind: "deadline" };
  }
  if (/(^|[^\p{L}])übermorgen/u.test(t)) return { date: addDays(refDate, 2), kind: "exact" };
  if (/\bmorgen\b/.test(t) && !/\bmorgens\b/.test(t)) return { date: addDays(refDate, 1), kind: "exact" };
  if (/\bheute\b/.test(t)) return { date: refDate, kind: "exact" };
  if (/\b(nächste|kommende) woche\b/.test(t)) {
    const toMonday = ((8 - ref.getDay()) % 7) || 7;
    return { date: addDays(refDate, toMonday), kind: "deadline" };
  }
  if (/\b(diese woche|innerhalb (einer|der) woche|bis ende der woche)\b/.test(t)) {
    const toSunday = (7 - ref.getDay()) % 7;
    return { date: addDays(refDate, toSunday), kind: "deadline" };
  }
  for (let i = 0; i < 7; i++) {
    const name = WEEKDAYS[i].toLowerCase();
    if (new RegExp(`\\b(am\\s+|bis\\s+)?${name}\\b`).test(t)) {
      const diff = ((i - ref.getDay() + 7) % 7) || 7;
      return { date: addDays(refDate, diff), kind: /\bbis\s+/.test(t) ? "deadline" : "exact" };
    }
  }
  return { date: null, kind: "none" };
}

function findTime(text) {
  // "um 9 Uhr", "10:15", "10.15 Uhr" – aber nicht "13.06." (Datum)
  const re = /\b(?:um\s+)?(\d{1,2})(?:[:.](\d{2}))?\s*(uhr)?(?!\d|\.\d)/gi; // "um 19.30." am Satzende ist eine Uhrzeit
  let m;
  while ((m = re.exec(text))) {
    const hasMin = m[2] !== undefined, hasUhr = !!m[3], hasUm = /^um\s/i.test(m[0]);
    if (!hasUhr && !hasUm && !(hasMin && m[0].includes(":"))) continue;
    const h = +m[1], min = hasMin ? +m[2] : 0;
    if (h > 23 || min > 59) continue;
    return `${pad(h)}:${pad(min)}`;
  }
  return null;
}

function findAmount(text) {
  const m = text.match(/(\d{1,3}(?:[.\s]\d{3})+|\d+)(?:,\d+)?\s*(k\b|tausend|€|euro|eur)/i);
  if (!m) return null;
  let n = Number(m[1].replace(/[.\s]/g, ""));
  if (/^(k|tausend)$/i.test(m[2])) n *= 1000;
  return n;
}

function cleanTitle(s) {
  let t = s
    .replace(/\b(am|bis|um)\s+[\d.:]+(\s*uhr)?/gi, "").replace(/\b\d{1,2}:\d{2}(\s*uhr)?/gi, "")
    .replace(/\b\d{1,2}\.\d{1,2}\.(\d{2,4})?/g, "")
    .replace(/\b(bis|am)\s+(ende\s+)?(januar|februar|märz|april|mai|juni|juli|august|september|oktober|november|dezember|montag|dienstag|mittwoch|donnerstag|freitag|samstag|sonntag)\b/gi, "")
    .replace(/\b(heute|morgen|übermorgen|nächste woche|diese woche|innerhalb (einer|der) woche)\b/gi, "")
    .replace(/\b(montag|dienstag|mittwoch|donnerstag|freitag|samstag|sonntag)\b/gi, "")
    .replace(/\s{2,}/g, " ")
    .trim()
    .replace(/[\s!?.,;:]+$/g, "")
    .trim();
  // "überweisen Sie den Betrag" -> "Betrag überweisen"
  const sie = t.match(/^(\S+)\s+Sie\s+(?:den|die|das|dem)?\s*(.+)$/);
  if (sie) t = `${sie[2]} ${sie[1].toLowerCase()}`;
  t = t.replace(/\bzu\s+(\S+)$/i, "$1");
  t = t.replace(/^[\s,;:–-]+/, "");
  // trennbare Verben: "Rückmeldung ein reichen" -> "Rückmeldung einreichen", "anzurufen" -> "anrufen"
  t = t.replace(/\s(ein|an|ab|auf|mit|aus|zurück|vorbei)\s(\p{Ll}\S*en)$/u, " $1$2");
  t = t.replace(/\b(ein|an|ab|auf|mit|aus|zurück|vorbei)zu(\S+en)$/i, "$1$2");
  let prev;
  do { prev = t; t = t.replace(FILLER, "").trim(); } while (t !== prev);
  t = t.replace(/\s+(gehen|machen|tun)$/i, (x) => (/(holen|kaufen|wechseln|abholen)\s+gehen$/i.test(t) ? "" : x));
  return t.charAt(0).toUpperCase() + t.slice(1);
}

// Einkaufs-Titel: "Bring bitte Milch mit" -> "Milch mitbringen", "Kauf Brot" -> "Brot kaufen", "Wasser für morgen holen" -> "Wasser holen"
const SHOP_DATE_PART = /\b(?:für|bis|ab|zum|zur)\s+(?:heute|morgen|übermorgen|nächste woche|diese woche|das wochenende|(?:den\s+)?(?:montag|dienstag|mittwoch|donnerstag|freitag|samstag|sonntag)|\d{1,2}\.\d{1,2}\.(?:\d{2,4})?)/gi;

function shoppingTitle(s) {
  let t = s
    .replace(SHOP_DATE_PART, " ")
    .replace(/\b(?:heute|morgen|übermorgen)\s+(?:früh|abend|mittag|nachmittag|vormittag)\b/gi, " ")
    .replace(/\b(?:bitte|noch|mal|auch|doch|gleich|nachher|später)\b/gi, " ")
    .replace(/\s{2,}/g, " ")
    .replace(/[\s!?.,;:]+$/, "")
    .trim();
  let m;
  if ((m = t.match(/^bring(?:st)?\s+(?:du\s+)?(.+?)\s+mit\b(.*)$/i))) t = `${m[1]}${m[2]} mitbringen`;
  else if ((m = t.match(/^(kauf|besorg|hol)(?:e|st)?\s+(?:du\s+)?(.+)$/i))) t = `${m[2]} ${{ kauf: "kaufen", besorg: "besorgen", hol: "holen" }[m[1].toLowerCase()]}`;
  else if ((m = t.match(/^einkauf(?:en|sliste|szettel)?\s*:\s*(.*)$/i))) t = m[1] ? `Einkaufen: ${m[1]}` : "Einkaufen";
  const title = cleanTitle(t);
  return title.length > 60 ? title.slice(0, 57).trim() + "…" : title;
}

function heuristicExtract(text, refDate = today()) {
  const out = [];
  // Bei Mails steht der Inhalt im Text, der Betreff würde nur doppelt erkannt
  const withoutSubject = text.replace(/^Betreff:.*\n+/i, "");
  if (withoutSubject.trim()) text = withoutSubject;
  // Satzende, aber nicht nach Datumsangaben wie "3.12."
  const sentences = text.split(/(?<!\b(?:Dr|Fr|Hr|Hrn|Prof|ca|bzw|Str|Nr|z\.B|u\.a)\.)(?<=[^\d\s][.!?])\s+|(?<=\s\d{1,2}\.\d{1,2}\.)\s+(?=[A-ZÄÖÜ])|\n+/).map((s) => s.trim()).filter(Boolean);
  const whole = findDate(text, refDate);
  for (const s of sentences) {
    let { date, kind } = findDate(s, refDate);
    // Datum steht oft im Nachbarsatz ("Wir müssen Reifen wechseln. Am besten diese Woche.")
    if (!date && whole.date) ({ date, kind } = whole);
    const time = findTime(s);
    if (GOAL_TRIGGERS.test(s)) {
      const body = s.replace(/^.*?\b(ziel|ziele)\b\s*[:\-]?\s*/i, "").replace(/\b(will|möchte)\b\s*/i, "");
      const amount = findAmount(s);
      let title = cleanTitle(body.replace(/(\d{1,3}(?:[.\s]\d{3})+|\d+)\s*(k|tausend|€|euro|eur)\b/gi, ""));
      out.push({
        type: "goal", category: "ziel", end_time: null, recurrence: "none", title, details: s, date, time: null, date_kind: date ? "deadline" : "none",
        priority: "normal", goal_amount_eur: amount, confidence: 0.7, quote: s,
      });
      continue;
    }
    if (EVENT_TRIGGERS.test(s) && date && !PAY_TRIGGERS.test(s) && !TASK_TRIGGERS.test(s)) {
      const word = s.match(EVENT_TRIGGERS)[0];
      let title = cleanTitle(s.replace(/\b(ich habe|ich hab|hab|habe|du hast|wir haben)\b/gi, "").replace(/\b(einen|ein|eine)\b/gi, ""));
      if (title.length > 60 || title.length < 3) title = word.charAt(0).toUpperCase() + word.slice(1);
      const category = categorize("event", s);
      if (category === "paket") title = "Paket kommt";
      out.push({ type: "event", category, end_time: null, recurrence: category === "geburtstag" ? "yearly" : "none", title, details: s, date, time, date_kind: "exact", priority: "high", goal_amount_eur: null, confidence: 0.75, quote: s });
      continue;
    }
    // Reine Frist-Hinweise ("Frist beachten") nur, wenn aus der Nachricht sonst nichts erkannt wurde
    if (date && (PAY_TRIGGERS.test(s) || (DEADLINE_TRIGGERS.test(s) && !TASK_TRIGGERS.test(s) && !out.length))) {
      const amount = s.match(/(\d+(?:[.,]\d{2})?)\s*(€|euro|eur)/i);
      const category = categorize("task", s);
      const base = { zahlung: "Rechnung bezahlen", frist: "Frist", vertrag: "Vertrag kündigen", paket: "Paket abholen" }[category] || "Erledigen";
      out.push({ type: "task", category, end_time: null, recurrence: "none", title: amount ? `${base} (${amount[1]} €)` : base, details: s, date, time, date_kind: "deadline", priority: "high", goal_amount_eur: null, confidence: 0.6, quote: s });
      continue;
    }
    if (TASK_TRIGGERS.test(s)) {
      const after = s.split(TASK_TRIGGERS).pop();
      const category = categorize("task", s);
      // "Bring bitte Milch mit": ganzer Satz für den Einkaufs-Titel, sonst der Teil nach dem Signalwort
      const part = after.length > 3 ? after : s;
      const title = category !== "einkauf" ? cleanTitle(part) : shoppingTitle(SHOPPING_IMPERATIVE.test(s) ? s : part);
      if (title.length < 3) continue;
      out.push({
        type: "task", category, end_time: null, recurrence: "none", title, details: s, date, time,
        date_kind: date ? (kind === "exact" ? "exact" : "deadline") : "none",
        priority: /dringend|sofort|unbedingt|asap/i.test(s) ? "high" : "normal",
        goal_amount_eur: null, confidence: 0.6, quote: s,
      });
      continue;
    }
    // Einkaufen ohne Signalwort: "Bring Milch mit", "Wasser für morgen holen", "Einkaufsliste: Milch, Eier"
    if (SHOPPING_TASK.test(s) && !SHOPPING_ADS.test(s)) {
      const title = shoppingTitle(s);
      if (title.length < 3) continue;
      out.push({
        type: "task", category: "einkauf", end_time: null, recurrence: "none", title, details: s, date, time,
        date_kind: date ? (kind === "exact" ? "exact" : "deadline") : "none",
        priority: "normal", goal_amount_eur: null, confidence: 0.55, quote: s,
      });
    }
  }
  return out;
}

this.erinnaExtract = function(text, refDate){ return JSON.stringify(heuristicExtract(String(text), String(refDate))); };
this.erinnaFindDate = function(text, refDate){ return JSON.stringify(findDate(String(text), String(refDate))); };
this.erinnaCategorize = function(type, text){ return categorize(String(type), String(text)); };
}).call(this);
