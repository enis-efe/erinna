import Foundation
import Network

/// E-Mail-Postfach direkt verbinden (IMAP): Gmail, iCloud, GMX, WEB.DE, T-Online, Yahoo.
/// Erinna holt neue Mails selbst, im Hintergrund etwa stündlich und bei jedem Öffnen, und wertet sie aus.
/// Nur mit dem iPhone, ohne Mac, ohne Server. Das Passwort liegt nur im Schlüsselbund des iPhones.
struct MailAccount: Codable, Identifiable, Hashable {
    var email: String
    var host: String
    var port: Int = 993
    /// Anmeldename, falls er nicht die Adresse ist (bei iCloud manchmal nur der Teil vor dem @)
    var user: String?
    var id: String { email.lowercased() }
    var login: String { user ?? email }

    var keychainKey: String { "imap." + id }
    var password: String? { Keychain.get(keychainKey) }
    var provider: MailProvider? { MailProvider.detect(email) }

    /// Outlook.com/Hotmail/Live erlauben seit Sept. 2024 nur noch die Microsoft-Anmeldung (OAuth), kein Passwort.
    static func isMicrosoft(_ email: String) -> Bool {
        ["outlook.com", "outlook.de", "hotmail.com", "hotmail.de", "live.com", "live.de", "msn.com"].contains(MailProvider.domain(email))
    }
}

// MARK: - Anbieter: was der Nutzer genau tun muss

/// Bekannte Anbieter mit Schritt-für-Schritt-Hilfe. Jeder Schritt hat, wo es geht, einen Knopf, der die richtige Seite öffnet.
struct MailProvider {
    enum Kind { case gmail, icloud, gmx, webde, tonline, yahoo }
    struct Link: Hashable { var title: String; var url: URL }
    struct Step: Identifiable, Hashable { var id: Int; var text: String; var link: Link? }

    var kind: Kind
    var name: String
    var host: String
    /// So heißt das Passwort, das hier hineingehört
    var secretName: String
    var steps: [Step]

    static func domain(_ email: String) -> String {
        email.split(separator: "@").last.map { $0.lowercased().trimmingCharacters(in: .whitespaces) } ?? ""
    }

    static func detect(_ email: String) -> MailProvider? {
        switch domain(email) {
        case "gmail.com", "googlemail.com": return .gmail
        case "icloud.com", "me.com", "mac.com": return .icloud
        case "gmx.de", "gmx.net", "gmx.at", "gmx.ch", "gmx.com": return .gmx
        case "web.de": return .webde
        case "t-online.de", "magenta.de": return .tonline
        case "yahoo.com", "yahoo.de", "ymail.com": return .yahoo
        default: return nil
        }
    }

