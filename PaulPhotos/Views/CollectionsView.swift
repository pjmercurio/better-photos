import Photos
import SwiftUI
import UIKit.UIGestureRecognizerSubclass

/// The user's albums, iPhoto-Events style: two per row with room around each.
/// Swipe sideways across one to flip through it; tap to open it.
struct CollectionsView: View {
    @Environment(PhotoLibrary.self) private var library
    let safeArea: EdgeInsets

    /// Empty ones are left out, unless they're still being filled in (Map and Animals scan for theirs).
    private var visibleCollections: [PhotoCollection] {
        library.collections.filter { $0.assets.count > 0 || $0.status != nil }
    }

    var body: some View {
        CollectionsGrid(collections: visibleCollections, safeArea: safeArea)
    }
}

/// The Collections page's tiles, two across. Split from `CollectionsView` so previews can show it
/// with sample collections.
struct CollectionsGrid: View {
    let collections: [PhotoCollection]
    let safeArea: EdgeInsets
    @State private var slinky = SlinkyScroll()
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    /// Two across, or three with the phone on its side.
    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 14, alignment: .top), count: verticalSizeClass == .compact ? 3 : 2)
    }

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 14) {
                ForEach(collections) { collection in
                    NavigationLink(value: collection) {
                        CollectionTile(collection: collection, aspect: CollectionTile.wideAspect)
                    }
                    .buttonStyle(.plain)
                    .slinkyCell()
                }
            }
            .padding(14)
        }
        .slinkyScroll(slinky)
        .sideScrollable("page-1")
        .contentMargins(.top, safeArea.top, for: .scrollContent)
        .contentMargins(.bottom, safeArea.bottom, for: .scrollContent)
        .ignoresSafeArea()
        .background(Color.page)
    }
}

struct CollectionTile: View {
    let collection: PhotoCollection
    /// Width over height.
    var aspect: CGFloat = 1
    /// The landscape shape Collections and Trips both use.
    static let wideAspect: CGFloat = 4 / 3

    /// While scrubbing, which asset is showing. `nil` shows the cover photo.
    @State private var scrubIndex: Int?
    @State private var tileWidth: CGFloat = 1
    /// Where the tile is in the window, so a touch outside it never waits on its scrub.
    @State private var tileFrame: CGRect = .zero
    @State private var cachedAssets: [PHAsset] = []
    /// A cover picked in the app, overriding the album's own.
    @State private var customCover: PHAsset?
    /// For the Map tile: the countries its flipbook visits, and each step through them.
    @State private var countries: [MapCountry] = []
    @State private var mapSteps: [MapCountry.Step] = []

    // Holding still on a photo while scrubbing makes it the cover.
    @State private var holdAnchor: CGPoint?
    @State private var holdTask: Task<Void, Never>?
    @State private var isSettingCover = false
    /// The cover was just changed; says so until the finger lifts.
    @State private var didSetCover = false
    @State private var coverProgress: CGFloat = 0
    @State private var coverSetCount = 0

    private static let holdDelay: Duration = .seconds(1.5)
    private static let confirmDuration: Double = 1.2
    /// How far the finger can drift and still count as holding still.
    private static let holdSlop: CGFloat = 6

    /// Finger resolution tops out around one step per point, so very large albums are sampled
    /// down to this many evenly spaced photos while scrubbing.
    private static let maxScrubSteps = 150
    private static let thumbnailSize = CGSize(width: 500, height: 500)
    private static let cornerRadius: CGFloat = 14
    private static let labelHeight: CGFloat = 28
    /// The "Setting Cover Image..." strip: just tall enough for its small text.
    private static let bannerHeight: CGFloat = 20

    private var assets: AssetList { collection.assets }
    private var scrubSteps: Int { min(assets.count, Self.maxScrubSteps) }
    /// The Map tile flips between places on the map rather than through its photos.
    private var isMap: Bool { collection.kind == .map }

