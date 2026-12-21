import Foundation

// Reine Text-Logik fürs Zuhören (ohne UIKit, Audio oder Spracherkennung, deshalb auch auf Linux testbar):
// • Vorfilter: Nur Sätze mit Termin-, Zeit- oder Aufgaben-Wörtern gehen an die Auswertung, alles andere wird verworfen.
// • Häppchen: Erkannte Sprach-Abschnitte sammeln, nach einer Sprechpause oder spätestens nach ~90 Sekunden auswerten.
// • Dubletten: Was in den letzten 2 Stunden schon ausgewertet wurde, kommt nicht nochmal.
// Nichts davon wird gespeichert; alles lebt nur im Arbeitsspeicher, solange Erinna zuhört.

enum ListeningText {

    // MARK: Wörter

    static let weekdays: Set<String> = ["montag", "dienstag", "mittwoch", "donnerstag", "freitag", "samstag", "sonnabend", "sonntag",
                                        "montags", "dienstags", "mittwochs", "donnerstags", "freitags", "samstags", "sonntags"]
    static let months: Set<String> = ["januar", "jänner", "februar", "märz", "april", "mai", "juni", "juli", "august",
                                      "september", "oktober", "november", "dezember"]
    static let relativeDays: Set<String> = ["heute", "morgen", "übermorgen", "nachher", "wochenende", "heutabend", "monatsende", "jahresende"]
    static let periodWords: Set<String> = ["woche", "wochen", "monat", "monats", "monaten", "jahr", "tag", "tagen", "tage", "stunde", "stunden", "minuten"]
    static let numberWords: [String: Int] = ["ein": 1, "eins": 1, "einem": 1, "einer": 1, "zwei": 2, "drei": 3, "vier": 4, "fünf": 5, "sechs": 6,
                                             "sieben": 7, "acht": 8, "neun": 9, "zehn": 10, "elf": 11, "zwölf": 12]
    static let modals: Set<String> = ["muss", "müssen", "musst", "müsst", "müsste", "müssten", "soll", "sollst", "sollte", "solltest",
                                      "sollten", "sollen", "sollt"]
    /// Vorhaben, schwächer als „muss“: „ich will morgen …“, „lass uns am Samstag …“
    static let wishes: Set<String> = ["will", "willst", "wollen", "wollte", "wollten", "möchte", "möchten", "möchtest", "plane", "planen"]
    static let pronouns: Set<String> = ["ich", "wir", "du", "ihr"]

    /// Teilwörter, die fast immer etwas Erinnerungswürdiges bedeuten (auch in zusammengesetzten Wörtern: „Zahnarzttermin“)
    static let strongStems: [String] = ["termin", "arzt", "ärzt", "deadline", "prüfung", "klausur", "geburtstag", "rechnung",
                                        "überweis", "kündig", "meeting", "besprechung", "verabred", "sprechstunde", "physio",
                                        "friseur", "frisör", "werkstatt", "vorstellungsgespräch", "elternabend", "abgabe", "einkaufsliste",
                                        "todo", "to-do", "zahnreinigung", "einkaufen", "kaufen", "flug", "steuererklärung", "aufgabe"]
    /// Wörter, die am Wortanfang stehen müssen (sonst zu viele Fehltreffer, z. B. „merkwürdig“)
    static let strongPrefixes: [String] = ["kauf", "besorg", "bezahl", "erledig", "reservier", "bestell", "beantrag", "verlänger", "frist", "impf", "abheb",
                                           "erinner", "notier", "anruf", "anzuruf", "zurückruf", "zurückzuruf", "abhol", "abzuhol",
                                           "mitbring", "mitzubring", "einreich", "einzureich", "abgeb", "abzugeb", "aufschreib"]
    static let strongWords: Set<String> = ["buchen", "zahlen", "merk", "merke", "merken", "antrag", "tüv", "rezept", "erinna"]
    /// Trennbare Verben: „ruf morgen Oma an“, „hol das Paket ab“, „bring Kuchen mit“
    static let separable: [(stems: Set<String>, particle: Set<String>)] = [
        (["ruf", "rufe", "ruft", "rufen"], ["an", "zurück"]),
        (["hol", "hole", "holt", "holen"], ["ab"]),
        (["bring", "bringe", "bringt", "bringen"], ["mit", "vorbei"]),
        (["schreib", "schreibe", "schreibt"], ["auf"]),
        (["geb", "gib", "gebe", "gebt"], ["ab", "zurück"]),
    ]
    /// Anlässe und Erledigungen (allein zu schwach, zusammen mit „morgen“ & Co. reicht es)
    static let eventWords: Set<String> = ["kino", "konzert", "party", "feier", "hochzeit", "urlaub", "reise", "zug", "bahn", "hotel",
                                          "training", "kurs", "schule", "kita", "kindergarten", "uni", "vorlesung", "seminar", "besuch",
                                          "besuchen", "abendessen", "mittagessen", "treffen", "treffpunkt", "paket", "lieferung", "post",
                                          "amt", "bürgeramt", "behörde", "bank", "versicherung", "vertrag", "miete", "steuer", "finanzamt",
                                          "müll", "wäsche", "putzen", "aufräumen", "staubsaugen", "probe", "schicht", "dienst",
                                          "fliege", "fliegen", "fliegt", "abholen", "spiel", "gottesdienst", "moschee", "kirche",
                                          "handwerker", "monteur", "techniker", "klempner", "elektriker", "tanken", "friedhof", "wahl"]
    static let fillers: Set<String> = ["äh", "ähm", "ähh", "öh", "hm", "hmm", "mhm"]

