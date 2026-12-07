import CoreImage
import Photos
import SwiftUI
import UIKit

/// The tools picked from the pill at the top while editing.
enum EditTool: String, CaseIterable, Identifiable {
    case adjust, filters, crop, annotate

    var id: Self { self }

    var title: String {
        switch self {
        case .adjust: "Adjust"
        case .filters: "Filters"
        case .crop: "Crop"
        case .annotate: "Annotate"
        }
    }

    var symbol: String {
        switch self {
        case .adjust: "slider.horizontal.3"
        case .filters: "camera.filters"
        case .crop: "crop.rotate"
        case .annotate: "pencil.tip.crop.circle"
        }
    }
}

enum CropAspect: CaseIterable, Identifiable {
    case free, original, square, fourFive, sixteenNine

    var id: Self { self }

    var title: String {
        switch self {
        case .free: "Free"
        case .original: "Original"
        case .square: "Square"
        case .fourFive: "4:5"
        case .sixteenNine: "16:9"
        }
    }

    /// Width over height in pixels, turned to match the photo (16:9 on a tall photo is 9:16).
    func ratio(for photo: CGSize) -> CGFloat? {
        let wanted: CGFloat
        switch self {
        case .free: return nil
        case .original: return photo.width / photo.height
        case .square: return 1
        case .fourFive: wanted = 4 / 5
        case .sixteenNine: wanted = 16 / 9
        }
        let tall = photo.height > photo.width
        return tall == (wanted < 1) ? wanted : 1 / wanted
    }
}

enum EditStyle {
    static let accent = Color(red: 0.50, green: 0.96, blue: 0.89)
}

/// One photo being edited: what's been changed, and the preview of it.
@Observable
final class EditSession {
    let asset: PHAsset

    var state = EditState() {
        didSet { if state != oldValue { scheduleRender() } }
    }

    var tool: EditTool = .adjust {
        didSet {
            guard tool != oldValue else { return }
            scheduleRender()
            if tool == .filters { makeThumbnails() }
        }
    }

    /// The setting the Adjust ruler moves, named in the pill.
    var adjustSetting: AdjustSetting = .exposure
    /// While the island is held: the photo as it was, to compare.
    var showsOriginal = false {
        didSet { if showsOriginal != oldValue { scheduleRender() } }
    }

    /// The photo with the edits, minus the annotations (drawn live on top), and uncropped while cropping.
    private(set) var preview: UIImage?
    /// The edits `preview` was rendered with.
    private(set) var previewState: EditState?
    /// The photo's size, upright, before turning or cropping.
    private(set) var sourceSize: CGSize
    private(set) var thumbnails: [PhotoFilter: UIImage] = [:]
    private(set) var isSaving = false
    var saveFailed = false

    // Annotate
    var drawKind: Annotation.Kind = .pen
    // With an annotation selected, changing these changes it too.
    var drawColor = RGBA.palette[0] {
        didSet { updateSelected { $0.color = drawColor } }
    }
    var drawWidth = 0.012 {
        didSet { updateSelected { $0.width = drawWidth } }
    }
    var drawSoftness = 0.0 {
        didSet { updateSelected { $0.softness = drawSoftness } }
    }
    /// Picking out annotations already drawn (to move, restyle or delete), rather than drawing.
    var isSelecting = false {
        didSet { if isSelecting { isErasing = false } else { selectedID = nil } }
    }
    /// Rubbing out annotations: any the finger passes over go.
    var isErasing = false {
        didSet { if isErasing { isSelecting = false } }
    }
    /// The annotations as they were before each change (drawing, moving, erasing, deleting), for Undo.
    var annotationHistory: [[Annotation]] = []

    /// Remembers the annotations as they are, so Undo can bring them back.
    func checkpointAnnotations() {
        annotationHistory.append(state.annotations)
        if annotationHistory.count > 50 { annotationHistory.removeFirst() }
    }

    func undoAnnotations() {
        guard let last = annotationHistory.popLast() else { return }
        withAnimation(.snappy) {
            state.annotations = last
            if let selectedID, !last.contains(where: { $0.id == selectedID }) { self.selectedID = nil }
        }
    }
    /// The annotation picked while selecting. The colour and sliders take on its look.
    var selectedID: UUID? {
        didSet {
            guard selectedID != oldValue, let selected else { return }
            drawColor = selected.color
            drawWidth = selected.width
            drawSoftness = selected.softness
        }
    }
    var selected: Annotation? {
        selectedID.flatMap { id in state.annotations.first { $0.id == id } }
    }

