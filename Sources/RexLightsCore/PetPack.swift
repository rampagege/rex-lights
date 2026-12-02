import Foundation

// MARK: - Manifest

/// The six moods a pet shows, from the most urgent agent.
public enum PetMoodKey: String, CaseIterable, Codable, Sendable {
    case sleeping, working, needsYou, failed, happy, offline

    public var label: String {
        switch self {
        case .sleeping: return L("Idle", "空闲")
        case .working: return L("Working", "工作中")
        case .needsYou: return L("Needs you", "等你")
        case .failed: return L("Failed", "出错")
        case .happy: return L("Just finished", "刚完成")
        case .offline: return L("Offline", "未连接")
        }
    }

    /// The motion used when the manifest doesn't pick one.
    public var defaultMotion: PetMotion {
        switch self {
        case .sleeping, .offline: return .breathe
        case .working: return .bob
        case .needsYou: return .hop
        case .failed: return .shake
        case .happy: return .bounce
        }
    }
}

/// A whole-body movement the app plays on top of a mood's frames.
public enum PetMotion: String, CaseIterable, Codable, Sendable {
    case none, breathe, bob, hop, shake, bounce
}

/// One mood: a single image, or frames played in a loop.
/// In `pet.json` it is either a file name or `{ "frames": [...], "fps": 6, "motion": "hop" }`.
public struct PetMoodSpec: Codable, Equatable, Sendable {
    public var frames: [String]
    public var fps: Double?
    public var motion: PetMotion?

    public init(frames: [String], fps: Double? = nil, motion: PetMotion? = nil) {
        self.frames = frames
        self.fps = fps
        self.motion = motion
    }

    private enum CodingKeys: String, CodingKey { case frames, fps, motion }

    public init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer().decode(String.self) {
            frames = [single]
            fps = nil
            motion = nil
            return
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let one = try? container.decode(String.self, forKey: .frames) {
            frames = [one]
        } else {
            frames = try container.decode([String].self, forKey: .frames)
        }
        fps = try container.decodeIfPresent(Double.self, forKey: .fps)
        motion = try container.decodeIfPresent(PetMotion.self, forKey: .motion)
    }
}

/// `pet.json`. The pack's name is its folder name.
public struct PetManifest: Codable, Equatable, Sendable {
    public var size: Double?
    public var author: String?
    public var description: String?
    public var moods: [String: PetMoodSpec]

    public init(size: Double? = nil, author: String? = nil, description: String? = nil, moods: [String: PetMoodSpec]) {
        self.size = size
        self.author = author
        self.description = description
        self.moods = moods
    }

    public static let sizeRange: ClosedRange<Double> = 32...200
    public static let defaultSize: Double = 80
    public static let fpsRange: ClosedRange<Double> = 0.5...30
    public static let defaultFPS: Double = 6
    public static let maxFrames = 24

    public var resolvedSize: Double {
        min(max(size ?? Self.defaultSize, Self.sizeRange.lowerBound), Self.sizeRange.upperBound)
    }

    public var referencedFiles: Set<String> {
        Set(moods.values.flatMap(\.frames))
    }

    public static func decode(_ data: Data) throws -> PetManifest {
        do {
            return try JSONDecoder().decode(PetManifest.self, from: data)
        } catch let error as DecodingError {
            throw PetPackError.invalidManifest([Self.describe(error)])
        }
    }

