import Foundation
import AppIntents
import BackgroundTasks
import CryptoKit
import UserNotifications

// Alles, damit Erinna ohne Handarbeit Neues findet, nur mit dem iPhone:
// • Automationen in der Kurzbefehle-App (Nachricht/E-Mail kommt an, Notizen oder Chat-App wird geschlossen)
// • iOS-Hintergrundaktualisierung (Erinna bittet um etwa stündlich, iOS entscheidet)
// • Mitteilung, sobald im Hintergrund etwas eingetragen wurde (jede Sache einzeln)

// MARK: - Nur Neues auswerten

/// Merkt sich, welche Zeilen schon ausgewertet wurden. So schicken Automationen, die oft laufen
/// (z. B. „Notizen geschlossen“), nur neue Zeilen an die Erkennung.
enum Novelty {
    private static let key = "erinna.seenLines"
    private static let limit = 6000

    static func newText(_ text: String, source: String) -> String {
        let d = UserDefaults.standard
        var order = d.stringArray(forKey: key) ?? []
        var seen = Set(order)
        var out: [String] = []
        var prev: String?
        var prevIncluded = false
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            let h = digest(source + "|" + line)
            if seen.contains(h) {
                prev = line
                prevIncluded = false
                continue
            }
            // eine Zeile davor als Zusammenhang mitschicken (z. B. „Freitag:“ vor „10 Uhr Arzt“)
            if let p = prev, !prevIncluded { out.append(p) }
            out.append(line)
            seen.insert(h)
            order.append(h)
            prev = line
            prevIncluded = true
        }
        if order.count > limit { order.removeFirst(order.count - limit) }
        d.set(order, forKey: key)
        return out.joined(separator: "\n")
    }

    private static func digest(_ s: String) -> String {
        SHA256.hash(data: Data(s.utf8)).prefix(10).map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - Welche Automation zuletzt gelaufen ist (für „Apps verbinden“)

enum SourceActivity {
    private static let key = "erinna.source.lastSeen"

    /// „SMS“, „iMessage“ → „Nachrichten“, „Mail“ → „E-Mail“ usw.
    static func normalize(_ source: String) -> String {
        let s = source.trimmingCharacters(in: .whitespaces).lowercased()
        switch s {
        case "sms", "imessage", "nachricht", "nachrichten", "messages", "message": return "Nachrichten"
        case "mail", "e-mail", "email", "gmail", "outlook": return "E-Mail"
        case "notiz", "notizen", "notes": return "Notizen"
        case "automatik", "neues suchen": return "Automatik"
        default: return source.trimmingCharacters(in: .whitespaces)
        }
    }

    static func mark(_ source: String) {
        var d = UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:]
        d[normalize(source)] = Date().timeIntervalSince1970
        UserDefaults.standard.set(d, forKey: key)
    }

    static func last(_ source: String) -> Date? {
        guard let t = (UserDefaults.standard.dictionary(forKey: key) as? [String: Double])?[normalize(source)] else { return nil }
        return Date(timeIntervalSince1970: t)
    }
}

// MARK: - Mitteilung „Neu eingetragen …“

extension Notifications {
    /// Meldet, was Erinna im Hintergrund neu eingetragen hat: jede Sache als eigene Mitteilung,
    /// das Wichtigste zuerst, der Rest im Abstand von 20 Minuten (siehe ReminderScheduler.announce).
    /// Dieselbe Sache mehrmals (z. B. „Training“ an drei Tagen aus einem Chat) kommt einmal, mit dem frühesten Tag.
    static func found(_ items: [Item], from source: String) async {
        let memory = FeedbackMemory()
        var first: [String: Item] = [:]
        var order: [String] = []
        for i in items where memory.verdict(for: i) == .normal {
            let key = ChangeMatcher.fold(i.title).trimmingCharacters(in: .whitespacesAndNewlines)
            guard let seen = first[key] else {
                first[key] = i
                order.append(key)
                continue
            }
            if (i.date ?? "9999") < (seen.date ?? "9999") { first[key] = i }
        }
        await ReminderScheduler.announce(order.compactMap { first[$0] }, from: source)
    }
}

// MARK: - Hintergrund

extension Store {
    /// Sucht nach Neuem (Screenshots, Kalender), plant Erinnerungen neu und meldet neue Einträge.
    /// Läuft bei der iOS-Hintergrundaktualisierung und über die Automation „Erinna: Neues suchen“.
    @discardableResult
    func backgroundCheck(source: String = "Screenshots") async -> [Item] {
        let before = Set(db.items.map(\.id))
        if Planner.rollRecurring(&db.items) { save() }
        _ = await SharedInbox.drain(store: self) // über „An Erinna“ Geteiltes
        // Telegram und Postfächer gleichzeitig, damit beides in die ca. 30 s Hintergrundzeit passt
        async let tg = Telegram.shared.sync(store: self, budget: 18)
        _ = await MailIMAP.checkAll(store: self, timeLimit: 18) // verbundene Postfächer
        _ = await tg
        await refreshSideEffects()
        CheckStatus.mark()
        // Was eine Verschiebung oder Absage angelegt hat (stehen gebliebene Male, verschobener Einzeltermin), meldet deren
        // eigene Mitteilung
        let new = db.items.filter { !before.contains($0.id) && $0.status == .open && !changeCopies.contains($0.id) }
        // jede Sache einzeln melden; die Herkunft (E-Mail, Telegram, Screenshot …) steht in jeder Mitteilung
        if !new.isEmpty { await Notifications.found(new, from: "") }
        return new
    }
}

