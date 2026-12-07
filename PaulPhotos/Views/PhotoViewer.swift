import Photos
import SwiftUI

struct ViewerItem: Identifiable {
    let id = UUID()
    let assets: AssetList
    let startIndex: Int
    /// Go straight into the editor once it has opened.
    var startsEditing = false
}

/// Full-screen, swipe left and right through photos and videos (which play).
/// Opening, the photo flies out of its grid cell while the black fades in behind it; closing, it
/// shrinks back into its cell while the black fades away. (Done by hand rather than with the system
/// zoom transition, which moves the whole screen and turns into a cross-fade with Reduce Motion on.)
/// Pinch or double-tap to zoom. Tap to show the controls (close, Share, Favorite, Edit, Delete).
/// Swipe up for the photo's details. Drag down to close.
struct PhotoViewer: View {
    let assets: AssetList
    let startIndex: Int
    /// Where a photo's grid cell is on screen, if it's visible.
    let sourceFrame: (Int) -> CGRect?
    let onIndexChange: (Int) -> Void
    let onClose: () -> Void

    @State private var position: Int?
    /// The photo the pager last came to rest on.
    @State private var restingIndex: Int?
    @State private var showsControls = false
    @State private var isZoomed = false
    /// How far the details panel is open: 0 closed, 1 fully open.
    @State private var infoProgress: CGFloat = 0
    @State private var infoDragStart: CGFloat?
    /// Fresh copies of assets changed while viewing (favorited, edited), so the viewer shows the change.
    @State private var refreshed: [String: PHAsset] = [:]
    @State private var revisions: [String: Int] = [:]
    @State private var shareItem: ShareItem?
    @State private var isPreparingShare = false
    /// The photo being edited, in place: it moves up under the top pill and the tool's controls
    /// take the bottom bar's place.
    @State private var editSession: EditSession?
    /// Whether the photo being edited has moved to its editing spot (rather than where the viewer shows it).
    @State private var isEditLaidOut = false
    @State private var editPanelHeight: CGFloat = 320
    /// On the way out of editing: the viewer's own controls are back while the photo moves into place.
    @State private var isLeavingEdit = false

    // The flying photo. While `heroRect` is set, it's shown instead of the pages.
    @State private var screenSize: CGSize = .zero
    @State private var hasOpened = false
    @State private var heroRect: CGRect?
    @State private var heroOpacity: Double = 1
    /// How black the background is: 0 shows the grid, 1 is solid.
    @State private var backdrop: Double = 0
    @State private var isClosing = false
    @State private var dragMode: DragMode?
    @State private var bottomInset: CGFloat = 0
    /// The Dynamic Island's strip at the top, kept clear when centring a photo above the details.
    @State private var topInset: CGFloat = 0
    /// How tall the details panel's contents are, so it can be just that tall.
    @State private var infoContentHeight: CGFloat?
    @State private var cachedNeighbours: [PHAsset] = []
    /// Which photos the pager holds. A whole library would make SwiftUI work out where thousands of
    /// pages sit before showing one, so it holds a stretch around the current photo and moves along
    /// with you.
    @State private var window: Range<Int> = 0..<0
    /// The details panel is built once the photo has finished flying open, so building it doesn't
    /// hold up the opening.
    @State private var panelReady = false

    /// Photos either side of the current one the pager holds.
    private static let windowReach = 60
    /// Re-centre once the current photo is this close to either end.
    private static let windowMargin = 20

    private enum DragMode { case details, close }

    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The photo flies out of its grid cell and back; with Reduce Motion on it fades in and out in place.
    private var zooms: Bool { !reduceMotion }

    init(
        item: ViewerItem,
        sourceFrame: @escaping (Int) -> CGRect?,
        onIndexChange: @escaping (Int) -> Void,
        onClose: @escaping () -> Void
    ) {
        assets = item.assets
        startIndex = item.startIndex
        startsEditing = item.startsEditing
        self.sourceFrame = sourceFrame
        self.onIndexChange = onIndexChange
        self.onClose = onClose
        _position = State(initialValue: item.startIndex)
        _window = State(initialValue: Self.window(around: item.startIndex, count: item.assets.count))
    }

    private let startsEditing: Bool

    private var currentIndex: Int { position ?? startIndex }

