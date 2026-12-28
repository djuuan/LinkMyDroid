import AppKit
import Foundation
import os
import UniformTypeIdentifiers

private final class URLSlots: @unchecked Sendable {
    private let lock = NSLock()
    private var slots: [URL?]

    init(count: Int) {
        self.slots = Array(repeating: nil, count: count)
    }

    func set(_ index: Int, _ url: URL?) {
        lock.lock()
        slots[index] = url
        lock.unlock()
    }

    func fileURLs() -> [URL] {
        lock.lock()
        defer { lock.unlock() }
        var seen = Set<String>()
        return slots.compactMap { $0 }.filter { $0.isFileURL && seen.insert($0.path).inserted }
    }
}

@objc(ShareViewController)
final class ShareViewController: NSViewController {
    private nonisolated static let logger = Logger(subsystem: "com.kenny.linkmydroid.mac.share", category: "handoff")

    override func loadView() {
        self.view = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 1))
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        collectAndForwardFiles()
    }

    private func collectAndForwardFiles() {
        let items = (extensionContext?.inputItems as? [NSExtensionItem]) ?? []
        let providers = items.flatMap { $0.attachments ?? [] }
            .filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }

        Self.logger.info("SendToPhone invoked with \(providers.count, privacy: .public) file attachment(s)")
        guard !providers.isEmpty else {
            finish()
            return
        }

        let group = DispatchGroup()
        let slots = URLSlots(count: providers.count)

        for (idx, provider) in providers.enumerated() {
            group.enter()
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { coded, error in
                defer { group.leave() }
                if let error {
                    Self.logger.error("loadItem error: \(error.localizedDescription, privacy: .public)")
                }
                let url: URL? = (coded as? URL)
                    ?? (coded as? NSURL) as URL?
                    ?? (coded as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
                slots.set(idx, url)
            }
        }

        group.notify(queue: .main) { [weak self] in
            guard let self else { return }
            let urls = slots.fileURLs()
            guard !urls.isEmpty else {
                Self.logger.error("No usable file URLs resolved")
                self.finish()
                return
            }

            let handoffURL: URL?
            if let direct = ShareHandoff.makeURL(for: urls),
               direct.absoluteString.utf8.count <= 16_384 {
                handoffURL = direct
            } else if let id = try? ShareHandoff.write(paths: urls.map(\.path), home: NSHomeDirectory()),
                      let containerURL = ShareHandoff.makeHandoffURL(id: id) {
                handoffURL = containerURL
            } else {
                handoffURL = ShareHandoff.makeURL(for: urls)
            }

            guard let targetURL = handoffURL else {
                self.finish()
                return
            }

            Self.logger.info("Handing off \(urls.count, privacy: .public) file(s) to LinkMyDroid")
            let cfg = NSWorkspace.OpenConfiguration()
            cfg.activates = false
            Task { @MainActor [weak self] in
                guard let self else { return }
                do {
                    _ = try await NSWorkspace.shared.open(targetURL, configuration: cfg)
                    Self.logger.info("NSWorkspace.open succeeded")
                    self.finish()
                } catch {
                    Self.logger.error("NSWorkspace.open failed: \(error.localizedDescription, privacy: .public); trying extensionContext.open")
                    if let ctx = self.extensionContext {
                        _ = await ctx.open(targetURL)
                    }
                    self.finish()
                }
            }
        }
    }

    private func finish() {
        extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
    }
}
