import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

/// Nachricht einfügen, Foto/Screenshot wählen oder Datei (PDF) öffnen
struct AddView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var source: Source = .manuell
    @State private var sender = ""
    @State private var photo: PhotosPickerItem?
    @State private var attachment: Attachment?
    @State private var preview: UIImage?
    @State private var showFiles = false
    @State private var result: [Item]?
    /// Was die Nachricht an vorhandenen Terminen verschoben oder abgesagt hat
    @State private var changes: [ChangeMatcher.Record] = []
    @State private var undone: Set<UUID> = []
    @State private var unmatched: [String] = []
    /// Nicht sicher, welcher Termin gemeint ist (nichts geändert)
    @State private var unsure: [String] = []
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            Form {
                if let result {
                    if !changes.isEmpty {
                        Section("Geändert") {
                            ForEach(changes) { r in changeRow(r) }
                        }
                    }
                    if !unsure.isEmpty {
                        Section("Bitte prüfen") {
                            ForEach(Array(unsure.enumerated()), id: \.offset) { _, t in
                                Label(t, systemImage: "questionmark.circle")
                                    .font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                    }
                    if !unmatched.isEmpty {
                        Section {
                            ForEach(Array(unmatched.enumerated()), id: \.offset) { _, t in
                                Label("„\(t)“ fällt aus. In Erinna steht dazu kein offener Termin, also gibt es nichts abzusagen.",
                                      systemImage: "calendar.badge.minus")
                                    .font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                    }
                    if !result.isEmpty || (changes.isEmpty && unmatched.isEmpty && unsure.isEmpty) {
                        Section("Erkannt") {
                            if result.isEmpty {
                                Text("Nichts Erinnerungswürdiges gefunden. Wenn doch etwas drinsteht, trag mit einem KI-Schlüssel in den Einstellungen die bessere Erkennung ein.")
                                    .font(.subheadline).foregroundStyle(.secondary)
                            }
                            ForEach(result) { i in
                                HStack(spacing: 12) {
                                    CategoryBadge(category: i.category, size: 32)
                                    VStack(alignment: .leading) {
                                        Text(i.title).font(.body.weight(.medium))
                                        Text([i.category.label, i.date.map { Day.human($0) }, i.time].compactMap { $0 }.joined(separator: " · "))
                                            .font(.footnote).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                    Section {
                        Button("Noch etwas hinzufügen") { reset() }
                    }
                } else {
                    Section {
                        ZStack(alignment: .topLeading) {
                            if text.isEmpty {
                                Text("Nachricht, Notiz oder Mail hier einfügen …\nz. B. „Ja, wir müssen Reifen wechseln“")
                                    .foregroundStyle(.tertiary)
                                    .padding(.top, 8)
                                    .padding(.leading, 4)
                            }
                            TextEditor(text: $text)
                                .frame(minHeight: 130)
                                .focused($focused)
                        }
                        HStack {
                            PasteButton(payloadType: String.self) { strings in
                                Task { @MainActor in text = strings.joined(separator: "\n") }
                            }
                            .labelStyle(.titleAndIcon)
                            .buttonBorderShape(.capsule)
                            Spacer()
                            Text("🎙️ Diktieren geht über die Tastatur").font(.caption).foregroundStyle(.secondary)
                        }
                    } footer: {
                        Text("Tipp: In WhatsApp Nachricht lange drücken → Kopieren, dann hier Einfügen.")
                    }

                    Section("Woher kommt das?") {
                        Picker("Quelle", selection: $source) {
                            ForEach(Source.pickable) { s in Label(s.rawValue, systemImage: s.symbol).tag(s) }
                        }
                        TextField("Von wem? (optional, z. B. Papa)", text: $sender)
                    }

                    Section {
                        PhotosPicker(selection: $photo, matching: .images) {
                            Label("Foto oder Screenshot wählen", systemImage: "photo.on.rectangle")
                        }
                        Button { showFiles = true } label: {
                            Label("PDF oder Datei öffnen", systemImage: "doc.badge.plus")
                        }
                        if let preview {
                            Image(uiImage: preview).resizable().scaledToFit().frame(maxHeight: 180).clipShape(RoundedRectangle(cornerRadius: 12))
                        } else if let a = attachment {
                            Label(a.filename.isEmpty ? "Datei" : a.filename, systemImage: "doc.fill").foregroundStyle(.secondary)
                        }
                        if attachment != nil {
                            Button("Anhang entfernen", role: .destructive) { attachment = nil; preview = nil; photo = nil }
                        }
                    } header: {
                        Text("Brief, Ticket, Rechnung, Chat-Screenshot")
                    } footer: {
                        Text(Extractor.hasKey ? "Claude liest Fotos und PDFs direkt." : "Ohne KI-Schlüssel liest das iPhone den Text im Bild selbst (offline).")
                    }
                }
            }
            .navigationTitle("Hinzufügen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(result == nil ? "Abbrechen" : "Fertig") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if result == nil {
                        if store.busy {
                            ProgressView()
                        } else {
                            Button("Erkennen") { Task { @MainActor in await run() } }
                                .fontWeight(.semibold)
                                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && attachment == nil)
                        }
                    }
                }
            }
            .onChange(of: photo) { _, item in
                guard let item else { return }
                Task { @MainActor in
                    if let data = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: data) {
                        let small = img.downscaled(maxSide: 2000)
                        preview = small
                        attachment = Attachment(data: small.jpegData(compressionQuality: 0.8) ?? data, mediaType: "image/jpeg", filename: "Foto")
                    }
                }
            }
            .fileImporter(isPresented: $showFiles, allowedContentTypes: [.pdf, .image, .plainText, .text, .zip]) { res in
                guard case .success(let url) = res else { return }
                let ok = url.startAccessingSecurityScopedResource()
                defer { if ok { url.stopAccessingSecurityScopedResource() } }
                guard let data = try? Data(contentsOf: url) else { return }
                let type = UTType(filenameExtension: url.pathExtension)
                // WhatsApp-Export („Chat exportieren“, als .zip oder .txt)
                if type?.conforms(to: .zip) == true || (type?.conforms(to: .text) == true && WhatsAppImport.looksLikeChat(data)) {
                    let name = url.lastPathComponent
                    Task { @MainActor in
                        if let r = await WhatsAppImport.run(data: data, filename: name, store: store, shownInApp: true) {
                            withAnimation {
                                changes = r.changes; undone = []; unmatched = r.unmatched; unsure = r.unsure.map(ChangeMatcher.unsureLine)
                                result = r.created
                            }
                        }
                    }
                    return
                }
                if type?.conforms(to: .pdf) == true {
                    attachment = Attachment(data: data, mediaType: "application/pdf", filename: url.lastPathComponent)
                    preview = nil
                } else if type?.conforms(to: .image) == true, let img = UIImage(data: data) {
                    let small = img.downscaled(maxSide: 2000)
                    preview = small
                    attachment = Attachment(data: small.jpegData(compressionQuality: 0.8) ?? data, mediaType: "image/jpeg", filename: url.lastPathComponent)
                } else if let s = String(data: data, encoding: .utf8) {
                    text = s
                    source = .notizen
                }
            }
            .onAppear { if text.isEmpty { focused = true } }
        }
    }

    private func run() async {
        focused = false
        let src = attachment == nil ? source.rawValue : (attachment?.mediaType == "application/pdf" ? Source.pdf.rawValue : Source.foto.rawValue)
        // Selbst eingetippt oder ausgewählt: kommt immer an, auch wenn Erinna bei diesem Absender sonst leise ist
        let out = await store.ingestOutcome(text: text, source: attachment == nil ? src : (text.isEmpty ? src : source.rawValue), sender: sender,
                                            attachments: attachment.map { [$0] } ?? [], label: attachment?.filename, explicit: true,
                                            shownInApp: true)
        withAnimation {
            changes = out.changes
            undone = []
            unmatched = out.unmatched
            unsure = out.unsureLines
            result = out.created
        }
        UINotificationFeedbackGenerator().notificationOccurred(out.created.isEmpty && out.changes.isEmpty ? .warning : .success)
    }

    /// „Verschoben: 📅 Training“ – „Do · 18:00 statt Di · 18:00“, mit „Rückgängig“
    private func changeRow(_ r: ChangeMatcher.Record) -> some View {
        let t = ChangeMatcher.text(r)
        let isUndone = undone.contains(r.itemId)
        return HStack(spacing: 12) {
            CategoryBadge(category: r.category, size: 32)
            VStack(alignment: .leading) {
                Text(t.title).font(.body.weight(.medium))
                Text(isUndone ? "Rückgängig gemacht" : t.body).font(.footnote).foregroundStyle(.secondary)
            }
            Spacer()
            if !isUndone {
                Button("Rückgängig") {
                    if store.undoChange(r) {
                        withAnimation { _ = undone.insert(r.itemId) }
                    } else {
                        Toast.shared.show("Der Termin wurde inzwischen schon geändert.")
                    }
                }
                .buttonStyle(.borderless)
                .font(.subheadline)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func reset() {
        text = ""; sender = ""; attachment = nil; preview = nil; photo = nil
        withAnimation { result = nil; changes = []; undone = []; unmatched = []; unsure = [] }
    }
}

extension UIImage {
    func downscaled(maxSide: CGFloat) -> UIImage {
        let longest = max(size.width, size.height)
        guard longest > maxSide else { return self }
        let scale = maxSide / longest
        let target = CGSize(width: size.width * scale, height: size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in draw(in: CGRect(origin: .zero, size: target)) }
    }
}
