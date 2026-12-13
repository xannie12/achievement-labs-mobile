import Foundation

/// One Looking for Group post as returned by a search-handle query.
public struct LFGPost: Equatable, Identifiable {
    public var handleID: String
    public var sessionName: String
    public var scid: String
    public var description: String
    public var ownerXuid: String
    public var id: String { handleID }
    public init(handleID: String, sessionName: String, scid: String, description: String, ownerXuid: String) {
        self.handleID = handleID; self.sessionName = sessionName; self.scid = scid; self.description = description; self.ownerXuid = ownerXuid
    }
}

/// Looking for Group over the session directory's search handles
/// (sessiondirectory.xboxlive.com). An LFG post is a session built on the
/// per-game "global(lfg)" template plus a search handle pointing at it;
/// deleting your post removes your handle and your member entry.
/// This is the multiplayer session directory's public LFG surface.
public struct LFGService {
    private let service: XboxService
    public init(service: XboxService = XboxService()) { self.service = service }
    private let base = "https://sessiondirectory.xboxlive.com"

    private func parsePosts(_ data: Data) throws -> [LFGPost] {
        let root = try JSON.object(data)
        let handles = root["handles"] as? [[String: Any]] ?? root["results"] as? [[String: Any]] ?? []
        var posts = handles.compactMap { handle -> LFGPost? in
            let sessionRef = handle["sessionRef"] as? [String: Any] ?? [:]
            let scid = JSON.string(sessionRef["scid"])
            let name = JSON.string(sessionRef["name"])
            guard !scid.isEmpty, !name.isEmpty else { return nil }
            let template = JSON.string(sessionRef["templateName"] ?? sessionRef["template"])
            guard template.isEmpty || template == "global(lfg)" else { return nil }
            let info = handle["relatedInfo"] as? [String: Any] ?? [:]
            let session = info["session"] as? [String: Any] ?? [:]
            let system = ((session["properties"] as? [String: Any])?["system"] as? [String: Any]) ?? [:]
            let described = system["description"] as? [String: Any]
            let description = JSON.string(described?["text"] ?? info["description"] ?? handle["description"])
            let owner = JSON.string(handle["ownerXuid"] ?? info["hostXuid"] ?? session["ownerXuid"])
            return LFGPost(handleID: JSON.string(handle["id"]), sessionName: name, scid: scid, description: description, ownerXuid: owner)
        }
        // Diagnostic: if no description parsed anywhere, surface the raw
        // shape of the first handle so the parser can be corrected.
        if !posts.isEmpty, posts.allSatisfy({ $0.description.isEmpty }), let first = handles.first,
           let raw = try? JSONSerialization.data(withJSONObject: first, options: [.sortedKeys]),
           let text = String(data: raw, encoding: .utf8) {
            posts[0].description = "RAW: " + String(text.prefix(900))
        }
        return posts
    }

    /// Searches public LFG posts for one game's service config.
    public func search(scid: String, account: Account) async throws -> [LFGPost] {
        let value = scid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard UUID(uuidString: value) != nil else { throw LabsError.message("Enter a valid SCID (a UUID) for the game.") }
        let data = try await service.toolRequest("\(base)/handles/query?include=relatedInfo", account: account, version: "107", method: "POST", body: ["type": "search", "scid": value, "templateName": "global(lfg)", "filter": "session/roles/lfg/confirmed/needs gt 0", "orderBy": "suggestedLfg desc", "followed": false, "includeScheduled": true, "communicatePermissionRequired": true])
        return try parsePosts(data)
    }

    /// Creates an LFG post for the signed-in user: writes the session from
    /// the global(lfg) template, then publishes its search handle. Returns
    /// the created post (handle ID + session name) for later deletion.
    /// Xbox caps search-handle writes at roughly 20 per 5 minutes.
    public func create(scid: String, description: String, account: Account) async throws -> LFGPost {
        let value = scid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard UUID(uuidString: value) != nil else { throw LabsError.message("Enter a valid SCID (a UUID) for the game.") }
        let text = description.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 200 else { throw LabsError.message("Write a post description (up to 200 characters).") }
        let name = UUID().uuidString.lowercased()
        let sessionBody: [String: Any] = [
            "members": ["me": [
                "properties": ["system": [
                    "active": true,
                    "connection": UUID().uuidString.lowercased(),
                    "subscription": ["id": UUID().uuidString.lowercased(), "changeTypes": ["membersList", "membersStatus", "joinability", "customProperty", "membersCustomProperty", "roles", "scheduledtime"]],
                    "secondarySubscriptions": [UUID().uuidString.lowercased(): ["changeTypes": ["membersList", "membersStatus", "joinability", "customProperty", "membersCustomProperty", "roles", "scheduledtime"], "rta": ["connection": UUID().uuidString.lowercased()]]]
                ]],
                "constants": ["system": ["xuid": account.xuid, "initialize": true]]
            ]],
            "properties": ["system": ["joinRestriction": "followed", "readRestriction": "followed", "searchHandleVisibility": "xboxlive", "description": ["text": text, "locale": "en"]]],
            "roleTypes": ["lfg": ["ownerManaged": true, "roles": ["confirmed": ["target": 3, "max": 15]]]]
        ]
        _ = try await service.toolRequest("\(base)/serviceconfigs/\(value)/sessiontemplates/global(lfg)/sessions/\(name)", account: account, version: "107", method: "PUT", body: sessionBody)
        let handleData = try await service.toolRequest("\(base)/handles", account: account, version: "107", method: "POST", body: ["searchAttributes": ["tags": [String](), "achievementIds": [String](), "locale": "en"], "sessionRef": ["scid": value, "templateName": "global(lfg)", "name": name], "type": "search", "version": 1])
        let posts = try parsePosts(handleData)
        if let created = posts.first { return created }
        return LFGPost(handleID: "", sessionName: name, scid: value, description: text, ownerXuid: account.xuid)
    }

    /// Deletes the signed-in user's own post: removes its search handle,
    /// then their member entry, which dissolves the session.
    public func deleteOwn(_ post: LFGPost, account: Account) async throws {
        guard post.ownerXuid.isEmpty || post.ownerXuid == account.xuid else { throw LabsError.message("You can only delete your own LFG posts.") }
        if !post.handleID.isEmpty {
            _ = try await service.toolRequest("\(base)/handles/\(post.handleID)", account: account, version: "107", method: "DELETE")
        }
        _ = try await service.toolRequest("\(base)/serviceconfigs/\(post.scid)/sessiontemplates/global(lfg)/sessions/\(post.sessionName)/members/me", account: account, version: "107", method: "DELETE")
    }
}
