import Foundation
import AVFoundation
import Speech
import UserNotifications
import UIKit

// „Zuhören“: Erinna hört (nur nach deiner Zustimmung und nur, solange du es eingeschaltet hast) mit und trägt
// Termine und Aufgaben ein, die du sagst, z. B. „Ich muss morgen um 10 Oma anrufen“.
//
// Datenschutz und ehrliche Grenzen:
// • Die Spracherkennung läuft auf dem iPhone (Apple, offline). Audio wird nie gespeichert oder verschickt.
// • Nur Sätze, die nach Termin oder Aufgabe klingen, gehen an die Erkennung (ListeningText.swift).
// • iOS erlaubt kein heimliches oder automatisches Mithören: Du startest es (Knopf, Siri, Kurzbefehl, Action-Taste),
//   iOS zeigt dabei den orangen Punkt. Im Hintergrund und bei gesperrtem Bildschirm läuft es weiter.
// • Telefonate und andere Apps mit Mikrofon unterbrechen das Zuhören, danach geht es von selbst weiter.

/// Reicht die Mikrofon-Daten (vom Audio-Thread) sicher an die laufende Erkennung weiter
final class AudioFeed: @unchecked Sendable {
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var counter = 0

    func set(_ r: SFSpeechAudioBufferRecognitionRequest?) {
        lock.lock()
        request = r
        lock.unlock()
    }

    /// Gibt etwa 8-mal pro Sekunde den Pegel (0…1) zurück, sonst nil
    func feed(_ buffer: AVAudioPCMBuffer) -> Float? {
        lock.lock()
        request?.append(buffer)
        counter += 1
        let report = counter % 6 == 0
        lock.unlock()
        guard report, let ch = buffer.floatChannelData?[0] else { return nil }
        let n = Int(buffer.frameLength)
        guard n > 0 else { return nil }
        var sum: Float = 0
        var count = 0
        var i = 0
        while i < n { sum += ch[i] * ch[i]; count += 1; i += 4 }
        let rms = sqrt(sum / Float(max(1, count)))
        let db = 20 * log10(rms + 0.000_000_1)
        return min(1, max(0, (db + 55) / 50))
    }
}

@MainActor
final class Listener: ObservableObject {
    static let shared = Listener()

    enum Mode { case continuous, quick }
    enum State: Equatable {
        case idle
        case listening
        case paused(String)
        case failed(String)
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var mode: Mode = .continuous
    @Published private(set) var level: Float = 0
    @Published private(set) var heard = ""
    @Published private(set) var found: [Item] = []
    @Published private(set) var startedAt: Date?
    @Published private(set) var endsAt: Date?
    @Published private(set) var quickResult: String?

    // Einstellungen
    static let consentKey = "erinna.listen.consent"
    static let minutesKey = "erinna.listen.minutes"
    static let keepTextKey = "erinna.listen.keepText"

    var consented: Bool { UserDefaults.standard.bool(forKey: Self.consentKey) }
    /// 30, 60, 120 Minuten oder 0 = bis ich stoppe
    var minutes: Int {
        get { UserDefaults.standard.object(forKey: Self.minutesKey) as? Int ?? 60 }
        set { UserDefaults.standard.set(newValue, forKey: Self.minutesKey); objectWillChange.send() }
    }
    var keepText: Bool {
        get { UserDefaults.standard.bool(forKey: Self.keepTextKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.keepTextKey); objectWillChange.send() }
    }

    var isOn: Bool {
        switch state {
        case .listening, .paused: return true
        default: return false
        }
    }

    private let engine = AVAudioEngine()
    private let feed = AudioFeed()
    private var recognizer: SFSpeechRecognizer?
    private var task: SFSpeechRecognitionTask?
    private var generation = 0
    private var segmentText = ""
    private var clock = ListeningSegmentClock()
    private var buffer = ListeningBuffer()
    private var deduper = ListeningDeduper()
    private var ticker: Timer?
    private var tapInstalled = false
    private var errorTimes: [Date] = []
    private var lastSpeech = Date()
    private var observers: [NSObjectProtocol] = []