    private func asset(at index: Int) -> PHAsset {
        let original = assets[index]
        return refreshed[original.localIdentifier] ?? original
    }

    private var current: PHAsset? {
        assets.indices.contains(currentIndex) ? asset(at: currentIndex) : nil
    }

    /// A tap shows and hides the bars, and with them a video's own controls.
    private var controlsVisible: Bool {
        showsControls && infoProgress == 0 && heroRect == nil && !isClosing
    }

    private var isEditing: Bool { editSession != nil }
    /// The session whose controls are showing: not once it's on its way out.
    private var editControls: EditSession? { isLeavingEdit ? nil : editSession }

    private var pixelSize: CGSize {
        CGSize(width: screenSize.width * displayScale, height: screenSize.height * displayScale)
    }

    var body: some View {
        ZStack {
            GeometryReader { proxy in
                let panelHeight = panelHeight(for: proxy.size)

                ZStack(alignment: .topLeading) {
                    ZStack(alignment: .bottom) {
                        pager(size: proxy.size)
                            .offset(y: -photoLift(panelHeight: panelHeight) * infoProgress)

                        // Always there (just hidden), so it has built itself and loaded the photo's
                        // details before a swipe up starts, and slides up already complete.
                        if panelReady, let current {
                            PhotoInfoPanel(asset: current, onHeightChange: { height in
                                withAnimation(infoProgress > 0 ? .spring(duration: 0.3, bounce: 0.1) : nil) {
                                    infoContentHeight = height
                                }
                            }, bottomPadding: bottomInset)
                                .id(current.localIdentifier)
                                // Its own height, never stretched; only cut short if it'd fill the screen.
                                .frame(maxHeight: panelHeight + bottomInset, alignment: .top)
                                .clipped()
                                .offset(y: panelHeight * (1 - infoProgress) + (infoProgress > 0 ? 0 : bottomInset))
                                .opacity(infoProgress > 0 ? 1 : 0)
                                .allowsHitTesting(infoProgress > 0)
                                .accessibilityHidden(infoProgress == 0)
                        }
                    }
                    .opacity(heroRect == nil && !isEditing ? 1 : 0)
                    .allowsHitTesting(!isEditing)
                    .gesture(verticalSwipe(panelHeight: panelHeight))

                    if let editSession {
                        EditCanvas(
                            session: editSession,
                            area: isEditLaidOut ? editArea : CGRect(origin: .zero, size: proxy.size),
                            screenPixels: pixelSize
                        )
                    }

                    hero
                }
                // Everything inside uses whole-screen coordinates, so the flying photo lines up
                // exactly with the page it hands over to.
                .ignoresSafeArea()
                // Measured here, inside the full-screen area, so it's the same size the pages use.
                .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
                    screenSize = size
                    if !hasOpened, size.width > 0 {
                        hasOpened = true
                        open()
                        // Should the opening animation's completion not come, go into the editor anyway.
                        if startsEditing {
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { editIfAsked() }
                        }
                    }
                }
            }
            .background(Color.black.opacity(backdrop))
            .ignoresSafeArea()
            .background {
                GeometryReader { proxy in
                    Color.clear.onAppear {
                        bottomInset = proxy.safeAreaInsets.bottom
                        topInset = proxy.safeAreaInsets.top
                    }
                }
            }

            controls

            if let editSession = editControls {
                EditIsland(session: editSession, safeTop: topInset)
                    .transition(.opacity)
            } else if heroRect == nil, !isClosing, hasOpened {
                DateIsland(date: current?.creationDate, safeTop: topInset)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: editControls != nil)
        .statusBarHidden()
        .onChange(of: position) { _, index in
            isZoomed = false
            prepareNeighbours(of: index ?? startIndex)
        }
        .onDisappear {
            ImageLoader.stopCaching(cachedNeighbours, targetSize: pixelSize, contentMode: .aspectFit)
        }
        .sheet(item: $shareItem) { item in
            ActivityView(items: [item.url])
                .presentationDetents([.medium, .large])
                .ignoresSafeArea()
        }
        .alert("Couldn't save the edit", isPresented: Binding(
            get: { editSession?.saveFailed ?? false },
            set: { editSession?.saveFailed = $0 }
        )) {
            Button("OK", role: .cancel) {}
        }
    }

