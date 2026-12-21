import Foundation
import UIKit
import TDLibFramework

// Telegram über die offizielle Telegram-Bibliothek TDLib: einmal mit der eigenen Nummer anmelden,
// danach liest Erinna neue Nachrichten von selbst mit (beim Öffnen, im Hintergrund, nach jedem Chat).
// Erinna schreibt nichts, markiert nichts als gelesen und lässt Kanäle, Bots und geheime Chats aus.

// MARK: - Kennung der App bei Telegram (my.telegram.org)

enum TelegramConfig {
    /// Für die Store-Version hier api_id und api_hash der Erinna-App eintragen (nicht in den Vault oder Chat kopieren).
    /// Solange das leer ist, trägt man beides einmal in Erinna ein (liegt dann im Schlüsselbund).
    static let builtInApiId = ""
    static let builtInApiHash = ""

    static var builtIn: Bool { !builtInApiId.isEmpty && !builtInApiHash.isEmpty }
    static var apiId: Int32 { Int32(builtInApiId) ?? Int32(Keychain.get("tg_api_id") ?? "") ?? 0 }
    static var apiHash: String { builtIn ? builtInApiHash : (Keychain.get("tg_api_hash") ?? "") }
    static var configured: Bool { apiId != 0 && apiHash.count >= 16 }
}

// MARK: - JSON-Helfer

enum TD {
    static func json(_ o: [String: Any]) -> String? {
        guard let d = try? JSONSerialization.data(withJSONObject: o) else { return nil }
        return String(data: d, encoding: .utf8)
    }
    static func parse(_ s: String) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: Data(s.utf8))) as? [String: Any]
    }
    static func error(_ m: String) -> [String: Any] { ["@type": "error", "code": 0, "message": m] }
    static func type(_ o: [String: Any]?) -> String { o?["@type"] as? String ?? "" }
    static func obj(_ o: [String: Any]?, _ k: String) -> [String: Any]? { o?[k] as? [String: Any] }
    static func int(_ o: [String: Any]?, _ k: String) -> Int64 {
        if let n = o?[k] as? NSNumber { return n.int64Value }
        if let s = o?[k] as? String { return Int64(s) ?? 0 }
        return 0
    }
    /// Text aus einem String oder einem formattedText-Objekt
    static func text(_ o: [String: Any]?, _ k: String) -> String? {
        if let s = o?[k] as? String { return s }
        return obj(o, k)?["text"] as? String
    }
}

// MARK: - TDLib-Anbindung

/// Dünne Hülle um TDLibs JSON-Schnittstelle. Ein eigener Thread holt alle Antworten und Updates ab.
final class TDHub: @unchecked Sendable {
    static let shared = TDHub()

    private let lock = NSLock()
    private var waiting: [String: CheckedContinuation<String, Never>] = [:]
    private var counter = 0
    private var client: Int32 = 0
    /// Updates (nur Anmeldestatus) als JSON-Text; wird vom TDLib-Thread aufgerufen.
    private var authHandler: (@Sendable (String) -> Void)?

    func onAuthUpdate(_ handler: @escaping @Sendable (String) -> Void) {
        lock.lock(); authHandler = handler; lock.unlock()
    }

