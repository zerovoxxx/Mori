import SwiftUI
import MoriCore

enum MoriTone: Equatable, Sendable {
    case pass
    case warn
    case fail
    case unknown
    case skip
    case neutral

    init(status: CheckStatus) {
        switch status {
        case .pass: self = .pass
        case .warn: self = .warn
        case .fail: self = .fail
        case .unknown: self = .unknown
        case .skip: self = .skip
        }
    }

    init(eventLevel: MoriEventLevel) {
        switch eventLevel {
        case .pass: self = .pass
        case .info: self = .neutral
        case .warn: self = .warn
        case .fail: self = .fail
        }
    }
}

struct MoriPalette {
    let isDark: Bool

    let windowBg: Color
    let sidebarBg: Color
    let headerBg: Color
    let sheetBg: Color
    let cardBg: Color
    let cardSubBg: Color
    let elevatedBg: Color
    let navActiveBg: Color
    let navActiveStroke: Color
    let hoverTint: Color
    let verBg: Color
    let btnBg: Color
    let btnHoverBorder: Color
    let inputBg: Color
    let inputInvalidBg: Color
    let switchOffBg: Color
    let segWarnBg: Color
    let nicDisabledBg: Color

    let border: Color
    let borderSoft: Color
    let ink: Color
    let ink2: Color
    let ink3: Color

    let brand: Color
    let brandSolid: Color
    let brandHover: Color
    let brandSoft: Color

    let heroPassTop: Color
    let heroPassBottom: Color
    let heroWarnTop: Color
    let heroWarnBottom: Color
    let heroFailTop: Color
    let heroFailBottom: Color
    let heroDivider: Color


    let pass: Color
    let passBg: Color
    let passBorder: Color

    let warn: Color
    let warnSolid: Color
    let warnHover: Color
    let warnBg: Color
    let warnBorder: Color

    let fail: Color
    let failSolid: Color
    let failHover: Color
    let failBg: Color
    let failBorder: Color

    let dialogBg: Color
    let dialogFooterBg: Color
    let dialogBorder: Color
    let dialogScrim: Color
    let dialogTopHighlight: Color
    let calloutFailText: Color
    let calloutWarnText: Color

    let unknown: Color
    let unknownBg: Color
    let unknownBorder: Color

    let skip: Color
    let skipBg: Color
    let skipBorder: Color

    let pmPass: Color
    let pmWarn: Color
    let pmFail: Color
    let pmUnknown: Color
    let pmSkip: Color
    let pmHardDot: Color

    let simBg: Color
    let simInk: Color
    let simBorder: Color

    let elevatedShadowPrimary: Color
    let elevatedShadowAmbient: Color
    let navActiveShadow: Color