    /// Passwort so säubern, wie der Anbieter es erwartet (Google zeigt App-Passwörter in Vierergruppen mit Leerzeichen)
    func clean(_ s: String) -> String {
        switch kind {
        case .gmail, .yahoo, .icloud: return s.components(separatedBy: .whitespacesAndNewlines).joined()
        default: return s.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    /// Sieht das eingefügte Passwort vollständig aus? Dann verbindet Erinna sofort, ohne extra Tippen.
    func looksComplete(_ s: String) -> Bool {
        let p = clean(s)
        switch kind {
        case .gmail, .yahoo: return p.count == 16 && p.allSatisfy { $0.isLetter }
        case .icloud: return p.range(of: #"^[a-z]{4}-[a-z]{4}-[a-z]{4}-[a-z]{4}$"#, options: .regularExpression) != nil
        default: return false
        }
    }

    private static func link(_ title: String, _ url: String) -> Link? { URL(string: url).map { Link(title: title, url: $0) } }

    static let gmail = MailProvider(kind: .gmail, name: "Gmail", host: "imap.gmail.com", secretName: "App-Passwort", steps: [
        Step(id: 1, text: "Tippe auf **App-Passwort erstellen** und melde dich bei Google an. Gib als Namen **Erinna** ein und tippe auf **Erstellen**.",
             link: link("App-Passwort erstellen", "https://myaccount.google.com/apppasswords")),
        Step(id: 2, text: "Google zeigt dir 16 Buchstaben. Halte sie gedrückt, tippe auf **Kopieren**, schließe die Seite und tippe hier unten auf **Einfügen**. Erinna verbindet dann von selbst."),
        Step(id: 3, text: "Steht bei Google, die Einstellung sei **nicht verfügbar**? Dann zuerst die **Bestätigung in zwei Schritten** einschalten und danach nochmal Schritt 1.",
             link: link("Bestätigung in zwei Schritten", "https://myaccount.google.com/signinoptions/twosv")),
    ])

    static let icloud = MailProvider(kind: .icloud, name: "iCloud", host: "imap.mail.me.com", secretName: "App-spezifisches Passwort", steps: [
        Step(id: 1, text: "Tippe auf **Passwort bei Apple erstellen** und melde dich an. Öffne **App-spezifische Passwörter**, tippe auf **+** und gib **Erinna** ein.",
             link: link("Passwort bei Apple erstellen", "https://account.apple.com/account/manage/section/security")),
        Step(id: 2, text: "Apple zeigt ein Passwort wie abcd-efgh-ijkl-mnop. Kopiere es, schließe die Seite und tippe hier unten auf **Einfügen**."),
    ])

    static let gmx = MailProvider(kind: .gmx, name: "GMX", host: "imap.gmx.net", secretName: "GMX-Passwort", steps: [
        Step(id: 1, text: "Einmal den Abruf erlauben, er ist bei GMX am Anfang aus: GMX öffnen, anmelden, **E-Mail → Einstellungen → POP3/IMAP Abruf** → Haken bei **Zugriff erlauben** → **Speichern**.",
             link: link("GMX öffnen", "https://www.gmx.net")),
        Step(id: 2, text: "Dann hier unten dein **GMX-Passwort** eintragen. Hast du die Zwei-Faktor-Anmeldung an, nimm ein **anwendungsspezifisches Passwort** aus den GMX-Sicherheitseinstellungen."),
    ])

    static let webde = MailProvider(kind: .webde, name: "WEB.DE", host: "imap.web.de", secretName: "WEB.DE-Passwort", steps: [
        Step(id: 1, text: "Einmal den Abruf erlauben, er ist bei WEB.DE am Anfang aus: WEB.DE öffnen, anmelden, **E-Mail → Einstellungen → POP3/IMAP Abruf** → Haken bei **Zugriff erlauben** → **Speichern**.",
             link: link("WEB.DE öffnen", "https://web.de")),
        Step(id: 2, text: "Dann hier unten dein **WEB.DE-Passwort** eintragen. Hast du die Zwei-Faktor-Anmeldung an, nimm ein **anwendungsspezifisches Passwort** aus den WEB.DE-Sicherheitseinstellungen."),
    ])

    static let tonline = MailProvider(kind: .tonline, name: "T-Online", host: "secureimap.t-online.de", secretName: "E-Mail-Passwort", steps: [
        Step(id: 1, text: "Die Telekom braucht ein eigenes **E-Mail-Passwort** (nicht dein Login-Passwort): Telekom-Mail öffnen, anmelden, **Einstellungen → Passwörter → E-Mail-Passwort** anlegen.",
             link: link("Telekom-Mail öffnen", "https://email.t-online.de")),
        Step(id: 2, text: "Dieses E-Mail-Passwort hier unten eintragen."),
    ])

    static let yahoo = MailProvider(kind: .yahoo, name: "Yahoo", host: "imap.mail.yahoo.com", secretName: "App-Passwort", steps: [
        Step(id: 1, text: "Tippe auf **App-Passwort erstellen**, melde dich an, gib **Erinna** ein und tippe auf **Passwort generieren**.",
             link: link("App-Passwort erstellen", "https://login.yahoo.com/myaccount/security/app-password")),
        Step(id: 2, text: "Kopiere das Passwort, schließe die Seite und tippe hier unten auf **Einfügen**."),
    ])

    /// Verständliche Erklärung, warum die Anmeldung nicht geklappt hat, mit dem nächsten Handgriff.
    func explainLogin(_ server: String) -> String {
        let s = server.lowercased()
        switch kind {
        case .gmail:
            if s.contains("application-specific") || s.contains("app password") {
                return "Das war dein normales Google-Passwort. Damit lässt Google keine Apps herein. Erstelle in Schritt 1 ein App-Passwort und füge es hier ein."
            }
            if s.contains("web login") || s.contains("web browser") || s.contains("please log in") {
                return "Google hat die Anmeldung zur Sicherheit blockiert. Öffne gmail.com einmal im Browser, bestätige, dass du es warst, und tippe dann nochmal auf Verbinden."
            }
            if s.contains("imap") && (s.contains("disabled") || s.contains("not enabled")) {
                return "Bei diesem Google-Konto ist der Mail-Abruf gesperrt, das kommt bei Firmen- und Schulkonten vor. Bitte den Verwalter, IMAP zu erlauben."
            }
            return "Google sagt: Das Passwort passt nicht. Nimm das 16-stellige App-Passwort aus Schritt 1, nicht dein normales Google-Passwort."
        case .icloud:
            return "Apple sagt: Das Passwort passt nicht. Nimm ein App-spezifisches Passwort aus Schritt 1, nicht dein Apple-Passwort."
        case .gmx, .webde:
            return "\(name) lehnt die Anmeldung ab. Meistens ist der Abruf noch aus: Schritt 1 erledigen (POP3/IMAP Abruf erlauben). Sonst das Passwort prüfen."
        case .tonline:
            return "Die Telekom lehnt die Anmeldung ab. Du brauchst das E-Mail-Passwort aus Schritt 1, nicht dein Login-Passwort."
        case .yahoo:
            return "Yahoo lehnt die Anmeldung ab. Nimm das App-Passwort aus Schritt 1, nicht dein normales Passwort."
        }
    }
}

// MARK: - Stand je Postfach (für die Anzeige „läuft“ / „Problem“)

struct MailStatus: Codable {
    var okAt: Date?
    var error: String?
    var errorAt: Date?
    var lastRead = 0
    var lastFound = 0
    var totalRead = 0
    var totalFound = 0
    /// Gilt der Fehler noch, oder gab es danach wieder einen erfolgreichen Abruf?
    var hasProblem: Bool { guard let e = errorAt, error != nil else { return false }; return okAt.map { e > $0 } ?? true }
}

/// Damit Ansichten mitbekommen, wenn Erinna gerade Mails liest oder fertig ist.
@MainActor
final class MailMonitor: ObservableObject {
    static let shared = MailMonitor()
    @Published var running = false
    @Published var version = 0
}

enum MailIMAP {
    private static let listKey = "erinna.mail.accounts"
    @MainActor private static var runningSince: Date?

    static var accounts: [MailAccount] {
        get { (UserDefaults.standard.data(forKey: listKey)).flatMap { try? JSONDecoder().decode([MailAccount].self, from: $0) } ?? [] }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: listKey) }
    }

    static func add(_ a: MailAccount, password: String) {
        Keychain.set(a.keychainKey, password)
        var list = accounts.filter { $0.id != a.id }
        list.append(a)
        accounts = list
        UserDefaults.standard.removeObject(forKey: statusKey(a))
    }

    static func remove(_ a: MailAccount) {
        Keychain.set(a.keychainKey, "")
        UserDefaults.standard.removeObject(forKey: "erinna.mail.uid." + a.id)
        UserDefaults.standard.removeObject(forKey: statusKey(a))
        accounts = accounts.filter { $0.id != a.id }
    }

    static func lastChecked(_ a: MailAccount) -> Date? { UserDefaults.standard.object(forKey: "erinna.mail.checked." + a.id) as? Date }

    private static func statusKey(_ a: MailAccount) -> String { "erinna.mail.status." + a.id }

    static func status(_ a: MailAccount) -> MailStatus {
        UserDefaults.standard.data(forKey: statusKey(a)).flatMap { try? JSONDecoder().decode(MailStatus.self, from: $0) } ?? MailStatus()
    }

    private static func updateStatus(_ a: MailAccount, _ change: (inout MailStatus) -> Void) {
        var s = status(a)
        change(&s)
        UserDefaults.standard.set(try? JSONEncoder().encode(s), forKey: statusKey(a))
    }

    /// Verständlicher Text zu einem Fehler beim Verbinden oder Abrufen
    static func explain(_ error: Error, provider: MailProvider?) -> String {
        guard let e = error as? IMAPError else { return "Keine Verbindung zum Mail-Server. Bist du online? Dann nochmal versuchen." }
        switch e.kind {
        case .auth: return provider?.explainLogin(e.server) ?? "Anmeldung abgelehnt. Adresse und Passwort prüfen."
        case .network: return "Keine Verbindung zum Mail-Server. Bist du online? Dann nochmal versuchen."
        case .timeout: return "Der Mail-Server antwortet gerade nicht. Versuch es gleich nochmal."
        case .closed, .server: return "Der Mail-Server hat abgebrochen" + (e.server.isEmpty ? "." : ": \(e.server)")
        }
    }

    // MARK: Verbinden (mit sichtbaren Schritten)

    struct TestOutcome { var account: MailAccount; var error: String?; var inbox: Int = 0 }

    /// Anmeldung testen. `progress` bekommt die erledigten Schritte („Server erreicht“, „Angemeldet“ …) für die Anzeige.
    /// Bei iCloud probiert Erinna von selbst auch den kurzen Anmeldenamen und das Passwort ohne Bindestriche.
    @MainActor
    static func test(_ a: MailAccount, password: String, progress: @escaping (String) -> Void = { _ in }) async -> TestOutcome {
        let provider = a.provider
        var logins = [a.email]
        var passwords = [password]
        if provider?.kind == .icloud {
            if let local = a.email.split(separator: "@").first.map(String.init), local != a.email { logins.append(local) }
            if password.contains("-") { passwords.append(password.replacingOccurrences(of: "-", with: "")) }
        }
        var lastError: Error?
        var reached = false
        for pw in passwords {
            for user in logins {
                let c = IMAPConnection(host: a.host, port: a.port)
                defer { c.close() }
                do {
                    try await c.open()
                    if !reached { reached = true; progress("Server von \(provider?.name ?? a.host) erreicht") }
                    try await c.login(user, pw)
                    progress("Angemeldet")
                    let box = try await c.select("INBOX")
                    progress("Posteingang gefunden (\(box.exists) Mails)")
                    var ok = a
                    ok.user = user == a.email ? nil : user
                    return TestOutcome(account: ok, error: nil, inbox: box.exists)
                } catch let e as IMAPError where e.kind == .auth {
                    lastError = e // nächste Variante probieren
                } catch {
                    return TestOutcome(account: a, error: explain(error, provider: provider))
                }
            }
        }
        return TestOutcome(account: a, error: explain(lastError ?? IMAPError(kind: .auth), provider: provider))
    }

    // MARK: Abrufen

    /// Neue Mails aller verbundenen Postfächer holen und auswerten.
    /// `timeLimit`: im Hintergrund gibt iOS nur ca. 30 s, dann sauber aufhören, der Rest kommt beim nächsten Lauf.
    @MainActor
    @discardableResult
    static func checkAll(store: Store, timeLimit: TimeInterval = 90) async -> Int {
        let monitor = MailMonitor.shared
        // Läuft schon ein Abruf? Dann nicht doppelt. Hängt einer länger als 3 Minuten, gilt er als beendet.
        if monitor.running, let since = runningSince, Date().timeIntervalSince(since) < 180 { return 0 }
        monitor.running = true
        runningSince = Date()
        defer { monitor.running = false; runningSince = nil; monitor.version += 1 }
        let deadline = Date().addingTimeInterval(timeLimit)

        var count = 0
        for a in accounts {
            guard Date() < deadline else { break }
            guard let pw = a.password, !pw.isEmpty else {
                updateStatus(a) { $0.error = "Das Passwort fehlt. Bitte das Postfach neu verbinden."; $0.errorAt = Date() }
                continue
            }
            let batch = await fetchNew(a, password: pw, deadline: deadline)
            var read = 0, found = 0
            for m in batch.mails {
                guard Date() < deadline else { break }
                let text = "E-Mail von \(m.from)\nBetreff: \(m.subject)\nDatum: \(m.date)\n\n\(m.body)"
                let items = await store.ingest(text: text, source: "E-Mail", sender: m.from, label: m.subject)
                // erst nach dem Auswerten als erledigt merken, damit bei Abbruch nichts verloren geht
                UserDefaults.standard.set("\(batch.validity):\(m.uid)", forKey: uidKey(a))
                read += 1
                found += items.count
            }
            if batch.mails.isEmpty, let top = batch.skipTo { UserDefaults.standard.set("\(batch.validity):\(top)", forKey: uidKey(a)) }
            count += read
            UserDefaults.standard.set(Date(), forKey: "erinna.mail.checked." + a.id)
            updateStatus(a) { s in
                if let e = batch.error {
                    s.error = e
                    s.errorAt = Date()
                } else {
                    s.okAt = Date()
                    s.lastRead = read
                    s.lastFound = found
                }
                s.totalRead += read
                s.totalFound += found
            }
        }
        return count
    }

    struct Mail { var uid = 0; var from: String; var subject: String; var date: String; var body: String }
    private struct Batch { var validity = "0"; var mails: [Mail] = []; var skipTo: Int?; var error: String? }

    private static func uidKey(_ a: MailAccount) -> String { "erinna.mail.uid." + a.id }

    /// Nur Mails, die seit dem letzten Mal neu sind (beim ersten Mal: die letzten 14 Tage), höchstens 30 pro Lauf.
    /// Bei Gmail bleiben Werbung und soziale Netzwerke draußen.
    private static func fetchNew(_ a: MailAccount, password: String, deadline: Date) async -> Batch {
        let saved = UserDefaults.standard.string(forKey: uidKey(a)) ?? "" // "uidvalidity:lastuid"
        let c = IMAPConnection(host: a.host, port: a.port)
        defer { c.close() }
        var batch = Batch()
        do {
            try await c.open()
            try await c.login(a.login, password)
            batch.validity = try await c.select("INBOX").validity
            let gmail = a.host == "imap.gmail.com"
            let noAds = gmail ? " X-GM-RAW \"-category:promotions -category:social\"" : ""
            let parts = saved.split(separator: ":").map(String.init)
            var uids: [Int]
            if parts.count == 2, parts[0] == batch.validity, let last = Int(parts[1]) {
                // die ältesten neuen zuerst, damit nichts übersprungen wird
                uids = Array(try await c.uidSearch("UID \(last + 1):*" + noAds).filter { $0 > last }.sorted().prefix(30))
                if uids.isEmpty && gmail { batch.skipTo = try await c.uidSearch("UID \(last + 1):*").filter { $0 > last }.max() }
            } else {
                let since = Calendar.current.date(byAdding: .day, value: -14, to: Date()) ?? Date()
                let f = DateFormatter()
                f.locale = Locale(identifier: "en_US_POSIX")
                f.dateFormat = "d-MMM-yyyy"
                // beim ersten Mal: die neuesten 30 der letzten 14 Tage
                uids = Array(try await c.uidSearch("SINCE \(f.string(from: since))" + noAds).sorted().suffix(30))
                if uids.isEmpty { batch.skipTo = try await c.uidSearch("ALL").max() }
            }
            for uid in uids {
                guard Date() < deadline else { break }
                if let raw = try await c.fetchRaw(uid: uid) { var m = MIME.parse(raw); m.uid = uid; batch.mails.append(m) }
            }
        } catch {
            // Was bis hierher geholt wurde, wird trotzdem ausgewertet; der Fehler erscheint bei „Apps verbinden“.
            batch.error = explain(error, provider: a.provider)
        }
        return batch
    }
}

// MARK: - IMAP-Verbindung (TLS, Port 993), jede Antwort mit Zeitlimit

struct IMAPError: Error {
    enum Kind { case network, timeout, auth, server, closed }
    var kind: Kind
    /// Antwort des Servers (nie mit Passwort)
    var server: String = ""
}

/// Sorgt dafür, dass eine Fortsetzung genau einmal fortgesetzt wird (Antwort oder Zeitlimit, was zuerst kommt).
/// Wird nur auf der Warteschlange der Verbindung benutzt.
private final class Once {
    private var done = false
    func run(_ f: () -> Void) { guard !done else { return }; done = true; f() }
}

final class IMAPConnection {
    private let conn: NWConnection
    private var buffer = Data()
    private var tag = 0
    private let queue = DispatchQueue(label: "erinna.imap")
    /// Höchstens so lange auf eine Antwort warten, dann abbrechen statt ewig zu hängen
    var timeout: TimeInterval = 20

