import Foundation

/// Gamertag ↔ XUID resolution over the profile service, using the same
/// authenticated request path as the rest of the app. Supports a single
/// lookup in either direction and a bulk gamertag pass through the batch
/// profile endpoint.
public struct IdentityLookup {
    private let service: XboxService
    public init(service: XboxService = XboxService()) { self.service = service }

    private func parseProfiles(_ data: Data) throws -> [ProfileLookup] {
        let root = try JSON.object(data)
        guard let users = root["profileUsers"] as? [[String: Any]] else { throw LabsError.message("Xbox did not return profile data.") }
        return try users.map { profile in
            let xuid = try JSON.requiredID(profile, "id")
            let settings = profile["settings"] as? [[String: Any]] ?? []
            let tag = settings.first { JSON.string($0["id"]) == "Gamertag" }.map { JSON.string($0["value"]) } ?? ""
            return ProfileLookup(xuid: xuid, gamertag: tag)
        }
    }

    public func lookup(gamertag: String, account: Account) async throws -> ProfileLookup {
        let tag = gamertag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !tag.isEmpty, tag.count <= 64 else { throw LabsError.message("Enter a gamertag.") }
        let encoded = tag.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
        if let data = try? await service.toolRequest("https://profile.xboxlive.com/users/gt(\(encoded))/profile/settings?settings=Gamertag", account: account),
           let result = try? parseProfiles(data).first {
            return result
        }
        // gt() read failed; the avatar manifest still resolves some tags.
        let xuid = try await service.avatarXuid(gamertag: tag, account: account)
        return ProfileLookup(xuid: xuid, gamertag: tag)
    }

    public func lookup(xuid: String, account: Account) async throws -> ProfileLookup {
        let value = xuid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard JSON.numeric(value) else { throw LabsError.message("Enter a numeric XUID.") }
        let data = try await service.toolRequest("https://profile.xboxlive.com/users/xuid(\(value))/profile/settings?settings=Gamertag", account: account)
        guard let result = try parseProfiles(data).first else { throw LabsError.message("XUID not found.") }
        return result
    }

    /// Bulk gamertag pass. The batch settings endpoint is keyed by XUID,
    /// so this resolves each tag through the gt() read in sequence and
    /// returns the ones that exist; unknown tags are absent from the
    /// result. Capped at 25 tags per pass to stay polite to the service.
    public func lookupBulk(gamertags: [String], account: Account) async throws -> [ProfileLookup] {
        let tags = gamertags.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !tags.isEmpty else { throw LabsError.message("Enter at least one gamertag.") }
        guard tags.count <= 25 else { throw LabsError.message("Bulk lookup is limited to 25 gamertags per pass.") }
        var results: [ProfileLookup] = []
        for tag in tags {
            try Task.checkCancellation()
            if let one = try? await lookup(gamertag: tag, account: account) { results.append(one) }
        }
        return results
    }

    /// Batch settings read for a list of XUIDs (POST /users/batch/profile/settings).
    public func lookupBatch(xuids: [String], account: Account) async throws -> [ProfileLookup] {
        let values = xuids.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { JSON.numeric($0) }
        guard !values.isEmpty else { throw LabsError.message("Enter at least one numeric XUID.") }
        guard values.count <= 100 else { throw LabsError.message("Batch lookup is limited to 100 XUIDs at a time.") }
        let data = try await service.toolRequest("https://profile.xboxlive.com/users/batch/profile/settings", account: account, method: "POST", body: ["userIds": values, "settings": ["Gamertag"]])
        return try parseProfiles(data)
    }
}
