import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Dynamic Light & Dark visual tokens matching LinkMyDroid's layered neutral charcoal / light canvas look.
enum LMDTheme {
    static let canvas = Color(lmdDark: 0x17191D, light: 0xF6F7F9)
    static let sidebar = Color(lmdDark: 0x202226, light: 0xECEEF1)
    static let card = Color(lmdDark: 0x25282D, light: 0xFFFFFF)
    static let cardHover = Color(lmdDark: 0x2C3037, light: 0xF1F3F6)
    static let elevated = Color(lmdDark: 0x343943, light: 0xE3E7ED)
    static let accent = Color(lmdDark: 0x5B8DEF, light: 0x2B62C9)
    static let onAccent = Color(lmdDark: 0x0B1322, light: 0xFFFFFF)
    static let accentContainer = Color(lmdDark: 0x2A3A59, light: 0xDCE7FB)
    static let onAccentContainer = Color(lmdDark: 0xDCE7FD, light: 0x173B7E)
    static let ink = Color(lmdDark: 0xF3F4F6, light: 0x1A1C20)
    static let secondaryInk = Color(lmdDark: 0xA1A6B0, light: 0x5A5F6A)
    static let mutedInk = Color(lmdDark: 0x737985, light: 0x868B96)
    static let hairline = Color(lmdDark: 0xFFFFFF, darkAlpha: 0.07, light: 0x141828, lightAlpha: 0.10)
    static let success = Color(lmdDark: 0x5CC58A, light: 0x23824C)
    static let warning = Color(lmdDark: 0xE5B04F, light: 0xA86A0B)
    static let danger = Color(lmdDark: 0xF1948A, light: 0xC0352B)
    static let controlFill = Color(lmdDark: 0xFFFFFF, darkAlpha: 0.065, light: 0x141828, lightAlpha: 0.055)
    static let controlHover = Color(lmdDark: 0xFFFFFF, darkAlpha: 0.105, light: 0x141828, lightAlpha: 0.09)
    static let controlPressed = Color(lmdDark: 0xFFFFFF, darkAlpha: 0.04, light: 0x141828, lightAlpha: 0.035)
    static let selectionWash = Color(lmdDark: 0x5B8DEF, darkAlpha: 0.16, light: 0x2B62C9, lightAlpha: 0.11)

    static let radiusSmall: CGFloat = 6
    static let radiusMedium: CGFloat = 8
    static let radiusCard: CGFloat = 10
    static let radiusLarge: CGFloat = 12
    static let radiusInner: CGFloat = 4

    static let quickAnim = Animation.easeOut(duration: 0.12)
    static let pageAnim = Animation.easeOut(duration: 0.18)

    private static let badgePalettes: [(fill: Color, ink: Color)] = [
        (Color(lmdDark: 0x2A3A59, light: 0xDCE7FB), Color(lmdDark: 0xDCE7FD, light: 0x173B7E)),
        (Color(lmdDark: 0x3B3353, light: 0xE9E1F6), Color(lmdDark: 0xE6DEF6, light: 0x4A3470)),
        (Color(lmdDark: 0x263F32, light: 0xD9EFE1), Color(lmdDark: 0xCDEBD6, light: 0x1F5133)),
        (Color(lmdDark: 0x483526, light: 0xF7E3D3), Color(lmdDark: 0xF5DCC7, light: 0x6B3A12)),
    ]

    static func badgeColors(for label: String) -> (fill: Color, ink: Color) {
        let hash = label.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
        return badgePalettes[hash % badgePalettes.count]
    }
}

extension Color {
    init(lmdDark darkHex: UInt32, darkAlpha: Double = 1, light lightHex: UInt32, lightAlpha: Double = 1) {
        func makeNS(_ hex: UInt32, _ alpha: Double) -> NSColor {
            NSColor(
                srgbRed: CGFloat((hex >> 16) & 0xFF) / 255.0,
                green: CGFloat((hex >> 8) & 0xFF) / 255.0,
                blue: CGFloat(hex & 0xFF) / 255.0,
                alpha: alpha
            )
        }
        self.init(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? makeNS(darkHex, darkAlpha)
                : makeNS(lightHex, lightAlpha)
        })
    }
}

// MARK: - Connected Group Shapes & Cards

enum GroupSlot {
    case alone, top, middle, bottom

