import Foundation

// „Einkaufen unterwegs“: welche Einträge in welchen Laden passen, kurze Mitteilungstexte, Gedächtnis gegen
// doppelte Meldungen. Reine Logik ohne Standort/Karten (deshalb ohne iPhone testbar). Standort: ShoppingRadar.swift.

/// Art von Laden
enum ShopKind: String, CaseIterable, Codable, Identifiable {
    case supermarkt, drogerie, apotheke
    var id: String { rawValue }

    var label: String {
        switch self {
        case .supermarkt: "Supermärkte"
        case .drogerie: "Drogerien"
        case .apotheke: "Apotheken"
        }
    }

    var symbol: String {
        switch self {
        case .supermarkt: "cart.fill"
        case .drogerie: "drop.fill"
        case .apotheke: "cross.case.fill"
        }
    }

    var emoji: String {
        switch self {
        case .supermarkt: "🛒"
        case .drogerie: "🧴"
        case .apotheke: "💊"
        }
    }
}

enum ShoppingMatch {
    // MARK: Wörter

    static let verbs = ["kaufen", "einkaufen", "besorgen", "mitbringen", "einkauf", "nachkaufen", "auffüllen"]
    /// „holen“ zählt nur zusammen mit etwas, das man im Laden holt („Wasser holen“, nicht „Kinder holen“)
    static let fetchVerbs = ["holen", "hol ", "mitnehmen"]
    /// Nicht im Laden: Paket abholen, Auto kaufen, Ticket kaufen …
    static let notInStore = ["abholen", "abzuholen", "paket", "auto ", "auto kaufen", "wohnung", "haus kaufen", "ticket", "karte kaufen",
                             "online", "bestellen", "amazon", "flug", "aktie", "handy kaufen", "laptop", "fahrrad"]

    static let groceries = ["wasser", "sprudel", "milch", "brot", "brötchen", "eier", "butter", "käse", "obst", "gemüse", "getränke", "saft",
                            "cola", "bier", "wein", "kaffee", "tee", "zucker", "mehl", "nudeln", "reis", "fleisch", "hähnchen", "hackfleisch",
                            "wurst", "aufschnitt", "joghurt", "sahne", "quark", "äpfel", "apfel", "bananen", "tomaten", "kartoffeln", "zwiebeln",
                            "gurke", "salat", "klopapier", "toilettenpapier", "küchenrolle", "spülmittel", "müllbeutel", "windeln",
                            "katzenfutter", "hundefutter", "lebensmittel", "snacks", "chips", "schokolade", "kuchen", "pizza", "eis",
                            "öl", "essig", "gewürz", "honig", "marmelade", "müsli", "cornflakes", "batterien", "kerzen", "blumen"]
    static let drugstore = ["zahnpasta", "zahnbürste", "zahnseide", "shampoo", "duschgel", "deo", "creme", "sonnencreme", "rasierer",
                            "rasierklingen", "kosmetik", "make-up", "makeup", "wimperntusche", "lippenstift", "nagellack", "tampons",
                            "binden", "wattepads", "abschminktücher", "haarspray", "haargel", "spülung", "bodylotion", "handcreme",
                            "drogerie", "dm", "rossmann", "müller drogerie", "waschmittel", "weichspüler", "taschentücher"]
    static let pharmacy = ["medikament", "medizin", "tabletten", "rezept", "apotheke", "ibuprofen", "paracetamol", "aspirin", "nasenspray",
                           "hustensaft", "halsschmerz", "salbe", "tropfen", "antibiotikum", "pille", "vitamin", "zinktabletten", "fiebersaft",
                           "fieberthermometer", "verband"]

    private static func text(_ item: Item) -> String { " " + (item.title + " " + item.details).lowercased() + " " }

    private static func containsWord(_ t: String, _ words: [String]) -> Bool {
        words.contains { w in
            // ganze Wörter für kurze Begriffe („dm“, „eis“, „öl“, „tee“), sonst Teilwort („Zahnpasta“ in „Zahnpastatube“)
            if w.count <= 3 {
                return t.range(of: "(^|[^a-zäöüß])\(NSRegularExpression.escapedPattern(for: w))([^a-zäöüß]|$)", options: .regularExpression) != nil
            }
            return t.contains(w)
        }
    }