    init(host: String, port: Int) {
        let tcp = NWProtocolTCP.Options()
        tcp.connectionTimeout = 12
        conn = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(integerLiteral: UInt16(port)),
                            using: NWParameters(tls: NWProtocolTLS.Options(), tcp: tcp))
    }

    func open() async throws {
        let conn = self.conn, queue = self.queue, timeout = self.timeout
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            let once = Once()
            conn.stateUpdateHandler = { state in
                switch state {
                case .ready: once.run { cont.resume() }
                case .failed(let e), .waiting(let e): once.run { cont.resume(throwing: IMAPError(kind: .network, server: e.localizedDescription)) }
                case .cancelled: once.run { cont.resume(throwing: IMAPError(kind: .network)) }
                default: break
                }
            }
            conn.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) {
                once.run { conn.cancel(); cont.resume(throwing: IMAPError(kind: .timeout)) }
            }
        }
        _ = try await readLine() // Begrüßung
    }

    func close() { conn.cancel() }

    private func send(_ s: String) async throws {
        let conn = self.conn, queue = self.queue, timeout = self.timeout
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            let once = Once()
            conn.send(content: Data((s + "\r\n").utf8), completion: .contentProcessed { e in
                once.run { if e != nil { cont.resume(throwing: IMAPError(kind: .network)) } else { cont.resume() } }
            })
            queue.asyncAfter(deadline: .now() + timeout) {
                once.run { conn.cancel(); cont.resume(throwing: IMAPError(kind: .timeout)) }
            }
        }
    }

    private func receiveMore() async throws {
        let conn = self.conn, queue = self.queue, timeout = self.timeout
        let d: Data = try await withCheckedThrowingContinuation { cont in
            let once = Once()
            conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, complete, err in
                once.run {
                    if err != nil { cont.resume(throwing: IMAPError(kind: .network)) }
                    else if let data, !data.isEmpty { cont.resume(returning: data) }
                    else if complete { cont.resume(throwing: IMAPError(kind: .closed)) }
                    else { cont.resume(returning: Data()) }
                }
            }
            queue.asyncAfter(deadline: .now() + timeout) {
                once.run { conn.cancel(); cont.resume(throwing: IMAPError(kind: .timeout)) }
            }
        }
        buffer.append(d)
    }

    private func readLine() async throws -> Data {
        while true {
            if let r = buffer.range(of: Data([13, 10])) {
                let line = buffer.subdata(in: buffer.startIndex..<r.lowerBound)
                buffer.removeSubrange(buffer.startIndex..<r.upperBound)
                return line
            }
            try await receiveMore()
        }
    }

    private func readBytes(_ n: Int) async throws -> Data {
        while buffer.count < n { try await receiveMore() }
        let d = buffer.prefix(n)
        buffer.removeFirst(n)
        return Data(d)
    }

    /// Befehl senden, Antwortzeilen (mit Literalen) bis zur getaggten Abschlusszeile sammeln.
    private func command(_ cmd: String) async throws -> (lines: [String], literals: [Data]) {
        tag += 1
        let t = "E\(tag)"
        try await send("\(t) \(cmd)")
        var lines: [String] = [], literals: [Data] = []
        while true {
            let raw = try await readLine()
            let line = String(decoding: raw, as: UTF8.self)
            if line.hasPrefix(t + " ") {
                let rest = String(line.dropFirst(t.count + 1))
                if rest.hasPrefix("OK") { return (lines, literals) }
                throw IMAPError(kind: .server, server: rest)
            }
            lines.append(line)
            // Literal {n} am Zeilenende
            if line.hasSuffix("}"), let open = line.lastIndex(of: "{"), let n = Int(line[line.index(after: open)..<line.index(before: line.endIndex)]) {
                literals.append(try await readBytes(n))
            }
        }
    }

    private func quote(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    func login(_ user: String, _ pass: String) async throws {
        do { _ = try await command("LOGIN \(quote(user)) \(quote(pass))") }
        catch let e as IMAPError where e.kind == .server { throw IMAPError(kind: .auth, server: e.server) }
    }

    /// Gibt UIDVALIDITY und die Zahl der Mails im Ordner zurück
    func select(_ box: String) async throws -> (validity: String, exists: Int) {
        let r = try await command("SELECT \(quote(box))")
        var validity = "0", exists = 0
        for l in r.lines {
            if let range = l.range(of: "UIDVALIDITY ") { validity = String(l[range.upperBound...].prefix { $0.isNumber }) }
            if l.hasPrefix("* "), l.hasSuffix(" EXISTS"), let n = Int(l.dropFirst(2).dropLast(7)) { exists = n }
        }
        return (validity, exists)
    }

    func uidSearch(_ criteria: String) async throws -> [Int] {
        let r = try await command("UID SEARCH \(criteria)")
        return r.lines.filter { $0.hasPrefix("* SEARCH") }
            .flatMap { $0.dropFirst("* SEARCH".count).split(separator: " ").compactMap { Int($0) } }
    }

    /// Ganze Mail (höchstens 200 KB), ohne sie als gelesen zu markieren
    func fetchRaw(uid: Int) async throws -> Data? {
        let r = try await command("UID FETCH \(uid) (BODY.PEEK[]<0.200000>)")
        return r.literals.first
    }
}

