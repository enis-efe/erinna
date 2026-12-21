import Foundation

// Erinnerungsplan und Mitteilungstexte: reine Logik ohne UIKit/UserNotifications (deshalb auch ohne iPhone testbar).
// Geplant und verschickt wird in Reminders.swift.

// MARK: - Wichtigkeit

extension Item {
    /// 0 bis 100: wie wichtig der Eintrag ist. Die KI setzt `priority` (high/normal/low), dazu zählen
    /// Kategorie und wie bald es ist. Damit sortiert Erinna die Erinnerungen eines Tages: Wichtigstes zuerst.
    func importance(ref: String = Day.today()) -> Int {
        var s: Int
        switch priority {
        case "high": s = 60
        case "low": s = 0
        default: s = 30
        }
        switch category {
        case .gesundheit, .frist: s += 25
        case .zahlung, .reise, .vertrag, .uni: s += 20
        case .termin: s += 15
        case .geburtstag, .paket: s += 10
        case .aufgabe, .einkauf: s += 5
        case .ziel: s += 0
        }
        if let d = date {
            switch Day.between(ref, d) {
            case ...0: s += 15
            case 1: s += 10
            case 2: s += 5
            case 3: s += 2
            default: break
            }
        }
        return min(100, max(0, s))
    }

    /// "aus WhatsApp · Mama", "aus einem Screenshot", "selbst eingetragen"
    var originText: String {
        let from: String
        switch source {
        case "Kontakte": from = "aus deinen Kontakten"
        case "Manuell", "": from = "selbst eingetragen"
        case "Screenshot": from = "aus einem Screenshot"
        case "Foto": from = "aus einem Foto"
        case "Geteilt": from = "über Teilen"
        case "Zuhören": from = "beim Zuhören erkannt"
        case "Kopiert": from = "aus kopiertem Text"
        case "Erinna": from = "von Erinna vorgeschlagen"
        default: from = "aus \(source)"
        }
        return sender.isEmpty ? from : "\(from) · \(sender)"
    }

    /// Ganz kurz für Mitteilungen: "Mama · WhatsApp", "WhatsApp", "" (selbst eingetragen)
    var originShort: String {
        let src: String
        switch source {
        case "Manuell", "", "Kontakte", "Erinna": src = ""
        default: src = source
        }
        return [sender, src].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// "morgen um 14:00 Uhr", "Donnerstag (in 3 Tagen)", "bis Freitag"
    func whenText(ref: String = Day.today()) -> String {
        guard let d = date else { return "ohne festen Termin" }
        var s = (dateKind == "deadline" ? "bis " : "") + Day.human(d, ref: ref)
        if let t = time { s += " um \(t) Uhr" }
        return s
    }

    /// Fristen, Zahlungen und Verträge (bekommen auf Wunsch zusätzlich 1 Woche vorher eine Erinnerung)
    var isDeadlineLike: Bool {
        category == .frist || category == .zahlung || category == .vertrag || (type == .task && dateKind == "deadline")
    }

    /// Kleinkram: Pakete und alles, was als Nebensache markiert ist
    var isSmall: Bool { category == .paket || priority == "low" }
}

extension String {
    /// Erster Buchstabe groß: "morgen" → "Morgen"
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

// MARK: - Erinnerungsplan
//
// Standard (wie bisher, alles in den Einstellungen änderbar):
// - ab 3 Tage vorher jeden Tag einmal (3, 2, 1 Tag vorher) zur Erinnerungszeit
// - Fristen, Zahlungen, Verträge zusätzlich 1 Woche vorher
// - am Tag selbst nochmal: mit Uhrzeit 5 Stunden vorher (frühestens zum Ende der Ruhezeit, sonst 1 Stunde vorher),
//   ohne Uhrzeit zur Erinnerungszeit
// - nie gebündelt: jede Erinnerung ist eine eigene Mitteilung; das Wichtigste zuerst, die übrigen im Abstand von 20 Minuten
// - Kleinkram (Pakete, Wichtigkeit „Nebensache“) nur am Vortag und am Tag
// - Aufgaben ohne Datum am Tag nach dem Finden, dann wöchentlich; Ziele jeden Sonntag
// - „Morgen nochmal“ (snoozedUntil) schiebt alles bis dahin und erinnert an dem Tag einmal
// - Ruhezeit 22 bis 7 Uhr

struct PlannedReminder {
    enum Kind { case before(Int), eveningBefore, sameDay, sameDayTimed, overdue(Int), snoozed, stillOpen, goal }
    var id: String
    var item: Item
    var day: String
    var kind: Kind
    var fixed: Bool
    var fire: Date
    var score: Int
}

enum ReminderPlanner {
    static let horizonDays = 21

