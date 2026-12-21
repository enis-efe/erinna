import SwiftUI
import EventKit
import Photos

// „Apps verbinden“: jede Quelle über den Weg, den Apple auf dem iPhone wirklich erlaubt. Kein Mac nötig.
// Oben, was von selbst läuft (Kalender, Screenshots, Geburtstage, E-Mail, Telegram), darunter die Handgriffe für
// WhatsApp & Co. Die Kurzbefehle-Automationen sind nur noch ein Extra unter „Für Profis“.

/// Eine Schritt-für-Schritt-Anleitung zum Einrichten einer Quelle
struct SetupGuide: Hashable {
    var title: String
    var intro: String
    var steps: [String]
    var opensShortcuts = true
    var note: String?
}

/// Eine App bzw. Quelle, aus der Erinna Termine, Zusagen, Aufgaben und Infos holt
struct AppSource: Identifiable, Hashable {
    enum Kind { case automatic, setup, chat }
    var id: String
    var emoji: String
    var kind: Kind
    var hint: String
    var guide: SetupGuide?

    // Diese Quellen laufen von selbst, sobald sie erlaubt sind
    static let automatic: [AppSource] = [
        AppSource(id: "Kalender", emoji: "📅", kind: .automatic, hint: "Jeder erkannte Termin kommt in deinen Kalender, deine anderen Termine erscheinen in Erinna"),
        AppSource(id: "Screenshots", emoji: "📸", kind: .automatic, hint: "Jeder neue Screenshot wird gelesen: Chats, Briefe, Tickets"),
        AppSource(id: "Geburtstage", emoji: "🎂", kind: .automatic, hint: "Aus deinen Kontakten, jedes Jahr"),
    ]

    // Einmal in der Kurzbefehle-App einrichten, danach automatisch
    static let setup: [AppSource] = [
        AppSource(id: "Nachrichten", emoji: "💭", kind: .setup, hint: "iMessage und SMS, sobald sie ankommen", guide: .messages),
        AppSource(id: "E-Mail", emoji: "✉️", kind: .setup, hint: "Gmail, iCloud, GMX, Outlook: Rechnungen, Buchungen, Pakete", guide: .mail),
        AppSource(id: "Automatik", emoji: "🔄", kind: .setup, hint: "Nach jedem Chat sofort nach Neuem suchen", guide: .afterChat),
        AppSource(id: "Doppeltipp", emoji: "👆", kind: .setup, hint: "Zweimal hinten aufs iPhone tippen = merken", guide: .backTap),
    ]

    // Chat-Apps, in die Apple keine App schauen lässt
    static let chats: [AppSource] = [
        AppSource(id: "WhatsApp", emoji: "💬", kind: .chat, hint: "Screenshot, Teilen → Erinna oder ganzen Chat exportieren", guide: .whatsapp),
        AppSource(id: "Instagram", emoji: "📷", kind: .chat, hint: "Screenshot oder Teilen → Erinna", guide: .screenOnly("Instagram")),
        AppSource(id: "Snapchat", emoji: "👻", kind: .chat, hint: "Screenshot oder Teilen → Erinna", guide: .screenOnly("Snapchat")),
    ]
}

extension SetupGuide {
    static let messages = SetupGuide(
        title: "Nachrichten",
        intro: "Erinna liest neue iMessages und SMS automatisch mit, sobald sie ankommen, auch wenn Erinna geschlossen ist. Das richtest du einmal ein, es dauert etwa eine Minute.",
        steps: [
            "Öffne die App **Kurzbefehle** und tippe unten auf **Automation**.",
            "Tippe auf **+** und wähle **Nachricht**.",
            "Bei **Absender** wählst du die Leute, deren Nachrichten Erinna lesen soll, z. B. Mama, Papa, Chef. Für fast alle Nachrichten: Absender leer lassen und bei **Nachricht enthält** den Buchstaben **e** eintragen.",
            "Wähle **Sofort ausführen** und schalte **Bei Ausführung benachrichtigen** aus. Tippe auf **Weiter**.",
            "Tippe auf **Neuer leerer Kurzbefehl** und füge die Aktion **Automatisch an Erinna** hinzu (suche nach „Erinna“).",
            "Tippe im Feld **Text** auf **Kurzbefehleingabe**. Bei **Quelle** steht schon **Nachrichten**. Fertig.",
        ],
        note: "Erinna meldet sich nur, wenn sie wirklich etwas einträgt. Mit einem Claude-Schlüssel (Einstellungen) versteht sie auch Zusagen wie „Ja, mach ich“.")

