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

/// Renders appearance-aware vector status bar artwork for Mori's 5 runtime postures:
/// - Uses AppKit `NSImage(size:flipped:drawingHandler:)` with `isTemplate = false` so the
///   monochrome "Forest Arch Lock Shield" outline adapts automatically to each display's actual
///   vibrant menu bar brightness (including Light Mode + dark wallpaper) while keeping crisp
///   5.5pt colored semantic pips and caching the 10 static image instances across 2s polling ticks.
/// - Renders a high-contrast crimson solid crossed arch + "已锁定" capsule for L1 Locked.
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
            : makeArchIconImage(kind: kind, fallbackIsDark: fallbackIsDark)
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

    private static func makeArchIconImage(kind: MoriStatusBarIconKind, fallbackIsDark: Bool) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: true) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            let isDark = resolveMenuBarIsDark(fallbackIsDark: fallbackIsDark)
            let archRect = CGRect(x: 0.5, y: 1.0, width: 16.0, height: 16.0)

            ctx.saveGState()
            ctx.setAllowsAntialiasing(true)
            ctx.setShouldAntialias(true)
            // Isolate cutout erasing inside a transparency layer so CGBlendMode.clear never affects
            // the underlying NSStatusBarButton surface.
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)

            let alpha: CGFloat = kind == .observing ? 0.54 : 1.0
            let strokeColor: CGColor = isDark
                ? cgRGBA(237, 244, 241, 1.0)
                : cgRGBA(18, 32, 28, 1.0)
            if alpha < 1.0 {
                ctx.saveGState()
                ctx.setAlpha(alpha)
                ctx.beginTransparencyLayer(auxiliaryInfo: nil)
                drawOutlineArch(in: archRect, color: strokeColor, ctx: ctx)
                ctx.endTransparencyLayer()
                ctx.restoreGState()
            } else {
                drawOutlineArch(in: archRect, color: strokeColor, ctx: ctx)
            }

            let pipCenter = CGPoint(x: 14.5, y: 14.5)
            let pipRadius: CGFloat = 2.75 // 5.5pt diameter
            let cutoutRadius: CGFloat = kind == .observing ? 3.55 : 4.05

            ctx.saveGState()
            ctx.setBlendMode(.clear)
            ctx.fillEllipse(in: CGRect(
                x: pipCenter.x - cutoutRadius,
                y: pipCenter.y - cutoutRadius,
                width: cutoutRadius * 2,
                height: cutoutRadius * 2
            ))
            ctx.restoreGState()

            switch kind {
            case .protected:
                ctx.setFillColor(isDark ? cgHex(0x32D09D) : cgHex(0x1A936F))
                ctx.fillEllipse(in: CGRect(
                    x: pipCenter.x - pipRadius,
                    y: pipCenter.y - pipRadius,
                    width: pipRadius * 2,
                    height: pipRadius * 2
                ))
            case .warning:
                ctx.setFillColor(isDark ? cgHex(0xF5B342) : cgHex(0xDF8D14))
                ctx.fillEllipse(in: CGRect(
                    x: pipCenter.x - pipRadius,
                    y: pipCenter.y - pipRadius,
                    width: pipRadius * 2,
                    height: pipRadius * 2
                ))
            case .l2Blocked:
                ctx.setFillColor(isDark ? cgHex(0xF7646A) : cgHex(0xD42E35))
                ctx.fillEllipse(in: CGRect(
                    x: pipCenter.x - pipRadius,
                    y: pipCenter.y - pipRadius,
                    width: pipRadius * 2,
                    height: pipRadius * 2
                ))
            case .observing:
                let ringRadius: CGFloat = 2.15
                ctx.setStrokeColor(isDark ? cgHex(0x8EA19A) : cgHex(0x63756F))
                ctx.setLineWidth(1.4)
                ctx.strokeEllipse(in: CGRect(
                    x: pipCenter.x - ringRadius,
                    y: pipCenter.y - ringRadius,
                    width: ringRadius * 2,
                    height: ringRadius * 2
                ))
            case .l1Locked:
                break
            }

            ctx.endTransparencyLayer()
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
            ctx.setFillColor(isDark ? cgRGBA(244, 108, 113, 0.22) : cgHex(0xFDECED))
            ctx.fillPath()

            let archRect = CGRect(x: padX, y: (height - iconSize) / 2.0, width: iconSize, height: iconSize)
            drawLockedArch(in: archRect, isDark: isDark, ctx: ctx)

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

    private static func drawOutlineArch(in rect: CGRect, color: CGColor, ctx: CGContext) {
        let sx = rect.width / 24.0
        let sy = rect.height / 24.0
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * sx, y: rect.minY + y * sy)
        }

        ctx.saveGState()
        ctx.setStrokeColor(color)
        ctx.setFillColor(color)
        ctx.setLineWidth(2.1 * sx)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        // Outer arch silhouette
        ctx.beginPath()
        ctx.move(to: pt(4.5, 19.5))
        ctx.addLine(to: pt(4.5, 11.2))
        ctx.addArc(center: pt(12.0, 11.2), radius: 7.5 * sx, startAngle: .pi, endAngle: 0, clockwise: false)
        ctx.addLine(to: pt(19.5, 19.5))
        ctx.closePath()
        ctx.strokePath()

        // Inner arch gateway
        ctx.beginPath()
        ctx.move(to: pt(8.8, 19.5))
        ctx.addLine(to: pt(8.8, 12.3))
        ctx.addArc(center: pt(12.0, 12.3), radius: 3.2 * sx, startAngle: .pi, endAngle: 0, clockwise: false)
        ctx.addLine(to: pt(15.2, 19.5))
        ctx.strokePath()

        // Center dot
        let dotRadius = 1.5 * sx
        let dotCenter = pt(12.0, 11.8)
        ctx.fillEllipse(in: CGRect(
            x: dotCenter.x - dotRadius,
            y: dotCenter.y - dotRadius,
            width: dotRadius * 2,
            height: dotRadius * 2
        ))
        ctx.restoreGState()
    }

    private static func drawLockedArch(in rect: CGRect, isDark: Bool, ctx: CGContext) {
        let sx = rect.width / 24.0
        let sy = rect.height / 24.0
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * sx, y: rect.minY + y * sy)
        }

        let fillColor = isDark ? cgHex(0xE64B52) : cgHex(0xBF262D)

        ctx.saveGState()
        ctx.setFillColor(fillColor)
        ctx.setStrokeColor(fillColor)
        ctx.setLineWidth(1.4 * sx)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        // Solid crimson arch
        ctx.beginPath()
        ctx.move(to: pt(4.5, 19.5))
        ctx.addLine(to: pt(4.5, 11.2))
        ctx.addArc(center: pt(12.0, 11.2), radius: 7.5 * sx, startAngle: .pi, endAngle: 0, clockwise: false)
        ctx.addLine(to: pt(19.5, 19.5))
        ctx.closePath()
        ctx.drawPath(using: .fillStroke)

        // White warning cross inside arch
        ctx.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        ctx.setLineWidth(2.1 * sx)
        ctx.setLineCap(.round)
        ctx.beginPath()
        ctx.move(to: pt(9.4, 13.5))
        ctx.addLine(to: pt(14.6, 18.7))
        ctx.move(to: pt(14.6, 13.5))
        ctx.addLine(to: pt(9.4, 18.7))
        ctx.strokePath()
        ctx.restoreGState()
    }

    private static func cgHex(_ rgb: UInt32, alpha: CGFloat = 1.0) -> CGColor {
        CGColor(
            srgbRed: CGFloat((rgb >> 16) & 0xFF) / 255.0,
            green: CGFloat((rgb >> 8) & 0xFF) / 255.0,
            blue: CGFloat(rgb & 0xFF) / 255.0,
            alpha: alpha
        )
    }

    private static func cgRGBA(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat) -> CGColor {
        CGColor(srgbRed: r / 255.0, green: g / 255.0, blue: b / 255.0, alpha: a)
    }
}

/// 5-state macOS menu bar label matching `menubar-design.html` & SPEC 261203-xcm.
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
