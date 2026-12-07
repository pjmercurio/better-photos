import Foundation
import Photos

/// Collections the app fills in by itself, which you can switch on and off from the eye on the
/// Collections page. Most come from what Vision sees in each photo (on the device); a few come
/// straight from Photos, and drone shots from the DJI name drones give their files.
nonisolated enum SmartCollection: String, CaseIterable, Identifiable, Sendable {
    case animals, sunsets, nature, beaches, underwater, portraits, selfies, drones
    case weddings, food, snow, nightSky, fireworks, cities, screenshots

    var id: String { rawValue }

    enum Source {
        /// Vision's own animal check (the Animals collection the scan has always made).
        case animalScan
        /// Any photo Vision gave one of these labels.
        case labels(Set<String>)
        /// One of the albums Photos keeps itself.
        case photosAlbum(PHAssetCollectionSubtype)
        /// Files named the way DJI drones name them.
        case droneFiles
    }

    var title: String {
        switch self {
        case .animals: "Animals"
        case .sunsets: "Sunsets"
        case .nature: "Nature"
        case .beaches: "Beaches"
        case .underwater: "Underwater"
        case .portraits: "Portraits"
        case .selfies: "Selfies"
        case .drones: "Drone Shots"
        case .weddings: "Weddings"
        case .food: "Food"
        case .snow: "Snow"
        case .nightSky: "Night Sky"
        case .fireworks: "Fireworks"
        case .cities: "Cityscapes"
        case .screenshots: "Screenshots"
        }
    }

    var symbol: String {
        switch self {
        case .animals: "pawprint.fill"
        case .sunsets: "sunset.fill"
        case .nature: "leaf.fill"
        case .beaches: "beach.umbrella.fill"
        case .underwater: "fish.fill"
        case .portraits: "person.crop.square.fill"
        case .selfies: "person.crop.circle.fill"
        case .drones: "airplane"
        case .weddings: "heart.circle.fill"
        case .food: "fork.knife"
        case .snow: "snowflake"
        case .nightSky: "moon.stars.fill"
        case .fireworks: "sparkles"
        case .cities: "building.2.fill"
        case .screenshots: "camera.viewfinder"
        }
    }

    var source: Source {
        switch self {
        case .animals: .animalScan
        case .sunsets: .labels(["sunset_sunrise"])
        case .nature: .labels([
            "forest", "mountain", "waterfall", "lake", "river", "canyon", "cliff", "glacier", "desert",
            "jungle", "hiking", "trail", "wetland", "volcano", "creek", "sand_dune", "geyser",
        ])
        case .beaches: .labels(["beach", "shore", "sunbathing", "surfing", "sandcastle"])
        case .underwater: .labels(["underwater", "scuba", "snorkeling", "coral_reef", "diving"])
        case .portraits: .photosAlbum(.smartAlbumDepthEffect)
        case .selfies: .photosAlbum(.smartAlbumSelfPortraits)
        case .drones: .droneFiles
        case .weddings: .labels(["wedding", "bride", "groom", "wedding_dress", "wedding_cake", "bridesmaid"])
        case .food: .labels(["food", "dessert", "baked_goods", "salad", "pizza", "sushi", "pasta", "cake", "seafood"])
        case .snow: .labels(["snow", "skiing", "snowboarding", "snowman", "winter_sport", "blizzard"])
        case .nightSky: .labels(["night_sky", "aurora", "moon"])
        case .fireworks: .labels(["fireworks", "sparkler", "pyrotechnics"])
        case .cities: .labels(["cityscape", "skyscraper"])
        case .screenshots: .photosAlbum(.smartAlbumScreenshots)
        }
    }

    /// Screenshots are off until you ask for them; everything else starts on.
    static let onByDefault: Set<SmartCollection> = Set(allCases).subtracting([.screenshots])

    /// A collection of the given photos, oldest first like the rest of the app.
    func collection(ids: Set<String>, status: String? = nil) -> PhotoCollection {
        let assets: AssetList
        if ids.isEmpty {
            assets = .empty
        } else {
            let options = PHFetchOptions()
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
            assets = AssetList(fetchResult: PHAsset.fetchAssets(withLocalIdentifiers: Array(ids), options: options))
        }
        return collection(assets: assets, status: status)
    }

    func collection(assets: AssetList, status: String? = nil) -> PhotoCollection {
        PhotoCollection(
            id: rawValue, kind: self == .animals ? .animals : .smart, title: title,
            assets: assets, keyAsset: assets.last, status: status, symbol: symbol
        )
    }

    /// Builds the ones that come from Photos' own albums (call off the main thread).
    static func loadPhotosAlbums() -> [SmartCollection: PhotoCollection] {
        var result: [SmartCollection: PhotoCollection] = [:]
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        for smart in allCases {
            guard case .photosAlbum(let subtype) = smart.source else { continue }
            let album = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: subtype, options: nil).firstObject
            let assets = album.map { AssetList(fetchResult: PHAsset.fetchAssets(in: $0, options: options)) } ?? .empty
            result[smart] = smart.collection(assets: assets)
        }
        return result
    }

    /// Builds the ones that come from the scan: Vision's labels and the drone files.
    static func fromScan(subjects: [String: [String]], drones: Set<String>) -> [SmartCollection: PhotoCollection] {
        var result: [SmartCollection: PhotoCollection] = [:]
        for smart in allCases {
            switch smart.source {
            case .labels(let labels):
                var ids = Set<String>()
                for label in labels { ids.formUnion(subjects[label] ?? []) }
                result[smart] = smart.collection(ids: ids)
            case .droneFiles:
                result[smart] = smart.collection(ids: drones)
            case .animalScan, .photosAlbum:
                break
            }
        }
        return result
    }
}