    // MARK: Einstellungen lesen (mit Schutz vor unsinnigen Werten)

    static func spacing(_ s: Settings) -> TimeInterval { TimeInterval(min(120, max(1, s.spacingMinutes)) * 60) }

    /// Ruhezeit: (ab, bis). Unsinnige Werte → 22 bis 7 Uhr.
    static func quiet(_ s: Settings) -> (start: Int, end: Int) {
        let start = s.quietStart, end = s.quietEnd
        guard (0...23).contains(end), (1...24).contains(start), end < start else { return (22, 7) }
        return (start, end)
    }

    /// Die Uhrzeit, zu der die tageweisen Erinnerungen wirklich kommen: liegt „Erinnerungen um“ in der Ruhezeit,
    /// kommt sie zum Ende der Ruhezeit (zu früh) bzw. eine Stunde vor ihrem Beginn (zu spät), statt still wegzufallen.
    static func briefingTime(_ s: Settings) -> (hour: Int, minute: Int) {
        let (latest, earliest) = quiet(s)
        let h = min(max(s.briefingHour, 0), 23), m = min(max(s.briefingMinute, 0), 59)
        if h < earliest { return (earliest, 0) }
        if h >= latest { return (max(earliest, latest - 1), 0) }
        return (h, m)
    }

    /// Uhrzeit für „Am Vorabend nochmal“: nie in der Ruhezeit (der DatePicker erlaubt jede Uhrzeit),
    /// sonst eine Stunde vor ihrem Beginn
    static func eveningTime(_ s: Settings) -> (hour: Int, minute: Int) {
        let (latest, earliest) = quiet(s)
        let h = min(max(s.eveningHour, 0), 23), m = min(max(s.eveningMinute, 0), 59)
        if h < earliest || h >= latest { return (max(earliest, latest - 1), 0) }
        return (h, m)
    }

    /// true, wenn die eingestellte Uhrzeit in der Ruhezeit liegt (für einen Hinweis in den Einstellungen)
    static func briefingShifted(_ s: Settings) -> Bool {
        let t = briefingTime(s)
        return t.hour != s.briefingHour || t.minute != s.briefingMinute
    }

    /// An welchen Tagen vorher erinnert wird, z. B. [7, 3, 2, 1]
    static func daysBefore(for item: Item, settings s: Settings) -> [Int] {
        if item.remindMode == "aus" { return [] }
        if item.remindMode == "eigene", let d = item.remindDaysBefore {
            return series(first: d, every: s.reminderEvery)
        }
        if item.isSmall { return s.daysBefore >= 1 ? [1] : [] }
        var days = series(first: s.daysBefore, every: s.reminderEvery)
        if s.deadlineWeekBefore && item.isDeadlineLike && !days.contains(7) && s.daysBefore < 7 { days.insert(7, at: 0) }
        return days
    }

    /// 3, täglich → [3, 2, 1]; 6, jeden 2. Tag → [6, 4, 2, 1]; 5, nur einmal → [5, 1]
    static func series(first: Int, every: Int) -> [Int] {
        let d = min(30, max(0, first))
        guard d >= 1 else { return [] }
        switch every {
        case 1:
            return Array((1...d).reversed())
        case 2:
            var out = Array(stride(from: d, through: 1, by: -2))
            if !out.contains(1) { out.append(1) }
            return out
        default:
            return d == 1 ? [1] : [d, 1]
        }
    }

