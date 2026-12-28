import AppKit
import SwiftUI

/// Standalone "LinkMyDroid Cast": immediately connects & opens the phone's screen window,
/// hides its compact status window while casting, and offers quick wireless ADB fallback if needed.
@main
struct LinkMyDroidCastApp: App {
    @State private var cast = ScreenCastManager()

    var body: some Scene {
        Window("LinkMyDroid Cast", id: "cast") {
            CastCompactView(cast: cast)
        }
        .windowResizability(.contentSize)
    }
}

private struct CastCompactView: View {
    @Bindable var cast: ScreenCastManager
    @State private var attemptedAutoStart = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 40, height: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text("LinkMyDroid Cast")
                        .font(.system(size: 14, weight: .semibold))
                    Text(cast.statusMessage)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                if cast.isRunning {
                    Button("Stop") { cast.stopCast() }
                        .tint(.red)
                } else {
                    Button("Cast") { cast.startCast() }
                        .buttonStyle(.borderedProminent)
                        .disabled(!cast.isToolingAvailable)
                }
            }

            if !cast.isRunning {
                Divider()
                HStack(spacing: 8) {
                    TextField("Wireless ADB IP:Port", text: $cast.wirelessAddress)
                        .textFieldStyle(.roundedBorder)
                    Button("Connect") { cast.connectWirelessTarget(cast.wirelessAddress) }
                    Button { cast.refreshDevices() } label: { Image(systemName: "arrow.clockwise") }
                }
                HStack(spacing: 14) {
                    Toggle("Screen off", isOn: $cast.options.turnScreenOff)
                    Toggle("Audio", isOn: $cast.options.forwardAudio)
                    Toggle("On top", isOn: $cast.options.alwaysOnTop)
                }
                .font(.caption)
                if let err = cast.lastError {
                    Text(err)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.red)
                        .lineLimit(3)
                }
            }
        }
        .padding(18)
        .frame(width: 380)
        .onAppear {
            cast.refreshDevices()
            if !attemptedAutoStart {
                attemptedAutoStart = true
                Task {
                    try? await Task.sleep(for: .milliseconds(600))
                    if !cast.devices.isEmpty && !cast.isRunning {
                        cast.startCast()
                    }
                }
            }
        }
    }
}
