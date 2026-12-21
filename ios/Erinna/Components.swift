import SwiftUI

/// Farbiges Symbol einer Kategorie (abgerundetes Quadrat mit Emoji)
struct CategoryBadge: View {
    let category: Category
    var size: CGFloat = 36
    var body: some View {
        Text(category.emoji)
            .font(.system(size: size * 0.5))
            .frame(width: size, height: size)
            .background(category.color.opacity(0.16), in: RoundedRectangle(cornerRadius: size * 0.3, style: .continuous))
    }
}

/// Eine Zeile für Aufgaben, Termine und Ziele
struct ItemRow: View {
    @EnvironmentObject var store: Store
    let item: Item
    var subtitle: String?
    var isNew = false
    /// Überschneidet sich mit einem anderen Termin (vorher berechnet, siehe Store.clashingItems)
    var clash = false
    var onTap: () -> Void = {}

    var defaultSubtitle: String {
        var parts: [String] = []
        if let d = item.date { parts.append((item.dateKind == "deadline" ? "bis " : "") + Day.human(d)) }
        if let t = item.time { parts.append(t + (item.endTime.map { "–\($0)" } ?? "")) }
        parts.append(item.sender.isEmpty ? item.source : "\(item.sender) · \(item.source)")
        if item.mentions > 1 { parts.append("\(item.mentions)× erwähnt") }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        HStack(spacing: 12) {
            CategoryBadge(category: item.category)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(item.title)
                        .font(.body.weight(.medium))
                        .strikethrough(item.status == .done)
                        .foregroundStyle(item.status == .open ? .primary : .secondary)
                        .lineLimit(2)
                    if item.status == .open && item.priority == "high" {
                        Image(systemName: "exclamationmark.circle.fill")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                            .accessibilityLabel("Wichtig")
                    }
                    if isNew {
                        Text("Neu")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.brand, in: Capsule())
                    }
                }
                Text(subtitle ?? defaultSubtitle)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                if clash { ClashMarker() }
            }
            Spacer(minLength: 4)
            if item.type != .goal {
                Button {
                    withAnimation { store.setStatus(item.id, item.status == .done ? .open : .done) }
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                } label: {
                    Image(systemName: item.status == .done ? "checkmark.circle.fill" : "circle")
                        .font(.title2)
                        .foregroundStyle(item.status == .done ? Color.green : Color.secondary.opacity(0.6))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.status == .done ? "Als offen markieren" : "Erledigt")
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
        .swipeActions(edge: .leading) {
            Button { store.setStatus(item.id, .done) } label: { Label("Erledigt", systemImage: "checkmark") }.tint(.green)
        }
        .swipeActions(edge: .trailing) {
            Button { store.snooze(item.id) } label: { Label("Morgen erinnern", systemImage: "moon.zzz") }.tint(.orange)
            // Automatisch Gefundenes: „Falsch erkannt“, Erinna lernt daraus (über setStatus → FeedbackMemory)
            let wrong = item.canMarkWrong
            Button(role: .destructive) {
                store.setStatus(item.id, .dismissed)
                if wrong { Toast.shared.show(Toast.learned) }
            } label: {
                Label(wrong ? "Falsch erkannt" : "Ignorieren", systemImage: wrong ? "hand.thumbsdown" : "eye.slash")
            }
        }
    }
}

extension Item {
    /// Offen und automatisch gefunden (aus einer Quelle, aus der Erinna lernt): Ablehnen heißt dann „Falsch erkannt“.
    /// Abgelehnt wird immer über `store.setStatus(id, .dismissed)`, damit Erinna sich das merkt (FeedbackMemory).
    var canMarkWrong: Bool { status == .open && FeedbackMemory.learns(source: source) }
}

/// Kleines orangefarbenes Zeichen: Dieser Termin überschneidet sich mit einem anderen
struct ClashMarker: View {
    var body: some View {
        Label("Überschneidung", systemImage: "exclamationmark.triangle.fill")
            .labelStyle(.titleAndIcon)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.orange)
            .accessibilityLabel("Überschneidet sich mit einem anderen Termin")
    }
}

/// Kurze Bestätigung unten im Bild, z. B. „Okay, Erinna merkt sich das.“ Verschwindet nach gut 2 Sekunden von selbst.
/// Angezeigt von `ToastBanner` (in jedem Tab eingebaut), damit sie auch nach dem Schließen der Details zu sehen ist.
@MainActor
final class Toast: ObservableObject {
    static let shared = Toast()
    static let learned = "Okay, Erinna merkt sich das."
    static let cancelled = "Okay, ausgetragen."

    @Published private(set) var text: String?
    private var hideTask: Task<Void, Never>?

    func show(_ text: String) {
        withAnimation(.snappy) { self.text = text }
        UIAccessibility.post(notification: .announcement, argument: text)
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            guard let self, !Task.isCancelled else { return }
            withAnimation(.snappy) { self.text = nil }
        }
    }
}

/// Die Bestätigung aus `Toast`, unten über der Tab-Leiste. Einbauen mit `.overlay(alignment: .bottom) { ToastBanner() }`.
struct ToastBanner: View {
    @ObservedObject private var toast = Toast.shared

    var body: some View {
        if let text = toast.text {
            Label {
                Text(text)
            } icon: {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.regularMaterial, in: Capsule())
            .shadow(color: .black.opacity(0.12), radius: 8, y: 2)
            .padding(.bottom, 12)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .allowsHitTesting(false)
            // VoiceOver bekommt den Text als Ansage (Toast.show)
            .accessibilityHidden(true)
        }
    }
}

/// Zeile für einen Termin aus dem iPhone-Kalender
struct DeviceEventRow: View {
    let event: DeviceEvent
    var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 2).fill(event.color).frame(width: 4, height: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(event.title).font(.body.weight(.medium)).lineLimit(2)
                Text("\(event.timeText) · \(event.calendar)").font(.footnote).foregroundStyle(.secondary)
            }
            Spacer()
        }
    }
}

struct EmptyHint: View {
    let symbol: String
    let title: String
    let text: String
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 40)).foregroundStyle(.tint)
            Text(title).font(.headline)
            Text(text).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
    }
}

extension Color {
    static let brand = Color.indigo
    static let brandGradient = LinearGradient(colors: [Color(red: 0.36, green: 0.32, blue: 0.95), Color(red: 0.62, green: 0.32, blue: 0.93)],
                                              startPoint: .topLeading, endPoint: .bottomTrailing)
}
