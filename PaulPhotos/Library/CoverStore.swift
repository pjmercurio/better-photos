import Foundation
import Observation
import Photos

/// Covers picked in the app by holding on a photo while scrubbing a collection tile.
/// Photos doesn't let other apps change an album's own cover, so the choice is kept here,
/// by collection id, and lasts between launches.
@Observable
final class CoverStore {
    static let shared = CoverStore()

    private static let key = "collectionCovers"
    private(set) var assetIDs: [String: String]

    private init() {
        assetIDs = UserDefaults.standard.dictionary(forKey: Self.key) as? [String: String] ?? [:]
    }

    func coverID(for collectionID: String) -> String? {
        assetIDs[collectionID]
    }

    func setCover(_ asset: PHAsset, for collectionID: String) {
        assetIDs[collectionID] = asset.localIdentifier
        UserDefaults.standard.set(assetIDs, forKey: Self.key)
    }
}
