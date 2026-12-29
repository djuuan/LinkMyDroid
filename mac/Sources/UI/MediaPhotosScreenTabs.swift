import AppKit
import SwiftUI

// MARK: - Photos Page

struct PhotosTab: View {
    let appState: AppState

    var body: some View {
        let selected = appState.photos.selectedPhoto
        ZStack {
            // The grid stays mounted under an open photo, so going back keeps the scroll position.
            grid
                .allowsHitTesting(selected == nil)
                .accessibilityHidden(selected != nil)
            if let selected {
                PhotoViewer(appState: appState, item: selected).transition(.opacity)
            }
        }
        .animation(LMDTheme.pageAnim, value: selected == nil)
    }

    private var grid: some View {
        ZStack {
            if appState.photos.photos.isEmpty {
                emptyPage(
                    icon: "photo.on.rectangle",
                    title: "Recent Photos",
                    subtitle: "Browse your phone's 200 newest photos. Full images transfer only when you open them."
                )
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 132), spacing: 10)], spacing: 10) {
                        ForEach(PhotoManager.groupByDay(appState.photos.photos), id: \.day) { group in
                            Section {
                                ForEach(group.photos) { photo in
                                    Button {
                                        appState.photos.openPhoto(photo)
                                    } label: {
                                        // The card owns the cell size: a scaledToFill image in an overlay cannot widen it.
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .fill(LMDTheme.card)
                                            .frame(height: 132)
                                            .overlay {
                                                if let img = appState.photos.thumbnails[photo.id] {
                                                    Image(nsImage: img)
                                                        .resizable()
                                                        .scaledToFill()
                                                } else {
                                                    ProgressView().controlSize(.small)
                                                }
                                            }
                                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                    .strokeBorder(LMDTheme.hairline, lineWidth: 1)
                                            )
                                    }
                                    .buttonStyle(.plain)
                                    .onAppear {
                                        appState.photos.requestThumbnailIfNeeded(for: photo.id)
                                    }
                                }
                            } header: {
                                Text(group.day, format: .dateTime.weekday(.wide).day().month(.wide).year())
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(LMDTheme.ink)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.top, 8)
                                    .accessibilityAddTraits(.isHeader)
                            }
                        }
                    }
                    .padding(20)
                }
            }
        }
    }
}

/// One photo, shown over the grid inside the Photos page.
struct PhotoViewer: View {
    let appState: AppState
    let item: PhotoItem
    @State private var notice: String?

    var body: some View {
        let data = appState.photos.fullImages[item.id]
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                LMDTextButton(icon: "chevron.left", title: "All Photos", variant: .subtle) {
                    appState.photos.selectedPhoto = nil
                }
                .keyboardShortcut(.cancelAction)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.name)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(LMDTheme.ink)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text("\(Date(timeIntervalSince1970: Double(item.ts) / 1000.0), format: .dateTime.day().month().year().hour().minute()) · \(ByteCountFormatter.string(fromByteCount: item.size, countStyle: .file))")
                        .font(.system(size: 11.5))
                        .foregroundStyle(LMDTheme.secondaryInk)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                if let notice {
                    Text(notice)
                        .font(.system(size: 12))
                        .foregroundStyle(LMDTheme.success)
                        .lineLimit(1)
                }
                stepButton(-1, icon: "arrow.left", helpText: "Previous photo")
                stepButton(1, icon: "arrow.right", helpText: "Next photo")
                LMDTextButton(icon: "doc.on.doc", title: "Copy") {
                    if let data, appState.clipboard.copyImage(data) { notice = "Copied" }
                }
                .disabled(data == nil)
                LMDTextButton(icon: "square.and.arrow.down", title: "Save", variant: .accent) {
                    if appState.photos.saveSelectedToDownloads() != nil { notice = "Saved" }
                }
                .disabled(data == nil)
                .help("Save to Downloads")
            }
            .padding(.leading, 13) // lines the chevron up with the page title
            .padding(.trailing, 16)
            .frame(height: 48)
            // Hidden pages stay mounted; without this, Esc on another page would close the photo.
            .disabled(appState.dashboardSection != .photos)
            Rectangle().fill(LMDTheme.hairline).frame(height: 1)
            Group {
                if let data, let img = NSImage(data: data) {
                    Image(nsImage: img)
                        .resizable()
                        .scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                } else {
                    ProgressView("Fetching full-resolution photo from phone…")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(20)
        }
        .background(LMDTheme.canvas)
        .onChange(of: item.id) { notice = nil }
    }

    private func stepButton(_ offset: Int, icon: String, helpText: String) -> some View {
        let target = appState.photos.photo(offset, from: item)
        return LMDIconButton(icon: icon, helpText: helpText) {
            if let target { appState.photos.openPhoto(target) }
        }
        .disabled(target == nil)
    }
}