    private init() {
        _ = td_execute(#"{"@type":"setLogVerbosityLevel","new_verbosity_level":1}"#)
        client = td_create_client_id()
        let t = Thread { [unowned self] in self.loop() }
        t.name = "erinna.tdlib"
        t.qualityOfService = .utility
        t.start()
    }

    /// Nach „authorizationStateClosed“ braucht TDLib einen neuen Client.
    func renew() {
        lock.lock(); client = td_create_client_id(); lock.unlock()
    }

    private func loop() {
        while true {
            guard let p = td_receive(2.0) else { continue }
            route(String(cString: p))
        }
    }

    private func route(_ s: String) {
        // Nur Antworten auf eigene Anfragen und den Anmeldestatus auswerten, alle anderen Updates überspringen
        if !s.contains("\"@extra\"") && !s.contains("\"updateAuthorizationState\"") { return }
        guard let obj = TD.parse(s) else { return }
        if let extra = obj["@extra"] as? String {
            lock.lock(); let c = waiting.removeValue(forKey: extra); lock.unlock()
            c?.resume(returning: s)
            return
        }
        lock.lock(); let current = client; let handler = authHandler; lock.unlock()
        if let c = obj["@client_id"] as? NSNumber, c.int32Value != current { return }
        if TD.type(obj) == "updateAuthorizationState" { handler?(s) }
    }

    /// Anfrage schicken und auf die Antwort warten (höchstens `timeout` Sekunden).
    func send(_ query: [String: Any], timeout: Double = 20) async -> [String: Any] {
        lock.lock(); counter += 1; let extra = "e\(counter)"; let current = client; lock.unlock()
        var q = query
        q["@extra"] = extra
        guard let json = TD.json(q) else { return TD.error("Anfrage unlesbar") }
        let text: String = await withCheckedContinuation { (c: CheckedContinuation<String, Never>) in
            lock.lock(); waiting[extra] = c; lock.unlock()
            td_send(current, json)
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { [weak self] in
                guard let self else { return }
                self.lock.lock(); let c = self.waiting.removeValue(forKey: extra); self.lock.unlock()
                c?.resume(returning: #"{"@type":"error","code":408,"message":"Zeitüberschreitung"}"#)
            }
        }
        return TD.parse(text) ?? TD.error("Antwort unlesbar")
    }
}

// MARK: - Anmeldung und Lesen

@MainActor
final class Telegram: ObservableObject {
    static let shared = Telegram()

    enum Step: Equatable {
        case needsKeys            // api_id / api_hash fehlen
        case off
        case connecting
        case phone                // Telefonnummer eingeben
        case code(String)         // Code eingeben (Hinweis, wohin er kam)
        case password(String)     // Passwort der zweistufigen Bestätigung (Hinweis)
        case email                // Telegram verlangt eine E-Mail-Adresse
        case emailCode(String)    // Code aus der E-Mail (Muster der Adresse)
        case ready
        case failed(String)
    }

    struct Line { var id: Int64; var date: String; var time: String; var sender: String; var text: String }
    struct Result { var chats = 0; var messages = 0; var created: [Item] = []; var changed = 0 }

    @Published var step: Step = .off
    @Published var me = ""
    @Published var info: String?
    @Published var working = false
    @Published var lastSync: Date? = UserDefaults.standard.object(forKey: "erinna.tg.lastSync") as? Date
    @Published var lastSummary = UserDefaults.standard.string(forKey: "erinna.tg.lastSummary") ?? ""

    static let seenKey = "erinna.tg.seen"

    /// War schon einmal angemeldet: dann liest Erinna im Hintergrund von selbst.
    var linked: Bool {
        get { UserDefaults.standard.bool(forKey: "erinna.tg.linked") }
        set { UserDefaults.standard.set(newValue, forKey: "erinna.tg.linked"); objectWillChange.send() }
    }
    var readMutedGroups: Bool {
        get { UserDefaults.standard.bool(forKey: "erinna.tg.readMuted") }
        set { UserDefaults.standard.set(newValue, forKey: "erinna.tg.readMuted"); objectWillChange.send() }
    }

    private var started = false
    private var paramsSent = false
    private var retriedDatabase = false
    private var syncing = false
    private var myId: Int64 = 0
    private var users: [Int64: [String: Any]] = [:]

    // MARK: Start

    func start() {
        guard TelegramConfig.configured else { step = .needsKeys; return }
        guard !started else { return }
        started = true
        step = .connecting
        let hub = TDHub.shared
        hub.onAuthUpdate { @Sendable text in
            Task { @MainActor in Telegram.shared.handleUpdate(text) }
        }
        Task {
            let r = await hub.send(["@type": "getAuthorizationState"])
            handleAuthState(r)
        }
    }

    /// Nach einem Fehler oder neuen Zugangsdaten: TDLib schließen, danach startet Erinna neu.
    func retry() {
        info = nil
        if started {
            Task { _ = await TDHub.shared.send(["@type": "close"], timeout: 10) }
        } else {
            start()
        }
    }

    private func handleUpdate(_ text: String) {
        guard let u = TD.parse(text) else { return }
        handleAuthState(TD.obj(u, "authorization_state"))
    }

    private func handleAuthState(_ s: [String: Any]?) {
        switch TD.type(s) {
        case "authorizationStateWaitTdlibParameters":
            guard !paramsSent else { return }
            paramsSent = true
            Task { await sendParameters() }
        case "authorizationStateWaitPhoneNumber":
            if linked { linked = false } // Sitzung wurde beendet (z. B. in Telegram unter Geräte)
            step = .phone
        case "authorizationStateWaitCode":
            step = .code(codeHint(TD.obj(s, "code_info")))
        case "authorizationStateWaitPassword":
            step = .password((s?["password_hint"] as? String) ?? "")
        case "authorizationStateWaitEmailAddress":
            step = .email
        case "authorizationStateWaitEmailCode":
            step = .emailCode((TD.obj(s, "code_info")?["email_address_pattern"] as? String) ?? "")
        case "authorizationStateWaitRegistration":
            step = .failed("Zu dieser Nummer gibt es noch kein Telegram-Konto. Lege es zuerst in der Telegram-App an.")
        case "authorizationStateWaitOtherDeviceConfirmation":
            step = .failed("Bitte bestätige die Anmeldung in der Telegram-App und versuche es dann nochmal.")
        case "authorizationStateReady":
            step = .ready
            linked = true
            info = nil
            Task {
                // nicht als „online“ erscheinen, nur weil Erinna im Hintergrund liest
                _ = await TDHub.shared.send(["@type": "setOption", "name": "online", "value": ["@type": "optionValueBoolean", "value": false]])
                await loadMe()
            }
        case "authorizationStateLoggingOut", "authorizationStateClosing":
            step = .connecting
        case "authorizationStateClosed":
            started = false
            paramsSent = false
            TDHub.shared.renew()
            step = .off
            start()
        default:
            break
        }
    }

    private func sendParameters() async {
        let fm = FileManager.default
        let db = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("tdlib", isDirectory: true)
        let files = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("tdlib-files", isDirectory: true)
        try? fm.createDirectory(at: db, withIntermediateDirectories: true)
        try? fm.createDirectory(at: files, withIntermediateDirectories: true)
        var key = Keychain.get("tg_db_key") ?? ""
        if key.isEmpty {
            var bytes = [UInt8](repeating: 0, count: 32)
            _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
            key = Data(bytes).base64EncodedString()
            Keychain.set("tg_db_key", key)
        }
        let r = await TDHub.shared.send([
            "@type": "setTdlibParameters",
            "use_test_dc": false,
            "database_directory": db.path,
            "files_directory": files.path,
            "database_encryption_key": key,
            "use_file_database": false,
            "use_chat_info_database": true,
            "use_message_database": true,
            "use_secret_chats": false,
            "api_id": Int(TelegramConfig.apiId),
            "api_hash": TelegramConfig.apiHash,
            "system_language_code": "de",
            "device_model": "Erinna (iPhone)",
            "system_version": UIDevice.current.systemVersion,
            "application_version": (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.0",
        ], timeout: 30)
        guard TD.type(r) == "error" else { return }
        let m = ((r["message"] as? String) ?? "").lowercased()
        if !retriedDatabase && (m.contains("encrypt") || m.contains("database")) {
            // Datenbank passt nicht mehr zum Schlüssel: einmal frisch anlegen (man meldet sich dann neu an)
            retriedDatabase = true
            try? fm.removeItem(at: db)
            Keychain.set("tg_db_key", "")
            await sendParameters()
            return
        }
        paramsSent = false
        step = .failed(nice(r))
    }

    private func codeHint(_ info: [String: Any]?) -> String {
        switch TD.type(TD.obj(info, "type")) {
        case "authenticationCodeTypeTelegramMessage":
            return "Telegram hat dir den Code in der Telegram-App geschickt (Chat „Telegram“). Kurz in Telegram nachsehen und hier eingeben."
        case "authenticationCodeTypeSms", "authenticationCodeTypeSmsWord", "authenticationCodeTypeSmsPhrase",
             "authenticationCodeTypeFirebaseIos", "authenticationCodeTypeFirebaseAndroid":
            return "Der Code kommt per SMS."
        case "authenticationCodeTypeCall", "authenticationCodeTypeFlashCall", "authenticationCodeTypeMissedCall":
            return "Telegram ruft dich an und nennt dir den Code."
        case "authenticationCodeTypeFragment":
            return "Den Code findest du auf fragment.com."
        default:
            return "Gib den Code ein, den Telegram dir geschickt hat."
        }
    }

    // MARK: Eingaben

    func saveKeys(id: String, hash: String) {
        let i = id.filter(\.isNumber)
        let h = hash.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Int32(i) != nil, h.count >= 16 else {
            info = "Bitte api_id (nur Ziffern) und api_hash (32 Zeichen) von my.telegram.org einfügen."
            return
        }
        Keychain.set("tg_api_id", i)
        Keychain.set("tg_api_hash", h)
        info = nil
        retry()
    }

    func submitPhone(_ raw: String) async {
        var phone = raw.filter { "+0123456789".contains($0) }
        if phone.hasPrefix("00") { phone = "+" + phone.dropFirst(2) }
        if phone.hasPrefix("0") { phone = "+49" + phone.dropFirst() } // deutsche Nummer ohne Vorwahl
        guard phone.count >= 8 else { info = "Bitte die Nummer mit Ländervorwahl eingeben, z. B. +49 170 1234567."; return }
        await run(["@type": "setAuthenticationPhoneNumber", "phone_number": phone])
    }

    func submitCode(_ c: String) async {
        await run(["@type": "checkAuthenticationCode", "code": c.filter(\.isNumber)])
    }

    func submitPassword(_ p: String) async {
        await run(["@type": "checkAuthenticationPassword", "password": p])
    }

    func submitEmail(_ e: String) async {
        await run(["@type": "setAuthenticationEmailAddress", "email_address": e.trimmingCharacters(in: .whitespaces)])
    }

    func submitEmailCode(_ c: String) async {
        await run(["@type": "checkAuthenticationEmailCode",
                   "code": ["@type": "emailAddressAuthenticationCode", "code": c.trimmingCharacters(in: .whitespaces)]])
    }

    func logout() async {
        working = true
        _ = await TDHub.shared.send(["@type": "logOut"], timeout: 15)
        working = false
        linked = false
        me = ""
        UserDefaults.standard.removeObject(forKey: Telegram.seenKey)
        UserDefaults.standard.removeObject(forKey: "erinna.tg.since")
    }

    private func run(_ q: [String: Any]) async {
        working = true
        info = nil
        let r = await TDHub.shared.send(q, timeout: 30)
        working = false
        if TD.type(r) == "error" { info = nice(r) }
        // weiter geht es über updateAuthorizationState
    }

    func nice(_ e: [String: Any]) -> String {
        let m = (e["message"] as? String) ?? ""
        if m.contains("PHONE_NUMBER_INVALID") { return "Diese Nummer kennt Telegram nicht. Bitte mit Ländervorwahl eingeben, z. B. +49 170 1234567." }
        if m.contains("PHONE_CODE_INVALID") { return "Der Code stimmt nicht. Bitte nochmal eingeben." }
        if m.contains("PHONE_CODE_EXPIRED") { return "Der Code ist abgelaufen. Tippe auf „Andere Nummer“ und fordere einen neuen an." }
        if m.contains("PASSWORD_HASH_INVALID") { return "Das Passwort stimmt nicht." }
        if m.contains("FLOOD") || m.contains("Too Many Requests") { return "Telegram bremst gerade, weil es zu viele Versuche gab. Bitte später nochmal probieren." }
        if m.contains("API_ID") || m.contains("api_id") || m.contains("api_hash") { return "Telegram lehnt die api_id oder den api_hash ab. Bitte auf my.telegram.org prüfen und neu eintragen." }
        if m.contains("Zeitüberschreitung") { return "Telegram antwortet gerade nicht. Bitte Internet prüfen und nochmal versuchen." }
        return m.isEmpty ? "Unbekannter Fehler bei Telegram." : "Telegram meldet: \(m)"
    }

    private func loadMe() async {
        let u = await TDHub.shared.send(["@type": "getMe"])
        guard TD.type(u) == "user" else { return }
        myId = TD.int(u, "id")
        me = name(u)
    }

    // MARK: Neue Nachrichten lesen

    /// Liest neue Nachrichten aus allen Chats und trägt Gefundenes ein.
    /// `budget`: so viele Sekunden darf es höchstens dauern (im Hintergrund gibt iOS nur etwa 30 Sekunden).
    /// `notify`: neue Einträge als Mitteilung „aus Telegram“ melden.
    @discardableResult
    func sync(store: Store, budget: Double = 60, notify: Bool = false) async -> Result {
        var result = Result()
        guard linked, TelegramConfig.configured, !syncing else { return result }
        syncing = true
        defer { syncing = false }
        let deadline = Date().addingTimeInterval(budget)
        let before = Set(store.db.items.map(\.id))

        start()
        let readyBy = Date().addingTimeInterval(min(10, budget * 0.4))
        while step != .ready && Date() < readyBy {
            if case .failed = step { break }
            if step == .phone { break }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
        guard step == .ready else { return result }
        if myId == 0 { await loadMe() }

        var seen = (UserDefaults.standard.dictionary(forKey: Telegram.seenKey) ?? [:]).compactMapValues { ($0 as? NSNumber)?.int64Value }
        let now = Int64(Date().timeIntervalSince1970)
        var since = Int64(UserDefaults.standard.double(forKey: "erinna.tg.since"))
        if since == 0 {
            since = now - 3 * 86_400 // beim ersten Mal: die letzten 3 Tage
            UserDefaults.standard.set(Double(since), forKey: "erinna.tg.since")
        }

        let list = await TDHub.shared.send(["@type": "getChats", "chat_list": ["@type": "chatListMain"], "limit": 100], timeout: 15)
        let ids = ((list["chat_ids"] as? [Any]) ?? []).compactMap { ($0 as? NSNumber)?.int64Value }

        var batches: [(id: Int64, chat: String, newest: Int64, lines: [Line])] = []
        for cid in ids {
            if Date() > deadline.addingTimeInterval(-8) || batches.count >= 12 { break }
            let chat = await TDHub.shared.send(["@type": "getChat", "chat_id": cid], timeout: 8)
            guard TD.type(chat) == "chat", let last = TD.obj(chat, "last_message") else { continue }
            let lastId = TD.int(last, "id")
            let key = String(cid)
            let prev = seen[key]
            if let prev, prev >= lastId { continue }                                   // nichts Neues
            if prev == nil && TD.int(last, "date") < since { seen[key] = lastId; continue } // alt: nur merken
            guard await wanted(chat) else { seen[key] = lastId; continue }
            let lines = await newLines(chat: chat, chatId: cid, after: prev ?? 0, since: prev == nil ? since : 0)
            if lines.isEmpty { seen[key] = lastId; continue }
            batches.append((cid, (chat["title"] as? String) ?? "Telegram", lastId, lines))
        }

        // Erkennen: mit Claude mehrere Chats gleichzeitig, sonst Regel-Erkennung je Nachricht
        let model = store.db.settings.model
        let useClaude = Extractor.hasKey
        var found: [Int: [Found]] = [:]
        if useClaude {
            await withTaskGroup(of: (Int, [Found]).self) { group in
                for (i, b) in batches.enumerated() {
                    let body = Telegram.prompt(chat: b.chat, lines: b.lines)
                    let ref = b.lines.last?.date ?? Day.today()
                    let chat = b.chat
                    group.addTask {
                        let r = await Extractor.extract(text: body, source: "Telegram", sender: chat, attachments: [], model: model, ref: ref)
                        return (i, r.items)
                    }
                }
                for await (i, items) in group { found[i] = items }
            }
        } else {
            for (i, b) in batches.enumerated() {
                var all: [Found] = []
                for l in b.lines {
                    all += Extractor.heuristic(l.text, ref: l.date).map { (h: Found) -> Found in
                        var f = h
                        f.quote = f.quote ?? l.text
                        return f
                    }.filter { f in
                        // Absage oder Verschiebung ohne Tag („Training fällt aus“) nur aus einer Nachricht von heute, sonst
                        // träfe sie das nächste Mal
                        !(ChangeMatcher.isAction(f) && f.date == nil && l.date != Day.today())
                    }
                }
                found[i] = all
            }
        }

        let today = Day.today()
        for (i, b) in batches.enumerated() {
            // Vergangenes weglassen (außer wiederkehrend). Mit Claude: eine Absage oder Verschiebung ohne Tag nur, wenn die
            // Zeile mit dem Zitat von heute ist (die Regeln prüfen das schon je Zeile)
            let keep = (found[i] ?? []).filter { f in
                guard let d = f.date else {
                    guard useClaude, ChangeMatcher.isAction(f) else { return true }
                    return b.lines.last { OnDeviceAI.overlaps($0.text, f.quote) }?.date == today
                }
                return d >= today || (f.recurrence ?? "none") != "none"
            }
            var msg = InboxMessage(source: "Telegram", sender: b.chat, text: Telegram.preview(b.lines))
            msg.extractor = useClaude ? "Claude" : "Regel-Erkennung"
            let out = store.addItems(keep, source: "Telegram", sender: b.chat, messageId: msg.id)
            msg.itemIds = out.itemIds
            msg.notes = out.notes
            store.db.messages.insert(msg, at: 0)
            result.created += out.created
            result.changed += out.changes.count
            result.messages += b.lines.count
            result.chats += 1
            seen[String(b.id)] = b.newest
        }
        if store.db.messages.count > 500 { store.db.messages = Array(store.db.messages.prefix(500)) }
        if !batches.isEmpty { store.save() }
        UserDefaults.standard.set(seen.mapValues { NSNumber(value: $0) }, forKey: Telegram.seenKey)

        lastSync = Date()
        UserDefaults.standard.set(lastSync, forKey: "erinna.tg.lastSync")
        let fresh = result.created.filter { !before.contains($0.id) }
        lastSummary = result.messages == 0 ? "Keine neuen Nachrichten"
            : "\(result.messages) neue Nachrichten aus \(result.chats) \(result.chats == 1 ? "Chat" : "Chats"), \(fresh.count) neu eingetragen"
                + (result.changed > 0 ? ", \(result.changed) geändert" : "")
        UserDefaults.standard.set(lastSummary, forKey: "erinna.tg.lastSummary")
        SourceActivity.mark("Telegram")
        if notify && !fresh.isEmpty { await Notifications.found(fresh, from: "Telegram") }
        return result
    }

    /// Private Chats immer; Gruppen, wenn sie nicht stummgeschaltet sind; keine Kanäle, Bots, geheimen Chats.
    private func wanted(_ chat: [String: Any]) async -> Bool {
        let type = TD.obj(chat, "type")
        switch TD.type(type) {
        case "chatTypePrivate":
            let uid = TD.int(type, "user_id")
            if uid == 777_000 { return false } // Telegram-Dienstnachrichten (Login-Codes)
            let u = await user(uid)
            return TD.type(TD.obj(u, "type")) != "userTypeBot"
        case "chatTypeBasicGroup":
            return readMutedGroups || !muted(chat)
        case "chatTypeSupergroup":
            if (type?["is_channel"] as? Bool) == true { return false }
            return readMutedGroups || !muted(chat)
        default:
            return false
        }
    }

    private func muted(_ chat: [String: Any]) -> Bool {
        let n = TD.obj(chat, "notification_settings")
        if (n?["use_default_mute_for"] as? Bool) == true { return false }
        return TD.int(n, "mute_for") > 0
    }

    /// Neue Nachrichten eines Chats, älteste zuerst (höchstens 40 und ca. 6000 Zeichen).
    private func newLines(chat: [String: Any], chatId: Int64, after: Int64, since: Int64) async -> [Line] {
        var out: [Line] = []
        var size = 0
        var from: Int64 = 0
        var ids = Set<Int64>()
        let isPrivate = TD.type(TD.obj(chat, "type")) == "chatTypePrivate"
        let title = (chat["title"] as? String) ?? "Telegram"
        pages: for _ in 0..<6 {
            let r = await TDHub.shared.send(["@type": "getChatHistory", "chat_id": chatId, "from_message_id": from,
                                             "offset": 0, "limit": 50, "only_local": false], timeout: 10)
            let msgs = ((r["messages"] as? [Any]) ?? []).compactMap { $0 as? [String: Any] }
            var added = false
            for m in msgs {
                let id = TD.int(m, "id")
                if ids.contains(id) { continue }
                ids.insert(id)
                added = true
                if id <= after || (since > 0 && TD.int(m, "date") < since) { break pages }
                guard let t = Telegram.text(of: m)?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { continue }
                let d = Date(timeIntervalSince1970: TimeInterval(TD.int(m, "date")))
                let text = String(t.prefix(1500))
                let sender = await senderName(m, isPrivate: isPrivate, title: title)
                out.append(Line(id: id, date: Day.iso(d), time: Telegram.hm(d), sender: sender, text: text))
                size += text.count + sender.count + 20
                if out.count >= 40 || size > 6000 { break pages }
            }
            guard added, let oldest = msgs.last else { break }
            from = TD.int(oldest, "id")
        }
        return out.reversed()
    }

    private func senderName(_ m: [String: Any], isPrivate: Bool, title: String) async -> String {
        if (m["is_outgoing"] as? Bool) == true { return "Ich" }
        if isPrivate { return title }
        let s = TD.obj(m, "sender_id")
        if TD.type(s) == "messageSenderUser" {
            let n = name(await user(TD.int(s, "user_id")))
            return n.isEmpty ? "Jemand" : n
        }
        return title
    }

    private func user(_ id: Int64) async -> [String: Any] {
        if let u = users[id] { return u }
        let u = await TDHub.shared.send(["@type": "getUser", "user_id": id], timeout: 8)
        if TD.type(u) == "user" { users[id] = u }
        return u
    }

    private func name(_ u: [String: Any]) -> String {
        [u["first_name"] as? String, u["last_name"] as? String].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
    }

    // MARK: Hilfen

    nonisolated static func text(of m: [String: Any]) -> String? {
        let c = TD.obj(m, "content")
        switch TD.type(c) {
        case "messageText":
            return TD.text(c, "text")
        case "messagePhoto", "messageVideo", "messageDocument", "messageAnimation", "messageAudio", "messageVoiceNote", "messagePaidMedia":
            return TD.text(c, "caption")
        case "messagePoll":
            return TD.text(TD.obj(c, "poll"), "question")
        case "messageVenue":
            let v = TD.obj(c, "venue")
            return [v?["title"] as? String, v?["address"] as? String].compactMap { $0 }.joined(separator: ", ")
        default:
            return nil
        }
    }

    nonisolated static func hm(_ d: Date) -> String {
        let c = Day.cal.dateComponents([.hour, .minute], from: d)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }

    nonisolated static func prompt(chat: String, lines: [Line]) -> String {
        "Telegram-Chat „\(chat)“. Vor jeder Zeile steht, wann sie geschrieben wurde. „Ich“ ist der Nutzer selbst. "
            + "Beziehe relative Angaben (morgen, nächste Woche, in einem Monat) auf das Datum DER JEWEILIGEN ZEILE. "
            + "Nimm nur Dinge auf, die noch anstehen oder zugesagt wurden.\n\n"
            + lines.map { "[\($0.date) \($0.time)] \($0.sender): \($0.text)" }.joined(separator: "\n")
    }

    /// Kurzfassung für den Eingang
    nonisolated static func preview(_ lines: [Line]) -> String {
        let s = lines.suffix(8).map { "\($0.sender): \($0.text)" }.joined(separator: "\n")
        let head = lines.count > 8 ? "\(lines.count) neue Nachrichten, die letzten:\n" : ""
        return head + String(s.prefix(1200))
    }
}
