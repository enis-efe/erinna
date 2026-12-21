import SwiftUI
import UserNotifications

// „Als Nächstes“: alles, was ansteht, in zeitlicher Reihenfolge.
// Oben groß das Nächste, darunter Überfällig, Heute, Morgen, Diese Woche, Später, Ohne festen Termin und die Ziele.
// Termine aus dem iPhone-Kalender stehen mit drin, damit man nur an einer Stelle schauen muss.

/// Ein Eintrag in „Als Nächstes“: von Erinna erkannt oder aus dem iPhone-Kalender
struct UpcomingEntry: Identifiable {
    enum Kind { case item(Item), event(DeviceEvent) }
    let kind: Kind

    var id: String {
        switch kind {
        case .item(let i): return "i-" + i.id.uuidString
        case .event(let e): return "e-" + e.id
        }
    }

    var item: Item? {
        if case .item(let i) = kind { return i }
        return nil
    }

    var day: String? {
        switch kind {
        case .item(let i): return i.date
        case .event(let e): return e.day
        }
    }

    /// "HH:MM" oder nil (ganztägig bzw. ohne Uhrzeit)
    var time: String? {
        switch kind {
        case .item(let i): return i.time
        case .event(let e):
            if e.allDay { return nil }
            let c = Day.cal.dateComponents([.hour, .minute], from: e.start)
            return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
        }
    }

    var start: Date? {
        switch kind {
        case .item(let i): return i.date.flatMap { Day.date($0, time: i.time) }
        case .event(let e): return e.start
        }
    }

    var title: String {
        switch kind {
        case .item(let i): return i.title
        case .event(let e): return e.title
        }
    }

    var emoji: String {
        switch kind {
        case .item(let i): return i.category.emoji
        case .event: return "📅"
        }
    }

    var origin: String {
        switch kind {
        case .item(let i): return i.originText.capitalizedFirst
        case .event(let e): return "Aus deinem Kalender „\(e.calendar)“"
        }
    }

    /// Ohne Uhrzeit zuerst, dann nach Uhrzeit
    var sortKey: String { (day ?? "9999-99-99") + " " + (time ?? "") + " " + title }

    /// Schon vorbei? (Termin mit Uhrzeit, der vor mehr als einer Stunde begann bzw. schon zu Ende ist)
    func isOver(now: Date) -> Bool {
        switch kind {
        case .item(let i):
            guard i.time != nil, let s = start, let d = i.date else { return false }
            // Ende wie im Kalender (Conflicts.end): „22:00–01:00“ endet erst nach Mitternacht. Vorher galt so ein
            // Termin schon ab 1 Uhr morgens als vorbei und fehlte den ganzen Tag unter „Heute“.
            return Conflicts.end(start: s, day: d, endTime: i.endTime) < now
        case .event(let e):
            return !e.allDay && e.end < now
        }
    }
}

/// Alles für „Als Nächstes“, schon sortiert und auf die Abschnitte verteilt
struct UpcomingLists {
    var overdue: [Item] = []
    var today: [UpcomingEntry] = []
    var tomorrow: [UpcomingEntry] = []
    var week: [UpcomingEntry] = []
    var later: [UpcomingEntry] = []
    var undated: [Item] = []
    var infos: [MacFinding] = []
    var goals: [Item] = []
    var next: UpcomingEntry?
    /// Termine, die sich mit einem anderen überschneiden (Zeichen „Überschneidung“), einmal pro Anzeige berechnet
    var clashing: Set<UUID> = []

    var isEmpty: Bool {
        overdue.isEmpty && today.isEmpty && tomorrow.isEmpty && week.isEmpty && later.isEmpty && undated.isEmpty && infos.isEmpty && goals.isEmpty
    }

    static let laterDays = 60