    // MARK: Zerlegen

    /// Kleinbuchstaben-Wörter; Ziffern behalten Punkt und Doppelpunkt („14:30“, „12.3.“, „12.“), Bindestrich in Wörtern bleibt („to-do“).
    static func tokens(_ s: String) -> [String] {
        var out: [String] = []
        var cur = ""
        let chars = Array(s.lowercased())
        for (i, c) in chars.enumerated() {
            let next: Character? = i + 1 < chars.count ? chars[i + 1] : nil
            if c.isLetter || c.isNumber {
                cur.append(c)
            } else if (c == ":" || c == "."), let last = cur.last, last.isNumber {
                cur.append(c)
            } else if c == "-", !cur.isEmpty, let n = next, n.isLetter {
                cur.append(c)
            } else if !cur.isEmpty {
                out.append(cur)
                cur = ""
            }
        }
        if !cur.isEmpty { out.append(cur) }
        return out
    }

    /// Sätze: an . ! ? und Zeilenumbrüchen, aber nicht nach Zahlen („am 12. Mai“) und üblichen Abkürzungen („Dr. Weber“).
    static func sentences(_ text: String) -> [String] {
        let abbreviations: Set<String> = ["dr", "fr", "hr", "hrn", "prof", "ca", "bzw", "nr", "str", "z", "b", "u", "a", "usw", "evtl", "ggf", "inkl", "st", "mio", "tel"]
        var out: [String] = []
        var cur = ""
        let chars = Array(text)
        func push() {
            let t = cur.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { out.append(t) }
            cur = ""
        }
        for (i, c) in chars.enumerated() {
            if c == "\n" || c == "\r" { push(); continue }
            cur.append(c)
            guard c == "." || c == "!" || c == "?" else { continue }
            let atEnd = i + 1 >= chars.count
            guard atEnd || chars[i + 1] == " " || chars[i + 1] == "\n" else { continue }
            if c == "." {
                // letztes Wort vor dem Punkt
                let before = cur.dropLast()
                let word = before.split(whereSeparator: { $0 == " " }).last.map(String.init)?.lowercased() ?? ""
                if word.allSatisfy({ $0.isNumber || $0 == "." }) && !word.isEmpty && !atEnd {
                    // Zahl vor dem Punkt: Ordnungszahl („12. Mai“) – nur trennen, wenn danach ein Großbuchstabe ohne Monatsnamen kommt
                    let rest = String(chars[(i + 1)...]).trimmingCharacters(in: .whitespaces)
                    let rawNext = rest.split(separator: " ").first.map { String($0).trimmingCharacters(in: .punctuationCharacters) } ?? ""
                    let nextWord = rawNext.lowercased()
                    if months.contains(nextWord) || rawNext.first?.isNumber == true || rawNext.first?.isLowercase == true { continue }
                }
                if abbreviations.contains(word) { continue }
            }
            push()
        }
        push()
        return out
    }

