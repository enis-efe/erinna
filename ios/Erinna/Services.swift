import Foundation
import EventKit
import Contacts
import UserNotifications
import UIKit
import SwiftUI

// MARK: - iPhone-Kalender

/// Termin aus dem iPhone-Kalender (z. B. Google-, iCloud- oder Uni-Kalender), nur zum Anzeigen.
struct DeviceEvent: Identifiable, Hashable {
    var id: String
    var title: String
    var start: Date
    var end: Date
    var allDay: Bool
    var calendar: String
    var color: Color
    var notes: String = ""
    var eventIdentifier: String = ""
    var created: Date?
    var day: String { Day.iso(start) }
    /// Vom Mac-Helfer gefunden (Beschreibung enthält "erinna:<id>")
    var fromMac: Bool { notes.contains("erinna:") }
    var timeText: String {
        if allDay { return "ganztägig" }
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return "\(f.string(from: start))–\(f.string(from: end))"
    }
}

@MainActor
enum CalendarSync {
    static let store = EKEventStore()
    private static let calKey = "erinna.calendarId"

    static var authorized: Bool { EKEventStore.authorizationStatus(for: .event) == .fullAccess }

    static func requestAccess() async -> Bool {
        do { return try await store.requestFullAccessToEvents() } catch { return false }
    }

    /// Eigener Kalender "Erinna", damit man ihn ein- und ausblenden kann
    static func erinnaCalendar() -> EKCalendar? {
        if let id = UserDefaults.standard.string(forKey: calKey), let c = store.calendar(withIdentifier: id) { return c }
        if let c = store.calendars(for: .event).first(where: { $0.title == "Erinna" && $0.allowsContentModifications }) {
            UserDefaults.standard.set(c.calendarIdentifier, forKey: calKey)
            return c
        }
        var sources: [EKSource] = []
        if let s = store.defaultCalendarForNewEvents?.source { sources.append(s) }
        sources += store.sources.filter { $0.sourceType == .calDAV || $0.sourceType == .local }
        for source in sources {
            let c = EKCalendar(for: .event, eventStore: store)
            c.title = "Erinna"
            c.cgColor = UIColor.systemIndigo.cgColor
            c.source = source
            do {
                try store.saveCalendar(c, commit: true)
                UserDefaults.standard.set(c.calendarIdentifier, forKey: calKey)
                return c
            } catch { continue }
        }
        return store.defaultCalendarForNewEvents
    }

    /// Offene Einträge mit Datum in den Kalender schreiben, erledigte wieder entfernen.
    static func sync(items: inout [Item]) {
        guard authorized, let cal = erinnaCalendar() else { return }
        for idx in items.indices {
            let item = items[idx]
            // Geburtstage aus den Kontakten zeigt der iPhone-Kalender „Geburtstage“ schon selbst – nicht doppelt eintragen
            let fromContacts = item.uid?.hasPrefix("vcf:") ?? false
            let shouldExist = item.status == .open && item.date != nil && item.type != .goal && !fromContacts
            if !shouldExist {
                if let id = item.calendarEventId { remove(eventId: id, commit: false); items[idx].calendarEventId = nil }
                continue
            }
            guard let date = item.date, let dayStart = Day.date(date) else { continue }
            let ev = item.calendarEventId.flatMap { store.event(withIdentifier: $0) } ?? EKEvent(eventStore: store)
            ev.calendar = cal
            ev.title = "\(item.category.emoji) \(item.title)"
            if let time = item.time, let start = Day.date(date, time: time) {
                ev.isAllDay = false
                ev.startDate = start
                ev.endDate = Conflicts.end(start: start, day: date, endTime: item.endTime)
            } else {
                ev.isAllDay = true
                ev.startDate = dayStart
                ev.endDate = dayStart
            }
            var notes = item.details
            if !item.quote.isEmpty && item.quote != item.details { notes += "\n„\(item.quote)“" }
            notes += "\nVon Erinna erkannt · \(item.source)\(item.sender.isEmpty ? "" : " · \(item.sender)")"
            ev.notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
            // Erinnerungen schickt Erinna selbst; im Kalender keine doppelten Alarme
            ev.alarms = nil
            if item.recurrence == "yearly" {
                ev.recurrenceRules = [EKRecurrenceRule(recurrenceWith: .yearly, interval: 1, end: nil)]
            } else if item.recurrence == "weekly" {
                ev.recurrenceRules = [EKRecurrenceRule(recurrenceWith: .weekly, interval: 1, end: nil)]
            } else if item.recurrence == "monthly" {
                ev.recurrenceRules = [EKRecurrenceRule(recurrenceWith: .monthly, interval: 1, end: nil)]
            } else {
                ev.recurrenceRules = nil
            }
            do {
                try store.save(ev, span: .futureEvents, commit: false)
                items[idx].calendarEventId = ev.eventIdentifier
            } catch {
                print("[Erinna] Kalender: \(error)")
            }
        }
        try? store.commit()
    }