    /// Ist das etwas, das man in einem Laden erledigt?
    static func isShopping(_ item: Item) -> Bool {
        guard item.status == .open, item.type != .goal else { return false }
        if item.category == .einkauf { return true }
        guard item.category == .aufgabe || item.category == .gesundheit else { return false }
        let t = text(item)
        if containsWord(t, notInStore) { return false }
        let goods = containsWord(t, groceries) || containsWord(t, drugstore) || containsWord(t, pharmacy)
        if containsWord(t, verbs) { return true }
        if goods && (containsWord(t, fetchVerbs) || t.contains("einlösen")) { return true }
        return false
    }

    /// Wo bekommt man das? Apotheke vor Drogerie vor Supermarkt.
    static func kind(for item: Item) -> ShopKind {
        let t = text(item)
        if containsWord(t, pharmacy) { return .apotheke }
        if containsWord(t, drugstore) && !containsWord(t, groceries) { return .drogerie }
        return .supermarkt
    }

    /// Welche Arten von Einträgen passen in welchen Laden? Im Supermarkt gibt es auch Drogerie-Sachen.
    static func fits(_ item: ShopKind, in store: ShopKind) -> Bool {
        switch store {
        case .supermarkt: return item == .supermarkt || item == .drogerie
        case .drogerie: return item == .drogerie
        case .apotheke: return item == .apotheke
        }
    }

    /// Laden-Art aus Name und Karten-Kategorie (z. B. „MKPOICategoryPharmacy“)
    static func storeKind(name: String, category: String?) -> ShopKind {
        let n = " " + name.lowercased() + " "
        if let c = category?.lowercased(), c.contains("pharmacy") { return .apotheke }
        if n.contains("apotheke") { return .apotheke }
        if containsWord(n, ["dm", "rossmann", "müller", "budni", "drogerie", "douglas"]) { return .drogerie }
        return .supermarkt
    }

    // MARK: Auswahl

    /// Offene Einkaufs-Sachen für diesen Laden: fällig in den nächsten Tagen, überfällig oder ohne Datum.
    /// Heute schon gemeldete Einträge nicht nochmal.
    static func candidates(items: [Item], store: ShopKind, today: String, horizonDays: Int = 3,
                           alreadyToday: Set<UUID> = [], max: Int = 6) -> [Item] {
        let last = Day.add(today, horizonDays)
        return items.filter { i in
            guard isShopping(i), fits(kind(for: i), in: store), !alreadyToday.contains(i.id) else { return false }
            if let s = i.snoozedUntil, s > today { return false }
            if let d = i.date { return d <= last }
            return true
        }
        .sorted { a, b in
            let da = a.date ?? "9999-12-31", db = b.date ?? "9999-12-31"
            if da != db { return da < db }
            return a.importance(ref: today) > b.importance(ref: today)
        }
        .prefix(max).map { $0 }
    }

    /// Gibt es überhaupt etwas, wofür sich das Beobachten lohnt? (sonst Standort aus, spart Akku)
    static func anythingToWatch(items: [Item], kinds: Set<ShopKind>, today: String) -> Bool {
        kinds.contains { k in !candidates(items: items, store: k, today: today, horizonDays: 7).isEmpty }
    }

    // MARK: Text

    /// "REWE City Frankfurt Hauptbahnhof" → "REWE City Frankfurt…"
    static func storeName(_ raw: String) -> String {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return "im Laden" }
        guard t.count > 22 else { return t }
        let cut = t.prefix(21)
        if let space = cut.lastIndex(of: " "), cut.distance(from: cut.startIndex, to: space) >= 4 {
            return String(cut[..<space]) + "…"
        }
        return String(cut) + "…"
    }

    /// Kurz: Titel „🛒 REWE: Wasser holen“, Text „Für morgen geplant. Gleich mitnehmen?“
    static func notification(store: String, kind: ShopKind, items: [Item], today: String) -> (title: String, body: String) {
        let name = storeName(store)
        guard let first = items.first else { return ("\(kind.emoji) \(name)", "") }
        if items.count == 1 {
            let title = "\(kind.emoji) \(name): \(ReminderText.shortTitle(first.title, max: 28))"
            guard let d = first.date else { return (title, "Steht auf deiner Liste. Gleich mitnehmen?") }
            let diff = Day.between(today, d)
            let when: String
            switch diff {
            case ..<0: when = "Ist noch offen"
            case 0: when = "Für heute geplant"
            case 1: when = "Für morgen geplant"
            case 2: when = "Für übermorgen geplant"
            default: when = "Für \(Day.weekdays[Day.weekdayIndex(d)]) geplant"
            }
            return (title, diff > 0 ? "\(when). Schon jetzt mitnehmen?" : "\(when). Jetzt mitnehmen?")
        }
        let names = items.prefix(4).map { ReminderText.shortTitle($0.title, max: 22) }
        let more = items.count > 4 ? " · +\(items.count - 4)" : ""
        return ("\(kind.emoji) \(name): \(items.count) Sachen auf deiner Liste", names.joined(separator: " · ") + more)
    }
}