    // MARK: Vorfilter

    struct Signals: Equatable {
        var strong = false        // Termin, Arzt, nicht vergessen, kaufen, anrufen …
        var explicitTime = false  // um 14 Uhr, 14:30, halb drei
        var explicitDate = false  // 12.3., am 12. Mai
        var relativeDate = false  // heute, morgen, Montag, nächste Woche, im Mai
        var obligation = false    // ich muss, wir sollten, musst du
        var modal = false         // muss, soll (ohne ich/wir/du), will, lass uns
        var event = false         // Kino, Training, Paket, Müll …
        var deadline = false      // bis Freitag, bis zum 3.
        var greeting = false      // „Bis morgen!“, „Guten Morgen“

        var hasDateOrTime: Bool { explicitTime || explicitDate || relativeDate }

        var score: Int {
            if greeting { return 0 }
            var s = 0
            if strong { s += 2 }
            if explicitTime { s += 2 }
            if explicitDate { s += 2 }
            // „Ich muss los.“ allein reicht nicht (die Regel-Erkennung würde sonst „Los“ eintragen)
            if obligation || modal { s += 1 }
            if relativeDate { s += 1 }
            if event { s += 1 }
            if deadline { s += 1 }
            return s
        }
    }

    static func number(_ t: String) -> Int? {
        var s = t
        while s.hasSuffix(".") { s.removeLast() }
        guard !s.isEmpty, s.allSatisfy({ $0.isNumber }), s.count <= 4 else { return nil }
        return Int(s)
    }

    /// „14:30“ bzw. „14.30“ (Minuten 00–59)
    static func isClock(_ t: String) -> Bool {
        var s = t
        while s.hasSuffix(".") { s.removeLast() }
        let parts = s.split(whereSeparator: { $0 == ":" || $0 == "." }).map(String.init)
        guard parts.count == 2, parts[1].count == 2, let h = Int(parts[0]), let m = Int(parts[1]) else { return false }
        return s.contains(":") ? (h <= 24 && m <= 59) : (h <= 24 && m <= 59 && m > 12)
    }

    /// „12.3.“, „12.03.2027“
    static func isDate(_ t: String) -> Bool {
        let parts = t.split(separator: ".", omittingEmptySubsequences: true).map(String.init)
        guard parts.count >= 2, parts.count <= 3, parts.allSatisfy({ $0.allSatisfy(\.isNumber) }),
              let d = Int(parts[0]), let m = Int(parts[1]), (1...31).contains(d), (1...12).contains(m) else { return false }
        if parts.count == 3 { return parts[2].count == 2 || parts[2].count == 4 }
        return t.hasSuffix(".")
    }

    static func isOrdinal(_ t: String) -> Bool {
        guard t.hasSuffix("."), let n = number(t) else { return false }
        return (1...31).contains(n) && !t.dropLast().contains(".")
    }

