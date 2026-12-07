import SwiftUI
import UIKit

extension View {
    /// Makes the Camera box tappable when the photo says what took it, opening a card about it.
    func cameraInfo(_ details: PhotoDetails?) -> some View {
        modifier(CameraInfoButton(details: details))
    }
}

private struct CameraInfoButton: ViewModifier {
    let details: PhotoDetails?
    @State private var isShown = false

    func body(content: Content) -> some View {
        if let details, details.camera != nil {
            Button { isShown = true } label: {
                content.contentShape(Rectangle())
            }
            .buttonStyle(CameraPress())
            .accessibilityHint("Shows details about this camera")
            // Always opens upward, above the camera name.
            .popover(isPresented: $isShown, arrowEdge: .bottom) {
                CameraInfoCard(details: details)
                    .presentationCompactAdaptation(.popover)
            }
            .sensoryFeedback(.selection, trigger: isShown) { _, shown in shown }
        } else {
            content
        }
    }
}

private struct CameraPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(.spring(duration: 0.2, bounce: 0.3), value: configuration.isPressed)
    }
}

/// What took the photo: a picture of the camera and a few lines about it from Wikipedia (when it
/// has an article), then the technical details the photo itself records.
struct CameraInfoCard: View {
    let details: PhotoDetails

    @State private var article: CameraLookup.Article?
    @State private var isLooking = true

    private static let accent = Color(red: 0.50, green: 0.96, blue: 0.89)

    var body: some View {
        ViewThatFits(in: .vertical) {
            card
            ScrollView { card }
                .scrollIndicators(.hidden)
                .clipped()
        }
        .frame(width: 310)
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .task {
            guard let name = details.camera else { return }
            article = await CameraLookup.shared.article(for: name)
            isLooking = false
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            picture

            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Image(systemName: isPhone ? "iphone" : "camera")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.55))
                Text(details.camera ?? "Camera")
                    .font(.avenir(size: 16, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 14)

            if let summary = article?.summary {
                Text(summary)
                    .font(.avenir(size: 13))
                    .foregroundStyle(.white.opacity(0.78))
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
                if let url = article?.url {
                    Link(destination: url) {
                        Label("Wikipedia", systemImage: "arrow.up.right")
                            .labelStyle(TrailingIcon())
                            .font(.avenir(size: 12, weight: .semibold))
                            .foregroundStyle(Self.accent)
                    }
                    .padding(.top, 6)
                }
            } else if isLooking {
                Text("Looking it up…")
                    .font(.avenir(size: 13))
                    .foregroundStyle(.white.opacity(0.5))
                    .padding(.top, 6)
            }

            Rectangle()
                .fill(.white.opacity(0.14))
                .frame(height: 0.5)
                .padding(.vertical, 12)

            Text("FROM THIS PHOTO")
                .font(.avenir(size: 10, weight: .medium))
                .tracking(1)
                .foregroundStyle(.white.opacity(0.45))
                .padding(.bottom, 6)

            VStack(spacing: 7) {
                ForEach(specs, id: \.0) { name, value in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(name)
                            .font(.avenir(size: 12))
                            .foregroundStyle(.white.opacity(0.55))
                            .frame(width: 84, alignment: .leading)
                        Text(value)
                            .font(.avenir(size: 13, weight: .medium))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .padding(18)
        .frame(width: 310, alignment: .leading)
    }

    /// The camera's photo, cut out of its white backdrop where it had one so it sits right on the
    /// card; anything else keeps its own background, with rounded corners.
    @ViewBuilder private var picture: some View {
        if let image = article?.image {
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .clipShape(.rect(cornerRadius: BackgroundCutout.isCutOut(image) ? 0 : 14))
                .shadow(color: .black.opacity(BackgroundCutout.isCutOut(image) ? 0.45 : 0), radius: 10, y: 6)
                .frame(maxWidth: .infinity)
                .frame(height: 170)
                .transition(.opacity)
        } else if isLooking {
            RoundedRectangle(cornerRadius: 14)
                .fill(.white.opacity(0.06))
                .frame(height: 170)
                .overlay { ProgressView().tint(.white) }
        }
    }

    private var isPhone: Bool {
        let name = (details.camera ?? "").lowercased()
        return name.contains("iphone") || name.contains("pixel") || name.contains("galaxy")
    }

    // MARK: Specs

    private var specs: [(String, String)] {
        var rows: [(String, String)] = []
        if let make = details.make { rows.append(("Maker", make.capitalizedMaker)) }
        if let model = details.model { rows.append(("Model", model)) }
        if let lens = details.lens { rows.append(("Lens", lens)) }
        if let range = lensRange { rows.append(("Lens range", range)) }
        if let sensor = sensor { rows.append(("Sensor", sensor)) }
        if let crop = cropFactor, crop > 1.05 {
            rows.append(("Crop factor", "×" + crop.formatted(.number.precision(.fractionLength(1)))))
        }
        if let resolution { rows.append(("Resolution", resolution)) }
        if let software = details.software { rows.append(("Software", software)) }
        return rows
    }

    /// "24–70 mm ƒ2.8", "1.5–6.9 mm ƒ1.8–2.8"
    private var lensRange: String? {
        guard let spec = details.lensSpecification, spec.count >= 4 else { return nil }
        let valid = spec.map { $0.isFinite && $0 > 0 ? $0 : nil }
        guard let short = valid[0] else { return nil }
        func number(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0...1))) }
        var text = number(short)
        if let long = valid[1], long - short > 0.05 { text += "–" + number(long) }
        text += " mm"
        if let wide = valid[2] {
            text += " ƒ" + number(wide)
            if let tele = valid[3], abs(tele - wide) > 0.05 { text += "–" + number(tele) }
        }
        return text
    }

    /// How much smaller the sensor is than 35 mm film, from the two focal lengths the photo records.
    private var cropFactor: Double? {
        guard let real = details.actualFocalLength, real > 0, let full = details.focalLength35, full > 0 else { return nil }
        return full / real
    }

    /// Its size class, and roughly how big it is.
    private var sensor: String? {
        guard let crop = cropFactor else { return nil }
        let name = switch crop {
        case ..<1.1: "Full frame"
        case ..<1.4: "APS-H"
        case ..<1.75: "APS-C"
        case ..<2.3: "Four Thirds"
        case ..<3.2: "1-inch type"
        default: isPhone ? "Phone sensor" : "Compact sensor"
        }
        // 35 mm film's diagonal, shrunk by the crop factor, in the photo's shape.
        let diagonal = 43.27 / crop
        var aspect = 3.0 / 2.0
        if let w = details.pixelWidth, let h = details.pixelHeight, w > 0, h > 0 {
            aspect = Double(max(w, h)) / Double(min(w, h))
        }
        let height = diagonal / (aspect * aspect + 1).squareRoot()
        let width = height * aspect
        func mm(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(value < 10 ? 1 : 0))) }
        return "\(name), about \(mm(width)) × \(mm(height)) mm"
    }

    private var resolution: String? {
        guard let w = details.pixelWidth, let h = details.pixelHeight, w > 0, h > 0 else { return nil }
        let megapixels = Double(w * h) / 1_000_000
        return "\(megapixels.formatted(.number.precision(.fractionLength(1)))) MP · \(w) × \(h)"
    }
}

