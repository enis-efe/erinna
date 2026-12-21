import Foundation

/// Terminkonflikte: Überschneidet sich ein Termin mit einem anderen (aus Erinna oder aus deinem iPhone-Kalender),
/// zeigt Erinna das in den Details, in „Als Nächstes“ und gleich in der „Neu“-Mitteilung.
struct TimeSlot: Equatable {
    var id: String
    var title: String
    var start: Date
    var end: Date
}

enum Conflicts {
    /// Termine ohne Endzeit zählen als 1 Stunde
    static let defaultDuration: TimeInterval = 3600

    /// Nur offene Termine mit Uhrzeit. Pakete und Ziele sind keine Termine, die man besuchen muss.
    /// Geburtstage ohne Uhrzeit fallen ohnehin weg; mit Uhrzeit ist es meist die Feier, und die zählt.
    static func slot(for item: Item) -> TimeSlot? {
        guard item.status == .open, item.type == .event,
              ![.paket, .ziel].contains(item.category),
              let d = item.date, let t = item.time, let start = Day.date(d, time: t) else { return nil }
        return TimeSlot(id: item.id.uuidString, title: item.title, start: start, end: end(start: start, day: d, endTime: item.endTime))
    }

    /// Ende eines Termins (auch für den Kalender-Eintrag): ohne Endzeit 1 Stunde. Ende „vor“ dem Beginn heißt
    /// über Mitternacht (Feier 22:00–01:00), wenn es so höchstens 12 Stunden dauert; sonst ist es wohl vertippt
    /// (14:00–13:00) und zählt wie ohne Endzeit.
    static func end(start: Date, day: String, endTime: String?) -> Date {
        guard let e = endTime.flatMap({ Day.date(day, time: $0) }) else { return start.addingTimeInterval(defaultDuration) }
        if e > start { return e }
        if let next = Day.cal.date(byAdding: .day, value: 1, to: e), next > start, next.timeIntervalSince(start) <= 12 * 3600 {
            return next
        }
        return start.addingTimeInterval(defaultDuration)
    }

    static func overlaps(_ a: TimeSlot, _ b: TimeSlot) -> Bool {
        a.start < b.end && b.start < a.end
    }

    /// Was sich mit `item` überschneidet: andere Einträge und Termine aus dem iPhone-Kalender (ohne Ganztägiges)
    static func find(for item: Item, items: [Item], calendar: [TimeSlot]) -> [TimeSlot] {
        guard let mine = slot(for: item) else { return [] }
        var out: [TimeSlot] = []
        for other in items where other.id != item.id {
            if let s = slot(for: other), overlaps(mine, s) { out.append(s) }
        }
        for s in calendar where overlaps(mine, s) {
            // derselbe Termin, schon im iPhone-Kalender (gleicher Beginn, ähnlicher Name): kein Konflikt
            if abs(s.start.timeIntervalSince(mine.start)) < 60 && Planner.similar(s.title, item.title) >= 0.6 { continue }
            // steht schon als Erinna-Eintrag (oder doppelt im Kalender) in der Liste: nur einmal zählen
            if out.contains(where: { abs($0.start.timeIntervalSince(s.start)) < 60 && Planner.similar($0.title, s.title) >= 0.6 }) { continue }
            out.append(s)
        }
        return out.sorted { $0.start < $1.start }
    }

    /// Steht dieser Kalender-Termin schon als Erinna-Eintrag da? Gleicher Beginn (±1 Min.) bzw. bei Ganztägigem
    /// derselbe Tag (Geburtstage: jedes Jahr), dazu ein ähnlicher Name. Dann zeigen die Listen ihn nur einmal.
    static func sameEvent(title: String, start: Date, allDay: Bool, as item: Item) -> Bool {
        guard item.status != .dismissed, let d = item.date, Planner.similar(title, item.title) >= 0.6 else { return false }
        // Fällt ein Vorkommen des Eintrags (auch eines wiederkehrenden) auf diesen Tag?
        let day = Day.iso(start)
        let occurs: Bool
        switch item.recurrence {
        case "yearly": occurs = day.suffix(5) == d.suffix(5)
        case "monthly": occurs = day.suffix(2) == d.suffix(2)
        case "weekly": occurs = Day.between(d, day) % 7 == 0
        default: occurs = day == d
        }
        guard occurs else { return false }
        // Ganztägiges nur gegen Termine ohne Uhrzeit (eine Aufgabe „Urlaub buchen“ versteckt kein „Urlaub“)
        if allDay { return item.time == nil && item.type == .event }
        guard let t = item.time, let s = Day.date(day, time: t) else { return false }
        return abs(s.timeIntervalSince(start)) < 60
    }

    /// "Zur selben Zeit: Elternabend (14:30)", "… und 1 weiterer" bzw. "… und 2 weitere"
    static func text(_ list: [TimeSlot]) -> String {
        guard let first = list.first else { return "" }
        let c = Day.cal.dateComponents([.hour, .minute], from: first.start)
        let title = first.title.count > 30 ? String(first.title.prefix(29)) + "…" : first.title
        var s = "Zur selben Zeit: \(title) (\(String(format: "%d:%02d", c.hour ?? 0, c.minute ?? 0)))"
        if list.count == 2 { s += " und 1 weiterer" }
        if list.count > 2 { s += " und \(list.count - 1) weitere" }
        return s
    }
}
