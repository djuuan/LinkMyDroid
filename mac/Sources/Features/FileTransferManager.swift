import CryptoKit
import Foundation

public struct FileTransferRecord: Identifiable, Sendable {
    public enum Direction: String, Sendable {
        case sending = "Sending"
        case receiving = "Receiving"
    }
    public enum Status: String, Sendable {
        case pending = "Pending"
        case active = "In Progress"
        case completed = "Completed"
        case failed = "Failed"
        case cancelled = "Cancelled"
    }

    public let id: String
    public let fileName: String
    public let relativePath: String
    public let direction: Direction
    public let totalBytes: Int64
    public var transferredBytes: Int64
    public var status: Status
    public var localURL: URL?
    public var error: String?
    public let startedAt: Date

    public var progress: Double {
        guard totalBytes > 0 else { return status == .completed ? 1.0 : 0.0 }
        return min(1.0, Double(transferredBytes) / Double(totalBytes))
    }
}

private struct OutgoingJob {
    let transferId: String
    let fileURL: URL
    let relativePath: String
    let totalBytes: Int64
    let sha256: String
    let chunkSize: Int
}

private final class IncomingJob {
    let offer: FileOfferPayload
    let destinationURL: URL
    let partURL: URL
    var handle: FileHandle?
    var receivedBytes: Int64

    init(offer: FileOfferPayload, destinationURL: URL, partURL: URL, receivedBytes: Int64) {
        self.offer = offer
        self.destinationURL = destinationURL
        self.partURL = partURL
        self.receivedBytes = receivedBytes
    }
}

@MainActor
@Observable
public final class FileTransferManager {
    public nonisolated static let defaultChunkSize = 256 * 1024
    public nonisolated static let maxFileBytes: Int64 = 1_073_741_824 // 1 GiB

    public var transfers: [FileTransferRecord] = []
    public var downloadsDirectory: URL

    private var outgoingJobs: [String: OutgoingJob] = [:]
    private var outgoingTasks: [String: Task<Void, Never>] = [:]
    private var incomingJobs: [String: IncomingJob] = [:]

    public var onSendOffer: ((FileOfferPayload) -> Void)?
    public var onSendResume: ((FileResumePayload) -> Void)?
    public var onSendChunk: ((String, UInt64, Data) -> Void)?
    public var onSendAck: ((FileAckPayload) -> Void)?
    public var onSendCancel: ((FileCancelPayload) -> Void)?
    public var onPhotoFileReceived: ((String, URL) -> Void)?
    public var onTransferFinished: ((FileTransferRecord) -> Void)?

    public init() {
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first!
        self.downloadsDirectory = downloads.appendingPathComponent("LinkMyDroid", isDirectory: true)
        try? FileManager.default.createDirectory(at: downloadsDirectory, withIntermediateDirectories: true)
    }

    public func sendItems(_ urls: [URL]) {
        let expanded = expandFiles(urls)
        guard !expanded.isEmpty else { return }
        let batchId = UUID().uuidString
        let batchTotal = expanded.count

        for (fileURL, relPath) in expanded {
            Task.detached { [weak self] in
                guard let self else { return }
                guard let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
                      let size = attrs[.size] as? Int64,
                      size <= Self.maxFileBytes else { return }
                let hash = Self.computeSHA256(url: fileURL) ?? ""
                let tid = UUID().uuidString
                let job = OutgoingJob(
                    transferId: tid,
                    fileURL: fileURL,
                    relativePath: relPath,
                    totalBytes: size,
                    sha256: hash,
                    chunkSize: Self.defaultChunkSize
                )
                let offer = FileOfferPayload(
                    transferId: tid,
                    relativePath: relPath,
                    fileName: fileURL.lastPathComponent,
                    totalBytes: size,
                    chunkSize: Self.defaultChunkSize,
                    sha256: hash,
                    batchId: batchId,
                    batchTotal: batchTotal
                )
                await MainActor.run {
                    self.outgoingJobs[tid] = job
                    self.transfers.insert(
                        FileTransferRecord(
                            id: tid,
                            fileName: fileURL.lastPathComponent,
                            relativePath: relPath,
                            direction: .sending,
                            totalBytes: size,
                            transferredBytes: 0,
                            status: .pending,
                            localURL: fileURL,
                            error: nil,
                            startedAt: Date()
                        ),
                        at: 0
                    )
                    self.onSendOffer?(offer)
                }
            }
        }
    }

    public func handleFileResume(_ resume: FileResumePayload) {
        guard let job = outgoingJobs[resume.transferId] else { return }
        if !resume.accepted {
            updateRecord(id: resume.transferId) { rec in
                rec.status = .failed
                rec.error = resume.reason ?? "Rejected by phone"
            }
            outgoingJobs.removeValue(forKey: resume.transferId)
            return
        }
        updateRecord(id: resume.transferId) { rec in
            rec.status = .active
            rec.transferredBytes = resume.offset
        }
        startSendingChunks(job: job, startOffset: UInt64(max(0, resume.offset)))
    }

