import Foundation
import SwiftUI
import UIKit

/// Alle Daten der App, lokal auf dem iPhone gespeichert (JSON-Datei im App-Ordner).
@MainActor
final class Store: ObservableObject {
    static let shared = Store()

    @Published var db = Database()
    @Published var deviceEvents: [DeviceEvent] = []
    @Published var macFindings: [MacFinding] = []
    @Published var busy = false
    @Published var lastResult: String?
    /// Einträge, die eine Verschiebung oder Absage angelegt hat (stehen gebliebene Male einer Serie, verschobene
    /// Einzeltermine). Die meldet die Mitteilung „Verschoben“/„Fällt aus“, nicht „Neu eingetragen“.
    var changeCopies: Set<UUID> = []

    private let url: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("erinna.json")
    }()

    /// true, solange die Datei noch nicht gelesen werden konnte (iPhone nach einem Neustart noch nicht entsperrt,
    /// z. B. wenn iOS Erinna wegen eines Ladens im Hintergrund startet). Dann wird nichts gespeichert, sonst wären die Daten weg.
    private var loadPending = false

    init() {
        if let data = try? Data(contentsOf: url) {
            let dec = JSONDecoder()
            dec.dateDecodingStrategy = .iso8601
            if let d = try? dec.decode(Database.self, from: data) { db = d }
        } else if FileManager.default.fileExists(atPath: url.path) {
            loadPending = true
            NotificationCenter.default.addObserver(forName: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil, queue: .main) { _ in
                Task { @MainActor in Store.shared.reloadAfterUnlock() }
            }
        }
        var changed = Planner.rollRecurring(&db.items)
        // Einmalig: Geburtstage aus den Kontakten sind Nebensache (Erinnerung am Vortag und am Tag).
        // Wer einen Geburtstag wichtig findet, stellt ihn in der Detailansicht auf „Wichtig“.
        let migrationKey = "erinna.migration.birthdaysLow"
        if !UserDefaults.standard.bool(forKey: migrationKey) {
            for i in db.items.indices where db.items[i].source == Source.kontakte.rawValue && db.items[i].category == .geburtstag && db.items[i].priority == "normal" {
                db.items[i].priority = "low"
                changed = true
            }
            UserDefaults.standard.set(true, forKey: migrationKey)
        }
        if changed { persist() }
    }

    var settings: Settings {
        get { db.settings }
        set { db.settings = newValue; save() }
    }

    var openItems: [Item] { db.items.filter { $0.status == .open } }

    func digest(ref: String = Day.today()) -> Planner.Digest {
        Planner.digest(items: db.items, name: db.settings.name, ref: ref)
    }

    // MARK: Speichern

    /// Nach dem ersten Entsperren: gespeicherte Daten lesen und behalten, was in der Zwischenzeit dazukam
    func reloadAfterUnlock() {
        guard loadPending, let data = try? Data(contentsOf: url) else { return }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        guard var d = try? dec.decode(Database.self, from: data) else { return }
        let known = Set(d.items.map(\.id))
        d.items += db.items.filter { !known.contains($0.id) }
        let knownMessages = Set(d.messages.map(\.id))
        d.messages += db.messages.filter { !knownMessages.contains($0.id) }
        db = d
        loadPending = false
        save()
    }

    private func persist() {
        guard !loadPending else { return }
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        if let data = try? enc.encode(db) { try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]) }
    }

    private var sideEffects: Task<Void, Never>?

    /// Speichert und plant danach Mitteilungen und Kalender neu (kurz verzögert, damit viele Änderungen gebündelt werden).
    func save() {
        persist()
        sideEffects?.cancel()
        sideEffects = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard let self, !Task.isCancelled else { return }
            await self.refreshSideEffects()
        }
    }

    func refreshSideEffects() async {
        // Vor dem ersten Entsperren (z. B. Start im Hintergrund nach einem Neustart) ist die Liste noch leer:
        // dann nichts neu planen, sonst wären alle Erinnerungen weg und die Läden würden nicht mehr beobachtet
        guard !loadPending else { return }
        await applyCalendarAndReminders()
        loadDeviceEvents()
        await loadMacFindings()
        await scanScreenshots()
    }

    /// Kalender an oder aus. An: jeder erkannte Termin kommt von selbst in den Kalender „Erinna“,
    /// und Termine aus den anderen Kalendern auf dem iPhone erscheinen in Erinna. Aus: Erinnas Einträge wieder entfernen.
    @discardableResult
    func setCalendar(_ on: Bool) async -> Bool {
        if on && !CalendarSync.authorized { _ = await CalendarSync.requestAccess() }
        let ok = on && CalendarSync.authorized
        db.settings.calendarSync = ok
        if ok { db.settings.showDeviceCalendar = true }
        if !on {
            for i in db.items.indices {
                if let id = db.items[i].calendarEventId { CalendarSync.remove(eventId: id); db.items[i].calendarEventId = nil }
            }
        }
        save()
        loadDeviceEvents()
        return ok
    }

    func loadDeviceEvents() {
        guard db.settings.showDeviceCalendar, CalendarSync.authorized else { deviceEvents = []; return }
        let from = Day.date(Day.add(Day.today(), -40)) ?? Date()
        let to = Day.date(Day.add(Day.today(), 365)) ?? Date()
        deviceEvents = CalendarSync.deviceEvents(from: from, to: to)
    }

    // MARK: Nachrichten auswerten

    /// Was eine Auswertung bewirkt hat
    struct Outcome {
        /// Neu eingetragen (oder mit einem vorhandenen, gleichen Eintrag zusammengeführt)
        var created: [Item] = []
        /// Verschiebungen und Absagen an vorhandenen Einträgen (siehe ChangeMatcher)
        var changes: [ChangeMatcher.Record] = []
        /// Erkannte Absagen ohne passenden Eintrag (Titel): Es gab nichts abzusagen
        var unmatched: [String] = []
        /// Verschiebungen und Absagen, bei denen nicht sicher ist, welcher Termin gemeint ist: nichts geändert, nachfragen
        var unsure: [Found] = []

        var isEmpty: Bool { created.isEmpty && changes.isEmpty && unmatched.isEmpty && unsure.isEmpty }

        /// Für den Eingang: alles, was zu der Nachricht gehört (neu, geändert, neuer Einzeltermin)
        var itemIds: [UUID] {
            var ids = created.map(\.id)
            for r in changes { ids += [r.itemId] + r.added }
            var seen = Set<UUID>()
            return ids.filter { seen.insert($0).inserted }
        }

        /// Kurz für Siri, „Kopiert“ und das Zuhören: „Verschoben: 📅 Training – Do · 18:00 statt Di · 18:00“
        var changeLines: [String] {
            changes.map { r in
                let t = ChangeMatcher.text(r)
                return "\(t.title) – \(t.body)"
            } + (notes ?? [])
        }

        /// „„Training“ verschoben? Nicht sicher, welcher Termin gemeint ist – bitte selbst ändern“
        var unsureLines: [String] { unsure.map(ChangeMatcher.unsureLine) }

        /// Für den Eingang: was nicht übernommen wurde (nichts abzusagen, nicht sicher)
        var notes: [String]? {
            let n = unmatched.map { "„\($0)“ fällt aus – dazu steht nichts in Erinna" } + unsureLines
            return n.isEmpty ? nil : n
        }

        /// Für Siri zum Vorlesen, ohne Zeichen: „Training fällt heute um 19:00 aus.“
        var spokenLines: [String] {
            changes.map { ChangeMatcher.spoken($0) }
                + unmatched.map { "\(ReminderText.shortTitle($0)) fällt aus, dazu steht aber nichts in Erinna." }
                + unsure.map { "Bei \(ReminderText.shortTitle($0.title)) bin ich nicht sicher, welcher Termin gemeint ist. Bitte selbst ändern." }
        }
    }

    /// Text (und optional Fotos/PDFs) auswerten und die erkannten Einträge speichern.
    /// `explicit`: selbst eingetippt oder gezielt geteilt. Das kommt immer an, auch von einem Absender,
    /// bei dem Erinna sonst aus „Falsch erkannt“ gelernt hat, leise zu sein oder nichts mehr einzutragen.
    @discardableResult
    func ingest(text: String, source: String, sender: String = "", attachments: [Attachment] = [], label: String? = nil,
                keepEmpty: Bool = true, explicit: Bool = false) async -> [Item] {
        await ingestOutcome(text: text, source: source, sender: sender, attachments: attachments, label: label,
                            keepEmpty: keepEmpty, explicit: explicit).created
    }

    /// Wie `ingest`, mit allem, was dabei passiert ist. Verschiebungen und Absagen sind danach schon übernommen,
    /// Kalender und Erinnerungen neu geplant und gemeldet (siehe `reportChanges`).
    @discardableResult
    /// `shownInApp`: Das Ergebnis steht gleich auf dem Bildschirm (mit „Rückgängig“, siehe AddView), dann keine Mitteilung.
    func ingestOutcome(text: String, source: String, sender: String = "", attachments: [Attachment] = [], label: String? = nil,
                       keepEmpty: Bool = true, explicit: Bool = false, shownInApp: Bool = false) async -> Outcome {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || !attachments.isEmpty else { return Outcome() }
        busy = true
        defer { busy = false }
        var message = InboxMessage(source: source, sender: sender, text: trimmed.isEmpty ? (label ?? "(Anhang)") : trimmed, hasAttachment: !attachments.isEmpty)
        // Die offenen Termine mit Kennung (E1, E2 …): Daran erkennt die KI, welcher Termin verschoben wird oder ausfällt.
        // Sie sieht davon nur die, die zur Nachricht passen (siehe Extractor, ChangeMatcher.relevant).
        let shown = ChangeMatcher.known(items: db.items, sender: sender, today: Day.today())
        let result = await Extractor.extract(text: trimmed, source: source, sender: sender, attachments: attachments,
                                             model: db.settings.model, known: shown)
        message.extractor = result.extractor
        let out = add(result.items, source: source, sender: sender, messageId: message.id, explicit: explicit, shown: shown)
        message.itemIds = out.itemIds
        message.notes = out.notes
        // Automationen (z. B. jede iMessage): nur Nachrichten mit Fund kommen in den Eingang (auch „nicht sicher“ und
        // „nichts abzusagen“, damit man dort nachsehen kann)
        if keepEmpty || !out.isEmpty {
            db.messages.insert(message, at: 0)
            if db.messages.count > 500 { db.messages = Array(db.messages.prefix(500)) }
        }
        save()
        let lines = out.created.map { "\($0.category.emoji) \($0.title)" } + out.changeLines
        lastResult = lines.isEmpty ? "Nichts Erinnerungswürdiges gefunden." : lines.joined(separator: "\n")
        await reportChanges(out.changes, unsure: out.unsure, shownInApp: shownInApp)
        return out
    }

    /// Fügt erkannte Einträge hinzu und führt Doppelte zusammen. `explicit` siehe `ingest`.
    /// Verschiebungen und Absagen (z. B. aus Telegram oder einem WhatsApp-Export) werden übernommen und gleich gemeldet.
    @discardableResult
    func addItems(_ found: [Found], source: String, sender: String = "", messageId: UUID? = nil, explicit: Bool = false,
                  shownInApp: Bool = false) -> Outcome {
        let out = add(found, source: source, sender: sender, messageId: messageId, explicit: explicit)
        if !out.changes.isEmpty || !out.unsure.isEmpty {
            Task { await self.reportChanges(out.changes, unsure: out.unsure, shownInApp: shownInApp) }
        }
        return out
    }

    /// Erst die neuen Einträge, dann Verschiebungen und Absagen: So findet „Treffen verschoben auf Sonntag“ auch das
    /// „Treffen am Samstag“ von drei Zeilen weiter oben im selben Chat-Export. `shown`: die offenen Termine, die die KI
    /// mit Kennung gesehen hat (siehe `ingestOutcome`).
    func add(_ found: [Found], source: String, sender: String = "", messageId: UUID? = nil, explicit: Bool = false,
             shown: [ChangeMatcher.Known] = []) -> Outcome {
        var out = Outcome()
        // Ein Tag für den ganzen Durchlauf (auch kurz vor Mitternacht)
        let today = Day.today()
        let before = Set(db.items.map(\.id))
        let all = found.map(\.sanitized).filter { !$0.title.isEmpty }
        for f in all where !ChangeMatcher.isAction(f) {
            if let i = addOne(f, source: source, sender: sender, messageId: messageId, explicit: explicit) { out.created.append(i) }
        }
        let actions = all.filter(ChangeMatcher.isAction)
        if !actions.isEmpty {
            let res = ChangeMatcher.resolve(actions, shown: shown, items: db.items, sender: sender, today: today)
            var items = db.items
            // Die neuen Einzeltermine behalten die Herkunft der Serie: „Falsch erkannt“ bei dieser Nachricht soll nicht
            // die echten Trainings ausblenden. Im Eingang stehen sie trotzdem darunter (Outcome.itemIds).
            out.changes = ChangeMatcher.apply(res.pairs, to: &items, today: today)
            db.items = items
            // Nicht sicher, welcher gemeint ist: nichts ändern, nachfragen
            out.unsure = res.unsure
            // Nicht zuzuordnen: Eine Verschiebung mit Tag wird ein neuer Eintrag (der neue Termin stimmt ja),
            // eine Absage bleibt ein Hinweis (es gibt nichts abzusagen)
            for f in res.rest {
                if ChangeMatcher.isChange(f), f.date != nil {
                    var g = f
                    g.action = nil
                    g.ref = nil
                    g.old_date = nil
                    if let i = addOne(g, source: source, sender: sender, messageId: messageId, explicit: explicit) { out.created.append(i) }
                } else if ChangeMatcher.isCancel(f) {
                    out.unmatched.append(f.title)
                }
            }
            // Dieselbe Verschiebung zusätzlich als neuer Eintrag geliefert: Der neue fällt wieder weg
            let fresh = out.created.filter { !before.contains($0.id) }
            let drop = ChangeMatcher.duplicates(of: out.changes, created: fresh, items: db.items)
            if !drop.isEmpty {
                db.items.removeAll { drop.contains($0.id) }
                out.created.removeAll { drop.contains($0.id) }
            }
            // Erst in dieser Nachricht angelegt und gleich wieder geändert (Chat-Export: „Treffen Samstag“ … „doch
            // Sonntag“): einfach ein neuer Eintrag mit dem letzten Stand, keine Verschiebung zum Melden. Gleich wieder
            // abgesagt: nichts Neues.
            for r in out.changes where !before.contains(r.itemId) {
                if r.after.status != .open { out.created.removeAll { $0.id == r.itemId } }
                out.created += db.items.filter { r.added.contains($0.id) }
            }
            out.changes.removeAll { !before.contains($0.itemId) }
            // Ein vorhandener Eintrag, den die Nachricht auch nennt und ändert, steht nur bei den Änderungen
            let changed = Set(out.changes.map(\.itemId))
            out.created.removeAll { changed.contains($0.id) }
            changeCopies.formUnion(out.changes.flatMap(\.added))
        }
        _ = Planner.rollRecurring(&db.items, ref: today)
        // Jeder Eintrag einmal und so, wie er jetzt dasteht (zwei gleiche Funde landen im selben Eintrag)
        var seen = Set<UUID>()
        out.created = out.created.compactMap { c in
            guard seen.insert(c.id).inserted else { return nil }
            return db.items.first { $0.id == c.id }
        }
        save()
        return out
    }

    /// Ein erkannter Eintrag: neu anlegen oder mit einem vorhandenen, gleichen zusammenführen. nil = aus „Falsch erkannt“
    /// gelernt, von diesem Absender nichts mehr.
    private func addOne(_ f: Found, source: String, sender: String, messageId: UUID?, explicit: Bool) -> Item? {
        let byUid = f.uid.flatMap { uid in db.items.firstIndex { $0.uid == uid } }
        let dupe = byUid ?? db.items.firstIndex { i in
            i.status == .open && i.type == f.type && Planner.similar(i.title, f.title) >= 0.75 && (i.date == nil || f.date == nil || i.date == f.date)
        }
        if let idx = dupe {
            var i = db.items[idx]
            if byUid == nil {
                i.mentions += 1
                if !i.sources.contains(source) { i.sources.append(source) }
            } else {
                i.title = f.title; i.date = f.date; i.time = f.time; i.endTime = f.end_time
            }
            if i.date == nil, let d = f.date { i.date = d; i.dateKind = f.date_kind ?? "exact" }
            if i.time == nil, let t = f.time { i.time = t }
            i.updatedAt = Date()
            db.items[idx] = i
            return i
        }
        let cat = f.category ?? (f.type == .goal ? .ziel : f.type == .event ? .termin : .aufgabe)
        // Gelernt aus „Falsch erkannt“: von diesem Absender nur noch leise oder gar nicht mehr (außer selbst Gegebenes)
        let verdict: FeedbackVerdict = explicit ? .normal : FeedbackMemory().verdict(source: source, sender: sender, category: cat.rawValue)
        if verdict == .skip { return nil }
        var item = Item(uid: f.uid, type: f.type, category: cat, title: f.title, details: f.details ?? "", date: f.date, time: f.time,
                        endTime: f.end_time, dateKind: f.date_kind ?? (f.date == nil ? "none" : "exact"), recurrence: f.recurrence ?? "none",
                        priority: f.priority ?? "normal", goalAmount: f.goal_amount_eur, confidence: f.confidence ?? 1, quote: f.quote ?? "",
                        source: source, sources: [source], sender: sender, messageId: messageId)
        if verdict == .quiet { item.priority = "low" }
        db.items.append(item)
        return item
    }

    /// Verschiebungen und Absagen melden: Kalender und Erinnerungen gleich neu planen (Automationen und Kurzbefehle warten
    /// darauf, sonst kämen Erinnerungen zur alten Zeit), alte Mitteilungen mit der alten Zeit wegräumen, dann eine
    /// Mitteilung mit „Rückgängig“ (auch bei offener App, z. B. beim Zuhören oder „Kopiert“). Steht das Ergebnis schon
    /// auf dem Bildschirm (`shownInApp`), keine Mitteilung. Ohne erlaubte Mitteilungen ein kurzer Hinweis in der App.
    /// `unsure`: nicht sicher, welcher Termin gemeint ist, dafür eine Mitteilung „Bitte prüfen“.
    func reportChanges(_ records: [ChangeMatcher.Record], unsure: [Found] = [], shownInApp: Bool = false) async {
        guard !records.isEmpty || !unsure.isEmpty else { return }
        if !records.isEmpty { await applyCalendarAndReminders() }
        guard !shownInApp else { return }
        let posted = await ReminderScheduler.announceChanges(records, unsure: unsure)
        if !posted && UIApplication.shared.applicationState == .active {
            let first = records.first.map { ChangeMatcher.text($0).title } ?? unsure.first.map(ChangeMatcher.unsureLine)
            Toast.shared.show(records.count + unsure.count == 1 ? (first ?? "") : "\(records.count + unsure.count) Termine geändert oder unklar")
        }
    }

    /// „Rückgängig“ bei einer Verschiebung oder Absage. Nur, wenn der Eintrag noch so dasteht, wie die Nachricht ihn
    /// geändert hat. false = inzwischen anders, dann bleibt alles, wie es ist.
    @discardableResult
    func undoChange(_ r: ChangeMatcher.Record) -> Bool {
        var items = db.items
        let res = ChangeMatcher.undo(r, items: &items)
        guard res.done else { return false }
        for ev in res.removed.compactMap(\.calendarEventId) { CalendarSync.remove(eventId: ev) }
        db.items = items
        save()
        return true
    }

    // MARK: Ändern

    func update(_ item: Item) {
        guard let idx = db.items.firstIndex(where: { $0.id == item.id }) else { return }
        var i = item
        i.updatedAt = Date()
        db.items[idx] = i
        save()
    }

    /// `learn: false` z. B. bei „Fällt aus“: richtig erkannt, nur abgesagt – daraus lernt Erinna nichts
    func setStatus(_ id: UUID, _ status: ItemStatus, learn: Bool = true) {
        guard let idx = db.items.firstIndex(where: { $0.id == id }) else { return }
        // Erinna lernt mit: „Falsch erkannt“ zählt gegen den Absender, Erledigtes dafür
        if learn && db.items[idx].status == .open && status == .dismissed { FeedbackMemory().recordWrong(db.items[idx]) }
        if learn && db.items[idx].status == .open && status == .done { FeedbackMemory().recordKept(db.items[idx]) }
        // „Wieder öffnen“ nach „Falsch erkannt“ oder „Ist nichts für mich“: war doch richtig, das zählt wieder dafür
        if learn && db.items[idx].status == .dismissed && status == .open { FeedbackMemory().recordKept(db.items[idx]) }
        db.items[idx].status = status
        db.items[idx].updatedAt = Date()
        // Geburtstage & Co.: nach "erledigt" aufs nächste Mal schieben. Nur diesen Eintrag und vom echten Datum aus:
        // früher wurde erst ein Tag abgezogen (Geburtstag nächstes Jahr 1 Tag zu früh, Wochentermin am falschen Tag)
        // und alle anderen Wiederkehrenden von heute gleich mitgeschoben (z. B. das Training heute Abend).
        if status == .done, db.items[idx].recurrence != "none", let d = db.items[idx].date, d <= Day.today() {
            var one = [db.items[idx]]
            _ = Planner.rollRecurring(&one, ref: Day.add(Day.today(), 1))
            db.items[idx] = one[0]
        }
        save()
    }

    /// „Fällt aus“: richtig erkannt, nur abgesagt (Erinna lernt daraus nichts). Bei Wiederkehrendem (Training jeden
    /// Dienstag, Geburtstag) fällt nur dieses Mal aus und der Eintrag springt aufs nächste Mal; sonst wären die ganze
    /// Reihe und alle künftigen Kalendereinträge weg.
    func cancelOnce(_ id: UUID) {
        guard let idx = db.items.firstIndex(where: { $0.id == id }) else { return }
        var one = [db.items[idx]]
        guard let d = one[0].date, Planner.rollRecurring(&one, ref: Day.add(d, 1)) else {
            setStatus(id, .dismissed, learn: false)
            return
        }
        one[0].snoozedUntil = nil
        one[0].updatedAt = Date()
        db.items[idx] = one[0]
        save()
    }

    func snooze(_ id: UUID, days: Int = 1) {
        guard let idx = db.items.firstIndex(where: { $0.id == id }) else { return }
        db.items[idx].snoozedUntil = Day.add(Day.today(), days)
        save()
    }

    func delete(_ id: UUID) {
        if let idx = db.items.firstIndex(where: { $0.id == id }) {
            if let ev = db.items[idx].calendarEventId { CalendarSync.remove(eventId: ev) }
            db.items.remove(at: idx)
        }
        save()
    }

    /// Was zu einer Nachricht gehört: daraus Eingetragenes und, was sie verschoben oder abgesagt hat
    func items(for messageId: UUID) -> [Item] {
        let listed = Set(db.messages.first { $0.id == messageId }?.itemIds ?? [])
        return db.items.filter { $0.messageId == messageId || listed.contains($0.id) }
    }

    /// Geschenk-Erinnerung eine Woche vor wichtigen Geburtstagen (siehe GiftPlanner). Räumt auch wieder auf: Passt eine
    /// offene Geschenk-Erinnerung nicht mehr (Schalter aus, Geburtstag weg, ausgetragen, Nebensache oder vorbei), verschwindet
    /// sie. Sie kommt wieder, sobald es wieder passt (Schalter an, Geburtstag wieder geöffnet oder wieder „Wichtig“).
    private func addGiftReminders() {
        guard !loadPending else { return }
        let today = Day.today()
        let stored = Set(UserDefaults.standard.stringArray(forKey: GiftPlanner.madeKey) ?? [])
        var made = stored
        let stale = GiftPlanner.stale(items: db.items, today: today, enabled: db.settings.giftReminders)
        if !stale.isEmpty {
            for (g, mayReturn) in stale {
                if let ev = g.calendarEventId { CalendarSync.remove(eventId: ev) }
                if mayReturn, let uid = g.uid { made.remove(uid) }
            }
            let ids = Set(stale.map { $0.item.id })
            db.items.removeAll { ids.contains($0.id) }
        }
        let gifts = db.settings.giftReminders ? GiftPlanner.needed(items: db.items, today: today, alreadyMade: made) : []
        guard !stale.isEmpty || !gifts.isEmpty else { return }
        db.items += gifts
        made.formUnion(gifts.compactMap(\.uid))
        if made != stored {
            // nur Einträge für dieses und kommende Jahre behalten (uid endet auf „-Jahr“), ältere braucht niemand mehr
            let year = today.prefix(4)
            let keep = made.filter { $0.suffix(4) >= year }.sorted().suffix(500)
            UserDefaults.standard.set(Array(keep), forKey: GiftPlanner.madeKey)
        }
        persist()
        // Kommt eine Geschenk-Erinnerung im Hintergrund dazu, sagt Erinna Bescheid (wie bei allem Neuen, nachts erst morgens)
        if !gifts.isEmpty { Task { await Notifications.found(gifts, from: "Erinna") } }
    }

    /// iPhone-Kalender ohne das, was Erinna schon selbst als Eintrag zeigt (z. B. Geburtstage aus den Kontakten
    /// oder Termine, die auch im eigenen Kalender stehen). Sonst stünde in den Listen alles doppelt.
    var visibleDeviceEvents: [DeviceEvent] {
        // Nur Einträge, die „Als Nächstes“ auch zeigt: offene und heute erledigte. Wer einen Termin schon Tage vorher
        // auf „Erledigt“ tippt (um die Erinnerungen loszuwerden), sieht ihn sonst gar nicht mehr, obwohl er im Kalender steht.
        deviceEventsExcept(db.items.filter { $0.status == .open || ($0.status == .done && Day.cal.isDateInToday($0.updatedAt)) })
    }

    /// Für die Kalender-Ansicht: Sie zeigt auch Erledigtes (durchgestrichen), darum gegen alles außer Ausgetragenem
    var calendarDeviceEvents: [DeviceEvent] {
        deviceEventsExcept(db.items.filter { $0.status != .dismissed })
    }

    /// iPhone-Termine, die nicht schon als einer dieser Einträge dastehen (Conflicts.sameEvent, auch Wiederholungen)
    func deviceEventsExcept(_ shown: [Item]) -> [DeviceEvent] {
        let dated = shown.filter { $0.date != nil }
        let repeating = dated.filter { $0.recurrence == "weekly" || $0.recurrence == "monthly" }
        let byMonthDay = Dictionary(grouping: dated.filter { $0.recurrence != "weekly" && $0.recurrence != "monthly" }) {
            String($0.date!.suffix(5))
        }
        return deviceEvents.filter { e in
            let candidates = (byMonthDay[String(e.day.suffix(5))] ?? []) + repeating
            return !candidates.contains { Conflicts.sameEvent(title: e.title, start: e.start, allDay: e.allDay, as: $0) }
        }
    }

    /// Kalender, Erinnerungen, Geschenke und Läden auf den neuesten Stand bringen. Kurzbefehle und Automationen
    /// warten direkt darauf: Sonst kann iOS die App anhalten, bevor das kurz verzögerte Neuplanen nach `save()` lief,
    /// und Kalendereintrag und Erinnerung kämen erst beim nächsten Öffnen.
    func applyCalendarAndReminders() async {
        guard !loadPending else { return }   // siehe refreshSideEffects
        addGiftReminders()
        if db.settings.calendarSync && CalendarSync.authorized {
            var items = db.items
            CalendarSync.sync(items: &items)
            if items != db.items { db.items = items; persist() }
        }
        await Notifications.reschedule(items: db.items, settings: db.settings)
        // Einkaufen unterwegs: nur Läden beobachten, solange es etwas zu besorgen gibt (spart Akku)
        ShoppingRadar.shared.refresh()
    }

    /// Termine, die sich mit diesem überschneiden (Erinna und iPhone-Kalender)
    func conflicts(for item: Item) -> [TimeSlot] {
        let calendar = deviceEvents.compactMap { e -> TimeSlot? in
            e.allDay ? nil : TimeSlot(id: e.id, title: e.title, start: e.start, end: e.end)
        }
        return Conflicts.find(for: item, items: db.items, calendar: calendar)
    }

    func deleteMessage(_ id: UUID) {
        db.messages.removeAll { $0.id == id }
        save()
    }

    // MARK: Kontakte, Demo, Zurücksetzen

    func importBirthdays() async -> String {
        do {
            let found = try await ContactsImport.birthdays()
            let created = addItems(found, source: Source.kontakte.rawValue).created
            return created.isEmpty ? "Keine Geburtstage in deinen Kontakten gefunden." : "\(created.count) Geburtstage übernommen."
        } catch {
            return "Kein Zugriff auf Kontakte. Du kannst ihn in den iPhone-Einstellungen → Erinna erlauben."
        }
    }

    func seedDemo() async {
        let t = Day.today()
        func dm(_ n: Int) -> String {
            let d = Day.add(t, n).split(separator: "-").compactMap { Int($0) }
            return "\(d[2]).\(d[1])."
        }
        let samples: [(String, String, String)] = [
            ("WhatsApp", "Papa", "Ja, wir müssen Reifen wechseln. Am besten diese Woche noch."),
            ("Telegram", "Mama", "Du musst noch Wasser holen gehen!"),
            ("Notizen", "", "\(dm(3)) Arzttermin um 10:15 bei Dr. Weber"),
            ("Notizen", "", "Ziel: Auto kaufen bis November, 30.000 Euro"),
            ("E-Mail", "Stadtwerke", "Betreff: Ihre Rechnung\n\nRechnung Nr. 4711: Bitte zahlen Sie 84,20 € bis zum \(dm(9))"),
            ("E-Mail", "DHL", "Betreff: Ihre Sendung kommt\n\nIhre Sendung wird voraussichtlich am \(dm(1)) zugestellt."),
            ("E-Mail", "Lufthansa", "Betreff: Buchungsbestätigung\n\nDein Flug LH1300 nach Istanbul am \(dm(21)) um 07:35"),
            ("WhatsApp", "Lisa", "Treffen am Samstag um 19:30 bei mir, bring Getränke mit"),
            ("WhatsApp", "Ali", "Bro, hast du GTA schon durch? 😂"),
        ]
        for s in samples {
            // Demo immer offline erkennen, damit kein Guthaben verbraucht wird
            let found = Extractor.heuristic(s.2, ref: t)
            var msg = InboxMessage(source: s.0, sender: s.1, text: s.2)
            msg.extractor = "Regel-Erkennung"
            msg.itemIds = addItems(found, source: s.0, sender: s.1, messageId: msg.id, explicit: true).itemIds
            db.messages.insert(msg, at: 0)
        }
        db.settings.seeded = true
        save()
    }

    func resetAll() {
        for i in db.items { if let ev = i.calendarEventId { CalendarSync.remove(eventId: ev) } }
        let s = db.settings
        db = Database()
        db.settings = s
        save()
    }
}
