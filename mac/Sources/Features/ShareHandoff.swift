import Foundation

/// Records file paths inside the sandboxed Share Extension's container and passes only
/// an opaque `linkmydroid://send-files?id=<uuid>` URL to the main LinkMyDroid app.
public enum ShareHandoff {
    public static let scheme = "linkmydroid"
    public static let sendFilesHost = "send-files"
    public static let extensionBundleId = "com.kenny.linkmydroid.mac.share"

    private static let folderName = "ShareHandoff"

    /// Called inside the sandboxed Share Extension (`home` = `NSHomeDirectory()`).
    public static func write(paths: [String], home: String = NSHomeDirectory()) throws -> String {
        let dir = URL(fileURLWithPath: home, isDirectory: true).appendingPathComponent(folderName, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let id = UUID().uuidString
        let file = dir.appendingPathComponent("\(id).json")
        let data = try JSONEncoder().encode(paths)
        try data.write(to: file, options: .atomic)
        return id
    }

    public static func makeHandoffURL(id: String) -> URL? {
        var comps = URLComponents()
        comps.scheme = scheme
        comps.host = sendFilesHost
        comps.queryItems = [URLQueryItem(name: "id", value: id)]
        return comps.url
    }

    /// Backwards-compatible direct URL builder (also used by unit tests).
    public static func makeURL(for fileURLs: [URL]) -> URL? {
        guard !fileURLs.isEmpty else { return nil }
        var comps = URLComponents()
        comps.scheme = scheme
        comps.host = sendFilesHost
        comps.queryItems = fileURLs.map { URLQueryItem(name: "path", value: $0.path) }
        return comps.url
    }

    /// Resolves either container handoff `linkmydroid://send-files?id=<uuid>` or direct `?path=...`.
    public static func extractFileURLs(from url: URL, containerHome: String? = nil) -> [URL] {
        guard url.scheme == scheme,
              url.host == sendFilesHost,
              let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let items = comps.queryItems else { return [] }

        if let id = items.first(where: { $0.name == "id" })?.value,
           UUID(uuidString: id) != nil {
            let extHome = containerHome ?? defaultExtensionContainerHome()
            let file = URL(fileURLWithPath: extHome, isDirectory: true)
                .appendingPathComponent(folderName, isDirectory: true)
                .appendingPathComponent("\(id).json")
            defer { try? FileManager.default.removeItem(at: file) }
            if let data = try? Data(contentsOf: file),
               let paths = try? JSONDecoder().decode([String].self, from: data) {
                return paths.filter { !$0.isEmpty }.map { URL(fileURLWithPath: $0) }
            }
            return []
        }

        return items
            .filter { $0.name == "path" }
            .compactMap { $0.value }
            .filter { !$0.isEmpty }
            .map { URL(fileURLWithPath: $0) }
    }

    public static func defaultExtensionContainerHome() -> String {
        URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
            .appendingPathComponent("Library/Containers/\(extensionBundleId)/Data", isDirectory: true)
            .path
    }
}
