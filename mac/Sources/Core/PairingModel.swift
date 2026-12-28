import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import Darwin
import Foundation

public struct PairingRecord: Codable, Sendable, Equatable {
    public let pairId: String
    public let masterKeyB64Url: String
    public let macId: String
    public var macName: String
    public let bleUuid: String
    public var phoneName: String?
    public var relayUrl: String?
    public var relayToken: String?

    public var masterKeyData: Data? {
        Data(lmdBase64Url: masterKeyB64Url)
    }

    public func derivedKeys() throws -> LMDDerivedKeys {
        guard let data = masterKeyData else { throw LMDProtocolError.invalidKeyLength }
        return try LMDDerivedKeys(masterKey: data, pairId: pairId)
    }

    public static func generateNew(
        macName: String = Host.current().localizedName ?? "Mac",
        relayUrl: String? = nil,
        relayToken: String? = nil
    ) -> PairingRecord {
        var pidBytes = [UInt8](repeating: 0, count: 16)
        _ = SecRandomCopyBytes(kSecRandomDefault, pidBytes.count, &pidBytes)
        var keyBytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, keyBytes.count, &keyBytes)
        return PairingRecord(
            pairId: Data(pidBytes).lmdHexString,
            masterKeyB64Url: Data(keyBytes).lmdBase64Url,
            macId: UUID().uuidString.lowercased(),
            macName: macName,
            bleUuid: UUID().uuidString.uppercased(),
            phoneName: nil,
            relayUrl: relayUrl?.isEmpty == true ? nil : relayUrl,
            relayToken: relayToken?.isEmpty == true ? nil : relayToken
        )
    }

    public func qrURI(lanHost: String?, lanPort: UInt16) -> String {
        var comps = URLComponents()
        comps.scheme = "linkmydroid"
        comps.host = "pair"
        var items: [URLQueryItem] = [
            URLQueryItem(name: "v", value: "1"),
            URLQueryItem(name: "pid", value: pairId),
            URLQueryItem(name: "k", value: masterKeyB64Url),
            URLQueryItem(name: "mid", value: macId),
            URLQueryItem(name: "name", value: macName),
            URLQueryItem(name: "port", value: String(lanPort)),
            URLQueryItem(name: "ble", value: bleUuid),
        ]
        if let lanHost, !lanHost.isEmpty {
            items.append(URLQueryItem(name: "host", value: lanHost))
        }
        if let relayUrl, !relayUrl.isEmpty {
            items.append(URLQueryItem(name: "relay", value: relayUrl))
        }
        if let relayToken, !relayToken.isEmpty {
            items.append(URLQueryItem(name: "rtok", value: relayToken))
        }
        comps.queryItems = items
        return comps.string ?? ""
    }

    public static func parse(qrURI: String) -> (record: PairingRecord, host: String?, port: UInt16)? {
        guard let comps = URLComponents(string: qrURI),
              comps.scheme == "linkmydroid",
              comps.host == "pair",
              let items = comps.queryItems else { return nil }
        let dict = Dictionary(uniqueKeysWithValues: items.compactMap { item -> (String, String)? in
            guard let v = item.value else { return nil }
            return (item.name, v)
        })
        guard dict["v"] == "1",
              let pid = dict["pid"], !pid.isEmpty,
              let k = dict["k"], Data(lmdBase64Url: k)?.count == 32,
              let mid = dict["mid"], !mid.isEmpty,
              let name = dict["name"],
              let ble = dict["ble"], !ble.isEmpty else { return nil }
        let port = UInt16(dict["port"] ?? "") ?? 47821
        let rec = PairingRecord(
            pairId: pid,
            masterKeyB64Url: k,
            macId: mid,
            macName: name,
            bleUuid: ble,
            phoneName: nil,
            relayUrl: dict["relay"],
            relayToken: dict["rtok"]
        )
        return (rec, dict["host"], port)
    }
}

public enum NetworkInfo {
    public static func primaryIPv4Address() -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }

        var fallback: String?
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let current = cursor {
            defer { cursor = current.pointee.ifa_next }
            let flags = Int32(current.pointee.ifa_flags)
            guard (flags & IFF_UP) != 0, (flags & IFF_LOOPBACK) == 0 else { continue }
            guard let sa = current.pointee.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET) else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                let ip = String(decoding: host.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
                let ifName = String(cString: current.pointee.ifa_name)
                if ifName == "en0" { return ip }
                if fallback == nil && !ip.hasPrefix("169.254.") { fallback = ip }
            }
        }
        return fallback
    }
}

public enum QRRenderer {
    public static func render(string: String, size: CGFloat = 240) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scale = max(1, floor(size / output.extent.width))
        let transformed = output.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let ctx = CIContext()
        guard let cg = ctx.createCGImage(transformed, from: transformed.extent) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: transformed.extent.width, height: transformed.extent.height))
    }
}
