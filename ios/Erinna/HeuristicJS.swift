// Automatisch erzeugt aus server/extract.js + server/dates.js (node ios/tools/build-heuristic.mjs). Nicht von Hand ändern.
enum HeuristicJS {
    static let source = #"""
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

// Wochentag in der nächsten Woche ("nächste Woche Freitag", "nächste Woche Zahnarzt am Freitag", "Freitag nächste Woche",
// "Freitag in der kommenden Woche"): [{ start, end, date }] für die ganze Stelle. Die nächste Woche beginnt am nächsten
// Montag. Zwischen "nächste Woche" und dem Tag höchstens drei Wörter, kein Satzzeichen, kein "statt"/"oder" (in "nächste
// Woche am Donnerstag statt Mittwoch" ist der Mittwoch die alte Angabe).
const NEXT_WEEK_RE = /(?<![\p{L}])(?:nächste|nächsten|nächster|kommende|kommenden|kommender)\s+woche(?![\p{L}])/gu;
const WD_RE = /(?<![\p{L}])(montag|dienstag|mittwoch|donnerstag|freitag|samstag|sonntag)(?![\p{L}])/gu;
const NEXT_WEEK_STOP = new Set(["statt", "anstatt", "oder", "und", "sondern", "von", "vom", "nicht", "kein", "keine"]);
function nextWeekDays(l, refDate) {
  const [ry, rm, rd] = refDate.split("-").map(Number);
  const refDay = new Date(ry, rm - 1, rd).getDay();
  const monday = addDays(refDate, ((8 - refDay) % 7) || 7);
  const names = WEEKDAYS.map((w) => w.toLowerCase());
  const wds = [...l.matchAll(WD_RE)];
  const used = new Set();
  const out = [];
  for (const n of l.matchAll(NEXT_WEEK_RE)) {
    const ns = n.index, ne = n.index + n[0].length;
    let hit = null, start = ns, end = ne;
    const after = wds.find((w) => w.index >= ne && !used.has(w.index));
    if (after) {
      const gap = l.slice(ne, after.index);
      const words = gap.split(/\s+/).filter(Boolean);
      if (!/[.!?;:,]/.test(gap) && words.length <= 3 && !words.some((x) => NEXT_WEEK_STOP.has(x))) { hit = after; end = after.index + after[0].length; }
    }
    if (!hit) {
      const before = wds.filter((w) => w.index + w[0].length <= ns && !used.has(w.index)).pop();
      if (before && /^\s*,?\s*(?:in\s+der\s+|der\s+)?$/u.test(l.slice(before.index + before[0].length, ns))) { hit = before; start = before.index; }
    }
    if (!hit) continue;
    used.add(hit.index);
    out.push({ start, end, date: addDays(monday, (names.indexOf(hit[1]) + 6) % 7) });
  }
  return out;
}
function nextWeekDay(t, refDate) {
  return nextWeekDays(t, refDate)[0] || null;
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
  // "nächste Woche Freitag", "Freitag nächste Woche", "am Freitag in der kommenden Woche": der Freitag der Woche danach
  const nw = nextWeekDay(t, refDate);
  if (nw) return { date: nw.date, kind: "exact" };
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
    .replace(/\b(heute|morgen|übermorgen|(?:nächste[nr]?|kommende[nr]?) woche|diese woche|innerhalb (einer|der) woche)\b/gi, "")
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

// ---------------------------------------------------------------------------
// Verschiebungen und Absagen ("Das Training heute fällt aus", "Termin wird auf Donnerstag 11 Uhr verschoben").
// Ein erkannter Satz ergibt genau einen Eintrag mit action "absage" oder "änderung" und ref (welcher vorhandene
// Termin gemeint ist, z. B. "Training"); die App sucht damit den passenden Eintrag. Aus demselben Satz entsteht
// kein normaler Eintrag mehr (sonst stünde der Termin mit dem alten Datum noch einmal im Kalender).
// Lieber eine Absage zu wenig als eine falsche: Fragen, Verneinungen, Unsicheres, Bitten, Vergangenes und
// unklare Tage ergeben keine Absage.
// ---------------------------------------------------------------------------
const ACT_CHAT = [[/\bheut\b/gi, "heute"], [/\buebermorgen\b/gi, "übermorgen"], [/naechst/gi, "nächst"], [/faell/gi, "fäll"],
  [/\bfuer\b/gi, "für"], [/\bfuers\b/gi, "fürs"], [/spaeter/gi, "später"], [/frueh/gi, "früh"], [/aender/gi, "änder"], [/pruef/gi, "prüf"],
  [/\bmrgn\b/gi, "morgen"]];
// Chat-Schreibweisen vereinheitlichen ("faellt heut aus" -> "fällt heute aus"), Großschreibung bleibt
function actChat(s) {
  let t = s;
  for (const [re, to] of ACT_CHAT) t = t.replace(re, (m) => (/^\p{Lu}/u.test(m) ? to.charAt(0).toUpperCase() + to.slice(1) : to));
  return t;
}

// Was ausfallen oder verschoben werden kann – auch zusammengesetzt ("Fußballtraining", "Zahnarzttermin", "Weihnachtsfeier")
const EV_COMPOUND = "termin|training|paket|sendung|treffen|treff|meeting|party|feier|sitzung|besprechung|konferenz|tagung|kurs|unterricht|probe|spiel|turnier|wettkampf|konzert|auftritt|aufführung|vorstellung|vortrag|lesung|seminar|übung|tutorium|klausur|prüfung|test|sprechtag|frühstück|brunch|kino|verabredung|flug|buchung|reservierung|abholung|lieferung|zustellung|arzt|therapie|behandlung|untersuchung|impfung|massage|besichtigung|gespräch|interview|telefonat|call|webinar|workshop|schulung|coaching|beratung|veranstaltung|event|hochzeit|gottesdienst|messe|sport|ball|abgabe|besuch|wanderung|festival|premiere|eröffnung|schicht|wartung|reparatur|inspektion|nachhilfe|aufgabe|einkauf|fahrt|reise|tour";
// nur als ganzes Wort ("Zug", aber nicht "Aufzug"/"Anzug")
const EV_SOLO = "zug|ice|umzug|urlaub|date|yoga|pilates|zumba|turnen|schwimmen|tennis|tischtennis|badminton|stammtisch|chor|orchester|schule|praktikum|dienst|handwerker|monteur|techniker|elektriker|installateur|schornsteinfeger|physio|friseur|frisör|taufe|beerdigung|konfirmation|kommunion|firmung|theater|musical|show|oper|kabarett|operation|eingriff|kindergeburtstag|fortbildung|weiterbildung|grillen|grillfest|fete|führung|stadtführung|vorführung|tüv|mrt|op|müllabfuhr|sperrmüllabfuhr|papierabfuhr|biomüllabfuhr";
const EV_STUNDE = "sprech|nachhilfe|klavier|gitarren|geigen|flöten|gesangs|musik|reit|fahr|schwimm|turn|tanz|sport|yoga|unterrichts|schul|deutsch|mathe|englisch|übungs|förder|therapie|probe|vertretungs|doppel";
const EV_ABEND = "eltern|spiele|spiel|film|mädels|männer|grill|kino|themen|info|informations|lese|quiz|karaoke|poker|skat|kegel|bowling|tanz|vortrags|diskussions|gemeinde|koch|wein|team|fondue|raclette|serien";
const EV_RE = new RegExp(`(?<![\\p{L}\\d])(?:([\\p{L}-]{0,24}?)(${EV_COMPOUND})(?:s|e|es|en|n)?|(${EV_SOLO})|((?:${EV_STUNDE})stunde)n?|((?:${EV_ABEND})abend)(?:e|s)?)(?![\\p{L}\\d])`, "gu");
// Wörter, die nur so aussehen ("Beispiel", "Aktienkurs", "Preise", "betreffen", "Abbuchung")
const EV_NOT = /^(?:beispiele?|wechselkurse?|aktienkurse?|börsenkurse?|konkurs|diskurs|vorfahrt|einfahrt|zufahrt|durchfahrt|preise|kreise|greise|abbuchung|transport|retour|betreffen|zutreffen|eintreffen|antreffen|übertreffen|protest|attest|contest|stimmabgabe|abgaben|ausübung|testen|\p{L}*messen)$/u;
// Gattungswörter: "Termin beim Zahnarzt" -> ref "Zahnarzt"
const ACT_GENERIC = /^(?:termin|treffen|treff|meeting|besprechung|verabredung|date|event|veranstaltung)$/;

function actNouns(l, s) {
  const out = [];
  const cased = /\p{Lu}/u.test(s.slice(1)); // sonst Chat ganz in Kleinbuchstaben
  let m;
  EV_RE.lastIndex = 0;
  while ((m = EV_RE.exec(l))) {
    if (EV_NOT.test(m[0])) continue;
    const base = m[2] !== undefined ? (m[1] || "") + m[2] : m[3] || m[4] || m[5];
    // klein geschriebene Verbform ("einkaufen", "besuchen", "schwimmen") ist kein Termin-Wort
    if (cased && m.index > 0 && /^\p{Ll}/u.test(s.charAt(m.index)) && (/^(?:e?n)$/.test(m[0].slice(base.length)) || /^(?:turnen|schwimmen|grillen)$/.test(m[0]))) continue;
    out.push({ start: m.index, end: m.index + m[0].length, base, stem: m[2] || base, prefix: m[1] || "" });
  }
  // "Essen" nur als Nomen (nicht "vergessen", "wir essen")
  const essen = /(?<![\p{L}])((?:Abend|Mittag|Weihnachts|Geschäfts|Familien|Firmen|Team|Arbeits|Grill)essen|Essen)(?![\p{L}])/gu;
  while ((m = essen.exec(s))) out.push({ start: m.index, end: m.index + m[0].length, base: m[0].toLowerCase(), stem: "essen", prefix: "" });
  return out.sort((a, b) => a.start - b.start);
}

const ACT_PREP = new Set("für fürs beim bei im nach vor vorm wegen zum zur vom von mit ohne ins in an am auf aufs durch gegen um unter über seit während statt anstatt außer bis ab zu aus".split(" "));
const ACT_DET = /^(?:der|die|das|den|dem|des|ein|eine|einen|einem|einer|eines|kein|keine|keinen|keinem|keiner|mein\p{L}*|dein\p{L}*|sein\p{L}*|ihr\p{L}*|unser\p{L}*|euer|eur\p{L}*|dies\p{L}*|jede\p{L}*|\p{L}+s)$/u;
// Wort vor dem Nomen: Artikel und Präposition ("fürs Training" ist nicht das, was ausfällt)
function actNounCtx(l, n) {
  const before = l.slice(0, n.start);
  const cut = Math.max(...[",", ";", ":", ".", "!", "?"].map((c) => before.lastIndexOf(c)));
  const words = before.slice(cut + 1).split(/[^\p{L}\d'-]+/u).filter(Boolean);
  let i = words.length - 1, det = null;
  if (i >= 0 && !ACT_PREP.has(words[i]) && !ACT_DET.test(words[i]) && /^\p{L}+(?:e|en|em|er|es)$/u.test(words[i])) i--; // "das heutige Training"
  if (i >= 0 && !ACT_PREP.has(words[i]) && ACT_DET.test(words[i])) { det = words[i]; i--; }
  return { det, prep: i >= 0 && ACT_PREP.has(words[i]) ? words[i] : null };
}

// Titel ("Treffen mit Lisa", "Termin bei Dr. Weber") und ref ("Treffen", "Zahnarzt") aus dem gefundenen Nomen
const ACT_DAYWORD = /^(?:montag|dienstag|mittwoch|donnerstag|freitag|samstag|sonntag|januar|februar|märz|maerz|april|mai|juni|juli|august|september|oktober|november|dezember|heute|morgen|übermorgen|uhr)$/i;
function actName(s, l, n, nouns) {
  const head = s.slice(n.start, n.start + n.base.length);
  let title = head.charAt(0).toUpperCase() + head.slice(1);
  let refNoun = n;
  const c = s.slice(n.end).match(/^\s+(mit|bei|beim|von|vom|im|zum|zur|in der|in)\s+((?:(?:dem|der|den|die|das|meinem|meiner|deinem|deiner|unserem|unserer|eurem|eurer|Frau|Herrn?|Dr\.|Prof\.)\s+)*\p{Lu}[\p{L}'-]*\.?(?:\s+\p{Lu}[\p{L}'-]*\.?){0,2})/u);
  if (c) {
    const words = c[2].split(/\s+/);
    const stop = words.findIndex((w) => ACT_DAYWORD.test(w.replace(/\.$/, "")));
    const keep = (stop < 0 ? words : words.slice(0, stop)).join(" ");
    if (/\p{Lu}/u.test(keep) && !/^(?:Frau|Herrn?|Dr\.|Prof\.)$/.test(keep.split(" ").pop())) {
      title = `${title} ${c[1]} ${keep}`;
      const from = n.end, to = n.end + c[0].length;
      const inner = nouns.find((x) => x.start >= from && x.end <= to);
      if (inner && ACT_GENERIC.test(n.base) && !ACT_GENERIC.test(inner.base)) refNoun = inner;
    }
  }
  let ref = s.slice(refNoun.start, refNoun.start + refNoun.base.length);
  // "Zahnarzttermin" -> "Zahnarzt": so passt es auch zu "Zahnarzt Dr. Weber"
  const pre = refNoun.prefix.replace(/-$/, "");
  if (refNoun.stem === "termin" && pre.length >= 3) ref = s.slice(refNoun.start, refNoun.start + pre.length);
  if (title.length > 60) title = title.slice(0, 57).trim() + "…";
  // Pakete heißen in Erinna "Paket kommt" (wie bei der normalen Erkennung)
  if (/(?:paket|sendung|lieferung|zustellung)$/.test(n.base)) return { title: "Paket kommt", ref: "Paket", type: "event" };
  return { title, ref: ref.charAt(0).toUpperCase() + ref.slice(1), type: /aufgabe|einkauf/.test(n.base) ? "task" : "event" };
}

// Alle Tagesangaben mit Stelle. how: "explicit" (18.12., 3. Januar), "relative" (heute, Freitag),
// "vague" (nächste Woche, Ferien, dienstags), "series" (ab sofort, immer) oder "past" (gestern, letzten Freitag)
function actDates(l, refDate) {
  const [ry, rm, rd] = refDate.split("-").map(Number);
  const refDay = new Date(ry, rm - 1, rd).getDay();
  const out = [];
  const add = (m, date, how) => out.push({ start: m.index, end: m.index + m[0].length, date, how });
  let m;
  const numeric = /\b(\d{1,2})\.(\d{1,2})\.(\d{2,4})?/g;
  while ((m = numeric.exec(l))) {
    const day = +m[1], mon = +m[2] - 1;
    if (day < 1 || day > 31 || mon < 0 || mon > 11) continue;
    let year = m[3] ? +m[3] : ry;
    if (year < 100) year += 2000;
    let iso = isoDate(new Date(year, mon, day));
    if (!m[3] && iso < refDate) iso = isoDate(new Date(year + 1, mon, day));
    add(m, iso, "explicit");
  }
  const named = /\b(\d{1,2})\.\s*(januar|februar|märz|maerz|april|mai|juni|juli|august|september|oktober|november|dezember)\b/g;
  while ((m = named.exec(l))) {
    let iso = isoDate(new Date(ry, MONTH_IDX[m[2]], +m[1]));
    if (iso < refDate) iso = isoDate(new Date(ry + 1, MONTH_IDX[m[2]], +m[1]));
    add(m, iso, "explicit");
  }
  const rel = /(?<![\p{L}])(übermorgen|morgen|heute)(?![\p{L}])/gu;
  while ((m = rel.exec(l))) {
    // "Guten Morgen", "heute Morgen", "am Morgen" sind kein Datum
    if (m[1] === "morgen" && /(?<![\p{L}])(?:guten|heute|gestern|am|jeden|den|einen|schönen|diesen)\s+$/u.test(l.slice(Math.max(0, m.index - 10), m.index))) continue;
    add(m, m[1] === "heute" ? refDate : addDays(refDate, m[1] === "morgen" ? 1 : 2), "relative");
  }
  // "nächste Woche Freitag", "Freitag nächste Woche": der Freitag der Woche danach (eine Stelle, nicht "nächste Woche" ungenau)
  const nextWeek = nextWeekDays(l, refDate);
  for (const n of nextWeek) out.push({ start: n.start, end: n.end, date: n.date, how: "relative" });
  const inNextWeek = (i) => nextWeek.some((n) => i >= n.start && i < n.end);
  const wd = /(?<![\p{L}])(übernächsten\s+|letzten\s+|vergangenen\s+|vorigen\s+)?(montag|dienstag|mittwoch|donnerstag|freitag|samstag|sonntag)(s)?(?:abend|morgen|früh|mittag|nachmittag|vormittag)?(?![\p{L}])/gu;
  while ((m = wd.exec(l))) {
    if (inNextWeek(m.index + (m[1] ? m[1].length : 0))) continue;
    if (m[3] || (m[1] && /über/.test(m[1]))) add(m, null, "vague");
    else if (m[1]) add(m, null, "past");
    else add(m, addDays(refDate, ((WEEKDAYS.map((w) => w.toLowerCase()).indexOf(m[2]) - refDay + 7) % 7) || 7), "relative");
  }
  // "ab sofort", "immer": gilt für die ganze Reihe (bei Absagen unklar, bei neuer Uhrzeit egal)
  const series = /(?<![\p{L}])(?:bis auf weiteres|ab sofort|vorerst|vorläufig|künftig|zukünftig|jede[nrsm]?|immer|regelmäßig|wöchentlich)(?![\p{L}])/gu;
  while ((m = series.exec(l))) add(m, null, "series");
  const vague = /(?<![\p{L}])(?:(?:nächste|nächsten|kommende|kommenden|diese|dieser|diesen)\s+woche|wochenende|\p{L}*ferien|weihnachten|weihnachtstage|weihnachtstagen|ostern|pfingsten|feiertag|feiertage|feiertagen|demnächst|(?:im|ab|bis|anfang|ende|mitte)\s+(?:januar|februar|märz|april|mai|juni|juli|august|september|oktober|november|dezember)|(?:die|den)\s+(?:nächsten|kommenden)\s+\p{L}+\s+(?:tage|wochen))(?![\p{L}])/gu;
  while ((m = vague.exec(l))) if (!inNextWeek(m.index)) add(m, null, "vague");
  const past = /(?<![\p{L}])(?:gestern|vorgestern|neulich|damals|letztens|kürzlich|(?:letzte|letzten|letzter|letztes|vorige|vorigen|voriger|voriges|vergangene|vergangenen|vergangener|vergangenes)\s+(?:woche|mal|monat|jahr|wochenende|termin|training|stunde))(?![\p{L}])/gu;
  while ((m = past.exec(l))) add(m, null, "past");
  return out.sort((a, b) => a.start - b.start);
}

// Alle Uhrzeiten mit Stelle ("um 9", "10:15", "19.30 Uhr"; nach "auf"/"jetzt"/"statt" auch "19.30"),
// aber nicht "um 2 Stunden" (verschoben um zwei Stunden)
function actTimes(l) {
  const out = [];
  const re = /\b(?:um\s+)?(\d{1,2})(?:[:.](\d{2}))?\s*(uhr)?(?!\d|\.\d)/g;
  let m;
  while ((m = re.exec(l))) {
    const hasMin = m[2] !== undefined, hasUhr = !!m[3], hasUm = /^um\s/.test(m[0]);
    let ok = hasUhr || hasUm || (hasMin && m[0].includes(":"));
    if (!ok && hasMin && (+m[2] > 12 || m[2] === "00") && /(?<![\p{L}])(?:auf|ab|statt|anstatt|jetzt|erst|nun|schon|bereits)\s+$/u.test(l.slice(Math.max(0, m.index - 10), m.index))) ok = true;
    if (!ok || /^\s*(?:stunden?|std\b|minuten|min\b|tage?n?\b|wochen?\b)/.test(l.slice(m.index + m[0].length))) continue;
    const h = +m[1], min = hasMin ? +m[2] : 0;
    if (h > 23 || min > 59) continue;
    out.push({ start: m.index, end: m.index + m[0].length, time: `${pad(h)}:${pad(min)}` });
  }
  return out;
}

// Welche Angaben sind neu ("auf Donnerstag 11 Uhr", "jetzt um 19:30", "Neuer Termin: Freitag"),
// welche alt ("statt 18 Uhr", "von Dienstag (auf …)", "ursprünglich", "nicht mehr am Dienstag, sondern …")?
const ACT_CONN = new Set("am um den dem der die ab gegen ca ca. also dann schon bereits erst doch jetzt nun kommenden kommende nächsten nächste diesen diese dieser diesem".split(" "));
const actConnOnly = (gap) => gap.split(/[\s,]+/).filter(Boolean).every((w) => ACT_CONN.has(w));
const ACT_OLD_CUES = /^(?:statt|anstatt|anstelle|anstelle von|vorher|zuvor|ursprünglich|eigentlich|bisher|bislang|nicht mehr|nicht|alter termin|vom|von)$/;
function actSpans(l, ments) {
  const olds = new Map(), news = new Map();
  const cueRe = /(?<![\p{L}])(statt\s+dessen|stattdessen|statt|anstatt|anstelle(?:\s+von)?|vorher|zuvor|ursprünglich|eigentlich|bisher|bislang|nicht\s+mehr|nicht|alter\s+termin|vom|von|auf|jetzt|nun|neu(?:er|e|es|en)?\s+(?:termin|uhrzeit|zeit|datum|tag|beginn|startzeit|anfangszeit)|neu(?=\s*:)|ersatztermin|nachholtermin|ausweichtermin|sondern|erst|doch)(?![\p{L}])/gu;
  let m;
  while ((m = cueRe.exec(l))) {
    const cue = m[1].replace(/\s+/g, " ");
    const old = ACT_OLD_CUES.test(cue);
    let i = ments.findIndex((x) => x.start >= m.index + m[0].length);
    if (i < 0) continue;
    const gap = l.slice(m.index + m[0].length, ments[i].start).replace(/^\s*:/, "");
    if (/[.!?;:,]/.test(gap)) continue;
    const tight = old || cue === "auf";
    if (tight ? !actConnOnly(gap) : gap.length > 30) continue;
    // "von Dienstag" ist nur mit "auf/nach …" dahinter die alte Angabe ("von 18 bis 20 Uhr" ist eine Zeitspanne)
    if ((cue === "von" || cue === "vom") && !/(?<![\p{L}])(?:auf|nach)(?![\p{L}])/u.test(l.slice(ments[i].end, ments[i].end + 40))) continue;
    if (cue === "nicht" && !/(?<![\p{L}])sondern(?![\p{L}])/u.test(l.slice(ments[i].end))) continue;
    const into = old ? olds : news, mark = { cue, at: m.index };
    if (!into.has(i)) into.set(i, mark);
    // zusammenhängende Angaben gehören dazu ("auf Mittwoch, den 9.12., um 10 Uhr")
    while (i + 1 < ments.length && actConnOnly(l.slice(ments[i].end, ments[i + 1].start))) { i++; if (!into.has(i)) into.set(i, mark); }
  }
  for (const i of olds.keys()) news.delete(i);
  return { olds, news };
}

// Füllwörter: Ein Satz, der außer ihnen nur Tag, Uhrzeit und das Absage-/Verschiebe-Wort enthält, ist
// eine kurze Chat-Meldung ("Fällt heute aus!", "Muss leider für Freitag absagen", "Verschoben auf morgen 10 Uhr").
const ACT_FILL = new Set(("ich wir du ihr er sie es man mich mir uns euch dich dir ihn ihm ihnen das der die den dem des dies diese dieser dieses ein eine einen einem einer " +
  "mein meine meinen dein deine unser unsere unseren euer eure leider heute morgen übermorgen abend früh mittag nachmittag vormittag am um uhr für fürs ab auf bis " +
  "von vom zum zur im in an mit bei beim und oder aber also dann doch jetzt nun erst schon bereits noch mal auch nur ganz komplett kurzfristig kurzerhand spontan " +
  "ersatzlos wieder diesmal deshalb deswegen daher sorry sry sorri hallo hi hey moin servus leute zusammen liebe lieben info infos kurz kurze kurzer update achtung " +
  "wichtig hinweis ok okay ja bitte danke ist sind wird werden wurde wurden worden muss müssen musst müsst kann können hat haben habe hab hatte hatten tut leid gerade " +
  "grad eben gleich nochmal so wie gesagt statt anstatt stattdessen neu neue neuer neues lassen lass lasst eh sowieso einfach heutige heutigen morgige morgigen " +
  "geplante geplanten nächste nächsten kommende kommenden erstmal vorerst nämlich beginnt beginnen startet starten fängt fangen anfangen geht gehts los losgehen " +
  "termin").split(" "));
function actRest(l, from, to, blanks) {
  const chars = l.split("");
  for (const [a, b] of blanks) for (let k = Math.max(a, 0); k < Math.min(b, chars.length); k++) chars[k] = " ";
  const t = chars.join("").slice(from, to).replace(/(?<![\p{L}])(?:wegen|aufgrund|mangels|durch)(?:\s+[\p{L}-]+){1,4}/gu, " ");
  return t.split(/[^\p{L}]+/u).filter((w) => w && !ACT_FILL.has(w) && !ACT_DAYWORD.test(w) && !/bedingt$/.test(w));
}

// Satzteil um eine Stelle (bis zum nächsten Komma, Doppelpunkt, Gedankenstrich), ohne angehängte Begründung
function actClause(l, pos, keepReason) {
  const b = /[,;:]|\s[–—-]\s/g;
  let start = 0, end = l.length, m;
  while ((m = b.exec(l))) {
    if (m.index < pos) start = m.index + m[0].length;
    else { end = m.index; break; }
  }
  if (!keepReason) {
    const r = /\s(?:weil|da|denn|zumal)\s/.exec(l.slice(pos, end));
    if (r) end = pos + r.index;
  }
  return [start, end];
}

// Absage-Ausdruck finden (der früheste im Satz). strong: der Absender sagt selbst ab ("absagen", "storniert")
const ACT_BEFORE_OK = /^(?:leider|heute|morgen|übermorgen|früh|abend|nachmittag|vormittag|mittag|kurzfristig|kurzerhand|spontan|ersatzlos|komplett|ganz|wieder|diesmal|also|dann|doch|deshalb|deswegen|daher|mal|auch|nämlich|einfach|schon|erstmal|vorerst|eh|sowieso|es|das|uhr|woche|wochenende|montag|dienstag|mittwoch|donnerstag|freitag|samstag|sonntag|\p{L}+bedingt)$/u;
const ACT_FOLLOW = /^(?:weil|da|denn|und|aber|wegen|aufgrund|leider|heute|morgen|übermorgen|am|um|bis|sorry|sry|ihr|leute|bitte|danke|lg|vg|gruß|grüße|liebe|lieben|bei|mit|für|fürs|wie|so|oder|sondern|jetzt|dann|also|stattdessen)$/;
function actParticleEnd(l, pos, strict) {
  const nx = /^\s*(\p{L}+)/u.exec(l.slice(pos));
  if (!nx) return !(strict && /^\s*\d/.test(l.slice(pos)));
  return strict ? /^(?:weil|da|denn|und|aber|wegen|leider|sorry|sry|bitte|danke|leute|ihr)$/.test(nx[1]) : ACT_FOLLOW.test(nx[1]);
}
// "fällt gut aus", "fällt klein aus" heißt nicht "fällt aus": das Wort vor "aus" muss passen
function actBeforeOk(l, s, at, from) {
  const m = /([\p{L}\d.:]+)\s*$/u.exec(l.slice(from, at));
  if (!m) return true;
  const w = m[1];
  if (/^[\d.:]+$/.test(w) || ACT_BEFORE_OK.test(w) || /^\p{Lu}/u.test(s.charAt(from + m.index))) return true;
  EV_RE.lastIndex = 0;
  const e = EV_RE.exec(w);
  return !!e && e[0] === w;
}
function actCancel(l, s, ments) {
  let m, best = null;
  const take = (start, end, strong, own) => { if (!best || start < best.start) best = { start, end, strong, own: own || [] }; };
  const zoneOf = (from) => l.slice(from).split(/[!?;:,]|(?<!\d)\./)[0]; // Punkt in "24.12." beendet nichts
  // fällt/fallen … aus | flach | weg | ins Wasser
  const fa = /(?<![\p{L}])f(?:ä|ae)ll(?:t|en)(?![\p{L}])/gu;
  while ((m = fa.exec(l))) {
    const from = m.index + m[0].length, zone = zoneOf(from);
    const p = /(?<![\p{L}])(aus|flach|weg|ins\s+wasser)(?![\p{L}])/gu;
    let q;
    while ((q = p.exec(zone))) {
      const at = from + q.index, end = at + q[0].length;
      if (!actParticleEnd(l, end)) continue; // "fällt aus dem Rahmen"
      if (q[1] === "aus" && !actBeforeOk(l, s, at, from)) break;
      take(m.index, end, false);
      break;
    }
  }
  const ac = /(?<![\p{L}])(ausf(?:ä|ae)llt|ausfallen|ausgefallen|flachf(?:ä|ae)llt|flachfallen|flachgefallen|wegf(?:ä|ae)llt|wegfallen|weggefallen|entf(?:ä|ae)llt|entfallen|ins\s+wasser\s+(?:fällt|fallen|gefallen))(?![\p{L}])/gu;
  while ((m = ac.exec(l))) {
    if (/^aus/.test(m[1]) && !actBeforeOk(l, s, m.index, 0)) continue;
    if (/^ent/.test(m[1])) {
      const [a, e] = actClause(l, m.index, true);
      if (/(?<![\p{L}])(?:mir|dir|ihm|uns|euch|ihnen)(?![\p{L}])/u.test(l.slice(a, e))) continue; // "Der Termin ist mir entfallen" = vergessen
    }
    // "Wir lassen das Training ausfallen": der Absender entscheidet selbst
    take(m.index, m.index + m[0].length, /^aus/.test(m[1]) && /(?<![\p{L}])(?:lassen|lass|lasst|ließen|ließ)(?![\p{L}])/u.test(l));
  }
  const an = /^(?:kurze\s+)?absage\s*:?\s*(?:(?:für|fürs|des|der|zum|zur|vom|von|den|das|die|dem)\s+)*/u.exec(l);
  if (an) {
    EV_RE.lastIndex = an[0].length;
    const e = EV_RE.exec(l);
    if (e && e.index === an[0].length && !EV_NOT.test(e[0])) {
      const n = actNouns(l, s).find((x) => x.start === e.index);
      if (n) { take(0, an[0].length, true); best.noun = n; }
    }
  }
  const st = /(?<![\p{L}])(abgesagt|absagen|abzusagen|storniert|stornieren|storniere|annulliert|(?:ge)?cancel+(?:ed|t)|gecancled)(?![\p{L}])/gu;
  while ((m = st.exec(l))) take(m.index, m.index + m[0].length, true);
  // "Wir sagen das Treffen ab" (aber nicht "sag mir ab wann")
  const sa = /(?<![\p{L}])sag(?:e|en|t|st|te|ten)?(?![\p{L}])/gu;
  while ((m = sa.exec(l))) {
    const from = m.index + m[0].length, q = /(?<![\p{L}])ab(?![\p{L}])/u.exec(zoneOf(from));
    if (q && actParticleEnd(l, from + q.index + 2, true)) take(m.index, from + q.index + 2, true);
  }
  // "findet (heute) nicht statt", "findet kein Training statt", "kann nicht stattfinden" –
  // aber "findet nicht am Dienstag statt" verneint nur den Tag (eher eine Verschiebung)
  const fs = /(?<![\p{L}])finde[nt](?![\p{L}])/gu;
  while ((m = fs.exec(l))) {
    const from = m.index + m[0].length;
    const q = /(?<![\p{L}])(nicht|kein(?:e|en)?)(?![\p{L}])([^]*?)(?<![\p{L}])statt(?![\p{L}])/u.exec(zoneOf(from));
    if (!q) continue;
    const neg = from + q.index, end = neg + q[0].length;
    if (!actParticleEnd(l, end) || ments.some((x) => x.start >= neg && x.end <= end && q[1] === "nicht")) continue;
    take(m.index, end, false, [[neg, neg + q[1].length]]);
  }
  const sf = /(?<![\p{L}])(nicht|kein(?:e|en)?)(?![\p{L}])([^.!?;:,]{0,40}?)(?<![\p{L}])stattfinden(?![\p{L}])/gu;
  while ((m = sf.exec(l))) {
    const a = m.index, b = m.index + m[0].length;
    if (!ments.some((x) => x.start >= a && x.end <= b && m[1] === "nicht")) take(a, b, false, [[a, a + m[1].length]]);
  }
  return best;
}

const ACT_MOVE = /(?<![\p{L}])(?:verschieb(?:e|en|t|st)|verschoben|verschiebung|terminverschiebung|verleg(?:e|en|t|st|te|ten)|verlegung|vorverleg\p{L}*|vorgezogen|vorziehen|umgebucht|umbuchen|umgelegt|umterminiert|neu\s+(?:angesetzt|terminiert|geplant|vereinbart)|geändert|ändert\s+sich|ändern\s+sich|terminänderung|zeitänderung|uhrzeitänderung)(?![\p{L}])/u;
const ACT_NEWTERM = /(?<![\p{L}])(?:neu(?:er|e|es|en)?\s+(?:termin|uhrzeit|zeit|datum|tag|beginn|startzeit|anfangszeit)|ersatztermin|nachholtermin|ausweichtermin|neu(?=\s*:))(?![\p{L}])/u;
const ACT_CATCHUP = /(?<![\p{L}])(?:nachgeholt|nachholen|nachzuholen|holen\s+(?:\p{L}+\s+){0,3}?nach)(?![\p{L}])/u;
const ACT_NEG = /(?<![\p{L}])(?:nichts|nix|niemand|nicht|nich|net|kein|keine|keinen|keiner|keinem|keines|nie|niemals|nimmer|weder)(?![\p{L}])/u;
const ACT_UNSURE = /(?<![\p{L}])(?:vielleicht|eventuell|evtl|soll|gehört|glaube|glaub|denke|vermute|schätze|wetterbericht|vorhersage|prognose|möglicherweise|wahrscheinlich|vermutlich|wohl|womöglich|unter umständen|könnte|könnten|dürfte|dürften|würde|würden|wäre|wären|falls|wenn|wenns|sofern|ob|sonst|ansonsten|hoffe|hoffentlich|befürchte|fürchte|vorschlag|schlage|schlag|lass uns|lasst uns|sollen wir|wollen wir|können wir|könnten wir|sollten wir|was hältst|was haltet|wie wäre|wie wärs|geht das|passt das|passt dir|passt euch|passt es|gerücht|angeblich|unklar|ungewiss|unsicher|noch nicht klar|noch nicht sicher|noch nicht fest|steht noch nicht|droht|drohen|überlegen|überlege|überlegt|kann sein|mal schauen|mal sehen|schauen wir|sehen wir mal|bei (?:regen|schnee|gewitter|sturm|glätte|glatteis|unwetter|schlechtem|schlechter|starkem|starker|zu wenig|weniger|krankheit|hitze))(?![\p{L}])/u;
const ACT_OPPOSITE = /(?<![\p{L}])(?:versehen|irrtum|irrtümlich|fälschlich\p{L}*|zurückgenommen|zurückgezogen|rückgängig|aufgehoben|widerrufen|trotzdem|dennoch|wie geplant|wie gewohnt|wie immer|wie besprochen|planmäßig|regulär|doch\s+statt|finde[nt]\s+(?:\p{L}+\s+){0,4}?statt|stattfinden\s+wird|wieder\s+statt|steht\s+(?:noch|fest)|bleibt\s+(?:bestehen|es|wie|unverändert)|doch\s+nicht)(?![\p{L}])/u;
// Bitte an den Nutzer ("Kannst du den Termin absagen?", "Bitte sag beim Zahnarzt ab") ist eine Aufgabe, keine Absage
const ACT_REQUEST = /(?<![\p{L}])(?:kannst du|könntest du|würdest du|könnt ihr|könntet ihr|du musst|du solltest|du sollst|musst du|ihr müsst|müsst ihr|denk dran|denk daran|denkt dran|vergiss nicht|nicht vergessen|bitte(?!\s+(?:beachten|beachte|notieren|notiere|merken|vormerken))|(?:können|könnten|würden|müssten|sollten)\s+sie)(?![\p{L}])/u;
const ACT_IMPERATIVE = /^(?:bitte\s+)?(?:sag|sagt|verschieb|verschiebe|verleg|verlege|storniere|stornier)(?![\p{L}])/u;
// Frage mit Verb vorn ("Fällt das Training heute aus", "Wird das Meeting verschoben?"), auch ohne Fragezeichen
const ACT_VERB_FIRST = /^(?:(?:hallo|hi|hey|moin|leute|du|sag mal|kurze frage|frage)[\s,!:]+)*(?:fällt|fallen|findet|finden|wird|werden|ist|sind|kann|können|soll|sollen|hat|haben|hast|habt|verschieben|verschiebt|verlegen|verlegt|sagst|sagt|sagen|geht|gibt|bleibt|treffen|sehen|machen)\s+(?:der|die|das|den|dem|ein|eine|einen|unser\p{L}*|euer|eure|dein\p{L}*|mein\p{L}*|ihr\p{L}*|es|wir|ihr|du|sie|er|man|\p{L}*(?:training|termin|treffen|meeting|party|kurs|probe|spiel))(?![\p{L}])/u;
function actQuestion(l, pos) {
  const next = l.slice(pos).search(/[,;:!]|(?<!\d)\./);
  if (l.slice(pos, next < 0 ? l.length : pos + next).includes("?")) return true;
  if (ACT_VERB_FIRST.test(l)) return true;
  return /\?\s*$/.test(l) && /(?<![\p{L}])(?:oder|ne|nä|gell|gelle|nicht|richtig|stimmt\p{L}*|ja|right)\s*\?+\s*$/u.test(l);
}
// Verneinung außerhalb des Ausdrucks selbst ("findet nicht statt"), außerhalb von Begründungen ("weil der Trainer nicht kann")
// und außerhalb eines anderen Satzteils, der nur sagt, dass jemand nicht kann ("Ich kann nicht, muss leider absagen")
function actNegated(l, pos, blanks) {
  const chars = l.split("");
  for (const [a, b] of blanks) for (let k = a; k < b; k++) chars[k] = " ";
  const t = chars.join("");
  const b = /[,;:]|\s[–—-]\s/g;
  let start = 0, m;
  const parts = [];
  while ((m = b.exec(t))) { parts.push([start, m.index]); start = m.index + m[0].length; }
  parts.push([start, t.length]);
  return parts.some(([a, e]) => {
    const own = pos >= a && pos <= e;
    const core = t.slice(a, e).replace(/(?<![\p{L}])(?:weil|da|denn|zumal)(?![\p{L}])[^]*$/u, "");
    if (!own && /(?<![\p{L}])(?:kann|kannst|können|könnt|schaffe|schaffst|schaffen|schafft|komme|kommst|kommen|kommt|bin|bist|sind|seid|geht|gehts|klappt)(?![\p{L}])/u.test(core)) return false;
    return ACT_NEG.test(core);
  });
}

function actItem(action, name, date, time, s, refDate) {
  const type = name.type;
  return {
    type, category: categorize(type, `${name.title} ${s}`), end_time: null, recurrence: "none", title: name.title, details: s, date, time,
    date_kind: date || action === "änderung" ? "exact" : "none", priority: type === "event" ? "high" : "normal", goal_amount_eur: null,
    confidence: 0.7, quote: s, action, ref: name.ref,
  };
}
const ACT_FALLBACK = { title: "Termin", ref: null, type: "event" };

/**
 * Prüft einen Satz auf Absage oder Verschiebung.
 * null: hat damit nichts zu tun (normale Erkennung). Sonst { items, related, carry, followUp }:
 * related = der Satz meint einen vorhandenen Termin (kein normaler Eintrag daraus), carry = Name für einen
 * Folgesatz ("Termin wird verschoben. Neuer Termin: Freitag 10 Uhr"), followUp = Satz bringt nur die neue Angabe.
 */
function actSentence(raw, refDate) {
  const s = actChat(raw.replace(/^(?:(?:betreff|re|aw|wg|fwd?)\s*:\s*)+/i, "").trim());
  const l = s.toLowerCase();
  if (!l || l.length !== s.length) return null;
  const dates = actDates(l, refDate);
  const ments = [...dates, ...actTimes(l).filter((t) => !dates.some((d) => t.start < d.end && d.start < t.end))].sort((a, b) => a.start - b.start);
  const nouns = actNouns(l, s);
  const spans = actSpans(l, ments);
  let cancel = actCancel(l, s, ments);
  const move = ACT_MOVE.exec(l), newTerm = ACT_NEWTERM.exec(l), catchUp = ACT_CATCHUP.exec(l);
  const t3cues = [...spans.news.values()].filter((c) => /^(?:jetzt|nun|erst|doch|sondern|stattdessen|statt dessen)$/.test(c.cue));
  const t3 = t3cues.length > 0;
  const t2 = spans.olds.size > 0 && ments.some((x, i) => !spans.olds.has(i) && x.how !== "past");
  // "Heute kein Training!": nur als kurze Meldung mit genauem Tag
  if (!cancel && !move && !newTerm && !catchUp && !t3 && !t2) {
    for (const n of nouns) {
      const c = actNounCtx(l, n);
      if (!c.det || !/^kein/.test(c.det) || c.prep) continue;
      const at = l.lastIndexOf(c.det, n.start);
      const [a, e] = actClause(l, n.start);
      if (!dates.some((d) => d.start >= a && d.end <= e && d.date)) break;
      if (actRest(l, a, e, [[at, n.end], ...ments.map((x) => [x.start, x.end])]).filter((w) => !/^(?:gibt|gibts|haben|findet|statt)$/.test(w)).length) break;
      cancel = { start: at, end: n.end, strong: false, own: [[at, at + c.det.length]], noun: n };
      break;
    }
  }
  if (!cancel && !move && !newTerm && !catchUp && !t3 && !t2) return null;

  const trigger = cancel ? cancel.start : move ? move.index : newTerm ? newTerm.index : catchUp ? catchUp.index :
    Math.min(...[...t3cues, ...spans.olds.values()].map((c) => c.at));
  const [cs, ce] = actClause(l, trigger);
  const [rs, re] = actClause(l, trigger, true);
  const mentBlanks = ments.map((x) => [x.start, x.end]);
  // Bitte an den Nutzer oder Erinnerung an ihn: normale Erkennung (eine Aufgabe)
  if (ACT_REQUEST.test(l.slice(rs, re)) || ACT_IMPERATIVE.test(l)) return null;
  // Wer kommt später ("Ich komme erst um 20 Uhr")? Das verschiebt keinen Termin.
  if (!cancel && !move && !newTerm && !catchUp && /(?<![\p{L}])(?:ich|wir|du|ihr)(?![\p{L}])/u.test(l) && /(?<![\p{L}])(?:komme|kommen|kommst|kommt|bin|sind|bist|seid|schaffe|schaffen|schaffst|schafft)(?![\p{L}])/u.test(l)) return null;

  // Welcher Termin? Erst im Satzteil mit dem Auslöser, dann im ganzen Satz. Nicht "fürs Training" (Lisa fällt fürs Training aus).
  const subject = (preps, from, to, noIndef) => nouns.find((n) => {
    if (n.start < from || n.end > to) return false;
    const c = actNounCtx(l, n);
    if (c.det && /^kein/.test(c.det) && !(cancel && cancel.noun === n) && !/(?<![\p{L}])finde[nt](?![\p{L}])/u.test(l)) return false;
    if (noIndef && c.det && /^(?:ein|eine|einen|einem|einer|eines)$/.test(c.det)) return false;
    return !c.prep || preps.includes(c.prep);
  });

  // ---- Absage ----
  const instead = /(?<![\p{L}])(?:statt\s+dessen|stattdessen|ersatzweise)(?![\p{L}])/u.exec(l);
  let insteadNew = null;
  if (cancel && instead) {
    // "…, stattdessen (trainieren wir) am Donnerstag" ist eine Verschiebung; "stattdessen gehen wir ins Kino" nicht
    const [is, ie] = actClause(l, instead.index);
    const rest = actRest(l, instead.index + instead[0].length, ie, mentBlanks).filter((w) => !/^(?:trainieren|treffen|proben|spielen|machen|findet|finden|statt|gibt|gibts|holen|nach|sehen)$/.test(w));
    const nm = ments.filter((x) => x.start > instead.index && x.end <= ie && (x.date || x.time));
    if (!rest.length && nm.length && is <= instead.index) insteadNew = nm;
  }
  if (cancel && /(?<![\p{L}])(?:bewerbung\p{L}*|bewerber\p{L}*|zusage)(?![\p{L}])/u.test(l)) return null;
  const cancelIsMove = cancel && (insteadNew || (newTerm && newTerm.index > cancel.start) || (catchUp && catchUp.index > cancel.start));
  if (cancel && !cancelIsMove) {
    const n0 = cancel.noun || subject(cancel.strong ? ["für", "fürs", "beim", "bei", "zum", "zur"] : [], cs, ce) ||
      subject(cancel.strong ? ["für", "fürs", "beim", "bei", "zum", "zur"] : [], 0, l.length);
    let name = null;
    if (n0) name = actName(s, l, n0, nouns);
    else {
      // ohne Nennung, was ausfällt: nur als kurze Meldung ("Fällt heute aus!", "Muss leider für Freitag absagen")
      const rest = actRest(l, cs, ce, [[cancel.start, cancel.end], ...mentBlanks]);
      const persons = l.slice(cs, ce).match(/(?<![\p{L}])(?:ich|wir|du|ihr|er|sie|man)(?![\p{L}])/gu) || [];
      if (rest.length) return null;
      if (cancel.strong ? persons.some((p) => !/^(?:ich|wir)$/.test(p)) : persons.length) return null;
      name = ACT_FALLBACK;
    }
    const related = { items: [], related: true, carry: name };
    if (actQuestion(l, cancel.start) || ACT_UNSURE.test(l)) return related;
    if (actNegated(l, cancel.start, cancel.own) ||
      ACT_OPPOSITE.test(l.slice(0, cancel.start) + " ".repeat(cancel.end - cancel.start) + l.slice(cancel.end))) return null;
    // Welcher Tag fällt aus? Im Satzteil mit dem Auslöser, sonst in dem mit dem Termin-Wort, sonst davor
    // ("Am Freitag, dem 18.12., fällt das Training aus") – nie dahinter ("…, stattdessen gehen wir Freitag ins Kino").
    // Unklar oder vergangen: lieber keine Absage.
    const inside = (x, a, e) => x.start >= a && x.end <= e;
    let [ps, pe] = [cs, ce];
    let pool = dates.filter((d) => inside(d, ps, pe));
    if (!pool.length && n0 && !inside(n0, cs, ce)) { [ps, pe] = actClause(l, n0.start); pool = dates.filter((d) => inside(d, ps, pe)); }
    if (!pool.length) { [ps, pe] = [0, cs]; pool = dates.filter((d) => inside(d, ps, pe)); }
    if (pool.some((d) => d.how === "past")) return null;
    if (pool.some((d) => d.how === "vague" || d.how === "series")) return related;
    const explicit = pool.filter((d) => d.how === "explicit");
    const use = explicit.length ? explicit : pool;
    const days = [...new Set(use.map((d) => d.date))];
    if (days.length > 1) {
      // "heute und morgen", "am Montag und Dienstag": jeder Tag eine Absage; sonst unklar
      for (let k = 1; k < use.length; k++) if (!/^[\s,]*(?:und|sowie|,)?[\s,]*(?:am|den)?\s*$/.test(l.slice(use[k - 1].end, use[k].start))) return related;
    }
    let tpool = ments.filter((x) => x.time && inside(x, cs, ce));
    if (!tpool.length) tpool = ments.filter((x) => x.time && inside(x, ps, pe));
    const time = tpool.length ? tpool[0].time : null;
    // Weder was noch wann ("Muss leider absagen"): zu wenig, um einen Termin herauszunehmen
    if (name === ACT_FALLBACK && !days.length) return related;
    related.items = (days.length ? days : [null]).map((d) => actItem("absage", name, d, time, raw.trim(), refDate));
    return related;
  }

  // ---- Verschiebung ----
  const preps = newTerm || catchUp ? ["für", "fürs", "zum", "zur"] : [];
  if (newTerm) for (let k = nouns.length - 1; k >= 0; k--) if (nouns[k].start < newTerm.index + newTerm[0].length && nouns[k].end > newTerm.index) nouns.splice(k, 1);
  const onlyT3 = t3 && !move && !newTerm && !catchUp && !t2 && !cancel;
  const upTo = onlyT3 && !t3cues.some((c) => /^(?:jetzt|nun)$/.test(c.cue)) ? Math.min(...t3cues.map((c) => c.at)) : l.length;
  let n0 = cancel && cancel.noun ? cancel.noun : subject(preps, cs, Math.min(ce, upTo), t3 && !move) || subject(preps, 0, upTo, t3 && !move);
  let name = n0 ? actName(s, l, n0, nouns) : null;
  // "Wir treffen uns jetzt erst um 20 Uhr"
  if (!name && /(?<![\p{L}])(?:treffen|sehen)\s+(?:wir\s+)?uns(?![\p{L}])/u.test(l)) name = { title: "Treffen", ref: "Treffen", type: "event" };
  if (!name && newTerm && /termin/.test(newTerm[0])) name = { title: "Termin", ref: "Termin", type: "event" };
  if (!name) {
    // kurze Meldung ohne Nennung ("Verschoben auf morgen 10 Uhr", "Jetzt erst um 20 Uhr!")
    const cueBlanks = [];
    const cueRe = /(?<![\p{L}])(?:verschieb\p{L}*|terminverschiebung|\p{L}*änderung|verschoben|verleg\p{L}*|vorverleg\p{L}*|vorgezogen|umgebucht|umgelegt|geändert|ändert|sich|statt|anstatt|von|vom|nach|nicht|mehr|sondern|neu\p{L}*|uhrzeit|zeit|datum|tag|ersatztermin|nachholtermin|nachgeholt)(?![\p{L}])/gu;
    let m;
    while ((m = cueRe.exec(l))) cueBlanks.push([m.index, m.index + m[0].length]);
    if (actRest(l, 0, l.length, [...cueBlanks, ...mentBlanks]).length) return null;
    if (/(?<![\p{L}])(?:ich|du|ihr|er|sie|man|das|dies|dieses)(?![\p{L}])/u.test(l)) return null;
    if (!move && !newTerm && !catchUp && /(?<![\p{L}])wir(?![\p{L}])/u.test(l)) return null;
    name = ACT_FALLBACK;
  }
  const related = { items: [], related: true, carry: name, followUp: !n0 && (!!newTerm || t3) };
  if (actQuestion(l, trigger) || ACT_UNSURE.test(l) || /(?<![\p{L}])lieber(?![\p{L}])/u.test(l)) return related;
  // "Das Meeting wird nicht verschoben": normale Erkennung. "nicht mehr am Dienstag, sondern …" ist keine Verneinung.
  const oldBlanks = [...spans.olds.keys()].map((i) => [l.lastIndexOf("nicht", ments[i].start), ments[i].end]).filter(([a, b]) => a >= 0 && b - a < 30);
  if (actNegated(l, trigger, [...oldBlanks, ...(cancel ? cancel.own : [])])) return null;
  // neue Angabe: hinter "auf/jetzt/erst/neu…"; sonst alles außer der alten; sonst was hinter dem Verschiebe-Wort steht
  let fresh;
  if (insteadNew) fresh = insteadNew;
  else if (spans.news.size) fresh = [...spans.news.keys()].map((i) => ments[i]);
  else if (catchUp) {
    const [a, e] = actClause(l, catchUp.index, true);
    fresh = ments.filter((x, i) => !spans.olds.has(i) && x.start >= a && x.end <= e && (!cancel || x.start > cancel.end));
  } else if (spans.olds.size) fresh = ments.filter((x, i) => !spans.olds.has(i));
  else fresh = ments.filter((x) => x.start > (move ? move.index + move[0].length : newTerm ? newTerm.index : trigger));
  fresh = fresh.sort((a, b) => a.start - b.start);
  const fd = fresh.filter((x) => x.how && x.how !== "series");
  const explicit = fd.find((x) => x.how === "explicit"), relative = fd.find((x) => x.how === "relative");
  if (!explicit && !relative && fd.length) return related; // "auf nächste Woche": zu ungenau
  const date = (explicit || relative || {}).date || null;
  const tm = fresh.find((x) => x.time);
  const time = tm ? tm.time : null;
  if (!date && !time) return { ...related, noInfo: !fd.length }; // "wird verschoben, neuer Termin folgt"
  related.items = [actItem("änderung", name, date, time, raw.trim(), refDate)];
  return related;
}

// Alte Angaben ("statt am Dienstag", "von Montag auf …") für normale Einträge ausblenden
function actWithoutOld(s, refDate) {
  if (!/(?<![\p{L}])(?:statt|anstatt|anstelle|vorher|zuvor|ursprünglich|eigentlich|bisher|bislang|nicht|alter|vom|von)(?![\p{L}])/iu.test(s)) return s;
  const l = s.toLowerCase();
  if (l.length !== s.length) return s;
  const dates = actDates(l, refDate);
  const ments = [...dates, ...actTimes(l).filter((t) => !dates.some((d) => t.start < d.end && d.start < t.end))].sort((a, b) => a.start - b.start);
  const { olds } = actSpans(l, ments);
  if (!olds.size) return s;
  const chars = s.split("");
  for (const i of olds.keys()) for (let k = ments[i].start; k < ments[i].end; k++) chars[k] = " ";
  return chars.join("");
}

/**
 * Absagen und Verschiebungen aller Sätze. Ergebnis: Map Satz-Nummer -> Einträge und die Menge der Sätze,
 * aus denen kein normaler Eintrag mehr entstehen soll. Zwei Sätze werden zusammengelegt, wenn der zweite nur
 * die neue Angabe bringt ("Das Meeting am Montag fällt aus. Neuer Termin: Mittwoch, 10 Uhr.").
 */
function actAll(sentences, refDate) {
  const res = sentences.map((s) => actSentence(s, refDate));
  const items = new Map(), skip = new Set();
  for (let i = 0; i < res.length; i++) {
    const r = res[i];
    if (!r || !r.related) continue;
    skip.add(i);
    const nx = res[i + 1];
    if (r.carry && r.carry !== ACT_FALLBACK && nx && nx.followUp && nx.items.length === 1 && nx.items[0].action === "änderung") {
      const it = nx.items[0], prev = r.items.length === 1 && r.items[0].action === "änderung" ? r.items[0] : null;
      const s = `${sentences[i].trim()} ${sentences[i + 1].trim()}`;
      // "Training ist jetzt am Mittwoch. Neue Uhrzeit: 19 Uhr." – beides gehört zusammen
      nx.items = [{ ...it, type: r.carry.type, category: categorize(r.carry.type, `${r.carry.title} ${s}`), title: r.carry.title, ref: r.carry.ref,
        date: it.date || (prev && prev.date) || null, time: it.time || (prev && prev.time) || null, details: s, quote: s }];
      continue;
    }
    if (r.items.length) items.set(i, r.items);
  }
  return { items, skip };
}

function heuristicExtract(text, refDate = today()) {
  const out = [];
  // Bei Mails steht der Inhalt im Text, der Betreff würde nur doppelt erkannt
  const subjectLine = (text.match(/^Betreff:(.*)\n+/i) || [])[1] || "";
  const withoutSubject = text.replace(/^Betreff:.*\n+/i, "");
  const hasBody = !!withoutSubject.trim();
  if (hasBody) text = withoutSubject;
  // Satzende, aber nicht nach Datumsangaben wie "3.12."
  const sentences = text.split(/(?<!\b(?:Dr|Fr|Hr|Hrn|Prof|ca|bzw|Str|Nr|z\.B|u\.a)\.)(?<=[^\d\s][.!?])\s+|(?<=\s\d{1,2}\.\d{1,2}\.)\s+(?=[A-ZÄÖÜ])|\n+/).map((s) => s.trim()).filter(Boolean);
  // Absagen und Verschiebungen zuerst. Ihre Sätze liefern auch kein Datum für Nachbarsätze (das alte Datum wäre falsch).
  const acts = actAll(sentences, refDate);
  const whole = acts.skip.size ? findDate(sentences.filter((_, i) => !acts.skip.has(i)).join("\n"), refDate) : findDate(text, refDate);
  for (let si = 0; si < sentences.length; si++) {
    const s = sentences[si];
    if (acts.items.has(si)) out.push(...acts.items.get(si));
    if (acts.skip.has(si)) continue;
    const plain = actWithoutOld(s, refDate);
    let { date, kind } = findDate(plain, refDate);
    // Datum steht oft im Nachbarsatz ("Wir müssen Reifen wechseln. Am besten diese Woche.")
    if (!date && whole.date) ({ date, kind } = whole);
    const time = findTime(plain);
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
  if (hasBody && subjectLine.trim() && !out.some((i) => i.action)) actFromSubject(out, subjectLine, sentences, refDate);
  for (const i of out) {
    if (i.action === undefined) i.action = null;
    if (i.ref === undefined) i.ref = null;
  }
  return out;
}

// Mail, deren Betreff die Absage/Verschiebung trägt ("Betreff: Training am Donnerstag fällt aus", "Betreff: Terminänderung")
function actFromSubject(out, subjectLine, sentences, refDate) {
  const r = actSentence(subjectLine, refDate);
  if (!r || !r.related) return;
  // Meint ein Satz des Textes denselben Termin? (nennt ihn, oder nennt nur "Termin"/"Treffen" und nichts Neues)
  const same = (txt, ref) => {
    const t = actChat(txt), l = t.toLowerCase();
    if (ref && l.includes(ref.toLowerCase())) return true;
    const ns = actNouns(l, t);
    return ns.length > 0 && ns.every((n) => ACT_GENERIC.test(n.base)) && !/(?<![\p{L}])(?:statt\p{L}*|neu\p{L}*|ersatz\p{L}*|nachhol\p{L}*)(?![\p{L}])/u.test(l);
  };
  if (r.items.length) {
    const it = r.items[0];
    if (it.action === "absage" && !it.date && it.ref && r.items.length === 1) {
      // Tag und Uhrzeit stehen im Text: "Betreff: Training abgesagt" + "Der Termin am Donnerstag um 18 Uhr …"
      for (const s of sentences) {
        if (!same(s, it.ref)) continue;
        const l = actChat(s).toLowerCase();
        if (l.length !== s.length) continue;
        const ds = actDates(l, refDate);
        if (ds.some((d) => !d.date)) break;
        const ex = ds.filter((d) => d.how === "explicit");
        const days = [...new Set((ex.length ? ex : ds).map((d) => d.date))];
        if (days.length !== 1) continue;
        const tm = actTimes(l).find((x) => !ds.some((d) => x.start < d.end && d.start < x.end));
        Object.assign(it, { date: days[0], time: tm ? tm.time : null, date_kind: "exact" });
        break;
      }
    }
    // Normale Einträge zu demselben Termin fallen weg (er fällt ja aus / ist verschoben)
    for (const i of out.filter((x) => x.type === "event" && !x.action && (it.ref ? same(x.details, it.ref) : x.date === it.date))) out.splice(out.indexOf(i), 1);
    out.push(...r.items);
    return;
  }
  // "Betreff: Terminverschiebung" + "Ihr Termin ist am 10.12. um 11 Uhr": der eine Termin im Text ist der neue
  if (!r.noInfo) return;
  const events = out.filter((i) => i.type === "event" && i.date && !i.action);
  if (events.length !== 1) return;
  const ev = events[0];
  const t = actChat(ev.details), l = t.toLowerCase();
  const nouns = actNouns(l, t);
  const n0 = nouns.find((n) => !actNounCtx(l, n).prep);
  const name = n0 ? actName(t, l, n0, nouns) : r.carry;
  Object.assign(ev, { title: name.title, ref: name.ref, action: "änderung", date_kind: "exact" });
}

this.erinnaExtract = function(text, refDate){ return JSON.stringify(heuristicExtract(String(text), String(refDate))); };
this.erinnaFindDate = function(text, refDate){ return JSON.stringify(findDate(String(text), String(refDate))); };
this.erinnaCategorize = function(type, text){ return categorize(String(type), String(text)); };
}).call(this);
"""#
}
