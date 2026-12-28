import AppKit
import SwiftUI

struct MenuPopoverView: View {
    @Bindable var appState: AppState
    let onOpenDashboard: () -> Void
    let onOpenSettings: () -> Void
    @State private var isDropTargeted = false

    var body: some View {
        Group {
            if isDropTargeted || appState.activeOutgoingTransfer != nil {
                dropView
            } else {
                mainContent
            }
        }
        .frame(width: 340, alignment: .leading)
        .background(LMDTheme.canvas)
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            acceptDroppedFiles(providers) { urls in
                appState.files.sendItems(urls)
            }
        }
    }

    private var mainContent: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                identityHeader

                if appState.isLinked {
                    statusChips
                    if appState.showMediaPlayer, appState.media.state.hasTrack {
                        compactMediaRow
                    }
                    linkedCards
                    dropHint
                } else {
                    waitingNotice
                }

                Button(action: onOpenDashboard) {
                    HStack(spacing: 7) {
                        Text("Open LinkMyDroid")
                            .font(.system(size: 13, weight: .semibold))
                        Image(systemName: "arrow.up.forward.square")
                            .font(.system(size: 13))
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 34)
                }
                .buttonStyle(.lmd(.accent))
            }
            .padding(.horizontal, 14)
            .padding(.top, 14)
            .padding(.bottom, 12)

            Rectangle().fill(LMDTheme.hairline).frame(height: 1)

            VStack(spacing: 0) {
                popoverMenuItem(appState.isCasting ? "Stop Screen Cast" : "Cast Screen", shortcut: "") {
                    appState.toggleQuickCast()
                }
                popoverMenuItem("Pairing QR…", shortcut: "") {
                    appState.showPairingSheet = true
                    onOpenDashboard()
                }
                popoverMenuItem("Settings…", shortcut: "⌘,") {
                    onOpenSettings()
                }
                popoverMenuItem("Quit LinkMyDroid", shortcut: "⌘Q") {
                    NSApp.terminate(nil)
                }
            }
            .padding(.horizontal, 8)
            .padding(.top, 7)
            .padding(.bottom, 10)
        }
    }

    private var identityHeader: some View {
        HStack(spacing: 12) {
            LMDIconBadge(
                icon: "iphone",
                size: 42,
                fill: appState.isLinked ? LMDTheme.accentContainer : LMDTheme.controlFill,
                tint: appState.isLinked ? LMDTheme.onAccentContainer : LMDTheme.secondaryInk
            )
            VStack(alignment: .leading, spacing: 3) {
                Text(appState.phoneName)
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(LMDTheme.ink)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    LMDStatusDot(route: appState.route)
                    Text(appState.isLinked ? "Connected" : "Waiting for phone")
                        .font(.system(size: 12))
                        .foregroundStyle(LMDTheme.secondaryInk)
                }
            }
            Spacer(minLength: 0)
        }
    }

    private var statusChips: some View {
        HStack(spacing: 6) {
            LMDChip(icon: appState.route == .lan ? "wifi" : "cloud", text: appState.route == .lan ? "LAN" : "Relay")
            if let bat = appState.phoneBattery {
                LMDChip(icon: bat.isCharging ? "battery.100percent.bolt" : "battery.75percent", text: "\(bat.level)%")
            }
            if appState.proximity.enabled, let rssi = appState.proximity.latestRSSI {
                LMDChip(icon: "dot.radiowaves.left.and.right", text: rssi >= appState.proximity.rssiThreshold ? "Nearby" : "\(rssi) dBm")
            }
            Spacer(minLength: 0)
        }
    }

    private var compactMediaRow: some View {
        HStack(spacing: 10) {
            if let art = appState.media.artworkImage {
                Image(nsImage: art)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 34, height: 34)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            } else {
                LMDIconBadge(icon: "music.note", size: 34, fill: LMDTheme.accentContainer, tint: LMDTheme.onAccentContainer)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(appState.media.state.title.isEmpty ? "Now Playing" : appState.media.state.title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(LMDTheme.ink)
                    .lineLimit(1)
                Text(appState.media.state.artist)
                    .font(.system(size: 11.5))
                    .foregroundStyle(LMDTheme.secondaryInk)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            HStack(spacing: 4) {
                LMDIconButton(icon: "backward.fill", helpText: "Previous") { appState.media.previousTrack() }
                LMDIconButton(icon: appState.media.state.playing ? "pause.fill" : "play.fill", helpText: "Play / Pause") {
                    appState.media.togglePlayPause()
                }
                LMDIconButton(icon: "forward.fill", helpText: "Next") { appState.media.nextTrack() }
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 52)
        .lmdCard()
    }

    @ViewBuilder
    private var linkedCards: some View {
        let clip = appState.lastClipboardText
        let incoming = appState.activeIncomingTransfer
        let hasBoth = (clip != nil) && (incoming != nil)

        VStack(spacing: 2) {
            if let clip {
                Button {
                    if let first = appState.clipboard.history.first {
                        appState.clipboard.copyEntry(first)
                    }
                } label: {
                    HStack(spacing: 10) {
                        LMDIconBadge(icon: "doc.on.clipboard", size: 30)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Last copy")
                                .font(.system(size: 11))
                                .foregroundStyle(LMDTheme.secondaryInk)
                            Text(strippedScheme(clip))
                                .font(.system(size: 12.5))
                                .foregroundStyle(LMDTheme.ink)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 12.5))
                            .foregroundStyle(LMDTheme.secondaryInk)
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 52)
                    .lmdGroupRow(hasBoth ? .top : .alone)
                }
                .buttonStyle(.plain)
            }

            if let incoming {
                HStack(spacing: 10) {
                    LMDIconBadge(icon: "arrow.down", size: 30, fill: LMDTheme.accentContainer, tint: LMDTheme.onAccentContainer)
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(incoming.fileName)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(LMDTheme.ink)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer(minLength: 6)
                            Text("\(Int((incoming.progress * 100).rounded()))%")
                                .font(.system(size: 12).monospacedDigit())
                                .foregroundStyle(LMDTheme.secondaryInk)
                        }
                        LMDProgressBar(fraction: incoming.progress, height: 3)
                    }
                }
                .padding(.horizontal, 12)
                .frame(height: 50)
                .lmdGroupRow(hasBoth ? .bottom : .alone)
            }
        }
    }

    private var dropHint: some View {
        HStack(spacing: 10) {
            Image(systemName: "tray.and.arrow.down")
                .font(.system(size: 14))
                .foregroundStyle(LMDTheme.accent)
            Text("Drop files here to send to \(appState.phoneName)")
                .font(.system(size: 12))
                .foregroundStyle(LMDTheme.secondaryInk)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .frame(height: 36)
    }

    private var waitingNotice: some View {
        Text("Open LinkMyDroid on your phone, or make sure both devices share the same Wi-Fi network.")
            .font(.system(size: 12))
            .foregroundStyle(LMDTheme.secondaryInk)
            .fixedSize(horizontal: false, vertical: true)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .lmdCard()
    }

    private var dropView: some View {
        VStack(spacing: 12) {
            if let sending = appState.activeOutgoingTransfer {
                LMDIconBadge(icon: "arrow.up", size: 42, fill: LMDTheme.accentContainer, tint: LMDTheme.onAccentContainer)
                Text("\(sending.fileName) (\(Int((sending.progress * 100).rounded()))%)")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(LMDTheme.ink)
                    .lineLimit(1)
                LMDProgressBar(fraction: sending.progress)
                LMDTextButton(title: "Cancel", height: 28) {
                    appState.files.cancelTransfer(sending.id)
                }
            } else {
                LMDIconBadge(icon: "arrow.down.circle", size: 42, fill: LMDTheme.accentContainer, tint: LMDTheme.onAccentContainer)
                Text("Drop to send to \(appState.phoneName)")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(LMDTheme.ink)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: LMDTheme.radiusLarge, style: .continuous)
                .fill(LMDTheme.card)
                .strokeBorder(
                    LMDTheme.accent,
                    style: StrokeStyle(lineWidth: 1.5, dash: appState.activeOutgoingTransfer == nil ? [5] : [])
                )
        )
        .padding(14)
    }

    private func popoverMenuItem(_ title: String, shortcut: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title).font(.system(size: 13))
                Spacer(minLength: 0)
                if !shortcut.isEmpty {
                    Text(shortcut)
                        .font(.system(size: 12))
                        .foregroundStyle(LMDTheme.secondaryInk)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
        }
        .buttonStyle(.lmd(.subtle))
    }

    private func strippedScheme(_ text: String) -> String {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.hasPrefix("https://") { return String(t.dropFirst(8)) }
        if t.hasPrefix("http://") { return String(t.dropFirst(7)) }
        return t
    }
}
