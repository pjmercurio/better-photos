import Photos
import SwiftUI

/// The main screen: every photo in the library, edge to edge, nothing else.
struct AllPhotosView: View {
    @Environment(PhotoLibrary.self) private var library
    let safeArea: EdgeInsets
    /// A date picked elsewhere (the calendar) to scroll to.
    var jump: DateJump? = nil

    var body: some View {
        if let assets = library.allAssets {
            if assets.isEmpty {
                ContentUnavailableView("No Photos", systemImage: "photo")
            } else {
                PhotoGridScroll(
                    assets: assets, topMargin: safeArea.top, startAtBottom: true, jump: jump, reportsDate: true,
                    sideScrollID: "page-0"
                )
                    .ignoresSafeArea()
            }
        } else {
            ProgressView()
        }
    }
}

/// A scrolling grid of square thumbnails. Pinch to change how many fit across; tap to open one.
struct PhotoGridScroll: View {
    let assets: AssetList
    let topMargin: CGFloat
    let startAtBottom: Bool
    var jump: DateJump?
    /// The main grid: says when the photos in view were taken, for the island's pill.
    var reportsDate = false
    /// For the scroll pill opposite the island: which page or album this grid is.
    var sideScrollID: String?

    /// Shared by every grid in the app and remembered between launches.
    @AppStorage("gridColumns") private var portraitColumns = 3
    /// Sideways the screen is wider, so it keeps its own count, starting at 5.
    @AppStorage("gridColumnsLandscape") private var landscapeColumns = 5
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    private var columns: Int {
        get { verticalSizeClass == .compact ? landscapeColumns : portraitColumns }
        nonmutating set {
            if verticalSizeClass == .compact { landscapeColumns = newValue } else { portraitColumns = newValue }
        }
    }
    @State private var position: ScrollPosition
    @State private var metrics = ScrollMetrics()
    /// Live scale while a pinch is in progress; the grid snaps to a new column count when it ends.
    @State private var pinchScale: CGFloat = 1
    @State private var pinchAnchor: UnitPoint = .center
    @State private var isPinching = false
    @State private var viewer: ViewerItem?
    /// The photo whose details popover is showing, after a long press.
    @State private var infoIndex: Int?
    /// Where the scroll view sits on screen, for working out where each photo is.
    @State private var scrollFrame: CGRect = .zero
    @Environment(\.displayScale) private var displayScale

    private static let columnSteps = [2, 3, 5, 7, 9]
    private static let spacing: CGFloat = 2

    /// The photo in the middle of the screen, and whether the grid is at its newest photos, so
    /// turning the phone (which changes the column count) keeps the same place in view.
    @State private var rotationAnchor: (index: Int, atBottom: Bool) = (0, true)

    /// The photo just jumped to, outlined for a moment so it's easy to spot.
    @State private var jumpedIndex: Int?

    init(
        assets: AssetList, topMargin: CGFloat = 0, startAtBottom: Bool = false, jump: DateJump? = nil,
        reportsDate: Bool = false, sideScrollID: String? = nil
    ) {
        self.assets = assets
        self.sideScrollID = sideScrollID
        self.reportsDate = reportsDate
        self.topMargin = topMargin
        self.startAtBottom = startAtBottom
        self.jump = jump
        _position = State(initialValue: ScrollPosition(edge: startAtBottom ? .bottom : .top))
    }

