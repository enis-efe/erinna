import SwiftUI

/// Ein Eintrag im Kalender: entweder von Erinna erkannt oder aus dem iPhone-Kalender
struct CalEntry: Identifiable {
    var id: String
    var title: String
    var color: Color
    var emoji: String?
    var day: String
    var start: Int?   // Minuten seit Mitternacht
    var end: Int?
    var done = false
    var item: Item?
    var device: DeviceEvent?
    var timeText: String {
        guard let s = start else { return "ganztägig" }
        let f = { (m: Int) in String(format: "%02d:%02d", m / 60, m % 60) }
        return end.map { "\(f(s))–\(f($0))" } ?? f(s)
    }

    /// Zeichen „Überschneidung“? Nur am eigentlichen Tag des Eintrags, nicht bei seinen Wiederholungen
    func clashes(in clashing: Set<UUID>) -> Bool {
        guard let i = item else { return false }
        return i.date == day && clashing.contains(i.id)
    }
}

extension Store {
    /// Alle Einträge zwischen zwei Tagen (inklusive), nach Tag gruppiert
    func entries(from: String, to: String) -> [String: [CalEntry]] {
        var out: [String: [CalEntry]] = [:]
        let today = Day.today()
        func minutes(_ t: String?) -> Int? {
            guard let t else { return nil }
            let p = t.split(separator: ":").compactMap { Int($0) }
            return p.count == 2 ? p[0] * 60 + p[1] : nil
        }
        for item in db.items where item.status != .dismissed && item.type != .goal {
            guard var date = item.date else { continue }
            // Überfällige offene Aufgaben stehen heute
            if item.type == .task && item.status == .open && date < today { date = today }
            var days: [String] = []
            switch item.recurrence {
            case "weekly":
                var d = date
                while d <= to { if d >= from { days.append(d) }; d = Day.add(d, 7) }
            case "yearly":
                for y in [Int(from.prefix(4)) ?? 0, Int(to.prefix(4)) ?? 0] {
                    let d = "\(y)" + date.dropFirst(4)
                    if d >= from && d <= to && d >= date && !days.contains(d) { days.append(d) }
                }
            default:
                if date >= from && date <= to { days.append(date) }
            }
            for d in days {
                let s = minutes(item.time)
                var e = minutes(item.endTime)
                if let s, e == nil || e! <= s { e = min(s + 60, 24 * 60) }
                out[d, default: []].append(CalEntry(id: "\(item.id)-\(d)", title: item.title, color: item.category.color, emoji: item.category.emoji,
                                                    day: d, start: s, end: e, done: item.status == .done, item: item))
            }
        }
        for ev in calendarDeviceEvents {
            let d = ev.day
            guard d >= from && d <= to else { continue }
            let c = Day.cal.dateComponents([.hour, .minute], from: ev.start)
            let ce = Day.cal.dateComponents([.hour, .minute], from: ev.end)
            let s = (c.hour ?? 0) * 60 + (c.minute ?? 0)
            var e = Day.iso(ev.end) == d ? (ce.hour ?? 0) * 60 + (ce.minute ?? 0) : 24 * 60
            if e <= s { e = min(s + 30, 24 * 60) }
            out[d, default: []].append(CalEntry(id: "dev-\(ev.id)", title: ev.title, color: ev.color, day: d,
                                                start: ev.allDay ? nil : s, end: ev.allDay ? nil : e, device: ev))
        }
        for k in out.keys { out[k]?.sort { ($0.start ?? -1) < ($1.start ?? -1) } }
        return out
    }

