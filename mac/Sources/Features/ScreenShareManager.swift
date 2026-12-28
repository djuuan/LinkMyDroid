import AVFoundation
import AppKit
import SwiftUI

/// The phone's screen in a window of ours, sent by Android's own screen recording instead of scrcpy. The
/// user says yes on the phone each time.
@MainActor
@Observable
public final class ScreenShareManager: NSObject, NSWindowDelegate {
    enum State { case closed, asking, live, declined, noAnswer, ended }
    private(set) var state = State.closed
    /// The user clicks here, but the phone doesn't let us do that yet; it shows how to change it.
    private(set) var controlOff = false
    /// Why a share could not even be asked for.
    public var lastError: String?

    var onRequest: ((ScreenRequestPayload) -> Void)?
    var onAskAgain: (() -> Void)?

    @ObservationIgnored private var window: NSWindow?
    @ObservationIgnored private let view = ScreenShareView()
    @ObservationIgnored private var receiver: ScreenShareReceiver?
    @ObservationIgnored private var patience: Task<Void, Never>?

    public var isRunning: Bool { state == .asking || state == .live }

    public var statusMessage: String {
        switch state {
        case .closed: return "Ready"
        case .live: return "Showing phone screen"
        default: return message?.title ?? ""
        }
    }

    var message: (title: String, detail: String)? {
        switch state {
        case .closed, .live: return nil
        case .asking: return ("Say yes on your phone", "Tap LinkMyDroid's notification there, then choose to share.")
        case .declined: return ("Not shared", "You chose not to share the screen on your phone.")
        case .noAnswer: return ("No answer from your phone", "LinkMyDroid's notification there wasn't tapped in time.")
        case .ended: return ("Sharing ended", "It was stopped on your phone, the phone was locked, or it left the Wi-Fi.")
        }
    }

    /// Asks the phone, or shows the window again when a share is open already.
    func start(phoneName: String, pairingKey: Data) {
        lastError = nil
        if !isRunning { ask(pairingKey: pairingKey) }
        showWindow(title: phoneName)
    }

    public func stop() {
        window?.close()
    }

    /// The phone's answer, when it isn't the picture itself.
    func handleState(_ answer: String) {
        switch answer {
        case "declined": if state == .asking { end(as: .declined) }
        case "controlOff": controlOff = state == .live
        case "controlOn": controlOff = false
        default: break
        }
    }

    func send(_ command: ScreenShareWire.Command) {
        receiver?.send(command)
    }

    /// Android would ask again for a new session, so a running one only restarts the phone's encoder.
    func refresh() {
        if state == .live { receiver?.send(.refresh) } else if state != .asking { onAskAgain?() }
    }

    private func ask(pairingKey: Data) {
        end()
        state = .asking
        let salt = Data((0..<16).map { _ in UInt8.random(in: .min ... .max) })
        let renderer = view.video.sampleBufferRenderer
        renderer.flush(removingDisplayedImage: true)
        let receiver = ScreenShareReceiver(key: ScreenShareWire.sessionKey(pairingKey: pairingKey, salt: salt), renderer: renderer)
        receiver.onReady = { [weak self, weak receiver] port in
            Task { @MainActor in
                if let self, receiver === self.receiver { self.onRequest?(.start(port: port, salt: salt)) }
            }
        }
        receiver.onSize = { [weak self, weak receiver] size in
            Task { @MainActor in if let self, receiver === self.receiver { self.fit(size) } }
        }
        receiver.onEnd = { [weak self, weak receiver] in
            Task { @MainActor in if let self, receiver === self.receiver { self.end(as: .ended) } }
        }
        self.receiver = receiver
        receiver.start()
        patience = Task { // as long as the phone's notification stays (`SCREEN_ASK_MS`)
            try? await Task.sleep(for: .seconds(90))
            if !Task.isCancelled, state == .asking { end(as: .noAnswer) }
        }
    }

    private func end(as next: State = .closed) {
        if state == .asking { onRequest?(.cancel) }
        patience?.cancel()
        receiver?.stop()
        receiver = nil
        view.picture = nil
        controlOff = false
        state = next
    }

    // MARK: - Window

    public func windowWillClose(_ notification: Notification) {
        end()
        window = nil
    }

    private func fit(_ size: CGSize) {
        patience?.cancel()
        state = .live
        view.picture = size
        guard let window, let screen = window.screen ?? NSScreen.main else { return }
        window.contentAspectRatio = size
        // Keep the height across folding and turning, as far as the screen is wide enough.
        let room = screen.visibleFrame
        let height = min(window.contentLayoutRect.height, (room.width - 40) * size.height / size.width)
        var frame = window.frameRect(forContentRect: NSRect(x: 0, y: 0, width: height * size.width / size.height, height: height))
        frame.origin = NSPoint(
            x: min(max(window.frame.midX - frame.width / 2, room.minX), room.maxX - frame.width),
            y: window.frame.maxY - frame.height
        )
        window.setFrame(frame, display: true, animate: false)
    }

    private func showWindow(title: String) {
        let window = self.window ?? makeWindow()
        self.window = window
        window.title = title
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func makeWindow() -> NSWindow {
        let height = min(800, (NSScreen.main?.visibleFrame.height ?? 800) - 60)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: (height * 0.63).rounded(), height: height),
            styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 220, height: 220)
        window.backgroundColor = .black
        window.delegate = self
        view.onTouch = { [weak self] in self?.receiver?.send($0, at: $1) }
        view.subviews.forEach { $0.removeFromSuperview() } // the last window's
        let cover = NSHostingView(rootView: ScreenShareCover(share: self))
        cover.sizingOptions = []
        cover.frame = view.bounds
        cover.autoresizingMask = [.width, .height]
        view.addSubview(cover)
        window.contentView = view
        let buttons = NSTitlebarAccessoryViewController()
        buttons.layoutAttribute = .trailing
        buttons.view = NSHostingView(rootView: ScreenShareButtons(share: self))
        buttons.view.frame.size = NSSize(width: 86, height: 28)
        window.addTitlebarAccessoryViewController(buttons)
        window.center()
        return window
    }
}
