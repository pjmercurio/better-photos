import Photos
import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass
import UniformTypeIdentifiers

extension View {
    /// Liquid Glass on iOS 26 and later; dark frosted material before that.
    @ViewBuilder func glass<S: Shape>(in shape: S) -> some View {
        if #available(iOS 26, *) {
            glassEffect(.regular.interactive(), in: shape)
        } else {
            background(.ultraThinMaterial, in: shape)
                .environment(\.colorScheme, .dark)
        }
    }
}

/// Top left of the viewer: close. (When the photo was taken is up in the island.)
struct ViewerTopBar: View {
    let onClose: () -> Void

    var body: some View {
        HStack {
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.body.weight(.semibold))
                    .frame(width: 54, height: 54)
                    .contentShape(Circle())
            }
            .glass(in: Circle())
            .accessibilityLabel("Close")
            Spacer()
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
    }
}

/// When the photo was taken, in the Dynamic Island: the day on the left, the time on the right.
/// Swipe it in towards the island to tuck it away, or out again to bring it back; it remembers.
struct DateIsland: View {
    let date: Date?
    let safeTop: CGFloat

    @AppStorage("viewerDateShown") private var isShown = true
    @State private var hasAppeared = false
    @State private var leadingWidth: CGFloat = 0
    @State private var trailingWidth: CGFloat = 0

    private static let inset: CGFloat = 15
    /// How far either side of the island a swipe can start, even while it's tucked away.
    private static let reach: CGFloat = 64
    private var island: CGSize { IslandSearch.islandSize }
    private var isOpen: Bool { hasAppeared && isShown && date != nil }

    private var extensionWidth: CGFloat {
        guard isOpen else { return 0 }
        return max(40, Self.inset + max(leadingWidth, trailingWidth) + 4)
    }

    var body: some View {
        GeometryReader { proxy in
            if proxy.size.width > proxy.size.height {
                sideways(
                    edge: IslandSide.shared.edge ?? .leading,
                    sideInset: max(proxy.safeAreaInsets.leading, proxy.safeAreaInsets.trailing)
                )
            } else {
                upright
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint(isShown ? "Swipe in to hide the date" : "Swipe out to show the date")
        .onAppear {
            withAnimation(.spring(duration: 0.5, bounce: 0.3).delay(0.1)) { hasAppeared = true }
        }
    }

    // MARK: Upright: a capsule across the island

    private var upright: some View {
        let hitWidth = island.width + max(extensionWidth, Self.reach) * 2
        return HStack(spacing: 0) {
            side(alignment: .leading, width: $leadingWidth) {
                if let date {
                    Text(date, format: .dateTime.month(.wide).day())
                        .foregroundStyle(.white)
                }
            }
            Color.clear.frame(width: island.width)
            side(alignment: .trailing, width: $trailingWidth) {
                if let date {
                    Text(date, format: .dateTime.hour().minute())
                        .foregroundStyle(.white.opacity(0.7))
                }
            }
        }
        .frame(width: island.width + extensionWidth * 2, height: island.height + 2)
        .background(.black, in: Capsule())
        .clipShape(Capsule())
        // A generous strip around it to swipe on, even while it's tucked behind the island.
        .frame(width: hitWidth, height: island.height + 24)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 12)
                .onEnded { value in
                    let dx = value.translation.width
                    let fromMiddle = value.startLocation.x - hitWidth / 2
                    guard abs(dx) > 18, abs(dx) > abs(value.translation.height), abs(fromMiddle) > 8 else { return }
                    // Towards the middle closes it; away from the middle opens it.
                    let inward = (fromMiddle > 0) == (dx < 0)
                    guard isShown == inward else { return }
                    UIImpactFeedbackGenerator(style: .soft).impactOccurred()
                    withAnimation(.spring(duration: 0.45, bounce: 0.25)) { isShown = !inward }
                }
        )
        .animation(.spring(duration: 0.45, bounce: 0.25), value: extensionWidth)
        .padding(.top, IslandSearch.islandTop(safeTop: safeTop) - 1 - 11)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea()
    }

    // MARK: On its side: a standing pill around the island

    /// How far the standing pill reaches past each end of the island while it shows the date.
    private static let sideReach: CGFloat = 54

