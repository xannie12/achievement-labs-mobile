import Foundation

/// The three separate social lists the cleanup tool can clear. They are
/// deliberately separate passes: clearing one never touches the others.
public enum SocialList: String, CaseIterable, Identifiable {
    case friends = "Friends"
    case following = "Following"
    case followers = "Followers"
    public var id: String { rawValue }
}

/// Reads the signed-in user's people lists from peoplehub and removes
/// them in chunks through the social service's bulk remove endpoint.
/// Destructive by design: callers must confirm with the user first and
/// run one list at a time. The social service rate limit is a burst of
/// 10 with a sustain of 30, so chunks are small and spaced.
public struct SocialCleanup {
    private let service: XboxService
    public init(service: XboxService = XboxService()) { self.service = service }

    /// XUIDs on one list. Friends and following both live in peoplehub's
    /// social collection, split by the isFollowingCaller / isFollowedByCaller
    /// flags each entry carries; followers is its own collection.
    public func members(of list: SocialList, account: Account) async throws -> [String] {
        let url: String
        switch list {
        case .friends, .following: url = "https://peoplehub.xboxlive.com/users/me/people/social"
        case .followers: url = "https://peoplehub.xboxlive.com/users/me/people/followers"
        }
        let data = try await service.toolRequest(url, account: account)
        let root = try JSON.object(data)
        let people = root["people"] as? [[String: Any]] ?? []
        return people.compactMap { person in
            guard let xuid = person["xuid"] as? String ?? (person["xuid"] as? NSNumber)?.stringValue, JSON.numeric(xuid) else { return nil }
            switch list {
            case .friends: return (person["isFollowingCaller"] as? Bool == true && person["isFollowedByCaller"] as? Bool == true) ? xuid : nil
            case .following: return (person["isFollowingCaller"] as? Bool == true && person["isFollowedByCaller"] as? Bool != true) ? xuid : nil
            case .followers: return xuid
            }
        }
    }

    public func count(of list: SocialList, account: Account) async throws -> Int {
        try await members(of: list, account: account).count
    }

    /// Removes every XUID on the list in chunks of 10, pausing between
    /// chunks to respect the social burst/sustain limits. Returns how many
    /// were submitted for removal. Throws on the first failed chunk so the
    /// caller can report a partial result honestly.
    public func removeAll(of list: SocialList, account: Account) async throws -> Int {
        let all = try await members(of: list, account: account)
        var removed = 0
        for start in stride(from: 0, to: all.count, by: 10) {
            try Task.checkCancellation()
            let chunk = Array(all[start..<min(start + 10, all.count)])
            _ = try await service.toolRequest("https://social.xboxlive.com/bulk/users/me/people/friends/v2?method=remove", account: account, method: "POST", body: ["xuids": chunk])
            removed += chunk.count
            if start + 10 < all.count { try await Task.sleep(nanoseconds: 2_000_000_000) }
        }
        return removed
    }
}
