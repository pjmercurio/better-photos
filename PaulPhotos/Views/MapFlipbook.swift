import CoreLocation
import MapKit
import SwiftUI
import UIKit

/// One country in the Map tile's flipbook: a map framed around everywhere you took photos there,
/// and a pin for each spot, in the order you first took photos at them.
nonisolated struct MapCountry: Hashable, Sendable {
    /// A spot on the frame, from 0 to 1 across and down, and how many photos were taken there.
    struct Pin: Hashable, Sendable {
        let x: Double
        let y: Double
        let count: Int
    }

    let name: String
    /// The part of the map shown, in MapKit map points (a flat Web Mercator plane), shaped like the tile.
    let mapX: Double
    let mapY: Double
    let mapWidth: Double
    let mapHeight: Double
    /// Position in the Map collection of the newest photo taken there.
    let latest: Int
    let pins: [Pin]

    var mapRect: MKMapRect { MKMapRect(x: mapX, y: mapY, width: mapWidth, height: mapHeight) }
    var center: CLLocationCoordinate2D { MKMapPoint(x: mapRect.midX, y: mapRect.midY).coordinate }

    /// One step of the flipbook: a country with its `shown`th pin popped up (counting from 1).
    struct Step: Hashable, Sendable {
        let country: Int
        let shown: Int
    }

    /// About 1 km: photos closer than that share a spot.
    private static let spotDegrees = 0.01
    /// Countries are looked up per patch this size (about 35 miles), not per photo.
    private static let cellDegrees = 0.5
    /// Pins closer than this on the tile, in points, become one pin with their counts added up.
    private static let pinSpacing = 18.0
    /// A country with photos in only one place still shows about this much map, so there's context.
    private static let minimumWidthMeters = 250_000.0
    /// Room around the pins, in points: the tile's name band covers the bottom. (A count that
    /// wouldn't fit to the right of its pin goes on its left.)
    private static let margins = UIEdgeInsets(top: 18, left: 18, bottom: 42, right: 18)

    static func cellKey(_ location: CLLocationCoordinate2D) -> String {
        "\(Int(floor(location.latitude / cellDegrees))),\(Int(floor(location.longitude / cellDegrees)))"
    }

    /// The patches to look up a country for, busiest first, each with the middle of its photos.
    static func cells(from locations: [CLLocationCoordinate2D]) -> [(key: String, center: CLLocationCoordinate2D)] {
        struct Tally { var lat = 0.0, lon = 0.0, count = 0 }
        var tallies: [String: Tally] = [:]
        for location in locations {
            let key = cellKey(location)
            var tally = tallies[key, default: Tally()]
            tally.lat += location.latitude
            tally.lon += location.longitude
            tally.count += 1
            tallies[key] = tally
        }
        return tallies.sorted { $0.value.count > $1.value.count }.map { key, tally in
            (key, CLLocationCoordinate2D(latitude: tally.lat / Double(tally.count), longitude: tally.lon / Double(tally.count)))
        }
    }

    /// The countries you took photos in, ordered by when you were last there, so swiping left to
    /// right ends at the newest. Photos whose country isn't known yet are left out for now.
    static func countries(from locations: [CLLocationCoordinate2D], names: [String: String], size: CGSize) -> [MapCountry] {
        guard size.width > 10, size.height > 10 else { return [] }
        struct Spot { var lat = 0.0, lon = 0.0, count = 0, first = Int.max, last = 0, country = "" }
        var spots: [String: Spot] = [:]
        for (index, location) in locations.enumerated() {
            let key = "\(Int(floor(location.latitude / spotDegrees))),\(Int(floor(location.longitude / spotDegrees)))"
            var spot = spots[key, default: Spot()]
            if spot.count == 0 {
                guard let name = names[cellKey(location)], !name.isEmpty else { continue }
                spot.country = name
            }
            spot.lat += location.latitude
            spot.lon += location.longitude
            spot.count += 1
            spot.first = min(spot.first, index)
            spot.last = max(spot.last, index)
            spots[key] = spot
        }

        let byCountry = Dictionary(grouping: spots.values, by: \.country)
        let content = CGRect(origin: .zero, size: size).inset(by: margins)
        return byCountry.map { name, spots in
            let points = spots.map {
                (point: MKMapPoint(CLLocationCoordinate2D(latitude: $0.lat / Double($0.count), longitude: $0.lon / Double($0.count))), spot: $0)
            }
            let minX = points.map(\.point.x).min()!, maxX = points.map(\.point.x).max()!
            let minY = points.map(\.point.y).min()!, maxY = points.map(\.point.y).max()!
            let middle = MKMapPoint(x: (minX + maxX) / 2, y: (minY + maxY) / 2)
            // Map points per screen point: enough to fit every spot inside the margins, and never
            // closer in than the minimum width.
            let scale = max(
                (maxX - minX) / content.width,
                (maxY - minY) / content.height,
                MKMapPointsPerMeterAtLatitude(middle.coordinate.latitude) * minimumWidthMeters / size.width
            )
            let rect = MKMapRect(
                x: middle.x - content.midX * scale, y: middle.y - content.midY * scale,
                width: size.width * scale, height: size.height * scale
            )

            // Busiest spots claim their place first; nearby ones join them.
            struct Merged { var x: Double, y: Double, count: Int, first: Int }
            var merged: [Merged] = []
            for (point, spot) in points.sorted(by: { $0.spot.count > $1.spot.count }) {
                let x = (point.x - rect.minX) / scale, y = (point.y - rect.minY) / scale
                if let near = merged.firstIndex(where: { hypot($0.x - x, $0.y - y) < pinSpacing }) {
                    merged[near].count += spot.count
                    merged[near].first = min(merged[near].first, spot.first)
                } else {
                    merged.append(Merged(x: x, y: y, count: spot.count, first: spot.first))
                }
            }
            let pins = merged.sorted { $0.first < $1.first }.map {
                Pin(x: $0.x / size.width, y: $0.y / size.height, count: $0.count)
            }
            return MapCountry(
                name: name, mapX: rect.minX, mapY: rect.minY, mapWidth: rect.width, mapHeight: rect.height,
                latest: spots.map(\.last).max() ?? 0, pins: pins
            )
        }
        .sorted { $0.latest < $1.latest }
    }

    /// Every step through every country: one more pin each time. Very long lists are thinned out
    /// evenly, always keeping each country's full set.
    static func steps(for countries: [MapCountry], limit: Int) -> [Step] {
        let all = countries.indices.flatMap { c in (1...max(countries[c].pins.count, 1)).map { Step(country: c, shown: $0) } }
        guard all.count > limit else { return all }
        let ends = Set(all.indices.filter { all[$0].shown == max(countries[all[$0].country].pins.count, 1) })
        let others = all.indices.filter { !ends.contains($0) }
        let room = max(limit - ends.count, 0)
        let kept = Set((0..<min(room, others.count)).map { others[$0 * others.count / max(room, 1)] }).union(ends)
        return all.indices.filter(kept.contains).map { all[$0] }
    }
}

