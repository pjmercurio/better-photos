#if DEBUG
import CoreLocation
import SwiftUI

/// Made-up data for Xcode previews, so views can be seen and adjusted in the canvas without a
/// photo library. Previews never get access to Photos, so tiles and cells that show a real photo
/// show their placeholders instead, and collection counts read 0.
enum PreviewSamples {
    static let collections: [PhotoCollection] = [
        PhotoCollection(id: "favorites", kind: .favorites, title: "Favorites", assets: .empty, keyAsset: nil),
        PhotoCollection(
            id: "map", kind: .map, title: "Map", assets: .empty, keyAsset: nil,
            locations: places.map(\.coordinate)
        ),
        PhotoCollection(id: "videos", kind: .videos, title: "Videos", assets: .empty, keyAsset: nil),
        SmartCollection.animals.collection(assets: .empty, status: "learning 42%"),
        SmartCollection.sunsets.collection(assets: .empty),
        SmartCollection.nightSky.collection(assets: .empty),
        PhotoCollection(id: "album-beach", kind: .album, title: "Beach Weekend", assets: .empty, keyAsset: nil),
        PhotoCollection(id: "album-camping", kind: .album, title: "Camping", assets: .empty, keyAsset: nil),
    ]

    static let trips: [PhotoCollection] = [
        trip("Iceland", "Aug 2012"),
        trip("Lisbon", "Jun 2024"),
        trip("California", "Dec 2023 – Jan 2024"),
        trip("Japan", "Apr 2019"),
    ]

    static let album = collections[7]

    static let sharedAlbums: [PhotoCollection] = ["Family", "Wedding Photos", "Ski Trip 2025", "Grandma's Garden"].map {
        PhotoCollection(id: "shared-\($0)", kind: .album, title: $0, assets: .empty, keyAsset: nil)
    }

    /// A photo from a recent iPhone, for the info cards and gauges.
    static let details = PhotoDetails(
        assetID: nil,
        filename: "IMG_4821.HEIC",
        fileSize: 2_412_000,
        format: "HEIF",
        camera: "iPhone 16 Pro",
        lens: "Main Camera — 24 mm ƒ1.78",
        make: "Apple",
        model: "iPhone 16 Pro",
        lensMake: "Apple",
        lensSpecification: [2.22, 6.765, 1.78, 2.8],
        software: "18.2",
        pixelWidth: 4032,
        pixelHeight: 3024,
        actualFocalLength: 6.765,
        focalLength35: 24,
        iso: 64,
        focalLength: 24,
        exposureBias: 0.3,
        aperture: 1.78,
        shutterSpeed: 1.0 / 120
    )

    /// An afternoon in August, for the date pill.
    static let date = Calendar.current.date(from: DateComponents(year: 2012, month: 8, day: 8, hour: 15, minute: 42))!

    private static let places = [
        CLLocation(latitude: 37.77, longitude: -122.42),
        CLLocation(latitude: 40.71, longitude: -74.01),
        CLLocation(latitude: 64.15, longitude: -21.94),
        CLLocation(latitude: 51.51, longitude: -0.13),
        CLLocation(latitude: 48.86, longitude: 2.35),
        CLLocation(latitude: 41.90, longitude: 12.50),
    ]

    private static func trip(_ place: String, _ dates: String) -> PhotoCollection {
        PhotoCollection(
            id: "trip-\(place)", kind: .trip, title: "\(place) · \(dates)",
            assets: .empty, keyAsset: nil, shortTitle: place
        )
    }
}

/// The page background and safe areas of an iPhone 17 Pro, for previewing whole pages.
extension EdgeInsets {
    static let previewPhone = EdgeInsets(top: 62, leading: 0, bottom: 34, trailing: 0)
}
#endif
