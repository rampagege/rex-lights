import AppKit
import RexLightsCore

/// `RexLights mcp`: a Model Context Protocol server over stdio (one JSON-RPC
/// message per line) for listing, drawing and switching pets.
///
/// It only touches the pets folder and the app's `petPack` preference, and
/// tells a running Rex Lights to switch through a distributed notification;
/// the app's folder watcher picks up file changes on its own.
@MainActor
final class MCPServer {
    private let store = PetPackStore()
    /// The packs that ship with the app. The app writes them at launch; this
    /// only fills in ones that are missing, so a server left running from an
    /// older build doesn't put back old art after an update.
    private lazy var builtinStore: PetPackStore =
        (try? BuiltinPets.install(overwrite: false)) ?? PetPackStore(root: BuiltinPets.defaultRoot, checksNames: false)
    private static let protocolVersions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]

    func run() {
        // Speak the language picked in the app's Settings.
        if let saved = CFPreferencesCopyAppValue("language" as CFString, PetLibrary.appID as CFString) as? String,
           let choice = LanguageChoice(rawValue: saved) {
            Lang.choice = choice
        }
        try? store.ensureRoot()
        store.writeGuide()
        while let line = readLine(strippingNewline: true) {
            guard !line.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
            guard let data = line.data(using: .utf8),
                  let message = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                send(["jsonrpc": "2.0", "id": NSNull(), "error": ["code": -32700, "message": "Parse error"]])
                continue
            }
            handle(message)
        }
    }

    // MARK: JSON-RPC

    private func handle(_ message: [String: Any]) {
        // Responses to requests we never send, and anything else without a method, are ignored.
        guard let method = message["method"] as? String else { return }
        let id = message["id"]
        let params = message["params"] as? [String: Any] ?? [:]

        let result: [String: Any]
        switch method {
        case "initialize":
            result = initialize(params)
        case "ping":
            result = [:]
        case "tools/list":
            result = ["tools": Self.tools]
        case "tools/call":
            result = callTool(params)
        default:
            if let id { send(["jsonrpc": "2.0", "id": id, "error": ["code": -32601, "message": "Method not found: \(method)"]]) }
            return
        }
        // Notifications (no id) get no reply.
        if let id { send(["jsonrpc": "2.0", "id": id, "result": result]) }
    }

    private func send(_ object: [String: Any]) {
        guard var data = try? JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes]) else { return }
        data.append(0x0A)
        FileHandle.standardOutput.write(data)
    }

    private func initialize(_ params: [String: Any]) -> [String: Any] {
        let requested = params["protocolVersion"] as? String ?? ""
        let version = Self.protocolVersions.contains(requested) ? requested : Self.protocolVersions[1]
        return [
            "protocolVersion": version,
            "capabilities": ["tools": [:] as [String: Any]],
            "serverInfo": ["name": "rex-lights", "title": L("Rex Lights pets", "Rex Lights 宠物"), "version": Self.appVersion],
            "instructions": PetGuide.mcpInstructions,
        ]
    }

    private static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }

    // MARK: Tools

    private static let nameProperty: [String: Any] = [
        "type": "string",
        "description": L(
            "Pet name: the folder name under the pets folder. The built-in one is \"Glowblob\" (also \"灯团\").",
            "宠物名，也就是 pets 文件夹下的子文件夹名。内置的叫「灯团」（也可以写 Glowblob）。"
        ),
    ]

    static let tools: [[String: Any]] = [
        [
            "name": "pet_list",
            "title": L("List pets", "列出宠物"),
            "description": L(
                "Lists every pet pack, which one is in use, and where the pets folder is.",
                "列出所有宠物包、当前用的是哪只，以及宠物文件夹的位置。"
            ),
            "inputSchema": ["type": "object", "properties": [:] as [String: Any]],
            "annotations": ["readOnlyHint": true],
        ],
        [
            "name": "pet_get",
            "title": L("Read a pet pack", "读取宠物包"),
            "description": L(
                "Reads a pet's pet.json and file list. With include_files=true it also returns every SVG source, to build on.",
                "读取一只宠物的 pet.json 和文件列表。include_files=true 时附上所有 SVG 源码，方便在它基础上改。"
            ),
            "inputSchema": [
                "type": "object",
                "properties": [
                    "name": nameProperty,
                    "include_files": ["type": "boolean", "description": L("Include SVG sources (default false)", "附上 SVG 源码，默认 false")],
                ],
                "required": ["name"],
            ],
            "annotations": ["readOnlyHint": true],
        ],
        [
            "name": "pet_save",
            "title": L("Save a pet pack", "保存宠物包"),
            "description": L("""
            Creates or updates a pet. Checked, then written atomically; the previous version moves to _Archive/. By default it switches to the pet and returns a preview of all six moods (each cell half light, half dark).
            manifest is the content of pet.json: {"size": 80, "moods": {"sleeping": {"frames": ["a.svg","b.svg"], "fps": 2}, "needsYou": "alert.svg", ...}}.
            Moods: sleeping / working / needsYou / failed / happy / offline; missing ones borrow sleeping (or the first mood drawn). motion: none / breathe / bob / hop / shake / bounce.
            files maps file name → content: SVG as plain text; .png / .gif / .jpg as base64. Merged with existing files unless replace=true.
            """, """
            新建或更新一只宠物，校验后原子写入，旧版本自动移到 _Archive/。默认保存后立即切换过去，并返回六种表情的预览图（每格左浅右深两种背景）。
            manifest 是 pet.json 的内容：{"size": 80, "moods": {"sleeping": {"frames": ["a.svg","b.svg"], "fps": 2}, "needsYou": "alert.svg", ...}}。
            表情：sleeping / working / needsYou / failed / happy / offline；没写的借用 sleeping（没有 sleeping 就借第一种画了的）。motion 可选 none / breathe / bob / hop / shake / bounce。
            files 是「文件名 → 内容」：.svg 直接给 SVG 文本；.png / .gif / .jpg 给 base64。默认和已有文件合并，replace=true 则只保留这次给的文件。
            """),
            "inputSchema": [
                "type": "object",
                "properties": [
                    "name": nameProperty,
                    "manifest": ["type": "object", "description": L("The content of pet.json", "pet.json 的内容")],
                    "files": [
                        "type": "object",
                        "additionalProperties": ["type": "string"],
                        "description": L(
                            "File name → content. SVG as text, bitmaps as base64. No paths in file names.",
                            "文件名 → 内容。SVG 给文本，位图给 base64。文件名不能带路径。"
                        ),
                    ],
                    "replace": ["type": "boolean", "description": L(
                        "Drop existing files not given this time (default false)", "true 时丢掉这次没给的旧文件，默认 false"
                    )],
                    "use": ["type": "boolean", "description": L("Switch to this pet after saving (default true)", "保存后切换到这只，默认 true")],
                ],
                "required": ["name", "manifest"],
            ],
        ],
        [
            "name": "pet_use",
            "title": L("Switch pet", "切换宠物"),
            "description": L(
                "Switches the desktop pet right away (and shows it if hidden). Use \"Glowblob\" for the built-in one.",
                "切换桌面宠物，立即生效（宠物隐藏时会显示出来）。用「灯团」切回内置的。"
            ),
            "inputSchema": ["type": "object", "properties": ["name": nameProperty], "required": ["name"]],
            "annotations": ["idempotentHint": true],
        ],
        [
            "name": "pet_preview",
            "title": L("Preview pet", "预览宠物"),
            "description": L(
                "Renders all six moods and every frame of a pet into one image. Without name, previews the current pet.",
                "把一只宠物的六种表情和所有帧渲染成一张图返回。不给 name 就预览当前这只。"
            ),
            "inputSchema": ["type": "object", "properties": ["name": nameProperty]],
            "annotations": ["readOnlyHint": true],
        ],
    ]

    private struct ToolError: Error {
        let message: String
    }

    private func callTool(_ params: [String: Any]) -> [String: Any] {
        let name = params["name"] as? String ?? ""
        let arguments = params["arguments"] as? [String: Any] ?? [:]
        do {
            let content: [[String: Any]]
            switch name {
            case "pet_list": content = try list()
            case "pet_get": content = try get(arguments)
            case "pet_save": content = try save(arguments)
            case "pet_use": content = try use(arguments)
            case "pet_preview": content = try preview(arguments)
            default: throw ToolError(message: L("No such tool: \(name)", "没有这个工具：\(name)"))
            }
            return ["content": content]
        } catch let error as ToolError {
            return ["content": [text(error.message)], "isError": true]
        } catch {
            return ["content": [text(error.localizedDescription)], "isError": true]
        }
    }

    private func text(_ string: String) -> [String: Any] {
        ["type": "text", "text": string]
    }

    private func image(_ data: Data) -> [String: Any] {
        ["type": "image", "data": data.base64EncodedString(), "mimeType": "image/png"]
    }

    private func packName(_ arguments: [String: Any]) throws -> String {
        guard let name = arguments["name"] as? String else { throw ToolError(message: L("name is required", "缺少 name")) }
        return name
    }

    private var currentMark: String { L(" ← current", " ← 当前") }

    private func notFound(_ name: String) -> ToolError {
        ToolError(message: L("No pet named \"\(name)\". Use pet_list to see what's there.", "找不到宠物「\(name)」。用 pet_list 看看有哪些。"))
    }

    // MARK: pet_list

    private func list() throws -> [[String: Any]] {
        let current = Self.currentPack
        var lines = [
            L("Pets folder: \(store.root.path) (format guide in its README.md)", "宠物文件夹：\(store.root.path)（格式说明见其中的 README.md）"),
            Self.appIsRunning
                ? L("Rex Lights is running.", "Rex Lights 正在运行。")
                : L("Rex Lights isn't running; switching takes effect on next launch.", "Rex Lights 没在运行，切换会在下次启动时生效。"),
            "",
        ]
        for pet in BuiltinPets.all {
            lines.append("- " + L("\(pet.displayName) (built-in, read-only; pet_get shows its files to start from)",
                                  "\(pet.displayName)（内置，只读；用 pet_get 可以读它的文件当模板）")
                + (PetChoice(current) == .builtin(pet) ? currentMark : ""))
        }
        lines.append("- " + L("\(PetPackName.builtinName) (built-in, drawn in code, not editable)", "\(PetPackName.builtinName)（内置，代码画的，不能编辑）")
            + (PetChoice(current) == .glowblob ? currentMark : ""))
        for name in store.packNames() {
            var line = "- \(name)"
            if let manifest = try? store.manifest(name) {
                let drawn = PetMoodKey.allCases.filter { manifest.moods[$0.rawValue] != nil }.map(\.rawValue)
                let files = store.fileNames(name).count
                line += L(": \(drawn.count) moods (\(drawn.joined(separator: ", "))), \(files) files",
                          "：\(drawn.count) 种表情（\(drawn.joined(separator: ", "))），\(files) 个文件")
                if let description = manifest.description { line += L(". ", "。") + description }
            } else {
                line += L(": pet.json has problems", "：pet.json 有问题")
            }
            if name == current { line += currentMark }
            lines.append(line)
        }
        return [text(lines.joined(separator: "\n"))]
    }

    // MARK: pet_get

    private func get(_ arguments: [String: Any]) throws -> [[String: Any]] {
        let name = try packName(arguments)
        switch PetChoice(name) {
        case .glowblob:
            let cat = BuiltinPets.orangeCat.displayName
            throw ToolError(message: L(
                "\(PetPackName.builtinName) is drawn in code and has no files. Read \"\(cat)\" as a reference instead.",
                "「\(PetPackName.builtinName)」是代码画的，没有文件。可以读「\(cat)」当参考。"
            ))
        case let .builtin(pet):
            let note = L(
                "\(pet.displayName) is built in and read-only. To change it, save a copy under another name with pet_save.\n\n",
                "「\(pet.displayName)」是内置的，只读。要改的话用 pet_save 另存一个名字。\n\n"
            )
            return describe(store: builtinStore, folder: pet.id, note: note, arguments)
        case let .pack(folder):
            guard store.exists(folder) else { throw notFound(name) }
            return describe(store: store, folder: folder, note: "", arguments)
        }
    }

    private func describe(store: PetPackStore, folder name: String, note: String, _ arguments: [String: Any]) -> [[String: Any]] {
        let folder = store.url(for: name)
        let json = String(decoding: FileManager.default.contents(atPath: folder.appendingPathComponent("pet.json").path) ?? Data(), as: UTF8.self)
        let files = store.fileNames(name)
        var out = note + L("Folder: ", "文件夹：") + folder.path + "\n\npet.json" + L(":", "：") + "\n```json\n\(json)\n```\n\n" + L("Files:", "文件：") + "\n"
        for file in files {
            let size = (try? FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent(file).path)[.size] as? NSNumber)?.intValue ?? 0
            out += L("- \(file) (\(size) bytes)\n", "- \(file)（\(size) 字节）\n")
        }
        if arguments["include_files"] as? Bool == true {
            var budget = 400_000
            for file in files where file.lowercased().hasSuffix(".svg") {
                guard let data = FileManager.default.contents(atPath: folder.appendingPathComponent(file).path) else { continue }
                guard data.count <= budget else {
                    out += L("\n(The remaining SVGs are too large; left out.)\n", "\n（其余 SVG 太大，省略）\n")
                    break
                }
                budget -= data.count
                out += "\n\(file)：\n```svg\n\(String(decoding: data, as: UTF8.self))\n```\n"
            }
        }
        return [text(out)]
    }

    // MARK: pet_save

    private func save(_ arguments: [String: Any]) throws -> [[String: Any]] {
        let name = try packName(arguments)
        if let why = PetPackName.problem(name) { throw ToolError(message: L("Bad name: \(why)", "名字不行：\(why)")) }

        // Accept the manifest as an object, or as a JSON string.
        let manifestData: Data
        if let object = arguments["manifest"] as? [String: Any] {
            manifestData = try JSONSerialization.data(withJSONObject: object)
        } else if let string = arguments["manifest"] as? String {
            manifestData = Data(string.utf8)
        } else {
            throw ToolError(message: L("manifest (the content of pet.json) is required", "缺少 manifest（pet.json 的内容）"))
        }
        let manifest = try PetManifest.decode(manifestData)

        var files: [String: Data] = [:]
        for (file, value) in arguments["files"] as? [String: Any] ?? [:] {
            guard let string = value as? String else { throw ToolError(message: L("the content of \(file) must be a string", "\(file) 的内容要是字符串")) }
            if file.lowercased().hasSuffix(".svg") {
                files[file] = Data(string.utf8)
            } else {
                let base64 = string.range(of: "base64,").map { String(string[$0.upperBound...]) } ?? string
                guard let data = Data(base64Encoded: base64, options: .ignoreUnknownCharacters) else {
                    throw ToolError(message: L("\(file) isn't valid base64", "\(file) 不是合法的 base64"))
                }
                files[file] = data
            }
        }

        let result = try store.save(
            name: name,
            manifest: manifest,
            files: files,
            replace: arguments["replace"] as? Bool ?? false,
            check: PetImages.problem(at:)
        )

        let saved = result.files.joined(separator: ", ")
        var lines = [L("Saved \"\(name)\": \(saved)", "已保存「\(name)」：\(saved)")]
        if let archived = result.archivedTo {
            lines.append(L("The previous version moved to \(archived.path)", "旧版本移到了 \(archived.path)"))
        }
        if !result.unusedFiles.isEmpty {
            let unused = result.unusedFiles.joined(separator: ", ")
            lines.append(L("Files pet.json doesn't use: \(unused)", "没被 pet.json 用到的文件：\(unused)"))
        }
        let missing = PetMoodKey.allCases.filter { manifest.moods[$0.rawValue] == nil }
        if !missing.isEmpty {
            let names = missing.map(\.rawValue).joined(separator: ", ")
            lines.append(L("Moods not drawn (they borrow another mood's frames): \(names)", "没画的表情（会借用别的表情的图）：\(names)"))
        }
        if arguments["use"] as? Bool ?? true { lines.append(switchTo(name)) }

        var content = [text(lines.joined(separator: "\n"))]
        let skin = try PetImages.loadSkin(name, store: store)
        if let png = PetPreview.png(skin) { content.append(image(png)) }
        return content
    }

    // MARK: pet_use

    private func use(_ arguments: [String: Any]) throws -> [[String: Any]] {
        let name = try packName(arguments)
        switch PetChoice(name) {
        case .glowblob:
            return [text(switchTo(""))]
        case let .builtin(pet):
            _ = try PetImages.loadSkin(pet.id, store: builtinStore)
            return [text(switchTo(pet.id))]
        case let .pack(folder):
            guard store.exists(folder) else { throw notFound(name) }
            _ = try PetImages.loadSkin(folder, store: store)
            return [text(switchTo(folder))]
        }
    }

    // MARK: pet_preview

    private func preview(_ arguments: [String: Any]) throws -> [[String: Any]] {
        let name = arguments["name"] as? String ?? Self.currentPack
        let skin: PetSkin
        switch PetChoice(name) {
        case .glowblob:
            throw ToolError(message: L("\(PetPackName.builtinName) is drawn in code; there's nothing to preview.",
                                       "「\(PetPackName.builtinName)」是代码画的，没有预览。"))
        case let .builtin(pet):
            skin = try PetImages.loadSkin(pet.id, store: builtinStore)
        case let .pack(folder):
            guard store.exists(folder) else { throw notFound(name) }
            skin = try PetImages.loadSkin(folder, store: store)
        }
        guard let png = PetPreview.png(skin) else { throw ToolError(message: L("Rendering the preview failed", "预览渲染失败")) }
        return [text(L("All six moods of \"\(name)\" (each cell half light, half dark):", "「\(name)」的六种表情（每格左浅右深两种背景）：")), image(png)]
    }

    // MARK: Switching

    private static var currentPack: String {
        CFPreferencesCopyAppValue("petPack" as CFString, PetLibrary.appID as CFString) as? String ?? BuiltinPets.defaultPet.id
    }

    private static var appIsRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: PetLibrary.appID).isEmpty
    }

    /// Saves the choice for the next launch and tells a running app now.
    private func switchTo(_ name: String) -> String {
        CFPreferencesSetAppValue("petPack" as CFString, name as CFString, PetLibrary.appID as CFString)
        CFPreferencesAppSynchronize(PetLibrary.appID as CFString)
        DistributedNotificationCenter.default().postNotificationName(
            PetLibrary.petChanged, object: name, userInfo: nil, deliverImmediately: true
        )
        let shown: String
        switch PetChoice(name) {
        case .glowblob: shown = PetPackName.builtinName
        case let .builtin(pet): shown = pet.displayName
        case let .pack(folder): shown = folder
        }
        return Self.appIsRunning
            ? L("Switched to \"\(shown)\".", "已切换到「\(shown)」。")
            : L("Picked \"\(shown)\"; Rex Lights isn't running, so it applies on next launch.", "已选「\(shown)」，Rex Lights 没在运行，下次启动生效。")
    }
}
