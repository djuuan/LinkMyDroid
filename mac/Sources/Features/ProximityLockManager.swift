import CoreBluetooth
import Darwin
import Foundation

@MainActor
@Observable
public final class ProximityLockManager: NSObject, CBCentralManagerDelegate {
    public var enabled: Bool = false {
        didSet { updateScanning() }
    }
    public var rssiThreshold: Int = -82
    public var graceSeconds: TimeInterval = 12
    public var latestRSSI: Int?
    public var bluetoothState: String = "Idle"

    private var central: CBCentralManager?
    private var targetUUID: CBUUID?
    private var smoothedRSSI: Double?
    private var lastNearDate: Date = Date()
    private var watchdogTimer: Timer?
    private var lockedForCurrentAway = false

    public override init() {
        super.init()
    }

    public func configure(bleUuid: String?) {
        if let bleUuid, let uuid = UUID(uuidString: bleUuid) {
            targetUUID = CBUUID(nsuuid: uuid)
        } else {
            targetUUID = nil
        }
        latestRSSI = nil
        smoothedRSSI = nil
        updateScanning()
    }

    private func updateScanning() {
        watchdogTimer?.invalidate()
        watchdogTimer = nil
        guard enabled, targetUUID != nil else {
            central?.stopScan()
            latestRSSI = nil
            smoothedRSSI = nil
            bluetoothState = enabled ? "No paired BLE beacon" : "Off"
            return
        }
        if central == nil {
            central = CBCentralManager(delegate: self, queue: .main)
        } else if central?.state == .poweredOn, let uuid = targetUUID {
            startScan(uuid: uuid)
        }
    }

    private func startScan(uuid: CBUUID) {
        bluetoothState = "Scanning"
        lastNearDate = Date()
        lockedForCurrentAway = true // a phone can only leave once it has been near
        central?.scanForPeripherals(
            withServices: [uuid],
            options: [CBCentralManagerScanOptionAllowDuplicatesKey: true]
        )
        watchdogTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.evaluateAbsence()
            }
        }
    }

    private func evaluateAbsence() {
        guard enabled, !lockedForCurrentAway else { return }
        if Date().timeIntervalSince(lastNearDate) >= graceSeconds {
            lockedForCurrentAway = true
            Self.lockScreenNow()
        }
    }

    public nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let st = central.state
        Task { @MainActor [weak self] in
            guard let self else { return }
            switch st {
            case .poweredOn:
                if self.enabled, let uuid = self.targetUUID {
                    self.startScan(uuid: uuid)
                } else {
                    self.bluetoothState = "Ready"
                }
            case .poweredOff:
                self.bluetoothState = "Bluetooth Off"
            case .unauthorized:
                self.bluetoothState = "Bluetooth Permission Denied"
            default:
                self.bluetoothState = "Unavailable"
            }
        }
    }

    public nonisolated func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        let rssiVal = RSSI.intValue
        guard rssiVal < 0, rssiVal > -127 else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            let alpha = 0.35
            let next = (self.smoothedRSSI == nil) ? Double(rssiVal) : (alpha * Double(rssiVal) + (1 - alpha) * self.smoothedRSSI!)
            self.smoothedRSSI = next
            self.latestRSSI = Int(next.rounded())
            if Int(next.rounded()) >= self.rssiThreshold {
                self.lastNearDate = Date()
                self.lockedForCurrentAway = false
            }
        }
    }

    /// Locks the macOS screen immediately using the system login framework, with pmset fallback.
    public static func lockScreenNow() {
        if let handle = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/Current/login", RTLD_LAZY),
           let sym = dlsym(handle, "SACLockScreenImmediate") {
            typealias LockFn = @convention(c) () -> Void
            let fn = unsafeBitCast(sym, to: LockFn.self)
            fn()
            return
        }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        proc.arguments = ["displaysleepnow"]
        try? proc.run()
    }
}
