import SwiftUI
import EventKit
import Photos
import Contacts
import UserNotifications

/// Einrichtung beim ersten Start: wenige, klar erklärte Schritte. Einmal erlauben, danach läuft alles von selbst.
/// 1 Willkommen · 2 Einmal erlauben · 3 Mails, Notizen und Telegram verbinden · 4 WhatsApp & Co. · 5 Fertig
struct OnboardingView: View {
    @EnvironmentObject var store: Store
    @Environment(\.openURL) private var openURL
    let onFinish: () -> Void

    @State private var step = 0
    @State private var working = false
    @State private var notifications: Bool?
    @State private var calendar: Bool?
    @State private var photos: Bool?
    @State private var photosLimited = false
    @State private var contacts: Bool?
    @State private var birthdaysText: String?
    @State private var backgroundOff = false
    @State private var showMail = false
    @State private var showTelegram = false
    @State private var showMessages = false
    @State private var messagesActive = MessagesAuto.active
    @State private var showNotes = false
    @State private var notesActive = NotesAuto.active
    @State private var mailAccounts = MailIMAP.accounts
    @ObservedObject private var telegram = Telegram.shared

    private let steps = 5

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    switch step {
                    case 0: welcome
                    case 1: permissions
                    case 2: accounts
                    case 3: chats
                    default: done
                    }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 20)
                .frame(maxWidth: 600, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            footer
        }
        .background(Color(.systemBackground))
        .task { await refreshStatus() }
        .sheet(isPresented: $showMail, onDismiss: { mailAccounts = MailIMAP.accounts }) { MailConnectView() }
        .sheet(isPresented: $showNotes, onDismiss: { notesActive = NotesAuto.active }) { NotesSetupView() }
        .sheet(isPresented: $showMessages, onDismiss: { messagesActive = MessagesAuto.active }) { MessagesSetupView() }
        .sheet(isPresented: $showTelegram) {
            NavigationStack {
                TelegramView()
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { showTelegram = false } } }
            }
        }
    }

    // MARK: Kopf und Fuß

    private var header: some View {
        HStack(spacing: 12) {
            if step > 0 && step < steps - 1 {
                Button { withAnimation { step -= 1 } } label: {
                    Label("Zurück", systemImage: "chevron.left").font(.body.weight(.medium))
                }
            }
            Spacer()
            HStack(spacing: 6) {
                ForEach(0..<steps, id: \.self) { i in
                    Capsule()
                        .fill(i <= step ? Color.brand : Color.secondary.opacity(0.25))
                        .frame(width: i == step ? 22 : 8, height: 8)
                }
            }
            .accessibilityElement()
            .accessibilityLabel("Schritt \(step + 1) von \(steps)")
            Spacer()
            if step > 0 && step < steps - 1 {
                // gleich breit wie „Zurück“, damit die Punkte mittig bleiben
                Label("Zurück", systemImage: "chevron.left").font(.body.weight(.medium)).hidden()
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .frame(height: 44)
    }

    @ViewBuilder
    private var footer: some View {
        VStack(spacing: 10) {
            switch step {
            case 0:
                bigButton("Los geht’s") { next() }
            case 1:
                if allAllowed {
                    bigButton("Weiter") { next() }
                } else {
                    bigButton(working ? "Einen Moment …" : "Alles erlauben") { Task { @MainActor in await allowAll() } }
                        .disabled(working)
                    Button("Später") { next() }.font(.body.weight(.medium)).padding(.vertical, 6)
                }
            case 2:
                bigButton(mailAccounts.isEmpty && !telegram.linked && !notesActive ? "Später verbinden" : "Weiter") { next() }
            case 3:
                bigButton("Verstanden") { next() }
            default:
                bigButton("Los geht’s") { finish() }
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 8)
        .padding(.bottom, 16)
        .frame(maxWidth: 600)
    }

    private func bigButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.title3.weight(.semibold))
                .frame(maxWidth: .infinity)
                .frame(minHeight: 56)
                .foregroundStyle(.white)
                .background(Color.brandGradient, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: 1 Willkommen

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 22) {
            Image(systemName: "sparkles")
                .font(.system(size: 36, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 80, height: 80)
                .background(Color.brandGradient, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .accessibilityHidden(true)
            Text("Hi, ich bin Erinna.")
                .font(.largeTitle.weight(.bold))
            Text("Ich lese mit, was bei dir reinkommt, finde Termine, Aufgaben und Versprechen und erinnere dich rechtzeitig. Abtippen musst du dafür nichts.")
                .font(.title3)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 16) {
                feature("calendar.badge.plus", "Jeder Termin kommt von selbst in deinen Kalender.")
                feature("bell.badge.fill", "Ich erinnere dich rechtzeitig, so oft und wann du es willst.")
                feature("tray.full.fill", "Im Eingang siehst du, woher alles kommt.")
            }
            Text("Die Einrichtung dauert etwa eine Minute.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    private func feature(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(Color.brand)
                .frame(width: 32)
                .accessibilityHidden(true)
            Text(text).font(.body)
        }
    }

    // MARK: 2 Einmal erlauben

    private var allAllowed: Bool { notifications == true && calendar == true && photos == true && contacts == true }

    private var permissions: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Einmal erlauben, dann läuft alles von selbst")
                .font(.title.weight(.bold))
            Text("Das iPhone fragt gleich ein paar Mal nach. Tippe jeweils auf **Erlauben**, bei Fotos auf **Vollen Zugriff erlauben**.")
                .font(.body)
                .foregroundStyle(.secondary)
            VStack(spacing: 12) {
                permissionRow("bell.badge.fill", "Mitteilungen", "Damit ich dich erinnern kann.", notifications)
                permissionRow("calendar", "Kalender", "Damit jeder Termin von selbst in deinem Kalender steht.", calendar)
                permissionRow("photo.on.rectangle", "Fotos",
                              photosLimited ? "Nur ausgewählte Fotos erlaubt. Für Screenshots bitte „Vollen Zugriff“ wählen."
                                            : "Damit ich Screenshots von Chats und Briefen lesen kann.", photos)
                permissionRow("gift.fill", "Kontakte", birthdaysText ?? "Für die Geburtstage deiner Leute.", contacts)
            }
            if [notifications, calendar, photos, contacts].contains(false) {
                settingsHint("Etwas wurde nicht erlaubt. Das geht jederzeit in den iPhone-Einstellungen unter Erinna.")
            }
            if backgroundOff {
                settingsHint("Die Hintergrundaktualisierung ist aus. Dann sucht Erinna nur nach Neuem, wenn du sie öffnest. Einschalten: Einstellungen → Erinna → Hintergrundaktualisierung.")
            }
        }
    }

    private func permissionRow(_ symbol: String, _ title: String, _ text: String, _ state: Bool?) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(Color.brand)
                .frame(width: 32)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.semibold))
                Text(text).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            statusIcon(state)
        }
        .padding(14)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityValue(state == true ? "erlaubt" : state == false ? "nicht erlaubt" : "noch offen")
    }

    @ViewBuilder
    private func statusIcon(_ state: Bool?) -> some View {
        switch state {
        case .some(true): Image(systemName: "checkmark.circle.fill").font(.title2).foregroundStyle(.green)
        case .some(false): Image(systemName: "xmark.circle.fill").font(.title2).foregroundStyle(.orange)
        case .none: Image(systemName: "circle").font(.title2).foregroundStyle(Color.secondary.opacity(0.5))
        }
    }

    private func settingsHint(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(text).font(.subheadline)
            Button {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            } label: {
                Label("iPhone-Einstellungen öffnen", systemImage: "gear").font(.subheadline.weight(.semibold))
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    // MARK: 3 Mails, Notizen und Telegram

    /// Telegram nur anbieten, wenn die Anmeldung ohne Entwickler-Schlüssel klappt (oder es schon verbunden ist)
    private var telegramAvailable: Bool { TelegramConfig.builtIn || telegram.linked }

    private var accounts: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(telegramAvailable ? "Mails, Notizen und Telegram automatisch lesen" : "Mails und Notizen automatisch lesen")
                .font(.title.weight(.bold))
            Text("Einmal verbinden, danach holt Erinna Neues von selbst, auch wenn die App zu ist. Nichts wird gesendet oder als gelesen markiert.")
                .font(.body)
                .foregroundStyle(.secondary)
            VStack(spacing: 12) {
                accountRow("envelope.fill", "E-Mail-Postfach",
                           mailAccounts.isEmpty ? "Gmail, iCloud, GMX, WEB.DE, T-Online, Yahoo" : "✓ verbunden: " + mailAccounts.map(\.email).joined(separator: ", "),
                           connected: !mailAccounts.isEmpty,
                           button: mailAccounts.isEmpty ? "Verbinden" : "Noch eins") { showMail = true }
                accountRow("note.text", "Notizen",
                           notesActive ? "✓ läuft automatisch" : "Liest Neues, sobald du die Notizen-App verlässt",
                           connected: notesActive,
                           button: notesActive ? "Ansehen" : "Einschalten") { showNotes = true }
                if telegramAvailable {
                    accountRow("paperplane.fill", "Telegram",
                               telegram.linked ? "✓ verbunden" : "Einmal mit deiner Nummer anmelden",
                               connected: telegram.linked,
                               button: telegram.linked ? "Ansehen" : "Anmelden") { showTelegram = true }
                }
            }
            Text("Outlook und Hotmail kommen bald mit der Microsoft-Anmeldung.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private func accountRow(_ symbol: String, _ title: String, _ text: String, connected: Bool, button: String, action: @escaping () -> Void) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(Color.brand)
                .frame(width: 32)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.semibold))
                Text(text).font(.subheadline).foregroundStyle(connected ? Color.green : Color.secondary).lineLimit(2)
            }
            Spacer(minLength: 8)
            Button(button, action: action)
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .controlSize(.regular)
        }
        .padding(14)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    // MARK: 4 WhatsApp & Co.

    private var chats: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("WhatsApp, Instagram & Co.")
                .font(.title.weight(.bold))
            Text(MessagesAuto.hasNotificationTrigger
                 ? "In diese Apps lässt Apple keine App direkt hineinschauen. Über die Kurzbefehle-App kommt trotzdem jede neue Nachricht von selbst bei Erinna an:"
                 : "Ehrlich gesagt: In diese Apps lässt Apple keine App hineinschauen. Mit einem Handgriff kommt trotzdem alles bei Erinna an:")
                .font(.body)
                .foregroundStyle(.secondary)
            VStack(spacing: 12) {
                if MessagesAuto.hasNotificationTrigger {
                    accountRow("message.badge.filled.fill", "Nachrichten automatisch",
                               messagesActive ? "✓ läuft automatisch" : "iMessage, WhatsApp, Signal: einmal einrichten, danach von selbst",
                               connected: messagesActive,
                               button: messagesActive ? "Ansehen" : "Einrichten") { showMessages = true }
                }
                wayCard("camera.viewfinder", "Screenshot machen",
                        photos == true ? "Erinna liest neue Screenshots von selbst und trägt alles ein, spätestens wenn du Erinna öffnest."
                                       : "Erinna liest neue Screenshots von selbst. Dafür im Schritt davor Fotos erlauben.")
                wayCard("square.and.arrow.up", "Teilen → Erinna",
                        "Nachricht lange drücken → Weiterleiten → Teilen-Symbol → Erinna. Geht in fast jeder App.")
                wayCard("bubble.left.and.text.bubble.right.fill", "Ganzen Chat übernehmen",
                        "In WhatsApp: oben auf den Namen → Chat exportieren → Ohne Medien → Erinna. Beim nächsten Mal liest Erinna nur das Neue.")
            }
            Text("Tipp: Zweimal hinten aufs iPhone tippen kann einen Screenshot machen (Einstellungen → Bedienungshilfen → Tippen → Auf Rückseite tippen).")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private func wayCard(_ symbol: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(Color.brand)
                .frame(width: 32)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.body.weight(.semibold))
                Text(text).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    // MARK: 5 Fertig

    private var done: some View {
        VStack(alignment: .leading, spacing: 20) {
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 56))
                .foregroundStyle(.green)
                .accessibilityHidden(true)
            Text("Fertig! Ab jetzt läuft alles von selbst.")
                .font(.largeTitle.weight(.bold))
            VStack(alignment: .leading, spacing: 10) {
                summary("Erinnerungen", notifications == true)
                summary("Termine in deinen Kalender", calendar == true)
                summary("Screenshots lesen", photos == true)
                summary("Geburtstage", contacts == true)
                summary("E-Mail", !mailAccounts.isEmpty)
                summary("Notizen", notesActive)
                if MessagesAuto.hasNotificationTrigger { summary("Nachrichten automatisch", messagesActive) }
                if telegramAvailable { summary("Telegram", telegram.linked) }
            }
            Text("Erinnerungen kommen einzeln, das Wichtigste zuerst. Wie oft und wann, stellst du unter **Einstellungen → Erinnerungen** ein. Dort kannst du auch **Einkaufen unterwegs** und **Zuhören** einschalten. Was noch fehlt, kannst du jederzeit nachholen.")
                .font(.body)
                .foregroundStyle(.secondary)
        }
    }

    private func summary(_ title: String, _ on: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: on ? "checkmark.circle.fill" : "minus.circle")
                .foregroundStyle(on ? Color.green : Color.secondary)
                .font(.title3)
            Text(title).font(.body)
            Spacer()
            Text(on ? "an" : "aus").font(.subheadline).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Aktionen

    private func next() {
        withAnimation { step = min(step + 1, steps - 1) }
    }

    private func finish() {
        // Wer Erinna gerade neu einrichtet, braucht den Kasten „Neu in Erinna“ nicht
        UserDefaults.standard.set(true, forKey: "erinna.whatsnew.0.5")
        store.db.settings.seeded = true
        store.save()
        Task { @MainActor in await store.refreshSideEffects() }
        onFinish()
    }

    /// Alle Zugriffe nacheinander erfragen. Das iPhone zeigt jeweils seine eigene Frage.
    @MainActor
    private func allowAll() async {
        working = true
        defer { working = false }
        if notifications != true { notifications = await Notifications.requestAccess() }
        if calendar != true { calendar = await store.setCalendar(true) }
        if photos != true {
            let s = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
            photos = s == .authorized
            photosLimited = s == .limited
            if s == .authorized || s == .limited {
                store.db.settings.scanScreenshots = true
                // Ab jetzt neue Screenshots lesen, dazu die vom letzten Tag
                if store.db.settings.screenshotsSince == nil { store.db.settings.screenshotsSince = Date().addingTimeInterval(-86400) }
                store.save()
            }
        }
        if contacts != true {
            let text = await store.importBirthdays()
            contacts = contactsAllowed
            birthdaysText = contacts == true ? text : nil
        }
        await refreshStatus()
    }

    private var contactsAllowed: Bool {
        let s = CNContactStore.authorizationStatus(for: .contacts)
        return s != .notDetermined && s != .denied && s != .restricted
    }

    /// Was schon erlaubt ist (z. B. bei „Einrichtung wiederholen“), gleich als erledigt zeigen
    @MainActor
    private func refreshStatus() async {
        let n = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        if n == .authorized || n == .provisional { notifications = true } else if n == .denied { notifications = false }
        let c = EKEventStore.authorizationStatus(for: .event)
        if c == .fullAccess { calendar = true } else if c == .denied || c == .restricted || c == .writeOnly { calendar = false }
        let p = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if p == .authorized { photos = true; photosLimited = false }
        else if p == .limited { photos = false; photosLimited = true }
        else if p == .denied || p == .restricted { photos = false }
        let k = CNContactStore.authorizationStatus(for: .contacts)
        if contactsAllowed { contacts = true } else if k == .denied || k == .restricted { contacts = false }
        backgroundOff = UIApplication.shared.backgroundRefreshStatus != .available
        mailAccounts = MailIMAP.accounts
        notesActive = NotesAuto.active
        // Kalender schon erlaubt, aber noch nicht eingeschaltet: einschalten, damit jeder Termin von selbst eingetragen wird
        if calendar == true && !store.db.settings.calendarSync { _ = await store.setCalendar(true) }
    }
}