    private func updateSelected(_ change: (inout Annotation) -> Void) {
        guard let selectedID, let index = state.annotations.firstIndex(where: { $0.id == selectedID }) else { return }
        var annotation = state.annotations[index]
        change(&annotation)
        if annotation != state.annotations[index] { state.annotations[index] = annotation }
    }

    /// The selected annotation if there is one, otherwise every annotation.
    func deleteAnnotations() {
        guard !state.annotations.isEmpty else { return }
        checkpointAnnotations()
        withAnimation(.snappy) {
            if let selectedID {
                state.annotations.removeAll { $0.id == selectedID }
                self.selectedID = nil
            } else {
                state.annotations.removeAll()
            }
        }
    }
    /// The line or shape being drawn right now.
    var drawing: Annotation?

    // Crop
    var cropAspect: CropAspect = .free
    /// The quick turn when rotating, in degrees, and how much the photo shrinks or grows as it
    /// turns, so it still fits.
    private(set) var spin: Double = 0
    private(set) var spinScale: CGFloat = 1

    @ObservationIgnored private var source: CIImage?
    @ObservationIgnored private var thumbnailSource: CIImage?
    @ObservationIgnored private var isRendering = false
    @ObservationIgnored private var thumbnailState: EditState?

    init(asset: PHAsset) {
        self.asset = asset
        sourceSize = CGSize(width: max(asset.pixelWidth, 1), height: max(asset.pixelHeight, 1))
    }

    var hasChanges: Bool { !state.isIdentity }

    /// What the preview should be rendered from.
    private var renderState: EditState {
        if showsOriginal { return EditState() }
        var key = state
        key.annotations = []
        if tool == .crop { key.crop = EditState.wholeCrop }
        return key
    }

    var isPreviewCurrent: Bool { previewState == renderState }

    /// The turned photo's size, before cropping.
    var turnedSize: CGSize { EditGeometry.turned(sourceSize, turns: state.turns) }

    // MARK: Preview

    func load() async {
        var last: UIImage?
        for await image in ImageLoader.images(for: asset, targetSize: CGSize(width: 1600, height: 1600), contentMode: .aspectFit) {
            last = image
        }
        guard let last, let cgImage = last.cgImage else { return }
        let image = CIImage(cgImage: cgImage).oriented(CGImagePropertyOrientation(last.imageOrientation))
        let upright = image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
        source = upright
        sourceSize = upright.extent.size
        let scale = 220 / max(upright.extent.width, upright.extent.height)
        thumbnailSource = upright.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        scheduleRender()
        if tool == .filters { makeThumbnails() }
    }

