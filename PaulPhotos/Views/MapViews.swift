import MapKit
import Photos
import SwiftUI

/// The Map collection: every geotagged photo as a thumbnail pin. Nearby photos group into one pin
/// with a count; tap a pin to see its photos.
struct MapCollectionView: View {
    let collection: PhotoCollection
    @State private var selection: PhotoCollection?

    var body: some View {
        PhotoMapView(collection: collection) { positions in
            selection = PhotoCollection(
                id: UUID().uuidString,
                kind: .selection,
                title: positions.count == 1 ? "1 Photo" : "\(positions.count) Photos",
                assets: collection.assets.subset(positions),
                keyAsset: nil
            )
        }
        .ignoresSafeArea()
        .overlay {
            if collection.locations.isEmpty {
                ContentUnavailableView("No Places", systemImage: "map", description: Text("Photos with a location show up here."))
            }
        }
        // The map runs under the pill; only the back button floats on it.
        .collectionChrome()
        .navigationDestination(item: $selection) { CollectionDetailView(collection: $0) }
        // Nothing to scroll: the scroll pill rests while the map shows.
        .onAppear { SideScroller.shared.albumAppeared("album-map") }
        .onDisappear { SideScroller.shared.albumDisappeared("album-map") }
    }
}

private struct PhotoMapView: UIViewRepresentable {
    let collection: PhotoCollection
    let onSelect: ([Int]) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onSelect: onSelect) }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.pointOfInterestFilter = .excludingAll
        map.register(PhotoPinView.self, forAnnotationViewWithReuseIdentifier: MKMapViewDefaultAnnotationViewReuseIdentifier)
        map.register(PhotoPinView.self, forAnnotationViewWithReuseIdentifier: MKMapViewDefaultClusterAnnotationViewReuseIdentifier)

        let count = min(collection.assets.count, collection.locations.count)
        let annotations = (0..<count).map { index in
            PhotoAnnotation(index: index, asset: collection.assets[index], coordinate: collection.locations[index])
        }
        map.addAnnotations(annotations)
        // Opens over North America (once the map has its real size; before layout it would fit a
        // zero-sized view). Pinch out or pan for photos elsewhere.
        DispatchQueue.main.async {
            let northAmerica = MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: 42, longitude: -97),
                span: MKCoordinateSpan(latitudeDelta: 50, longitudeDelta: 72)
            )
            map.setRegion(map.regionThatFits(northAmerica), animated: false)
        }
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        context.coordinator.onSelect = onSelect
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var onSelect: ([Int]) -> Void

        init(onSelect: @escaping ([Int]) -> Void) {
            self.onSelect = onSelect
        }

        func mapView(_ mapView: MKMapView, didSelect annotation: any MKAnnotation) {
            mapView.deselectAnnotation(annotation, animated: false)
            if let cluster = annotation as? MKClusterAnnotation {
                onSelect(cluster.memberAnnotations.compactMap { ($0 as? PhotoAnnotation)?.index }.sorted())
            } else if let photo = annotation as? PhotoAnnotation {
                onSelect([photo.index])
            }
        }
    }
}

final class PhotoAnnotation: NSObject, MKAnnotation {
    /// Position in the Map collection's asset list.
    let index: Int
    let asset: PHAsset
    let coordinate: CLLocationCoordinate2D

    init(index: Int, asset: PHAsset, coordinate: CLLocationCoordinate2D) {
        self.index = index
        self.asset = asset
        self.coordinate = coordinate
    }
}

/// A rounded thumbnail with a white border. For a group of photos it shows the newest one and a count.
final class PhotoPinView: MKAnnotationView {
    private static let side: CGFloat = 56

    private let imageView = UIImageView()
    private let badge = UILabel()
    private var loadTask: Task<Void, Never>?

    override var annotation: (any MKAnnotation)? {
        didSet { clusteringIdentifier = annotation is MKClusterAnnotation ? nil : "photos" }
    }

