import ImageIO
import Photos
import UIKit

/// GIFs (and other animated images Photos keeps, such as animated PNGs and WebPs): their frames,
/// decoded at the size they're shown and kept for a while, as images that play in a `UIImageView`.
nonisolated enum AnimatedImages {
    static func isAnimated(_ asset: PHAsset) -> Bool { asset.playbackStyle == .imageAnimated }

    /// Decoded frames add up fast (a 100-frame GIF at grid size is ~60 MB), so the cache is
    /// capped by bytes, and each image by its own budget.
    nonisolated(unsafe) private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 200 * 1024 * 1024
        return cache
    }()

    /// Animations shorter than this per frame are played at 10 frames a second, as browsers do:
    /// many GIFs say 0 and mean "the default".
    private static let minimumDelay = 0.011
    /// Frame timing is rounded to this, so each frame shows for a whole number of steps.
    private static let step = 0.02
    private static let maxFrames = 400

    static func cached(_ asset: PHAsset, maxPixel: CGFloat) -> UIImage? {
        cache.object(forKey: key(asset, maxPixel))
    }

    /// The animation, at most `maxPixel` along its longer side and `byteBudget` in all (smaller if
    /// it has a lot of frames). `nil` when it isn't animated or can't be read; with `network`
    /// off, also when the original is only in iCloud (with Optimize iPhone Storage on, most are).
    static func load(_ asset: PHAsset, maxPixel: CGFloat, byteBudget: Int, network: Bool) async -> UIImage? {
        let cacheKey = key(asset, maxPixel)
        if let hit = cache.object(forKey: cacheKey) { return hit }
        guard let data = await data(for: asset, network: network), !Task.isCancelled else { return nil }
        guard let (image, cost) = await Task.detached(priority: .userInitiated, operation: {
            decode(data, maxPixel: maxPixel, byteBudget: byteBudget)
        }).value else { return nil }
        cache.setObject(image, forKey: cacheKey, cost: cost)
        return image
    }

    private static func key(_ asset: PHAsset, _ maxPixel: CGFloat) -> NSString {
        "\(asset.localIdentifier)@\(Int(maxPixel))#\(asset.modificationDate?.timeIntervalSince1970 ?? 0)" as NSString
    }

    private static func data(for asset: PHAsset, network: Bool) async -> Data? {
        let options = PHImageRequestOptions()
        options.version = .current
        options.deliveryMode = .highQualityFormat
        options.isNetworkAccessAllowed = network
        // Held in a box so cancelling (the cell scrolling away) reaches the request made inside.
        let request = RequestBox()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                request.id = PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { data, _, _, _ in
                    continuation.resume(returning: data)
                }
            }
        } onCancel: {
            PHImageManager.default().cancelImageRequest(request.id)
        }
    }

    private final class RequestBox: @unchecked Sendable {
        var id: PHImageRequestID = PHInvalidImageRequestID
    }

    /// Every frame, scaled down while decoding (never decoded full size first), with its own timing.
    static func decode(_ data: Data, maxPixel: CGFloat, byteBudget: Int) -> (UIImage, Int)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { return nil }
        let count = min(CGImageSourceGetCount(source), maxFrames)
        guard count > 1 else { return nil }

        let first = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let width = (first?[kCGImagePropertyPixelWidth] as? CGFloat) ?? maxPixel
        let height = (first?[kCGImagePropertyPixelHeight] as? CGFloat) ?? maxPixel
        var longest = min(max(width, height), maxPixel)
        // Shrink until every frame fits the budget.
        let aspect = min(width, height) / max(max(width, height), 1)
        let bytesAtLongest = { (side: CGFloat) in Int(side * side * aspect * 4) * count }
        if bytesAtLongest(longest) > byteBudget {
            longest = max(64, longest * sqrt(CGFloat(byteBudget) / CGFloat(bytesAtLongest(longest))))
        }
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(longest.rounded()),
        ] as CFDictionary

        var frames: [UIImage] = []
        var total = 0.0
        var cost = 0
        for index in 0..<count {
            guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, index, options) else { continue }
            let frame = UIImage(cgImage: cgImage)
            cost += cgImage.bytesPerRow * cgImage.height
            let steps = max(1, Int((delay(source, index) / step).rounded()))
            // UIImageView plays frames evenly; a longer frame is simply repeated.
            frames.append(contentsOf: repeatElement(frame, count: steps))
            total += Double(steps) * step
        }
        guard frames.count > 1, let image = UIImage.animatedImage(with: frames, duration: total) else { return nil }
        return (image, cost)
    }

    private static func delay(_ source: CGImageSource, _ index: Int) -> Double {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any] else { return 0.1 }
        let containers: [(CFString, CFString, CFString)] = [
            (kCGImagePropertyGIFDictionary, kCGImagePropertyGIFUnclampedDelayTime, kCGImagePropertyGIFDelayTime),
            (kCGImagePropertyPNGDictionary, kCGImagePropertyAPNGUnclampedDelayTime, kCGImagePropertyAPNGDelayTime),
            (kCGImagePropertyWebPDictionary, kCGImagePropertyWebPUnclampedDelayTime, kCGImagePropertyWebPDelayTime),
            (kCGImagePropertyHEICSDictionary, kCGImagePropertyHEICSUnclampedDelayTime, kCGImagePropertyHEICSDelayTime),
        ]
        for (dictionary, unclamped, clamped) in containers {
            guard let values = properties[dictionary] as? [CFString: Any] else { continue }
            let seconds = (values[unclamped] as? Double) ?? (values[clamped] as? Double) ?? 0
            return seconds < minimumDelay ? 0.1 : seconds
        }
        return 0.1
    }
}
