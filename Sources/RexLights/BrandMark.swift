import AppKit
import RexLightsCore
import SwiftUI

/// Rex Lights' mark: a dark tile with the light bar across it, three lights
/// in the colors that mean something (needs you, working, just finished).
/// Drawn, not an image, so it is sharp at any size.
struct BrandMark: View {
    var size: CGFloat

    var body: some View {
        // macOS's icon corner, so the app icon and this match.
        let corner = size * 0.225
        let light = size * 0.16
        ZStack {
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(LinearGradient(colors: [Color(white: 0.24), Color(white: 0.09)], startPoint: .top, endPoint: .bottom))
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .strokeBorder(Color.white.opacity(0.14), lineWidth: max(0.5, size / 64))
            // The bar's glass.
            Capsule()
                .fill(Color.black.opacity(0.45))
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.10), lineWidth: max(0.5, size / 80)))
                .frame(width: size * 0.80, height: light + size * 0.12)
            HStack(spacing: size * 0.06) {
                ForEach([Signal.needsYou, .working, .finished], id: \.self) { signal in
                    Self.light(Palette.color(signal), length: size * 0.20, height: light)
                }
            }
        }
        .frame(width: size, height: size)
        // Keeps the glow inside the tile.
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .accessibilityHidden(true)
    }

    /// One glowing light, lit from above.
    private static func light(_ color: Color, length: CGFloat, height: CGFloat) -> some View {
        Capsule()
            .fill(color)
            .overlay(Capsule().fill(LinearGradient(colors: [.white.opacity(0.35), .clear], startPoint: .top, endPoint: .bottom)))
            .frame(width: length, height: height)
            .shadow(color: color.opacity(0.9), radius: height * 0.9)
    }
}

/// The app icon: the mark on macOS's icon grid, where a 1024 canvas holds an
/// 824 tile with room around it for its shadow.
struct AppIconArt: View {
    var size: CGFloat

    var body: some View {
        BrandMark(size: size * 824 / 1024)
            .shadow(color: .black.opacity(0.3), radius: size * 10 / 1024, y: size * 10 / 1024)
            .frame(width: size, height: size)
    }

    /// Writes every size macOS asks for into `directory` (an .iconset
    /// folder, for `iconutil -c icns`).
    @MainActor
    static func writeIconset(to directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for points in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                let pixels = points * scale
                let renderer = ImageRenderer(content: AppIconArt(size: CGFloat(pixels)))
                renderer.scale = 1
                guard let image = renderer.cgImage,
                      let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
                else { throw CocoaError(.fileWriteUnknown) }
                let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
                try png.write(to: directory.appendingPathComponent(name))
            }
        }
    }
}