    public func encoded() -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(self)) ?? Data()
    }

    /// Everything wrong with the manifest, in words a person (or a model) can act on.
    public func problems() -> [String] {
        var problems: [String] = []
        let known = Set(PetMoodKey.allCases.map(\.rawValue))
        let allowed = PetMoodKey.allCases.map(\.rawValue).joined(separator: ", ")
        if moods.isEmpty {
            problems.append(L("moods needs at least one mood: \(allowed)", "moods 至少要有一个表情，可用：\(allowed)"))
        }
        for key in moods.keys.sorted() where !known.contains(key) {
            problems.append(L("unknown mood \"\(key)\"; use one of: \(allowed)", "未知表情 \"\(key)\"，可用：\(allowed)"))
        }
        if let size, !Self.sizeRange.contains(size) {
            let range = "\(Int(Self.sizeRange.lowerBound))–\(Int(Self.sizeRange.upperBound))"
            problems.append(L("size must be \(range), got \(size)", "size 要在 \(range) 之间，现在是 \(size)"))
        }
        for (key, spec) in moods.sorted(by: { $0.key < $1.key }) {
            if spec.frames.isEmpty {
                problems.append(L("\(key).frames can't be empty", "\(key).frames 不能为空"))
            } else if spec.frames.count > Self.maxFrames {
                problems.append(L(
                    "\(key).frames allows at most \(Self.maxFrames) frames, got \(spec.frames.count)",
                    "\(key).frames 最多 \(Self.maxFrames) 帧，现在 \(spec.frames.count) 帧"
                ))
            }
            if let fps = spec.fps, !Self.fpsRange.contains(fps) {
                let range = "\(Self.fpsRange.lowerBound)–\(Int(Self.fpsRange.upperBound))"
                problems.append(L("\(key).fps must be \(range), got \(fps)", "\(key).fps 要在 \(range) 之间，现在是 \(fps)"))
            }
            for file in spec.frames where !PetFileName.isValid(file) {
                let kinds = PetFileName.allowedExtensions.joined(separator: "/")
                problems.append(L(
                    "\(key): bad file name \"\(file)\" — use a \(kinds) file in the pack's own folder",
                    "\(key) 里的文件名 \"\(file)\" 不合法：只能是同一文件夹里的 \(kinds) 文件"
                ))
            }
        }
        return problems
    }

    /// What to show for a mood. Missing moods borrow `sleeping` (or the first
    /// mood drawn) but keep their own motion, so one image still feels alive.
    public func resolve(_ key: PetMoodKey) -> ResolvedMood? {
        if let spec = moods[key.rawValue] {
            return ResolvedMood(key: key, spec: spec, borrowedFrom: nil)
        }
        let donorKey = moods[PetMoodKey.sleeping.rawValue] != nil
            ? .sleeping
            : PetMoodKey.allCases.first { moods[$0.rawValue] != nil }
        guard let donorKey, let donor = moods[donorKey.rawValue] else { return nil }
        return ResolvedMood(key: key, spec: PetMoodSpec(frames: donor.frames, fps: donor.fps), borrowedFrom: donorKey)
    }

    private static func describe(_ error: DecodingError) -> String {
        func path(_ codingPath: [CodingKey]) -> String {
            let joined = codingPath.map { $0.intValue.map { "[\($0)]" } ?? $0.stringValue }.joined(separator: ".")
            return joined.isEmpty ? "pet.json" : joined
        }
        switch error {
        case let .keyNotFound(key, context):
            return L("\(path(context.codingPath + [key])) is missing", "\(path(context.codingPath + [key])) 缺失")
        case let .typeMismatch(_, context), let .valueNotFound(_, context):
            return L("\(path(context.codingPath)) has the wrong type: \(context.debugDescription)",
                     "\(path(context.codingPath)) 类型不对：\(context.debugDescription)")
        case let .dataCorrupted(context):
            if context.codingPath.last?.stringValue == "motion" {
                let motions = PetMotion.allCases.map(\.rawValue).joined(separator: ", ")
                return L("\(path(context.codingPath)) must be one of: \(motions)", "\(path(context.codingPath)) 只能是 \(motions)")
            }
            return "\(path(context.codingPath))：\(context.debugDescription)"
        @unknown default:
            return L("pet.json can't be parsed", "pet.json 无法解析")
        }
    }
}

public struct ResolvedMood: Equatable, Sendable {
    public let key: PetMoodKey
    public let frames: [String]
    /// The fps written in pet.json, if any; a GIF's own timing applies otherwise.
    public let explicitFPS: Double?
    public let motion: PetMotion
    /// The mood whose frames stand in, when this one isn't drawn.
    public let borrowedFrom: PetMoodKey?

    public var isFallback: Bool { borrowedFrom != nil }
    public var fps: Double { explicitFPS ?? PetManifest.defaultFPS }

    init(key: PetMoodKey, spec: PetMoodSpec, borrowedFrom: PetMoodKey?) {
        self.key = key
        self.frames = spec.frames
        self.explicitFPS = spec.fps
        self.motion = borrowedFrom == nil ? (spec.motion ?? key.defaultMotion) : key.defaultMotion
        self.borrowedFrom = borrowedFrom
    }
}

// MARK: - Names

public enum PetFileName {
    public static let allowedExtensions = ["svg", "png", "gif", "jpg", "jpeg"]

    /// A plain file in the pack's own folder, with an image extension.
    public static func isValid(_ name: String) -> Bool {
        guard !name.isEmpty, name.count <= 80,
              !name.hasPrefix("."),
              !name.contains("/"), !name.contains("\\"), !name.contains(":"),
              name != "pet.json" else { return false }
        let ext = (name as NSString).pathExtension.lowercased()
        return allowedExtensions.contains(ext)
    }
}