    static let light = MoriPalette(
        isDark: false,
        windowBg: moriHex(0xFFFFFF),
        sidebarBg: moriHex(0xF1F5F3),
        headerBg: moriHex(0xF8FAF9),
        sheetBg: moriHex(0xF4F7F6),
        cardBg: moriHex(0xFFFFFF),
        cardSubBg: moriHex(0xFBFDFC),
        elevatedBg: moriHex(0xFFFFFF),
        navActiveBg: moriHex(0xFFFFFF),
        navActiveStroke: moriRGBA(18, 32, 28, 0.06),
        hoverTint: moriRGBA(18, 32, 28, 0.05),
        verBg: moriRGBA(18, 32, 28, 0.07),
        btnBg: moriHex(0xFFFFFF),
        btnHoverBorder: moriHex(0xC4D0CC),
        inputBg: moriHex(0xFFFFFF),
        inputInvalidBg: moriHex(0xFFF9F9),
        switchOffBg: moriHex(0xC8D3CF),
        segWarnBg: moriHex(0xFFFFFF),
        nicDisabledBg: moriHex(0xFAFCFB),
        border: moriHex(0xDCE4E1),
        borderSoft: moriHex(0xE9EFED),
        ink: moriHex(0x12201C),
        ink2: moriHex(0x43554F),
        ink3: moriHex(0x63756F),
        brand: moriHex(0x0D7662),
        brandSolid: moriHex(0x0D7662),
        brandHover: moriHex(0x0A604F),
        brandSoft: moriHex(0xE6F4F0),
        heroPassTop: moriHex(0xF3FAF7),
        heroPassBottom: moriHex(0xF8FBFA),
        heroWarnTop: moriHex(0xFFFAF1),
        heroWarnBottom: moriHex(0xFDFBF7),
        heroFailTop: moriHex(0xFFF4F4),
        heroFailBottom: moriHex(0xFDF9F9),
        heroDivider: moriRGBA(18, 32, 28, 0.08),
        pass: moriHex(0x117556),
        passBg: moriHex(0xE7F6F0),
        passBorder: moriHex(0xBFE5D6),
        warn: moriHex(0x9F5B00),
        warnSolid: moriHex(0x9F5B00),
        warnHover: moriHex(0x854B00),
        warnBg: moriHex(0xFEF4E4),
        warnBorder: moriHex(0xF3D5A5),
        fail: moriHex(0xBF262D),
        failSolid: moriHex(0xBF262D),
        failHover: moriHex(0xA81F25),
        failBg: moriHex(0xFDECED),
        failBorder: moriHex(0xF4BEC1),
        dialogBg: moriHex(0xFFFFFF),
        dialogFooterBg: moriHex(0xF8FAF9),
        dialogBorder: moriHex(0xD5DFDC),
        dialogScrim: moriRGBA(18, 32, 28, 0.22),
        dialogTopHighlight: Color.clear,
        calloutFailText: moriHex(0xBF262D),
        calloutWarnText: moriHex(0x985600),
        unknown: moriHex(0x5F43A8),
        unknownBg: moriHex(0xF2EEFC),
        unknownBorder: moriHex(0xD5C9F3),
        skip: moriHex(0x5D6D67),
        skipBg: moriHex(0xEDF1EF),
        skipBorder: moriHex(0xD5DEDB),
        pmPass: moriHex(0x1A936F),
        pmWarn: moriHex(0xE59A24),
        pmFail: moriHex(0xD6363C),
        pmUnknown: moriHex(0x7B5DC7),
        pmSkip: moriHex(0xC5D0CC),
        pmHardDot: Color.white.opacity(0.85),
        simBg: moriHex(0x141D1A),
        simInk: moriHex(0xE4EFEB),
        simBorder: Color.clear,
        elevatedShadowPrimary: moriRGBA(18, 32, 28, 0.11),
        elevatedShadowAmbient: moriRGBA(18, 32, 28, 0.05),
        navActiveShadow: moriRGBA(18, 32, 28, 0.07)
    )

