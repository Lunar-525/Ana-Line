import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

public struct JPEGDamageSettings: Equatable, Sendable {
    public var quality: Int
    public var scalePercent: Int
    public var greenDrift: Bool
    public var watermark: String

    public init(quality: Int = 45, scalePercent: Int = 92, greenDrift: Bool = true, watermark: String = "") {
        self.quality = quality
        self.scalePercent = scalePercent
        self.greenDrift = greenDrift
        self.watermark = watermark
    }
}

public actor JPEGDamageRenderer {
    public static let generations = 1...12

    public struct Copy: Sendable {
        public let image: CGImage
        public let jpeg: Data
        public let generation: Int
    }

    private let space = CGColorSpace(name: CGColorSpace.sRGB)!
    private var cachedSource: CGImage?
    private var cachedSettings: JPEGDamageSettings?
    // Keep the compressed copies so moving back and forth needs at most one decode.
    private var copies = [Data]()

    public init() {}

    public func render(_ source: CGImage, settings: JPEGDamageSettings, generation: Int) throws -> Copy {
        try Task.checkCancellation()
        let target = min(Self.generations.upperBound, max(1, generation))
        if cachedSource !== source || cachedSettings != settings {
            copies.removeAll()
            cachedSource = source
            cachedSettings = settings
        }
        if copies.count >= target {
            let jpeg = copies[target - 1]
            return try Copy(image: decode(jpeg), jpeg: jpeg, generation: target)
        }

        var previous = try copies.last.map(decode) ?? source
        let retention = Double(min(100, max(50, settings.scalePercent))) / 100
        let quality = Double(min(100, max(1, settings.quality))) / 100
        for pass in (copies.count + 1)...target {
            try Task.checkCancellation()
            let jpeg = try autoreleasepool {
                let scale = pow(retention, Double(pass))
                let width = max(1, Int((Double(source.width) * scale).rounded()))
                let height = max(1, Int((Double(source.height) * scale).rounded()))
                let bitmap = try rasterize(previous, width: width, height: height, settings: settings, pass: pass)
                return try encode(bitmap, quality: quality)
            }
            previous = try decode(jpeg)
            copies.append(jpeg)
        }
        return Copy(image: previous, jpeg: copies[target - 1], generation: target)
    }

    private func rasterize(_ image: CGImage, width: Int, height: Int, settings: JPEGDamageSettings, pass: Int) throws -> CGImage {
        guard let bitmap = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                     bytesPerRow: width * 4, space: space,
                                     bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw CocoaError(.coderInvalidValue) }
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        bitmap.setFillColor(gray: 1, alpha: 1)
        bitmap.fill(rect)
        bitmap.interpolationQuality = .high
        bitmap.draw(image, in: rect)

        if settings.greenDrift, let data = bitmap.data {
            try applyLegacyChroma(to: data.assumingMemoryBound(to: UInt8.self), width: width, height: height)
        }
        if !settings.watermark.isEmpty {
            stamp(settings.watermark, on: bitmap, in: rect, pass: pass)
        }
        guard let result = bitmap.makeImage() else { throw CocoaError(.coderInvalidValue) }
        return result
    }

    /// Full-range BT.601 on an 8-bit grid. The old conversion truncates and
    /// biases both signed chroma codes down one step on every save.
    private func applyLegacyChroma(to pixels: UnsafeMutablePointer<UInt8>, width: Int, height: Int) throws {
        for row in 0..<height {
            if row.isMultiple(of: 64) { try Task.checkCancellation() }
            var pixel = pixels.advanced(by: row * width * 4)
            for _ in 0..<width {
                let red = Int(pixel[0]), green = Int(pixel[1]), blue = Int(pixel[2])
                let luma = (77 * red + 150 * green + 29 * blue) >> 8
                let cb = max(-128, ((128 * blue - 43 * red - 85 * green) >> 8) - 1)
                let cr = max(-128, ((128 * red - 107 * green - 21 * blue) >> 8) - 1)
                pixel[0] = UInt8(clamping: luma + ((91881 * cr) >> 16))
                pixel[1] = UInt8(clamping: luma + ((-22553 * cb - 46802 * cr) >> 16))
                pixel[2] = UInt8(clamping: luma + ((116130 * cb) >> 16))
                pixel += 4
            }
        }
    }

    private func stamp(_ text: String, on bitmap: CGContext, in rect: CGRect, pass: Int) {
        let size = max(1, min(rect.width, rect.height) * 0.045)
        let attributes: [NSAttributedString.Key: Any] = [
            .init(kCTFontAttributeName as String): CTFontCreateWithName("HelveticaNeue-Bold" as CFString, size, nil),
            .init(kCTForegroundColorAttributeName as String): CGColor(gray: 1, alpha: 0.82)
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        let margin = size * 0.55
        // Alternate the credit between corners so older copies keep their lineage.
        let right = rect.width - margin - CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        bitmap.textPosition = CGPoint(x: pass.isMultiple(of: 2) ? margin : max(margin, right), y: margin)
        bitmap.setShadow(offset: CGSize(width: 0, height: -1), blur: size * 0.08, color: CGColor(gray: 0, alpha: 0.75))
        CTLineDraw(line, bitmap)
    }

    private func encode(_ image: CGImage, quality: Double) throws -> Data {
        let bytes = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(bytes, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
        return bytes as Data
    }

    private func decode(_ data: Data) throws -> CGImage {
        guard let file = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(file, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        else { throw CocoaError(.fileReadCorruptFile) }
        return image
    }
}
