import CoreImage
import CoreImage.CIFilterBuiltins
import Photos
import SwiftUI
import UIKit

/// Three little copies of the photo side by side, each made to look as if it had been taken at a
/// different value of the setting: blurred by a slower shutter, grainier at a higher ISO, and so
/// on. The one nearest this photo's own value is ringed.
struct SettingComparison: View {
    let setting: CameraSetting
    let details: PhotoDetails?
    let assetID: String

    @State private var tiles: [UIImage] = []

    private static let accent = Color(red: 0.50, green: 0.96, blue: 0.89)
    private static let side: CGFloat = 80

    var body: some View {
        let examples = SettingExample.examples(for: setting, details: details)
        let nearest = SettingExample.nearest(examples, setting: setting, details: details)
        HStack(spacing: 10) {
            ForEach(Array(examples.enumerated()), id: \.offset) { index, example in
                VStack(spacing: 5) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(.white.opacity(0.08))
                        if index < tiles.count {
                            Image(uiImage: tiles[index])
                                .resizable()
                                .scaledToFill()
                                .transition(.opacity)
                        }
                    }
                    .frame(width: Self.side, height: Self.side)
                    .clipShape(.rect(cornerRadius: 8, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(index == nearest ? Self.accent : .white.opacity(0.12),
                                          lineWidth: index == nearest ? 1.5 : 0.5)
                    }
                    Text(example.label)
                        .font(.avenir(size: 11, weight: index == nearest ? .semibold : .regular))
                        .foregroundStyle(index == nearest ? Self.accent : .white.opacity(0.6))
                        .monospacedDigit()
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(example.label + (index == nearest ? ", closest to this photo" : ""))
            }
        }
        .animation(.easeOut(duration: 0.2), value: tiles.count)
        .task(id: assetID) { await render(examples) }
    }

    private func render(_ examples: [SettingExample]) async {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [assetID], options: nil).firstObject else { return }
        let pixels = Self.side * 3
        // Focal length crops in up to 4×, so it starts from a bigger picture to stay sharp.
        let load = setting == .focalLength ? pixels * 4 : pixels
        // Taken from the latest image the loader hands over, so a sharper one replaces the first.
        for await image in ImageLoader.images(for: asset, targetSize: CGSize(width: load, height: load), contentMode: .aspectFill) {
            let setting = setting
            let made = await Task.detached(priority: .userInitiated) {
                SettingExample.render(examples, setting: setting, from: image, side: pixels)
            }.value
            if !made.isEmpty { tiles = made }
        }
    }
}

