import AVFoundation
import Photos
import UIKit

/// Thin async wrapper around one shared `PHCachingImageManager`.
nonisolated enum ImageLoader {
    static let manager = PHCachingImageManager()

    /// The most recent grid-sized image per asset, so a full-screen view can show something instantly.
    nonisolated(unsafe) private static let thumbnails: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 400
        return cache
    }()
    private static let thumbnailMaxPixels: CGFloat = 800

    static func cachedThumbnail(for asset: PHAsset) -> UIImage? {
        thumbnails.object(forKey: asset.localIdentifier as NSString)
    }

    /// Drops the remembered thumbnail after a photo is edited, so the old look doesn't flash back.
    static func forget(_ asset: PHAsset) {
        thumbnails.removeObject(forKey: asset.localIdentifier as NSString)
    }

    /// Yields a quick low-quality image first (when Photos has one), then the final image.
    /// Cancelling the consuming task cancels the request.
    static func images(
        for asset: PHAsset,
        targetSize: CGSize,
        contentMode: PHImageContentMode
    ) -> AsyncStream<UIImage> {
        let cacheKey = asset.localIdentifier as NSString
        let cachesResult = max(targetSize.width, targetSize.height) <= thumbnailMaxPixels
        return AsyncStream { continuation in
            let options = PHImageRequestOptions()
            options.deliveryMode = .opportunistic
            options.resizeMode = .fast
            options.isNetworkAccessAllowed = true

            let requestID = manager.requestImage(
                for: asset,
                targetSize: targetSize,
                contentMode: contentMode,
                options: options
            ) { image, info in
                let isDegraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
                if let image {
                    // Never let a blurry preview replace a sharp thumbnail already in the cache.
                    if cachesResult, !isDegraded || thumbnails.object(forKey: cacheKey) == nil {
                        thumbnails.setObject(image, forKey: cacheKey)
                    }
                    continuation.yield(image)
                }
                if !isDegraded { continuation.finish() }
            }
            continuation.onTermination = { _ in
                manager.cancelImageRequest(requestID)
            }
        }
    }

    static func startCaching(_ assets: [PHAsset], targetSize: CGSize, contentMode: PHImageContentMode = .aspectFill) {
        manager.startCachingImages(for: assets, targetSize: targetSize, contentMode: contentMode, options: nil)
    }

    static func stopCaching(_ assets: [PHAsset], targetSize: CGSize, contentMode: PHImageContentMode = .aspectFill) {
        manager.stopCachingImages(for: assets, targetSize: targetSize, contentMode: contentMode, options: nil)
    }

    /// Something to play a video with, downloading it from iCloud if needed.
    static func playerItem(for asset: PHAsset) async -> AVPlayerItem? {
        let options = PHVideoRequestOptions()
        options.isNetworkAccessAllowed = true
        options.deliveryMode = .automatic
        let box: ItemBox = await withCheckedContinuation { continuation in
            PHImageManager.default().requestPlayerItem(forVideo: asset, options: options) { item, _ in
                continuation.resume(returning: ItemBox(item: item))
            }
        }
        return box.item
    }

    private struct ItemBox: @unchecked Sendable { let item: AVPlayerItem? }
}
