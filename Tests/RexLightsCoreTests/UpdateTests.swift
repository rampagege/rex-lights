import CryptoKit
import Foundation
import Testing
@testable import RexLightsCore

@Suite("Updates")
struct UpdateTests {
    @Test func comparesVersions() {
        #expect(AppVersion.isNewer("0.2.0", than: "0.1.0"))
        #expect(AppVersion.isNewer("v0.10.0", than: "0.9.9"))
        #expect(AppVersion.isNewer("1.0", than: "0.9.9"))
        #expect(!AppVersion.isNewer("0.2.0", than: "0.2.0"))
        #expect(!AppVersion.isNewer("0.2", than: "0.2.0"))
        #expect(!AppVersion.isNewer("0.1.9", than: "0.2.0"))
        #expect(!AppVersion.isNewer("0.3.0-beta", than: "0.3.0"))
    }

    @Test func signedUpdatesVerifyAndTamperedOnesDont() throws {
        let key = Curve25519.Signing.PrivateKey()
        let publicKey = key.publicKey.rawRepresentation.base64EncodedString()
        let zip = Data("the app".utf8)
        let signature = try UpdateSigning.sign(zip, privateKey: key.rawRepresentation)
        #expect(UpdateSigning.verify(zip, signature: signature, publicKey: publicKey))
        #expect(!UpdateSigning.verify(Data("another app".utf8), signature: signature, publicKey: publicKey))
        #expect(!UpdateSigning.verify(zip, signature: "not base64", publicKey: publicKey))
        let other = Curve25519.Signing.PrivateKey().publicKey.rawRepresentation.base64EncodedString()
        #expect(!UpdateSigning.verify(zip, signature: signature, publicKey: other))
    }

    @Test func readsTheLatestRelease() throws {
        let json = #"""
        {"tag_name":"v0.2.0","body":"  Notes  ","assets":[
          {"name":"RexLights-0.2.0.zip.sig","browser_download_url":"https://example.com/a.zip.sig"},
          {"name":"RexLights-0.2.0.zip","browser_download_url":"https://example.com/a.zip"}]}
        """#
        let release = try UpdateRelease.parse(Data(json.utf8))
        #expect(release == UpdateRelease(
            version: "0.2.0", notes: "Notes",
            zip: URL(string: "https://example.com/a.zip")!, signature: URL(string: "https://example.com/a.zip.sig")!
        ))
        #expect(throws: (any Error).self) { try UpdateRelease.parse(Data(#"{"tag_name":"v1","assets":[]}"#.utf8)) }
    }
}
