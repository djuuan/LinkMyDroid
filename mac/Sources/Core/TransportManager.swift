import Foundation
import Network

public enum LinkRoute: String, Sendable {
    case disconnected = "Disconnected"
    case lan = "Direct Wi-Fi"
    case relay = "Relay"
}

public protocol TransportDelegate: AnyObject, Sendable {
    /// `pairId` is the pairing the transport ran with, as the app can have moved on to another phone since.
    func transportDidChangeRoute(_ route: LinkRoute, pairId: String)
    func transportDidReceiveFrame(_ frame: LMDDecodedFrame, pairId: String)
    func transportDidLog(_ message: String)
}

public final class TransportManager: @unchecked Sendable {
    public static let defaultPort: UInt16 = 47821
    public static let bonjourType = "_linkmydroid._tcp"

    private let queue = DispatchQueue(label: "com.kenny.linkmydroid.transport")
    private var listener: NWListener?
    private var activeLanConn: NWConnection?
    /// Connections that haven't shown yet that they have the active phone's key.
    private var unverifiedLanConns: [NWConnection] = []
    private var refusedHosts: Set<String> = []

    private var relaySession: URLSession?
    private var relayTask: URLSessionWebSocketTask?
    private var relayPeerOnline = false
    private var relayReconnectWork: DispatchWorkItem?

    private var pairing: PairingRecord?
    private var keys: LMDDerivedKeys?
    private var sendEpoch: UInt32 = UInt32.random(in: 1...UInt32.max)
    private var sendSeq: UInt64 = 0
    private var lastRecvEpoch: UInt32 = 0
    private var lastRecvSeq: UInt64 = 0
    private var verifiedFrameCount = 0
    private var heartbeatTimer: DispatchSourceTimer?
    private let port: UInt16

    public weak var delegate: TransportDelegate?
    public private(set) var listeningPort: UInt16 = defaultPort
    public private(set) var currentRoute: LinkRoute = .disconnected

    public init(port: UInt16 = defaultPort) {
        self.port = port
    }

    /// Leaves a working link alone; rebuilds it only when the phone stays silent.
    public func verifyLink() {
        queue.async {
            guard self.currentRoute != .disconnected else { return }
            let countBefore = self.verifiedFrameCount
            self.sendJSONInternal(frameType: .ping, value: PingPongPayload())
            self.queue.asyncAfter(deadline: .now() + 3) {
                guard self.verifiedFrameCount == countBefore, self.currentRoute != .disconnected,
                      let pairing = self.pairing else { return }
                self.log("Phone did not answer; rebuilding the link")
                self.start(with: pairing)
            }
        }
    }

    public func start(with pairing: PairingRecord) {
        queue.async {
            self.stopLocked()
            self.pairing = pairing
            do {
                self.keys = try pairing.derivedKeys()
            } catch {
                self.log("Failed to derive protocol keys: \(error)")
                return
            }
            self.sendEpoch = UInt32.random(in: 1...UInt32.max)
            self.sendSeq = 0
            self.lastRecvEpoch = 0
            self.lastRecvSeq = 0

            self.startLanListenerLocked(pairing: pairing)
            if let relay = pairing.relayUrl, !relay.isEmpty {
                self.connectRelayLocked(urlString: relay, token: pairing.relayToken)
            }
            self.startHeartbeatLocked()
        }
    }

    public func stop() {
        queue.async {
            self.stopLocked()
        }
    }

    public func send(frameType: LMDFrameType, payload: Data) {
        queue.async {
            guard let keys = self.keys else { return }
            self.sendSeq &+= 1
            if self.sendSeq == 0 {
                self.sendEpoch = UInt32.random(in: 1...UInt32.max)
                self.sendSeq = 1
            }
            guard let wire = try? LMDCodec.encodeFrame(
                keys: keys,
                direction: .macToPhone,
                frameType: frameType,
                epoch: self.sendEpoch,
                seq: self.sendSeq,
                plaintext: payload
            ) else { return }

            if let conn = self.activeLanConn, conn.state == .ready {
                conn.send(content: wire, completion: .contentProcessed { _ in })
            } else if let ws = self.relayTask, self.relayPeerOnline {
                ws.send(.data(wire)) { _ in }
            }
        }
    }

    public func sendJSON<T: Encodable>(frameType: LMDFrameType, value: T) {
        if let data = try? JSONEncoder().encode(value) {
            send(frameType: frameType, payload: data)
        }
    }

    // MARK: - LAN TCP + Bonjour

