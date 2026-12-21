import Foundation
import CoreLocation
import MapKit
import UserNotifications
import UIKit

/// Ein beobachteter Laden (nur auf dem iPhone gespeichert)
struct WatchedStore: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var kind: ShopKind
    var latitude: Double
    var longitude: Double
    var radius: Double

    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
    var location: CLLocation { CLLocation(latitude: latitude, longitude: longitude) }
}

/// „Einkaufen unterwegs“: Erinna merkt, wenn du in einem Supermarkt (oder Drogerie/Apotheke) bist, und erinnert erst,
/// wenn du ein paar Minuten drin bist (nicht beim Vorbeilaufen) an passende Sachen von deiner Liste.
///
/// So funktioniert es (akkuschonend, alles bleibt auf dem iPhone):
/// 1. Nur wenn es offene Einkaufs-Sachen gibt, beobachtet Erinna die nächsten Läden (iOS erlaubt höchstens 20 Orte).
/// 2. Grobe Ortswechsel (ca. 500 m) wecken Erinna, dann sucht sie die Läden in der Nähe neu (Apple Karten).
/// 3. Betrittst du einen Laden, plant Erinna die Mitteilung in X Minuten und prüft kurz genauer, ob du drin bleibst.
///    Gehst du vorher wieder raus, wird sie gelöscht.
@MainActor
final class ShoppingRadar: NSObject, ObservableObject {
    static let shared = ShoppingRadar()

    // Einstellungen
    private static let enabledKey = "erinna.shop.enabled"
    private static let kindsKey = "erinna.shop.kinds"
    private static let dwellKey = "erinna.shop.dwellMinutes"
    private static let storesKey = "erinna.shop.stores"
    private static let enteredKey = "erinna.shop.entered"

    @Published private(set) var enabled = UserDefaults.standard.bool(forKey: ShoppingRadar.enabledKey)
    @Published private(set) var stores: [WatchedStore] = []
    @Published private(set) var authorization: CLAuthorizationStatus = .notDetermined
    @Published private(set) var lastSearch: Date?
    @Published private(set) var active = false

    var kinds: Set<ShopKind> {
        get {
            let raw = UserDefaults.standard.stringArray(forKey: Self.kindsKey) ?? [ShopKind.supermarkt.rawValue, ShopKind.drogerie.rawValue]
            return Set(raw.compactMap(ShopKind.init(rawValue:)))
        }
        set {
            UserDefaults.standard.set(newValue.map(\.rawValue).sorted(), forKey: Self.kindsKey)
            objectWillChange.send()
            lastSearchCenter = nil // neue Auswahl: Läden in der Nähe neu suchen
            refresh(force: true)
        }
    }

    var dwellMinutes: Int {
        get { let v = UserDefaults.standard.integer(forKey: Self.dwellKey); return v > 0 ? v : 5 }
        set { UserDefaults.standard.set(newValue, forKey: Self.dwellKey); objectWillChange.send() }
    }

