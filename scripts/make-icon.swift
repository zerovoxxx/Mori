import AppKit
import CoreImage
import Foundation

private func fail(_ message: String) -> Never {
    fputs("make-icon error: \(message)\n", stderr)
    exit(1)
}

private func resolveSourceURL() -> URL {
    if CommandLine.arguments.count >= 3 {
        return URL(fileURLWithPath: CommandLine.arguments[2])
    }
    let cwdCandidate = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
        .appendingPathComponent("assets/icon.png")
    if FileManager.default.fileExists(atPath: cwdCandidate.path) {
        return cwdCandidate
    }
    let scriptCandidate = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("assets/icon.png")
    return scriptCandidate
}

private func renderScaledPNG(source: CGImage, pixels: Int, ciContext: CIContext) -> Data {
    guard let srgb = CGColorSpace(name: CGColorSpace.sRGB) else {
        fail("Unable to create sRGB color space")
    }
    let sourceWidth = source.width
    let sourceHeight = source.height
    guard sourceWidth > 0, sourceHeight > 0 else {
        fail("Source image has invalid dimensions (\(sourceWidth)x\(sourceHeight))")
    }
    let renderedImage: CGImage

    // CILanczosScaleTransform maps outHeight = inHeight * scale, outWidth = inWidth * scale * aspectRatio.
    if pixels < sourceWidth, pixels < sourceHeight,
       let filter = CIFilter(name: "CILanczosScaleTransform") {
        let ciInput = CIImage(cgImage: source)
        let scaleY = CGFloat(pixels) / CGFloat(sourceHeight)
        let aspectRatio = CGFloat(sourceHeight) / CGFloat(sourceWidth)
        filter.setValue(ciInput, forKey: kCIInputImageKey)
        filter.setValue(scaleY, forKey: kCIInputScaleKey)
        filter.setValue(aspectRatio, forKey: kCIInputAspectRatioKey)
        let targetRect = CGRect(x: 0, y: 0, width: pixels, height: pixels)
        if let output = filter.outputImage,
           let cgOut = ciContext.createCGImage(output, from: targetRect, format: .RGBA8, colorSpace: srgb) {
            renderedImage = cgOut
        } else {
            renderedImage = drawWithCGContext(source: source, pixels: pixels, colorSpace: srgb)
        }
    } else {
        renderedImage = drawWithCGContext(source: source, pixels: pixels, colorSpace: srgb)
    }

    let rep = NSBitmapImageRep(cgImage: renderedImage)
    rep.size = NSSize(width: pixels, height: pixels)
    guard let data = rep.representation(using: .png, properties: [:]) else {
        fail("Failed to encode \(pixels)x\(pixels) PNG")
    }
    return data
}

private func drawWithCGContext(source: CGImage, pixels: Int, colorSpace: CGColorSpace) -> CGImage {
    guard let ctx = CGContext(
        data: nil,
        width: pixels,
        height: pixels,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        fail("Unable to create CGContext for \(pixels)x\(pixels)")
    }
    ctx.interpolationQuality = .high
    ctx.clear(CGRect(x: 0, y: 0, width: pixels, height: pixels))
    ctx.draw(source, in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
    guard let cgImage = ctx.makeImage() else {
        fail("Unable to extract CGImage for \(pixels)x\(pixels)")
    }
    return cgImage
}

guard CommandLine.arguments.count >= 2 else {
    fail("Usage: make-icon <destination.iconset> [source.png]")
}

let destination = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let sourceURL = resolveSourceURL()

guard let nsImage = NSImage(contentsOf: sourceURL),
      let cgSource = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    fail("Failed to load source icon PNG at \(sourceURL.path)")
}

do {
    try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
} catch {
    fail("Failed to create iconset directory: \(error.localizedDescription)")
}

let ciContext = CIContext(options: [.useSoftwareRenderer: false])
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale
        let data = renderScaledPNG(source: cgSource, pixels: pixels, ciContext: ciContext)
        let suffix = scale == 2 ? "@2x" : ""
        let outURL = destination.appendingPathComponent("icon_\(size)x\(size)\(suffix).png")
        do {
            try data.write(to: outURL)
        } catch {
            fail("Failed to write \(outURL.lastPathComponent): \(error.localizedDescription)")
        }
    }
}
