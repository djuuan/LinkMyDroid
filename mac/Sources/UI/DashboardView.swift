import AppKit
import SwiftUI

enum DashboardSection: String, CaseIterable, Identifiable {
    case overview = "Overview"
    case notifications = "Notifications"
    case messages = "Messages"
    case photos = "Photos"
    case screen = "Screen Cast"
    case displayExtension = "Display Extension"
    case clipboard = "Clipboard"
    case files = "Files"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .overview: return "square.grid.2x2"
        case .notifications: return "bell"
        case .messages: return "bubble.left"
        case .photos: return "photo.on.rectangle"
        case .screen: return "iphone.radiowaves.left.and.right"
        case .displayExtension: return "display.2"
        case .clipboard: return "doc.on.clipboard"
        case .files: return "folder"
        }
    }

    var selectedIcon: String {
        switch self {
        case .overview: return "square.grid.2x2.fill"
        case .notifications: return "bell.fill"
        case .messages: return "bubble.left.fill"
        case .photos: return "photo.fill.on.rectangle.fill"
        case .screen: return "iphone.radiowaves.left.and.right"
        case .displayExtension: return "display.2"
        case .clipboard: return "doc.on.clipboard.fill"
        case .files: return "folder.fill"
        }
    }
}

struct DashboardView: View {
    @Bindable var appState: AppState
    let onOpenSettings: () -> Void

    @State private var dropTargeted = false
    @State private var toastText: String?

