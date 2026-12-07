import CoreLocation
import Photos
import SwiftUI

/// A quick look at a photo's details, shown in a callout when its grid cell is long-pressed.
struct PhotoInfoPopover: View {
    let asset: PHAsset
    /// Shows Copy and Delete buttons at the bottom when set.
    var onDelete: (() -> Void)? = nil
    /// After Copy has put the photo on the clipboard.
    var onCopied: () -> Void = {}
    /// Opens the photo in the editor. Shown between Copy and Delete for photos that can be edited.
    var onEdit: (() -> Void)? = nil
    /// Once the file's details have been read, and so the popover is its final size.
    var onLoaded: () -> Void = {}

    @State private var details: PhotoDetails?
    @State private var place: String?
    @State private var copyState = CopyState.idle

    private enum CopyState { case idle, copying, copied, failed }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let date = asset.creationDate {
                HStack(alignment: .firstTextBaseline) {
                    Text(date, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day().year())
                        .font(.avenir(size: 15, weight: .semibold))
                    Spacer(minLength: 8)
                    Text(date, format: .dateTime.hour().minute())
                        .font(.avenir(size: 12.5))
                        .foregroundStyle(.white.opacity(0.55))
                }
                .lineLimit(1)
                .padding(.horizontal, 2)

                Rectangle()
                    .fill(.white.opacity(0.16))
                    .frame(height: 0.5)
                    .padding(.top, 12)
            }

            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 0) {
                    row("camera", details?.camera ?? (asset.mediaType == .video ? "Video" : "Photo"))
                    Spacer(minLength: 8)
                    if let format = details?.format {
                        Text(format.uppercased())
                            .font(.avenir(size: 10, weight: .medium))
                            .tracking(0.6)
                            .foregroundStyle(.white.opacity(0.75))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.white.opacity(0.28), lineWidth: 1))
                    }
                }
                row(asset.mediaType == .video ? "video" : "photo", sizeLine)
                // Held open from the start while the place is looked up, so the callout is its final
                // height when it first appears.
                if asset.location != nil {
                    row("mappin.and.ellipse", place ?? " ")
                        .opacity(place == nil ? 0 : 1)
                        .animation(.easeOut(duration: 0.2), value: place)
                }
                if asset.isFavorite {
                    row("heart.fill", "Favorite")
                }
            }
            .padding(.horizontal, 2)
            .padding(.top, 12)

            // Screenshots, downloads and the like record no camera settings: no gauges for them.
            if asset.mediaType == .image, details?.hasCameraSettings == true {
                MiniGaugeRow(details: details)
                    .padding(.top, 14)
            }

            if let onDelete {
                Rectangle()
                    .fill(.white.opacity(0.16))
                    .frame(height: 0.5)
                    .padding(.top, 14)
                HStack(spacing: 0) {
                    Button(action: copy) {
                        action(copySymbol, copyTitle)
                            .foregroundStyle(copyState == .failed ? .white.opacity(0.55) : .white)
                    }
                    .disabled(copyState == .copying || copyState == .copied)
                    if let onEdit, asset.mediaType == .image, asset.canPerform(.content) {
                        Rectangle()
                            .fill(.white.opacity(0.16))
                            .frame(width: 0.5, height: 22)
                        Button(action: onEdit) {
                            action("slider.horizontal.3", "Edit")
                                .foregroundStyle(.white)
                        }
                    }
                    Rectangle()
                        .fill(.white.opacity(0.16))
                        .frame(width: 0.5, height: 22)
                    Button(role: .destructive, action: onDelete) {
                        action("trash", "Delete")
                            .foregroundStyle(Color(red: 1, green: 0.36, blue: 0.33))
                    }
                }
                .buttonStyle(.plain)
                .padding(.top, 4)
                .padding(.bottom, -6)
                .sensoryFeedback(.success, trigger: copyState) { _, new in new == .copied }
            }
        }
        .padding(16)
        .frame(width: 284, alignment: .leading)
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .task(id: asset.localIdentifier) {
            details = await PhotoDetails.load(assetID: asset.localIdentifier)
            onLoaded()
        }
        .task(id: asset.localIdentifier) {
            guard let location = asset.location else { return }
            let marks = try? await CLGeocoder().reverseGeocodeLocation(location)
            // City and state; the country is left off so it fits on one line.
            place = marks?.first.map { mark in
                [mark.locality, mark.administrativeArea ?? mark.country].compactMap { $0 }.joined(separator: ", ")
            }
        }
    }

    /// One of the buttons along the bottom, each taking an equal share of the width.
    private func action(_ symbol: String, _ title: String) -> some View {
        HStack(spacing: 7) {
            ZStack {
                if copyState == .copying, symbol == copySymbol {
                    ProgressView().controlSize(.mini).tint(.white)
                } else {
                    Image(systemName: symbol)
                        .font(.system(size: 13, weight: .semibold))
                        .contentTransition(.symbolEffect(.replace))
                }
            }
            .frame(width: 16)
            Text(title)
                .font(.avenir(size: 14, weight: .semibold))
                .contentTransition(.opacity)
        }
        .frame(maxWidth: .infinity, minHeight: 40)
        .contentShape(Rectangle())
    }

    private var copySymbol: String {
        switch copyState {
        case .copied: "checkmark"
        case .failed: "exclamationmark.triangle"
        default: "doc.on.doc"
        }
    }

    private var copyTitle: String {
        switch copyState {
        case .copying: "Copying…"
        case .copied: "Copied"
        case .failed: "Couldn't Copy"
        case .idle: "Copy"
        }
    }

    private func copy() {
        withAnimation(.easeOut(duration: 0.15)) { copyState = .copying }
        Task {
            do {
                try await Clipboard.copy(asset)
                withAnimation(.easeOut(duration: 0.2)) { copyState = .copied }
                // A moment to see it worked, then out of the way.
                try? await Task.sleep(for: .milliseconds(650))
                onCopied()
            } catch {
                withAnimation(.easeOut(duration: 0.2)) { copyState = .failed }
            }
        }
    }

    /// "12 MP · 4032 × 3024 · 2.4 MB", or for a video its length instead of megapixels.
    private var sizeLine: String {
        var parts = ["\(asset.pixelWidth) × \(asset.pixelHeight)"]
        if asset.mediaType == .video {
            parts.insert(Duration.seconds(asset.duration).formatted(.time(pattern: .minuteSecond)), at: 0)
        } else {
            let megapixels = Double(asset.pixelWidth * asset.pixelHeight) / 1_000_000
            parts.insert("\(megapixels.formatted(.number.precision(.fractionLength(0...1)))) MP", at: 0)
        }
        if let size = details?.fileSize {
            parts.append(size.formatted(.byteCount(style: .file)))
        }
        return parts.joined(separator: " · ")
    }

    private func row(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.5))
                .frame(width: 16)
            Text(text)
                .font(.avenir(size: 13))
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }
}