    /// Offene Termine zwischen zwei Tagen (inklusive), die sich mit einem anderen überschneiden: dasselbe Ergebnis wie
    /// `conflicts(for:)`, aber für eine ganze Liste auf einmal. Nur Termine mit Uhrzeit kommen infrage; die genaue Prüfung
    /// (Conflicts.find) läuft nur für die wenigen, bei denen sich überhaupt etwas zeitlich überlappt.
    func clashingItems(from: String, to: String) -> Set<UUID> {
        // Nachbartage mitnehmen: ein Termin am späten Abend kann bis in den nächsten Tag reichen
        let lo = Day.add(from, -1), hi = Day.add(to, 1)
        let slots: [(item: Item, slot: TimeSlot)] = db.items.compactMap { i -> (item: Item, slot: TimeSlot)? in
            guard let d = i.date, d >= lo, d <= hi, let s = Conflicts.slot(for: i) else { return nil }
            return (item: i, slot: s)
        }
        guard !slots.isEmpty, let windowStart = Day.date(lo), let windowEnd = Day.date(Day.add(hi, 1)) else { return [] }
        let timed = slots.map { $0.item }
        let calendar = deviceEvents.compactMap { e -> TimeSlot? in
            guard !e.allDay, e.start < windowEnd, e.end > windowStart else { return nil }
            return TimeSlot(id: e.id, title: e.title, start: e.start, end: e.end)
        }
        var out = Set<UUID>()
        for (n, a) in slots.enumerated() {
            guard let d = a.item.date, d >= from, d <= to else { continue }
            let maybe = slots.indices.contains { $0 != n && Conflicts.overlaps(a.slot, slots[$0].slot) }
                || calendar.contains { Conflicts.overlaps(a.slot, $0) }
            if maybe && !Conflicts.find(for: a.item, items: timed, calendar: calendar).isEmpty {
                out.insert(a.item.id)
            }
        }
        return out
    }
}

struct CalendarScreen: View {
    enum Mode: String, CaseIterable { case woche = "Woche", monat = "Monat", liste = "Liste" }

    @EnvironmentObject var store: Store
    @Binding var showAdd: Bool
    @Binding var detail: Item?
    @State private var mode: Mode = .woche
    @State private var selected = Day.today()
    @State private var deviceDetail: DeviceEvent?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Ansicht", selection: $mode) {
                    ForEach(Mode.allCases, id: \.self) { Text($0.rawValue) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.bottom, 8)

                switch mode {
                case .woche: WeekView(selected: $selected, open: open)
                case .monat: MonthView(selected: $selected, open: open)
                case .liste: AgendaList(open: open)
                }
            }
            .navigationTitle(Day.monthTitle(selected))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Heute") { withAnimation { selected = Day.today() } }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showAdd = true } label: { Image(systemName: "plus.circle.fill").font(.title2) }
                }
            }
            .alert(deviceDetail?.title ?? "", isPresented: Binding(get: { deviceDetail != nil }, set: { if !$0 { deviceDetail = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                if let d = deviceDetail { Text("\(Day.long(d.day)) · \(d.timeText)\nKalender: \(d.calendar)") }
            }
        }
        .overlay(alignment: .bottom) { ToastBanner() }
    }

    private func open(_ e: CalEntry) {
        if let i = e.item { detail = store.db.items.first { $0.id == i.id } ?? i }
        else if let d = e.device { deviceDetail = d }
    }
}

// MARK: - Woche: Tagesleiste + Zeitraster

struct WeekView: View {
    @EnvironmentObject var store: Store
    @Binding var selected: String
    let open: (CalEntry) -> Void
    private let hour: CGFloat = 56

    var body: some View {
        let monday = Day.startOfWeek(selected)
        let days = (0..<7).map { Day.add(monday, $0) }
        let all = store.entries(from: days[0], to: days[6])
        let dayEntries = all[selected] ?? []
        let allDay = dayEntries.filter { $0.start == nil }
        let timed = dayEntries.filter { $0.start != nil }

        VStack(spacing: 0) {
            HStack(spacing: 4) {
                ForEach(days, id: \.self) { d in
                    DayCell(day: d, selected: d == selected, colors: (all[d] ?? []).prefix(3).map(\.color))
                        .onTapGesture { withAnimation(.snappy) { selected = d } }
                }
            }
            .padding(.horizontal, 8)
            .gesture(DragGesture(minimumDistance: 30).onEnded { v in
                withAnimation(.snappy) { selected = Day.add(selected, v.translation.width < 0 ? 7 : -7) }
            })

            Text(Day.long(selected))
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal)
                .padding(.top, 10)

            if !allDay.isEmpty {
                VStack(spacing: 4) {
                    ForEach(allDay) { e in
                        EntryChip(entry: e, compact: true).onTapGesture { open(e) }
                    }
                }
                .padding(.horizontal)
                .padding(.top, 6)
            }

            ScrollViewReader { proxy in
                ScrollView {
                    ZStack(alignment: .topLeading) {
                        VStack(spacing: 0) {
                            ForEach(0..<24, id: \.self) { h in
                                HStack(alignment: .top, spacing: 6) {
                                    Text(String(format: "%02d", h))
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                        .frame(width: 26, alignment: .trailing)
                                        .offset(y: -6)
                                    VStack { Divider() }
                                }
                                .frame(height: hour, alignment: .top)
                                .id(h)
                            }
                        }
                        GeometryReader { geo in
                            let width = geo.size.width - 40
                            let lanes = layoutLanes(timed)
                            ForEach(timed) { e in
                                let lane = lanes[e.id] ?? (0, 1)
                                let w = width / CGFloat(lane.1)
                                EntryChip(entry: e, compact: false)
                                    .frame(width: max(w - 3, 20), height: max(CGFloat((e.end ?? 0) - (e.start ?? 0)) / 60 * hour - 2, 22), alignment: .topLeading)
                                    .offset(x: 36 + CGFloat(lane.0) * w, y: CGFloat(e.start ?? 0) / 60 * hour + 1)
                                    .onTapGesture { open(e) }
                            }
                            if selected == Day.today() {
                                let now = Calendar.current.dateComponents([.hour, .minute], from: Date())
                                let y = CGFloat((now.hour ?? 0) * 60 + (now.minute ?? 0)) / 60 * hour
                                HStack(spacing: 0) {
                                    Circle().fill(.red).frame(width: 8, height: 8)
                                    Rectangle().fill(.red).frame(height: 1.5)
                                }
                                .offset(x: 28, y: y - 4)
                            }
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.top, 10)
                    .frame(height: hour * 24 + 20)
                }
                .onAppear { proxy.scrollTo(max(0, (timed.first?.start ?? 8 * 60) / 60 - 1), anchor: .top) }
                .onChange(of: selected) { _, _ in
                    withAnimation { proxy.scrollTo(max(0, (timed.first?.start ?? 8 * 60) / 60 - 1), anchor: .top) }
                }
            }
        }
    }