    private init() {
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: .erinnaStopListening, object: nil, queue: .main) { _ in
            Task { @MainActor in Listener.shared.stop() }
        })
        observers.append(nc.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt ?? 0
            let began = AVAudioSession.InterruptionType(rawValue: raw) == .began
            Task { @MainActor in Listener.shared.interrupted(began: began) }
        })
        observers.append(nc.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in Listener.shared.wentToBackground() }
        })
    }

    func giveConsent() { UserDefaults.standard.set(true, forKey: Self.consentKey); objectWillChange.send() }

    func withdrawConsent() {
        stop()
        UserDefaults.standard.set(false, forKey: Self.consentKey)
        objectWillChange.send()
    }

    // MARK: Start und Stopp

    /// Dauerhaft zuhören (bis zur eingestellten Zeit oder bis du stoppst)
    func start() async {
        await begin(.continuous)
    }

    /// Einmal kurz etwas sagen: endet nach einer Sprechpause und trägt alles Gesagte ein
    func startQuick() async {
        await begin(.quick)
    }

    private func begin(_ m: Mode) async {
        guard !isOn else { return }
        guard consented else { state = .failed("Bitte zuerst zustimmen."); return }
        quickResult = nil
        guard await Self.requestPermissions() else {
            state = .failed("Ohne Mikrofon und Spracherkennung geht es nicht. Du kannst beides in den iPhone-Einstellungen → Erinna erlauben.")
            return
        }
        guard let r = SFSpeechRecognizer(locale: Locale(identifier: "de-DE")), r.supportsOnDeviceRecognition else {
            state = .failed("Dieses iPhone kann Deutsch nicht ohne Internet erkennen. Damit nichts zu Apple geht, startet Erinna dann nicht. Tipp: Einstellungen → Allgemein → Tastatur → Diktierfunktion einschalten und die deutsche Sprache laden.")
            return
        }
        recognizer = r
        mode = m
        do {
            try startAudio()
        } catch {
            state = .failed("Das Mikrofon ist gerade belegt (z. B. durch ein Telefonat). Versuch es gleich nochmal.")
            return
        }
        found = []
        heard = ""
        buffer = ListeningBuffer()
        startedAt = Date()
        endsAt = (m == .continuous && minutes > 0) ? Date().addingTimeInterval(TimeInterval(minutes * 60)) : nil
        clock = m == .quick ? ListeningSegmentClock(pause: 2.5, maxLength: 60) : ListeningSegmentClock()
        state = .listening
        UIDevice.current.isBatteryMonitoringEnabled = true
        startSegment()
        ticker?.invalidate()
        ticker = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            Task { @MainActor in Listener.shared.tick() }
        }
    }

    func stop() {
        guard isOn || state != .idle else { return }
        let wasOn = isOn
        ticker?.invalidate()
        ticker = nil
        if !segmentText.isEmpty { buffer.append(segmentText) }
        segmentText = ""
        stopAudio()
        state = .idle
        level = 0
        heard = ""
        let rest = buffer.take()
        if wasOn && !rest.isEmpty { Task { @MainActor in await self.evaluate(rest, all: mode == .quick) } }
        endsAt = nil
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["listen-status"])
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["listen-status"])
    }

    // MARK: Audio

    private func startAudio() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .default, options: [.mixWithOthers, .defaultToSpeaker])
        try session.setActive(true, options: .notifyOthersOnDeactivation)
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw NSError(domain: "Erinna", code: 1) }
        if tapInstalled { input.removeTap(onBus: 0) }
        let feed = self.feed
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { buffer, _ in
            if let l = feed.feed(buffer) {
                Task { @MainActor in Listener.shared.level = l }
            }
        }
        tapInstalled = true
        engine.prepare()
        try engine.start()
    }

    private func stopAudio() {
        generation += 1
        feed.set(nil)
        task?.cancel()
        task = nil
        if engine.isRunning { engine.stop() }
        if tapInstalled { engine.inputNode.removeTap(onBus: 0); tapInstalled = false }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// Ein Abschnitt der Spracherkennung (nach einer Sprechpause oder spätestens ~50 Sekunden beginnt ein neuer)
    private func startSegment() {
        guard let recognizer, state == .listening else { return }
        generation += 1
        let gen = generation
        task?.cancel()
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.requiresOnDeviceRecognition = true
        req.shouldReportPartialResults = true
        req.taskHint = .dictation
        req.addsPunctuation = true
        feed.set(req)
        segmentText = ""
        clock.reset()
        task = recognizer.recognitionTask(with: req) { result, error in
            let text = result?.bestTranscription.formattedString
            let isFinal = result?.isFinal ?? false
            let failed = error != nil
            Task { @MainActor in Listener.shared.handle(gen: gen, text: text, isFinal: isFinal, failed: failed) }
        }
    }

    private func handle(gen: Int, text: String?, isFinal: Bool, failed: Bool) {
        guard gen == generation, state == .listening else { return }
        if let text, !text.isEmpty {
            if text != segmentText { lastSpeech = Date() }
            segmentText = text
            clock.update(text)
            heard = ListeningText.tail(text)
        }
        if isFinal || failed {
            if failed {
                errorTimes = errorTimes.filter { Date().timeIntervalSince($0) < 60 } + [Date()]
                if errorTimes.count > 6 {
                    // Erkennung klemmt (z. B. lange Stille): kurz warten statt im Kreis zu laufen
                    finishSegment(restart: false)
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 3_000_000_000)
                        if self.state == .listening { self.startSegment() }
                    }
                    return
                }
            }
            finishSegment(restart: true)
        }
    }

    private func finishSegment(restart: Bool) {
        let t = segmentText.trimmingCharacters(in: .whitespacesAndNewlines)
        segmentText = ""
        feed.set(nil)
        task?.cancel()
        task = nil
        if !t.isEmpty { buffer.append(t) }
        if mode == .quick && !t.isEmpty {
            // Kurz-Modus: nach der ersten Sprechpause fertig
            stop()
            return
        }
        if restart { startSegment() }
    }

    /// Jede Sekunde: Sprechpause? Abschnitt zu lang? Häppchen auswerten? Zeit um? Akku leer?
    private func tick() {
        guard state == .listening else { return }
        let now = Date()
        switch clock.decision(now: now) {
        case .endForPause, .restartForLength: finishSegment(restart: true)
        case .keep: break
        }
        guard state == .listening else { return } // Kurz-Modus ist nach der Sprechpause schon fertig
        if mode == .quick {
            if buffer.isEmpty && segmentText.isEmpty, let s = startedAt, now.timeIntervalSince(s) > 15 {
                stop()
                quickResult = "Ich habe nichts gehört. Tippe nochmal und sprich direkt los."
            }
            return
        }
        // Auswerten: spätestens nach ~90 Sekunden oder wenn 10 Sekunden lang niemand mehr spricht
        if buffer.shouldFlush(now: now) || (!buffer.isEmpty && segmentText.isEmpty && now.timeIntervalSince(lastSpeech) >= 10) {
            let chunk = buffer.take()
            Task { @MainActor in await self.evaluate(chunk, all: false) }
        }
        if let end = endsAt, now >= end { stop(); notifyEnded("Zeit abgelaufen"); return }
        let battery = UIDevice.current.batteryLevel
        if battery >= 0 && battery < 0.2 && UIDevice.current.batteryState == .unplugged {
            stop()
            notifyEnded("Akku unter 20 %")
        }
    }

    // MARK: Auswerten

    /// Häppchen auswerten. Dauer-Modus: nur Sätze, die nach Termin/Aufgabe klingen. Kurz-Modus: alles.
    private func evaluate(_ chunk: String, all: Bool) async {
        let text: String
        if all {
            text = chunk.trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            guard let sel = ListeningText.select(chunk, deduper: &deduper) else { return }
            text = sel
        }
        guard !text.isEmpty else { return }
        let store = Store.shared
        let before = Set(store.db.items.map(\.id))
        let messagesBefore = Set(store.db.messages.map(\.id))
        let out = await store.ingestOutcome(text: text, source: "Zuhören", keepEmpty: false)
        let items = out.created
        let new = items.filter { !before.contains($0.id) }
        if !keepText {
            // Mitschrift nicht behalten: im Eingang steht nur, dass es beim Zuhören erkannt wurde.
            // Nur die eben angelegte Zuhören-Nachricht ändern (Doppelte zeigen auf ältere Nachrichten, z. B. aus WhatsApp).
            var changed = false
            for i in store.db.messages.indices where store.db.messages[i].source == "Zuhören" && !messagesBefore.contains(store.db.messages[i].id) {
                store.db.messages[i].text = "🎙️ Beim Zuhören erkannt"
                changed = true
            }
            if changed { store.save() }
        }
        found.append(contentsOf: new)
        if all {
            if new.isEmpty, let change = out.changeLines.first {
                quickResult = change
            } else {
                quickResult = new.isEmpty ? "Darin habe ich nichts zum Eintragen gefunden." : "Eingetragen: " + new.prefix(3).map { "\($0.category.emoji) \($0.title)" }.joined(separator: ", ")
            }
        }
        if !new.isEmpty { await Notifications.found(new, from: "Zuhören") }
    }

    /// Rückgängig: einen in dieser Sitzung eingetragenen Eintrag löschen
    func undo(_ item: Item) {
        Store.shared.delete(item.id)
        found.removeAll { $0.id == item.id }
    }

    // MARK: Unterbrechungen

    private func interrupted(began: Bool) {
        if began {
            guard state == .listening else { return }
            if !segmentText.isEmpty { buffer.append(segmentText) }
            segmentText = ""
            stopAudio()
            state = .paused("Pause: Telefonat oder eine andere App braucht das Mikrofon")
        } else if case .paused = state {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard case .paused = self.state else { return }
                do {
                    try self.startAudio()
                    self.state = .listening
                    self.startSegment()
                } catch {
                    self.state = .paused("Pause: Mikrofon noch belegt. Tippe auf „Weiter“.")
                }
            }
        }
    }

    /// Nach einer Pause von Hand weitermachen
    func resume() {
        guard case .paused = state else { return }
        do {
            try startAudio()
            state = .listening
            startSegment()
        } catch {
            state = .paused("Pause: Mikrofon noch belegt.")
        }
    }

    private func wentToBackground() {
        guard isOn, mode == .continuous else { return }
        let c = UNMutableNotificationContent()
        c.title = "🎙️ Erinna hört zu"
        c.body = endsAt.map { "Bis \($0.formatted(date: .omitted, time: .shortened)) · Antippen zum Ansehen" } ?? "Bis du stoppst · Antippen zum Ansehen"
        c.categoryIdentifier = NotifyCategory.listening
        c.threadIdentifier = NotifyGroup.zuhoeren.threadId
        c.interruptionLevel = .passive
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "listen-status", content: c, trigger: nil))
    }

    private func notifyEnded(_ reason: String) {
        guard UIApplication.shared.applicationState != .active else { return }
        let c = UNMutableNotificationContent()
        c.title = "🎙️ Zuhören beendet"
        c.body = reason + (found.isEmpty ? "" : " · \(found.count) eingetragen")
        c.threadIdentifier = NotifyGroup.zuhoeren.threadId
        c.interruptionLevel = .passive
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "listen-end-\(UUID().uuidString)", content: c, trigger: nil))
    }

    // MARK: Erlaubnis

    static func requestPermissions() async -> Bool {
        let speech: Bool = await withCheckedContinuation { cont in
            SFSpeechRecognizer.requestAuthorization { status in cont.resume(returning: status == .authorized) }
        }
        guard speech else { return false }
        return await AVAudioApplication.requestRecordPermission()
    }

    var durationText: String {
        guard let s = startedAt, isOn else { return "" }
        let m = Int(Date().timeIntervalSince(s) / 60)
        return m < 1 ? "gerade gestartet" : "seit \(m) Min."
    }
}
