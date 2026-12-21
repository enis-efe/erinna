import Foundation
import UserNotifications
import UIKit

// Planen und Verschicken der Mitteilungen. Der Plan selbst (welcher Tag, welche Uhrzeit, welcher Text)
// steht in ReminderPlan.swift.

// MARK: - Inhalt einer Erinnerung

extension ReminderPlanner {
    /// Kurz und klar: Titel = Symbol + Name, Text = nur die Zeit („Morgen · 14:00“). Nebensachen kommen leise.
    static func content(for r: PlannedReminder, settings: Settings) -> UNMutableNotificationContent {
        let item = r.item
        let c = UNMutableNotificationContent()
        c.title = ReminderText.title(item)
        c.body = ReminderText.body(r)
        c.sound = item.isSmall ? nil : .default
        c.interruptionLevel = item.isSmall ? .passive : .active
        c.categoryIdentifier = NotifyCategory.item
        c.threadIdentifier = ReminderText.threadId(for: item, mode: settings.groupMode, day: r.day)
        c.userInfo = ["itemId": item.id.uuidString]
        c.relevanceScore = Double(r.score) / 100
        return c
    }
}

// MARK: - Planen und Melden

@MainActor
enum ReminderScheduler {
    private static let key = "erinna.reminders.scheduled"