    var body: some View {
        Color.clear
            .aspectRatio(aspect, contentMode: .fit)
            .background { StackedPaper(cornerRadius: Self.cornerRadius) }
            .overlay { cover }
            .overlay { labelBackdrop }
            .overlay(alignment: .bottom) { label }
            .overlay(alignment: .top) { coverBanner }
            .clipShape(.rect(cornerRadius: Self.cornerRadius))
            .shadow(color: .black.opacity(0.5), radius: 4, y: 2)
            .contentShape(.rect(cornerRadius: Self.cornerRadius))
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                tileFrame = $0
                tileWidth = max($0.width, 1)
            }
            .gesture(ScrubGesture(tileFrame: tileFrame, onChanged: scrub(to:), onEnded: endScrub))
            .sensoryFeedback(.selection, trigger: scrubIndex)
            .sensoryFeedback(.impact(weight: .light), trigger: isSettingCover) { _, new in new }
            .sensoryFeedback(.success, trigger: coverSetCount)
            .task(id: MapKey(
                count: isMap ? collection.locations.count : 0, side: Int(tileWidth),
                countries: isMap ? CountryLookup.shared.version : 0
            )) {
                await preparePlaces()
            }
            .task(id: CoverStore.shared.coverID(for: collection.id)) {
                customCover = CoverStore.shared.coverID(for: collection.id).flatMap { id in
                    PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject
                }
            }
    }

    /// Name on the left, count on the right, on one line across the bottom of the tile.
    private var label: some View {
        HStack(spacing: 6) {
            HStack(spacing: 4) {
                if let symbol = labelSymbol {
                    Image(systemName: symbol).font(.system(size: 10))
                }
                Text(collection.title)
                    .font(.avenirCondensed(.caption2, weight: .semibold))
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            HStack(spacing: 2) {
                    if collection.status != nil {
                        // Still being worked out (Animals scanning): a small spinner instead of words.
                        ProgressView()
                            .controlSize(.mini)
                            .scaleEffect(0.7)
                            .tint(.white)
                    }
                    Text(assets.count.formatted())
                        .font(.avenirCondensed(size: 10, weight: .medium).monospacedDigit())
            }
            .foregroundStyle(.white.opacity(0.8))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 8)
        .frame(height: Self.labelHeight)
    }

    /// Behind the label: the cover itself, blurred, with its colors turned up and then darkened,
    /// so the band is dark enough to read but glows with the photo's colors.
    private var labelBackdrop: some View {
        // Held to the tile's exact size first: a cover cropped to fill (a square map frame in a
        // wide tile) is taller than the tile, and the band would otherwise sit at its bottom edge.
        Color.clear
            .overlay { cover }
            .clipped()
            .blur(radius: 4, opaque: true)
            .saturation(1.9)
            .overlay(Color.black.opacity(0.55))
            .mask(alignment: .bottom) {
                Rectangle().frame(height: Self.labelHeight)
            }
            .allowsHitTesting(false)
    }

    private var labelSymbol: String? {
        switch collection.kind {
        case .favorites: "heart.fill"
        case .map: "map.fill"
        case .animals: "pawprint.fill"
        case .videos: "video.fill"
        case .smart: collection.symbol
        case .trip: "airplane"
        case .album, .selection: nil
        }
    }

    private var placeholderSymbol: String {
        switch collection.kind {
        case .favorites: "heart"
        case .animals: "pawprint"
        case .videos: "video"
        case .smart: collection.symbol ?? "sparkles"
        case .trip: "airplane"
        default: "photo.on.rectangle"
        }
    }

    @ViewBuilder private var cover: some View {
        if let scrubIndex, isMap {
            if mapSteps.indices.contains(scrubIndex), countries.indices.contains(mapSteps[scrubIndex].country) {
                let step = mapSteps[scrubIndex]
                MapFlipbookFrame(country: countries[step.country], shown: step.shown, collection: collection, size: mapSize)
            }
        } else if let scrubIndex {
            AssetImage(asset: assets[scrubIndex], targetSize: Self.thumbnailSize)
        } else if let customCover {
            AssetImage(asset: customCover, targetSize: Self.thumbnailSize)
        } else if collection.kind == .map {
            MapCover(collection: collection)
        } else if let keyAsset = collection.keyAsset {
            AssetImage(asset: keyAsset, targetSize: Self.thumbnailSize)
        } else {
            Color(white: 0.15)
                .overlay {
                    Image(systemName: placeholderSymbol)
                        .font(.title)
                        .foregroundStyle(.secondary)
                }
        }
    }

    /// Across the top while holding still on a photo: "Setting Cover Image..." with a ring that
    /// fills, then "Cover Image Set!" until the finger lifts. It drops in from the top edge and
    /// whips back up as soon as you let go or move on.
    @ViewBuilder private var coverBanner: some View {
        if isSettingCover || didSetCover {
            HStack(spacing: 6) {
                Text(didSetCover ? "Cover Image Set!" : "Setting Cover Image...")
                    .font(.avenirCondensed(size: 10, weight: .semibold))
                    .lineLimit(1)
                    .contentTransition(.opacity)
                Spacer(minLength: 4)
                ZStack {
                    if didSetCover {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 10, weight: .semibold))
                            .transition(.scale.combined(with: .opacity))
                    } else {
                        CoverProgressRing(progress: coverProgress)
                            .frame(width: 10, height: 10)
                    }
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .frame(height: Self.bannerHeight)
            .frame(maxWidth: .infinity)
            .background {
                Rectangle().fill(.ultraThinMaterial)
                    .overlay(Color.black.opacity(0.45))
                    .environment(\.colorScheme, .dark)
            }
            .animation(.spring(duration: 0.3, bounce: 0.4), value: didSetCover)
            .transition(.move(edge: .top))
            .allowsHitTesting(false)
        }
    }

    private func scrub(to location: CGPoint) {
        guard !assets.isEmpty else { return }
        if scrubIndex == nil { startCaching() }
        let fraction = min(max(location.x / tileWidth, 0), 0.9999)
        if isMap {
            // One step per pin, country by country. Holding still doesn't change a map's cover.
            guard !mapSteps.isEmpty else { return }
            let index = Int(fraction * CGFloat(mapSteps.count))
            if index != scrubIndex { scrubIndex = index }
            return
        }
        let step = Int(fraction * CGFloat(scrubSteps))
        let index = step * assets.count / scrubSteps
        if index != scrubIndex { scrubIndex = index }
        trackHold(at: location)
    }

    /// Each time the finger moves more than a few points, start the two-second wait again
    /// (and drop any cover change that had begun).
    private func trackHold(at location: CGPoint) {
        // Once set, it stays "set" until the finger lifts.
        guard !didSetCover else { return }
        if let holdAnchor, hypot(location.x - holdAnchor.x, location.y - holdAnchor.y) <= Self.holdSlop {
            return
        }
        holdAnchor = location
        cancelCoverChange()
        holdTask = Task { @MainActor in
            try? await Task.sleep(for: Self.holdDelay)
            guard !Task.isCancelled, scrubIndex != nil else { return }
            coverProgress = 0
            withAnimation(.spring(duration: 0.32, bounce: 0.15)) { isSettingCover = true }
            withAnimation(.linear(duration: Self.confirmDuration)) { coverProgress = 1 }
            try? await Task.sleep(for: .seconds(Self.confirmDuration))
            guard !Task.isCancelled, let scrubIndex else { return }
            let asset = assets[scrubIndex]
            CoverStore.shared.setCover(asset, for: collection.id)
            customCover = asset
            coverSetCount += 1
            didSetCover = true
            isSettingCover = false
        }
    }

    private func cancelCoverChange() {
        holdTask?.cancel()
        holdTask = nil
        guard isSettingCover else { return }
        withAnimation(.easeIn(duration: 0.12)) { isSettingCover = false }
        coverProgress = 0
    }

    private func endScrub() {
        // Letting go before the ring fills leaves the cover as it was.
        cancelCoverChange()
        if didSetCover {
            withAnimation(.easeIn(duration: 0.12)) { didSetCover = false }
        }
        holdAnchor = nil
        scrubIndex = nil
        ImageLoader.stopCaching(cachedAssets, targetSize: Self.thumbnailSize)
        cachedAssets = []
    }

    /// Finger resolution: about one step per point across the tile.
    private static let maxMapSteps = 150

    /// The Map tile's frames are drawn at the tile's own size and shape.
    private var mapSize: CGSize {
        CGSize(width: tileWidth.rounded(), height: (tileWidth / aspect).rounded())
    }

    /// Works out the Map tile's countries off the main thread (asking for any it doesn't know yet),
    /// then has their maps rendered.
    private func preparePlaces() async {
        guard isMap, tileWidth > 10 else { return }
        let locations = collection.locations
        let size = mapSize
        let cells = await Task.detached(priority: .utility) { MapCountry.cells(from: locations) }.value
        CountryLookup.shared.lookUp(cells)
        let names = CountryLookup.shared.names
        let found = await Task.detached(priority: .utility) {
            MapCountry.countries(from: locations, names: names, size: size)
        }.value
        guard !Task.isCancelled else { return }
        countries = found
        mapSteps = MapCountry.steps(for: found, limit: Self.maxMapSteps)
        MapFlipbookStore.shared.prepare(found, size: size)
    }

    /// Warm the cache for every photo the scrub can land on so flipping keeps up with the finger.
    private func startCaching() {
        // The map's frames are already rendered; there are no photos to warm up.
        guard !isMap else { return }
        cachedAssets = (0..<scrubSteps).map { assets[$0 * assets.count / scrubSteps] }
        ImageLoader.startCaching(cachedAssets, targetSize: Self.thumbnailSize)
    }
}

