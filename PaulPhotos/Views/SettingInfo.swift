import SwiftUI

/// One of the five camera settings shown as gauges, with what it means and how to use it.
enum CameraSetting: String, CaseIterable, Identifiable {
    case shutter, iso, aperture, focalLength, exposure

    var id: Self { self }

    var title: String {
        switch self {
        case .shutter: "Shutter speed"
        case .iso: "ISO"
        case .aperture: "Aperture"
        case .focalLength: "Focal length"
        case .exposure: "Exposure compensation"
        }
    }

    var symbol: String {
        switch self {
        case .shutter: "timer"
        case .iso: "sun.max"
        case .aperture: "camera.aperture"
        case .focalLength: "scope"
        case .exposure: "plusminus.circle"
        }
    }

    var howItWorks: String {
        switch self {
        case .shutter:
            "How long the sensor collects light for each photo. Faster speeds freeze motion; slower ones let in more light but blur anything that moves, including your hands. Each halving or doubling is one stop of light."
        case .iso:
            "How much the sensor's signal is amplified. Raising it lets you shoot in dimmer light with a faster shutter, but it amplifies noise too, so photos get grainier and lose fine detail. Doubling ISO adds one stop of brightness."
        case .aperture:
            "The size of the opening light passes through, written as an ƒ-number: smaller numbers mean a wider opening. Wider lets in more light and narrows what's in focus, blurring the background. On a phone each lens has a fixed aperture."
        case .focalLength:
            "How zoomed in the lens is, given here as the 35 mm film equivalent so lenses can be compared. Shorter focal lengths see wider and exaggerate depth; longer ones see narrower and flatten a scene, which flatters faces."
        case .exposure:
            "A nudge to how bright the camera decided the photo should be, in stops. +1 doubles the light, −1 halves it. Cameras aim for an average grey, so bright scenes like snow come out dull and dark ones too bright unless you correct them."
        }
    }

    var tips: [String] {
        switch self {
        case .shutter: [
            "To freeze sports, pets or kids, aim for 1/500 s or faster.",
            "Handheld, keep it faster than 1 ÷ focal length (1/50 s at 50 mm).",
            "Silky waterfalls and light trails need ½ s or more on a tripod.",
        ]
        case .iso: [
            "Keep it as low as the light allows for the cleanest image.",
            "A little grain beats a blurry photo: raise ISO before slowing the shutter too far.",
            "Night mode stacks several frames, keeping ISO lower than one shot could.",
        ]
        case .aperture: [
            "ƒ1.4 to ƒ2.8 separates a subject from its background.",
            "ƒ8 to ƒ11 keeps landscapes sharp from front to back.",
            "On iPhone, Portrait mode fakes a wider aperture you can change afterwards.",
        ]
        case .focalLength: [
            "Around 24–28 mm suits rooms, landscapes and street scenes.",
            "50 mm is close to how your eye sees; 85 mm and up flatters portraits.",
            "Step back and zoom in for portraits; close up with a wide lens stretches faces.",
        ]
        case .exposure: [
            "Brighten (+) snow, beaches and white backdrops so they don't look grey.",
            "Darken (−) to keep sunsets rich and stop bright skies blowing out.",
            "On iPhone, tap to focus, then drag the sun up or down.",
        ]
        }
    }

    /// The value as shown on the gauge, or `nil` when the photo doesn't record it.
    func value(in details: PhotoDetails?) -> String? {
        guard let details else { return nil }
        switch self {
        case .shutter:
            return details.shutterSpeed.map { $0 < 1 ? "1/\(Int((1 / $0).rounded())) s" : "\(Self.number($0)) s" }
        case .iso:
            return details.iso.map { "ISO \($0)" }
        case .aperture:
            return details.aperture.map { "ƒ\(Self.number($0))" }
        case .focalLength:
            return details.focalLength.map { "\(Self.number($0.rounded())) mm" }
        case .exposure:
            return details.exposureBias.map { ($0 > 0 ? "+" : "") + Self.number($0) + " ev" }
        }
    }

