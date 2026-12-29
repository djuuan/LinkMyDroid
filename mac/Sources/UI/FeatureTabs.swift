import AppKit
import SwiftUI

// MARK: - Overview (Home)

struct OverviewTab: View {
    @Bindable var appState: AppState
    let onSelect: (DashboardSection) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if let active = appState.activeIncomingTransfer ?? appState.activeOutgoingTransfer {
                    transferBanner(active)
                }

                HStack(alignment: .top, spacing: 20) {
                    recentNotifications
                        .frame(maxWidth: .infinity)
                    recentClipboard
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(24)
            .frame(maxWidth: 1120)
            .frame(maxWidth: .infinity)
        }
    }

    private func transferBanner(_ rec: FileTransferRecord) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                LMDIconBadge(
                    icon: rec.direction == .receiving ? "arrow.down" : "arrow.up",
                    fill: LMDTheme.accentContainer,
                    tint: LMDTheme.onAccentContainer
                )
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(rec.direction == .receiving ? "Receiving" : "Sending") \(rec.fileName)")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(LMDTheme.ink)
                        .lineLimit(1)
                    Text(rec.direction == .receiving ? "From \(appState.phoneName)" : "To \(appState.phoneName)")
                        .font(.system(size: 12))
                        .foregroundStyle(LMDTheme.secondaryInk)
                }
                Spacer()
                Text("\(Int((rec.progress * 100).rounded()))%")
                    .font(.system(size: 12.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(LMDTheme.secondaryInk)
                LMDTextButton(title: "Cancel", height: 28) {
                    appState.files.cancelTransfer(rec.id)
                }
            }
            LMDProgressBar(fraction: rec.progress)
        }
        .padding(12)
        .lmdCard()
    }

    private var recentNotifications: some View {
        let items = Array(appState.notifications.items.prefix(5))
        return VStack(alignment: .leading, spacing: 8) {
            sectionHeader("Recent notifications", link: "Show all") { onSelect(.notifications) }
            if items.isEmpty {
                emptyRow(icon: "bell", text: "Notifications from your phone appear here.")
            } else {
                VStack(spacing: 2) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { idx, item in
                        NotificationRowCard(
                            item: item,
                            slot: GroupSlot.slot(index: idx, count: items.count),
                            onTap: { appState.openNotification(item) },
                            onDismiss: { appState.notifications.dismiss(item.key) }
                        )
                    }
                }
            }
        }
    }

    private var recentClipboard: some View {
        let items = Array(appState.clipboard.history.prefix(5))
        return VStack(alignment: .leading, spacing: 8) {
            sectionHeader("Recent clipboard", link: "History") { onSelect(.clipboard) }
            if items.isEmpty {
                emptyRow(icon: "doc.on.clipboard", text: "Copies shared between your Mac and phone appear here.")
            } else {
                VStack(spacing: 2) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { idx, entry in
                        ClipRowCard(
                            entry: entry,
                            slot: GroupSlot.slot(index: idx, count: items.count),
                            onCopy: { appState.clipboard.copyEntry(entry) }
                        )
                    }
                }
            }
        }
    }

    private func sectionHeader(_ title: String, link: String, action: @escaping () -> Void) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(LMDTheme.ink)
            Spacer()
            LMDLinkButton(title: link, action: action)
        }
        .padding(.horizontal, 2)
    }

    private func emptyRow(icon: String, text: String) -> some View {
        HStack(spacing: 12) {
            LMDIconBadge(icon: icon)
            Text(text)
                .font(.system(size: 12.5))
                .foregroundStyle(LMDTheme.secondaryInk)
                .lineLimit(2)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 54)
        .lmdCard()
    }
}

// MARK: - Shared Connected Row Cards

private struct NotificationRowCard: View {
    let item: NotificationPostPayload
    let slot: GroupSlot
    var selected = false
    let onTap: () -> Void
    let onDismiss: () -> Void
    @State private var hovered = false

