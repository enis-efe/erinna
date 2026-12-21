import AppIntents
import UIKit
import UniformTypeIdentifiers

/// "Hey Siri, Erinna merken" und die Aktion "An Erinna senden" in der Kurzbefehle-App.
/// Mit einem Kurzbefehl "Im Share-Sheet anzeigen" kann man Text aus jeder App an Erinna teilen.
struct RememberIntent: AppIntent {
    static var title: LocalizedStringResource = "An Erinna senden"
    static var description = IntentDescription("Erinna liest den Text und trägt Aufgaben, Termine und Ziele ein.")
    static var openAppWhenRun = false

    @Parameter(title: "Text", requestValueDialog: "Was soll ich mir merken?")
    var text: String

    @Parameter(title: "Quelle", default: "Siri")
    var source: String

    init() {}
    init(text: String, source: String = "Siri") {
        self.text = text
        self.source = source
    }

    static var parameterSummary: some ParameterSummary {
        Summary("\(\.$text) an Erinna senden")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let out = await Store.shared.ingestOutcome(text: text, source: source)
        if !out.created.isEmpty { await Store.shared.applyCalendarAndReminders() }
        return .result(dialog: "\(summary(out))")
    }
}

/// Foto oder PDF an Erinna (z. B. aus dem Teilen-Menü über einen Kurzbefehl)
struct RememberFileIntent: AppIntent {
    static var title: LocalizedStringResource = "Datei an Erinna senden"
    static var description = IntentDescription("Erinna liest ein Foto, einen Screenshot oder ein PDF und trägt erkannte Termine ein.")
    static var openAppWhenRun = false

    @Parameter(title: "Datei", supportedTypeIdentifiers: ["public.image", "com.adobe.pdf"])
    var file: IntentFile

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let isPDF = file.type?.conforms(to: .pdf) == true || file.filename.lowercased().hasSuffix(".pdf")
        var data = file.data
        var type = isPDF ? "application/pdf" : "image/jpeg"
        if !isPDF, let img = UIImage(data: data) {
            data = img.downscaled(maxSide: 2000).jpegData(compressionQuality: 0.8) ?? data
        } else if !isPDF {
            type = "image/png"
        }
        let out = await Store.shared.ingestOutcome(text: "", source: isPDF ? "PDF" : "Foto",
                                                   attachments: [Attachment(data: data, mediaType: type, filename: file.filename)], label: file.filename)
        if !out.created.isEmpty { await Store.shared.applyCalendarAndReminders() }
        return .result(dialog: "\(summary(out))")
    }
}

@MainActor
private func summary(_ out: Store.Outcome) -> String {
    let items = out.created
    // Verschiebungen und Absagen zuerst, das ist meist der Grund der Nachricht. Siri liest vor: ohne Emoji und „·“
    let changes = out.spokenLines.prefix(2).joined(separator: " ")
    if items.isEmpty { return changes.isEmpty ? "Ich habe darin nichts zum Erinnern gefunden." : changes }
    let list = items.prefix(3).map { i in
        i.title + (i.date.map { " (\(Day.human($0)))" } ?? "")
    }.joined(separator: ", ")
    let saved = items.count == 1 ? "Gemerkt: \(list)." : "Gemerkt: \(list)\(items.count > 3 ? " und mehr" : "")."
    return changes.isEmpty ? saved : changes + " " + saved
}

struct ErinnaShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: RememberIntent(),
            phrases: [
                "\(.applicationName) merken",
                "Merk dir was mit \(.applicationName)",
                "Sag \(.applicationName) Bescheid",
                "Remember with \(.applicationName)",
            ],
            shortTitle: "Merken",
            systemImageName: "text.badge.plus"
        )
        AppShortcut(
            intent: StartListeningIntent(),
            phrases: [
                "\(.applicationName) hör zu",
                "Lass \(.applicationName) zuhören",
                "Start listening with \(.applicationName)",
            ],
            shortTitle: "Zuhören",
            systemImageName: "ear"
        )
        AppShortcut(
            intent: StopListeningIntent(),
            phrases: [
                "\(.applicationName) hör auf",
                "Stop listening with \(.applicationName)",
            ],
            shortTitle: "Zuhören beenden",
            systemImageName: "mic.slash"
        )
    }
}
