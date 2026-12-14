import Foundation
import ImageIO
import Testing
@testable import RexLightsCore

@Suite("Built-in pets")
struct BuiltinPetTests {
    private func tempDir() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("rexlights-builtin-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func namesResolveToTheirPet() {
        #expect(PetChoice("") == .glowblob)
        #expect(PetChoice("灯团") == .glowblob)
        #expect(PetChoice("orange-cat") == .builtin(BuiltinPets.orangeCat))
        #expect(PetChoice("橘猫") == .builtin(BuiltinPets.orangeCat))
        #expect(PetChoice("Orange Cat") == .builtin(BuiltinPets.orangeCat))
        #expect(PetChoice("Mochi") == .pack("Mochi"))
    }

    @Test func builtInNamesAreReservedForPacks() {
        #expect(PetPackName.problem("橘猫") != nil)
        #expect(PetPackName.problem("Orange Cat") != nil)
        #expect(PetPackName.problem("orange-cat") != nil)
        #expect(PetPackName.problem("橘猫（我的）") == nil)
    }

    /// Pack folders sit on a case-insensitive disk.
    @Test func reservedNamesIgnoreCase() {
        #expect(PetPackName.problem("Builtin") != nil)
        #expect(PetPackName.problem("BUILTIN") != nil)
        #expect(PetPackName.problem("orange cat") != nil)
        #expect(PetPackName.problem("_archive") != nil)
        #expect(BuiltinPets.find("orange cat") == BuiltinPets.orangeCat)
        #expect(PetPackName.isBuiltin("GlowBlob"))
    }

    @Test func installWritesLoadablePacksAndIsStable() throws {
        let root = tempDir()
        let store = try BuiltinPets.install(at: root)
        for pet in BuiltinPets.all {
            #expect(try store.manifest(pet.id) == pet.manifest)
            #expect(Set(store.fileNames(pet.id)) == Set(pet.files.keys))
        }
        // A stray file goes, an edited one is put back, untouched ones stay as they are.
        let folder = store.url(for: BuiltinPets.orangeCat.id)
        try Data("x".utf8).write(to: folder.appendingPathComponent("stray.svg"))
        try Data("edited".utf8).write(to: folder.appendingPathComponent("failed.svg"))
        _ = try BuiltinPets.install(at: root)
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("stray.svg").path))
        #expect(FileManager.default.contents(atPath: folder.appendingPathComponent("failed.svg").path)
            == BuiltinPets.orangeCat.files["failed.svg"])
    }

    @Test func installWithoutOverwriteOnlyFillsInMissingPacks() throws {
        let root = tempDir()
        let store = try BuiltinPets.install(at: root)
        // What a newer build wrote stays; a pack that isn't there yet is written.
        let folder = store.url(for: BuiltinPets.orangeCat.id)
        try Data("newer".utf8).write(to: folder.appendingPathComponent("failed.svg"))
        try FileManager.default.removeItem(at: store.url(for: BuiltinPets.rexy.id))
        _ = try BuiltinPets.install(at: root, overwrite: false)
        #expect(FileManager.default.contents(atPath: folder.appendingPathComponent("failed.svg").path) == Data("newer".utf8))
        #expect(Set(store.fileNames(BuiltinPets.rexy.id)) == Set(BuiltinPets.rexy.files.keys))
    }

    @Test func untouchedCopyInPetsFolderIsArchived() throws {
        let store = PetPackStore(root: tempDir())
        let cat = BuiltinPets.orangeCat
        let folder = store.url(for: "橘猫")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Installed in another language: only the description differs.
        var manifest = cat.manifest
        manifest.description = "something else"
        try manifest.encoded().write(to: folder.appendingPathComponent("pet.json"))
        for (file, data) in cat.files { try data.write(to: folder.appendingPathComponent(file)) }

        let moved = BuiltinPets.retireCopies(in: store)
        #expect(moved == ["橘猫": cat.id])
        #expect(!FileManager.default.fileExists(atPath: folder.path))
        let archived = (try? FileManager.default.contentsOfDirectory(atPath: store.archiveRoot.path)) ?? []
        #expect(archived.contains { $0.hasPrefix("橘猫-") })
    }

    @Test func editedCopyInPetsFolderIsRenamedAndKept() throws {
        let store = PetPackStore(root: tempDir())
        let cat = BuiltinPets.orangeCat
        let folder = store.url(for: "Orange Cat")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try cat.manifest.encoded().write(to: folder.appendingPathComponent("pet.json"))
        for (file, data) in cat.files { try data.write(to: folder.appendingPathComponent(file)) }
        try Data("<svg xmlns=\"http://www.w3.org/2000/svg\"/>".utf8).write(to: folder.appendingPathComponent("happy-1.svg"))

        let moved = BuiltinPets.retireCopies(in: store)
        let newName = try #require(moved["Orange Cat"])
        #expect(newName != cat.id)
        #expect(store.exists(newName))
        #expect(!FileManager.default.fileExists(atPath: folder.path))
        #expect(BuiltinPets.retireCopies(in: store).isEmpty)   // nothing left to do
    }
}