    static func signals(_ sentence: String) -> Signals {
        let raw = tokens(sentence)
        let w = raw.filter { !fillers.contains($0) }
        var s = Signals()
        guard !w.isEmpty else { return s }
        let set = Set(w)

        // Verabschiedung oder Gruß ohne weiteren Inhalt („Bis morgen!“, „Guten Morgen“). „Bis Freitag.“ ist dagegen eine Frist.
        let afterBis: Set<String> = ["dann", "später", "gleich", "bald", "nachher", "morgen", "demnächst", "nächstes", "zum", "mal", "die", "heute"]
        if let first = w.first, w.count <= 4 {
            if first == "bis", w.count <= 3, w.count == 1 || afterBis.contains(w[1]) { s.greeting = true }
            if ["tschüss", "tschüs", "ciao", "tschau", "servus"].contains(first) { s.greeting = true }
            if ["guten", "gute", "schönen", "schönes"].contains(first), w.count <= 3 { s.greeting = true }
            if s.greeting { return s }
        }

        for (i, t) in w.enumerated() {
            let prev = i > 0 ? w[i - 1] : ""
            let next = i + 1 < w.count ? w[i + 1] : ""
            let next2 = i + 2 < w.count ? w[i + 2] : ""

            // Uhrzeit
            if isClock(t) { s.explicitTime = true }
            if t == "uhr", number(prev) != nil || numberWords[prev] != nil || isClock(prev) { s.explicitTime = true }
            if t == "um", number(next).map({ $0 <= 24 }) == true || numberWords[next] != nil || next == "halb" || next == "viertel" || isClock(next) {
                s.explicitTime = true
            }
            if t == "halb", number(next) != nil || numberWords[next] != nil { s.explicitTime = true }
            if t == "viertel", next == "nach" || next == "vor" { s.explicitTime = true }

            // Datum
            if isDate(t) { s.explicitDate = true }
            if isOrdinal(t), months.contains(next) || prev == "am" || prev == "zum" || prev == "bis" { s.explicitDate = true }
            if (t.hasSuffix("ten") || t.hasSuffix("sten")) && months.contains(next) { s.explicitDate = true }

            // heute, morgen, Montag, Mai, nächste Woche, in zwei Tagen
            if relativeDays.contains(t) && !(t == "morgen" && prev == "guten") { s.relativeDate = true }
            if weekdays.contains(t) || months.contains(t) { s.relativeDate = true }
            if ["nächste", "nächsten", "nächstes", "kommende", "kommenden", "diese", "dieser", "diesen", "ende"].contains(t),
               periodWords.contains(next) || weekdays.contains(next) || months.contains(next) || (next == "der" || next == "des") && periodWords.contains(next2) {
                s.relativeDate = true
            }
            if t == "in", number(next) != nil || numberWords[next] != nil || next == "einer", periodWords.contains(next2) { s.relativeDate = true }

            // muss / soll – mit ich, wir, du, ihr davor oder dahinter gilt es als Vorhaben
            if modals.contains(t) {
                s.modal = true
                if pronouns.contains(prev) || pronouns.contains(next) || (pronouns.contains(next2) && (next == "noch" || next == "auch" || next == "dann")) {
                    s.obligation = true
                }
            }
            if wishes.contains(t) { s.modal = true }
            if t == "vor", ["hab", "habe", "haben", "hast"].contains(where: { set.contains($0) }) { s.modal = true }
            if (t == "lass" || t == "lasst" || t == "lasse") && next == "uns" { s.modal = true }
            // „sehen uns“, „treffen uns“
            if ["sehen", "seh", "sieht", "treffen", "treff", "trifft"].contains(t) && (next == "uns" || prev == "uns") { s.event = true }

            // bis Freitag, bis zum 3., bis morgen früh
            if t == "bis" {
                let target = next == "zum" || next == "spätestens" || next == "ende" ? next2 : next
                if weekdays.contains(target) || months.contains(target) || relativeDays.contains(target) || isDate(target) || isOrdinal(target)
                    || periodWords.contains(target) || target == "nächste" || target == "nächsten" {
                    s.deadline = true
                }
            }

            // starke Wörter
            if strongWords.contains(t) || strongPrefixes.contains(where: { t.hasPrefix($0) }) || strongStems.contains(where: { t.contains($0) }) {
                s.strong = true
            }
            if eventWords.contains(t) { s.event = true }
        }

        // nicht vergessen / vergiss nicht / denk dran
        if (set.contains("nicht") || set.contains("nie")) && w.contains(where: { $0.hasPrefix("vergess") || $0.hasPrefix("vergiss") }) { s.strong = true }
        if w.contains(where: { $0.hasPrefix("denk") }) && (set.contains("dran") || set.contains("daran")) { s.strong = true }
        // trennbare Verben (Teil am Satzende)
        for (stems, particles) in separable {
            if let i = w.firstIndex(where: { stems.contains($0) }), w[(i + 1)...].contains(where: { particles.contains($0) }) { s.strong = true }
        }
        return s
    }

