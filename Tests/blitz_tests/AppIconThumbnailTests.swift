import AppKit
import Testing
@testable import Blitz

@MainActor
struct AppIconThumbnailTests {
    private func stripes(width: Int = 1024, height: Int = 1024, transparent: Bool = false) throws -> NSImage {
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(data: nil, width: width, height: height,
                                            bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        if !transparent {
            context.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
        context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        for x in stride(from: 0, to: width, by: 2) {
            context.fill(CGRect(x: x, y: 0, width: 1, height: height))
        }
        return NSImage(cgImage: try #require(context.makeImage()), size: .zero)
    }

    @Test func fineLinesAreAveragedAtDashboardSizes() throws {
        let source = try stripes()
        for scale: CGFloat in [1, 2] {
            for size in stride(from: CGFloat(40), through: 72, by: 4) {
                let result = try #require(AppIconRaster.thumbnail(for: source, size: size, scale: scale))
                #expect(result.width == Int(size * scale))
                #expect(result.height == result.width)
                // Every output column contains several black and white stripes.
                // Point sampling would create nearly black and white bands.
                let bitmap = NSBitmapImageRep(cgImage: result)
                var samples = [Int](repeating: 0, count: bitmap.samplesPerPixel)
                let levels = (0..<result.width).map { x in
                    bitmap.getPixel(&samples, atX: x, y: result.height / 2)
                    return samples[0]
                }
                #expect(levels.allSatisfy { (102...153).contains($0) })
            }
        }
        let fullSize = try #require(source.cgImage(forProposedRect: nil, context: nil, hints: nil))
        #expect(fullSize.width == 1024)
        #expect(fullSize.height == 1024)
    }

    @Test func refreshedIconUsesItsOwnPixelsAndPreservesTransparency() throws {
        let first = try stripes()
        let original = try #require(AppIconRaster.thumbnail(for: first, size: 48, scale: 2))
        #expect(AppIconRaster.thumbnail(for: first, size: 48, scale: 2) === original)
        let replacement = try stripes(transparent: true)
        let updated = try #require(AppIconRaster.thumbnail(for: replacement, size: 48, scale: 2))
        let pixel = try #require(NSBitmapImageRep(cgImage: updated).colorAt(x: 20, y: 20)?.usingColorSpace(.sRGB))
        #expect((0.40...0.60).contains(pixel.alphaComponent))
        #expect(pixel.redComponent > 0.95)
    }

    @Test func preservesAspectRatioAndDoesNotEnlargeSmallSources() throws {
        let image = try stripes(width: 128, height: 64)
        let small = try #require(AppIconRaster.thumbnail(for: image, size: 18, scale: 2))
        #expect(small.width == 36)
        #expect(small.height == 18)
        let large = try #require(AppIconRaster.thumbnail(for: image, size: 72, scale: 2))
        #expect(large.width == 128)
        #expect(large.height == 64)
    }
}