    /// With the phone on its side the island is at one end of the screen, so the date stands
    /// around it like the pages' pill does: the day above the island ("Nov" over "26"), the time
    /// below it ("2:55" over "PM"). Swipe along it, away from the island or towards it, to show or
    /// tuck away the date, as upright.
    private func sideways(edge: HorizontalEdge, sideInset: CGFloat) -> some View {
        let reach = isOpen ? Self.sideReach : 0
        let pillWidth = island.height + 2
        let hitHeight = island.width + max(reach, Self.reach) * 2
        return VStack(spacing: 0) {
            stacked(top: date.map { $0.formatted(.dateTime.month(.abbreviated)) },
                    bottom: date.map { $0.formatted(.dateTime.day()) },
                    bright: true, height: reach)
            Color.clear.frame(height: island.width)
            stacked(top: date.map { $0.formatted(.dateTime.hour(.defaultDigits(amPM: .omitted)).minute()) },
                    bottom: date.flatMap(Self.dayPeriod),
                    bright: false, height: reach)
        }
        .frame(width: pillWidth, height: island.width + reach * 2)
        .background(.black, in: Capsule())
        .clipShape(Capsule())
        .frame(width: pillWidth + 24, height: hitHeight)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 12)
                .onEnded { value in
                    let dy = value.translation.height
                    let fromMiddle = value.startLocation.y - hitHeight / 2
                    guard abs(dy) > 18, abs(dy) > abs(value.translation.width), abs(fromMiddle) > 8 else { return }
                    let inward = (fromMiddle > 0) == (dy < 0)
                    guard isShown == inward else { return }
                    UIImpactFeedbackGenerator(style: .soft).impactOccurred()
                    withAnimation(.spring(duration: 0.45, bounce: 0.25)) { isShown = !inward }
                }
        )
        .animation(.spring(duration: 0.45, bounce: 0.25), value: reach)
        // The same distance in from the edge as the island is from the top when upright.
        .padding(edge == .leading ? .leading : .trailing, IslandSearch.islandTop(safeTop: sideInset) - 1 - 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: edge == .leading ? .leading : .trailing)
        .ignoresSafeArea()
    }

    /// Two short lines, one over the other, for the standing pill.
    private func stacked(top: String?, bottom: String?, bright: Bool, height: CGFloat) -> some View {
        VStack(spacing: 0) {
            if let top { Text(top) }
            if let bottom { Text(bottom).opacity(bright ? 1 : 0.85) }
        }
        .font(.avenir(size: 12, weight: .semibold))
        .foregroundStyle(.white.opacity(bright ? 1 : 0.7))
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .fixedSize(horizontal: false, vertical: true)
        .contentTransition(.numericText())
        .animation(.snappy(duration: 0.25), value: date)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .frame(height: max(height, 0))
        .opacity(isOpen ? 1 : 0)
        .animation(.easeOut(duration: 0.2).delay(isOpen ? 0.12 : 0), value: isOpen)
    }

    /// "AM" or "PM", or nothing where the clock runs to 24 hours.
    private static func dayPeriod(_ date: Date) -> String? {
        let format = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current) ?? ""
        guard format.contains("a") else { return nil }
        let calendar = Calendar.current
        return calendar.component(.hour, from: date) < 12 ? calendar.amSymbol : calendar.pmSymbol
    }

    private func side(alignment: Alignment, width: Binding<CGFloat>, @ViewBuilder content: () -> some View) -> some View {
        content()
            .font(.avenir(size: 14, weight: .semibold))
            .lineLimit(1)
            .fixedSize()
            .contentTransition(.numericText())
            .animation(.snappy(duration: 0.25), value: date)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width.wrappedValue = $0 }
            .padding(alignment == .leading ? .leading : .trailing, Self.inset)
            .frame(width: max(extensionWidth, 1), alignment: alignment)
            .frame(maxHeight: .infinity)
            .opacity(isOpen ? 1 : 0)
            .animation(.easeOut(duration: 0.2).delay(isOpen ? 0.12 : 0), value: isOpen)
    }
}