public enum PetPackName {
    /// The built-in blob, drawn in code. Selected with an empty pack name.
    public static var builtinName: String { L("Glowblob", "灯团") }
    /// Every name the built-in blob answers to, in any language.
    public static let builtinAliases: Set<String> = ["Glowblob", "灯团", "builtin"]
    /// Glowblob's names, the built-in packs' names, and the archive folder.
    public static var reserved: Set<String> { builtinAliases.union(BuiltinPets.reservedNames).union(["_Archive"]) }

    public static func isBuiltin(_ name: String) -> Bool {
        name.isEmpty || builtinAliases.contains { $0.caseInsensitiveCompare(name) == .orderedSame }
    }

    /// Pack folders live on a case-insensitive disk: "builtin" and
    /// "Builtin" are the same name.
    public static func isReserved(_ name: String) -> Bool {
        reserved.contains { $0.caseInsensitiveCompare(name) == .orderedSame }
    }

    /// Returns why `name` can't be a pack folder name, or nil if it can.
    public static func problem(_ name: String) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return L("the name is empty", "名字不能为空") }
        if trimmed != name { return L("the name starts or ends with a space", "名字首尾不能有空格") }
        if name.count > 40 { return L("the name is longer than 40 characters", "名字最多 40 个字") }
        if name.hasPrefix(".") || name.hasPrefix("_") { return L("the name can't start with . or _", "名字不能以 . 或 _ 开头") }
        if name.contains("/") || name.contains("\\") || name.contains(":") { return L("the name can't contain / \\ :", "名字不能包含 / \\ :") }
        if isReserved(name) { return L("\"\(name)\" is reserved", "\"\(name)\" 是保留名字") }
        return nil
    }
}

// MARK: - Errors

public enum PetPackError: LocalizedError, Equatable {
    case invalidName(String)
    case notFound(String)
    case invalidManifest([String])
    case missingFiles([String])
    case badFiles([String])
    case io(String)

    public var errorDescription: String? {
        switch self {
        case let .invalidName(why): return L("Invalid pet name: \(why)", "宠物名字不合法：\(why)")
        case let .notFound(name): return L("No pet pack named \"\(name)\"", "找不到宠物包 \"\(name)\"")
        case let .invalidManifest(problems):
            return L("pet.json has problems:", "pet.json 有问题：") + "\n- " + problems.joined(separator: "\n- ")
        case let .missingFiles(files):
            return L("pet.json refers to missing files: ", "pet.json 引用了不存在的文件：") + files.joined(separator: ", ")
        case let .badFiles(problems):
            return L("Some images can't be read:", "图片无法读取：") + "\n- " + problems.joined(separator: "\n- ")
        case let .io(message): return L("Couldn't read or write files: \(message)", "读写失败：\(message)")
        }
    }
}

// MARK: - Store

/// Pet packs on disk: one folder per pet under `root`, each holding
/// `pet.json` and its images. Overwritten packs move to `root/_Archive`.
public struct PetPackStore: Sendable {
    public let root: URL
    /// Off for the built-in store, whose folders have reserved names.
    public let checksNames: Bool

    public init(root: URL = PetPackStore.defaultRoot, checksNames: Bool = true) {
        self.root = root
        self.checksNames = checksNames
    }

    private func nameProblem(_ name: String) -> String? {
        checksNames ? PetPackName.problem(name) : nil
    }

    /// `~/Library/Application Support/Rex Lights/pets`, or `$REXLIGHTS_PETS_DIR` (for testing).
    public static var defaultRoot: URL {
        if let override = ProcessInfo.processInfo.environment["REXLIGHTS_PETS_DIR"], !override.isEmpty {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appendingPathComponent("Rex Lights/pets", isDirectory: true)
    }

    public var archiveRoot: URL { root.appendingPathComponent("_Archive", isDirectory: true) }

    public func url(for name: String) -> URL {
        root.appendingPathComponent(name, isDirectory: true)
    }

    public func ensureRoot() throws {
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        } catch {
            throw PetPackError.io(error.localizedDescription)
        }
    }

    /// Writes `README.md` (the format guide) if it's missing or out of date.
    public func writeGuide() {
        let url = root.appendingPathComponent("README.md")
        let data = Data(PetGuide.markdown.utf8)
        if FileManager.default.contents(atPath: url.path) != data {
            try? data.write(to: url)
        }
    }

