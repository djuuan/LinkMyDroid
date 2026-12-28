import AVFoundation
import CryptoKit
import Network

/// Takes one screen sharing session from the phone and feeds its pictures to a display layer. Everything
/// runs on `queue`; the callbacks do too. Commands for the phone go back over the same connection.
final class ScreenShareReceiver: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.kenny.linkmydroid.screen-share", qos: .userInteractive)
    private let key: SymmetricKey
    private let renderer: AVSampleBufferVideoRenderer
    private var listener: NWListener?
    private var phone: NWConnection?
    private var counter: UInt64 = 0
    private let controlKey: SymmetricKey
    private var commands: UInt64 = 0
    private var settings: [Data] = []
    private var format: CMVideoFormatDescription?

    /// The port to give to the phone; the picture's size, first and whenever it changes; the end.
    var onReady: @Sendable (UInt16) -> Void = { _ in }
    var onSize: @Sendable (CGSize) -> Void = { _ in }
    var onEnd: @Sendable () -> Void = {}

    init(key: SymmetricKey, renderer: AVSampleBufferVideoRenderer) {
        self.key = key
        controlKey = ScreenShareWire.controlKey(sessionKey: key)
        self.renderer = renderer
    }

    func start() {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.enableKeepalive = true // a phone that left the Wi-Fi never says goodbye
        tcp.keepaliveIdle = 3
        tcp.keepaliveInterval = 2
        tcp.keepaliveCount = 3
        guard let listener = try? NWListener(using: NWParameters(tls: nil, tcp: tcp)) else { return onEnd() }
        self.listener = listener
        listener.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready: if let port = listener.port?.rawValue { self?.onReady(port) }
            case .failed: self?.finish()
            default: break
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            guard let self, phone == nil else { return connection.cancel() }
            phone = connection
            connection.start(queue: queue)
            readLength(from: connection)
        }
        listener.start(queue: queue)
    }

    func stop() {
        queue.async { [self] in
            onEnd = {}
            finish()
        }
    }

    /// `.refresh` has the phone start its encoder over; the others are for its screen.
    func send(_ command: ScreenShareWire.Command, at point: CGPoint = .zero) {
        queue.async { [self] in
            // Nothing before its first picture: until then the other end may be anyone.
            guard counter > 0, let phone,
                  let packet = ScreenShareWire.seal(command, at: point, key: controlKey, counter: commands) else { return }
            commands += 1
            phone.send(content: packet, completion: .idempotent)
        }
    }

    private func finish() {
        listener?.cancel()
        listener = nil
        phone?.cancel()
        phone = nil
        onEnd()
        onEnd = {}
    }

    private func readLength(from connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 4, maximumLength: 4) { [weak self] data, _, _, _ in
            guard let self, connection === phone else { return }
            let length = data.map { $0.reduce(0) { $0 << 8 | Int($1) } } ?? 0
            guard data?.count == 4, (17...8 << 20).contains(length) else { return drop(connection) }
            connection.receive(minimumIncompleteLength: length, maximumLength: length) { [weak self] packet, _, _, _ in
                guard let self, connection === phone else { return }
                guard let packet, packet.count == length,
                      let picture = ScreenShareWire.open(packet, key: key, counter: counter) else { return drop(connection) }
                if counter == 0 { // it is our phone, so nobody else gets in
                    listener?.cancel()
                    listener = nil
                }
                counter += 1
                show(picture)
                readLength(from: connection)
            }
        }
    }

    /// The session is over, unless this was a stranger before the phone came.
    private func drop(_ connection: NWConnection) {
        guard counter == 0 else { return finish() }
        connection.cancel()
        phone = nil
    }

    private func show(_ picture: Data) {
        let units = ScreenShareWire.units(in: picture)
        let kind = { (unit: Data) in unit[unit.startIndex] & 0x1F }
        let new = units.filter { kind($0) == 7 || kind($0) == 8 } // sequence and picture settings
        if !new.isEmpty, new != settings {
            settings = new
            format = Self.format(from: new)
            if let format {
                let size = CMVideoFormatDescriptionGetDimensions(format)
                onSize(CGSize(width: Int(size.width), height: Int(size.height)))
            }
        }
        guard let format, let sample = Self.sample(units.filter { kind($0) == 1 || kind($0) == 5 }, format) else { return }
        if renderer.status == .failed || renderer.requiresFlushToResumeDecoding {
            renderer.flush()
            send(.refresh)
        }
        renderer.enqueue(sample)
    }

    private static func format(from settings: [Data]) -> CMVideoFormatDescription? {
        var format: CMVideoFormatDescription?
        let copies = settings.map { [UInt8]($0) }
        func with(_ index: Int, _ pointers: [UnsafePointer<UInt8>]) {
            guard index < copies.count else {
                CMVideoFormatDescriptionCreateFromH264ParameterSets(
                    allocator: nil, parameterSetCount: copies.count, parameterSetPointers: pointers,
                    parameterSetSizes: copies.map(\.count), nalUnitHeaderLength: 4, formatDescriptionOut: &format)
                return
            }
            copies[index].withUnsafeBufferPointer { with(index + 1, pointers + [$0.baseAddress!]) }
        }
        with(0, [])
        return format
    }

    /// One picture, with each unit's length in front of it instead of the mark, to show at once.
    private static func sample(_ units: [Data], _ format: CMVideoFormatDescription) -> CMSampleBuffer? {
        guard !units.isEmpty else { return nil }
        var data = Data()
        for unit in units {
            withUnsafeBytes(of: UInt32(unit.count).bigEndian) { data.append(contentsOf: $0) }
            data.append(unit)
        }
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(
            allocator: nil, memoryBlock: nil, blockLength: data.count, blockAllocator: nil, customBlockSource: nil,
            offsetToData: 0, dataLength: data.count, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block) == noErr,
            let block,
            data.withUnsafeBytes({ CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: data.count) }) == noErr
        else { return nil }
        var sample: CMSampleBuffer?, size = data.count
        guard CMSampleBufferCreateReady(
            allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: 1, sampleTimingEntryCount: 0,
            sampleTimingArray: nil, sampleSizeEntryCount: 1, sampleSizeArray: &size, sampleBufferOut: &sample) == noErr, let sample,
            let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true) as? [NSMutableDictionary]
        else { return nil }
        attachments.first?[kCMSampleAttachmentKey_DisplayImmediately] = true
        return sample
    }
}