// MARK: - Mail lesen (Kopfzeilen, Text-Teil, Kodierungen)

enum MIME {
    static func parse(_ raw: Data) -> MailIMAP.Mail {
        let (headers, body) = split(raw)
        let h = headerMap(headers)
        let text = bestText(headers: h, body: body)
        return MailIMAP.Mail(from: decodeWords(h["from"] ?? ""), subject: decodeWords(h["subject"] ?? "(ohne Betreff)"),
                             date: h["date"] ?? "", body: String(clean(text).prefix(6000)))
    }

    private static func split(_ d: Data) -> (String, Data) {
        for sep in [Data([13, 10, 13, 10]), Data([10, 10])] {
            if let r = d.range(of: sep) {
                return (String(decoding: d[..<r.lowerBound], as: UTF8.self), d[r.upperBound...])
            }
        }
        return (String(decoding: d, as: UTF8.self), Data())
    }

    private static func headerMap(_ s: String) -> [String: String] {
        var map: [String: String] = [:]
        var last: String?
        for line in s.replacingOccurrences(of: "\r", with: "").components(separatedBy: "\n") {
            if let f = line.first, f == " " || f == "\t", let k = last {
                map[k, default: ""] += " " + line.trimmingCharacters(in: .whitespaces)
            } else if let c = line.firstIndex(of: ":") {
                let k = line[..<c].lowercased()
                map[k] = line[line.index(after: c)...].trimmingCharacters(in: .whitespaces)
                last = k
            }
        }
        return map
    }