private struct MapKey: Hashable {
    let count: Int
    let side: Int
    /// How many answers the country lookup has given so far.
    let countries: Int
}

/// A small ring that fills clockwise as the new cover is confirmed.
private struct CoverProgressRing: View {
    let progress: CGFloat

    var body: some View {
        ZStack {
            Circle().stroke(.white.opacity(0.25), lineWidth: 2)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(.white, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
    }
}

/// A couple of slightly rotated cards peeking out behind the cover photo, so a tile reads as a pile.
private struct StackedPaper: View {
    let cornerRadius: CGFloat

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius)
                .fill(Color(white: 0.32))
                .rotationEffect(.degrees(-3.5))
            RoundedRectangle(cornerRadius: cornerRadius)
                .fill(Color(white: 0.22))
                .rotationEffect(.degrees(2.5))
        }
    }
}

/// A horizontal drag across a tile scrubs it. It claims the touch before any scroll view does,
/// so sideways swipes on a tile never turn the page, while vertical drags still scroll the list.
struct ScrubGesture: UIGestureRecognizerRepresentable {
    var tileFrame: CGRect
    var onChanged: (CGPoint) -> Void
    var onEnded: () -> Void

    func makeUIGestureRecognizer(context: Context) -> HorizontalScrubRecognizer {
        HorizontalScrubRecognizer()
    }

