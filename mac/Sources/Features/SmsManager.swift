import Foundation

@MainActor
@Observable
public final class SmsManager {
    public var threads: [SmsThreadItem] = []
    public var selectedThreadId: Int64?
    public var messagesByThread: [Int64: [SmsMessageItem]] = [:]
    public var isLoadingThreads: Bool = false
    public var isSending: Bool = false
    public var lastError: String?

    public var onRequestThreads: ((Int) -> Void)?
    public var onRequestMessages: ((Int64, Int) -> Void)?
    public var onSendSms: ((SmsSendReqPayload) -> Void)?

    public init() {}

    public func refreshThreads(limit: Int = 50) {
        isLoadingThreads = true
        lastError = nil
        onRequestThreads?(limit)
    }

    public func selectThread(_ threadId: Int64) {
        selectedThreadId = threadId
        onRequestMessages?(threadId, 100)
    }

    public func sendReply(to address: String, body: String) {
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !address.isEmpty else { return }
        isSending = true
        lastError = nil
        let req = SmsSendReqPayload(address: address, body: trimmed, requestId: UUID().uuidString)
        onSendSms?(req)
    }

    public func handleThreads(_ res: SmsListResPayload) {
        isLoadingThreads = false
        threads = res.threads.sorted { $0.ts > $1.ts }
        if selectedThreadId == nil, let first = threads.first {
            selectThread(first.threadId)
        }
    }

    public func handleMessages(_ res: SmsMessagesResPayload) {
        messagesByThread[res.threadId] = res.messages.sorted { $0.ts < $1.ts }
    }

    public func handleSendResult(_ res: SmsSendResPayload) {
        isSending = false
        if !res.ok {
            lastError = res.error ?? "Failed to send SMS"
        } else if let tid = selectedThreadId {
            onRequestMessages?(tid, 100)
        }
    }
}