    private func startLanListenerLocked(pairing: PairingRecord) {
        let tcpOpts = NWProtocolTCP.Options()
        tcpOpts.enableKeepalive = true
        tcpOpts.noDelay = true
        let params = NWParameters(tls: nil, tcp: tcpOpts)
        params.allowLocalEndpointReuse = true

        let port = NWEndpoint.Port(rawValue: self.port) ?? .any
        do {
            let l = try NWListener(using: params, on: port)
            let txt = NWTXTRecord([
                "v": "1",
                "pid": String(pairing.pairId.prefix(8)),
                "name": pairing.macName,
            ])
            // A name of its own for each pairing, so that a phone sees a new service when the Mac switches to it.
            l.service = NWListener.Service(name: "LinkMyDroid \(pairing.pairId.prefix(8))", type: Self.bonjourType, domain: nil, txtRecord: txt)
            l.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready:
                    if let p = l.port?.rawValue {
                        self.listeningPort = p
                        self.log("LAN listener ready on port \(p) (_linkmydroid._tcp)")
                    }
                case .failed(let err):
                    self.log("LAN listener failed: \(err)")
                    l.cancel()
                    // On a restart the previous listener can still hold the port for a moment.
                    self.queue.asyncAfter(deadline: .now() + 1) {
                        guard self.listener === l else { return }
                        self.startLanListenerLocked(pairing: pairing)
                    }
                default:
                    break
                }
            }
            l.newConnectionHandler = { [weak self] conn in
                self?.acceptLanConnectionLocked(conn)
            }
            l.start(queue: queue)
            self.listener = l
        } catch {
            log("Could not start LAN listener: \(error)")
        }
    }

    /// Other paired phones keep trying to connect too, so a connection replaces the active one only after its first
    /// frame decrypts with the active phone's key.
    private func acceptLanConnectionLocked(_ conn: NWConnection) {
        unverifiedLanConns.append(conn)
        conn.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                self.readNextLanChunkLocked(conn, deframer: LMDStreamDeframer())
            case .failed(let err):
                if self.activeLanConn === conn { self.log("LAN connection failed: \(err)") }
                self.dropLanConnectionLocked(conn)
            case .cancelled:
                self.dropLanConnectionLocked(conn)
            default:
                break
            }
        }
        conn.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 5) { [weak self] in
            if self?.unverifiedLanConns.contains(where: { $0 === conn }) == true { conn.cancel() }
        }
    }

    private func dropLanConnectionLocked(_ conn: NWConnection) {
        unverifiedLanConns.removeAll { $0 === conn }
        if activeLanConn === conn {
            activeLanConn = nil
            updateRouteLocked()
        }
    }

    private func readNextLanChunkLocked(_ conn: NWConnection, deframer: LMDStreamDeframer) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            var deframer = deframer
            if let data, !data.isEmpty {
                do {
                    for body in try deframer.append(data) {
                        guard self.handleLanBodyLocked(body, from: conn) else {
                            conn.cancel()
                            return
                        }
                    }
                } catch {
                    self.log("LAN framing error: \(error)")
                    conn.cancel()
                    return
                }
            }
            if isComplete || error != nil {
                conn.cancel()
                self.dropLanConnectionLocked(conn)
                return
            }
            self.readNextLanChunkLocked(conn, deframer: deframer)
        }
    }

    /// False when the connection has to be closed.
    private func handleLanBodyLocked(_ body: Data, from conn: NWConnection) -> Bool {
        guard let keys else { return false }
        let isActive = activeLanConn === conn
        // Neither: a newer connection has replaced this one.
        guard isActive || unverifiedLanConns.contains(where: { $0 === conn }) else { return false }
        do {
            let frame = try LMDCodec.decodeFrameBody(body, keys: keys, expectedDirection: .phoneToMac)
            if !isActive { activateLanConnectionLocked(conn) }
            dispatchVerifiedFrameLocked(frame)
            return true
        } catch {
            if isActive {
                log("Rejected frame: \(error)")
            } else if case .hostPort(let host, _) = conn.endpoint, refusedHosts.insert("\(host)").inserted {
                // Once per host: a phone that isn't the active one tries again every few seconds.
                log("Refused \(host): it doesn't have the active phone's key")
            }
            return isActive
        }
    }

    private func activateLanConnectionLocked(_ conn: NWConnection) {
        let previous = activeLanConn
        unverifiedLanConns.removeAll { $0 === conn }
        activeLanConn = conn
        previous?.cancel()
        lastRecvEpoch = 0
        lastRecvSeq = 0
        log("LAN connection active from \(conn.endpoint)")
        updateRouteLocked()
        sendJSONInternal(frameType: .ping, value: PingPongPayload())
    }

    // MARK: - Optional Relay WebSocket

    private func connectRelayLocked(urlString: String, token: String?) {
        guard let keys else { return }
        var base = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        if !base.contains("/ws") {
            base = base.hasSuffix("/") ? "\(base)ws" : "\(base)/ws"
        }
        guard var comps = URLComponents(string: base) else { return }
        var q = comps.queryItems ?? []
        q.append(URLQueryItem(name: "room", value: keys.relayRoomId))
        q.append(URLQueryItem(name: "role", value: "mac"))
        comps.queryItems = q
        guard let url = comps.url else { return }

        var req = URLRequest(url: url)
        if let token, !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        let session = URLSession(configuration: .default)
        let ws = session.webSocketTask(with: req)
        self.relaySession = session
        self.relayTask = ws
        ws.resume()
        log("Connecting to relay \(url.host ?? urlString)")
        receiveRelayMessageLocked(ws)
    }

    private func receiveRelayMessageLocked(_ ws: URLSessionWebSocketTask) {
        ws.receive { [weak self] result in
            guard let self else { return }
            self.queue.async {
                guard self.relayTask === ws else { return }
                switch result {
                case .success(let msg):
                    switch msg {
                    case .data(let wire):
                        if let keys = self.keys,
                           let frame = try? LMDCodec.decodeWireFrame(wire, keys: keys, expectedDirection: .phoneToMac) {
                            self.dispatchVerifiedFrameLocked(frame)
                        }
                    case .string(let text):
                        if let data = text.data(using: .utf8),
                           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                           (obj["type"] as? String) == "presence" {
                            self.relayPeerOnline = (obj["phone"] as? Bool) ?? false
                            self.updateRouteLocked()
                        }
                    @unknown default:
                        break
                    }
                    self.receiveRelayMessageLocked(ws)
                case .failure(let err):
                    self.log("Relay disconnected: \(err.localizedDescription)")
                    self.relayPeerOnline = false
                    self.relayTask = nil
                    self.updateRouteLocked()
                    self.scheduleRelayReconnectLocked()
                }
            }
        }
    }

    private func scheduleRelayReconnectLocked() {
        relayReconnectWork?.cancel()
        guard let relay = pairing?.relayUrl, !relay.isEmpty else { return }
        let token = pairing?.relayToken
        let work = DispatchWorkItem { [weak self] in
            self?.connectRelayLocked(urlString: relay, token: token)
        }
        relayReconnectWork = work
        queue.asyncAfter(deadline: .now() + 5, execute: work)
    }

    // MARK: - Frame Handling & Heartbeat

    private func dispatchVerifiedFrameLocked(_ frame: LMDDecodedFrame) {
        guard let pairId = pairing?.pairId else { return }
        if frame.epoch == lastRecvEpoch {
            guard frame.seq > lastRecvSeq else {
                log("Dropped replayed frame seq=\(frame.seq)")
                return
            }
        } else {
            lastRecvEpoch = frame.epoch
        }
        lastRecvSeq = frame.seq
        verifiedFrameCount += 1

        if frame.frameType == .ping {
            sendJSONInternal(frameType: .pong, value: PingPongPayload())
            return
        }
        if frame.frameType == .pong {
            return
        }
        delegate?.transportDidReceiveFrame(frame, pairId: pairId)
    }

    private func sendJSONInternal<T: Encodable>(frameType: LMDFrameType, value: T) {
        guard let keys, let data = try? JSONEncoder().encode(value) else { return }
        sendSeq &+= 1
        guard let wire = try? LMDCodec.encodeFrame(
            keys: keys, direction: .macToPhone, frameType: frameType,
            epoch: sendEpoch, seq: sendSeq, plaintext: data
        ) else { return }
        if let conn = activeLanConn, conn.state == .ready {
            conn.send(content: wire, completion: .contentProcessed { _ in })
        } else if let ws = relayTask, relayPeerOnline {
            ws.send(.data(wire)) { _ in }
        }
    }

    private func startHeartbeatLocked() {
        heartbeatTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 15, repeating: 15)
        timer.setEventHandler { [weak self] in
            guard let self, self.currentRoute != .disconnected else { return }
            self.sendJSONInternal(frameType: .ping, value: PingPongPayload())
        }
        timer.resume()
        heartbeatTimer = timer
    }

    private func updateRouteLocked() {
        let next: LinkRoute
        if let conn = activeLanConn, conn.state == .ready {
            next = .lan
        } else if relayPeerOnline && relayTask != nil {
            next = .relay
        } else {
            next = .disconnected
        }
        if next != currentRoute {
            currentRoute = next
            if let pairId = pairing?.pairId { delegate?.transportDidChangeRoute(next, pairId: pairId) }
        }
    }

    private func stopLocked() {
        heartbeatTimer?.cancel()
        heartbeatTimer = nil
        relayReconnectWork?.cancel()
        relayReconnectWork = nil
        activeLanConn?.cancel()
        activeLanConn = nil
        unverifiedLanConns.forEach { $0.cancel() }
        unverifiedLanConns.removeAll()
        refusedHosts.removeAll()
        listener?.cancel()
        listener = nil
        relayTask?.cancel(with: .normalClosure, reason: nil)
        relayTask = nil
        relaySession?.invalidateAndCancel()
        relaySession = nil
        relayPeerOnline = false
        updateRouteLocked()
    }

    private func log(_ message: String) {
        delegate?.transportDidLog(message)
    }
}
