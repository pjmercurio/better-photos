import CoreLocation
import Photos
import SwiftUI

/// Owns access to the user's photo library: permission, the full asset list, and the user's albums.
@Observable
final class PhotoLibrary {
    enum Access { case unknown, granted, denied }

    private(set) var access: Access = .unknown
    /// Every asset in the library, oldest first. `nil` until the first load finishes.
    private(set) var allAssets: AssetList?
    /// Favorites, Map, Videos, the smart collections that are switched on, then the user's albums in
    /// the order the Photos app lists them (folders flattened).
    private(set) var collections: [PhotoCollection] = []
    /// Which smart collections show on the Collections page. Remembered between launches.
    private(set) var enabledSmart: Set<SmartCollection> = PhotoLibrary.loadEnabledSmart()
    private var snapshot: LibrarySnapshot?
    /// Smart collections filled in by the scan (Vision's labels, drone files).
    private var scannedSmart: [SmartCollection: PhotoCollection] = [:]

    private var observer: LibraryObserver?
    private var reloadTask: Task<Void, Never>?

    /// The finished Map collection. Kept across reloads: it carries its own fetch result, so it stays
    /// valid even when the library has moved on, and is simply replaced when a newer scan finishes.
    private var map: PhotoCollection = .emptyMap
    /// Trips worked out from Map's photos: newest first.
    private(set) var trips: [PhotoCollection] = []
    /// Set until the first trips are worked out, so the page can say it's still looking.
    private(set) var isFindingTrips = true
    /// iCloud Shared Albums, in the order Photos lists them. `nil` until the first load finishes.
    private(set) var sharedAlbums: [PhotoCollection]?
    private var isScanningMap = false
    private var mapNeedsRescan = false

    /// Photos Vision recognises animals in. Filled in by a background scan whose results are saved,
    /// so only photos added since the last launch need looking at.
    private var animals: PhotoCollection = SmartCollection.animals.collection(assets: .empty)
    private var isScanningAnimals = false
    /// What's in the photos, for search: each label Vision used and the photos it used it for.
    private(set) var subjects: [String: [String]] = [:]
    /// Set while photos are still being looked at.
    private(set) var subjectsStatus: String?
    private var animalsNeedRescan = false

    func start() async {
        guard access == .unknown else { return }
        var status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if status == .notDetermined {
            status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        }
        switch status {
        case .authorized, .limited:
            access = .granted
            let observer = LibraryObserver { [weak self] in
                Task { @MainActor in self?.scheduleReload() }
            }
            PHPhotoLibrary.shared().register(observer)
            self.observer = observer
            #if DEBUG
            await DebugSeed.seedAlbumsIfRequested()
            #endif
            await reload()
        default:
            access = .denied
        }
    }

    private func reload() async {
        let snapshot = await Task.detached(priority: .userInitiated) {
            LibrarySnapshot.load()
        }.value
        allAssets = snapshot.allAssets
        self.snapshot = snapshot
        sharedAlbums = snapshot.sharedAlbums
        rebuildCollections()
        scanMap()
        scanAnimals()
    }

    /// Reading every photo's location is slow on a big library, and iCloud can report changes every
    /// few seconds while it syncs. So only one scan runs at a time, and if the library changed while it
    /// ran, one more scan follows. Every finished scan is shown, so Map always fills in.
    private func scanMap() {
        guard let all = allAssets else { return }
        guard !isScanningMap else {
            mapNeedsRescan = true
            return
        }
        isScanningMap = true
        Task {
            let scanned = await Task.detached(priority: .utility) {
                LibrarySnapshot.loadMap(from: all)
            }.value
            map = scanned
            rebuildCollections()
            await findTrips(in: scanned, all: all)
            isScanningMap = false
            if mapNeedsRescan {
                mapNeedsRescan = false
                scanMap()
            }
        }
    }

    private func scanAnimals() {
        guard let all = allAssets else { return }
        guard !isScanningAnimals else {
            animalsNeedRescan = true
            return
        }
        isScanningAnimals = true
        Task {
            let stream = AnimalScanner.scan(all)
            for await update in stream {
                animals = update.animals
                scannedSmart = SmartCollection.fromScan(subjects: update.subjects, drones: update.drones)
                subjects = update.subjects
                subjectsStatus = update.status
                rebuildCollections()
            }
            isScanningAnimals = false
            if animalsNeedRescan {
                animalsNeedRescan = false
                scanAnimals()
            }
        }
    }