    var body: some View {
        ScrollView {
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: Self.spacing), count: columns),
                spacing: Self.spacing
            ) {
                ForEach(assets.indices, id: \.self) { index in
                    GridCell(asset: assets[index], pixelSize: cellPixels)
                        .overlay {
                            if jumpedIndex == index {
                                Rectangle()
                                    .strokeBorder(.white, lineWidth: 3)
                                    .transition(.opacity)
                            }
                        }
                        // The pressed photo lifts a little, its corners rounding as it does.
                        .clipShape(.rect(cornerRadius: infoIndex == index ? 10 : 0))
                        .scaleEffect(infoIndex == index ? 1.06 : 1)
                        .shadow(color: .black.opacity(infoIndex == index ? 0.5 : 0), radius: 12, y: 6)
                        .zIndex(infoIndex == index ? 1 : 0)
                        // While one photo's details are up, the rest soften behind it.
                        .blur(radius: infoIndex != nil && infoIndex != index ? 3 : 0)
                        .brightness(infoIndex != nil && infoIndex != index ? -0.08 : 0)
                        .animation(.spring(duration: 0.3, bounce: 0.35), value: infoIndex)
                        .onTapGesture { present(ViewerItem(assets: assets, startIndex: index)) }
                        .onLongPressGesture(minimumDuration: 0.4) { infoIndex = index }
                }
            }
        }
        .sensoryFeedback(.impact(weight: .medium), trigger: infoIndex) { _, new in new != nil }
        .scrollPosition($position)
        .sideScrollable(sideScrollID, position: $position)
        .contentMargins(.top, topMargin, for: .scrollContent)
        .onScrollGeometryChange(for: ScrollMetrics.self) { geometry in
            ScrollMetrics(
                offsetY: geometry.contentOffset.y,
                width: geometry.containerSize.width,
                viewportHeight: geometry.containerSize.height,
                insetTop: geometry.contentInsets.top,
                insetBottom: geometry.contentInsets.bottom
            )
        } action: { old, new in
            metrics = new
            if abs(old.width - new.width) > 1 {
                keepPlaceAfterRotation()
            } else {
                recordRotationAnchor()
            }
            if reportsDate { reportDate() }
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { scrollFrame = $0 }
        // Two fingers on the grid mean resize, not scroll.
        .scrollDisabled(isPinching)
        .scaleEffect(pinchScale, anchor: pinchAnchor)
        .simultaneousGesture(pinchToResize)
        .task {
            // Land exactly on the newest photo once the lazy grid has laid out.
            guard startAtBottom else { return }
            try? await Task.sleep(for: .milliseconds(50))
            position.scrollTo(edge: .bottom)
        }
        .overlay { infoCallout }
        .task(id: jump) { await jumpToDate() }
        .onChange(of: GridDate.shared.jumpRequests) {
            guard reportsDate else { return }
            withAnimation(.smooth(duration: 0.55)) { position.scrollTo(edge: .bottom) }
        }
        .fullScreenCover(item: $viewer) { item in
            PhotoViewer(
                item: item,
                sourceFrame: { cellFrame(for: $0) },
                // Keep the grid underneath on the photo being viewed, so closing shrinks back to the right cell.
                onIndexChange: { reveal($0) },
                onClose: { present(nil) }
            )
            // The grid shows through while the viewer fades its black in and out.
            .presentationBackground(.clear)
        }
    }

    /// Once scrolled up from the newest photos, the date of the top row in view (just under the
    /// pill); back at the bottom, nothing, so the pill says "All" again.
    private func reportDate() {
        guard !assets.isEmpty else {
            GridDate.shared.setFar(false)
            return GridDate.shared.set(nil)
        }
        let side = cellSide(columns: columns)
        let step = side + Self.spacing
        let rows = (assets.count + columns - 1) / columns
        let contentHeight = CGFloat(rows) * step - Self.spacing
        let maxOffset = max(-metrics.insetTop, contentHeight + metrics.insetBottom - metrics.viewportHeight)
        // A couple of screens up, the pill offers a way back down.
        GridDate.shared.setFar(metrics.offsetY < maxOffset - metrics.viewportHeight * 2)
        guard metrics.offsetY < maxOffset - step else { return GridDate.shared.set(nil) }
        let hiddenTop = metrics.insetTop - topMargin
        let y = topMargin + side / 2 + metrics.offsetY + hiddenTop
        let row = min(max(Int(y / step), 0), rows - 1)
        let index = min(row * columns, assets.count - 1)
        GridDate.shared.set(assets[index].creationDate)
    }

    /// Scrolls to the photo taken closest to the picked date, centred, and outlines it briefly.
    private func jumpToDate() async {
        guard let jump, !assets.isEmpty else { return }
        let index = Self.closestIndex(to: jump.date, in: assets)
        withAnimation(.smooth(duration: 0.45)) { reveal(index, centred: true) }
        try? await Task.sleep(for: .milliseconds(350))
        guard !Task.isCancelled else { return }
        withAnimation(.easeOut(duration: 0.2)) { jumpedIndex = index }
        try? await Task.sleep(for: .seconds(1.4))
        guard !Task.isCancelled else { return }
        withAnimation(.easeOut(duration: 0.5)) { jumpedIndex = nil }
    }

    /// The list is oldest first, so a binary search finds the nearest date without reading them all.
    private static func closestIndex(to date: Date, in assets: AssetList) -> Int {
        func time(_ i: Int) -> Date { assets[i].creationDate ?? .distantPast }
        var low = 0, high = assets.count - 1
        while low < high {
            let mid = (low + high) / 2
            if time(mid) < date { low = mid + 1 } else { high = mid }
        }
        // `low` is the first at or after the date; the one before may be nearer.
        if low > 0, abs(time(low - 1).timeIntervalSince(date)) < abs(time(low).timeIntervalSince(date)) {
            return low - 1
        }
        return low
    }

    /// The details callout for a long-pressed photo, pointing at it.
    @ViewBuilder private var infoCallout: some View {
        GeometryReader { proxy in
            let origin = proxy.frame(in: .global).origin
            if let index = infoIndex, let cell = cellFrame(for: index) {
                PhotoInfoCallout(
                    asset: assets[index],
                    target: cell.offsetBy(dx: -origin.x, dy: -origin.y),
                    insets: EdgeInsets(
                        top: max(topMargin, proxy.safeAreaInsets.top, IslandClearance.pillBottom - origin.y),
                        leading: 0, bottom: proxy.safeAreaInsets.bottom, trailing: 0
                    ),
                    onClose: { withAnimation(.easeOut(duration: 0.15)) { infoIndex = nil } },
                    onEdit: {
                        infoIndex = nil
                        present(ViewerItem(assets: assets, startIndex: index, startsEditing: true))
                    },
                    onDelete: {
                        let id = assets[index].localIdentifier
                        withAnimation(.easeOut(duration: 0.15)) { infoIndex = nil }
                        // Photos asks to confirm; cancelling there just leaves the photo be.
                        Task { try? await LibraryChanges.delete(assetID: id) }
                    }
                )
                .id(index)
                .transition(.opacity)
            }
        }
    }

    private func recordRotationAnchor() {
        guard !assets.isEmpty else { return }
        let side = cellSide(columns: columns)
        let step = side + Self.spacing
        let rows = (assets.count + columns - 1) / columns
        let contentHeight = CGFloat(rows) * step - Self.spacing
        let maxOffset = max(-metrics.insetTop, contentHeight + metrics.insetBottom - metrics.viewportHeight)
        let hiddenTop = metrics.insetTop - topMargin
        let middle = metrics.offsetY + hiddenTop + (topMargin + metrics.viewportHeight - metrics.insetBottom) / 2
        let row = min(max(Int(middle / step), 0), rows - 1)
        rotationAnchor = (min(row * columns + columns / 2, assets.count - 1), metrics.offsetY >= maxOffset - step)
    }

    private func keepPlaceAfterRotation() {
        let anchor = rotationAnchor
        Task {
            // Let the grid lay out at its new column count first.
            try? await Task.sleep(for: .milliseconds(50))
            if anchor.atBottom {
                position.scrollTo(edge: .bottom)
            } else {
                reveal(anchor.index, centred: true)
            }
        }
    }

    /// Brings a photo's cell into view, centred, unless it's already fully on screen (or `centred`
    /// asks for it centred anyway). Worked out from the layout rather than by ID: finding a cell by ID
    /// in a lazy grid of thousands of photos makes SwiftUI lay out everything before it.
    private func reveal(_ index: Int, centred: Bool = false) {
        guard index >= 0, index < assets.count else { return }
        let side = cellSide(columns: columns)
        let step = side + Self.spacing
        let hiddenTop = metrics.insetTop - topMargin
        let rowTop = CGFloat(index / columns) * step
        // Where the cell's top is, measured down from the top of the scroll view.
        let onScreenTop = rowTop - metrics.offsetY - hiddenTop
        let visibleTop = topMargin
        let visibleBottom = metrics.viewportHeight - metrics.insetBottom
        if !centred, onScreenTop >= visibleTop, onScreenTop + side <= visibleBottom { return }
        let wanted = rowTop + side / 2 - hiddenTop - (visibleTop + visibleBottom) / 2
        let rows = (assets.count + columns - 1) / columns
        let contentHeight = CGFloat(rows) * step - Self.spacing
        let minOffset = -metrics.insetTop
        let maxOffset = max(minOffset, contentHeight + metrics.insetBottom - metrics.viewportHeight)
        position.scrollTo(y: min(max(wanted, minOffset), maxOffset) + metrics.insetTop)
    }

    /// The viewer animates itself (the photo flies to and from its cell), so the cover appears and
    /// goes without any animation of its own.
    private func present(_ item: ViewerItem?) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { viewer = item }
    }

    /// Where a photo's cell is on screen right now, or `nil` if it's scrolled out of view.
    private func cellFrame(for index: Int) -> CGRect? {
        guard index >= 0, index < assets.count else { return nil }
        let side = cellSide(columns: columns)
        let step = side + Self.spacing
        // Under a navigation bar the scroll view reaches up behind it (its frame here doesn't),
        // and the bar's height is part of its content inset; take that back off.
        let hiddenTop = metrics.insetTop - topMargin
        let rect = CGRect(
            x: scrollFrame.minX + CGFloat(index % columns) * step,
            y: scrollFrame.minY - hiddenTop + CGFloat(index / columns) * step - metrics.offsetY,
            width: side,
            height: side
        )
        return rect.intersects(scrollFrame) ? rect : nil
    }

    // MARK: Layout math (every cell is the same square, so positions are exact)

    private func cellSide(columns: Int) -> CGFloat {
        max(1, (metrics.width - Self.spacing * CGFloat(columns - 1)) / CGFloat(columns))
    }

    private var cellPixels: CGSize {
        let side = cellSide(columns: columns) * displayScale
        return CGSize(width: side, height: side)
    }

    // MARK: Pinch

    /// Like Photos: the grid follows your fingers while pinching, then settles on the nearest column
    /// count in that direction. The photo under your fingers stays under your fingers.
    private var pinchToResize: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                if !isPinching {
                    isPinching = true
                    pinchAnchor = value.startAnchor
                }
                pinchScale = resisted(value.magnification)
            }
            .onEnded { value in
                let target = targetColumns(for: value.magnification)
                let newOffset = target == columns ? nil : offsetKeepingPhotoInPlace(at: value.startLocation, newColumns: target)
                withAnimation(.spring(duration: 0.35, bounce: 0.1)) {
                    pinchScale = 1
                    columns = target
                    // The reported offset counts from the very top of the scroll view, but scrollTo(y:)
                    // counts from below the top margin.
                    if let newOffset { position.scrollTo(y: newOffset + metrics.insetTop) }
                }
                isPinching = false
            }
    }

    /// The scroll offset that, after switching to `newColumns`, puts the photo that was at `point`
    /// (in the visible area) back at the same spot on screen.
    private func offsetKeepingPhotoInPlace(at point: CGPoint, newColumns: Int) -> CGFloat {
        let count = assets.count
        guard count > 0 else { return metrics.offsetY }

        let oldSide = cellSide(columns: columns)
        let oldRowHeight = oldSide + Self.spacing
        let contentY = metrics.offsetY + point.y
        let row = max(0, Int(contentY / oldRowHeight))
        let column = min(columns - 1, max(0, Int(point.x / (oldSide + Self.spacing))))
        let index = min(count - 1, row * columns + column)
        // How far down that photo the fingers were, so the same part of it lines up afterwards.
        let withinCell = min(max((contentY - CGFloat(row) * oldRowHeight) / oldSide, 0), 1)

        let newSide = cellSide(columns: newColumns)
        let newRowHeight = newSide + Self.spacing
        let newRow = index / newColumns
        let wanted = CGFloat(newRow) * newRowHeight + withinCell * newSide - point.y

        let rows = (count + newColumns - 1) / newColumns
        let contentHeight = CGFloat(rows) * newRowHeight - Self.spacing
        let minOffset = -metrics.insetTop
        let maxOffset = max(minOffset, contentHeight + metrics.insetBottom - metrics.viewportHeight)
        return min(max(wanted, minOffset), maxOffset)
    }

    private var stepIndex: Int {
        Self.columnSteps.firstIndex(where: { $0 >= columns }) ?? 1
    }

    private func targetColumns(for magnification: CGFloat) -> Int {
        var index = stepIndex
        if magnification > 1.15 { index -= magnification > 2.2 ? 2 : 1 }
        if magnification < 0.87 { index += magnification < 0.5 ? 2 : 1 }
        return Self.columnSteps[min(max(index, 0), Self.columnSteps.count - 1)]
    }

    /// Past the largest or smallest size, the pinch still gives a little, but resists.
    private func resisted(_ magnification: CGFloat) -> CGFloat {
        let atLargest = stepIndex == 0 && magnification > 1
        let atSmallest = stepIndex == Self.columnSteps.count - 1 && magnification < 1
        guard atLargest || atSmallest else { return magnification }
        return 1 + (magnification - 1) * 0.15
    }
}

