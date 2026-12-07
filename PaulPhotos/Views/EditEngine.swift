import CoreImage
import ImageIO
import Photos
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Hands a value that isn't marked Sendable to another task, when only one side uses it at a time.
nonisolated struct Unchecked<T>: @unchecked Sendable {
    let value: T
}

/// Everything about an edit. Saved with the photo, so Photos shows it and can revert it.
nonisolated struct EditState: Codable, Equatable, Sendable {
    // Adjust: −1…1, except vignette, 0…1.
    var exposure = 0.0
    var contrast = 0.0
    var saturation = 0.0
    var temperature = 0.0
    /// Below zero blurs, above sharpens.
    var blurSharpen = 0.0
    var highlights = 0.0
    var shadows = 0.0
    var vignette = 0.0

    var filter: PhotoFilter?
    var filterAmount = 1.0

    /// Counter-clockwise quarter turns.
    var quarterTurns = 0
    /// The part kept, as fractions of the turned photo, measured from its top left.
    var crop = CGRect(x: 0, y: 0, width: 1, height: 1)

    var annotations: [Annotation] = []

    var isIdentity: Bool { self == EditState() }
    var turns: Int { ((quarterTurns % 4) + 4) % 4 }

    static let wholeCrop = CGRect(x: 0, y: 0, width: 1, height: 1)
}

// MARK: Annotations

nonisolated struct RGBA: Codable, Hashable, Sendable {
    var r: Double
    var g: Double
    var b: Double
    var a: Double = 1

    init(r: Double, g: Double, b: Double, a: Double = 1) {
        self.r = r
        self.g = g
        self.b = b
        self.a = a
    }

    init(_ color: UIColor) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        self.init(r: Double(r), g: Double(g), b: Double(b), a: Double(a))
    }

    var cgColor: CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: a) }
    var color: Color { Color(.sRGB, red: r, green: g, blue: b, opacity: a) }

    static let palette: [RGBA] = [
        RGBA(r: 1, g: 0.23, b: 0.19),
        RGBA(r: 1, g: 0.62, b: 0.04),
        RGBA(r: 1, g: 0.84, b: 0.04),
        RGBA(r: 0.2, g: 0.84, b: 0.29),
        RGBA(r: 0.04, g: 0.52, b: 1),
        RGBA(r: 0.69, g: 0.32, b: 0.87),
        RGBA(r: 1, g: 1, b: 1),
        RGBA(r: 0, g: 0, b: 0),
    ]
}

nonisolated struct Annotation: Codable, Equatable, Identifiable, Sendable {
    enum Kind: String, Codable, CaseIterable, Identifiable, Sendable {
        case pen, line, arrow, rectangle, oval

        var id: Self { self }

        var title: String {
            switch self {
            case .pen: "Pen"
            case .line: "Line"
            case .arrow: "Arrow"
            case .rectangle: "Box"
            case .oval: "Oval"
            }
        }

        var symbol: String {
            switch self {
            case .pen: "scribble"
            case .line: "line.diagonal"
            case .arrow: "arrow.up.right"
            case .rectangle: "rectangle"
            case .oval: "circle"
            }
        }
    }

    var id = UUID()
    var kind: Kind
    /// As fractions of the original (unturned, uncropped) photo, from its top left.
    var points: [CGPoint]
    var color: RGBA
    /// As a fraction of the photo's shorter side, so it's the same on the preview and the saved photo.
    var width: Double
    /// 0 is a crisp line, 1 a soft airbrush.
    var softness: Double

    /// The outline to stroke, with each point placed by `map`, and lines `lineWidth` wide.
    func path(lineWidth: CGFloat, map: (CGPoint) -> CGPoint) -> CGPath {
        let points = points.map(map)
        let path = CGMutablePath()
        guard let first = points.first, let last = points.last else { return path }
        switch kind {
        case .pen:
            path.move(to: first)
            if points.count < 3 {
                path.addLine(to: last)
            } else {
                // Through the midpoints, so the line comes out smooth rather than jagged.
                for i in 1..<points.count - 1 {
                    let mid = CGPoint(x: (points[i].x + points[i + 1].x) / 2, y: (points[i].y + points[i + 1].y) / 2)
                    path.addQuadCurve(to: mid, control: points[i])
                }
                path.addLine(to: last)
            }
        case .line:
            path.move(to: first)
            path.addLine(to: last)
        case .arrow:
            path.move(to: first)
            path.addLine(to: last)
            let length = hypot(last.x - first.x, last.y - first.y)
            guard length > 0 else { break }
            let head = max(lineWidth * 3, min(lineWidth * 6, length * 0.4))
            let angle = atan2(last.y - first.y, last.x - first.x)
            for side in [-1.0, 1.0] {
                let wing = angle + .pi - side * .pi / 6.5
                path.move(to: last)
                path.addLine(to: CGPoint(x: last.x + head * cos(wing), y: last.y + head * sin(wing)))
            }
        case .rectangle:
            path.addRect(CGRect(corner: first, corner: last))
        case .oval:
            path.addEllipse(in: CGRect(corner: first, corner: last))
        }
        return path
    }
}

