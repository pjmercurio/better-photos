// Draws an iPhone around each screenshot or screen recording for the README.
//
//   swift scripts/frame-screenshots.swift docs/screenshots/*.webp
//   swift scripts/frame-screenshots.swift docs/videos/loupe.mov --caption "Closely inspect images"
//
// `--caption` writes the text under the phone (the file before it gets it), in a muted gray:
// GitHub strips any color from README text, so a dimmer caption has to be part of the image.
// `--trim-end 1` drops the last second of the recording before it.
//
// Each image is written next to its source in a `framed` folder, as a PNG with a transparent
// background (so it sits well on GitHub's light and dark themes). A recording (.mov or .mp4)
// becomes an animated WebP instead, since GitHub won't play a video stored in the repo; that
// needs `img2webp` (brew install webp). The phone is drawn, not a
// photo: a dark titanium band, a black bezel, the Dynamic Island and the side buttons, in
// proportions taken from an iPhone 17 Pro.

import AVFoundation
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// How wide the framed phone comes out, in pixels: twice the width the README shows it at.
let outputPhoneWidth: CGFloat = 640

func loadImage(_ url: URL) -> CGImage? {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
    return CGImageSourceCreateImageAtIndex(source, 0, nil)
}

func save(_ image: CGImage, to url: URL) throws {
    guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        throw NSError(domain: "frame", code: 1, userInfo: [NSLocalizedDescriptionKey: "Can't write \(url.path)"])
    }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else {
        throw NSError(domain: "frame", code: 2, userInfo: [NSLocalizedDescriptionKey: "Can't write \(url.path)"])
    }
}

func rounded(_ rect: CGRect, _ radius: CGFloat) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

func color(_ white: CGFloat, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(gray: white, alpha: alpha)
}

/// GitHub's muted text color (#848d97), readable on both its light and dark themes.
let captionColor = CGColor(srgbRed: 0x84 / 255.0, green: 0x8d / 255.0, blue: 0x97 / 255.0, alpha: 1)

/// The caption broken into lines that fit `width`.
func captionLines(_ text: String, font: CTFont, width: CGFloat) -> [CTLine] {
    let attributed = NSAttributedString(string: text, attributes: [
        NSAttributedString.Key(kCTFontAttributeName as String): font,
        NSAttributedString.Key(kCTForegroundColorAttributeName as String): captionColor,
    ])
    let typesetter = CTTypesetterCreateWithAttributedString(attributed)
    var lines: [CTLine] = []
    var start = 0
    while start < attributed.length {
        let count = CTTypesetterSuggestLineBreak(typesetter, start, Double(width))
        guard count > 0 else { break }
        lines.append(CTTypesetterCreateLine(typesetter, CFRange(location: start, length: count)))
        start += count
    }
    return lines
}

