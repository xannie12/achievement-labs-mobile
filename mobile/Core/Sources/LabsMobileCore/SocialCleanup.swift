import Foundation

/// The three separate social lists. They are deliberately separate
/// passes: clearing one never touches the others.
public enum SocialList: String, CaseIterable, Identifiable {
    case friends = "Friends"
    case following = "Following"
    case followers = "Followers"
    public var id: String { rawValue }
}

public struct SocialPerson: Identifiable, Equatable {
    public let xuid: String
    public let gamertag: String
    public let gamerpic: String
    public var id: String { xuid }
    public init(xuid: String, gamertag: String, gamerpic: String) {
        self.xuid = xuid; self.gamertag = gamertag; self.gamerpic = gamerpic
    }
}

public struct SocialPage {
    public let people: [SocialPerson]
    /// Total reported by peoplehub, when the response carries one.
    public let total: Int?
    /// Raw entries returned before list filtering, drives paging.
    public let rawCount: Int
    public let nextSkip: Int
    public var hasMore: Bool { rawCount > 0 && (total.map { (value: Int) -> Bool in nextSkip < value } ?? (rawCount >= SocialCleanup.pageSize)) }
}


/// Decoration card for the follow tool.
public struct FollowProfile: Equatable {
    public let xuid: String
    public let gamertag: String
    public let gamerscore: Int?
    public let gamerpic: String
    public let followers: Int?
    public let following: Int?
    public let friends: Int?
    public let presence: String
    public var isFollowing: Bool
    public init(xuid: String, gamertag: String, gamerscore: Int?, gamerpic: String,
                followers: Int?, following: Int?, friends: Int?, presence: String, isFollowing: Bool) {
        self.xuid = xuid; self.gamertag = gamertag; self.gamerscore = gamerscore
        self.gamerpic = gamerpic; self.followers = followers; self.following = following
        self.friends = friends; self.presence = presence; self.isFollowing = isFollowing
    }
}

/// Reads people lists from peoplehub in pages and removes people through
/// the social service bulk remove endpoint. Destructive by design:
/// callers must confirm with the user first. The social service rate
/// limit is a burst of 10 with a sustain of 30, so chunks are small
/// and spaced.
public struct SocialCleanup {
    public static let pageSize = 1000
    private let service: XboxService
    public init(service: XboxService = XboxService()) { self.service = service }

    private func baseURL(_ list: SocialList) -> String {
        list == .followers
            ? "https://peoplehub.xboxlive.com/users/me/people/followers"
            : "https://peoplehub.xboxlive.com/users/me/people/social"
    }

    /// Total-count field names seen across peoplehub-style responses.
    /// Checked in order; absent means unknown, never guessed.
    static func totalCount(in root: [String: Any]) -> Int? {
        for key in ["totalPeople", "totalCount", "totalPeopleCount", "peopleCount", "totalItems", "count"] {
            if let n = root[key] as? NSNumber { return n.intValue }
            if let s = root[key] as? String, let n = Int(s) { return n }
        }
        if let summary = root["recommendationSummary"] as? [String: Any] {
            return totalCount(in: summary)
        }
        return nil
    }

    static func person(from entry: [String: Any], list: SocialList) -> SocialPerson? {
        guard let xuid = entry["xuid"] as? String ?? (entry["xuid"] as? NSNumber)?.stringValue,
              JSON.numeric(xuid) else { return nil }
        let following = entry["isFollowingCaller"] as? Bool == true
        let followed = entry["isFollowedByCaller"] as? Bool == true
        switch list {
        case .friends: guard following && followed else { return nil }
        case .following: guard following && !followed else { return nil }
        case .followers: break
        }
        let tag = (entry["gamertag"] as? String) ?? (entry["modernGamertag"] as? String)
            ?? (entry["uniqueModernGamertag"] as? String) ?? (entry["displayName"] as? String) ?? ""
        let pic = (entry["displayPicRaw"] as? String) ?? (entry["gamerpic"] as? String)
            ?? (entry["displayPicUrlRaw"] as? String) ?? ""
        return SocialPerson(xuid: xuid, gamertag: tag, gamerpic: pic)
    }

