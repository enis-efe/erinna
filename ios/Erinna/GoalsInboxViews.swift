import SwiftUI

// MARK: - Ziele (stehen unten in „Als Nächstes“)

struct GoalCard: View {
    @EnvironmentObject var store: Store
    let goal: Item
    @State private var editingSaved = false
    @State private var savedText = ""

    var body: some View {
        let days = goal.date.map { Day.between(Day.today(), $0) }
        let progress = goal.goalAmount.flatMap { a in a > 0 ? min(1, (goal.savedAmount ?? 0) / a) : nil }
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(goal.title).font(.title3.weight(.bold)).strikethrough(goal.status == .done)
                    if let d = goal.date { Text("bis \(Day.long(d)) \(d.prefix(4))").font(.subheadline).foregroundStyle(.secondary) }
                }
                Spacer()
                if let days, days >= 0 {
                    VStack(spacing: 0) {
                        Text("\(days)").font(.system(size: 30, weight: .heavy, design: .rounded)).foregroundStyle(Color.brandGradient)
                        Text(days == 1 ? "Tag" : "Tage").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if let amount = goal.goalAmount {
                ProgressView(value: progress ?? 0)
                    .tint(.purple)
                HStack {
                    Text("\(Planner.euro(goal.savedAmount ?? 0)) von \(Planner.euro(amount))").font(.subheadline)
                    Spacer()
                    if let pm = Planner.perMonth(goal) {
                        Text("\(Planner.euro(pm)) / Monat").font(.subheadline.weight(.semibold)).foregroundStyle(.purple)
                    }
                }
                Button {
                    savedText = goal.savedAmount.map { String(Int($0)) } ?? ""
                    editingSaved = true
                } label: {
                    Label("Gespart eintragen", systemImage: "eurosign.circle")
                        .font(.subheadline.weight(.medium))
                }
                .buttonStyle(.bordered)
            }
            Text("Erinna erinnert dich jeden Sonntag daran.").font(.caption).foregroundStyle(.secondary)
        }
        .padding(18)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .alert("Wie viel hast du schon?", isPresented: $editingSaved) {
            TextField("Betrag in €", text: $savedText).keyboardType(.numberPad)
            Button("Speichern") {
                var g = goal
                g.savedAmount = Double(savedText.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: "."))
                store.update(g)
            }
            Button("Abbrechen", role: .cancel) {}
        }
    }
}

// MARK: - Eingang: alles, was Erinna gelesen hat, gegliedert nach Herkunft

/// Nachrichten einer Herkunft (E-Mail, Telegram, WhatsApp, Screenshots …)
struct InboxGroup: Identifiable {
    var name: String
    var messages: [InboxMessage]
    var id: String { name }
    var emoji: String { InboxGroup.emoji(for: name) }

    static func name(for source: String) -> String {
        switch SourceActivity.normalize(source) {
        case "Screenshot", "Foto", "Screenshots": return "Screenshots & Fotos"
        case "Manuell", "": return "Selbst eingetragen"
        case "Geteilt": return "Geteilt"
        case let s: return s
        }
    }

    static func emoji(for name: String) -> String {
        switch name {
        case "WhatsApp": return "💬"
        case "Telegram": return "✈️"
        case "Nachrichten": return "💭"
        case "E-Mail": return "✉️"
        case "Notizen": return "🗒️"
        case "Screenshots & Fotos": return "📸"
        case "PDF": return "📄"
        case "Siri": return "🎙️"
        case "Selbst eingetragen": return "✍️"
        case "Geteilt": return "📤"
        case "Zuhören": return "👂"
        case "Kopiert": return "📋"
        case "Instagram": return "📷"
        case "Snapchat": return "👻"
        default: return "📥"
        }
    }