/// Along the bottom of the viewer: Share, Favorite, Edit, Delete.
struct ViewerBottomBar: View {
    let isFavorite: Bool
    let canEdit: Bool
    let isPreparingShare: Bool
    let onShare: () -> Void
    let onFavorite: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            button("square.and.arrow.up", label: "Share", busy: isPreparingShare, action: onShare)
            button(isFavorite ? "heart.fill" : "heart", label: isFavorite ? "Unfavorite" : "Favorite", action: onFavorite)
                .contentTransition(.symbolEffect(.replace))
            button("slider.horizontal.3", label: "Edit", action: onEdit)
                .disabled(!canEdit)
                .opacity(canEdit ? 1 : 0.35)
            button("trash", label: "Delete", action: onDelete)
                .foregroundStyle(.red)
        }
        .foregroundStyle(.white)
        .frame(height: 54)
        .padding(.horizontal, 6)
        .glass(in: Capsule())
        .padding(.horizontal, 28)
    }

    private func button(_ symbol: String, label: String, busy: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ZStack {
                if busy {
                    ProgressView().tint(.white)
                } else {
                    Image(systemName: symbol).font(.title3)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(label)
    }
}

// MARK: Sharing

struct ShareItem: Identifiable {
    let id = UUID()
    let url: URL
}

struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

nonisolated enum AssetExporter {
    /// Copies the photo or video (with any edits) to a temporary file under its original name, ready to share.
    static func exportFile(assetID: String) async throws -> URL {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [assetID], options: nil).firstObject else {
            throw CocoaError(.fileNoSuchFile)
        }
        let resources = PHAssetResource.assetResources(for: asset)
        let preferred: [PHAssetResourceType] = asset.mediaType == .video
            ? [.fullSizeVideo, .video]
            : [.fullSizePhoto, .photo]
        guard let resource = preferred.lazy.compactMap({ type in resources.first { $0.type == type } }).first
            ?? resources.first else {
            throw CocoaError(.fileNoSuchFile)
        }
        // An edited photo's file is called FullSizeRender; share it under the original's name instead.
        let original = resources.first { $0.type == .photo || $0.type == .video } ?? resource
        let stem = (original.originalFilename as NSString).deletingPathExtension
        let ext = (resource.originalFilename as NSString).pathExtension

        let folder = FileManager.default.temporaryDirectory.appending(path: "Share/\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: ext.isEmpty ? stem : "\(stem).\(ext)")

        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true
        try await PHAssetResourceManager.default().writeData(for: resource, toFile: url, options: options)
        return url
    }
}

// MARK: Swipe up for details

/// A vertical drag on the viewer: up and down for the details panel, or down to close. It decides
/// within a few points, so sideways drags still go to the page swipe.
struct VerticalSwipeGesture: UIGestureRecognizerRepresentable {
    var isEnabled: Bool
    /// Given the direction of the drag (negative is up), whether this gesture should take it.
    var canBegin: (CGFloat) -> Bool
    var onChanged: (CGSize) -> Void
    /// Translation, and vertical velocity.
    var onEnded: (CGSize, CGFloat) -> Void

    func makeUIGestureRecognizer(context: Context) -> VerticalSwipeRecognizer {
        VerticalSwipeRecognizer()
    }

    func updateUIGestureRecognizer(_ recognizer: VerticalSwipeRecognizer, context: Context) {
        recognizer.isEnabled = isEnabled
        recognizer.canBegin = canBegin
    }

    func handleUIGestureRecognizerAction(_ recognizer: VerticalSwipeRecognizer, context: Context) {
        // Measured against the window, not the view: the view moves as the photo slides up, and
        // measuring against something that moves with the finger makes the drag jitter.
        let point = recognizer.translation(in: nil)
        let translation = CGSize(width: point.x, height: point.y)
        switch recognizer.state {
        case .began, .changed:
            onChanged(translation)
        case .ended:
            onEnded(translation, recognizer.velocity(in: nil).y)
        case .cancelled, .failed:
            onEnded(translation, 0)
        default:
            break
        }
    }
}

final class VerticalSwipeRecognizer: UIPanGestureRecognizer {
    var canBegin: (CGFloat) -> Bool = { _ in true }
    private var startPoint: CGPoint?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        // Two fingers mean pinch-to-zoom.
        if (event.allTouches?.count ?? 0) > 1 {
            state = .failed
            return
        }
        if startPoint == nil { startPoint = touches.first?.location(in: view) }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        if state == .possible, let startPoint, let point = touches.first?.location(in: view) {
            let dx = point.x - startPoint.x
            let dy = point.y - startPoint.y
            if max(abs(dx), abs(dy)) > 6 {
                if abs(dx) > abs(dy) || !canBegin(dy) {
                    state = .failed
                    return
                }
            }
        }
        super.touchesMoved(touches, with: event)
    }

    override func reset() {
        super.reset()
        startPoint = nil
    }

    /// Everything but taps waits a moment for this to decide, so the page swipe, zooming and
    /// swipe-down-to-close never start on a drag that's meant for the details.
    /// The loupe doesn't wait either: once a hold has brought it up, it owns the touch and an
    /// upward drag moves the loupe rather than opening the details.
    override func shouldBeRequiredToFail(by otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        !(otherGestureRecognizer is UITapGestureRecognizer || otherGestureRecognizer is LoupeGestureRecognizer)
    }
}

// MARK: Changing the library