    @MainActor
    static func build(store: Store, now: Date) -> UpcomingLists {
        let today = Day.iso(now)
        let tomorrow = Day.add(today, 1)
        let weekEnd = Day.add(today, 6)
        let lastDay = Day.add(today, laterDays)
        var r = UpcomingLists()
        var dated: [UpcomingEntry] = []

        for i in store.db.items {
            // heute Erledigtes bleibt durchgestrichen stehen, damit man es mit einem Tipp zurückholen kann
            let doneToday = i.status == .done && Day.cal.isDate(i.updatedAt, inSameDayAs: now)
            guard i.status == .open || doneToday else { continue }
            if i.type == .goal {
                if i.status == .open { r.goals.append(i) }
                continue
            }
            guard let d = i.date else {
                if i.status == .open { r.undated.append(i) }
                continue
            }
            if d < today {
                if i.status == .open && i.type == .task { r.overdue.append(i) }
                continue
            }
            if d <= lastDay { dated.append(UpcomingEntry(kind: .item(i))) }
        }
        if store.db.settings.showDeviceCalendar {
            for e in store.visibleDeviceEvents where e.day >= today && e.day <= lastDay {
                dated.append(UpcomingEntry(kind: .event(e)))
            }
        }
        dated = dated.filter { !$0.isOver(now: now) }.sorted { $0.sortKey < $1.sortKey }

        for e in dated {
            guard let d = e.day else { continue }
            if d == today { r.today.append(e) }
            else if d == tomorrow { r.tomorrow.append(e) }
            else if d <= weekEnd { r.week.append(e) }
            else { r.later.append(e) }
        }
        r.overdue.sort { $0.importance() > $1.importance() }
        r.undated.sort { $0.createdAt > $1.createdAt }
        r.goals.sort { ($0.date ?? "9999") < ($1.date ?? "9999") }
        r.infos = store.macFindings.filter { $0.date == nil && !store.acceptedFindings.contains($0.id) }
        r.next = dated.first { $0.item.map { $0.status == .open } ?? true }
        // Überschneiden können sich nur offene Termine mit Tag und Uhrzeit, also nur in Heute bis Später
        r.clashing = store.clashingItems(from: today, to: lastDay)
        return r
    }
}

struct UpcomingView: View {
    @EnvironmentObject var store: Store
    @Environment(\.scenePhase) private var phase
    @Binding var showAdd: Bool
    @Binding var detail: Item?
    @AppStorage("erinna.upcoming.seen") private var seenStamp: Double = 0
    @State private var newSince: Double = 0
    @State private var showAllLater = false
    @State private var notificationsOff = false
    @ObservedObject private var clipboard = ClipboardWatch.shared
    @ObservedObject private var listener = Listener.shared
    @State private var showMessagesSetup = false

    private enum Part { case overdue, today, tomorrow, week, later, undated }

