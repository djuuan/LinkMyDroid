import Foundation

public struct CastDevice: Identifiable, Hashable, Sendable {
    public var id: String { serial }
    public let serial: String
    public let state: String
    public let model: String?
    public var isWireless: Bool { serial.contains(":") }
}

public struct CastOptions: Codable, Sendable, Equatable {
    public var turnScreenOff: Bool = true
    public var stayAwake: Bool = true
    public var forwardAudio: Bool = true
    public var maxBitrateMbps: Int = 12
    public var maxFps: Int = 60
    public var maxSize: Int = 0 // 0 = native
    public var alwaysOnTop: Bool = false

    public init() {}
}

@MainActor
@Observable
public final class ScreenCastManager {
    public var devices: [CastDevice] = []
    public var selectedSerial: String?
    public var options = CastOptions()
    public var isRunning: Bool = false
    public var statusMessage: String = "Ready"
    public var lastError: String?
    public var wirelessAddress: String = ""
    /// Whether to select this device without asking. Any, unless the app knows it can be the wrong phone.
    public var canPickByItself: (CastDevice) -> Bool = { _ in true }

    private var castProcess: Process?

    public init() {}

    public var scrcpyRootURL: URL? {
        Bundle.main.resourceURL?.appendingPathComponent("scrcpy", isDirectory: true)
    }

    public var adbURL: URL? {
        guard let root = scrcpyRootURL else { return nil }
        let url = root.appendingPathComponent("adb")
        return FileManager.default.isExecutableFile(atPath: url.path) ? url : nil
    }

    public var scrcpyExecutableURL: URL? {
        guard let root = scrcpyRootURL else { return nil }
        let bundled = root.appendingPathComponent("scrcpy.app/Contents/MacOS/scrcpy")
        if FileManager.default.isExecutableFile(atPath: bundled.path) { return bundled }
        let direct = root.appendingPathComponent("scrcpy")
        return FileManager.default.isExecutableFile(atPath: direct.path) ? direct : nil
    }

    public var isToolingAvailable: Bool {
        adbURL != nil && scrcpyExecutableURL != nil
    }

    public func refreshDevices() {
        guard let adb = adbURL else {
            lastError = "Bundled adb/scrcpy not found inside app bundle."
            return
        }
        statusMessage = "Scanning ADB devices…"
        Task.detached { [weak self] in
            let output = Self.runAndCapture(executable: adb, args: ["devices", "-l"])
            let parsed = Self.parseAdbDevices(output)
            await MainActor.run {
                guard let self else { return }
                self.devices = parsed
                if self.selectedSerial == nil || !parsed.contains(where: { $0.serial == self.selectedSerial }) {
                    let candidates = parsed.filter(self.canPickByItself)
                    self.selectedSerial = candidates.first(where: { $0.state == "device" })?.serial ?? candidates.first?.serial
                }
                self.statusMessage = parsed.isEmpty ? "No ADB devices detected" : "\(parsed.count) device(s) available"
            }
        }
    }

    public func connectWireless(host: String, port: Int, thenCast: Bool = false) {
        let target = "\(host):\(port)"
        wirelessAddress = target
        connectWirelessTarget(target, thenCast: thenCast)
    }

    public func connectWirelessTarget(_ target: String, thenCast: Bool = false) {
        let trimmed = target.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let adb = adbURL else { return }
        statusMessage = "Connecting to \(trimmed)…"
        lastError = nil
        Task.detached { [weak self] in
            let out = Self.runAndCapture(executable: adb, args: ["connect", trimmed])
            await MainActor.run {
                guard let self else { return }
                if out.lowercased().contains("connected") {
                    self.statusMessage = out.trimmingCharacters(in: .whitespacesAndNewlines)
                    self.refreshDevices()
                    // Asked again, as connecting takes a while and the user can switch phones meanwhile.
                    if thenCast, self.canPickByItself(CastDevice(serial: trimmed, state: "device", model: nil)) {
                        self.startCast(serial: trimmed)
                    }
                } else {
                    self.lastError = out.trimmingCharacters(in: .whitespacesAndNewlines)
                    self.statusMessage = "Wireless ADB connect failed"
                }
            }
        }
    }

