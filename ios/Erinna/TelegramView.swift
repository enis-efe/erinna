import SwiftUI

/// Telegram verbinden: einmal mit der eigenen Nummer anmelden, danach liest Erinna von selbst mit.
struct TelegramView: View {
    @EnvironmentObject var store: Store
    @ObservedObject private var tg = Telegram.shared
    @State private var phone = ""
    @State private var code = ""
    @State private var password = ""
    @State private var email = ""
    @State private var emailCode = ""
    @State private var apiId = ""
    @State private var apiHash = ""
    @State private var editKeys = false
    @State private var changeNumber = false
    @State private var result: String?

    var body: some View {
        Form {
            Section {
                Text("Erinna meldet sich einmal mit deiner Telegram-Nummer an, wie ein weiteres Gerät. Danach liest sie neue Nachrichten von selbst: beim Öffnen, etwa stündlich im Hintergrund und sofort, wenn du Telegram schließt (Automation „Nach jedem Chat“).")
                    .font(.subheadline)
            }
            content
            Section {
                Text("Erinna liest nur. Sie schreibt nichts, markiert nichts als gelesen und lässt Kanäle, Bots und geheime Chats aus. Die Nachrichten bleiben auf deinem iPhone, zur Erkennung gehen sie nur mit Claude-Schlüssel an Claude. In Telegram siehst du Erinna unter Einstellungen › Geräte und kannst sie dort jederzeit abmelden.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Telegram")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { tg.start() }
    }

    @ViewBuilder private var content: some View {
        if editKeys || tg.step == .needsKeys {
            keysSection
        } else if changeNumber {
            phoneSection
        } else {
            switch tg.step {
            case .needsKeys:
                keysSection
            case .off, .connecting:
                Section {
                    HStack(spacing: 10) { ProgressView(); Text("Verbinde mit Telegram …") }
                }
            case .phone:
                phoneSection
            case .code(let hint):
                codeSection(hint)
            case .password(let hint):
                passwordSection(hint)
            case .email:
                emailSection
            case .emailCode(let pattern):
                emailCodeSection(pattern)
            case .ready:
                readySection
            case .failed(let message):
                Section {
                    Text(message)
                    Button("Nochmal versuchen") { tg.retry() }
                    if !TelegramConfig.builtIn { Button("api_id und api_hash ändern") { editKeys = true } }
                }
            }
        }
    }

    // MARK: Schritte

    private var keysSection: some View {
        Section {
            Text("Einmalig: Telegram verlangt für jede App eine eigene Kennung. In der Store-Version ist sie schon eingebaut, dann fällt dieser Schritt weg.")
            Link(destination: URL(string: "https://my.telegram.org/apps")!) {
                Label("1. my.telegram.org öffnen", systemImage: "safari")
            }
            Text("2. Mit deiner Telegram-Nummer anmelden. Der Code kommt in der Telegram-App.")
            Text("3. Bei **API development tools** eintragen: App title **Erinna**, Short name **erinna**, Platform **iOS**. Dann **Create application**.")
            Text("4. **App api_id** und **App api_hash** kopieren und hier einfügen:")
            TextField("api_id (nur Ziffern)", text: $apiId)
                .keyboardType(.numberPad)
            TextField("api_hash", text: $apiHash)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("Speichern") {
                tg.saveKeys(id: apiId, hash: apiHash)
                if tg.info == nil { editKeys = false; apiHash = "" }
            }
            .disabled(apiId.isEmpty || apiHash.isEmpty)
            if let i = tg.info { Text(i).font(.footnote).foregroundStyle(.red) }
        } header: {
            Text("Telegram-Kennung für Erinna")
        } footer: {
            Text("Zeigt my.telegram.org nur „ERROR“, hilft es meist, ein paar Minuten zu warten oder einen VPN bzw. Werbeblocker kurz auszuschalten.")
        }
    }

    private var phoneSection: some View {
        Section {
            TextField("+49 170 1234567", text: $phone)
                .keyboardType(.phonePad)
                .textContentType(.telephoneNumber)
            Button {
                Task {
                    await tg.submitPhone(phone)
                    if tg.info == nil { changeNumber = false }
                }
            } label: { busyLabel("Code anfordern") }
            .disabled(phone.filter(\.isNumber).count < 6 || tg.working)
            if let i = tg.info { Text(i).font(.footnote).foregroundStyle(.red) }
            if !TelegramConfig.builtIn {
                Button("api_id und api_hash ändern") { editKeys = true }.font(.footnote)
            }
        } header: {
            Text("Deine Telegram-Nummer")
        } footer: {
            Text("Mit Ländervorwahl, z. B. +49 für Deutschland.")
        }
    }

    private func codeSection(_ hint: String) -> some View {
        Section {
            Text(hint).font(.subheadline)
            TextField("Code", text: $code)
                .keyboardType(.numberPad)
                .textContentType(.oneTimeCode)
            Button { Task { await tg.submitCode(code) } } label: { busyLabel("Anmelden") }
                .disabled(code.filter(\.isNumber).count < 4 || tg.working)
            if let i = tg.info { Text(i).font(.footnote).foregroundStyle(.red) }
            Button("Andere Nummer") { tg.info = nil; code = ""; changeNumber = true }.font(.footnote)
        } header: {
            Text("Code eingeben")
        }
    }

    private func passwordSection(_ hint: String) -> some View {
        Section {
            Text("Dein Telegram-Konto ist mit einem Passwort geschützt (zweistufige Bestätigung).").font(.subheadline)
            SecureField("Passwort", text: $password)
                .textContentType(.password)
            if !hint.isEmpty { Text("Hinweis: \(hint)").font(.footnote).foregroundStyle(.secondary) }
            Button { Task { await tg.submitPassword(password); password = "" } } label: { busyLabel("Bestätigen") }
                .disabled(password.isEmpty || tg.working)
            if let i = tg.info { Text(i).font(.footnote).foregroundStyle(.red) }
        } header: {
            Text("Telegram-Passwort")
        }
    }

    private var emailSection: some View {
        Section {
            Text("Telegram möchte für diese Anmeldung eine E-Mail-Adresse.").font(.subheadline)
            TextField("E-Mail-Adresse", text: $email)
                .keyboardType(.emailAddress)
                .textContentType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button { Task { await tg.submitEmail(email) } } label: { busyLabel("Weiter") }
                .disabled(!email.contains("@") || tg.working)
            if let i = tg.info { Text(i).font(.footnote).foregroundStyle(.red) }
        } header: {
            Text("E-Mail für Telegram")
        }
    }

    private func emailCodeSection(_ pattern: String) -> some View {
        Section {
            Text(pattern.isEmpty ? "Telegram hat dir einen Code per E-Mail geschickt." : "Telegram hat dir einen Code an \(pattern) geschickt.")
                .font(.subheadline)
            TextField("Code aus der E-Mail", text: $emailCode)
                .keyboardType(.numberPad)
                .textContentType(.oneTimeCode)
            Button { Task { await tg.submitEmailCode(emailCode) } } label: { busyLabel("Bestätigen") }
                .disabled(emailCode.isEmpty || tg.working)
            if let i = tg.info { Text(i).font(.footnote).foregroundStyle(.red) }
        } header: {
            Text("Code aus der E-Mail")
        }
    }

    @ViewBuilder private var readySection: some View {
        Section {
            Label(tg.me.isEmpty ? "Verbunden" : "Verbunden als \(tg.me)", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
            if let d = tg.lastSync {
                Text("Zuletzt gelesen \(d.formatted(.relative(presentation: .named))): \(tg.lastSummary)")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Button { Task { await syncNow() } } label: { busyLabel("Jetzt neue Nachrichten lesen") }
                .disabled(tg.working)
            if let r = result { Text(r).font(.footnote) }
        }
        Section {
            Toggle("Stummgeschaltete Gruppen auch lesen", isOn: Binding(get: { tg.readMutedGroups }, set: { tg.readMutedGroups = $0 }))
        } footer: {
            Text("Private Chats und „Gespeicherte Nachrichten“ liest Erinna immer, Gruppen nur, wenn sie nicht stummgeschaltet sind. Beim ersten Mal schaut sie 3 Tage zurück, danach nur auf Neues.")
        }
        Section {
            Button("Bei Telegram abmelden", role: .destructive) { Task { await tg.logout() } }
        }
    }

    private func syncNow() async {
        tg.working = true
        let r = await tg.sync(store: store, budget: 90)
        tg.working = false
        if r.messages == 0 {
            result = "Keine neuen Nachrichten."
        } else if r.created.isEmpty {
            result = "\(r.messages) neue Nachrichten gelesen, nichts Anstehendes gefunden."
        } else {
            result = "\(r.messages) neue Nachrichten gelesen. Gefunden:\n" + r.created.prefix(6).map { "\($0.category.emoji) \($0.title)" }.joined(separator: "\n")
        }
    }

    private func busyLabel(_ title: String) -> some View {
        HStack(spacing: 8) {
            if tg.working { ProgressView() }
            Text(title)
        }
    }
}

/// Zeile für „Apps verbinden“ (Aussehen wie die anderen Zeilen dort)
struct TelegramRow: View {
    @ObservedObject private var tg = Telegram.shared

    var body: some View {
        HStack(spacing: 12) {
            Text("✈️").font(.title3).frame(width: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text("Telegram").font(.body.weight(.medium))
                Text("Einmal anmelden, dann liest Erinna neue Nachrichten von selbst")
                    .font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                if tg.linked {
                    Text(tg.lastSync.map { "✓ verbunden · zuletzt \($0.formatted(.relative(presentation: .named)))" } ?? "✓ verbunden")
                        .font(.caption.weight(.semibold)).foregroundStyle(.green)
                } else {
                    Text("Noch nicht verbunden").font(.caption.weight(.semibold)).foregroundStyle(.orange)
                }
            }
        }
    }
}