    var body: some View {
        let now = Date()
        let today = Day.iso(now)
        let lists = UpcomingLists.build(store: store, now: now)

        NavigationStack {
            List {
                Section {
                    NextCard(entry: lists.next, now: now) { detail = $0 }
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                    CheckStatusLine()
                        .listRowInsets(EdgeInsets(top: 2, leading: 6, bottom: 2, trailing: 6))
                        .listRowBackground(Color.clear)
                }

                ListeningActiveSection()

                if clipboard.visible {
                    Section { ClipboardBanner() }
                }

                WhatsNewSection(showMessagesSetup: $showMessagesSetup)

                if notificationsOff {
                    Section {
                        NotificationsOffRow { notificationsOff = false }
                    }
                }

                if !lists.overdue.isEmpty {
                    Section {
                        ForEach(lists.overdue) { i in itemRow(i, .overdue, today: today) }
                    } header: {
                        Text("Überfällig").foregroundStyle(.red)
                    }
                    .headerProminence(.increased)
                }
                entrySection("Heute", lists.today, .today, today: today, clashing: lists.clashing)
                entrySection("Morgen", lists.tomorrow, .tomorrow, today: today, clashing: lists.clashing)
                entrySection("Diese Woche", lists.week, .week, today: today, clashing: lists.clashing)
                if !lists.later.isEmpty {
                    let shown = showAllLater ? lists.later : Array(lists.later.prefix(10))
                    Section {
                        ForEach(shown) { e in entryRow(e, .later, today: today, clashing: lists.clashing) }
                        if lists.later.count > shown.count {
                            Button("Alle \(lists.later.count) anzeigen") { withAnimation { showAllLater = true } }
                        }
                    } header: {
                        Text("Später")
                    } footer: {
                        Text("Die nächsten \(UpcomingLists.laterDays) Tage. Alles Weitere steht im Kalender.")
                    }
                    .headerProminence(.increased)
                }
                if !lists.undated.isEmpty || !lists.infos.isEmpty {
                    Section {
                        ForEach(lists.undated) { i in itemRow(i, .undated, today: today) }
                        ForEach(lists.infos) { f in infoRow(f) }
                    } header: {
                        Text("Ohne festen Termin")
                    }
                    .headerProminence(.increased)
                }
                if !lists.goals.isEmpty {
                    Section {
                        ForEach(lists.goals) { g in
                            GoalCard(goal: g)
                                .contentShape(Rectangle())
                                .onTapGesture { detail = g }
                                .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                                .listRowBackground(Color.clear)
                        }
                    } header: {
                        Text("Deine Ziele")
                    }
                    .headerProminence(.increased)
                }
                if lists.isEmpty {
                    Section {
                        EmptyHint(symbol: "checkmark.seal", title: "Alles erledigt",
                                  text: "Erinna sucht von selbst weiter nach Neuem. Du kannst auch oben rechts selbst etwas eintragen.")
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Als Nächstes")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { AppRouter.shared.openListening = true } label: {
                        Image(systemName: listener.isOn ? "waveform.circle.fill" : "mic.circle")
                            .font(.title3)
                            .foregroundStyle(listener.isOn ? Color.orange : Color.brand)
                    }
                    .accessibilityLabel(listener.isOn ? "Zuhören ansehen" : "Zuhören")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showAdd = true } label: {
                        Label("Eintragen", systemImage: "plus").labelStyle(.titleAndIcon).font(.body.weight(.semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                }
            }
            .refreshable { _ = await store.backgroundCheck(source: "Erinna") }
        }
        .onAppear {
            if newSince == 0 { newSince = seenStamp > 0 ? seenStamp : Date().timeIntervalSince1970 }
        }
        .onDisappear { seenStamp = Date().timeIntervalSince1970 }
        .onChange(of: phase) { _, p in
            if p == .background { seenStamp = Date().timeIntervalSince1970 }
            if p == .active {
                newSince = seenStamp > 0 ? seenStamp : Date().timeIntervalSince1970
                Task { @MainActor in notificationsOff = !(await Notifications.isAuthorized()) }
            }
        }
        .task { notificationsOff = !(await Notifications.isAuthorized()) }
        .sheet(isPresented: $showMessagesSetup) { MessagesSetupView() }
        .overlay(alignment: .bottom) { ToastBanner() }
    }

    // MARK: Abschnitte und Zeilen

    @ViewBuilder
    private func entrySection(_ title: String, _ entries: [UpcomingEntry], _ part: Part, today: String, clashing: Set<UUID>) -> some View {
        if !entries.isEmpty {
            Section {
                ForEach(entries) { e in entryRow(e, part, today: today, clashing: clashing) }
            } header: {
                Text(title)
            }
            .headerProminence(.increased)
        }
    }

    @ViewBuilder
    private func entryRow(_ e: UpcomingEntry, _ part: Part, today: String, clashing: Set<UUID>) -> some View {
        switch e.kind {
        case .item(let i): itemRow(i, part, today: today, clash: clashing.contains(i.id))
        case .event(let ev): eventRow(ev, part, today: today)
        }
    }

    /// `clash`: Zeichen „Überschneidung“ (Überfälliges und Einträge ohne Termin können sich nicht überschneiden)
    private func itemRow(_ i: Item, _ part: Part, today: String, clash: Bool = false) -> some View {
        ItemRow(item: i, subtitle: subtitle(i, part, today: today),
                isNew: newSince > 0 && i.createdAt.timeIntervalSince1970 > newSince && i.status == .open,
                clash: clash) { detail = i }
    }

    private func subtitle(_ i: Item, _ part: Part, today: String) -> String {
        var parts: [String] = []
        let time = i.time.map { "\($0) Uhr" }
        let deadline = i.dateKind == "deadline"
        switch part {
        case .overdue:
            let n = Day.between(i.date ?? today, today)
            parts.append(n <= 1 ? "seit gestern fällig" : "seit \(n) Tagen fällig")
        case .today:
            if let time { parts.append(time) } else if deadline { parts.append("heute fällig") }
        case .tomorrow:
            if let time { parts.append(time) } else if deadline { parts.append("morgen fällig") }
        case .week:
            if let d = i.date {
                let wd = Day.weekdays[Day.weekdayIndex(d)]
                parts.append((deadline ? "bis " : "") + wd + (time.map { ", \($0)" } ?? ""))
            }
        case .later:
            if let d = i.date { parts.append((deadline ? "bis " : "") + Day.human(d, ref: today) + (time.map { ", \($0)" } ?? "")) }
        case .undated:
            let age = Day.between(Day.iso(i.createdAt), today)
            parts.append(age <= 0 ? "heute gefunden" : age == 1 ? "seit gestern offen" : "seit \(age) Tagen offen")
        }
        parts.append(i.originText)
        return parts.joined(separator: " · ")
    }

    private func eventRow(_ e: DeviceEvent, _ part: Part, today: String) -> some View {
        var when = e.timeText
        if part == .week { when = Day.weekdays[Day.weekdayIndex(e.day)] + ", " + when }
        if part == .later { when = Day.human(e.day, ref: today) + ", " + when }
        return HStack(spacing: 12) {
            Text("📅")
                .font(.system(size: 18))
                .frame(width: 36, height: 36)
                .background(e.color.opacity(0.18), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(e.title).font(.body.weight(.medium)).lineLimit(2)
                Text("\(when) · Kalender „\(e.calendar)“").font(.footnote).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    private func infoRow(_ f: MacFinding) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("ℹ️").font(.title3).frame(width: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(f.notice.isEmpty ? f.title : f.notice).font(.body.weight(.medium))
                Text([f.source, f.sender, f.messageDate].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .swipeActions(edge: .leading) {
            Button { store.acceptFinding(f) } label: { Label("Erledigt", systemImage: "checkmark") }.tint(.green)
        }
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) { store.rejectFinding(f) } label: { Label("Weg", systemImage: "xmark") }
        }
    }
}

// MARK: - Karte „Als Nächstes“

struct NextCard: View {
    let entry: UpcomingEntry?
    let now: Date
    let open: (Item) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("ALS NÄCHSTES")
                .font(.caption.weight(.bold))
                .foregroundStyle(.white.opacity(0.85))
            if let e = entry {
                Text("\(e.emoji) \(e.title)")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
                Text(when(e))
                    .font(.headline)
                    .foregroundStyle(.white)
                Text(e.origin)
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.85))
            } else {
                Text("Gerade steht nichts an")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(.white)
                Text("Erinna sagt Bescheid, sobald etwas Neues reinkommt.")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.9))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
        .background(Color.brandGradient, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture { if let i = entry?.item { open(i) } }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(entry?.item != nil ? .isButton : [])
        .padding(.vertical, 4)
    }

    /// "Heute um 14:00 Uhr · in 3 Std.", "Morgen", "Donnerstag (in 4 Tagen) um 9:30 Uhr"
    private func when(_ e: UpcomingEntry) -> String {
        guard let d = e.day else { return "" }
        let today = Day.iso(now)
        var s = Day.human(d, ref: today).capitalizedFirst
        if let i = e.item, i.dateKind == "deadline" { s = "Fällig " + Day.human(d, ref: today) }
        if let t = e.time { s += " um \(t) Uhr" }
        if e.time != nil, let start = e.start {
            let mins = Int(start.timeIntervalSince(now) / 60)
            if mins <= 0 { s += " · läuft gerade" }
            else if mins < 60 { s += " · in \(mins) Min." }
            else if mins < 24 * 60 { s += " · in \(Int((Double(mins) / 60).rounded())) Std." }
        }
        return s
    }
}

// MARK: - „Zuletzt nach Neuem gesucht …“

struct CheckStatusLine: View {
    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { ctx in
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                Text(text(ctx.date)).font(.footnote).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
        }
    }

