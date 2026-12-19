import ImageIO
import Foundation
import Observation
import UIKit

@Observable
@MainActor
final class ArtworkImageStore {
    private let cache = NSCache<NSString, UIImage>()
    private let session: URLSession
    private var inFlight: [String: Task<UIImage?, Never>] = [:]

    init(session: URLSession = .shared) {
        self.session = session
        cache.countLimit = 48
        cache.totalCostLimit = 48 * 1_024 * 1_024
    }

    func image(for url: URL, targetSize: CGSize, scale: CGFloat) async -> UIImage? {
        let pixelSize = Self.pixelSize(for: targetSize, scale: scale)
        let key = "url:\(url.absoluteString)#\(Int(pixelSize.rounded()))"
        if let cached = cache.object(forKey: key as NSString) { return cached }

        if let existing = inFlight[key] { return await existing.value }

        let session = self.session
        let task = Task<UIImage?, Never> { [weak self] in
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

    func image(for data: Data, identifier: String, targetSize: CGSize, scale: CGFloat) async -> UIImage? {
        let pixelSize = Self.pixelSize(for: targetSize, scale: scale)
        let key = "data:\(identifier)#\(Int(pixelSize.rounded()))"
        if let cached = cache.object(forKey: key as NSString) { return cached }
        return await decodedImage(from: data, key: key, pixelSize: pixelSize)
    }

    private func decodedImage(from data: Data, key: String, pixelSize: CGFloat) async -> UIImage? {
        let cgImage = await Task.detached(priority: .utility) {
            Self.downsample(data: data, maximumPixelSize: pixelSize)
        }.value
        guard !Task.isCancelled, let cgImage else { return nil }

        let image = UIImage(cgImage: cgImage)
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
