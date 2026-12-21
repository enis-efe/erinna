import Foundation
import Compression
import SwiftUI

/// Liest einen WhatsApp-Export („Chat exportieren“ → Erinna) als .zip oder .txt
/// und sucht darin Termine, Zusagen und Aufgaben. Funktioniert nur mit dem iPhone, ohne Mac.
enum WhatsAppImport {
    struct Line { var date: String; var time: String; var sender: String; var text: String }

    // MARK: Datei lesen

    /// Text des Chats aus einer .zip (WhatsApp-Export mit Medien oder ohne) oder .txt holen.
    static func chatText(from data: Data, filename: String) -> String? {
        if data.starts(with: [0x50, 0x4B, 0x03, 0x04]) {
            let entries = Zip.entries(data)
            let txt = entries.first { $0.name.hasSuffix("_chat.txt") } ?? entries.first { $0.name.lowercased().hasSuffix(".txt") }
            guard let e = txt, let raw = Zip.extract(e, from: data) else { return nil }
            return decode(raw)
        }
        return decode(data)
    }

    private static func decode(_ d: Data) -> String? {
        String(data: d, encoding: .utf8) ?? String(data: d, encoding: .utf16) ?? String(data: d, encoding: .isoLatin1)
    }

    /// „WhatsApp Chat - Papa.zip“, „WhatsApp-Chat mit Papa.txt“ → „Papa“
    static func chatName(from filename: String) -> String {
        var n = (filename as NSString).deletingPathExtension
        for p in ["WhatsApp Chat - ", "WhatsApp-Chat mit ", "WhatsApp Chat mit ", "WhatsApp Chat with ", "WhatsApp-Chat - "] where n.hasPrefix(p) {
            n = String(n.dropFirst(p.count))
        }
        n = n.trimmingCharacters(in: .whitespaces)
        return n.isEmpty || n == "_chat" ? "WhatsApp-Chat" : n
    }

    // MARK: Zeilen erkennen (iPhone- und Android-Format, deutsch und englisch)

    // [01.12.26, 14:03:22] Papa: Hallo     (iPhone)
    // 01.12.26, 14:03 - Papa: Hallo        (Android)
    // [12/1/26, 2:03:22 PM] Papa: Hallo    (englisch)
    private static let pattern = try! NSRegularExpression(pattern:
        #"^\[?(\d{1,2})([./])(\d{1,2})[./](\d{2,4}),?\s+(\d{1,2}):(\d{2})(?::\d{2})?\s*([AaPp]\.?[Mm]\.?)?\]?\s*(?:-\s+)?([^:]{1,60}):\s?(.*)$"#)

    private static let skip = ["<Medien ausgelassen>", "<Media omitted>", "Bild weggelassen", "Video weggelassen", "Audio weggelassen",
                               "Sticker weggelassen", "GIF weggelassen", "Dokument weggelassen", "image omitted", "video omitted",
                               "audio omitted", "sticker omitted", "Diese Nachricht wurde gelöscht", "This message was deleted",
                               "Nachrichten und Anrufe sind Ende-zu-Ende-verschlüsselt", "Messages and calls are end-to-end encrypted"]

    static func parse(_ text: String) -> [Line] {
        var out: [Line] = []
        let clean = text.replacingOccurrences(of: "\u{200E}", with: "").replacingOccurrences(of: "\u{202F}", with: " ").replacingOccurrences(of: "\r", with: "")
        for raw in clean.components(separatedBy: "\n") {
            let s = raw.trimmingCharacters(in: .whitespaces)
            if s.isEmpty { continue }
            let ns = s as NSString
            if let m = pattern.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) {
                func g(_ i: Int) -> String { let r = m.range(at: i); return r.location == NSNotFound ? "" : ns.substring(with: r) }
                var a = Int(g(1)) ?? 1, b = Int(g(3)) ?? 1
                var y = Int(g(4)) ?? 2000
                if y < 100 { y += 2000 }
                // Punkt = Tag.Monat, Schrägstrich = Monat/Tag (englisch)
                if g(2) == "/" { swap(&a, &b) }
                let day = a, month = b
                var hour = Int(g(5)) ?? 0
                let ampm = g(7).lowercased()
                if ampm.hasPrefix("p") && hour < 12 { hour += 12 }
                if ampm.hasPrefix("a") && hour == 12 { hour = 0 }
                guard (1...12).contains(month), (1...31).contains(day) else { continue }
                let body = g(9)
                if skip.contains(where: { body.contains($0) }) { continue }
                out.append(Line(date: String(format: "%04d-%02d-%02d", y, month, day), time: String(format: "%02d:%@", hour, g(6)),
                                sender: g(8).trimmingCharacters(in: .whitespaces), text: body))
            } else if !out.isEmpty {
                out[out.count - 1].text += "\n" + s // mehrzeilige Nachricht
            }
        }
        return out
    }