// MARK: - Screen Cast Page

struct ScreenTab: View {
    @Bindable var appState: AppState

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                LMDSectionCard(title: "Method") {
                    LMDSettingRow(
                        label: "Cast with",
                        note: appState.castMode == .scrcpy
                            ? "Needs USB or Wireless debugging. Also types, plays sound, and works with the phone's screen off."
                            : "No debugging needed. Say yes on your phone each time and keep it unlocked. Clicks and swipes, but no typing or sound.",
                        divider: false
                    ) {
                        Picker("Cast with", selection: $appState.castMode) {
                            ForEach(CastMode.allCases, id: \.self) { Text($0.label).tag($0) }
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .frame(width: 230)
                    }
                }

                if appState.castMode == .scrcpy {
                    LMDSectionCard(title: "ADB Devices") {
                        LMDSettingRow(
                            label: "Target Device",
                            note: appState.screenCast.devices.isEmpty ? "Plug in via USB debugging or connect wirelessly below." : nil,
                            divider: false
                        ) {
                            if !appState.screenCast.devices.isEmpty {
                                Picker("", selection: $appState.screenCast.selectedSerial) {
                                    if appState.screenCast.selectedSerial == nil {
                                        Text("Choose…").tag(String?.none)
                                    }
                                    ForEach(appState.screenCast.devices) { dev in
                                        Text("\(dev.model ?? dev.serial) (\(dev.serial))").tag(Optional(dev.serial))
                                    }
                                }
                                .labelsHidden()
                                .frame(width: 240)
                            }
                        }
                        LMDSettingRow(label: "Wireless Debugging") {
                            HStack(spacing: 8) {
                                TextField("192.168.1.42:37891", text: $appState.screenCast.wirelessAddress)
                                    .textFieldStyle(.roundedBorder)
                                    .frame(width: 190)
                                LMDTextButton(title: "Connect", height: 26) {
                                    appState.screenCast.connectWirelessTarget(appState.screenCast.wirelessAddress)
                                }
                                if let ip = appState.phoneIpAddress, let port = appState.phoneAdbPort {
                                    LMDTextButton(title: "Auto (\(ip):\(port))", height: 26) {
                                        appState.connectPhoneWirelessAdb()
                                    }
                                }
                            }
                        }
                    }

                    LMDSectionCard(title: "Display & Audio") {
                        LMDSettingRow(label: "Keep phone screen dark while casting", divider: false) {
                            Toggle("", isOn: $appState.screenCast.options.turnScreenOff).labelsHidden().toggleStyle(.switch)
                        }
                        LMDSettingRow(label: "Stay awake while casting") {
                            Toggle("", isOn: $appState.screenCast.options.stayAwake).labelsHidden().toggleStyle(.switch)
                        }
                        LMDSettingRow(label: "Forward phone audio to Mac") {
                            Toggle("", isOn: $appState.screenCast.options.forwardAudio).labelsHidden().toggleStyle(.switch)
                        }
                        LMDSettingRow(label: "Always on top") {
                            Toggle("", isOn: $appState.screenCast.options.alwaysOnTop).labelsHidden().toggleStyle(.switch)
                        }
                        LMDSettingRow(label: "Video bitrate & frame rate") {
                            HStack(spacing: 14) {
                                Stepper("\(appState.screenCast.options.maxBitrateMbps) Mbps", value: $appState.screenCast.options.maxBitrateMbps, in: 2...32, step: 2)
                                Stepper("\(appState.screenCast.options.maxFps) fps", value: $appState.screenCast.options.maxFps, in: 30...120, step: 15)
                            }
                        }
                    }
                }

                HStack(spacing: 12) {
                    if appState.isCasting {
                        LMDTextButton(icon: "stop.fill", title: "Stop Casting", variant: .danger, height: 34) {
                            appState.stopCast()
                        }
                    } else {
                        LMDTextButton(icon: "play.fill", title: "Cast Phone Screen", variant: .accent, height: 34) {
                            appState.startCast()
                        }
                        .disabled(appState.castMode == .scrcpy && !appState.screenCast.isToolingAvailable)
                    }
                    Text(appState.castMode == .scrcpy ? appState.screenCast.statusMessage : appState.screenShare.statusMessage)
                        .font(.system(size: 12.5))
                        .foregroundStyle(LMDTheme.secondaryInk)
                }

                if let err = appState.castMode == .scrcpy ? appState.screenCast.lastError : appState.screenShare.lastError {
                    Text(err)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(LMDTheme.danger)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .lmdCard()
                }
            }
            .padding(24)
            .frame(maxWidth: 680)
            .frame(maxWidth: .infinity)
        }
    }
}

