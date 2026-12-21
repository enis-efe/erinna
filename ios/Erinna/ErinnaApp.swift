import SwiftUI
import EventKit
import UserNotifications

@main
struct ErinnaApp: App {
    @StateObject private var store = Store.shared

    init() {
        // Antippen einer Erinnerung öffnet den Eintrag; „Erledigt“ und „Morgen nochmal“ gehen direkt aus der Mitteilung
        NotificationDelegate.setup()
        // Einkaufen unterwegs: Orte beobachten (auch wenn iOS Erinna wegen eines Ladens im Hintergrund startet)
        ShoppingRadar.shared.activate()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .tint(.brand)
        }
        // Im Hintergrund etwa stündlich nach Neuem suchen
        .backgroundTask(.appRefresh(BackgroundRefresh.id)) {
            await BackgroundRefresh.run()
        }
    }
}

struct RootView: View {
    @EnvironmentObject var store: Store
    @Environment(\.scenePhase) private var phase
    @AppStorage("erinna.onboarded") private var onboarded = false
    @State private var tab = 0
    @State private var showAdd = false
    @State private var detail: Item?
    @State private var importNote: String?
    @State private var showListening = false

    var body: some View {
        Group {
            if !onboarded {
                OnboardingView { tab = 0; onboarded = true }
            } else {
                TabView(selection: $tab) {
                    UpcomingView(showAdd: $showAdd, detail: $detail)
                        .tabItem { Label("Als Nächstes", systemImage: "clock.fill") }.tag(0)
                    CalendarScreen(showAdd: $showAdd, detail: $detail)
                        .tabItem { Label("Kalender", systemImage: "calendar") }.tag(1)
                    InboxView(showAdd: $showAdd, detail: $detail)
                        .tabItem { Label("Eingang", systemImage: "tray.full.fill") }.tag(2)
                    SettingsView(inTab: true)
                        .tabItem { Label("Einstellungen", systemImage: "gearshape.fill") }.tag(3)
                }
                .sheet(isPresented: $showAdd) { AddView() }
                .sheet(item: $detail) { item in ItemDetailView(item: item) }
            }
        }
        .onChange(of: phase) { _, p in
            if p == .background { BackgroundRefresh.schedule() }
            if p == .active {
                Task { @MainActor in
                    // Was du gleich siehst, muss nicht mehr als Mitteilung kommen
                    await ReminderScheduler.dropPendingAnnouncements()
                    try? await UNUserNotificationCenter.current().setBadgeCount(0)
                    if Planner.rollRecurring(&store.db.items) { store.save() }
                    await drainShared()
                    // Kopierter Text mit Termin? (Erinna fragt erst, bevor sie ihn liest)
                    ClipboardWatch.shared.check()
                    _ = await MailIMAP.checkAll(store: store)
                    Task { @MainActor in await Telegram.shared.sync(store: store, budget: 60) }
                    await store.refreshSideEffects()
                    CheckStatus.mark()
                }
            }
        }
        .task { await drainShared(); ClipboardWatch.shared.check(); await store.refreshSideEffects(); BackgroundRefresh.schedule(); Task { @MainActor in await Telegram.shared.sync(store: store, budget: 60) } }
        // Auf eine Erinnerung getippt: Eintrag öffnen
        .onReceive(AppRouter.shared.$openItem) { id in
            guard let id, let item = store.db.items.first(where: { $0.id == id }) else { return }
            AppRouter.shared.openItem = nil
            detail = item
        }
        // „Bitte prüfen“ (nicht sicher, welcher Termin gemeint ist): Eingang zeigen
        .onReceive(AppRouter.shared.$openInbox) { open in
            guard open else { return }
            AppRouter.shared.openInbox = false
            detail = nil
            showAdd = false
            tab = 2
        }
        // Zuhören: aus der Startseite, den Einstellungen, einer Mitteilung oder „Hey Siri, Erinna hör zu“
        .onReceive(AppRouter.shared.$openListening) { open in
            guard open else { return }
            AppRouter.shared.openListening = false
            let busy = detail != nil || showAdd
            detail = nil
            showAdd = false
            if busy {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { showListening = true }
            } else {
                showListening = true
            }
        }
        .sheet(isPresented: $showListening) { ListeningView() }
        // WhatsApp: „Chat exportieren“ → Erinna (auch .txt/.zip aus Dateien)
        .onOpenURL { url in
            Task { @MainActor in
                let ok = url.startAccessingSecurityScopedResource()
                defer { if ok { url.stopAccessingSecurityScopedResource() } }
                guard let data = try? Data(contentsOf: url) else { importNote = "Datei konnte nicht gelesen werden."; return }
                importNote = "WhatsApp-Chat wird ausgewertet …"
                if let r = await WhatsAppImport.run(data: data, filename: url.lastPathComponent, store: store) {
                    tab = 2
                    let found = r.lines
                    importNote = r.messages == 0 ? "Keine neuen Nachrichten im Chat mit \(r.chat)."
                        : (found.isEmpty ? "\(r.messages) Nachrichten mit \(r.chat) gelesen, nichts Anstehendes gefunden."
                           : "\(r.messages) Nachrichten mit \(r.chat) gelesen. Gefunden:\n" + found.prefix(8).joined(separator: "\n"))
                } else {
                    importNote = "Das sieht nicht wie ein WhatsApp-Export aus."
                }
            }
        }
        .alert(importNote ?? "", isPresented: Binding(get: { importNote != nil && !store.busy }, set: { if !$0 { importNote = nil } })) {
            Button("OK", role: .cancel) {}
        }
        .onReceive(NotificationCenter.default.publisher(for: .EKEventStoreChanged)) { _ in store.loadDeviceEvents() }
    }

    /// Alles auswerten, was über „An Erinna“ im Teilen-Menü abgelegt wurde.
    @MainActor
    private func drainShared() async {
        guard SharedInbox.pendingCount > 0 else { return }
        let r = await SharedInbox.drain(store: store)
        guard r.entries > 0 else { return }
        tab = 2
        let found = r.created.map { "\($0.category.emoji) \($0.title)" } + r.changeLines
        importNote = found.isEmpty
            ? "\(r.entries) geteilte Nachricht(en) ausgewertet, nichts Anstehendes gefunden."
            : "\(r.entries) geteilte Nachricht(en) ausgewertet. Gefunden:\n" + found.prefix(8).joined(separator: "\n")
    }
}
