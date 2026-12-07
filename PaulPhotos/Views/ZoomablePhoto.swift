import Photos
import SwiftUI
import UIKit

/// One full-screen photo you can pinch or double-tap to zoom, and drag around while zoomed.
/// A single tap calls `onTap`. When zoomed in, a sharper version of the photo is loaded.
struct ZoomablePhoto: UIViewRepresentable {
    let asset: PHAsset
    /// Pixel size of the screen: what the photo is first loaded at.
    let screenPixels: CGSize
    /// Goes up each time the photo is edited, so the new version is loaded.
    var revision = 0
    let onTap: () -> Void
    var onZoomChange: (Bool) -> Void = { _ in }
    /// Pinching in on the photo while it fits the screen: to close the viewer.
    var onPinchClose: (ZoomingImageView.PinchClose) -> Void = { _ in }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> ZoomingImageView {
        let view = ZoomingImageView()
        view.onSingleTap = onTap
        view.onZoomChange = onZoomChange
        view.onPinchClose = onPinchClose
        context.coordinator.revision = revision
        let coordinator = context.coordinator
        view.onZoomedIn = { [weak view] in
            guard let view else { return }
            coordinator.loadDetail(into: view)
        }
        coordinator.load(asset, screenPixels: screenPixels, into: view)
        return view
    }

    func updateUIView(_ view: ZoomingImageView, context: Context) {
        view.onSingleTap = onTap
        view.onZoomChange = onZoomChange
        view.onPinchClose = onPinchClose
        if context.coordinator.assetID != asset.localIdentifier || context.coordinator.revision != revision {
            context.coordinator.revision = revision
            view.resetZoom()
            context.coordinator.load(asset, screenPixels: screenPixels, into: view)
        }
    }

    static func dismantleUIView(_ view: ZoomingImageView, coordinator: Coordinator) {
        coordinator.cancel()
    }

    final class Coordinator {
        private(set) var assetID: String?
        var revision = 0
        private var asset: PHAsset?
        private var screenPixels: CGSize = .zero
        private var loadTask: Task<Void, Never>?
        private var detailTask: Task<Void, Never>?

        func load(_ asset: PHAsset, screenPixels: CGSize, into view: ZoomingImageView) {
            cancel()
            self.asset = asset
            self.screenPixels = screenPixels
            assetID = asset.localIdentifier
            // The grid's thumbnail, if any, shows at once so opening has something to zoom from.
            view.image = ImageLoader.cachedThumbnail(for: asset)
            loadTask = Task { [weak view] in
                for await image in ImageLoader.images(for: asset, targetSize: screenPixels, contentMode: .aspectFit) {
                    view?.showIfSharper(image)
                }
                // A GIF: once the still is up, swap in the animation, at its own size (up to 2048
                // pixels, and smaller if it has so many frames they'd take too much memory).
                guard AnimatedImages.isAnimated(asset), !Task.isCancelled else { return }
                let side = min(CGFloat(max(asset.pixelWidth, asset.pixelHeight)), 2048)
                if let animated = await AnimatedImages.load(
                    asset, maxPixel: max(side, 64), byteBudget: 80 * 1024 * 1024, network: true
                ), !Task.isCancelled {
                    view?.image = animated
                }
            }
        }

        /// About three screens' worth of detail, but never more than the original has.
        func loadDetail(into view: ZoomingImageView) {
            // A GIF keeps playing when zoomed; a sharper still would stop it.
            guard detailTask == nil, let asset, !AnimatedImages.isAnimated(asset) else { return }
            let scale: CGFloat = 3
            let target = CGSize(
                width: min(screenPixels.width * scale, CGFloat(asset.pixelWidth)),
                height: min(screenPixels.height * scale, CGFloat(asset.pixelHeight))
            )
            detailTask = Task { [weak view] in
                for await image in ImageLoader.images(for: asset, targetSize: target, contentMode: .aspectFit) {
                    view?.showIfSharper(image)
                }
            }
        }

        func cancel() {
            loadTask?.cancel()
            detailTask?.cancel()
            loadTask = nil
            detailTask = nil
        }
    }
}

final class ZoomingImageView: UIScrollView, UIScrollViewDelegate {
    var onSingleTap: (() -> Void)?
    var onZoomedIn: (() -> Void)?
    var onZoomChange: ((Bool) -> Void)?
    var onPinchClose: ((PinchClose) -> Void)?
    private var reportedZoomed = false