    /// The details take a bit under half the screen, like Photos.
    /// Tall enough for everything the details show (measured once they've loaded), but never more
    /// than most of the screen.
    private func panelHeight(for size: CGSize) -> CGFloat {
        let wanted = infoContentHeight ?? min(460, size.height * 0.48)
        return min(max(wanted, 200), size.height * 0.78)
    }

    /// Where the current photo sits on screen when it isn't zoomed: as large as fits, centred.
    private var fittedRect: CGRect {
        guard let current, current.pixelWidth > 0, current.pixelHeight > 0, screenSize.width > 0 else {
            return CGRect(origin: .zero, size: screenSize)
        }
        let scale = min(screenSize.width / CGFloat(current.pixelWidth), screenSize.height / CGFloat(current.pixelHeight))
        let size = CGSize(width: CGFloat(current.pixelWidth) * scale, height: CGFloat(current.pixelHeight) * scale)
        return CGRect(
            x: (screenSize.width - size.width) / 2,
            y: (screenSize.height - size.height) / 2,
            width: size.width,
            height: size.height
        )
    }

    /// How far to slide the photo up when the details open. A photo that fits in the space above
    /// them (most landscape ones) is centred in it, between the top of the screen and the details,
    /// so none of it is covered. A taller one goes up until its top reaches the top of the screen,
    /// and the details cover the rest of it.
    private func photoLift(panelHeight: CGFloat) -> CGFloat {
        let photo = fittedRect
        // The details sit on the home indicator's strip too.
        let panelTop = screenSize.height - panelHeight - bottomInset
        let space = panelTop - topInset
        if photo.height <= space {
            return max(0, photo.midY - (topInset + space / 2))
        }
        let wanted = max(0, photo.maxY - panelTop + 12)
        return min(wanted, panelHeight, max(0, photo.minY))
    }

    // MARK: Opening and closing

    /// Cropped to the rectangle it's in, so in a square cell it looks just like the grid thumbnail
    /// and at full size it's the whole photo.
    @ViewBuilder private var hero: some View {
        if let heroRect, let current {
            AssetImage(asset: current, targetSize: pixelSize, contentMode: .aspectFill, placeholder: .clear)
                .frame(width: heroRect.width, height: heroRect.height)
                .clipped()
                .position(x: heroRect.midX, y: heroRect.midY)
                .opacity(heroOpacity)
                .allowsHitTesting(false)
        }
    }

    private func open() {
        prepareNeighbours(of: startIndex)
        let target = fittedRect
        let source = zooms ? sourceFrame(startIndex) : nil
        guard zooms else {
            heroRect = target
            heroOpacity = 0
            DispatchQueue.main.async {
                withAnimation(.easeOut(duration: 0.2)) {
                    heroOpacity = 1
                    backdrop = 1
                } completion: {
                    if !isClosing { heroRect = nil }
                    panelReady = true
                    editIfAsked()
                }
            }
            return
        }
        heroRect = source ?? Self.shrunk(target)
        heroOpacity = source == nil ? 0 : 1
        // Let the photo appear in its cell for a frame before it starts to grow.
        DispatchQueue.main.async {
            withAnimation(.spring(duration: 0.42, bounce: 0.12)) {
                heroRect = target
                heroOpacity = 1
                backdrop = 1
            } completion: {
                if !isClosing { heroRect = nil }
                panelReady = true
                editIfAsked()
            }
        }
    }

    /// Shrinks the photo back into its cell (or fades it if the cell isn't on screen) as the black fades away.
    private func close(toCell: Bool = true) {
        guard !isClosing else { return }
        isClosing = true
        let panelHeight = panelHeight(for: screenSize)
        let start = heroRect ?? fittedRect.offsetBy(dx: 0, dy: -photoLift(panelHeight: panelHeight) * infoProgress)
        let target = toCell ? sourceFrame(currentIndex) : nil
        heroRect = start
        guard zooms else {
            DispatchQueue.main.async {
                withAnimation(.easeOut(duration: 0.2)) {
                    heroOpacity = 0
                    backdrop = 0
                    infoProgress = 0
                } completion: {
                    onClose()
                }
            }
            return
        }
        DispatchQueue.main.async {
            withAnimation(.spring(duration: 0.38, bounce: 0.05)) {
                if let target {
                    heroRect = target
                } else {
                    heroRect = Self.shrunk(start)
                    heroOpacity = 0
                }
                backdrop = 0
                infoProgress = 0
            } completion: {
                onClose()
            }
        }
    }

