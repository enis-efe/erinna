import Foundation

// Vorfilter und kurzes Gedächtnis für die Automation „Nachricht an Erinna“ (iMessage & SMS).
// Nur Foundation: läuft im Hintergrund in Mikrosekunden und lässt sich auch ohne iPhone testen.
// Datenschutz: Hier wird nichts ausgegeben oder geloggt. Gemerkt werden nur Prüfsummen (FNV-1a) und, höchstens
// 15 Minuten lang, die letzte Nachricht je Absender als Zusammenhang für die nächste. Sicherheitscodes nie.

/// Entscheidet, ob Erinna eine neue Nachricht überhaupt genauer ansieht. Kurze Antworten („Ok“, „Danke“, 👍),
/// reine Emojis und Sicherheitscodes fallen sofort weg; ausgewertet wird, was nach Termin, Uhrzeit oder Bitte aussieht.
/// Lieber einmal zu viel ansehen als einen Termin verpassen: Die Wortlisten sind absichtlich großzügig.
enum MessageFilter {
    enum Reason: String {
        case empty = "leer"
        case symbols = "nur Emojis oder Zeichen"
        case smalltalk = "kurze Antwort"
        case code = "Sicherheitscode"
        case noHint = "kein Hinweis auf Termin oder Aufgabe"
    }

    enum Verdict: Equatable {
        case analyze
        case skip(Reason)
    }

    /// Länger wird nichts ausgewertet (eine einzelne Nachricht ist fast nie länger)
    static let maxLength = 4000
    /// Ab dieser Länge sieht Erinna auch ohne erkennbaren Hinweis genauer hin
    static let longMessage = 160

    static func verdict(_ text: String) -> Verdict {
        let t = clean(text)
        if t.isEmpty { return .skip(.empty) }
        let p = plain(t)
        if p.replacingOccurrences(of: " ", with: "").count < 2 { return .skip(.symbols) }
        if smalltalk.contains(p) { return .skip(.smalltalk) }
        let scan = scanText(t)
        let date = matches(datePatterns, scan)
        if looksLikeCode(scan) && !date { return .skip(.code) }
        if date || matches(timePatterns, scan) || taskWords.contains(where: { scan.contains($0) }) { return .analyze }
        return t.count >= longMessage ? .analyze : .skip(.noHint)
    }

    /// Leerraum je Zeile zusammenfassen, leere Zeilen weg, Länge begrenzen
    static func clean(_ text: String) -> String {
        var lines: [String] = []
        for raw in text.components(separatedBy: .newlines) {
            let words = raw.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\u{00A0}" || $0 == "\u{200B}" })
            if !words.isEmpty { lines.append(words.joined(separator: " ")) }
        }
        return String(lines.joined(separator: "\n").prefix(maxLength))
    }

    /// Nur Buchstaben und Ziffern, klein, mit einfachen Leerzeichen dazwischen („Ok 👍!“ → „ok“)
    static func plain(_ text: String) -> String {
        var out = ""
        var gap = false
        for ch in text.lowercased() {
            if ch.isLetter || ch.isNumber {
                if gap && !out.isEmpty { out.append(" ") }
                gap = false
                out.append(ch)
            } else {
                gap = true
            }
        }
        return out
    }

    // MARK: Wortlisten