/// The long-press callout: the details on smoked glass, with an arrow whose tip touches the photo
/// that was pressed. Sits above the photo, or below it when there isn't room above.
///
/// Drawn by hand rather than as a system popover, whose own heavy glass can't be turned down. It's
/// laid out once unseen first, so which side it opens on, and the arrow tip it grows from, are
/// settled before any of it shows.
struct PhotoInfoCallout: View {
    let asset: PHAsset
    /// The pressed photo, in this view's coordinates.
    let target: CGRect
    /// Space to keep clear at the top and bottom (status bar, island, home indicator).
    let insets: EdgeInsets
    let onClose: () -> Void
    var onEdit: (() -> Void)? = nil
    var onDelete: (() -> Void)? = nil

    /// The callout's body, without the arrow, once measured.
    @State private var size: CGSize?
    /// Decided once it's loaded and measured, then kept, so it never flips while open.
    @State private var pointsDown: Bool?
    @State private var isLoaded = false
    @State private var isShown = false

    private static let arrow = CGSize(width: 22, height: 10)
    private static let margin: CGFloat = 10

    var body: some View {
        GeometryReader { proxy in
            let bounds = proxy.size
            let box = size ?? CGSize(width: 284, height: 260)
            let down = pointsDown ?? true
            let x = min(max(target.midX - box.width / 2, Self.margin), bounds.width - box.width - Self.margin)
            let y = down ? target.minY - Self.arrow.height - box.height : target.maxY
            let arrowX = min(max(target.midX - x, 26), box.width - 26)
            let shape = CalloutShape(arrowX: arrowX, pointsDown: down, arrow: Self.arrow, radius: 22)
            let fullHeight = box.height + Self.arrow.height
            // The arrow's tip, as a fraction of the whole callout, for it to grow out of.
            let anchor = UnitPoint(x: arrowX / box.width, y: down ? 1 : 0)

            ZStack(alignment: .topLeading) {
                // A tap anywhere else closes it, and that tap does nothing else.
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onClose)
                    .gesture(DragGesture(minimumDistance: 0).onEnded { _ in onClose() })

                PhotoInfoPopover(asset: asset, onDelete: onDelete, onCopied: onClose, onEdit: onEdit) {
                    isLoaded = true
                    settle(bounds: bounds)
                }
                    .padding(down ? .bottom : .top, Self.arrow.height)
                    .background {
                        ZStack {
                            BackdropBlur(radius: 10)
                            Color(red: 0.23, green: 0.21, blue: 0.20).opacity(0.72)
                        }
                        .clipShape(shape)
                        .overlay {
                            shape.stroke(.white.opacity(0.14), lineWidth: 0.5)
                        }
                        .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
                        .shadow(color: .black.opacity(0.6), radius: 30, y: 14)
                    }
                    .onGeometryChange(for: CGSize.self) { proxy in
                        CGSize(width: proxy.size.width, height: proxy.size.height - Self.arrow.height)
                    } action: { measured in
                        size = measured
                        settle(bounds: bounds)
                    }
                    .frame(height: fullHeight, alignment: .top)
                    .scaleEffect(isShown ? 1 : 0.5, anchor: anchor)
                    .opacity(isShown ? 1 : 0)
                    .offset(x: x, y: y)
                    .accessibilityAddTraits(.isModal)
            }
        }
    }

    /// Once it's both measured and loaded (whether it has gauges changes its height), picks its
    /// side and shows it.
    private func settle(bounds: CGSize) {
        guard pointsDown == nil, isLoaded, let size else { return }
        pointsDown = Self.pointsDownward(body: size, target: target, bounds: bounds, insets: insets)
        // Next frame, once it's been placed on the side just decided.
        Task { @MainActor in
            withAnimation(.spring(duration: 0.32, bounce: 0.22)) { isShown = true }
        }
    }

    /// Above the photo if it fits there; otherwise below, if that fits; otherwise above anyway.
    private static func pointsDownward(body: CGSize, target: CGRect, bounds: CGSize, insets: EdgeInsets) -> Bool {
        let fitsAbove = target.minY - arrow.height - body.height >= insets.top + margin
        let fitsBelow = target.maxY + arrow.height + body.height <= bounds.height - insets.bottom - margin
        return fitsAbove || !fitsBelow
    }
}