    /// Stunden vor einem Termin mit Uhrzeit (am Tag selbst), größte zuerst, z. B. [5, 1]
    static func sameDayHours(for item: Item, settings s: Settings) -> [Double] {
        let raw = item.remindMode == "eigene" ? (item.remindHours ?? s.sameDayHours) : s.sameDayHours
        var seen = Set<Double>()
        return raw.filter { $0 > 0 && $0 <= 24 }.sorted(by: >).filter { seen.insert($0).inserted }
    }

    // MARK: Plan

    static func plan(items: [Item], settings: Settings, now: Date = Date(), scheduled: [String: Date], limit: Int) -> [PlannedReminder] {
        let today = Day.iso(now)
        let lastDay = Day.add(today, horizonDays)
        let gap = spacing(settings)
        let (latestHour, earliestHour) = quiet(settings)
        var flexible: [PlannedReminder] = []
        var fixed: [PlannedReminder] = []
        var lastChance: [(item: Item, day: String, start: Date)] = []

        let briefing = briefingTime(settings)
        func base(_ day: String) -> Date? {
            guard let d = Day.date(day) else { return nil }
            return Day.cal.date(bySettingHour: briefing.hour, minute: briefing.minute, second: 0, of: d)
        }
        func addFlexible(_ item: Item, _ day: String, _ kind: PlannedReminder.Kind, _ tag: String) {
            guard day >= today, day <= lastDay, let b = base(day) else { return }
            flexible.append(PlannedReminder(id: "rem-\(item.id.uuidString)-\(day)-\(tag)", item: item, day: day, kind: kind,
                                            fixed: false, fire: b, score: item.importance(ref: day)))
        }
        func addFixed(_ item: Item, _ day: String, _ kind: PlannedReminder.Kind, _ tag: String, _ fire: Date) {
            guard day >= today, day <= lastDay else { return }
            fixed.append(PlannedReminder(id: "rem-\(item.id.uuidString)-\(day)-\(tag)", item: item, day: day, kind: kind,
                                         fixed: true, fire: fire, score: item.importance(ref: day)))
        }

        for item in items where item.status == .open && item.remindMode != "aus" {
            if item.type == .goal {
                // Ziele: jeden Sonntag eine kurze Erinnerung
                for k in 0...horizonDays {
                    let day = Day.add(today, k)
                    if Day.weekdayIndex(day) == 0 { addFlexible(item, day, .goal, "g") }
                }
                continue
            }
            // „Morgen nochmal“ gilt bis einschließlich des gemerkten Tages: an dem Tag kommt genau diese eine Erinnerung
            let snooze = item.snoozedUntil.flatMap { $0 >= today ? $0 : nil }
            let hours = sameDayHours(for: item, settings: settings)
            // Fällt der gemerkte Tag auf den Tag mit Uhrzeit, kommt die eine Erinnerung vor dem Beginn (siehe unten):
            // zur Erinnerungszeit käme sie bei frühen Terminen erst danach
            let timedSnoozeDay = snooze != nil && snooze == item.date && item.time != nil
            if let s = snooze, !timedSnoozeDay, !(item.type == .event && (item.date ?? "9999") < s) { addFlexible(item, s, .snoozed, "s") }
            func allowed(_ day: String) -> Bool { snooze.map { day > $0 } ?? true }

            guard let d = item.date else {
                // Aufgabe ohne Datum: am Tag nach dem Finden, dann jede Woche (höchstens 3 Wochen lang)
                if item.type == .task {
                    let created = Day.iso(item.createdAt)
                    for n in [1, 8, 15, 22] {
                        let day = Day.add(created, n)
                        if allowed(day) { addFlexible(item, day, .stillOpen, "o\(n)") }
                    }
                }
                continue
            }

            if d < today {
                // Überfällige Aufgaben noch 3 Tage lang einmal täglich
                if item.type == .task {
                    for n in 1...3 {
                        let day = Day.add(d, n)
                        if allowed(day) { addFlexible(item, day, .overdue(n), "u\(n)") }
                    }
                }
                continue
            }

            for k in daysBefore(for: item, settings: settings) {
                let day = Day.add(d, -k)
                if allowed(day) { addFlexible(item, day, .before(k), "b\(k)") }
            }

            // Am Vorabend nochmal (nicht für Kleinkram)
            if settings.eveningBefore && !item.isSmall {
                let eve = Day.add(d, -1)
                let et = eveningTime(settings)
                if allowed(eve), let e = Day.date(eve),
                   let fire = Day.cal.date(bySettingHour: et.hour, minute: et.minute, second: 0, of: e) {
                    addFixed(item, eve, .eveningBefore, "e", fire)
                }
            }

            if timedSnoozeDay, let t = item.time, let start = Day.date(d, time: t) {
                // „Morgen nochmal“ auf den Tag mit Uhrzeit: genau eine Erinnerung an dem Tag, zur ersten eingestellten
                // Zeit am Tag selbst (sonst zur Erinnerungszeit), aber immer vor dem Beginn (sonst 1 Std. bzw. 15 Min. vorher)
                let first = hours.compactMap { h -> Date? in
                    var fire = start.addingTimeInterval(-h * 3600)
                    if let early = Day.cal.date(bySettingHour: earliestHour, minute: 0, second: 0, of: start), fire < early {
                        fire = min(early, start.addingTimeInterval(-min(h, 1) * 3600))
                    }
                    return Day.iso(fire) == d && fire < start ? fire : nil
                }.min() ?? base(d)
                if let fire = [first, start.addingTimeInterval(-3600), start.addingTimeInterval(-900)]
                    .compactMap({ $0 }).first(where: { Day.iso($0) == d && $0 < start.addingTimeInterval(-60) }) {
                    addFixed(item, d, .snoozed, "s", fire)
                }
                continue
            }
            guard allowed(d) else { continue }
            if let t = item.time, let start = Day.date(d, time: t), !hours.isEmpty {
                var fires: [Date] = []
                for h in hours {
                    var fire = start.addingTimeInterval(-h * 3600)
                    if let early = Day.cal.date(bySettingHour: earliestHour, minute: 0, second: 0, of: start), fire < early {
                        fire = min(early, start.addingTimeInterval(-min(h, 1) * 3600))
                    }
                    // Termine kurz nach Mitternacht: die Erinnerung am Vortag reicht
                    guard Day.iso(fire) == d, fire < start, !fires.contains(where: { abs($0.timeIntervalSince(fire)) < 60 }) else { continue }
                    fires.append(fire)
                    let tag = h == h.rounded() ? "t\(Int(h))" : "t\(Int(h * 60))m"
                    addFixed(item, d, .sameDayTimed, tag, fire)
                }
                // Kandidat für die „letzte Chance“ (entschieden unten, nach dem Abstand)
                if d == today, start > now { lastChance.append((item: item, day: d, start: start)) }
            } else {
                addFlexible(item, d, .sameDay, "d")
            }
        }

        // Feste Erinnerungen (Stunden vorher, Vorabend). Schon Gekommenes und Vorbeies fällt weg, bevor der Abstand
        // gerechnet wird (sonst schöbe eine nie gekommene Erinnerung die anderen). Eine schon geplante, noch ausstehende
        // Erinnerung, die der Abstand nach hinten geschoben hatte, bleibt bei ihrer Zeit, auch wenn die schiebende
        // inzwischen weggefallen ist (z. B. erledigt) – sonst ginge sie verloren.
        func start(of item: Item) -> Date? { item.date.flatMap { d in item.time.flatMap { Day.date(d, time: $0) } } }
        // Reihenfolge immer nach der eingestellten (ungeschobenen) Zeit: so kommt beim Neuplanen dasselbe heraus
        let natural = Dictionary(fixed.map { ($0.id, $0.fire) }, uniquingKeysWith: { a, _ in a })
        fixed = fixed.compactMap { r in
            var r = r
            if let sent = scheduled[r.id], sent <= now { return nil }
            if let kept = scheduled[r.id], kept > r.fire, kept.timeIntervalSince(r.fire) <= 3 * 3600,
               start(of: r.item).map({ kept < $0 }) ?? true {
                r.fire = kept
            }
            return r.fire > now ? r : nil
        }
        // Mindestens den Abstand auseinander (auch zur gerade gekommenen), bei gleicher Zeit das Wichtigere zuerst.
        // Nie hinter den Beginn und nie in die Ruhezeit schieben: dann lieber etwas dichter hintereinander.
        func pushLimit(_ r: PlannedReminder) -> Date {
            var limit = start(of: r.item).map { $0.addingTimeInterval(-60) } ?? .distantFuture
            if let q = Day.cal.date(bySettingHour: latestHour == 24 ? 23 : latestHour, minute: latestHour == 24 ? 59 : 0, second: 0, of: r.fire),
               r.fire < q {
                limit = min(limit, q.addingTimeInterval(-60))
            }
            return limit
        }
        fixed.sort { a, b in
            let na = natural[a.id] ?? a.fire, nb = natural[b.id] ?? b.fire
            if na != nb { return na < nb }
            return a.score != b.score ? a.score > b.score : a.id < b.id
        }
        var lastFixed: Date?
        for i in fixed.indices {
            if let l = lastFixed, fixed[i].fire < l.addingTimeInterval(gap) {
                let pushed = l.addingTimeInterval(gap)
                if pushed <= pushLimit(fixed[i]) { fixed[i].fire = pushed }
            }
            lastFixed = max(lastFixed ?? fixed[i].fire, fixed[i].fire)
        }

        // Letzte Chance: kurzfristig gefunden (z. B. um 12 Uhr für 14 Uhr), die eingestellten Zeiten sind vorbei,
        // heute (und bei Terminen kurz nach Mitternacht gestern) kam für diesen Termin noch nichts und es kommt auch
        // nichts mehr → einmal 1 Std. vorher, sonst 15 Min. vorher, mindestens 10 Min. ab jetzt. Schon geplant und
        // noch nicht gekommen: bei dieser Zeit bleiben, solange sie zum (vielleicht verschobenen) Beginn passt.
        for c in lastChance {
            let prefix = "rem-\(c.item.id.uuidString)-\(c.day)-"
            let eve = "rem-\(c.item.id.uuidString)-\(Day.add(c.day, -1))-"
            if fixed.contains(where: { $0.item.id == c.item.id && $0.day == c.day }) { continue }
            if scheduled.contains(where: { ($0.key.hasPrefix(prefix) || $0.key.hasPrefix(eve)) && $0.value <= now }) { continue }
            let planned = scheduled[prefix + "l"].flatMap { $0 > now && $0 < c.start && $0 >= c.start.addingTimeInterval(-3600) ? $0 : nil }
            guard let fire = planned ?? [c.start.addingTimeInterval(-3600), c.start.addingTimeInterval(-900)]
                .first(where: { $0 >= now.addingTimeInterval(600) }) else { continue }
            fixed.append(PlannedReminder(id: prefix + "l", item: c.item, day: c.day, kind: .sameDayTimed,
                                         fixed: true, fire: fire, score: c.item.importance(ref: c.day)))
        }

        // Übrige Erinnerungen je Tag: schon verschickte auslassen, Rest nach Wichtigkeit im eingestellten Abstand
        var result = fixed
        let byDay = Dictionary(grouping: flexible, by: \.day)
        for day in byDay.keys.sorted() {
            guard let b = base(day), var list = byDay[day] else { continue }
            list = list.filter { r in !(scheduled[r.id].map { $0 <= now } ?? false) }
            if day == today && b <= now {
                // Was erst nach der Erinnerungszeit gefunden wurde, hat heute schon „Neu eingetragen“ bekommen
                list = list.filter { r in scheduled[r.id] != nil || r.item.createdAt < b }
            }
            // ein Eintrag höchstens einmal pro Tag
            var seen = Set<UUID>()
            list = list.sorted { a, c in
                if a.score != c.score { return a.score > c.score }
                return (a.item.date ?? "9", a.item.time ?? "99", a.item.title) < (c.item.date ?? "9", c.item.time ?? "99", c.item.title)
            }.filter { seen.insert($0.item.id).inserted }
            // am selben Tag gibt es schon eine feste Erinnerung (Stunden vorher)
            let fixedHere = result.filter { $0.day == day }
            let timedItems = Set(fixedHere.filter { if case .sameDayTimed = $0.kind { return true } else { return false } }.map(\.item.id))
            list.removeAll { r in
                if case .sameDay = r.kind { return timedItems.contains(r.item.id) }
                return false
            }
            let fixedTimes = fixedHere.map(\.fire)
            var t = b
            if day == today {
                // nächste volle Minute, damit nichts in der Vergangenheit landet …
                if t <= now { t = Date(timeIntervalSince1970: (now.timeIntervalSince1970 / 60).rounded(.up) * 60 + 60) }
                // … und mindestens den Abstand nach der letzten Erinnerung, die heute schon kam (auch vor der Erinnerungszeit)
                if let lastFired = scheduled.values.filter({ $0 <= now && Day.iso($0) == day }).max(),
                   lastFired.addingTimeInterval(gap) > t {
                    t = lastFired.addingTimeInterval(gap)
                }
            }
            let stop = Day.cal.date(bySettingHour: latestHour == 24 ? 23 : latestHour, minute: latestHour == 24 ? 59 : 0, second: 0, of: b)
                ?? b.addingTimeInterval(14 * 3600)
            for var r in list {
                while fixedTimes.contains(where: { abs($0.timeIntervalSince(t)) < gap }) {
                    t = t.addingTimeInterval(gap)
                }
                if t > stop {
                    // nicht in der Ruhezeit: schon geplante Erinnerungen bleiben bei ihrer Zeit, statt beim Neuplanen
                    // still wegzufallen; was sonst übrig ist, kommt am nächsten Tag ohnehin wieder
                    if let kept = scheduled[r.id], kept > now, kept <= stop { r.fire = kept; result.append(r) }
                    continue
                }
                r.fire = t
                result.append(r)
                t = t.addingTimeInterval(gap)
            }
        }

        return Array(result.filter { $0.fire > now }.sorted { $0.fire < $1.fire }.prefix(limit))
    }

