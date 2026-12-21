import SwiftUI

// MARK: - Grundtypen

enum ItemType: String, Codable, CaseIterable {
    case task, event, goal
}

enum ItemStatus: String, Codable {
    case open, done, dismissed
}

enum Category: String, Codable, CaseIterable, Identifiable {
    case termin, aufgabe, ziel, zahlung, paket, reise, geburtstag, frist, vertrag, gesundheit, uni, einkauf
    var id: String { rawValue }

    var label: String {
        switch self {
        case .termin: "Termin"
        case .aufgabe: "Aufgabe"
        case .ziel: "Ziel"
        case .zahlung: "Zahlung"
        case .paket: "Paket"
        case .reise: "Reise"
        case .geburtstag: "Geburtstag"
        case .frist: "Frist"
        case .vertrag: "Vertrag"
        case .gesundheit: "Gesundheit"
        case .uni: "Uni"
        case .einkauf: "Einkaufen"
        }
    }

    var emoji: String {
        switch self {
        case .termin: "📅"
        case .aufgabe: "✅"
        case .ziel: "🎯"
        case .zahlung: "💶"
        case .paket: "📦"
        case .reise: "✈️"
        case .geburtstag: "🎂"
        case .frist: "⏰"
        case .vertrag: "📄"
        case .gesundheit: "🩺"
        case .uni: "🎓"
        case .einkauf: "🛒"
        }
    }

    var color: Color {
        switch self {
        case .termin: .blue
        case .aufgabe: .green
        case .ziel: .purple
        case .zahlung: .orange
        case .paket: .brown
        case .reise: .cyan
        case .geburtstag: .pink
        case .frist: .red
        case .vertrag: .indigo
        case .gesundheit: .teal
        case .uni: .mint
        case .einkauf: .yellow
        }
    }

    /// An wie vielen Tagen vorher erinnert wird (wie im Server-Prototyp).
    var reminderPlan: [Int] {
        switch self {
        case .termin, .gesundheit, .reise: [7, 2, 1, 0]
        case .uni: [14, 7, 3, 2, 1, 0]
        case .geburtstag: [7, 1, 0]
        case .paket, .einkauf: [1, 0]
        case .zahlung: [14, 7]
        case .frist: [30, 14, 7]
        case .vertrag: [60, 30, 14, 7]
        case .aufgabe, .ziel: [14, 7]
        }
    }

    var planText: String {
        switch self {
        case .aufgabe: "jeden Tag, bis erledigt"
        case .ziel: "jeden Tag mit Countdown"
        case .zahlung, .frist, .vertrag:
            reminderPlan.map(String.init).joined(separator: ", ") + " Tage vorher, dann täglich"
        default:
            reminderPlan.filter { $0 > 0 }.map(String.init).joined(separator: ", ") + " Tage vorher und am Tag"
        }
    }
}

enum Source: String, CaseIterable, Identifiable {
    case whatsapp = "WhatsApp", telegram = "Telegram", sms = "SMS", notizen = "Notizen", mail = "E-Mail",
         siri = "Siri", foto = "Foto", pdf = "PDF", kalender = "Kalender", kontakte = "Kontakte", manuell = "Manuell"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .whatsapp, .telegram, .sms: "bubble.left.and.bubble.right.fill"
        case .notizen: "note.text"
        case .mail: "envelope.fill"
        case .siri: "waveform"
        case .foto: "photo.fill"
        case .pdf: "doc.richtext.fill"
        case .kalender: "calendar"
        case .kontakte: "person.crop.circle.fill"
        case .manuell: "square.and.pencil"
        }
    }
    static func symbol(for name: String) -> String {
        switch name {
        case "WhatsApp", "iMessage", "Telegram", "SMS": return "bubble.left.and.bubble.right.fill"
        case "E-Mail", "Mail": return "envelope.fill"
        case "Amazon": return "shippingbox.fill"
        case "Notizen", "Obsidian": return "note.text"
        case "Screenshot", "Foto": return "camera.viewfinder"
        default: return Source(rawValue: name)?.symbol ?? "tray.fill"
        }
    }
    /// Quellen, die man beim Einfügen auswählen kann
    static let pickable: [Source] = [.whatsapp, .telegram, .sms, .notizen, .mail, .manuell]
}