    /// What this photo's value means, in a sentence.
    func reading(in details: PhotoDetails?) -> String? {
        guard let details else { return nil }
        switch self {
        case .shutter:
            guard let s = details.shutterSpeed else { return nil }
            switch s {
            case ..<(1.0 / 1000): return "Very fast: freezes quick motion like splashing water or a ball in flight."
            case ..<(1.0 / 250): return "Fast: freezes most everyday movement."
            case ..<(1.0 / 60): return "A normal handheld speed: sharp for anything that isn't moving quickly."
            case ..<(1.0 / 8): return "Slow: moving things may blur, and a steady hand or stabilisation helps."
            default: return "A long exposure: motion becomes streaks, usually from a tripod or Night mode."
            }
        case .iso:
            guard let iso = details.iso else { return nil }
            switch iso {
            case ...100: return "Low: plenty of light, so the cleanest image the sensor can make."
            case ...400: return "Moderate: a little boost, still clean."
            case ...1600: return "High: dim light, so expect some grain and softer fine detail."
            default: return "Very high: a dark scene, with visible grain and heavy noise reduction."
            }
        case .aperture:
            guard let f = details.aperture else { return nil }
            switch f {
            case ...2: return "Wide open: lots of light in and the shallowest focus."
            case ...4: return "Fairly wide: some softness behind the subject."
            case ...8: return "Middle: sharp across most of the frame, a landscape sweet spot."
            default: return "Narrow: deep focus from near to far, but it needs a lot of light."
            }
        case .focalLength:
            guard let mm = details.focalLength else { return nil }
            let angle = Int((2 * atan(18 / max(mm, 1)) * 180 / .pi).rounded())
            let kind = switch mm {
            case ..<20: "Ultra wide"
            case ..<35: "Wide, like an iPhone's main camera"
            case ..<70: "Normal, close to what your eye sees"
            case ..<135: "Short telephoto, the classic portrait range"
            default: "Telephoto"
            }
            return "\(kind): about \(angle)° across."
        case .exposure:
            guard let ev = details.exposureBias else { return nil }
            if abs(ev) < 0.05 { return "None: the photo is exactly as bright as the camera judged it." }
            let stops = Self.number(abs(ev))
            return ev > 0
                ? "Brightened by \(stops) \(abs(ev) == 1 ? "stop" : "stops") over what the camera chose."
                : "Darkened by \(stops) \(abs(ev) == 1 ? "stop" : "stops") under what the camera chose."
        }
    }

    private static func number(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...1)))
    }
}

/// The card that opens from a gauge: this photo's value and what it means, how the setting works,
/// and tips for using it.
struct SettingInfoCard: View {
    let setting: CameraSetting
    let details: PhotoDetails?

    private static let accent = Color(red: 0.50, green: 0.96, blue: 0.89)

    var body: some View {
        // Scrolls only when the popover is squeezed for room, so nothing gets cut off.
        ViewThatFits(in: .vertical) {
            card
            ScrollView { card }
                .scrollIndicators(.hidden)
                // Kept out of the popover's arrow while scrolling.
                .clipped()
        }
        .frame(width: 300)
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Label(setting.title, systemImage: setting.symbol)
                    .labelStyle(SettingTitleStyle())
                Spacer(minLength: 10)
                if let value = setting.value(in: details) {
                    Text(value)
                        .font(.avenir(size: 15, weight: .semibold))
                        .foregroundStyle(Self.accent)
                }
            }

            Text(setting.reading(in: details) ?? "This photo doesn't record it.")
                .font(.avenir(size: 13))
                .foregroundStyle(.white.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)

            if let assetID = details?.assetID {
                SettingComparison(setting: setting, details: details, assetID: assetID)
                    .padding(.top, 12)
            }

            Rectangle()
                .fill(.white.opacity(0.14))
                .frame(height: 0.5)
                .padding(.vertical, 12)

            heading("How it works")
            Text(setting.howItWorks)
                .font(.avenir(size: 13))
                .foregroundStyle(.white.opacity(0.75))
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4)

            heading("Tips")
                .padding(.top, 14)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(setting.tips, id: \.self) { tip in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Circle()
                            .fill(Self.accent)
                            .frame(width: 4, height: 4)
                            .offset(y: -2)
                        Text(tip)
                            .font(.avenir(size: 13))
                            .foregroundStyle(.white.opacity(0.75))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(.top, 5)
        }
        .padding(18)
        .frame(width: 300, alignment: .leading)
    }

    private func heading(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.avenir(size: 10, weight: .medium))
            .tracking(1)
            .foregroundStyle(.white.opacity(0.45))
    }
}

private struct SettingTitleStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 7) {
            configuration.icon
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white.opacity(0.55))
            configuration.title
                .font(.avenir(size: 16, weight: .semibold))
        }
    }
}

extension View {
    /// Makes a gauge tappable, opening a card about its setting.
    func settingInfo(_ setting: CameraSetting, details: PhotoDetails?) -> some View {
        modifier(SettingInfoButton(setting: setting, details: details))
    }
}

private struct SettingInfoButton: ViewModifier {
    let setting: CameraSetting
    let details: PhotoDetails?
    @State private var isShown = false
    /// Where it sits on screen, to open the card downwards when there's no room above the island.
    @State private var frame: CGRect = .zero

    func body(content: Content) -> some View {
        Button { isShown = true } label: { content }
            .buttonStyle(GaugePress())
            .accessibilityHint("Shows what \(setting.title.lowercased()) means")
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
            .popover(isPresented: $isShown, arrowEdge: IslandClearance.arrowEdge(below: frame, height: 530)) {
                SettingInfoCard(setting: setting, details: details)
                    .presentationCompactAdaptation(.popover)
            }
            .sensoryFeedback(.selection, trigger: isShown) { _, shown in shown }
    }
}

/// A gauge sinks a little under your finger.
private struct GaugePress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(.spring(duration: 0.2, bounce: 0.3), value: configuration.isPressed)
    }
}

#if DEBUG
#Preview("Setting cards") {
    ScrollView {
        VStack(spacing: 30) {
            ForEach(CameraSetting.allCases) { setting in
                SettingInfoCard(setting: setting, details: PreviewSamples.details)
                    .frame(width: 330)
            }
        }
        .padding()
    }
    .background(Color.page)
    .preferredColorScheme(.dark)
}
#endif