// MARK: - Gedächtnis (gegen doppelte Meldungen, lernt Orte wie Zuhause)

struct ShoppingMemory {
    let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    private static let storeKey = "erinna.shop.lastStore"      // Laden → letzte Meldung
    private static let itemKey = "erinna.shop.lastItem"        // Eintrag → Tag der letzten Meldung
    private static let ignoredKey = "erinna.shop.ignored"      // Läden, an die nie erinnert wird
    private static let staysKey = "erinna.shop.longStays"      // Laden → Anzahl sehr langer Aufenthalte

    static let storePause: TimeInterval = 3 * 3600
    /// So lange ist niemand einkaufen: wer öfter so lange „im Laden“ ist, wohnt oder arbeitet daneben
    static let longStay: TimeInterval = 90 * 60

    func mayNotify(store: String, now: Date) -> Bool {
        guard !ignored.contains(store) else { return false }
        if (defaults.dictionary(forKey: Self.staysKey)?[store] as? Int ?? 0) >= 2 { return false }
        let last = defaults.dictionary(forKey: Self.storeKey)?[store] as? Double ?? 0
        return now.timeIntervalSince1970 - last >= Self.storePause
    }

    func notifiedToday(today: String) -> Set<UUID> {
        let raw = defaults.dictionary(forKey: Self.itemKey) as? [String: String] ?? [:]
        return Set(raw.filter { $0.value == today }.compactMap { UUID(uuidString: $0.key) })
    }

    func didNotify(store: String, items: [UUID], now: Date, today: String) {
        var stores = defaults.dictionary(forKey: Self.storeKey) as? [String: Double] ?? [:]
        stores[store] = now.timeIntervalSince1970
        defaults.set(stores.filter { now.timeIntervalSince1970 - $0.value < 86400 * 7 }, forKey: Self.storeKey)
        var raw = defaults.dictionary(forKey: Self.itemKey) as? [String: String] ?? [:]
        for id in items { raw[id.uuidString] = today }
        defaults.set(raw.filter { $0.value >= Day.add(today, -7) }, forKey: Self.itemKey)
    }

    /// Doch nicht drin gewesen (zu früh wieder draußen): die Meldung zählt nicht
    func undo(store: String, items: [UUID]) {
        var stores = defaults.dictionary(forKey: Self.storeKey) as? [String: Double] ?? [:]
        stores[store] = nil
        defaults.set(stores, forKey: Self.storeKey)
        var raw = defaults.dictionary(forKey: Self.itemKey) as? [String: String] ?? [:]
        for id in items { raw[id.uuidString] = nil }
        defaults.set(raw, forKey: Self.itemKey)
    }

    var ignored: Set<String> { Set(defaults.stringArray(forKey: Self.ignoredKey) ?? []) }

    func ignore(store: String) {
        var list = ignored
        list.insert(store)
        defaults.set(Array(list), forKey: Self.ignoredKey)
    }

    func resetIgnored() {
        defaults.removeObject(forKey: Self.ignoredKey)
        defaults.removeObject(forKey: Self.staysKey)
    }

    /// Nach dem Verlassen: war der Aufenthalt sehr lang, zählt er als „wohnt/arbeitet daneben“
    func recordStay(store: String, duration: TimeInterval) {
        guard duration >= Self.longStay else { return }
        var stays = defaults.dictionary(forKey: Self.staysKey) as? [String: Int] ?? [:]
        stays[store, default: 0] += 1
        defaults.set(stays, forKey: Self.staysKey)
    }
}
