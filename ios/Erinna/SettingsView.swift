import SwiftUI
import AppIntents
import UserNotifications

/// Einstellungen: oben das Wichtige in Alltagssprache, Technisches unter „Für Profis“.
struct SettingsView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    /// true: als eigener Tab (ohne „Fertig“), false: als Blatt
    var inTab = false
    @AppStorage("erinna.onboarded") private var onboarded = false
    @State private var notificationsOn = false
    @State private var message: String?
    @State private var showSources = false
    /// Aus „Falsch erkannt“ Gelerntes (für die Zeile „Was Erinna gelernt hat“), neu gelesen bei jedem Erscheinen
    @State private var learned: [FeedbackMemory.Learned] = []
    @ObservedObject private var radar = ShoppingRadar.shared
    @ObservedObject private var listener = Listener.shared

    private func setting<T>(_ key: WritableKeyPath<Settings, T>) -> Binding<T> {
        Binding { store.db.settings[keyPath: key] } set: { store.db.settings[keyPath: key] = $0; store.save() }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button { showSources = true } label: {
                        Label("Apps verbinden", systemImage: "square.grid.2x2.fill").font(.body.weight(.semibold))
                    }
                } footer: {
                    Text("E-Mail, Telegram, Screenshots, Kalender und Geburtstage. Was verbunden ist, liest Erinna von selbst.")
                }

                Section("Du") {
                    TextField("Dein Vorname", text: setting(\.name))
                }

                Section {
                    NavigationLink {
                        ReminderSettingsView()
                    } label: {
                        SettingsRow(symbol: "bell.badge.fill", color: .red, title: "Erinnerungen", subtitle: reminderSummary)
                    }
                    NavigationLink {
                        ShoppingSettingsView()
                    } label: {
                        SettingsRow(symbol: "cart.fill", color: .green, title: "Einkaufen unterwegs",
                                    subtitle: radar.enabled ? (radar.hasAlways ? "An: erinnert dich im Laden" : "Braucht Standort „Immer“") : "Aus")
                    }
                    Button { AppRouter.shared.openListening = true } label: {
                        SettingsRow(symbol: "ear.fill", color: .orange, title: "Zuhören",
                                    subtitle: listener.isOn ? "Hört gerade zu" : (listener.consented ? "Bereit: starten mit „Hey Siri, Erinna hör zu“" : "Aus"))
                    }
                    .foregroundStyle(.primary)
                    NavigationLink {
                        LearnedView()
                    } label: {
                        SettingsRow(symbol: "hand.thumbsdown.fill", color: .purple, title: "Was Erinna gelernt hat", subtitle: learnedSummary)
                    }
                    if !notificationsOn {
                        Button("Mitteilungen erlauben") {
                            Task { @MainActor in
                                let s = await UNUserNotificationCenter.current().notificationSettings()
                                if s.authorizationStatus == .notDetermined {
                                    notificationsOn = await Notifications.requestAccess()
                                    await store.refreshSideEffects()
                                } else if let url = URL(string: UIApplication.openSettingsURLString) {
                                    openURL(url)
                                }
                            }
                        }
                    }
                } header: {
                    Text("Erinnern")
                } footer: {
                    Text("Beispiel: " + ReminderPlanner.example(settings: store.db.settings) + ". Wie oft und wann, stellst du unter „Erinnerungen“ ein.")
                }

                Section {
                    Toggle("Termine in meinen Kalender eintragen", isOn: Binding {
                        store.db.settings.calendarSync && CalendarSync.authorized
                    } set: { on in
                        Task { @MainActor in
                            let ok = await store.setCalendar(on)
                            if on && !ok { message = "Ohne Zugriff auf den Kalender geht das nicht. Du kannst ihn in den iPhone-Einstellungen → Erinna → Kalender erlauben." }
                        }
                    })
                    Toggle("Meine anderen Termine in Erinna zeigen", isOn: Binding {
                        store.db.settings.showDeviceCalendar && CalendarSync.authorized
                    } set: { on in
                        Task { @MainActor in
                            if on && !CalendarSync.authorized { _ = await CalendarSync.requestAccess() }
                            store.db.settings.showDeviceCalendar = on
                            store.save()
                            store.loadDeviceEvents()
                        }
                    })
                } header: {
                    Text("Kalender")
                } footer: {
                    Text("Jeder erkannte Termin kommt von selbst in den Kalender „Erinna“. Google-, Outlook- oder Uni-Kalender, die auf dem iPhone eingerichtet sind, erscheinen auch in Erinna.")
                }

                Section("Kontakte") {
                    Button("Geburtstage aus Kontakten holen") {
                        Task { @MainActor in message = await store.importBirthdays() }
                    }
                }

                Section {
                    Button("Einrichtung nochmal ansehen") { onboarded = false }
                    NavigationLink("Für Profis") { ProSettingsView() }
                } footer: {
                    Text("Alle Daten bleiben auf deinem iPhone. Erinna Test-Version \(appVersion)")
                }
            }
            .navigationTitle("Einstellungen")
            .navigationBarTitleDisplayMode(inTab ? .large : .inline)
            .toolbar {
                if !inTab {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Fertig") { dismiss() }
                    }
                }
            }
            .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("OK", role: .cancel) {}
            }
            .task { notificationsOn = await Notifications.isAuthorized() }
            .onAppear { learned = FeedbackMemory().learned() }
            .sheet(isPresented: $showSources) { SourcesView() }
        }
        .overlay(alignment: .bottom) { ToastBanner() }
    }

    /// "Mama · WhatsApp und 2 weitere" oder ein kurzer Hinweis, solange noch nichts gelernt ist
    private var learnedSummary: String {
        guard let first = learned.first else { return "Lernt aus „Falsch erkannt“" }
        return learned.count == 1 ? first.label : "\(first.label) und \(learned.count - 1) weitere"
    }

    /// Versionsnummer aus dem App-Paket (MARKETING_VERSION im Xcode-Projekt)
    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.5"
    }

    private var reminderSummary: String {
        let s = store.db.settings
        let name: String
        switch s.matchingPreset {
        case "wenig": name = "Wenig"
        case "viel": name = "Viel"
        case "normal": name = "Normal"
        default: name = "Eigene"
        }
        let days = s.daysBefore == 0 ? "nur am Tag" : (s.daysBefore == 1 ? "ab 1 Tag vorher" : "ab \(s.daysBefore) Tage vorher")
        let t = ReminderPlanner.briefingTime(s)
        return "\(name): \(days), um " + String(format: "%d:%02d", t.hour, t.minute)
    }
}