    /// Offene Erinnerungen, die der Mac-Helfer angelegt hat
    static func macReminders() async -> [MacFinding] {
        // Nur lesen, wenn schon erlaubt (Mac-Helfer). Normale Nutzer sollen keine zusätzliche Frage nach „Erinnerungen“ bekommen.
        guard EKEventStore.authorizationStatus(for: .reminder) == .fullAccess else { return [] }
        let pred = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
        let reminders: [EKReminder] = await withCheckedContinuation { cont in
            store.fetchReminders(matching: pred) { cont.resume(returning: $0 ?? []) }
        }
        return reminders.compactMap { r in
            guard let notes = r.notes, notes.contains("erinna:") else { return nil }
            return MacFinding(id: "rem-" + r.calendarItemIdentifier, title: r.title ?? "Erinnerung", notes: notes,
                              date: r.dueDateComponents.flatMap { Day.cal.date(from: $0) }, allDay: r.dueDateComponents?.hour == nil,
                              created: r.creationDate, eventIdentifier: nil, reminderIdentifier: r.calendarItemIdentifier)
        }
    }

    static func removeReminder(_ id: String) {
        guard let r = store.calendarItem(withIdentifier: id) as? EKReminder else { return }
        try? store.remove(r, commit: true)
    }

    static func remove(eventId: String, commit: Bool = true) {
        guard authorized, let ev = store.event(withIdentifier: eventId) else { return }
        try? store.remove(ev, span: .futureEvents, commit: commit)
    }

    /// Termine aus allen anderen Kalendern auf dem iPhone
    static func deviceEvents(from: Date, to: Date) -> [DeviceEvent] {
        guard authorized else { return [] }
        let erinnaId = UserDefaults.standard.string(forKey: calKey)
        let cals = store.calendars(for: .event)
        guard !cals.isEmpty else { return [] }
        let pred = store.predicateForEvents(withStart: from, end: to, calendars: cals)
        return store.events(matching: pred).compactMap { e in
            let notes = e.notes ?? ""
            // Eigene Einträge der iPhone-App nicht doppelt zeigen, Funde vom Mac aber schon
            let ownCalendar = e.calendar.calendarIdentifier == erinnaId || e.calendar.title == "Erinna"
            if ownCalendar && !notes.contains("erinna:") { return nil }
            return DeviceEvent(id: (e.eventIdentifier ?? UUID().uuidString) + "\(e.startDate.timeIntervalSince1970)", title: e.title ?? "Termin",
                               start: e.startDate, end: e.endDate, allDay: e.isAllDay, calendar: e.calendar.title,
                               color: Color(cgColor: e.calendar.cgColor), notes: notes,
                               eventIdentifier: e.eventIdentifier ?? "", created: e.creationDate)
        }
    }
}

// MARK: - Geburtstage aus den Kontakten

enum ContactsImport {
    static func birthdays() async throws -> [Found] {
        let store = CNContactStore()
        guard try await store.requestAccess(for: .contacts) else { throw CocoaError(.userCancelled) }
        return try await Task.detached(priority: .userInitiated) {
            let keys = [CNContactGivenNameKey, CNContactFamilyNameKey, CNContactNicknameKey, CNContactBirthdayKey] as [CNKeyDescriptor]
            let req = CNContactFetchRequest(keysToFetch: keys)
            var out: [Found] = []
            let today = Day.today()
            let year = Int(today.prefix(4)) ?? 2026
            try store.enumerateContacts(with: req) { c, _ in
                guard let b = c.birthday, let m = b.month, let d = b.day else { return }
                let name = !c.nickname.isEmpty ? c.nickname : [c.givenName, c.familyName].filter { !$0.isEmpty }.joined(separator: " ")
                guard !name.isEmpty else { return }
                var date = Day.clamped(year, m, d)
                if date < today { date = Day.clamped(year + 1, m, d) }
                var details = "Geburtstag aus deinen Kontakten"
                if let by = b.year, let ny = Int(date.prefix(4)) { details += " · wird \(ny - by)" }
                out.append(Found(type: .event, category: .geburtstag, title: "Geburtstag \(name)", details: details, date: date, time: nil,
                                 end_time: nil, date_kind: "exact", recurrence: "yearly", priority: "low", goal_amount_eur: nil,
                                 confidence: 1, quote: "", uid: String(format: "vcf:%@:%02d%02d", name, m, d)))
            }
            return out
        }.value
    }
}

// MARK: - Mitteilungen

enum Notifications {
    static func requestAccess() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    static func isAuthorized() async -> Bool {
        let s = await UNUserNotificationCenter.current().notificationSettings()
        return s.authorizationStatus == .authorized || s.authorizationStatus == .provisional
    }

    /// Das gerade laufende Neuplanen (siehe `reschedule`)
    @MainActor private static var running: Task<Void, Never>?

    /// Jede Erinnerung einzeln, das Wichtigste zuerst, der Rest im Abstand von 20 Minuten (siehe Reminders.swift).
    /// Wird beim Öffnen, im Hintergrund und nach jeder Änderung neu geplant. Immer eins nach dem anderen: Zwei
    /// gleichzeitige Durchläufe (z. B. nach dem Speichern und aus einem Kurzbefehl) läsen dieselben geplanten
    /// Mitteilungen, und eine Erinnerung könnte doppelt kommen oder fehlen. Der spätere Aufruf plant zuletzt.
    @MainActor
    static func reschedule(items: [Item], settings: Settings) async {
        let previous = running
        let task = Task { @MainActor in
            await previous?.value
            await ReminderScheduler.reschedule(items: items, settings: settings)
        }
        running = task
        await task.value
    }

    /// Beispiel-Erinnerung in 3 Sekunden
    static func sendTest(items: [Item], settings: Settings) async {
        await ReminderScheduler.sendTest(items: items)
    }
}
