import AppKit
import SwiftUI
import MoriCore

private enum MoriStatusBarIconKind: Hashable {
    case protected
    case warning
    case l2Blocked
    case l1Locked
    case observing

    init(posture: MoriStatusBarPosture) {
        switch posture {
        case .protected: self = .protected
        case .warning: self = .warning
        case .l2Blocked: self = .l2Blocked
        case .l1Locked: self = .l1Locked
        case .observing: self = .observing
        }
    }
}

private struct MoriStatusBarCacheKey: Hashable {
    let kind: MoriStatusBarIconKind
    let fallbackIsDark: Bool
}

/// Renders the Apricot Watch symbol with appearance-aware arcs and a colored status pupil.
/// The locked posture uses a red crossed eye and keeps the "已锁定" label visible.
enum MoriStatusBarIconRenderer {
    @MainActor
    private static var cache: [MoriStatusBarCacheKey: NSImage] = [:]

    @MainActor
    static func iconImage(posture: MoriStatusBarPosture, fallbackIsDark: Bool) -> NSImage {
        let kind = MoriStatusBarIconKind(posture: posture)
        let key = MoriStatusBarCacheKey(kind: kind, fallbackIsDark: fallbackIsDark)
        if let cached = cache[key] {
            return cached
        }
        let image: NSImage = (kind == .l1Locked)
            ? makeLockedBadgeImage(fallbackIsDark: fallbackIsDark)
            : makeWatchIconImage(kind: kind, fallbackIsDark: fallbackIsDark)
        cache[key] = image
        return image
    }

    private static func resolveMenuBarIsDark(fallbackIsDark: Bool) -> Bool {
        switch NSAppearance.currentDrawing().name {
        case .vibrantDark, .accessibilityHighContrastVibrantDark:
            return true
        case .vibrantLight, .accessibilityHighContrastVibrantLight:
            return false
        default:
            return fallbackIsDark
        }
    }

    private static func makeWatchIconImage(kind: MoriStatusBarIconKind, fallbackIsDark: Bool) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: true) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            let isDark = resolveMenuBarIsDark(fallbackIsDark: fallbackIsDark)
            let symbol = MoriWatchSymbol(rect: CGRect(origin: .zero, size: size))

            ctx.saveGState()
            ctx.setAllowsAntialiasing(true)
            ctx.setShouldAntialias(true)

            let alpha: CGFloat = kind == .observing ? 0.54 : 1.0
            drawArcs(symbol, color: cgHex(isDark ? 0xF3EFF5 : 0x211A27, alpha: alpha), ctx: ctx)

            switch kind {
            case .protected:
                ctx.setFillColor(isDark ? cgHex(0x32D09D) : cgHex(0x1A936F))
                ctx.fillEllipse(in: symbol.pupil)
            case .warning:
                ctx.setFillColor(isDark ? cgHex(0xF5B342) : cgHex(0xDF8D14))
                ctx.fillEllipse(in: symbol.pupil)
            case .l2Blocked, .l1Locked:
                ctx.setFillColor(isDark ? cgHex(0xF7646A) : cgHex(0xD42E35))
                ctx.fillEllipse(in: symbol.pupil)
            case .observing:
                ctx.setStrokeColor(isDark ? cgHex(0x8EA19A) : cgHex(0x63756F))
                ctx.setLineWidth(1.4)
                ctx.strokeEllipse(in: symbol.pupil.insetBy(dx: 0.7, dy: 0.7))
            }

            ctx.restoreGState()
            return true
        }
        image.isTemplate = false
        return image
    }

    private static func makeLockedBadgeImage(fallbackIsDark: Bool) -> NSImage {
        let label = "已锁定"
        let font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        let measured = NSAttributedString(string: label, attributes: [.font: font]).size()

        let padX: CGFloat = 6.0
        let iconSize: CGFloat = 15.0
        let gap: CGFloat = 4.5
        let height: CGFloat = 20.0
        let width = ceil(padX + iconSize + gap + measured.width + padX)
        let size = NSSize(width: width, height: height)

        let image = NSImage(size: size, flipped: true) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            let isDark = resolveMenuBarIsDark(fallbackIsDark: fallbackIsDark)
            let textColor = isDark
                ? NSColor(srgbRed: 1.0, green: 0.475, blue: 0.494, alpha: 1.0) // #FF797E
                : NSColor(srgbRed: 0.749, green: 0.149, blue: 0.176, alpha: 1.0) // #BF262D
            let attributed = NSAttributedString(string: label, attributes: [
                .font: font,
                .foregroundColor: textColor,
            ])

            ctx.saveGState()
            ctx.setAllowsAntialiasing(true)
            ctx.setShouldAntialias(true)

            let pillRect = CGRect(x: 0, y: 0, width: width, height: height)
            let pillPath = CGPath(roundedRect: pillRect, cornerWidth: 5, cornerHeight: 5, transform: nil)
            ctx.addPath(pillPath)
            ctx.setFillColor(isDark ? cgHex(0xF46C71, alpha: 0.22) : cgHex(0xFDECED))
            ctx.fillPath()

            let iconRect = CGRect(x: padX, y: (height - iconSize) / 2.0, width: iconSize, height: iconSize)
            let symbol = MoriWatchSymbol(rect: iconRect)
            drawArcs(symbol, color: cgHex(isDark ? 0xFF797E : 0xBF262D), ctx: ctx)
            ctx.addPath(symbol.cross)
            ctx.strokePath()

            let textOrigin = CGPoint(
                x: padX + iconSize + gap,
                y: floor((height - measured.height) / 2.0)
            )
            attributed.draw(at: textOrigin)
            ctx.restoreGState()
            return true
        }
        image.isTemplate = false
        return image
    }

    private static func drawArcs(_ symbol: MoriWatchSymbol, color: CGColor, ctx: CGContext) {
        ctx.setStrokeColor(color)
        ctx.setLineWidth(symbol.strokeWidth)
        ctx.setLineCap(.round)
        ctx.addPath(symbol.upperArc)
        ctx.addPath(symbol.lowerArc)
        ctx.strokePath()
    }

    private static func cgHex(_ rgb: UInt32, alpha: CGFloat = 1.0) -> CGColor {
        CGColor(
            srgbRed: CGFloat((rgb >> 16) & 0xFF) / 255.0,
            green: CGFloat((rgb >> 8) & 0xFF) / 255.0,
            blue: CGFloat(rgb & 0xFF) / 255.0,
            alpha: alpha
        )
    }
}