    static let dark = MoriPalette(
        isDark: true,
        windowBg: moriHex(0x141917),
        sidebarBg: moriHex(0x19201E),
        headerBg: moriHex(0x171E1C),
        sheetBg: moriHex(0x1B2320),
        cardBg: moriHex(0x1D2623),
        cardSubBg: moriHex(0x19211E),
        elevatedBg: moriHex(0x232E2A),
        navActiveBg: moriHex(0x25312D),
        navActiveStroke: moriRGBA(234, 241, 238, 0.08),
        hoverTint: moriRGBA(234, 241, 238, 0.06),
        verBg: moriRGBA(234, 241, 238, 0.10),
        btnBg: moriHex(0x212B28),
        btnHoverBorder: moriHex(0x3D4F49),
        inputBg: moriHex(0x141A18),
        inputInvalidBg: moriRGBA(244, 104, 109, 0.10),
        switchOffBg: moriHex(0x3B4A45),
        segWarnBg: moriHex(0x2E3B37),
        nicDisabledBg: moriHex(0x18201D),
        border: moriHex(0x2A3732),
        borderSoft: moriHex(0x212C28),
        ink: moriHex(0xEAF1EE),
        ink2: moriHex(0xA3B5AE),
        ink3: moriHex(0x7D928A),
        brand: moriHex(0x2EC7A3),
        brandSolid: moriHex(0x12856D),
        brandHover: moriHex(0x0E6F5B),
        brandSoft: moriRGBA(46, 199, 163, 0.14),
        heroPassTop: moriRGBA(22, 72, 57, 0.44),
        heroPassBottom: moriRGBA(25, 36, 33, 0.78),
        heroWarnTop: moriRGBA(92, 62, 16, 0.40),
        heroWarnBottom: moriRGBA(33, 28, 22, 0.78),
        heroFailTop: moriRGBA(96, 26, 30, 0.46),
        heroFailBottom: moriRGBA(36, 22, 24, 0.78),
        heroDivider: moriRGBA(234, 241, 238, 0.09),
        pass: moriHex(0x38CA98),
        passBg: moriRGBA(56, 202, 152, 0.15),
        passBorder: moriRGBA(56, 202, 152, 0.30),
        warn: moriHex(0xF2AE42),
        warnSolid: moriHex(0xA66408),
        warnHover: moriHex(0x8E5406),
        warnBg: moriRGBA(242, 174, 66, 0.16),
        warnBorder: moriRGBA(242, 174, 66, 0.32),
        fail: moriHex(0xF46C71),
        failSolid: moriHex(0xC9333A),
        failHover: moriHex(0xB22930),
        failBg: moriRGBA(244, 108, 113, 0.16),
        failBorder: moriRGBA(244, 108, 113, 0.34),
        dialogBg: moriHex(0x232E2A),
        dialogFooterBg: moriHex(0x1B2421),
        dialogBorder: moriHex(0x33433D),
        dialogScrim: moriRGBA(6, 10, 9, 0.56),
        dialogTopHighlight: moriRGBA(234, 241, 238, 0.06),
        calloutFailText: moriHex(0xFCA5A8),
        calloutWarnText: moriHex(0xF9C978),
        unknown: moriHex(0xB299F8),
        unknownBg: moriRGBA(178, 153, 248, 0.16),
        unknownBorder: moriRGBA(178, 153, 248, 0.34),
        skip: moriHex(0x94A6A0),
        skipBg: moriRGBA(148, 166, 160, 0.15),
        skipBorder: moriRGBA(148, 166, 160, 0.28),
        pmPass: moriHex(0x22A57C),
        pmWarn: moriHex(0xE39A29),
        pmFail: moriHex(0xDE474D),
        pmUnknown: moriHex(0x9578E8),
        pmSkip: moriHex(0x465550),
        pmHardDot: Color.white.opacity(0.85),
        simBg: moriHex(0x0E1412),
        simInk: moriHex(0xD9EAE4),
        simBorder: moriHex(0x25312D),
        elevatedShadowPrimary: Color.black.opacity(0.48),
        elevatedShadowAmbient: Color.black.opacity(0.28),
        navActiveShadow: Color.black.opacity(0.34)
    )

    static func resolved(for scheme: ColorScheme) -> MoriPalette {
        scheme == .dark ? .dark : .light
    }

    func foreground(for tone: MoriTone) -> Color {
        switch tone {
        case .pass: return pass
        case .warn: return warn
        case .fail: return fail
        case .unknown: return unknown
        case .skip: return skip
        case .neutral: return ink2
        }
    }

    func background(for tone: MoriTone) -> Color {
        switch tone {
        case .pass: return passBg
        case .warn: return warnBg
        case .fail: return failBg
        case .unknown: return unknownBg
        case .skip: return skipBg
        case .neutral: return sheetBg
        }
    }

    func borderColor(for tone: MoriTone) -> Color {
        switch tone {
        case .pass: return passBorder
        case .warn: return warnBorder
        case .fail: return failBorder
        case .unknown: return unknownBorder
        case .skip: return skipBorder
        case .neutral: return border
        }
    }

    func matrixColor(for status: CheckStatus) -> Color {
        switch status {
        case .pass: return pmPass
        case .warn: return pmWarn
        case .fail: return pmFail
        case .unknown: return pmUnknown
        case .skip: return pmSkip
        }
    }

    func heroGradient(for tone: MoriTone) -> LinearGradient {
        switch tone {
        case .fail:
            return LinearGradient(colors: [heroFailTop, heroFailBottom], startPoint: .top, endPoint: .bottom)
        case .warn, .unknown:
            return LinearGradient(colors: [heroWarnTop, heroWarnBottom], startPoint: .top, endPoint: .bottom)
        case .pass, .skip, .neutral:
            return LinearGradient(colors: [heroPassTop, heroPassBottom], startPoint: .top, endPoint: .bottom)
        }
    }
}

