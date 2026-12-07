import SwiftUI
import UIKit

/// A springy, slinky feel for a scrolling grid: the tile under your finger moves with it, and the
/// further a tile is from your finger the more it trails behind, then springs back into place.
///
/// Put `.slinkyScroll()` on the ScrollView and `.slinkyCell()` on each tile.
@MainActor @Observable
final class SlinkyScroll {
    /// How far behind the tiles furthest from the finger are trailing, in points.
    private(set) var lag: CGFloat = 0
    /// Where the finger went down, on screen, moved along with the content since.
    private(set) var anchorY: CGFloat = 0

    @ObservationIgnored private var velocity: CGFloat = 0
    @ObservationIgnored private var offset: CGFloat?
    @ObservationIgnored private var link: CADisplayLink?
    @ObservationIgnored private var lastTick: CFTimeInterval = 0

    /// How much of each scrolled point the far tiles hold back.
    private static let drag: CGFloat = 0.5
    /// A quick spring with a little bounce left in it.
    private static let stiffness: CGFloat = 260
    private static let damping: CGFloat = 19
    /// The most a tile ever trails by.
    nonisolated static let maxLag: CGFloat = 36
    /// How far from the finger a tile has to be to trail by the full amount.
    nonisolated static let reach: CGFloat = 650

    func touched(atScreenY y: CGFloat) {
        anchorY = y
    }

    func scrolled(to newOffset: CGFloat) {
        defer { offset = newOffset }
        guard let offset else { return }
        let delta = newOffset - offset
        // A jump (the content changing, a scroll to top) isn't a drag.
        guard abs(delta) < 250, delta != 0 else { return }
        anchorY -= delta
        lag += delta * Self.drag
        start()
    }

    /// How far a tile whose middle is at `y` on screen trails behind.
    nonisolated static func offset(lag: CGFloat, anchorY: CGFloat, tileY: CGFloat) -> CGFloat {
        let weight = min(abs(tileY - anchorY) / reach, 1)
        // Eases into its limit rather than stopping hard on a fast flick.
        return maxLag * tanh(lag * weight / maxLag)
    }

    private func start() {
        guard link == nil else { return }
        let target = Ticker { [weak self] in self?.tick($0) }
        let link = CADisplayLink(target: target, selector: #selector(Ticker.fire(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        self.link = link
        lastTick = CACurrentMediaTime()
    }

    private func tick(_ link: CADisplayLink) {
        let now = link.targetTimestamp
        let dt = min(max(now - lastTick, 1.0 / 240), 1.0 / 30)
        lastTick = now
        // Small steps keep the spring steady at any frame rate.
        let steps = 4
        let h = dt / CGFloat(steps)
        for _ in 0..<steps {
            velocity += (-Self.stiffness * lag - Self.damping * velocity) * h
            lag += velocity * h
        }
        if abs(lag) < 0.05, abs(velocity) < 0.5 {
            lag = 0
            velocity = 0
            link.invalidate()
            self.link = nil
        }
    }

    private final class Ticker: NSObject {
        let action: (CADisplayLink) -> Void
        init(_ action: @escaping (CADisplayLink) -> Void) { self.action = action }
        @MainActor @objc func fire(_ link: CADisplayLink) { action(link) }
    }
}

extension View {
    /// Drives the slinky tiles inside this ScrollView.
    func slinkyScroll(_ slinky: SlinkyScroll) -> some View {
        modifier(SlinkyScrollDriver(slinky: slinky))
    }

    /// Lets this tile trail behind the scroll, more the further it is from the finger.
    func slinkyCell() -> some View {
        modifier(SlinkyCell())
    }
}

private struct SlinkyScrollDriver: ViewModifier {
    let slinky: SlinkyScroll
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y } action: { _, new in
                slinky.scrolled(to: new)
            }
            .gesture(TouchAnchorGesture { slinky.touched(atScreenY: $0) })
            .environment(\.slinky, reduceMotion ? nil : slinky)
    }
}

private struct SlinkyCell: ViewModifier {
    @Environment(\.slinky) private var slinky

    func body(content: Content) -> some View {
        if let slinky {
            let lag = slinky.lag, anchorY = slinky.anchorY
            content.visualEffect { effect, proxy in
                effect.offset(y: SlinkyScroll.offset(lag: lag, anchorY: anchorY, tileY: proxy.frame(in: .global).midY))
            }
        } else {
            content
        }
    }
}

private extension EnvironmentValues {
    @Entry var slinky: SlinkyScroll?
}

/// Notes where a finger comes down and then steps aside at once, so it never gets in the way of
/// scrolling, taps or the tiles' own gestures.
private struct TouchAnchorGesture: UIGestureRecognizerRepresentable {
    let onTouch: (CGFloat) -> Void

    func makeUIGestureRecognizer(context: Context) -> TouchAnchorRecognizer {
        let recognizer = TouchAnchorRecognizer()
        recognizer.onTouch = onTouch
        return recognizer
    }

    func updateUIGestureRecognizer(_ recognizer: TouchAnchorRecognizer, context: Context) {
        recognizer.onTouch = onTouch
    }
}

private final class TouchAnchorRecognizer: UIGestureRecognizer {
    var onTouch: ((CGFloat) -> Void)?

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        if let touch = touches.first { onTouch?(touch.location(in: nil).y) }
        state = .failed
    }

    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }
}