    /// Überlappende Termine nebeneinander legen: id -> (Spalte, Anzahl Spalten)
    private func layoutLanes(_ entries: [CalEntry]) -> [String: (Int, Int)] {
        var result: [String: (Int, Int)] = [:]
        var group: [(CalEntry, Int)] = []
        var groupEnd = -1
        func flush() {
            let count = (group.map(\.1).max() ?? 0) + 1
            for (e, lane) in group { result[e.id] = (lane, count) }
            group = []
        }
        for e in entries.sorted(by: { ($0.start ?? 0) < ($1.start ?? 0) }) {
            let s = e.start ?? 0, en = e.end ?? s + 60
            if s >= groupEnd { flush(); groupEnd = -1 }
            var lane = 0
            while group.contains(where: { $0.1 == lane && ($0.0.end ?? 0) > s }) { lane += 1 }
            group.append((e, lane))
            groupEnd = max(groupEnd, en)
        }
        flush()
        return result
    }
}

struct DayCell: View {
    let day: String
    let selected: Bool
    let colors: [Color]
    var body: some View {
        let isToday = day == Day.today()
        VStack(spacing: 4) {
            Text(Day.weekdays[Day.weekdayIndex(day)].prefix(2))
                .font(.caption2.weight(.medium))
                .foregroundStyle(selected ? .white.opacity(0.85) : .secondary)
            Text("\(Day.dayNumber(day))")
                .font(.headline)
                .foregroundStyle(selected ? .white : isToday ? Color.brand : .primary)
            HStack(spacing: 2) {
                ForEach(Array(colors.enumerated()), id: \.offset) { _, c in
                    Circle().fill(selected ? .white : c).frame(width: 5, height: 5)
                }
            }
            .frame(height: 5)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(selected ? AnyShapeStyle(Color.brandGradient) : AnyShapeStyle(isToday ? Color.brand.opacity(0.1) : Color.clear))
        }
        .contentShape(Rectangle())
    }
}

struct EntryChip: View {
    let entry: CalEntry
    let compact: Bool
    /// Zeichen „Überschneidung“ zeigen (nur in der Tagesliste unter dem Monat)
    var clash = false
    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            RoundedRectangle(cornerRadius: 2).fill(entry.color).frame(width: 3)
            VStack(alignment: .leading, spacing: 1) {
                Text((entry.emoji.map { "\($0) " } ?? "") + entry.title)
                    .font(.caption.weight(.semibold))
                    .strikethrough(entry.done)
                    .lineLimit(compact ? 1 : 2)
                if !compact { Text(entry.timeText).font(.caption2).foregroundStyle(.secondary) }
                if clash { ClashMarker() }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(entry.color.opacity(entry.done ? 0.06 : 0.15), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .opacity(entry.done ? 0.6 : 1)
    }
}

// MARK: - Monat

struct MonthView: View {
    @EnvironmentObject var store: Store
    @Binding var selected: String
    let open: (CalEntry) -> Void