    /// Für die Detailansicht: wann Erinna an diesen Eintrag erinnert
    static func describe(_ item: Item, settings: Settings) -> String {
        let bt = briefingTime(settings)
        let at = String(format: "%d:%02d Uhr", bt.hour, bt.minute)
        guard item.status == .open else { return "Erledigte Einträge erinnern nicht mehr." }
        if item.remindMode == "aus" { return "Für diesen Eintrag sind die Erinnerungen aus." }
        if item.type == .goal { return "Jeden Sonntag um \(at) eine kurze Erinnerung an dein Ziel." }
        guard item.date != nil else {
            return item.type == .task ? "Ohne Datum: am Tag nach dem Finden und dann einmal pro Woche um \(at)." : "Ohne Datum gibt es keine Erinnerung."
        }
        var parts: [String] = []
        let days = daysBefore(for: item, settings: settings)
        if !days.isEmpty { parts.append("\(ReminderText.list(days.map(String.init))) \(days == [1] ? "Tag" : "Tage") vorher um \(at)") }
        if settings.eveningBefore && !item.isSmall {
            parts.append(String(format: "am Vorabend um %d:%02d Uhr", settings.eveningHour, settings.eveningMinute))
        }
        let hours = sameDayHours(for: item, settings: settings)
        if item.time != nil && !hours.isEmpty {
            parts.append("am Tag selbst \(ReminderText.list(hours.map(ReminderText.hoursText))) vorher")
        } else {
            parts.append("am Tag selbst um \(at)")
        }
        return ReminderText.list(parts).capitalizedFirst + ". Jede Erinnerung kommt einzeln, das Wichtigste zuerst."
    }

