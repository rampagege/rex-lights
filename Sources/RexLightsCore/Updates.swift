import CryptoKit
import Foundation

/// Dotted version numbers, as in the app's Info.plist and release tags.
public enum AppVersion {
    /// True when `a` is a later release than `b`. A leading "v" and anything
    /// after a "-" are ignored; missing parts count as 0.
    public static func isNewer(_ a: String, than b: String) -> Bool {
        func parts(_ v: String) -> [Int] {
            let core = v.drop { $0 == "v" }.split(separator: "-", maxSplits: 1).first ?? ""
            return core.split(separator: ".").map { Int($0) ?? 0 }
        }
        let (x, y) = (parts(a), parts(b))
        for i in 0..<max(x.count, y.count) {
            let (p, q) = (i < x.count ? x[i] : 0, i < y.count ? y[i] : 0)
            if p != q { return p > q }
        }
        return false
    }
}

/// Every release zip is signed with an Ed25519 key kept outside the repo
/// (`~/.config/rex-lights-release/update.key`); the app only installs a zip
/// whose signature checks out against the public key it ships with.
public enum UpdateSigning {
    /// A base64 signature of `data`.
    public static func sign(_ data: Data, privateKey: Data) throws -> String {
        let key = try Curve25519.Signing.PrivateKey(rawRepresentation: privateKey)
        return try key.signature(for: data).base64EncodedString()
    }

    public static func verify(_ data: Data, signature: String, publicKey: String) -> Bool {
        guard let keyData = Data(base64Encoded: publicKey),
              let signatureData = Data(base64Encoded: signature.trimmingCharacters(in: .whitespacesAndNewlines)),
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: keyData)
        else { return false }
        return key.isValidSignature(signatureData, for: data)
    }

    /// A new key pair: the private half to keep, the public half (base64) for the app.
    public static func makeKey() -> (privateKey: Data, publicKey: String) {
        let key = Curve25519.Signing.PrivateKey()
        return (key.rawRepresentation, key.publicKey.rawRepresentation.base64EncodedString())
    }
}

/// A GitHub release the updater can install.
public struct UpdateRelease: Equatable, Sendable {
    public let version: String
    public let notes: String
    public let zip: URL
    public let signature: URL

    public init(version: String, notes: String, zip: URL, signature: URL) {
        self.version = version
        self.notes = notes
        self.zip = zip
        self.signature = signature
    }

    public enum ParseError: LocalizedError {
        case missing(String)
        public var errorDescription: String? {
            switch self {
            case let .missing(what): return L("The release has no \(what)", "发布里没有\(what)")
            }
        }
    }

    /// Reads `GET /repos/{owner}/{repo}/releases/latest`.
    public static func parse(_ data: Data) throws -> UpdateRelease {
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = obj["tag_name"] as? String
        else { throw ParseError.missing(L("version", "版本号")) }
        let assets = obj["assets"] as? [[String: Any]] ?? []
        func asset(_ suffix: String) -> URL? {
            assets.first { ($0["name"] as? String)?.hasSuffix(suffix) == true }
                .flatMap { $0["browser_download_url"] as? String }
                .flatMap(URL.init(string:))
        }
        guard let zip = asset(".zip") else { throw ParseError.missing(L("app", "安装包")) }
        guard let signature = asset(".zip.sig") else { throw ParseError.missing(L("signature", "签名")) }
        return UpdateRelease(
            version: String(tag.drop { $0 == "v" }),
            notes: (obj["body"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
            zip: zip,
            signature: signature
        )
    }
}

/// Release notes are written English first, then a "## 中文" section with the
/// same points. The app shows only the part in its language, as plain text.
public enum ReleaseNotes {
    public static let chineseHeading = "## 中文"

    public static func section(_ body: String, chinese: Bool) -> String {
        let lines = body.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        let part: ArraySlice<String>
        if let split = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == chineseHeading }) {
            part = chinese ? lines[(split + 1)...] : lines[..<split]
        } else {
            part = lines[...]
        }
        return plain(part)
    }

    /// Markdown made readable as plain text: headings lose their marks, rules
    /// and links to the full changelog go, bullets become dots.
    static func plain(_ lines: ArraySlice<String>) -> String {
        var out: [String] = []
        for raw in lines {
            var line = raw.trimmingCharacters(in: .whitespaces)
            if line == "---" || line.hasPrefix("**Full changelog") || line.hasPrefix("**完整变更") { continue }
            while line.hasPrefix("#") { line.removeFirst() }
            line = line.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "**", with: "")
            if line.hasPrefix("- ") { line = "• " + line.dropFirst(2) }
            if line.isEmpty, out.last?.isEmpty ?? true { continue }
            out.append(line)
        }
        while out.last?.isEmpty == true { out.removeLast() }
        return out.joined(separator: "\n")
    }
}