    func updateUIGestureRecognizer(_ recognizer: HorizontalScrubRecognizer, context: Context) {
        recognizer.tileFrame = tileFrame
    }

    func handleUIGestureRecognizerAction(_ recognizer: HorizontalScrubRecognizer, context: Context) {
        switch recognizer.state {
        case .began, .changed:
            onChanged(context.converter.localLocation)
        case .ended, .cancelled, .failed:
            onEnded()
        default:
            break
        }
    }
}

final class HorizontalScrubRecognizer: UIPanGestureRecognizer {
    private var startPoint: CGPoint?
    /// The tile, in window coordinates. Touches that start anywhere else aren't scrubs, so the
    /// pages and the list don't wait on this one.
    var tileFrame: CGRect = .zero

    /// Touches starting this close to either side of the screen are swipes between pages (or back
    /// out of an album), never scrubs.
    private static let edgeZone: CGFloat = 24

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        if let touch = touches.first {
            let point = touch.location(in: nil)
            let width = touch.window?.bounds.width ?? .infinity
            if !tileFrame.contains(point) || point.x < Self.edgeZone || point.x > width - Self.edgeZone {
                state = .failed
                return
            }
        }
        super.touchesBegan(touches, with: event)
        startPoint = touches.first?.location(in: view)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        // Bail out early on a mostly vertical drag so the list can scroll.
        if state == .possible, let startPoint, let point = touches.first?.location(in: view) {
            let dx = abs(point.x - startPoint.x)
            let dy = abs(point.y - startPoint.y)
            if dy > 4, dy > dx {
                state = .failed
                return
            }
        }
        super.touchesMoved(touches, with: event)
    }

    override func reset() {
        super.reset()
        startPoint = nil
    }

    /// Scroll views (the page swipe and the list) wait until this has decided whether the touch is a scrub.
    /// So does swiping back out of a collection, so a sideways drag on a video scrubs it.
    override func shouldBeRequiredToFail(by otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        otherGestureRecognizer.view is UIScrollView || otherGestureRecognizer.delegate is UINavigationController
    }
}

