import Foundation

/// Verschiebungen und Absagen ganz von selbst: Schreibt die Praxis „Ihr Termin wird auf Donnerstag 11 Uhr verschoben“
/// oder der Trainer „Training heute fällt aus“, passt Erinna den vorhandenen Eintrag an, statt einen zweiten anzulegen.
///
/// Die Erkennung (Claude, Apple Intelligence oder die Regeln) liefert `action` „änderung“ oder „absage“ und mit `ref`
/// den gemeinten Termin: bei der KI die Kennung aus der Liste der offenen Termine („E2“), bei den Regeln ein Stichwort
/// („Training“). Zugeordnet wird nur, wenn es eindeutig ist. Passt keiner, legt Erinna eine Verschiebung mit Tag als
/// neuen Eintrag an (der neue Termin stimmt ja) und meldet bei einer Absage, dass es nichts abzusagen gibt. Passen zwei
/// fast gleich gut, ändert sie nichts und fragt nach („nicht sicher“). Erinna lernt daraus nichts, es war ja richtig
/// erkannt. Alles hier ist ohne iPhone testbar (tests/aenderungen, tests/gegenproben).
enum ChangeMatcher {
    /// Ein offener Eintrag mit Kennung für die KI
    struct Known: Equatable {
        let code: String
        let item: Item
    }

    /// Was eine Nachricht an einem Eintrag geändert hat (für die Mitteilung, „Hinzufügen“ und „Rückgängig“)
    struct Record: Equatable, Identifiable {
        enum Kind: String { case moved, cancelled }
        var kind: Kind
        var itemId: UUID
        var title: String
        var category: Category
        var before: Snapshot
        var after: Snapshot
        /// Neu angelegte Einzeltermine einer Serie: die Male vor dem gemeinten, die bleiben, wie sie sind („nächste Woche
        /// kein Training“ lässt das Training diese Woche stehen), und bei einer nur dieses Mal verschobenen Serie die neuen
        /// Einzeltermine (`singles`)
        var added: [UUID] = []
        /// Die nur dieses Mal verschobenen Male einer Serie: vorher (das Mal) und der neue Einzeltermin, wie er angelegt wurde
        var moves: [Move] = []
        /// Die neuen Einzeltermine dazu (Teil von `added`, gleiche Reihenfolge wie `moves`)
        var singles: [UUID] = []
        /// Das verschobene (bzw. bei einer Absage das erste abgesagte) Mal einer Serie, wenn es nicht das nächste ist
        /// (sonst nil, dann gilt `before.date`)
        var occurrence: String?
        /// Eine Serie dauerhaft geändert („ab jetzt donnerstags“)
        var permanent = false
        /// Die abgesagten Male (Tage), früheste zuerst. Eine Nachricht kann mehrere Male einer Serie absagen („diese und
        /// nächste Woche kein Training“) oder ein Mal absagen und ein anderes verschieben.
        var cancelled: [String] = []
        /// Was die Änderung an die Notizen des Eintrags angehängt hat („Verschoben, vorher: …“), für „Rückgängig“
        var note = ""

        var id: UUID { itemId }
        /// Der (zuletzt) neue Einzeltermin einer nur dieses Mal verschobenen Serie
        var singleId: UUID? { singles.last }
        /// Wie er angelegt wurde
        var single: Snapshot? { moves.last?.to }
        /// Was beim Antippen aufgeht: der Termin mit der neuen Zeit (bei einer nur dieses Mal verschobenen Serie der
        /// Einzeltermin, bei einer dauerhaft geänderten die Serie)
        var shownId: UUID { permanent ? itemId : (singleId ?? itemId) }

        /// Ein nur dieses Mal verschobenes Mal einer Serie
        struct Move: Equatable {
            var from: Snapshot
            var to: Snapshot
        }
        /// So stand das gemeinte Mal vorher da
        var old: Snapshot {
            var s = before
            if let o = occurrence { s.date = o }
            return s
        }
    }

    /// Tag, Uhrzeit und Zustand eines Eintrags vor bzw. nach der Änderung
    struct Snapshot: Equatable {
        var date: String?
        var time: String?
        var endTime: String?
        var dateKind: String
        var status: ItemStatus
        var snoozedUntil: String?

        init(_ i: Item) {
            date = i.date; time = i.time; endTime = i.endTime; dateKind = i.dateKind; status = i.status; snoozedUntil = i.snoozedUntil
        }

        init(date: String?, time: String?, endTime: String?, dateKind: String, status: ItemStatus, snoozedUntil: String?) {
            self.date = date; self.time = time; self.endTime = endTime; self.dateKind = dateKind; self.status = status
            self.snoozedUntil = snoozedUntil
        }

        /// Steht der Eintrag noch so da (Tag, Uhrzeit, Ende, Zustand)?
        func matches(_ i: Item) -> Bool {
            i.date == date && i.time == time && i.endTime == endTime && i.status == status
        }

        func restore(into i: inout Item) {
            i.date = date; i.time = time; i.endTime = endTime; i.dateKind = dateKind; i.status = status; i.snoozedUntil = snoozedUntil
        }

        /// Für die Mitteilung (userInfo): nur kurze Texte, "" = keine Angabe
        var plist: [String: String] {
            ["date": date ?? "", "time": time ?? "", "endTime": endTime ?? "", "dateKind": dateKind, "status": status.rawValue,
             "snoozedUntil": snoozedUntil ?? ""]
        }

        init?(plist: Any?) {
            guard let p = plist as? [String: Any], let status = ItemStatus(rawValue: p["status"] as? String ?? "") else { return nil }
            func opt(_ k: String) -> String? {
                let v = p[k] as? String ?? ""
                return v.isEmpty ? nil : v
            }
            self.init(date: opt("date"), time: opt("time"), endTime: opt("endTime"), dateKind: opt("dateKind") ?? "none",
                      status: status, snoozedUntil: opt("snoozedUntil"))
        }
    }

    /// So viele offene Termine sieht die KI höchstens (nur die, die zur Nachricht passen, siehe `relevant`)
    static let maxKnown = 12
    /// Höchstens so viele Male einer Serie vor dem gemeinten bleiben als Einzeltermine stehen (bei „jede Woche“ ein
    /// Vierteljahr). Liegt das gemeinte Mal weiter weg, ändert Erinna die Serie nicht.
    static let maxKept = 12
    /// Eine Absage ohne Tag („Training fällt aus“) meint das nächste Mal, wenn das höchstens so viele Tage entfernt ist.
    /// Weniger als eine Woche: Sonst träfe dieselbe Nachricht, noch einmal ausgewertet, das Training der Woche danach.
    static let undatedCancelDays = 6
    /// Bis so weit (Male einer Serie) sucht Erinna das gemeinte Mal. Liegt es hinter `maxKept`, ändert sie nichts von
    /// selbst und fragt nach („nicht sicher“), statt einen zweiten Termin anzulegen oder „nichts gefunden“ zu melden.
    static let farLimit = 60

    // MARK: Art