    private static func param(_ v: String, _ name: String) -> String? {
        for p in v.split(separator: ";") {
            let t = p.trimmingCharacters(in: .whitespaces)
            if t.lowercased().hasPrefix(name + "=") {
                return String(t.dropFirst(name.count + 1)).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            }
        }
        return nil
    }

    /// Text/plain bevorzugt, sonst HTML ohne Tags; verschachtelte multipart-Teile werden durchsucht.
    private static func bestText(headers h: [String: String], body: Data) -> String {
        let ct = (h["content-type"] ?? "text/plain").lowercased()
        if ct.hasPrefix("multipart/"), let b = param(h["content-type"] ?? "", "boundary") {
            let parts = splitParts(body, boundary: b)
            var html: String?
            for p in parts {
                let (ph, pb) = split(p)
                let map = headerMap(ph)
                let pct = (map["content-type"] ?? "text/plain").lowercased()
                if pct.hasPrefix("multipart/") {
                    let t = bestText(headers: map, body: pb)
                    if !t.isEmpty { return t }
                } else if pct.hasPrefix("text/plain") {
                    return decodeBody(pb, headers: map)
                } else if pct.hasPrefix("text/html"), html == nil {
                    html = stripHTML(decodeBody(pb, headers: map))
                }
            }
            return html ?? ""
        }
        let t = decodeBody(body, headers: h)
        return ct.hasPrefix("text/html") ? stripHTML(t) : t
    }