private struct ScrollMetrics: Equatable {
    var offsetY: CGFloat = 0
    var width: CGFloat = 400
    var viewportHeight: CGFloat = 800
    var insetTop: CGFloat = 0
    var insetBottom: CGFloat = 0
}

private struct GridCell: View {
    let asset: PHAsset
    let pixelSize: CGSize
    /// While a video is being scrubbed, where in it the finger is.
    @State private var scrubTime: TimeInterval?

    var body: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay { AssetImage(asset: asset, targetSize: pixelSize) }
            // GIFs play right in the grid, over their still first frame.
            .overlay {
                if AnimatedImages.isAnimated(asset) {
                    AnimatedAssetImage(asset: asset, pixelSize: pixelSize)
                }
            }
            .modifier(VideoScrubIfVideo(asset: asset, pixelSize: pixelSize, time: $scrubTime))
            // Bottom right: the clipboard chip, then a video's length.
            .overlay(alignment: .bottomTrailing) {
                HStack(spacing: 4) {
                    if ClipboardMark.shared.assetID == asset.localIdentifier {
                        ClipboardBadge()
                            .transition(.scale(scale: 0.5, anchor: .trailing).combined(with: .opacity))
                    }
                    if asset.mediaType == .video {
                        VideoBadge(duration: scrubTime ?? asset.duration)
                    }
                }
                .padding(5)
            }
            .animation(.spring(duration: 0.3, bounce: 0.3), value: ClipboardMark.shared.assetID == asset.localIdentifier)
            .clipped()
            .contentShape(Rectangle())
    }
}