extension CGRect {
    nonisolated init(corner a: CGPoint, corner b: CGPoint) {
        self.init(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }
}

/// Moving points between the original photo and the turned, cropped result, all as fractions
/// measured from the top left.
nonisolated enum EditGeometry {
    static func toOutput(_ point: CGPoint, turns: Int, crop: CGRect) -> CGPoint {
        var p = point
        // A quarter turn to the left takes the top right corner to the top left.
        for _ in 0..<turns { p = CGPoint(x: p.y, y: 1 - p.x) }
        return CGPoint(x: (p.x - crop.minX) / crop.width, y: (p.y - crop.minY) / crop.height)
    }

    static func toOriginal(_ point: CGPoint, turns: Int, crop: CGRect) -> CGPoint {
        var p = CGPoint(x: crop.minX + point.x * crop.width, y: crop.minY + point.y * crop.height)
        for _ in 0..<turns { p = CGPoint(x: 1 - p.y, y: p.x) }
        return p
    }

    static func turned(_ size: CGSize, turns: Int) -> CGSize {
        turns % 2 == 1 ? CGSize(width: size.height, height: size.width) : size
    }

    /// The crop after one more quarter turn to the left.
    static func turnLeft(_ crop: CGRect) -> CGRect {
        CGRect(x: crop.minY, y: 1 - crop.minX - crop.width, width: crop.height, height: crop.width)
    }
}

// MARK: Filters

/// Ten looks, along the lines of the ones people reach for most.
nonisolated enum PhotoFilter: String, Codable, CaseIterable, Identifiable, Sendable {
    case vivid, golden, cool, film, matte, tealOrange, dramatic, vintage, mono, noir

    var id: Self { self }

    var title: String {
        switch self {
        case .vivid: "Vivid"
        case .golden: "Golden"
        case .cool: "Cool"
        case .film: "Film"
        case .matte: "Matte"
        case .tealOrange: "Teal & Orange"
        case .dramatic: "Dramatic"
        case .vintage: "Vintage"
        case .mono: "Mono"
        case .noir: "Noir"
        }
    }

    func apply(to image: CIImage) -> CIImage {
        switch self {
        case .vivid:
            return image
                .applyingFilter("CIVibrance", parameters: ["inputAmount": 0.7])
                .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.08, kCIInputContrastKey: 1.08])
        case .golden:
            return EditRenderer.curve(EditRenderer.warm(image, 0.55), [0.03, 0.27, 0.53, 0.78, 1])
                .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.1])
        case .cool:
            return EditRenderer.warm(image, -0.6)
                .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0.92, kCIInputContrastKey: 1.04])
        case .film:
            return EditRenderer.curve(EditRenderer.warm(image, 0.12), [0.07, 0.25, 0.52, 0.78, 0.95])
                .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0.86])
        case .matte:
            return EditRenderer.curve(image, [0.14, 0.31, 0.51, 0.72, 0.9])
                .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0.8])
        case .tealOrange:
            return image.applyingFilter("CIColorCube", parameters: [
                "inputCubeDimension": PhotoFilter.cubeSize,
                "inputCubeData": PhotoFilter.tealOrangeCube,
            ])
        case .dramatic:
            return EditRenderer.curve(image, [0, 0.17, 0.5, 0.85, 1])
                .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0.72])
        case .vintage:
            return EditRenderer.curve(image.applyingFilter("CISepiaTone", parameters: [kCIInputIntensityKey: 0.4]), [0.09, 0.28, 0.52, 0.74, 0.91])
                .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0.9])
        case .mono:
            return image.applyingFilter("CIPhotoEffectMono")
        case .noir:
            return image.applyingFilter("CIPhotoEffectNoir")
        }
    }

    private static let cubeSize = 24

    /// Shadows pushed towards teal and highlights towards orange, with a little extra colour.
    private static let tealOrangeCube: Data = {
        let n = cubeSize
        var values: [Float] = []
        values.reserveCapacity(n * n * n * 4)
        for b in 0..<n {
            for g in 0..<n {
                for r in 0..<n {
                    var c = [Float(r), Float(g), Float(b)].map { $0 / Float(n - 1) }
                    let luma = c[0] * 0.299 + c[1] * 0.587 + c[2] * 0.114
                    let t = min(max((luma - 0.15) / 0.7, 0), 1)
                    let shift: [Float] = [-0.07 + 0.16 * t, 0.025 - 0.005 * t, 0.08 - 0.16 * t]
                    c = zip(c, shift).map { $0 + $1 }
                    let newLuma = c[0] * 0.299 + c[1] * 0.587 + c[2] * 0.114
                    c = c.map { min(max(newLuma + ($0 - newLuma) * 1.12, 0), 1) }
                    values.append(contentsOf: c + [1])
                }
            }
        }
        return values.withUnsafeBufferPointer { Data(buffer: $0) }
    }()
}

