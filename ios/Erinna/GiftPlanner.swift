import Foundation

/// Geschenk-Erinnerung, ganz von selbst: Eine Woche vor einem wichtigen Geburtstag legt Erinna
/// „Geschenk für Mama besorgen“ auf die Einkaufsliste (fällig am Vortag). So erinnert sie auch im Laden daran.
/// Geburtstage aus den Kontakten sind Nebensache und bekommen das nur, wenn du sie in den Details auf „Wichtig“ stellst.
/// Löschst oder erledigst du die Geschenk-Erinnerung, kommt sie in diesem Jahr nicht wieder.
enum GiftPlanner {
    static let leadDays = 7
    static let madeKey = "erinna.gifts.made"

    /// "Geburtstag Mama" → „Geschenk für Mama besorgen“ (Person: Mama)
    /// "Lisas Geburtstag" → „Geschenk zu Lisas Geburtstag besorgen“ (so stimmt es auch bei Namen wie Jonas oder Klaus)
    /// "Onkel Ali hat Geburtstag", "Max wird 30" → „Geschenk für Onkel Ali besorgen“, „Geschenk für Max besorgen“
    /// Auch Titel der Offline-Erkennung: "Ist Lisas Geburtstag", "Hat Mama Geburtstag", "Papa hat Geburtstag 🎂", "Geburtstag mama".
    /// Ohne erkennbaren Namen ("Geburtstag", "Mein Geburtstag", "Geburtstagsparty bei Tim") gibt es keine Geschenk-Erinnerung.
    static func giftTitle(from birthdayTitle: String) -> (title: String, person: String)? {
        var t = birthdayTitle
        // "Heute: Max feiert seinen 30. Geburtstag" → nur der Teil nach dem Doppelpunkt, wenn der Geburtstag dort steht
        // ("Geburtstag: Max" bleibt, da steht der Name dahinter)
        if let colon = t.firstIndex(of: ":"), !t[..<colon].lowercased().contains("geburtstag"),
           t[t.index(after: colon)...].lowercased().contains("geburtstag") {
            t = String(t[t.index(after: colon)...])
        }
        // Symbole vorne und hinten weg (z. B. "🎂 Geburtstag Mama", "Papa hat Geburtstag 🎉", "Geburtstag Mama!", "Max wird 30")
        while let f = t.unicodeScalars.first, !CharacterSet.letters.contains(f) { t.unicodeScalars.removeFirst() }
        while let l = t.unicodeScalars.last, !CharacterSet.letters.contains(l) { t.unicodeScalars.removeLast() }
        // Alles klein getippt ("mamas geburtstag"): dann sind auch klein geschriebene Wörter Namen
        let typedLower = !t.contains(where: \.isUppercase)
        var words = t.split(whereSeparator: \.isWhitespace).map(String.init)
        // Satzanfang und -ende, die die Offline-Erkennung stehen lässt ("Ist Lisas Geburtstag", "Mamas Geburtstag ist")
        while words.count > 1, sentenceStart.contains(bare(words[0])) { words.removeFirst() }
        while words.count > 1, ["ist", "nicht"].contains(bare(words[words.count - 1])) { words.removeLast() }
        let lower = words.map { $0.lowercased() }
        // "Geburtstag Mama", "Geburtstag: Max", "Geburtstag von Tante Eva", "Ist der 18. Geburtstag von Lena", "Kindergeburtstag von Emma"
        if let g = lower.firstIndex(where: { $0.hasSuffix("geburtstag") || $0 == "geburtstag:" }),
           (g == 0 && (lower[0] == "geburtstag" || lower[0] == "geburtstag:")) || (g + 1 < lower.count && ["von", "vom"].contains(lower[g + 1])) {
            var rest = Array(words[(g + 1)...])
            while let w = rest.first, connectors.contains(w.lowercased()) { rest.removeFirst() }
            // nicht "Geburtstag bei Oma", "Geburtstag feiern" (wessen Geburtstag?); "… von Herrn Müller im Büro" → "Herrn Müller"
            guard let next = rest.first.map(bare), next != "und", !nameStop.contains(next) else { return nil }
            guard let name = clean(Array(rest.prefix { !nameStop.contains(bare($0)) }), lowerIsName: true) else { return nil }
            return ("Geschenk für \(name) besorgen", name)
        }
        // Name vor dem Geburtstag: höchstens die zwei Wörter davor ("Onkel Ali", "Tante Evas"), Zahlen wie "80." weg
        func before(_ n: Int) -> String? {
            clean(Array(words.prefix(n).filter { !$0.contains(where: \.isNumber) }.suffix(2)), lowerIsName: typedLower)
        }
        if lower.count > 2, lower.suffix(2) == ["hat", "geburtstag"], let name = before(lower.count - 2) {
            return ("Geschenk für \(name) besorgen", name)
        }
        // "Max wird 30", "Lisa wird 18 Jahre alt", "Max feiert seinen 30. Geburtstag"
        if let v = lower.firstIndex(where: { $0 == "wird" || $0 == "feiert" }), v > 0,
           lower[(v + 1)...].allSatisfy({ $0.contains(where: \.isNumber) || ["jahre", "alt", "seinen", "ihren", "geburtstag"].contains($0) }),
           let name = before(v) {
            return ("Geschenk für \(name) besorgen", name)
        }
        if lower.count > 1, lower.last == "geburtstag", let owner = before(lower.count - 1) {
            // "Lisas Geburtstag", "Jonas' Geburtstag"; ohne Genitiv ("Mama Geburtstag") → „Geschenk für Mama besorgen“
            if let c = owner.lowercased().last, "sßxz'’".contains(c) { return ("Geschenk zu \(owner) Geburtstag besorgen", owner) }
            return ("Geschenk für \(owner) besorgen", owner)
        }
        return nil
    }