    /// "änderung" | "absage" | nil (neu). Claude antwortet mit „verschoben“/„abgesagt“, das kleine Modell auf dem iPhone
    /// schreibt es manchmal anders.
    static func normalizedAction(_ raw: String?) -> String? {
        guard let a = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !a.isEmpty else { return nil }
        if ["änderung", "aenderung", "anderung", "änderungen", "change", "changed", "moved", "verschoben", "verschiebung",
            "update", "geändert", "geaendert"].contains(a) {
            return "änderung"
        }
        if ["absage", "abgesagt", "cancel", "cancelled", "canceled", "cancellation", "fällt aus", "faellt aus", "storniert",
            "entfällt", "ausfall"].contains(a) {
            return "absage"
        }
        return nil
    }

    static func isChange(_ f: Found) -> Bool { f.action == "änderung" }
    static func isCancel(_ f: Found) -> Bool { f.action == "absage" }
    static func isAction(_ f: Found) -> Bool { isChange(f) || isCancel(f) }

    /// Kennung aus der Liste („E2“; auch „e2“, „E 2“ oder nur „2“ vom kleinen Modell) oder nil (Stichwort bzw. nichts)
    static func code(_ ref: String?) -> String? {
        guard let r = ref?.trimmingCharacters(in: .whitespacesAndNewlines),
              r.range(of: #"^[Ee]?\s?\d{1,2}$"#, options: .regularExpression) != nil,
              let n = Int(r.filter(\.isNumber)), n >= 1 else { return nil }
        return "E\(n)"
    }

    /// Klingt die Nachricht nach einer Verschiebung oder Absage? Nur dann bekommt die KI die Liste der offenen Termine,
    /// sonst könnte sie einen zweiten, neuen Termin (z. B. Zahnarzt-Kontrolle in drei Monaten) für eine Verschiebung halten.
    static func mayChange(_ text: String) -> Bool {
        let pattern = #"(?i)(verschieb|verschob|verleg|umgebucht|umbuch|vorgezogen|vorverleg|abgesagt|absag|sag(?:e|en|t|st)?\b.{0,60}\bab\b|f(?:ä|ae)llt|ausf(?:ä|ae)ll|entf(?:ä|ae)llt|nicht statt|storn|annull|gecancel|cancel|neuer termin|neue uhrzeit|neues datum|\bjetzt\b|\bnun\b|\bdoch\b|\bstatt\b|\berst um\b|sp(?:ä|ae)ter|fr(?:ü|ue)her|verl(?:ä|ae)nger|(?:kann|klappt|geht) (?:(?:leider|doch|heute|morgen|da|dann|wohl|eher|ich|es) ){0,3}nicht\b|\bkein(?:e|en)?\s+(?:training|termin|treffen|unterricht|schule|kurs|probe|meeting|sitzung))"#
        return text.range(of: pattern, options: .regularExpression) != nil
    }

    // MARK: Offene Termine

    /// Offene Einträge mit Datum ab heute, die eine Nachricht ändern oder absagen könnte: zuerst die vom selben Absender,
    /// dann die nächsten, höchstens `limit`. Die Kennungen (E1, E2 …) gehen mit der Nachricht an die KI (nur die
    /// passenden, siehe `relevant`).
    static func known(items: [Item], sender: String, today: String, limit: Int = 40) -> [Known] {
        let s = FeedbackMemory.normalize(sender)
        let pool = items.filter { i in
            // Geburtstage und Jahrestage verschiebt keine Nachricht („Geburtstagsfeier verschoben“ ist die Feier, die bleibt
            // verschiebbar)
            guard i.status == .open, i.type != .goal, i.recurrence != "yearly", let d = i.date else { return false }
            if i.category == .geburtstag && GiftPlanner.giftTitle(from: i.title) != nil { return false }
            return d >= today && Day.between(today, d) <= 400
        }
        func mine(_ i: Item) -> Bool { !s.isEmpty && FeedbackMemory.normalize(i.sender) == s }
        let sorted = pool.sorted { a, b in
            if mine(a) != mine(b) { return mine(a) }
            if a.date! != b.date! { return a.date! < b.date! }
            if (a.time ?? "") != (b.time ?? "") { return (a.time ?? "") < (b.time ?? "") }
            return a.id.uuidString < b.id.uuidString
        }
        return sorted.prefix(max(0, limit)).enumerated().map { Known(code: "E\($0.offset + 1)", item: $0.element) }
    }

    /// Nur die offenen Termine, die zur Nachricht passen können: vom selben Absender, mit einem Wort aus dem Titel in der
    /// Nachricht oder an einem Tag, den die Nachricht nennt („heute“, „Mittwoch“, „23.12.“). Höchstens `maxKnown`, die
    /// Kennungen bleiben. So sieht die KI (bei Claude: Anthropic) nicht die Namen aller anstehenden Termine.
    static func relevant(_ known: [Known], text: String, sender: String, today: String = Day.today()) -> [Known] {
        let s = FeedbackMemory.normalize(sender)
        let said = words(text)
        let days = mentionedDays(text, today: today)
        let out = known.filter { k in
            let i = k.item
            if !s.isEmpty && FeedbackMemory.normalize(i.sender) == s { return true }
            if !days.isEmpty, i.date != nil, !days.isDisjoint(with: occurrences(i, count: 8)) { return true }
            let t = words(i.title)
            return t.contains { tw in said.contains { wordMatch($0, tw, loose: true) } }
        }
        return Array(out.prefix(maxKnown))
    }

    /// Tage, die ein Text nennt: „heute“, „morgen“, „übermorgen“, Wochentage (die nächsten zwei), „23.12.“, „23. Dezember“
    static func mentionedDays(_ text: String, today: String) -> Set<String> {
        let t = fold(text)
        var out = Set(quotedDates(text, near: today))
        func has(_ p: String) -> Bool { t.range(of: p, options: .regularExpression) != nil }
        if has(#"\bheute\b"#) { out.insert(today) }
        if has(#"(?<!heute )\bmorgen\b"#) { out.insert(Day.add(today, 1)) }
        if has(#"\bubermorgen\b"#) { out.insert(Day.add(today, 2)) }
        for (n, day) in Day.weekdays.enumerated() where has("\\b" + fold(day) + "s?\\b") {
            let ahead = (n - Day.weekdayIndex(today) + 7) % 7
            out.insert(Day.add(today, ahead))
            out.insert(Day.add(today, ahead + 7))
        }
        return out
    }

    /// Ausdrücklich genannte Tage („23.12.“, „23.12.2026“, „23. Dezember“) als YYYY-MM-DD. Ohne Jahr das Jahr, in dem der
    /// Tag am nächsten bei `near` liegt (im Dezember ist „5.1.“ der Januar danach).
    static func quotedDates(_ text: String, near: String) -> [String] {
        let months = ["januar", "februar", "marz", "april", "mai", "juni", "juli", "august", "september", "oktober", "november", "dezember"]
        let t = fold(text)
        let pattern = #"(?<![\d.])(\d{1,2})\.\s?(?:(\d{1,2})\.(\d{4}|\d{2}(?![\d:]))?|(januar|februar|marz|april|mai|juni|juli|august|september|oktober|november|dezember)(?:\s(\d{4}))?)"#
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = t as NSString
        let y0 = Int(near.prefix(4)) ?? 2026
        var out: [String] = []
        for m in re.matches(in: t, range: NSRange(location: 0, length: ns.length)) {
            func group(_ k: Int) -> String? {
                let r = m.range(at: k)
                return r.location == NSNotFound ? nil : ns.substring(with: r)
            }
            guard let d = group(1).flatMap({ Int($0) }) else { continue }
            let month = group(2).flatMap { Int($0) } ?? group(4).flatMap { months.firstIndex(of: $0) }.map { $0 + 1 }
            guard let mo = month, (1...12).contains(mo), (1...31).contains(d) else { continue }
            var year = (group(3) ?? group(5)).flatMap { Int($0) }
            if let y = year, y < 100 { year = 2000 + y }
            let candidates = year.map { [$0] } ?? [y0 - 1, y0, y0 + 1]
            let iso = candidates.map { String(format: "%04d-%02d-%02d", $0, mo, d) }.filter { Day.clampedISO($0) == $0 }
            if let best = iso.min(by: { abs(Day.between(near, $0)) < abs(Day.between(near, $1)) }) { out.append(best) }
        }
        return out
    }

    /// Zeile für die KI: „E1: Zahnarzt Dr. Weber – Di 16.12.2026, 10:00 (jede Woche)“. Keine Nachrichtentexte.
    static func line(_ k: Known) -> String {
        let i = k.item
        var s = "\(k.code): \(i.title.replacingOccurrences(of: "\n", with: " ").prefix(60))"
        if let d = i.date {
            s += " – \(Day.weekdays[Day.weekdayIndex(d)].prefix(2)) \(d.suffix(2)).\(d.dropFirst(5).prefix(2)).\(d.prefix(4))"
        }
        if let t = i.time { s += ", \(t)" }
        switch i.recurrence {
        case "weekly": s += " (jede Woche)"
        case "monthly": s += " (jeden Monat)"
        case "yearly": s += " (jedes Jahr)"
        default: break
        }
        return s
    }

    // MARK: Wörter vergleichen

    /// Kleinschreibung, Umlaute und ß vereinheitlicht („Fußball“ = „fussball“, „fällt“ = „faellt“). Nur zum Vergleichen.
    static func fold(_ s: String) -> String {
        var t = s.lowercased()
        for (a, b) in [("ä", "a"), ("ae", "a"), ("ö", "o"), ("oe", "o"), ("ü", "u"), ("ue", "u"), ("ß", "ss")] {
            t = t.replacingOccurrences(of: a, with: b)
        }
        return t
    }

    /// Wörter, die zu jedem Termin passen oder nur drumherum stehen: Sie allein ordnen nichts zu
    private static let filler: Set<String> = Set([
        "termin", "termine", "terminen", "treffen", "treff", "meeting", "verabredung", "sache", "event", "plan", "info", "update",
        "absage", "abgesagt", "verschiebung", "verschoben", "änderung", "geändert", "neu", "neuer", "neue", "neues", "neuen",
        "fällt", "fallen", "aus", "entfällt", "statt", "findet", "nicht", "kein", "keine", "jetzt", "erst", "doch", "nun", "ab",
        "heute", "morgen", "übermorgen", "abend", "früh", "später", "nächste", "nächsten", "woche", "uhr", "um",
        "am", "im", "in", "an", "auf", "bei", "beim", "mit", "von", "vom", "zum", "zur", "für", "fürs", "und", "oder", "zu",
        "der", "die", "das", "den", "dem", "des", "ein", "eine", "einen", "einem", "es", "ihr", "ihre", "dein", "deine",
        "unser", "unsere", "euer", "eure", "mein", "meine", "sein", "seine",
        "montag", "dienstag", "mittwoch", "donnerstag", "freitag", "samstag", "sonntag",
    ].map(fold))

    /// Die Wörter, auf die es ankommt („Termin beim Zahnarzt“ → ["zahnarzt"])
    static func words(_ s: String) -> [String] {
        Planner.norm(fold(s)).filter { $0.count >= 2 && !$0.allSatisfy(\.isNumber) && !filler.contains($0) }
    }

    /// Nur Allerweltswörter („Termin“, „Das Treffen“): ordnet allein nichts zu
    static func isGeneric(_ s: String) -> Bool { words(s).isEmpty }

    /// Passt das Wort `r` aus der Nachricht zum Wort `t` aus dem Eintrag? Gleich, gebeugt („Trainings“), der Eintrag
    /// genauer („Training“ → „Fußballtraining“, „Zahnarzt“ → „Zahnarzttermin“) oder die Nachricht nur um ein
    /// Allerweltswort länger („Zahnarzttermin“ → „Zahnarzt“). Genauer in der Nachricht („Elterngespräch“ → „Gespräch mit
    /// dem Chef“) passt nur `loose`, also wenn schon der Tag einer Absage stimmt („Fußballtraining heute“ → „Training“).
    static func wordMatch(_ r: String, _ t: String, loose: Bool) -> Bool {
        if r == t { return true }
        if r.count >= 4 && t.hasSuffix(r) { return true }
        if r.count >= 5 && t.hasPrefix(r) { return true }
        if t.count >= 4 && r.hasPrefix(t) {
            let rest = String(r.dropFirst(t.count))
            if rest.count <= 2 || filler.contains(rest) { return true }
        }
        if loose && t.count >= 5 && r.hasSuffix(t) { return true }
        return false
    }

    /// Anteil der Wörter aus `ref`, die im Titel `title` vorkommen (0…1). 0, wenn `ref` nur Allerweltswörter hat.
    static func titleScore(_ ref: String, _ title: String, loose: Bool = false) -> Double {
        let r = words(ref), t = words(title)
        guard !r.isEmpty, !t.isEmpty else { return 0 }
        let hit = r.filter { w in t.contains { wordMatch(w, $0, loose: loose) } }.count
        return Double(hit) / Double(r.count)
    }

    // MARK: Zuordnen

    /// Welcher Eintrag gemeint ist: genau einer, keiner, oder nicht sicher (zwei passen fast gleich gut oder das gemeinte
    /// Mal einer Serie liegt sehr weit weg). Bei „nicht sicher“ ändert Erinna nichts und fragt nach.
    enum Match: Equatable {
        case found(Item)
        case none
        case unsure

        var item: Item? {
            if case .found(let i) = self { return i }
            return nil
        }
    }

    private enum Fit { case yes, no, tooFar }

    /// Passt die Verschiebung bzw. Absage zu einem Mal dieses Eintrags? Absage: an genau dem Tag (ggf. zur genannten
    /// Uhrzeit), ohne Tag das nächste Mal, wenn das bald ist. Verschiebung: wenn das gemeinte Mal nicht zu weit weg ist.
    private static func fit(_ f: Found, _ i: Item, today: String) -> Fit {
        guard let d = i.date, occurrence(for: f, in: i, count: farLimit) != nil else { return .no }
        if isCancel(f) {
            if f.date != nil {
                if let ft = f.time, let it = i.time, ft != it { return .no }
            } else if Day.between(today, d) > undatedCancelDays {
                return .no
            }
        }
        return occurrence(for: f, in: i) == nil ? .tooFar : .yes
    }

    /// Nennt die Erkennung einen bisherigen Tag (`old_date`), der kein Mal dieses Eintrags ist? Dann meint sie ihn nicht.
    static func contradicts(_ f: Found, _ i: Item) -> Bool {
        guard isChange(f), let od = f.old_date, i.date != nil else { return false }
        return !occurrences(i, count: farLimit).contains(od)
    }

    /// Der gemeinte Eintrag (siehe `Match`)
    static func target(for f: Found, known: [Known], sender: String, today: String) -> Match {
        guard isAction(f) else { return .none }
        if isChange(f) && f.date == nil && f.time == nil { return .none }   // nichts Neues angegeben
        // 1. Kennung aus der Liste (KI)
        if let c = code(f.ref) {
            guard let k = known.first(where: { $0.code == c }), !contradicts(f, k.item) else { return .none }
            switch fit(f, k.item, today: today) {
            case .yes: return .found(k.item)
            case .tooFar: return .unsure
            case .no: return .none
            }
        }
        // 2. Stichwort, Absender, Uhrzeit und bisheriger Tag
        let s = FeedbackMemory.normalize(sender)
        let refs = [f.ref, f.title].compactMap { $0 }.filter { !isGeneric($0) }
        // Bei einer Absage mit Tag stimmt der Tag schon: dann darf die Nachricht genauer sein als der Eintrag
        let loose = isCancel(f) && f.date != nil
        var scored: [(item: Item, score: Double)] = []
        var far = false
        for k in known {
            let i = k.item
            // Steht schon so da, wie die Verschiebung es will: Das ist der neue Termin (die KI liefert ihn oft zusätzlich
            // als neuen Eintrag), nicht der verschobene
            if isChange(f), i.date != nil, f.date ?? i.date == i.date, f.time == nil || f.time == i.time { continue }
            // Der bisherige Tag laut Erkennung liegt zurück („das Training von gestern holen wir Freitag nach“) oder ist kein
            // Tag dieser Serie: Dann ist nicht dieses Mal gemeint, sondern ein neuer Termin. Bei einem einzelnen Termin mit
            // passendem Titel und anderem Tag irrt eher die Erkennung (oder der Eintrag): Der ist wohl doch gemeint.
            if contradicts(f, i), let od = f.old_date, od < today || i.recurrence != "none" { continue }
            let sameSender = !s.isEmpty && FeedbackMemory.normalize(i.sender) == s
            let ts = refs.map { titleScore($0, i.title, loose: loose) }.max() ?? 0
            let timeHit = isCancel(f) && f.time != nil && f.time == i.time
            // Der bisherige Tag laut Erkennung ist ein Mal dieses Eintrags
            let dayHit = isChange(f) && f.old_date.map { occurrences(i, count: maxKept + 1).contains($0) } == true
            // „Der Termin heute um 15 Uhr fällt aus“: Tag und Uhrzeit genügen, wenn kein Stichwort dasteht; ebenso der
            // bisherige Tag einer Verschiebung („Der Termin am 16.12. wird auf den 18.12. verlegt“)
            let eligible = ts >= 0.5 || (sameSender && refs.isEmpty) || (loose && timeHit && refs.isEmpty) || (dayHit && refs.isEmpty)
            guard eligible else { continue }
            switch fit(f, i, today: today) {
            case .no: continue
            case .tooFar: far = true; continue
            case .yes: break
            }
            scored.append((i, ts + (sameSender ? 1 : 0) + (timeHit ? 0.25 : 0) + (dayHit ? 0.5 : 0)))
        }
        scored.sort { $0.score > $1.score }
        guard let best = scored.first else { return far ? .unsure : .none }
        // zwei fast gleich gute Kandidaten: lieber nichts ändern und nachfragen
        if scored.count > 1 && scored[1].score > best.score - 0.2 { return .unsure }
        return .found(best.item)
    }

    /// Für die KI auf dem iPhone: Passt der Eintrag hinter der Kennung überhaupt zur Nachricht (Titel, Absender, bei
    /// einer Absage der genannte Tag, bei einer Verschiebung der bisherige Tag)? Das kleine Modell greift sonst gern
    /// einfach zu „E1“. Ein bisheriger Tag, der kein Mal des Eintrags ist, spricht dagegen.
    static func plausible(_ f: Found, _ i: Item, sender: String) -> Bool {
        if contradicts(f, i) { return false }
        if isCancel(f), let d = f.date, d == i.date || occurrences(i, count: maxKept + 1).contains(d) { return true }
        if isChange(f), f.old_date != nil { return true }   // bisheriger Tag ist ein Mal des Eintrags (sonst oben false)
        let s = FeedbackMemory.normalize(sender)
        if !s.isEmpty && FeedbackMemory.normalize(i.sender) == s { return true }
        return !isGeneric(f.title) && titleScore(f.title, i.title) >= 0.5
    }

    /// Nach der Erkennung: Art vereinheitlichen; eine Kennung, die nicht in der gezeigten Liste steht (oder bei der KI auf
    /// dem iPhone nicht passt), fällt weg, dann sucht Erinna nach dem Titel.
    static func checked(_ items: [Found], shown: [Known], sender: String, strict: Bool) -> [Found] {
        items.map { f in
            var g = f
            g.action = normalizedAction(f.action)
            guard let c = code(f.ref) else { return g }
            if let k = shown.first(where: { $0.code == c }), !strict || plausible(g, k.item, sender: sender) {
                g.ref = c
            } else {
                g.ref = nil
            }
            return g
        }
    }

    /// Ein Schritt an einem Eintrag: die Verschiebung bzw. Absage und das gemeinte Mal (Tag)
    struct Step {
        var found: Found
        var at: String?
    }

    /// Was `resolve` zugeordnet hat
    struct Resolution {
        /// Je Eintrag die Schritte, frühestes Mal zuerst
        var pairs: [(id: UUID, steps: [Step])] = []
        /// Zu keinem Eintrag passend
        var rest: [Found] = []
        /// Nicht sicher, welcher Eintrag gemeint ist: nichts ändern, nachfragen
        var unsure: [Found] = []
    }

    /// Welche Verschiebung bzw. Absage welchen Eintrag meint. Je Mal eines Eintrags gilt eine: Eine Verschiebung schlägt
    /// eine Absage („fällt am Montag aus, neuer Termin Mittwoch 10 Uhr“), von zwei Verschiebungen gilt die letzte.
    /// Verschiedene Male einer Serie gehen alle („diese und nächste Woche kein Training“).
    static func resolve(_ actions: [Found], shown: [Known], items: [Item], sender: String, today: String) -> Resolution {
        var res = Resolution()
        var order: [UUID] = []
        var chosen: [UUID: [Step]] = [:]
        let byId = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        // Kennungen der KI: die Einträge, die sie gesehen hat, so wie sie jetzt dastehen
        let current: [Known] = shown.compactMap { k in
            guard let i = byId[k.item.id], i.status == .open else { return nil }
            return Known(code: k.code, item: i)
        }
        // Stichwort: alle offenen Termine (nicht nur die, die die KI gesehen hat)
        let pool = known(items: items, sender: sender, today: today, limit: Int.max)
        for f in actions where isAction(f) {
            var m: Match
            if code(f.ref) != nil {
                m = target(for: f, known: current, sender: sender, today: today)
                if m.item == nil {
                    var g = f
                    g.ref = nil
                    let byTitle = target(for: g, known: pool, sender: sender, today: today)
                    if byTitle != .none { m = byTitle }
                }
            } else {
                m = target(for: f, known: pool, sender: sender, today: today)
            }
            switch m {
            case .none: res.rest.append(f)
            case .unsure: res.unsure.append(f)
            case .found(let item):
                let at = occurrence(for: f, in: item)
                var steps = chosen[item.id] ?? []
                if steps.isEmpty { order.append(item.id) }
                if let k = steps.firstIndex(where: { $0.at == at }) {
                    if isChange(f) { steps[k] = Step(found: f, at: at) }
                } else {
                    steps.append(Step(found: f, at: at))
                }
                chosen[item.id] = steps
            }
        }
        res.pairs = order.map { id in (id, (chosen[id] ?? []).sorted { ($0.at ?? "") < ($1.at ?? "") }) }
        return res
    }

    // MARK: Serien

    /// Die Male einer Serie ab ihrem jetzigen Tag (dieser zuerst), höchstens `count`. Ohne Serie nur ihr Tag.
    static func occurrences(_ item: Item, count: Int) -> [String] {
        guard let first = item.date else { return [] }
        guard item.recurrence != "none" else { return [first] }
        var out = [first]
        var one = [item]
        var d = first
        while out.count < count {
            guard Planner.rollRecurring(&one, ref: Day.add(d, 1)), let n = one[0].date, n > d else { break }
            d = n
            out.append(n)
        }
        return out
    }

    /// Montag der Woche (zum Vergleichen, ob zwei Tage in derselben Woche liegen)
    static func monday(_ d: String) -> String { Day.add(d, -((Day.weekdayIndex(d) + 6) % 7)) }

    /// Welches Mal eines Eintrags gemeint ist (Tag) oder nil, wenn keins passt oder es zu weit weg ist (mehr als `count`
    /// Male). Ohne Serie ist das sein Tag. Absage: der genannte Tag (ein Mal der Serie), ohne Tag das nächste Mal.
    /// Verschiebung: der bisherige Tag, wenn die Erkennung ihn kennt (`old_date`) oder er in der Nachricht steht („Das
    /// Training am 23.12. …“), bei „nächste Woche …“ oder einer dauerhaften Änderung das Mal in der Woche des neuen Tags,
    /// sonst das nächste Mal.
    static func occurrence(for f: Found, in item: Item, count: Int = maxKept + 1) -> String? {
        guard let d = item.date else { return nil }
        let occ = occurrences(item, count: count)
        if isCancel(f) {
            guard let fd = f.date else { return d }
            return occ.contains(fd) ? fd : nil
        }
        guard isChange(f) else { return nil }
        guard item.recurrence != "none" else { return d }
        if let od = f.old_date, occ.contains(od) { return od }
        let text = [f.quote, f.details].compactMap { $0 }.joined(separator: " ")
        // Die Regeln kennen keinen bisherigen Tag: ein in der Nachricht genannter Tag, der ein Mal der Serie ist (nicht
        // der neue)
        if f.old_date == nil, let od = quotedDates(text, near: d).first(where: { $0 != f.date && occ.contains($0) }) { return od }
        // Dauerhaft, ohne neuen Tag („ab dem 7. Januar um 7:30“): ab dem ersten Mal an oder nach dem genannten Tag
        // (nil, wenn das zu weit weg ist; dann fragt Erinna lieber nach, statt schon ab jetzt zu ändern)
        if f.date == nil, isPermanent(f), let start = quotedDates(text, near: d).filter({ $0 > d }).min() {
            return occ.first { $0 >= start }
        }
        guard let nd = f.date, nd != d else { return d }
        let laterWeek = text.range(of: #"(?i)\b((über|ueber)?(nächste|naechste|kommende)[nrm]? woche|in (zwei|drei|2|3) wochen)\b"#,
                                   options: .regularExpression) != nil
        guard laterWeek || isPermanent(f) else { return d }
        if let same = occ.first(where: { monday($0) == monday(nd) }) { return same }
        // keins in der Woche (z. B. jeden Monat): das nächstgelegene, aber nicht weiter weg als die Liste reicht
        guard let last = occ.last, nd <= Day.add(last, 7) else { return nil }
        return occ.min { abs(Day.between($0, nd)) < abs(Day.between($1, nd)) }
    }

    // MARK: Übernehmen

    /// Wörter, an denen man eine dauerhafte Änderung einer Serie erkennt („Training ab jetzt um 19:30“, „ab Januar
    /// mittwochs“). Nicht „wie immer“.
    static func isPermanent(_ f: Found) -> Bool {
        let text = [f.quote, f.details].compactMap { $0 }.joined(separator: " ")
        let days = "montag|dienstag|mittwoch|donnerstag|freitag|samstag|sonntag"
        // „nur dieses Mal“: auch „Ab Montag bin ich im Urlaub, deshalb Training diese Woche am Donnerstag“
        let thisTime = #"(?i)\b(diesmal|dieses (?:eine )?mal|nur (?:heute|morgen|diese woche|am)|ausnahmsweise|einmalig|(?<!ab )diese woche|(?<!ab )diesen (?:"#
            + days + #"))\b"#
        if text.range(of: thisTime, options: .regularExpression) != nil { return false }
        let months = "januar|februar|märz|maerz|april|mai|juni|juli|august|september|oktober|november|dezember"
        let pattern = #"(?i)\b(ab jetzt|ab sofort|ab heute|ab (?:über|ueber)?morgen|ab nun|von nun an|künftig|kuenftig|zukünftig|zukuenftig|in zukunft|"#
            + #"ab (?:dem |der |den )?(?:(?:über|ueber)?(?:nächste|naechste|kommende)[mnrs]?) (?:woche|monat|mal|training|termin)|ab diese[rn]? woche|"#
            + #"ab (?:dem |den )?\d{1,2}\.\s?(?:\d{1,2}\.|"# + months + #")|ab (?:"# + months + #")|ab (?:"# + days + #")s?|"#
            + #"(?<!wie )immer (?:(?:"# + days + #")s|am|um|erst|schon)|(?:jetzt|nun) (?:(?:"# + days + #")s))(?!\w)"#
        return text.range(of: pattern, options: .regularExpression) != nil
    }

    /// Ein Mal einer Serie als eigener Eintrag (gleicher Titel, gleiche Erinnerungen)
    private static func copy(of item: Item, on date: String) -> Item {
        var c = Item(type: item.type, category: item.category, title: item.title, source: item.source)
        c.details = item.details
        c.date = date
        c.time = item.time
        c.endTime = item.endTime
        c.dateKind = "exact"
        c.priority = item.priority
        c.confidence = item.confidence
        c.quote = item.quote
        c.sources = item.sources
        c.sender = item.sender
        c.messageId = item.messageId
        c.remindMode = item.remindMode
        c.remindDaysBefore = item.remindDaysBefore
        c.remindHours = item.remindHours
        c.createdAt = item.createdAt
        c.updatedAt = item.updatedAt
        return c
    }

    /// Ergebnis von `applied`
    struct Applied {
        /// Der Eintrag danach
        var item: Item
        /// Einer Serie: die Male vor dem gemeinten als Einzeltermine
        var kept: [Item] = []
        /// Einer nur dieses Mal verschobenen Serie: der neue Einzeltermin
        var single: Item?
        /// Das gemeinte Mal (nil: Eintrag ohne Datum bekommt eins)
        var occurrence: String?
        var permanent = false
    }

    /// So sieht der Eintrag danach aus, dazu bei einer Serie ggf. Einzeltermine. nil = nichts zu tun (steht schon so da
    /// oder ergibt keinen Sinn, z. B. eine Verschiebung in die Vergangenheit). `at`: das gemeinte Mal, schon bestimmt
    /// (`resolve`, vor früheren Schritten an derselben Serie); es muss noch ein Mal des Eintrags sein.
    static func applied(_ f: Found, to item: Item, at given: String? = nil, today: String, now: Date = Date()) -> Applied? {
        guard item.status == .open, isAction(f) else { return nil }
        let recurring = item.recurrence != "none" && item.date != nil
        // Das gemeinte Mal (Absage und Serie; eine Verschiebung eines Eintrags ohne Datum gibt ihm eins)
        var o = item.date
        if recurring || isCancel(f) {
            if let g = given {
                guard occurrences(item, count: maxKept + 1).contains(g) else { return nil }
                o = g
            } else {
                guard let x = occurrence(for: f, in: item) else { return nil }
                o = x
            }
        }
        // Die Male einer Serie vor dem gemeinten bleiben, wie sie sind
        func keptCopies(before limit: String?) -> [Item] {
            guard recurring, let limit else { return [] }
            return occurrences(item, count: maxKept + 1).filter { $0 < limit }.map { copy(of: item, on: $0) }
        }
        let kept = keptCopies(before: o)
        if isCancel(f), let o {
            var i = item
            if recurring {
                // nur dieses Mal: aufs Mal danach springen (wie „Fällt aus“)
                var one = [item]
                guard Planner.rollRecurring(&one, ref: Day.add(o, 1)) else { return nil }
                i = one[0]
            } else {
                i.status = .dismissed
            }
            i.snoozedUntil = nil
            i.updatedAt = now
            return Applied(item: i, kept: kept, occurrence: o)
        }
        guard isChange(f) else { return nil }
        let permanent = recurring && isPermanent(f)
        // Ohne neuen Tag gilt das gemeinte Mal („ab dem 7. Januar um 19 Uhr“: ab dann, nicht schon diese Woche)
        let from = o
        guard let newDate = f.date ?? from, newDate >= today else { return nil }
        let newTime = f.time ?? item.time
        if newDate == from && newTime == item.time { return nil }
        // Ende mitschieben, damit die Dauer gleich bleibt (Kino 20–22 Uhr, jetzt 21 Uhr → 21–23 Uhr)
        var newEnd = f.end_time ?? item.endTime
        if f.end_time == nil, let oldEnd = item.endTime {
            if let o = minutes(item.time), let n = minutes(newTime), let e = minutes(oldEnd) {
                let shifted = e + (n - o)
                newEnd = (0..<24 * 60).contains(shifted) && shifted > n ? String(format: "%02d:%02d", shifted / 60, shifted % 60) : nil
            } else {
                newEnd = nil
            }
        }
        if let e = newEnd, let n = minutes(newTime), let em = minutes(e), em <= n { newEnd = nil }
        if recurring && !permanent {
            // Serie (z. B. Training jeden Dienstag) nur dieses Mal verschoben: Serie aufs Mal danach, dazu ein Einzeltermin
            var one = [item]
            guard let o, Planner.rollRecurring(&one, ref: Day.add(o, 1)) else { return nil }
            var i = one[0]
            i.snoozedUntil = nil
            i.updatedAt = now
            var was = Snapshot(item)
            was.date = o
            let note = Self.note(was)
            var single = copy(of: item, on: newDate)
            single.time = newTime
            single.endTime = newEnd
            single.details = item.details.isEmpty ? note : item.details + "\n" + note
            single.quote = f.quote ?? ""
            single.createdAt = now
            single.updatedAt = now
            return Applied(item: i, kept: kept, single: single, occurrence: o)
        }
        let note = Self.note(Snapshot(item))
        var i = item
        i.date = newDate
        i.time = newTime
        i.endTime = newEnd
        if i.dateKind == "none" { i.dateKind = "exact" }
        i.snoozedUntil = nil
        i.details = i.details.isEmpty ? note : i.details + "\n" + note
        i.updatedAt = now
        // Dauerhaft ab einem früheren Tag als dem gemeinten Mal („ab nächster Woche montags statt dienstags“): Was ab dem
        // neuen Tag kommt, ist schon die geänderte Serie
        return Applied(item: i, kept: permanent ? keptCopies(before: min(o ?? newDate, newDate)) : kept, occurrence: o, permanent: permanent)
    }

    /// Übernimmt die Verschiebungen und Absagen in `items` (neue Einzeltermine kommen dazu) und sagt, was sich geändert hat:
    /// je Eintrag ein Protokoll, auch wenn die Nachricht mehrere Male einer Serie betrifft (dann geht „Rückgängig“ in
    /// einem Schritt).
    static func apply(_ plan: [(id: UUID, steps: [Step])], to items: inout [Item], today: String, now: Date = Date()) -> [Record] {
        var out: [Record] = []
        for (id, steps) in plan {
            guard let idx = items.firstIndex(where: { $0.id == id }) else { continue }
            let original = items[idx]
            var current = original
            var added: [Item] = []
            var singles: [Item] = []
            var moves: [Record.Move] = []
            var cancelled: [String] = []
            var moved = false
            var movedAt: String?
            var permanentAt: String?
            for step in steps {
                let prev = current
                guard let res = applied(step.found, to: current, at: step.at, today: today, now: now) else { continue }
                current = res.item
                added += res.kept
                if let single = res.single {
                    added.append(single)
                    singles.append(single)
                    var was = Snapshot(prev)
                    was.date = res.occurrence
                    moves.append(Record.Move(from: was, to: Snapshot(single)))
                }
                if isCancel(step.found) {
                    if let o = res.occurrence { cancelled.append(o) }
                } else {
                    moved = true
                    movedAt = res.occurrence
                    // dauerhaft geändert (auch wenn die Nachricht dazu einzelne Male anders legt: „Dienstag ausnahmsweise
                    // 17 Uhr, ab Januar mittwochs“)
                    if res.permanent { permanentAt = res.occurrence ?? prev.date }
                }
            }
            guard moved || !cancelled.isEmpty else { continue }
            items[idx] = current
            items.append(contentsOf: added)
            let at = !moved ? cancelled.first : permanentAt ?? movedAt
            let note = current.details.hasPrefix(original.details) ? String(current.details.dropFirst(original.details.count)) : ""
            out.append(Record(kind: moved ? .moved : .cancelled, itemId: id, title: original.title, category: original.category,
                              before: Snapshot(original), after: Snapshot(current), added: added.map(\.id),
                              moves: moves, singles: singles.map(\.id),
                              occurrence: at == original.date ? nil : at, permanent: permanentAt != nil, cancelled: cancelled, note: note))
        }
        return out
    }

    /// Je Eintrag eine Verschiebung bzw. Absage (das gemeinte Mal bestimmt `applied`)
    static func apply(_ pairs: [(id: UUID, found: Found)], to items: inout [Item], today: String, now: Date = Date()) -> [Record] {
        apply(pairs.map { (id: $0.id, steps: [Step(found: $0.found, at: nil)]) }, to: &items, today: today, now: now)
    }

    /// Hat die KI dieselbe Verschiebung zusätzlich als neuen Eintrag geliefert („Zahnarzt Do 11:00“ neben „verschoben“),
    /// fällt der neue Eintrag wieder weg. `created`: nur in dieser Nachricht neu angelegte Einträge. Gleicher Tag und
    /// gleiche Uhrzeit mit ähnlichem Titel; fehlt eine Uhrzeit, muss jedes Wort des neuen Titels im verschobenen stehen
    /// (ein zweiter, anderer Termin am selben Tag bleibt).
    static func duplicates(of records: [Record], created: [Item], items: [Item]) -> Set<UUID> {
        var drop: Set<UUID> = []
        for r in records where r.kind == .moved {
            let ids = r.singles.isEmpty ? [r.itemId] : r.singles
            for target in ids {
                guard let now = items.first(where: { $0.id == target }), now.date != nil, now.status == .open else { continue }
                for c in created where c.id != now.id && c.id != r.itemId && !r.added.contains(c.id) && c.type == now.type && c.date == now.date {
                    let close: Bool
                    if let a = c.time, let b = now.time {
                        close = a == b && (Planner.similar(c.title, now.title) >= 0.75 || titleScore(c.title, now.title, loose: true) >= 0.5)
                    } else {
                        close = titleScore(c.title, now.title) >= 1 || (Planner.norm(c.title) == Planner.norm(now.title))
                    }
                    if close { drop.insert(c.id) }
                }
            }
        }
        return drop
    }

    /// „Rückgängig“: Steht der Eintrag noch so da, wie die Nachricht ihn geändert hat, kommt der alte Stand zurück und ein
    /// dafür angelegter Einzeltermin fällt weg (`removed`, für den Kalender). Sonst bleibt alles, wie es ist.
    static func undo(_ r: Record, items: inout [Item], now: Date = Date()) -> (done: Bool, removed: [Item]) {
        guard let idx = items.firstIndex(where: { $0.id == r.itemId }), r.after.matches(items[idx]) else { return (false, []) }
        let drop = Set(r.added)
        let removed = items.filter { drop.contains($0.id) }
        items.removeAll { drop.contains($0.id) }
        guard let k = items.firstIndex(where: { $0.id == r.itemId }) else { return (false, removed) }
        var item = items[k]
        r.before.restore(into: &item)
        // die Notiz „Verschoben, vorher: …“ wieder weg
        if !r.note.isEmpty, item.details.hasSuffix(r.note) { item.details = String(item.details.dropLast(r.note.count)) }
        item.updatedAt = now
        items[k] = item
        return (true, removed)
    }

    private static func minutes(_ hm: String?) -> Int? {
        guard let p = hm?.split(separator: ":"), p.count == 2, let h = Int(p[0]), let m = Int(p[1]) else { return nil }
        return h * 60 + m
    }

    // MARK: Texte

    /// Für die Notiz im Eintrag, mit festem Datum (kein „heute“, das stimmt morgen nicht mehr)
    static func note(_ s: Snapshot) -> String {
        var t = s.date.map { ReminderText.dateLabel($0) } ?? "ohne Datum"
        if let time = s.time { t += " · \(time)" }
        return "Verschoben, vorher: \(t)"
    }

    /// „Heute · 19:00“, „Morgen“, „Do · 11:00“, „Do 18.12. · 11:00“ (wie in den Erinnerungen), vom Tag `ref` aus gesehen
    static func when(_ s: Snapshot, ref: String) -> String {
        guard let d = s.date else { return s.time ?? "Ohne Datum" }
        let day = ReminderText.dayWord(d, ref: ref)
        return s.time.map { "\(day) · \($0)" } ?? day
    }

    /// „heute“ statt „Heute“ mitten im Satz
    private static func lowered(_ s: String) -> String {
        ["Heute", "Morgen", "Übermorgen", "Gestern"].contains(where: { s.hasPrefix($0) }) ? s.prefix(1).lowercased() + s.dropFirst() : s
    }

    /// Ein oder mehrere Tage kurz: „Heute“, „Do“, „Heute und Mi 23.12.“, „Mi 16.12. bis Mi 20.1. (6×)“. Bei mehreren
    /// Tagen immer mit Datum (außer heute, morgen, übermorgen), sonst stünde da „Mi und Mi 23.12.“.
    static func days(_ dates: [String], ref: String) -> String {
        let d = Array(Set(dates)).sorted()
        guard let first = d.first, let last = d.last else { return "" }
        if d.count == 1 { return ReminderText.dayWord(first, ref: ref) }
        func label(_ x: String) -> String {
            (0...2).contains(Day.between(ref, x)) ? ReminderText.dayWord(x, ref: ref) : ReminderText.dateLabel(x)
        }
        if d.count > 3 { return "\(label(first)) bis \(lowered(label(last))) (\(d.count)×)" }
        let w = d.enumerated().map { $0.offset == 0 ? label($0.element) : lowered(label($0.element)) }
        return w.dropLast().joined(separator: ", ") + " und " + w[w.count - 1]
    }

    /// Titel und Text der Mitteilung, kurz: „Verschoben: 📅 Training“ – „Do · 18:00 statt Di · 18:00“,
    /// „Fällt aus: 📅 Training“ – „Heute · 19:00 · nächstes Mal Di 23.12.“,
    /// „Geändert: 📅 Training“ – „Ab Do 7.1. · 18:00 statt Mi · 18:00“
    static func text(_ r: Record, ref: String = Day.today()) -> (title: String, body: String) {
        let name = "\(r.category.emoji) \(ReminderText.shortTitle(r.title))"
        let was = r.old
        switch r.kind {
        case .moved:
            // „Do · 18:00 statt Di · 18:00“, am selben Tag nur die Uhrzeit („Heute · 20:00 statt 19:00“)
            func pair(_ new: Snapshot, _ was: Snapshot) -> String {
                let old = new.date == was.date && was.date != nil ? was.time ?? "ohne Uhrzeit" : lowered(when(was, ref: ref))
                return "\(when(new, ref: ref)) statt \(old)"
            }
            // dazu abgesagte Male derselben Serie („diese Woche fällt aus, nächste Woche Donnerstag“)
            let also = r.cancelled.isEmpty ? ""
                : " · \(lowered(days(r.cancelled, ref: ref))) \(Set(r.cancelled).count == 1 ? "fällt" : "fallen") aus"
            if r.permanent {
                // eine Serie: der bisherige Wochentag („Di · 18:00“), nicht „morgen“
                var old = was.time ?? "ohne Uhrzeit"
                if r.after.date != was.date, let d = was.date {
                    let day = String(Day.weekdays[Day.weekdayIndex(d)].prefix(2))
                    old = was.time.map { "\(day) · \($0)" } ?? day
                }
                // einzelne Male davor nur dieses eine Mal anders („Dienstag ausnahmsweise 17 Uhr, ab Januar mittwochs“)
                let once = r.moves.isEmpty ? "" : " · " + r.moves.map { m in
                    let day = lowered(m.to.date.map { ReminderText.dayWord($0, ref: ref) } ?? "")
                    return m.to.time.map { "\(day) einmalig \($0)" } ?? "\(day) einmalig"
                }.joined(separator: ", ")
                return ("Geändert: \(name)", "Ab \(lowered(when(r.after, ref: ref))) statt \(old)" + once + also)
            }
            if r.moves.count > 1 {
                return ("Verschoben: \(name)", r.moves.map { pair($0.to, $0.from) }.joined(separator: ", ") + also)
            }
            return ("Verschoben: \(name)", pair(r.single ?? r.after, was) + also)
        case .cancelled:
            // Titel sagt schon „Fällt aus“: im Text nur wann, und wie es weitergeht
            let dates = r.cancelled.isEmpty ? [was.date].compactMap { $0 } : r.cancelled
            var body = dates.isEmpty ? "Ohne Datum" : days(dates, ref: ref)
            if let t = r.before.time { body += " · \(t)" }
            if r.after.status != .open {
                body += " · ausgetragen"
            } else if r.added.isEmpty, r.after.date != r.before.date, let next = r.after.date {
                // ohne stehen gebliebene Male davor ist das wirklich das nächste Mal
                body += " · nächstes Mal \(ReminderText.dateLabel(next))"
            }
            return ("Fällt aus: \(name)", body)
        }
    }

    /// Für Siri zum Vorlesen, ohne Zeichen und Abkürzungen: „Training fällt heute um 19:00 aus.“,
    /// „Zahnarzt ist jetzt am Donnerstag um 11:00 statt heute um 10:00.“
    static func spoken(_ r: Record, ref: String = Day.today()) -> String {
        let name = ReminderText.shortTitle(r.title)
        func day(_ d: String, am: Bool) -> String {
            switch Day.between(ref, d) {
            case 0: return "heute"
            case 1: return "morgen"
            case 2: return "übermorgen"
            case 3...6: return (am ? "am " : "") + Day.weekdays[Day.weekdayIndex(d)]
            default: return (am ? "am " : "") + "\(Int(d.suffix(2)) ?? 0).\(Int(d.dropFirst(5).prefix(2)) ?? 0)."
            }
        }
        func at(_ s: Snapshot, am: Bool = true) -> String {
            let t = s.time.map { "um \($0)" }
            guard let d = s.date else { return t ?? "ohne Datum" }
            return day(d, am: am) + (t.map { " " + $0 } ?? "")
        }
        switch r.kind {
        case .moved:
            if r.permanent {
                let once = r.moves.map { "\(at($0.to)) einmalig" }
                return "\(name) ist ab \(at(r.after, am: false))" + (once.isEmpty ? "." : ", vorher \(once.joined(separator: " und ")).")
            }
            if r.moves.count > 1 {
                return "\(name) ist jetzt " + r.moves.map { "\(at($0.to)) statt \(at($0.from))" }.joined(separator: " und ") + "."
            }
            return "\(name) ist jetzt \(at(r.single ?? r.after)) statt \(at(r.old))."
        case .cancelled:
            let dates = Array(Set(r.cancelled.isEmpty ? [r.old.date].compactMap { $0 } : r.cancelled)).sorted()
            if dates.count == 1 {
                var s = r.before
                s.date = dates[0]
                return "\(name) fällt \(at(s)) aus."
            }
            if dates.count > 3 { return "\(name) fällt \(dates.count) Mal aus." }
            let w = dates.map { day($0, am: true) }
            return "\(name) fällt \(w.dropLast().joined(separator: ", ")) und \(w[w.count - 1]) aus."
        }
    }

    /// Nicht sicher, welcher Termin gemeint ist (für den Eingang, „Hinzufügen“ und die Mitteilung)
    static func unsureLine(_ f: Found) -> String {
        "„\(ReminderText.shortTitle(f.title))“ \(isCancel(f) ? "fällt aus" : "verschoben")? Nicht sicher, welcher Termin gemeint ist – bitte selbst ändern"
    }

    /// Wann die Mitteilung kommt: sofort; in der Ruhezeit erst zu deren Ende, außer der Termin (alt oder neu) liegt so
    /// früh, dass sie dann zu spät käme (bis 2 Std. nach Ende der Ruhezeit).
    static func fireDate(_ r: Record, now: Date, quiet: (start: Int, end: Int)) -> Date {
        let hour = Day.cal.component(.hour, from: now)
        guard hour >= quiet.start || hour < quiet.end else { return now }
        let day = hour < quiet.end ? now : now.addingTimeInterval(86400)
        guard let morning = Day.cal.date(bySettingHour: quiet.end, minute: 0, second: 0, of: day) else { return now }
        // alle betroffenen Male: vorher, nachher, die einzeln verschobenen und die abgesagten
        let cancelled = r.cancelled.map { d -> Snapshot in
            var s = r.before
            s.date = d
            return s
        }
        let soon = ([r.old, r.after] + r.moves.flatMap { [$0.from, $0.to] } + cancelled).contains { s in
            guard let d = s.date, let start = Day.date(d, time: s.time ?? "12:00") else { return false }
            return start > now && start < morning.addingTimeInterval(2 * 3600)
        }
        return soon ? now : morning
    }
}

extension ChangeMatcher.Record {
    /// Für die Mitteilung: alles, was „Rückgängig“ braucht (keine Nachrichtentexte). Eigener Schlüssel „changedItemId“,
    /// damit das Aufräumen erledigter Mitteilungen eine Absage nicht gleich wieder aus der Mitteilungszentrale nimmt.
    var userInfo: [String: Any] {
        var u: [String: Any] = ["changedItemId": itemId.uuidString, "kind": kind.rawValue, "title": title,
                                "category": category.rawValue, "before": before.plist, "after": after.plist]
        if !added.isEmpty { u["added"] = added.map(\.uuidString) }
        if !moves.isEmpty { u["moves"] = moves.map { ["from": $0.from.plist, "to": $0.to.plist] } }
        if !singles.isEmpty { u["singles"] = singles.map(\.uuidString) }
        if let o = occurrence { u["occurrence"] = o }
        if permanent { u["permanent"] = true }
        if !cancelled.isEmpty { u["cancelled"] = cancelled }
        if !note.isEmpty { u["note"] = note }
        return u
    }

    init?(userInfo: [AnyHashable: Any]) {
        guard let idText = userInfo["changedItemId"] as? String, let id = UUID(uuidString: idText),
              let kind = Kind(rawValue: userInfo["kind"] as? String ?? ""),
              let before = ChangeMatcher.Snapshot(plist: userInfo["before"]),
              let after = ChangeMatcher.Snapshot(plist: userInfo["after"]) else { return nil }
        self.init(kind: kind, itemId: id, title: userInfo["title"] as? String ?? "",
                  category: Category(rawValue: userInfo["category"] as? String ?? "") ?? .termin,
                  before: before, after: after, added: (userInfo["added"] as? [String] ?? []).compactMap { UUID(uuidString: $0) },
                  moves: (userInfo["moves"] as? [[String: Any]] ?? []).compactMap { m in
                      guard let from = ChangeMatcher.Snapshot(plist: m["from"]), let to = ChangeMatcher.Snapshot(plist: m["to"]) else { return nil }
                      return Move(from: from, to: to)
                  },
                  singles: (userInfo["singles"] as? [String] ?? []).compactMap { UUID(uuidString: $0) },
                  occurrence: userInfo["occurrence"] as? String, permanent: userInfo["permanent"] as? Bool ?? false,
                  cancelled: userInfo["cancelled"] as? [String] ?? [], note: userInfo["note"] as? String ?? "")
    }
}
