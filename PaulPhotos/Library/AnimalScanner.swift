import CoreML
import Photos
import UIKit
import Vision

/// Looks at every photo with Vision's built-in image classifier, entirely on the device, and keeps
/// what it sees in each one (beach, dog, sunset…). That fills the Animals collection and lets search
/// find photos by subject.
///
/// Every photo is looked at once: results are saved, so later launches only check photos that are new.
/// The scan runs at low priority, newest photos first, and reports as it goes.
nonisolated enum AnimalScanner {
    /// Vision's classifier has a general "animal" label above the specific ones (dog, bird, zebra…).
    /// At this confidence, real animals pass (most score above 0.9) and lookalikes mostly don't.
    private static let threshold: Float = 0.35
    private static let imageSide: CGFloat = 360
    /// How many photos to check between updates of the tile and saves to disk.
    private static let batchSize = 50
    /// Labels at least this sure are kept for search.
    private static let labelThreshold: Float = 0.3
    /// Broad labels that would match nearly everything.
    private static let ignoredLabels: Set<String> = ["structure", "material", "textile", "liquid", "document"]

    struct Update: Sendable {
        let animals: PhotoCollection
        /// Each label Vision used, and the photos it used it for.
        let subjects: [String: [String]]
        /// Photos and videos whose files a DJI drone named.
        let drones: Set<String>
        /// "learning 42%" while the scan runs.
        let status: String?
    }

    /// Scans `all` and streams the Animals collection: first what was already known, then after each
    /// batch, then the finished result.
    static func scan(_ all: AssetList) -> AsyncStream<Update> {
        AsyncStream { continuation in
            let task = Task.detached(priority: .background) {
                var cache = Cache.load()
                let present = Set(all.lazy.map(\.localIdentifier))
                // Photos deleted from the library drop out of the collection.
                cache.animals.formIntersection(present)
                cache.labels = cache.labels.filter { present.contains($0.key) }
                cache.drones.formIntersection(present)
                cache.fileChecked.formIntersection(present)

                // Drone shots, from their file names: quick, so done for everything first.
                for asset in all where !cache.fileChecked.contains(asset.localIdentifier) {
                    if Task.isCancelled { break }
                    autoreleasepool {
                        let names = PHAssetResource.assetResources(for: asset).map { $0.originalFilename.uppercased() }
                        if names.contains(where: { $0.hasPrefix("DJI_") || $0.hasPrefix("DJI0") }) {
                            cache.drones.insert(asset.localIdentifier)
                        }
                        cache.fileChecked.insert(asset.localIdentifier)
                    }
                }

                var pending: [PHAsset] = []
                for index in all.indices.reversed() {
                    let asset = all[index]
                    if asset.mediaType == .image, !cache.scanned.contains(asset.localIdentifier) {
                        pending.append(asset)
                    }
                }

                let total = pending.count
                func status(done: Int) -> String? {
                    done < total ? "learning \(done * 100 / max(total, 1))%" : nil
                }
                func update(done: Int) -> Update {
                    let text = status(done: done)
                    return Update(
                        animals: SmartCollection.animals.collection(ids: cache.animals, status: text),
                        subjects: cache.subjects, drones: cache.drones, status: text
                    )
                }
                continuation.yield(update(done: 0))

                let request = makeRequest()
                for (done, asset) in pending.enumerated() {
                    if Task.isCancelled { break }
                    let found: Classification? = autoreleasepool {
                        thumbnail(of: asset).flatMap { classify($0, request: request) }
                    }
                    if let found {
                        let id = asset.localIdentifier
                        cache.scanned.insert(id)
                        if found.isAnimal { cache.animals.insert(id) }
                        if !found.labels.isEmpty { cache.labels[id] = found.labels }
                    }
                    if (done + 1) % batchSize == 0 {
                        cache.save()
                        continuation.yield(update(done: done + 1))
                    }
                }
                cache.save()
                continuation.yield(update(done: total))
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: Looking at one photo

    private static func makeRequest() -> VNClassifyImageRequest {
        let request = VNClassifyImageRequest()
        #if targetEnvironment(simulator)
        // The simulator can't run Vision's classifier on its GPU. (Its CPU results aren't meaningful
        // either, so only a real device finds animals; this just keeps the scan from erroring.)
        if let cpu = MLComputeDevice.allComputeDevices.first(where: { if case .cpu = $0 { true } else { false } }) {
            try? request.setComputeDevice(cpu, for: .main)
        }
        #endif
        return request
    }

    private struct Classification {
        let isAnimal: Bool
        let labels: [String]
    }

    /// What Vision sees, or `nil` if it couldn't look (the photo is then retried next time).
    private static func classify(_ image: CGImage, request: VNClassifyImageRequest) -> Classification? {
        let handler = VNImageRequestHandler(cgImage: image)
        guard (try? handler.perform([request])) != nil, let results = request.results else { return nil }
        let labels = results
            .filter { $0.confidence >= labelThreshold && !ignoredLabels.contains($0.identifier) }
            .prefix(12)
            .map(\.identifier)
        return Classification(
            isAnimal: results.contains { $0.identifier == "animal" && $0.confidence >= threshold },
            labels: Array(labels)
        )
    }

    /// A small version of the photo, fetched synchronously (this already runs off the main thread).
    /// Only what's already on the phone: with iCloud's Optimize Storage, letting this download would
    /// pull every photo in the library down one after another, and the grid and viewer would sit
    /// behind those downloads looking blurry. The small copies kept on the phone are plenty for this.
    private static func thumbnail(of asset: PHAsset) -> CGImage? {
        let options = PHImageRequestOptions()
        options.isSynchronous = true
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = false
        var result: CGImage?
        PHImageManager.default().requestImage(
            for: asset,
            targetSize: CGSize(width: imageSide, height: imageSide),
            contentMode: .aspectFit,
            options: options
        ) { image, _ in
            result = image.flatMap(plainBitmap)
        }
        return result
    }

    /// Photos hands back images that may be GPU-backed or in wide-gamut formats Vision can read as
    /// blank. Drawing into an ordinary 8-bit sRGB bitmap gives it real pixels every time.
    private static func plainBitmap(_ image: UIImage) -> CGImage? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.preferredRange = .standard
        format.opaque = true
        return UIGraphicsImageRenderer(size: image.size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: image.size))
        }.cgImage
    }

    // MARK: Saved results

    private struct Cache: Codable {
        var scanned: Set<String> = []
        var animals: Set<String> = []
        /// Photo → what's in it.
        var labels: [String: [String]] = [:]
        var drones: Set<String> = []
        /// Photos and videos whose file names have been checked for drones.
        var fileChecked: Set<String> = []

        init() {}

        // Saved scans from before drone checking have no drone fields: start those empty.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            scanned = try c.decodeIfPresent(Set<String>.self, forKey: .scanned) ?? []
            animals = try c.decodeIfPresent(Set<String>.self, forKey: .animals) ?? []
            labels = try c.decodeIfPresent([String: [String]].self, forKey: .labels) ?? [:]
            drones = try c.decodeIfPresent(Set<String>.self, forKey: .drones) ?? []
            fileChecked = try c.decodeIfPresent(Set<String>.self, forKey: .fileChecked) ?? []
        }

        /// The other way round: label → photos.
        var subjects: [String: [String]] {
            var result: [String: [String]] = [:]
            for (id, names) in labels {
                for name in names { result[name, default: []].append(id) }
            }
            return result
        }

        // A new name, so photos scanned before labels were kept get looked at again.
        private static var url: URL {
            URL.applicationSupportDirectory.appending(path: "PhotoScan.json")
        }

        static func load() -> Cache {
            guard let data = try? Data(contentsOf: url),
                  let cache = try? JSONDecoder().decode(Cache.self, from: data) else { return Cache() }
            return cache
        }

        func save() {
            try? FileManager.default.createDirectory(at: Self.url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let data = try? JSONEncoder().encode(self) {
                try? data.write(to: Self.url, options: .atomic)
            }
        }
    }
}
