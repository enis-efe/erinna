import SwiftUI
import CoreLocation

/// Einstellungen → Einkaufen unterwegs
struct ShoppingSettingsView: View {
    @EnvironmentObject var store: Store
    @ObservedObject private var radar = ShoppingRadar.shared
    @Environment(\.openURL) private var openURL
    @State private var message: String?

    private var openItems: [Item] {
        store.db.items.filter { ShoppingMatch.isShopping($0) }
            .sorted { ($0.date ?? "9999") < ($1.date ?? "9999") }
    }

    var body: some View {
        Form {
            Section {
                Toggle(isOn: Binding(get: { radar.enabled }, set: { radar.setEnabled($0) })) {
                    Label("Einkaufen unterwegs", systemImage: "cart.fill")
                }
                if radar.enabled {
                    LabeledContent("Stand", value: radar.statusText)
                        .font(.footnote)
                    if radar.authorization == .authorizedWhenInUse || radar.authorization == .denied || radar.authorization == .restricted {
                        Button {
                            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                        } label: {
                            Label("Standort auf „Immer“ stellen", systemImage: "location.fill")
                        }
                        Text("iPhone-Einstellungen → Erinna → Standort → „Immer“. Nur so merkt Erinna den Laden, ohne dass die App offen ist.")
                            .font(.footnote).foregroundStyle(.secondary)
                    } else if radar.authorization == .notDetermined {
                        Button("Standort erlauben") { radar.requestPermission() }
                    }
                }
            } footer: {
                Text("Bist du ein paar Minuten in einem Supermarkt, erinnert Erinna dich an passende Sachen von deiner Liste, z. B. „Wasser für morgen geplant. Schon jetzt mitnehmen?“ Beim Vorbeilaufen kommt nichts. Dein Standort bleibt auf dem iPhone.")
            }

            if radar.enabled {
                Section {
                    ForEach(ShopKind.allCases) { k in
                        Toggle(isOn: Binding(get: { radar.kinds.contains(k) || k == .supermarkt },
                                             set: { on in
                                                 var set = radar.kinds
                                                 if on { set.insert(k) } else if k != .supermarkt { set.remove(k) }
                                                 set.insert(.supermarkt)
                                                 radar.kinds = set
                                             })) {
                            Label(k.label, systemImage: k.symbol)
                        }
                        .disabled(k == .supermarkt)
                    }
                    Picker("Erinnern nach", selection: Binding(get: { radar.dwellMinutes }, set: { radar.dwellMinutes = $0 })) {
                        Text("3 Minuten im Laden").tag(3)
                        Text("5 Minuten im Laden").tag(5)
                        Text("10 Minuten im Laden").tag(10)
                    }
                } header: {
                    Text("Welche Läden?")
                } footer: {
                    Text("Supermärkte jeder Art: Rewe, Edeka, Aldi, Lidl, Penny, Netto, Kaufland, Bio- und internationale Märkte. Im Supermarkt erinnert Erinna auch an Drogerie-Sachen wie Zahnpasta.")
                }

                Section {
                    if openItems.isEmpty {
                        Text("Gerade steht nichts auf deiner Einkaufsliste. Schreibt dir jemand „Bring Milch mit“, landet es hier von selbst.")
                            .font(.callout).foregroundStyle(.secondary)
                    } else {
                        ForEach(openItems) { i in
                            HStack {
                                Text(ShoppingMatch.kind(for: i).emoji)
                                Text(i.title)
                                Spacer()
                                if let d = i.date { Text(ReminderText.dayWord(d, ref: Day.today())).foregroundStyle(.secondary).font(.footnote) }
                            }
                        }
                    }
                } header: {
                    Text("Deine Einkaufsliste")
                }

                Section {
                    Button("So sieht die Erinnerung aus") {
                        radar.sendExample()
                        message = "Kommt in 3 Sekunden. Sperr dafür kurz das iPhone."
                    }
                    if !radar.stores.isEmpty {
                        DisclosureGroup("Läden in deiner Nähe (\(radar.stores.count))") {
                            ForEach(radar.stores) { s in
                                HStack {
                                    Label(s.name, systemImage: s.kind.symbol)
                                    Spacer()
                                    Button("Nie hier") { radar.ignore(store: s.id) }
                                        .font(.footnote).buttonStyle(.borderless)
                                }
                            }
                        }
                    }
                    Button("Ausgeblendete Läden wieder zeigen") { radar.resetIgnored() }
                        .font(.footnote)
                } footer: {
                    Text("Wohnst oder arbeitest du direkt neben einem Laden, merkt Erinna das nach zwei sehr langen Aufenthalten und erinnert dort nicht mehr.")
                }
            }
        }
        .navigationTitle("Einkaufen unterwegs")
        .navigationBarTitleDisplayMode(.inline)
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) {}
        }
    }
}
