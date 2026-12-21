import SwiftUI

/// Etwas, das der Erinna-Helfer auf dem Mac in WhatsApp, iMessage, Notizen usw. gefunden
/// und in den Kalender bzw. die Erinnerungen eingetragen hat.
struct MacFinding: Identifiable, Hashable {
    var id: String
    var title: String
    var notes: String
    var date: Date?
    var allDay: Bool
    var created: Date?
    var eventIdentifier: String?
    var reminderIdentifier: String?

    private var lines: [String] { notes.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }

    /// Erste Zeile: "Erinna · WhatsApp · Mama · 03.11."
    private var header: [String] {
        guard let first = lines.first(where: { $0.hasPrefix("Erinna") }) else { return [] }
        return first.components(separatedBy: "·").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
    var source: String { header.count > 1 ? header[1] : "Mac" }
    var sender: String { header.count > 2 ? header[2] : "" }
    var messageDate: String { header.count > 3 ? header[3] : "" }
    var quote: String {
        lines.first { $0.hasPrefix("„") || $0.hasPrefix("\"") }?.trimmingCharacters(in: CharacterSet(charactersIn: "„“\"")) ?? ""
    }
    /// z. B. "Mama hat dir geschrieben, du sollst kochen."
    var notice: String {
        lines.first { !$0.hasPrefix("Erinna") && !$0.hasPrefix("„") && !$0.hasPrefix("\"") && !$0.hasPrefix("erinna:") } ?? ""
    }
    var whenText: String {
        guard let date else { return "ohne Datum" }
        let iso = Day.iso(date)
        if allDay { return Day.human(iso) }
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return "\(Day.human(iso)) um \(f.string(from: date))"
    }
}

extension Store {
    private static let acceptedKey = "erinna.mac.accepted"

    var acceptedFindings: Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: Self.acceptedKey) ?? [])
    }

    func loadMacFindings() async {
        guard CalendarSync.authorized else { macFindings = []; return }
        let from = Day.date(Day.add(Day.today(), -60)) ?? Date()
        let to = Day.date(Day.add(Day.today(), 400)) ?? Date()
        var found = CalendarSync.deviceEvents(from: from, to: to).filter(\.fromMac).map { e in
            MacFinding(id: "ev-" + e.eventIdentifier, title: e.title, notes: e.notes, date: e.start, allDay: e.allDay,
                       created: e.created, eventIdentifier: e.eventIdentifier, reminderIdentifier: nil)
        }
        found += await CalendarSync.macReminders()
        // Wiederkehrende Termine nur einmal zeigen
        var seen = Set<String>()
        found = found.filter { seen.insert($0.id).inserted }
        macFindings = found.sorted { ($0.created ?? .distantPast) > ($1.created ?? .distantPast) }
    }

    func acceptFinding(_ f: MacFinding) {
        var s = acceptedFindings
        s.insert(f.id)
        UserDefaults.standard.set(Array(s), forKey: Self.acceptedKey)
        objectWillChange.send()
    }

    /// "Passt nicht": aus Kalender bzw. Erinnerungen löschen
    func rejectFinding(_ f: MacFinding) {
        if let id = f.eventIdentifier { CalendarSync.remove(eventId: id) }
        if let id = f.reminderIdentifier { CalendarSync.removeReminder(id) }
        macFindings.removeAll { $0.id == f.id }
        loadDeviceEvents()
    }
}

struct MacFindingRow: View {
    @EnvironmentObject var store: Store
    let finding: MacFinding

    var body: some View {
        let accepted = store.acceptedFindings.contains(finding.id)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: Source.symbol(for: finding.source))
                    .font(.caption)
                    .foregroundStyle(.white)
                    .frame(width: 24, height: 24)
                    .background(Color.brand.gradient, in: Circle())
                Text([finding.source, finding.sender, finding.messageDate].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if accepted { Image(systemName: "checkmark.seal.fill").foregroundStyle(.green) }
            }
            Text(finding.title).font(.body.weight(.semibold))
            Text(finding.whenText).font(.footnote).foregroundStyle(.secondary)
            if !finding.notice.isEmpty {
                Text(finding.notice).font(.subheadline)
            }
            if !finding.quote.isEmpty {
                Text("„\(finding.quote)“").font(.footnote).italic().foregroundStyle(.secondary).lineLimit(4)
            }
            if !accepted {
                HStack(spacing: 10) {
                    Button { withAnimation { store.acceptFinding(finding) } } label: {
                        Label("Passt", systemImage: "checkmark").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.green)
                    Button(role: .destructive) { withAnimation { store.rejectFinding(finding) } } label: {
                        Label("Weg", systemImage: "xmark").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
                .padding(.top, 2)
            }
        }
        .padding(.vertical, 4)
    }
}
