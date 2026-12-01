// A stand-in desktop for the README recordings (scripts/readme-media.sh), so
// the light bar's blur shows a wallpaper instead of whatever is on screen.
//
//   Backdrop screen [tallest]     prints the Retina screen to record on (the
//                                 widest, or the tallest): "x y w h mainHeight"
//                                 (Cocoa coordinates)
//   Backdrop show X Y W H STYLE   covers that rect until killed (not over a
//                                 full-screen app: check the pictures); STYLE is
//                                 "wallpaper" (soft colour blobs) or "plain"
//                                 (a vertical gradient that tiles sideways)
//   Backdrop windows X W          prints the bounds of all Rex Lights windows on
//                                 the screen at X…X+W together: "x y w h" (top-left origin)
import AppKit

let args = CommandLine.arguments

func retinaScreen(tallest: Bool) -> NSScreen? {
    NSScreen.screens
        .filter { $0.backingScaleFactor >= 2 }
        .max { tallest ? $0.frame.height < $1.frame.height : $0.frame.width < $1.frame.width }
}

final class BackdropView: NSView {
    let style: String
    init(frame: NSRect, style: String) {
        self.style = style
        super.init(frame: frame)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let space = CGColorSpace(name: CGColorSpace.displayP3)!
        func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
            CGColor(colorSpace: space, components: [r, g, b, a])!
        }
        let base = CGGradient(colorsSpace: space, colors: [color(0.10, 0.11, 0.20), color(0.20, 0.16, 0.30)] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(base, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: bounds.height), options: [])
        guard style == "wallpaper" else { return }
        // Soft blobs, so the bar's blur has something to show.
        let blobs: [(x: CGFloat, y: CGFloat, r: CGFloat, c: CGColor)] = [
            (0.18, 0.20, 0.55, color(0.98, 0.45, 0.30, 0.55)),
            (0.55, 0.95, 0.50, color(0.35, 0.45, 1.00, 0.55)),
            (0.90, 0.15, 0.45, color(0.75, 0.35, 0.95, 0.45)),
            (0.40, 0.45, 0.30, color(1.00, 0.70, 0.35, 0.25)),
        ]
        for blob in blobs {
            let center = CGPoint(x: bounds.width * blob.x, y: bounds.height * blob.y)
            let radius = max(bounds.width, bounds.height) * blob.r
            let clear = blob.c.copy(alpha: 0)!
            let gradient = CGGradient(colorsSpace: space, colors: [blob.c, clear] as CFArray, locations: [0, 1])!
            ctx.drawRadialGradient(gradient, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [])
        }
    }
}

switch args.dropFirst().first {
case "screen":
    _ = NSApplication.shared
    guard let screen = retinaScreen(tallest: args.count > 2 && args[2] == "tallest"), let main = NSScreen.screens.first else {
        FileHandle.standardError.write("no Retina screen\n".data(using: .utf8)!)
        exit(1)
    }
    let f = screen.frame
    print(Int(f.minX), Int(f.minY), Int(f.width), Int(f.height), Int(main.frame.height))

case "windows" where args.count >= 4:
    let screenX = Double(args[2])!, screenW = Double(args[3])!
    let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
    var union = CGRect.null
    for window in windows where (window["kCGWindowOwnerName"] as? String ?? "").hasPrefix("Rex Lights") {
        guard let b = window["kCGWindowBounds"] as? [String: Double] else { continue }
        let rect = CGRect(x: b["X"]!, y: b["Y"]!, width: b["Width"]!, height: b["Height"]!)
        if rect.minX >= screenX, rect.minX < screenX + screenW { union = union.union(rect) }
    }
    guard !union.isNull else {
        FileHandle.standardError.write("no Rex Lights windows on that screen\n".data(using: .utf8)!)
        exit(1)
    }
    print(Int(union.minX), Int(union.minY), Int(union.width), Int(union.height))

case "show" where args.count >= 7:
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let rect = NSRect(x: Double(args[2])!, y: Double(args[3])!, width: Double(args[4])!, height: Double(args[5])!)
    let window = NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
    // Above ordinary windows, below the bar and pet (floating and up).
    window.level = NSWindow.Level(rawValue: NSWindow.Level.normal.rawValue + 1)
    window.ignoresMouseEvents = true
    window.hasShadow = false
    window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
    window.contentView = BackdropView(frame: NSRect(origin: .zero, size: rect.size), style: args[6])
    window.setFrame(rect, display: true)
    window.orderFrontRegardless()
    signal(SIGTERM) { _ in exit(0) }
    app.run()

default:
    print("usage: Backdrop screen | Backdrop show X Y W H wallpaper|plain | Backdrop windows X W")
    exit(2)
}
