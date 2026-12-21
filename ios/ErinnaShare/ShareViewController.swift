import UIKit
import UniformTypeIdentifiers

/// „An Erinna“ im Teilen-Menü: Nachrichten aus WhatsApp, Telegram, Instagram, Mail, Notizen,
/// Screenshots, PDFs oder ganze Chat-Exporte. Legt alles in den gemeinsamen Eingang;
/// Erinna wertet es beim nächsten Öffnen aus.
final class ShareViewController: UIViewController {
    private let label = UILabel()
    private let spinner = UIActivityIndicatorView(style: .large)

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor.black.withAlphaComponent(0.25)
        let card = UIView()
        card.backgroundColor = .systemBackground
        card.layer.cornerRadius = 22
        card.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(card)
        label.text = "Wird an Erinna übergeben …"
        label.font = .preferredFont(forTextStyle: .headline)
        label.numberOfLines = 0
        label.textAlignment = .center
        let stack = UIStackView(arrangedSubviews: [spinner, label])
        stack.axis = .vertical
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)
        NSLayoutConstraint.activate([
            card.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            card.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            card.widthAnchor.constraint(equalToConstant: 280),
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 28),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -28),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -20),
        ])
        spinner.startAnimating()
        Task { await collect() }
    }

    private func collect() async {
        let items = (extensionContext?.inputItems as? [NSExtensionItem]) ?? []
        var texts: [String] = []
        var files: [SharedDrop.File] = []
        for item in items {
            if let t = item.attributedContentText?.string, !t.isEmpty { texts.append(t) }
            for p in item.attachments ?? [] {
                if p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier),
                   let url = try? await p.loadItem(forTypeIdentifier: UTType.fileURL.identifier) as? URL,
                   let d = try? Data(contentsOf: url) {
                    files.append(SharedDrop.File(data: d, name: url.lastPathComponent, type: UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"))
                } else if p.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                    if let d = await imageData(p) { files.append(SharedDrop.File(data: d, name: "Bild.jpg", type: "image/jpeg")) }
                } else if p.hasItemConformingToTypeIdentifier(UTType.pdf.identifier),
                          let d = try? await p.loadItem(forTypeIdentifier: UTType.pdf.identifier) as? Data {
                    files.append(SharedDrop.File(data: d, name: "Dokument.pdf", type: "application/pdf"))
                } else if p.hasItemConformingToTypeIdentifier(UTType.url.identifier),
                          let u = try? await p.loadItem(forTypeIdentifier: UTType.url.identifier) as? URL {
                    if u.isFileURL, let d = try? Data(contentsOf: u) {
                        files.append(SharedDrop.File(data: d, name: u.lastPathComponent, type: "application/octet-stream"))
                    } else if !texts.contains(where: { $0.contains(u.absoluteString) }) {
                        texts.append(u.absoluteString)
                    }
                } else if p.hasItemConformingToTypeIdentifier(UTType.plainText.identifier),
                          let t = try? await p.loadItem(forTypeIdentifier: UTType.plainText.identifier) as? String,
                          !texts.contains(t) {
                    texts.append(t)
                }
            }
        }
        let ok = SharedDrop.write(text: texts.joined(separator: "\n\n"), files: files)
        await MainActor.run {
            spinner.stopAnimating()
            label.text = ok ? "✓ Bei Erinna gespeichert.\nÖffne Erinna, dann siehst du, was erkannt wurde."
                            : "Konnte nichts übernehmen."
        }
        try? await Task.sleep(nanoseconds: ok ? 1_300_000_000 : 1_800_000_000)
        await MainActor.run { extensionContext?.completeRequest(returningItems: nil) }
    }

    private func imageData(_ p: NSItemProvider) async -> Data? {
        guard let obj = try? await p.loadItem(forTypeIdentifier: UTType.image.identifier) else { return nil }
        var img: UIImage?
        if let u = obj as? URL, let d = try? Data(contentsOf: u) { img = UIImage(data: d) }
        else if let d = obj as? Data { img = UIImage(data: d) }
        else if let i = obj as? UIImage { img = i }
        guard let image = img else { return nil }
        // verkleinern, damit Screenshots klein bleiben
        let maxSide: CGFloat = 1800
        let s = min(1, maxSide / max(image.size.width, image.size.height))
        let size = CGSize(width: image.size.width * s, height: image.size.height * s)
        let r = UIGraphicsImageRenderer(size: size).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        return r.jpegData(compressionQuality: 0.8)
    }
}

