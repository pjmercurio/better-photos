import CoreImage
import UIKit
import Vision

/// Lifts a product shot off its plain white backdrop, leaving the backdrop transparent.
nonisolated enum BackgroundCutout {
    /// A transparent-backed copy, or `nil` when the picture isn't on white (a camera photographed
    /// in a scene keeps its background).
    static func removingWhite(from image: UIImage) -> UIImage? {
        guard let cg = image.cgImage, hasWhiteBorder(cg) else { return nil }
        return liftSubject(cg) ?? floodWhite(cg)
    }

    /// Whether the image has transparency, as a cut-out does.
    static func isCutOut(_ image: UIImage) -> Bool {
        guard let alpha = image.cgImage?.alphaInfo else { return false }
        return ![.none, .noneSkipFirst, .noneSkipLast].contains(alpha)
    }

    // MARK: Subject lifting

    /// iOS's own subject lifting, the same as long-pressing a photo in Photos.
    private static func liftSubject(_ cg: CGImage) -> UIImage? {
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: cg)
        guard (try? handler.perform([request])) != nil,
              let result = request.results?.first,
              let buffer = try? result.generateMaskedImage(
                  ofInstances: result.allInstances, from: handler, croppedToInstancesExtent: true)
        else { return nil }
        let ci = CIImage(cvPixelBuffer: buffer)
        guard let out = CIContext().createCGImage(ci, from: ci.extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)) else { return nil }
        return UIImage(cgImage: out)
    }

    // MARK: Flood fill

    /// The backdrop, and the soft grey shadow product shots leave on it: pale and colourless.
    private static let white: Int = 204
    private static let nearWhite: Int = 180
    private static let colourless: Int = 14
    /// The edge of the picture has to be properly white to count as a studio backdrop.
    private static let borderWhite: Int = 236

    /// Where subject lifting isn't available (the simulator, older devices): clears the near-white
    /// that's joined to the edges, so white parts inside the camera stay, softens the fringe, and
    /// trims to what's left.
    private static func floodWhite(_ cg: CGImage) -> UIImage? {
        let width = cg.width, height = cg.height
        guard var pixels = rgba(cg) else { return nil }
        func brightness(_ i: Int) -> Int { min(Int(pixels[i * 4]), Int(pixels[i * 4 + 1]), Int(pixels[i * 4 + 2])) }
        func isBackdrop(_ i: Int) -> Bool {
            let r = Int(pixels[i * 4]), g = Int(pixels[i * 4 + 1]), b = Int(pixels[i * 4 + 2])
            return min(r, g, b) >= white && max(r, g, b) - min(r, g, b) <= colourless
        }

        var cleared = [Bool](repeating: false, count: width * height)
        var stack: [Int] = []
        for x in 0..<width { stack.append(x); stack.append((height - 1) * width + x) }
        for y in 0..<height { stack.append(y * width); stack.append(y * width + width - 1) }
        while let i = stack.popLast() {
            guard !cleared[i], isBackdrop(i) else { continue }
            cleared[i] = true
            let x = i % width, y = i / width
            if x > 0 { stack.append(i - 1) }
            if x < width - 1 { stack.append(i + 1) }
            if y > 0 { stack.append(i - width) }
            if y < height - 1 { stack.append(i + width) }
        }

        var minX = width, minY = height, maxX = -1, maxY = -1
        for y in 0..<height {
            for x in 0..<width {
                let i = y * width + x
                var alpha = 255
                if cleared[i] {
                    alpha = 0
                } else {
                    // Light pixels touching the backdrop fade out, so the edge isn't a hard halo.
                    let b = brightness(i)
                    let touches = (x > 0 && cleared[i - 1]) || (x < width - 1 && cleared[i + 1])
                        || (y > 0 && cleared[i - width]) || (y < height - 1 && cleared[i + width])
                    if touches, b >= nearWhite {
                        alpha = min(255, max(0, 255 * (white - b) / (white - nearWhite)))
                    }
                }
                if alpha > 0 {
                    minX = min(minX, x); maxX = max(maxX, x)
                    minY = min(minY, y); maxY = max(maxY, y)
                }
                // Premultiplied, as the bitmap is.
                for c in 0..<3 { pixels[i * 4 + c] = UInt8(Int(pixels[i * 4 + c]) * alpha / 255) }
                pixels[i * 4 + 3] = UInt8(alpha)
            }
        }
        guard maxX > minX, maxY > minY else { return nil }

        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let full = CGImage(
                  width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent),
              let trimmed = full.cropping(to: CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1))
        else { return nil }
        return UIImage(cgImage: trimmed)
    }

    /// Mostly white all the way round the edge: a studio backdrop.
    private static func hasWhiteBorder(_ cg: CGImage) -> Bool {
        guard let pixels = rgba(cg) else { return false }
        let width = cg.width, height = cg.height
        var border: [Int] = []
        for x in stride(from: 0, to: width, by: 4) { border.append(x); border.append((height - 1) * width + x) }
        for y in stride(from: 0, to: height, by: 4) { border.append(y * width); border.append(y * width + width - 1) }
        let light = border.filter { i in
            (0..<3).allSatisfy { Int(pixels[i * 4 + $0]) >= borderWhite }
        }.count
        return Double(light) / Double(max(border.count, 1)) > 0.8
    }

    private static func rgba(_ cg: CGImage) -> [UInt8]? {
        let width = cg.width, height = cg.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.setFillColor(UIColor.white.cgColor)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? pixels : nil
    }
}
