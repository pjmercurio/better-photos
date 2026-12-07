import CoreLocation
import Foundation
import Photos

/// Works out trips from where and when photos were taken: home is the place with photos on the most
/// different days; a trip is a run of photos taken well away from home, with no more than a couple of
/// days between them and no photo from home in the middle. Everything happens on the device.
nonisolated enum TripFinder {
    struct Trip: Sendable {
        /// Positions in the whole library, first to last photo of the trip, so photos without a
        /// location taken during it are included too.
        let positions: [Int]
        let start: Date
        let end: Date
        /// The middle of where most of the trip's photos were taken, for naming it.
        let center: CLLocationCoordinate2D
        /// How far apart the trip's photos are, in metres: a city break or a whole country.
        let spread: CLLocationDistance
        let located: Int
    }

    /// How far from home counts as away.
    private static let awayDistance: CLLocationDistance = 80_000
    /// The longest gap between photos that's still the same trip.
    private static let maxGap: TimeInterval = 2 * 24 * 3600
    /// Fewer located photos than this isn't much of a trip.
    private static let minimumPhotos = 3

    struct Found: Sendable {
        /// Where you live, as far as the photos tell.
        let home: CLLocationCoordinate2D?
        /// Newest first.
        let trips: [Trip]
    }

    static func find(in map: PhotoCollection) -> Found {
        let assets = map.assets
        guard assets.count == map.locations.count, !assets.isEmpty else { return Found(home: nil, trips: []) }
        let libraryPositions = assets.positions ?? Array(assets.indices)

        var dates: [Date?] = []
        dates.reserveCapacity(assets.count)
        for index in assets.indices {
            autoreleasepool { dates.append(assets[index].creationDate) }
        }

        guard let home = homeCenter(locations: map.locations, dates: dates) else { return Found(home: nil, trips: []) }
        let homeLocation = CLLocation(latitude: home.latitude, longitude: home.longitude)

        var trips: [Trip] = []
        var current: [Int] = []  // indices into map.assets
        var lastDate: Date?

        func finish() {
            defer { current = [] }
            guard current.count >= minimumPhotos,
                  let first = current.first, let last = current.last,
                  let start = dates[first], let end = dates[last] else { return }
            let coordinates = current.map { map.locations[$0] }
            let center = busiestCenter(of: coordinates)
            let middle = CLLocation(latitude: center.latitude, longitude: center.longitude)
            let spread = coordinates.map {
                CLLocation(latitude: $0.latitude, longitude: $0.longitude).distance(from: middle)
            }.max() ?? 0
            trips.append(Trip(
                positions: Array(libraryPositions[first]...libraryPositions[last]),
                start: start, end: end, center: center, spread: spread, located: current.count
            ))
        }

        for index in assets.indices {
            let coordinate = map.locations[index]
            let away = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
                .distance(from: homeLocation) > awayDistance
            guard away, let date = dates[index] else {
                if !away { finish(); lastDate = nil }
                continue
            }
            if let lastDate, date.timeIntervalSince(lastDate) > maxGap { finish() }
            current.append(index)
            lastDate = date
        }
        finish()
        return Found(home: home, trips: trips.reversed())
    }

    /// Roughly 50 km squares.
    private struct Cell: Hashable {
        let lat: Int
        let lon: Int
        init(_ c: CLLocationCoordinate2D) {
            lat = Int((c.latitude * 2).rounded(.down))
            lon = Int((c.longitude * 2).rounded(.down))
        }
    }

    /// The square with photos on the most different days: where you live.
    private static func homeCenter(locations: [CLLocationCoordinate2D], dates: [Date?]) -> CLLocationCoordinate2D? {
        var days: [Cell: Set<Int>] = [:]
        let calendar = Calendar.current
        for (index, coordinate) in locations.enumerated() {
            guard let date = dates[index] else { continue }
            let day = calendar.ordinality(of: .day, in: .era, for: date) ?? 0
            days[Cell(coordinate), default: []].insert(day)
        }
        guard let home = days.max(by: { $0.value.count < $1.value.count })?.key else { return nil }
        return mean(of: locations.filter { Cell($0) == home })
    }

    /// The middle of the square most of these photos were taken in.
    private static func busiestCenter(of coordinates: [CLLocationCoordinate2D]) -> CLLocationCoordinate2D {
        var counts: [Cell: Int] = [:]
        for coordinate in coordinates { counts[Cell(coordinate), default: 0] += 1 }
        guard let busiest = counts.max(by: { $0.value < $1.value })?.key else { return coordinates[0] }
        return mean(of: coordinates.filter { Cell($0) == busiest })
    }

    private static func mean(of coordinates: [CLLocationCoordinate2D]) -> CLLocationCoordinate2D {
        let count = Double(max(coordinates.count, 1))
        return CLLocationCoordinate2D(
            latitude: coordinates.reduce(0) { $0 + $1.latitude } / count,
            longitude: coordinates.reduce(0) { $0 + $1.longitude } / count
        )
    }
}

