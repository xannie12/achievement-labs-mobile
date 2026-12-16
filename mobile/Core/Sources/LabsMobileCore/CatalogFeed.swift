import Foundation
import CryptoKit

/// One title in the signed mobile catalog index. `reason` is set when mobile cannot unlock the title;
/// otherwise `path`, `sha256` and `size` identify its recipe file.
public struct CatalogEntry: Codable, Equatable {
    public let name: String?
    public let classification: String
    public let count: Int
    public let reason: String?
    public let revision: Int?
    public let path: String?
    public let sha256: String?
    public let size: Int?
    public let underConstruction: Bool?
}
public struct CatalogIndex: Codable {
    public let schema: Int
    public let revision: Int
    public let generatedUtc: String?
    public let titles: [String: CatalogEntry]
}
struct CatalogTitleFile: Codable { let titleId: String; let template: String; let recipes: MobileRecipes }

/// Signed per-title event catalog (xannie12/mobile-catalog, mobile/v2). The app ships no event
/// data: it verifies index.json against the catalog key, then downloads one title's recipes when that title is opened.
public enum CatalogFeed {
    public static let root = "/mobile-catalog/mobile/v2/"
    public static let base = "https://xannie12.github.io" + root
    public static let index = URL(string: base + "index.json")!
    public static let signature = URL(string: base + "index.json.sig")!
    /// keys/catalog-signing-public.pem in the Gamerscore Labs catalog repository (ECDSA P-256, SubjectPublicKeyInfo).
    public static let releaseKey = "MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEpR/G8qR7tTcwvLTSvBIwYC4GFv2sTnvdwN2EfWq3clqh6VX5Fr1omRn1+AQZnXPSiLVDrExDnUPG6N7673tTwg=="
    /// Replaced only by unit tests, which sign with an ephemeral key.
    static var publicKey = releaseKey
    public static let indexLimit = 8*1024*1024, signatureLimit = 1024, titleLimit = 4*1024*1024, maxTitles = 20000
    static let titlePath = #"^titles/[0-9]{1,10}\.[0-9a-f]{12}\.json$"#

    public static func allowed(_ url: URL) -> Bool {
        guard url.scheme == "https", url.host == "xannie12.github.io", url.user == nil, url.query == nil else { return false }
        if url.path.hasPrefix(root) {
            let rest = String(url.path.dropFirst(root.count))
            return rest == "index.json" || rest == "index.json.sig" || rest.range(of:titlePath,options:.regularExpression) != nil
        }
        // The signed v1 stats catalog (StatsCatalog) shares the host and key.
        if url.path.hasPrefix(StatsCatalog.root) {
            let rest = String(url.path.dropFirst(StatsCatalog.root.count))
            return rest == "manifest.json" || rest == "manifest.json.sig" || rest.range(of:titlePath,options:.regularExpression) != nil
        }
        return false
    }
    /// The catalog signs with IEEE P1363 (32-byte r || 32-byte s), base64 with a trailing newline (tools/sign.py).
    public static func verify(_ data: Data, signature: Data) -> Bool {
        guard let text = String(data:signature,encoding:.ascii)?.trimmingCharacters(in:.whitespacesAndNewlines),
              let raw = Data(base64Encoded:text), raw.count == 64, let keyData = Data(base64Encoded:publicKey),
              let key = try? P256.Signing.PublicKey(derRepresentation:keyData),
              let value = try? P256.Signing.ECDSASignature(rawRepresentation:raw) else { return false }
        return key.isValidSignature(value,for:data)
    }
    /// Returns the verified index. `minimumRevision` rejects a rollback to an older signed catalog.
    public static func index(_ data: Data, signature: Data, minimumRevision: Int) throws -> CatalogIndex {
        guard data.count <= indexLimit, signature.count <= signatureLimit else { throw LabsError.message("Event catalog exceeds its size limit.") }
        guard verify(data,signature:signature) else { throw LabsError.message("Event catalog signature is invalid. Existing event data retained.") }
        let index = try JSONDecoder().decode(CatalogIndex.self,from:data)
        guard index.schema == 1 else { throw LabsError.message("Unsupported event catalog. Update the app.") }
        guard index.revision >= minimumRevision else { throw LabsError.message("Event catalog is older than the installed one. Existing event data retained.") }
        guard index.titles.count <= maxTitles else { throw LabsError.message("Event catalog limit exceeded.") }
        for (id, entry) in index.titles {
            let invalid = LabsError.message("Invalid event catalog title.")
            guard JSON.numeric(id), id.count <= 10 else { throw invalid }
            if let reason = entry.reason { guard !reason.isEmpty else { throw invalid }; continue }
            guard let path = entry.path, let sha = entry.sha256, let size = entry.size,
                  sha.range(of:#"^[0-9a-f]{64}$"#,options:.regularExpression) != nil,
                  path.range(of:titlePath,options:.regularExpression) != nil, path == "titles/\(id).\(sha.prefix(12)).json",
                  (1...titleLimit).contains(size), entry.count >= 1 else { throw invalid }
        }
        return index
    }
    /// Checks a downloaded (or cached) title file against its signed index entry, then renders every recipe once.
    public static func title(_ id: String, entry: CatalogEntry, data: Data) throws -> SyncedTitle {
        let digest = SHA256.hash(data:data).map { String(format:"%02x",$0) }.joined()
        guard data.count == entry.size, digest == entry.sha256 else { throw LabsError.message("Event data does not match the signed catalog.") }
        let file = try JSONDecoder().decode(CatalogTitleFile.self,from:data)
        guard file.titleId == id else { throw LabsError.message("Event data is for a different title.") }
        guard file.template.utf8.count <= 1024*1024, !file.recipes.recipes.isEmpty, file.recipes.recipes.count <= 10000 else { throw LabsError.message("Event data limit exceeded.") }
        for (achievement, requests) in file.recipes.recipes {
            guard JSON.numeric(achievement), achievement.count <= 10 else { throw LabsError.message("Invalid achievement ID in event data.") }
            _ = try Catalogue.build(template:file.template,requests:requests,loop:file.recipes.loops?[achievement] ?? 1,title:id,xuid:"0")
        }
        return SyncedTitle(template:file.template,recipes:file.recipes)
    }
}