    /// A pinch that started with the photo fitting the screen, squeezing it smaller.
    enum PinchClose {
        /// How small it is now: 1 is fitting the screen.
        case changed(scale: CGFloat)
        /// Where the photo is on screen as the fingers lift, for the viewer to fly it home from.
        case ended(scale: CGFloat, velocity: CGFloat, frame: CGRect)
    }
    private var pinchStartedAtFit = false
    /// Where the fingers were when the pinch started, so the photo stays under them as it shrinks.
    private var pinchStartLocation: CGPoint = .zero
    /// Set once a pinch from fit starts squeezing in, rather than spreading out to zoom.
    private var pinchIsClosing = false
    private var isWatchingPinch = false

    private let imageView = UIImageView()
    private var laidOutSize: CGSize = .zero

    var image: UIImage? {
        get { imageView.image }
        set {
            let aspectChanged = newValue.map { aspect(of: $0) } != imageView.image.map { aspect(of: $0) }
            imageView.image = newValue
            if aspectChanged || zoomScale == minimumZoomScale { layoutImage() }
        }
    }

    init() {
        super.init(frame: .zero)
        delegate = self
        minimumZoomScale = 1
        maximumZoomScale = 5
        bouncesZoom = true
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        decelerationRate = .fast
        backgroundColor = .clear

        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        addSubview(imageView)

        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        addGestureRecognizer(doubleTap)

        let singleTap = UITapGestureRecognizer(target: self, action: #selector(handleSingleTap))
        singleTap.require(toFail: doubleTap)
        addGestureRecognizer(singleTap)

        let loupe = LoupeGestureRecognizer(target: self, action: #selector(handleLoupe(_:)))
        // Straight away when the hold completes: the usual action only arrives once the finger moves.
        loupe.onHeld = { [weak self] in self?.handleLoupe($0) }
        loupe.onReset = { [weak self] in self?.hideLoupe() }
        addGestureRecognizer(loupe)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        // The scroll view makes its pinch recognizer once zooming is set up; listen in on it.
        if !isWatchingPinch, let pinch = pinchGestureRecognizer {
            pinch.addTarget(self, action: #selector(pinchMayClose(_:)))
            isWatchingPinch = true
        }
    }

    /// Squeezing a photo that already fits the screen shrinks it a little further (the scroll view's
    /// own zoom bounce); let go small enough and the viewer closes back into the grid.
    // Not called handlePinch: UIScrollView has a private method by that name for its own zooming,
    // and an @objc method of the same name here would replace it and stop pinch zoom working.
    @objc private func pinchMayClose(_ pinch: UIPinchGestureRecognizer) {
        // The pinch's own scale, not the zoom: the scroll view holds the zoom at fit rather than
        // shrinking past it, so the fingers are what say how far it's been pinched in.
        let scale = pinch.scale
        switch pinch.state {
        case .began:
            pinchStartedAtFit = zoomScale <= minimumZoomScale * 1.01
            pinchIsClosing = false
            pinchStartLocation = pinch.location(in: self)
        case .changed:
            guard pinchStartedAtFit else { return }
            // Spreading the fingers is an ordinary zoom in, left to the scroll view.
            if !pinchIsClosing {
                guard scale < 1 else { pinchStartedAtFit = false; return }
                pinchIsClosing = true
            }
            followFingers(pinch, scale: min(scale, 1))
            onPinchClose?(.changed(scale: min(scale, 1)))
        case .ended, .cancelled, .failed:
            guard pinchStartedAtFit, pinchIsClosing else { pinchStartedAtFit = false; return }
            pinchStartedAtFit = false
            pinchIsClosing = false
            let shrink = layer.sublayerTransform
            let visibleCenter = CGPoint(x: bounds.midX, y: bounds.midY)
            let onScreen = imageView.frame
                .applying(CGAffineTransform(translationX: -visibleCenter.x, y: -visibleCenter.y))
                .applying(CATransform3DGetAffineTransform(shrink))
                .applying(CGAffineTransform(translationX: visibleCenter.x, y: visibleCenter.y))
            onPinchClose?(.ended(scale: scale, velocity: pinch.velocity, frame: convert(onScreen, to: nil)))
            // Either it's closing (and the viewer's flying copy has taken over) or it springs back.
            let back = CASpringAnimation(keyPath: "sublayerTransform")
            back.fromValue = shrink
            back.toValue = CATransform3DIdentity
            back.damping = 26
            back.stiffness = 300
            back.duration = back.settlingDuration
            layer.sublayerTransform = CATransform3DIdentity
            layer.add(back, forKey: "pinchBack")
        default:
            break
        }
    }

    /// Shrinks the photo about the point that started under the fingers, and moves it with them.
    /// Done on the layer's sublayer transform: the scroll view keeps its zoom in the image's own
    /// transform, and SwiftUI owns this view's.
    private func followFingers(_ pinch: UIPinchGestureRecognizer, scale: CGFloat) {
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let location = pinch.numberOfTouches >= 2 ? pinch.location(in: self) : pinchStartLocation
        let tx = location.x - center.x - scale * (pinchStartLocation.x - center.x)
        let ty = location.y - center.y - scale * (pinchStartLocation.y - center.y)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.removeAnimation(forKey: "pinchBack")
        layer.sublayerTransform = CATransform3DMakeAffineTransform(
            CGAffineTransform(translationX: tx, y: ty).scaledBy(x: scale, y: scale))
        CATransaction.commit()
    }

    /// Swaps in a higher-resolution image without disturbing the current zoom or position.
    func showIfSharper(_ newImage: UIImage) {
        guard let current = imageView.image else {
            image = newImage
            return
        }
        if newImage.size.width * newImage.scale >= current.size.width * current.scale {
            image = newImage
        }
    }

    func resetZoom() {
        setZoomScale(minimumZoomScale, animated: false)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.size != laidOutSize, zoomScale == minimumZoomScale {
            layoutImage()
        }
    }

    /// Fits the image to the screen at zoom 1 and centers it.
    private func layoutImage() {
        guard bounds.width > 0, bounds.height > 0 else { return }
        laidOutSize = bounds.size
        let wasZoomed = zoomScale != minimumZoomScale
        if wasZoomed { zoomScale = minimumZoomScale }

        if let image = imageView.image, image.size.width > 0, image.size.height > 0 {
            let fit = min(bounds.width / image.size.width, bounds.height / image.size.height)
            imageView.frame = CGRect(x: 0, y: 0, width: image.size.width * fit, height: image.size.height * fit)
        } else {
            imageView.frame = CGRect(origin: .zero, size: bounds.size)
        }
        contentSize = imageView.frame.size
        centerImage()
    }

    private func centerImage() {
        let horizontal = max(0, (bounds.width - contentSize.width) / 2)
        let vertical = max(0, (bounds.height - contentSize.height) / 2)
        contentInset = UIEdgeInsets(top: vertical, left: horizontal, bottom: vertical, right: horizontal)
    }

    private func aspect(of image: UIImage) -> CGFloat {
        image.size.height > 0 ? (image.size.width / image.size.height * 1000).rounded() : 0
    }

    // MARK: Gestures

    @objc private func handleSingleTap() {
        onSingleTap?()
    }

    @objc private func handleDoubleTap(_ recognizer: UITapGestureRecognizer) {
        if zoomScale > minimumZoomScale {
            setZoomScale(minimumZoomScale, animated: true)
        } else {
            let point = recognizer.location(in: imageView)
            let scale = min(maximumZoomScale, 2.5)
            let size = CGSize(width: bounds.width / scale, height: bounds.height / scale)
            zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height), animated: true)
        }
    }

    // MARK: Loupe

    private var loupe: LoupeView?
    private var loupeFeedback = UISelectionFeedbackGenerator()

    /// Hold a finger still on the photo and a magnifier rises above it, following the finger.
    /// A second finger pinches toward or away from the first to change how much it magnifies.
    @objc private func handleLoupe(_ recognizer: LoupeGestureRecognizer) {
        switch recognizer.state {
        case .began where loupe != nil:
            updateLoupe(recognizer, appearing: false)
        case .began:
            guard let window, let image = imageView.image else { return }
            onZoomedIn?()  // Fetch the sharper version, so what's under the loupe isn't blurry.
            let view = LoupeView()
            view.image = image
            window.addSubview(view)
            loupe = view
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            updateLoupe(recognizer, appearing: true)
        case .changed:
            updateLoupe(recognizer, appearing: false)
        default:
            hideLoupe()
        }
    }

    private func hideLoupe() {
        guard let view = loupe else { return }
        loupe = nil
        UIView.animate(withDuration: 0.18, animations: {
            view.alpha = 0
            view.transform = CGAffineTransform(scaleX: 0.6, y: 0.6)
        }, completion: { _ in view.removeFromSuperview() })
    }

    private func updateLoupe(_ recognizer: LoupeGestureRecognizer, appearing: Bool) {
        guard let loupe, let window else { return }
        if let image = imageView.image, loupe.image !== image { loupe.image = image }
        let finger = recognizer.location(in: window)
        let onImage = recognizer.location(in: imageView)

        // Above the finger where it fits, otherwise below it.
        let side = LoupeView.diameter
        let lift = side / 2 + 30
        var center = CGPoint(x: finger.x, y: finger.y - lift)
        if center.y - side / 2 < window.safeAreaInsets.top + 4 { center.y = finger.y + lift }
        center.x = min(max(center.x, side / 2 + 8), window.bounds.width - side / 2 - 8)

        let wasMagnification = loupe.magnification
        loupe.magnification = recognizer.magnification
        if Int(wasMagnification) != Int(loupe.magnification) { loupeFeedback.selectionChanged() }
        loupe.show(point: onImage, imageSize: imageView.bounds.size, onScreenScale: zoomScale)

        if appearing {
            loupe.center = finger
            loupe.alpha = 0
            loupe.transform = CGAffineTransform(scaleX: 0.3, y: 0.3)
            UIView.animate(withDuration: 0.32, delay: 0, usingSpringWithDamping: 0.72, initialSpringVelocity: 0) {
                loupe.center = center
                loupe.alpha = 1
                loupe.transform = .identity
            }
        } else {
            loupe.center = center
        }
    }

    // MARK: UIScrollViewDelegate

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        // While a pinch is closing the viewer, the shrink follows the fingers on its own; the scroll
        // view's bounce below fit would shrink it twice over.
        if pinchIsClosing, zoomScale < minimumZoomScale {
            zoomScale = minimumZoomScale
            return
        }
        centerImage()
        if zoomScale > 1.2 { onZoomedIn?() }
        let zoomed = zoomScale > minimumZoomScale + 0.01
        if zoomed != reportedZoomed {
            reportedZoomed = zoomed
            onZoomChange?(zoomed)
        }
    }
}