    static let mail = SetupGuide(
        title: "E-Mail",
        intro: "Am einfachsten verbindest du dein Postfach direkt unter „E-Mail (automatisch)“. Diese Automation brauchst du nur für Postfächer, die dort noch nicht gehen (z. B. Outlook): Neue Mails in der iPhone-App Mail liest Erinna dann automatisch.",
        steps: [
            "Dein Postfach muss in der App **Mail** eingerichtet sein (Einstellungen → Apps → Mail → Mail-Accounts).",
            "Öffne **Kurzbefehle** → **Automation** → **+** → **E-Mail**.",
            "Tippe auf **Konto** und wähle dein Postfach. Dann gilt es für alle neuen Mails.",
            "**Sofort ausführen** wählen, **Bei Ausführung benachrichtigen** aus, **Weiter**.",
            "**Neuer leerer Kurzbefehl** → Aktion **Automatisch an Erinna**.",
            "Im Feld **Text** auf **Kurzbefehleingabe** tippen und bei **Quelle** **E-Mail** eintragen.",
        ])

    static let notes = SetupGuide(
        title: "Notizen",
        intro: "Erinna liest deine Notizen jedes Mal, wenn du die Notizen-App verlässt. Sie schaut nur auf neue Zeilen, Altes wird nicht doppelt eingetragen.",
        steps: [
            "Öffne **Kurzbefehle** → **Automation** → **+** → **App**.",
            "Wähle die App **Notizen**, schalte **Wird geschlossen** an und **Wird geöffnet** aus.",
            "**Sofort ausführen** → **Weiter** → **Neuer leerer Kurzbefehl**.",
            "Füge die Aktion **Notizen suchen** hinzu und dann einen Filter: **Änderungsdatum** ist **heute**.",
            "Füge danach **Automatisch an Erinna** hinzu: **Text** = **Notizen**, **Quelle** = **Notizen**.",
        ])

    static let afterChat = SetupGuide(
        title: "Nach jedem Chat",
        intro: "Sobald du WhatsApp, Instagram, Snapchat oder Telegram verlässt, sucht Erinna sofort nach Neuem, z. B. dem Screenshot, den du gerade gemacht hast, und trägt alles ein.",
        steps: [
            "Öffne **Kurzbefehle** → **Automation** → **+** → **App**.",
            "Wähle **WhatsApp**, **Instagram**, **Snapchat** und **Telegram** (mehrere gehen) und schalte **Wird geschlossen** an.",
            "**Sofort ausführen** → **Weiter** → **Neuer leerer Kurzbefehl**.",
            "Füge die Aktion **Erinna: Neues suchen** hinzu. Fertig.",
        ],
        note: "Zusätzlich weckt iOS Erinna regelmäßig im Hintergrund (Erinna bittet um etwa jede Stunde). Wann genau, entscheidet iOS.")

    static let backTap = SetupGuide(
        title: "Doppeltipp",
        intro: "Steht in einem Chat eine Verabredung oder Bitte, tippst du zweimal hinten aufs iPhone. Das klappt in jeder App: WhatsApp, Instagram, Snapchat, TikTok, Mails.",
        steps: [
            "Öffne **Einstellungen** → **Bedienungshilfen** → **Tippen** → **Auf Rückseite tippen**.",
            "Wähle **Doppeltippen** → **Bildschirmfoto**.",
            "Fertig. Erinna liest jedes neue Bildschirmfoto automatisch (der Schalter **Screenshots** muss an sein).",
        ],
        opensShortcuts: false,
        note: "Sofort-Variante ohne Foto in der Mediathek: In Kurzbefehle einen Kurzbefehl aus **Bildschirmfoto** und **Datei an Erinna senden** bauen und ihn beim Doppeltippen auswählen. Dann meldet sich Erinna direkt mit dem Ergebnis.")