// MARK: Rendering

nonisolated enum EditRenderer {
    nonisolated(unsafe) static let context = CIContext(options: [.cacheIntermediates: false])

    /// Every edit but the annotations, which are drawn over the top. With `cropped` false the whole
    /// turned photo comes back, for the crop tool to show.
    static func render(_ source: CIImage, _ state: EditState, cropped: Bool = true) -> CIImage {
        var image = source.transformed(by: CGAffineTransform(translationX: -source.extent.minX, y: -source.extent.minY))
        let bounds = image.extent
        let longSide = max(bounds.width, bounds.height)

        if state.exposure != 0 {
            image = image.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: state.exposure * 1.5])
        }
        if state.contrast != 0 || state.saturation != 0 {
            image = image.applyingFilter("CIColorControls", parameters: [
                kCIInputContrastKey: 1 + state.contrast * 0.35,
                kCIInputSaturationKey: 1 + state.saturation,
            ])
        }
        if state.temperature != 0 {
            image = warm(image, state.temperature)
        }
        if state.highlights != 0 || state.shadows != 0 {
            let s = state.shadows * 0.16, h = state.highlights * 0.16
            image = curve(image, [0, 0.25 + s, 0.5 + (s + h) * 0.3, 0.75 + h, 1])
        }
        if state.blurSharpen < 0 {
            // Measured against the photo's size, so the preview blurs just like the saved photo.
            image = image.clampedToExtent()
                .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: -state.blurSharpen * 0.012 * longSide])
                .cropped(to: bounds)
        } else if state.blurSharpen > 0 {
            image = image.applyingFilter("CIUnsharpMask", parameters: [
                kCIInputRadiusKey: 0.0025 * longSide,
                kCIInputIntensityKey: state.blurSharpen * 1.4,
            ])
        }
        if let filter = state.filter, state.filterAmount > 0 {
            let filtered = filter.apply(to: image).cropped(to: bounds)
            image = state.filterAmount >= 1 ? filtered : image.applyingFilter("CIDissolveTransition", parameters: [
                kCIInputTargetImageKey: filtered,
                kCIInputTimeKey: state.filterAmount,
            ])
        }
        image = image.cropped(to: bounds)

        for _ in 0..<state.turns {
            image = image.transformed(by: CGAffineTransform(rotationAngle: .pi / 2))
            image = image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
        }
        // Core Image measures from the bottom left.
        if cropped, state.crop != EditState.wholeCrop {
            let size = image.extent.size
            let rect = CGRect(
                x: state.crop.minX * size.width,
                y: (1 - state.crop.maxY) * size.height,
                width: state.crop.width * size.width,
                height: state.crop.height * size.height
            ).integral.intersection(image.extent)
            image = image.cropped(to: rect).transformed(by: CGAffineTransform(translationX: -rect.minX, y: -rect.minY))
        }
        if state.vignette > 0 {
            let size = image.extent.size
            image = image.applyingFilter("CIVignetteEffect", parameters: [
                kCIInputCenterKey: CIVector(x: size.width / 2, y: size.height / 2),
                kCIInputRadiusKey: hypot(size.width, size.height) / 2 * 0.72,
                kCIInputIntensityKey: state.vignette * 0.85,
                "inputFalloff": 0.6,
            ])
        }
        return image.cropped(to: CGRect(origin: .zero, size: image.extent.size))
    }

    /// Warmer for positive amounts, cooler for negative.
    static func warm(_ image: CIImage, _ amount: Double) -> CIImage {
        image.applyingFilter("CITemperatureAndTint", parameters: [
            "inputNeutral": CIVector(x: 6500, y: 0),
            "inputTargetNeutral": CIVector(x: 6500 - amount * 2500, y: 0),
        ])
    }

    /// A tone curve through five points, at 0, ¼, ½, ¾ and 1.
    static func curve(_ image: CIImage, _ y: [Double]) -> CIImage {
        var parameters: [String: Any] = [:]
        for (i, value) in y.enumerated() {
            parameters["inputPoint\(i)"] = CIVector(x: Double(i) / 4, y: min(max(value, 0), 1))
        }
        return image.applyingFilter("CIToneCurve", parameters: parameters)
    }

    static func cgImage(_ image: CIImage) -> CGImage? {
        context.createCGImage(image, from: image.extent)
    }

    /// The annotations drawn over a rendered photo the size of `size` pixels. `originalSize` is the
    /// unturned, uncropped photo's size in the same pixels.
    static func drawAnnotations(_ annotations: [Annotation], in cg: CGContext, size: CGSize, originalSize: CGSize, state: EditState) {
        let shortSide = min(originalSize.width, originalSize.height)
        for annotation in annotations {
            let width = annotation.width * shortSide
            let path = annotation.path(lineWidth: width) { point in
                let p = EditGeometry.toOutput(point, turns: state.turns, crop: state.crop)
                return CGPoint(x: p.x * size.width, y: p.y * size.height)
            }
            cg.saveGState()
            cg.setLineWidth(width)
            cg.setLineCap(.round)
            cg.setLineJoin(.round)
            if annotation.softness > 0 {
                // Soft: draw the line well off to the side with a blurred shadow that lands where
                // the line should be, so only the blur shows.
                let away = size.width * 3
                cg.setShadow(offset: CGSize(width: away, height: 0), blur: width * annotation.softness * 1.6, color: annotation.color.cgColor)
                cg.setStrokeColor(UIColor.black.cgColor)
                cg.translateBy(x: -away, y: 0)
            } else {
                cg.setStrokeColor(annotation.color.cgColor)
            }
            cg.addPath(path)
            cg.strokePath()
            cg.restoreGState()
        }
    }
}