// MARK: - Gespeicherte Daten

struct Item: Codable, Identifiable, Hashable {
    var id = UUID()
    var uid: String?
    var type: ItemType
    var category: Category
    var title: String
    var details: String = ""
    var date: String?          // YYYY-MM-DD
    var time: String?          // HH:MM
    var endTime: String?
    var dateKind: String = "none"   // exact | deadline | none
    var recurrence: String = "none" // none | yearly | monthly | weekly
    var priority: String = "normal"
    var goalAmount: Double?
    var savedAmount: Double?
    var confidence: Double = 1
    var quote: String = ""
    var source: String
    var sources: [String] = []
    var sender: String = ""
    var messageId: UUID?
    var status: ItemStatus = .open
    var snoozedUntil: String?
    var mentions: Int = 1
    var calendarEventId: String?
    /// Erinnerungen nur für diesen Eintrag: nil = wie in den Einstellungen, "eigene" = Werte unten, "aus" = gar nicht
    var remindMode: String?
    var remindDaysBefore: Int?
    var remindHours: [Double]?
    var createdAt = Date()
    var updatedAt = Date()
}

struct InboxMessage: Codable, Identifiable, Hashable {
    var id = UUID()
    var source: String
    var sender: String
    var text: String
    var hasAttachment = false
    var receivedAt = Date()
    var itemIds: [UUID] = []
    var extractor: String = ""
    /// Hinweise zur Nachricht: eine Absage ohne passenden Termin, oder nicht sicher, welcher Termin gemeint ist.
    /// Optional, damit ältere gespeicherte Nachrichten (ohne dieses Feld) weiter gelesen werden.
    var notes: [String]?
}

struct Settings: Codable {
    var name: String = ""
    var briefingHour: Int = 8
    var briefingMinute: Int = 0
    var calendarSync: Bool = false
    var showDeviceCalendar: Bool = true
    var model: String = "claude-opus-5-5"
    var seeded: Bool = false
    var customApps: [String] = []
    var disabledSources: [String] = []
    var scanScreenshots: Bool = false
    var screenshotsSince: Date?

    // Erinnerungen, wie der Nutzer sie will. Die Standardwerte sind die bisherige Regel.
    var reminderPreset: String = "normal"   // wenig | normal | viel | eigene
    var daysBefore: Int = 3                 // erste Erinnerung so viele Tage vorher (0 = erst am Tag)
    var reminderEvery: Int = 1              // 1 = jeden Tag, 2 = jeden 2. Tag, 0 = nur einmal und am Vortag
    var eveningBefore: Bool = false         // am Vorabend nochmal
    var eveningHour: Int = 19
    var eveningMinute: Int = 0
    var sameDayHours: [Double] = [5]        // am Tag selbst so viele Stunden vorher (wenn eine Uhrzeit bekannt ist)
    var deadlineWeekBefore: Bool = true     // Fristen, Zahlungen, Verträge zusätzlich 1 Woche vorher
    var quietStart: Int = 22                // ab dann keine Erinnerungen mehr …
    var quietEnd: Int = 7                   // … bis dann
    var spacingMinutes: Int = 20            // Abstand zwischen zwei Erinnerungen
    var groupMode: String = "art"           // art | tag | einzeln
    var giftReminders: Bool = true          // Geschenk-Erinnerung 1 Woche vor wichtigen Geburtstagen

    init() {}