    private static func splitParts(_ body: Data, boundary: String) -> [Data] {
        let delim = Data(("--" + boundary).utf8)
        var parts: [Data] = []
        var rest = body[...]
        guard let first = rest.range(of: delim) else { return [] }
        rest = rest[first.upperBound...]
        while let r = rest.range(of: delim) {
            var p = rest[..<r.lowerBound]
            while let f = p.first, f == 13 || f == 10 { p = p.dropFirst() }
            parts.append(Data(p))
            rest = rest[r.upperBound...]
            if rest.starts(with: Data("--".utf8)) { break }
        }
        return parts
    }

    private static func decodeBody(_ d: Data, headers: [String: String]) -> String {
        let enc = (headers["content-transfer-encoding"] ?? "").lowercased()
        let charset = (param(headers["content-type"] ?? "", "charset") ?? "utf-8").lowercased()
        var bytes = d
        if enc.contains("base64") {
            let s = String(decoding: d, as: UTF8.self).components(separatedBy: .whitespacesAndNewlines).joined()
            bytes = Data(base64Encoded: s, options: .ignoreUnknownCharacters) ?? d
        } else if enc.contains("quoted-printable") {
            bytes = quotedPrintable(d)
        }
        return string(bytes, charset: charset)
    }

    private static func string(_ d: Data, charset: String) -> String {
        if charset.contains("8859") || charset.contains("latin") || charset.contains("1252") {
            return String(data: d, encoding: .windowsCP1252) ?? String(decoding: d, as: UTF8.self)
        }
        return String(data: d, encoding: .utf8) ?? String(data: d, encoding: .windowsCP1252) ?? String(decoding: d, as: UTF8.self)
    }