    /// Welche Erinnerung wann geplant war. So weiß Erinna beim Neuplanen, was schon verschickt wurde.
    static var scheduled: [String: Date] {
        get {
            let raw = UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:]
            return raw.mapValues { Date(timeIntervalSince1970: $0) }
        }
        set {
            let cutoff = Date().addingTimeInterval(-3 * 86400)
            let raw = newValue.filter { $0.value > cutoff }.mapValues { $0.timeIntervalSince1970 }
            UserDefaults.standard.set(raw, forKey: key)
        }
    }

    /// iOS erlaubt höchstens 64 geplante Mitteilungen. Erinna plant die nächsten und plant beim Öffnen,
    /// im Hintergrund und nach jeder Änderung neu.
    static func reschedule(items: [Item], settings: Settings) async {
        let center = UNUserNotificationCenter.current()
        guard await Notifications.isAuthorized() else { return }
        let pending = await center.pendingNotificationRequests()
        let open = Set(items.filter { $0.status == .open }.map { $0.id.uuidString })
        let mine = pending.map(\.identifier).filter { $0.hasPrefix("rem-") || $0.hasPrefix("briefing-") || $0.hasPrefix("event-") }
        // „In 1 Std. nochmal“ zu inzwischen Erledigtem fällt weg
        let staleLater = pending.filter { r in
            guard r.identifier.hasPrefix("later-"), let id = r.content.userInfo["itemId"] as? String else { return false }
            return !open.contains(id)
        }.map(\.identifier)
        center.removePendingNotificationRequests(withIdentifiers: mine + staleLater)
        let others = pending.count - mine.count - staleLater.count
        let now = Date()
        var known = scheduled
        let plan = ReminderPlanner.plan(items: items, settings: settings, now: now, scheduled: known, limit: max(10, 60 - others))
        for r in plan {
            let comps = Day.cal.dateComponents([.year, .month, .day, .hour, .minute], from: r.fire)
            let req = UNNotificationRequest(identifier: r.id, content: ReminderPlanner.content(for: r, settings: settings),
                                            trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: false))
            try? await center.add(req)
            known[r.id] = r.fire
        }
        // Was nicht mehr geplant ist und noch in der Zukunft lag, vergessen (z. B. erledigt oder verschoben)
        let planned = Set(plan.map(\.id))
        known = known.filter { planned.contains($0.key) || $0.value <= now }
        scheduled = known

        // Mitteilungen zu Erledigtem aus der Mitteilungszentrale nehmen
        let stale = await center.deliveredNotifications().filter { n in
            if let id = n.request.content.userInfo["itemId"] as? String { return !open.contains(id) }
            if let ids = n.request.content.userInfo["itemIds"] as? [String] { return !ids.contains(where: open.contains) }
            return false
        }.map(\.request.identifier)
        if !stale.isEmpty { center.removeDeliveredNotifications(withIdentifiers: stale) }
    }

    /// Eine Beispiel-Erinnerung in 3 Sekunden (Einstellungen → „Erinnerung testen“)
    static func sendTest(items: [Item]) async {
        let today = Day.today()
        let settings = Store.shared.db.settings
        let next = items.filter { $0.status == .open && $0.type != .goal && ($0.date ?? "") >= today }
            .sorted { ($0.date ?? "", $0.time ?? "") < ($1.date ?? "", $1.time ?? "") }.first
        let c = UNMutableNotificationContent()
        if let i = next {
            c.title = ReminderText.title(i)
            c.body = ReminderText.when(i, ref: today)
            c.userInfo = ["itemId": i.id.uuidString]
            c.categoryIdentifier = NotifyCategory.item
            c.threadIdentifier = ReminderText.threadId(for: i, mode: settings.groupMode, day: today)
        } else {
            c.title = "📅 Zahnarzt"
            c.body = "Morgen · 14:00"
            c.threadIdentifier = NotifyGroup.info.threadId
        }
        c.sound = .default
        try? await UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: "test-\(UUID().uuidString)", content: c,
                                  trigger: UNTimeIntervalNotificationTrigger(timeInterval: 3, repeats: false)))
    }

    /// „Neu eingetragen“: jede Sache einzeln, die wichtigste zuerst, die übrigen im eingestellten Abstand.
    /// Noch wartende Meldungen werden mit einsortiert, damit auch über mehrere Funde hinweg das Wichtigste vorne liegt.
    /// In der Ruhezeit wartet Erinna bis zu deren Ende. Ist Erinna gerade offen, siehst du das Neue ohnehin.
    static func announce(_ items: [Item], from source: String) async {
        guard !items.isEmpty, UIApplication.shared.applicationState != .active, await Notifications.isAuthorized() else { return }
        let center = UNUserNotificationCenter.current()
        let now = Date()
        let settings = Store.shared.db.settings
        let gap = ReminderPlanner.spacing(settings)
        let (latestHour, earliestHour) = ReminderPlanner.quiet(settings)

        let waiting = await center.pendingNotificationRequests().filter { $0.identifier.hasPrefix("neu-") }
        center.removePendingNotificationRequests(withIdentifiers: waiting.map(\.identifier))
        var all = items.filter { $0.status == .open }
        for r in waiting {
            guard let s = r.content.userInfo["itemId"] as? String, let id = UUID(uuidString: s), !all.contains(where: { $0.id == id }),
                  let i = Store.shared.db.items.first(where: { $0.id == id }), i.status == .open else { continue }
            all.append(i)
        }
        guard !all.isEmpty else { return }
        all.sort { $0.importance() > $1.importance() }
        // Für „Zur selben Zeit: …“ den iPhone-Kalender frisch lesen: Startet iOS Erinna nur für eine Automation
        // im Hintergrund, ist er sonst noch leer und Überschneidungen mit Kalender-Terminen fehlten in der Mitteilung.
        Store.shared.loadDeviceEvents()

        // Start: frühestens den Abstand nach der letzten „Neu eingetragen“-Meldung, in der Ruhezeit erst danach
        var start = now
        if let last = await center.deliveredNotifications().filter({ $0.request.identifier.hasPrefix("neu-") }).map(\.date).max(),
           last.addingTimeInterval(gap) > start {
            start = last.addingTimeInterval(gap)
        }
        let hour = Day.cal.component(.hour, from: start)
        if hour >= latestHour || hour < earliestHour {
            let day = hour < earliestHour ? start : start.addingTimeInterval(86400)
            start = Day.cal.date(bySettingHour: earliestHour, minute: 0, second: 0, of: day) ?? start
        }

        let maxSingle = 6
        for (n, item) in all.prefix(maxSingle).enumerated() {
            let delay = start.timeIntervalSince(now) + Double(n) * gap
            // „Morgen“, „Heute“ … passend zum Zeitpunkt, an dem die Mitteilung wirklich kommt
            let fireDay = Day.iso(now.addingTimeInterval(max(0, delay)))
            let c = UNMutableNotificationContent()
            c.title = ReminderText.announceTitle(item)
            c.body = ReminderText.announceBody(item, ref: fireDay)
            let clash = Store.shared.conflicts(for: item)
            if !clash.isEmpty { c.body += "\n⚠️ " + Conflicts.text(clash) }
            c.sound = item.isSmall ? nil : .default
            c.interruptionLevel = item.isSmall ? .passive : .active
            c.categoryIdentifier = NotifyCategory.newItem
            c.threadIdentifier = ReminderText.threadId(for: item, mode: settings.groupMode, day: fireDay, announce: true)
            c.userInfo = ["itemId": item.id.uuidString]
            c.relevanceScore = Double(item.importance()) / 100
            let trigger = delay < 5 ? nil : UNTimeIntervalNotificationTrigger(timeInterval: delay, repeats: false)
            try? await center.add(UNNotificationRequest(identifier: "neu-\(item.id.uuidString)", content: c, trigger: trigger))
        }
        if all.count > maxSingle {
            let rest = all.count - maxSingle
            let c = UNMutableNotificationContent()
            c.title = "Noch \(rest) \(rest == 1 ? "Sache" : "Sachen") neu eingetragen"
            c.body = "Antippen zum Ansehen"
            c.threadIdentifier = settings.groupMode == "einzeln" ? "neu-rest" : NotifyGroup.neu.threadId
            c.interruptionLevel = .passive
            let delay = max(5, start.timeIntervalSince(now) + Double(maxSingle) * gap)
            try? await center.add(UNNotificationRequest(identifier: "neu-rest-\(UUID().uuidString)", content: c,
                                                        trigger: UNTimeIntervalNotificationTrigger(timeInterval: delay, repeats: false)))
        }
    }

    /// „Verschoben: 📅 Training“ / „Fällt aus: 📅 Training“ mit „Rückgängig“. Vorher fallen alte Mitteilungen mit der alten
    /// Zeit weg (Erinnerung von heute früh, „In 1 Std. nochmal“, ein noch wartendes „Neu“) und ältere Änderungs-
    /// Mitteilungen desselben Termins (deren „Rückgängig“ ginge nicht mehr). Kommt auch bei offener App (z. B. beim
    /// Zuhören oder „Kopiert“); steht das Ergebnis schon auf dem Bildschirm, ruft Store.reportChanges das hier nicht auf.
    /// In der Ruhezeit wartet sie bis zu deren Ende, außer der Termin liegt so früh, dass sie dann zu spät käme
    /// (ChangeMatcher.fireDate). `unsure`: nicht sicher, welcher Termin gemeint ist, dafür „Bitte prüfen“ (öffnet den
    /// Eingang). false = keine Mitteilung möglich (nicht erlaubt).
    @discardableResult
    static func announceChanges(_ records: [ChangeMatcher.Record], unsure: [Found] = []) async -> Bool {
        guard !records.isEmpty || !unsure.isEmpty else { return false }
        let center = UNUserNotificationCenter.current()
        let ids = Set(records.map { $0.itemId.uuidString })
        if !ids.isEmpty {
            let old = await center.deliveredNotifications().filter { n in
                let u = n.request.content.userInfo
                guard let id = (u["itemId"] as? String) ?? (u["changedItemId"] as? String) else { return false }
                return ids.contains(id)
            }.map(\.request.identifier)
            if !old.isEmpty { center.removeDeliveredNotifications(withIdentifiers: old) }
            let waiting = await center.pendingNotificationRequests().filter { r in
                let u = r.content.userInfo
                if let id = u["changedItemId"] as? String { return ids.contains(id) }
                guard r.identifier.hasPrefix("later-") || r.identifier.hasPrefix("neu-"), let id = u["itemId"] as? String else { return false }
                return ids.contains(id)
            }.map(\.identifier)
            if !waiting.isEmpty { center.removePendingNotificationRequests(withIdentifiers: waiting) }
        }

        guard await Notifications.isAuthorized() else { return false }
        let settings = Store.shared.db.settings
        let quiet = ReminderPlanner.quiet(settings)
        let now = Date()
        for (n, r) in records.prefix(6).enumerated() {
            let fire = ChangeMatcher.fireDate(r, now: now, quiet: quiet)
            let delay = fire.timeIntervalSince(now) + Double(n)
            let text = ChangeMatcher.text(r, ref: Day.iso(fire))
            let c = UNMutableNotificationContent()
            c.title = text.title
            c.body = text.body
            c.sound = .default
            c.interruptionLevel = .active
            c.categoryIdentifier = NotifyCategory.change
            let shown = Store.shared.db.items.first { $0.id == r.shownId }
            if let item = shown {
                c.threadIdentifier = ReminderText.threadId(for: item, mode: settings.groupMode, day: Day.iso(fire))
            }
            c.userInfo = r.userInfo
            let trigger = delay < 5 ? nil : UNTimeIntervalNotificationTrigger(timeInterval: delay, repeats: false)
            try? await center.add(UNNotificationRequest(identifier: "change-\(r.itemId.uuidString)-\(Int(now.timeIntervalSince1970))",
                                                        content: c, trigger: trigger))
        }
        if !unsure.isEmpty {
            // Nicht sicher, welcher Termin gemeint ist: nichts geändert, selbst nachsehen (im Eingang steht die Nachricht)
            let c = UNMutableNotificationContent()
            let first = unsure[0]
            c.title = unsure.count == 1 ? "Bitte prüfen: \(ReminderText.shortTitle(first.title))" : "Bitte prüfen: \(unsure.count) Änderungen"
            c.body = unsure.count == 1
                ? "\(ChangeMatcher.isCancel(first) ? "Fällt aus" : "Verschoben") – nicht sicher, welcher Termin gemeint ist. Antippen und selbst ändern."
                : unsure.prefix(3).map { "\(ReminderText.shortTitle($0.title)): \(ChangeMatcher.isCancel($0) ? "fällt aus" : "verschoben")?" }.joined(separator: "\n")
            c.sound = .default
            c.interruptionLevel = .active
            c.userInfo = ["openInbox": true]
            let hour = Day.cal.component(.hour, from: now)
            var fire = now
            if hour >= quiet.start || hour < quiet.end {
                let day = hour < quiet.end ? now : now.addingTimeInterval(86400)
                fire = Day.cal.date(bySettingHour: quiet.end, minute: 0, second: 0, of: day) ?? now
            }
            let delay = fire.timeIntervalSince(now) + Double(records.count)
            let trigger = delay < 5 ? nil : UNTimeIntervalNotificationTrigger(timeInterval: delay, repeats: false)
            try? await center.add(UNNotificationRequest(identifier: "unsicher-\(UUID().uuidString)", content: c, trigger: trigger))
        }
        return true
    }

    /// „Rückgängig“ ging nicht (der Termin steht inzwischen anders da): Bescheid geben, Antippen öffnet ihn
    static func undoFailed(_ r: ChangeMatcher.Record) async {
        guard await Notifications.isAuthorized() else { return }
        let c = UNMutableNotificationContent()
        c.title = "Nicht rückgängig gemacht"
        c.body = "\(r.category.emoji) \(ReminderText.shortTitle(r.title)) wurde inzwischen geändert. Antippen zum Ansehen."
        c.interruptionLevel = .active
        c.userInfo = ["itemId": r.itemId.uuidString]
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "undo-\(r.itemId.uuidString)", content: c, trigger: nil))
    }

    /// Wenn du Erinna öffnest, siehst du das Neue sowieso: noch wartende „Neu eingetragen“-Meldungen fallen weg.
    static func dropPendingAnnouncements() async {
        let center = UNUserNotificationCenter.current()
        let ids = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix("neu-") }
        center.removePendingNotificationRequests(withIdentifiers: ids)
    }

    /// „In 1 Std.“: dieselbe Mitteilung in einer Stunde nochmal (nicht in der Ruhezeit, dann zu deren Ende)
    static func remindAgain(_ content: UNNotificationContent, itemId: String, after seconds: TimeInterval = 3600) async {
        guard let c = content.mutableCopy() as? UNMutableNotificationContent else { return }
        let settings = Store.shared.db.settings
        let (latestHour, earliestHour) = ReminderPlanner.quiet(settings)
        var fire = Date().addingTimeInterval(seconds)
        let hour = Day.cal.component(.hour, from: fire)
        if hour >= latestHour || hour < earliestHour {
            let day = hour < earliestHour ? fire : fire.addingTimeInterval(86400)
            fire = Day.cal.date(bySettingHour: earliestHour, minute: 0, second: 0, of: day) ?? fire
        }
        let delay = max(60, fire.timeIntervalSinceNow)
        try? await UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: "later-\(itemId)-\(Int(Date().timeIntervalSince1970))", content: c,
                                  trigger: UNTimeIntervalNotificationTrigger(timeInterval: delay, repeats: false)))
    }
}

