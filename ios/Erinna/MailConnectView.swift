import SwiftUI
import SafariServices

/// Webseite in Erinna öffnen (z. B. Google-Seite für das App-Passwort), ohne die App zu verlassen.
struct SafariView: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: url) }
    func updateUIViewController(_ vc: SFSafariViewController, context: Context) {}
}

struct WebPage: Identifiable { let url: URL; var id: String { url.absoluteString } }

/// Abschnitt in „Apps verbinden“: Postfächer, die Erinna selbst abruft, mit klarem Stand (läuft / Problem).
struct MailAccountsSection: View {
    @EnvironmentObject var store: Store
    @ObservedObject private var monitor = MailMonitor.shared
    @State private var accounts = MailIMAP.accounts
    @State private var connect: ConnectRequest?
    @State private var info: String?

    struct ConnectRequest: Identifiable { var email = ""; var id: String { "c-" + email } }

    var body: some View {
        let _ = monitor.version // nach jedem Abruf neu zeichnen
        Section {
            ForEach(accounts) { a in
                let s = MailIMAP.status(a)
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 12) {
                        Text("✉️").font(.title3)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(a.email).font(.body.weight(.semibold))
                            statusLine(s)
                        }
                    }
                    if s.hasProblem && !monitor.running {
                        Button { connect = ConnectRequest(email: a.email) } label: {
                            Label("Neu verbinden", systemImage: "arrow.triangle.2.circlepath").font(.subheadline.weight(.semibold))
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .padding(.vertical, 2)
                .swipeActions {
                    Button(role: .destructive) {
                        MailIMAP.remove(a); accounts = MailIMAP.accounts
                    } label: { Label("Trennen", systemImage: "trash") }
                }
            }
            Button { connect = ConnectRequest() } label: {
                Label(accounts.isEmpty ? "Postfach verbinden" : "Weiteres Postfach verbinden", systemImage: "plus.circle.fill")
                    .font(.body.weight(.semibold))
            }
            if !accounts.isEmpty {
                Button {
                    Task { @MainActor in
                        let n = await MailIMAP.checkAll(store: store)
                        accounts = MailIMAP.accounts
                        let problems = accounts.map(MailIMAP.status).filter(\.hasProblem)
                        if let p = problems.first?.error {
                            info = p
                        } else {
                            let found = accounts.map { MailIMAP.status($0).lastFound }.reduce(0, +)
                            info = n == 0 ? "Alles geprüft. Seit dem letzten Mal sind keine neuen Mails gekommen."
                                : "\(n) neue Mails gelesen" + (found == 0 ? ", nichts zum Erinnern dabei." : ", \(found) Sachen gefunden. Sie stehen im Eingang.")
                        }
                    }
                } label: {
                    HStack {
                        Label("Jetzt prüfen", systemImage: "arrow.clockwise")
                        if monitor.running { Spacer(); ProgressView() }
                    }
                }
                .disabled(monitor.running)
            }
        } header: {
            Text("E-Mail (automatisch)")
        } footer: {
            Text("Gmail, iCloud, GMX, WEB.DE, T-Online, Yahoo. Einmal verbinden, dann holt Erinna neue Mails selbst: im Hintergrund etwa stündlich und bei jedem Öffnen. Mails bleiben ungelesen, das Passwort bleibt nur auf deinem iPhone.")
        }
        .sheet(item: $connect, onDismiss: { accounts = MailIMAP.accounts }) { r in MailConnectView(prefill: r.email) }
        .alert(info ?? "", isPresented: Binding(get: { info != nil }, set: { if !$0 { info = nil } })) { Button("OK", role: .cancel) {} }
    }

    @ViewBuilder
    private func statusLine(_ s: MailStatus) -> some View {
        if monitor.running {
            Label("Liest gerade neue Mails …", systemImage: "hourglass").font(.footnote).foregroundStyle(.blue)
        } else if s.hasProblem, let e = s.error {
            Label(e, systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(.orange)
        } else if let ok = s.okAt {
            Text("✓ Läuft · zuletzt \(ok.formatted(date: .omitted, time: .shortened)) · \(s.totalRead) Mails gelesen, \(s.totalFound) Sachen gefunden")
                .font(.footnote).foregroundStyle(.green)
        } else {
            Text("✓ Verbunden, der erste Abruf kommt gleich").font(.footnote).foregroundStyle(.green)
        }
    }
}

/// Postfach verbinden in drei klaren Schritten: Adresse, Passwort beim Anbieter holen (mit Knopf zur richtigen Seite), einfügen.
/// Erinna erkennt den Anbieter an der Adresse und verbindet nach dem Einfügen von selbst.
struct MailConnectView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var store: Store
    @State private var email: String
    @State private var password = ""
    @State private var host = ""
    @State private var busy = false
    @State private var error: String?
    @State private var progress: [String] = []
    @State private var web: WebPage?
    @State private var connected: String?

    init(prefill: String = "") { _email = State(initialValue: prefill) }