    /// Neueste Herkunft zuerst, innerhalb einer Herkunft neueste Nachricht zuerst
    static func build(_ messages: [InboxMessage]) -> [InboxGroup] {
        var order: [String] = []
        var byName: [String: [InboxMessage]] = [:]
        for m in messages.sorted(by: { $0.receivedAt > $1.receivedAt }) {
            let n = name(for: m.source)
            if byName[n] == nil { order.append(n) }
            byName[n, default: []].append(m)
        }
        return order.map { InboxGroup(name: $0, messages: byName[$0] ?? []) }
    }
}

struct InboxView: View {
    @EnvironmentObject var store: Store
    @Binding var showAdd: Bool
    @Binding var detail: Item?
    @State private var showSources = false
    @State private var filter: String?          // nil = alle Herkünfte
    @State private var expanded: Set<String> = [] // Herkünfte, bei denen auch „nichts gefunden“ aufgeklappt ist

    var body: some View {
        let groups = InboxGroup.build(store.db.messages)
        // Nachrichten mit Fund: daraus eingetragen, oder sie haben einen Termin verschoben bzw. abgesagt
        let ids = Set(store.db.items.map(\.id))
        let withItems = Set(store.db.items.compactMap(\.messageId))
            .union(store.db.messages.filter { $0.itemIds.contains(where: ids.contains) }.map(\.id))
        NavigationStack {
            List {
                if groups.count > 1 {
                    Section {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                chip("Alle", count: store.db.messages.count, selected: filter == nil) { filter = nil }
                                ForEach(groups) { g in
                                    chip("\(g.emoji) \(g.name)", count: g.messages.count, selected: filter == g.name) { filter = g.name }
                                }
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 6)
                        }
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                    }
                }

                if filter == nil && !store.macFindings.isEmpty {
                    Section {
                        ForEach(store.macFindings) { f in MacFindingRow(finding: f) }
                    } header: {
                        Text("Automatisch gefunden")
                    } footer: {
                        Text("Hat Erinna auf deinem Mac in WhatsApp, iMessage und Notizen gefunden und schon in deinen Kalender eingetragen. „Weg“ löscht den Eintrag wieder.")
                    }
                }

                if store.db.messages.isEmpty && store.macFindings.isEmpty {
                    Section {
                        EmptyHint(symbol: "tray", title: "Noch nichts eingegangen",
                                  text: "Hier steht alles, was Erinna gelesen hat, sortiert nach Herkunft: E-Mails, Telegram, Screenshots, geteilte Nachrichten und WhatsApp-Chats. Tippe oben auf „Apps verbinden“.")
                    }
                }

                ForEach(groups.filter { filter == nil || $0.name == filter }) { g in
                    groupSection(g, withItems: withItems, all: filter != nil)
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Eingang")
            .refreshable { _ = await store.backgroundCheck(source: "Erinna") }
            .sheet(isPresented: $showSources) { SourcesView() }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showSources = true } label: {
                        Label("Apps verbinden", systemImage: "square.grid.2x2").labelStyle(.titleAndIcon)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showAdd = true } label: { Image(systemName: "plus.circle.fill").font(.title2) }
                        .accessibilityLabel("Eintragen")
                }
            }
        }
        .overlay(alignment: .bottom) { ToastBanner() }
    }

    /// Eine Herkunft: zuerst, was Erinna darin gefunden hat; Gelesenes ohne Fund zusammengeklappt darunter
    @ViewBuilder
    private func groupSection(_ g: InboxGroup, withItems: Set<UUID>, all: Bool) -> some View {
        let found = g.messages.filter { withItems.contains($0.id) }
        let other = g.messages.filter { !withItems.contains($0.id) }
        let shown = all ? found : Array(found.prefix(5))
        let showOther = expanded.contains(g.name)
        Section {
            ForEach(shown) { m in row(m) }
            if !all && found.count > shown.count {
                Button("Alle \(found.count) aus \(g.name) anzeigen") { withAnimation { filter = g.name } }
            }
            if !other.isEmpty {
                if showOther {
                    ForEach(other) { m in row(m) }
                }
                Button {
                    withAnimation {
                        if showOther { expanded.remove(g.name) } else { expanded.insert(g.name) }
                    }
                } label: {
                    Label(showOther ? "Weniger zeigen"
                          : "\(other.count) \(other.count == 1 ? "weitere Nachricht" : "weitere Nachrichten") gelesen, nichts Anstehendes",
                          systemImage: showOther ? "chevron.up" : "chevron.down")
                        .font(.subheadline)
                }
            }
        } header: {
            Text("\(g.emoji) \(g.name)")
        }
        .headerProminence(.increased)
    }

    private func row(_ m: InboxMessage) -> some View {
        let items = store.items(for: m.id)
        // Was Erinna hier gefunden hat und noch offen ist: „Falsch erkannt“ blendet es aus, und Erinna lernt daraus.
        // „Löschen“ löscht wie bisher nur die Nachricht, die Einträge bleiben. Was die Nachricht nur verschoben hat,
        // stammt aus einer anderen Nachricht und bleibt davon unberührt.
        let wrong = items.filter { $0.canMarkWrong && $0.messageId == m.id }
        return MessageRow(message: m, items: items, open: { detail = $0 })
            .swipeActions {
                Button(role: .destructive) { store.deleteMessage(m.id) } label: { Label("Löschen", systemImage: "trash") }
                if !wrong.isEmpty {
                    Button {
                        // Eine Nachricht zählt als einmal „Falsch erkannt“: Sonst wäre der Absender nach einer einzigen
                        // Nachricht mit 2 Funden schon leise und mit 4 Funden ganz weg (FeedbackMemory.senderQuiet/-Skip)
                        for (n, i) in wrong.enumerated() { store.setStatus(i.id, .dismissed, learn: n == 0) }
                        Toast.shared.show(Toast.learned)
                    } label: {
                        Label("Falsch erkannt", systemImage: "hand.thumbsdown")
                    }
                    .tint(.orange)
                }
            }
    }

    private func chip(_ title: String, count: Int, selected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation { action() }
        } label: {
            HStack(spacing: 4) {
                Text(title)
                Text("\(count)").foregroundStyle(selected ? Color.white.opacity(0.8) : Color.secondary)
            }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .foregroundStyle(selected ? Color.white : Color.primary)
            .background(selected ? Color.brand : Color(.secondarySystemGroupedBackground), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct MessageRow: View {
    let message: InboxMessage
    let items: [Item]
    let open: (Item) -> Void
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: Source.symbol(for: message.source))
                    .font(.caption)
                    .foregroundStyle(.white)
                    .frame(width: 24, height: 24)
                    .background(Color.brand.gradient, in: Circle())
                Text(message.sender.isEmpty ? message.source : "\(message.sender) · \(message.source)")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text(message.receivedAt, format: .relative(presentation: .named))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text(message.text)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(expanded ? nil : 3)
                .onTapGesture { withAnimation { expanded.toggle() } }
            // „fällt aus, dazu steht nichts in Erinna“, „nicht sicher, welcher Termin gemeint ist“
            ForEach(Array((message.notes ?? []).enumerated()), id: \.offset) { _, n in
                Label(n, systemImage: "questionmark.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if items.isEmpty {
                if (message.notes ?? []).isEmpty {
                    Text("Nichts erkannt").font(.caption).foregroundStyle(.tertiary)
                }
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(items) { i in
                            // Durchgestrichen: als „Falsch erkannt“ oder „Ist nichts für mich“ ausgeblendet
                            let hidden = i.status == .dismissed
                            Button { open(i) } label: {
                                Text("\(i.category.emoji) \(i.title)")
                                    .strikethrough(hidden)
                                    .font(.caption.weight(.medium))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(i.category.color.opacity(hidden ? 0.06 : 0.15), in: Capsule())
                                    .foregroundStyle(hidden ? .secondary : .primary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }
}