/// Names trips after where they were: the country for a trip abroad; at home, the city for a short
/// hop, the state or region for a road trip, the country for anything bigger. Looked up once per
/// place and remembered between launches.
@MainActor
final class TripNamer {
    static let shared = TripNamer()

    private var names: [String: String]
    private static let storeKey = "tripPlaceNames2"

    private init() {
        names = UserDefaults.standard.dictionary(forKey: Self.storeKey) as? [String: String] ?? [:]
    }

    func cachedName(for trip: TripFinder.Trip) -> String? {
        names[Self.key(for: trip)]
    }

    /// The country home is in, looked up once.
    func homeCountry(_ home: CLLocationCoordinate2D) async -> String? {
        let key = String(format: "home:%.1f,%.1f", home.latitude, home.longitude)
        if let country = names[key] { return country }
        let location = CLLocation(latitude: home.latitude, longitude: home.longitude)
        guard let country = try? await CLGeocoder().reverseGeocodeLocation(location).first?.country else { return nil }
        names[key] = country
        UserDefaults.standard.set(names, forKey: Self.storeKey)
        return country
    }

    /// Looks up the place; `nil` if it couldn't be found (offline, say).
    func name(for trip: TripFinder.Trip, homeCountry: String?) async -> String? {
        let key = Self.key(for: trip)
        if let name = names[key] { return name }
        let location = CLLocation(latitude: trip.center.latitude, longitude: trip.center.longitude)
        guard let place = try? await CLGeocoder().reverseGeocodeLocation(location).first else { return nil }
        let abroad = place.country != nil && homeCountry != nil && place.country != homeCountry
        let name: String? = if abroad {
            place.country
        } else {
            switch trip.spread {
            case ..<60_000: place.locality ?? place.administrativeArea ?? place.country
            case ..<600_000: place.administrativeArea ?? place.country
            default: place.country
            }
        }
        guard let name = name ?? place.ocean ?? place.inlandWater else { return nil }
        names[key] = name
        UserDefaults.standard.set(names, forKey: Self.storeKey)
        return name
    }

    private static func key(for trip: TripFinder.Trip) -> String {
        let size = trip.spread < 60_000 ? "city" : trip.spread < 600_000 ? "region" : "country"
        return String(format: "%.1f,%.1f,%@", trip.center.latitude, trip.center.longitude, size)
    }

    /// "Jun 2024", or "Dec 2023 – Jan 2024" when it runs over the new year.
    static func dates(of trip: TripFinder.Trip) -> String {
        let calendar = Calendar.current
        let month = Date.FormatStyle().month(.abbreviated).year()
        if calendar.isDate(trip.start, equalTo: trip.end, toGranularity: .year) {
            return trip.start.formatted(month)
        }
        return trip.start.formatted(month) + " – " + trip.end.formatted(month)
    }
}