    /// Renders off the main thread. While one render runs, changes pile up and the newest is
    /// rendered next, so dragging a slider never queues up stale frames.
    private func scheduleRender() {
        guard let source, !isRendering else { return }
        let key = renderState
        guard key != previewState else { return }
        isRendering = true
        let boxed = Unchecked(value: source)
        Task {
            let image = await Task.detached(priority: .userInitiated) {
                Unchecked(value: EditRenderer.cgImage(EditRenderer.render(boxed.value, key)))
            }.value.value
            isRendering = false
            if let image {
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    preview = UIImage(cgImage: image)
                    previewState = key
                    // A turn's quick spin ends once the turned photo is here to take its place.
                    if spin != 0, key.quarterTurns == state.quarterTurns {
                        spin = 0
                        spinScale = 1
                    }
                }
            }
            scheduleRender()
        }
    }

    /// Waits (briefly) for the preview to catch up with the latest change.
    func settle() async {
        for _ in 0..<60 where !isPreviewCurrent {
            try? await Task.sleep(for: .milliseconds(16))
        }
    }

    private func makeThumbnails() {
        guard let thumbnailSource else { return }
        var base = state
        base.annotations = []
        base.filter = nil
        base.filterAmount = 1
        guard base != thumbnailState else { return }
        thumbnailState = base
        let boxed = Unchecked(value: thumbnailSource)
        Task {
            let result = await Task.detached(priority: .userInitiated) { () -> Unchecked<(CGImage?, [PhotoFilter: CGImage])> in
                var images: [PhotoFilter: CGImage] = [:]
                for filter in PhotoFilter.allCases {
                    var state = base
                    state.filter = filter
                    if let image = EditRenderer.cgImage(EditRenderer.render(boxed.value, state)) {
                        images[filter] = image
                    }
                }
                return Unchecked(value: (EditRenderer.cgImage(EditRenderer.render(boxed.value, base)), images))
            }.value.value
            originalThumb = result.0.map { UIImage(cgImage: $0) }
            thumbnails = result.1.mapValues { UIImage(cgImage: $0) }
        }
    }

    /// The thumbnail for "Original" in the filter strip.
    private(set) var originalThumb: UIImage?

    // MARK: Crop and rotate

    /// Turns the photo a quarter to the left: a quick spin, then the turned photo takes its place.
    /// `scale` is how much bigger or smaller it needs to be once turned to fill the same space.
    func rotate(scale: CGFloat) {
        guard spin == 0 else { return }
        withAnimation(.easeInOut(duration: 0.24)) {
            spin = -90
            spinScale = scale
        } completion: { [self] in
            state.quarterTurns += 1
            state.crop = EditGeometry.turnLeft(state.crop)
            if let ratio = cropAspect.ratio(for: turnedSize), cropAspect == .original {
                setCrop(aspect: ratio)
            }
        }
    }

    func setAspect(_ aspect: CropAspect) {
        cropAspect = aspect
        if let ratio = aspect.ratio(for: turnedSize) { setCrop(aspect: ratio) }
    }

    /// As big as fits, keeping the crop's centre where it was.
    private func setCrop(aspect ratio: CGFloat) {
        let size = turnedSize
        // Width over height, in fractions of the turned photo.
        let fraction = ratio * size.height / size.width
        var width: CGFloat = 1
        var height = width / fraction
        if height > 1 {
            height = 1
            width = fraction
        }
        let centre = CGPoint(x: state.crop.midX, y: state.crop.midY)
        let x = min(max(centre.x - width / 2, 0), 1 - width)
        let y = min(max(centre.y - height / 2, 0), 1 - height)
        withAnimation(.spring(duration: 0.3, bounce: 0.1)) {
            state.crop = CGRect(x: x, y: y, width: width, height: height)
        }
    }

    /// The crop's width over height in fractions of the turned photo, when an aspect is locked.
    var lockedFraction: CGFloat? {
        cropAspect.ratio(for: turnedSize).map { $0 * turnedSize.height / turnedSize.width }
    }

    /// Every edit undone.
    func revertAll() {
        cropAspect = .free
        withAnimation(.spring(duration: 0.3, bounce: 0.1)) { state = EditState() }
    }

    func resetCrop() {
        cropAspect = .free
        withAnimation(.spring(duration: 0.3, bounce: 0.1)) {
            state.crop = EditState.wholeCrop
            state.quarterTurns = 0
        }
    }

    // MARK: Saving

    func save() async -> Bool {
        isSaving = true
        defer { isSaving = false }
        do {
            try await EditSaver.save(assetID: asset.localIdentifier, state: state)
            ImageLoader.forget(asset)
            return true
        } catch {
            saveFailed = true
            return false
        }
    }
}

// MARK: The photo being edited

/// The photo while editing, centred in `area`: the space between the top pill and the tool's
/// controls once edit mode has opened, or the whole screen (just where the viewer had it) while
/// opening and closing.
struct EditCanvas: View {
    let session: EditSession
    let area: CGRect
    let screenPixels: CGSize