// MARK: - Display Extension Page

struct DisplayExtensionTab: View {
    let appState: AppState

    private var note: String {
        switch appState.phoneDisplay.state {
        case .off: appState.phoneDisplay.lastError ?? "Adds a display to this Mac and shows it on your phone. Drag windows onto it."
        case .asking: "Tap LinkMyDroid's notification on your phone."
        case .live: "On. Arrange it in System Settings ▸ Displays. It ends when you leave it on your phone."
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                LMDSectionCard(title: "Phone as a Display") {
                    LMDSettingRow(label: "Extend this Mac to your phone", note: note, divider: false) {
                        if appState.phoneDisplay.isRunning {
                            LMDTextButton(title: "Stop", variant: .danger, height: 26) { appState.phoneDisplay.stop() }
                        } else {
                            LMDTextButton(title: "Start", variant: .accent, height: 26) { appState.startPhoneDisplay() }
                        }
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: 680)
            .frame(maxWidth: .infinity)
        }
    }
}

// MARK: - Dedicated 6-Tab macOS Settings Window (⌘,)

struct SettingsWindowView: View {
    @Bindable var appState: AppState
    @State private var relayUrl: String = ""
    @State private var relayToken: String = ""
    @State private var showAbout = false
    @State private var phoneToRemove: PairingRecord?

    var body: some View {
        TabView {
            generalTab
                .tabItem { Label("General", systemImage: "slider.horizontal.3") }
            clipboardTab
                .tabItem { Label("Clipboard", systemImage: "doc.on.clipboard") }
            notificationsTab
                .tabItem { Label("Notifications", systemImage: "bell") }
            mediaTab
                .tabItem { Label("Media", systemImage: "music.note") }
            securityTab
                .tabItem { Label("Security", systemImage: "lock") }
            connectionTab
                .tabItem { Label("Connection", systemImage: "link") }
        }
        .tint(LMDTheme.accent)
        .frame(width: 640)
        .onAppear {
            relayUrl = appState.pairing.relayUrl ?? ""
            relayToken = appState.pairing.relayToken ?? ""
        }
        .sheet(isPresented: $showAbout) {
            aboutSheet
        }
    }