    /// Sieht die Textdatei wie ein WhatsApp-Export aus? (mindestens 3 Chat-Zeilen am Anfang)
    static func looksLikeChat(_ data: Data) -> Bool {
        var head = data.prefix(8000)
        if head.count == 8000, let nl = head.lastIndex(of: 0x0A) { head = head[..<nl] } // nicht mitten im Zeichen abschneiden
        guard let s = decode(head) else { return false }
        return parse(s).count >= 3
    }

    // MARK: Auswerten

    struct Result {
        var chat: String
        var messages: Int
        var created: [Item]
        /// Verschiebungen und Absagen vorhandener Einträge (z. B. „Training heute fällt aus“ im Export)
        var changes: [ChangeMatcher.Record] = []
        var unmatched: [String] = []
        /// Nicht sicher, welcher Termin gemeint ist (nichts geändert)
        var unsure: [Found] = []

        /// Für den Hinweis nach dem Import: Neues, Geändertes und Unklares, je eine Zeile
        var lines: [String] {
            created.map { "\($0.category.emoji) \($0.title)" }
                + changes.map { r in
                    let t = ChangeMatcher.text(r)
                    return "\(t.title) – \(t.body)"
                }
                + unmatched.map { "„\($0)“ fällt aus – dazu steht nichts in Erinna" }
                + unsure.map(ChangeMatcher.unsureLine)
        }
    }

    /// Wertet die neuen Nachrichten des Chats aus (höchstens die letzten `days` Tage) und speichert die Funde.
    /// `explicit`: einzelne, gezielt geteilte Nachrichten (kommen immer an). Ganze Chat-Exporte lernen aus „Falsch erkannt“ mit.
    /// `shownInApp`: Das Ergebnis steht gleich auf dem Bildschirm (Hinzufügen), dann keine Mitteilung zu Änderungen.
    @MainActor
    static func run(data: Data, filename: String, store: Store, days: Int = 120, incremental: Bool = true,
                    explicit: Bool = false, shownInApp: Bool = false) async -> Result? {
        guard let text = chatText(from: data, filename: filename) else { return nil }
        let chat = chatName(from: filename)
        let all = parse(text)
        guard !all.isEmpty else { return Result(chat: chat, messages: 0, created: []) }

        let today = Day.today()
        let from = Day.add(today, -days)
        let key = "erinna.wa.last." + chat
        let last = incremental ? (UserDefaults.standard.string(forKey: key) ?? "") : ""
        let lines = all.filter { $0.date >= from && ($0.date + " " + $0.time) > last }

        store.busy = true
        defer { store.busy = false }

        var found: [(Found, String)] = [] // (Fund, Datum der Nachricht)
        if Extractor.hasKey {
            // Mit Claude: Verlauf in Abschnitten schicken, damit Zusagen („ja, mach ich“) im Zusammenhang verstanden werden
            for chunk in chunks(lines) {
                let ref = chunk.last?.date ?? today
                let body = "WhatsApp-Chatverlauf mit \(chat). Vor jeder Zeile steht, wann sie geschrieben wurde. Beziehe relative Angaben (morgen, in einem Monat) auf das Datum DER JEWEILIGEN ZEILE. Nimm nur Dinge auf, die noch anstehen oder zugesagt wurden.\n\n"
                    + chunk.map { "[\($0.date) \($0.time)] \($0.sender): \($0.text)" }.joined(separator: "\n")
                let r = await Extractor.extract(text: body, source: "WhatsApp", sender: chat, attachments: [], model: store.db.settings.model, ref: ref)
                // Verschiebung oder Absage ohne Tag („Training fällt aus“): gilt für den Tag ihrer Zeile, nicht den des
                // ganzen Abschnitts. Ist die Zeile nicht zu finden, lieber weglassen.
                found += r.items.map { f in
                    guard ChangeMatcher.isAction(f), f.date == nil else { return (f, ref) }
                    return (f, chunk.last { OnDeviceAI.overlaps($0.text, f.quote) }?.date ?? "")
                }
            }
        } else {
            for l in lines {
                found += Extractor.heuristic(l.text, ref: l.date).map { (h: Found) -> (Found, String) in var f = h; f.quote = f.quote ?? l.text; return (f, l.date) }
            }
        }

        // Vergangenes weglassen; ohne Datum nur, wenn die Nachricht höchstens 14 Tage alt ist. Eine Absage oder
        // Verschiebung ohne Tag („Training fällt aus“, „heute erst um 19 Uhr“) meint den Tag, an dem sie geschrieben
        // wurde: nur von heute, sonst träfe sie das nächste Mal.
        let keep: [Found] = found.filter { pair in
            let (f, msgDate) = pair
            if let d = f.date { return d >= today || (f.recurrence ?? "none") != "none" }
            if ChangeMatcher.isAction(f) { return msgDate == today }
            return msgDate >= Day.add(today, -14)
        }.map { $0.0 }

        var msg = InboxMessage(source: "WhatsApp", sender: chat,
                               text: "Chat-Export: \(lines.count) neue Nachrichten ausgewertet (\(all.count) insgesamt).")
        msg.extractor = Extractor.hasKey ? "Claude" : "Regel-Erkennung"
        let out = store.addItems(keep, source: "WhatsApp", sender: chat, messageId: msg.id, explicit: explicit, shownInApp: shownInApp)
        msg.itemIds = out.itemIds
        msg.notes = out.notes
        store.db.messages.insert(msg, at: 0)
        store.save()
        if incremental, let newest = lines.last { UserDefaults.standard.set(newest.date + " " + newest.time, forKey: key) }
        return Result(chat: chat, messages: lines.count, created: out.created, changes: out.changes, unmatched: out.unmatched,
                      unsure: out.unsure)
    }