    /// Beispiel für die Einstellungen: „Zahnarzt am Do um 14:00 → Mo, Di, Mi um 8:00 und Do um 9:00“
    static func example(settings: Settings) -> String {
        var item = Item(type: .event, category: .termin, title: "Zahnarzt", source: "Manuell")
        item.time = "14:00"
        let bt = briefingTime(settings)
        let at = String(format: "%d:%02d", bt.hour, bt.minute)
        let days = daysBefore(for: item, settings: settings)
        let names = ["So", "Mo", "Di", "Mi", "Do", "Fr", "Sa"]
        // Termin an einem Donnerstag (Index 4)
        var parts: [String] = []
        if days.count >= 4 && settings.reminderEvery == 1 && !days.contains(where: { $0 > settings.daysBefore }) {
            parts.append("ab \(days[0]) Tage vorher jeden Tag um \(at)")
        } else if !days.isEmpty {
            let labels = days.map { k -> String in
                k >= 7 ? "\(k) Tage vorher" : names[((4 - k) % 7 + 7) % 7]
            }
            parts.append("\(ReminderText.list(labels)) um \(at)")
        }
        if settings.eveningBefore { parts.append(String(format: "Mi abends um %d:%02d", settings.eveningHour, settings.eveningMinute)) }
        let hours = sameDayHours(for: item, settings: settings)
        if hours.isEmpty {
            parts.append("Do um \(at)")
        } else {
            let times = hours.map { h -> String in
                let m = 14 * 60 - Int(h * 60)
                return String(format: "%d:%02d", m / 60, m % 60)
            }
            parts.append("Do um \(ReminderText.list(times))")
        }
        return "Zahnarzt am Donnerstag um 14:00 → " + ReminderText.list(parts)
    }
}

// MARK: - Mitteilungstexte (kurz: man sieht sofort, worum es geht)

enum ReminderText {
    /// "Termin beim Zahnarzt Dr. Müller wegen Kontrolle" → "Zahnarzt Dr. Müller wegen…"
    static func shortTitle(_ title: String, max: Int = 34) -> String {
        var t = title.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" }).joined(separator: " ")
        let prefixes = ["termin beim ", "termin bei der ", "termin bei ", "termin: ", "erinnerung: ", "aufgabe: ", "bitte ", "nicht vergessen: "]
        for p in prefixes where t.lowercased().hasPrefix(p) && t.count > p.count + 2 {
            t = String(t.dropFirst(p.count))
            break
        }
        t = t.capitalizedFirst
        guard t.count > max else { return t }
        let cut = t.prefix(max - 1)
        if let space = cut.lastIndex(of: " "), cut.distance(from: cut.startIndex, to: space) >= max / 2 {
            return String(cut[..<space]).trimmingCharacters(in: CharacterSet(charactersIn: " ,;:-–")) + "…"
        }
        return String(cut) + "…"
    }