    private func text(_ now: Date) -> String {
        guard let last = CheckStatus.last else { return "Erinna sucht ab jetzt von selbst nach Neuem." }
        let mins = Int(now.timeIntervalSince(last) / 60)
        let ago: String
        if mins < 1 { ago = "gerade eben" }
        else if mins < 60 { ago = "vor \(mins) Min." }
        else { ago = last.formatted(.relative(presentation: .named)) }
        return "Zuletzt nach Neuem gesucht: \(ago). Zum Aktualisieren nach unten ziehen."
    }
}

// MARK: - Hinweis, wenn Mitteilungen aus sind

struct NotificationsOffRow: View {
    @Environment(\.openURL) private var openURL
    let onAllowed: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Mitteilungen sind aus", systemImage: "bell.slash.fill")
                .font(.headline)
                .foregroundStyle(.orange)
            Text("Dann kann Erinna dich nicht erinnern. Einmal erlauben, danach läuft es von selbst.")
                .font(.subheadline)
            Button {
                Task { @MainActor in
                    let s = await UNUserNotificationCenter.current().notificationSettings()
                    if s.authorizationStatus == .notDetermined {
                        if await Notifications.requestAccess() { onAllowed(); await Store.shared.refreshSideEffects() }
                    } else if let url = URL(string: UIApplication.openSettingsURLString) {
                        openURL(url)
                    }
                }
            } label: {
                Text("Mitteilungen erlauben").font(.body.weight(.semibold)).frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
        .padding(.vertical, 4)
    }
}

