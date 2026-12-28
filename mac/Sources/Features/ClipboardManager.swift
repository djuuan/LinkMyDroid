import AppKit
import Foundation

public struct ClipboardEntry: Identifiable, Sendable {
    public enum Kind: Sendable {
        case text(String)
        case image(Data, String) // png/jpeg bytes, mime
    }
    public let id: String
    public let kind: Kind
    public let sha256: String
    public let timestamp: Date
    public let fromPhone: Bool
}

@MainActor
@Observable
public final class ClipboardManager {
    public var history: [ClipboardEntry] = []
    public var autoSyncEnabled: Bool = true

    private var timer: Timer?
    private var lastChangeCount: Int = NSPasteboard.general.changeCount
    private var suppressedHash: String?
    private var suppressedUntil: Date = .distantPast
    private let maxEntries = 50
    private let maxImageBytes = 1_500_000

    public var onSendText: ((ClipboardTextPayload) -> Void)?
    public var onSendImage: ((ClipboardImageMeta, Data) -> Void)?

    public init() {}

    public func startWatching() {
        stopWatching()
        lastChangeCount = NSPasteboard.general.changeCount
        timer = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.checkPasteboard()
            }
        }
    }

    public func stopWatching() {
        timer?.invalidate()
        timer = nil
    }

    public func checkPasteboard() {
        guard autoSyncEnabled else { return }
        let pb = NSPasteboard.general
        guard pb.changeCount != lastChangeCount else { return }
        lastChangeCount = pb.changeCount

        if let text = pb.string(forType: .string), !text.isEmpty {
            let hash = Data(text.utf8).lmdSha256Hex
            if isSuppressed(hash) { return }
            let now = Date()
            let id = UUID().uuidString
            let payload = ClipboardTextPayload(
                id: id,
                text: text,
                sha256: hash,
                ts: Int64(now.timeIntervalSince1970 * 1000)
            )
            record(ClipboardEntry(id: id, kind: .text(text), sha256: hash, timestamp: now, fromPhone: false))
            onSendText?(payload)
            return
        }

        if let imgData = extractPNG(from: pb), imgData.count <= maxImageBytes {
            let hash = imgData.lmdSha256Hex
            if isSuppressed(hash) { return }
            let now = Date()
            let id = UUID().uuidString
            let meta = ClipboardImageMeta(
                id: id,
                mime: "image/png",
                sha256: hash,
                ts: Int64(now.timeIntervalSince1970 * 1000)
            )
            record(ClipboardEntry(id: id, kind: .image(imgData, "image/png"), sha256: hash, timestamp: now, fromPhone: false))
            onSendImage?(meta, imgData)
        }
    }

    public func handleIncomingText(_ payload: ClipboardTextPayload) {
        suppressedHash = payload.sha256
        suppressedUntil = Date().addingTimeInterval(3.0)

        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(payload.text, forType: .string)
        lastChangeCount = pb.changeCount

        let ts = Date(timeIntervalSince1970: Double(payload.ts) / 1000.0)
        record(ClipboardEntry(id: payload.id, kind: .text(payload.text), sha256: payload.sha256, timestamp: ts, fromPhone: true))
    }

    public func handleIncomingImage(meta: ClipboardImageMeta, data: Data) {
        suppressedHash = meta.sha256
        suppressedUntil = Date().addingTimeInterval(3.0)

        if let img = NSImage(data: data) {
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.writeObjects([img])
            lastChangeCount = pb.changeCount
        }
        let ts = Date(timeIntervalSince1970: Double(meta.ts) / 1000.0)
        record(ClipboardEntry(id: meta.id, kind: .image(data, meta.mime), sha256: meta.sha256, timestamp: ts, fromPhone: true))
    }

    public func copyEntry(_ entry: ClipboardEntry) {
        switch entry.kind {
        case .text(let s):
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(s, forType: .string)
            lastChangeCount = pb.changeCount
        case .image(let data, _):
            copyImage(data)
        }
    }

    /// Mac clipboard only: recording the change count stops the watcher from syncing it back to the phone.
    @discardableResult
    public func copyImage(_ data: Data) -> Bool {
        guard let img = NSImage(data: data) else { return false }
        let pb = NSPasteboard.general
        pb.clearContents()
        let copied = pb.writeObjects([img])
        lastChangeCount = pb.changeCount
        return copied
    }

    public func clearHistory() {
        history.removeAll()
    }

    private func record(_ entry: ClipboardEntry) {
        if history.first?.sha256 == entry.sha256 { return }
        history.insert(entry, at: 0)
        if history.count > maxEntries {
            history.removeLast(history.count - maxEntries)
        }
    }

    private func isSuppressed(_ hash: String) -> Bool {
        if let suppressedHash, suppressedHash == hash, Date() < suppressedUntil {
            return true
        }
        return false
    }

    private func extractPNG(from pb: NSPasteboard) -> Data? {
        if let png = pb.data(forType: .png) { return png }
        if let tiff = pb.data(forType: .tiff),
           let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            return png
        }
        return nil
    }
}