/// One of the three values a comparison shows, and how strongly to apply its effect.
nonisolated struct SettingExample: Sendable {
    let label: String
    /// The setting's value, for finding the one nearest the photo's (in stops where that fits).
    let value: Double
    /// How much of the effect: blur radius, grain, background blur, zoom or stops, as a fraction
    /// of the tile's size where it's a distance.
    let amount: Double

    static func examples(for setting: CameraSetting, details: PhotoDetails?) -> [SettingExample] {
        switch setting {
        case .shutter: [
            SettingExample(label: "1/1000 s", value: 1.0 / 1000, amount: 0),
            SettingExample(label: "1/30 s", value: 1.0 / 30, amount: 0.007),
            SettingExample(label: "½ s", value: 0.5, amount: 0.035),
        ]
        case .iso: [
            SettingExample(label: "ISO 100", value: 100, amount: 0),
            SettingExample(label: "ISO 1600", value: 1600, amount: 0.14),
            SettingExample(label: "ISO 6400", value: 6400, amount: 0.30),
        ]
        case .aperture: [
            SettingExample(label: "ƒ1.8", value: 1.8, amount: 0.045),
            SettingExample(label: "ƒ5.6", value: 5.6, amount: 0.016),
            SettingExample(label: "ƒ16", value: 16, amount: 0),
        ]
        case .focalLength: {
            // Starting from this photo's own focal length, since it can only be cropped, not widened.
            let base = (details?.focalLength ?? 26).rounded()
            return [1.0, 2, 4].map { zoom in
                SettingExample(label: "\(Int(base * zoom)) mm", value: base * zoom, amount: zoom)
            }
        }()
        case .exposure: [
            SettingExample(label: "−1 ev", value: -1, amount: -1),
            SettingExample(label: "0 ev", value: 0, amount: 0),
            SettingExample(label: "+1 ev", value: 1, amount: 1),
        ]
        }
    }

    /// Which example is closest to the photo's value, or `nil` when the photo doesn't record it.
    static func nearest(_ examples: [SettingExample], setting: CameraSetting, details: PhotoDetails?) -> Int? {
        let own: Double? = switch setting {
        case .shutter: details?.shutterSpeed
        case .iso: details?.iso.map(Double.init)
        case .aperture: details?.aperture
        case .focalLength: details?.focalLength
        case .exposure: details?.exposureBias
        }
        guard let own else { return nil }
        // Exposure is already in stops; the rest compare on a log scale, as stops do.
        let measure: (Double) -> Double = setting == .exposure ? { $0 } : { log2(max($0, 0.0001)) }
        return examples.indices.min { abs(measure(examples[$0].value) - measure(own)) < abs(measure(examples[$1].value) - measure(own)) }
    }

    private static let context = CIContext(options: [.cacheIntermediates: false])

    static func render(_ examples: [SettingExample], setting: CameraSetting, from image: UIImage, side: CGFloat) -> [UIImage] {
        guard let cg = image.cgImage else { return [] }
        var source = CIImage(cgImage: cg).oriented(CGImagePropertyOrientation(image.imageOrientation))
        // A centred square of the photo, at whatever size it came in.
        let extent = source.extent
        let short = min(extent.width, extent.height)
        source = source
            .cropped(to: CGRect(x: extent.midX - short / 2, y: extent.midY - short / 2, width: short, height: short))
            .transformed(by: CGAffineTransform(translationX: -(extent.midX - short / 2), y: -(extent.midY - short / 2)))
        let square = CGRect(x: 0, y: 0, width: side, height: side)

        return examples.compactMap { example in
            // Scaled to the tile, and for a longer lens, into the middle of it: a longer lens sees
            // a smaller patch from the same spot.
            let zoom = setting == .focalLength ? max(example.amount, 1) : 1
            let scale = side * zoom / short
            let tile = source.transformed(by: CGAffineTransform(translationX: -short / 2, y: -short / 2)
                .concatenating(CGAffineTransform(scaleX: scale, y: scale))
                .concatenating(CGAffineTransform(translationX: side / 2, y: side / 2)))
            let output = apply(example, setting: setting, to: tile, side: side).cropped(to: square)
            guard let made = context.createCGImage(output, from: square) else { return nil }
            return UIImage(cgImage: made)
        }
    }

    private static func apply(_ example: SettingExample, setting: CameraSetting, to image: CIImage, side: CGFloat) -> CIImage {
        let amount = example.amount
        switch setting {
        case .shutter:
            // Things that move smear sideways; here the whole frame does, like a shaky hand.
            guard amount > 0 else { return image }
            let blur = CIFilter.motionBlur()
            blur.inputImage = image.clampedToExtent()
            blur.radius = Float(amount * side)
            blur.angle = 0.25
            return blur.outputImage ?? image

        case .iso:
            guard amount > 0 else { return image }
            // Mostly brightness grain with a little colour speckle, overlaid around mid-grey so it
            // doesn't lighten or darken the picture, and a touch of softening from the camera's
            // noise reduction.
            let k = amount * 2
            // Opaque first: the generator's alpha is random too, which would blow the colours up.
            let random = CIFilter.randomGenerator().outputImage!.cropped(to: image.extent)
                .settingAlphaOne(in: image.extent)
            let grain = random.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: k * 0.8, y: k * 0.2, z: 0, w: 0),
                "inputGVector": CIVector(x: k * 0.8, y: 0, z: k * 0.2, w: 0),
                "inputBVector": CIVector(x: k * 0.8, y: k * 0.1, z: k * 0.1, w: 0),
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputBiasVector": CIVector(x: 0.5 - k / 2, y: 0.5 - k / 2, z: 0.5 - k / 2, w: 1),
            ])
            // Mixed in on the photo's display (gamma) values, as a sensor's grain looks, not on
            // linear light, where even noise reads as bright specks.
            let soft = image.clampedToExtent().applyingGaussianBlur(sigma: amount * 2.5).cropped(to: image.extent)
                .applyingFilter("CILinearToSRGBToneCurve")
            return grain.applyingFilter("CIOverlayBlendMode", parameters: [kCIInputBackgroundImageKey: soft])
                .applyingFilter("CISRGBToneCurveToLinear")

        case .aperture:
            // Sharp in the middle, where the subject usually is, blurring towards the edges.
            guard amount > 0 else { return image }
            let mask = CIFilter.radialGradient()
            mask.center = CGPoint(x: side / 2, y: side / 2)
            mask.radius0 = Float(side * 0.16)
            mask.radius1 = Float(side * 0.5)
            mask.color0 = .black
            mask.color1 = .white
            let blur = CIFilter.maskedVariableBlur()
            blur.inputImage = image.clampedToExtent()
            blur.mask = mask.outputImage
            blur.radius = Float(amount * side)
            return blur.outputImage ?? image

        case .focalLength:
            return image  // Already cropped in when it was scaled to the tile.

        case .exposure:
            guard amount != 0 else { return image }
            let exposure = CIFilter.exposureAdjust()
            exposure.inputImage = image
            exposure.ev = Float(amount)
            return exposure.outputImage ?? image
        }
    }
}