    /// Ganze Nachrichten, die nie einen Termin enthalten (nach `plain`)
    static let smalltalk: Set<String> = [
        "ok", "okay", "oki", "okey", "okidoki", "k", "kk", "ok danke", "okay danke", "ok super", "ok cool", "ok gut", "alles gut",
        "ja", "jo", "jap", "japp", "jup", "jep", "jaa", "jaaa", "ja klar", "ja gerne", "ja gern", "ja danke", "gerne", "gern", "na klar", "klaro",
        "nein", "nö", "ne", "nee", "neee", "nope", "nein danke",
        "klar", "alles klar", "geht klar", "passt", "passt schon", "gut", "sehr gut", "super", "cool", "top", "perfekt", "prima", "toll",
        "mega", "nice", "krass", "wow", "wie geil", "geil", "schön", "wie schön", "schade", "oh", "ah", "aha", "achso", "ach so", "hm", "hmm", "mhm",
        "danke", "danke dir", "danke schön", "dankeschön", "danke sehr", "vielen dank", "danke euch", "merci", "thx", "thanks", "thank you", "ty",
        "bitte", "bitte schön", "bitteschön", "gern geschehen", "kein ding", "kein problem", "np",
        "lol", "haha", "hahaha", "hahahaha", "hehe", "xd", "omg", "rofl",
        "hallo", "hi", "hey", "hey du", "huhu", "moin", "moin moin", "servus", "na", "na du", "grüß dich", "guten morgen", "morgen",
        "guten tag", "guten abend", "gute nacht", "nacht", "n8", "gn8", "schlaf gut", "träum süß",
        "tschüss", "tschüs", "tschau", "ciao", "bye", "bis dann", "bis später", "bis gleich", "bis morgen", "bis bald", "bis nachher",
        "hab dich lieb", "hdl", "hdgdl", "ich dich auch", "ich liebe dich", "love you", "lieb dich", "kuss", "küsschen", "drück dich",
        "sorry", "sry", "tut mir leid", "schon gut", "egal", "mal sehen", "mal schauen", "vielleicht", "weiß nicht", "keine ahnung",
        "bin da", "bin unterwegs", "bin gleich da", "gleich da", "komme", "ich komme", "komme gleich", "auf dem weg", "on my way", "omw",
        "wie gehts", "wie geht s", "wie geht es dir", "und dir", "mir gehts gut", "mir geht s gut", "gut und dir",
    ]

    /// Datum oder Tag: 12.12., 3. Mai, 2026-12-24, 24/12, Wochentage, Monate, heute, morgen, übermorgen, Wochenende …
    private static let datePatterns: [NSRegularExpression] = compile([
        #"\b\d{1,2}\.\s?\d{1,2}\.(\d{2,4})?"#,
        #"\b\d{1,2}\.?\s?(jan|feb|mär|maer|mar|apr|mai|jun|jul|aug|sep|okt|oct|nov|dez|dec)[a-zä]*\b"#,
        #"\b\d{4}-\d{2}-\d{2}\b"#,
        #"\b\d{1,2}/\d{1,2}(/\d{2,4})?\b"#,
        #"\b(heute|heut|morgen|morgens|übermorgen|uebermorgen|tonight|today|tomorrow|wochenende|weekend|feiertag|silvester|weihnachten|ostern|ferien|urlaub)\b"#,
        #"\b(nächste|naechste|kommende|diese|next|this)[nmrs]?\s+(woche|monat|jahr|week|month|year|montag|dienstag|mittwoch|donnerstag|freitag|samstag|sonntag)"#,
        #"\b(montag|dienstag|mittwoch|donnerstag|freitag|samstag|sonnabend|sonntag|monday|tuesday|wednesday|thursday|friday|saturday|sunday)s?\b"#,
        #"\b(januar|jänner|februar|märz|maerz|april|mai|juni|juli|august|september|oktober|november|dezember|january|february|march|june|july|october|december)\b"#,
    ])

    /// Uhrzeit: 9:30, 18.45, 10 Uhr, um 8, halb acht, 7 pm, abends …
    private static let timePatterns: [NSRegularExpression] = compile([
        #"\b([01]?\d|2[0-3])[:.][0-5]\d\b"#,
        #"\b\d{1,2}\s?(uhr|h)\b"#,
        #"\bum\s+(\d{1,2}|halb|viertel|eins|zwei|drei|vier|fünf|fuenf|sechs|sieben|acht|neun|zehn|elf|zwölf|zwoelf)\b"#,
        #"\b\d{1,2}\s?(am|pm)\b"#,
        #"\b(halb|viertel nach|viertel vor)\s+(eins|zwei|drei|vier|fünf|sechs|sieben|acht|neun|zehn|elf|zwölf|\d{1,2})\b"#,
        #"\b(mittags|abends|nachmittags|vormittags|nachher|in einer stunde|in \d+ (min|minuten|stunden))\b"#,
    ])