    /// Wort ohne Satzzeichen außen, klein ("Heute:" → "heute", "Feier!" → "feier")
    private static func bare(_ w: String) -> String {
        w.lowercased().trimmingCharacters(in: CharacterSet.letters.inverted)
    }

    /// Wörter am Satzanfang, die nicht zum Namen gehören
    private static let sentenceStart: Set<String> = [
        "ist", "hat", "am", "an", "zu", "zum", "zur", "für", "der", "die", "das", "denk", "feiern", "kommst", "du", "wir",
        "heute", "morgen", "übermorgen", "bald", "nicht", "vergiss", "mein", "meine", "dein", "deine", "unser", "unsere",
        "montag", "dienstag", "mittwoch", "donnerstag", "freitag", "samstag", "sonntag",
    ]
    /// Zwischen „Geburtstag“ und dem Namen ("Geburtstag von der Oma", "Geburtstag meiner Mutter", "Geburtstag: Max")
    private static let connectors: Set<String> = [
        "von", "vom", "der", "des", "-", "–", ":", "meiner", "meines", "deiner", "deines", "seiner", "seines",
        "ihrer", "ihres", "unserer", "unseres",
    ]
    /// Hier hört ein Name nach „Geburtstag“ auf bzw. es steht gar keiner da ("Geburtstag bei Oma", "Geburtstag feiern")
    private static let nameStop: Set<String> = [
        "bei", "beim", "mit", "im", "in", "am", "um", "auf", "nach", "ab", "zum", "zur", "ist", "hat", "wird",
        "heute", "morgen", "übermorgen", "gestern", "feiern", "planen", "nicht", "kommst", "kommt",
        "feier", "party", "fete", "essen", "grillen", "kuchen", "torte", "geschenk", "einladung", "abends", "nachmittags",
    ]
    /// Kann nicht das Ende eines Namens sein ("Mein Geburtstag", "Sein Geburtstag", "Geburtstag von")
    private static let notAName: Set<String> = [
        "mein", "meine", "meinen", "meinem", "meiner", "dein", "deine", "deinen", "deinem", "deiner",
        "sein", "seine", "seinen", "seinem", "seiner", "ihr", "ihre", "ihren", "ihrem", "ihrer",
        "unser", "unsere", "unseren", "unserem", "euer", "eure", "euren", "eurem",
        "von", "vom", "der", "die", "das", "des", "dem", "den", "geburtstag", "ist", "hat", "wird", "ich", "du", "wir",
    ]