enum BackgroundRefresh {
    static let id = "com.efeg.erinna.refresh"

    /// Erinna bittet iOS, sie etwa stündlich im Hintergrund zu wecken. Wann genau, entscheidet iOS
    /// (je nach Akku und wie oft die App genutzt wird).
    static func schedule() {
        let r = BGAppRefreshTaskRequest(identifier: id)
        r.earliestBeginDate = Date(timeIntervalSinceNow: 60 * 60)
        try? BGTaskScheduler.shared.submit(r)
    }

    @MainActor
    static func run() async {
        schedule()
        await Store.shared.backgroundCheck()
    }
}

// MARK: - Aktionen für Automationen

/// Für Automationen (Nachricht kommt an, E-Mail kommt an, Notizen geschlossen):
/// still, meldet sich nur, wenn Erinna wirklich etwas einträgt. Schon gelesene Zeilen werden übersprungen.
struct AutoRememberIntent: AppIntent {
    static var title: LocalizedStringResource = "Automatisch an Erinna"
    static var description = IntentDescription("Für Automationen: Erinna liest den Text still mit und meldet sich nur, wenn sie etwas einträgt. Schon gelesene Zeilen überspringt sie.")
    static var openAppWhenRun = false

    @Parameter(title: "Text")
    var text: String

    @Parameter(title: "Quelle", default: "Nachrichten")
    var source: String

    @Parameter(title: "Absender")
    var sender: String?

    static var parameterSummary: some ParameterSummary {
        Summary("\(\.$text) automatisch an Erinna") {
            \.$source
            \.$sender
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        await AutoIngest.run(text: text, source: source, sender: sender)
        return .result()
    }
}

/// Für die Automation „Notizen wird geschlossen“ (Kurzbefehle): Die Aktion davor („Notizen suchen“) gibt die zuletzt
/// geänderten Notizen her, Erinna liest daraus nur neue Zeilen. Der Text verbindet sich von selbst mit der Aktion davor,
/// man muss nichts auswählen. Apple lässt keine App direkt in die Notizen-App schauen; das hier ist der erlaubte Weg.
struct NotesToErinnaIntent: AppIntent {
    static var title: LocalizedStringResource = "Notizen an Erinna"
    static var description = IntentDescription("Für die Automation „Notizen wird geschlossen“: Erinna liest neue Zeilen aus deinen Notizen und trägt Termine, Aufgaben und Ziele ein. Sie meldet sich nur, wenn sie etwas findet.")
    static var openAppWhenRun = false

    @Parameter(title: "Notizen", inputConnectionBehavior: .connectToPreviousIntentResult)
    var notes: String

    static var parameterSummary: some ParameterSummary {
        Summary("\(\.$notes) an Erinna")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        // höchstens ca. 8.000 Zeichen Neues pro Lauf, damit das erste Mal nicht alle alten Notizen auf einmal kommen
        await AutoIngest.run(text: notes, source: "Notizen", sender: nil, limit: 8000)
        return .result()
    }
}

/// Gemeinsamer Ablauf für alles, was Automationen still an Erinna geben: merken, dass die Quelle läuft,
/// nur neue Zeilen auswerten, jede neue Sache einzeln melden.
enum AutoIngest {
    @MainActor
    static func run(text: String, source: String, sender: String?, limit: Int = 12000) async {
        let src = SourceActivity.normalize(source)
        SourceActivity.mark(src)
        let fresh = String(Novelty.newText(text, source: src).prefix(limit))
        guard !fresh.isEmpty else { return }
        let store = Store.shared
        let before = Set(store.db.items.map(\.id))
        let items = await store.ingest(text: fresh, source: src, sender: sender ?? "")
        let new = items.filter { !before.contains($0.id) }
        if !items.isEmpty { await store.applyCalendarAndReminders() }
        if !new.isEmpty { await Notifications.found(new, from: src) }
    }
}

/// „Erinna: Neues suchen“, z. B. als Automation „WhatsApp wird geschlossen“:
/// liest sofort neue Screenshots und aktualisiert Kalender und Erinnerungen.
struct CheckNowIntent: AppIntent {
    static var title: LocalizedStringResource = "Erinna: Neues suchen"
    static var description = IntentDescription("Erinna liest sofort neue Screenshots und aktualisiert Kalender und Erinnerungen. Ideal als Automation, wenn du WhatsApp, Instagram, Snapchat oder Telegram schließt.")
    static var openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult {
        SourceActivity.mark("Automatik")
        await Store.shared.backgroundCheck()
        return .result()
    }
}
