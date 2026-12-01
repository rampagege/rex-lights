import Foundation
import Testing
@testable import RexLightsCore

private func manifest(_ json: String) throws -> PetManifest {
    try PetManifest.decode(Data(json.utf8))
}

private func tempStore() throws -> PetPackStore {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("rexlights-tests-\(UUID().uuidString)/pets", isDirectory: true)
    let store = PetPackStore(root: root)
    try store.ensureRoot()
    return store
}

private let svg = Data(#"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10"/>"#.utf8)

@Suite("Pet manifest")
struct PetManifestTests {
    @Test func decodesStringAndObjectMoods() throws {
        let m = try manifest(#"""
        {"size": 96, "moods": {
          "sleeping": "sleep.svg",
          "working": {"frames": ["w1.svg", "w2.svg"], "fps": 8, "motion": "none"},
          "happy": {"frames": "happy.gif"}
        }}
        """#)
        #expect(m.resolvedSize == 96)
        #expect(m.moods["sleeping"] == PetMoodSpec(frames: ["sleep.svg"]))
        #expect(m.moods["working"] == PetMoodSpec(frames: ["w1.svg", "w2.svg"], fps: 8, motion: PetMotion.none))
        #expect(m.moods["happy"]?.frames == ["happy.gif"])
        #expect(m.problems().isEmpty)
        #expect(m.referencedFiles == ["sleep.svg", "w1.svg", "w2.svg", "happy.gif"])
    }

    @Test func reportsBadMotionReadably() {
        #expect {
            try manifest(#"{"moods": {"working": {"frames": ["a.svg"], "motion": "spin"}}}"#)
        } throws: { error in
            guard case let .invalidManifest(problems)? = error as? PetPackError else { return false }
            return problems.first?.contains("breathe") == true
        }
    }

    @Test func listsEveryProblem() throws {
        let m = try manifest(#"""
        {"size": 500, "moods": {
          "dancing": "d.svg",
          "working": {"frames": [], "fps": 99},
          "failed": "../../etc/passwd.png",
          "happy": "notes.txt"
        }}
        """#)
        let problems = m.problems()
        #expect(problems.contains { $0.contains("dancing") })
        #expect(problems.contains { $0.contains("size") })
        #expect(problems.contains { $0.contains("working.frames") })
        #expect(problems.contains { $0.contains("working.fps") })
        #expect(problems.contains { $0.contains("../../etc/passwd.png") })
        #expect(problems.contains { $0.contains("notes.txt") })
        #expect(m.resolvedSize == PetManifest.sizeRange.upperBound)
    }

    @Test func emptyMoodsIsAProblem() throws {
        #expect(!(try manifest(#"{"moods": {}}"#).problems().isEmpty))
    }

    @Test func missingMoodsBorrowSleepingButKeepTheirMotion() throws {
        let m = try manifest(#"{"moods": {"sleeping": {"frames": ["z1.svg", "z2.svg"], "fps": 2}, "working": "w.svg"}}"#)
        let needsYou = try #require(m.resolve(.needsYou))
        #expect(needsYou.borrowedFrom == .sleeping)
        #expect(needsYou.frames == ["z1.svg", "z2.svg"])
        #expect(needsYou.fps == 2)
        #expect(needsYou.motion == .hop)

        let working = try #require(m.resolve(.working))
        #expect(!working.isFallback)
        #expect(working.motion == .bob)
        #expect(working.explicitFPS == nil)
        #expect(working.fps == PetManifest.defaultFPS)
    }

    @Test func withoutSleepingBorrowsFirstDefinedMood() throws {
        let m = try manifest(#"{"moods": {"happy": "h.svg", "failed": "f.svg"}}"#)
        #expect(m.resolve(.sleeping)?.frames == ["f.svg"])
        #expect(m.resolve(.sleeping)?.borrowedFrom == .failed)
    }

    @Test func fileAndPackNames() {
        #expect(PetFileName.isValid("cat-1.SVG"))
        #expect(!PetFileName.isValid("../cat.svg"))
        #expect(!PetFileName.isValid("sub/cat.svg"))
        #expect(!PetFileName.isValid(".hidden.png"))
        #expect(!PetFileName.isValid("pet.json"))
        #expect(!PetFileName.isValid("cat.webp"))

        #expect(PetPackName.problem("三花猫") == nil)
        #expect(PetPackName.problem("My Cat 2") == nil)
        #expect(PetPackName.problem("") != nil)
        #expect(PetPackName.problem("..") != nil)
        #expect(PetPackName.problem("a/b") != nil)
        #expect(PetPackName.problem("_Archive") != nil)
        #expect(PetPackName.problem(PetPackName.builtinName) != nil)
        for alias in ["Glowblob", "灯团", "builtin", ""] {
            #expect(PetPackName.isBuiltin(alias), "\(alias)")
        }
        #expect(PetPackName.problem("Glowblob") != nil)
        #expect(PetPackName.problem("灯团") != nil)
        #expect(!PetPackName.isBuiltin("Orange Cat"))
        #expect(PetPackName.problem(" cat") != nil)
    }
}

@Suite("Pet pack store")
struct PetPackStoreTests {
    @Test func savesAndLists() throws {
        let store = try tempStore()
        let m = PetManifest(moods: ["sleeping": PetMoodSpec(frames: ["a.svg"])])
        let result = try store.save(name: "cat", manifest: m, files: ["a.svg": svg, "extra.png": Data([1])])
        #expect(result.archivedTo == nil)
        #expect(result.files == ["a.svg", "extra.png"])
        #expect(result.unusedFiles == ["extra.png"])
        #expect(store.packNames() == ["cat"])
        #expect(try store.manifest("cat") == m)
    }

    @Test func mergesWithExistingFilesAndArchivesOldVersion() throws {
        let store = try tempStore()
        let first = PetManifest(moods: ["sleeping": PetMoodSpec(frames: ["a.svg"])])
        _ = try store.save(name: "cat", manifest: first, files: ["a.svg": svg])

        let second = PetManifest(moods: [
            "sleeping": PetMoodSpec(frames: ["a.svg"]),
            "working": PetMoodSpec(frames: ["b.svg"]),
        ])
        let result = try store.save(name: "cat", manifest: second, files: ["b.svg": svg])
        #expect(result.files == ["a.svg", "b.svg"])
        let archived = try #require(result.archivedTo)
        #expect(FileManager.default.fileExists(atPath: archived.appendingPathComponent("a.svg").path))
        #expect(store.packNames() == ["cat"], "archive folder is not a pack")
    }

    @Test func replaceDropsOldFiles() throws {
        let store = try tempStore()
        _ = try store.save(name: "cat", manifest: PetManifest(moods: ["sleeping": PetMoodSpec(frames: ["a.svg"])]), files: ["a.svg": svg])
        let result = try store.save(
            name: "cat",
            manifest: PetManifest(moods: ["sleeping": PetMoodSpec(frames: ["b.svg"])]),
            files: ["b.svg": svg],
            replace: true
        )
        #expect(result.files == ["b.svg"])
    }

    @Test func missingFileLeavesNoTrace() throws {
        let store = try tempStore()
        let m = PetManifest(moods: ["sleeping": PetMoodSpec(frames: ["a.svg", "gone.svg"])])
        #expect(throws: PetPackError.missingFiles(["gone.svg"])) {
            try store.save(name: "cat", manifest: m, files: ["a.svg": svg])
        }
        #expect(store.packNames().isEmpty)
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: store.root.path)
        #expect(leftovers.isEmpty, "staging folder cleaned up: \(leftovers)")
    }

    @Test func failedCheckKeepsPreviousVersion() throws {
        let store = try tempStore()
        let m = PetManifest(moods: ["sleeping": PetMoodSpec(frames: ["a.svg"])])
        _ = try store.save(name: "cat", manifest: m, files: ["a.svg": svg])
        #expect(throws: PetPackError.self) {
            try store.save(name: "cat", manifest: m, files: ["a.svg": Data("junk".utf8)]) { _ in "不是图片" }
        }
        #expect(FileManager.default.contents(atPath: store.url(for: "cat").appendingPathComponent("a.svg").path) == svg)
    }

    @Test func rejectsUnsafeNames() throws {
        let store = try tempStore()
        let m = PetManifest(moods: ["sleeping": PetMoodSpec(frames: ["a.svg"])])
        #expect(throws: PetPackError.self) { try store.save(name: "../escape", manifest: m, files: ["a.svg": svg]) }
        #expect(throws: PetPackError.self) { try store.save(name: "cat", manifest: m, files: ["a.svg": svg, "../x.svg": svg]) }
        #expect(store.packNames().isEmpty)
    }

    @Test func signatureChangesWhenFilesChange() throws {
        let store = try tempStore()
        let m = PetManifest(moods: ["sleeping": PetMoodSpec(frames: ["a.svg"])])
        _ = try store.save(name: "cat", manifest: m, files: ["a.svg": svg])
        let before = store.signature("cat")
        try Data("<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 20 20\"/>".utf8)
            .write(to: store.url(for: "cat").appendingPathComponent("a.svg"))
        #expect(store.signature("cat") != before)
    }

    @Test func sampleCatIsComplete() throws {
        #expect(SampleCat.manifest.problems().isEmpty)
        let files = SampleCat.files
        #expect(SampleCat.manifest.referencedFiles == Set(files.keys))
        for key in PetMoodKey.allCases {
            #expect(SampleCat.manifest.resolve(key)?.isFallback == false, "\(key) drawn")
        }
        let store = try tempStore()
        // Built-in names are reserved; a copy saves under another name.
        _ = try store.save(name: "My Cat", manifest: SampleCat.manifest, files: files.mapValues { Data($0.utf8) })
        #expect(store.packNames() == ["My Cat"])
    }
}
