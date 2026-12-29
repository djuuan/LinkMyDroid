import AppKit
import Foundation
import os
import ServiceManagement

/// How "Cast Screen" gets the phone's screen.
public enum CastMode: String, CaseIterable, Sendable {
    /// Over ADB: also types, plays the phone's sound and works with its screen off.
    case scrcpy
    /// Android's own screen recording: no ADB, but no typing and no sound either.
    case recording

    var label: String { self == .scrcpy ? "scrcpy" : "Screen recording" }
}

@MainActor
@Observable
public final class AppState: TransportDelegate {
    private static let logger = Logger(subsystem: "com.kenny.linkmydroid.mac", category: "app")
    public static let shared = AppState()

    public private(set) var pairings: PairingList
    /// The active phone's.
    public var pairing: PairingRecord { pairings.active }
    public var phoneName: String { pairing.phoneName ?? "Android" }
    public var route: LinkRoute = .disconnected
    public var phoneBattery: BatterySnapshot?
    public var phoneIpAddress: String?
    public var phoneAdbPort: Int?
    public var phoneCanShareScreen = false
    public var phoneCanBeDisplay = false
    public var macBattery: BatterySnapshot = BatteryMonitor.currentMacBattery()

    public var finderShareEnabled: Bool = true {
        didSet { UserDefaults.standard.set(finderShareEnabled, forKey: "finderShareEnabled") }
    }
    public var showInDock: Bool = true {
        didSet {
            if !showInDock && !showInMenuBar { showInMenuBar = true }
            UserDefaults.standard.set(showInDock, forKey: "showInDock")
            applyActivationPolicy()
        }
    }
    public var showInMenuBar: Bool = true {
        didSet {
            if !showInMenuBar && !showInDock { showInDock = true }
            UserDefaults.standard.set(showInMenuBar, forKey: "showInMenuBar")
        }
    }
    public var showMediaPlayer: Bool = true {
        didSet { UserDefaults.standard.set(showMediaPlayer, forKey: "showMediaPlayer") }
    }
    public var syncClipboardImages: Bool = true {
        didSet { UserDefaults.standard.set(syncClipboardImages, forKey: "syncClipboardImages") }
    }
    public var castMode: CastMode = .scrcpy {
        didSet {
            UserDefaults.standard.set(castMode.rawValue, forKey: "castMode")
            // One cast at a time: Android freezes a screen recording for good when scrcpy's ends.
            if castMode != oldValue { stopCast() }
        }
    }
    public var launchAtLogin: Bool = false {
        didSet { updateLoginItem() }
    }

    public var unreadNotificationKeys: Set<String> = []
    var dashboardSection: DashboardSection = .overview
    /// Bumped to ask the app scene to bring up the dashboard window, which may be closed.
    var dashboardOpenRequests = 0
    public var logs: [String] = []
    public var showPairingSheet: Bool = false
    public var isResyncing: Bool = false

    public let transport = TransportManager()
    public var clipboard = ClipboardManager()
    public var files = FileTransferManager()
    public var notifications = NotificationManager()
    public var sms = SmsManager()
    public var photos = PhotoManager()
    public var media = MediaManager()
    public var screenCast = ScreenCastManager()
    public var screenShare = ScreenShareManager()
    public var phoneDisplay = PhoneDisplayManager()
    public var proximity = ProximityLockManager()

    private var statusTimer: Timer?

    public var isLinked: Bool { route != .disconnected }

    public var lastClipboardText: String? {
        for entry in clipboard.history {
            if case .text(let t) = entry.kind { return t }
        }
        return nil
    }

    public var activeIncomingTransfer: FileTransferRecord? {
        files.transfers.first { $0.direction == .receiving && ($0.status == .active || $0.status == .pending) }
    }

    public var activeOutgoingTransfer: FileTransferRecord? {
        files.transfers.first { $0.direction == .sending && ($0.status == .active || $0.status == .pending) }
    }