/// Which country each patch of the map is in, looked up a little at a time (Apple limits how fast
/// places can be looked up) and remembered between launches.
@Observable
final class CountryLookup {
    static let shared = CountryLookup()

    /// Goes up as answers come in, so the flipbook can gather its countries again.
    private(set) var version = 0
    /// Patch to country; empty where there's no country (out at sea).
    @ObservationIgnored private(set) var names: [String: String]
    @ObservationIgnored private var pending: [(key: String, center: CLLocationCoordinate2D)] = []
    @ObservationIgnored private var task: Task<Void, Never>?

    private static let storeKey = "mapCellCountries"

    private init() {
        names = UserDefaults.standard.dictionary(forKey: Self.storeKey) as? [String: String] ?? [:]
        // Hawaii used to be filed under the United States; look those patches up again.
        let before = names.count
        names = names.filter { key, name in !(name == "United States" && Self.mightBeHawaii(key)) }
        if names.count != before { UserDefaults.standard.set(names, forKey: Self.storeKey) }
    }

    /// Hawaii gets its own page, so the mainland fills the United States' map instead of being
    /// shrunk to fit islands 2,500 miles out in the Pacific.
    private static let separateStates: Set<String> = ["HI", "Hawaii"]

    private static func name(for place: CLPlacemark?) -> String {
        if place?.isoCountryCode == "US", let state = place?.administrativeArea, separateStates.contains(state) {
            return "Hawaii"
        }
        return place?.country ?? place?.ocean ?? place?.inlandWater ?? ""
    }