    var body: some View {
        let palette = LMDTheme.badgeColors(for: item.appName)
        HStack(spacing: 12) {
            NotificationAppIconView(item: item, size: 34, fill: palette.fill, tint: palette.ink)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(item.appName)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(LMDTheme.ink)
                        .lineLimit(1)
                    Spacer()
                    // Not `style: .relative`: that counts seconds.
                    let posted = Date(timeIntervalSince1970: Double(item.ts) / 1000.0)
                    TimelineView(.periodic(from: posted, by: 60)) { context in
                        Text(elapsedText(context.date.timeIntervalSince(posted)))
                            .font(.system(size: 11))
                            .foregroundStyle(LMDTheme.secondaryInk)
                            .lineLimit(1)
                    }
                }
                Text([item.distinctTitle, item.text].filter { !$0.isEmpty }.joined(separator: ": "))
                    .font(.system(size: 12))
                    .foregroundStyle(LMDTheme.secondaryInk)
                    .lineLimit(1)
            }
            if hovered {
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10.5, weight: .semibold))
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.lmd(.subtle, radius: 5))
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 58)
        .lmdGroupRow(slot, fill: selected ? LMDTheme.selectionWash : (hovered ? LMDTheme.cardHover : LMDTheme.card))
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
        .accessibilityAddTraits(.isButton)
        .onHover { hovered = $0 }
    }

    private func elapsedText(_ seconds: TimeInterval) -> String {
        guard seconds >= 60 else { return "now" }
        return Duration.seconds(Int(seconds / 60) * 60)
            .formatted(.units(allowed: [.days, .hours, .minutes], width: .abbreviated, maximumUnitCount: 2))
    }
}

private struct ClipRowCard: View {
    let entry: ClipboardEntry
    let slot: GroupSlot
    let onCopy: () -> Void
    @State private var hovered = false
    @State private var copied = false

    var body: some View {
        let kindInfo = classify()
        HStack(spacing: 12) {
            LMDIconBadge(
                icon: kindInfo.icon,
                size: 34,
                fill: entry.fromPhone ? LMDTheme.accentContainer : LMDTheme.controlFill,
                tint: entry.fromPhone ? LMDTheme.onAccentContainer : LMDTheme.secondaryInk
            )
            VStack(alignment: .leading, spacing: 2) {
                Text(kindInfo.preview)
                    .font(kindInfo.mono ? .system(size: 12.5, design: .monospaced) : .system(size: 13))
                    .foregroundStyle(LMDTheme.ink)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(copied ? "Copied to clipboard" : "\(kindInfo.label) · \(entry.fromPhone ? "From phone" : "From Mac")")
                    .font(.system(size: 11.5))
                    .foregroundStyle(copied ? LMDTheme.success : LMDTheme.secondaryInk)
            }
            Spacer(minLength: 6)
            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(copied ? LMDTheme.success : (hovered ? LMDTheme.ink : LMDTheme.secondaryInk))
        }
        .padding(.horizontal, 12)
        .frame(height: 58)
        .lmdGroupRow(slot, fill: hovered ? LMDTheme.cardHover : LMDTheme.card)
        .contentShape(Rectangle())
        .onTapGesture {
            onCopy()
            copied = true
            Task {
                try? await Task.sleep(for: .seconds(1.3))
                copied = false
            }
        }
        .onHover { hovered = $0 }
    }

    private func classify() -> (icon: String, label: String, preview: String, mono: Bool) {
        switch entry.kind {
        case .image(let data, _):
            return ("photo", "Image (\(ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file)))", "Copied image", false)
        case .text(let s):
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.hasPrefix("http://") || t.hasPrefix("https://") {
                return ("link", "Link", t, true)
            }
            if t.hasPrefix("$ ") || t.hasPrefix("git ") || t.hasPrefix("cd ") || t.hasPrefix("brew ") {
                return ("terminal.fill", "Command", t, true)
            }
            return ("text.alignleft", "Text", t, false)
        }
    }
}

// MARK: - Notifications Page

struct NotificationsTab: View {
    let appState: AppState
    @State private var replyDrafts: [String: String] = [:]