/// Only videos scrub; photos are left exactly as they were.
private struct VideoScrubIfVideo: ViewModifier {
    let asset: PHAsset
    let pixelSize: CGSize
    @Binding var time: TimeInterval?

    func body(content: Content) -> some View {
        if asset.mediaType == .video {
            content.modifier(VideoScrub(asset: asset, pixelSize: pixelSize, time: $time))
        } else {
            content
        }
    }
}

/// How tall the little chips in a grid cell's corner are, so they line up side by side.
private let gridChipHeight: CGFloat = 18

/// On the photo that's on the clipboard right now, in the same see-through pill as a video's length.
private struct ClipboardBadge: View {
    var body: some View {
        Image(systemName: "doc.on.clipboard.fill")
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .frame(height: gridChipHeight)
            .background(.black.opacity(0.5), in: Capsule())
            .accessibilityLabel("On the clipboard")
    }
}

/// A GIF playing in a grid cell, filling it like the still underneath. Decoded at the cell's size,
/// and only while the cell is on screen. With Optimize iPhone Storage most originals are in
/// iCloud, so they're fetched (GIFs are small); scrolling past cancels the fetch. They play even
/// with Reduce Motion on, by choice: autoplaying GIFs is the point of this grid.
private struct AnimatedAssetImage: View {
    let asset: PHAsset
    let pixelSize: CGSize
    @State private var image: UIImage?