    private static func quotedPrintable(_ d: Data, underscoreIsSpace: Bool = false) -> Data {
        var out = Data()
        let b = [UInt8](d)
        var i = 0
        func hex(_ c: UInt8) -> UInt8? {
            switch c { case 48...57: c - 48; case 65...70: c - 55; case 97...102: c - 87; default: nil }
        }
        while i < b.count {
            let c = b[i]
            if c == 61 { // =
                if i + 2 < b.count, let h = hex(b[i + 1]), let l = hex(b[i + 2]) { out.append(h << 4 | l); i += 3; continue }
                // weicher Zeilenumbruch
                if i + 1 < b.count, b[i + 1] == 13 { i += (i + 2 < b.count && b[i + 2] == 10) ? 3 : 2; continue }
                if i + 1 < b.count, b[i + 1] == 10 { i += 2; continue }
            }
            out.append(underscoreIsSpace && c == 95 ? 32 : c)
            i += 1
        }
        return out
    }

    /// =?UTF-8?B?...?= und =?iso-8859-1?Q?...?= in Betreff und Absender
    static func decodeWords(_ s: String) -> String {
        guard s.contains("=?") else { return s }
        let re = try! NSRegularExpression(pattern: #"=\?([^?]+)\?([BbQq])\?([^?]*)\?="#)
        let ns = s as NSString
        var result = ""
        var last = 0
        for m in re.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            let between = ns.substring(with: NSRange(location: last, length: m.range.location - last))
            if !between.trimmingCharacters(in: .whitespaces).isEmpty || last == 0 { result += between }
            let cs = ns.substring(with: m.range(at: 1)).lowercased()
            let kind = ns.substring(with: m.range(at: 2)).uppercased()
            let text = ns.substring(with: m.range(at: 3))
            let data = kind == "B" ? (Data(base64Encoded: text, options: .ignoreUnknownCharacters) ?? Data())
                                   : quotedPrintable(Data(text.utf8), underscoreIsSpace: true)
            result += string(data, charset: cs)
            last = m.range.location + m.range.length
        }
        result += ns.substring(from: last)
        return result
    }