    /// Whether a patch key ("row,column" in half degrees) lies around the Hawaiian islands.
    private static func mightBeHawaii(_ key: String) -> Bool {
        let parts = key.split(separator: ",").compactMap { Double($0) }
        guard parts.count == 2 else { return false }
        let latitude = parts[0] * 0.5, longitude = parts[1] * 0.5
        return (17...24).contains(latitude) && (-162 ... -153).contains(longitude)
    }

    func lookUp(_ cells: [(key: String, center: CLLocationCoordinate2D)]) {
        pending = cells.filter { names[$0.key] == nil }
        guard task == nil, !pending.isEmpty else { return }
        task = Task { await run() }
    }

    private func run() async {
        var unannounced = 0
        var failures = 0
        while !pending.isEmpty {
            let (key, center) = pending.removeFirst()
            guard names[key] == nil else { continue }
            do {
                let place = try await CLGeocoder().reverseGeocodeLocation(
                    CLLocation(latitude: center.latitude, longitude: center.longitude)
                ).first
                names[key] = Self.name(for: place)
                UserDefaults.standard.set(names, forKey: Self.storeKey)
                failures = 0
                unannounced += 1
                // The first answer shows straight away; after that, every few, so frames aren't
                // worked out again for every one.
                if version == 0 || unannounced >= 8 {
                    version += 1
                    unannounced = 0
                }
                try? await Task.sleep(for: .seconds(1.2))
            } catch {
                // Offline, or asking too quickly: wait, and give up for this launch if it keeps failing.
                pending.append((key, center))
                failures += 1
                if failures > 4 { break }
                try? await Task.sleep(for: .seconds(20))
            }
        }
        if unannounced > 0 { version += 1 }
        task = nil
    }
}

/// Renders each country's map once, in the background, and keeps them on disk so the flipbook is
/// ready straight away on later launches. Pins are drawn live on top, so they can pop up one by one.
@Observable
final class MapFlipbookStore {
    static let shared = MapFlipbookStore()

    /// Frames that are rendered and ready to show.
    private(set) var ready: Set<String> = []
    @ObservationIgnored private let memory: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 80
        return cache
    }()
    @ObservationIgnored private var renderTask: Task<Void, Never>?
    @ObservationIgnored private var queued: [String] = []

    private static let folder: URL = {
        // Frames drawn by earlier versions, one per city-sized place.
        for old in ["MapFlipbook", "MapFlipbookPins", "MapFlipbookWide", "MapFlipbook50mi"] {
            try? FileManager.default.removeItem(at: URL.cachesDirectory.appending(path: old, directoryHint: .isDirectory))
        }
        let url = URL.cachesDirectory.appending(path: "MapFlipbookCountries", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    /// Changes whenever the country's framing does (new photos further out) or the tile's size.
    static func frameKey(_ country: MapCountry, size: CGSize) -> String {
        let rect = country.mapRect
        let text = "\(country.name)|\(Int(rect.minX)),\(Int(rect.minY)),\(Int(rect.width))|\(Int(size.width))x\(Int(size.height))"
        // FNV-1a: stable between launches, unlike `hashValue`.
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in text.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100000001b3 }
        return String(hash, radix: 16)
    }

    private static func file(for key: String) -> URL { folder.appending(path: key + ".jpg") }

    func image(for key: String) -> UIImage? {
        guard ready.contains(key) else { return nil }
        if let image = memory.object(forKey: key as NSString) { return image }
        guard let image = UIImage(contentsOfFile: Self.file(for: key).path) else { return nil }
        memory.setObject(image, forKey: key as NSString)
        return image
    }

    /// Makes sure every country has a frame at this size, rendering the missing ones one at a time.
    func prepare(_ countries: [MapCountry], size: CGSize) {
        guard size.width > 10, size.height > 10 else { return }
        var missing: [(String, MapCountry)] = []
        for country in countries {
            let key = Self.frameKey(country, size: size)
            if ready.contains(key) { continue }
            if FileManager.default.fileExists(atPath: Self.file(for: key).path) {
                ready.insert(key)
            } else {
                missing.append((key, country))
            }
        }
        let keys = missing.map(\.0)
        guard !missing.isEmpty, keys != queued else { return }
        queued = keys
        renderTask?.cancel()
        renderTask = Task {
            // Newest first: the end of the swipe is where people start.
            for (key, country) in missing.reversed() {
                guard !Task.isCancelled else { return }
                if await Self.render(country, size: size, to: Self.file(for: key)) {
                    ready.insert(key)
                }
            }
            queued = []
        }
    }

    private static func render(_ country: MapCountry, size: CGSize, to file: URL) async -> Bool {
        let options = MKMapSnapshotter.Options()
        options.mapRect = country.mapRect
        options.size = size
        options.pointOfInterestFilter = .excludingAll
        options.traitCollection = UITraitCollection { traits in
            traits.userInterfaceStyle = .dark
            traits.displayScale = 2
        }
        guard let snapshot = try? await MKMapSnapshotter(options: options).start(),
              let data = snapshot.image.jpegData(compressionQuality: 0.85) else { return false }
        return (try? data.write(to: file, options: .atomic)) != nil
    }
}