extension CGImagePropertyOrientation {
    nonisolated init(_ orientation: UIImage.Orientation) {
        switch orientation {
        case .up: self = .up
        case .down: self = .down
        case .left: self = .left
        case .right: self = .right
        case .upMirrored: self = .upMirrored
        case .downMirrored: self = .downMirrored
        case .leftMirrored: self = .leftMirrored
        case .rightMirrored: self = .rightMirrored
        @unknown default: self = .up
        }
    }
}

// MARK: Saving

nonisolated enum EditSaver {
    static func save(assetID: String, state: EditState) async throws {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [assetID], options: nil).firstObject else {
            throw CocoaError(.fileNoSuchFile)
        }
        let options = PHContentEditingInputRequestOptions()
        options.isNetworkAccessAllowed = true
        let input: Unchecked<PHContentEditingInput?> = await withCheckedContinuation { continuation in
            asset.requestContentEditingInput(with: options) { input, _ in
                continuation.resume(returning: Unchecked(value: input))
            }
        }
        guard let input = input.value,
              let url = input.fullSizeImageURL,
              let source = CIImage(contentsOf: url, options: [.applyOrientationProperty: true]) else {
            throw CocoaError(.fileReadUnknown)
        }

        let output = PHContentEditingOutput(contentEditingInput: input)
        output.adjustmentData = PHAdjustmentData(
            formatIdentifier: "com.paulmercurio.PaulPhotos.adjustments",
            formatVersion: "2",
            data: try JSONEncoder().encode(state)
        )

        let rendered = EditRenderer.render(source, state)
        let colorSpace = source.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let base = EditRenderer.context.createCGImage(rendered, from: rendered.extent, format: .RGBA8, colorSpace: colorSpace),
              let cg = CGContext(
                  data: nil, width: base.width, height: base.height, bitsPerComponent: 8, bytesPerRow: 0,
                  space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let size = CGSize(width: base.width, height: base.height)
        cg.draw(base, in: CGRect(origin: .zero, size: size))
        if !state.annotations.isEmpty {
            // Annotations are measured from the top left.
            cg.translateBy(x: 0, y: size.height)
            cg.scaleBy(x: 1, y: -1)
            EditRenderer.drawAnnotations(state.annotations, in: cg, size: size, originalSize: source.extent.size, state: state)
        }
        guard let final = cg.makeImage(),
              let destination = CGImageDestinationCreateWithURL(output.renderedContentURL as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(destination, final, [kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }

        let boxedOutput = Unchecked(value: output)
        try await PHPhotoLibrary.shared().performChanges {
            guard let target = PHAsset.fetchAssets(withLocalIdentifiers: [assetID], options: nil).firstObject else { return }
            PHAssetChangeRequest(for: target).contentEditingOutput = boxedOutput.value
        }
    }
}