    /// Groups Map's photos into trips, shows them straight away (dated), then names each one after
    /// where it was as the place lookups come back.
    private func findTrips(in map: PhotoCollection, all: AssetList) async {
        let result = await Task.detached(priority: .utility) {
            TripFinder.find(in: map)
        }.value
        let found = result.trips
        func collection(_ trip: TripFinder.Trip, place: String?) -> PhotoCollection {
            let dates = TripNamer.dates(of: trip)
            let assets = all.subset(trip.positions)
            return PhotoCollection(
                id: "trip-\(Int(trip.start.timeIntervalSince1970))",
                kind: .trip,
                title: place.map { "\($0) · \(dates)" } ?? dates,
                assets: assets,
                keyAsset: assets.isEmpty ? nil : assets[assets.count / 2],
                shortTitle: place
            )
        }
        trips = found.map { collection($0, place: TripNamer.shared.cachedName(for: $0)) }
        isFindingTrips = false
        guard found.contains(where: { TripNamer.shared.cachedName(for: $0) == nil }) else { return }
        let homeCountry: String? = if let home = result.home { await TripNamer.shared.homeCountry(home) } else { nil }
        for (index, trip) in found.enumerated() where TripNamer.shared.cachedName(for: trip) == nil {
            guard let place = await TripNamer.shared.name(for: trip, homeCountry: homeCountry) else { continue }
            // The library may have moved on while looking it up.
            guard index < trips.count, trips[index].id == "trip-\(Int(trip.start.timeIntervalSince1970))" else { return }
            trips[index] = collection(trip, place: place)
        }
    }

    func setSmart(_ smart: SmartCollection, enabled: Bool) {
        if enabled { enabledSmart.insert(smart) } else { enabledSmart.remove(smart) }
        UserDefaults.standard.set(enabledSmart.map(\.rawValue), forKey: Self.enabledSmartKey)
        rebuildCollections()
    }

    private func rebuildCollections() {
        guard let snapshot else { return }
        let smart = SmartCollection.allCases.filter(enabledSmart.contains).compactMap { kind -> PhotoCollection? in
            switch kind.source {
            case .animalScan: animals
            case .photosAlbum: snapshot.smart[kind]
            case .labels, .droneFiles: scannedSmart[kind]
            }
        }
        collections = [snapshot.favorites, map, snapshot.videos] + smart + snapshot.albums
    }

    private static let enabledSmartKey = "enabledSmartCollections"

    private static func loadEnabledSmart() -> Set<SmartCollection> {
        guard let saved = UserDefaults.standard.stringArray(forKey: enabledSmartKey) else {
            return SmartCollection.onByDefault
        }
        return Set(saved.compactMap(SmartCollection.init(rawValue:)))
    }

    /// Library changes can arrive in bursts (iCloud sync, imports), so wait for things to settle before rebuilding.
    private func scheduleReload() {
        reloadTask?.cancel()
        reloadTask = Task {
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            await reload()
        }
    }
}

/// The result of reading the library once, built off the main thread.
nonisolated struct LibrarySnapshot: Sendable {
    let allAssets: AssetList
    let favorites: PhotoCollection
    let videos: PhotoCollection
    let albums: [PhotoCollection]
    let sharedAlbums: [PhotoCollection]
    /// Smart collections that are really Photos' own albums (Portraits, Selfies, Screenshots).
    let smart: [SmartCollection: PhotoCollection]

    static func load() -> LibrarySnapshot {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        options.predicate = NSPredicate(
            format: "mediaType == %d OR mediaType == %d",
            PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue
        )
        let all = PHAsset.fetchAssets(with: options)

        let favoritesAlbum = PHAssetCollection.fetchAssetCollections(
            with: .smartAlbum, subtype: .smartAlbumFavorites, options: nil
        ).firstObject
        let favoriteAssets = favoritesAlbum.map { PHAsset.fetchAssets(in: $0, options: options) }
        let favorites = PhotoCollection(
            id: "favorites",
            kind: .favorites,
            title: favoritesAlbum?.localizedTitle ?? "Favorites",
            assets: AssetList(fetchResult: favoriteAssets),
            keyAsset: favoriteAssets?.lastObject
        )

        // Every video in the library, oldest first like the main grid.
        let videoOptions = PHFetchOptions()
        videoOptions.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        videoOptions.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.video.rawValue)
        let videoAssets = PHAsset.fetchAssets(with: videoOptions)
        let videos = PhotoCollection(
            id: "videos",
            kind: .videos,
            title: "Videos",
            assets: AssetList(fetchResult: videoAssets),
            keyAsset: videoAssets.lastObject
        )

        var albums: [PhotoCollection] = []
        collectAlbums(in: PHCollectionList.fetchTopLevelUserCollections(with: nil), into: &albums)

        let shared = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumCloudShared, options: nil)
        var sharedAlbums: [PhotoCollection] = []
        shared.enumerateObjects { album, _, _ in
            if let collection = collection(for: album) { sharedAlbums.append(collection) }
        }

        return LibrarySnapshot(
            allAssets: AssetList(fetchResult: all), favorites: favorites, videos: videos, albums: albums,
            sharedAlbums: sharedAlbums,
            smart: SmartCollection.loadPhotosAlbums()
        )
    }

    /// Every photo with a location, in library order.
    static func loadMap(from all: AssetList) -> PhotoCollection {
        var positions: [Int] = []
        var locations: [CLLocationCoordinate2D] = []
        for index in all.indices {
            autoreleasepool {
                if let location = all[index].location {
                    positions.append(index)
                    locations.append(location.coordinate)
                }
            }
        }
        let assets = all.subset(positions)
        return PhotoCollection(
            id: "map", kind: .map, title: "Map",
            assets: assets, keyAsset: assets.last, locations: locations
        )
    }

    /// An album as a collection, in its own order (which the user may have arranged by hand).
    private static func collection(for album: PHAssetCollection) -> PhotoCollection? {
        let assets = PHAsset.fetchAssets(in: album, options: nil)
        let keyAsset = PHAsset.fetchKeyAssets(in: album, options: nil)?.firstObject
        return PhotoCollection(
            id: album.localIdentifier,
            kind: .album,
            title: album.localizedTitle ?? "Untitled",
            assets: AssetList(fetchResult: assets),
            keyAsset: keyAsset ?? assets.lastObject
        )
    }

    /// Walks albums and folders depth-first, so albums inside folders appear where the folder sits in Photos.
    private static func collectAlbums(in list: PHFetchResult<PHCollection>, into result: inout [PhotoCollection]) {
        for index in 0..<list.count {
            switch list.object(at: index) {
            case let album as PHAssetCollection:
                if let collection = collection(for: album) { result.append(collection) }
            case let folder as PHCollectionList:
                collectAlbums(in: PHCollection.fetchCollections(in: folder, options: nil), into: &result)
            default:
                break
            }
        }
    }
}

