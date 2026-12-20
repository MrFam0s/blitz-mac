import AppKit
import SwiftUI

/// Render the icon at its display pixel size before SwiftUI composites the row.
struct AppIconThumbnail: View {
    let image: NSImage
    let size: CGFloat
    let cornerRadius: CGFloat
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        bitmap
            .resizable()
            .interpolation(.medium)
            .aspectRatio(contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
    }

    private var bitmap: Image {
        guard let thumbnail = AppIconRaster.thumbnail(for: image, size: size, scale: displayScale) else {
            return Image(nsImage: image)
        }
        return Image(decorative: thumbnail, scale: displayScale, orientation: .up)
    }
}

@MainActor
enum AppIconRaster {
    // Both loaders replace the NSImage on refresh. Never retain the full-size source here.
    private static let previews = NSMapTable<NSImage, NSCache<NSNumber, CGImage>>(
        keyOptions: [.weakMemory, .objectPointerPersonality], valueOptions: .strongMemory
    )

    static func thumbnail(for image: NSImage, size: CGFloat, scale: CGFloat) -> CGImage? {
        let pixels = (size * scale).rounded()
        guard pixels.isFinite, pixels > 0 else { return nil }
        let key = NSNumber(value: Double(pixels))
        let cached = previews.object(forKey: image)
        if let result = cached?.object(forKey: key) { return result }

        guard let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let ratio = pixels / CGFloat(max(source.width, source.height))
        guard ratio < 1 else { return source }
        let width = max(1, Int((CGFloat(source.width) * ratio).rounded()))
        let height = max(1, Int((CGFloat(source.height) * ratio).rounded()))
        let rgb = source.colorSpace.flatMap { $0.model == .rgb ? $0 : nil }
        guard let space = rgb ?? CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }

        // Medium averages fine detail on large reductions. Direct texture sampling
        // can skip entire strokes when a 1024 px icon is displayed at 48 pt.
        context.interpolationQuality = .medium
        context.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let result = context.makeImage() else { return nil }

        let variants = cached ?? NSCache<NSNumber, CGImage>()
        if cached == nil {
            variants.countLimit = 4
            previews.setObject(variants, forKey: image)
        }
        variants.setObject(result, forKey: key)
        return result
    }
}