    private func settingsPage<Content: View>(height: CGFloat, @ViewBuilder content: () -> Content) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                content()
            }
            .padding(.horizontal, 28)
            .padding(.top, 20)
            .padding(.bottom, 24)
        }
        .frame(height: height)
        .background(LMDTheme.canvas)
    }

    private var generalTab: some View {
        settingsPage(height: 460) {
            LMDSectionCard(title: "Appearance") {
                LMDSettingRow(label: "Show in Dock", divider: false) {
                    Toggle("", isOn: $appState.showInDock).labelsHidden().toggleStyle(.switch)
                }
                LMDSettingRow(label: "Show in menu bar", note: "At least one stays on so LinkMyDroid is always reachable.") {
                    Toggle("", isOn: $appState.showInMenuBar).labelsHidden().toggleStyle(.switch)
                }
            }
            LMDSectionCard(title: "Startup") {
                LMDSettingRow(label: "Open at login", note: "Starts LinkMyDroid automatically when you sign in.", divider: false) {
                    Toggle("", isOn: $appState.launchAtLogin).labelsHidden().toggleStyle(.switch)
                }
            }
            LMDSectionCard(title: "Files") {
                LMDSettingRow(label: "Save received files to", divider: false) {
                    LMDTextButton(title: appState.files.downloadsDirectory.lastPathComponent, height: 26) {
                        appState.chooseDownloadsFolder()
                    }
                }
                LMDSettingRow(label: "Send to Phone in Finder", note: "Allow files handed off from Finder's Share menu.") {
                    Toggle("", isOn: $appState.finderShareEnabled).labelsHidden().toggleStyle(.switch)
                }
            }
            LMDSectionCard(title: "About") {
                LMDSettingRow(
                    label: "LinkMyDroid \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.1.0")",
                    note: "MIT License · \(Bundle.main.bundleIdentifier ?? "com.kenny.linkmydroid.mac")",
                    divider: false
                ) {
                    LMDTextButton(title: "About…", height: 26) { showAbout = true }
                }
            }
        }
    }

    private var clipboardTab: some View {
        settingsPage(height: 220) {
            LMDSectionCard(title: "Sync with your phone") {
                LMDSettingRow(label: "Send copies to Android", note: "Mirror this Mac's clipboard to your phone.", divider: false) {
                    Toggle("", isOn: $appState.clipboard.autoSyncEnabled).labelsHidden().toggleStyle(.switch)
                }
                LMDSettingRow(label: "Sync images", note: "Send copied PNG/TIFF images to your phone.") {
                    Toggle("", isOn: $appState.syncClipboardImages).labelsHidden().toggleStyle(.switch)
                }
            }
        }
    }

    private var notificationsTab: some View {
        let denied = appState.notifications.authorizationStatus == .denied
        return settingsPage(height: denied ? 290 : 250) {
            LMDSectionCard(title: "Banners") {
                LMDSettingRow(
                    label: "Notification banners",
                    note: denied
                        ? "Blocked in macOS System Settings — allow notifications for LinkMyDroid to show banners."
                        : "Show a macOS banner when your phone receives a notification.",
                    divider: false
                ) {
                    Toggle("", isOn: $appState.notifications.mirrorToMacOS).labelsHidden().toggleStyle(.switch)
                }
                if denied {
                    LMDSettingRow(label: "macOS Notification Permission") {
                        LMDTextButton(title: "Open System Settings…", variant: .accent, height: 26) {
                            appState.notifications.openSystemNotificationSettings()
                        }
                    }
                }
                LMDSettingRow(label: "Test macOS banner", note: appState.notifications.lastDeliveryError ?? "Verify macOS displays notifications from LinkMyDroid.") {
                    LMDTextButton(title: "Send Test Banner", height: 26) {
                        appState.notifications.sendTestBanner()
                    }
                }
            }
        }
        .task { await appState.notifications.refreshAuthorizationStatus() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await appState.notifications.refreshAuthorizationStatus() }
        }
    }

    private var mediaTab: some View {
        settingsPage(height: 200) {
            LMDSectionCard(title: "Media controls") {
                LMDSettingRow(
                    label: "Show what's playing on my phone",
                    note: "Display the mini-player in the sidebar and menu bar panel.",
                    divider: false
                ) {
                    Toggle("", isOn: $appState.showMediaPlayer).labelsHidden().toggleStyle(.switch)
                }
            }
        }
    }

    private var securityTab: some View {
        settingsPage(height: 310) {
            LMDSectionCard(title: "Proximity Auto-Lock (Bluetooth)") {
                LMDSettingRow(
                    label: "Lock when phone leaves",
                    note: appState.proximity.enabled ? (appState.proximity.latestRSSI.map { "Signal: \($0) dBm" } ?? appState.proximity.bluetoothState) : "Uses Bluetooth beacon from your paired Android phone.",
                    divider: false
                ) {
                    Toggle("", isOn: $appState.proximity.enabled).labelsHidden().toggleStyle(.switch)
                }
                LMDSettingRow(label: "Signal threshold") {
                    Stepper("\(appState.proximity.rssiThreshold) dBm", value: $appState.proximity.rssiThreshold, in: -98 ... -55, step: 2)
                }
                LMDSettingRow(label: "Lock after") {
                    Stepper("\(Int(appState.proximity.graceSeconds)) s", value: $appState.proximity.graceSeconds, in: 5...60, step: 5)
                }
                LMDSettingRow(label: "Test lock screen") {
                    LMDTextButton(title: "Lock Now", height: 26) {
                        ProximityLockManager.lockScreenNow()
                    }
                }
            }
        }
    }

    private var connectionTab: some View {
        settingsPage(height: 460) {
            LMDSectionCard(title: "Phones") {
                ForEach(appState.pairings.phones, id: \.pairId) { phone in
                    phoneRow(phone, divider: phone.pairId != appState.pairings.phones.first?.pairId)
                }
                LMDSettingRow(
                    label: "Add a phone",
                    note: "The Mac links to one phone at a time. The others stay paired.",
                    divider: !appState.pairings.phones.isEmpty
                ) {
                    LMDTextButton(title: "\(appState.pairPhoneTitle)…", height: 28) {
                        appState.beginPairing()
                    }
                }
                if let name = appState.pairing.phoneName {
                    LMDSettingRow(label: "Reset the key of \(name)", note: "Disconnects it and shows a new QR code. Use this to pair the same phone again.") {
                        LMDTextButton(title: "Reset Key", variant: .danger, height: 28) {
                            appState.regeneratePairing()
                            appState.beginPairing()
                        }
                    }
                }
            }
            .confirmationDialog(
                "Remove \(phoneToRemove?.phoneName ?? "")?",
                isPresented: Binding(get: { phoneToRemove != nil }, set: { if !$0 { phoneToRemove = nil } }),
                presenting: phoneToRemove
            ) { phone in
                Button("Remove", role: .destructive) { appState.removePhone(phone.pairId) }
            } message: { _ in
                Text("Its key is deleted from this Mac. To use the phone again, you have to pair it again.")
            }
            LMDSectionCard(title: "Relay Server (Optional)") {
                LMDSettingRow(label: "Relay WebSocket URL", divider: false) {
                    TextField("wss://relay.example.com/ws", text: $relayUrl)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 280)
                }
                LMDSettingRow(label: "Bearer Token") {
                    SecureField("Optional", text: $relayToken)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 280)
                }
                LMDSettingRow(label: "Apply relay settings", note: "Leave URL blank for direct Wi-Fi (LAN) only.") {
                    LMDTextButton(title: "Save & Reconnect", variant: .accent, height: 28) {
                        appState.updateRelaySettings(url: relayUrl, token: relayToken)
                    }
                }
            }
        }
    }

    private func phoneRow(_ phone: PairingRecord, divider: Bool) -> some View {
        let active = phone.pairId == appState.pairing.pairId
        return LMDSettingRow(
            label: phone.phoneName ?? "",
            note: active ? (appState.isLinked ? "Active · Connected" : "Active · Waiting for phone") : "Paired",
            divider: divider
        ) {
            HStack(spacing: 8) {
                if !active {
                    LMDTextButton(title: "Switch", height: 28) { appState.switchPhone(to: phone.pairId) }
                }
                LMDTextButton(title: "Remove…", variant: .danger, height: 28) { phoneToRemove = phone }
            }
        }
    }

    private var aboutSheet: some View {
        VStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 84, height: 84)
            Text("LinkMyDroid")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(LMDTheme.ink)
            Text("Your Android phone and your Mac, working as one.")
                .font(.system(size: 12.5))
                .foregroundStyle(LMDTheme.secondaryInk)
                .multilineTextAlignment(.center)
            LMDChip(icon: "checkmark.seal.fill", text: "Version 1.1.0 · MIT License")
            Text("Bundle ID: \(Bundle.main.bundleIdentifier ?? "com.kenny.linkmydroid.mac")\nProtocol: LMD1 (HKDF-SHA256 + ChaCha20-Poly1305)")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(LMDTheme.secondaryInk)
                .multilineTextAlignment(.center)
            LMDTextButton(title: "Done", variant: .accent, height: 30) {
                showAbout = false
            }
            .padding(.top, 4)
        }
        .padding(24)
        .frame(width: 340)
        .background(LMDTheme.canvas)
    }
}