    /// Folders that hold a `pet.json`, sorted by name.
    public func packNames() -> [String] {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(atPath: root.path) else { return [] }
        return entries
            .filter { !$0.hasPrefix(".") && !$0.hasPrefix("_") }
            .filter { fm.fileExists(atPath: url(for: $0).appendingPathComponent("pet.json").path) }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    public func exists(_ name: String) -> Bool {
        nameProblem(name) == nil
            && FileManager.default.fileExists(atPath: url(for: name).appendingPathComponent("pet.json").path)
    }

    public func manifest(_ name: String) throws -> PetManifest {
        if let why = nameProblem(name) { throw PetPackError.invalidName(why) }
        let file = url(for: name).appendingPathComponent("pet.json")
        guard let data = FileManager.default.contents(atPath: file.path) else { throw PetPackError.notFound(name) }
        return try PetManifest.decode(data)
    }

    /// Image files in a pack, sorted.
    public func fileNames(_ name: String) -> [String] {
        let entries = (try? FileManager.default.contentsOfDirectory(atPath: url(for: name).path)) ?? []
        return entries.filter(PetFileName.isValid).sorted()
    }

    /// Changes whenever any file in the pack changes; cheap to compute.
    public func signature(_ name: String) -> String {
        let folder = url(for: name)
        let entries = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
        return entries.map { entry -> String in
            let attributes = try? FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent(entry).path)
            let modified = (attributes?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            let size = (attributes?[.size] as? NSNumber)?.intValue ?? 0
            return "\(entry):\(size):\(modified)"
        }.joined(separator: "|")
    }

    public struct SaveResult: Equatable, Sendable {
        public let archivedTo: URL?
        public let files: [String]
        public let unusedFiles: [String]
    }

    /// Writes a pack atomically: builds it in a staging folder, checks every
    /// file, then swaps it in. The previous version (if any) is archived.
    ///
    /// - Parameters:
    ///   - files: file name → contents. Merged over the existing pack unless `replace`.
    ///   - check: returns why an image can't be used, or nil if it's fine.
    public func save(
        name: String,
        manifest: PetManifest,
        files: [String: Data],
        replace: Bool = false,
        now: Date = Date(),
        check: (URL) -> String? = { _ in nil }
    ) throws -> SaveResult {
        if let why = PetPackName.problem(name) { throw PetPackError.invalidName(why) }
        let problems = manifest.problems() + files.keys.sorted().filter { !PetFileName.isValid($0) }
            .map { file in
                let kinds = PetFileName.allowedExtensions.joined(separator: "/")
                return L("bad file name \"\(file)\" — use a \(kinds) file name without a path",
                         "文件名 \"\(file)\" 不合法：只能是 \(kinds) 文件，不能带路径")
            }
        if !problems.isEmpty { throw PetPackError.invalidManifest(problems) }
        try ensureRoot()

        let fm = FileManager.default
        let target = url(for: name)
        let staging = root.appendingPathComponent(".staging-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: staging) }

        do {
            try fm.createDirectory(at: staging, withIntermediateDirectories: true)
            if !replace, fm.fileExists(atPath: target.path) {
                for existing in fileNames(name) where files[existing] == nil {
                    try fm.copyItem(at: target.appendingPathComponent(existing), to: staging.appendingPathComponent(existing))
                }
            }
            for (file, data) in files {
                try data.write(to: staging.appendingPathComponent(file))
            }
            try manifest.encoded().write(to: staging.appendingPathComponent("pet.json"))
        } catch {
            throw PetPackError.io(error.localizedDescription)
        }

        let present = Set((try? fm.contentsOfDirectory(atPath: staging.path)) ?? [])
        let referenced = manifest.referencedFiles
        let missing = referenced.subtracting(present).sorted()
        if !missing.isEmpty { throw PetPackError.missingFiles(missing) }
        let bad = referenced.sorted().compactMap { file in
            check(staging.appendingPathComponent(file)).map { "\(file)：\($0)" }
        }
        if !bad.isEmpty { throw PetPackError.badFiles(bad) }

        var archived: URL?
        do {
            if fm.fileExists(atPath: target.path) {
                try fm.createDirectory(at: archiveRoot, withIntermediateDirectories: true)
                let destination = archiveRoot.appendingPathComponent("\(name)-\(Self.stamp(now))", isDirectory: true)
                try fm.moveItem(at: target, to: destination)
                archived = destination
            }
            try fm.moveItem(at: staging, to: target)
        } catch {
            throw PetPackError.io(error.localizedDescription)
        }

        let written = fileNames(name)
        return SaveResult(
            archivedTo: archived,
            files: written,
            unusedFiles: written.filter { !referenced.contains($0) }
        )
    }

    static func stamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss-SSS"
        return formatter.string(from: date)
    }
}
