import Foundation
import Security

/// Übergabe zwischen „An Erinna“ (Teilen-Menü) und der App.
/// Mit App-Gruppe (Store-Version) über einen gemeinsamen Ordner, sonst über den gemeinsamen Schlüsselbund.
/// Diese Datei liegt gleich in Erinna/ und ErinnaShare/.
enum SharedDrop {
    static let group = "group.com.efeg.erinna"
    static let service = "app.erinna.share"

    struct File { var data: Data; var name: String; var type: String }
    struct Entry { var id: String; var text: String; var files: [File] }

    private static var folder: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?.appendingPathComponent("Inbox", isDirectory: true)
    }

    // MARK: Schreiben (Teilen-Menü)

    static func write(text: String, files: [File]) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty || !files.isEmpty else { return false }
        let id = "\(Int(Date().timeIntervalSince1970 * 1000))-\(UUID().uuidString.prefix(6))"
        let json: [String: Any] = ["id": id, "text": t,
                                   "files": files.map { ["name": $0.name, "type": $0.type, "data": $0.data.base64EncodedString()] }]
        guard let d = try? JSONSerialization.data(withJSONObject: json) else { return false }
        if let f = folder {
            do {
                try FileManager.default.createDirectory(at: f, withIntermediateDirectories: true)
                try d.write(to: f.appendingPathComponent(id + ".json"), options: .atomic)
                return true
            } catch {}
        }
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: id, kSecValueData as String: d,
                                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock]
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }

    // MARK: Lesen (App)

    static func entries() -> [Entry] {
        var out: [Entry] = []
        if let f = folder, let files = try? FileManager.default.contentsOfDirectory(at: f, includingPropertiesForKeys: nil) {
            for u in files where u.pathExtension == "json" {
                if let d = try? Data(contentsOf: u), let e = decode(d) { out.append(e) }
            }
        }
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecMatchLimit as String: kSecMatchLimitAll, kSecReturnAttributes as String: true,
                                kSecReturnData as String: true]
        var res: CFTypeRef?
        if SecItemCopyMatching(q as CFDictionary, &res) == errSecSuccess, let arr = res as? [[String: Any]] {
            for a in arr { if let d = a[kSecValueData as String] as? Data, let e = decode(d) { out.append(e) } }
        }
        return out.sorted { $0.id < $1.id }
    }

    static func remove(_ id: String) {
        if let f = folder { try? FileManager.default.removeItem(at: f.appendingPathComponent(id + ".json")) }
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: id]
        SecItemDelete(q as CFDictionary)
    }

    private static func decode(_ d: Data) -> Entry? {
        guard let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let id = j["id"] as? String else { return nil }
        let files = ((j["files"] as? [[String: String]]) ?? []).compactMap { m -> File? in
            guard let b = m["data"], let data = Data(base64Encoded: b) else { return nil }
            return File(data: data, name: m["name"] ?? "Datei", type: m["type"] ?? "")
        }
        return Entry(id: id, text: (j["text"] as? String) ?? "", files: files)
    }
}
