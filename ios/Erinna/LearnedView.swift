import SwiftUI

/// Einstellungen → „Was Erinna gelernt hat“: von wem oder was Erinna nach „Falsch erkannt“ nur noch leise
/// oder gar nichts mehr einträgt (siehe FeedbackMemory). Einzeln vergessen (Knopf oder Wischen) oder alles auf einmal.
struct LearnedView: View {
    @State private var learned: [FeedbackMemory.Learned] = []
    @State private var confirmReset = false

    var body: some View {
        List {
            if learned.isEmpty {
                Section {
                    EmptyHint(symbol: "hand.thumbsdown", title: "Noch nichts gelernt",
                              text: "Tippst du bei etwas Erkanntem auf „Falsch erkannt“, merkt Erinna sich das. Kommt von jemandem öfter Falsches, zeigt sie dir von dort weniger.")
                }
            } else {
                Section {
                    ForEach(learned) { entry in
                        HStack(spacing: 8) {
                            SettingsRow(symbol: entry.verdict == .skip ? "eye.slash.fill" : "bell.slash.fill",
                                        color: entry.verdict == .skip ? .gray : .orange,
                                        title: entry.label.isEmpty ? "Unbekannt" : entry.label,
                                        subtitle: entry.verdict == .skip ? "Trägt Erinna nicht mehr ein" : "Trägt Erinna nur noch leise ein")
                            Spacer(minLength: 4)
                            Button("Vergessen") { forget(entry) }
                                .font(.footnote)
                                .buttonStyle(.borderless)
                        }
                        .swipeActions {
                            Button(role: .destructive) { forget(entry) } label: {
                                Label("Vergessen", systemImage: "arrow.uturn.backward")
                            }
                        }
                    }
                } footer: {
                    Text("Leise heißt: keine Mitteilung beim Eintragen, Erinnerungen nur kurz vorher und ohne Ton. Nach „Vergessen“ ist wieder alles normal.")
                }

                Section {
                    Button("Alles vergessen", role: .destructive) { confirmReset = true }
                } footer: {
                    Text("Alles bleibt auf deinem iPhone.")
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Was Erinna gelernt hat")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: reload)
        .confirmationDialog("Soll Erinna alles vergessen, was sie gelernt hat?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Alles vergessen", role: .destructive) {
                FeedbackMemory().reset()
                withAnimation { reload() }
            }
        } message: {
            Text("Danach trägt sie wieder alles ganz normal ein.")
        }
    }

    private func reload() {
        learned = FeedbackMemory().learned()
    }

    private func forget(_ entry: FeedbackMemory.Learned) {
        FeedbackMemory().forget(entry.id)
        withAnimation { reload() }
    }
}