    public func handleFileAck(_ ack: FileAckPayload) {
        updateRecord(id: ack.transferId) { rec in
            rec.transferredBytes = ack.receivedBytes
            if let err = ack.error {
                rec.status = .failed
                rec.error = err
            } else if ack.complete {
                rec.status = (ack.verified == false) ? .failed : .completed
                if ack.verified == false {
                    rec.error = "Checksum mismatch"
                }
            }
        }
        if ack.complete || ack.error != nil {
            outgoingTasks[ack.transferId]?.cancel()
            outgoingTasks.removeValue(forKey: ack.transferId)
            outgoingJobs.removeValue(forKey: ack.transferId)
            if let rec = transfers.first(where: { $0.id == ack.transferId }) {
                onTransferFinished?(rec)
            }
        }
    }

    public func handleFileOffer(_ offer: FileOfferPayload) {
        guard offer.totalBytes >= 0, offer.totalBytes <= Self.maxFileBytes else {
            onSendResume?(FileResumePayload(transferId: offer.transferId, offset: 0, accepted: false, reason: "File exceeds 1 GiB limit"))
            return
        }
        let cleanRel = LMDCodec.sanitizeRelativePath(offer.relativePath.isEmpty ? offer.fileName : offer.relativePath)
        let dest = downloadsDirectory.appendingPathComponent(cleanRel).standardizedFileURL
        guard dest.path.hasPrefix(downloadsDirectory.standardizedFileURL.path) else {
            onSendResume?(FileResumePayload(transferId: offer.transferId, offset: 0, accepted: false, reason: "Invalid path"))
            return
        }
        try? FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)

        let partURL = dest.appendingPathExtension("lmdpart")
        var existingBytes: Int64 = 0
        if let attrs = try? FileManager.default.attributesOfItem(atPath: partURL.path),
           let sz = attrs[.size] as? Int64,
           sz <= offer.totalBytes {
            existingBytes = sz
        } else {
            FileManager.default.createFile(atPath: partURL.path, contents: nil)
        }

        let job = IncomingJob(offer: offer, destinationURL: dest, partURL: partURL, receivedBytes: existingBytes)
        job.handle = try? FileHandle(forUpdating: partURL)
        if existingBytes > 0 {
            try? job.handle?.seek(toOffset: UInt64(existingBytes))
        }
        incomingJobs[offer.transferId] = job

        transfers.insert(
            FileTransferRecord(
                id: offer.transferId,
                fileName: dest.lastPathComponent,
                relativePath: cleanRel,
                direction: .receiving,
                totalBytes: offer.totalBytes,
                transferredBytes: existingBytes,
                status: .active,
                localURL: dest,
                error: nil,
                startedAt: Date()
            ),
            at: 0
        )

