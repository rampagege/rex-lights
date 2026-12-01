import AppKit
import ImageIO
import RexLightsCore

/// One mood of a pack, decoded and ready for Core Animation.
struct SkinMood {
    let frames: [CGImage]
    let fps: Double
    let motion: PetMotion
    let borrowedFrom: PetMoodKey?
    var isFallback: Bool { borrowedFrom != nil }
}

/// A pet pack loaded from disk.
struct PetSkin {
    let name: String
    let size: CGFloat
    let moods: [PetMoodKey: SkinMood]
    /// Changes on every load, so views can tell a reload from the same skin.
    let id = UUID()
}

enum PetImages {
    /// Pixels per point for every frame: retina × the largest pet scale.
    static let rasterScale: CGFloat = 4
    static let maxFileBytes = 5 * 1024 * 1024
    static let maxGIFFrames = 60

    struct DecodeError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// Why a file can't be used as a frame, or nil if it can.
    static func problem(at url: URL) -> String? {
        let bytes = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue ?? 0
        if bytes > maxFileBytes { return L("file is over 5 MB", "文件超过 5 MB") }
        do {
            _ = try frames(at: url, side: 32)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// Every frame in a file, drawn into a square canvas `side` points wide:
    /// scaled to fit, centered horizontally, standing on the bottom edge.
    /// Animated GIF / PNG files expand to their frames and report their own fps.
    static func frames(at url: URL, side: CGFloat) throws -> (images: [CGImage], fps: Double?) {
        let pixels = Int(side * rasterScale)
        if url.pathExtension.lowercased() == "svg" {
            guard let image = NSImage(contentsOf: url), image.size.width > 0, image.size.height > 0 else {
                throw DecodeError(message: L("SVG can't be parsed", "SVG 无法解析"))
            }
            return ([try draw(pixels: pixels, size: image.size) { rect in
                image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
            }], nil)
        }

        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(source) > 0 else {
            throw DecodeError(message: L("not an image this Mac can read", "不是能识别的图片"))
        }
        let count = min(CGImageSourceGetCount(source), maxGIFFrames)
        var images: [CGImage] = []
        var duration = 0.0
        for index in 0..<count {
            guard let frame = CGImageSourceCreateImageAtIndex(source, index, nil) else { continue }
            images.append(try draw(pixels: pixels, size: CGSize(width: frame.width, height: frame.height)) { rect in
                NSGraphicsContext.current?.cgContext.draw(frame, in: rect)
            })
            duration += delay(source, index)
        }
        guard !images.isEmpty else { throw DecodeError(message: L("the image has no usable frames", "图片里没有可用的帧")) }
        let fps = images.count > 1 && duration > 0 ? Double(images.count) / duration : nil
        return (images, fps)
    }

    private static func delay(_ source: CGImageSource, _ index: Int) -> Double {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any] else { return 0 }
        let dictionaries: [(CFString, CFString, CFString)] = [
            (kCGImagePropertyGIFDictionary, kCGImagePropertyGIFUnclampedDelayTime, kCGImagePropertyGIFDelayTime),
            (kCGImagePropertyPNGDictionary, kCGImagePropertyAPNGUnclampedDelayTime, kCGImagePropertyAPNGDelayTime),
        ]
        for (dictionary, unclamped, clamped) in dictionaries {
            guard let info = properties[dictionary] as? [CFString: Any] else { continue }
            let value = (info[unclamped] as? Double) ?? (info[clamped] as? Double) ?? 0
            return value > 0.01 ? value : 0.1
        }
        return 0
    }

    private static func draw(pixels: Int, size: CGSize, _ body: (CGRect) -> Void) throws -> CGImage {
        guard let context = CGContext(
            data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { throw DecodeError(message: L("couldn't create a canvas", "无法创建画布")) }
        context.interpolationQuality = .high
        let side = CGFloat(pixels)
        let scale = min(side / size.width, side / size.height)
        let rect = CGRect(x: (side - size.width * scale) / 2, y: 0, width: size.width * scale, height: size.height * scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        body(rect)
        NSGraphicsContext.restoreGraphicsState()
        guard let image = context.makeImage() else { throw DecodeError(message: L("drawing failed", "绘制失败")) }
        return image
    }

    /// Decodes a whole pack. Fails if pet.json is invalid or any frame can't be read.
    static func loadSkin(_ name: String, store: PetPackStore) throws -> PetSkin {
        let manifest = try store.manifest(name)
        let problems = manifest.problems()
        if !problems.isEmpty { throw PetPackError.invalidManifest(problems) }

        let side = CGFloat(manifest.resolvedSize)
        let folder = store.url(for: name)
        var decoded: [String: (images: [CGImage], fps: Double?)] = [:]
        let missing = manifest.referencedFiles.filter {
            !FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path)
        }
        if !missing.isEmpty { throw PetPackError.missingFiles(missing.sorted()) }

        var moods: [PetMoodKey: SkinMood] = [:]
        for key in PetMoodKey.allCases {
            guard let resolved = manifest.resolve(key) else { continue }
            var images: [CGImage] = []
            var ownFPS: Double?
            for file in resolved.frames {
                let result: (images: [CGImage], fps: Double?)
                if let cached = decoded[file] {
                    result = cached
                } else {
                    do {
                        result = try frames(at: folder.appendingPathComponent(file), side: side)
                    } catch {
                        throw PetPackError.badFiles(["\(file)：\(error.localizedDescription)"])
                    }
                    decoded[file] = result
                }
                images += result.images
                ownFPS = ownFPS ?? result.fps
            }
            let fps = resolved.explicitFPS ?? (resolved.frames.count == 1 ? ownFPS : nil) ?? resolved.fps
            moods[key] = SkinMood(frames: images, fps: fps, motion: resolved.motion, borrowedFrom: resolved.borrowedFrom)
        }
        return PetSkin(name: name, size: side, moods: moods)
    }
}

/// Renders every mood's frames into one PNG, so a person — or a model over
/// MCP — can check a pack without waiting for each mood to come up. Each cell
/// is half light, half dark, since the desktop behind the pet could be either.
enum PetPreview {
    static func png(_ skin: PetSkin) -> Data? {
        let cell: CGFloat = 104, gap: CGFloat = 8, labelWidth: CGFloat = 132, pad: CGFloat = 12
        let maxFrames = 8
        let rows = PetMoodKey.allCases.compactMap { key in skin.moods[key].map { (key, $0) } }
        let columns = min(rows.map { $0.1.frames.count }.max() ?? 1, maxFrames)
        let width = pad * 2 + labelWidth + CGFloat(columns) * (cell + gap) - gap
        let height = pad * 2 + CGFloat(rows.count) * (cell + gap) - gap
        let scale: CGFloat = 1.5

        guard let context = CGContext(
            data: nil, width: Int(width * scale), height: Int(height * scale), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.scaleBy(x: scale, y: scale)
        context.interpolationQuality = .high
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        defer { NSGraphicsContext.restoreGraphicsState() }

        NSColor(white: 0.13, alpha: 1).setFill()
        CGRect(x: 0, y: 0, width: width, height: height).fill()

        let titleAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 14, weight: .semibold), .foregroundColor: NSColor.white,
        ]
        let detailAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor(white: 0.7, alpha: 1),
        ]

        for (row, (key, mood)) in rows.enumerated() {
            let y = height - pad - CGFloat(row + 1) * (cell + gap) + gap
            NSAttributedString(string: "\(key.label)  \(key.rawValue)", attributes: titleAttributes)
                .draw(at: CGPoint(x: pad, y: y + cell - 22))
            let frameCount = mood.frames.count
            var details = mood.borrowedFrom.map { [L("not drawn, uses \($0.rawValue)", "没画，借用 \($0.rawValue)")] }
                ?? [L(frameCount == 1 ? "1 frame" : "\(frameCount) frames", "\(frameCount) 帧")]
            if mood.frames.count > 1 { details.append(String(format: "%.1f fps", mood.fps)) }
            details.append(L("motion \(mood.motion.rawValue)", "动作 \(mood.motion.rawValue)"))
            for (line, text) in details.enumerated() {
                NSAttributedString(string: text, attributes: detailAttributes)
                    .draw(at: CGPoint(x: pad, y: y + cell - 42 - CGFloat(line) * 16))
            }

            for (column, frame) in mood.frames.prefix(maxFrames).enumerated() {
                let rect = CGRect(x: pad + labelWidth + CGFloat(column) * (cell + gap), y: y, width: cell, height: cell)
                let clip = NSBezierPath(roundedRect: rect, xRadius: 8, yRadius: 8)
                NSGraphicsContext.saveGraphicsState()
                clip.addClip()
                NSColor(srgbRed: 0.93, green: 0.94, blue: 0.96, alpha: 1).setFill()
                CGRect(x: rect.minX, y: rect.minY, width: rect.width / 2, height: rect.height).fill()
                NSColor(srgbRed: 0.20, green: 0.22, blue: 0.26, alpha: 1).setFill()
                CGRect(x: rect.midX, y: rect.minY, width: rect.width / 2, height: rect.height).fill()
                NSGraphicsContext.restoreGraphicsState()
                context.draw(frame, in: rect.insetBy(dx: 6, dy: 6))
            }
        }

        guard let image = context.makeImage() else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }
}