    public init() {
        var loaded = KeychainStore.loadPairings() ?? {
            let fresh = PairingList(active: .generateNew())
            KeychainStore.savePairings(fresh)
            return fresh
        }()
        loaded.leaveNew() // in case the app quit while a phone was being added
        self.pairings = loaded
        let ud = UserDefaults.standard
        if !ud.bool(forKey: "migratedLegacyPrefs"),
           let legacy = UserDefaults(suiteName: "com.kenny.linkmydroid") {
            for key in ["finderShareEnabled", "showInDock", "showInMenuBar", "showMediaPlayer", "syncClipboardImages"] {
                if ud.object(forKey: key) == nil, let val = legacy.object(forKey: key) {
                    ud.set(val, forKey: key)
                }
            }
            ud.set(true, forKey: "migratedLegacyPrefs")
        }
        if ud.object(forKey: "finderShareEnabled") != nil { finderShareEnabled = ud.bool(forKey: "finderShareEnabled") }
        if ud.object(forKey: "showInDock") != nil { showInDock = ud.bool(forKey: "showInDock") }
        if ud.object(forKey: "showInMenuBar") != nil { showInMenuBar = ud.bool(forKey: "showInMenuBar") }
        if ud.object(forKey: "showMediaPlayer") != nil { showMediaPlayer = ud.bool(forKey: "showMediaPlayer") }
        if ud.object(forKey: "syncClipboardImages") != nil { syncClipboardImages = ud.bool(forKey: "syncClipboardImages") }
        if let mode = ud.string(forKey: "castMode").flatMap(CastMode.init) { castMode = mode }
        if !showInDock && !showInMenuBar { showInMenuBar = true }
        self.launchAtLogin = SMAppService.mainApp.status == .enabled

        wireCallbacks()
        notifications.configure()
        clipboard.startWatching()
        proximity.configure(bleUuid: pairing.bleUuid)
        transport.delegate = self
        transport.start(with: pairing)
        screenCast.refreshDevices()

        DispatchQueue.main.async { [weak self] in
            self?.applyActivationPolicy()
        }

        statusTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.broadcastMacStatus()
            }
        }
    }

    public func applyActivationPolicy() {
        NSApp.setActivationPolicy(showInDock ? .regular : .accessory)
    }

    public func currentQrURI() -> String {
        pairing.qrURI(lanHost: NetworkInfo.primaryIPv4Address(), lanPort: transport.listeningPort)
    }

    public func resyncConnection() {
        isResyncing = true
        if isLinked {
            transport.verifyLink()
            broadcastMacStatus()
            sms.refreshThreads()
            if let threadId = sms.selectedThreadId { sms.selectThread(threadId) }
            photos.refreshList()
        } else {
            transport.start(with: pairing)
        }
        Task {
            try? await Task.sleep(for: .seconds(1.4))
            isResyncing = false
        }
    }

    /// Then an ADB device isn't necessarily the active phone.
    private var hasOtherPhones: Bool { pairings.phones.contains { $0.pairId != pairing.pairId } }

    var pairPhoneTitle: String { pairings.phones.isEmpty ? "Pair Phone" : "Add Phone" }

    /// Shows the QR code for a phone that isn't paired yet.
    public func beginPairing() {
        updatePairings { $0.selectNew() }
        showPairingSheet = true
        dashboardOpenRequests += 1
    }

    /// The pairing sheet closed, with or without a phone.
    public func endPairing() {
        updatePairings { $0.leaveNew() }
    }

    public func switchPhone(to pairId: String) {
        updatePairings { $0.select(pairId) }
    }

    public func removePhone(_ pairId: String) {
        updatePairings { $0.remove(pairId) }
    }

    public func regeneratePairing() {
        updatePairings { $0.resetActive() }
        appendLog("Generated new pairing identity")
    }

    /// Saves the change. If it makes another record active, the Mac links to that one, with nothing left of the last phone.
    private func updatePairings(_ change: (inout PairingList) -> Void) {
        var next = pairings
        change(&next)
        guard next != pairings else { return }
        let changesPhone = next.active.pairId != pairing.pairId
        if changesPhone {
            // Before the switch, so that the last phone still hears that these stop.
            files.shutDown()
            stopCast()
            phoneDisplay.stop()
        }
        pairings = next
        KeychainStore.savePairings(next)
        // The sheet shows the active record's key, and a paired phone's must not be scanned by another one.
        if next.active.phoneName != nil { showPairingSheet = false }
        guard changesPhone else { return }

        route = .disconnected
        phoneBattery = nil
        phoneIpAddress = nil
        phoneAdbPort = nil
        phoneCanShareScreen = false
        phoneCanBeDisplay = false
        // Two phones can use the same notification keys, conversation IDs and photo IDs.
        clearNotifications()
        notifications.removeBanners()
        sms = SmsManager()
        photos = PhotoManager()
        media = MediaManager()
        let downloads = files.downloadsDirectory
        files = FileTransferManager()
        files.downloadsDirectory = downloads
        screenCast.selectedSerial = nil
        screenCast.lastError = nil
        screenShare.lastError = nil
        wireCallbacks()
        screenCast.refreshDevices()

        proximity.configure(bleUuid: pairing.bleUuid)
        transport.start(with: pairing)
        appendLog("Active phone -> \(pairing.phoneName ?? "new phone")")
    }

    public func updateRelaySettings(url: String?, token: String?) {
        let trimmedUrl = url?.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedTok = token?.trimmingCharacters(in: .whitespacesAndNewlines)
        updatePairings {
            $0.setRelay(url: trimmedUrl?.isEmpty == false ? trimmedUrl : nil, token: trimmedTok?.isEmpty == false ? trimmedTok : nil)
        }
        transport.start(with: pairing)
        appendLog("Updated relay settings")
    }

    public func chooseDownloadsFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        if panel.runModal() == .OK, let url = panel.url {
            files.downloadsDirectory = url
        }
    }

    public func markNotificationsRead() {
        unreadNotificationKeys.removeAll()
    }

    public func openNotification(_ item: NotificationPostPayload) {
        notifications.selected = item
        unreadNotificationKeys.remove(item.key)
        dashboardSection = .notifications
    }

    public func clearNotifications() {
        notifications.items.removeAll()
        notifications.selected = nil
        unreadNotificationKeys.removeAll()
    }

    public func clearMessages() {
        sms.threads.removeAll()
        sms.messagesByThread.removeAll()
        sms.selectedThreadId = nil
    }

    public func handleIncomingURL(_ url: URL) {
        Self.logger.info("handleIncomingURL: \(url.scheme ?? "", privacy: .public)://\(url.host ?? "", privacy: .public)")
        let fileURLs = ShareHandoff.read(url)
        guard !fileURLs.isEmpty else {
            Self.logger.error("No readable files in handoff URL")
            appendLog("Received handoff URL with no readable files: \(url.absoluteString)")
            return
        }
        sendFilesFromFinder(fileURLs)
    }

    public func sendFilesFromFinder(_ fileURLs: [URL]) {
        guard finderShareEnabled else {
            Self.logger.info("Finder Share handoff disabled in settings")
            appendLog("Ignored Finder Share handoff (disabled in Settings)")
            notifications.postLocalNotice(title: "Send to Phone is off", body: "Enable \"Send to Phone in Finder\" in LinkMyDroid Settings.")
            return
        }
        guard isLinked else {
            Self.logger.warning("Cannot send \(fileURLs.count, privacy: .public) file(s): phone is not connected")
            appendLog("Cannot send \(fileURLs.count) file(s): phone is not connected")
            notifications.postLocalNotice(title: "Phone isn't connected", body: "Open LinkMyDroid on your phone and try sending again.")
            return
        }
        Self.logger.info("Queueing \(fileURLs.count, privacy: .public) file(s) from Finder for transfer")
        files.sendItems(fileURLs)
        appendLog("Queued \(fileURLs.count) file(s) from Finder")
    }

    public var isCasting: Bool { screenCast.isRunning || screenShare.isRunning }

    public func toggleQuickCast() {
        if isCasting { stopCast() } else { startCast() }
    }

    public func stopCast() {
        screenCast.stopCast()
        screenShare.stop()
    }

    public func startCast() {
        switch castMode {
        case .scrcpy:
            if hasOtherPhones, screenCast.selectedSerial == nil {
                // ADB can still list another phone, so cast this one's address and nothing else.
                if let ip = phoneIpAddress, let port = phoneAdbPort {
                    screenCast.connectWireless(host: ip, port: port, thenCast: true)
                } else {
                    screenCast.lastError = "Choose \(phoneName) as the target device, or turn on Wireless debugging on it."
                    dashboardSection = .screen
                    dashboardOpenRequests += 1
                }
                return
            }
            if let ip = phoneIpAddress, let port = phoneAdbPort, screenCast.devices.isEmpty {
                screenCast.connectWireless(host: ip, port: port)
            }
            screenCast.startCast()
        case .recording:
            if route != .lan {
                refuseScreenShare("Your phone isn't connected directly. Open LinkMyDroid on it, on the same Wi-Fi as this Mac.")
            } else if !phoneCanShareScreen {
                refuseScreenShare("Update LinkMyDroid on your phone to cast by screen recording.")
            } else if let key = pairing.masterKeyData {
                screenShare.start(phoneName: phoneName, pairingKey: key)
            }
        }
    }

    private func refuseScreenShare(_ reason: String) {
        screenShare.lastError = reason
        dashboardSection = .screen
        dashboardOpenRequests += 1
    }

    public func startPhoneDisplay() {
        if route != .lan {
            phoneDisplay.lastError = "Your phone isn't connected directly. Open LinkMyDroid on it, on the same Wi-Fi as this Mac."
        } else if !phoneCanBeDisplay {
            phoneDisplay.lastError = "Update LinkMyDroid on your phone to use it as a display."
        } else if let key = pairing.masterKeyData {
            phoneDisplay.start(pairingKey: key)
        }
    }

    public func connectPhoneWirelessAdb() {
        guard let ip = phoneIpAddress, let port = phoneAdbPort else {
            screenCast.refreshDevices()
            return
        }
        screenCast.connectWireless(host: ip, port: port)
    }

    public func broadcastMacStatus() {
        macBattery = BatteryMonitor.currentMacBattery()
        guard route != .disconnected else { return }
        let payload = DeviceStatusPayload(
            deviceName: pairing.macName,
            batteryLevel: macBattery.level,
            isCharging: macBattery.isCharging,
            adbPort: nil,
            ipAddress: NetworkInfo.primaryIPv4Address()
        )
        transport.sendJSON(frameType: .deviceStatus, value: payload)
    }

    private func wireCallbacks() {
        clipboard.onSendText = { [weak self] payload in
            self?.transport.sendJSON(frameType: .clipboardText, value: payload)
        }
        clipboard.onSendImage = { [weak self] meta, imgData in
            guard self?.syncClipboardImages == true else { return }
            if let metaBytes = try? JSONEncoder().encode(meta) {
                let packed = LMDCodec.packBinaryEnvelope(json: metaBytes, binary: imgData)
                self?.transport.send(frameType: .clipboardImage, payload: packed)
            }
        }

        files.onSendOffer = { [weak self] offer in
            self?.transport.sendJSON(frameType: .fileOffer, value: offer)
        }
        files.onSendResume = { [weak self] resume in
            self?.transport.sendJSON(frameType: .fileResume, value: resume)
        }
        files.onSendChunk = { [weak self] tid, offset, chunk in
            let packed = LMDCodec.packFileChunk(transferId: tid, offset: offset, chunk: chunk)
            self?.transport.send(frameType: .fileChunk, payload: packed)
        }
        files.onSendAck = { [weak self] ack in
            self?.transport.sendJSON(frameType: .fileAck, value: ack)
        }
        files.onSendCancel = { [weak self] cancel in
            self?.transport.sendJSON(frameType: .fileCancel, value: cancel)
        }
        files.onPhotoFileReceived = { [weak self] photoId, fileURL in
            self?.photos.handleFullFileDownloaded(photoId: photoId, fileURL: fileURL)
        }
        files.onTransferFinished = { [weak self] rec in
            guard let self else { return }
            if rec.status == .completed {
                let msg = rec.direction == .sending
                    ? "Sent \(rec.fileName) to \(self.phoneName)"
                    : "Saved \(rec.fileName) to \(self.files.downloadsDirectory.lastPathComponent)"
                self.notifications.postLocalNotice(title: "LinkMyDroid", body: msg)
            } else if rec.status == .failed {
                self.notifications.postLocalNotice(
                    title: "Transfer failed",
                    body: "\(rec.fileName): \(rec.error ?? "Unknown error")"
                )
            }
        }

        notifications.onOpenBanner = { [weak self] item in
            self?.openNotification(item)
            self?.dashboardOpenRequests += 1
        }
        notifications.onDismissOnPhone = { [weak self] key in
            self?.unreadNotificationKeys.remove(key)
            self?.transport.sendJSON(frameType: .notificationRemove, value: NotificationRemovePayload(key: key))
        }
        notifications.onReplyOnPhone = { [weak self] key, text in
            self?.transport.sendJSON(frameType: .notificationReply, value: NotificationReplyPayload(key: key, text: text))
        }

        sms.onRequestThreads = { [weak self] limit in
            self?.transport.sendJSON(frameType: .smsListReq, value: SmsListReqPayload(limit: limit))
        }
        sms.onRequestMessages = { [weak self] threadId, limit in
            self?.transport.sendJSON(frameType: .smsMessagesReq, value: SmsMessagesReqPayload(threadId: threadId, limit: limit))
        }
        sms.onSendSms = { [weak self] req in
            self?.transport.sendJSON(frameType: .smsSendReq, value: req)
        }

        screenShare.onRequest = { [weak self] request in
            self?.transport.sendJSON(frameType: .screenReq, value: request)
        }
        screenShare.onAskAgain = { [weak self] in self?.startCast() }
        phoneDisplay.onRequest = { [weak self] request in
            self?.transport.sendJSON(frameType: .displayReq, value: request)
        }

        photos.onRequestList = { [weak self] limit in
            self?.transport.sendJSON(frameType: .photosListReq, value: PhotosListReqPayload(limit: limit))
        }
        photos.onRequestThumb = { [weak self] id, maxDim in
            self?.transport.sendJSON(frameType: .photoThumbReq, value: PhotoThumbReqPayload(id: id, maxDim: maxDim))
        }
        photos.onRequestFull = { [weak self] id in
            self?.transport.sendJSON(frameType: .photoFullReq, value: PhotoFullReqPayload(id: id))
        }

        screenCast.canPickByItself = { [weak self] device in
            guard let self, self.hasOtherPhones else { return true }
            return self.phoneIpAddress.map { device.serial.hasPrefix("\($0):") } ?? false
        }

        media.onSendCommand = { [weak self] cmd in
            self?.transport.sendJSON(frameType: .mediaCommand, value: cmd)
        }
    }

    // MARK: - TransportDelegate

    public nonisolated func transportDidChangeRoute(_ route: LinkRoute, pairId: String) {
        Task { @MainActor [weak self] in
            guard let self, pairId == self.pairing.pairId else { return }
            self.route = route
            self.appendLog("Route changed -> \(route.rawValue)")
            if route != .disconnected {
                self.broadcastMacStatus()
            }
        }
    }

    public nonisolated func transportDidReceiveFrame(_ frame: LMDDecodedFrame, pairId: String) {
        Task { @MainActor [weak self] in
            guard let self, pairId == self.pairing.pairId else { return }
            self.handleDecodedFrame(frame)
        }
    }

    public nonisolated func transportDidLog(_ message: String) {
        Task { @MainActor [weak self] in
            self?.appendLog(message)
        }
    }

    private func handleDecodedFrame(_ frame: LMDDecodedFrame) {
        let dec = JSONDecoder()
        switch frame.frameType {
        case .deviceStatus:
            if let st = try? dec.decode(DeviceStatusPayload.self, from: frame.payload) {
                phoneBattery = BatterySnapshot(level: st.batteryLevel, isCharging: st.isCharging)
                phoneIpAddress = st.ipAddress
                phoneAdbPort = st.adbPort
                phoneCanShareScreen = st.screenShare ?? false
                phoneCanBeDisplay = st.macDisplay ?? false
                updatePairings { $0.active.phoneName = st.deviceName }
            }
        case .clipboardText:
            if let clip = try? dec.decode(ClipboardTextPayload.self, from: frame.payload) {
                clipboard.handleIncomingText(clip)
            }
        case .clipboardImage:
            if let (metaJson, imgData) = try? LMDCodec.unpackBinaryEnvelope(frame.payload),
               let meta = try? dec.decode(ClipboardImageMeta.self, from: metaJson) {
                clipboard.handleIncomingImage(meta: meta, data: imgData)
            }
        case .fileOffer:
            if let offer = try? dec.decode(FileOfferPayload.self, from: frame.payload) {
                files.handleFileOffer(offer)
            }
        case .fileResume:
            if let resume = try? dec.decode(FileResumePayload.self, from: frame.payload) {
                files.handleFileResume(resume)
            }
        case .fileChunk:
            if let (tid, offset, chunk) = try? LMDCodec.unpackFileChunk(frame.payload) {
                files.handleFileChunk(transferId: tid, offset: offset, data: chunk)
            }
        case .fileAck:
            if let ack = try? dec.decode(FileAckPayload.self, from: frame.payload) {
                files.handleFileAck(ack)
            }
        case .fileCancel:
            if let cancel = try? dec.decode(FileCancelPayload.self, from: frame.payload) {
                files.handleFileCancel(cancel)
            }
        case .notificationPost:
            if let post = try? dec.decode(NotificationPostPayload.self, from: frame.payload) {
                unreadNotificationKeys.insert(post.key)
                notifications.handlePost(post)
                appendLog("Notification from \(post.appName): \(post.title)")
            }
        case .notificationRemove:
            if let rem = try? dec.decode(NotificationRemovePayload.self, from: frame.payload) {
                unreadNotificationKeys.remove(rem.key)
                notifications.handleRemove(rem)
            }
        case .smsListRes:
            if let res = try? dec.decode(SmsListResPayload.self, from: frame.payload) {
                sms.handleThreads(res)
            }
        case .smsMessagesRes:
            if let res = try? dec.decode(SmsMessagesResPayload.self, from: frame.payload) {
                sms.handleMessages(res)
            }
        case .smsSendRes:
            if let res = try? dec.decode(SmsSendResPayload.self, from: frame.payload) {
                sms.handleSendResult(res)
            }
        case .screenState:
            if let answer = try? dec.decode(ScreenStatePayload.self, from: frame.payload) {
                screenShare.handleState(answer.state)
            }
        case .photosListRes:
            if let res = try? dec.decode(PhotosListResPayload.self, from: frame.payload) {
                photos.handleList(res)
            }
        case .photoThumbRes:
            if let (metaJson, bytes) = try? LMDCodec.unpackBinaryEnvelope(frame.payload),
               let meta = try? dec.decode(PhotoThumbMeta.self, from: metaJson) {
                photos.handleThumb(meta: meta, data: bytes)
            }
        case .photoFullRes:
            if let (metaJson, bytes) = try? LMDCodec.unpackBinaryEnvelope(frame.payload),
               let meta = try? dec.decode(PhotoFullMeta.self, from: metaJson) {
                photos.handleFull(meta: meta, data: bytes)
            }
        case .mediaState:
            if let ms = try? dec.decode(MediaStatePayload.self, from: frame.payload) {
                media.handleMediaState(ms)
            }
        case .lockMac:
            appendLog("Received Lock Mac command from phone")
            ProximityLockManager.lockScreenNow()
        default:
            break
        }
    }

    private func updateLoginItem() {
        do {
            if launchAtLogin {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            appendLog("Login item update failed: \(error.localizedDescription)")
        }
    }

    private func appendLog(_ line: String) {
        let ts = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .medium)
        logs.insert("[\(ts)] \(line)", at: 0)
        if logs.count > 200 { logs.removeLast(logs.count - 200) }
    }
}
