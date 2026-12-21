import Foundation

/// Woran Erinna an einem Tag erinnert, und das tägliche Briefing (gleiche Regeln wie im Server-Prototyp).
struct DigestRow: Identifiable {
    let item: Item
    let reminder: Reminder
    var id: UUID { item.id }
}

struct Reminder {
    enum Level: Int { case urgent = 0, soon, normal, goal }
    var level: Level
    var text: String
    var days: Int?
}

enum Planner {
    static func reminder(for item: Item, ref: String = Day.today()) -> Reminder? {
        guard item.status == .open else { return nil }
        if let s = item.snoozedUntil, s > ref { return nil }
        let days = item.date.map { Day.between(ref, $0) }

        switch item.type {
        case .event:
            guard let days, days >= 0, let date = item.date else { return nil }
            if item.category.reminderPlan.contains(days) || (days <= 2 && item.category != .paket) {
                let when = Day.human(date, ref: ref) + (item.time.map { " um \($0)" } ?? "")
                return Reminder(level: days <= 1 ? .urgent : .soon, text: "\(item.title) \(when)", days: days)
            }
            return nil
        case .goal:
            var text = "Dein Ziel: \(item.title)"
            if let days, days >= 0 {
                text += " (noch \(days) Tage)"
                if let perMonth = perMonth(item, ref: ref) { text += ", ca. \(euro(perMonth)) pro Monat" }
            }
            return Reminder(level: .goal, text: text, days: days)
        case .task:
            if let days, days < 0 {
                return Reminder(level: .urgent, text: "\(item.title) · überfällig seit \(-days) \(-days == 1 ? "Tag" : "Tagen")", days: days)
            }
            if let days, days > 7, !item.category.reminderPlan.contains(days) { return nil }
            if let days, let date = item.date {
                let prefix = item.dateKind == "deadline" ? "bis " : ""
                return Reminder(level: days <= 1 ? .urgent : days <= 7 ? .soon : .normal, text: "\(item.title) · \(prefix)\(Day.human(date, ref: ref))", days: days)
            }
            let age = Day.between(Day.iso(item.createdAt), ref)
            return Reminder(level: .normal, text: age > 0 ? "\(item.title) · offen seit \(age) \(age == 1 ? "Tag" : "Tagen")" : item.title, days: nil)
        }
    }

    /// Betrag pro Monat, um ein Ziel bis zum Datum zu erreichen
    static func perMonth(_ item: Item, ref: String = Day.today()) -> Double? {
        guard let amount = item.goalAmount, let date = item.date else { return nil }
        let days = Day.between(ref, date)
        guard days >= 0 else { return nil }
        let rest = max(0, amount - (item.savedAmount ?? 0))
        let months = max(1, Int((Double(days) / 30.4).rounded(.up)))
        return (rest / Double(months)).rounded(.up)
    }

    static func euro(_ v: Double) -> String {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "de_DE")
        f.numberStyle = .currency
        f.currencyCode = "EUR"
        f.maximumFractionDigits = v == v.rounded() ? 0 : 2
        return f.string(from: NSNumber(value: v)) ?? "\(v) €"
    }

    struct Digest {
        var title: String
        var body: String
        var rows: [DigestRow]
        var todoCount: Int
    }

    static func digest(items: [Item], name: String, ref: String = Day.today(), hour: Int = Calendar.current.component(.hour, from: Date())) -> Digest {
        var rows: [DigestRow] = items.compactMap { (i: Item) -> DigestRow? in
            guard let r = reminder(for: i, ref: ref) else { return nil }
            return DigestRow(item: i, reminder: r)
        }
        rows.sort { a, b in
            if a.reminder.level != b.reminder.level { return a.reminder.level.rawValue < b.reminder.level.rawValue }
            return (a.reminder.days ?? 999) < (b.reminder.days ?? 999)
        }
        let todos = rows.filter { $0.item.type != .goal }
        let goals = rows.filter { $0.item.type == .goal }
        let hello = hour < 11 ? "Guten Morgen" : hour < 18 ? "Hi" : "Guten Abend"
        let n = name.isEmpty ? "" : ", \(name)"
        let title: String, body: String
        if rows.isEmpty {
            title = "\(hello)\(n)! Heute ist nichts offen."
            body = "Genieß den Tag. Ich sage Bescheid, sobald etwas reinkommt."
        } else {
            title = todos.isEmpty ? "\(hello)\(n)! Denk an dein Ziel."
                : "\(hello)\(n)! Heute \(todos.count == 1 ? "steht 1 Sache" : "stehen \(todos.count) Sachen") an."
            body = (todos + goals).prefix(4).map(\.reminder.text).joined(separator: " · ")
        }
        return Digest(title: title, body: body, rows: rows, todoCount: todos.count)
    }

    // MARK: Doppelte erkennen

    static func norm(_ s: String) -> [String] {
        let lowered = s.lowercased()
        let cleaned = lowered.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : " " }
        return String(cleaned).split(separator: " ").map(String.init)
    }

    static func similar(_ a: String, _ b: String) -> Double {
        let A = Set(norm(a)), B = Set(norm(b))
        guard !A.isEmpty, !B.isEmpty else { return 0 }
        return Double(A.intersection(B).count) / Double(min(A.count, B.count))
    }

    /// Wiederkehrende Einträge (Geburtstage, wöchentliche Termine) auf das nächste Datum schieben
    static func rollRecurring(_ items: inout [Item], ref: String = Day.today()) -> Bool {
        var changed = false
        for i in items.indices {
            guard var date = items[i].date, items[i].recurrence != "none" else { continue }
            // alte Einträge mit unmöglichem Tag (z. B. 29.02. im Nicht-Schaltjahr) auf einen echten Tag setzen
            if let valid = Day.clampedISO(date), valid != date { date = valid; items[i].date = valid; changed = true }
            var guardCount = 0
            while date < ref && guardCount < 500 {
                guardCount += 1
                switch items[i].recurrence {
                case "yearly":
                    let p = date.split(separator: "-").compactMap { Int($0) }
                    if p.count == 3 {
                        // gültiger Tag: der 29.02. wird im Nicht-Schaltjahr zum 28.02.; am 29.02. Geborene aus den
                        // Kontakten (uid endet auf „:0229“) haben in Schaltjahren wieder den 29.
                        let day = p[1] == 2 && p[2] == 28 && (items[i].uid?.hasSuffix(":0229") ?? false) ? 29 : p[2]
                        date = Day.clamped(p[0] + 1, p[1], day)
                    } else { guardCount = 500 }
                case "monthly":
                    if let d = Day.date(date), let n = Day.cal.date(byAdding: .month, value: 1, to: d) { date = Day.iso(n) } else { guardCount = 500 }
                case "weekly":
                    date = Day.add(date, 7)
                default:
                    guardCount = 500
                }
            }
            if date != items[i].date {
                items[i].date = date
                if items[i].status == .done { items[i].status = .open }
                changed = true
            }
        }
        return changed
    }
}