    /// Abschnitte von höchstens ~6000 Zeichen, damit jede Anfrage klein bleibt
    private static func chunks(_ lines: [Line]) -> [[Line]] {
        var out: [[Line]] = [], cur: [Line] = [], size = 0
        for l in lines {
            let n = l.text.count + l.sender.count + 20
            if size + n > 6000 && !cur.isEmpty { out.append(cur); cur = []; size = 0 }
            cur.append(l); size += n
        }
        if !cur.isEmpty { out.append(cur) }
        return out
    }
}

// MARK: - Mini-ZIP-Leser (reicht für WhatsApp-Exporte: „stored“ und „deflate“)

enum Zip {
    struct Entry { var name: String; var method: UInt16; var compSize: Int; var size: Int; var localOffset: Int }

    private static func u16(_ d: Data, _ o: Int) -> UInt16 { guard o + 2 <= d.count else { return 0 }; return UInt16(d[d.startIndex + o]) | UInt16(d[d.startIndex + o + 1]) << 8 }
    private static func u32(_ d: Data, _ o: Int) -> UInt32 { UInt32(u16(d, o)) | UInt32(u16(d, o + 2)) << 16 }

    static func entries(_ d: Data) -> [Entry] {
        // Ende des Zentralverzeichnisses suchen
        guard d.count >= 22 else { return [] }
        var eocd = -1
        var i = d.count - 22
        let minI = max(0, d.count - 65_557)
        while i >= minI { if u32(d, i) == 0x06054b50 { eocd = i; break }; i -= 1 }
        guard eocd >= 0 else { return [] }
        let count = Int(u16(d, eocd + 10))
        var p = Int(u32(d, eocd + 16))
        var out: [Entry] = []
        for _ in 0..<count {
            guard u32(d, p) == 0x02014b50 else { break }
            let method = u16(d, p + 10)
            let comp = Int(u32(d, p + 20)), size = Int(u32(d, p + 24))
            let nl = Int(u16(d, p + 28)), el = Int(u16(d, p + 30)), cl = Int(u16(d, p + 32))
            let off = Int(u32(d, p + 42))
            let nameData = d.subdata(in: d.startIndex + p + 46 ..< d.startIndex + min(d.count, p + 46 + nl))
            out.append(Entry(name: String(data: nameData, encoding: .utf8) ?? "", method: method, compSize: comp, size: size, localOffset: off))
            p += 46 + nl + el + cl
        }
        return out
    }

    static func extract(_ e: Entry, from d: Data) -> Data? {
        let o = e.localOffset
        guard u32(d, o) == 0x04034b50 else { return nil }
        let start = o + 30 + Int(u16(d, o + 26)) + Int(u16(d, o + 28))
        guard start + e.compSize <= d.count else { return nil }
        let comp = d.subdata(in: d.startIndex + start ..< d.startIndex + start + e.compSize)
        switch e.method {
        case 0: return comp
        case 8: return inflate(comp, size: e.size)
        default: return nil
        }
    }

    private static func inflate(_ src: Data, size: Int) -> Data? {
        let cap = max(size, 1)
        var dst = Data(count: cap)
        let n = dst.withUnsafeMutableBytes { (dp: UnsafeMutableRawBufferPointer) -> Int in
            src.withUnsafeBytes { (sp: UnsafeRawBufferPointer) -> Int in
                compression_decode_buffer(dp.bindMemory(to: UInt8.self).baseAddress!, cap,
                                          sp.bindMemory(to: UInt8.self).baseAddress!, src.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard n > 0 else { return nil }
        return dst.prefix(n)
    }
}