    /// "Mo", "Di" …
    static func weekdayShort(_ iso: String) -> String { String(Day.weekdays[Day.weekdayIndex(iso)].prefix(2)) }

    /// "Do 18.12."
    static func dateLabel(_ iso: String) -> String {
        let p = iso.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3 else { return iso }
        return "\(weekdayShort(iso)) \(p[2]).\(p[1])."
    }

    /// "Heute", "Morgen", "Übermorgen", "Do", "Do 18.12." – vom Tag `ref` aus gesehen
    static func dayWord(_ iso: String, ref: String) -> String {
        let diff = Day.between(ref, iso)
        switch diff {
        case 0: return "Heute"
        case 1: return "Morgen"
        case 2: return "Übermorgen"
        case -1: return "Gestern"
        case 3...6: return weekdayShort(iso)
        default:
            return dateLabel(iso)
        }
    }

    /// "Morgen · 14:00", "Do · 14:00", "Frist morgen", "Frist Fr 19.12."
    static func when(_ item: Item, ref: String) -> String {
        guard let d = item.date else { return "Ohne festen Termin" }
        let day = dayWord(d, ref: ref)
        if item.dateKind == "deadline" || item.isDeadlineLike && item.time == nil {
            let w = ["Heute", "Morgen", "Übermorgen", "Gestern"].contains(day) ? day.lowercased() : day
            return "Frist \(w)"
        }
        return item.time.map { "\(day) · \($0)" } ?? day
    }