    private static func shrunk(_ rect: CGRect) -> CGRect {
        rect.insetBy(dx: rect.width * 0.1, dy: rect.height * 0.1)
    }

    // MARK: Pages

    private func pager(size: CGSize) -> some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(window, id: \.self) { index in
                        page(for: index)
                            .frame(width: size.width, height: size.height)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $position)
            .scrollIndicators(.hidden)
            .scrollDisabled(infoProgress > 0)
            // The grid underneath follows along only once a swipe has come to rest: moving it mid-swipe
            // (when the next photo crosses halfway) makes the swipe stutter.
            .onScrollPhaseChange { _, phase in
                if phase == .idle {
                    restingIndex = currentIndex
                    onIndexChange(currentIndex)
                    recentreWindow()
                }
            }
            // Turning the phone changes every page's width but not the scroll offset, which would
            // leave the pager stuck between two photos: put it back on the one that was showing.
            .onChange(of: size.width) {
                let index = restingIndex ?? currentIndex
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    reader.scrollTo(index, anchor: .leading)
                    position = index
                }
            }
        }
    }

    private static func window(around index: Int, count: Int) -> Range<Int> {
        max(0, index - windowReach)..<min(count, index + windowReach + 1)
    }

    /// Once a swipe settles near either end of what the pager holds, slide the stretch along.
    /// Pages keep their library positions as IDs, so the scroll position stays on the same photo.
    private func recentreWindow() {
        let index = currentIndex
        let nearStart = window.lowerBound > 0 && index - window.lowerBound < Self.windowMargin
        let nearEnd = window.upperBound < assets.count && window.upperBound - 1 - index < Self.windowMargin
        guard nearStart || nearEnd else { return }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            window = Self.window(around: index, count: assets.count)
            position = index
        }
    }

    /// Starts loading the photos either side of this one at full-screen size, so they're sharp
    /// before they slide into view.
    private func prepareNeighbours(of index: Int) {
        let range = max(0, index - 2)...min(assets.count - 1, index + 2)
        let neighbours = range.filter { $0 != index }.map { asset(at: $0) }.filter { $0.mediaType == .image }
        let stale = cachedNeighbours.filter { old in !neighbours.contains { $0.localIdentifier == old.localIdentifier } }
        ImageLoader.stopCaching(stale, targetSize: pixelSize, contentMode: .aspectFit)
        ImageLoader.startCaching(neighbours, targetSize: pixelSize, contentMode: .aspectFit)
        cachedNeighbours = neighbours
    }

    @ViewBuilder private func page(for index: Int) -> some View {
        let asset = asset(at: index)
        if asset.mediaType == .video {
            VideoPage(
                asset: asset,
                screenPixels: pixelSize,
                isCurrent: index == currentIndex,
                showsControls: controlsVisible && index == currentIndex,
                // Just above the bottom bar (54 tall, 8 up from the safe area).
                controlsBottom: bottomInset + 8 + 54 + 10,
                onTap: handleTap
            )
        } else {
            ZoomablePhoto(
                asset: asset,
                screenPixels: pixelSize,
                revision: revisions[asset.localIdentifier] ?? 0,
                onTap: handleTap,
                onZoomChange: { zoomed in
                    if index == currentIndex { isZoomed = zoomed }
                },
                onPinchClose: { event in
                    if index == currentIndex { pinchToClose(event) }
                }
            )
        }
    }

    private func handleTap() {
        if infoProgress > 0 {
            setInfo(open: false)
        } else {
            withAnimation(.easeInOut(duration: 0.2)) { showsControls.toggle() }
        }
    }

    // MARK: Controls

    private var controls: some View {
        VStack(spacing: 0) {
            if controlsVisible, editControls == nil {
                ViewerTopBar(onClose: { close() })
                    .padding(.top, topInset + 4)
                    .transition(.opacity)
            }
            Spacer(minLength: 0)
            if let editSession = editControls {
                VStack(spacing: Self.editGap) {
                    EditPanel(session: editSession, rotateScale: { rotateScale(editSession) })
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                            withAnimation(.spring(duration: 0.35, bounce: 0.1)) { editPanelHeight = height }
                        }
                    EditActions(
                        session: editSession,
                        onCancel: { finishEditing(save: false) },
                        onDone: { finishEditing(save: true) }
                    )
                    .frame(height: Self.editActionsHeight)
                }
                .padding(.bottom, editBottomPadding)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            } else if controlsVisible, let current {
                ViewerBottomBar(
                    isFavorite: current.isFavorite,
                    canEdit: current.mediaType == .image && current.canPerform(.content),
                    isPreparingShare: isPreparingShare,
                    onShare: { share(current) },
                    onFavorite: { toggleFavorite(current) },
                    onEdit: { startEditing(current) },
                    onDelete: { delete(current) }
                )
                .padding(.bottom, bottomInset + 8)
                .transition(.opacity)
            }
        }
        // Down into the home indicator's strip, where Cancel and Done sit while editing.
        .ignoresSafeArea(.container, edges: .vertical)
        .animation(.easeInOut(duration: 0.2), value: controlsVisible)
        .animation(.spring(duration: 0.4, bounce: 0.1), value: editControls != nil)
    }

    private static let editActionsHeight: CGFloat = 40
    private static let editGap: CGFloat = 2
    /// Cancel and Done sit just above the home indicator, clear of the screen's rounded corners.
    private var editBottomPadding: CGFloat { max(bottomInset - 8, 8) }

    // MARK: Editing

    /// Where the photo goes while editing: centred in the space between the island's pill and the tool's controls.
    private var editArea: CGRect {
        let top = IslandSearch.islandTop(safeTop: topInset) + IslandSearch.islandSize.height + 14
        let bottom = screenSize.height - editBottomPadding - Self.editActionsHeight - Self.editGap - editPanelHeight - 12
        let inset: CGFloat = editSession?.tool == .crop ? 26 : 10
        return CGRect(x: inset, y: top, width: screenSize.width - inset * 2, height: max(80, bottom - top))
    }

    /// Opened from Edit in the grid's long-press callout: into the editor as soon as it's open.
    private func editIfAsked() {
        guard startsEditing, editSession == nil, !isClosing, let current, current.mediaType == .image, current.canPerform(.content) else { return }
        startEditing(current)
    }

    private func startEditing(_ asset: PHAsset) {
        isZoomed = false
        let session = EditSession(asset: asset)
        isEditLaidOut = false
        isLeavingEdit = false
        editSession = session
        Task { await session.load() }
        // A frame where it sits just as the viewer had it, then it moves up.
        DispatchQueue.main.async {
            withAnimation(.spring(duration: 0.42, bounce: 0.1)) { isEditLaidOut = true }
        }
    }

    private func finishEditing(save: Bool) {
        guard let session = editSession, !session.isSaving else { return }
        Task {
            if save, session.hasChanges {
                // Showing the crop, not the whole photo, as it goes back.
                session.tool = .adjust
                guard await session.save() else { return }
                await session.settle()
                refresh(session.asset, edited: true)
            } else if session.hasChanges {
                // Back to how it was, then back into place.
                session.tool = .adjust
                session.state = EditState()
                await session.settle()
            }
            isLeavingEdit = true
            withAnimation(.spring(duration: 0.4, bounce: 0.08)) {
                isEditLaidOut = false
            } completion: {
                editSession = nil
                isLeavingEdit = false
            }
        }
    }

    /// How much the photo needs to grow or shrink when turned a quarter, to fill the space it's in.
    private func rotateScale(_ session: EditSession) -> CGFloat {
        guard let preview = session.preview, preview.size.width > 0 else { return 1 }
        let aspect = preview.size.width / preview.size.height
        let now = EditCanvas.fit(aspect: aspect, in: editArea)
        let turned = EditCanvas.fit(aspect: 1 / aspect, in: editArea)
        return turned.height / now.width
    }

    private func share(_ asset: PHAsset) {
        guard !isPreparingShare else { return }
        isPreparingShare = true
        Task {
            if let url = try? await AssetExporter.exportFile(assetID: asset.localIdentifier) {
                shareItem = ShareItem(url: url)
            }
            isPreparingShare = false
        }
    }

    private func toggleFavorite(_ asset: PHAsset) {
        let id = asset.localIdentifier
        let favorite = !asset.isFavorite
        Task {
            try? await LibraryChanges.setFavorite(favorite, assetID: id)
            refresh(asset, edited: false)
        }
    }

    /// Photos asks the user to confirm. Once it's gone, close: the photo fades, since its cell now
    /// belongs to the next one.
    private func delete(_ asset: PHAsset) {
        let id = asset.localIdentifier
        Task {
            do {
                try await LibraryChanges.delete(assetID: id)
                close(toCell: false)
            } catch {
                // Cancelled in the confirmation, or it couldn't be deleted: stay put.
            }
        }
    }

    /// Picks up the library's latest copy of an asset after changing it.
    private func refresh(_ asset: PHAsset, edited: Bool) {
        let id = asset.localIdentifier
        if let fresh = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject {
            withAnimation { refreshed[id] = fresh }
        }
        if edited { revisions[id, default: 0] += 1 }
    }

    // MARK: Dragging up and down

    private func verticalSwipe(panelHeight: CGFloat) -> VerticalSwipeGesture {
        VerticalSwipeGesture(
            isEnabled: !isZoomed && !isClosing && !isEditing,
            // Up opens the details; down closes them, or closes the viewer.
            canBegin: { dy in dy < 0 ? infoProgress < 1 : true },
            onChanged: { translation in
                if dragMode == nil {
                    // The first update comes before any movement; wait to see which way it's going.
                    guard translation.height != 0 else { return }
                    dragMode = infoProgress > 0 || translation.height < 0 ? .details : .close
                    if dragMode == .close {
                        withAnimation(.easeInOut(duration: 0.15)) { showsControls = false }
                        heroOpacity = 1
                        heroRect = fittedRect
                    }
                }
                switch dragMode {
                case .details:
                    dragDetails(translation.height, panelHeight: panelHeight)
                case .close:
                    dragToClose(translation)
                case nil:
                    break
                }
            },
            onEnded: { translation, velocity in
                let mode = dragMode
                dragMode = nil
                infoDragStart = nil
                switch mode {
                case .details:
                    let open = velocity < -300 ? true : velocity > 300 ? false : infoProgress > 0.5
                    setInfo(open: open)
                case .close:
                    if translation.height > 90 || velocity > 600 {
                        close()
                    } else {
                        withAnimation(.spring(duration: 0.3, bounce: 0.15)) {
                            heroRect = fittedRect
                            backdrop = 1
                        } completion: {
                            if !isClosing { heroRect = nil }
                        }
                    }
                case nil:
                    break
                }
            }
        )
    }

    private func dragDetails(_ dy: CGFloat, panelHeight: CGFloat) {
        let start = infoDragStart ?? infoProgress
        if infoDragStart == nil {
            infoDragStart = start
            if start == 0 { withAnimation(.easeInOut(duration: 0.15)) { showsControls = false } }
        }
        infoProgress = min(max(start - dy / panelHeight, 0), 1)
    }

    /// The photo follows the finger and gets smaller the further down it goes; the black fades with it.
    private func dragToClose(_ translation: CGSize) {
        let down = max(0, translation.height)
        let scale = 1 - min(down / 900, 0.45)
        let base = fittedRect
        let size = CGSize(width: base.width * scale, height: base.height * scale)
        heroRect = CGRect(
            x: base.midX + translation.width - size.width / 2,
            y: base.midY + translation.height - size.height / 2,
            width: size.width,
            height: size.height
        )
        backdrop = 1 - min(down / 320, 1)
    }

    /// Pinching in on a photo that fits the screen: the black fades as it shrinks, and letting go
    /// small enough (or squeezing quickly) flies it back into its cell in the grid.
    private func pinchToClose(_ event: ZoomingImageView.PinchClose) {
        guard !isClosing, !isEditing else { return }
        switch event {
        case .changed(let scale):
            if scale < 0.98, showsControls {
                withAnimation(.easeInOut(duration: 0.15)) { showsControls = false }
            }
            backdrop = Double(min(max((scale - 0.5) / 0.5, 0), 1))
        case .ended(let scale, let velocity, let frame):
            if scale < 0.85 || (scale < 0.98 && velocity < -0.8) {
                heroOpacity = 1
                heroRect = frame
                close()
            } else {
                withAnimation(.easeOut(duration: 0.2)) { backdrop = 1 }
            }
        }
    }

    private func setInfo(open: Bool) {
        withAnimation(.spring(duration: 0.35, bounce: 0.1)) { infoProgress = open ? 1 : 0 }
    }
}