    static func score(_ sentence: String) -> Int { signals(sentence).score }

    /// Lohnt sich die Auswertung? (mindestens 2 Punkte: z. B. „Termin“, „um 14 Uhr“, „ich muss“ oder „morgen“ + „Kino“)
    static func isRelevant(_ sentence: String) -> Bool { score(sentence) >= 2 }

    // MARK: Auswahl für die Auswertung

    /// Nimmt aus einem Häppchen nur die Sätze, die nach Termin oder Aufgabe klingen. Fehlt einem solchen Satz das Datum,
    /// kommt der Nachbarsatz mit Datum als Zusammenhang dazu („Am Freitag.“ + „Da muss ich zum Arzt.“).
    /// Sätze, die in letzter Zeit schon ausgewertet wurden, fallen weg. Gibt nil zurück, wenn nichts übrig bleibt.
    static func select(_ chunk: String, deduper: inout ListeningDeduper, now: Date = Date(), maxChars: Int = 1500) -> String? {
        let all = sentences(chunk)
        guard !all.isEmpty else { return nil }
        let sig = all.map(signals)
        var include = Set<Int>()
        for i in all.indices where sig[i].score >= 2 {
            guard deduper.isNew(all[i], now: now) else { continue }
            deduper.remember(all[i], now: now)
            include.insert(i)
            if !sig[i].hasDateOrTime {
                if i > 0, sig[i - 1].hasDateOrTime, !sig[i - 1].greeting { include.insert(i - 1) }
                else if i + 1 < all.count, sig[i + 1].hasDateOrTime, !sig[i + 1].greeting { include.insert(i + 1) }
            }
        }
        guard !include.isEmpty else { return nil }
        var out: [String] = []
        var length = 0
        for i in include.sorted() {
            let s = prepare(all[i])
            if length + s.count > maxChars && !out.isEmpty { break }
            out.append(s)
            length += s.count + 1
        }
        return out.joined(separator: "\n")
    }

    /// Für die Erkennung aufbereiten: Füllwörter raus, „um acht“ → „um 8“, „halb neun“ → „8:30“, Satzpunkt am Ende weg
    /// (die Regel-Erkennung übersieht sonst „14 Uhr.“). Fragezeichen und Ausrufezeichen bleiben.
    static func prepare(_ sentence: String) -> String {
        var words = sentence.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        words.removeAll { fillers.contains($0.lowercased().trimmingCharacters(in: .punctuationCharacters)) }
        func value(_ w: String) -> Int? {
            let core = w.lowercased().trimmingCharacters(in: .punctuationCharacters)
            return numberWords[core] ?? number(core).flatMap { (1...24).contains($0) ? $0 : nil }
        }
        func trailing(_ w: String) -> String {
            String(w.reversed().prefix(while: { $0 == "," || $0 == "?" || $0 == "!" || $0 == "." }).reversed())
        }
        var i = 0
        var out: [String] = []
        while i < words.count {
            let w = words[i]
            let lw = w.lowercased()
            let next = i + 1 < words.count ? words[i + 1] : nil
            let next2 = i + 2 < words.count ? words[i + 2] : nil
            if lw == "halb", let n = next, let v = value(n), trailing(w).isEmpty {
                out.append("\(v == 1 ? 12 : v - 1):30" + trailing(n)); i += 2; continue
            }
            if lw == "viertel", let n = next, let n2 = next2, let v = value(n2) {
                let ln = n.lowercased()
                if ln == "nach" { out.append("\(v):15" + trailing(n2)); i += 3; continue }
                if ln == "vor" { out.append("\(v == 1 ? 12 : v - 1):45" + trailing(n2)); i += 3; continue }
            }
            if lw == "dreiviertel", let n = next, let v = value(n) {
                out.append("\(v == 1 ? 12 : v - 1):45" + trailing(n)); i += 2; continue
            }
            if lw == "um", let n = next, let v = numberWords[n.lowercased().trimmingCharacters(in: .punctuationCharacters)] {
                out.append(w); out.append("\(v)" + trailing(n)); i += 2; continue
            }
            out.append(w)
            i += 1
        }
        var s = out.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix(".") && !(s.dropLast().last?.isNumber ?? false) { s.removeLast() }
        // Punkt nach Uhrzeit/Zahl am Satzende („um 14.“) ebenfalls weg, Datumsangaben („12.3.“) bleiben
        if s.hasSuffix("."), let last = s.split(separator: " ").last, String(last).dropLast().contains(":"), isClock(String(last.dropLast())) {
            s.removeLast() // „um 8:30.“ → „um 8:30“
        } else if s.hasSuffix("."), let last = s.split(separator: " ").last, !isDate(String(last)), number(String(last)) != nil {
            let word = String(last)
            let prevWord = s.split(separator: " ").dropLast().last.map { $0.lowercased() } ?? ""
            if prevWord == "um" || !isOrdinal(word) { s.removeLast() }
        }
        return s
    }

