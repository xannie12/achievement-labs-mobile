import Foundation

/// One title from a profile's title history, with every identifier the
/// detail decoration returns for it.
public struct TitleListEntry: Equatable, Identifiable {
    public var titleID: String
    public var name: String
    public var productID: String
    public var serviceConfigID: String
    public var id: String { titleID }
    public init(titleID: String, name: String, productID: String, serviceConfigID: String) {
        self.titleID = titleID; self.name = name; self.productID = productID; self.serviceConfigID = serviceConfigID
    }
}

/// Extracts the full Title ID list from any visible profile's title
/// history (titlehub detail decoration). Private profiles fail on the
/// server side; the caller surfaces that honestly rather than treating
/// it as an empty library.
public struct TitleListExtractor {
    private let service: XboxService
    public init(service: XboxService = XboxService()) { self.service = service }

    public func titles(xuid: String, account: Account) async throws -> [TitleListEntry] {
        let value = xuid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard JSON.numeric(value) else { throw LabsError.message("Enter a numeric XUID.") }
        let data = try await service.toolRequest("https://titlehub.xboxlive.com/users/xuid(\(value))/titles/titlehistory/decoration/detail", account: account)
        let root = try JSON.object(data)
        guard let titles = root["titles"] as? [[String: Any]] else { throw LabsError.message("Xbox did not return a title list for that profile.") }
        return titles.compactMap { title in
            let titleID = JSON.string(title["titleId"])
            guard !titleID.isEmpty else { return nil }
            let detail = title["detail"] as? [String: Any] ?? [:]
            let productID = JSON.string(title["productId"] ?? detail["productId"] ?? title["pfn"])
            let scid = JSON.string(title["scid"] ?? detail["serviceConfigId"])
            return TitleListEntry(titleID: titleID, name: JSON.string(title["name"]), productID: productID, serviceConfigID: scid)
        }
    }
}