    private let manager = CLLocationManager()
    private let memory = ShoppingMemory()
    private var lastSearchCenter: CLLocation?
    private var searching = false
    /// Läden, in denen du gerade bist, und seit wann (überlebt einen Neustart der App im Hintergrund)
    private var entered: [String: Double] {
        get { UserDefaults.standard.dictionary(forKey: Self.enteredKey) as? [String: Double] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: Self.enteredKey) }
    }
    private var confirmUntil: Date?
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid

    static let searchRadius: CLLocationDistance = 1500
    static let maxRegions = 18
    static let notificationPrefix = "shop-"

    private override init() {
        super.init()
        if let data = UserDefaults.standard.data(forKey: Self.storesKey),
           let list = try? JSONDecoder().decode([WatchedStore].self, from: data) {
            stores = list
        }
    }

    // MARK: Start

    /// Beim Start der App aufrufen (auch wenn iOS Erinna wegen eines Ortes im Hintergrund startet)
    func activate() {
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        manager.pausesLocationUpdatesAutomatically = true
        manager.activityType = .other
        authorization = manager.authorizationStatus
        refresh()
    }

    var hasAlways: Bool { authorization == .authorizedAlways }

    /// Schalter an/aus. An: erst „Beim Verwenden“, dann „Immer“ erfragen (für den Hintergrund nötig).
    func setEnabled(_ on: Bool) {
        enabled = on
        UserDefaults.standard.set(on, forKey: Self.enabledKey)
        if on {
            requestPermission()
        }
        refresh(force: true)
    }

    func requestPermission() {
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse: manager.requestAlwaysAuthorization()
        default: break
        }
    }

    /// Nach jeder Änderung an den Einträgen: beobachten, wenn es etwas zu besorgen gibt, sonst alles aus (Akku)
    func refresh(force: Bool = false) {
        // Nach einem Neustart vor dem ersten Entsperren sind Einstellungen und Einträge noch nicht lesbar:
        // dann nichts abschalten, sondern beim nächsten Mal entscheiden
        guard UIApplication.shared.isProtectedDataAvailable else { return }
        let stored = UserDefaults.standard.bool(forKey: Self.enabledKey)
        if stored != enabled { enabled = stored }
        if stores.isEmpty, let data = UserDefaults.standard.data(forKey: Self.storesKey),
           let list = try? JSONDecoder().decode([WatchedStore].self, from: data) {
            stores = list
        }
        let items = Store.shared.db.items
        let want = enabled && hasAlways && CLLocationManager.isMonitoringAvailable(for: CLCircularRegion.self)
            && ShoppingMatch.anythingToWatch(items: items, kinds: kinds, today: Day.today())
        if want {
            if !active || force {
                manager.startMonitoringSignificantLocationChanges()
                active = true
                manager.requestLocation() // einmal Standort, damit die Läden in der Nähe gesucht werden
            }
        } else if active || force {
            stopAll()
        }
    }

    private func stopAll() {
        manager.stopMonitoringSignificantLocationChanges()
        manager.stopUpdatingLocation()
        for r in manager.monitoredRegions where r.identifier.hasPrefix("erinna-shop-") { manager.stopMonitoring(for: r) }
        active = false
        entered = [:]
    }

    // MARK: Läden in der Nähe suchen

    private func searchStores(around location: CLLocation) async {
        guard !searching else { return }
        if let last = lastSearchCenter, last.distance(from: location) < 700, !stores.isEmpty { return }
        searching = true
        defer { searching = false }

        var found: [WatchedStore] = []
        var categories: [MKPointOfInterestCategory] = [.foodMarket]
        if kinds.contains(.apotheke) { categories.append(.pharmacy) }
        let poi = MKLocalPointsOfInterestRequest(center: location.coordinate, radius: Self.searchRadius)
        poi.pointOfInterestFilter = MKPointOfInterestFilter(including: categories)
        if let r = try? await MKLocalSearch(request: poi).start() {
            found += r.mapItems.compactMap { store(from: $0) }
        }
        // Zusätzlich nach Namen suchen: nicht jeder Markt ist bei Apple als Lebensmittelgeschäft eingetragen
        var queries = ["Supermarkt"]
        if kinds.contains(.drogerie) { queries.append("Drogerie") }
        for q in queries {
            let req = MKLocalSearch.Request()
            req.naturalLanguageQuery = q
            req.region = MKCoordinateRegion(center: location.coordinate, latitudinalMeters: Self.searchRadius * 2, longitudinalMeters: Self.searchRadius * 2)
            req.resultTypes = .pointOfInterest
            if let r = try? await MKLocalSearch(request: req).start() {
                found += r.mapItems.compactMap { store(from: $0) }
            }
        }

        // Doppelte raus, gewünschte Arten, ignorierte Läden weg, die nächsten zuerst
        var seen = Set<String>()
        let ignored = memory.ignored
        let nearest = found
            .filter { kinds.contains($0.kind) && !ignored.contains($0.id) && seen.insert($0.id).inserted }
            .sorted { $0.location.distance(from: location) < $1.location.distance(from: location) }
            .prefix(Self.maxRegions)
        stores = Array(nearest)
        lastSearchCenter = location
        lastSearch = Date()
        if let data = try? JSONEncoder().encode(stores) { UserDefaults.standard.set(data, forKey: Self.storesKey) }
        monitorStores()
    }

    private func store(from item: MKMapItem) -> WatchedStore? {
        let c = item.placemark.coordinate
        guard CLLocationCoordinate2DIsValid(c) else { return nil }
        let name = item.name ?? "Laden"
        let kind = ShoppingMatch.storeKind(name: name, category: item.pointOfInterestCategory?.rawValue)
        // gleiche ID für denselben Laden (Name + ca. 10 m genaue Lage)
        let id = "erinna-shop-" + String(format: "%.4f,%.4f-", c.latitude, c.longitude) + String(name.lowercased().filter { $0.isLetter }.prefix(16))
        return WatchedStore(id: id, name: name, kind: kind, latitude: c.latitude, longitude: c.longitude, radius: 80)
    }

    private func monitorStores() {
        let wanted = Set(stores.map(\.id))
        for r in manager.monitoredRegions where r.identifier.hasPrefix("erinna-shop-") && !wanted.contains(r.identifier) {
            manager.stopMonitoring(for: r)
        }
        let have = Set(manager.monitoredRegions.map(\.identifier))
        for s in stores where !have.contains(s.id) {
            let region = CLCircularRegion(center: s.coordinate, radius: min(s.radius, manager.maximumRegionMonitoringDistance), identifier: s.id)
            region.notifyOnEntry = true
            region.notifyOnExit = true
            manager.startMonitoring(for: region)
        }
    }

    // MARK: Betreten und Verlassen

    fileprivate func didEnter(_ id: String) {
        guard enabled, let store = stores.first(where: { $0.id == id }) else { return }
        let now = Date()
        var e = entered
        e[id] = now.timeIntervalSince1970
        entered = e

        // Ruhezeit (abends/nachts) und kurz hintereinander: nichts melden
        let quiet = ReminderPlanner.quiet(Store.shared.db.settings)
        let hour = Day.cal.component(.hour, from: now)
        guard hour >= quiet.end && hour < quiet.start, memory.mayNotify(store: id, now: now) else { return }

        let today = Day.today()
        let items = ShoppingMatch.candidates(items: Store.shared.db.items, store: store.kind, today: today,
                                             alreadyToday: memory.notifiedToday(today: today))
        guard !items.isEmpty else { return }

        let text = ShoppingMatch.notification(store: store.name, kind: store.kind, items: items, today: today)
        let c = UNMutableNotificationContent()
        c.title = text.title
        c.body = text.body
        c.sound = .default
        c.interruptionLevel = .active
        c.categoryIdentifier = NotifyCategory.shopping
        c.threadIdentifier = NotifyGroup.einkauf.threadId
        c.userInfo = ["itemIds": items.map { $0.id.uuidString }, "storeId": id]
        c.relevanceScore = 0.9
        let dwell = TimeInterval(dwellMinutes * 60)
        let request = UNNotificationRequest(identifier: Self.notificationPrefix + id, content: c,
                                            trigger: UNTimeIntervalNotificationTrigger(timeInterval: dwell, repeats: false))
        UNUserNotificationCenter.current().add(request)
        memory.didNotify(store: id, items: items.map(\.id), now: now, today: today)

        // Ein paar Minuten genauer hinschauen, ob du wirklich drin bleibst
        confirmUntil = now.addingTimeInterval(dwell + 60)
        beginBackgroundTime()
        manager.allowsBackgroundLocationUpdates = hasBackgroundLocationMode
        manager.showsBackgroundLocationIndicator = false
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        manager.distanceFilter = 10
        manager.startUpdatingLocation()
    }

    fileprivate func didExit(_ id: String) {
        var e = entered
        if let since = e[id] {
            let stay = Date().timeIntervalSince1970 - since
            memory.recordStay(store: id, duration: stay)
            if stay < TimeInterval(dwellMinutes * 60) { cancel(store: id) } // nur vorbeigelaufen
        }
        e[id] = nil
        entered = e
    }

    /// Mitteilung zurücknehmen, wenn du doch nicht im Laden warst
    private func cancel(store id: String) {
        let key = Self.notificationPrefix + id
        Task { @MainActor in
            let center = UNUserNotificationCenter.current()
            guard let pending = await center.pendingNotificationRequests().first(where: { $0.identifier == key }) else { return }
            let ids = (pending.content.userInfo["itemIds"] as? [String] ?? []).compactMap { UUID(uuidString: $0) }
            center.removePendingNotificationRequests(withIdentifiers: [key])
            ShoppingMemory().undo(store: id, items: ids)
        }
    }

    fileprivate func didUpdate(_ location: CLLocation) {
        // Genau prüfen, ob du noch im Laden bist
        if let until = confirmUntil {
            if location.horizontalAccuracy > 0 && location.horizontalAccuracy <= 100 {
                for (id, _) in entered {
                    guard let s = stores.first(where: { $0.id == id }) else { continue }
                    if location.distance(from: s.location) > s.radius + 60 {
                        cancel(store: id)
                        var e = entered
                        e[id] = nil
                        entered = e
                    }
                }
            }
            if Date() > until || entered.isEmpty { stopConfirming() }
        }
        // Weit genug gefahren: Läden in der Nähe neu suchen
        if active {
            Task { @MainActor in await self.searchStores(around: location) }
        }
    }

    private func stopConfirming() {
        confirmUntil = nil
        manager.stopUpdatingLocation()
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        manager.distanceFilter = kCLDistanceFilterNone
        endBackgroundTime()
    }

    private var hasBackgroundLocationMode: Bool {
        (Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String] ?? []).contains("location")
    }

    private func beginBackgroundTime() {
        guard backgroundTask == .invalid else { return }
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "erinna-shop") { [weak self] in
            Task { @MainActor in self?.endBackgroundTime() }
        }
    }

    private func endBackgroundTime() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }

    // MARK: Für die Einstellungen

    /// „Nicht hier erinnern“ (aus der Mitteilung oder den Einstellungen)
    func ignore(store id: String) {
        memory.ignore(store: id)
        stores.removeAll { $0.id == id }
        if let data = try? JSONEncoder().encode(stores) { UserDefaults.standard.set(data, forKey: Self.storesKey) }
        for r in manager.monitoredRegions where r.identifier == id { manager.stopMonitoring(for: r) }
    }

    func resetIgnored() {
        memory.resetIgnored()
        lastSearchCenter = nil
        refresh(force: true)
    }

    /// So sieht es aus (Beispiel-Mitteilung in 3 Sekunden)
    func sendExample() {
        let today = Day.today()
        let sample = ShoppingMatch.candidates(items: Store.shared.db.items, store: .supermarkt, today: today, horizonDays: 7)
        var items = sample
        if items.isEmpty {
            var w = Item(type: .task, category: .einkauf, title: "Wasser holen", source: "Manuell")
            w.date = Day.add(today, 1)
            items = [w]
        }
        let text = ShoppingMatch.notification(store: stores.first(where: { $0.kind == .supermarkt })?.name ?? "REWE", kind: .supermarkt,
                                              items: Array(items.prefix(sample.isEmpty ? 1 : 4)), today: today)
        let c = UNMutableNotificationContent()
        c.title = text.title
        c.body = text.body
        c.sound = .default
        c.categoryIdentifier = NotifyCategory.shopping
        c.threadIdentifier = NotifyGroup.einkauf.threadId
        c.userInfo = ["itemIds": sample.prefix(4).map { $0.id.uuidString }]
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "test-shop-\(UUID().uuidString)", content: c,
                                                                    trigger: UNTimeIntervalNotificationTrigger(timeInterval: 3, repeats: false)))
    }

    var statusText: String {
        if !enabled { return "Aus" }
        switch authorization {
        case .notDetermined: return "Standort noch nicht erlaubt"
        case .denied, .restricted: return "Standort ist in den iPhone-Einstellungen aus"
        case .authorizedWhenInUse: return "Bitte Standort „Immer“ erlauben"
        default: break
        }
        if !active { return "Bereit: Sobald etwas auf deiner Einkaufsliste steht, achtet Erinna auf Läden." }
        return stores.isEmpty ? "Sucht Läden in deiner Nähe …" : "Achtet auf \(stores.count) Läden in deiner Nähe"
    }
}