    static func hoursText(_ h: Double) -> String {
        if h < 1 { return "\(Int((h * 60).rounded())) Min." }
        if h == h.rounded() { return "\(Int(h)) Std." }
        let whole = Int(h), minutes = Int(((h - Double(whole)) * 60).rounded())
        return "\(whole) Std. \(minutes) Min."
    }

    /// "in 5 Std.", "in 45 Min."
    static func until(_ start: Date, from fire: Date) -> String {
        let minutes = Int((start.timeIntervalSince(fire) / 60).rounded())
        if minutes < 60 { return "in \(max(1, minutes)) Min." }
        let h = Int((Double(minutes) / 60).rounded())
        return "in \(h) Std."
    }

    /// "a", "a und b", "a, b und c"
    static func list(_ parts: [String]) -> String {
        switch parts.count {
        case 0: return ""
        case 1: return parts[0]
        default: return parts.dropLast().joined(separator: ", ") + " und " + parts[parts.count - 1]
        }
    }

    static func title(_ item: Item) -> String { "\(item.category.emoji) \(shortTitle(item.title))" }

    /// Nur das Nötigste, ohne ganze Sätze
    static func body(_ r: PlannedReminder) -> String {
        let item = r.item
        switch r.kind {
        case .before(let k):
            guard let d = item.date else { return "Steht an" }
            if k >= 3 {
                let deadline = item.dateKind == "deadline" || item.isDeadlineLike && item.time == nil
                let day = k >= 7 ? dateLabel(d) : weekdayShort(d) // ab 1 Woche mit Datum
                return (deadline ? "Frist in \(k) Tagen · " : "In \(k) Tagen · ") + day + (deadline ? "" : (item.time.map { " · \($0)" } ?? ""))
            }
            return when(item, ref: r.day)
        case .eveningBefore:
            return when(item, ref: r.day)
        case .sameDay:
            return when(item, ref: r.day)
        case .sameDayTimed:
            if let d = item.date, let t = item.time, let start = Day.date(d, time: t) {
                return "Heute · \(t) (\(until(start, from: r.fire)))"
            }
            return when(item, ref: r.day)
        case .overdue(let n):
            return "Noch offen · seit \(n) \(n == 1 ? "Tag" : "Tagen") fällig"
        case .snoozed:
            if let d = item.date, d < r.day { return "Nochmal · war fällig \(dayWord(d, ref: r.day).lowercased())" }
            return "Nochmal · " + (item.date != nil ? when(item, ref: r.day) : "noch offen")
        case .stillOpen:
            return "Noch offen"
        case .goal:
            var s = "Dein Ziel"
            if let d = item.date {
                let days = Day.between(Day.iso(r.fire), d)
                if days >= 0 { s += " · noch \(days) \(days == 1 ? "Tag" : "Tage")" }
            }
            if let pm = Planner.perMonth(item, ref: Day.iso(r.fire)) { s += " · ca. \(Planner.euro(pm))/Monat" }
            return s
        }
    }