    /// One page of a list. Friends/following share the social collection,
    /// so a page can filter down to fewer rows than pageSize.
    public func page(of list: SocialList, skip: Int, account: Account) async throws -> SocialPage {
        let token = UserDefaults.standard.string(forKey: "gslSocialToken-\(list.rawValue)") ?? ""
        let url = "\(baseURL(list))?maxItems=\(Self.pageSize)&startIndex=\(max(0, skip))&skipItems=\(max(0, skip))" + (skip > 0 && !token.isEmpty ? "&continuationToken=\(token.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? token)" : "")
        let root = try JSON.object(try await service.toolRequest(url, account: account))
        let entries = root["people"] as? [[String: Any]] ?? []
        UserDefaults.standard.set("peoplehub keys: \(root.keys.sorted().joined(separator: ",")) summary: \(String(describing: root["recommendationSummary"])) first: \(entries.first?["xuid"] ?? "none") last: \(entries.last?["xuid"] ?? "none")", forKey: "gslSocialKeys")
        if let next = root["continuationToken"] as? String { UserDefaults.standard.set(next, forKey: "gslSocialToken-\(list.rawValue)") }
        return SocialPage(
            people: entries.compactMap { Self.person(from: $0, list: list) },
            total: Self.totalCount(in: root),
            rawCount: entries.count,
            nextSkip: skip + entries.count)
    }

    /// Exact count where peoplehub reports a total (followers). Friends
    /// and following share one collection total, so they are counted by
    /// paging the social collection, which is friend-scale, not
    /// follower-scale. If followers has no total field, the first-page
    /// count is returned rather than paging a huge list.
    public func count(of list: SocialList, account: Account) async throws -> Int {
        if list == .followers {
            if let root = try? JSON.object(try await service.toolRequest("https://peoplehub.xboxlive.com/users/me/people/xuids(\(account.xuid))/decoration/detail,preferredColor,presenceDetail", account: account, version: "5")), let n = Self.followProfile(from: root, xuid: account.xuid, gamertag: account.gamertag, isFollowing: false).followers { return n }
        }
        let first = try await page(of: list, skip: 0, account: account)
        if list == .followers, let total = first.total { return total }
        var seen = Set(first.people.map(\.xuid))
        var current = first
        var pages = 1
        while current.hasMore && pages < 200 {
            current = try await page(of: list, skip: current.nextSkip, account: account)
            seen.formUnion(current.people.map(\.xuid))
            pages += 1
            if list == .followers && current.total == nil && pages >= 2 { break }
        }
        if list == .followers, let total = current.total { return total }
        return seen.count
    }

    private func remove(xuids: [String], account: Account) async throws {
        _ = try await service.toolRequest(
            "https://social.xboxlive.com/bulk/users/me/people/friends/v2?method=remove",
            account: account, method: "POST", body: ["xuids": xuids])
    }

    /// Removes one person. Caller must confirm first.
    public func remove(_ person: SocialPerson, account: Account) async throws {
        try await remove(xuids: [person.xuid], account: account)
    }

    /// Clears a whole list in chunks of 10, pausing between chunks.
    /// Followers are drained page by page so a huge list is never held
    /// in memory. Returns how many were submitted for removal. Throws
    /// on the first failed chunk so partial results stay honest.
    public func removeAll(of list: SocialList, account: Account) async throws -> Int {
        var removed = 0
        var drainedPages = 0
        while drainedPages < 100_000 {
            try Task.checkCancellation()
            // Always re-read the first page: removed entries leave the
            // list, so the next page slides into place.
            let current = try await page(of: list, skip: 0, account: account)
            if current.people.isEmpty {
                // Social collection may hold only the other list's rows
                // on page one; walk deeper before declaring done.
                if list != .followers && current.rawCount > 0 {
                    let deeper = try await drainSocial(list, account: account)
                    removed += deeper
                }
                break
            }
            for start in stride(from: 0, to: current.people.count, by: 10) {
                try Task.checkCancellation()
                let chunk = Array(current.people[start..<min(start + 10, current.people.count)])
                try await remove(xuids: chunk.map(\.xuid), account: account)
                removed += chunk.count
                try await Task.sleep(nanoseconds: 2_000_000_000)
            }
            drainedPages += 1
        }
        return removed
    }