    /// Enough to look sharp in a cell; small enough for a screenful of GIFs at once.
    private var maxPixel: CGFloat { min(max(pixelSize.width, pixelSize.height), 420).rounded(.up) }

    var body: some View {
        // A clear base, so the load below starts even before there's anything to show.
        Color.clear
            .overlay {
                if let image {
                    AnimatedImageView(image: image, contentMode: .scaleAspectFill)
                        .transition(.opacity)
                }
            }
        .task(id: "\(asset.localIdentifier) \(Int(maxPixel / 60))") {
            guard maxPixel >= 16 else { return }
            image = await AnimatedImages.load(asset, maxPixel: maxPixel, byteBudget: 12 * 1024 * 1024, network: true)
        }
        .onDisappear { image = nil }
        .allowsHitTesting(false)
    }
}

/// A `UIImageView`, which plays animated images by itself, sized by SwiftUI rather than by its image.
struct AnimatedImageView: UIViewRepresentable {
    let image: UIImage
    var contentMode: UIView.ContentMode = .scaleAspectFit

    func makeUIView(context: Context) -> UIView {
        let container = UIView()
        container.clipsToBounds = true
        let imageView = UIImageView()
        imageView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        imageView.frame = container.bounds
        container.addSubview(imageView)
        return container
    }