    static func slot(index: Int, count: Int) -> GroupSlot {
        if count <= 1 { return .alone }
        if index == 0 { return .top }
        if index == count - 1 { return .bottom }
        return .middle
    }

    func shape(outer: CGFloat = LMDTheme.radiusCard, inner: CGFloat = LMDTheme.radiusInner) -> UnevenRoundedRectangle {
        switch self {
        case .alone:
            return UnevenRoundedRectangle(topLeadingRadius: outer, bottomLeadingRadius: outer, bottomTrailingRadius: outer, topTrailingRadius: outer, style: .continuous)
        case .top:
            return UnevenRoundedRectangle(topLeadingRadius: outer, bottomLeadingRadius: inner, bottomTrailingRadius: inner, topTrailingRadius: outer, style: .continuous)
        case .middle:
            return UnevenRoundedRectangle(topLeadingRadius: inner, bottomLeadingRadius: inner, bottomTrailingRadius: inner, topTrailingRadius: inner, style: .continuous)
        case .bottom:
            return UnevenRoundedRectangle(topLeadingRadius: inner, bottomLeadingRadius: outer, bottomTrailingRadius: outer, topTrailingRadius: inner, style: .continuous)
        }
    }
}

extension View {
    func lmdCard(radius: CGFloat = LMDTheme.radiusCard, fill: Color = LMDTheme.card) -> some View {
        background(
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(fill)
                .strokeBorder(LMDTheme.hairline, lineWidth: 1)
        )
    }

    func lmdGroupRow(_ slot: GroupSlot, fill: Color = LMDTheme.card) -> some View {
        background(
            slot.shape()
                .fill(fill)
                .strokeBorder(LMDTheme.hairline, lineWidth: 1)
        )
    }
}

// MARK: - Controls

struct LMDButtonStyle: ButtonStyle {
    enum Variant { case standard, accent, subtle, danger }
    var variant: Variant = .standard
    var radius: CGFloat = LMDTheme.radiusSmall

    func makeBody(configuration: Configuration) -> some View {
        BodyView(variant: variant, radius: radius, pressed: configuration.isPressed, label: configuration.label)
    }

    private struct BodyView: View {
        let variant: Variant
        let radius: CGFloat
        let pressed: Bool
        let label: ButtonStyleConfiguration.Label
        @Environment(\.isEnabled) private var enabled
        @State private var hovered = false

        private var fill: Color {
            let hot = hovered && enabled
            switch variant {
            case .standard, .danger:
                return pressed ? LMDTheme.controlPressed : (hot ? LMDTheme.controlHover : LMDTheme.controlFill)
            case .subtle:
                return pressed ? LMDTheme.controlPressed : (hot ? LMDTheme.controlFill : .clear)
            case .accent:
                return enabled ? LMDTheme.accent.opacity(pressed ? 0.78 : (hot ? 0.9 : 1)) : LMDTheme.controlFill
            }
        }

        private var ink: Color {
            switch variant {
            case .accent: return enabled ? LMDTheme.onAccent : LMDTheme.mutedInk
            case .danger: return LMDTheme.danger
            default: return LMDTheme.ink
            }
        }

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
            label
                .foregroundStyle(ink)
                .opacity(pressed ? 0.85 : (enabled || variant == .accent ? 1 : 0.45))
                .background(shape.fill(fill))
                .overlay(shape.strokeBorder(LMDTheme.hairline, lineWidth: (variant == .subtle || variant == .accent) ? 0 : 1))
                .contentShape(shape)
                .onHover { hovered = $0 }
                .animation(LMDTheme.quickAnim, value: hovered)
                .animation(LMDTheme.quickAnim, value: pressed)
        }
    }
}

extension ButtonStyle where Self == LMDButtonStyle {
    static func lmd(_ variant: LMDButtonStyle.Variant = .standard, radius: CGFloat = LMDTheme.radiusSmall) -> LMDButtonStyle {
        LMDButtonStyle(variant: variant, radius: radius)
    }
}

struct LMDTextButton: View {
    var icon: String? = nil
    let title: String
    var variant: LMDButtonStyle.Variant = .standard
    var height: CGFloat = 30
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon { Image(systemName: icon).font(.system(size: 12)) }
                Text(title).font(.system(size: 12.5, weight: variant == .accent ? .semibold : .medium))
            }
            .padding(.horizontal, 11)
            .frame(height: height)
        }
        .buttonStyle(.lmd(variant))
    }
}

