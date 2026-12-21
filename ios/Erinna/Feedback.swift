import Foundation

/// Erinna lernt aus deinem Feedback, ganz ohne Einstellungen:
/// Tippst du bei etwas Erkanntem auf „Falsch erkannt“ (in der Mitteilung) oder „Ist nichts für mich“ (in den Details),
/// merkt sich Erinna, von wem und woher es kam. Passiert das bei einem Absender öfter, trägt sie von dort erst leise
/// (ohne „Neu“-Mitteilung, als Nebensache) und später gar nichts mehr ein. Erledigst du Sachen von dort, zählt das dagegen.
/// Alles bleibt auf dem iPhone. Ansehen und zurücksetzen: Einstellungen → „Was Erinna gelernt hat“.
enum FeedbackVerdict: String {
    case normal, quiet, skip
}

struct FeedbackMemory {
    struct Entry: Codable, Equatable {
        var wrong = 0
        var kept = 0
        var label = ""
        var last = Date()
    }

    struct Learned: Identifiable, Equatable {
        var id: String
        var label: String
        var verdict: FeedbackVerdict
    }

    static let key = "erinna.feedback.v1"
    /// Wer sich lange nicht mehr gemeldet hat, bekommt eine neue Chance
    static let forgetAfter: TimeInterval = 120 * 86400
    /// Absender: ab so vielen „Falsch erkannt“ (abzüglich Erledigtem) leise bzw. gar nicht mehr
    static let senderQuiet = 2
    static let senderSkip = 4
    /// Eine Art aus einer Quelle (z. B. Pakete aus E-Mails) wird nur leiser, nie ganz ausgeblendet.
    /// Ein einzelner Absender zählt dafür höchstens `senderQuiet`-mal, es braucht also mehrere.
    static let categoryQuiet = 5

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Selbst Gesagtes, Eingetipptes, Geteiltes oder Kopiertes kommt immer an: das hast du Erinna ja ausdrücklich gegeben.
    /// Fotos und PDFs kommen nur ausdrücklich („Eintragen“, Teilen-Menü, Kurzbefehl); automatische Screenshots heißen „Screenshot“.
    static func learns(source: String) -> Bool {
        !["", "Manuell", "Siri", "Zuhören", "Kopiert", "Geteilt", "Kontakte", "Erinna", "Foto", "PDF"].contains(source)
    }

    static func normalize(_ s: String) -> String {
        String(s.lowercased().split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" }).joined(separator: " ").prefix(60))
    }

    static func senderKey(source: String, sender: String) -> String? {
        let s = normalize(sender)
        return s.isEmpty ? nil : "s|\(normalize(source))|\(s)"
    }

    static func categoryKey(source: String, category: String) -> String {
        "c|\(normalize(source))|\(category)"
    }

    // MARK: Lernen

    func recordWrong(source: String, sender: String, category: String, categoryLabel: String = "", now: Date = Date()) {
        guard Self.learns(source: source) else { return }
        change(source: source, sender: sender, category: category, categoryLabel: categoryLabel, now: now, wrong: true)
    }

    func recordKept(source: String, sender: String, category: String, categoryLabel: String = "", now: Date = Date()) {
        guard Self.learns(source: source) else { return }
        change(source: source, sender: sender, category: category, categoryLabel: categoryLabel, now: now, wrong: false)
    }

    private func change(source: String, sender: String, category: String, categoryLabel: String, now: Date, wrong: Bool) {
        var all = load(now: now)
        var forCategory = true
        if let k = Self.senderKey(source: source, sender: sender) {
            var e = all[k] ?? Entry()
            // Ist der Absender schon leise, zählt weiteres „Falsch erkannt“ nur noch gegen ihn: sonst machte ein einziger
            // lästiger Absender (z. B. ein Newsletter) gleich alle Termine aus E-Mails leise, auch die vom Arzt
            if wrong && e.wrong - e.kept >= Self.senderQuiet { forCategory = false }
            if wrong { e.wrong += 1 } else { e.kept += 1 }
            e.last = now
            e.label = "\(sender.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40)) · \(source)"
            all[k] = e
        }
        if forCategory {
            let ck = Self.categoryKey(source: source, category: category)
            var c = all[ck] ?? Entry()
            if wrong { c.wrong += 1 } else { c.kept += 1 }
            c.last = now
            c.label = "\(categoryLabel.isEmpty ? category : categoryLabel) aus \(source)"
            all[ck] = c
        }
        save(all)
    }

    // MARK: Urteil

    func verdict(source: String, sender: String, category: String, now: Date = Date()) -> FeedbackVerdict {
        guard Self.learns(source: source) else { return .normal }
        let all = load(now: now)
        var result = FeedbackVerdict.normal
        if let k = Self.senderKey(source: source, sender: sender), let e = all[k] {
            let net = e.wrong - e.kept
            if net >= Self.senderSkip { return .skip }
            if net >= Self.senderQuiet { result = .quiet }
            // Absender, bei dem öfter etwas erledigt als weggetippt wurde (z. B. Mama): dem glaubt Erinna,
            // auch wenn diese Art aus dieser Quelle sonst leise ist
            if net < 0 { return .normal }
        }
        if let c = all[Self.categoryKey(source: source, category: category)], c.wrong - c.kept >= Self.categoryQuiet {
            result = .quiet
        }
        return result
    }

    /// Für die Einstellungen: alles, was gerade leiser ist oder übersprungen wird
    func learned(now: Date = Date()) -> [Learned] {
        load(now: now).compactMap { key, e -> Learned? in
            let net = e.wrong - e.kept
            let v: FeedbackVerdict
            if key.hasPrefix("s|") {
                v = net >= Self.senderSkip ? .skip : (net >= Self.senderQuiet ? .quiet : .normal)
            } else {
                v = net >= Self.categoryQuiet ? .quiet : .normal
            }
            return v == .normal ? nil : Learned(id: key, label: e.label, verdict: v)
        }
        .sorted { $0.verdict == $1.verdict ? $0.label < $1.label : $0.verdict == .skip }
    }

    func forget(_ key: String) {
        var all = load(now: Date())
        all[key] = nil
        save(all)
    }

    func reset() {
        defaults.removeObject(forKey: Self.key)
    }

    // MARK: Speichern

    private func load(now: Date) -> [String: Entry] {
        guard let data = defaults.data(forKey: Self.key),
              let all = try? JSONDecoder().decode([String: Entry].self, from: data) else { return [:] }
        return all.filter { now.timeIntervalSince($0.value.last) < Self.forgetAfter }
    }

    private func save(_ all: [String: Entry]) {
        // höchstens 300 Einträge, die ältesten fallen weg
        let kept = all.sorted { $0.value.last > $1.value.last }.prefix(300)
        let dict = Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) })
        if let data = try? JSONEncoder().encode(dict) { defaults.set(data, forKey: Self.key) }
    }
}

extension FeedbackMemory {
    func verdict(for item: Item, now: Date = Date()) -> FeedbackVerdict {
        verdict(source: item.source, sender: item.sender, category: item.category.rawValue, now: now)
    }

    func recordWrong(_ item: Item, now: Date = Date()) {
        recordWrong(source: item.source, sender: item.sender, category: item.category.rawValue, categoryLabel: item.category.label, now: now)
    }

    func recordKept(_ item: Item, now: Date = Date()) {
        recordKept(source: item.source, sender: item.sender, category: item.category.rawValue, categoryLabel: item.category.label, now: now)
    }
}
