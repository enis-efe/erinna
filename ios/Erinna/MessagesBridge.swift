import SwiftUI
import AppIntents

// iMessage & SMS (und mit iOS 27 jede App mit Mitteilungen) → Erinna.
//
// Ehrlich: Keine App darf iMessages oder SMS selbst lesen, auch nicht mit Erlaubnis. Erlaubt sind:
// 1. iOS 27: Automation „Mitteilung von … erhalten“ (z. B. Nachrichten, WhatsApp) in der App Kurzbefehle
// 2. ab iOS 17: Automation „Nachricht erhalten“ (nur die Nachrichten-App: iMessage und SMS)
// 3. immer: Nachricht lange drücken → Teilen/Kopieren → Erinna (Teilen-Menü bzw. Zwischenablage-Hinweis)
// Die Automation gibt jede Nachricht an die Aktion „Nachricht an Erinna“. Erinna prüft sie still auf dem iPhone,
// überspringt „Ok“, Emojis und Sicherheitscodes und meldet sich nur, wenn sie etwas einträgt.

// MARK: - Aktion für Kurzbefehle

struct MessageToErinnaIntent: AppIntent {
    static var title: LocalizedStringResource = "Nachricht an Erinna"
    static var description = IntentDescription("Für die Automation „Nachricht erhalten“ oder „Mitteilung erhalten“: Erinna prüft jede Nachricht still und trägt Termine und Aufgaben ein. Kurze Antworten wie „Ok“ und Sicherheitscodes überspringt sie. Sie meldet sich nur, wenn sie etwas einträgt.")
    static var openAppWhenRun = false

    @Parameter(title: "Nachricht", inputConnectionBehavior: .connectToPreviousIntentResult)
    var text: String

    @Parameter(title: "Absender")
    var sender: String?

    @Parameter(title: "App", default: "iMessage")
    var app: String

    static var parameterSummary: some ParameterSummary {
        Summary("\(\.$text) an Erinna")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        await MessageIngest.run(text: text, sender: sender ?? "", app: app)
        return .result()
    }
}

// MARK: - Still auswerten

@MainActor
enum MessageIngest {
    /// „Nachrichten“, „SMS“ → „iMessage“, „whatsapp“ → „WhatsApp“ …
    static func sourceName(_ app: String) -> String {
        let a = app.trimmingCharacters(in: .whitespacesAndNewlines)
        switch a.lowercased() {
        case "", "nachrichten", "nachricht", "messages", "message", "imessage", "sms", "mms": return "iMessage"
        case "whatsapp": return "WhatsApp"
        case "telegram": return "Telegram"
        case "signal": return "Signal"
        case "instagram": return "Instagram"
        case "snapchat": return "Snapchat"
        case "mail", "e-mail", "email", "gmail", "outlook": return "E-Mail"
        default: return a
        }
    }

    static func run(text: String, sender rawSender: String, app: String) async {
        let source = sourceName(app)
        SourceActivity.mark(source)
        MessagesAuto.markSeen()
        let clean = MessageFilter.clean(text)
        let sender = String(rawSender.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
        guard case .analyze = MessageFilter.verdict(clean) else { return }
        let memory = MessageMemory()
        guard !memory.isDuplicate(text: clean, sender: sender), memory.takeBudget() else { return }
        // Nachricht in mehreren Teilen: die vorige desselben Absenders als Zusammenhang mitschicken
        let input = memory.context(sender: sender).map { $0 + "\n" + clean } ?? clean
        let store = Store.shared
        let before = Set(store.db.items.map(\.id))
        let out = await store.ingestOutcome(text: input, source: source, sender: sender, keepEmpty: false)
        let new = out.created.filter { !before.contains($0.id) }
        // Hat die Nachricht etwas bewirkt (auch eine Verschiebung oder Absage), ist sie kein Zusammenhang für die nächste:
        // sonst würde sie mit der nächsten Nachricht desselben Absenders noch einmal ausgewertet
        memory.remember(clean, sender: sender, produced: !out.isEmpty)
        if !out.created.isEmpty { await store.applyCalendarAndReminders() }
        if !new.isEmpty { await Notifications.found(new, from: source) }
    }
}

// MARK: - Stand und Einrichtung

enum MessagesAuto {
    private static let seenKey = "erinna.imessage.lastSeen"

    static func markSeen() { UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: seenKey) }

    static var lastRun: Date? {
        let v = UserDefaults.standard.double(forKey: seenKey)
        return v > 0 ? Date(timeIntervalSince1970: v) : nil
    }

    /// Läuft, wenn in den letzten zwei Wochen mindestens eine Nachricht ankam
    static var active: Bool { lastRun.map { Date().timeIntervalSince($0) < 14 * 86400 } ?? false }

    static var statusText: String {
        guard let last = lastRun, active else { return "Noch nicht eingeschaltet" }
        return "✓ Läuft automatisch · zuletzt " + last.formatted(.relative(presentation: .named))
    }

    /// iOS 27 kann Automationen bei jeder Mitteilung einer App starten (auch WhatsApp & Co.)
    static var hasNotificationTrigger: Bool {
        ProcessInfo.processInfo.isOperatingSystemAtLeast(OperatingSystemVersion(majorVersion: 27, minorVersion: 0, patchVersion: 0))
    }
}

