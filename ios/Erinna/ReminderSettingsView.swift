import SwiftUI

extension Settings {
    /// Welche Vorlage gerade passt („eigene“, wenn etwas von Hand verstellt wurde)
    var matchingPreset: String {
        for p in ["wenig", "normal", "viel"] {
            var t = self
            t.applyReminderPreset(p)
            if t.daysBefore == daysBefore && t.reminderEvery == reminderEvery && t.eveningBefore == eveningBefore
                && t.sameDayHours == sameDayHours && t.deadlineWeekBefore == deadlineWeekBefore {
                return p
            }
        }
        return "eigene"
    }
}

/// Einstellungen → Erinnerungen: wie oft, wie viele Tage vorher, zu welchen Uhrzeiten, wie viele Stunden vorher,
/// Ruhezeit, Abstand und wie Mitteilungen gruppiert werden. Oben drei einfache Vorlagen.
struct ReminderSettingsView: View {
    @EnvironmentObject var store: Store
    @State private var message: String?

    private var s: Settings { store.db.settings }

    private func setting<T>(_ key: WritableKeyPath<Settings, T>) -> Binding<T> {
        Binding { store.db.settings[keyPath: key] } set: { v in
            store.db.settings[keyPath: key] = v
            store.db.settings.reminderPreset = store.db.settings.matchingPreset
            store.save()
        }
    }

    private func time(hour: WritableKeyPath<Settings, Int>, minute: WritableKeyPath<Settings, Int>) -> Binding<Date> {
        Binding {
            Day.cal.date(bySettingHour: store.db.settings[keyPath: hour], minute: store.db.settings[keyPath: minute], second: 0, of: Date()) ?? Date()
        } set: { d in
            let c = Day.cal.dateComponents([.hour, .minute], from: d)
            store.db.settings[keyPath: hour] = c.hour ?? 8
            store.db.settings[keyPath: minute] = c.minute ?? 0
            store.save()
        }
    }

    private var preset: Binding<String> {
        Binding { store.db.settings.matchingPreset } set: { p in
            guard p != "eigene" else { return }
            store.db.settings.applyReminderPreset(p)
            store.save()
        }
    }

    private static let hourChoices: [Double] = [8, 5, 3, 2, 1, 0.5]

    var body: some View {
        Form {
            Section {
                Picker("Wie oft?", selection: preset) {
                    Text("Wenig").tag("wenig")
                    Text("Normal").tag("normal")
                    Text("Viel").tag("viel")
                    if s.matchingPreset == "eigene" { Text("Eigene").tag("eigene") }
                }
                .pickerStyle(.segmented)
                NotificationPreview(title: "📅 Zahnarzt", bodyText: "Morgen · 14:00")
                    .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
            } header: {
                Text("Wie oft möchtest du erinnert werden?")
            } footer: {
                Text("Beispiel: " + ReminderPlanner.example(settings: s))
            }

            Section {
                Stepper(value: setting(\.daysBefore), in: 0...30) {
                    Text(s.daysBefore == 0 ? "Erst am Tag selbst" : "Ab \(s.daysBefore) \(s.daysBefore == 1 ? "Tag" : "Tage") vorher")
                }
                if s.daysBefore > 1 {
                    Picker("Dann", selection: setting(\.reminderEvery)) {
                        Text("jeden Tag").tag(1)
                        Text("jeden 2. Tag").tag(2)
                        Text("nur nochmal am Vortag").tag(0)
                    }
                }
                Toggle("Fristen & Zahlungen zusätzlich 1 Woche vorher", isOn: setting(\.deadlineWeekBefore))
            } header: {
                Text("Wie viele Tage vorher?")
            } footer: {
                Text("Pakete und Nebensachen kommen immer nur am Vortag und am Tag selbst. Einzelne Einträge kannst du in ihren Details anders einstellen.")
            }

            Section {
                // setting() setzt auch reminderPreset neu; das bleibt gleich, weil matchingPreset die Geschenk-Erinnerung nicht prüft.
                // store.save() stößt 0,6 s später refreshSideEffects() an: fehlende Geschenk-Erinnerungen kommen gleich dazu,
                // beim Ausschalten verschwinden die offenen wieder (Store.addGiftReminders).
                Toggle("Geschenk-Erinnerung", isOn: setting(\.giftReminders))
            } header: {
                Text("Geburtstage")
            } footer: {
                Text("Eine Woche vor wichtigen Geburtstagen setzt Erinna „Geschenk besorgen“ auf deine Einkaufsliste. Geburtstage aus deinen Kontakten nur, wenn du sie auf „Wichtig“ stellst.")
            }

            Section {
                DatePicker("Erinnerungen um", selection: time(hour: \.briefingHour, minute: \.briefingMinute), displayedComponents: .hourAndMinute)
                Toggle("Am Vorabend nochmal", isOn: setting(\.eveningBefore))
                if s.eveningBefore {
                    DatePicker("Vorabend um", selection: time(hour: \.eveningHour, minute: \.eveningMinute), displayedComponents: .hourAndMinute)
                }
            } header: {
                Text("Uhrzeiten")
            } footer: {
                if ReminderPlanner.briefingShifted(s) {
                    let t = ReminderPlanner.briefingTime(s)
                    Text("Diese Uhrzeit liegt in deiner Ruhezeit. Erinna erinnert deshalb um \(String(format: "%d:%02d", t.hour, t.minute)) Uhr.")
                        .foregroundStyle(.orange)
                } else {
                    Text("Zur ersten Uhrzeit kommen die Erinnerungen der Tage davor. Am Vorabend erinnert Erinna an alles, was morgen ansteht.")
                }
            }
            .environment(\.locale, Locale(identifier: "de_DE"))

            Section {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Self.hourChoices, id: \.self) { h in
                            let on = s.sameDayHours.contains(h)
                            Button {
                                var list = store.db.settings.sameDayHours
                                if on { list.removeAll { $0 == h } } else { list.append(h) }
                                let hours = setting(\.sameDayHours)
                                hours.wrappedValue = list.sorted(by: >)
                            } label: {
                                Text(ReminderText.hoursText(h))
                                    .font(.subheadline.weight(.semibold))
                                    .padding(.horizontal, 12).padding(.vertical, 8)
                                    .background(on ? Color.accentColor : Color.secondary.opacity(0.15), in: Capsule())
                                    .foregroundStyle(on ? Color.white : Color.primary)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(ReminderText.hoursText(h)) vorher")
                            .accessibilityAddTraits(on ? .isSelected : [])
                        }
                    }
                    .padding(.vertical, 4)
                }
            } header: {
                Text("Am Tag selbst: wie viele Stunden vorher?")
            } footer: {
                Text(s.sameDayHours.isEmpty
                     ? "Nichts gewählt: Termine mit Uhrzeit kommen am Tag selbst zur Erinnerungszeit."
                     : "Gilt, wenn eine Uhrzeit bekannt ist. Mehrere möglich. Ohne Uhrzeit kommt die Erinnerung am Tag selbst zur Erinnerungszeit.")
            }

