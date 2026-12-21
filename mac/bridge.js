// Erinna (Mac) – Brücke zu Notizen, Kalender, Erinnerungen und der Offline-Erkennung.
// Aufruf: osascript -l JavaScript bridge.js <befehl> <json-datei>
// Antwort: JSON auf stdout.
ObjC.import("Foundation");

function readFile(path) {
  const s = $.NSString.stringWithContentsOfFileEncodingError(path, $.NSUTF8StringEncoding, null);
  return s.isNil() ? "" : s.js;
}

function parseLocal(date, time) {
  const [y, m, d] = date.split("-").map(Number);
  if (time) {
    const [hh, mm] = time.split(":").map(Number);
    return new Date(y, m - 1, d, hh, mm);
  }
  return new Date(y, m - 1, d);
}

const cmds = {
  // Notizen, die seit <since> (Unix-Sekunden) geändert wurden
  notes(arg) {
    const N = Application("Notes");
    const ids = N.notes.id();
    const mod = N.notes.modificationDate();
    const out = [];
    for (let i = 0; i < ids.length; i++) {
      const t = mod[i] ? mod[i].getTime() / 1000 : 0;
      if (t <= arg.since) continue;
      const n = N.notes.byId(ids[i]);
      let folder = "";
      try { folder = n.container().name(); } catch (e) {}
      if (/zuletzt gelöscht|recently deleted/i.test(folder)) continue;
      out.push({ id: ids[i], name: n.name(), modified: t, text: n.plaintext() });
    }
    return out;
  },

  // Offline-Regeln aus der iPhone-App (ios/tools/heuristic.bundle.js)
  heuristic(arg) {
    (0, eval)(readFile(arg.bundle));
    return arg.texts.map((x) => JSON.parse(erinnaExtract(x.text, x.ref)));
  },

  // Kalender "Erinna" finden oder anlegen; sonst Fallback
  ensureCalendar(arg) {
    const C = Application("Calendar");
    const names = C.calendars.name();
    if (names.indexOf(arg.name) >= 0) return { name: arg.name, created: false };
    try {
      C.calendars.push(C.Calendar({ name: arg.name, description: "Automatisch von Erinna eingetragen" }));
      delay(1);
      if (C.calendars.name().indexOf(arg.name) >= 0) return { name: arg.name, created: true };
    } catch (e) {}
    return { name: arg.fallback, created: false, fallback: true };
  },

  // Termin mit Erinnerungen anlegen
  addEvent(arg) {
    const C = Application("Calendar");
    const cal = C.calendars.byName(arg.calendar);
    const start = parseLocal(arg.date, arg.time);
    let end;
    if (arg.time) {
      end = arg.end_time ? parseLocal(arg.date, arg.end_time) : new Date(start.getTime() + 3600 * 1000);
      if (end <= start) end = new Date(start.getTime() + 3600 * 1000);
    } else {
      end = new Date(start.getTime() + 24 * 3600 * 1000);
    }
    const props = { summary: arg.title, startDate: start, endDate: end, alldayEvent: !arg.time, description: arg.description };
    if (arg.yearly) props.recurrence = "FREQ=YEARLY;INTERVAL=1";
    if (arg.location) props.location = arg.location;
    const ev = C.Event(props);
    cal.events.push(ev);
    for (const minutes of arg.alarms) {
      ev.displayAlarms.push(C.DisplayAlarm({ triggerInterval: -minutes }));
    }
    return { uid: ev.uid() };
  },

  // Schalter vom iPhone: ganztägiger Termin am 01.01.2000, Notiz "erinna-config:{json}"
  getConfig(arg) {
    const C = Application("Calendar");
    if (C.calendars.name().indexOf(arg.calendar) < 0) return {};
    const evs = C.calendars.byName(arg.calendar).events.whose({ _and: [
      { startDate: { _greaterThan: new Date(1999, 11, 31, 12) } }, { startDate: { _lessThan: new Date(2000, 0, 1, 12) } }] });
    const notes = evs.description();
    for (const n of notes) {
      const m = (n || "").match(/erinna-config:(\{[\s\S]*\})/);
      if (m) { try { return JSON.parse(m[1]); } catch (e) {} }
    }
    return {};
  },

  // Status fürs iPhone: ganztägiger Termin am 02.01.2000, Notiz "erinna-status:{json}"
  putStatus(arg) {
    const C = Application("Calendar");
    let name = arg.calendar;
    if (C.calendars.name().indexOf(name) < 0) name = cmds.ensureCalendar({ name: arg.calendar, fallback: arg.fallback }).name;
    const cal = C.calendars.byName(name);
    const day = new Date(2000, 0, 2);
    const evs = cal.events.whose({ _and: [
      { startDate: { _greaterThan: new Date(2000, 0, 1, 12) } }, { startDate: { _lessThan: new Date(2000, 0, 2, 12) } }] });
    const desc = "erinna-status:" + arg.json;
    const titles = evs.summary();
    for (let i = 0; i < titles.length; i++) {
      if (titles[i] === "⚙️ Erinna Status") { evs[i].description = desc; return { updated: true }; }
    }
    cal.events.push(C.Event({ summary: "⚙️ Erinna Status", startDate: day, endDate: new Date(2000, 0, 3), alldayEvent: true, description: desc }));
    return { created: true };
  },

  // Erinnerung (poppt auch auf dem iPhone auf)
  addReminder(arg) {
    const R = Application("Reminders");
    const list = R.defaultList();
    const props = { name: arg.title, body: arg.body };
    if (arg.remind_at) props.remindMeDate = new Date(arg.remind_at * 1000);
    const r = R.Reminder(props);
    list.reminders.push(r);
    return { id: r.id() };
  },
};

function run(argv) {
  const arg = argv[1] ? JSON.parse(readFile(argv[1]) || "{}") : {};
  return JSON.stringify(cmds[argv[0]](arg));
}