func frame(_ screenshot: CGImage, caption: String? = nil) -> CGImage? {
    // Everything is measured in screen widths, so any screenshot size works.
    let screenAspect = CGFloat(screenshot.height) / CGFloat(screenshot.width)
    let bezel: CGFloat = 0.034
    let band: CGFloat = 0.016
    let phoneWidth = 1 + 2 * (bezel + band)
    let scale = outputPhoneWidth / phoneWidth

    let screenW = scale
    let screenH = screenAspect * scale
    let bezelW = bezel * scale
    let bandW = band * scale
    let buttonDepth = 0.009 * scale
    let shadowPad = 0.07 * scale
    let sidePad = buttonDepth + shadowPad

    let phoneW = screenW + 2 * (bezelW + bandW)
    let phoneH = screenH + 2 * (bezelW + bandW)
    let width = Int((phoneW + 2 * sidePad).rounded())

    // The caption, if any, sits under the phone's shadow.
    let font = CTFontCreateWithName("AvenirNext-Medium" as CFString, 0.058 * scale, nil)
    let lineHeight = (CTFontGetAscent(font) + CTFontGetDescent(font)) * 1.15
    let lines = caption.map { captionLines($0, font: font, width: phoneW) } ?? []
    let captionHeight = lines.isEmpty ? 0 : CGFloat(lines.count) * lineHeight + 0.03 * scale
    let height = Int((phoneH + 2 * shadowPad + captionHeight).rounded())

    guard let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return nil }
    context.interpolationQuality = .high

    // Core Graphics counts up from the bottom; flip so the numbers below read top-down.
    context.translateBy(x: 0, y: CGFloat(height))
    context.scaleBy(x: 1, y: -1)

    let phone = CGRect(x: sidePad, y: shadowPad, width: phoneW, height: phoneH)
    let screenRadius = 0.137 * scale
    let phoneRadius = screenRadius + bezelW + bandW

    // Side buttons, drawn first so the body covers their inner edges.
    // Left: Action button, volume up, volume down. Right: side button, Camera Control.
    func button(left: Bool, top: CGFloat, length: CGFloat) {
        let x = left ? phone.minX - buttonDepth : phone.maxX - bandW
        let rect = CGRect(x: x, y: phone.minY + top * scale, width: buttonDepth + bandW, height: length * scale)
        context.addPath(rounded(rect, buttonDepth))
        context.setFillColor(CGColor(red: 0.30, green: 0.31, blue: 0.33, alpha: 1))
        context.fillPath()
    }
    button(left: true, top: 0.42, length: 0.07)
    button(left: true, top: 0.60, length: 0.13)
    button(left: true, top: 0.78, length: 0.13)
    button(left: false, top: 0.66, length: 0.21)
    button(left: false, top: 1.30, length: 0.10)

    // Body, with a soft shadow under it.
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: 0.02 * scale), blur: 0.06 * scale, color: color(0, 0.35))
    context.addPath(rounded(phone, phoneRadius))
    context.setFillColor(CGColor(red: 0.24, green: 0.25, blue: 0.27, alpha: 1))
    context.fillPath()
    context.restoreGState()

    // A lighter line just inside the edge catches the light on the titanium band.
    context.addPath(rounded(phone.insetBy(dx: bandW * 0.35, dy: bandW * 0.35), phoneRadius - bandW * 0.35))
    context.setStrokeColor(CGColor(red: 0.47, green: 0.48, blue: 0.50, alpha: 1))
    context.setLineWidth(bandW * 0.3)
    context.strokePath()

    // Black glass.
    let glass = phone.insetBy(dx: bandW, dy: bandW)
    context.addPath(rounded(glass, phoneRadius - bandW))
    context.setFillColor(color(0.02))
    context.fillPath()

    // The screenshot, with the display's rounded corners.
    let screen = glass.insetBy(dx: bezelW, dy: bezelW)
    context.saveGState()
    context.addPath(rounded(screen, screenRadius))
    context.clip()
    // Undo the flip just for the image, or it would be drawn upside down.
    context.translateBy(x: 0, y: screen.maxY + screen.minY)
    context.scaleBy(x: 1, y: -1)
    context.draw(screenshot, in: screen)
    context.restoreGState()

    // The Dynamic Island: 125 × 37 pt, 14 pt from the top of a 402 pt wide screen, which is
    // where the app centres its pill around it.
    let islandW = 125.0 / 402 * scale
    let islandH = 37.0 / 402 * scale
    let island = CGRect(x: screen.midX - islandW / 2, y: screen.minY + 14.0 / 402 * scale, width: islandW, height: islandH)
    context.addPath(rounded(island, islandH / 2))
    context.setFillColor(color(0))
    context.fillPath()

    // The caption, each line centred. The context is flipped, so flip the glyphs back.
    context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
    var baseline = phone.maxY + shadowPad * 0.75 + CTFontGetAscent(font)
    for line in lines {
        let lineWidth = CTLineGetTypographicBounds(line, nil, nil, nil)
        context.textPosition = CGPoint(x: (CGFloat(width) - lineWidth) / 2, y: baseline)
        CTLineDraw(line, context)
        baseline += lineHeight
    }

    return context.makeImage()
}