    /// Friends/following clear: page the whole social collection once,
    /// collect matching XUIDs, remove in spaced chunks.
    private func drainSocial(_ list: SocialList, account: Account) async throws -> Int {
        var xuids: [String] = []
        var seen = Set<String>()
        var skip = 0
        var pages = 0
        while pages < 200 {
            let current = try await page(of: list, skip: skip, account: account)
            for person in current.people where seen.insert(person.xuid).inserted { xuids.append(person.xuid) }
            if !current.hasMore { break }
            skip = current.nextSkip
            pages += 1
        }
        var removed = 0
        for start in stride(from: 0, to: xuids.count, by: 10) {
            try Task.checkCancellation()
            let chunk = Array(xuids[start..<min(start + 10, xuids.count)])
            try await remove(xuids: chunk, account: account)
            removed += chunk.count
            if start + 10 < xuids.count { try await Task.sleep(nanoseconds: 2_000_000_000) }
        }
        return removed
    }

    static func followProfile(from root: [String: Any], xuid: String, gamertag: String, isFollowing: Bool) -> FollowProfile {
        let entry = (root["people"] as? [[String: Any]])?.first ?? root
        func text(_ keys: [String]) -> String {
            for key in keys { let value = JSON.string(entry[key]); if !value.isEmpty { return value } }
            return ""
        }
        func number(_ keys: [String]) -> Int? {
            for key in keys {
                if let n = entry[key] as? NSNumber { return n.intValue }
                if let value = entry[key] as? String, let n = Int(value) { return n }
            }
            return nil
        }
        let tag = text(["gamertag", "modernGamertag", "uniqueModernGamertag", "displayName"])
        let presenceDetail = entry["presenceDetail"] as? [String: Any]
        var presence = text(["presenceText", "presenceState"])
        if presence.isEmpty, let detail = presenceDetail {
            presence = JSON.string(detail["presenceText"] ?? detail["state"] ?? detail["status"])
        }
        return FollowProfile(
            xuid: xuid,
            gamertag: tag.isEmpty ? gamertag : tag,
            gamerscore: number(["gamerScore", "gamerscore", "Gamerscore"]),
            gamerpic: text(["displayPicRaw", "gamerpic", "displayPicUrlRaw"]),
            followers: number(["followerCount", "followersCount", "followers"]),
            following: number(["followingCount", "followedCount", "following"]),
            friends: number(["friendCount", "friendsCount", "friends"]),
            presence: presence,
            isFollowing: isFollowing)
    }

    private func followURL(me: String, target: String) -> String {
        "https://social.xboxlive.com/users/xuid(\(me))/people/xuid(\(target))?app_name=xbox_on_windows&app_ctx=user_profile"
    }

    /// Decoration card plus current following state for a gamertag.
    public func followProfile(gamertag: String, account: Account) async throws -> FollowProfile {
        let found = try await IdentityLookup(service: service).lookup(gamertag: gamertag, account: account)
        guard found.xuid != account.xuid else { throw LabsError.message("That is your account.") }
        let root = try JSON.object(try await service.toolRequest(
            "https://peoplehub.xboxlive.com/users/me/people/xuids(\(found.xuid))/decoration/detail,preferredColor,presenceDetail",
            account: account, version: "5"))
        var following = false
        do {
            _ = try await service.toolRequest(followURL(me: account.xuid, target: found.xuid), account: account)
            following = true
        } catch let error as XboxHTTPFailure where error.status == 404 {
            following = false
        }
        return Self.followProfile(from: root, xuid: found.xuid, gamertag: found.gamertag, isFollowing: following)
    }

    public func setFollowing(_ follow: Bool, target: String, account: Account) async throws {
        guard JSON.numeric(target), target != account.xuid else { throw LabsError.message("Invalid account.") }
        _ = try await service.toolRequest(followURL(me: account.xuid, target: target),
                                          account: account, method: follow ? "PUT" : "DELETE")
    }
}
