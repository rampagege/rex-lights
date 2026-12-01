/// The original built-in pets: Rexy, Glimmer, Inko and Beep. Each draws the
/// six moods as SVG on a 120 × 120 canvas, two frames where a mood moves,
/// in the same file layout as the orange cat.

// MARK: - Shared pieces

enum PetArt {
    /// The status colours of the light bar.
    static let blue = "#4DA3FF"
    static let amber = "#F2B33D"
    static let red = "#FF4A3B"
    static let green = "#33D65C"
    static let dim = "#8A8F99"

    /// The same files and timing for every built-in pet.
    static var moods: [String: PetMoodSpec] {
        [
            "sleeping": PetMoodSpec(frames: ["sleeping-1.svg", "sleeping-2.svg"], fps: 1.2),
            "working": PetMoodSpec(frames: ["working-1.svg", "working-2.svg"], fps: 5),
            "needsYou": PetMoodSpec(frames: ["needs-you-1.svg", "needs-you-2.svg"], fps: 4),
            "failed": PetMoodSpec(frames: ["failed.svg"]),
            "happy": PetMoodSpec(frames: ["happy-1.svg", "happy-2.svg"], fps: 3),
            "offline": PetMoodSpec(frames: ["offline.svg"]),
        ]
    }

    static func manifest(_ description: String) -> PetManifest {
        PetManifest(size: 84, author: "Rex Lights", description: description, moods: moods)
    }

    static func document(_ parts: [String]) -> String {
        ##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 120 120">"##
            + "\n" + parts.filter { !$0.isEmpty }.joined(separator: "\n") + "\n</svg>\n"
    }