    static let whatsapp = SetupGuide(
        title: "WhatsApp",
        intro: "Apple lässt keine App in WhatsApp mitlesen. Mit einem dieser Handgriffe landet trotzdem alles bei Erinna:",
        steps: [
            "**Screenshot machen.** Steht im Chat ein Termin oder eine Bitte, mach einfach einen Screenshot. Erinna liest ihn von selbst und trägt alles ein.",
            "**Teilen → Erinna.** Nachricht lange drücken → **Weiterleiten** → Teilen-Symbol unten rechts → **Erinna**. Geht auch mit mehreren Nachrichten.",
            "**Ganzen Chat übernehmen.** Chat öffnen → oben auf den Namen → **Chat exportieren** → **Ohne Medien** → **Erinna**. Erinna findet auch alte Zusagen. Beim nächsten Mal liest sie nur das Neue.",
        ],
        opensShortcuts: false,
        note: "Tipp: Zweimal hinten aufs iPhone tippen kann einen Screenshot machen: Einstellungen → Bedienungshilfen → Tippen → Auf Rückseite tippen → Doppeltippen → Bildschirmfoto. Auf Android liest Erinna WhatsApp später ganz von selbst über die Mitteilungen mit.")

    static func screenOnly(_ app: String) -> SetupGuide {
        SetupGuide(
            title: app,
            intro: "In \(app) lässt Apple keine App mitlesen. Mit einem Handgriff klappt es trotzdem:",
            steps: [
                "**Screenshot machen.** Steht im Chat eine Verabredung, Bitte oder Zusage: einfach einen Screenshot machen. Erinna liest ihn von selbst und trägt alles ein.",
                "**Teilen → Erinna**, wenn \(app) das Teilen anbietet.",
            ],
            opensShortcuts: false,
            note: "Tipp: Zweimal hinten aufs iPhone tippen kann einen Screenshot machen: Einstellungen → Bedienungshilfen → Tippen → Auf Rückseite tippen → Doppeltippen → Bildschirmfoto.")
    }

    static let telegram = SetupGuide(
        title: "Telegram",
        intro: "Telegram erlaubt eine offizielle Anmeldung. Damit liest Erinna neue Nachrichten bald ganz von selbst.",
        steps: [
            "Kommt im nächsten Schritt: In Erinna mit deiner Telegram-Nummer anmelden, fertig.",
            "Bis dahin: Doppeltipp oder Screenshot im Chat.",
        ],
        opensShortcuts: false)

    static func custom(_ app: String) -> SetupGuide { screenOnly(app) }
}