    var body: some View {
        let rect = imageRect
        content(size: rect.size)
            .frame(width: rect.width, height: rect.height)
            .rotationEffect(.degrees(session.spin))
            .scaleEffect(session.spinScale)
            .position(x: rect.midX, y: rect.midY)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var aspect: CGFloat {
        if let preview = session.preview, preview.size.height > 0 {
            return preview.size.width / preview.size.height
        }
        return session.sourceSize.width / session.sourceSize.height
    }

    var imageRect: CGRect { Self.fit(aspect: aspect, in: area) }

    static func fit(aspect: CGFloat, in area: CGRect) -> CGRect {
        guard aspect > 0, area.width > 0, area.height > 0 else { return area }
        let width = min(area.width, area.height * aspect)
        let height = width / aspect
        return CGRect(
            x: area.midX - width / 2,
            y: area.midY - height / 2,
            width: width,
            height: height
        )
    }

    @ViewBuilder private func content(size: CGSize) -> some View {
        ZStack {
            if let preview = session.preview {
                Image(uiImage: preview).resizable()
            } else {
                AssetImage(asset: session.asset, targetSize: screenPixels, contentMode: .aspectFit, placeholder: .clear)
            }
            AnnotationLayer(session: session, size: size)
            if session.tool == .crop, !session.showsOriginal, session.spin == 0, session.isPreviewCurrent {
                CropOverlay(session: session, size: size)
            }
        }
        // Hold the photo to see it as it was (where touching it doesn't draw or crop).
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    guard !session.showsOriginal else { return }
                    session.showsOriginal = true
                    UIImpactFeedbackGenerator(style: .soft).impactOccurred()
                }
                .onEnded { _ in session.showsOriginal = false },
            isEnabled: session.tool == .adjust || session.tool == .filters
        )
    }
}

/// The annotations, drawn live over the preview, and (with Annotate picked) drawing new ones, or
/// picking out ones already drawn to move them.
private struct AnnotationLayer: View {
    let session: EditSession
    let size: CGSize

    /// While moving a selected annotation: how it was when the drag began.
    @State private var moving: Annotation?
    @State private var dragBegan = false
    /// Where the eraser is, while rubbing.
    @State private var eraserPoint: CGPoint?

    private struct Placement {
        let turns: Int
        let crop: CGRect
        let shortSide: CGFloat
    }

    var body: some View {
        // Placed the way the preview underneath was rendered, so they never slip while it catches up.
        let shown = session.previewState ?? session.state
        let shownSource = EditGeometry.turned(session.sourceSize, turns: shown.turns)
        let pointsPerPixel = size.width / max(shownSource.width * shown.crop.width, 1)
        let placement = Placement(
            turns: shown.turns,
            crop: shown.crop,
            shortSide: min(session.sourceSize.width, session.sourceSize.height) * pointsPerPixel
        )
        let annotations = session.showsOriginal ? [] : session.state.annotations + [session.drawing].compactMap { $0 }
        let selectedID = session.isSelecting ? session.selectedID : nil

        Canvas { context, _ in
            for annotation in annotations {
                let width = annotation.width * placement.shortSide
                let path = viewPath(annotation, placement)
                let style = StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)
                if annotation.softness > 0 {
                    context.drawLayer { layer in
                        layer.addFilter(.blur(radius: width * annotation.softness * 0.8))
                        layer.stroke(path, with: .color(annotation.color.color), style: style)
                    }
                } else {
                    context.stroke(path, with: .color(annotation.color.color), style: style)
                }
                if annotation.id == selectedID {
                    let box = path.boundingRect.insetBy(dx: -(width / 2 + 8), dy: -(width / 2 + 8))
                    let outline = Path(roundedRect: box, cornerRadius: 8)
                    context.stroke(outline, with: .color(.black.opacity(0.5)), style: StrokeStyle(lineWidth: 3))
                    context.stroke(outline, with: .color(EditStyle.accent), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                }
            }
        }
        .overlay {
            if let eraserPoint {
                let diameter = eraserReach(placement) * 2
                Circle()
                    .fill(.white.opacity(0.18))
                    .overlay { Circle().strokeBorder(.white, lineWidth: 1.5) }
                    .shadow(color: .black.opacity(0.5), radius: 2)
                    .frame(width: diameter, height: diameter)
                    .position(eraserPoint)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .contentShape(Rectangle())
        .allowsHitTesting(session.tool == .annotate)
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    if session.isErasing {
                        erase(value, placement)
                    } else if session.isSelecting {
                        select(value, placement)
                    } else {
                        draw(value, placement)
                    }
                }
                .onEnded { _ in
                    if !session.isSelecting, !session.isErasing, let drawing = session.drawing {
                        // A tap with a shape tool would leave an invisible shape.
                        if drawing.kind == .pen || drawing.points.count > 1 {
                            session.checkpointAnnotations()
                            session.state.annotations.append(drawing)
                        }
                    }
                    session.drawing = nil
                    moving = nil
                    dragBegan = false
                    withAnimation(.easeOut(duration: 0.15)) { eraserPoint = nil }
                },
            isEnabled: session.tool == .annotate
        )
    }

