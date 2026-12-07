import ImageIO
import MapKit
import Photos
import SwiftUI
import UniformTypeIdentifiers

/// What shows below a photo when you swipe up on it: when it was taken, the camera, its settings
/// as a row of gauges, where, and the file. Dark, see-through glass with the photo glowing faintly
/// through it.
struct PhotoInfoPanel: View {
    let asset: PHAsset
    /// How tall the contents are, above the home indicator.
    var onHeightChange: (CGFloat) -> Void = { _ in }
    /// Room left under the contents for the home indicator; the glass runs on behind it.
    var bottomPadding: CGFloat = 0

    @State private var details: PhotoDetails?
    @State private var place: String?
    @State private var mapImage: UIImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Capsule()
                .fill(.white.opacity(0.4))
                .frame(width: 38, height: 4)
                .frame(maxWidth: .infinity)
                .padding(.bottom, 2)

            header

            cameraBox

            if asset.mediaType == .image {
                gaugeRow
            }

            if let location = asset.location {
                mapCard(location)
            }

            HStack {
                Text(sizeLine)
                Spacer(minLength: 8)
                Text(fileLine)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .font(.avenir(size: 12))
            .foregroundStyle(Instrument.text.opacity(0.65))
            .padding(.horizontal, 2)
        }
        .padding(.horizontal, 14)
        .padding(.top, 10)
        .padding(.bottom, 18)
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { onHeightChange($0) }
        .padding(.bottom, bottomPadding)
        // Exactly as tall as what's in it, so the glass never runs on empty above the grabber.
        .frame(maxWidth: .infinity, alignment: .top)
        .background { glass }
        .foregroundStyle(Instrument.text)
        .task(id: asset.localIdentifier) {
            details = await PhotoDetails.load(assetID: asset.localIdentifier)
        }
        .task(id: asset.localIdentifier) {
            guard let location = asset.location else { return }
            let marks = try? await CLGeocoder().reverseGeocodeLocation(location)
            place = marks?.first.map { mark in
                [mark.locality, mark.administrativeArea, mark.country]
                    .compactMap { $0 }
                    .joined(separator: ", ")
            }
        }
    }

    // MARK: Glass

    /// Which background the sheet has: Apple's Liquid Glass (iOS 26 and later), or the app's own
    /// smoked glass. Flip this to compare them.
    static let usesLiquidGlass = true

    @ViewBuilder private var glass: some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: 32, topTrailingRadius: 32, style: .continuous)
        if Self.usesLiquidGlass, #available(iOS 26, *) {
            // The system's own glass: it bends and lenses the photo at its edges and picks its own
            // tint from what's behind it.
            Color.clear
                .glassEffect(.regular, in: shape)
        } else {
            smokedGlass(shape)
        }
    }

    /// Smoked glass: the photo shows straight through, only slightly softened, under a medium black
    /// tint, with a faint reflection across it and light catching the top edge.
    private func smokedGlass(_ shape: UnevenRoundedRectangle) -> some View {
        ZStack {
            // The same light blur and tint as the label strips on the Collections tiles.
            BackdropBlur(radius: 4)
            Color.black.opacity(0.55)
            // A slanted reflection across the glass.
            GeometryReader { proxy in
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0.54),
                        .init(color: .white.opacity(0.03), location: 0.541),
                        .init(color: .white.opacity(0.01), location: 0.72),
                        .init(color: .clear, location: 0.721),
                    ],
                    startPoint: UnitPoint(x: 0, y: 0.1),
                    endPoint: UnitPoint(x: 1, y: 0.9)
                )
                .frame(width: proxy.size.width, height: proxy.size.height)
            }
        }
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(
                LinearGradient(colors: [.white.opacity(0.2), .white.opacity(0.04), .clear], startPoint: .top, endPoint: .center),
                lineWidth: 1
            )
        }
    }

    // MARK: Sections

    @ViewBuilder private var header: some View {
        if let date = asset.creationDate {
            HStack(alignment: .firstTextBaseline) {
                Text(date, format: .dateTime.weekday(.wide))
                    .font(.avenir(size: 21, weight: .medium))
                Spacer(minLength: 8)
                Text(date, format: .dateTime.month(.abbreviated).day().year().hour().minute())
                    .font(.avenir(size: 12))
                    .foregroundStyle(Instrument.text.opacity(0.65))
            }
            .padding(.horizontal, 2)
            .padding(.bottom, 8)
            .overlay(alignment: .bottom) {
                Rectangle().fill(Instrument.line).frame(height: 1)
            }
        }
    }

    private var cameraBox: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                InstrumentLabel(asset.mediaType == .video ? "Video" : "Camera")
                Text(details?.camera ?? (asset.mediaType == .video ? "Video" : "Unknown camera"))
                    .font(.avenir(size: 14, weight: .medium))
                    .lineLimit(1)
                if let lens = details?.lens {
                    Text(lens)
                        .font(.avenir(size: 11))
                        .foregroundStyle(Instrument.text.opacity(0.6))
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if let format = details?.format {
                Text(format)
                    .font(.avenir(size: 10, weight: .medium))
                    .tracking(0.8)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Instrument.tick, lineWidth: 1))
            }
            if details?.camera != nil {
                // Tapping the box opens a card about the camera.
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Instrument.text.opacity(0.35))
                    .padding(.leading, -2)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .instrumentBox()
        .cameraInfo(details)
    }

    /// Shutter, ISO, aperture, focal length and exposure, each in the same-sized compartment with a
    /// graphic that shows its value. Settings the file doesn't record show a dash.
    private var gaugeRow: some View {
        let details = details
        return HStack(spacing: 6) {
            GaugeCell(label: "Shutter", value: details?.shutterSpeed.map(Self.shutterText)) {
                ShutterGauge(fraction: details?.shutterSpeed.map(Self.shutterFraction))
            }
            .settingInfo(.shutter, details: details)
            GaugeCell(label: "ISO", value: details?.iso.map { (String($0), nil) }) {
                ISOGauge(litSteps: details?.iso.map(Self.isoSteps))
            }
            .settingInfo(.iso, details: details)
            GaugeCell(label: "Aper", value: details?.aperture.map { ("ƒ" + Self.number($0), nil) }) {
                ApertureGauge(fNumber: details?.aperture)
            }
            .settingInfo(.aperture, details: details)
            GaugeCell(label: "Focal", value: details?.focalLength.map { (Self.number($0.rounded()), "mm") }) {
                FocalGauge(angle: details?.focalLength.map(Self.angleOfView))
            }
            .settingInfo(.focalLength, details: details)
            GaugeCell(label: "Exp", value: details?.exposureBias.map(Self.exposureText)) {
                ExposureGauge(ev: details?.exposureBias)
            }
            .settingInfo(.exposure, details: details)
        }
    }

    private func mapCard(_ location: CLLocation) -> some View {
        let region = MKCoordinateRegion(center: location.coordinate, latitudinalMeters: 3000, longitudinalMeters: 3000)
        // A still picture of the map, not a live one: a live map is slow to build and would
        // stutter the panel as it slides up.
        return Color.white.opacity(0.04)
            .overlay {
                if let mapImage {
                    Image(uiImage: mapImage).resizable().scaledToFill()
                        .saturation(0.55)
                        .overlay {
                            Circle()
                                .fill(Instrument.accent)
                                .frame(width: 9, height: 9)
                                .shadow(color: Instrument.accent, radius: 5)
                                .overlay { Circle().stroke(.black.opacity(0.6), lineWidth: 1.5).frame(width: 12, height: 12) }
                        }
                }
            }
            .frame(height: 96)
            .clipped()
            .task(id: asset.localIdentifier) {
                let options = MKMapSnapshotter.Options()
                options.region = region
                options.size = CGSize(width: 400, height: 96)
                options.traitCollection = UITraitCollection(userInterfaceStyle: .dark)
                options.pointOfInterestFilter = .excludingAll
                mapImage = try? await MKMapSnapshotter(options: options).start().image
            }
            .overlay(alignment: .bottomLeading) {
                if let place, !place.isEmpty {
                    Text(place)
                        .font(.avenir(size: 11.5))
                        .lineLimit(1)
                        .shadow(color: .black.opacity(0.8), radius: 3)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Instrument.line, lineWidth: 1) }
            .allowsHitTesting(false)
    }

    // MARK: Text

    /// "6 MP · 3000 × 2002", or for a video its length.
    private var sizeLine: String {
        if asset.mediaType == .video {
            return "\(Duration.seconds(asset.duration).formatted(.time(pattern: .minuteSecond))) · \(asset.pixelWidth) × \(asset.pixelHeight)"
        }
        let megapixels = Double(asset.pixelWidth * asset.pixelHeight) / 1_000_000
        return "\(megapixels.formatted(.number.precision(.fractionLength(0...1)))) MP · \(asset.pixelWidth) × \(asset.pixelHeight)"
    }

    /// "2.5 MB · IMG_0003.JPG"
    private var fileLine: String {
        [details?.fileSize.map { $0.formatted(.byteCount(style: .file)) }, details?.filename]
            .compactMap { $0 }
            .joined(separator: " · ")
    }

    fileprivate static func number(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...1)))
    }

    fileprivate static func shutterText(_ seconds: Double) -> (String, String?) {
        seconds < 1 ? ("1/\(Int((1 / seconds).rounded()))", nil) : (number(seconds), "s")
    }

    fileprivate static func exposureText(_ ev: Double) -> (String, String?) {
        ((ev > 0 ? "+" : "") + number(ev), "ev")
    }

    /// How far between 1/8000 s and 30 s, on a scale of stops.
    fileprivate static func shutterFraction(_ seconds: Double) -> Double {
        min(max(log2(seconds * 8000) / log2(30 * 8000), 0), 1)
    }

    /// Stops above ISO 50, out of eight (up to 12800).
    fileprivate static func isoSteps(_ iso: Int) -> Int {
        min(max(Int(log2(Double(max(iso, 1)) / 50).rounded()), 1), 8)
    }

    /// The horizontal angle of view of a 35 mm-equivalent focal length.
    fileprivate static func angleOfView(_ focal: Double) -> Double {
        2 * atan(18 / max(focal, 1)) * 180 / .pi
    }
}