enum MoriTheme {
    static func statusSymbol(for status: CheckStatus) -> String {
        switch status {
        case .pass: return "checkmark"
        case .warn: return "exclamationmark"
        case .fail: return "xmark"
        case .unknown: return "questionmark"
        case .skip: return "minus"
        }
    }

    /// Calibrated posture tone matching SPEC 1 / dir-1.html Round 2:
    /// - Locked, L1 trip, or confirmed L2 block -> `.fail`
    /// - Observation mode, L1 wait, or >= 3 non-blocking issues (warn / non-blocking fail / unknown) -> `.warn`
    /// - No blocking failures with 0-2 minor non-blocking issues -> `.pass`
    static func postureTone(locked: Bool, enabled: Bool, l1Decision: Decision,
                            hasConfirmedL2Block: Bool, nonBlockingIssueCount: Int) -> MoriTone {
        if locked { return .fail }
        if !enabled { return .warn }
        if case .trip = l1Decision { return .fail }
        if hasConfirmedL2Block { return .fail }
        if case .wait = l1Decision { return .warn }
        return nonBlockingIssueCount >= 3 ? .warn : .pass
    }
}

extension MoriTextMasker {
    private static let ipv4MaskRegex = try? NSRegularExpression(
        pattern: #"(?<![0-9])(?<![0-9]\.)(?:(?:25[0-5]|2[0-4]\d|1?\d?\d)\.){3}(?:25[0-5]|2[0-4]\d|1?\d?\d)(?:/(?:3[0-2]|[12]?\d))?(?![0-9]|\.[0-9])"#
    )

    static func maskIP(_ raw: String, hideIP: Bool) -> String {
        guard hideIP else { return raw }
        if IPAddress.isPublic(raw) { return "••••••••" }
        if raw.contains(".") && !raw.hasPrefix("192.168.") && !raw.hasPrefix("10.") && !raw.hasPrefix("127.") {
            return "••••••••"
        }
        if raw.contains(":") && !raw.hasPrefix("fe80:") && !raw.hasPrefix("fc") && !raw.hasPrefix("fd") && raw != "::1" {
            return "••••••••"
        }
        return raw
    }

    static func protectionMessage(_ text: String, hideIP: Bool) -> String {
        maskText(currentProtectionMessage(text), hideIP: hideIP)
    }

    static func maskText(_ text: String, hideIP: Bool) -> String {
        guard hideIP, !text.isEmpty else { return text }
        var output = DiagnosticsExporter.redact(text)
            .replacingOccurrences(of: "[REDACTED_IP]", with: "••••••••")
            .replacingOccurrences(of: "[REDACTED_IPv6]", with: "••••••••")
        // Also mask RFC 5737 documentation / non-private IPv4 literals if present.
        if let regex = ipv4MaskRegex {
            let ns = output as NSString
            let matches = regex.matches(in: output, range: NSRange(location: 0, length: ns.length))
            for match in matches.reversed() {
                guard let range = Range(match.range, in: output) else { continue }
                let token = String(output[range])
                let ipOnly = token.split(separator: "/").first.map(String.init) ?? token
                if !ipOnly.hasPrefix("192.168.") && !ipOnly.hasPrefix("10.") && !ipOnly.hasPrefix("127.") && !ipOnly.hasPrefix("169.254.") {
                    output.replaceSubrange(range, with: "••••••••")
                }
            }
        }
        return output
    }
}

struct MoriPill: View {
    @Environment(\.colorScheme) private var colorScheme
    let text: String
    let tone: MoriTone
    var compact: Bool = false
    var prefix: String? = nil

    var body: some View {
        let palette = MoriPalette.resolved(for: colorScheme)
        let size: CGFloat = compact ? 11 : 12
        let fg = palette.foreground(for: tone)
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            if let prefix, !prefix.isEmpty {
                Text(prefix)
                    .font(.system(size: size, weight: .medium))
                    .foregroundStyle(fg.opacity(0.74))
            }
            Text(text)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(fg)
        }
        .monospacedDigit()
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
        .padding(.horizontal, compact ? 7 : 9)
        .padding(.vertical, compact ? 2 : 3)
        .background(palette.background(for: tone), in: Capsule())
        .overlay(
            Capsule()
                .stroke(tone == .neutral ? palette.border : Color.clear, lineWidth: 1)
        )
        .accessibilityElement(children: .combine)
    }
}