// MARK: - Standort-Ereignisse (kommen auf dem Hauptthread an)

extension ShoppingRadar: CLLocationManagerDelegate {
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            ShoppingRadar.shared.authorization = status
            // nach „Beim Verwenden“ gleich nach „Immer“ fragen (iOS zeigt das nur einmal)
            if status == .authorizedWhenInUse && ShoppingRadar.shared.enabled { ShoppingRadar.shared.requestPermission() }
            ShoppingRadar.shared.refresh(force: true)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didEnterRegion region: CLRegion) {
        let id = region.identifier
        guard id.hasPrefix("erinna-shop-") else { return }
        Task { @MainActor in ShoppingRadar.shared.didEnter(id) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didExitRegion region: CLRegion) {
        let id = region.identifier
        guard id.hasPrefix("erinna-shop-") else { return }
        Task { @MainActor in ShoppingRadar.shared.didExit(id) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let last = locations.last else { return }
        Task { @MainActor in ShoppingRadar.shared.didUpdate(last) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // z. B. kein GPS im Moment: beim nächsten Ortswechsel klappt es wieder
    }

    nonisolated func locationManager(_ manager: CLLocationManager, monitoringDidFailFor region: CLRegion?, withError error: Error) {
        // Ort konnte nicht beobachtet werden (z. B. zu viele Orte): beim nächsten Suchen neu versuchen
    }
}
