import Foundation

/// Datumsrechnung mit Tagen als "YYYY-MM-DD" (wie im Server-Prototyp), immer in lokaler Zeit.
enum Day {
    static let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.locale = Locale(identifier: "de_DE")
        c.firstWeekday = 2
        return c
    }()
    static let weekdays = ["Sonntag", "Montag", "Dienstag", "Mittwoch", "Donnerstag", "Freitag", "Samstag"]
    static let months = ["Januar", "Februar", "März", "April", "Mai", "Juni", "Juli", "August", "September", "Oktober", "November", "Dezember"]

    static func iso(_ d: Date) -> String {
        let c = cal.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year ?? 2000, c.month ?? 1, c.day ?? 1)
    }
    static func today() -> String { iso(Date()) }

    static func date(_ iso: String, time: String? = nil) -> Date? {
        let p = iso.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3 else { return nil }
        var comps = DateComponents(year: p[0], month: p[1], day: p[2])
        if let time {
            let t = time.split(separator: ":").compactMap { Int($0) }
            if t.count == 2 { comps.hour = t[0]; comps.minute = t[1] }
        }
        return cal.date(from: comps)
    }

    static func add(_ iso: String, _ days: Int) -> String {
        guard let d = date(iso), let r = cal.date(byAdding: .day, value: days, to: d) else { return iso }
        return Day.iso(r)
    }

    /// Gültiges Datum: Tage über das Monatsende hinaus werden zum letzten Tag (29.02. im Nicht-Schaltjahr → 28.02.)
    static func clamped(_ y: Int, _ m: Int, _ d: Int) -> String {
        var c = DateComponents()
        c.year = y; c.month = min(max(m, 1), 12); c.day = 1
        let last = cal.date(from: c).flatMap { cal.range(of: .day, in: .month, for: $0)?.count } ?? 28
        return String(format: "%04d-%02d-%02d", y, c.month ?? m, min(max(d, 1), last))
    }

    /// "2027-02-29" → "2027-02-28"; Unlesbares bleibt nil
    static func clampedISO(_ iso: String) -> String? {
        let p = iso.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3, (1...12).contains(p[1]), (1...31).contains(p[2]) else { return nil }
        return clamped(p[0], p[1], p[2])
    }

    static func between(_ from: String, _ to: String) -> Int {
        guard let a = date(from), let b = date(to) else { return 0 }
        return cal.dateComponents([.day], from: a, to: b).day ?? 0
    }

    static func weekdayIndex(_ iso: String) -> Int {
        guard let d = date(iso) else { return 0 }
        return cal.component(.weekday, from: d) - 1 // 0 = Sonntag
    }

    /// "heute", "morgen", "Freitag (in 4 Tagen)", "Mo., 13. Juni"
    static func human(_ iso: String, ref: String = today()) -> String {
        let diff = between(ref, iso)
        switch diff {
        case 0: return "heute"
        case 1: return "morgen"
        case 2: return "übermorgen"
        case -1: return "gestern"
        default: break
        }
        let p = iso.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3, (1...12).contains(p[1]) else { return iso }
        let wd = weekdays[weekdayIndex(iso)]
        if diff > 0 && diff < 7 { return "\(wd) (in \(diff) Tagen)" }
        let base = "\(wd.prefix(2))., \(p[2]). \(months[p[1] - 1])"
        return String(p[0]) == ref.prefix(4) ? base : "\(base) \(p[0])"
    }

    static func long(_ iso: String) -> String {
        let p = iso.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3, (1...12).contains(p[1]) else { return iso }
        return "\(weekdays[weekdayIndex(iso)]), \(p[2]). \(months[p[1] - 1])"
    }

    static func dayNumber(_ iso: String) -> Int { Int(iso.suffix(2)) ?? 0 }

    /// Montag der Woche, in der `iso` liegt
    static func startOfWeek(_ iso: String) -> String {
        let wd = weekdayIndex(iso)
        return add(iso, -((wd + 6) % 7))
    }

    static func monthTitle(_ iso: String) -> String {
        let p = iso.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3, (1...12).contains(p[1]) else { return iso }
        return "\(months[p[1] - 1]) \(p[0])"
    }
}
