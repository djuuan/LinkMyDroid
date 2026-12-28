import AppKit

/// Hands the files picked in the sandboxed Share Extension to the main app. The paths travel on a
/// private pasteboard and the `linkmydroid://send-files?id=<uuid>` URL only names it, because any
/// web page can open a `linkmydroid://` URL.
public enum ShareHandoff {
    public static let scheme = "linkmydroid"
    public static let sendFilesHost = "send-files"

    private static func pasteboard(id: UUID) -> NSPasteboard {
        NSPasteboard(name: .init("com.kenny.linkmydroid.handoff.\(id.uuidString)"))
    }

    /// Called in the Share Extension. Returns the URL to open, or nil if the paths could not be stored.
    public static func write(_ fileURLs: [URL]) -> URL? {
        let id = UUID()
        let board = pasteboard(id: id)
        board.clearContents()
        guard !fileURLs.isEmpty,
              let data = try? JSONEncoder().encode(fileURLs.map(\.path)),
              board.setData(data, forType: .string) else { return nil }
        return URL(string: "\(scheme)://\(sendFilesHost)?id=\(id.uuidString)")
    }

    /// Called in the main app. Each handoff can be read once.
    public static func read(_ url: URL) -> [URL] {
        guard url.scheme == scheme,
              url.host == sendFilesHost,
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              let id = items.first(where: { $0.name == "id" })?.value.flatMap(UUID.init(uuidString:)) else { return [] }
        let board = pasteboard(id: id)
        defer { board.releaseGlobally() }
        guard let data = board.data(forType: .string),
              let paths = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return paths.map { URL(fileURLWithPath: $0) }
    }
}