/// A rounded rectangle with an arrow on its top or bottom edge. The arrow sits outside `rect`'s
/// body: the body is `rect` less the arrow's height on that side.
private struct CalloutShape: Shape {
    var arrowX: CGFloat
    var pointsDown: Bool
    var arrow: CGSize
    var radius: CGFloat

    func path(in rect: CGRect) -> Path {
        var body = rect
        if pointsDown { body.size.height -= arrow.height } else { body.origin.y += arrow.height; body.size.height -= arrow.height }
        var path = Path(roundedRect: body, cornerRadius: radius, style: .continuous)

        let half = arrow.width / 2
        let x = rect.minX + arrowX
        let base = pointsDown ? body.maxY : body.minY
        let tip = pointsDown ? rect.maxY : rect.minY
        var triangle = Path()
        // Softened where it meets the body and at the tip.
        triangle.move(to: CGPoint(x: x - half - 4, y: base))
        triangle.addQuadCurve(to: CGPoint(x: x - half + 3, y: base + (tip - base) * 0.25), control: CGPoint(x: x - half, y: base))
        triangle.addLine(to: CGPoint(x: x - 2, y: tip - (tip - base) * 0.12))
        triangle.addQuadCurve(to: CGPoint(x: x + 2, y: tip - (tip - base) * 0.12), control: CGPoint(x: x, y: tip))
        triangle.addLine(to: CGPoint(x: x + half - 3, y: base + (tip - base) * 0.25))
        triangle.addQuadCurve(to: CGPoint(x: x + half + 4, y: base), control: CGPoint(x: x + half, y: base))
        triangle.closeSubpath()
        path.addPath(triangle)
        return path.union(triangle)
    }
}