    private func viewPath(_ annotation: Annotation, _ placement: Placement) -> Path {
        Path(annotation.path(lineWidth: annotation.width * placement.shortSide) { point in
            let p = EditGeometry.toOutput(point, turns: placement.turns, crop: placement.crop)
            return CGPoint(x: p.x * size.width, y: p.y * size.height)
        })
    }

    private func draw(_ value: DragGesture.Value, _ placement: Placement) {
        let point = original(value.location, placement)
        if var drawing = session.drawing {
            if drawing.kind == .pen {
                drawing.points.append(point)
            } else {
                drawing.points = [drawing.points[0], point]
            }
            session.drawing = drawing
        } else {
            session.drawing = Annotation(
                kind: session.drawKind,
                points: [point],
                color: session.drawColor,
                width: session.drawWidth,
                softness: session.drawSoftness
            )
        }
    }

    /// The first touch picks whatever's under the finger (the topmost, generously), or nothing;
    /// dragging then moves it.
    private func select(_ value: DragGesture.Value, _ placement: Placement) {
        if !dragBegan {
            dragBegan = true
            let hit = session.state.annotations.last { annotation in
                let path = viewPath(annotation, placement)
                let reach = max(annotation.width * placement.shortSide + 24, 32)
                let outline = path.strokedPath(StrokeStyle(lineWidth: reach, lineCap: .round, lineJoin: .round))
                let inside = (annotation.kind == .rectangle || annotation.kind == .oval) && path.contains(value.startLocation)
                return inside || outline.contains(value.startLocation)
            }
            if hit?.id != session.selectedID {
                withAnimation(.snappy(duration: 0.2)) { session.selectedID = hit?.id }
                if hit != nil { UISelectionFeedbackGenerator().selectionChanged() }
            }
            moving = hit
            if hit != nil { session.checkpointAnnotations() }
        }
        guard let moving, let index = session.state.annotations.firstIndex(where: { $0.id == moving.id }) else { return }
        let start = original(value.startLocation, placement, clamped: false)
        let now = original(value.location, placement, clamped: false)
        let dx = now.x - start.x, dy = now.y - start.y
        session.state.annotations[index].points = moving.points.map { CGPoint(x: $0.x + dx, y: $0.y + dy) }
    }

    /// How far from the finger the eraser reaches: a little more than a medium pen.
    private func eraserReach(_ placement: Placement) -> CGFloat {
        max(placement.shortSide * 0.03, 14)
    }