// MARK: - Antippen und Knöpfe in der Mitteilung

final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationDelegate()
    static let itemCategory = NotifyCategory.item
    static let doneAction = "ERINNA_DONE"
    static let laterAction = "ERINNA_LATER"
    static let snoozeAction = "ERINNA_SNOOZE"
    static let boughtAction = "ERINNA_BOUGHT"
    static let notNowAction = "ERINNA_NOT_NOW"
    static let stopListeningAction = "ERINNA_STOP_LISTENING"
    static let wrongAction = "ERINNA_WRONG"
    static let undoChangeAction = "ERINNA_UNDO_CHANGE"

    /// Alle Knöpfe aller Erinna-Mitteilungen, an einer Stelle (iOS kennt nur eine Liste pro App)
    static func setup() {
        let done = UNNotificationAction(identifier: doneAction, title: "Erledigt", options: [],
                                        icon: UNNotificationActionIcon(systemImageName: "checkmark.circle"))
        let later = UNNotificationAction(identifier: laterAction, title: "In 1 Std. nochmal", options: [],
                                         icon: UNNotificationActionIcon(systemImageName: "clock.arrow.circlepath"))
        let snooze = UNNotificationAction(identifier: snoozeAction, title: "Morgen nochmal", options: [],
                                          icon: UNNotificationActionIcon(systemImageName: "sunrise"))
        let item = UNNotificationCategory(identifier: NotifyCategory.item, actions: [done, later, snooze], intentIdentifiers: [], options: [])
        let wrong = UNNotificationAction(identifier: wrongAction, title: "Falsch erkannt", options: [.destructive],
                                         icon: UNNotificationActionIcon(systemImageName: "hand.thumbsdown"))
        let newItem = UNNotificationCategory(identifier: NotifyCategory.newItem, actions: [done, snooze, wrong], intentIdentifiers: [], options: [])

        let bought = UNNotificationAction(identifier: boughtAction, title: "Gekauft", options: [],
                                          icon: UNNotificationActionIcon(systemImageName: "cart.badge.checkmark"))
        let notNow = UNNotificationAction(identifier: notNowAction, title: "Nicht jetzt", options: [],
                                          icon: UNNotificationActionIcon(systemImageName: "xmark"))
        let shopping = UNNotificationCategory(identifier: NotifyCategory.shopping, actions: [bought, notNow], intentIdentifiers: [], options: [])

        let stop = UNNotificationAction(identifier: stopListeningAction, title: "Zuhören beenden", options: [.destructive],
                                        icon: UNNotificationActionIcon(systemImageName: "mic.slash"))
        let listening = UNNotificationCategory(identifier: NotifyCategory.listening, actions: [stop], intentIdentifiers: [], options: [])

        // „Verschoben“/„Fällt aus“: im Hintergrund rückgängig machen, ohne Erinna zu öffnen
        let undo = UNNotificationAction(identifier: undoChangeAction, title: "Rückgängig", options: [],
                                        icon: UNNotificationActionIcon(systemImageName: "arrow.uturn.backward"))
        let change = UNNotificationCategory(identifier: NotifyCategory.change, actions: [undo], intentIdentifiers: [], options: [])

        let center = UNUserNotificationCenter.current()
        center.setNotificationCategories([item, newItem, shopping, listening, change])
        center.delegate = shared
    }

    // Auch wenn Erinna offen ist, die Mitteilung zeigen
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let content = response.notification.request.content
        let idText = content.userInfo["itemId"] as? String
        let idList = content.userInfo["itemIds"] as? [String] ?? []
        let action = response.actionIdentifier
        let category = content.categoryIdentifier
        let record = ChangeMatcher.Record(userInfo: content.userInfo)
        Task { @MainActor in
            var changed = false
            switch action {
            case NotificationDelegate.undoChangeAction:
                // Steht der Termin inzwischen anders da (selbst geändert), bleibt er so: Mitteilung, Antippen zeigt ihn
                // (der Knopf öffnet Erinna nicht)
                if let record {
                    if Store.shared.undoChange(record) {
                        changed = true
                        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [response.notification.request.identifier])
                    } else {
                        await ReminderScheduler.undoFailed(record)
                    }
                }
            case NotificationDelegate.stopListeningAction:
                NotificationCenter.default.post(name: .erinnaStopListening, object: nil)
            case NotificationDelegate.boughtAction:
                for s in idList {
                    if let id = UUID(uuidString: s), Store.shared.db.items.contains(where: { $0.id == id }) {
                        Store.shared.setStatus(id, .done)
                        changed = true
                    }
                }
            case NotificationDelegate.notNowAction:
                break
            default:
                if let idText, let id = UUID(uuidString: idText), Store.shared.db.items.contains(where: { $0.id == id }) {
                    switch action {
                    case NotificationDelegate.doneAction: Store.shared.setStatus(id, .done); changed = true
                    case NotificationDelegate.wrongAction: Store.shared.setStatus(id, .dismissed); changed = true
                    case NotificationDelegate.snoozeAction: Store.shared.snooze(id); changed = true
                    case NotificationDelegate.laterAction: await ReminderScheduler.remindAgain(content, itemId: idText)
                    default: AppRouter.shared.openItem = id
                    }
                } else if category == NotifyCategory.listening, action == UNNotificationDefaultActionIdentifier {
                    AppRouter.shared.openListening = true
                } else if category == NotifyCategory.change, action == UNNotificationDefaultActionIdentifier, let record {
                    // der Termin mit der neuen Zeit (bei einer nur dieses Mal verschobenen Serie der Einzeltermin)
                    let id = Store.shared.db.items.contains { $0.id == record.shownId } ? record.shownId : record.itemId
                    if Store.shared.db.items.contains(where: { $0.id == id }) { AppRouter.shared.openItem = id }
                } else if action == UNNotificationDefaultActionIdentifier, let first = idList.first, let id = UUID(uuidString: first) {
                    AppRouter.shared.openItem = id
                } else if action == UNNotificationDefaultActionIdentifier, content.userInfo["openInbox"] as? Bool == true {
                    AppRouter.shared.openInbox = true
                }
            }
            // Knopf in der Mitteilung: Dafür läuft Erinna oft nur kurz im Hintergrund. Gleich neu planen und den Kalender
            // anpassen, bevor iOS sie wieder anhält (das verzögerte Neuplanen nach save() käme sonst erst beim nächsten
            // Öffnen): Erinnerungen und Kalendereintrag zu Erledigtem oder „Falsch erkannt“ wären sonst noch da.
            if changed { await Store.shared.applyCalendarAndReminders() }
            completionHandler()
        }
    }
}

/// Öffnet einen Eintrag (oder das Zuhören), wenn man auf eine Mitteilung tippt
@MainActor
final class AppRouter: ObservableObject {
    static let shared = AppRouter()
    @Published var openItem: UUID?
    @Published var openListening = false
    /// „Bitte prüfen“ angetippt: den Eingang zeigen
    @Published var openInbox = false
}

// MARK: - Wann Erinna zuletzt nach Neuem gesucht hat

enum CheckStatus {
    private static let key = "erinna.lastCheck"
    static func mark() { UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: key) }
    static var last: Date? {
        let v = UserDefaults.standard.double(forKey: key)
        return v > 0 ? Date(timeIntervalSince1970: v) : nil
    }
}