// MARK: Instrument parts

private enum Instrument {
    static let accent = Color(red: 0.50, green: 0.96, blue: 0.89)
    static let text = Color(red: 0.90, green: 1.0, blue: 0.98)
    static let line = Color(red: 0.78, green: 1.0, blue: 0.98).opacity(0.16)
    static let track = Color(red: 0.78, green: 1.0, blue: 0.98).opacity(0.16)
    static let tick = Color(red: 0.78, green: 1.0, blue: 0.98).opacity(0.38)
}

private struct InstrumentLabel: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text.uppercased())
            .font(.avenir(size: 9.5, weight: .medium))
            .tracking(1.1)
            .foregroundStyle(Instrument.text.opacity(0.55))
    }
}

private extension View {
    /// A compartment in the glass: a hairline border and the faintest fill.
    func instrumentBox() -> some View {
        background(.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 14))
            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Instrument.line, lineWidth: 1) }
    }

    func instrumentGlow() -> some View {
        shadow(color: Instrument.accent.opacity(0.9), radius: 2.5)
    }
}

/// One setting: its name, its graphic, its value with a small unit.
private struct GaugeCell<Graphic: View>: View {
    let label: String
    /// The number and its unit; `nil` when the photo doesn't say.
    let value: (String, String?)?
    @ViewBuilder let graphic: Graphic