/// Photos runs change blocks on its own queue, so they're built here, away from the main actor.
nonisolated enum LibraryChanges {
    static func setFavorite(_ favorite: Bool, assetID: String) async throws {
        try await PHPhotoLibrary.shared().performChanges {
            guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [assetID], options: nil).firstObject else { return }
            PHAssetChangeRequest(for: asset).isFavorite = favorite
        }
    }

    /// Photos asks the user to confirm first; cancelling there throws.
    static func delete(assetID: String) async throws {
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.deleteAssets(PHAsset.fetchAssets(withLocalIdentifiers: [assetID], options: nil))
        }
    }
}

// MARK: Copying

/// Which photo this app last put on the clipboard, for as long as it's still what's there. Copying
/// anything else, here or in another app, bumps the clipboard's change count and clears it.
/// Only the count is checked, never the contents, so it never sets off iOS's paste prompt.
@MainActor @Observable
final class ClipboardMark {
    static let shared = ClipboardMark()

    private(set) var assetID: String?

    private static let idKey = "clipboard.assetID"
    private static let countKey = "clipboard.changeCount"

    private init() {
        assetID = UserDefaults.standard.string(forKey: Self.idKey)
        refresh()
        let center = NotificationCenter.default
        for name in [UIPasteboard.changedNotification, UIApplication.willEnterForegroundNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { ClipboardMark.shared.refresh() }
            }
        }
    }

    func copied(_ assetID: String) {
        self.assetID = assetID
        UserDefaults.standard.set(assetID, forKey: Self.idKey)
        UserDefaults.standard.set(UIPasteboard.general.changeCount, forKey: Self.countKey)
    }

    /// Forgets the photo once something else has been copied since.
    func refresh() {
        guard assetID != nil else { return }
        let stored = UserDefaults.standard.object(forKey: Self.countKey) as? Int
        if stored != UIPasteboard.general.changeCount {
            assetID = nil
            UserDefaults.standard.removeObject(forKey: Self.idKey)
            UserDefaults.standard.removeObject(forKey: Self.countKey)
        }
    }
}

/// Puts a photo or video on the clipboard, ready to paste into Messages, Notes, Mail and the like.
enum Clipboard {
    /// A photo goes on as its original file (HEIC, JPEG…) and, if that isn't already one, as a JPEG
    /// too, since not every app can paste HEIC. A video goes on as its file. Edits are included.
    static func copy(_ asset: PHAsset) async throws {
        if asset.mediaType == .video {
            let url = try await AssetExporter.exportFile(assetID: asset.localIdentifier)
            let data = try await Task.detached { try Data(contentsOf: url) }.value
            let type = UTType(filenameExtension: url.pathExtension)?.identifier ?? UTType.movie.identifier
            UIPasteboard.general.setItems([[type: data]])
            ClipboardMark.shared.copied(asset.localIdentifier)
            try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
        } else {
            let (data, type) = try await imageData(for: asset)
            var item: [String: Any] = [type: data]
            if type != UTType.jpeg.identifier, type != UTType.png.identifier,
               let jpeg = await Task.detached(operation: { UIImage(data: data)?.jpegData(compressionQuality: 0.92) }).value {
                item[UTType.jpeg.identifier] = jpeg
            }
            UIPasteboard.general.setItems([item])
            ClipboardMark.shared.copied(asset.localIdentifier)
        }
    }

    /// The photo's full-size data (downloaded from iCloud if need be), and its type.
    private static func imageData(for asset: PHAsset) async throws -> (Data, String) {
        let options = PHImageRequestOptions()
        options.isNetworkAccessAllowed = true
        options.deliveryMode = .highQualityFormat
        options.version = .current
        return try await withCheckedThrowingContinuation { continuation in
            PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { data, type, _, info in
                if let data {
                    continuation.resume(returning: (data, type ?? UTType.jpeg.identifier))
                } else {
                    continuation.resume(throwing: (info?[PHImageErrorKey] as? Error) ?? CocoaError(.fileReadUnknown))
                }
            }
        }
    }
}

#if DEBUG
#Preview("Viewer controls") {
    ZStack {
        Color.black.ignoresSafeArea()
        VStack {
            ViewerTopBar(onClose: {})
            Spacer()
            ViewerBottomBar(
                isFavorite: true, canEdit: true, isPreparingShare: false,
                onShare: {}, onFavorite: {}, onEdit: {}, onDelete: {}
            )
        }
        .padding(.vertical, 12)
    }
    .preferredColorScheme(.dark)
}

#Preview("Date pill") {
    VStack(spacing: 0) {
        DateIsland(date: PreviewSamples.date, safeTop: EdgeInsets.previewPhone.top)
        Spacer()
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(.black)
    .preferredColorScheme(.dark)
}
#endif