    // Fehlende Felder (ältere App-Version) mit Standardwerten auffüllen, damit nichts verloren geht
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Settings.defaults
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? d.name
        briefingHour = try c.decodeIfPresent(Int.self, forKey: .briefingHour) ?? d.briefingHour
        briefingMinute = try c.decodeIfPresent(Int.self, forKey: .briefingMinute) ?? d.briefingMinute
        calendarSync = try c.decodeIfPresent(Bool.self, forKey: .calendarSync) ?? d.calendarSync
        showDeviceCalendar = try c.decodeIfPresent(Bool.self, forKey: .showDeviceCalendar) ?? d.showDeviceCalendar
        model = try c.decodeIfPresent(String.self, forKey: .model) ?? d.model
        seeded = try c.decodeIfPresent(Bool.self, forKey: .seeded) ?? d.seeded
        customApps = try c.decodeIfPresent([String].self, forKey: .customApps) ?? []
        disabledSources = try c.decodeIfPresent([String].self, forKey: .disabledSources) ?? []
        scanScreenshots = try c.decodeIfPresent(Bool.self, forKey: .scanScreenshots) ?? false
        screenshotsSince = try c.decodeIfPresent(Date.self, forKey: .screenshotsSince)
        reminderPreset = try c.decodeIfPresent(String.self, forKey: .reminderPreset) ?? d.reminderPreset
        daysBefore = try c.decodeIfPresent(Int.self, forKey: .daysBefore) ?? d.daysBefore
        reminderEvery = try c.decodeIfPresent(Int.self, forKey: .reminderEvery) ?? d.reminderEvery
        eveningBefore = try c.decodeIfPresent(Bool.self, forKey: .eveningBefore) ?? d.eveningBefore
        eveningHour = try c.decodeIfPresent(Int.self, forKey: .eveningHour) ?? d.eveningHour
        eveningMinute = try c.decodeIfPresent(Int.self, forKey: .eveningMinute) ?? d.eveningMinute
        sameDayHours = try c.decodeIfPresent([Double].self, forKey: .sameDayHours) ?? d.sameDayHours
        deadlineWeekBefore = try c.decodeIfPresent(Bool.self, forKey: .deadlineWeekBefore) ?? d.deadlineWeekBefore
        quietStart = try c.decodeIfPresent(Int.self, forKey: .quietStart) ?? d.quietStart
        quietEnd = try c.decodeIfPresent(Int.self, forKey: .quietEnd) ?? d.quietEnd
        spacingMinutes = try c.decodeIfPresent(Int.self, forKey: .spacingMinutes) ?? d.spacingMinutes
        groupMode = try c.decodeIfPresent(String.self, forKey: .groupMode) ?? d.groupMode
        giftReminders = try c.decodeIfPresent(Bool.self, forKey: .giftReminders) ?? d.giftReminders
    }

    /// Vorlagen für die Erinnerungen: wenig, normal (Standard), viel
    mutating func applyReminderPreset(_ preset: String) {
        reminderPreset = preset
        switch preset {
        case "wenig":
            daysBefore = 1; reminderEvery = 0; eveningBefore = false; sameDayHours = [2]; deadlineWeekBefore = false
        case "viel":
            daysBefore = 7; reminderEvery = 1; eveningBefore = true; sameDayHours = [5, 1]; deadlineWeekBefore = true
        case "normal":
            daysBefore = 3; reminderEvery = 1; eveningBefore = false; sameDayHours = [5]; deadlineWeekBefore = true
        default:
            break
        }
    }

    static let defaults = Settings()
}

struct Database: Codable {
    var items: [Item] = []
    var messages: [InboxMessage] = []
    var settings = Settings()

    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = try c.decodeIfPresent([Item].self, forKey: .items) ?? []
        messages = try c.decodeIfPresent([InboxMessage].self, forKey: .messages) ?? []
        settings = try c.decodeIfPresent(Settings.self, forKey: .settings) ?? Settings()
    }
}

/// Ein erkannter Eintrag, wie ihn Claude oder die Regel-Erkennung liefern (snake_case wie im Server).
struct Found: Codable {
    var type: ItemType
    var category: Category?
    var title: String
    var details: String?
    var date: String?
    var time: String?
    var end_time: String?
    var date_kind: String?
    var recurrence: String?
    var priority: String?
    var goal_amount_eur: Double?
    var confidence: Double?
    var quote: String?
    var uid: String?
    /// "änderung" (verschoben) | "absage" (fällt aus) | nil (neu), siehe ChangeMatcher
    var action: String?
    /// Welcher vorhandene Termin gemeint ist: Kennung aus der Liste („E2“) oder Stichwort („Training“)
    var ref: String?
    /// Bei einer Verschiebung: der bisherige Tag des gemeinten Termins (bei Serien das betroffene Mal), wenn bekannt
    var old_date: String?
}

/// Eine Datei (Foto, PDF), die zur Erkennung mitgeschickt wird.
struct Attachment {
    var data: Data
    var mediaType: String  // image/jpeg, image/png, application/pdf
    var filename: String = ""
}