    var body: some View {
        VStack(spacing: 6) {
            InstrumentLabel(label)
            graphic
                .frame(width: 38, height: 38)
                .opacity(value == nil ? 0.35 : 1)
            Group {
                if let value {
                    Text(value.0).font(.avenir(size: 17, weight: .light))
                        + Text(value.1 ?? "").font(.avenir(size: 9)).foregroundStyle(Instrument.text.opacity(0.6))
                } else {
                    Text("–").font(.avenir(size: 17, weight: .light))
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        }
        .padding(.top, 9)
        .padding(.bottom, 8)
        .padding(.horizontal, 2)
        .frame(maxWidth: .infinity)
        .instrumentBox()
    }
}

private func point(_ center: CGPoint, _ radius: CGFloat, _ degrees: Double) -> CGPoint {
    let radians = (degrees - 90) * .pi / 180
    return CGPoint(x: center.x + radius * cos(radians), y: center.y + radius * sin(radians))
}

private func arc(_ center: CGPoint, _ radius: CGFloat, from start: Double, to end: Double) -> Path {
    Path { path in
        path.addArc(center: center, radius: radius, startAngle: .degrees(start - 90), endAngle: .degrees(end - 90), clockwise: false)
    }
}

/// A dial swept as far as the shutter stayed open, from 1/8000 s to 30 s.
private struct ShutterGauge: View {
    let fraction: Double?

    var body: some View {
        Canvas { context, size in
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            let r = size.width / 2 - 3
            context.stroke(arc(c, r, from: -150, to: 150), with: .color(Instrument.track), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
            for i in 0...10 {
                let a = -150 + Double(i) * 30
                var tick = Path()
                tick.move(to: point(c, r - 5, a))
                tick.addLine(to: point(c, r - 2, a))
                context.stroke(tick, with: .color(Instrument.tick), lineWidth: 1)
            }
            guard let fraction else { return }
            let end = -150 + 300 * fraction
            context.drawLayer { glow in
                glow.addFilter(.shadow(color: Instrument.accent.opacity(0.9), radius: 2.5))
                glow.stroke(arc(c, r, from: -150, to: end), with: .color(Instrument.accent), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                var hand = Path()
                hand.move(to: c)
                hand.addLine(to: point(c, r - 7, end))
                glow.stroke(hand, with: .color(Instrument.accent), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
                glow.fill(Path(ellipseIn: CGRect(x: c.x - 2, y: c.y - 2, width: 4, height: 4)), with: .color(Instrument.accent))
            }
        }
    }
}

/// Eight rising steps, lit up to the sensitivity used (ISO 50 to 12800).
private struct ISOGauge: View {
    let litSteps: Int?

    var body: some View {
        Canvas { context, size in
            let steps = 8
            let w = size.width / CGFloat(steps)
            context.drawLayer { layer in
                for i in 0..<steps {
                    let h = size.height * (0.22 + 0.78 * CGFloat(i + 1) / CGFloat(steps))
                    let rect = CGRect(x: CGFloat(i) * w + 1, y: size.height - h, width: w - 2.2, height: h)
                    let lit = i < (litSteps ?? 0)
                    if lit {
                        layer.drawLayer { glow in
                            glow.addFilter(.shadow(color: Instrument.accent.opacity(0.9), radius: 2.5))
                            glow.fill(Path(roundedRect: rect, cornerRadius: 1.2), with: .color(Instrument.accent))
                        }
                    } else {
                        layer.fill(Path(roundedRect: rect, cornerRadius: 1.2), with: .color(Instrument.track))
                    }
                }
            }
        }
    }
}

/// An iris that opens as wide as the aperture did: wide at ƒ1.4, nearly shut at ƒ22.
private struct ApertureGauge: View {
    let fNumber: Double?

    var body: some View {
        Canvas { context, size in
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            let R = size.width / 2 - 2
            let ring = Path(ellipseIn: CGRect(x: c.x - R, y: c.y - R, width: R * 2, height: R * 2))
            context.fill(ring, with: .color(Instrument.track.opacity(0.3)))
            context.stroke(ring, with: .color(Instrument.track), lineWidth: 2)
            let f = fNumber ?? 8
            let open = R * 0.9 * sqrt(1.4 / max(f, 1)) + R * 0.08
            var hexagon = Path()
            for i in 0..<6 {
                let a = Double(i) * 60 + 15
                var blade = Path()
                blade.move(to: point(c, open, a))
                blade.addLine(to: point(c, R, a + 38))
                context.stroke(blade, with: .color(Instrument.tick), lineWidth: 1)
                if i == 0 { hexagon.move(to: point(c, open, a)) } else { hexagon.addLine(to: point(c, open, a)) }
            }
            hexagon.closeSubpath()
            guard fNumber != nil else { return }
            context.drawLayer { glow in
                glow.addFilter(.shadow(color: Instrument.accent.opacity(0.9), radius: 2.5))
                glow.fill(hexagon, with: .color(Instrument.accent.opacity(0.9)))
            }
        }
    }
}

/// The lens's angle of view as a wedge: wide for a wide lens, a sliver for a telephoto.
private struct FocalGauge: View {
    /// Degrees.
    let angle: Double?

    var body: some View {
        Canvas { context, size in
            let c = CGPoint(x: size.width / 2, y: size.height - 3)
            let r = size.height - 8
            context.stroke(arc(c, r, from: -85, to: 85), with: .color(Instrument.track), lineWidth: 1.5)
            for a in stride(from: -80.0, through: 80, by: 20) {
                var tick = Path()
                tick.move(to: point(c, r + 1, a))
                tick.addLine(to: point(c, r + 4, a))
                context.stroke(tick, with: .color(Instrument.tick), lineWidth: 1)
            }
            guard let angle else { return }
            let half = min(angle, 170) / 2
            var wedge = Path()
            wedge.move(to: c)
            wedge.addArc(center: c, radius: r, startAngle: .degrees(-half - 90), endAngle: .degrees(half - 90), clockwise: false)
            wedge.closeSubpath()
            context.drawLayer { glow in
                glow.addFilter(.shadow(color: Instrument.accent.opacity(0.9), radius: 2.5))
                glow.fill(wedge, with: .color(Instrument.accent.opacity(0.22)))
                glow.stroke(wedge, with: .color(Instrument.accent), style: StrokeStyle(lineWidth: 1.6, lineJoin: .round))
                glow.fill(Path(ellipseIn: CGRect(x: c.x - 2.2, y: c.y - 2.2, width: 4.4, height: 4.4)), with: .color(Instrument.accent))
            }
        }
    }
}

/// A needle on a −3 to +3 scale.
private struct ExposureGauge: View {
    let ev: Double?

    var body: some View {
        Canvas { context, size in
            let c = CGPoint(x: size.width / 2, y: size.height * 0.86)
            let r = size.width * 0.56
            context.stroke(arc(c, r, from: -70, to: 70), with: .color(Instrument.track), lineWidth: 2)
            for i in -3...3 {
                let a = Double(i) / 3 * 70
                let major = i == 0 || abs(i) == 3
                var tick = Path()
                tick.move(to: point(c, r - (major ? 6 : 4), a))
                tick.addLine(to: point(c, r, a))
                context.stroke(tick, with: .color(major ? Instrument.tick : Instrument.track), lineWidth: 1.2)
            }
            let font = Font.avenir(size: 7)
            context.draw(Text("−").font(font).foregroundStyle(Instrument.tick), at: CGPoint(x: c.x - r + 2, y: c.y + 5))
            context.draw(Text("+").font(font).foregroundStyle(Instrument.tick), at: CGPoint(x: c.x + r - 2, y: c.y + 5))
            guard let ev else { return }
            let a = min(max(ev, -3), 3) / 3 * 70
            context.drawLayer { glow in
                glow.addFilter(.shadow(color: Instrument.accent.opacity(0.9), radius: 2.5))
                var needle = Path()
                needle.move(to: c)
                needle.addLine(to: point(c, r - 2, a))
                glow.stroke(needle, with: .color(Instrument.accent), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                glow.fill(Path(ellipseIn: CGRect(x: c.x - 2.6, y: c.y - 2.6, width: 5.2, height: 5.2)), with: .color(Instrument.accent))
            }
        }
    }
}

// MARK: Loading

/// A live blur of whatever is behind it, much lighter than the system materials and with none of
/// their tint or extra colour: just the photo, a little out of focus.
///
/// UIKit only offers its blur at full strength, so this runs the blur's appear animation part of the
/// way and holds it there.
struct BackdropBlur: UIViewRepresentable {
    /// Roughly the blur radius in points.
    var radius: CGFloat

    func makeUIView(context: Context) -> PartialBlurView { PartialBlurView(fraction: radius / 30) }
    func updateUIView(_ view: PartialBlurView, context: Context) { view.fraction = radius / 30 }
}

final class PartialBlurView: UIVisualEffectView {
    var fraction: CGFloat { didSet { if fraction != oldValue { restart() } } }
    private var animator: UIViewPropertyAnimator?

    init(fraction: CGFloat) {
        self.fraction = fraction
        super.init(effect: nil)
        isUserInteractionEnabled = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    // The animator is dropped when the app goes to the background, so start it again whenever the
    // view comes back on screen.
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { restart() } else { stop() }
    }

    private func restart() {
        stop()
        effect = nil
        let animator = UIViewPropertyAnimator(duration: 1, curve: .linear) { [weak self] in
            self?.effect = UIBlurEffect(style: .systemUltraThinMaterialDark)
        }
        animator.pausesOnCompletion = true
        animator.fractionComplete = min(max(fraction, 0), 1)
        self.animator = animator
    }

    private func stop() {
        animator?.stopAnimation(true)
        animator = nil
    }

    deinit {
        MainActor.assumeIsolated { animator?.stopAnimation(true) }
    }
}

/// Facts about the file behind a photo or video, read off the main thread.
nonisolated struct PhotoDetails: Sendable {
    /// The photo these came from, for drawing examples from it.
    var assetID: String?
    var filename: String?
    var fileSize: Int64?
    var format: String?
    var camera: String?
    var lens: String?
    // For the camera card.
    var make: String?
    var model: String?
    var lensMake: String?
    /// Shortest and longest focal length, then widest aperture at each, as the lens reports them.
    var lensSpecification: [Double]?
    var software: String?
    var pixelWidth: Int?
    var pixelHeight: Int?
    /// The lens's real focal length, before converting to 35 mm terms.
    var actualFocalLength: Double?
    var focalLength35: Double?
    var iso: Int?
    /// In 35 mm terms where the file says, otherwise the lens's actual focal length.
    var focalLength: Double?
    var exposureBias: Double?
    var aperture: Double?
    /// Seconds.
    var shutterSpeed: Double?

    struct Dial: Sendable {
        let symbol: String
        let value: String
        let label: String
    }

    /// ISO, focal length, exposure compensation, aperture, shutter speed: whichever are known.
    var dials: [Dial] {
        var dials: [Dial] = []
        if let iso { dials.append(Dial(symbol: "sun.max.fill", value: "\(iso)", label: "ISO")) }
        if let focalLength {
            dials.append(Dial(symbol: "scope", value: "\(Self.number(focalLength)) mm", label: "Focal"))
        }
        if let exposureBias {
            let sign = exposureBias > 0 ? "+" : ""
            dials.append(Dial(symbol: "plusminus.circle", value: "\(sign)\(Self.number(exposureBias)) ev", label: "Exposure"))
        }
        if let aperture { dials.append(Dial(symbol: "camera.aperture", value: "ƒ\(Self.number(aperture))", label: "Aperture")) }
        if let shutterSpeed {
            let value = shutterSpeed < 1 ? "1/\(Int((1 / shutterSpeed).rounded()))" : "\(Self.number(shutterSpeed))s"
            dials.append(Dial(symbol: "timer", value: value, label: "Shutter"))
        }
        return dials
    }

    /// Whether the file says anything about how it was shot. Screenshots and most downloads don't.
    var hasCameraSettings: Bool {
        iso != nil || focalLength != nil || exposureBias != nil || aperture != nil || shutterSpeed != nil
    }

    /// The same settings as one-line text.
    var settings: [String] { dials.map { $0.label == "ISO" ? "ISO \($0.value)" : $0.value } }

    fileprivate static func number(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...1)))
    }

    static func load(assetID: String) async -> PhotoDetails? {
        await Task.detached(priority: .userInitiated) { read(assetID: assetID) }.value
    }

    private static func read(assetID: String) -> PhotoDetails? {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [assetID], options: nil).firstObject else { return nil }
        var details = PhotoDetails()
        details.assetID = assetID

        let resources = PHAssetResource.assetResources(for: asset)
        if let original = resources.first(where: { $0.type == .photo || $0.type == .video }) ?? resources.first {
            details.filename = original.originalFilename
            details.fileSize = (original.value(forKey: "fileSize") as? NSNumber)?.int64Value
            details.format = formatName(original.uniformTypeIdentifier)
        }

        guard asset.mediaType == .image else { return details }

        let options = PHImageRequestOptions()
        options.isSynchronous = true
        options.isNetworkAccessAllowed = true
        options.version = .original
        var properties: [CFString: Any]?
        PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { data, _, _, _ in
            guard let data, let source = CGImageSourceCreateWithData(data as CFData, nil) else { return }
            properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        }
        guard let properties else { return details }

        let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]

        let make = tiff[kCGImagePropertyTIFFMake] as? String
        let model = tiff[kCGImagePropertyTIFFModel] as? String
        if let model {
            // Most cameras repeat the maker in the model ("Canon EOS R5", or "NIKON D800E" from
            // "NIKON CORPORATION"); don't say it twice.
            let brand = make?.split(separator: " ").first.map(String.init) ?? ""
            if let make, brand.isEmpty || !model.localizedCaseInsensitiveContains(brand) {
                details.camera = "\(make) \(model)"
            } else {
                details.camera = model
            }
        } else {
            details.camera = make
        }
        details.lens = exif[kCGImagePropertyExifLensModel] as? String
        details.make = make
        details.model = model
        details.lensMake = exif[kCGImagePropertyExifLensMake] as? String
        details.lensSpecification = (exif[kCGImagePropertyExifLensSpecification] as? [NSNumber])?.map(\.doubleValue)
        details.software = tiff[kCGImagePropertyTIFFSoftware] as? String
        details.pixelWidth = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue
        details.pixelHeight = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue
        details.actualFocalLength = (exif[kCGImagePropertyExifFocalLength] as? NSNumber)?.doubleValue
        details.focalLength35 = (exif[kCGImagePropertyExifFocalLenIn35mmFilm] as? NSNumber).flatMap { $0.intValue > 0 ? $0.doubleValue : nil }

        details.iso = (exif[kCGImagePropertyExifISOSpeedRatings] as? [NSNumber])?.first?.intValue
        if let focal = exif[kCGImagePropertyExifFocalLenIn35mmFilm] as? NSNumber, focal.intValue > 0 {
            details.focalLength = focal.doubleValue
        } else {
            details.focalLength = (exif[kCGImagePropertyExifFocalLength] as? NSNumber)?.doubleValue
        }
        details.exposureBias = (exif[kCGImagePropertyExifExposureBiasValue] as? NSNumber)?.doubleValue
        details.aperture = (exif[kCGImagePropertyExifFNumber] as? NSNumber)?.doubleValue
        if let time = exif[kCGImagePropertyExifExposureTime] as? NSNumber, time.doubleValue > 0 {
            details.shutterSpeed = time.doubleValue
        }
        return details
    }

    private static func formatName(_ identifier: String) -> String? {
        switch identifier {
        case "public.heic": "HEIC"
        case "public.jpeg": "JPEG"
        case "com.apple.quicktime-movie": "MOV"
        default: UTType(identifier)?.preferredFilenameExtension?.uppercased()
        }
    }
}

// MARK: Small gauges

/// The gauge row in miniature, for the long-press popover: five small tiles with a tiny gauge each.
struct MiniGaugeRow: View {
    let details: PhotoDetails?

