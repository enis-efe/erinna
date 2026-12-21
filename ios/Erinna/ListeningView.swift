import SwiftUI
import AppIntents

/// Zuhören: einmal zustimmen, dann mit einem Knopf (oder „Hey Siri, Erinna hör zu“) starten.
struct ListeningView: View {
    @ObservedObject private var listener = Listener.shared
    @Environment(\.dismiss) private var dismiss
    @State private var showInfo = false

    var body: some View {
        NavigationStack {
            Group {
                if listener.consented {
                    main
                } else {
                    consent
                }
            }
            .navigationTitle("Zuhören")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } }
            }
        }
    }

    // MARK: Zustimmung (einmalig)

    private var consent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Image(systemName: "ear.badge.waveform")
                    .font(.system(size: 54))
                    .foregroundStyle(Color.brand)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 8)
                Text("Erinna kann zuhören und Termine und Aufgaben eintragen, die du sagst.")
                    .font(.title3.weight(.semibold))
                VStack(alignment: .leading, spacing: 12) {
                    bullet("mic.fill", "Nur wenn du es startest. Solange Erinna zuhört, zeigt das iPhone oben einen orangen Punkt.")
                    bullet("lock.fill", "Die Sprache wird auf deinem iPhone erkannt. Audio wird nie gespeichert oder verschickt.")
                    bullet("text.badge.checkmark", "Nur Sätze wie „Ich muss morgen um 10 Oma anrufen“ werden ausgewertet. Alles andere wird sofort vergessen.")
                    bullet("phone.down.fill", "Bei Telefonaten macht Erinna Pause. Nimm andere nur auf, wenn sie einverstanden sind.")
                    bullet("battery.25", "Endet von selbst nach der eingestellten Zeit oder wenn der Akku unter 20 % fällt.")
                }
                Button {
                    listener.giveConsent()
                    Task { @MainActor in await listener.start() }
                } label: {
                    Text("Zustimmen und zuhören").font(.headline).frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                Text("Du kannst die Zustimmung jederzeit hier zurücknehmen.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(24)
        }
    }

    private func bullet(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).foregroundStyle(Color.brand).frame(width: 24)
            Text(text)
        }
    }

    // MARK: Zuhören

    private var statusText: String {
        switch listener.state {
        case .idle: return listener.mode == .quick && listener.quickResult != nil ? "" : "Tippe, damit Erinna zuhört"
        case .listening: return listener.mode == .quick ? "Sprich jetzt …" : "Erinna hört zu · \(listener.durationText)"
        case .paused(let why): return why
        case .failed(let why): return why
        }
    }

    private var main: some View {
        Form {
            Section {
                VStack(spacing: 16) {
                    Button {
                        Task { @MainActor in
                            if listener.isOn { listener.stop() } else { await listener.start() }
                        }
                    } label: {
                        ZStack {
                            Circle()
                                .fill(listener.isOn ? Color.red.opacity(0.15) : Color.brand.opacity(0.12))
                                .frame(width: 150, height: 150)
                                .scaleEffect(1 + CGFloat(listener.level) * 0.35)
                                .animation(.easeOut(duration: 0.15), value: listener.level)
                            Circle()
                                .fill(listener.isOn ? Color.red : Color.brand)
                                .frame(width: 104, height: 104)
                            Image(systemName: listener.isOn ? "stop.fill" : "mic.fill")
                                .font(.system(size: 40, weight: .semibold))
                                .foregroundStyle(.white)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(listener.isOn ? "Zuhören beenden" : "Zuhören starten")

                    Text(statusText)
                        .font(.headline)
                        .multilineTextAlignment(.center)
                    if case .paused = listener.state {
                        Button("Weiter zuhören") { listener.resume() }.buttonStyle(.bordered)
                    }
                    if listener.isOn, !listener.heard.isEmpty {
                        Text("„\(listener.heard)“")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .italic()
                            .multilineTextAlignment(.center)
                            .lineLimit(3)
                    }
                    if let r = listener.quickResult {
                        Text(r).font(.callout).multilineTextAlignment(.center)
                    }
                    if !listener.isOn {
                        Button {
                            Task { @MainActor in await listener.startQuick() }
                        } label: {
                            Label("Nur kurz etwas sagen", systemImage: "waveform")
                        }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
            } footer: {
                Text("„Nur kurz etwas sagen“: einmal sprechen, z. B. „Freitag 15 Uhr Friseur“, Erinna trägt es sofort ein. Auch mit „Hey Siri, Erinna hör zu“.")
            }

            if !listener.found.isEmpty {
                Section("Eingetragen") {
                    ForEach(listener.found) { i in
                        HStack {
                            Text(i.category.emoji)
                            VStack(alignment: .leading) {
                                Text(i.title)
                                if i.date != nil { Text(ReminderText.when(i, ref: Day.today())).font(.caption).foregroundStyle(.secondary) }
                            }
                            Spacer()
                            Button("Rückgängig") { listener.undo(i) }
                                .font(.footnote)
                                .buttonStyle(.borderless)
                        }
                    }
                }
            }

            Section {
                Picker("Zuhören für", selection: Binding(get: { listener.minutes }, set: { listener.minutes = $0 })) {
                    Text("30 Minuten").tag(30)
                    Text("1 Stunde").tag(60)
                    Text("2 Stunden").tag(120)
                    Text("Bis ich stoppe").tag(0)
                }
                Toggle("Mitschrift im Eingang behalten", isOn: Binding(get: { listener.keepText }, set: { listener.keepText = $0 }))
            } footer: {
                Text("Aus: Im Eingang steht nur „Beim Zuhören erkannt“, nicht was gesagt wurde. Audio wird nie gespeichert.")
            }

            Section {
                DisclosureGroup("Was geht, was nicht", isExpanded: $showInfo) {
                    Text("Apple erlaubt keiner App, heimlich oder von selbst dauerhaft mitzuhören. Deshalb startest du das Zuhören selbst: hier, mit Siri („Erinna hör zu“), über die Action-Taste oder das Kontrollzentrum (Kurzbefehl „Erinna zuhören lassen“). Danach läuft es auch bei gesperrtem Bildschirm weiter.")
                        .font(.footnote)
                }
                Button("Zustimmung zurücknehmen", role: .destructive) { listener.withdrawConsent() }
            }
        }
    }
}

// MARK: - Siri, Kurzbefehle, Action-Taste

struct StartListeningIntent: AppIntent {
    static var title: LocalizedStringResource = "Erinna zuhören lassen"
    static var description = IntentDescription("Erinna hört zu und trägt Termine und Aufgaben ein, die du sagst, bis du stoppst oder die Zeit um ist.")
    static var openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        AppRouter.shared.openListening = true
        if Listener.shared.consented { await Listener.shared.start() }
        return .result()
    }
}

struct StopListeningIntent: AppIntent {
    static var title: LocalizedStringResource = "Erinna: Zuhören beenden"
    static var description = IntentDescription("Beendet das Zuhören.")
    static var openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult {
        Listener.shared.stop()
        return .result()
    }
}