/// The round magnifier the loupe gesture shows: the photo under the finger, blown up.
private final class LoupeView: UIView {
    static let diameter: CGFloat = 176

    var image: UIImage? {
        get { content.image }
        set { content.image = newValue }
    }
    var magnification: CGFloat = 2.5

    private let content = UIImageView()
    private let clip = UIView()

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: Self.diameter, height: Self.diameter))
        isUserInteractionEnabled = false
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.5
        layer.shadowRadius = 16
        layer.shadowOffset = CGSize(width: 0, height: 8)

        clip.frame = bounds
        clip.layer.cornerRadius = Self.diameter / 2
        clip.layer.cornerCurve = .circular
        clip.clipsToBounds = true
        clip.backgroundColor = .black
        clip.layer.borderColor = UIColor.white.withAlphaComponent(0.85).cgColor
        clip.layer.borderWidth = 2.5
        addSubview(clip)

        content.contentMode = .scaleToFill
        content.layer.magnificationFilter = .trilinear
        // A layer's border draws above its sublayers, so the ring stays on top of the photo.
        clip.addSubview(content)
        addGlass()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// A faint reflection across the top of the lens, like light off a curved glass, and a hint of
    /// shade around the edge. Both sit above the photo and never move with it.
    private func addGlass() {
        let d = Self.diameter

        let sheen = CAGradientLayer()
        sheen.frame = clip.bounds
        sheen.colors = [UIColor.white.withAlphaComponent(0.30).cgColor,
                        UIColor.white.withAlphaComponent(0.08).cgColor,
                        UIColor.white.withAlphaComponent(0).cgColor]
        sheen.locations = [0, 0.45, 1]
        sheen.startPoint = CGPoint(x: 0.25, y: 0)
        sheen.endPoint = CGPoint(x: 0.55, y: 0.55)
        let crescent = CAShapeLayer()
        // Reaching past the top edge, so the sheen runs right up to the rim.
        crescent.path = UIBezierPath(ovalIn: CGRect(x: d * 0.08, y: -d * 0.06, width: d * 0.84, height: d * 0.60)).cgPath
        sheen.mask = crescent
        clip.layer.addSublayer(sheen)

        let shade = CAGradientLayer()
        shade.type = .radial
        shade.frame = clip.bounds
        shade.colors = [UIColor.black.withAlphaComponent(0).cgColor, UIColor.black.withAlphaComponent(0).cgColor,
                        UIColor.black.withAlphaComponent(0.28).cgColor]
        shade.locations = [0, 0.66, 1]
        shade.startPoint = CGPoint(x: 0.5, y: 0.42)
        shade.endPoint = CGPoint(x: 1.02, y: 1.02)
        clip.layer.addSublayer(shade)
    }

    /// Centers `point` (in the photo view's own coordinates) in the loupe, at `magnification`
    /// times however big the photo is on screen right now.
    func show(point: CGPoint, imageSize: CGSize, onScreenScale: CGFloat) {
        let scale = onScreenScale * magnification
        let size = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
        let middle = CGPoint(x: bounds.midX, y: bounds.midY)
        content.frame = CGRect(x: middle.x - point.x * scale, y: middle.y - point.y * scale,
                               width: size.width, height: size.height)
    }
}