/// One page of the flipbook: a country's map with all its pins, one of them popped up with its count.
/// Until that country's map is rendered, the world map stands in, turned to it.
struct MapFlipbookFrame: View {
    let country: MapCountry
    let shown: Int
    let collection: PhotoCollection
    let size: CGSize

    private var store: MapFlipbookStore { .shared }

    var body: some View {
        if let snapshot = store.image(for: MapFlipbookStore.frameKey(country, size: size)) {
            Image(uiImage: snapshot)
                .resizable()
                .scaledToFill()
                .overlay {
                    GeometryReader { proxy in
                        // Every pin is there from the start; the one being shown pops up with its
                        // number, and the one before drops back down.
                        ForEach(Array(country.pins.enumerated()), id: \.offset) { index, pin in
                            let x = pin.x * proxy.size.width
                            MapPinBadge(
                                count: pin.count, isCurrent: index == shown - 1,
                                // Near the right edge the number goes on the pin's left instead.
                                leftward: x + MapPinBadge.reach(pin.count) > proxy.size.width - 4
                            )
                            .position(x: x, y: pin.y * proxy.size.height)
                            // The pin being shown sits above its neighbours, number and all.
                            .zIndex(index == shown - 1 ? 1 : 0)
                        }
                    }
                    .animation(.spring(duration: 0.3, bounce: 0.5), value: shown)
                }
                .overlay(alignment: .topLeading) {
                    Text(country.name)
                        .font(.avenirCondensed(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.black.opacity(0.45), in: .capsule)
                        .padding(6)
                }
                .id(country.name)
        } else {
            MapCover(collection: collection, highlight: country.center)
        }
    }
}

/// A red pin. The one being shown is a size up, with the number of photos taken there beside it; the
/// rest drop back down without their numbers. Laid out around the pin, so positioning it puts the
/// pin itself on the spot.
private struct MapPinBadge: View {
    let count: Int
    let isCurrent: Bool
    /// The number on the pin's left, for pins near the right edge.
    var leftward = false

    /// How far the number reaches past the middle of its pin, roughly: the gap, then the capsule.
    static func reach(_ count: Int) -> CGFloat {
        let digits = CGFloat(count.formatted().count)
        return 10 + max(18, digits * 6.5 + 10)
    }

    var body: some View {
        Circle()
            .fill(Color(red: 1, green: 0.23, blue: 0.19))
            .padding(2)
            .background(Circle().fill(.white))
            .frame(width: 12, height: 12)
            .shadow(color: .black.opacity(0.6), radius: 1.5, y: 1)
            .scaleEffect(isCurrent ? 1.35 : 0.85)
            .overlay(alignment: leftward ? .trailing : .leading) {
                if isCurrent {
                    Text(count.formatted())
                        .font(.system(size: 11, weight: .bold).monospacedDigit())
                        .foregroundStyle(.black)
                        .padding(.horizontal, 5)
                        .frame(minWidth: 18, minHeight: 18)
                        .background(.white, in: .capsule)
                        .shadow(color: .black.opacity(0.5), radius: 1.5, y: 1)
                        .fixedSize()
                        .offset(x: leftward ? -16 : 16)
                        .transition(.scale(scale: 0.3, anchor: leftward ? .trailing : .leading).combined(with: .opacity))
                }
            }
    }
}