private struct TrailingIcon: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) {
            configuration.title
            configuration.icon.font(.system(size: 9, weight: .bold))
        }
    }
}

private extension String {
    /// "NIKON CORPORATION" reads as "Nikon Corporation"; "Apple" stays as it is.
    var capitalizedMaker: String {
        self == uppercased() ? capitalized : self
    }
}

/// Finds a camera's Wikipedia article: its opening lines, and its picture. Remembered for the
/// rest of the session, so flicking between photos from the same camera doesn't ask again.
@MainActor
final class CameraLookup {
    static let shared = CameraLookup()

    struct Article {
        let title: String
        let summary: String?
        let image: UIImage?
        let url: URL?
    }

    private var cache: [String: Article?] = [:]

    func article(for camera: String) async -> Article? {
        if let cached = cache[camera] { return cached }
        let found = await Self.fetch(camera)
        cache[camera] = found
        return found
    }

    private nonisolated static func fetch(_ camera: String) async -> Article? {
        var components = URLComponents(string: "https://en.wikipedia.org/w/api.php")!
        components.queryItems = [
            URLQueryItem(name: "action", value: "query"),
            URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "generator", value: "search"),
            URLQueryItem(name: "gsrsearch", value: camera),
            URLQueryItem(name: "gsrlimit", value: "1"),
            URLQueryItem(name: "prop", value: "pageimages|extracts|info"),
            URLQueryItem(name: "piprop", value: "thumbnail"),
            URLQueryItem(name: "pithumbsize", value: "600"),
            URLQueryItem(name: "exintro", value: "1"),
            URLQueryItem(name: "explaintext", value: "1"),
            URLQueryItem(name: "exsentences", value: "3"),
            URLQueryItem(name: "inprop", value: "url"),
        ]
        guard let url = components.url,
              let data = try? await download(url),
              let response = try? JSONDecoder().decode(SearchResponse.self, from: data),
              let page = response.query?.pages.values.first else { return nil }

        var image: UIImage?
        if let source = page.thumbnail?.source, let imageURL = URL(string: source),
           let imageData = try? await download(imageURL) {
            // Off the main thread: lifting the camera off its backdrop takes a moment.
            image = await Task.detached(priority: .userInitiated) {
                UIImage(data: imageData).map { BackgroundCutout.removingWhite(from: $0) ?? $0 }
            }.value
        }
        let summary = page.extract?.trimmingCharacters(in: .whitespacesAndNewlines)
        return Article(
            title: page.title,
            summary: summary?.isEmpty == false ? summary : nil,
            image: image,
            url: page.fullurl.flatMap(URL.init(string:))
        )
    }

    private nonisolated static func download(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        // Wikipedia asks apps to name themselves.
        request.setValue("PaulPhotos/1.0 (iOS)", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 15
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return data
    }

    nonisolated private struct SearchResponse: Decodable {
        let query: Query?
        struct Query: Decodable { let pages: [String: Page] }
        struct Page: Decodable {
            let title: String
            let extract: String?
            let fullurl: String?
            let thumbnail: Thumbnail?
        }
        struct Thumbnail: Decodable { let source: String }
    }
}

#if DEBUG
#Preview("Camera card") {
    CameraInfoCard(details: PreviewSamples.details)
        .frame(width: 330)
        .padding()
        .background(Color.page)
        .preferredColorScheme(.dark)
}
#endif