    private var selection: DashboardSection {
        get { appState.dashboardSection }
        nonmutating set { appState.dashboardSection = newValue }
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 236)
            Rectangle().fill(LMDTheme.hairline).frame(width: 1)
            VStack(spacing: 0) {
                topBar
                Rectangle().fill(LMDTheme.hairline).frame(height: 1)
                pageHost
            }
            .overlay {
                if dropTargeted {
                    dropOverlay.transition(.opacity)
                }
            }
            .overlay(alignment: .top) {
                if let toastText {
                    toastBanner(toastText)
                        .padding(.top, 56)
                        .transition(.opacity.combined(with: .offset(y: -10)))
                }
            }
        }
        .animation(LMDTheme.pageAnim, value: dropTargeted)
        .animation(LMDTheme.pageAnim, value: toastText)
        .ignoresSafeArea(.container, edges: .top)
        .background(LMDTheme.canvas.ignoresSafeArea())
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            acceptDroppedFiles(providers) { urls in
                appState.files.sendItems(urls)
                selection = .files
                showToast("Sending \(urls.count) item(s) to \(appState.phoneName)")
            }
        }
        // Together, as switching phones also changes the route but isn't a lost connection.
        .onChange(of: [appState.pairing.pairId, appState.route.rawValue]) { old, new in
            if old[0] != new[0] {
                if let name = appState.pairing.phoneName { showToast("Switched to \(name)") }
            } else {
                showToast(appState.isLinked ? "\(appState.phoneName) connected (\(appState.route.rawValue))" : "\(appState.phoneName) disconnected")
            }
        }
        // Pages stay mounted while hidden, so a page's own onAppear cannot tell when it is opened.
        .onChange(of: selection == .photos && appState.isLinked, initial: true) { _, visible in
            if visible { appState.photos.refreshList() }
        }
        .sheet(isPresented: $appState.showPairingSheet, onDismiss: appState.endPairing) {
            PairingSheet(appState: appState)
        }
    }

    // MARK: - Sidebar (236 pt)

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: 44) // clearance for macOS traffic lights
            VStack(spacing: 8) {
                deviceCard
                if appState.showMediaPlayer, appState.isLinked {
                    if appState.media.state.hasTrack {
                        sidebarMediaCard
                    } else {
                        nothingPlayingCard
                    }
                }
            }
            .padding(.bottom, 14)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    sidebarGroup("Main") {
                        sidebarButton(.overview)
                        sidebarButton(.notifications, badge: appState.unreadNotificationKeys.count)
                        sidebarButton(.messages, badge: appState.sms.threads.filter(\.unread).count)
                        soonRow(icon: "phone", title: "Calls")
                    }
                    sidebarGroup("Media") {
                        sidebarButton(.photos)
                        sidebarButton(.screen)
                        sidebarButton(.displayExtension)
                    }
                    sidebarGroup("Utilities") {
                        sidebarButton(.clipboard)
                        sidebarButton(.files)
                    }
                }
            }
            .scrollIndicators(.never)
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 12)
        .frame(maxHeight: .infinity)
        .background(LMDTheme.sidebar)
    }

    private var deviceCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 11) {
                QuickCastButton(appState: appState)

                VStack(alignment: .leading, spacing: 4) {
                    PhoneSwitcher(appState: appState)
                        .font(.system(size: 14, weight: .semibold))
                        .padding(.trailing, appState.isLinked ? 50 : 24)
                    HStack(spacing: 6) {
                        LMDStatusDot(route: appState.route)
                        Text(appState.isCasting ? "Casting screen" : (appState.isResyncing ? "Syncing…" : (appState.isLinked ? "Connected" : "Waiting for phone")))
                            .font(.system(size: 11.5))
                            .foregroundStyle(LMDTheme.secondaryInk)
                            .lineLimit(1)
                    }
                }
            }

            if appState.isLinked {
                HStack(spacing: 6) {
                    LMDChip(icon: appState.route == .lan ? "wifi" : "cloud", text: appState.route == .lan ? "LAN" : "Relay")
                    if let bat = appState.phoneBattery {
                        LMDChip(icon: bat.isCharging ? "battery.100percent.bolt" : "battery.75percent", text: "\(bat.level)%")
                    }
                    if appState.proximity.enabled, let rssi = appState.proximity.latestRSSI {
                        LMDChip(icon: "dot.radiowaves.left.and.right", text: rssi >= appState.proximity.rssiThreshold ? "Near" : "Far")
                    }
                }
            } else {
                Text(appState.pairing.phoneName == nil
                    ? "Open LinkMyDroid on your phone and scan the pairing QR code."
                    : "Open LinkMyDroid on this phone, on the same Wi-Fi as this Mac.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(LMDTheme.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
                LMDTextButton(icon: "qrcode", title: appState.pairPhoneTitle, height: 28) {
                    appState.beginPairing()
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .lmdCard(radius: LMDTheme.radiusLarge)
        .overlay(alignment: .topTrailing) {
            HStack(spacing: 2) {
                // Without a link, the card has a button with a label for this.
                if appState.isLinked {
                    cardButton("plus", help: "Add Phone") { appState.beginPairing() }
                }
                cardButton("arrow.trianglehead.2.clockwise", help: "Sync with phone") { appState.resyncConnection() }
            }
            .padding(8)
        }
    }

    private func cardButton(_ icon: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 11.5))
                .frame(width: 24, height: 24)
        }
        .buttonStyle(.lmd(.subtle, radius: 6))
        .help(help)
        .accessibilityLabel(help)
    }

    private var nothingPlayingCard: some View {
        HStack(spacing: 10) {
            Image(systemName: "music.note")
                .font(.system(size: 13.5))
                .frame(width: 20)
            Text("Nothing Playing")
                .font(.system(size: 12.5))
            Spacer(minLength: 0)
        }
        .foregroundStyle(LMDTheme.secondaryInk)
        .padding(.horizontal, 10)
        .frame(height: 38)
        .lmdCard(radius: LMDTheme.radiusLarge)
    }

    private var sidebarMediaCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 9) {
                if let art = appState.media.artworkImage {
                    Image(nsImage: art)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 38, height: 38)
                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                } else {
                    LMDIconBadge(icon: "music.note", size: 38, fill: LMDTheme.accentContainer, tint: LMDTheme.onAccentContainer)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(appState.media.state.title.isEmpty ? "Playing" : appState.media.state.title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(LMDTheme.ink)
                        .lineLimit(1)
                    Text(appState.media.state.artist)
                        .font(.system(size: 11))
                        .foregroundStyle(LMDTheme.secondaryInk)
                        .lineLimit(1)
                }
            }
            // The phone only reports changes, so the bar advances by itself in between.
            TimelineView(.periodic(from: appState.media.stateReceivedAt, by: 1)) { context in
                if let progress = appState.media.state.progress(after: context.date.timeIntervalSince(appState.media.stateReceivedAt)) {
                    LMDProgressBar(fraction: progress)
                        .accessibilityElement()
                        .accessibilityLabel("Song progress")
                        .accessibilityValue(Text(progress, format: .percent.precision(.fractionLength(0))))
                }
            }
            HStack(spacing: 4) {
                Spacer()
                LMDIconButton(icon: "backward.fill", helpText: "Previous") { appState.media.previousTrack() }
                LMDIconButton(icon: appState.media.state.playing ? "pause.fill" : "play.fill", helpText: "Play / Pause") {
                    appState.media.togglePlayPause()
                }
                LMDIconButton(icon: "forward.fill", helpText: "Next") { appState.media.nextTrack() }
                Spacer()
            }
        }
        .padding(10)
        .lmdCard(radius: LMDTheme.radiusLarge)
    }

    private func sidebarGroup<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(LMDTheme.secondaryInk)
                .padding(.leading, 10)
                .padding(.bottom, 4)
            content()
        }
    }

    private func sidebarButton(_ section: DashboardSection, badge: Int = 0) -> some View {
        let isSelected = selection == section
        return Button {
            selection = section
            if section == .notifications { appState.markNotificationsRead() }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: isSelected ? section.selectedIcon : section.icon)
                    .font(.system(size: 13.5))
                    .foregroundStyle(isSelected ? LMDTheme.accent : LMDTheme.secondaryInk)
                    .frame(width: 20)
                Text(section.rawValue)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                Spacer(minLength: 0)
                if badge > 0 { LMDCountPill(count: badge) }
            }
            .padding(.horizontal, 10)
            .frame(height: 34)
            .background(
                RoundedRectangle(cornerRadius: LMDTheme.radiusMedium, style: .continuous)
                    .fill(isSelected ? LMDTheme.selectionWash : .clear)
            )
            .overlay(alignment: .leading) {
                if isSelected {
                    Capsule()
                        .fill(LMDTheme.accent)
                        .frame(width: 3, height: 16)
                        .padding(.leading, 2)
                }
            }
        }
        .buttonStyle(.lmd(.subtle, radius: LMDTheme.radiusMedium))
    }

    private func soonRow(icon: String, title: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 13.5)).frame(width: 20)
            Text(title).font(.system(size: 13))
            Spacer(minLength: 0)
            LMDSoonTag()
        }
        .foregroundStyle(LMDTheme.mutedInk)
        .padding(.horizontal, 10)
        .frame(height: 34)
    }

    // MARK: - Top Bar (48 pt)

    private var topBar: some View {
        HStack(spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(selection.rawValue)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(LMDTheme.ink)
                if let sub = topSubtitle {
                    Text(sub)
                        .font(.system(size: 12))
                        .foregroundStyle(LMDTheme.secondaryInk)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            topActions
            LMDIconButton(icon: "gearshape", helpText: "Settings (⌘,)") {
                onOpenSettings()
            }
        }
        .padding(.leading, 24)
        .padding(.trailing, 16)
        .frame(height: 48)
    }

    private var topSubtitle: String? {
        switch selection {
        case .notifications:
            let n = appState.notifications.items.count
            return n == 0 ? nil : "\(n) total"
        case .messages:
            let n = appState.sms.threads.count
            return n == 0 ? nil : "\(n) conversation\(n == 1 ? "" : "s")"
        case .photos:
            let n = appState.photos.photos.count
            return n == 0 ? nil : "\(n) most recent"
        case .clipboard:
            let n = appState.clipboard.history.count
            return n == 0 ? nil : "\(n) item\(n == 1 ? "" : "s") · kept until quit"
        case .files:
            let n = appState.files.transfers.count
            return n == 0 ? nil : "\(n) transfer\(n == 1 ? "" : "s")"
        default:
            return nil
        }
    }

    @ViewBuilder
    private var topActions: some View {
        switch selection {
        case .overview:
            sendFilesBtn
        case .notifications:
            if !appState.unreadNotificationKeys.isEmpty {
                LMDTextButton(icon: "envelope.open", title: "Mark All Read", variant: .subtle) {
                    appState.markNotificationsRead()
                }
            }
            if !appState.notifications.items.isEmpty {
                LMDTextButton(icon: "trash", title: "Clear", variant: .subtle) {
                    appState.clearNotifications()
                }
            }
            sendFilesBtn
        case .messages:
            LMDIconButton(icon: "arrow.clockwise", helpText: "Refresh SMS threads") {
                appState.sms.refreshThreads()
            }
            if !appState.sms.threads.isEmpty {
                LMDTextButton(icon: "trash", title: "Clear", variant: .subtle) {
                    appState.clearMessages()
                }
            }
        case .photos:
            if appState.photos.selectedPhoto == nil {
                LMDIconButton(icon: "arrow.clockwise", helpText: "Refresh recent photos") {
                    appState.photos.refreshList()
                }
            }
        case .screen:
            if appState.castMode == .scrcpy {
                LMDIconButton(icon: "arrow.clockwise", helpText: "Scan ADB devices") {
                    appState.screenCast.refreshDevices()
                }
            }
        case .displayExtension:
            EmptyView()
        case .clipboard:
            if !appState.clipboard.history.isEmpty {
                LMDTextButton(icon: "trash", title: "Clear", variant: .subtle) {
                    appState.clipboard.clearHistory()
                }
            }
        case .files:
            LMDTextButton(icon: "folder.badge.plus", title: "Send Folder…") {
                pickFiles(foldersOnly: true)
            }
            .disabled(!appState.isLinked)
            sendFilesBtn
        }
    }

    private var sendFilesBtn: some View {
        LMDTextButton(icon: "square.and.arrow.up", title: "Send Files…", variant: .accent) {
            pickFiles(foldersOnly: false)
        }
        .disabled(!appState.isLinked)
    }

    // MARK: - Pages

    private var pageHost: some View {
        ZStack {
            ForEach(DashboardSection.allCases) { sec in
                let active = selection == sec
                pageContent(sec)
                    .opacity(active ? 1 : 0)
                    .allowsHitTesting(active)
                    .accessibilityHidden(!active)
            }
        }
        .id(appState.pairing.pairId) // a draft or an open photo belongs to one phone
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(LMDTheme.pageAnim, value: selection)
    }

    @ViewBuilder
    private func pageContent(_ section: DashboardSection) -> some View {
        switch section {
        case .overview:
            OverviewTab(appState: appState, onSelect: { selection = $0 })
        case .notifications:
            NotificationsTab(appState: appState)
        case .messages:
            MessagesTab(appState: appState)
        case .photos:
            PhotosTab(appState: appState)
        case .screen:
            ScreenTab(appState: appState)
        case .displayExtension:
            DisplayExtensionTab(appState: appState)
        case .clipboard:
            ClipboardTab(appState: appState)
        case .files:
            FilesTab(appState: appState)
        }
    }

    private var dropOverlay: some View {
        ZStack {
            LMDTheme.canvas.opacity(0.92)
            VStack(spacing: 12) {
                LMDIconBadge(icon: "arrow.down.circle", size: 56, fill: LMDTheme.accentContainer, tint: LMDTheme.onAccentContainer)
                Text("Drop to send to \(appState.phoneName)")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(LMDTheme.ink)
                Text("Lands in Downloads/LinkMyDroid on your phone")
                    .font(.system(size: 13))
                    .foregroundStyle(LMDTheme.secondaryInk)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(LMDTheme.card)
                    .strokeBorder(LMDTheme.accent, style: StrokeStyle(lineWidth: 2, dash: [7]))
            )
            .padding(24)
        }
    }

    private func toastBanner(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(LMDTheme.ink)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(
                Capsule()
                    .fill(LMDTheme.elevated)
                    .strokeBorder(LMDTheme.hairline, lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.2), radius: 8, y: 4)
    }

    private func showToast(_ text: String) {
        toastText = text
        Task {
            try? await Task.sleep(for: .seconds(2.5))
            if toastText == text { toastText = nil }
        }
    }

    private func pickFiles(foldersOnly: Bool) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = !foldersOnly
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Send"
        if panel.runModal() == .OK, !panel.urls.isEmpty {
            appState.files.sendItems(panel.urls)
            selection = .files
        }
    }
}

