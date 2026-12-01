/// The sample pack installed on first launch: an orange cat, drawn as SVG so
/// it doubles as a template for people (and models) making their own.
public enum SampleCat {
    /// Named in the language of the first launch; the folder keeps that name.
    public static var name: String { L("Orange Cat", "橘猫") }

    public static var manifest: PetManifest { PetManifest(
        size: 84,
        author: "Rex Lights",
        description: L(
            "Sample pet: an orange cat. Copy it, or ask Claude to draw a new one.",
            "示例宠物：一只橘猫。照着它改，或让 Claude 画一只新的。"
        ),
        moods: [
            "sleeping": PetMoodSpec(frames: ["sleeping-1.svg", "sleeping-2.svg"], fps: 1.2),
            "working": PetMoodSpec(frames: ["working-1.svg", "working-2.svg"], fps: 5),
            "needsYou": PetMoodSpec(frames: ["needs-you-1.svg", "needs-you-2.svg"], fps: 4),
            "failed": PetMoodSpec(frames: ["failed.svg"]),
            "happy": PetMoodSpec(frames: ["happy-1.svg", "happy-2.svg"], fps: 3),
            "offline": PetMoodSpec(frames: ["offline.svg"]),
        ]
    ) }

    public static var files: [String: String] {
        [
            "sleeping-1.svg": svg(eyes: .closed, mouth: .small, extras: zzz(big: false)),
            "sleeping-2.svg": svg(eyes: .closed, mouth: .small, extras: zzz(big: true)),
            "working-1.svg": svg(eyes: .down, mouth: .small, pose: .typing(leftUp: true)),
            "working-2.svg": svg(eyes: .down, mouth: .small, pose: .typing(leftUp: false)),
            "needs-you-1.svg": svg(eyes: .big, mouth: .open, pose: .waving(high: false), extras: bang),
            "needs-you-2.svg": svg(eyes: .big, mouth: .open, pose: .waving(high: true), extras: bang),
            "failed.svg": svg(eyes: .crossed, mouth: .wavy, ears: .flat, extras: sweat),
            "happy-1.svg": svg(eyes: .happy, mouth: .grin, tail: .up, extras: sparkles(first: true)),
            "happy-2.svg": svg(eyes: .happy, mouth: .grin, tail: .high, extras: sparkles(first: false)),
            "offline.svg": svg(colors: .grey, eyes: .flat, mouth: .flat, extras: question),
        ]
    }

    // MARK: Drawing

    struct Colors {
        let fur, stripe, line, cream, pink, cheek: String
        static let orange = Colors(fur: "#F6A04D", stripe: "#D9772B", line: "#6B3A1E", cream: "#FFE9CC", pink: "#F59AA8", cheek: "#FF7F96")
        static let grey = Colors(fur: "#B9BBC4", stripe: "#9A9CA6", line: "#53555D", cream: "#E7E8ED", pink: "#C9B5BA", cheek: "#B9A9AE")
    }

    enum Eyes { case closed, down, big, crossed, happy, flat }
    enum Mouth { case small, open, wavy, grin, flat }
    enum Ears { case up, flat }
    enum Tail { case rest, up, high }
    enum Pose { case sitting, typing(leftUp: Bool), waving(high: Bool) }