    // MARK: Vergleiche

    /// Für Vergleiche: Kleinbuchstaben, nur Buchstaben/Ziffern, ohne Füllwörter
    static func normalizedKey(_ s: String) -> String {
        tokens(s).filter { !fillers.contains($0) }.map { t in t.filter { $0.isLetter || $0.isNumber } }.filter { !$0.isEmpty }.joined(separator: " ")
    }

    static func similarity(_ a: String, _ b: String) -> Double {
        let x = Set(normalizedKey(a).split(separator: " ").map(String.init))
        let y = Set(normalizedKey(b).split(separator: " ").map(String.init))
        guard !x.isEmpty || !y.isEmpty else { return 1 }
        return Double(x.intersection(y).count) / Double(x.union(y).count)
    }

    /// Zahlen und Tagesangaben eines Satzes: Unterscheiden sie sich, ist es nicht dasselbe („morgen“ ≠ „übermorgen“, 14 ≠ 15 Uhr)
    static func anchors(_ s: String) -> Set<String> {
        Set(tokens(s).compactMap { t -> String? in
            if t.first?.isNumber == true { return t.trimmingCharacters(in: CharacterSet(charactersIn: ".")) }
            if relativeDays.contains(t) || weekdays.contains(t) || months.contains(t) || numberWords[t] != nil { return t }
            return nil
        })
    }

    /// Steht `part` wörtlich (bis auf Groß-/Kleinschreibung und Leerzeichen) in `text`? Für „Mitschrift nicht speichern“.
    static func isVerbatim(_ part: String, in text: String) -> Bool {
        let p = normalizedKey(part)
        guard p.count >= 8 else { return false }
        return normalizedKey(text).contains(p)
    }

    /// Titel für eine Sprachnotiz, wenn die Erkennung nichts gefunden hat: „äh, also Oma Geschenk besorgen.“ → „Oma Geschenk besorgen“
    static func noteTitle(from text: String, maxLength: Int = 80) -> String? {
        var words = text.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init)
        let lead: Set<String> = ["äh", "ähm", "ähh", "öh", "hm", "also", "okay", "ok", "so", "ja", "und", "bitte", "erinna", "hey", "hallo"]
        while let f = words.first, lead.contains(f.lowercased().trimmingCharacters(in: .punctuationCharacters)) { words.removeFirst() }
        words.removeAll { fillers.contains($0.lowercased().trimmingCharacters(in: .punctuationCharacters)) }
        var t = words.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        while let l = t.last, ".,;:!-– ".contains(l) { t.removeLast() }
        while let f = t.first, ",;:-– ".contains(f) { t.removeFirst() }
        guard t.count >= 3, t.contains(where: { $0.isLetter }) else { return nil }
        if t.count > maxLength {
            let cut = t.prefix(maxLength)
            t = (cut.lastIndex(of: " ").map { String(cut[..<$0]) } ?? String(cut)) + " …"
        }
        return t.prefix(1).uppercased() + t.dropFirst()
    }

    /// Für die Anzeige „Zuletzt gehört“: nur das Ende, höchstens `max` Zeichen, an einer Wortgrenze
    static func tail(_ text: String, max: Int = 140) -> String {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count > max else { return t }
        let cut = t.suffix(max)
        if let sp = cut.firstIndex(of: " ") { return "… " + cut[cut.index(after: sp)...] }
        return "… " + cut
    }
}

