import Foundation

/// Wertet aus, was über „An Erinna“ im Teilen-Menü abgelegt wurde (WhatsApp, Telegram, Instagram,
/// Snapchat, Mail, Notizen, Screenshots, PDFs, ganze Chat-Exporte).
enum SharedInbox {
    struct Summary {
        var entries = 0
        var created: [Item] = []
        /// Verschiebungen, Absagen und Unklares, je eine Zeile (für den Hinweis nach dem Auswerten)
        var changeLines: [String] = []
    }

    static var pendingCount: Int { SharedDrop.entries().count }

    @MainActor
    static func drain(store: Store) async -> Summary {
        var sum = Summary()
        for e in SharedDrop.entries() {
            SharedDrop.remove(e.id) // zuerst entfernen, damit nichts doppelt ausgewertet wird
            var attachments: [Attachment] = []
            for f in e.files {
                let lower = f.name.lowercased()
                if lower.hasSuffix(".zip") || (lower.hasSuffix(".txt") && lower.contains("whatsapp")) {
                    if let r = await WhatsAppImport.run(data: f.data, filename: f.name, store: store) {
                        sum.created += r.created
                        sum.changeLines += r.lines.dropFirst(r.created.count)
                        continue
                    }
                }
                if lower.hasSuffix(".txt"), let t = String(data: f.data, encoding: .utf8) {
                    await ingestText(t, store: store, into: &sum); continue
                }
                if f.type.hasPrefix("image/") || f.type == "application/pdf" {
                    attachments.append(Attachment(data: f.data, mediaType: f.type, filename: f.name))
                }
            }
            if !attachments.isEmpty {
                let src = attachments.allSatisfy { $0.mediaType == "application/pdf" } ? Source.pdf.rawValue : Source.foto.rawValue
                let out = await store.ingestOutcome(text: e.text, source: src, attachments: attachments, label: "Geteilter Screenshot")
                sum.created += out.created
                sum.changeLines += out.changeLines
            } else if !e.text.isEmpty {
                await ingestText(e.text, store: store, into: &sum)
            }
            sum.entries += 1
        }
        return sum
    }

    /// Markierte WhatsApp-Nachrichten haben Kopfzeilen wie „[01.12.26, 14:03] Papa: …“ – dann mit Datum je Zeile auswerten.
    @MainActor
    private static func ingestText(_ text: String, store: Store, into sum: inout Summary) async {
        let lines = WhatsAppImport.parse(text)
        if !lines.isEmpty {
            let people = Array(Set(lines.map(\.sender))).sorted().prefix(3).joined(separator: ", ")
            // gezielt ausgewählte Nachrichten: kommen immer an
            if let r = await WhatsAppImport.run(data: Data(text.utf8), filename: "WhatsApp Chat - \(people).txt", store: store,
                                                incremental: false, explicit: true) {
                sum.created += r.created
                sum.changeLines += r.lines.dropFirst(r.created.count)
            }
            return
        }
        let out = await store.ingestOutcome(text: text, source: "Geteilt")
        sum.created += out.created
        sum.changeLines += out.changeLines
    }
}
