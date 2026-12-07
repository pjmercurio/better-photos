import AVFoundation
import Photos
import SwiftUI
import UIKit

/// One video in the full-screen viewer. Shows the video's still frame at once, then plays it.
/// Its controls (play/pause in the middle, a scrubber above the viewer's bar) come and go with the
/// viewer's own, on the same tap, so there's only ever one set on screen. Plays while it's the page
/// on screen and pauses when you swipe away.
struct VideoPage: View {
    let asset: PHAsset
    let screenPixels: CGSize
    let isCurrent: Bool
    /// The viewer's bars are up, so this video's controls are too.
    var showsControls: Bool
    /// How far up from the bottom of the screen the scrubber sits, clear of the viewer's bar.
    var controlsBottom: CGFloat
    var onTap: () -> Void

    @State private var player: AVPlayer?
    @State private var isPlaying = false
    @State private var time: Double = 0
    @State private var duration: Double = 0
    /// Where the finger is on the scrubber, from 0 to 1, while dragging it.
    @State private var scrubFraction: Double?
    @State private var wasPlayingBeforeScrub = false

    private var progress: Double {
        if let scrubFraction { return scrubFraction }
        return duration > 0 ? min(max(time / duration, 0), 1) : 0
    }

    var body: some View {
        ZStack {
            AssetImage(asset: asset, targetSize: screenPixels, contentMode: .aspectFit, placeholder: .black)
            if let player {
                PlayerLayerView(player: player)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
        .overlay {
            if showsControls {
                playButton
                    .transition(.opacity.combined(with: .scale(scale: 0.85)))
            }
        }
        .overlay(alignment: .bottom) {
            if showsControls, duration > 0 {
                scrubber
                    .padding(.horizontal, 28)
                    .padding(.bottom, controlsBottom)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: showsControls)
        .task(id: asset.localIdentifier) {
            guard let item = await ImageLoader.playerItem(for: asset) else { return }
            // The default audio session goes quiet when the ring switch is on silent; videos
            // should be heard like they are in Photos.
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
            try? AVAudioSession.sharedInstance().setActive(true)
            let player = AVPlayer(playerItem: item)
            self.player = player
            if let length = try? await item.asset.load(.duration), length.isNumeric {
                duration = length.seconds
            }
            if isCurrent { player.play() }
        }
        // Keeps the time and play state current while this is the video on screen.
        .task(id: TrackKey(isCurrent: isCurrent, hasPlayer: player != nil)) {
            guard isCurrent, let player else { return }
            while !Task.isCancelled {
                if scrubFraction == nil {
                    time = player.currentTime().seconds.isFinite ? player.currentTime().seconds : 0
                }
                isPlaying = player.timeControlStatus != .paused
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
        .onChange(of: isCurrent) { _, current in
            if current { player?.play() } else { player?.pause() }
        }
        .onDisappear { player?.pause() }
    }

    // MARK: Controls

    private var playButton: some View {
        Button(action: togglePlay) {
            Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(.white)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 68, height: 68)
                .contentShape(Circle())
        }
        .glass(in: Circle())
        .accessibilityLabel(isPlaying ? "Pause" : "Play")
    }

    private var scrubber: some View {
        HStack(spacing: 12) {
            Text(Self.clock(progress * duration))
                .frame(minWidth: 34, alignment: .leading)
            GeometryReader { proxy in
                let width = proxy.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.25))
                    Capsule().fill(.white)
                        .frame(width: max(0, width * progress))
                }
                .frame(height: scrubFraction == nil ? 5 : 9)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in scrub(to: value.location.x / max(width, 1)) }
                        .onEnded { _ in endScrub() }
                )
                .animation(.spring(duration: 0.2), value: scrubFraction == nil)
            }
            Text("-" + Self.clock(max(0, duration - progress * duration)))
                .frame(minWidth: 40, alignment: .trailing)
        }
        .font(.avenir(size: 12, weight: .semibold).monospacedDigit())
        .foregroundStyle(.white.opacity(0.85))
        .padding(.horizontal, 16)
        .frame(height: 40)
        .glass(in: Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Video position")
        .accessibilityValue("\(Self.clock(progress * duration)) of \(Self.clock(duration))")
        .accessibilityAdjustableAction { direction in
            let step = 5 / max(duration, 1)
            scrub(to: progress + (direction == .increment ? step : -step))
            endScrub()
        }
    }

    private func togglePlay() {
        guard let player else { return }
        if isPlaying {
            player.pause()
            isPlaying = false
        } else {
            // From the end, start over.
            if duration > 0, time >= duration - 0.1 {
                player.seek(to: .zero)
                time = 0
            }
            player.play()
            isPlaying = true
        }
    }

    private func scrub(to fraction: Double) {
        guard let player, duration > 0 else { return }
        if scrubFraction == nil {
            wasPlayingBeforeScrub = isPlaying
            player.pause()
        }
        let clamped = min(max(fraction, 0), 1)
        scrubFraction = clamped
        let target = CMTime(seconds: clamped * duration, preferredTimescale: 600)
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
    }

    private func endScrub() {
        guard let fraction = scrubFraction else { return }
        time = fraction * duration
        scrubFraction = nil
        if wasPlayingBeforeScrub { player?.play() }
    }

    private static func clock(_ seconds: Double) -> String {
        let total = Int(seconds.rounded(.down))
        return total >= 3600
            ? String(format: "%d:%02d:%02d", total / 3600, total / 60 % 60, total % 60)
            : String(format: "%d:%02d", total / 60, total % 60)
    }
}

private struct TrackKey: Hashable {
    let isCurrent: Bool
    let hasPlayer: Bool
}

/// Just the video picture, with no controls of its own.
private struct PlayerLayerView: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> PlayerUIView {
        let view = PlayerUIView()
        view.playerLayer.videoGravity = .resizeAspect
        view.playerLayer.player = player
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: PlayerUIView, context: Context) {
        if view.playerLayer.player !== player { view.playerLayer.player = player }
    }

    final class PlayerUIView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }
}
