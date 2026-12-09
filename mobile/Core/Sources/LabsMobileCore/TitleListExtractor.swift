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
        let data = try await service.toolRequest("https://titlehub.xboxlive.com/users/xuid(\(value))/titles/titlehistory/decoration/detail,scid", account: account)
        let root = try JSON.object(data)
        guard let titles = root["titles"] as? [[String: Any]] else { throw LabsError.message("Xbox did not return a title list for that profile.") }
        return titles.compactMap { title in
            let titleID = JSON.string(title["titleId"])
            guard !titleID.isEmpty else { return nil }
            let detail = title["detail"] as? [String: Any] ?? [:]
            let productID = JSON.string(title["productId"] ?? detail["productId"] ?? title["pfn"])
            return TitleListEntry(titleID: titleID, name: JSON.string(title["name"]), productID: productID, serviceConfigID: Self.scidValue(in: title, detail: detail))
        }
    }

    /// The SCID as the titlehub decorations actually carry it: possibly a
    /// plain string, possibly nested in the scid decoration object. Every
    /// known shape is tried; an empty result means "not in this response",
    /// not "this title has no SCID".
    static func scidValue(in title: [String: Any], detail: [String: Any]) -> String {
        let direct = JSON.string(title["serviceConfigId"] ?? title["scid"])
        if !direct.isEmpty { return direct }
        if let scidObject = title["scid"] as? [String: Any] {
            for key in ["scid", "serviceConfigId", "serviceConfigID", "value", "id"] {
                let nested = JSON.string(scidObject[key])
                if !nested.isEmpty { return nested }
            }
        }
        for key in ["serviceConfigId", "serviceConfigID", "scid"] {
            let fromDetail = JSON.string(detail[key])
            if !fromDetail.isEmpty { return fromDetail }
        }
        return ""
    }

    /// Resolves one title's SCID from its achievements: every achievement
    /// row the achievements service returns carries the title's
    /// serviceConfigId. This is the same source the unlock flow uses, and
    /// it works even when the titlehub decorations omit the SCID.
    public func serviceConfigID(titleID: String, account: Account) async throws -> String {
        let value = titleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard JSON.numeric(value) else { throw LabsError.message("That game has no numeric title ID to resolve.") }
        let data = try await service.toolRequest("https://achievements.xboxlive.com/users/xuid(\(account.xuid))/achievements?titleId=\(value)&maxItems=1", account: account, version: "4")
        let root = try JSON.object(data)
        let rows = root["achievements"] as? [[String: Any]] ?? []
        for row in rows {
            let scid = JSON.string(row["serviceConfigId"])
            if !scid.isEmpty { return scid }
        }
        throw LabsError.message("Xbox returned no SCID for that game.")
    }
}