/// One album's photos in a grid. Its name is in the pill at the top; only a glass back button
/// floats over the photos.
struct CollectionDetailView: View {
    let collection: PhotoCollection

    var body: some View {
        GeometryReader { proxy in
            // Opens at the newest photos, filling the screen behind the pill and back button;
            // scrolled right to the top, the first row stops just under the button.
            PhotoGridScroll(
                assets: collection.assets,
                topMargin: proxy.safeAreaInsets.top + GlassBackButton.lift + GlassBackButton.size + 6,
                startAtBottom: true,
                sideScrollID: "album-\(collection.id)"
            )
                // On its side, clear of the pills by as much as they are of the phone's edges.
                .padding(.horizontal, IslandSearch.sideClearance(
                    sideInset: max(proxy.safeAreaInsets.leading, proxy.safeAreaInsets.trailing)
                ))
                .ignoresSafeArea()
        }
        .background(Color.page)
        .collectionChrome()
        .onAppear { SideScroller.shared.albumAppeared("album-\(collection.id)") }
        .onDisappear { SideScroller.shared.albumDisappeared("album-\(collection.id)") }
    }
}

/// The only control over a collection: back, in a glass circle, where the navigation bar's was.
struct GlassBackButton: View {
    static let size: CGFloat = 44
    /// How far it sits above the safe area's edge, tucked up close under the island.
    static let lift: CGFloat = -6
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Button { dismiss() } label: {
            Image(systemName: "chevron.left")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: Self.size, height: Self.size)
                .contentShape(Circle())
        }
        .glass(in: Circle())
        .accessibilityLabel("Back")
    }
}

extension View {
    /// No navigation bar inside a collection: just the glass back button over its contents.
    func collectionChrome() -> some View {
        toolbar(.hidden, for: .navigationBar)
            .overlay(alignment: .topLeading) {
                GlassBackButton()
                    .padding(.leading, 16)
                    .padding(.top, GlassBackButton.lift)
                    // The search bar drops down right where it sits.
                    .opacity(SearchPresence.shared.isOpen ? 0 : 1)
                    .scaleEffect(SearchPresence.shared.isOpen ? 0.6 : 1)
                    .allowsHitTesting(!SearchPresence.shared.isOpen)
                    .animation(.spring(duration: 0.35, bounce: 0.2), value: SearchPresence.shared.isOpen)
            }
    }
}

#if DEBUG
#Preview("Collections page") {
    NavigationStack {
        CollectionsGrid(collections: PreviewSamples.collections, safeArea: .previewPhone)
    }
    .preferredColorScheme(.dark)
}

#Preview("Collection tile") {
    CollectionTile(collection: PreviewSamples.album, aspect: CollectionTile.wideAspect)
        .frame(width: 180)
        .padding(30)
        .background(Color.page)
        .preferredColorScheme(.dark)
}

#Preview("Back button") {
    GlassBackButton()
        .padding(30)
        .background(Color.page)
        .preferredColorScheme(.dark)
}
#endif