    public func startCast(serial: String? = nil) {
        stopCast()
        guard let scrcpy = scrcpyExecutableURL, let adb = adbURL, let root = scrcpyRootURL else {
            lastError = "Bundled scrcpy is missing. Rebuild with ./build.sh mac or ./build.sh cast."
            return
        }
        let targetSerial = serial ?? selectedSerial
        let args = Self.buildScrcpyArguments(serial: targetSerial, options: options)

        let proc = Process()
        proc.executableURL = scrcpy
        proc.arguments = args
        var env = ProcessInfo.processInfo.environment
        env["ADB"] = adb.path
        env["SCRCPY_SERVER_PATH"] = root.appendingPathComponent("scrcpy-server").path
        proc.environment = env

        let stderrPipe = Pipe()
        proc.standardError = stderrPipe
        proc.terminationHandler = { [weak self] p in
            let errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
            let errStr = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isRunning = false
                self.castProcess = nil
                if p.terminationStatus != 0 && !errStr.isEmpty {
                    self.lastError = errStr.components(separatedBy: .newlines).suffix(3).joined(separator: "\n")
                    self.statusMessage = "Screen cast ended with error"
                } else {
                    self.statusMessage = "Screen cast stopped"
                }
            }
        }

        do {
            try proc.run()
            castProcess = proc
            isRunning = true
            lastError = nil
            statusMessage = targetSerial.map { "Casting \($0)" } ?? "Casting phone screen"
        } catch {
            lastError = error.localizedDescription
            statusMessage = "Failed to launch scrcpy"
        }
    }

    public func stopCast() {
        if let proc = castProcess, proc.isRunning {
            proc.terminate()
        }
        castProcess = nil
        isRunning = false
    }

    public nonisolated static func buildScrcpyArguments(serial: String?, options: CastOptions) -> [String] {
        var args: [String] = ["--window-title", "LinkMyDroid Cast"]
        if let serial, !serial.isEmpty {
            args.append(contentsOf: ["-s", serial])
        }
        if options.turnScreenOff { args.append("--turn-screen-off") }
        if options.stayAwake { args.append("--stay-awake") }
        if !options.forwardAudio { args.append("--no-audio") }
        if options.alwaysOnTop { args.append("--always-on-top") }
        if options.maxBitrateMbps > 0 {
            args.append(contentsOf: ["--video-bit-rate", "\(options.maxBitrateMbps)M"])
        }
        if options.maxFps > 0 {
            args.append(contentsOf: ["--max-fps", "\(options.maxFps)"])
        }
        if options.maxSize > 0 {
            args.append(contentsOf: ["--max-size", "\(options.maxSize)"])
        }
        return args
    }

    public nonisolated static func parseAdbDevices(_ output: String) -> [CastDevice] {
        var results: [CastDevice] = []
        for rawLine in output.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("List of devices") || line.hasPrefix("*") { continue }
            let parts = line.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            guard parts.count >= 2 else { continue }
            let serial = parts[0]
            let state = parts[1]
            let modelPart = parts.first(where: { $0.hasPrefix("model:") })?
                .replacingOccurrences(of: "model:", with: "")
                .replacingOccurrences(of: "_", with: " ")
            results.append(CastDevice(serial: serial, state: state, model: modelPart))
        }
        return results
    }

    private nonisolated static func runAndCapture(executable: URL, args: [String]) -> String {
        let proc = Process()
        proc.executableURL = executable
        proc.arguments = args
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe
        do {
            try proc.run()
            proc.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            return String(data: data, encoding: .utf8) ?? ""
        } catch {
            return error.localizedDescription
        }
    }
}