/// Recognizes a finger held still for a moment, then follows it until it lifts. While it's down,
/// a second finger pinching toward or away from it changes `magnification`. Once it begins it
/// stops the photo from scrolling and the viewer from paging, so the finger can roam freely.
final class LoupeGestureRecognizer: UIGestureRecognizer {
    private static let holdDuration: TimeInterval = 0.35
    private static let slop: CGFloat = 10
    static let range: ClosedRange<CGFloat> = 1.5...8

    private(set) var magnification: CGFloat = 2.5
    /// Called the moment the hold completes, before any movement.
    var onHeld: ((LoupeGestureRecognizer) -> Void)?
    /// Called whenever the gesture is over, however it ended, so the loupe can never be left up.
    var onReset: (() -> Void)?

    private var primary: UITouch?
    private var start: CGPoint = .zero
    private var timer: Timer?
    private var pinch: (touch: UITouch, distance: CGFloat, base: CGFloat)?

    override func location(in view: UIView?) -> CGPoint {
        primary?.location(in: view) ?? super.location(in: view)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        if primary == nil {
            guard touches.count == 1, let touch = touches.first else {
                state = .failed
                return
            }
            primary = touch
            start = touch.location(in: view?.window)
            // In every run-loop mode, so it fires even while UIKit is tracking touches.
            let timer = Timer(timeInterval: Self.holdDuration, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.state == .possible else { return }
                    // The finger is already dragging the details up or the viewer down: not a hold.
                    let swiping = self.primary?.gestureRecognizers?.contains {
                        $0 is VerticalSwipeRecognizer && ($0.state == .began || $0.state == .changed)
                    } ?? false
                    guard !swiping else { self.state = .failed; return }
                    self.state = .began
                    guard self.state == .began else { return }
                    self.onHeld?(self)
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
            return
        }
        guard state == .began || state == .changed else {
            // A second finger before the hold finished: that's a pinch for the photo, not a loupe.
            state = .failed
            return
        }
        if pinch == nil, let touch = touches.first(where: { $0 !== primary }) {
            pinch = (touch, distance(touch), magnification)
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let primary else { return }
        if state == .possible {
            let point = primary.location(in: view?.window)
            if hypot(point.x - start.x, point.y - start.y) > Self.slop { state = .failed }
            return
        }
        if let pinch {
            let ratio = distance(pinch.touch) / max(pinch.distance, 1)
            magnification = min(max(pinch.base * ratio, Self.range.lowerBound), Self.range.upperBound)
        }
        state = .changed
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        lift(touches, cancelled: false)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        lift(touches, cancelled: true)
    }

    private func lift(_ touches: Set<UITouch>, cancelled: Bool) {
        if let pinch, touches.contains(pinch.touch) { self.pinch = nil }
        guard let primary, touches.contains(primary) else { return }
        switch state {
        case .began, .changed: state = cancelled ? .cancelled : .ended
        default: state = .failed
        }
    }

    override func reset() {
        super.reset()
        onReset?()
        timer?.invalidate()
        timer = nil
        primary = nil
        pinch = nil
        magnification = 2.5
    }

    private func distance(_ touch: UITouch) -> CGFloat {
        guard let primary else { return 1 }
        let a = primary.location(in: view?.window), b = touch.location(in: view?.window)
        return hypot(a.x - b.x, a.y - b.y)
    }

    // Once the loupe is up, nothing else gets the touches. Only a swipe that started before the hold
    // finished can stop it: that finger was dragging, not holding.
    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { true }
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool {
        preventingGestureRecognizer is VerticalSwipeRecognizer
    }
}