struct MoriPulseDot: View {
    @Environment(\.colorScheme) private var colorScheme
    let tone: MoriTone
    var size: CGFloat = 8

    var body: some View {
        let palette = MoriPalette.resolved(for: colorScheme)
        Circle()
            .fill(palette.foreground(for: tone))
            .frame(width: size, height: size)
    }
}

enum MoriButtonVariant: Equatable, Sendable {
    case secondary
    case primary
    case warnSolid
    case danger
    case dangerGhost
    case activeToggle
    case warnOutline
}

struct MoriButtonStyle: ButtonStyle {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled
    let variant: MoriButtonVariant
    var compact: Bool = false
    var minWidth: CGFloat? = nil

    func makeBody(configuration: Configuration) -> some View {
        let palette = MoriPalette.resolved(for: colorScheme)
        let style = colors(for: palette, pressed: configuration.isPressed)
        configuration.label
            .font(.system(size: compact ? 12 : 13, weight: .semibold))
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, compact ? 10 : 14)
            .frame(minWidth: minWidth, minHeight: compact ? 28 : 34, maxHeight: compact ? 28 : 34)
            .foregroundStyle(style.fg)
            .background(style.bg, in: RoundedRectangle(cornerRadius: compact ? 7 : 8))
            .overlay(
                RoundedRectangle(cornerRadius: compact ? 7 : 8)
                    .stroke(style.border, lineWidth: 1)
            )
            .opacity(isEnabled ? 1.0 : 0.45)
            .scaleEffect(configuration.isPressed && isEnabled ? 0.985 : 1.0)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }

    private func colors(for palette: MoriPalette, pressed: Bool) -> (fg: Color, bg: Color, border: Color) {
        switch variant {
        case .secondary:
            return (palette.ink, pressed ? palette.sheetBg : palette.btnBg, pressed ? palette.btnHoverBorder : palette.border)
        case .primary:
            return (.white, pressed ? palette.brandHover : palette.brandSolid, pressed ? palette.brandHover : palette.brandSolid)
        case .warnSolid:
            return (.white, pressed ? palette.warnHover : palette.warnSolid, pressed ? palette.warnHover : palette.warnSolid)
        case .danger:
            return (.white, pressed ? palette.failHover : palette.failSolid, pressed ? palette.failHover : palette.failSolid)
        case .dangerGhost:
            return (palette.fail, palette.failBg, palette.failBorder)
        case .activeToggle:
            return (palette.brand, palette.brandSoft, palette.brand)
        case .warnOutline:
            return (palette.warn, pressed ? palette.warnBg : palette.btnBg, palette.warn)
        }
    }
}

struct MoriSwitchToggleStyle: ToggleStyle {
    @Environment(\.colorScheme) private var colorScheme