/// Abschnitt in „Apps verbinden“
struct MessagesAutoSection: View {
    @State private var showSetup = false
    @State private var tick = 0

    var body: some View {
        Section {
            HStack(spacing: 12) {
                Text("💬").font(.title3)
                VStack(alignment: .leading, spacing: 2) {
                    Text("iMessage & SMS").font(.body.weight(.semibold))
                    Text(MessagesAuto.statusText)
                        .font(.footnote)
                        .foregroundStyle(MessagesAuto.active ? Color.green : Color.secondary)
                }
                Spacer(minLength: 8)
                Button(MessagesAuto.active ? "Ansehen" : "Einschalten") { showSetup = true }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
            }
            .id(tick)
        } header: {
            Text("Nachrichten (automatisch)")
        } footer: {
            Text(MessagesAuto.hasNotificationTrigger
                 ? "Jede neue Nachricht geht still an Erinna. „Ok“, Emojis und Sicherheitscodes überspringt sie. Geht genauso mit WhatsApp, Signal oder Instagram."
                 : "Jede neue iMessage und SMS geht still an Erinna. „Ok“, Emojis und Sicherheitscodes überspringt sie.")
        }
        .sheet(isPresented: $showSetup, onDismiss: { tick += 1 }) { MessagesSetupView() }
    }
}

/// Einschalten: eine kurze, klare Anleitung (Apple erlaubt nur diesen Weg)
struct MessagesSetupView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var useNotificationTrigger = MessagesAuto.hasNotificationTrigger

    private var steps: [String] {
        if useNotificationTrigger {
            return [
                "Öffne **Kurzbefehle**, tippe unten auf **Automation**, dann auf **+**.",
                "Wähle **Mitteilung** und als App **Nachrichten**. Wähle **Sofort ausführen** und tippe auf **Weiter**.",
                "Tippe auf **Neuer leerer Kurzbefehl**. Suche die Aktion **Nachricht an Erinna** und tippe sie an.",
                "Tippe in der Aktion auf **Nachricht** und wähle **Mitteilung**. Tippe auf den Pfeil, dann bei **Absender** auf **Mitteilung → Titel**. Tippe auf **Fertig**.",
                "Für WhatsApp, Signal oder Instagram: dasselbe nochmal mit dieser App und bei **App** ihren Namen eintragen.",
            ]
        }
        return [
            "Öffne **Kurzbefehle**, tippe unten auf **Automation**, dann auf **+** und auf **Nachricht**.",
            "Bei **Absender** wähle **Beliebig** (gibt es das nicht: bei **Nachricht enthält** ein Leerzeichen eintragen). Wähle **Sofort ausführen** und tippe auf **Weiter**.",
            "Tippe auf **Neuer leerer Kurzbefehl**. Suche die Aktion **Nachricht an Erinna** und tippe sie an.",
            "Tippe in der Aktion auf **Nachricht** und wähle **Kurzbefehl-Eingabe → Inhalt**. Bei **Absender** wähle **Kurzbefehl-Eingabe → Absender**. Tippe auf **Fertig**.",
        ]
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if MessagesAuto.active {
                        Label(MessagesAuto.statusText, systemImage: "checkmark.circle.fill")
                            .font(.headline)
                            .foregroundStyle(.green)
                    }
                    Text("Ehrlich gesagt: Apple lässt keine App iMessages oder SMS lesen, auch nicht mit Erlaubnis. Erlaubt ist eine kleine Automatik in der App Kurzbefehle. Die schaltest du einmal ein, danach geht jede neue Nachricht still an Erinna. Ausgewertet wird auf deinem iPhone (oder mit deinem eigenen KI-Schlüssel).")
                        .foregroundStyle(.secondary)
                    if MessagesAuto.hasNotificationTrigger {
                        Picker("Weg", selection: $useNotificationTrigger) {
                            Text("Mitteilung (empfohlen)").tag(true)
                            Text("Nachricht").tag(false)
                        }
                        .pickerStyle(.segmented)
                    }
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(Array(steps.enumerated()), id: \.offset) { i, s in
                            HStack(alignment: .top, spacing: 12) {
                                Text("\(i + 1)")
                                    .font(.headline)
                                    .frame(width: 30, height: 30)
                                    .background(Color.brand.opacity(0.15), in: Circle())
                                    .accessibilityHidden(true)
                                Text(LocalizedStringKey(s)).font(.body)
                            }
                        }
                    }
                    Text("Beim ersten Mal fragt das iPhone, ob Kurzbefehle Daten an Erinna geben darf. Tippe auf **Immer erlauben**.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Button {
                        if let u = URL(string: "shortcuts://") { openURL(u) }
                    } label: {
                        Text("Kurzbefehle öffnen").font(.headline).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    VStack(alignment: .leading, spacing: 6) {
                        Label("Ohne Automatik geht es auch", systemImage: "hand.tap")
                            .font(.subheadline.weight(.semibold))
                        Text("Nachricht lange drücken → **Kopieren**, dann Erinna öffnen: Erinna merkt, wenn im kopierten Text ein Termin steckt, und fragt, ob sie ihn übernehmen soll.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Text("Danach: Lass dir zum Test schreiben „Morgen 15 Uhr Kaffee?“. Kurz darauf steht es in Erinna und hier steht „Läuft automatisch“.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding(24)
            }
            .navigationTitle("iMessage & SMS")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } } }
        }
    }
}