    var body: some View {
        let d = details
        HStack(spacing: 5) {
            MiniGaugeChip(label: "Shutter", value: d?.shutterSpeed.map(PhotoInfoPanel.shutterText)) {
                ShutterGauge(fraction: d?.shutterSpeed.map(PhotoInfoPanel.shutterFraction))
            }
            .settingInfo(.shutter, details: d)
            MiniGaugeChip(label: "ISO", value: d?.iso.map { (String($0), nil) }) {
                ISOGauge(litSteps: d?.iso.map(PhotoInfoPanel.isoSteps))
            }
            .settingInfo(.iso, details: d)
            MiniGaugeChip(label: "Aper", value: d?.aperture.map { ("ƒ" + PhotoInfoPanel.number($0), nil) }) {
                ApertureGauge(fNumber: d?.aperture)
            }
            .settingInfo(.aperture, details: d)
            MiniGaugeChip(label: "Focal", value: d?.focalLength.map { (PhotoInfoPanel.number($0.rounded()), "mm") }) {
                FocalGauge(angle: d?.focalLength.map(PhotoInfoPanel.angleOfView))
            }
            .settingInfo(.focalLength, details: d)
            MiniGaugeChip(label: "Exp", value: d?.exposureBias.map(PhotoInfoPanel.exposureText)) {
                ExposureGauge(ev: d?.exposureBias)
            }
            .settingInfo(.exposure, details: d)
        }
    }
}

private struct MiniGaugeChip<Graphic: View>: View {
    let label: String
    let value: (String, String?)?
    @ViewBuilder let graphic: Graphic

    var body: some View {
        VStack(spacing: 2) {
            Text(label.uppercased())
                .font(.avenir(size: 8, weight: .medium))
                .tracking(0.7)
                .foregroundStyle(.white.opacity(0.45))
            // Drawn at full size and shrunk, so the lines and glow thin out with it.
            graphic
                .frame(width: 38, height: 38)
                .scaleEffect(0.5)
                .frame(width: 19, height: 19)
                .opacity(value == nil ? 0.35 : 1)
                .padding(.vertical, 1)
            Group {
                if let value {
                    Text(value.0).font(.avenir(size: 13))
                        + Text(value.1 ?? "").font(.avenir(size: 8)).foregroundStyle(.white.opacity(0.55))
                } else {
                    Text("–").font(.avenir(size: 13))
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        }
        .padding(.top, 6)
        .padding(.bottom, 5)
        .frame(maxWidth: .infinity)
        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label): \(value.map { $0.0 + ($0.1 ?? "") } ?? "unknown")")
    }
}

#if DEBUG
#Preview("Gauges") {
    MiniGaugeRow(details: PreviewSamples.details)
        .padding()
        .background(Color.page)
        .preferredColorScheme(.dark)
}
#endif
