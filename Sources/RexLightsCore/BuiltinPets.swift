import Foundation

/// A pet that ships with the app. Its files are written to a folder of their
/// own, beside the pets folder, so it loads like any pack and always matches
/// what the app ships.
public struct BuiltinPet: Sendable, Equatable {
    /// Its folder in the built-in store, and what Settings saves.
    public let id: String
    public let englishName: String
    public let chineseName: String
    public let manifest: PetManifest
    /// File name → contents: SVG text or PNG bytes.
    public let files: [String: Data]

    public init(id: String, englishName: String, chineseName: String, manifest: PetManifest, files: [String: Data]) {
        self.id = id
        self.englishName = englishName
        self.chineseName = chineseName
        self.manifest = manifest
        self.files = files
    }

    /// A pet drawn as SVG: file name → SVG text.
    public init(id: String, englishName: String, chineseName: String, manifest: PetManifest, svgs: [String: String]) {
        self.init(id: id, englishName: englishName, chineseName: chineseName, manifest: manifest,
                  files: svgs.mapValues { Data($0.utf8) })
    }

    public var displayName: String { L(englishName, chineseName) }

    /// Every name it answers to: its id and its name in each language.
    public var names: Set<String> { [id, englishName, chineseName] }
}

public enum BuiltinPets {
    /// In the order they're offered. Besides these, Glowblob is built in
    /// too: drawn in code, picked with "".
    public static var all: [BuiltinPet] { [rexy, orangeCat, Glimmer.pet, Inko.pet, Beep.pet] }

    /// What a new install shows.
    public static var defaultPet: BuiltinPet { rexy }

    public static var rexy: BuiltinPet { Rexy.pet }

    public static var orangeCat: BuiltinPet {
        BuiltinPet(
            id: "orange-cat", englishName: "Orange Cat", chineseName: "橘猫",
            manifest: SampleCat.manifest, svgs: SampleCat.files
        )
    }

    public static func find(_ name: String) -> BuiltinPet? {
        all.first { $0.names.contains { $0.caseInsensitiveCompare(name) == .orderedSame } }
    }

    /// Names a pack in the pets folder can't take.
    public static var reservedNames: Set<String> {
        all.reduce(into: Set<String>()) { $0.formUnion($1.names) }
    }

    /// `~/Library/Application Support/Rex Lights/built-in pets`, beside the pets folder.
    public static var defaultRoot: URL {
        PetPackStore.defaultRoot.deletingLastPathComponent().appendingPathComponent("built-in pets", isDirectory: true)
    }

    /// Writes every built-in pack to `root` as shipped: missing or changed
    /// files are written, anything else in its folder is removed.
    ///
    /// With `overwrite` false, only packs that aren't there yet are written.
    /// The app installs at launch and owns these folders; the MCP server
    /// passes false, because one started by an older build can keep running
    /// after an update and must not put back an older look.
    @discardableResult
    public static func install(at root: URL = defaultRoot, overwrite: Bool = true) throws -> PetPackStore {
        let store = PetPackStore(root: root, checksNames: false)
        let fm = FileManager.default
        do {
            for pet in all {
                let folder = store.url(for: pet.id)
                if !overwrite, fm.fileExists(atPath: folder.appendingPathComponent("pet.json").path) { continue }
                var wanted = pet.files
                wanted["pet.json"] = pet.manifest.encoded()
                try fm.createDirectory(at: folder, withIntermediateDirectories: true)
                let present = Set((try? fm.contentsOfDirectory(atPath: folder.path)) ?? [])
                for extra in present.subtracting(wanted.keys) {
                    try fm.removeItem(at: folder.appendingPathComponent(extra))
                }
                for (file, data) in wanted where fm.contents(atPath: folder.appendingPathComponent(file).path) != data {
                    try data.write(to: folder.appendingPathComponent(file), options: .atomic)
                }
            }
        } catch {
            throw PetPackError.io(error.localizedDescription)
        }
        return store
    }

    /// Older versions copied the orange cat into the pets folder. Now that
    /// it's built in, a copy nobody changed is archived, and one that was
    /// changed is renamed so it keeps its edits without taking a built-in name.
    ///
    /// - Returns: old folder name → what to select instead (the built-in's id,
    ///   or the renamed folder).
    public static func retireCopies(in store: PetPackStore, now: Date = Date()) -> [String: String] {
        let fm = FileManager.default
        var moved: [String: String] = [:]
        for pet in all {
            for name in pet.names.sorted() {
                let folder = store.url(for: name)
                guard fm.fileExists(atPath: folder.appendingPathComponent("pet.json").path) else { continue }
                if isUnchangedCopy(folder, of: pet) {
                    let destination = store.archiveRoot.appendingPathComponent("\(name)-\(PetPackStore.stamp(now))", isDirectory: true)
                    guard (try? fm.createDirectory(at: store.archiveRoot, withIntermediateDirectories: true)) != nil,
                          (try? fm.moveItem(at: folder, to: destination)) != nil
                    else { continue }
                    moved[name] = pet.id
                } else {
                    let base = L("\(name) (mine)", "\(name)（我的）")
                    var newName = base
                    var number = 2
                    while fm.fileExists(atPath: store.url(for: newName).path) {
                        newName = "\(base) \(number)"
                        number += 1
                    }
                    guard (try? fm.moveItem(at: folder, to: store.url(for: newName))) != nil else { continue }
                    moved[name] = newName
                }
            }
        }
        return moved
    }

    /// Same moods, size and files as the built-in; the description may be
    /// in another language.
    static func isUnchangedCopy(_ folder: URL, of pet: BuiltinPet) -> Bool {
        let fm = FileManager.default
        guard let data = fm.contents(atPath: folder.appendingPathComponent("pet.json").path),
              let manifest = try? PetManifest.decode(data),
              manifest.moods == pet.manifest.moods, manifest.size == pet.manifest.size
        else { return false }
        let present = Set((try? fm.contentsOfDirectory(atPath: folder.path)) ?? [])
            .subtracting(["pet.json", ".DS_Store"])
        guard present == Set(pet.files.keys) else { return false }
        return pet.files.allSatisfy { file, data in
            fm.contents(atPath: folder.appendingPathComponent(file).path) == data
        }
    }
}

/// What a saved pet name stands for.
public enum PetChoice: Equatable, Sendable {
    /// The blob drawn in code.
    case glowblob
    case builtin(BuiltinPet)
    /// A folder in the pets folder.
    case pack(String)

    public init(_ name: String) {
        if PetPackName.isBuiltin(name) {
            self = .glowblob
        } else if let pet = BuiltinPets.find(name) {
            self = .builtin(pet)
        } else {
            self = .pack(name)
        }
    }
}