/// Zeile mit farbigem Symbol, Titel und kurzer Beschreibung (wie in den iPhone-Einstellungen)
struct SettingsRow: View {
    var symbol: String
    var color: Color
    var title: String
    var subtitle: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(color, in: RoundedRectangle(cornerRadius: 7))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(subtitle).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
            }
        }
        .padding(.vertical, 2)
    }
}

/// Technisches: Claude-Schlüssel, Modell, Siri, Beispieldaten, alles löschen
struct ProSettingsView: View {
    @EnvironmentObject var store: Store
    @State private var apiKey = Keychain.get("anthropic_api_key") ?? ""
    @State private var testing = false
    @State private var message: String?
    @State private var confirmReset = false

    private func setting<T>(_ key: WritableKeyPath<Settings, T>) -> Binding<T> {
        Binding { store.db.settings[keyPath: key] } set: { store.db.settings[keyPath: key] = $0; store.save() }
    }

    var body: some View {
        Form {
            Section {
                SecureField("API-Schlüssel (sk-ant-…)", text: $apiKey)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onSubmit { saveKey() }
                Picker("Modell", selection: setting(\.model)) {
                    Text("Claude Opus 5.5 (beste Erkennung)").tag("claude-opus-5-5")
                    Text("Claude Haiku 5.5 (sehr günstig)").tag("claude-haiku-5-5")
                }
                Button {
                    saveKey()
                    testing = true
                    Task { @MainActor in message = await Extractor.testKey(model: store.db.settings.model); testing = false }
                } label: {
                    HStack { Text("Speichern & testen"); if testing { Spacer(); ProgressView() } }
                }
                .disabled(apiKey.isEmpty || testing)
            } header: {
                Text("KI-Erkennung")
            } footer: {
                Text("Ohne Schlüssel erkennt Erinna auf dem iPhone selbst: mit Apple Intelligence (ab iOS 26, kostenlos, nichts verlässt das iPhone), sonst mit Regeln für typische deutsche Sätze. Mit einem Claude-Schlüssel versteht sie fast jede Formulierung und liest Briefe, Tickets und PDFs. Dann geht der Text (mit Foto oder PDF) an Anthropic, und klingt er nach einer Verschiebung oder Absage, auch Name und Zeit der dazu passenden Termine aus Erinna (nicht alle).\nAktuell: \(Extractor.name(model: store.db.settings.model)).\nApple Intelligence: \(OnDeviceAI.statusText).")
            }

            Section {
                SiriTipView(intent: RememberIntent())
                ShortcutsLink()
            } header: {
                Text("Siri & Kurzbefehle")
            } footer: {
                Text("Sag „Hey Siri, Erinna merken“. In der Kurzbefehle-App gibt es außerdem „Automatisch an Erinna“ und „Erinna: Neues suchen“.")
            }

            Section {
                Button("Beispiele laden") { Task { @MainActor in await store.seedDemo(); message = "Beispiele geladen." } }
                Button("Alles löschen", role: .destructive) { confirmReset = true }
            } header: {
                Text("Daten")
            } footer: {
                Text("Beispiele landen wie echte Einträge in Kalender und Erinnerungen.")
            }
        }
        .navigationTitle("Für Profis")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { saveKey() }
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) {}
        }
        .confirmationDialog("Wirklich alle Einträge und Nachrichten löschen?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Alles löschen", role: .destructive) { store.resetAll() }
        }
    }

    private func saveKey() {
        Keychain.set("anthropic_api_key", apiKey.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
