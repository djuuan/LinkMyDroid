import AppKit
import Foundation

@MainActor
@Observable
public final class MediaManager {
    public var state: MediaStatePayload = .idle
    public private(set) var stateReceivedAt = Date()
    public var artworkImage: NSImage?

    public var onSendCommand: ((MediaCommandPayload) -> Void)?

    public init() {}

    public func handleMediaState(_ next: MediaStatePayload) {
        let artChanged = next.artworkB64 != state.artworkB64
        state = next
        stateReceivedAt = Date()
        if artChanged {
            if let b64 = next.artworkB64, let data = Data(base64Encoded: b64) {
                artworkImage = NSImage(data: data)
            } else {
                artworkImage = nil
            }
        }
    }

    public func togglePlayPause() { send("toggle") }
    public func nextTrack() { send("next") }
    public func previousTrack() { send("prev") }
    public func seek(to ms: Int64) { send("seek", value: ms) }
    public func setVolume(_ level: Int) { send("volume", value: Int64(level)) }

    private func send(_ action: String, value: Int64? = nil) {
        onSendCommand?(MediaCommandPayload(action: action, value: value))
    }
}
