import SwiftUI

/// Notizen automatisch lesen.
/// Ehrlich: Apple lässt keine App direkt in die Notizen-App schauen, auch nicht mit Erlaubnis (auch nicht in iOS 27).
/// Erlaubt ist eine Automation in der App Kurzbefehle: „Notizen wird geschlossen“ → „Notizen suchen“ → „Notizen an Erinna“.
/// Sie wird einmal eingeschaltet, danach bekommt Erinna nach jedem Schreiben die zuletzt geänderten Notizen und liest nur neue Zeilen.
enum NotesAuto {
    /// Fertige Vorlage (Kurzbefehl mit Automation) als iCloud-Link. Leer, solange es sie noch nicht gibt;
    /// dann zeigt Erinna die kurze Anleitung. Mit Link sind es nur noch: öffnen, „Hinzufügen“, Schalter an.
    static let templateLink = ""

    static var lastRun: Date? { SourceActivity.last("Notizen") }
    /// Läuft, wenn die Automation in den letzten drei Wochen mindestens einmal etwas geschickt hat
    static var active: Bool { lastRun.map { Date().timeIntervalSince($0) < 21 * 86400 } ?? false }

    static var statusText: String {
        guard let last = lastRun, active else { return "Noch nicht eingeschaltet" }
        return "✓ Läuft automatisch · zuletzt " + last.formatted(.relative(presentation: .named))
    }
}

/// Abschnitt in „Apps verbinden“
struct NotesAutoSection: View {
    @State private var showSetup = false
    @State private var tick = 0

    var body: some View {
        Section {
            HStack(spacing: 12) {
                Text("🗒️").font(.title3)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Notizen").font(.body.weight(.semibold))
                    Text(NotesAuto.statusText)
                        .font(.footnote)
                        .foregroundStyle(NotesAuto.active ? Color.green : Color.secondary)
                }
                Spacer(minLength: 8)
                Button(NotesAuto.active ? "Ansehen" : "Einschalten") { showSetup = true }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
            }
            .id(tick)
        } header: {
            Text("Notizen (automatisch)")
        } footer: {
            Text("Jedes Mal, wenn du die Notizen-App verlässt, bekommt Erinna deine zuletzt geänderten Notizen und trägt Termine, Aufgaben und Ziele ein. Sie liest nur neue Zeilen.")
        }
        .sheet(isPresented: $showSetup, onDismiss: { tick += 1 }) { NotesSetupView() }
    }
}

/// Einschalten der Notizen-Automatik: mit Vorlage drei Tipps, sonst eine kurze, klare Anleitung.
struct NotesSetupView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    private var steps: [String] {
        if !NotesAuto.templateLink.isEmpty {
            return [
                "Tippe unten auf **Vorlage öffnen**.",
                "Tippe in Kurzbefehle auf **Hinzufügen**.",
                "Schalte oben den Schalter **an**. Fertig.",
            ]
        }
        return [
            "Öffne **Kurzbefehle**, tippe unten auf **Automation**, dann auf **+** und auf **App**.",
            "Wähle **Notizen**, setze den Haken nur bei **Wird geschlossen**, wähle **Sofort ausführen** und tippe auf **Weiter**.",
            "Tippe auf **Neuer leerer Kurzbefehl**. Suche die Aktion **Notizen suchen** und tippe sie an. Stell darin **Sortieren nach: Änderungsdatum** und **Limit: 5** ein.",
            "Suche die Aktion **Notizen an Erinna** und tippe sie an. Sie verbindet sich von selbst. Tippe auf **Fertig**.",
        ]
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if NotesAuto.active {
                        Label(NotesAuto.statusText, systemImage: "checkmark.circle.fill")
                            .font(.headline)
                            .foregroundStyle(.green)
                    }
                    Text("Ehrlich gesagt: Apple lässt keine App direkt in die Notizen-App schauen, auch nicht mit Erlaubnis. Erlaubt ist eine kleine Automatik in der App Kurzbefehle. Die schaltest du einmal ein, danach läuft alles von selbst.")
                        .foregroundStyle(.secondary)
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
                    Text("Beim ersten Mal fragt das iPhone, ob Kurzbefehle auf Notizen zugreifen und sie an Erinna geben darf. Tippe auf **Immer erlauben**.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Button {
                        if let u = URL(string: NotesAuto.templateLink.isEmpty ? "shortcuts://" : NotesAuto.templateLink) { openURL(u) }
                    } label: {
                        Text(NotesAuto.templateLink.isEmpty ? "Kurzbefehle öffnen" : "Vorlage öffnen")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    Text("Danach: Schreib eine Notiz, z. B. „Freitag 10 Uhr Zahnarzt“, und verlasse die Notizen-App. Kurz darauf steht der Termin in Erinna und hier steht „Läuft automatisch“.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding(24)
            }
            .navigationTitle("Notizen automatisch")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } } }
        }
    }
}