/// The active phone's name. With several phones, a menu to switch between them.
struct PhoneSwitcher: View {
    let appState: AppState

    var body: some View {
        if appState.pairings.phones.count > 1 {
            Menu {
                Picker("Active phone", selection: Binding(
                    get: { appState.pairing.pairId },
                    set: { appState.switchPhone(to: $0) }
                )) {
                    ForEach(appState.pairings.phones, id: \.pairId) { Text($0.phoneName ?? "").tag($0.pairId) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: {
                HStack(spacing: 5) {
                    name
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(LMDTheme.secondaryInk)
                }
                .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .help("Switch phone")
            .accessibilityLabel("Active phone")
            .accessibilityValue(appState.phoneName)
        } else {
            name
        }
    }

    private var name: some View {
        Text(appState.phoneName)
            .foregroundStyle(LMDTheme.ink)
            .lineLimit(1)
    }
}

/// Clickable phone glyph to start/stop screen cast directly. Its screen shows the link state, and the cast action on hover.
private struct QuickCastButton: View {
    let appState: AppState
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let casting = appState.isCasting
        let filled = casting || hovered
        let active = appState.isLinked || appState.isResyncing
        let edge = filled || active ? LMDTheme.accent : LMDTheme.mutedInk
        let detail = filled ? LMDTheme.onAccent : edge
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        Button {
            appState.toggleQuickCast()
        } label: {
            shape
                .fill(filled ? LMDTheme.accent : (active ? LMDTheme.accentContainer : LMDTheme.controlFill))
                .strokeBorder(edge, lineWidth: 1.5)
                .frame(width: 25, height: 44)
                .overlay(alignment: .top) {
                    Circle().fill(detail).frame(width: 3, height: 3).padding(.top, 4.5)
                }
                .overlay(alignment: .bottom) {
                    Capsule().fill(detail).frame(width: 8, height: 1.5).padding(.bottom, 4)
                }
                .overlay {
                    if appState.isResyncing && !filled {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: casting ? "macwindow" : (hovered ? "airplayvideo" : (appState.isLinked ? "link" : "wifi.slash")))
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(filled ? LMDTheme.onAccent : (active ? LMDTheme.onAccentContainer : LMDTheme.secondaryInk))
                            .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                    }
                }
                .scaleEffect(hovered && !reduceMotion ? 1.06 : 1)
                .padding(4)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(hovered ? LMDTheme.controlFill : .clear))
                .contentShape(Rectangle())
                .padding(-4) // the hover halo hangs outside, so the phone lines up with the chips below
                .animation(.spring(duration: 0.35, bounce: 0.5), value: hovered)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(casting ? "Stop screen cast" : "Click to mirror phone screen")
        .accessibilityLabel(casting ? "Stop screen cast" : "Mirror phone screen")
    }
}