/// macOS menu bar label for all five protection postures.
struct MoriStatusBarLabel: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var model: MoriModel
    let displayMode: MoriStatusBarDisplayMode

    var posture: MoriStatusBarPosture {
        model.statusBarPosture
    }

    var displayText: String? {
        switch posture {
        case .l1Locked:
            // Mandatory high-contrast warning even in compact icon-only mode.
            return "已锁定"
        case .protected:
            return displayMode == .withStatusText ? "\(model.statusBarCountryCode) · 保护中" : nil
        case .warning(let count):
            guard displayMode == .withStatusText else { return nil }
            if case .wait = model.decision, model.verifiedExitCountryCode == nil {
                return "等待确认"
            }
            return "\(model.statusBarCountryCode) · \(count) 项提醒"
        case .l2Blocked:
            return displayMode == .withStatusText ? "启动已拦截" : nil
        case .observing:
            return displayMode == .withStatusText ? "观察中" : nil
        }
    }

    private var accessibilityTitle: String {
        switch posture {
        case .l1Locked:
            return "Mori：已锁定"
        case .protected:
            return "Mori：\(model.statusBarCountryCode) · 保护中"
        case .warning(let count):
            if case .wait = model.decision, model.verifiedExitCountryCode == nil {
                return "Mori：等待确认"
            }
            return "Mori：\(model.statusBarCountryCode) · \(count) 项提醒"
        case .l2Blocked:
            return "Mori：启动已拦截"
        case .observing:
            return "Mori：观察中"
        }
    }

    var body: some View {
        let isDark = colorScheme == .dark
        let neutralInk = isDark
            ? Color(.sRGB, red: 237.0 / 255.0, green: 244.0 / 255.0, blue: 241.0 / 255.0, opacity: 1.0)
            : Color(.sRGB, red: 18.0 / 255.0, green: 32.0 / 255.0, blue: 28.0 / 255.0, opacity: 1.0)

        Group {
            if posture == .l1Locked {
                Image(nsImage: MoriStatusBarIconRenderer.iconImage(posture: .l1Locked, fallbackIsDark: isDark))
                    .renderingMode(.original)
            } else {
                HStack(spacing: 5) {
                    Image(nsImage: MoriStatusBarIconRenderer.iconImage(posture: posture, fallbackIsDark: isDark))
                        .renderingMode(.original)
                    if let text = displayText {
                        Text(text)
                            .font(.system(size: 12, weight: .semibold))
                            .monospacedDigit()
                            .lineLimit(1)
                            .foregroundStyle(neutralInk)
                    }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityTitle)
    }
}
