import AVFoundation
import Photos
import SwiftUI

/// Dragging sideways across a video's square in the grid scrubs through it: the frame under the
/// finger shows in the square, with a thin line along the bottom for where you are. Letting go
/// puts the thumbnail back.
///
/// Possible improvements, left for later (Dec 2026):
/// - Read the tile's frame only when a finger comes down, rather than tracking it on every scroll frame.
/// - Grab ~20 evenly spaced frames when a scrub starts and show the nearest, so scrubbing back and forth
///   doesn't decode the same frames again.
/// - Don't download iCloud-only videos just to scrub them (`isNetworkAccessAllowed = false`).
struct VideoScrub: ViewModifier {
    let asset: PHAsset
    let pixelSize: CGSize
    /// Where in the video the finger is, while scrubbing; for the time chip.
    @Binding var time: TimeInterval?

    @State private var frame: UIImage?
    @State private var tileFrame: CGRect = .zero
    @State private var source: VideoFrameSource?

    func body(content: Content) -> some View {
        content
            .overlay {
                if let frame {
                    Image(uiImage: frame)
                        .resizable()
                        .scaledToFill()
                        .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .bottomLeading) {
                if let time, asset.duration > 0 {
                    GeometryReader { proxy in
                        Rectangle()
                            .fill(.white)
                            .frame(width: proxy.size.width * min(time / asset.duration, 1), height: 2)
                            // Still visible on a white frame.
                            .shadow(color: .black.opacity(0.6), radius: 1)
                            .frame(maxHeight: .infinity, alignment: .bottom)
                    }
                    .allowsHitTesting(false)
                }
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { tileFrame = $0 }
            .gesture(ScrubGesture(tileFrame: tileFrame, onChanged: scrub(to:), onEnded: endScrub))
    }

    private func scrub(to location: CGPoint) {
        guard asset.duration > 0, tileFrame.width > 1 else { return }
        let fraction = min(max(location.x / tileFrame.width, 0), 1)
        let seconds = fraction * asset.duration
        time = seconds
        if source == nil {
            source = VideoFrameSource(asset: asset, maximumSize: pixelSize) { image in
                // Only while the finger is still down.
                if time != nil { frame = image }
            }
        }
        source?.request(seconds)
    }

    private func endScrub() {
        time = nil
        source = nil
        withAnimation(.easeOut(duration: 0.2)) { frame = nil }
    }
}

/// Pulls single frames out of a library video, always working on the most recent request so it
/// keeps up with a finger without queueing behind it.
@MainActor
final class VideoFrameSource {
    private let onFrame: (UIImage) -> Void
    private var generator: AVAssetImageGenerator?
    private var pending: TimeInterval?
    private var isBusy = false

    init(asset: PHAsset, maximumSize: CGSize, onFrame: @escaping (UIImage) -> Void) {
        self.onFrame = onFrame
        let options = PHVideoRequestOptions()
        options.isNetworkAccessAllowed = true
        options.deliveryMode = .fastFormat
        PHImageManager.default().requestAVAsset(forVideo: asset, options: options) { @Sendable [weak self] video, _, _ in
            guard let video else { return }
            let generator = AVAssetImageGenerator(asset: video)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = maximumSize
            // A little leeway lets it use the nearest keyframe-ish frame, which is much quicker.
            generator.requestedTimeToleranceBefore = CMTime(seconds: 0.1, preferredTimescale: 600)
            generator.requestedTimeToleranceAfter = CMTime(seconds: 0.1, preferredTimescale: 600)
            nonisolated(unsafe) let ready = generator
            Task { @MainActor in
                self?.generator = ready
                self?.pump()
            }
        }
    }

    func request(_ seconds: TimeInterval) {
        pending = seconds
        pump()
    }

    private func pump() {
        guard let generator, !isBusy, let seconds = pending else { return }
        pending = nil
        isBusy = true
        nonisolated(unsafe) let working = generator
        Task { [weak self] in
            let image = try? await working.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image
            guard let self else { return }
            isBusy = false
            if let image { onFrame(UIImage(cgImage: image)) }
            pump()
        }
    }
}