// MARK: - Pairing QR Sheet

struct PairingSheet: View {
    @Bindable var appState: AppState
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let uri = appState.currentQrURI()
        VStack(spacing: 16) {
            Text("Pair Your Android Phone")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(LMDTheme.ink)
            Text(appState.pairings.phones.isEmpty
                ? "Open LinkMyDroid on your phone and scan this QR code."
                : "Open LinkMyDroid on the new phone and scan this QR code. Your other phones stay paired.")
                .font(.system(size: 12.5))
                .foregroundStyle(LMDTheme.secondaryInk)
                .multilineTextAlignment(.center)

            if let qr = QRRenderer.render(string: uri, size: 240) {
                Image(nsImage: qr)
                    .interpolation(.none)
                    .resizable()
                    .frame(width: 220, height: 220)
                    .padding(14)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }

            VStack(spacing: 3) {
                if let ip = NetworkInfo.primaryIPv4Address() {
                    Text("LAN: \(ip):\(appState.transport.listeningPort)")
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(LMDTheme.ink)
                }
                Text("Bonjour: _linkmydroid._tcp · Pair \(String(appState.pairing.pairId.prefix(8)))")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(LMDTheme.secondaryInk)
            }

            HStack {
                LMDTextButton(title: "Copy URI") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(uri, forType: .string)
                }
                LMDTextButton(title: "New Key") {
                    appState.regeneratePairing()
                }
                Spacer()
                // The sheet closes by itself once the phone connects.
                LMDTextButton(title: "Close") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(24)
        .frame(width: 380)
        .background(LMDTheme.canvas)
    }
}