        onSendResume?(FileResumePayload(transferId: offer.transferId, offset: existingBytes, accepted: true, reason: nil))
        if offer.totalBytes == 0 {
            finalizeIncoming(job: job)
        }
    }

    public func handleFileChunk(transferId: String, offset: UInt64, data: Data) {
        guard let job = incomingJobs[transferId], let handle = job.handle else { return }
        do {
            try handle.seek(toOffset: offset)
            try handle.write(contentsOf: data)
            job.receivedBytes = max(job.receivedBytes, Int64(offset) + Int64(data.count))
            updateRecord(id: transferId) { rec in
                rec.transferredBytes = job.receivedBytes
            }
            if job.receivedBytes >= job.offer.totalBytes {
                finalizeIncoming(job: job)
            } else if job.receivedBytes % (Int64(job.offer.chunkSize) * 4) == 0 {
                onSendAck?(FileAckPayload(transferId: transferId, receivedBytes: job.receivedBytes, complete: false, verified: nil, error: nil))
            }
        } catch {
            failIncoming(job: job, reason: error.localizedDescription)
        }
    }

    public func handleFileCancel(_ cancel: FileCancelPayload) {
        outgoingTasks[cancel.transferId]?.cancel()
        outgoingTasks.removeValue(forKey: cancel.transferId)
        outgoingJobs.removeValue(forKey: cancel.transferId)
        if let inc = incomingJobs.removeValue(forKey: cancel.transferId) {
            try? inc.handle?.close()
        }
        updateRecord(id: cancel.transferId) { rec in
            rec.status = .cancelled
            rec.error = cancel.reason
        }
    }

    public func cancelTransfer(_ id: String) {
        handleFileCancel(FileCancelPayload(transferId: id, reason: "Cancelled by user"))
        onSendCancel?(FileCancelPayload(transferId: id, reason: "Cancelled by user"))
    }

    /// Stops for good, before another phone takes over.
    public func shutDown() {
        let partial = incomingJobs.values.map(\.partURL)
        for transfer in transfers where transfer.status == .active || transfer.status == .pending {
            cancelTransfer(transfer.id)
        }
        // The next phone would resume a file with the same name from these.
        for url in partial { try? FileManager.default.removeItem(at: url) }
        // A file that is still being read must not be offered to the next phone.
        onSendOffer = nil
        onSendChunk = nil
    }

    private func finalizeIncoming(job: IncomingJob) {
        try? job.handle?.close()
        job.handle = nil
        incomingJobs.removeValue(forKey: job.offer.transferId)

        let actualHash = Self.computeSHA256(url: job.partURL) ?? ""
        let verified = job.offer.sha256.isEmpty || actualHash.lowercased() == job.offer.sha256.lowercased()
        if !verified {
            try? FileManager.default.removeItem(at: job.partURL)
            updateRecord(id: job.offer.transferId) { rec in
                rec.status = .failed
                rec.error = "SHA-256 verification failed"
            }
            onSendAck?(FileAckPayload(transferId: job.offer.transferId, receivedBytes: job.receivedBytes, complete: true, verified: false, error: "SHA-256 mismatch"))
            return
        }

        let finalURL = uniqueDestination(for: job.destinationURL)
        do {
            try FileManager.default.moveItem(at: job.partURL, to: finalURL)
            updateRecord(id: job.offer.transferId) { rec in
                rec.status = .completed
                rec.transferredBytes = job.offer.totalBytes
                rec.localURL = finalURL
            }
            onSendAck?(FileAckPayload(transferId: job.offer.transferId, receivedBytes: job.offer.totalBytes, complete: true, verified: true, error: nil))
            if let bid = job.offer.batchId, bid.hasPrefix("photo:") {
                let photoId = String(bid.dropFirst("photo:".count))
                onPhotoFileReceived?(photoId, finalURL)
            } else if let rec = transfers.first(where: { $0.id == job.offer.transferId }) {
                onTransferFinished?(rec)
            }
        } catch {
            failIncoming(job: job, reason: error.localizedDescription)
        }
    }

    private func failIncoming(job: IncomingJob, reason: String) {
        try? job.handle?.close()
        job.handle = nil
        incomingJobs.removeValue(forKey: job.offer.transferId)
        updateRecord(id: job.offer.transferId) { rec in
            rec.status = .failed
            rec.error = reason
        }
        onSendAck?(FileAckPayload(transferId: job.offer.transferId, receivedBytes: job.receivedBytes, complete: true, verified: false, error: reason))
    }

    private func startSendingChunks(job: OutgoingJob, startOffset: UInt64) {
        outgoingTasks[job.transferId]?.cancel()
        outgoingTasks[job.transferId] = Task.detached { [weak self] in
            guard let self else { return }
            guard let fh = try? FileHandle(forReadingFrom: job.fileURL) else { return }
            defer { try? fh.close() }
            var offset = startOffset
            try? fh.seek(toOffset: offset)

            while !Task.isCancelled {
                let data = (try? fh.read(upToCount: job.chunkSize)) ?? Data()
                if data.isEmpty { break }
                let currentOffset = offset
                offset += UInt64(data.count)
                await MainActor.run {
                    self.onSendChunk?(job.transferId, currentOffset, data)
                    self.updateRecord(id: job.transferId) { rec in
                        rec.transferredBytes = Int64(offset)
                    }
                }
                // Mild pacing so socket buffers stay responsive for clipboard/control frames
                try? await Task.sleep(for: .milliseconds(4))
            }
        }
    }

    private func expandFiles(_ urls: [URL]) -> [(URL, String)] {
        var result: [(URL, String)] = []
        let fm = FileManager.default
        for url in urls {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            if !isDir.boolValue {
                result.append((url, url.lastPathComponent))
            } else {
                let rootName = url.lastPathComponent
                if let enumerator = fm.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey]) {
                    while let child = enumerator.nextObject() as? URL {
                        let vals = try? child.resourceValues(forKeys: [.isRegularFileKey])
                        if vals?.isRegularFile == true {
                            let suffix = child.path.replacingOccurrences(of: url.path + "/", with: "")
                            result.append((child, "\(rootName)/\(suffix)"))
                        }
                    }
                }
            }
        }
        return result
    }

    private func uniqueDestination(for url: URL) -> URL {
        let fm = FileManager.default
        if !fm.fileExists(atPath: url.path) { return url }
        let stem = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension
        let dir = url.deletingLastPathComponent()
        for i in 1...999 {
            let name = ext.isEmpty ? "\(stem) (\(i))" : "\(stem) (\(i)).\(ext)"
            let candidate = dir.appendingPathComponent(name)
            if !fm.fileExists(atPath: candidate.path) { return candidate }
        }
        return url
    }

    private func updateRecord(id: String, mutate: (inout FileTransferRecord) -> Void) {
        if let idx = transfers.firstIndex(where: { $0.id == id }) {
            mutate(&transfers[idx])
        }
    }

    private nonisolated static func computeSHA256(url: URL) -> String? {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? fh.close() }
        var hasher = SHA256()
        while let chunk = try? fh.read(upToCount: 512 * 1024), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return Data(hasher.finalize()).lmdHexString
    }
}