    /// „Neu eingetragen“: Titel "Neu: 📅 Zahnarzt", Text "Do · 14:00 · Mama · WhatsApp"
    static func announceTitle(_ item: Item) -> String { "Neu: \(title(item))" }

    static func announceBody(_ item: Item, ref: String) -> String {
        var parts: [String] = []
        if item.date != nil { parts.append(when(item, ref: ref)) } else if item.type == .goal { parts.append("Ziel") }
        if !item.originShort.isEmpty { parts.append(item.originShort) }
        return parts.isEmpty ? "Eingetragen" : parts.joined(separator: " · ")
    }

    // MARK: Gruppen in der Mitteilungszentrale

    static func group(for c: Category) -> NotifyGroup {
        switch c {
        case .termin, .gesundheit, .reise, .uni, .geburtstag: return .termine
        case .zahlung, .frist, .vertrag: return .fristen
        case .ziel: return .ziele
        case .einkauf: return .einkauf
        case .aufgabe, .paket: return .aufgaben
        }
    }

    /// threadIdentifier: nach Art (Standard), nach Tag oder jede Mitteilung einzeln (wie früher)
    static func threadId(for item: Item, mode: String, day: String, announce: Bool = false) -> String {
        switch mode {
        case "tag": return "erinna-tag-\(day)"
        case "einzeln": return "item-\(item.id.uuidString)"
        default: return announce ? NotifyGroup.neu.threadId : group(for: item.category).threadId
        }
    }
}
