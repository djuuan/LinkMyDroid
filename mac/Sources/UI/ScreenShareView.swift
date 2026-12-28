import AVFoundation
import AppKit
import SwiftUI

/// The picture of the phone, and clicks, drags and scrolling on it as a finger there.
final class ScreenShareView: NSView {
    let video = AVSampleBufferDisplayLayer()
    /// The picture's size while there is one. Without it, clicks go to what lies on top.
    var picture: CGSize?
    var onTouch: (ScreenShareWire.Command, CGPoint) -> Void = { _, _ in }

    /// Where the finger of a scroll is, and its lift for a wheel, which doesn't say when it stops.
    private var scrolling: CGPoint?
    private var wheelStop: Task<Void, Never>?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        video.videoGravity = .resizeAspect
        video.frame = bounds
        video.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        layer?.addSublayer(video)
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return picture != nil && hit != nil ? self : hit
    }

    override func mouseDown(with event: NSEvent) {
        endScroll()
        onTouch(.down, place(of: event))
    }

    override func mouseDragged(with event: NSEvent) { onTouch(.move, place(of: event)) }
    override func mouseUp(with event: NSEvent) { onTouch(.up, place(of: event)) }

    override func scrollWheel(with event: NSEvent) {
        guard event.momentumPhase.isEmpty else { return } // the phone's own scrolling runs on by itself
        if event.phase == .ended || event.phase == .cancelled { return endScroll() }
        guard event.scrollingDeltaX != 0 || event.scrollingDeltaY != 0, let shown = shown() else { return }
        var finger: CGPoint
        if let scrolling { finger = scrolling } else {
            // Away from the edges, where a swipe means Back, Home or the notifications.
            finger = place(of: event)
            finger = CGPoint(x: min(max(finger.x, 0.1), 0.9), y: min(max(finger.y, 0.1), 0.9))
            onTouch(.down, finger)
        }
        let unit: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 20 // points, or a wheel's lines
        finger.x += event.scrollingDeltaX * unit / shown.width
        finger.y += event.scrollingDeltaY * unit / shown.height
        scrolling = finger
        onTouch(.move, finger)
        // Out of room: lift, and the next event puts the finger back under the pointer.
        guard (0.03...0.97).contains(finger.x), (0.03...0.97).contains(finger.y) else { return endScroll() }
        wheelStop?.cancel()
        if event.phase.isEmpty {
            wheelStop = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(120))
                if !Task.isCancelled { self?.endScroll() }
            }
        }
    }

    private func endScroll() {
        wheelStop?.cancel()
        if let scrolling { onTouch(.up, scrolling) }
        scrolling = nil
    }

    private func shown() -> CGRect? { picture.map { AVMakeRect(aspectRatio: $0, insideRect: bounds) } }

    /// From 0,0 at the picture's top left to 1,1.
    private func place(of event: NSEvent) -> CGPoint {
        guard let shown = shown(), !shown.isEmpty else { return .zero }
        let point = convert(event.locationInWindow, from: nil)
        return CGPoint(x: min(max((point.x - shown.minX) / shown.width, 0), 1),
                       y: min(max(1 - (point.y - shown.minY) / shown.height, 0), 1))
    }
}

/// What the window says while there is no picture.
struct ScreenShareCover: View {
    let share: ScreenShareManager

    var body: some View {
        if let message = share.message {
            VStack(spacing: 10) {
                Image(systemName: share.state == .asking ? "iphone.badge.play" : "iphone.slash").font(.system(size: 40))
                Text(message.title).font(.system(size: 17, weight: .semibold))
                Text(message.detail).font(.system(size: 13)).foregroundStyle(.white.opacity(0.7))
                if share.state != .asking {
                    Button("Ask Again") { share.onAskAgain?() }.padding(.top, 6)
                }
            }
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.black)
            .environment(\.colorScheme, .dark)
        } else if share.controlOff {
            Text("To click and swipe here, tap LinkMyDroid's notification on your phone and turn it on there.")
                .font(.system(size: 13))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.black.opacity(0.8)))
                .padding(12)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
    }
}

/// Back, Home and a fresh picture, in the window's title bar.
struct ScreenShareButtons: View {
    let share: ScreenShareManager

    var body: some View {
        HStack(spacing: 4) {
            button("arrowtriangle.left", "Back") { share.send(.back) }
            button("circle", "Home") { share.send(.home) }
            button("arrow.clockwise", "Refresh picture") { share.refresh() }
        }
        .frame(width: 86, height: 28)
    }

    private func button(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 11.5)).frame(width: 24, height: 22)
        }
        .buttonStyle(.lmd(.subtle))
        .help(label)
        .accessibilityLabel(label)
    }
}
