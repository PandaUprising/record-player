import AppKit
import Foundation
import ImageIO
import Observation

@Observable
@MainActor
final class ArtworkImageStore {
    private let cache = NSCache<NSString, NSImage>()
    private let session: URLSession
    private var inFlight: [String: Task<NSImage?, Never>] = [:]

    init(session: URLSession = .shared) {
        self.session = session
        cache.countLimit = 64
        cache.totalCostLimit = 64 * 1_024 * 1_024
    }

    func image(for url: URL, targetSize: CGSize, scale: CGFloat) async -> NSImage? {
        let pixelSize = Self.pixelSize(for: targetSize, scale: scale)
        let key = "url:\(url.absoluteString)#\(Int(pixelSize.rounded()))"
        if let cached = cache.object(forKey: key as NSString) { return cached }
        if let existing = inFlight[key] { return await existing.value }

        let session = self.session
        let task = Task<NSImage?, Never> { [weak self] in
            do {
                let (data, response) = try await session.data(from: url)
                guard let response = response as? HTTPURLResponse,
                      200..<300 ~= response.statusCode else { return nil }
                guard let self else { return nil }
                return await decodedImage(from: data, key: key, pixelSize: pixelSize)
            } catch {
                return nil
            }
        }
        inFlight[key] = task
        let image = await task.value
        inFlight[key] = nil
        return image
    }

    func image(for data: Data, identifier: String, targetSize: CGSize, scale: CGFloat) async -> NSImage? {
        let pixelSize = Self.pixelSize(for: targetSize, scale: scale)
        let key = "data:\(identifier)#\(Int(pixelSize.rounded()))"
        if let cached = cache.object(forKey: key as NSString) { return cached }
        return await decodedImage(from: data, key: key, pixelSize: pixelSize)
    }

    private func decodedImage(from data: Data, key: String, pixelSize: CGFloat) async -> NSImage? {
        let cgImage = await Task.detached(priority: .utility) {
            Self.downsample(data: data, maximumPixelSize: pixelSize)
        }.value
        guard !Task.isCancelled, let cgImage else { return nil }

        let image = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        cache.setObject(image, forKey: key as NSString, cost: cgImage.bytesPerRow * cgImage.height)
        return image
    }

    nonisolated private static func pixelSize(for targetSize: CGSize, scale: CGFloat) -> CGFloat {
        max(max(targetSize.width, targetSize.height) * scale, 120)
    }

    nonisolated private static func downsample(data: Data, maximumPixelSize: CGFloat) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(maximumPixelSize)
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}

enum ArtworkColourAnalyzer {
    private struct Bucket {
        var count = 0
        var red = 0.0
        var green = 0.0
        var blue = 0.0

        var colour: ArtworkColour {
            let divisor = Double(max(count, 1))
            return ArtworkColour(red: red / divisor, green: green / divisor, blue: blue / divisor)
        }

        var score: Double {
            let colour = colour
            let maximum = max(colour.red, colour.green, colour.blue)
            let minimum = min(colour.red, colour.green, colour.blue)
            let saturation = maximum > 0 ? (maximum - minimum) / maximum : 0
            let brightnessWeight = maximum < 0.08 || minimum > 0.94 ? 0.2 : 1
            return Double(count) * (0.42 + saturation * 0.9) * brightnessWeight
        }
    }

    static func dominantColour(from image: NSImage) -> ArtworkColour? {
        colours(from: image, limit: 1).first
    }

    static func colours(from image: NSImage, limit: Int = 4) -> [ArtworkColour] {
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return [] }
        return colours(from: cgImage, limit: limit)
    }

    static func colours(from cgImage: CGImage, limit: Int = 4) -> [ArtworkColour] {
        guard limit > 0 else { return [] }
        let sampleSize = 28
        var pixels = [UInt8](repeating: 0, count: sampleSize * sampleSize * 4)
        guard let context = CGContext(
            data: &pixels,
            width: sampleSize,
            height: sampleSize,
            bitsPerComponent: 8,
            bytesPerRow: sampleSize * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return [] }

        context.interpolationQuality = .medium
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: sampleSize, height: sampleSize))

        var buckets: [Int: Bucket] = [:]
        for offset in stride(from: 0, to: pixels.count, by: 4) where pixels[offset + 3] > 160 {
            let redByte = pixels[offset]
            let greenByte = pixels[offset + 1]
            let blueByte = pixels[offset + 2]
            let key = (Int(redByte / 32) << 6) | (Int(greenByte / 32) << 3) | Int(blueByte / 32)
            var bucket = buckets[key, default: Bucket()]
            bucket.count += 1
            bucket.red += Double(redByte) / 255
            bucket.green += Double(greenByte) / 255
            bucket.blue += Double(blueByte) / 255
            buckets[key] = bucket
        }

        let candidates = buckets.values.sorted { $0.score > $1.score }.map(\.colour)
        var result: [ArtworkColour] = []
        for candidate in candidates {
            let adjusted = candidate.adjustedForVinyl
            guard result.allSatisfy({ $0.distanceSquared(to: adjusted) > 0.035 }) else { continue }
            result.append(adjusted)
            if result.count == limit { break }
        }
        return result
    }
}

private extension ArtworkColour {
    var adjustedForVinyl: ArtworkColour {
        let maximum = max(red, green, blue)
        let minimum = min(red, green, blue)
        let saturation = maximum - minimum

        if maximum < 0.14 {
            return ArtworkColour(red: 0.12, green: 0.13, blue: 0.15)
        }
        if saturation < 0.045 {
            let neutral = min(max(maximum, 0.26), 0.78)
            return ArtworkColour(red: neutral, green: neutral, blue: neutral)
        }

        let scale = maximum > 0.82 ? 0.82 / maximum : 1
        return ArtworkColour(red: red * scale, green: green * scale, blue: blue * scale)
    }

    func distanceSquared(to other: ArtworkColour) -> Double {
        let redDifference = red - other.red
        let greenDifference = green - other.green
        let blueDifference = blue - other.blue
        return redDifference * redDifference + greenDifference * greenDifference + blueDifference * blueDifference
    }
}
