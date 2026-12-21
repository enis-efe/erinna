import SwiftUI

/// Eintrag ansehen und ändern: Titel, Datum, Uhrzeit, Kategorie; erledigt, später, ignorieren
struct ItemDetailView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State var item: Item
    @State private var hasDate = false
    @State private var date = Date()
    @State private var hasTime = false
    @State private var time = Date()
    @State private var amountText = ""
    @State private var confirmDelete = false

    var body: some View {
        let clashes = clashList
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 12) {
                        CategoryBadge(category: item.category, size: 44)
                        TextField("Titel", text: $item.title, axis: .vertical)
                            .font(.title3.weight(.semibold))
                    }
                    Picker("Kategorie", selection: $item.category) {
                        ForEach(Category.allCases) { c in Text("\(c.emoji) \(c.label)").tag(c) }
                    }
                    Picker("Art", selection: $item.type) {
                        Text("Aufgabe").tag(ItemType.task)
                        Text("Termin").tag(ItemType.event)
                        Text("Ziel").tag(ItemType.goal)
                    }
                }

                Section {
                    Toggle("Datum", isOn: $hasDate.animation())
                    if hasDate {
                        DatePicker("Tag", selection: $date, displayedComponents: .date)
                            .environment(\.locale, Locale(identifier: "de_DE"))
                        if item.type != .goal {
                            Picker("Art des Datums", selection: $item.dateKind) {
                                Text("an diesem Tag").tag("exact")
                                Text("spätestens bis").tag("deadline")
                            }
                        }
                        Toggle("Uhrzeit", isOn: $hasTime.animation())
                        if hasTime {
                            DatePicker("Um", selection: $time, displayedComponents: .hourAndMinute)
                                .environment(\.locale, Locale(identifier: "de_DE"))
                            if !clashes.isEmpty {
                                Label(Conflicts.text(clashes), systemImage: "exclamationmark.triangle.fill")
                                    .font(.subheadline)
                                    .foregroundStyle(.orange)
                            }
                        }
                        Picker("Wiederholen", selection: $item.recurrence) {
                            Text("nie").tag("none")
                            Text("jede Woche").tag("weekly")
                            Text("jeden Monat").tag("monthly")
                            Text("jedes Jahr").tag("yearly")
                        }
                    }
                }

                Section {
                    Picker("Wichtigkeit", selection: $item.priority) {
                        Text("Wichtig").tag("high")
                        Text("Normal").tag("normal")
                        Text("Nebensache").tag("low")
                    }
                    if item.type != .goal {
                        Picker("Erinnern", selection: remindMode) {
                            Text("Wie eingestellt").tag("standard")
                            Text("Eigene für diesen Eintrag").tag("eigene")
                            Text("Gar nicht").tag("aus")
                        }
                        if item.remindMode == "eigene" {
                            Stepper(value: Binding(get: { item.remindDaysBefore ?? store.db.settings.daysBefore },
                                                   set: { item.remindDaysBefore = $0 }), in: 0...30) {
                                let d = item.remindDaysBefore ?? store.db.settings.daysBefore
                                Text(d == 0 ? "Erst am Tag selbst" : "Ab \(d) \(d == 1 ? "Tag" : "Tage") vorher")
                            }
                            if hasTime {
                                Stepper(value: Binding(get: { item.remindHours?.first ?? store.db.settings.sameDayHours.first ?? 5 },
                                                       set: { item.remindHours = [$0] }), in: 0.5...12, step: 0.5) {
                                    Text("Am Tag \(ReminderText.hoursText(item.remindHours?.first ?? store.db.settings.sameDayHours.first ?? 5)) vorher")
                                }
                            }
                        }
                    }
                    if item.calendarEventId != nil {
                        Label("Steht in deinem Kalender", systemImage: "calendar.badge.checkmark")
                            .foregroundStyle(.green)
                    }
                } header: {
                    Text("Erinnerung")
                } footer: {
                    Text(ReminderPlanner.describe(item, settings: store.db.settings))
                }

                if item.type == .goal {
                    Section("Ziel") {
                        TextField("Betrag in € (optional)", text: $amountText).keyboardType(.numberPad)
                    }
                }

                Section("Woher") {
                    LabeledContent("Quelle", value: item.sources.isEmpty ? item.source : item.sources.joined(separator: ", "))
                    if !item.sender.isEmpty { LabeledContent("Von", value: item.sender) }
                    if !item.quote.isEmpty {
                        Text("„\(item.quote)“").font(.callout).foregroundStyle(.secondary).italic()
                    }
                    if item.mentions > 1 { LabeledContent("Erwähnt", value: "\(item.mentions)×") }
                }

                Section {
                    if item.status == .open {
                        Button { commit(); store.setStatus(item.id, .done); dismiss() } label: {
                            Label(item.type == .goal ? "Ziel erreicht" : "Erledigt", systemImage: "checkmark.circle.fill")
                        }
                        Button { commit(); store.snooze(item.id); dismiss() } label: {
                            Label("Morgen wieder erinnern", systemImage: "moon.zzz.fill")
                        }
                        if item.type == .event && item.date != nil {
                            // Richtig erkannt, aber abgesagt: austragen, ohne dass Erinna dem Absender weniger glaubt.
                            // Wiederkehrendes springt nur aufs nächste Mal (Store.cancelOnce), die Reihe bleibt.
                            Button {
                                commit()
                                store.cancelOnce(item.id)
                                Toast.shared.show(Toast.cancelled)
                                dismiss()
                            } label: {
                                Label("Fällt aus", systemImage: "calendar.badge.minus")
                            }
                        }
                        // Automatisch Gefundenes: „Falsch erkannt“, Erinna lernt daraus (über setStatus → FeedbackMemory)
                        let wrong = item.canMarkWrong
                        Button {
                            commit()
                            store.setStatus(item.id, .dismissed)
                            if wrong { Toast.shared.show(Toast.learned) }
                            dismiss()
                        } label: {
                            Label(wrong ? "Falsch erkannt" : "Ist nichts für mich", systemImage: wrong ? "hand.thumbsdown" : "eye.slash")
                        }
                    } else {
                        Button { store.setStatus(item.id, .open); dismiss() } label: {
                            Label("Wieder öffnen", systemImage: "arrow.uturn.backward")
                        }
                    }
                    Button(role: .destructive) { confirmDelete = true } label: { Label("Löschen", systemImage: "trash") }
                }
            }
            .navigationTitle(item.category.label)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { commit(); dismiss() }.fontWeight(.semibold)
                }
            }
            .confirmationDialog("Eintrag löschen?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Löschen", role: .destructive) { store.delete(item.id); dismiss() }
            }
            .onAppear(perform: load)
        }
    }

    /// Erinnerungen für diesen Eintrag: wie eingestellt (nil), eigene Werte oder aus
    private var remindMode: Binding<String> {
        Binding {
            item.remindMode ?? "standard"
        } set: { mode in
            item.remindMode = mode == "standard" ? nil : mode
            if mode == "eigene" {
                if item.remindDaysBefore == nil { item.remindDaysBefore = store.db.settings.daysBefore }
                if (item.remindHours ?? []).isEmpty { item.remindHours = [store.db.settings.sameDayHours.first ?? 5] }
            }
        }
    }

    /// Was sich mit diesem Termin überschneidet, schon mit dem gerade eingestellten Tag und der Uhrzeit (nur offene Termine)
    private var clashList: [TimeSlot] {
        guard item.status == .open, hasDate, hasTime else { return [] }
        var preview = item
        preview.date = Day.iso(date)
        let c = Day.cal.dateComponents([.hour, .minute], from: time)
        preview.time = String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
        // Nur Termine mit Uhrzeit können sich überschneiden; alles andere gar nicht erst prüfen
        guard Conflicts.slot(for: preview) != nil else { return [] }
        return store.conflicts(for: preview)
    }

    private func load() {
        if let d = item.date, let dt = Day.date(d) { hasDate = true; date = dt }
        if let d = item.date, let t = item.time, let dt = Day.date(d, time: t) { hasTime = true; time = dt }
        if let a = item.goalAmount { amountText = String(Int(a)) }
    }

    private func commit() {
        var i = item
        i.title = i.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if i.title.isEmpty { i.title = item.category.label }
        if hasDate {
            i.date = Day.iso(date)
            if i.dateKind == "none" { i.dateKind = "exact" }
            if hasTime {
                let c = Day.cal.dateComponents([.hour, .minute], from: time)
                i.time = String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
            } else {
                i.time = nil
                i.endTime = nil
            }
        } else {
            i.date = nil; i.time = nil; i.endTime = nil; i.dateKind = "none"; i.recurrence = "none"
        }
        if i.type == .goal {
            i.goalAmount = Double(amountText.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: "."))
        }
        i.snoozedUntil = nil
        store.update(i)
    }
}