#if DEBUG
extension PhotoLibrary {
    /// For Xcode previews: a library that looks loaded, with sample collections and trips. It never
    /// asks for access to Photos, so views that show real photos show their placeholders.
    static func preview(
        collections: [PhotoCollection] = PreviewSamples.collections,
        trips: [PhotoCollection] = PreviewSamples.trips,
        sharedAlbums: [PhotoCollection] = PreviewSamples.sharedAlbums
    ) -> PhotoLibrary {
        let library = PhotoLibrary()
        library.access = .granted
        library.allAssets = .empty
        library.collections = collections
        library.trips = trips
        library.isFindingTrips = false
        library.sharedAlbums = sharedAlbums
        return library
    }
}
#endif

/// Something shown as a tile on the Collections screen.
nonisolated struct PhotoCollection: Hashable, Identifiable, @unchecked Sendable {
    enum Kind: Sendable { case favorites, map, animals, videos, smart, album, selection, trip }

    let id: String
    let kind: Kind
    let title: String
    let assets: AssetList
    /// The photo shown on the collection's cover.
    let keyAsset: PHAsset?
    /// For Map: where each asset was taken, matching `assets` position for position.
    var locations: [CLLocationCoordinate2D] = []
    /// Extra text after the count, such as how far the Animals scan has got.
    var status: String? = nil
    /// The icon beside a smart collection's name.
    var symbol: String? = nil
    /// A shorter name for tight spaces such as the title pill: just the place, for a trip.
    var shortTitle: String? = nil

    static let emptyMap = PhotoCollection(id: "map", kind: .map, title: "Map", assets: .empty, keyAsset: nil)

    /// Same collection *and* same contents. SwiftUI uses this to decide whether a tile needs redrawing,
    /// so comparing ids alone would hide updates such as Map filling in or an album gaining photos.
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.id == rhs.id
            && lhs.title == rhs.title
            && lhs.assets.fetchResult === rhs.assets.fetchResult
            && lhs.assets.count == rhs.assets.count
            && lhs.keyAsset?.localIdentifier == rhs.keyAsset?.localIdentifier
            && lhs.status == rhs.status
    }

    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// A lightweight view over a `PHFetchResult` (or some positions in one), so 50,000-photo
/// libraries never get copied into arrays.
nonisolated struct AssetList: RandomAccessCollection, @unchecked Sendable {
    let fetchResult: PHFetchResult<PHAsset>?
    /// Which positions of `fetchResult` this list covers; `nil` means all of them.
    var positions: [Int]? = nil

    static let empty = AssetList(fetchResult: nil)

    var startIndex: Int { 0 }
    var endIndex: Int { positions?.count ?? fetchResult?.count ?? 0 }

    subscript(position: Int) -> PHAsset {
        fetchResult!.object(at: positions?[position] ?? position)
    }

    /// The items at the given positions of this list.
    func subset(_ indices: [Int]) -> AssetList {
        AssetList(fetchResult: fetchResult, positions: indices.map { positions?[$0] ?? $0 })
    }
}

nonisolated final class LibraryObserver: NSObject, PHPhotoLibraryChangeObserver, @unchecked Sendable {
    private let onChange: @Sendable () -> Void

    init(onChange: @escaping @Sendable () -> Void) {
        self.onChange = onChange
    }

    func photoLibraryDidChange(_ changeInstance: PHChange) {
        onChange()
    }
}