@Suite("Built-in pet art")
struct BuiltinPetArtTests {
    final class XMLCheck: NSObject, XMLParserDelegate {
        var root: String?
        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
            if root == nil { root = name }
        }
    }

    @Test func everyBuiltInIsCompleteAndWellFormed() {
        for pet in BuiltinPets.all {
            #expect(pet.manifest.problems().isEmpty, "\(pet.id)")
            #expect(pet.manifest.referencedFiles == Set(pet.files.keys), "\(pet.id)")
            for key in PetMoodKey.allCases {
                #expect(pet.manifest.resolve(key)?.isFallback == false, "\(pet.id) draws \(key)")
            }
            for (file, data) in pet.files {
                if file.hasSuffix(".png") {
                    // Sharp at the pet's size on a Retina screen, and square.
                    let image = CGImageSourceCreateWithData(data as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
                    #expect(image != nil, "\(pet.id)/\(file) is a PNG")
                    #expect(image.map { $0.width == $0.height && Double($0.width) >= (pet.manifest.size ?? 80) * 2 } == true, "\(pet.id)/\(file) size")
                    continue
                }
                #expect(file.hasSuffix(".svg"), "\(pet.id)/\(file)")
                let svg = String(decoding: data, as: UTF8.self)
                let check = XMLCheck()
                let parser = XMLParser(data: data)
                parser.delegate = check
                #expect(parser.parse(), "\(pet.id)/\(file) is well-formed: \(parser.parserError.map { "\($0)" } ?? "")")
                #expect(check.root == "svg", "\(pet.id)/\(file)")
                // macOS draws SVG text poorly; the pets use paths for letters.
                #expect(!svg.contains("<text"), "\(pet.id)/\(file) has no <text>")
            }
        }
    }

    @Test func embeddedRexyMatchesArtFolder() throws {
        // scripts/embed-pet-art.sh writes RexyArt.swift from art/rexy; this catches a forgotten run.
        let art = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("art/rexy", isDirectory: true)
        let names = try FileManager.default.contentsOfDirectory(atPath: art.path).filter { $0.hasSuffix(".png") }
        #expect(Set(names) == Set(BuiltinPets.rexy.files.keys))
        for name in names {
            #expect(FileManager.default.contents(atPath: art.appendingPathComponent(name).path) == BuiltinPets.rexy.files[name], "\(name)")
        }
    }

    @Test func namesDoNotCollide() {
        let pets = BuiltinPets.all
        #expect(Set(pets.map(\.id)).count == pets.count)
        let names = pets.flatMap { Array($0.names) }
        #expect(Set(names).count == names.count)
        #expect(BuiltinPets.reservedNames.isDisjoint(with: PetPackName.builtinAliases))
    }

    @Test func rexyIsTheDefaultAndListedFirst() {
        #expect(BuiltinPets.defaultPet == BuiltinPets.rexy)
        #expect(BuiltinPets.all.first == BuiltinPets.rexy)
        #expect(Set(BuiltinPets.all.map(\.id)) == ["rexy", "orange-cat", "glimmer", "inko", "beep"])
    }
}