    var body: some View {
        let items = appState.notifications.items
        HStack(spacing: 0) {
            // Left notification list
            VStack(spacing: 0) {
                if items.isEmpty {
                    emptyPage(icon: "bell.slash", title: "No notifications yet", subtitle: "Notifications mirrored from your Android phone will appear here.")
                } else {
                    ScrollView {
                        VStack(spacing: 2) {
                            ForEach(Array(items.enumerated()), id: \.element.id) { idx, item in
                                NotificationRowCard(
                                    item: item,
                                    slot: GroupSlot.slot(index: idx, count: items.count),
                                    selected: appState.notifications.selected?.key == item.key,
                                    onTap: { appState.openNotification(item) },
                                    onDismiss: { appState.notifications.dismiss(item.key) }
                                )
                            }
                        }
                        .padding(14)
                    }
                }
            }
            .frame(width: 280)

            Rectangle().fill(LMDTheme.hairline).frame(width: 1)

            // Right notification detail
            VStack(spacing: 0) {
                if let item = appState.notifications.selected {
                    // The phone can only answer or dismiss a notification it still has.
                    detail(item, isLive: items.contains { $0.key == item.key })
                } else {
                    emptyPage(icon: "bell", title: "Select a notification", subtitle: "Its full text appears here.")
                }
            }
        }
    }

    @ViewBuilder
    private func detail(_ item: NotificationPostPayload, isLive: Bool) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(item.appName)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(LMDTheme.ink)
                Text(Date(timeIntervalSince1970: Double(item.ts) / 1000.0), format: .dateTime.day().month().year().hour().minute())
                    .font(.system(size: 11.5))
                    .foregroundStyle(LMDTheme.secondaryInk)
            }
            Spacer()
            if isLive {
                LMDIconButton(icon: "xmark", helpText: "Dismiss on phone") {
                    appState.notifications.dismiss(item.key)
                }
            }
        }
        .padding(.horizontal, 18)
        .frame(height: 52)
        Rectangle().fill(LMDTheme.hairline).frame(height: 1)

        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                if !item.distinctTitle.isEmpty {
                    Text(item.distinctTitle)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(LMDTheme.ink)
                }
                Text(item.text)
                    .font(.system(size: 13))
                    .foregroundStyle(LMDTheme.ink)
            }
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(18)
        }

        if isLive && item.canReply {
            Rectangle().fill(LMDTheme.hairline).frame(height: 1)
            HStack(spacing: 8) {
                TextField("Reply on phone…", text: Binding(
                    get: { replyDrafts[item.key] ?? "" },
                    set: { replyDrafts[item.key] = $0 }
                ))
                .textFieldStyle(.roundedBorder)
                .onSubmit { sendReply(item.key) }
                Button {
                    sendReply(item.key)
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 13, weight: .bold))
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.lmd(.accent, radius: 14))
                .disabled((replyDrafts[item.key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityLabel("Send reply")
            }
            .padding(14)
        }
    }

    private func sendReply(_ key: String) {
        appState.notifications.reply(key, text: replyDrafts[key] ?? "")
        replyDrafts[key] = nil
    }
}

// MARK: - Messages Page

struct MessagesTab: View {
    @Bindable var appState: AppState
    @State private var draft = ""

