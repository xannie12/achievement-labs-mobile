import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// One Display Catalog product reduced to the IDs the converter shows.
public struct StoreTitleMatch: Equatable, Identifiable {
    public var productID: String
    public var titleID: String
    public var name: String
    public var id: String { productID }
    public init(productID: String, titleID: String, name: String) { self.productID = productID; self.titleID = titleID; self.name = name }
}

/// Store product ID ↔ Xbox Title ID conversion over the public,
/// unauthenticated Display Catalog — the same host StoreArtwork already
/// reads for box art. No Xbox authorization is involved.
public struct StoreConverter {
    private let session: URLSession
    public init(session: URLSession = .shared) { self.session = session }

    private func read(_ url: URL) async throws -> [String: Any] {
        var request = URLRequest(url: url); request.timeoutInterval = 20
        let (bytes, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200, bytes.count <= 8 * 1024 * 1024 else { throw LabsError.message("The Store catalog did not answer. Check the ID and try again.") }
        return try JSONSerialization.jsonObject(with: bytes) as? [String: Any] ?? [:]
    }

    private func matches(_ root: [String: Any]) -> [StoreTitleMatch] {
        (root["Products"] as? [[String: Any]] ?? []).compactMap { product in
            guard let productID = product["ProductId"] as? String else { return nil }
            let alternates = product["AlternateIds"] as? [[String: Any]] ?? []
            guard let title = alternates.first(where: { ($0["IdType"] as? String) == "XboxTitleId" }), let titleID = title["Value"] as? String else { return nil }
            let name = ((product["LocalizedProperties"] as? [[String: Any]])?.first?["ProductTitle"] as? String) ?? ""
            return StoreTitleMatch(productID: productID, titleID: titleID, name: name)
        }
    }

    public func titleID(forProductID productID: String) async throws -> [StoreTitleMatch] {
        let value = productID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.range(of: "^[A-Za-z0-9]{6,32}$", options: .regularExpression) != nil else { throw LabsError.message("Enter a Store product ID (letters and digits, e.g. 9NBLGGH4V0PH).") }
        let root = try await read(URL(string: "https://displaycatalog.mp.microsoft.com/v7.0/products?bigIds=\(value)&market=US&languages=en-US,neutral")!)
        let found = matches(root)
        guard !found.isEmpty else { throw LabsError.message("No Xbox Title ID is published for that product ID.") }
        return found
    }

    public func productIDs(forTitleID titleID: String) async throws -> [StoreTitleMatch] {
        let value = titleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let number = UInt32(value), number > 0 else { throw LabsError.message("Enter a numeric Title ID.") }
        let root = try await read(URL(string: "https://displaycatalog.mp.microsoft.com/v7.0/products/lookup?alternateId=XboxTitleId&value=\(number)&market=US&languages=en-US,neutral")!)
        let found = matches(root)
        guard !found.isEmpty else { throw LabsError.message("No Store product is published for that Title ID.") }
        return found
    }
}
