import CoreGraphics
import Foundation

/// The phone as one more display of this Mac. The user starts it here and says yes on the phone each time.
@MainActor
@Observable
public final class PhoneDisplayManager {
    enum State { case off, asking, live }
    private(set) var state = State.off
    /// Why it could not start, or ended by itself.
    public var lastError: String?

    var onRequest: ((ScreenRequestPayload) -> Void)?

    @ObservationIgnored private var sender: PhoneDisplaySender?
    @ObservationIgnored private var patience: Task<Void, Never>?
    /// Keeps macOS from slowing us down while our own window is closed or covered.
    @ObservationIgnored private var activity: NSObjectProtocol?

    public var isRunning: Bool { state != .off }

    func start(pairingKey: Data) {
        guard !isRunning else { return }
        lastError = nil
        guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else {
            lastError = "To send the display to your phone, turn on LinkMyDroid in System Settings ▸ Privacy & Security ▸ Screen & System Audio Recording. Then quit LinkMyDroid and open it again."
            return
        }
        state = .asking
        activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical], reason: "Showing a display on the phone")
        let salt = Data((0..<16).map { _ in UInt8.random(in: .min ... .max) })
        let sender = PhoneDisplaySender(key: ScreenShareWire.sessionKey(pairingKey: pairingKey, salt: salt))
        sender.onReady = { [weak self, weak sender] port in
            Task { @MainActor in
                if let self, sender === self.sender { self.onRequest?(.start(port: port, salt: salt)) }
            }
        }
        sender.onLive = { [weak self, weak sender] in
            Task { @MainActor in
                guard let self, sender === self.sender else { return }
                self.patience?.cancel()
                self.state = .live
            }
        }
        sender.onEnd = { [weak self, weak sender] problem in
            Task { @MainActor in if let self, sender === self.sender { self.end(problem) } }
        }
        self.sender = sender
        sender.start()
        patience = Task { // as long as the phone's notification stays (`SCREEN_ASK_MS`)
            try? await Task.sleep(for: .seconds(90))
            if !Task.isCancelled, state == .asking { end("LinkMyDroid's notification on your phone wasn't tapped in time.") }
        }
    }

    public func stop() {
        end(nil)
    }

    private func end(_ problem: String?) {
        if state == .asking { onRequest?(.cancel) }
        patience?.cancel()
        sender?.stop()
        sender = nil
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        lastError = problem
        state = .off
    }
}