    /// Removes every annotation the eraser touches along the way (whole annotations, like
    /// Undo would, so nothing is left half-drawn).
    private func erase(_ value: DragGesture.Value, _ placement: Placement) {
        eraserPoint = value.location
        let reach = eraserReach(placement)
        let touched = session.state.annotations.filter { annotation in
            let path = viewPath(annotation, placement)
            let outline = path.strokedPath(StrokeStyle(lineWidth: annotation.width * placement.shortSide + reach * 2, lineCap: .round, lineJoin: .round))
            return outline.contains(value.location)
        }
        guard !touched.isEmpty else { return }
        // One Undo brings back everything rubbed out in one go.
        if !dragBegan {
            dragBegan = true
            session.checkpointAnnotations()
        }
        let ids = Set(touched.map(\.id))
        withAnimation(.easeOut(duration: 0.2)) {
            session.state.annotations.removeAll { ids.contains($0.id) }
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    private func original(_ location: CGPoint, _ placement: Placement, clamped: Bool = true) -> CGPoint {
        var p = CGPoint(x: location.x / max(size.width, 1), y: location.y / max(size.height, 1))
        if clamped { p = CGPoint(x: min(max(p.x, 0), 1), y: min(max(p.y, 0), 1)) }
        return EditGeometry.toOriginal(p, turns: placement.turns, crop: placement.crop)
    }
}

/// The crop frame over the whole photo: drag a corner to resize, inside to move. Outside it is dimmed.
private struct CropOverlay: View {
    let session: EditSession
    let size: CGSize

    @State private var dragStart: CGRect?

    private enum Corner: CaseIterable {
        case topLeft, topRight, bottomLeft, bottomRight
        var isLeft: Bool { self == .topLeft || self == .bottomLeft }
        var isTop: Bool { self == .topLeft || self == .topRight }
    }

    private static let minimum: CGFloat = 0.08

    var body: some View {
        let crop = session.state.crop
        let rect = CGRect(
            x: crop.minX * size.width, y: crop.minY * size.height,
            width: crop.width * size.width, height: crop.height * size.height
        )
        ZStack(alignment: .topLeading) {
            Path { path in
                path.addRect(CGRect(origin: .zero, size: size))
                path.addRect(rect)
            }
            .fill(.black.opacity(0.6), style: FillStyle(eoFill: true))
            .allowsHitTesting(false)

            // Thirds.
            Path { path in
                for i in 1...2 {
                    let x = rect.minX + rect.width * CGFloat(i) / 3
                    let y = rect.minY + rect.height * CGFloat(i) / 3
                    path.move(to: CGPoint(x: x, y: rect.minY))
                    path.addLine(to: CGPoint(x: x, y: rect.maxY))
                    path.move(to: CGPoint(x: rect.minX, y: y))
                    path.addLine(to: CGPoint(x: rect.maxX, y: y))
                }
            }
            .stroke(.white.opacity(0.35), lineWidth: 0.5)
            .allowsHitTesting(false)

            Rectangle()
                .strokeBorder(.white, lineWidth: 1.5)
                .contentShape(Rectangle())
                .frame(width: rect.width, height: rect.height)
                .offset(x: rect.minX, y: rect.minY)
                .gesture(move)

            ForEach(Corner.allCases, id: \.self) { corner in
                handle(corner)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                    .offset(
                        x: (corner.isLeft ? rect.minX : rect.maxX) - 22,
                        y: (corner.isTop ? rect.minY : rect.maxY) - 22
                    )
                    .gesture(resize(corner))
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }

    /// An L along the corner.
    private func handle(_ corner: Corner) -> some View {
        Path { path in
            let x: CGFloat = corner.isLeft ? 22 : 22
            let y: CGFloat = 22
            let dx: CGFloat = corner.isLeft ? 18 : -18
            let dy: CGFloat = corner.isTop ? 18 : -18
            path.move(to: CGPoint(x: x + dx, y: y))
            path.addLine(to: CGPoint(x: x, y: y))
            path.addLine(to: CGPoint(x: x, y: y + dy))
        }
        .offset(x: corner.isLeft ? 1.5 : -1.5, y: corner.isTop ? 1.5 : -1.5)
        .stroke(.white, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
        .shadow(color: .black.opacity(0.4), radius: 2)
    }

    private var move: some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { value in
                let start = dragStart ?? session.state.crop
                dragStart = start
                let x = min(max(start.minX + value.translation.width / size.width, 0), 1 - start.width)
                let y = min(max(start.minY + value.translation.height / size.height, 0), 1 - start.height)
                session.state.crop.origin = CGPoint(x: x, y: y)
            }
            .onEnded { _ in dragStart = nil }
    }

    private func resize(_ corner: Corner) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                let start = dragStart ?? session.state.crop
                dragStart = start
                // The opposite corner stays put.
                let anchor = CGPoint(x: corner.isLeft ? start.maxX : start.minX, y: corner.isTop ? start.maxY : start.minY)
                let moved = CGPoint(
                    x: min(max((corner.isLeft ? start.minX : start.maxX) + value.translation.width / size.width, 0), 1),
                    y: min(max((corner.isTop ? start.minY : start.maxY) + value.translation.height / size.height, 0), 1)
                )
                var width = max(abs(moved.x - anchor.x), Self.minimum)
                var height = max(abs(moved.y - anchor.y), Self.minimum)
                if let fraction = session.lockedFraction {
                    if width / height > fraction { width = height * fraction } else { height = width / fraction }
                    let room = CGSize(
                        width: corner.isLeft ? anchor.x : 1 - anchor.x,
                        height: corner.isTop ? anchor.y : 1 - anchor.y
                    )
                    let shrink = min(1, room.width / width, room.height / height)
                    width *= shrink
                    height *= shrink
                }
                width = min(width, corner.isLeft ? anchor.x : 1 - anchor.x)
                height = min(height, corner.isTop ? anchor.y : 1 - anchor.y)
                session.state.crop = CGRect(
                    x: corner.isLeft ? anchor.x - width : anchor.x,
                    y: corner.isTop ? anchor.y - height : anchor.y,
                    width: width,
                    height: height
                )
            }
            .onEnded { _ in dragStart = nil }
    }
}