    var body: some View {
        HStack(spacing: 0) {
            // Left conversation list
            VStack(spacing: 0) {
                if appState.sms.threads.isEmpty {
                    emptyPage(icon: "bubble.left", title: "No messages yet", subtitle: "SMS conversations from your phone appear here.")
                } else {
                    ScrollView {
                        VStack(spacing: 2) {
                            ForEach(Array(appState.sms.threads.enumerated()), id: \.element.id) { idx, thread in
                                let selected = appState.sms.selectedThreadId == thread.threadId
                                let title = thread.displayName.isEmpty ? thread.address : thread.displayName
                                let pal = LMDTheme.badgeColors(for: title)
                                HStack(spacing: 10) {
                                    Circle()
                                        .fill(pal.fill)
                                        .frame(width: 34, height: 34)
                                        .overlay(
                                            Text(String(title.prefix(1)).uppercased())
                                                .font(.system(size: 13, weight: .semibold))
                                                .foregroundStyle(pal.ink)
                                        )
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(title)
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundStyle(LMDTheme.ink)
                                            .lineLimit(1)
                                        Text(thread.snippet)
                                            .font(.system(size: 12))
                                            .foregroundStyle(LMDTheme.secondaryInk)
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 12)
                                .frame(height: 58)
                                .lmdGroupRow(
                                    GroupSlot.slot(index: idx, count: appState.sms.threads.count),
                                    fill: selected ? LMDTheme.selectionWash : LMDTheme.card
                                )
                                .contentShape(Rectangle())
                                .onTapGesture { appState.sms.selectThread(thread.threadId) }
                            }
                        }
                        .padding(14)
                    }
                }
            }
            .frame(width: 280)

            Rectangle().fill(LMDTheme.hairline).frame(width: 1)

            // Right conversation detail
            VStack(spacing: 0) {
                if let tid = appState.sms.selectedThreadId,
                   let thread = appState.sms.threads.first(where: { $0.threadId == tid }) {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(thread.displayName.isEmpty ? thread.address : thread.displayName)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(LMDTheme.ink)
                            Text(thread.address)
                                .font(.system(size: 11.5))
                                .foregroundStyle(LMDTheme.secondaryInk)
                        }
                        Spacer()
                    }
                    .padding(.horizontal, 18)
                    .frame(height: 52)
                    Rectangle().fill(LMDTheme.hairline).frame(height: 1)

                    ScrollView {
                        LazyVStack(spacing: 8) {
                            ForEach(appState.sms.messagesByThread[tid] ?? []) { msg in
                                HStack {
                                    if !msg.incoming { Spacer(minLength: 90) }
                                    VStack(alignment: msg.incoming ? .leading : .trailing, spacing: 3) {
                                        Text(msg.body)
                                            .font(.system(size: 13))
                                            .foregroundStyle(msg.incoming ? LMDTheme.ink : LMDTheme.onAccentContainer)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 8)
                                            .background(
                                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                    .fill(msg.incoming ? LMDTheme.cardHover : LMDTheme.accentContainer)
                                            )
                                            .textSelection(.enabled)
                                        Text(Date(timeIntervalSince1970: Double(msg.ts) / 1000.0), style: .time)
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(LMDTheme.mutedInk)
                                    }
                                    if msg.incoming { Spacer(minLength: 90) }
                                }
                            }
                        }
                        .padding(16)
                    }

                    Rectangle().fill(LMDTheme.hairline).frame(height: 1)
                    if let err = appState.sms.lastError {
                        Text(err).font(.system(size: 11.5)).foregroundStyle(LMDTheme.danger).padding(.top, 6)
                    }
                    HStack(spacing: 8) {
                        TextField("Text Message", text: $draft)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit { sendSms(to: thread.address) }
                        Button {
                            sendSms(to: thread.address)
                        } label: {
                            Image(systemName: "arrow.up")
                                .font(.system(size: 13, weight: .bold))
                                .frame(width: 28, height: 28)
                        }
                        .buttonStyle(.lmd(.accent, radius: 14))
                        .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || appState.sms.isSending)
                    }
                    .padding(14)
                } else {
                    emptyPage(icon: "bubble.left.and.bubble.right", title: "Select a conversation", subtitle: "Enable SMS mirroring on your phone and refresh to load messages.")
                }
            }
        }
        // Pages stay mounted, so this also loads the conversations when a phone connects later.
        .onChange(of: appState.isLinked, initial: true) {
            if appState.sms.threads.isEmpty && appState.isLinked {
                appState.sms.refreshThreads()
            }
        }
    }

    private func sendSms(to address: String) {
        let body = draft
        draft = ""
        appState.sms.sendReply(to: address, body: body)
    }
}

// MARK: - Clipboard Page

struct ClipboardTab: View {
    @Bindable var appState: AppState

