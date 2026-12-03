import AppKit
import SwiftUI

/// Monochrome vector silhouette of Mori's "Forest Arch Lock Shield" ("森之拱门锁盾"),
/// shared by small monochrome contexts, locked badges, tests, and upcoming status bar work.
struct MoriArchSymbol: Shape {
    func path(in rect: CGRect) -> Path {
        let sx = rect.width / 24.0
        let sy = rect.height / 24.0
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * sx, y: rect.minY + y * sy)
        }

        var path = Path()
        // Outer arch silhouette
        path.move(to: pt(4.5, 19.5))
        path.addLine(to: pt(4.5, 11.2))
        path.addArc(center: pt(12.0, 11.2), radius: 7.5 * sx,
                    startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
        path.addLine(to: pt(19.5, 19.5))
        path.closeSubpath()

        // Inner arch gateway
        path.move(to: pt(8.8, 19.5))
        path.addLine(to: pt(8.8, 12.3))
        path.addArc(center: pt(12.0, 12.3), radius: 3.2 * sx,
                    startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
        path.addLine(to: pt(15.2, 19.5))
        return path
    }
}

/// Loads the production "Forest Arch Lock Shield" product icon PNG (`MoriMascot.png` in bundled app,
/// falling back to `assets/icon.png` in DEBUG/test runs, and vector `MoriArchSymbol` as last resort).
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

    var body: some View {
        let palette = MoriPalette.resolved(for: colorScheme)
        if let image = MoriAppIcon.productImage {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .frame(width: size, height: size)
                .shadow(color: Color.black.opacity(palette.isDark ? 0.34 : 0.16), radius: size >= 48 ? 6 : 3, y: size >= 48 ? 3 : 2)
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: size * 0.22)
                    .fill(palette.brandSoft)
                MoriArchSymbol()
                    .stroke(palette.brand, style: StrokeStyle(lineWidth: max(1.6, size * 0.08), lineCap: .round, lineJoin: .round))
                    .padding(size * 0.16)
                Circle()
                    .fill(palette.brand)
                    .frame(width: size * 0.14, height: size * 0.14)
            }
            .frame(width: size, height: size)
        }
    }
}