struct LMDIconButton: View {
    let icon: String
    let helpText: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 13.5))
                .frame(width: 30, height: 30)
        }
        .buttonStyle(.lmd(.subtle))
        .help(helpText)
    }
}

struct LMDLinkButton: View {
    let title: String
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(LMDTheme.accent)
                .opacity(hovered ? 0.72 : 1)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }
}

struct LMDIconBadge: View {
    let icon: String
    var size: CGFloat = 34
    var fill: Color = LMDTheme.controlFill
    var tint: Color = LMDTheme.secondaryInk

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
            .fill(fill)
            .frame(width: size, height: size)
            .overlay(
                Image(systemName: icon)
                    .font(.system(size: size * 0.44))
                    .foregroundStyle(tint)
            )
    }
}

struct LMDChip: View {
    let icon: String
    let text: String

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: icon).font(.system(size: 11))
            Text(text).font(.system(size: 11.5, weight: .medium))
        }
        .foregroundStyle(LMDTheme.ink)
        .padding(.horizontal, 8)
        .frame(height: 24)
        .background(RoundedRectangle(cornerRadius: LMDTheme.radiusSmall, style: .continuous).fill(LMDTheme.controlFill))
    }
}

struct LMDProgressBar: View {
    let fraction: Double
    var height: CGFloat = 4

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(LMDTheme.elevated)
                Capsule()
                    .fill(LMDTheme.accent)
                    .frame(width: max(height, geo.size.width * min(1, max(0, fraction))))
            }
        }
        .frame(height: height)
    }
}

struct LMDCountPill: View {
    let count: Int
    var body: some View {
        Text(count > 99 ? "99+" : "\(count)")
            .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
            .foregroundStyle(LMDTheme.onAccentContainer)
            .padding(.horizontal, 6)
            .frame(height: 18)
            .background(Capsule().fill(LMDTheme.accentContainer))
    }
}

struct LMDSoonTag: View {
    var body: some View {
        Text("Soon")
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(LMDTheme.secondaryInk)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(LMDTheme.controlFill))
    }
}

struct LMDStatusDot: View {
    let route: LinkRoute
    var body: some View {
        Circle()
            .fill(route == .disconnected ? LMDTheme.warning : LMDTheme.success)
            .frame(width: 7, height: 7)
    }
}

struct LMDSectionCard<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(LMDTheme.secondaryInk)
                .padding(.leading, 4)
            VStack(spacing: 0) {
                content
            }
            .lmdCard()
        }
    }
}

struct LMDSettingRow<Trailing: View>: View {
    let label: String
    var note: String? = nil
    var divider: Bool = true
    @ViewBuilder var trailing: Trailing

    init(label: String, note: String? = nil, divider: Bool = true, @ViewBuilder trailing: () -> Trailing = { EmptyView() }) {
        self.label = label
        self.note = note
        self.divider = divider
        self.trailing = trailing()
    }

    var body: some View {
        VStack(spacing: 0) {
            if divider {
                Rectangle().fill(LMDTheme.hairline).frame(height: 1).padding(.leading, 14)
            }
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(label)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(LMDTheme.ink)
                    if let note {
                        Text(note)
                            .font(.system(size: 11.5))
                            .foregroundStyle(LMDTheme.secondaryInk)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 10)
                trailing
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
        }
    }
}

// MARK: - Sendable Drop Helper (Swift 6 safe)

final class DroppedURLCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var urls: [URL] = []

    func add(_ url: URL) {
        lock.lock()
        urls.append(url)
        lock.unlock()
    }

    func result() -> [URL] {
        lock.lock()
        defer { lock.unlock() }
        return urls
    }
}

func acceptDroppedFiles(_ providers: [NSItemProvider], onComplete: @escaping @MainActor ([URL]) -> Void) -> Bool {
    let fileProviders = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
    guard !fileProviders.isEmpty else { return false }
    let group = DispatchGroup()
    let collector = DroppedURLCollector()
    for p in fileProviders {
        group.enter()
        p.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
            defer { group.leave() }
            if let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                collector.add(url)
            } else if let url = item as? URL {
                collector.add(url)
            }
        }
    }
    group.notify(queue: .main) {
        let urls = collector.result()
        if !urls.isEmpty {
            Task { @MainActor in onComplete(urls) }
        }
    }
    return true
}