    override init(annotation: (any MKAnnotation)?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        clusteringIdentifier = annotation is MKClusterAnnotation ? nil : "photos"
        collisionMode = .rectangle
        frame = CGRect(x: 0, y: 0, width: Self.side, height: Self.side)

        imageView.frame = bounds
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.backgroundColor = .darkGray
        imageView.layer.cornerRadius = 10
        imageView.layer.cornerCurve = .continuous
        imageView.layer.borderWidth = 2
        imageView.layer.borderColor = UIColor.white.cgColor
        addSubview(imageView)

        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.4
        layer.shadowRadius = 4
        layer.shadowOffset = CGSize(width: 0, height: 2)

        badge.font = .systemFont(ofSize: 12, weight: .bold)
        badge.textColor = .white
        badge.textAlignment = .center
        badge.backgroundColor = .systemBlue
        badge.clipsToBounds = true
        addSubview(badge)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func prepareForReuse() {
        super.prepareForReuse()
        loadTask?.cancel()
        imageView.image = nil
    }

    override func prepareForDisplay() {
        super.prepareForDisplay()

        let asset: PHAsset?
        var count = 1
        if let cluster = annotation as? MKClusterAnnotation {
            let members = cluster.memberAnnotations.compactMap { $0 as? PhotoAnnotation }
            asset = members.max { $0.index < $1.index }?.asset
            count = members.count
        } else {
            asset = (annotation as? PhotoAnnotation)?.asset
        }

        badge.isHidden = count < 2
        badge.text = count.formatted()
        badge.sizeToFit()
        let badgeWidth = max(20, badge.bounds.width + 10)
        badge.frame = CGRect(x: Self.side - badgeWidth + 6, y: -6, width: badgeWidth, height: 20)
        badge.layer.cornerRadius = 10

        loadTask?.cancel()
        guard let asset else { return }
        let pixels = CGSize(width: Self.side * 3, height: Self.side * 3)
        loadTask = Task { [weak self] in
            for await image in ImageLoader.images(for: asset, targetSize: pixels, contentMode: .aspectFill) {
                self?.imageView.image = image
            }
        }
    }
}

/// The Map tile's cover: a world map with small pins where photos were taken, shifted so the newest
/// one sits near the middle. Swiping across the tile flips through the photos themselves.
struct MapCover: View {
    let collection: PhotoCollection
    /// A place to turn to and mark, for the flipbook while that place's own map is still rendering.
    var highlight: CLLocationCoordinate2D? = nil

    /// Pins closer together than this (in points) are drawn as one, so dense areas don't turn into a blob.
    private static let pinSpacing: CGFloat = 6
    private static let maxPins = 60

    var body: some View {
        GeometryReader { proxy in
            // The image is an equirectangular projection: twice as wide as tall, longitude maps
            // straight to x and latitude to y. Fill the tile's height and slide sideways.
            let height = proxy.size.height
            let width = height * 2
            let pins = Self.pinPoints(for: collection.locations, in: CGSize(width: width, height: height))
            let focus: CGFloat = (highlight ?? collection.locations.last).map { CGFloat($0.longitude + 180) / 360 * width } ?? width / 2
            let shift = min(max(focus - proxy.size.width / 2, 0), width - proxy.size.width)

            ZStack(alignment: .topLeading) {
                Image("WorldMap")
                    .resizable()
                    .frame(width: width, height: height)
                ForEach(pins.indices, id: \.self) { index in
                    Circle()
                        .fill(.red)
                        .frame(width: 7, height: 7)
                        .overlay(Circle().stroke(.white, lineWidth: 1.5))
                        .shadow(color: .black.opacity(0.5), radius: 1.5)
                        .position(pins[index])
                }
                if let highlight {
                    Circle()
                        .fill(.white)
                        .frame(width: 13, height: 13)
                        .overlay(Circle().fill(.red).padding(3))
                        .shadow(color: .black.opacity(0.6), radius: 3)
                        .position(
                            x: (highlight.longitude + 180) / 360 * width,
                            y: (90 - highlight.latitude) / 180 * height
                        )
                }
            }
            .offset(x: -shift)
        }
        .clipped()
    }

    /// Map positions for the photos, merged where they'd overlap and capped in number.
    /// Newest photos are placed first, so they're the ones that get pins.
    private static func pinPoints(for locations: [CLLocationCoordinate2D], in size: CGSize) -> [CGPoint] {
        var seen = Set<String>()
        var points: [CGPoint] = []
        for location in locations.reversed() {
            let point = CGPoint(
                x: (location.longitude + 180) / 360 * size.width,
                y: (90 - location.latitude) / 180 * size.height
            )
            let cell = "\(Int(point.x / pinSpacing)),\(Int(point.y / pinSpacing))"
            guard seen.insert(cell).inserted else { continue }
            points.append(point)
            if points.count == maxPins { break }
        }
        return points
    }
}