    static func svg(
        colors c: Colors = .orange,
        eyes: Eyes,
        mouth: Mouth,
        ears: Ears = .up,
        tail: Tail = .rest,
        pose: Pose = .sitting,
        extras: String = ""
    ) -> String {
        var parts: [String] = []

        // Tail, behind the body.
        let tailPath: String
        switch tail {
        case .rest: tailPath = "M70 86 C92 86 95 68 85 58"
        case .up: tailPath = "M70 84 C90 82 96 62 88 50"
        case .high: tailPath = "M70 84 C94 80 100 56 92 44"
        }
        parts.append(##"<path d="\##(tailPath)" fill="none" stroke="\##(c.line)" stroke-width="10" stroke-linecap="round"/>"##)
        parts.append(##"<path d="\##(tailPath)" fill="none" stroke="\##(c.fur)" stroke-width="6" stroke-linecap="round"/>"##)

        // Raised arm goes behind the body edge.
        if case let .waving(high) = pose {
            let paw = high ? (x: 17.0, y: 50.0) : (x: 21.0, y: 58.0)
            parts.append(##"<path d="M33 74 L\##(paw.x) \##(paw.y)" stroke="\##(c.line)" stroke-width="11" stroke-linecap="round"/>"##)
            parts.append(##"<path d="M33 74 L\##(paw.x) \##(paw.y)" stroke="\##(c.fur)" stroke-width="7" stroke-linecap="round"/>"##)
        }

        // Body and belly.
        parts.append(##"<ellipse cx="50" cy="76" rx="26" ry="20" fill="\##(c.fur)" stroke="\##(c.line)" stroke-width="2.5"/>"##)
        parts.append(##"<ellipse cx="50" cy="81" rx="14" ry="12" fill="\##(c.cream)"/>"##)

        // Feet, or a laptop when working.
        switch pose {
        case .sitting:
            parts.append(paw(40, 94, c))
            parts.append(paw(60, 94, c))
        case let .waving(high):
            parts.append(paw(60, 94, c))
            let p = high ? (x: 17.0, y: 50.0) : (x: 21.0, y: 58.0)
            parts.append(##"<circle cx="\##(p.x)" cy="\##(p.y)" r="6" fill="\##(c.fur)" stroke="\##(c.line)" stroke-width="2"/>"##)
            parts.append(##"<circle cx="\##(p.x)" cy="\##(p.y + 1.5)" r="2" fill="\##(c.pink)"/>"##)
        case let .typing(leftUp):
            parts.append(##"<rect x="28" y="72" width="44" height="25" rx="3" fill="#D5DAE3" stroke="#3F4654" stroke-width="2"/>"##)
            parts.append(##"<circle cx="50" cy="84.5" r="3.2" fill="#9AA4B5"/>"##)
            parts.append(paw(39, leftUp ? 68 : 71.5, c))
            parts.append(paw(61, leftUp ? 71.5 : 68, c))
        }

        // Ears, then the head on top of their bases.
        switch ears {
        case .up:
            parts.append(##"<path d="M28 40 L25 13 L47 26 Z" fill="\##(c.fur)" stroke="\##(c.line)" stroke-width="2.5" stroke-linejoin="round"/>"##)
            parts.append(##"<path d="M31 34 L29.5 20 L41 27 Z" fill="\##(c.pink)"/>"##)
            parts.append(##"<path d="M72 40 L75 13 L53 26 Z" fill="\##(c.fur)" stroke="\##(c.line)" stroke-width="2.5" stroke-linejoin="round"/>"##)
            parts.append(##"<path d="M69 34 L70.5 20 L59 27 Z" fill="\##(c.pink)"/>"##)
        case .flat:
            parts.append(##"<path d="M40 25.5 L9 33 L26 39 Z" fill="\##(c.fur)" stroke="\##(c.line)" stroke-width="2.5" stroke-linejoin="round"/>"##)
            parts.append(##"<path d="M35 28.5 L15.5 33.5 L27 36.5 Z" fill="\##(c.pink)"/>"##)
            parts.append(##"<path d="M60 25.5 L91 33 L74 39 Z" fill="\##(c.fur)" stroke="\##(c.line)" stroke-width="2.5" stroke-linejoin="round"/>"##)
            parts.append(##"<path d="M65 28.5 L84.5 33.5 L73 36.5 Z" fill="\##(c.pink)"/>"##)
        }
        parts.append(##"<ellipse cx="50" cy="44" rx="26" ry="22" fill="\##(c.fur)" stroke="\##(c.line)" stroke-width="2.5"/>"##)
        parts.append(##"<path d="M50 23.5 V29.5 M44 24.5 L45.2 29.5 M56 24.5 L54.8 29.5" stroke="\##(c.stripe)" stroke-width="2.6" stroke-linecap="round"/>"##)
        parts.append(##"<ellipse cx="50" cy="53.5" rx="9.5" ry="6.5" fill="\##(c.cream)"/>"##)
        parts.append(##"<ellipse cx="32.5" cy="52" rx="4.5" ry="3" fill="\##(c.cheek)" opacity="0.5"/>"##)
        parts.append(##"<ellipse cx="67.5" cy="52" rx="4.5" ry="3" fill="\##(c.cheek)" opacity="0.5"/>"##)
        parts.append(##"<path d="M28 50 L18 48 M28 54 L18 56 M72 50 L82 48 M72 54 L82 56" stroke="\##(c.line)" stroke-width="1.2" stroke-linecap="round" opacity="0.7"/>"##)

        parts.append(contentsOf: [40.0, 60.0].map { eye(eyes, x: $0, c) })
        parts.append(##"<path d="M47.5 49.5 H52.5 L50 52.5 Z" fill="\##(c.pink)" stroke="\##(c.line)" stroke-width="1" stroke-linejoin="round"/>"##)
        parts.append(self.mouth(mouth, c))
        parts.append(extras)

        return ##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100">"##
            + "\n" + parts.filter { !$0.isEmpty }.joined(separator: "\n") + "\n</svg>\n"
    }

    static func paw(_ x: Double, _ y: Double, _ c: Colors) -> String {
        ##"<ellipse cx="\##(x)" cy="\##(y)" rx="7" ry="4.5" fill="\##(c.fur)" stroke="\##(c.line)" stroke-width="2"/>"##
    }

    static func eye(_ eyes: Eyes, x: Double, _ c: Colors) -> String {
        let y = 44.0
        switch eyes {
        case .closed:
            return ##"<path d="M\##(x - 4.5) \##(y) Q\##(x) \##(y + 4) \##(x + 4.5) \##(y)" fill="none" stroke="\##(c.line)" stroke-width="2.2" stroke-linecap="round"/>"##
        case .down:
            return ##"<ellipse cx="\##(x)" cy="\##(y + 1)" rx="3" ry="4" fill="\##(c.line)"/><circle cx="\##(x + 1)" cy="\##(y)" r="1.1" fill="#fff"/>"##
        case .big:
            return ##"<ellipse cx="\##(x)" cy="\##(y)" rx="4.3" ry="5.2" fill="\##(c.line)"/><circle cx="\##(x + 1.4)" cy="\##(y - 1.8)" r="1.7" fill="#fff"/><circle cx="\##(x - 1.3)" cy="\##(y + 1.8)" r="0.8" fill="#fff"/>"##
        case .crossed:
            return ##"<path d="M\##(x - 3.5) \##(y - 3.5) L\##(x + 3.5) \##(y + 3.5) M\##(x + 3.5) \##(y - 3.5) L\##(x - 3.5) \##(y + 3.5)" stroke="\##(c.line)" stroke-width="2.4" stroke-linecap="round"/>"##
        case .happy:
            return ##"<path d="M\##(x - 4.5) \##(y + 2) Q\##(x) \##(y - 4.5) \##(x + 4.5) \##(y + 2)" fill="none" stroke="\##(c.line)" stroke-width="2.4" stroke-linecap="round"/>"##
        case .flat:
            return ##"<path d="M\##(x - 4) \##(y) H\##(x + 4)" stroke="\##(c.line)" stroke-width="2.4" stroke-linecap="round"/>"##
        }
    }

    static func mouth(_ mouth: Mouth, _ c: Colors) -> String {
        switch mouth {
        case .small:
            return ##"<path d="M46 54 Q48 56.5 50 54 Q52 56.5 54 54" fill="none" stroke="\##(c.line)" stroke-width="1.6" stroke-linecap="round"/>"##
        case .open:
            return ##"<ellipse cx="50" cy="56.5" rx="3" ry="3.6" fill="#7A2E2E" stroke="\##(c.line)" stroke-width="1.2"/>"##
        case .wavy:
            return ##"<path d="M44 57 Q45.5 55 47 57 Q48.5 59 50 57 Q51.5 55 53 57 Q54.5 59 56 57" fill="none" stroke="\##(c.line)" stroke-width="1.6" stroke-linecap="round"/>"##
        case .grin:
            return ##"<path d="M43.5 54 Q50 63 56.5 54 Z" fill="#7A2E2E" stroke="\##(c.line)" stroke-width="1.4" stroke-linejoin="round"/><path d="M47 57.8 Q50 56 53 57.8 Q50 60.5 47 57.8 Z" fill="\##(c.pink)"/>"##
        case .flat:
            return ##"<path d="M46.5 56 H53.5" stroke="\##(c.line)" stroke-width="1.6" stroke-linecap="round"/>"##
        }
    }

    /// Strokes a path twice — light halo under a colored line — so it reads on any desktop.
    static func haloed(_ d: String, color: String, width: Double = 2.4) -> String {
        ##"<path d="\##(d)" fill="none" stroke="#FFFFFF" stroke-opacity="0.9" stroke-width="\##(width + 2.6)" stroke-linecap="round" stroke-linejoin="round"/>"##
            + ##"<path d="\##(d)" fill="none" stroke="\##(color)" stroke-width="\##(width)" stroke-linecap="round" stroke-linejoin="round"/>"##
    }

    static func zzz(big: Bool) -> String {
        func z(_ x: Double, _ y: Double, _ s: Double) -> String { "M\(x) \(y) h\(s) l-\(s) \(s) h\(s)" }
        let color = "#5B6FD6"
        return big
            ? haloed(z(74, 24, 6), color: color, width: 2) + haloed(z(83, 9, 9), color: color, width: 2.4)
            : haloed(z(74, 24, 6), color: color, width: 2)
    }

    static let bang = ##"<circle cx="83" cy="17" r="11" fill="#F5A623" stroke="#6B3A1E" stroke-width="2"/>"##
        + ##"<rect x="81.5" y="9.5" width="3" height="9.5" rx="1.5" fill="#fff"/><circle cx="83" cy="23" r="1.8" fill="#fff"/>"##

    static let sweat = ##"<path d="M78 20 Q83 27.5 78 30.5 Q73 27.5 78 20 Z" fill="#8CCBFF" stroke="#2C6EA8" stroke-width="1.3" stroke-linejoin="round"/>"##
        + haloed("M14 16 l6 6 M20 16 l-6 6", color: "#E5484D", width: 2.4)

    static func sparkles(first: Bool) -> String {
        func star(_ x: Double, _ y: Double, _ r: Double) -> String {
            ##"<path d="M\##(x) \##(y - r) Q\##(x) \##(y) \##(x + r) \##(y) Q\##(x) \##(y) \##(x) \##(y + r) Q\##(x) \##(y) \##(x - r) \##(y) Q\##(x) \##(y) \##(x) \##(y - r) Z" fill="#FFD34D" stroke="#B07A00" stroke-width="0.9" stroke-linejoin="round"/>"##
        }
        return first ? star(14, 18, 8) + star(86, 30, 5) : star(18, 28, 5) + star(87, 14, 8)
    }

    static let question = haloed("M79 12 Q79 6 85 6 Q91 6 91 11.5 Q91 15 86 17 V20.5", color: "#7C818E", width: 2.6)
        + ##"<circle cx="86" cy="25.5" r="2.1" fill="#7C818E" stroke="#FFFFFF" stroke-width="1"/>"##
}