    func makeBody(configuration: Configuration) -> some View {
        let palette = MoriPalette.resolved(for: colorScheme)
        Button {
            withAnimation(.easeInOut(duration: 0.15)) {
                configuration.isOn.toggle()
            }
        } label: {
            ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                Capsule()
                    .fill(configuration.isOn ? palette.brandSolid : palette.switchOffBg)
                    .frame(width: 40, height: 23)
                Circle()
                    .fill(Color.white)
                    .frame(width: 17, height: 17)
                    .shadow(color: Color.black.opacity(0.22), radius: 1.5, y: 1)
                    .padding(3)
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(configuration.isOn ? "已开启" : "已关闭")
    }
}

struct MoriCheckPolicyControl: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.moriDialogPresenter) private var dialogPresenter
    let item: AuditCheckResult
    var compact = false
    let onChange: (ConfigurableAction) -> Void

    var body: some View {
        let palette = MoriPalette.resolved(for: colorScheme)
        let outline = RoundedRectangle(cornerRadius: compact ? 7 : 8)

        switch item.enforcement {
        case .hard:
            Label("阻断", systemImage: "lock")
                .font(.system(size: compact ? 11 : 12, weight: .semibold))
                .foregroundStyle(palette.ink2)
                .padding(.horizontal, compact ? 7 : 9)
                .frame(height: compact ? 22 : 26)
                .background(palette.sheetBg, in: outline)
                .overlay(outline.stroke(palette.border, lineWidth: 1))
                .help("固定阻断项，不能改为告警")
        case .configurable(let current):
            HStack(spacing: 2) {
                ForEach(ConfigurableAction.allCases, id: \.self) { action in
                    let selected = current == action
                    let blocks = action == .block
                    Button {
                        if current != action {
                            if action == .block && item.id.blockingToggleNotice != nil {
                                let dialog = MoriDialogContent.blockCheck(item: item)
                                if let dialogPresenter {
                                    dialogPresenter(dialog) { onChange(.block) }
                                } else {
                                    DispatchQueue.main.async {
                                        if MoriDialogPanelPresenter.runModal(content: dialog) == .primary {
                                            onChange(.block)
                                        }
                                    }
                                }
                            } else {
                                onChange(action)
                            }
                        }
                    } label: {
                        Text(action.label)
                            .font(.system(size: compact ? 11 : 12, weight: .semibold))
                            .fixedSize()
                            .padding(.horizontal, compact ? 6 : 8)
                            .padding(.vertical, compact ? 2 : 3)
                            .foregroundStyle(selected ? (blocks ? Color.white : palette.ink) : palette.ink3)
                            .background(
                                RoundedRectangle(cornerRadius: compact ? 5 : 6)
                                    .fill(selected ? (blocks ? palette.failSolid : palette.segWarnBg) : .clear)
                                    .shadow(color: selected && !blocks ? .black.opacity(0.12) : .clear,
                                            radius: 1.5, y: 1)
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(action.label)，\(item.id.title)")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(compact ? 1.5 : 2)
            .background(palette.sheetBg, in: outline)
            .overlay(outline.stroke(palette.border, lineWidth: 1))
        }
    }
}

struct MoriPrefGroup<HeaderBadge: View, Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    let title: String
    let headerBadge: HeaderBadge
    let content: Content

    init(_ title: String,
         @ViewBuilder headerBadge: () -> HeaderBadge = { EmptyView() },
         @ViewBuilder content: () -> Content) {
        self.title = title
        self.headerBadge = headerBadge()
        self.content = content()
    }

    var body: some View {
        let palette = MoriPalette.resolved(for: colorScheme)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 10) {
                HStack(spacing: 8) {
                    Text(title)
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(palette.ink)
                    headerBadge
                }
                Spacer(minLength: 12)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 13)
            .background(palette.sheetBg)

            Rectangle()
                .fill(palette.borderSoft)
                .frame(height: 1)

            VStack(alignment: .leading, spacing: 14) {
                content
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.cardBg)
        }
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(palette.border, lineWidth: 1)
        )
    }
}

struct MoriTrustRing: View {
    @Environment(\.colorScheme) private var colorScheme
    let progress: Double?
    let displayText: String
    let tone: MoriTone
    var size: CGFloat = 48
    var lineWidth: CGFloat = 4.5

    var body: some View {
        let palette = MoriPalette.resolved(for: colorScheme)
        let clamped = progress.map { min(max($0, 0), 1) } ?? 0
        let fg = progress == nil ? palette.ink3 : palette.foreground(for: tone)

        ZStack {
            Circle()
                .stroke(palette.border, lineWidth: lineWidth)
            // Never draw a zero-length rounded-cap trim so 0 / unknown never renders a stray dot at 12 o'clock.
            if clamped > 0.001 {
                Circle()
                    .trim(from: 0, to: clamped)
                    .stroke(fg, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            Text(displayText)
                .font(.system(size: size >= 44 ? 15 : 12, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(fg)
        }
        .frame(width: size, height: size)
    }
}

func moriHex(_ rgb: UInt32) -> Color {
    Color(
        .sRGB,
        red: Double((rgb >> 16) & 0xFF) / 255.0,
        green: Double((rgb >> 8) & 0xFF) / 255.0,
        blue: Double(rgb & 0xFF) / 255.0,
        opacity: 1.0
    )
}

private func moriRGBA(_ r: Double, _ g: Double, _ b: Double, _ a: Double) -> Color {
    Color(.sRGB, red: r / 255.0, green: g / 255.0, blue: b / 255.0, opacity: a)
}