    private var provider: MailProvider? { MailProvider.detect(email) }
    private var cleanEmail: String { email.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var validEmail: Bool { cleanEmail.contains("@") && cleanEmail.split(separator: "@").last?.contains(".") == true }
    private var secretName: String { provider?.secretName ?? "Passwort" }
    private var canConnect: Bool {
        validEmail && !MailAccount.isMicrosoft(cleanEmail) && !password.isEmpty && !busy && (provider != nil || !host.isEmpty)
    }

    var body: some View {
        NavigationStack {
            Form {
                if let connected {
                    success(connected)
                } else {
                    form
                }
            }
            .navigationTitle("Postfach verbinden")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if connected == nil { Button("Abbrechen") { dismiss() } }
                }
            }
            .sheet(item: $web) { SafariView(url: $0.url).ignoresSafeArea() }
        }
    }

    @ViewBuilder
    private var form: some View {
        Section {
            TextField("deine@adresse.de", text: $email)
                .keyboardType(.emailAddress).textContentType(.emailAddress)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .font(.title3)
        } header: {
            Text("1. Deine E-Mail-Adresse")
        } footer: {
            if MailAccount.isMicrosoft(cleanEmail) {
                Text("**Outlook/Hotmail:** Microsoft erlaubt nur noch die Microsoft-Anmeldung. Die kommt in Erinna bald. Bis dahin liest Erinna Mails aus Screenshots und über Teilen → Erinna.")
            } else if let p = provider {
                Text("**\(p.name) erkannt.** Folge einfach den Schritten.")
            } else if validEmail {
                Text("Diesen Anbieter kennt Erinna noch nicht. Unten den Mail-Server (IMAP) eintragen, er steht in der Hilfe deines Anbieters.")
            } else {
                Text("Gmail, iCloud, GMX, WEB.DE, T-Online und Yahoo erkennt Erinna von selbst.")
            }
        }

        if let p = provider, !MailAccount.isMicrosoft(cleanEmail) {
            Section {
                ForEach(p.steps) { step in
                    VStack(alignment: .leading, spacing: 10) {
                        Text(LocalizedStringKey(step.text)).font(.body)
                        if let l = step.link {
                            Button { web = WebPage(url: l.url) } label: {
                                Label(l.title, systemImage: "safari").font(.body.weight(.semibold))
                            }
                            .buttonStyle(.borderedProminent)
                            .buttonBorderShape(.capsule)
                        }
                    }
                    .padding(.vertical, 4)
                }
            } header: {
                Text("2. \(p.secretName) holen")
            }
        } else if validEmail && !MailAccount.isMicrosoft(cleanEmail) {
            Section("Mail-Server (IMAP)") {
                TextField("imap.anbieter.de", text: $host).textInputAutocapitalization(.never).autocorrectionDisabled()
            }
        }

        if validEmail && !MailAccount.isMicrosoft(cleanEmail) {
            Section {
                HStack(spacing: 12) {
                    PasteButton(payloadType: String.self) { strings in
                        Task { @MainActor in
                            password = provider?.clean(strings.first ?? "") ?? (strings.first ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                            if let p = provider, p.looksComplete(password), canConnect { connect() }
                        }
                    }
                    .buttonBorderShape(.capsule)
                    .labelStyle(.titleAndIcon)
                    Text("oder eintippen:").font(.footnote).foregroundStyle(.secondary)
                }
                SecureField(secretName, text: $password)
                    .textContentType(.password)
                    .onSubmit { if canConnect { connect() } }
            } header: {
                Text(provider == nil ? "2. Passwort" : "3. \(secretName) einfügen")
            }
        }

        if !progress.isEmpty || busy {
            Section {
                ForEach(progress, id: \.self) { line in
                    Label(line, systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                }
                if busy {
                    HStack(spacing: 10) { ProgressView(); Text("Verbinde …").foregroundStyle(.secondary) }
                }
            }
        }

        if let error {
            Section {
                Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
        }

        Section {
            Button { connect() } label: {
                Text("Verbinden").font(.headline).frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(!canConnect)
        }
    }

    @ViewBuilder
    private func success(_ mail: String) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 14) {
                Image(systemName: "checkmark.seal.fill").font(.system(size: 48)).foregroundStyle(.green).accessibilityHidden(true)
                Text("\(mail) ist verbunden").font(.title2.weight(.bold))
                Text("Erinna liest jetzt deine Mails der letzten 14 Tage. Das dauert etwa eine Minute. Was sie findet, steht danach im Eingang. Ab jetzt holt sie neue Mails von selbst.")
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 8)
        }
        Section {
            Button { dismiss() } label: { Text("Fertig").font(.headline).frame(maxWidth: .infinity) }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
        }
    }

    private func connect() {
        guard canConnect else { return }
        let mail = cleanEmail
        let pw = provider?.clean(password) ?? password.trimmingCharacters(in: .whitespacesAndNewlines)
        let a = MailAccount(email: mail, host: provider?.host ?? host.trimmingCharacters(in: .whitespacesAndNewlines))
        busy = true
        error = nil
        progress = []
        Task { @MainActor in
            let r = await MailIMAP.test(a, password: pw) { step in progress.append(step) }
            busy = false
            if let e = r.error { error = e; return }
            MailIMAP.add(r.account, password: pw)
            connected = mail
            // gleich die letzten Tage holen, ohne dass das Fenster warten muss
            Task { @MainActor in await MailIMAP.checkAll(store: store) }
        }
    }
}