    /// Wortteile, die nach Termin, Aufgabe, Bitte oder Zusage klingen (Teilwort genügt: „Zahnarzttermin“ enthält „termin“)
    static let taskWords: [String] = [
        "termin", "treff", "verabred", "arzt", "ärzt", "praxis", "geburtstag", "party", "feier", "hochzeit", "besuch",
        "prüfung", "pruefung", "klausur", "abgabe", "frist", "deadline", "rechnung", "bezahl", "zahlen", "überweis", "ueberweis", "miete",
        "kauf", "mitbring", "bring", "abhol", "holen", "hol mal", "hol bitte", "anruf", "ruf mich", "ruf mal", "ruf bitte", "rückruf", "zurückruf",
        "melde dich", "meld dich", "erledig", "vergiss", "vergessen", "denk dran", "denk daran", "dran denken", "erinner",
        "bitte", "kannst du", "könntest du", "koenntest du", "musst", "muss ", "müssen", "muessen", "sollst", "brauch",
        "paket", "lieferung", "sendung", "flug", "zug ", "bahn", "ticket", "reservier", "buchung", "gebucht", "kündig", "kuendig",
        "impf", "rezept", "besprechung", "meeting", "appointment", "dinner", "lunch", "frühstück", "abendessen", "mittagessen",
        "kino", "konzert", "training", "schicht", "vorbeikommen", "komm vorbei", "abgeben", "unterschreib", "einkauf", "liste",
        "please", "don't forget", "dont forget", "remember", "pick up", "call me", "buy", "pay ", "due ", "meet",
    ]

