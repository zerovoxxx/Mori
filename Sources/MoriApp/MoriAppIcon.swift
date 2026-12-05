import AppKit
import SwiftUI

/// Vector artwork shared by the menu bar, lock badges, and the app icon fallback.
struct MoriWatchSymbol {
    let rect: CGRect

    var strokeWidth: CGFloat { rect.width * 0.095 }
    var upperArc: CGPath { arc(endY: 0.43, controlY: 0.157) }
    var lowerArc: CGPath { arc(endY: 0.57, controlY: 0.843) }

    var pupil: CGRect {
        let diameter = rect.width * (5.5 / 18)
        return CGRect(x: rect.midX - diameter / 2, y: rect.midY - diameter / 2,
                      width: diameter, height: diameter)
    }

    var cross: CGPath {
        let inset = pupil.width * 0.15
        let bounds = pupil.insetBy(dx: inset, dy: inset)
        let path = CGMutablePath()
        path.move(to: CGPoint(x: bounds.minX, y: bounds.minY))
        path.addLine(to: CGPoint(x: bounds.maxX, y: bounds.maxY))
        path.move(to: CGPoint(x: bounds.maxX, y: bounds.minY))
        path.addLine(to: CGPoint(x: bounds.minX, y: bounds.maxY))
        return path
    }

    private func arc(endY: CGFloat, controlY: CGFloat) -> CGPath {
        let path = CGMutablePath()
        path.move(to: point(0.13, endY))
        path.addCurve(to: point(0.87, endY),
                      control1: point(0.34, controlY), control2: point(0.66, controlY))
        return path
    }

    private func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: rect.minX + x * rect.width, y: rect.minY + y * rect.height)
    }
}

/// Loads the bundled Apricot Watch icon, or the source asset in a development build.
enum MoriAppIcon {
    static let productImage: NSImage? = {
        if let url = Bundle.main.url(forResource: "MoriMascot", withExtension: "png"),
           let image = NSImage(contentsOf: url) {
            return image
        }
        #if DEBUG
        let devAsset = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("assets/icon.png")
        if let image = NSImage(contentsOf: devAsset) {
            return image
        }
        #endif
        return nil
    }()
}

struct MoriAppIconView: View {
    @Environment(\.colorScheme) private var colorScheme
    let size: CGFloat
    var locked = false

    var body: some View {
        let palette = MoriPalette.resolved(for: colorScheme)
        if !locked, let image = MoriAppIcon.productImage {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .frame(width: size, height: size)
                .shadow(color: Color.black.opacity(palette.isDark ? 0.34 : 0.16), radius: size >= 48 ? 6 : 3, y: size >= 48 ? 3 : 2)
        } else {
            let bounds = CGRect(x: 0, y: 0, width: size, height: size)
            let symbol = MoriWatchSymbol(rect: bounds.insetBy(dx: size * 0.07, dy: size * 0.07))
            let stroke = StrokeStyle(lineWidth: symbol.strokeWidth, lineCap: .round)
            ZStack {
                RoundedRectangle(cornerRadius: size * 0.25)
                    .fill(locked ? palette.failSolid : moriHex(0x352445))
                Path(symbol.upperArc)
                    .stroke(locked ? .white : moriHex(0xF8AE81), style: stroke)
                Path(symbol.lowerArc)
                    .stroke(locked ? .white : moriHex(0xE68470), style: stroke)
                if locked {
                    Path(symbol.cross)
                        .stroke(.white, style: stroke)
                } else {
                    Path(ellipseIn: symbol.pupil)
                        .fill(moriHex(0xFFCB9E))
                }
            }
            .frame(width: size, height: size)
            .shadow(color: locked && size >= 48 ? palette.failSolid.opacity(0.30) : .clear, radius: 8, y: 4)
        }
    }
}