    /// Everything in `parts`, raised by `lift` (a hop).
    static func lifted(_ lift: Double, _ parts: [String]) -> [String] {
        guard lift != 0 else { return parts }
        return [##"<g transform="translate(0 \##(-lift))">"##] + parts + ["</g>"]
    }

    /// An arm or tentacle: a dark outline under a coloured stroke.
    static func limb(_ d: String, fill: String, line: String, width: Double = 4.5) -> String {
        ##"<path d="\##(d)" fill="none" stroke="\##(line)" stroke-width="\##(width + 3.5)" stroke-linecap="round" stroke-linejoin="round"/>"##
            + ##"<path d="\##(d)" fill="none" stroke="\##(fill)" stroke-width="\##(width)" stroke-linecap="round" stroke-linejoin="round"/>"##
    }

    /// Soft light around a point: rings of `color`, widest first.
    static func glow(_ x: Double, _ y: Double, _ color: String, _ rings: [(radius: Double, opacity: Double)]) -> String {
        rings.map { ##"<circle cx="\##(x)" cy="\##(y)" r="\##($0.radius)" fill="\##(color)" opacity="\##($0.opacity)"/>"## }.joined()
    }

    static func zzz(_ x: Double, _ y: Double, big: Bool) -> String {
        func z(_ x: Double, _ y: Double, _ s: Double) -> String { "M\(x) \(y) h\(s) l-\(s) \(s) h\(s)" }
        let color = "#5B6FD6"
        let small = SampleCat.haloed(z(x, y, 7), color: color, width: 2.2)
        return big ? small + SampleCat.haloed(z(x + 10, y - 16, 10), color: color, width: 2.6) : small
    }

    static func bang(_ x: Double, _ y: Double) -> String {
        ##"<circle cx="\##(x)" cy="\##(y)" r="12" fill="#F5A623" stroke="#6B3A1E" stroke-width="2"/>"##
            + ##"<rect x="\##(x - 1.6)" y="\##(y - 8)" width="3.2" height="10" rx="1.6" fill="#fff"/>"##
            + ##"<circle cx="\##(x)" cy="\##(y + 6.2)" r="1.9" fill="#fff"/>"##
    }

    static func sweat(_ x: Double, _ y: Double) -> String {
        ##"<path d="M\##(x) \##(y) Q\##(x + 5) \##(y + 7.5) \##(x) \##(y + 10.5) Q\##(x - 5) \##(y + 7.5) \##(x) \##(y) Z" fill="#8CCBFF" stroke="#2C6EA8" stroke-width="1.3" stroke-linejoin="round"/>"##
    }

    /// A small red ✕ that reads on any desktop.
    static func cross(_ x: Double, _ y: Double) -> String {
        SampleCat.haloed("M\(x) \(y) l7 7 M\(x + 7) \(y) l-7 7", color: "#E5484D", width: 2.4)
    }

    static func star(_ x: Double, _ y: Double, _ r: Double, fill: String = "#FFD34D", line: String = "#B07A00") -> String {
        ##"<path d="M\##(x) \##(y - r) Q\##(x) \##(y) \##(x + r) \##(y) Q\##(x) \##(y) \##(x) \##(y + r) Q\##(x) \##(y) \##(x - r) \##(y) Q\##(x) \##(y) \##(x) \##(y - r) Z" fill="\##(fill)" stroke="\##(line)" stroke-width="0.9" stroke-linejoin="round"/>"##
    }

    /// A small diamond of confetti.
    static func confetti(_ x: Double, _ y: Double, _ color: String) -> String {
        ##"<path d="M\##(x) \##(y - 3.5) L\##(x + 2.5) \##(y) L\##(x) \##(y + 3.5) L\##(x - 2.5) \##(y) Z" fill="\##(color)" stroke="#FFFFFF" stroke-width="0.8"/>"##
    }

    static func heart(_ x: Double, _ y: Double) -> String {
        ##"<path d="M\##(x + 6) \##(y) C\##(x + 6) \##(y - 4) \##(x + 1) \##(y - 5) \##(x) \##(y - 1) C\##(x - 1) \##(y - 5) \##(x - 6) \##(y - 4) \##(x - 6) \##(y) C\##(x - 6) \##(y + 4) \##(x) \##(y + 7) \##(x) \##(y + 7) C\##(x) \##(y + 7) \##(x + 6) \##(y + 4) \##(x + 6) \##(y) Z" fill="#FF6F91" stroke="#9E2A4A" stroke-width="1.2" stroke-linejoin="round"/>"##
    }

    /// A grey question mark, top left at (x, y).
    static func question(_ x: Double, _ y: Double) -> String {
        SampleCat.haloed("M\(x) \(y + 6) Q\(x) \(y) \(x + 6) \(y) Q\(x + 12) \(y) \(x + 12) \(y + 5.5) Q\(x + 12) \(y + 9) \(x + 7) \(y + 11) V\(y + 14.5)", color: "#7C818E", width: 2.6)
            + ##"<circle cx="\##(x + 7)" cy="\##(y + 19.5)" r="2.1" fill="#7C818E" stroke="#FFFFFF" stroke-width="1"/>"##
    }
}

// MARK: - Rexy, the little dinosaur

enum Rexy {
    static var pet: BuiltinPet {
        BuiltinPet(
            id: "rexy", englishName: "Rexy", chineseName: "小恐龙",
            manifest: PetArt.manifest(L("A round little dinosaur, named after Rex.", "圆滚滚的小恐龙，跟 Rex 同名。")),
            files: files
        )
    }

    struct Colors {
        let body, belly, spike, line, cheek: String
        static let green = Colors(body: "#6FCF97", belly: "#DFF5E6", spike: "#3FA46A", line: "#1E5E3A", cheek: "#FF9AA2")
        static let grey = Colors(body: "#B9BEC7", belly: "#E6E8EC", spike: "#9AA0AA", line: "#4E535C", cheek: "#C9B5BA")
    }

    enum Eyes { case closed, down, big, crossed, happy, flat }
    enum Mouth { case small, flat, open, wavy, grin }
    enum Pose { case sitting, typing(leftUp: Bool), waving(high: Bool), cheering(high: Bool) }

    static var files: [String: String] {
        [
            "sleeping-1.svg": svg(eyes: .closed, mouth: .small, extras: PetArt.zzz(88, 30, big: false)),
            "sleeping-2.svg": svg(eyes: .closed, mouth: .small, extras: PetArt.zzz(88, 30, big: true)),
            "working-1.svg": svg(eyes: .down, mouth: .flat, pose: .typing(leftUp: true)),
            "working-2.svg": svg(eyes: .down, mouth: .flat, pose: .typing(leftUp: false)),
            "needs-you-1.svg": svg(eyes: .big, mouth: .open, pose: .waving(high: false), extras: PetArt.bang(100, 24)),
            "needs-you-2.svg": svg(eyes: .big, mouth: .open, pose: .waving(high: true), extras: PetArt.bang(100, 24)),
            "failed.svg": svg(eyes: .crossed, mouth: .wavy, extras: PetArt.sweat(94, 32) + PetArt.cross(22, 22)),
            "happy-1.svg": svg(eyes: .happy, mouth: .grin, pose: .cheering(high: true), lift: 6,
                               extras: PetArt.star(18, 28, 8) + PetArt.star(102, 18, 5)),
            "happy-2.svg": svg(eyes: .happy, mouth: .grin, pose: .cheering(high: false), lift: 2,
                               extras: PetArt.star(20, 40, 5) + PetArt.star(100, 20, 8)),
            "offline.svg": svg(.grey, eyes: .flat, mouth: .flat, extras: PetArt.question(90, 8)),
        ]
    }

    static func svg(_ c: Colors = .green, eyes: Eyes, mouth: Mouth, pose: Pose = .sitting, lift: Double = 0, extras: String = "") -> String {
        var p: [String] = []
        let cheering: Bool
        if case .cheering = pose { cheering = true } else { cheering = false }

        // Tail and back spikes, behind everything.
        let tail = cheering ? "M36 92 Q16 90 12 72 Q24 82 38 82 Z" : "M36 92 Q14 98 10 80 Q22 88 38 82 Z"
        p.append(##"<path d="\##(tail)" fill="\##(c.body)" stroke="\##(c.line)" stroke-width="2.5" stroke-linejoin="round"/>"##)
        p.append(##"<path d="M40 42 L41 29 L49 35 L52 23 L59 31 L65 22 L69 31 Z" fill="\##(c.spike)" stroke="\##(c.line)" stroke-width="2.5" stroke-linejoin="round"/>"##)

        // Raised arms go behind the body.
        switch pose {
        case let .waving(high):
            p.append(PetArt.limb(high ? "M80 78 L93 59" : "M80 78 L97 67", fill: c.body, line: c.line))
        case let .cheering(high):
            let y = high ? 59.0 : 64.0
            p.append(PetArt.limb("M40 78 L29 \(y)", fill: c.body, line: c.line))
            p.append(PetArt.limb("M80 78 L91 \(y)", fill: c.body, line: c.line))
        default:
            break
        }

        p.append(##"<ellipse cx="58" cy="86" rx="27" ry="22" fill="\##(c.body)" stroke="\##(c.line)" stroke-width="2.5"/>"##)
        p.append(##"<ellipse cx="62" cy="91" rx="15" ry="13" fill="\##(c.belly)"/>"##)
        for x in [46.0, 72.0] {
            p.append(##"<ellipse cx="\##(x)" cy="106" rx="10" ry="5" fill="\##(c.body)" stroke="\##(c.line)" stroke-width="2.5"/>"##)
        }
        if case .sitting = pose {
            p.append(##"<path d="M70 80 Q77 84 80 79" fill="none" stroke="\##(c.line)" stroke-width="2.2" stroke-linecap="round"/>"##)
        }

        p.append(##"<ellipse cx="64" cy="54" rx="27" ry="22" fill="\##(c.body)" stroke="\##(c.line)" stroke-width="2.5"/>"##)
        p.append(##"<ellipse cx="51" cy="62" rx="4" ry="2.5" fill="\##(c.cheek)" opacity="0.8"/>"##)
        p.append(##"<ellipse cx="79" cy="62" rx="4" ry="2.5" fill="\##(c.cheek)" opacity="0.8"/>"##)
        p.append(eye(eyes, x: 56, c) + eye(eyes, x: 72, c))
        p.append(self.mouth(mouth, c))

        if case let .typing(leftUp) = pose {
            p.append(##"<rect x="54" y="78" width="38" height="24" rx="3" fill="#2B3240" stroke="\##(c.line)" stroke-width="2"/>"##)
            p.append(##"<rect x="59" y="83" width="18" height="3" rx="1.5" fill="\##(PetArt.blue)"/>"##)
            p.append(##"<rect x="59" y="89" width="\##(leftUp ? 26 : 20)" height="3" rx="1.5" fill="\##(PetArt.blue)" opacity="0.6"/>"##)
            p.append(##"<rect x="46" y="101" width="54" height="6" rx="3" fill="#9AA5B8" stroke="\##(c.line)" stroke-width="2"/>"##)
            p.append(##"<ellipse cx="54" cy="\##(leftUp ? 97 : 100)" rx="5" ry="3.5" fill="\##(c.body)" stroke="\##(c.line)" stroke-width="2"/>"##)
            p.append(##"<ellipse cx="90" cy="\##(leftUp ? 100 : 97)" rx="5" ry="3.5" fill="\##(c.body)" stroke="\##(c.line)" stroke-width="2"/>"##)
        }

        return PetArt.document(PetArt.lifted(lift, p) + [extras])
    }

    static func eye(_ eyes: Eyes, x: Double, _ c: Colors) -> String {
        let y = 53.0
        switch eyes {
        case .closed:
            return ##"<path d="M\##(x - 4) \##(y) Q\##(x) \##(y + 3.5) \##(x + 4) \##(y)" fill="none" stroke="\##(c.line)" stroke-width="2.4" stroke-linecap="round"/>"##
        case .down:
            return ##"<circle cx="\##(x)" cy="\##(y + 2)" r="3" fill="\##(c.line)"/>"##
        case .big:
            return ##"<circle cx="\##(x)" cy="\##(y - 1)" r="4.5" fill="\##(c.line)"/><circle cx="\##(x + 1.6)" cy="\##(y - 2.6)" r="1.5" fill="#fff"/>"##
        case .crossed:
            return ##"<path d="M\##(x - 3.5) \##(y - 3.5) L\##(x + 3.5) \##(y + 3.5) M\##(x + 3.5) \##(y - 3.5) L\##(x - 3.5) \##(y + 3.5)" stroke="\##(c.line)" stroke-width="2.4" stroke-linecap="round"/>"##
        case .happy:
            return ##"<path d="M\##(x - 4) \##(y + 1.5) Q\##(x) \##(y - 4.5) \##(x + 4) \##(y + 1.5)" fill="none" stroke="\##(c.line)" stroke-width="2.4" stroke-linecap="round"/>"##
        case .flat:
            return ##"<path d="M\##(x - 4) \##(y) H\##(x + 4)" stroke="\##(c.line)" stroke-width="2.4" stroke-linecap="round"/>"##
        }
    }

    static func mouth(_ mouth: Mouth, _ c: Colors) -> String {
        switch mouth {
        case .small:
            return ##"<path d="M62 61 Q64 62.5 66 61" fill="none" stroke="\##(c.line)" stroke-width="2" stroke-linecap="round"/>"##
        case .flat:
            return ##"<path d="M61.5 62 H66.5" stroke="\##(c.line)" stroke-width="2" stroke-linecap="round"/>"##
        case .open:
            return ##"<ellipse cx="64" cy="62" rx="3.5" ry="3" fill="#7A2E36" stroke="\##(c.line)" stroke-width="1.2"/>"##
        case .wavy:
            return ##"<path d="M57 63 Q59.5 60.5 62 63 Q64.5 65.5 67 63 Q69.5 60.5 72 63" fill="none" stroke="\##(c.line)" stroke-width="2" stroke-linecap="round"/>"##
        case .grin:
            return ##"<path d="M58 60 Q64 68 70 60 Z" fill="#7A2E36" stroke="\##(c.line)" stroke-width="1.6" stroke-linejoin="round"/>"##
        }
    }
}

// MARK: - Glimmer, the firefly

enum Glimmer {
    static var pet: BuiltinPet {
        BuiltinPet(
            id: "glimmer", englishName: "Glimmer", chineseName: "萤火虫",
            manifest: PetArt.manifest(L("A firefly whose tail light is the status light.", "尾巴的灯就是状态灯的萤火虫。")),
            files: files
        )
    }

    struct Colors {
        let head, thorax, line, wing, wingLine, tip, white, pupil, face: String
        static let night = Colors(head: "#4A5078", thorax: "#3C4160", line: "#2A2D40", wing: "#DCEBFF", wingLine: "#9DB8DA",
                                  tip: "#FFD166", white: "#FFFFFF", pupil: "#1D1F2E", face: "#E8ECF8")
        static let grey = Colors(head: "#8C909B", thorax: "#7B7F8A", line: "#4E525C", wing: "#E4E6EA", wingLine: "#B5B9C1",
                                 tip: "#B9BCC4", white: "#F2F3F5", pupil: "#4E525C", face: "#F2F3F5")
    }

    enum Eyes { case closed, forward, big, crossed, happy, flat }
    enum Mouth { case small, flat, open, wavy, grin }

    static var files: [String: String] {
        let calm: [(radius: Double, opacity: Double)] = [(32, 0.12), (22, 0.2)]
        return [
            "sleeping-1.svg": svg(tail: PetArt.dim, eyes: .closed, mouth: .small, perched: true, extras: PetArt.zzz(86, 30, big: false)),
            "sleeping-2.svg": svg(tail: PetArt.dim, eyes: .closed, mouth: .small, perched: true, extras: PetArt.zzz(86, 30, big: true)),
            "working-1.svg": svg(tail: PetArt.blue, glow: calm, eyes: .forward, mouth: .flat, wingsUp: true),
            "working-2.svg": svg(tail: PetArt.blue, glow: calm, eyes: .forward, mouth: .flat, wingsUp: false),
            "needs-you-1.svg": svg(tail: PetArt.amber, glow: [(30, 0.14), (20, 0.24)], eyes: .big, mouth: .open, wingsUp: true,
                                   extras: PetArt.bang(102, 22)),
            "needs-you-2.svg": svg(tail: PetArt.amber, glow: [(40, 0.12), (27, 0.26)], eyes: .big, mouth: .open, wingsUp: false,
                                   extras: PetArt.bang(102, 22)),
            "failed.svg": svg(tail: PetArt.red, glow: [(22, 0.18)], eyes: .crossed, mouth: .wavy, wingsUp: false,
                              extras: PetArt.sweat(26, 32) + SampleCat.haloed("M97 66 l6 -4 M99 76 h7 M97 86 l6 4", color: "#E5484D", width: 2.2)),
            "happy-1.svg": svg(tail: PetArt.green, glow: calm, eyes: .happy, mouth: .grin, wingsUp: true, lift: 6,
                               extras: PetArt.star(16, 70, 6) + PetArt.star(104, 28, 7)),
            "happy-2.svg": svg(tail: PetArt.green, glow: calm, eyes: .happy, mouth: .grin, wingsUp: false, lift: 2,
                               extras: PetArt.star(18, 64, 7) + PetArt.star(102, 34, 5)),
            "offline.svg": svg(.grey, tail: "#A3A7B0", eyes: .flat, mouth: .flat, wingsUp: false, extras: PetArt.question(92, 8)),
        ]
    }

    static func svg(
        _ c: Colors = .night, tail: String, glow: [(radius: Double, opacity: Double)] = [],
        eyes: Eyes, mouth: Mouth, perched: Bool = false, wingsUp: Bool = true, lift: Double = 0, extras: String = ""
    ) -> String {
        var leaf: [String] = []
        var p: [String] = []
        if perched {
            leaf.append(##"<path d="M14 104 Q50 84 104 98 Q70 116 14 104 Z" fill="#4E9F5B" stroke="#2C5E34" stroke-width="2.2"/>"##)
            leaf.append(##"<path d="M24 103 Q60 96 96 99" fill="none" stroke="#2C5E34" stroke-width="1.6"/>"##)
        }
        p.append(PetArt.glow(80, 74, tail, glow))

        // Wings, behind the body: up and down make the flutter.
        let wings = perched
            ? [(56.0, 50.0, -15.0)]
            : (wingsUp ? [(58.0, 44.0, -35.0), (72.0, 42.0, -70.0)] : [(56.0, 50.0, -10.0), (72.0, 48.0, -38.0)])
        for (x, y, angle) in wings {
            p.append(##"<ellipse cx="\##(x)" cy="\##(y)" rx="17" ry="9" transform="rotate(\##(angle) \##(x) \##(y))" fill="\##(c.wing)" fill-opacity="0.65" stroke="\##(c.wingLine)" stroke-width="1.5"/>"##)
        }

        p.append(##"<ellipse cx="80" cy="74" rx="15" ry="13" fill="\##(tail)" stroke="\##(c.line)" stroke-width="2.5"/>"##)
        p.append(##"<ellipse cx="76" cy="70" rx="5" ry="3.5" fill="#FFFFFF" opacity="0.5"/>"##)
        p.append(##"<ellipse cx="64" cy="64" rx="13" ry="11" fill="\##(c.thorax)" stroke="\##(c.line)" stroke-width="2.5"/>"##)
        if !perched {
            p.append(##"<path d="M58 74 L55 81 M66 75 L66 83 M73 73 L76 80" stroke="\##(c.line)" stroke-width="2.2" stroke-linecap="round"/>"##)
        }
        p.append(##"<path d="M40 41 Q34 28 27 27 M50 40 Q53 28 59 23" fill="none" stroke="\##(c.line)" stroke-width="2.5" stroke-linecap="round"/>"##)
        p.append(##"<circle cx="27" cy="27" r="3" fill="\##(c.tip)"/><circle cx="59" cy="23" r="3" fill="\##(c.tip)"/>"##)
        p.append(##"<circle cx="46" cy="56" r="17" fill="\##(c.head)" stroke="\##(c.line)" stroke-width="2.5"/>"##)
        if eyes == .happy {
            p.append(##"<ellipse cx="35" cy="63" rx="3.2" ry="2" fill="#FF9AB8" opacity="0.85"/><ellipse cx="57" cy="63" rx="3.2" ry="2" fill="#FF9AB8" opacity="0.85"/>"##)
        }
        p.append(eye(eyes, x: 40, c) + eye(eyes, x: 53, c))
        p.append(self.mouth(mouth, c))

        return PetArt.document(leaf + PetArt.lifted(perched ? -16 : lift, p) + [extras])
    }

    static func eye(_ eyes: Eyes, x: Double, _ c: Colors) -> String {
        let y = 56.0
        switch eyes {
        case .closed:
            return ##"<path d="M\##(x - 4) \##(y) Q\##(x) \##(y + 3) \##(x + 4) \##(y)" fill="none" stroke="\##(c.face)" stroke-width="2.2" stroke-linecap="round"/>"##
        case .forward:
            return ##"<circle cx="\##(x)" cy="\##(y)" r="6" fill="\##(c.white)"/><circle cx="\##(x + 1)" cy="\##(y + 2)" r="3" fill="\##(c.pupil)"/>"##
        case .big:
            return ##"<circle cx="\##(x)" cy="\##(y - 1)" r="7" fill="\##(c.white)"/><circle cx="\##(x)" cy="\##(y - 2)" r="4" fill="\##(c.pupil)"/><circle cx="\##(x + 1.4)" cy="\##(y - 3.6)" r="1.4" fill="#fff"/>"##
        case .crossed:
            return ##"<path d="M\##(x - 3.5) \##(y - 3.5) L\##(x + 3.5) \##(y + 3.5) M\##(x + 3.5) \##(y - 3.5) L\##(x - 3.5) \##(y + 3.5)" stroke="\##(c.face)" stroke-width="2.3" stroke-linecap="round"/>"##
        case .happy:
            return ##"<path d="M\##(x - 4) \##(y + 1) Q\##(x) \##(y - 5) \##(x + 4) \##(y + 1)" fill="none" stroke="\##(c.face)" stroke-width="2.3" stroke-linecap="round"/>"##
        case .flat:
            return ##"<path d="M\##(x - 4) \##(y) H\##(x + 4)" stroke="\##(c.face)" stroke-width="2.3" stroke-linecap="round"/>"##
        }
    }

    static func mouth(_ mouth: Mouth, _ c: Colors) -> String {
        switch mouth {
        case .small:
            return ##"<path d="M45 64 Q47 65.5 49 64" fill="none" stroke="\##(c.face)" stroke-width="1.8" stroke-linecap="round"/>"##
        case .flat:
            return ##"<path d="M45 65 H49" stroke="\##(c.face)" stroke-width="1.8" stroke-linecap="round"/>"##
        case .open:
            return ##"<ellipse cx="47" cy="65" rx="3" ry="2.6" fill="\##(c.pupil)" stroke="\##(c.face)" stroke-width="1.2"/>"##
        case .wavy:
            return ##"<path d="M41 67 Q43.5 64.5 46 67 Q48.5 69.5 51 67" fill="none" stroke="\##(c.face)" stroke-width="1.8" stroke-linecap="round"/>"##
        case .grin:
            return ##"<path d="M41 62 Q47 69 53 62 Z" fill="\##(c.pupil)" stroke="\##(c.face)" stroke-width="1.4" stroke-linejoin="round"/>"##
        }
    }
}

// MARK: - Inko, the octopus

enum Inko {
    static var pet: BuiltinPet {
        BuiltinPet(
            id: "inko", englishName: "Inko", chineseName: "小章鱼",
            manifest: PetArt.manifest(L("A small octopus with an arm for every job.", "几条腿同时干几件事的小章鱼。")),
            files: files
        )
    }

    struct Colors {
        let body, spot, line, cheek, mouth: String
        static let purple = Colors(body: "#B392F0", spot: "#9A72E0", line: "#4B2E83", cheek: "#FF9AB8", mouth: "#6A2A4A")
        static let pale = Colors(body: "#A58AD6", spot: "#8C6CC8", line: "#4B2E83", cheek: "#E7A9BF", mouth: "#6A2A4A")
        static let grey = Colors(body: "#BDB8C8", spot: "#A6A0B3", line: "#55505F", cheek: "#C9BCC2", mouth: "#55505F")
    }

    enum Eyes { case closed, down, big, crossed, happy, flat }
    enum Mouth { case small, flat, open, wavy, grin }
    enum Arms { case resting, typing(leftUp: Bool), waving(high: Bool), drooping, cheering(high: Bool) }

    static var files: [String: String] {
        [
            "sleeping-1.svg": svg(eyes: .closed, mouth: .small, extras: PetArt.zzz(92, 28, big: false)),
            "sleeping-2.svg": svg(eyes: .closed, mouth: .small, extras: PetArt.zzz(92, 28, big: true)),
            "working-1.svg": svg(eyes: .down, mouth: .flat, arms: .typing(leftUp: true)),
            "working-2.svg": svg(eyes: .down, mouth: .flat, arms: .typing(leftUp: false)),
            "needs-you-1.svg": svg(eyes: .big, mouth: .open, arms: .waving(high: false), extras: PetArt.bang(60, 14)),
            "needs-you-2.svg": svg(eyes: .big, mouth: .open, arms: .waving(high: true), extras: PetArt.bang(60, 14)),
            "failed.svg": svg(.pale, eyes: .crossed, mouth: .wavy, arms: .drooping, extras: PetArt.sweat(90, 30)),
            "happy-1.svg": svg(eyes: .happy, mouth: .grin, arms: .cheering(high: true), lift: 4,
                               extras: PetArt.confetti(22, 16, "#FFD166") + PetArt.confetti(96, 12, PetArt.blue)
                                   + PetArt.confetti(60, 8, PetArt.green) + PetArt.confetti(108, 58, "#FF8FB1")),
            "happy-2.svg": svg(eyes: .happy, mouth: .grin, arms: .cheering(high: false), lift: 1,
                               extras: PetArt.confetti(16, 30, PetArt.blue) + PetArt.confetti(100, 24, "#FFD166")
                                   + PetArt.confetti(48, 12, "#FF8FB1") + PetArt.confetti(76, 10, PetArt.green)),
            "offline.svg": svg(.grey, eyes: .flat, mouth: .flat, extras: PetArt.question(90, 8)),
        ]
    }

    static func svg(_ c: Colors = .purple, eyes: Eyes, mouth: Mouth, arms: Arms = .resting, lift: Double = 0, extras: String = "") -> String {
        var p: [String] = []
        let middle = ["M48 80 Q46 96 50 104", "M60 80 Q60 96 60 106", "M72 80 Q74 96 70 104"]
        let paths: [String]
        switch arms {
        case .resting:
            paths = ["M34 76 Q26 92 34 98 Q40 100 38 94", "M48 80 Q44 98 52 104", "M60 80 Q62 98 68 104",
                     "M72 80 Q78 96 72 102 Q68 104 70 98", "M84 76 Q94 90 88 98"]
        case let .typing(leftUp):
            // Two keyboards at once.
            for x in [4.0, 86.0] {
                p.append(##"<rect x="\##(x)" y="94" width="30" height="12" rx="3" fill="#9AA5B8" stroke="#3A3F4B" stroke-width="2"/>"##)
                p.append(##"<path d="M\##(x + 5) 99 h4 M\##(x + 12) 99 h4 M\##(x + 19) 99 h4 M\##(x + 6) 103 h14" stroke="#3A3F4B" stroke-width="1.6" stroke-linecap="round"/>"##)
            }
            paths = ["M34 76 Q20 82 16 \(leftUp ? 89 : 94)", "M86 76 Q100 82 104 \(leftUp ? 94 : 89)"] + middle
        case let .waving(high):
            paths = ["M32 70 Q14 60 \(high ? "16 37" : "11 46")", "M88 70 Q104 58 \(high ? "100 35" : "107 44")"] + middle
        case .drooping:
            p.append(##"<path d="M70 104 Q76 94 88 98 Q100 92 104 102 Q112 106 104 112 Q92 116 80 112 Q66 114 70 104 Z" fill="#2B2340"/>"##)
            p.append(##"<circle cx="110" cy="96" r="2.5" fill="#2B2340"/>"##)
            paths = ["M34 78 Q28 96 22 104", "M46 80 Q42 98 40 106", "M58 80 Q58 98 56 106", "M70 80 Q74 96 76 104", "M82 76 Q92 92 96 98"]
        case let .cheering(high):
            let y = high ? 44 : 50
            paths = ["M32 70 Q16 62 14 \(y)", "M88 70 Q104 62 106 \(y)", "M44 80 Q36 94 30 98", "M76 80 Q84 94 90 98", "M60 82 Q60 96 60 104"]
        }
        var body: [String] = paths.map { PetArt.limb($0, fill: c.body, line: c.line, width: 6.5) }

        body.append(##"<path d="M28 80 Q24 32 60 30 Q96 32 92 80 Z" fill="\##(c.body)" stroke="\##(c.line)" stroke-width="2.5" stroke-linejoin="round"/>"##)
        body.append(##"<circle cx="42" cy="44" r="3.5" fill="\##(c.spot)"/><circle cx="78" cy="40" r="3" fill="\##(c.spot)"/><circle cx="84" cy="54" r="2.2" fill="\##(c.spot)"/>"##)
        body.append(##"<ellipse cx="44" cy="66" rx="4.5" ry="2.8" fill="\##(c.cheek)" opacity="0.85"/><ellipse cx="76" cy="66" rx="4.5" ry="2.8" fill="\##(c.cheek)" opacity="0.85"/>"##)
        body.append(eye(eyes, x: 49, c) + eye(eyes, x: 71, c))
        body.append(self.mouth(mouth, c))

        return PetArt.document(p + PetArt.lifted(lift, body) + [extras])
    }

    static func eye(_ eyes: Eyes, x: Double, _ c: Colors) -> String {
        let y = 58.0
        switch eyes {
        case .closed:
            return ##"<path d="M\##(x - 4) \##(y) Q\##(x) \##(y + 3) \##(x + 4) \##(y)" fill="none" stroke="\##(c.line)" stroke-width="2.4" stroke-linecap="round"/>"##
        case .down:
            return ##"<circle cx="\##(x)" cy="\##(y + 2)" r="3.5" fill="\##(c.line)"/>"##
        case .big:
            return ##"<circle cx="\##(x)" cy="\##(y - 2)" r="5" fill="\##(c.line)"/><circle cx="\##(x + 1.8)" cy="\##(y - 3.8)" r="1.7" fill="#fff"/>"##
        case .crossed:
            return ##"<path d="M\##(x - 3.5) \##(y - 3.5) L\##(x + 3.5) \##(y + 3.5) M\##(x + 3.5) \##(y - 3.5) L\##(x - 3.5) \##(y + 3.5)" stroke="\##(c.line)" stroke-width="2.4" stroke-linecap="round"/>"##
        case .happy:
            return ##"<path d="M\##(x - 4.5) \##(y + 1) Q\##(x) \##(y - 5) \##(x + 4.5) \##(y + 1)" fill="none" stroke="\##(c.line)" stroke-width="2.4" stroke-linecap="round"/>"##
        case .flat:
            return ##"<path d="M\##(x - 4) \##(y) H\##(x + 4)" stroke="\##(c.line)" stroke-width="2.4" stroke-linecap="round"/>"##
        }
    }

    static func mouth(_ mouth: Mouth, _ c: Colors) -> String {
        switch mouth {
        case .small:
            return ##"<path d="M58 66 Q60 67.5 62 66" fill="none" stroke="\##(c.line)" stroke-width="2" stroke-linecap="round"/>"##
        case .flat:
            return ##"<path d="M57 67 H63" stroke="\##(c.line)" stroke-width="2" stroke-linecap="round"/>"##
        case .open:
            return ##"<ellipse cx="60" cy="67" rx="3.5" ry="3.2" fill="\##(c.mouth)" stroke="\##(c.line)" stroke-width="1.2"/>"##
        case .wavy:
            return ##"<path d="M52 69 Q54.5 66.5 57 69 Q59.5 71.5 62 69 Q64.5 66.5 67 69" fill="none" stroke="\##(c.line)" stroke-width="2" stroke-linecap="round"/>"##
        case .grin:
            return ##"<path d="M54 64 Q60 72 66 64 Z" fill="\##(c.mouth)" stroke="\##(c.line)" stroke-width="1.6" stroke-linejoin="round"/>"##
        }
    }
}

// MARK: - Beep, the robot

enum Beep {
    static var pet: BuiltinPet {
        BuiltinPet(
            id: "beep", englishName: "Beep", chineseName: "小机器人",
            manifest: PetArt.manifest(L("A little robot: the antenna light is the status, the screen is its face.",
                                        "小机器人：天线灯是状态，屏幕是表情。")),
            files: files
        )
    }

    struct Colors {
        let head, body, line, screen, bolt, wheel, face: String
        static let steel = Colors(head: "#D9DEE7", body: "#C7CEDA", line: "#3A3F4B", screen: "#1F232B",
                                  bolt: "#AEB6C4", wheel: "#8C94A3", face: "#7FE3FF")
        static let grey = Colors(head: "#D2D4D9", body: "#C3C6CC", line: "#5A5E66", screen: "#3A3D44",
                                 bolt: "#B5B8BE", wheel: "#9A9DA4", face: "#8A9098")
    }

    enum Face { case asleep, busy(progress: Double), alert, error, happy, off }
    enum Arms { case down, side(up: Bool), waving(high: Bool), cheering(high: Bool) }

    static var files: [String: String] {
        let smoke = ##"<circle cx="80" cy="18" r="6" fill="#8A8F99" opacity="0.6"/><circle cx="88" cy="10" r="4.5" fill="#8A8F99" opacity="0.45"/><circle cx="74" cy="12" r="3.5" fill="#8A8F99" opacity="0.4"/>"##
        return [
            "sleeping-1.svg": svg(antenna: PetArt.dim, face: .asleep, extras: PetArt.zzz(88, 24, big: false)),
            "sleeping-2.svg": svg(antenna: PetArt.dim, face: .asleep, extras: PetArt.zzz(88, 24, big: true)),
            "working-1.svg": svg(antenna: PetArt.blue, glow: [(12, 0.22)], face: .busy(progress: 0.45), arms: .side(up: true)),
            "working-2.svg": svg(antenna: PetArt.blue, glow: [(12, 0.22)], face: .busy(progress: 0.75), arms: .side(up: false)),
            "needs-you-1.svg": svg(antenna: PetArt.amber, glow: [(14, 0.2), (9, 0.3)], face: .alert, arms: .waving(high: false),
                                   extras: PetArt.bang(102, 40)),
            "needs-you-2.svg": svg(antenna: PetArt.amber, glow: [(19, 0.18), (12, 0.3)], face: .alert, arms: .waving(high: true),
                                   extras: PetArt.bang(102, 40)),
            "failed.svg": svg(antenna: PetArt.red, glow: [(11, 0.22)], tilted: true, face: .error, extras: smoke),
            "happy-1.svg": svg(antenna: PetArt.green, glow: [(14, 0.22)], face: .happy, arms: .cheering(high: true), lift: 5,
                               extras: PetArt.heart(100, 24) + PetArt.star(18, 34, 6)),
            "happy-2.svg": svg(antenna: PetArt.green, glow: [(14, 0.22)], face: .happy, arms: .cheering(high: false), lift: 2,
                               extras: PetArt.heart(98, 30) + PetArt.star(20, 26, 8)),
            "offline.svg": svg(.grey, antenna: "#A3A7B0", face: .off, extras: PetArt.question(92, 6)),
        ]
    }

    static func svg(
        _ c: Colors = .steel, antenna: String, glow: [(radius: Double, opacity: Double)] = [], tilted: Bool = false,
        face: Face, arms: Arms = .down, lift: Double = 0, extras: String = ""
    ) -> String {
        var p: [String] = []
        let bulb = tilted ? (x: 57.0, y: 16.0) : (x: 60.0, y: 14.0)
        p.append(PetArt.glow(bulb.x, bulb.y, antenna, glow))
        p.append(##"<path d="M60 30 L\##(tilted ? 58 : 60) \##(tilted ? 19 : 17)" stroke="\##(c.line)" stroke-width="3" stroke-linecap="round"/>"##)
        p.append(##"<circle cx="\##(bulb.x)" cy="\##(bulb.y)" r="5" fill="\##(antenna)" stroke="\##(c.line)" stroke-width="2"/>"##)
        for x in [42.0, 64.0] {
            p.append(##"<rect x="\##(x)" y="100" width="14" height="7" rx="3.5" fill="\##(c.wheel)" stroke="\##(c.line)" stroke-width="2"/>"##)
        }

        let armPaths: [String]
        switch arms {
        case .down: armPaths = ["M42 84 L34 94", "M78 84 L86 94"]
        case let .side(up): armPaths = ["M42 84 L32 \(up ? 80 : 86)", "M78 84 L88 \(up ? 86 : 80)"]
        case let .waving(high): armPaths = ["M42 84 L34 94", "M78 82 L94 \(high ? 62 : 68)"]
        case let .cheering(high): armPaths = ["M42 82 L28 \(high ? 64 : 69)", "M78 82 L92 \(high ? 64 : 69)"]
        }
        p += armPaths.map { PetArt.limb($0, fill: c.body, line: c.line, width: 3.5) }

        p.append(##"<rect x="40" y="76" width="40" height="26" rx="8" fill="\##(c.body)" stroke="\##(c.line)" stroke-width="2.5"/>"##)
        p.append(##"<circle cx="60" cy="88" r="3" fill="\##(antenna)"/>"##)
        p.append(##"<circle cx="28" cy="51" r="4" fill="\##(c.bolt)" stroke="\##(c.line)" stroke-width="2"/><circle cx="92" cy="51" r="4" fill="\##(c.bolt)" stroke="\##(c.line)" stroke-width="2"/>"##)
        p.append(##"<rect x="30" y="28" width="60" height="46" rx="14" fill="\##(c.head)" stroke="\##(c.line)" stroke-width="2.5"/>"##)
        p.append(##"<rect x="37" y="35" width="46" height="32" rx="8" fill="\##(c.screen)"/>"##)
        p.append(self.face(face, c))

        return PetArt.document(PetArt.lifted(lift, p) + [extras])
    }

    static func face(_ face: Face, _ c: Colors) -> String {
        let f = c.face
        switch face {
        case .asleep:
            return ##"<path d="M45 52 L53 52 M67 52 L75 52" stroke="\##(f)" stroke-width="3" stroke-linecap="round" opacity="0.55"/>"##
        case let .busy(progress):
            return ##"<circle cx="50" cy="48" r="3" fill="\##(f)"/><circle cx="70" cy="48" r="3" fill="\##(f)"/>"##
                + ##"<rect x="43" y="58" width="34" height="4" rx="2" fill="#2E3742"/>"##
                + ##"<rect x="43" y="58" width="\##(34 * progress)" height="4" rx="2" fill="\##(PetArt.blue)"/>"##
        case .alert:
            return ##"<circle cx="50" cy="48" r="5" fill="none" stroke="\##(f)" stroke-width="2.6"/><circle cx="70" cy="48" r="5" fill="none" stroke="\##(f)" stroke-width="2.6"/>"##
                + ##"<circle cx="60" cy="60" r="2.6" fill="none" stroke="\##(f)" stroke-width="2.2"/>"##
        case .error:
            return ##"<path d="M46 44 L54 52 M54 44 L46 52 M66 44 L74 52 M74 44 L66 52" stroke="#FF8A7F" stroke-width="2.6" stroke-linecap="round"/>"##
                + ##"<path d="M50 60 Q52.5 57.5 55 60 Q57.5 62.5 60 60 Q62.5 57.5 65 60 Q67.5 62.5 70 60" fill="none" stroke="#FF8A7F" stroke-width="2.2" stroke-linecap="round"/>"##
        case .happy:
            return ##"<path d="M45 50 L50 45 L55 50 M65 50 L70 45 L75 50" fill="none" stroke="\##(f)" stroke-width="2.6" stroke-linecap="round" stroke-linejoin="round"/>"##
                + ##"<path d="M52 57 Q60 64 68 57" fill="none" stroke="\##(f)" stroke-width="2.6" stroke-linecap="round"/>"##
        case .off:
            return ##"<path d="M45 50 L53 50 M67 50 L75 50 M56 59 L64 59" stroke="\##(f)" stroke-width="2.6" stroke-linecap="round"/>"##
        }
    }
}
