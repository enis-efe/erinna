import SwiftUI
import UIKit

/// Kopierter Text mit Termin: Wenn du eine Nachricht kopierst (z. B. in iMessage lange drücken → Kopieren)
/// und Erinna öffnest, schaut Erinna, OHNE den Text zu lesen, ob darin ein Termin, Flug oder eine Sendung steckt
/// (iOS erkennt das selbst). Dann erscheint oben ein Hinweis mit „Übernehmen“. Erst dein Tipp gibt den Text frei
/// (Apples „Einfügen“-Knopf, deshalb ohne Nachfrage). Jeder kopierte Text wird höchstens einmal angeboten.
@MainActor
final class ClipboardWatch: ObservableObject {
    static let shared = ClipboardWatch()
    private static let handledKey = "erinna.clipboard.handled"

    @Published private(set) var suggestion = false
    @Published private(set) var lastResult: String?

    /// Beim Öffnen von Erinna aufrufen
    func check() {
        let pb = UIPasteboard.general
        let count = pb.changeCount
        guard pb.hasStrings, count != UserDefaults.standard.integer(forKey: Self.handledKey) else {
            suggestion = false
            return
        }
        // Nur fragen, OB ein Termin, Flug oder eine Sendung darin steckt (iOS liest selbst, Erinna sieht den Text nicht)
        let keys: Set<PartialKeyPath<UIPasteboard.DetectedValues>> = [
            \UIPasteboard.DetectedValues.calendarEvents,
            \UIPasteboard.DetectedValues.flightNumbers,
            \UIPasteboard.DetectedValues.shipmentTrackingNumbers,
        ]
        Task { @MainActor in
            let found = (try? await UIPasteboard.general.detectedPatterns(for: keys)) ?? []
            self.suggestion = !found.isEmpty && UIPasteboard.general.changeCount == count
        }
    }

    func dismiss() {
        UserDefaults.standard.set(UIPasteboard.general.changeCount, forKey: Self.handledKey)
        suggestion = false
    }

    func take(_ strings: [String]) async {
        dismiss()
        let text = strings.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let out = await Store.shared.ingestOutcome(text: String(text.prefix(8000)), source: "Kopiert")
        let items = out.created
        if items.isEmpty, let change = out.changeLines.first {
            lastResult = change
        } else {
            lastResult = items.isEmpty ? "Darin habe ich nichts zum Eintragen gefunden."
                : "Eingetragen: " + items.prefix(3).map { "\($0.category.emoji) \($0.title)" }.joined(separator: ", ")
        }
        try? await Task.sleep(nanoseconds: 8_000_000_000)
        lastResult = nil
    }

    var visible: Bool { suggestion || lastResult != nil }
}

/// Hinweis oben in „Als Nächstes“
struct ClipboardBanner: View {
    @ObservedObject private var watch = ClipboardWatch.shared

    var body: some View {
        if watch.suggestion {
            VStack(alignment: .leading, spacing: 10) {
                Label("Im kopierten Text steckt vielleicht ein Termin", systemImage: "doc.on.clipboard")
                    .font(.subheadline.weight(.semibold))
                HStack(spacing: 10) {
                    PasteButton(payloadType: String.self) { strings in
                        Task { @MainActor in await watch.take(strings) }
                    }
                    .buttonBorderShape(.capsule)
                    .labelStyle(.titleAndIcon)
                    Button("Nein danke") { watch.dismiss() }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                }
                Text("Erinna liest den Text erst, wenn du auf „Einsetzen“ tippst.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
        } else if let r = watch.lastResult {
            Label(r, systemImage: "checkmark.circle.fill")
                .font(.footnote)
                .foregroundStyle(.green)
        }
    }
}