    /// "Mama (60.)" → "Mama", "Lisa, 30 Jahre" → "Lisa", "Papa feiern" → "Papa", "mama" → "Mama"; Unsinn → nil.
    /// `lowerIsName`: auch ganz klein Geschriebenes ist ein Name (nach „Geburtstag“ oder wenn alles klein getippt ist)
    private static func clean(_ words: [String], lowerIsName: Bool) -> String? {
        var n = words.prefix { !["-", "–", "—", "/"].contains($0) }.joined(separator: " ")
        if let cut = n.firstIndex(where: { "(,:;!?".contains($0) || $0.isNumber }) { n = String(n[..<cut]) }
        // Satzzeichen und Symbole außen weg, Apostroph am Ende bleibt ("Jonas'")
        while let f = n.unicodeScalars.first, !CharacterSet.letters.contains(f) { n.unicodeScalars.removeFirst() }
        while let l = n.unicodeScalars.last, !CharacterSet.letters.contains(l), l != "'", l != "’" { n.unicodeScalars.removeLast() }
        var w = n.split(whereSeparator: \.isWhitespace).map(String.init)
        if w.contains(where: { $0.first?.isUppercase == true }) {
            // nur der Name: "Papa feiern" → "Papa", "wir Opas" → "Opas", "meiner Mutter" → "Mutter"
            while w.first?.first?.isUppercase == false { w.removeFirst() }
            while w.last?.first?.isUppercase == false { w.removeLast() }
        } else if lowerIsName {
            // klein geschrieben: "mama" → "Mama", "tante eva" → "Tante Eva"
            w = w.map { $0.prefix(1).uppercased() + $0.dropFirst() }
        } else {
            return nil   // "Max feiert seinen …", "Feiere ich meinen …": kein Name
        }
        n = w.joined(separator: " ")
        // nach dem Weglassen von Wörtern nochmal Satzzeichen außen weg ("Tx& …" → "Tx")
        while let f = n.unicodeScalars.first, !CharacterSet.letters.contains(f) { n.unicodeScalars.removeFirst() }
        while let l = n.unicodeScalars.last, !CharacterSet.letters.contains(l), l != "'", l != "’" { n.unicodeScalars.removeLast() }
        guard let last = w.last, !notAName.contains(last.lowercased()), !nameStop.contains(last.lowercased()),
              n.count >= 2, n.count <= 30 else { return nil }
        return n
    }

    static func uid(for birthday: Item, year: Substring) -> String {
        "gift-\(birthday.id.uuidString)-\(year)"
    }

    /// Welche Geschenk-Erinnerungen jetzt neu angelegt werden sollen
    static func needed(items: [Item], today: String, alreadyMade: Set<String>) -> [Item] {
        let existing = Set(items.compactMap(\.uid))
        var out: [Item] = []
        for b in items where b.category == .geburtstag && b.status == .open && b.priority != "low" {
            guard let d = b.date, d >= today, Day.between(today, d) <= leadDays else { continue }
            let id = uid(for: b, year: d.prefix(4))
            guard !existing.contains(id), !alreadyMade.contains(id), let g = giftTitle(from: b.title) else { continue }
            var gift = Item(type: .task, category: .einkauf, title: g.title, source: "Erinna")
            gift.uid = id
            gift.date = max(today, Day.add(d, -1))
            gift.dateKind = "deadline"
            gift.priority = b.priority == "high" ? "high" : "normal"
            gift.details = "Geburtstag am \(Day.long(d))."
            // kein Absender: sonst stünde in den Details „Von: Lisas“ (die Person steht schon im Titel)
            out.append(gift)
        }
        return out
    }

    /// Offene Geschenk-Erinnerungen, die nicht mehr passen und wieder verschwinden. `mayReturn`: Sie darf wiederkommen,
    /// sobald es wieder passt (Geschenk-Erinnerungen wieder an, Geburtstag wieder geöffnet oder wieder „Wichtig“).
    /// Erledigte und ausgetragene Geschenk-Erinnerungen bleiben, wie sie sind. Ein früh auf „Erledigt“ getippter
    /// Geburtstag behält sein Geschenk.
    static func stale(items: [Item], today: String, enabled: Bool) -> [(item: Item, mayReturn: Bool)] {
        let byId = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return items.compactMap { gift -> (item: Item, mayReturn: Bool)? in
            guard gift.status == .open, let uid = gift.uid, let (birthdayId, year) = parse(uid) else { return nil }
            guard enabled else { return (gift, true) }
            guard let b = byId[birthdayId] else { return (gift, false) }   // Geburtstag gelöscht
            // Geburtstag vorbei (danach nervte „überfällig“ nur) oder in ein anderes Jahr verschoben
            if let d = b.date, d.prefix(4) != year || d < today { return (gift, false) }
            // ausgetragen („Falsch erkannt“), Nebensache, kein Geburtstag mehr oder ohne Datum
            if b.status == .dismissed || b.category != .geburtstag || b.priority == "low" || b.date == nil { return (gift, true) }
            return nil
        }
    }

    /// "gift-<Geburtstags-ID>-<Jahr>" → (Geburtstags-ID, Jahr); andere uids → nil
    static func parse(_ uid: String) -> (birthday: UUID, year: Substring)? {
        guard uid.hasPrefix("gift-") else { return nil }
        let body = uid.dropFirst(5)
        guard body.count == 41, body.dropFirst(36).first == "-", let id = UUID(uuidString: String(body.prefix(36))) else { return nil }
        let year = body.suffix(4)
        guard year.allSatisfy(\.isNumber) else { return nil }
        return (id, year)
    }
}
