import Foundation


// Gemeinsame Bausteine für alle Mitteilungen von Erinna (Erinnerungen, Einkaufen, Zuhören, Neu eingetragen).
// Hier stehen nur Namen, damit alle Teile der App dieselben Gruppen und Knöpfe benutzen.

/// In welchem Stapel eine Mitteilung in der Mitteilungszentrale landet (threadIdentifier).
enum NotifyGroup: String, CaseIterable {
    case termine, aufgaben, fristen, einkauf, neu, ziele, zuhoeren, info

    var threadId: String { "erinna-\(rawValue)" }

    var label: String {
        switch self {
        case .termine: "Termine"
        case .aufgaben: "Aufgaben"
        case .fristen: "Fristen & Zahlungen"
        case .einkauf: "Einkaufen unterwegs"
        case .neu: "Neu eingetragen"
        case .ziele: "Ziele"
        case .zuhoeren: "Zuhören"
        case .info: "Hinweise"
        }
    }
}

/// Mitteilungs-Kategorien (Knöpfe). Registriert werden alle zusammen in `NotificationDelegate.setup()`.
enum NotifyCategory {
    static let item = "ERINNA_ITEM"          // Erledigt · Später
    static let newItem = "ERINNA_NEW"        // Erledigt · Morgen nochmal · Falsch erkannt („Neu eingetragen“)
    static let shopping = "ERINNA_SHOP"      // Gekauft · Nicht jetzt   (userInfo["itemIds"]: [String])
    static let listening = "ERINNA_LISTEN"   // Zuhören beenden
    static let change = "ERINNA_CHANGE"      // Rückgängig („Verschoben: …“, „Fällt aus: …“; userInfo siehe ChangeMatcher.Record)
}

extension Notification.Name {
    /// „Zuhören beenden“ aus einer Mitteilung oder einem Kurzbefehl
    static let erinnaStopListening = Notification.Name("erinna.stopListening")
}