    /// Sicherheitscodes (Bank, Anmeldung): nie speichern, nie auswerten
    private static let codeNumber: [NSRegularExpression] = compile([#"\b([a-z]-)?\d{4,8}\b"#])
    private static let codeWord: [NSRegularExpression] = compile([
        #"\b(code|pin|tan|mtan|passwort|password|kennwort|passcode|otp|2fa)\b"#,
        #"(bestätigungscode|bestaetigungscode|sicherheitscode|zugangscode|anmeldecode|logincode|login-code|einmalpasswort|verifizierung|verification|authentifizierung|authentication)"#,
    ])

    // MARK: Hilfen

    static func looksLikeCode(_ lower: String) -> Bool {
        matches(codeNumber, lower) && matches(codeWord, lower)
    }

    /// Kleingeschrieben, Grüße mit „morgen“ entfernt („Guten Morgen“ ist kein Termin)
    private static func scanText(_ text: String) -> String {
        var s = " " + text.lowercased() + " "
        for g in ["schönen guten morgen", "guten morgen", "morgen zusammen", "bis morgen", "gute nacht"] {
            s = s.replacingOccurrences(of: g, with: " ")
        }
        return s
    }

    private static func compile(_ patterns: [String]) -> [NSRegularExpression] {
        patterns.compactMap { try? NSRegularExpression(pattern: $0, options: [.caseInsensitive]) }
    }

    private static func matches(_ list: [NSRegularExpression], _ s: String) -> Bool {
        let range = NSRange(s.startIndex..<s.endIndex, in: s)
        return list.contains { $0.firstMatch(in: s, options: [], range: range) != nil }
    }
}

/// Kurzes Gedächtnis der Nachrichten-Automation: erkennt Doppelte (48 Stunden), merkt sich die letzte Nachricht je
/// Absender als Zusammenhang (15 Minuten) und bremst bei sehr lebhaften Gruppenchats (höchstens 60 Auswertungen pro Stunde).
struct MessageMemory {
    let defaults: UserDefaults
    let now: Date

    init(defaults: UserDefaults = .standard, now: Date = Date()) {
        self.defaults = defaults
        self.now = now
    }

    static let duplicateWindow: TimeInterval = 48 * 3600
    static let contextWindow: TimeInterval = 15 * 60
    static let maxPerHour = 60
    static let seenLimit = 300

    private static let seenKey = "erinna.imessage.seen"
    private static let contextKey = "erinna.imessage.context"
    private static let budgetKey = "erinna.imessage.budget"

    /// FNV-1a mit 64 Bit als Hex: genügt, um Doppelte zu erkennen
    static func fingerprint(_ s: String) -> String {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for b in s.utf8 {
            h ^= UInt64(b)
            h = h &* 0x0000_0100_0000_01b3
        }
        return String(h, radix: 16)
    }

    static func key(text: String, sender: String) -> String {
        fingerprint(MessageFilter.plain(sender) + "|" + MessageFilter.plain(text))
    }

    /// true, wenn genau diese Nachricht (gleicher Absender) in den letzten 48 Stunden schon kam. Sonst merkt sie sich sie.
    func isDuplicate(text: String, sender: String) -> Bool {
        let k = Self.key(text: text, sender: sender)
        let t = now.timeIntervalSince1970
        var list = (defaults.stringArray(forKey: Self.seenKey) ?? []).filter { entry in
            guard let at = Double(entry.split(separator: "@").last ?? "") else { return false }
            return t - at < Self.duplicateWindow
        }
        if list.contains(where: { $0.hasPrefix(k + "@") }) {
            defaults.set(list, forKey: Self.seenKey)
            return true
        }
        list.append("\(k)@\(Int(t))")
        if list.count > Self.seenLimit { list.removeFirst(list.count - Self.seenLimit) }
        defaults.set(list, forKey: Self.seenKey)
        return false
    }

    /// Höchstens `maxPerHour` Auswertungen pro Stunde. Zählt die erlaubte gleich mit.
    func takeBudget() -> Bool {
        let t = now.timeIntervalSince1970
        var times = numbers(defaults.array(forKey: Self.budgetKey)).filter { t - $0 < 3600 }
        guard times.count < Self.maxPerHour else {
            defaults.set(times, forKey: Self.budgetKey)
            return false
        }
        times.append(t)
        defaults.set(times, forKey: Self.budgetKey)
        return true
    }

    /// Die vorige Nachricht desselben Absenders (höchstens 15 Minuten alt), wenn daraus noch nichts eingetragen wurde.
    /// Hilft bei Nachrichten in mehreren Teilen: „Hast du Samstag Zeit?“ … „Dann um 15 Uhr bei Oma“.
    func context(sender: String) -> String? {
        guard !sender.isEmpty, let e = pruned()[Self.fingerprint(MessageFilter.plain(sender))] else { return nil }
        guard (e["done"] as? Bool) != true, let text = e["text"] as? String, !text.isEmpty else { return nil }
        return text
    }

    /// Merkt sich die Nachricht als Zusammenhang für die nächste (nur mit bekanntem Absender, gekürzt).
    func remember(_ text: String, sender: String, produced: Bool) {
        guard !sender.isEmpty, !text.isEmpty else { return }
        var all = pruned()
        all[Self.fingerprint(MessageFilter.plain(sender))] = ["text": String(text.prefix(300)), "time": now.timeIntervalSince1970, "done": produced]
        defaults.set(all, forKey: Self.contextKey)
    }

    /// Zusammenhang älter als 15 Minuten wird gelöscht
    private func pruned() -> [String: [String: Any]] {
        let raw = defaults.dictionary(forKey: Self.contextKey) ?? [:]
        let t = now.timeIntervalSince1970
        var fresh: [String: [String: Any]] = [:]
        for (k, v) in raw {
            guard let e = v as? [String: Any], let at = number(e["time"]), t - at < Self.contextWindow else { continue }
            fresh[k] = e
        }
        if fresh.count != raw.count { defaults.set(fresh, forKey: Self.contextKey) }
        return fresh
    }

    private func number(_ v: Any?) -> Double? {
        if let d = v as? Double { return d }
        if let i = v as? Int { return Double(i) }
        if let n = v as? NSNumber { return n.doubleValue }
        return nil
    }

    private func numbers(_ list: [Any]?) -> [Double] {
        (list ?? []).compactMap { number($0) }
    }
}
