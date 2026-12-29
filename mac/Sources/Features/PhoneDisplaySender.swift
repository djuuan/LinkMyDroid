import CryptoKit
import Network
@preconcurrency import ScreenCaptureKit
import VideoToolbox

/// Waits for the phone, adds a display to this Mac in the phone's size, and sends what is on it until either
/// side ends it. Everything runs on `queue`; the callbacks do too. Wire format: `ScreenShare.kt`.
final class PhoneDisplaySender: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    /// Pictures the phone may leave unanswered. More would only wait in line, and the delay would grow.
    private static let maxUnderWay = 3
    private static let patience: TimeInterval = 5

    private let queue = DispatchQueue(label: "com.kenny.linkmydroid.phone-display", qos: .userInteractive)
    private let key: SymmetricKey
    private let phoneKey: SymmetricKey
    private var listener: NWListener?
    private var phone: NWConnection?
    private var display: CGVirtualDisplay?
    private var stream: SCStream?
    private var encoder: VTCompressionSession?
    private var ended = false

    private var received: UInt64 = 0 // packets from the phone
    private var sent: UInt64 = 0
    /// Pictures in the encoder or not yet answered by the phone.
    private var underWay = 0
    /// What the display shows now. Kept, because macOS sends nothing while nothing on it changes.
    private var newest: CVPixelBuffer?
    private var newestIsDue = false
    private var repeats = 0
    private var nextRepeat: DispatchWorkItem?

    /// The port to give to the phone; the phone is there and the display is on; the end, with what went wrong.
    var onReady: @Sendable (UInt16) -> Void = { _ in }
    var onLive: @Sendable () -> Void = {}
    var onEnd: @Sendable (String?) -> Void = { _ in }

    init(key: SymmetricKey) {
        self.key = key
        phoneKey = ScreenShareWire.controlKey(sessionKey: key)
    }

    func start() {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        guard let listener = try? NWListener(using: NWParameters(tls: nil, tcp: tcp)) else { return onEnd("Could not open a port for your phone.") }
        self.listener = listener
        listener.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready: if let port = listener.port?.rawValue { self?.onReady(port) }
            case .failed(let error): self?.finish(error.localizedDescription)
            default: break
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            guard let self, phone == nil else { return connection.cancel() }
            phone = connection
            connection.start(queue: queue)
            read(from: connection)
        }
        listener.start(queue: queue)
    }

    func stop() {
        queue.async { [self] in
            onEnd = { _ in }
            finish(nil)
        }
    }

    private func finish(_ problem: String?) {
        guard !ended else { return }
        ended = true
        nextRepeat?.cancel()
        listener?.cancel()
        listener = nil
        phone?.cancel()
        phone = nil
        stream?.stopCapture()
        stream = nil
        if let encoder { VTCompressionSessionInvalidate(encoder) }
        encoder = nil
        newest = nil
        display = nil // takes it off this Mac
        onEnd(problem)
    }

    // MARK: - From the phone

    private func read(from connection: NWConnection) {
        let size = ScreenShareWire.commandSize
        connection.receive(minimumIncompleteLength: size, maximumLength: size) { [weak self] packet, _, _, _ in
            guard let self, connection === phone else { return }
            guard let packet, packet.count == size,
                  let pixels = ScreenShareWire.displaySize(in: packet, key: phoneKey, counter: received) else {
                guard received == 0 else { return finish(nil) }
                connection.cancel() // a stranger before the phone came
                phone = nil
                return
            }
            received += 1
            if received == 1 { // it is our phone, so nobody else gets in
                listener?.cancel()
                listener = nil
                begin(pixels)
            } else {
                underWay = max(0, underWay - 1)
                sendNewest()
            }
            read(from: connection)
        }
    }

    // MARK: - The display

    private func begin(_ pixels: CGSize) {
        guard let display = Self.addDisplay(pixels) else { return finish("This version of macOS doesn't let LinkMyDroid add a display.") }
        self.display = display
        guard let encoder = Self.makeEncoder(pixels) else { return finish("This Mac can't encode video in your phone's size.") }
        self.encoder = encoder
        let id = display.displayID
        Task { [weak self] in
            do {
                try await self?.capture(id, pixels)
            } catch {
                self?.queue.async { [weak self] in self?.finish(error.localizedDescription) }
            }
        }
    }

    private static func addDisplay(_ pixels: CGSize) -> CGVirtualDisplay? {
        guard NSClassFromString("CGVirtualDisplay") != nil, NSClassFromString("CGVirtualDisplayDescriptor") != nil,
              NSClassFromString("CGVirtualDisplaySettings") != nil, NSClassFromString("CGVirtualDisplayMode") != nil else { return nil }
        let (width, height) = (UInt32(pixels.width), UInt32(pixels.height))
        let descriptor = CGVirtualDisplayDescriptor()
        descriptor.name = "LinkMyDroid"
        // Always the same, so that macOS remembers where the user put this display.
        descriptor.vendorID = 0x4C4D
        descriptor.productID = 1
        descriptor.serialNum = 1
        descriptor.maxPixelsWide = width
        descriptor.maxPixelsHigh = height
        // A phone is denser than this, but macOS sizes text by it, and only starts at 2x above some 200 per inch.
        descriptor.sizeInMillimeters = CGSize(width: pixels.width / 220 * 25.4, height: pixels.height / 220 * 25.4)
        descriptor.queue = .main
        let settings = CGVirtualDisplaySettings()
        settings.hiDPI = 1
        settings.modes = [ // macOS starts with the first; the user can choose in System Settings
            CGVirtualDisplayMode(width: width / 2, height: height / 2, refreshRate: 60),
            CGVirtualDisplayMode(width: width, height: height, refreshRate: 60),
        ]
        guard let display = CGVirtualDisplay(descriptor: descriptor), display.apply(settings) else { return nil }
        return display
    }

    private func capture(_ id: CGDirectDisplayID, _ pixels: CGSize) async throws {
        var found: SCDisplay?
        for _ in 0..<20 { // macOS takes a moment to list a new display
            found = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false).displays.first { $0.displayID == id }
            if found != nil { break }
            try await Task.sleep(for: .milliseconds(200))
        }
        guard let found else { throw CocoaError(.featureUnsupported) }
        let settings = SCStreamConfiguration()
        settings.width = Int(pixels.width)
        settings.height = Int(pixels.height)
        settings.scalesToFit = true // when the user chooses another resolution
        settings.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        settings.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        settings.colorSpaceName = CGColorSpace.sRGB
        settings.colorMatrix = CGDisplayStream.yCbCrMatrix_ITU_R_709_2
        settings.queueDepth = 6 // we keep one, and the encoder up to `maxUnderWay`
        settings.showsCursor = true
        let stream = SCStream(filter: SCContentFilter(display: found, excludingWindows: []), configuration: settings, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        try await stream.startCapture()
        queue.async { [self] in
            guard !ended else { return stream.stopCapture() }
            self.stream = stream
            onLive()
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        queue.async { [self] in finish(error.localizedDescription) }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        if let picture = sample.imageBuffer { show(picture) } // there is none when nothing changed
    }

    // MARK: - To the phone

    func show(_ picture: CVPixelBuffer) {
        guard !ended else { return }
        newest = picture
        newestIsDue = true
        repeats = 0
        sendNewest()
        repeatLater()
    }

    /// The same picture again when nothing changes. A few at once push out any that the phone's decoder still
    /// holds back; the later ones let each side notice when the other is gone.
    private func repeatLater() {
        nextRepeat?.cancel()
        let next = DispatchWorkItem { [weak self] in
            guard let self, !ended else { return }
            repeats += 1
            newestIsDue = true
            sendNewest()
            repeatLater()
        }
        nextRepeat = next
        queue.asyncAfter(deadline: .now() + (repeats < 4 ? 0.1 : 2), execute: next)
    }

    /// Skips pictures before they are encoded, never after: each one builds on the one before.
    private func sendNewest() {
        guard newestIsDue, underWay < Self.maxUnderWay, let newest, let encoder else { return }
        newestIsDue = false
        underWay += 1
        let status = VTCompressionSessionEncodeFrame(
            encoder, imageBuffer: newest, presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()), duration: .invalid,
            frameProperties: nil, infoFlagsOut: nil
        ) { [weak self] status, _, sample in
            let picture = status == noErr ? sample.flatMap(Self.bytes) : nil
            self?.queue.async { [weak self] in self?.send(picture) }
        }
        if status != noErr { finish("This Mac could not encode the display's picture.") }
    }

    private func send(_ picture: Data?) {
        guard !ended, let phone else { return }
        guard let picture else { // the encoder skipped it
            underWay = max(0, underWay - 1)
            return sendNewest()
        }
        guard let packet = ScreenShareWire.seal(picture, key: key, counter: sent) else { return finish(nil) }
        sent += 1
        var length = Data()
        length.appendBigEndian(UInt32(packet.count))
        phone.send(content: length + packet, completion: .idempotent)
        // A phone that left the Wi-Fi never says goodbye.
        let number = sent
        queue.asyncAfter(deadline: .now() + Self.patience) { [weak self] in
            if let self, received <= number { finish("Your phone stopped answering.") }
        }
    }

    static func makeEncoder(_ pixels: CGSize) -> VTCompressionSession? {
        var made: VTCompressionSession?
        VTCompressionSessionCreate(
            allocator: nil, width: Int32(pixels.width), height: Int32(pixels.height), codecType: kCMVideoCodecType_H264,
            encoderSpecification: nil, imageBufferAttributes: nil, compressedDataAllocator: nil, outputCallback: nil,
            refcon: nil, compressionSessionOut: &made)
        guard let made else { return nil }
        VTSessionSetProperties(made, propertyDictionary: [
            kVTCompressionPropertyKey_RealTime: true,
            kVTCompressionPropertyKey_AllowFrameReordering: false, // those wait for the picture after them
            kVTCompressionPropertyKey_ProfileLevel: kVTProfileLevel_H264_High_AutoLevel,
            // Not a bit rate: with one, text stays blurry after it moved. Slow Wi-Fi means fewer pictures instead.
            kVTCompressionPropertyKey_Quality: 0.8,
            // `inOrder` relies on these being there.
            kVTCompressionPropertyKey_ColorPrimaries: kCVImageBufferColorPrimaries_ITU_R_709_2,
            kVTCompressionPropertyKey_TransferFunction: kCVImageBufferTransferFunction_ITU_R_709_2,
            kVTCompressionPropertyKey_YCbCrMatrix: kCVImageBufferYCbCrMatrix_ITU_R_709_2,
            kVTCompressionPropertyKey_ExpectedFrameRate: 60,
            kVTCompressionPropertyKey_MaxKeyFrameInterval: 1_000_000, // nothing gets lost on the way, so one will do
        ] as CFDictionary)
        return made
    }

    private static func bytes(of sample: CMSampleBuffer) -> Data? {
        guard let block = sample.dataBuffer, let picture = try? block.dataBytes() else { return nil }
        let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[CFString: Any]]
        let isKey = attachments?.first?[kCMSampleAttachmentKey_NotSync] as? Bool != true
        return ScreenShareWire.marked(picture, settings: isKey ? sample.formatDescription?.parameterSets.map { ScreenShareWire.inOrder(Data($0)) } ?? [] : [])
    }
}