    private static func stripHTML(_ s: String) -> String {
        var t = s
        for (p, r) in [(#"(?is)<(script|style)[^>]*>.*?</\1>"#, ""), (#"(?i)<br\s*/?>"#, "\n"), (#"(?i)</(p|div|tr|li|h\d)>"#, "\n"), (#"<[^>]+>"#, "")] {
            t = t.replacingOccurrences(of: p, with: r, options: .regularExpression)
        }
        for (e, c) in [("&nbsp;", " "), ("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"),
                       ("&auml;", "ä"), ("&ouml;", "ö"), ("&uuml;", "ü"), ("&Auml;", "Ä"), ("&Ouml;", "Ö"), ("&Uuml;", "Ü"), ("&szlig;", "ß"), ("&euro;", "€")] {
            t = t.replacingOccurrences(of: e, with: c)
        }
        return t
    }

    /// Leerzeilen, zitierte Antworten („> …“) und Signatur-Ballast kürzen
    private static func clean(_ s: String) -> String {
        var lines: [String] = []
        for l in s.replacingOccurrences(of: "\r", with: "").components(separatedBy: "\n") {
            let t = l.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix(">") { continue }
            if t.hasPrefix("Am ") && t.hasSuffix("schrieb:") { break }
            if t.hasPrefix("On ") && t.hasSuffix("wrote:") { break }
            if t.isEmpty && (lines.last?.isEmpty ?? true) { continue }
            lines.append(t)
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