struct SourcesView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var showAddApp = false
    @State private var newApp = ""
    @State private var info: String?
    @State private var tick = 0
    @State private var showPro = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(AppSource.automatic) { src in automaticRow(src) }
                } header: {
                    Text("Läuft von selbst")
                } footer: {
                    Text("Einmal an, dann sucht Erinna im Hintergrund regelmäßig nach Neuem und bei jedem Öffnen.")
                }

                MailAccountsSection()

                NotesAutoSection()

                MessagesAutoSection()

                Section {
                    NavigationLink { TelegramView() } label: { TelegramRow() }
                } header: {
                    Text("Telegram (automatisch)")
                } footer: {
                    Text("Einmal mit deiner Nummer anmelden, dann liest Erinna neue Telegram-Nachrichten von selbst. Nur lesen, nichts wird gesendet oder als gelesen markiert.")
                }

                Section {
                    ForEach(AppSource.chats) { src in guideRow(src) }
                    ForEach(store.db.settings.customApps, id: \.self) { name in
                        guideRow(AppSource(id: name, emoji: "➕", kind: .chat, hint: "Screenshot oder Teilen → Erinna", guide: .custom(name)))
                            .swipeActions {
                                Button(role: .destructive) {
                                    store.db.settings.customApps.removeAll { $0 == name }
                                    store.save()
                                } label: { Label("Entfernen", systemImage: "trash") }
                            }
                    }
                    Button { showAddApp = true } label: {
                        Label("App hinzufügen", systemImage: "plus.circle.fill").font(.body.weight(.semibold))
                    }
                } header: {
                    Text("WhatsApp, Instagram, Snapchat & Co.")
                } footer: {
                    Text(MessagesAuto.hasNotificationTrigger
                         ? "In diese Apps lässt Apple keine iPhone-App hineinschauen. Ab iOS 27 geht es trotzdem automatisch: unter „Nachrichten (automatisch)“ dieselbe Automation für WhatsApp & Co. einrichten. Sonst: Screenshot machen (liest Erinna von selbst), Teilen → Erinna oder den Chat exportieren."
                         : "In diese Apps lässt Apple keine iPhone-App hineinschauen. Darum gibt es drei Handgriffe: Screenshot machen (liest Erinna von selbst), Teilen → Erinna oder den Chat exportieren.")
                }

                Section {
                    DisclosureGroup(isExpanded: $showPro) {
                        ForEach(AppSource.setup) { src in guideRow(src) }
                    } label: {
                        Label("Für Profis: Kurzbefehle", systemImage: "wand.and.stars")
                    }
                } footer: {
                    Text("Nicht nötig. Nur falls du zusätzlich iMessage/SMS oder die Mail-App über Automationen in der Kurzbefehle-App lesen lassen willst.")
                }
            }
            .id(tick)
            .navigationTitle("Apps verbinden")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: SetupGuide.self) { GuideView(guide: $0) }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } }
            }
            .alert("App hinzufügen", isPresented: $showAddApp) {
                TextField("Name, z. B. TikTok", text: $newApp)
                Button("Hinzufügen") {
                    let n = newApp.trimmingCharacters(in: .whitespaces)
                    if !n.isEmpty && !store.db.settings.customApps.contains(n) {
                        store.db.settings.customApps.append(n)
                        store.save()
                        info = "\(n) ist dabei. Mach im Chat einfach einen Screenshot oder teile die Nachricht an Erinna, dann trägt sie alles ein."
                    }
                    newApp = ""
                }
                Button("Abbrechen", role: .cancel) { newApp = "" }
            }
            .alert(info ?? "", isPresented: Binding(get: { info != nil }, set: { if !$0 { info = nil } })) {
                Button("OK", role: .cancel) {}
            }
            .refreshable { tick += 1 }
        }
    }

    // MARK: Zeilen

    private func icon(_ emoji: String) -> some View {
        Text(emoji).font(.title3).frame(width: 34)
    }

    @ViewBuilder
    private func automaticRow(_ src: AppSource) -> some View {
        HStack(spacing: 12) {
            icon(src.emoji)
            VStack(alignment: .leading, spacing: 2) {
                Text(src.id).font(.body.weight(.medium))
                Text(src.hint).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer()
            Toggle("", isOn: Binding { isOn(src) } set: { toggle(src, $0) }).labelsHidden()
        }
    }

    @ViewBuilder
    private func guideRow(_ src: AppSource) -> some View {
        if let g = src.guide {
            NavigationLink(value: g) {
                HStack(spacing: 12) {
                    icon(src.emoji)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(src.id).font(.body.weight(.medium))
                        Text(src.hint).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                        if src.kind == .setup {
                            if let last = SourceActivity.last(src.id) {
                                Text("✓ aktiv · zuletzt \(last.formatted(.relative(presentation: .named)))")
                                    .font(.caption.weight(.semibold)).foregroundStyle(.green)
                            } else if src.id != "Doppeltipp" {
                                Text("Optional").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
    }

    private func isOn(_ src: AppSource) -> Bool {
        switch src.id {
        case "Kalender": store.db.settings.calendarSync && CalendarSync.authorized
        case "Screenshots": store.db.settings.scanScreenshots
        default: !store.db.settings.disabledSources.contains(src.id)
        }
    }

    private func toggle(_ src: AppSource, _ on: Bool) {
        if on { store.db.settings.disabledSources.removeAll { $0 == src.id } }
        else if !store.db.settings.disabledSources.contains(src.id) { store.db.settings.disabledSources.append(src.id) }
        switch src.id {
        case "Screenshots":
            Task { @MainActor in
                if on {
                    let s = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
                    let ok = s == .authorized || s == .limited
                    store.db.settings.scanScreenshots = ok
                    if ok && store.db.settings.screenshotsSince == nil {
                        store.db.settings.screenshotsSince = Date().addingTimeInterval(-3 * 86400)
                    }
                    if !ok { info = "Ohne Zugriff auf Fotos kann Erinna keine Screenshots lesen. Du kannst ihn in den iPhone-Einstellungen → Erinna → Fotos erlauben." }
                    if s == .limited { info = "Erinna sieht nur ausgewählte Fotos. Damit neue Screenshots gelesen werden: iPhone-Einstellungen → Erinna → Fotos → Vollen Zugriff." }
                } else {
                    store.db.settings.scanScreenshots = false
                }
                store.save()
                if on { await store.scanScreenshots() }
            }
        case "Kalender":
            Task { @MainActor in
                let ok = await store.setCalendar(on)
                if on && !ok { info = "Ohne Zugriff auf den Kalender geht das nicht. Du kannst ihn in den iPhone-Einstellungen → Erinna → Kalender erlauben." }
                tick += 1
            }
        case "Geburtstage":
            store.save()
            if on { Task { @MainActor in info = await store.importBirthdays() } }
        default:
            store.save()
        }
    }
}

struct GuideView: View {
    let guide: SetupGuide
    @Environment(\.openURL) private var openURL

    var body: some View {
        List {
            Section { Text(guide.intro) }
            Section("So geht’s") {
                ForEach(Array(guide.steps.enumerated()), id: \.offset) { i, step in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text("\(i + 1)")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(width: 24, height: 24)
                            .background(Color.brand, in: Circle())
                        Text(LocalizedStringKey(step))
                    }
                    .padding(.vertical, 2)
                }
            }
            if guide.opensShortcuts {
                Section {
                    Button {
                        if let u = URL(string: "shortcuts://") { openURL(u) }
                    } label: {
                        Label("Kurzbefehle-App öffnen", systemImage: "arrow.up.forward.app")
                    }
                }
            }
            if let note = guide.note {
                Section { Text(LocalizedStringKey(note)).font(.footnote).foregroundStyle(.secondary) }
            }
        }
        .navigationTitle(guide.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Screenshots automatisch lesen

@MainActor
enum ScreenshotScan {
    static var running = false
}

extension Store {
    /// Neue Screenshots seit dem letzten Mal auswerten (beim Öffnen, im Hintergrund und über „Neues suchen“)
    func scanScreenshots() async {
        guard db.settings.scanScreenshots, !ScreenshotScan.running else { return }
        let st = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard st == .authorized || st == .limited else { return }
        ScreenshotScan.running = true
        defer { ScreenshotScan.running = false }
        let since = db.settings.screenshotsSince ?? Date().addingTimeInterval(-3 * 86400)
        let opts = PHFetchOptions()
        opts.predicate = NSPredicate(format: "(mediaSubtypes & %d) != 0 AND creationDate > %@", PHAssetMediaSubtype.photoScreenshot.rawValue, since as NSDate)
        opts.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        opts.fetchLimit = 30
        let result = PHAsset.fetchAssets(with: .image, options: opts)
        var assets: [PHAsset] = []
        result.enumerateObjects { a, _, _ in assets.append(a) }
        guard !assets.isEmpty else { return }
        for asset in assets {
            // gleich weiterschieben, damit derselbe Screenshot nie zweimal ausgewertet wird
            db.settings.screenshotsSince = asset.creationDate ?? Date()
            guard let data = await imageData(asset), let img = UIImage(data: data) else { continue }
            let small = img.downscaled(maxSide: 2000)
            let jpeg = small.jpegData(compressionQuality: 0.8) ?? data
            await ingest(text: "", source: "Screenshot", attachments: [Attachment(data: jpeg, mediaType: "image/jpeg", filename: "Screenshot")],
                         label: "Screenshot vom \(asset.creationDate.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "")")
        }
        save()
    }

    private func imageData(_ asset: PHAsset) async -> Data? {
        await withCheckedContinuation { cont in
            let o = PHImageRequestOptions()
            o.isNetworkAccessAllowed = true
            o.deliveryMode = .highQualityFormat
            o.isSynchronous = false
            PHImageManager.default().requestImageDataAndOrientation(for: asset, options: o) { data, _, _, _ in
                cont.resume(returning: data)
            }
        }
    }
}