    var body: some View {
        let first = String(selected.prefix(8)) + "01"
        let gridStart = Day.startOfWeek(first)
        let days = (0..<42).map { Day.add(gridStart, $0) }
        let all = store.entries(from: days[0], to: days[41])
        let month = selected.prefix(7)
        let clashing = store.clashingItems(from: selected, to: selected)

        ScrollView {
            VStack(spacing: 6) {
                HStack {
                    Button { withAnimation { selected = shiftMonth(-1) } } label: { Image(systemName: "chevron.left") }
                    Spacer()
                    Text(Day.monthTitle(selected)).font(.headline)
                    Spacer()
                    Button { withAnimation { selected = shiftMonth(1) } } label: { Image(systemName: "chevron.right") }
                }
                .padding(.horizontal)

                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 7), spacing: 2) {
                    ForEach(["Mo", "Di", "Mi", "Do", "Fr", "Sa", "So"], id: \.self) {
                        Text($0).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                    }
                    ForEach(days, id: \.self) { d in
                        let es = all[d] ?? []
                        VStack(spacing: 2) {
                            Text("\(Day.dayNumber(d))")
                                .font(.callout.weight(d == Day.today() ? .bold : .regular))
                                .foregroundStyle(d == selected ? .white : d.prefix(7) == month ? (d == Day.today() ? Color.brand : .primary) : .secondary.opacity(0.5))
                                .frame(width: 30, height: 30)
                                .background(Circle().fill(d == selected ? Color.brand : .clear))
                            VStack(spacing: 2) {
                                ForEach(es.prefix(3)) { e in
                                    RoundedRectangle(cornerRadius: 2).fill(e.color).frame(height: 4)
                                }
                            }
                            .frame(height: 16, alignment: .top)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 3)
                        .contentShape(Rectangle())
                        .onTapGesture { withAnimation(.snappy) { selected = d } }
                    }
                }
                .padding(.horizontal, 8)
                .gesture(DragGesture(minimumDistance: 30).onEnded { v in
                    withAnimation { selected = shiftMonth(v.translation.width < 0 ? 1 : -1) }
                })

                Divider().padding(.vertical, 6)
                VStack(alignment: .leading, spacing: 8) {
                    Text(Day.long(selected)).font(.subheadline.weight(.semibold))
                    let es = all[selected] ?? []
                    if es.isEmpty {
                        Text("Nichts geplant.").font(.subheadline).foregroundStyle(.secondary)
                    }
                    ForEach(es) { e in
                        EntryChip(entry: e, compact: false, clash: e.clashes(in: clashing)).onTapGesture { open(e) }
                    }
                }
                .padding(.horizontal)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.bottom, 24)
        }
    }

    private func shiftMonth(_ n: Int) -> String {
        guard let d = Day.date(String(selected.prefix(8)) + "01"), let r = Day.cal.date(byAdding: .month, value: n, to: d) else { return selected }
        return Day.iso(r)
    }
}

// MARK: - Liste (die nächsten 60 Tage)

struct AgendaList: View {
    @EnvironmentObject var store: Store
    let open: (CalEntry) -> Void

    var body: some View {
        let today = Day.today()
        let end = Day.add(today, 60)
        let all = store.entries(from: today, to: end)
        let days = all.keys.sorted()
        let clashing = store.clashingItems(from: today, to: end)
        List {
            if days.isEmpty {
                EmptyHint(symbol: "calendar.badge.plus", title: "Noch nichts geplant", text: "Sobald Erinna Termine erkennt, stehen sie hier.")
            }
            ForEach(days, id: \.self) { d in
                Section(d == today ? "Heute" : Day.human(d)) {
                    ForEach(all[d] ?? []) { e in
                        HStack(spacing: 12) {
                            Text(e.timeText).font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 74, alignment: .leading)
                            RoundedRectangle(cornerRadius: 2).fill(e.color).frame(width: 4, height: 28)
                            VStack(alignment: .leading, spacing: 2) {
                                Text((e.emoji.map { "\($0) " } ?? "") + e.title).strikethrough(e.done).lineLimit(2)
                                if e.clashes(in: clashing) { ClashMarker() }
                            }
                            Spacer()
                        }
                        .contentShape(Rectangle())
                        .onTapGesture { open(e) }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
    }
}