/// Frames per second kept from a recording, and the WebP quality (0–100). Busy footage, such as
/// a grid of photos scrolling, can come out several megabytes; for that file, try
/// VIDEO_FPS=10 WEBP_QUALITY=55.
let videoFPS = Double(ProcessInfo.processInfo.environment["VIDEO_FPS"] ?? "") ?? 15
let videoQuality = ProcessInfo.processInfo.environment["WEBP_QUALITY"] ?? "70"

/// Every frame of a recording, framed, joined into a looping animated WebP.
func frameVideo(_ url: URL, caption: String?, trimEnd: Double, to out: URL) async throws {
    let asset = AVURLAsset(url: url)
    let duration = try await asset.load(.duration).seconds
    let generator = AVAssetImageGenerator(asset: asset)
    generator.appliesPreferredTrackTransform = true
    generator.requestedTimeToleranceBefore = .zero
    generator.requestedTimeToleranceAfter = .zero

    let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("frame-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: scratch) }

    let count = Int(max(duration - trimEnd, 0) * videoFPS)
    var frames: [String] = []
    for index in 0..<count {
        let time = CMTime(seconds: Double(index) / videoFPS, preferredTimescale: 600)
        // Now and then one frame (usually near the end) can't be decoded; leave it out.
        guard let (image, _) = try? await generator.image(at: time),
              let framed = frame(image, caption: caption) else { continue }
        let file = scratch.appendingPathComponent(String(format: "%05d.png", index))
        try save(framed, to: file)
        frames.append(file.path)
    }

    // img2webp: lossy frames, each shown for 1/fps seconds, looping forever.
    let tool = ["/opt/homebrew/bin/img2webp", "/usr/local/bin/img2webp"].first { FileManager.default.fileExists(atPath: $0) }
    guard let tool else {
        throw NSError(domain: "frame", code: 3, userInfo: [NSLocalizedDescriptionKey: "img2webp not found (brew install webp)"])
    }
    let process = Process()
    process.executableURL = URL(fileURLWithPath: tool)
    process.arguments = ["-loop", "0", "-lossy", "-q", videoQuality, "-m", "6", "-d", String(Int(1000 / videoFPS))] + frames + ["-o", out.path]
    try process.run()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
        throw NSError(domain: "frame", code: 4, userInfo: [NSLocalizedDescriptionKey: "img2webp failed"])
    }
}

// Files, each with the caption that follows it, if any.
var jobs: [(path: String, caption: String?, trimEnd: Double)] = []
var arguments = Array(CommandLine.arguments.dropFirst())[...]
while let argument = arguments.popFirst() {
    if argument == "--caption", let text = arguments.popFirst(), !jobs.isEmpty {
        jobs[jobs.count - 1].caption = text
    } else if argument == "--trim-end", let seconds = arguments.popFirst().flatMap(Double.init), !jobs.isEmpty {
        jobs[jobs.count - 1].trimEnd = seconds
    } else {
        jobs.append((argument, nil, 0))
    }
}
guard !jobs.isEmpty else {
    print("Usage: swift scripts/frame-screenshots.swift <screenshot or recording> [--caption text] [--trim-end seconds]...")
    exit(1)
}
for (path, caption, trimEnd) in jobs {
    let url = URL(fileURLWithPath: path)
    let folder = url.deletingLastPathComponent().appendingPathComponent("framed")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let name = url.deletingPathExtension().lastPathComponent

    if ["mov", "mp4", "m4v"].contains(url.pathExtension.lowercased()) {
        let out = folder.appendingPathComponent(name + ".webp")
        try await frameVideo(url, caption: caption, trimEnd: trimEnd, to: out)
        print("Wrote \(out.path)")
        continue
    }

    guard let screenshot = loadImage(url), let framed = frame(screenshot, caption: caption) else {
        print("Skipped \(path): couldn't read it")
        continue
    }
    let out = folder.appendingPathComponent(name + ".png")
    try save(framed, to: out)
    print("Wrote \(out.path)")
}