// MARK: - Dubletten

/// Merkt sich (nur im Arbeitsspeicher) die zuletzt ausgewerteten Sätze, damit Wiederholungen nicht doppelt ausgewertet werden.
struct ListeningDeduper {
    var window: TimeInterval = 2 * 3600
    var limit = 300
    private(set) var recent: [(key: String, anchors: Set<String>, at: Date)] = []

    func isNew(_ sentence: String, now: Date = Date()) -> Bool {
        let key = ListeningText.normalizedKey(sentence)
        guard !key.isEmpty else { return false }
        let anchors = ListeningText.anchors(sentence)
        let words = key.split(separator: " ").count
        for r in recent where now.timeIntervalSince(r.at) < window {
            if r.key == key { return false }
            // fast gleich (z. B. „morgen früh“ statt „morgen“), aber nur bei gleichen Zahlen und Tagen
            if words >= 4 && r.anchors == anchors && ListeningText.similarity(r.key, key) >= 0.8 { return false }
        }
        return true
    }

    mutating func remember(_ sentence: String, now: Date = Date()) {
        recent.removeAll { now.timeIntervalSince($0.at) >= window }
        recent.append((ListeningText.normalizedKey(sentence), ListeningText.anchors(sentence), now))
        if recent.count > limit { recent.removeFirst(recent.count - limit) }
    }

    mutating func reset() { recent = [] }
}

// MARK: - Häppchen

/// Sammelt fertig erkannte Sprach-Abschnitte, bis eine Sprechpause kommt oder das Häppchen zu alt/zu lang wird.
struct ListeningBuffer {
    var maxAge: TimeInterval = 90
    var maxChars = 1800
    private(set) var parts: [String] = []
    private(set) var firstAt: Date?

    var isEmpty: Bool { parts.isEmpty }
    var charCount: Int { parts.reduce(0) { $0 + $1.count } }

    mutating func append(_ text: String, at date: Date = Date()) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        if parts.isEmpty { firstAt = date }
        parts.append(t)
    }

    func shouldFlush(now: Date) -> Bool {
        guard let f = firstAt, !parts.isEmpty else { return false }
        return now.timeIntervalSince(f) >= maxAge || charCount >= maxChars
    }

    /// Gibt das Häppchen zurück (Abschnitte als eigene Zeilen) und leert den Puffer
    mutating func take() -> String {
        defer { parts = []; firstAt = nil }
        return parts.joined(separator: "\n")
    }
}

// MARK: - Takt der Spracherkennung

/// Entscheidet, wann ein Erkennungs-Abschnitt endet: nach einer Sprechpause (Text ändert sich ≥ 4 s nicht)
/// oder spätestens nach ~50 s (Grenze der Spracherkennung, danach nahtlos neu starten).
struct ListeningSegmentClock {
    enum Decision: Equatable { case keep, endForPause, restartForLength }

    var pause: TimeInterval = 4
    var maxLength: TimeInterval = 50
    private(set) var startedAt: Date
    private(set) var lastChange: Date
    private(set) var text = ""

    init(now: Date = Date(), pause: TimeInterval = 4, maxLength: TimeInterval = 50) {
        startedAt = now
        lastChange = now
        self.pause = pause
        self.maxLength = maxLength
    }

    mutating func update(_ newText: String, at date: Date = Date()) {
        let t = newText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t != text else { return }
        text = t
        lastChange = date
    }

    mutating func reset(at date: Date = Date()) {
        startedAt = date
        lastChange = date
        text = ""
    }

    func decision(now: Date) -> Decision {
        if !text.isEmpty && now.timeIntervalSince(lastChange) >= pause { return .endForPause }
        if now.timeIntervalSince(startedAt) >= maxLength { return .restartForLength }
        return .keep
    }
}