    var body: some View {
        if appState.clipboard.history.isEmpty {
            emptyPage(icon: "doc.on.clipboard", title: "No clips yet", subtitle: "Text and images copied on your phone or Mac will appear here.")
        } else {
            let cal = Calendar.current
            let today = appState.clipboard.history.filter { cal.isDateInToday($0.timestamp) }
            let earlier = appState.clipboard.history.filter { !cal.isDateInToday($0.timestamp) }

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if !today.isEmpty {
                        clipSection("TODAY", entries: today)
                    }
                    if !earlier.isEmpty {
                        clipSection("EARLIER", entries: earlier)
                    }
                }
                .padding(24)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func clipSection(_ title: String, entries: [ClipboardEntry]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(LMDTheme.secondaryInk)
                .padding(.leading, 4)
            VStack(spacing: 2) {
                ForEach(Array(entries.enumerated()), id: \.element.id) { idx, entry in
                    ClipRowCard(
                        entry: entry,
                        slot: GroupSlot.slot(index: idx, count: entries.count),
                        onCopy: { appState.clipboard.copyEntry(entry) }
                    )
                }
            }
        }
    }
}

// MARK: - Files Page

struct FilesTab: View {
    @Bindable var appState: AppState

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text("Saved to \(appState.files.downloadsDirectory.path)")
                        .font(.system(size: 12))
                        .foregroundStyle(LMDTheme.secondaryInk)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    LMDTextButton(icon: "folder", title: "Open Folder", height: 28) {
                        NSWorkspace.shared.open(appState.files.downloadsDirectory)
                    }
                }

                if appState.files.transfers.isEmpty {
                    emptyPage(
                        icon: "folder",
                        title: "No transfers yet",
                        subtitle: "Drag files or folders anywhere onto this window, or use Finder ▸ Share ▸ Send to Phone."
                    )
                    .frame(minHeight: 360)
                } else {
                    VStack(spacing: 2) {
                        ForEach(Array(appState.files.transfers.enumerated()), id: \.element.id) { idx, rec in
                            let slot = GroupSlot.slot(index: idx, count: appState.files.transfers.count)
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(spacing: 12) {
                                    LMDIconBadge(
                                        icon: rec.direction == .sending ? "arrow.up" : "arrow.down",
                                        size: 34,
                                        fill: rec.direction == .sending ? LMDTheme.accentContainer : LMDTheme.controlFill,
                                        tint: rec.direction == .sending ? LMDTheme.onAccentContainer : LMDTheme.success
                                    )
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(rec.relativePath)
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundStyle(LMDTheme.ink)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                        HStack(spacing: 6) {
                                            Text(rec.status.rawValue)
                                            Text("·")
                                            Text(ByteCountFormatter.string(fromByteCount: rec.totalBytes, countStyle: .file))
                                            if let err = rec.error {
                                                Text("· \(err)").foregroundStyle(LMDTheme.danger)
                                            }
                                        }
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(LMDTheme.secondaryInk)
                                    }
                                    Spacer()
                                    if rec.status == .active || rec.status == .pending {
                                        Text("\(Int((rec.progress * 100).rounded()))%")
                                            .font(.system(size: 12).monospacedDigit())
                                            .foregroundStyle(LMDTheme.secondaryInk)
                                        LMDTextButton(title: "Cancel", height: 26) {
                                            appState.files.cancelTransfer(rec.id)
                                        }
                                    } else if rec.status == .completed, let url = rec.localURL {
                                        LMDTextButton(title: "Reveal", height: 26) {
                                            NSWorkspace.shared.activateFileViewerSelecting([url])
                                        }
                                    }
                                }
                                if rec.status == .active || rec.status == .pending {
                                    LMDProgressBar(fraction: rec.progress, height: 3)
                                }
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                            .lmdGroupRow(slot)
                        }
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: 820)
            .frame(maxWidth: .infinity)
        }
    }
}

private struct NotificationAppIconView: View {
    let item: NotificationPostPayload
    let size: CGFloat
    let fill: Color
    let tint: Color

    var body: some View {
        if let b64 = item.appIconB64, let data = Data(base64Encoded: b64), let img = NSImage(data: data) {
            Image(nsImage: img)
                .resizable()
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
        } else {
            LMDIconBadge(icon: "bell.fill", size: size, fill: fill, tint: tint)
        }
    }
}

func emptyPage(icon: String, title: String, subtitle: String) -> some View {
    VStack(spacing: 12) {
        LMDIconBadge(icon: icon, size: 52)
        Text(title)
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(LMDTheme.ink)
        Text(subtitle)
            .font(.system(size: 13))
            .foregroundStyle(LMDTheme.secondaryInk)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 340)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
}