// MARK: - Zuhören läuft

/// Solange Erinna zuhört: Hinweis oben in „Als Nächstes“ (Tippen öffnet das Zuhören)
struct ListeningActiveSection: View {
    @ObservedObject private var listener = Listener.shared

    var body: some View {
        if listener.isOn {
            Section {
                Button { AppRouter.shared.openListening = true } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "waveform")
                            .foregroundStyle(.orange)
                            .symbolEffect(.variableColor.iterative, isActive: listener.state == .listening)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(title).font(.subheadline.weight(.semibold))
                            Text("Tippen zum Ansehen oder Beenden").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .foregroundStyle(.primary)
            }
        }
    }

    private var title: String { listener.state == .listening ? "Erinna hört zu" : "Zuhören pausiert" }
}

// MARK: - Neu in Erinna

/// Einmal nach dem Update: die neuen Möglichkeiten mit je einem Tipp erreichbar, bis man es ausblendet.
/// Oben das Neue aus 0.6, darunter 0.5 und das Wichtigste aus 0.4. Zuhören fehlt hier, das hat oben links einen eigenen Knopf.
struct WhatsNewSection: View {
    @Binding var showMessagesSetup: Bool
    @AppStorage("erinna.whatsnew.0.6") private var seen = false

    var body: some View {
        if !seen {
            Section {
                SettingsRow(symbol: "arrow.triangle.2.circlepath", color: .teal, title: "Merkt Verschiebungen und Absagen",
                            subtitle: "„Training fällt aus“ oder „jetzt Do 11 Uhr“: Erinna passt den Termin selbst an")
                NavigationLink { LearnedView() } label: {
                    SettingsRow(symbol: "hand.thumbsdown.fill", color: .purple, title: "Erinna lernt mit",
                                subtitle: "Tippe auf „Falsch erkannt“, dann kommt davon weniger")
                }
                SettingsRow(symbol: "exclamationmark.triangle.fill", color: .orange, title: "Warnt bei Überschneidungen",
                            subtitle: "Zwei Termine zur selben Zeit? Erinna zeigt es dir")
                NavigationLink { ReminderSettingsView() } label: {
                    SettingsRow(symbol: "gift.fill", color: .pink, title: "Denkt ans Geschenk",
                                subtitle: "Eine Woche vorher kommt „Geschenk besorgen“ auf die Liste")
                }
                NavigationLink { ShoppingSettingsView() } label: {
                    SettingsRow(symbol: "cart.fill", color: .green, title: "Im Supermarkt erinnern",
                                subtitle: "Bist du im Laden, erinnert Erinna an deine Einkäufe")
                }
                Button { showMessagesSetup = true } label: {
                    SettingsRow(symbol: "message.fill", color: .blue, title: "iMessage automatisch",
                                subtitle: "Neue Nachrichten gehen still an Erinna")
                }
                .foregroundStyle(.primary)
                Button("Ausblenden") { withAnimation { seen = true } }
                    .font(.subheadline)
            } header: {
                Text("Neu in Erinna")
            }
            .headerProminence(.increased)
        }
    }
}