    func updateUIView(_ container: UIView, context: Context) {
        guard let imageView = container.subviews.first as? UIImageView else { return }
        imageView.contentMode = contentMode
        if imageView.image !== image {
            imageView.image = image
            imageView.startAnimating()
        }
    }
}

/// A video's length on a see-through black pill, with a red dot like a recording light.
private struct VideoBadge: View {
    let duration: TimeInterval

    var body: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(Color(red: 1, green: 0.23, blue: 0.19))
                .frame(width: 5, height: 5)
            Text(Duration.seconds(duration).formatted(.time(pattern: .minuteSecond)))
                .font(.system(size: 10, weight: .bold).monospacedDigit())
                .foregroundStyle(.white)
        }
        .padding(.leading, 6)
        .padding(.trailing, 7)
        .frame(height: gridChipHeight)
        .background(.black.opacity(0.5), in: Capsule())
        .lineLimit(1)
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Video, \(Duration.seconds(duration).formatted(.units(allowed: [.minutes, .seconds], width: .wide)))")
    }
}

/// Shows a Photos asset, loading a fast preview first and then the sharp version.
struct AssetImage: View {
    let asset: PHAsset
    let targetSize: CGSize
    let contentMode: PHImageContentMode
    let placeholder: Color

    @State private var image: UIImage?

    init(
        asset: PHAsset,
        targetSize: CGSize,
        contentMode: PHImageContentMode = .aspectFill,
        placeholder: Color = Color(white: 0.12)
    ) {
        self.asset = asset
        self.targetSize = targetSize
        self.contentMode = contentMode
        self.placeholder = placeholder
        // Start from the grid's thumbnail if there is one, so a photo opening full screen
        // has something to zoom from on its very first frame.
        _image = State(initialValue: ImageLoader.cachedThumbnail(for: asset))
    }

    /// Sizes in 100-pixel steps, so the grid settling by a pixel or two doesn't load every cell twice.
    private static func sizeStep(_ size: CGSize) -> String {
        "\(Int((size.width / 100).rounded(.up)))x\(Int((size.height / 100).rounded(.up)))"
    }

    var body: some View {
        placeholder
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(contentMode: contentMode == .aspectFill ? .fill : .fit)
                }
            }
            // Keyed on the modification date too, so an edited photo reloads, and on the size, so a
            // cell that first loaded before the grid knew its width (or after a pinch to fewer
            // columns) asks again for a sharp enough image.
            .task(id: "\(asset.localIdentifier) \(asset.modificationDate?.timeIntervalSince1970 ?? 0) \(Self.sizeStep(targetSize))") {
                // Not measured yet: wait for the real size rather than fetching a few pixels.
                guard targetSize.width >= 16, targetSize.height >= 16 else { return }
                // The previous image stays up until the new one arrives, so scrubbing never flashes blank.
                for await loaded in ImageLoader.images(for: asset, targetSize: targetSize, contentMode: contentMode) {
                    image = loaded
                }
            }
    }
}

/// A request to scroll the grid to a date. Each one is new, so picking the same day twice still jumps.
struct DateJump: Hashable {
    let date: Date
    let id = UUID()
}

/// The date of the photos in view on the main grid while it's scrolled back through time, shown
/// in the island's pill in place of "All". `nil` at the newest photos.
@Observable
final class GridDate {
    static let shared = GridDate()
    private(set) var text: String?

    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "M/d/yy"
        return formatter
    }()

    /// Scrolled a couple of screens up from the newest photos.
    private(set) var isFar = false
    /// Goes up by one each time the pill's down arrow asks the grid to go back to the newest photos.
    private(set) var jumpRequests = 0

    func setFar(_ far: Bool) {
        if far != isFar { isFar = far }
    }

    func jumpToNewest() { jumpRequests += 1 }

    /// Only changes (and redraws the pill) when the day shown changes.
    func set(_ date: Date?) {
        let new = date.map { Self.formatter.string(from: $0) }
        if new != text { text = new }
    }
}

#if DEBUG
#Preview("Grid chips") {
    HStack(spacing: 4) {
        ClipboardBadge()
        VideoBadge(duration: 83)
    }
    .padding(30)
    .background(Color.gray)
}
#endif
