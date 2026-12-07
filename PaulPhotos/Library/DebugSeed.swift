#if DEBUG
import Photos

/// Simulator helper: launch with `-SeedTestAlbums` to turn the library's photos into a handful of albums
/// (split wherever there's a gap of more than a day). Does nothing if any user album already exists.
nonisolated enum DebugSeed {
    static func seedAlbumsIfRequested() async {
        guard ProcessInfo.processInfo.arguments.contains("-SeedTestAlbums") else { return }
        guard PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: nil).count == 0 else { return }

        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        let all = PHAsset.fetchAssets(with: options)

        var groups: [[PHAsset]] = []
        var last: Date?
        for index in 0..<all.count {
            let asset = all.object(at: index)
            let date = asset.creationDate ?? .distantPast
            if let last, date.timeIntervalSince(last) < 24 * 60 * 60 {
                groups[groups.count - 1].append(asset)
            } else {
                groups.append([asset])
            }
            last = date
        }

        let names = ["Beach Weekend", "Fourth of July", "Camping", "Halloween", "Christmas",
                     "Valentine's Dinner", "Spring Road Trip", "Summer Lake", "Thanksgiving"]
        let named = groups.enumerated().map { (names[$0.offset % names.count], $0.element) }
        let titled = named
        try? await PHPhotoLibrary.shared().performChanges { @Sendable in
            for (title, assets) in titled {
                let request = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: title)
                request.addAssets(assets as NSArray)
            }
        }
    }
}
#endif