            Section {
                Picker("Keine Erinnerungen ab", selection: setting(\.quietStart)) {
                    ForEach(18...24, id: \.self) { h in Text(h == 24 ? "Mitternacht" : "\(h):00 Uhr").tag(h) }
                }
                Picker("bis", selection: setting(\.quietEnd)) {
                    ForEach(4...10, id: \.self) { h in Text("\(h):00 Uhr").tag(h) }
                }
                Picker("Abstand zwischen zwei Erinnerungen", selection: setting(\.spacingMinutes)) {
                    Text("5 Min.").tag(5)
                    Text("10 Min.").tag(10)
                    Text("20 Min.").tag(20)
                    Text("30 Min.").tag(30)
                    Text("1 Std.").tag(60)
                }
            } header: {
                Text("Ruhezeit & Abstand")
            } footer: {
                Text("In der Ruhezeit kommt nichts. Jede Erinnerung kommt einzeln, das Wichtigste zuerst.")
            }

            Section {
                Picker("Gruppieren", selection: setting(\.groupMode)) {
                    Text("Nach Art").tag("art")
                    Text("Nach Tag").tag("tag")
                    Text("Einzeln").tag("einzeln")
                }
                .pickerStyle(.segmented)
            } header: {
                Text("Mitteilungen ordnen")
            } footer: {
                Text(groupFooter)
            }

            Section {
                Button("Erinnerung testen") {
                    Task { @MainActor in
                        await ReminderScheduler.sendTest(items: store.db.items)
                        message = "Kommt in 3 Sekunden. Sperr dafür kurz das iPhone oder wechsle zum Home-Bildschirm."
                    }
                }
            }
        }
        .navigationTitle("Erinnerungen")
        .navigationBarTitleDisplayMode(.inline)
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) {}
        }
    }

    private var groupFooter: String {
        switch s.groupMode {
        case "tag": return "Alles für denselben Tag liegt in der Mitteilungszentrale in einem Stapel."
        case "einzeln": return "Jede Erinnerung liegt einzeln in der Mitteilungszentrale (wie bisher)."
        default: return "Termine, Fristen, Aufgaben, Einkaufen und „Neu eingetragen“ liegen je in einem eigenen Stapel. Jede Erinnerung kommt trotzdem als eigene Mitteilung."
        }
    }
}

/// Kleine Vorschau, wie eine Erinnerung auf dem Sperrbildschirm aussieht
struct NotificationPreview: View {
    var title: String
    var bodyText: String

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "bell.badge.fill")
                .font(.title3)
                .foregroundStyle(.white)
                .frame(width: 36, height: 36)
                .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(title).font(.subheadline.weight(.semibold))
                    Spacer()
                    Text("jetzt").font(.caption).foregroundStyle(.secondary)
                }
                Text(bodyText).font(.subheadline)
            }
        }
        .padding(10)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Vorschau: \(title), \(bodyText)")
    }
}
