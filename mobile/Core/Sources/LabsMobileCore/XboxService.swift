import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct XboxService {
    private let session: URLSession
    public init(session: URLSession = XboxSessions.shared) { self.session = session }
    private func request(_ url: String, authorization: String, version: String = "2", method: String = "GET", body: Any? = nil, headers: [String:String] = [:]) async throws -> Data {
        guard let endpoint = URL(string: url), endpoint.scheme == "https", endpoint.host?.hasSuffix(".xboxlive.com") == true else { throw LabsError.message("Invalid Xbox endpoint.") }
        var r = URLRequest(url: endpoint); r.timeoutInterval = 45; r.httpMethod = method
        r.setValue(authorization, forHTTPHeaderField: "Authorization"); r.setValue(version, forHTTPHeaderField: "x-xbl-contract-version")
        r.setValue("application/json", forHTTPHeaderField: "Accept"); r.setValue("en-US", forHTTPHeaderField: "Accept-Language")
        if let body { r.httpBody = try JSON.data(body); r.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        headers.forEach { r.setValue($1, forHTTPHeaderField: $0) }
        let (data, response) = try await transfer(r)
        try Self.check(response, data:data, endpoint: endpoint.host ?? "Xbox"); guard data.count <= 128 * 1024 * 1024 else { throw LabsError.message("The response is too large.") }; return data
    }
    private func transfer(_ request: URLRequest) async throws -> (Data,URLResponse) {
        do { return try await session.data(for:request) }
        catch {
            let e = error as NSError
            if e.domain == NSURLErrorDomain, (-1206 ... -1200).contains(e.code) { throw XboxTransportFailure(error,endpoint:request.url?.host ?? "Xbox") }
            throw error
        }
    }
    /// Connectivity only: no authorization, event token, payload or unlock request.
    public func probe(_ url: URL) async -> String {
        let allowed = ["mobile.events.data.microsoft.com","v20.events.data.microsoft.com","achievements.xboxlive.com","presence-heartbeat.xboxlive.com"]
        guard url.scheme == "https", allowed.contains(url.host ?? ""), url.user == nil, url.password == nil else { return "Unsupported probe host." }
        var r = URLRequest(url:url); r.httpMethod = "HEAD"; r.timeoutInterval = 15
        do { let (_,response) = try await transfer(r); return "\(url.host!) · TLS accepted · HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)" }
        catch { return "\(url.host!) · \(error.localizedDescription)" }
    }
    public func checkCollector(_ route: CollectorRoute) async throws {
        var r = URLRequest(url:route.url); r.httpMethod = "HEAD"; r.timeoutInterval = 15
        _ = try await transfer(r) // Any HTTP response proves TLS; this sends no event or credentials.
    }
    private static func check(_ response: URLResponse, data: Data = Data(), event: Bool = false, endpoint: String = "Xbox") throws {
        guard let http = response as? HTTPURLResponse else { throw LabsError.message("No HTTP response.") }
        guard (200...299).contains(http.statusCode) else {
            let detail: String
            if endpoint == "presence-heartbeat.xboxlive.com", http.statusCode == 403 {
                detail = "Xbox refused title spoofing (403). Details are in Settings, then Diagnostics."
            } else if http.statusCode == 401 {
                detail = event ? "The collector rejected authorization (401). Check the event token and account authorization." : "Xbox account authorization expired or was rejected (401). Sign in again."
            } else if http.statusCode == 403 {
                detail = event ? "Xbox refused the event request (403)." : "Xbox refused access to \(endpoint) (403). Permissions or profile privacy may restrict this request."
            } else { detail = "Xbox returned HTTP \(http.statusCode) from \(endpoint)." }
            throw XboxHTTPFailure(status:http.statusCode,endpoint:endpoint,message:detail,response:http,data:data)
        }
    }
    /// Shared authenticated request for the toolkit features (profile,
    /// social, session directory, media and related Xbox Live hosts). The
    /// private request builder still enforces the *.xboxlive.com allowlist,
    /// the response-size cap and the standard HTTP error mapping.
    public func toolRequest(_ url: String, account: Account, version: String = "2", method: String = "GET", body: Any? = nil) async throws -> Data {
        try await request(url, authorization: account.authorization, version: version, method: method, body: body)
    }
    public func connect(_ token: String) async throws -> Account {
        let auth = try Tokens.normalize(token, event: false)
        let data = try await request("https://profile.xboxlive.com/users/me/profile/settings?settings=Gamertag,GameDisplayPicRaw,Gamerscore,Xbox360Gamerpic,PublicGamerpic", authorization: auth)
        let root = try JSON.object(data)
        guard let profile = (root["profileUsers"] as? [[String: Any]])?.first else { throw LabsError.message("Xbox did not return an account.") }
        let xuid = try JSON.requiredID(profile, "id")
        let settings = profile["settings"] as? [[String: Any]] ?? []
        let name = settings.first { JSON.string($0["id"]) == "Gamertag" }.map { JSON.string($0["value"]) } ?? "Xbox account"
        var account = Account(authorization: auth, xuid: xuid, gamertag: name)
        let rawPic = settings.first { JSON.string($0["id"]) == "GameDisplayPicRaw" }.flatMap { Artwork.resolve($0["value"]) }
        // When the modern public picture is cleared and a 360 tile is set,
        // the tile is what every Xbox surface shows — but GameDisplayPicRaw
        // does not resolve to a loadable image for it, so derive the picture
        // from the tile key itself (the archive hosts the same image).
        let tile = settings.first { JSON.string($0["id"]) == "Xbox360Gamerpic" }.flatMap { JSON.string($0["value"]) }.flatMap { Xbox360Gamerpic.parseTileKey($0) }
        let publicPic = settings.first { JSON.string($0["id"]) == "PublicGamerpic" }.flatMap { JSON.string($0["value"]) } ?? ""
        let publicResolved = Artwork.resolve(publicPic)
        let tileRaw = settings.first { JSON.string($0["id"]) == "Xbox360Gamerpic" }.flatMap { JSON.string($0["value"]) } ?? ""
        // A set 360 tile is what Xbox surfaces show for the profile, and
        // the raw modern-pic URL does not load for tile profiles (on
        // device it rendered as the placeholder while the Xbox app showed
        // the tile) — so a parsed tile wins. Next is the public picture:
        // for custom uploads GameDisplayPicRaw does not resolve to the
        // picture Xbox shows, while PublicGamerpic carries it. Profiles
        // with neither keep the raw modern picture exactly as before.
        if let tile {
            account.gamerpic = Xbox360Gamerpic.imageURL(titleID: tile.titleID, picID: tile.picID)
        } else if let publicResolved {
            account.gamerpic = publicResolved
        } else {
            account.gamerpic = rawPic
        }
        // One-line diagnostic shown on the Gamerpic settings page: which
        // settings Xbox actually returned and which picture source won.
        let receivedIDs = settings.map { JSON.string($0["id"]) }.filter { !$0.isEmpty }.joined(separator: ",")
        let tileNote = tileRaw.isEmpty ? "none" : "\(tileRaw.prefix(8))…\(tileRaw.suffix(4)) (\(tileRaw.count) chars, parses: \(tile != nil))"
        let publicNote = publicPic.isEmpty ? "empty" : "\(publicPic.count) chars"
        let rawNote = rawPic == nil ? "none" : "url"
        let shownNote = account.gamerpic == nil ? "nothing" : (account.gamerpic!.contains("xboxgamer.pics") ? "360 tile" : (account.gamerpic == publicResolved ? "public pic" : "modern pic"))
        account.gamerpicDebug = "Settings: \(receivedIDs) · Tile: \(tileNote) · Public: \(publicNote) · Raw pic: \(rawNote) · Showing: \(shownNote)"
        account.gamerscore = settings.first { JSON.string($0["id"]) == "Gamerscore" }.map { JSON.string($0["value"]) }
        return account
    }
    /// Points the account's legacy Xbox 360 gamerpic at an original tile and
    /// clears the modern public picture so the 360 pic is what the profile
    /// shows. The tile key identifies an image already hosted by Xbox; no
    /// image is uploaded.
    public func setXbox360Gamerpic(_ account: Account, tileKey: String) async throws {
        _ = try await request("https://profile.xboxlive.com/users/me/profile/settings/batch", authorization: account.authorization, method: "POST", body: ["settings": [["userSetting": ["id": "Xbox360Gamerpic", "value": tileKey + "\0"]]]])
        _ = try await request("https://profile.xboxlive.com/users/me/profile/settings/batch", authorization: account.authorization, method: "POST", body: ["settings": [["userSetting": ["id": "PublicGamerpic", "value": ""]]]])
    }
    /// Another profile's current picture for copying. Not found and
    /// private profiles read as short errors.
    /// Gamertag to XUID through the avatar manifest, for tags the
    /// profile settings gt() read cannot resolve.
    public func avatarXuid(gamertag: String, account: Account) async throws -> String {
        let tag = gamertag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !tag.isEmpty, tag.count <= 64 else { throw LabsError.message("Enter a gamertag.") }
        let encoded = tag.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
        let data = try await request("https://avatar.xboxlive.com/users/gt(\(encoded))/avatar/manifest", authorization: account.authorization)
        let manifest = try JSON.object(data)["manifest"] as? [String: Any]
        let xuid = JSON.string(manifest?["xuid"])
        guard JSON.numeric(xuid) else { throw LabsError.message("Gamertag not found.") }
        return xuid
    }
    public func copiedGamerpic(gamertag: String, account: Account) async throws -> CopiedGamerpic {
        let tag = gamertag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !tag.isEmpty, tag.count <= 64 else { throw LabsError.message("Enter a gamertag.") }
        let encoded = tag.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
        let settingsQuery = "settings=Gamertag,GameDisplayPicRaw,Xbox360Gamerpic,PublicGamerpic"
        let data: Data
        do {
            data = try await request("https://profile.xboxlive.com/users/gt(\(encoded))/profile/settings?\(settingsQuery)", authorization: account.authorization)
        } catch let error as XboxHTTPFailure where error.status == 403 {
            throw LabsError.message("That profile is private.")
        } catch {
            // gt() read failed; resolve through the avatar manifest and
            // read the same settings by XUID before giving up.
            guard let xuid = try? await avatarXuid(gamertag: tag, account: account) else {
                throw LabsError.message("Gamertag not found.")
            }
            do {
                data = try await request("https://profile.xboxlive.com/users/xuid(\(xuid))/profile/settings?\(settingsQuery)", authorization: account.authorization)
            } catch let error as XboxHTTPFailure where error.status == 403 {
                throw LabsError.message("That profile is private.")
            } catch {
                throw LabsError.message("Gamertag not found.")
            }
        }
        guard let profile = (try JSON.object(data)["profileUsers"] as? [[String: Any]])?.first else { throw LabsError.message("Gamertag not found.") }
        var settings: [String: String] = [:]
        for row in profile["settings"] as? [[String: Any]] ?? [] {
            settings[JSON.string(row["id"])] = JSON.string(row["value"])
        }
        return try CopiedGamerpic.decide(gamertag: tag, settings: settings)
    }
    /// Sets the modern public picture and clears any 360 tile so the
    /// copied picture is what the profile shows.
    public func setPublicGamerpic(_ account: Account, url: String) async throws {
        _ = try await request("https://profile.xboxlive.com/users/me/profile/settings/batch", authorization: account.authorization, method: "POST", body: ["settings": [["userSetting": ["id": "PublicGamerpic", "value": url]]]])
        _ = try await request("https://profile.xboxlive.com/users/me/profile/settings/batch", authorization: account.authorization, method: "POST", body: ["settings": [["userSetting": ["id": "Xbox360Gamerpic", "value": ""]]]])
    }
    public func profileText(_ account: Account) async throws -> (bio: String, location: String) {
        let data = try await request("https://profile.xboxlive.com/users/me/profile/settings?settings=Bio,Location", authorization: account.authorization)
        guard let profile = (try JSON.object(data)["profileUsers"] as? [[String: Any]])?.first else { throw LabsError.message("Xbox did not return profile data.") }
        var settings: [String: String] = [:]
        for row in profile["settings"] as? [[String: Any]] ?? [] {
            settings[JSON.string(row["id"])] = JSON.string(row["value"])
        }
        return (settings["Bio"] ?? "", settings["Location"] ?? "")
    }
    public func setProfileText(_ account: Account, bio: String, location: String) async throws {
        _ = try await request("https://profile.xboxlive.com/users/me/profile/settings/batch", authorization: account.authorization, method: "POST", body: ["settings": [["userSetting": ["id": "Bio", "value": bio]]]])
        _ = try await request("https://profile.xboxlive.com/users/me/profile/settings/batch", authorization: account.authorization, method: "POST", body: ["settings": [["userSetting": ["id": "Location", "value": location]]]])
    }
    public func copiedProfile(gamertag: String, account: Account) async throws -> CopiedProfile {
        let tag = gamertag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !tag.isEmpty, tag.count <= 64 else { throw LabsError.message("Enter a gamertag.") }
        let encoded = tag.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
        let settingsQuery = "settings=Gamertag,Bio,Location,GameDisplayPicRaw,Xbox360Gamerpic,PublicGamerpic"
        let data: Data
        do {
            data = try await request("https://profile.xboxlive.com/users/gt(\(encoded))/profile/settings?\(settingsQuery)", authorization: account.authorization)
        } catch let error as XboxHTTPFailure where error.status == 403 {
            throw LabsError.message("That profile is private.")
        } catch {
            guard let xuid = try? await avatarXuid(gamertag: tag, account: account) else {
                throw LabsError.message("Gamertag not found.")
            }
            do {
                data = try await request("https://profile.xboxlive.com/users/xuid(\(xuid))/profile/settings?\(settingsQuery)", authorization: account.authorization)
            } catch let error as XboxHTTPFailure where error.status == 403 {
                throw LabsError.message("That profile is private.")
            } catch {
                throw LabsError.message("Gamertag not found.")
            }
        }
        guard let profile = (try JSON.object(data)["profileUsers"] as? [[String: Any]])?.first else { throw LabsError.message("Gamertag not found.") }
        var settings: [String: String] = [:]
        for row in profile["settings"] as? [[String: Any]] ?? [] {
            settings[JSON.string(row["id"])] = JSON.string(row["value"])
        }
        let name = settings["Gamertag"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        return CopiedProfile(gamertag: (name?.isEmpty == false) ? name! : tag,
                             bio: settings["Bio"] ?? "", location: settings["Location"] ?? "",
                             gamerpic: try? CopiedGamerpic.decide(gamertag: tag, settings: settings))
    }
    public func applyCopiedProfile(_ account: Account, profile: CopiedProfile) async throws {
        try await setProfileText(account, bio: profile.bio, location: profile.location)
        if let pic = profile.gamerpic {
            switch pic.source {
            case .tile(let key): try await setXbox360Gamerpic(account, tileKey: key)
            case .publicPic(let url): try await setPublicGamerpic(account, url: url)
            }
        }
    }
    public func games(_ account: Account) async throws -> [Game] {
        guard JSON.numeric(account.xuid) else { throw LabsError.message("Invalid account.") }
        let data = try await request("https://titlehub.xboxlive.com/users/xuid(\(account.xuid))/titles/titleHistory/decoration/TitleHistory,Achievement,detail,scid?maxItems=10000", authorization: account.authorization)
        let root = try JSON.object(data)
        guard let titles = root["titles"] as? [[String: Any]] else { throw LabsError.message("Library response is incomplete; previous library retained.") }
        return try titles.map(Game.init)
    }
    public func achievements(_ game: Game, account: Account, xuid: String? = nil) async throws -> [Achievement] {
        let target = xuid ?? account.xuid
        guard JSON.numeric(game.id), JSON.numeric(target) else { throw LabsError.message("Invalid title or account.") }
        var results: [Achievement] = []; var continuation: String?; var seen = Set<String>()
        repeat {
            try Task.checkCancellation()
            var components = URLComponents(string: "https://achievements.xboxlive.com/users/xuid(\(target))/\(game.legacy ? "titleachievements" : "achievements")")!
            components.queryItems = [URLQueryItem(name: "titleId", value: game.id), URLQueryItem(name: "maxItems", value: "1000")]
            if let continuation { components.queryItems!.append(URLQueryItem(name: "continuationToken", value: continuation)) }
            let data = try await request(components.url!.absoluteString, authorization: account.authorization, version: game.legacy ? "3" : "4")
            let j = try JSON.object(data)
            guard let rows = j["achievements"] as? [[String: Any]] else { throw LabsError.message("Incomplete achievement response. Previous progress retained.") }
            results += try rows.map { try Achievement($0, legacy: game.legacy) }
            continuation = (j["pagingInfo"] as? [String: Any])?["continuationToken"] as? String
            if continuation == "" { continuation = nil }
            if let continuation { guard seen.insert(continuation).inserted, seen.count < 100 else { throw LabsError.message("Invalid achievement pagination.") } }
        } while continuation != nil
        return results
    }
    public func profile(gamertag: String, account: Account) async throws -> Account {
        let tag = gamertag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !tag.isEmpty, tag.count <= 64 else { throw LabsError.message("Enter a gamertag.") }
        let encoded = tag.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
        let data = try await request("https://profile.xboxlive.com/users/gt(\(encoded))/profile/settings?settings=Gamertag", authorization:account.authorization)
        guard let profile = (try JSON.object(data)["profileUsers"] as? [[String:Any]])?.first else { throw LabsError.message("Gamertag not found.") }
        let xuid = try JSON.requiredID(profile,"id")
        let settings = profile["settings"] as? [[String:Any]] ?? []
        let name = settings.first { JSON.string($0["id"]) == "Gamertag" }.map { JSON.string($0["value"]) } ?? tag
        return Account(authorization:account.authorization,xuid:xuid,gamertag:name)
    }
    /// Read-only reference dates for an exact 360 title. No profile file is uploaded.
    public func reference360(_ title:String,gamertag:String,account:Account) async throws -> [[String:Any]] {
        guard JSON.numeric(title),UInt32(title) != nil else { throw LabsError.message("Invalid Xbox 360 title.") }
        let user = try await profile(gamertag:gamertag,account:account)
        var output:[[String:Any]] = [], continuation = "", seen = Set<String>()
        repeat {
            var url = URLComponents(string:"https://achievements.xboxlive.com/users/xuid(\(user.xuid))/titleachievements")!
            url.queryItems = [URLQueryItem(name:"titleId",value:title),URLQueryItem(name:"maxItems",value:"1000")]
            if !continuation.isEmpty { url.queryItems!.append(URLQueryItem(name:"continuationToken",value:continuation)) }
            let data = try await request(url.url!.absoluteString,authorization:account.authorization,version:"3")
            let json = try JSON.object(data)
            guard let rows = json["achievements"] as? [[String:Any]] else { throw LabsError.message("Incomplete reference response.") }
            for row in rows where JSON.string(row["titleId"]) == title && row["unlocked"] as? Bool == true {
                guard let id = UInt32(JSON.string(row["id"])),let score = UInt32(JSON.string(row["gamerscore"])) else { continue }
                let online = row["unlockedOnline"] as? Bool ?? false
                let date = ServiceDates.parse(JSON.string(row["timeUnlocked"]))
                if online && date == nil { continue }
                output.append(["id":id,"titleId":title,"score":score,"unlocked":true,"online":online,"time":online ? (date!.timeIntervalSince1970*1000).rounded() as Any : NSNull()])
            }
            continuation = (json["pagingInfo"] as? [String:Any])?["continuationToken"] as? String ?? ""
            if !continuation.isEmpty { guard continuation != "null",seen.insert(continuation).inserted,seen.count < 100 else { throw LabsError.message("Invalid reference pagination.") } }
            guard output.count <= 5000 else { throw LabsError.message("Too many reference achievements.") }
        } while !continuation.isEmpty
        return output
    }
    public func game(_ title: String, account: Account) async throws -> Game {
        guard JSON.numeric(title) else { throw LabsError.message("Enter a numeric Title ID.") }
        let data = try await request("https://titlehub.xboxlive.com/users/xuid(\(account.xuid))/titles/batch/decoration/TitleHistory,Achievement,detail,scid", authorization:account.authorization, method:"POST", body:["Pfns":NSNull(),"TitleIds":[title]])
        guard let row = (try JSON.object(data)["titles"] as? [[String:Any]])?.first(where: { JSON.string($0["titleId"]) == title }) else { throw LabsError.message("Xbox did not return this title.") }
        return try Game(row)
    }
    public func playedMinutes(_ title: String, account: Account) async throws -> Double? {
        guard JSON.numeric(title) else { throw LabsError.message("Invalid Title ID.") }
        let data = try await request("https://userstats.xboxlive.com/batch", authorization:account.authorization, method:"POST", body:["ArrangeByField":"xuid","Xuids":[account.xuid],"Stats":[["Name":"MinutesPlayed","TitleId":Int64(title) ?? 0]]])
        func find(_ value: Any) -> Double? {
            if let object = value as? [String:Any] {
                if JSON.string(object["name"] ?? object["Name"]).caseInsensitiveCompare("MinutesPlayed") == .orderedSame, let result = Double(JSON.string(object["value"] ?? object["Value"])), result.isFinite, result >= 0 { return result }
                for key in object.keys.sorted() { if let result = find(object[key]!) { return result } }
            } else if let array = value as? [Any] { for item in array { if let result = find(item) { return result } } }
            return nil
        }
        return find(try JSON.object(data))
    }
    public func titleUnlock(_ achievement: Achievement, game: Game, account: Account) async throws {
        guard !game.legacy, !achievement.eventBased, JSON.numeric(game.id), JSON.numeric(achievement.id), UUID(uuidString: achievement.serviceConfigID) != nil else { throw LabsError.message("This achievement cannot use title-based unlocks.") }
        _ = try await request("https://achievements.xboxlive.com/users/xuid(\(account.xuid))/achievements/\(achievement.serviceConfigID)/update", authorization: account.authorization, method: "POST", body: ["action":"progressUpdate", "serviceConfigId":achievement.serviceConfigID, "titleId":game.id, "userId":account.xuid, "achievements":[["id":achievement.id,"percentComplete":"100"]]], headers: ["User-Agent":"XboxServicesAPI/2021.10.20211005.0 c","Signature":"RGFtbklHb3R0YU1ha2VUaGlzU3RyaW5nU3VwZXJMb25nSHVoLkRvbnRFdmVuS25vd1doYXRTaG91bGRCZUhlcmVEcmFmZlN0cmluZw=="])
    }
    public func presence(_ title: String?, account: Account) async throws {
        if let title { guard JSON.numeric(title) else { throw LabsError.message("Enter a numeric Title ID.") } }
        let body: Any? = title.map { ["titles":[["id":$0,"expiration":600,"state":"active","sandbox":"RETAIL"]]] }
        _ = try await request("https://presence-heartbeat.xboxlive.com/users/xuid(\(account.xuid))/devices/current/", authorization: account.authorization, version: "3", method: title == nil ? "DELETE" : "POST", body: body)
    }
    private func statsPath(_ account: Account, scid: String) throws -> String {
        guard JSON.numeric(account.xuid), UUID(uuidString: scid) != nil else { throw LabsError.message("Invalid account or service configuration.") }
        return "https://userstats.xboxlive.com/users/xuid(\(account.xuid))/scids/\(scid)/stats"
    }
    /// Every stat userstats holds for this title, used to discover
    /// title-based stats and to read current values. An account with no
    /// userstats record for the title reads as 404, which is an empty
    /// list (rows show Not confirmed), not a failure.
    public func userStats(scid: String, account: Account) async throws -> [UserStatValue] {
        do {
            let data = try await request(try statsPath(account, scid: scid), authorization: account.authorization, version: "2")
            return try StatsCatalog.parseUserStats(data)
        } catch let error as XboxHTTPFailure where error.status == 404 {
            return []
        }
    }
    /// Current values by title id and stat name through the userstats
    /// batch endpoint, the desktop editor's read path. This bypasses the
    /// service config id entirely, so it still answers when the catalog
    /// SCID is a placeholder.
    public func userStatsBatch(titleId: String, names: [String], account: Account) async throws -> [UserStatValue] {
        guard JSON.numeric(titleId), JSON.numeric(account.xuid) else { throw LabsError.message("Invalid title or account.") }
        let wanted = Array(Set(names.filter { !$0.isEmpty && $0.count <= 256 })).sorted().prefix(200)
        guard !wanted.isEmpty else { return [] }
        let body: [String: Any] = ["ArrangeByField": "xuid", "Xuids": [account.xuid],
            "Stats": wanted.map { ["Name": $0, "TitleId": Int64(titleId) ?? 0] as [String: Any] }]
        do {
            let data = try await request("https://userstats.xboxlive.com/batch", authorization: account.authorization, version: "2", method: "POST", body: body)
            return try StatsCatalog.parseUserStats(data)
        } catch let error as XboxHTTPFailure where error.status == 404 {
            return []
        }
    }
    /// Profile-visible stats and the live service config id from TitleHub
    /// decorations, as the desktop editor reads them. This is the same
    /// data the Xbox profile Stats tab shows.
    public func titleHubStats(titleId: String, account: Account) async throws -> (values: [UserStatValue], serviceConfigId: String?) {
        guard JSON.numeric(titleId), JSON.numeric(account.xuid) else { throw LabsError.message("Invalid title or account.") }
        let url = "https://titlehub.xboxlive.com/users/xuid(\(account.xuid))/titles/batch/decoration/GamePass,TitleHistory,Achievement,Stats,detail,scid,alternateTitleId,titleRecord"
        let data = try await request(url, authorization: account.authorization, version: "2", method: "POST",
                                     body: ["Pfns": NSNull(), "TitleIds": [titleId]])
        return try StatsCatalog.parseTitleHubStats(data, titleId: titleId)
    }
    /// One stat's current value and revision. A stat that was never set
    /// reads as 404, which is a previous revision of zero, not a failure.
    public func userStat(name: String, scid: String, account: Account) async throws -> (value: String?, revision: Int64) {
        var allowed = CharacterSet.alphanumerics; allowed.insert(charactersIn: "-._~")
        guard let encoded = name.addingPercentEncoding(withAllowedCharacters: allowed), !encoded.isEmpty else { throw LabsError.message("Invalid stat name.") }
        do {
            let data = try await request(try statsPath(account, scid: scid) + "/\(encoded)?include=value,metadata", authorization: account.authorization, version: "2")
            return try StatsCatalog.parseUserStat(data, name: name)
        } catch let error as XboxHTTPFailure where error.status == 404 {
            return (nil, 0)
        }
    }
    /// Title-based stat write: read the current revision, PATCH statswrite,
    /// then read back. Returns the observed value and whether it already
    /// matches; an accepted write may not be visible immediately.
    public func writeTitleStat(name: String, value: StatTypedValue, scid: String, account: Account) async throws -> (observed: String?, verified: Bool) {
        guard UUID(uuidString: scid) != nil, JSON.numeric(account.xuid) else { throw LabsError.message("Invalid account or service configuration.") }
        let current = try await userStat(name: name, scid: scid, account: account)
        let body = StatsCatalog.titleWriteBody(name: name, value: value, previousRevision: current.revision)
        _ = try await request("https://statswrite.xboxlive.com/stats/users/\(account.xuid)/scids/\(scid)", authorization: account.authorization, version: "4", method: "PATCH", body: body)
        let readback = try? await userStat(name: name, scid: scid, account: account)
        let observed = readback?.value
        return (observed, observed.map { value.matches(observed: $0) } ?? false)
    }
    public func sendEvent(_ payload: String, account: Account, route: CollectorRoute = .windows) async throws {
        let token = try Tokens.normalize(account.eventToken, event: true)
        var r = URLRequest(url:route.url)
        r.httpMethod = "POST"; r.timeoutInterval = 45
        // One JSON record per line; never transmit pretty-printed template lines.
        r.httpBody = try JSON.data(JSON.object(Data(payload.utf8)))
        let redacted = account.authorization.replacingOccurrences(of: #"(?i)x=[^;]+;"#, with: "x=-;", options: .regularExpression)
        let headers = ["Content-Type":"application/x-json-stream; charset=utf-8", "Accept":"application/json", "User-Agent":"MSDW", "reliability-mode":"standard", "Client-Id":"NO_AUTH", "client-version":"EUTC-Windows-C++-no-10.0.22621.3296.amd64fre.ni_release.220506-1250-no", "apikey":"0890af88a9ed4cc886a14f5e174a2827-9de66c5e-f867-43a8-a7b8-e0ddd481cca4-7548,95c1f21d6cb047a09e7b423c1cb2222e-9965f07b-54fa-498e-9727-9e8d24dec39e-7027", "authxtoken":redacted, "tickets":"\"1\"=\"\(token)\""]
        headers.forEach { r.setValue($1, forHTTPHeaderField: $0) }

        let (data, response) = try await transfer(r); try Self.check(response, data:data, event: true,endpoint:route.url.host!); try Self.validateCollector(data)
    }
    public static func validateCollector(_ data: Data) throws {
        guard !data.isEmpty else { return }
        guard data.count <= 65536 else { throw LabsError.message("Collector acknowledgement could not be checked.") }
        guard let j = try? JSON.object(data) else { throw LabsError.message("Unrecognised collector acknowledgement; refresh to verify progress.") }
        let failure = j["TokenCrackingFailure"]
        let badToken = failure != nil && !(failure is NSNull) && (failure as? Bool != false)
        let explicit = (j["efi"] as? [String: Any] ?? [:]).values.contains { ($0 as? String) == "all" || (($0 as? [Any])?.isEmpty == false) }
        if badToken || explicit || (j["rej"] as? Int ?? 0) > 0 || (j["acc"] as? Int) == 0 { throw LabsError.message("Collector rejected the event. Refresh your token or check the mapping; no unlock is confirmed.") }
    }
}

public struct XboxHTTPFailure: LocalizedError {
    public let status: Int
    public let endpoint: String
    public let message: String
    public let serverCode: String?
    public let xboxErrorCode: String?
    public let correlation: String?
    public let responseBody: String?
    public var errorDescription: String? { message }
    public var diagnostic: String {
        "HTTP \(status) · \(endpoint)" + (serverCode.map { "\nServer code: " + $0 } ?? "\nNo structured server error code supplied.") + (xboxErrorCode.map { "\nXbox error header: " + $0 } ?? "") + (correlation.map { "\nCorrelation: " + $0 } ?? "") + (responseBody.map { "\nResponse: " + $0 } ?? "")
    }
    init(status: Int, endpoint: String, message: String, response: HTTPURLResponse, data: Data) {
        self.status = status; self.endpoint = endpoint; self.message = message
        func safeCode(_ value: String?) -> String? {
            guard let value, !value.isEmpty, value.utf8.count <= 64, value.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || [45,95,46].contains($0) }) else { return nil }; return value
        }
        let json = data.count <= 65536 ? (try? JSON.object(data)) : nil
        let error = json?["error"] as? [String:Any]
        serverCode = safeCode(response.value(forHTTPHeaderField:"x-xbl-error-code")) ?? safeCode(JSON.string(json?["XErr"] ?? json?["code"] ?? json?["errorCode"] ?? error?["code"]))
        if let value=response.value(forHTTPHeaderField:"x-err"),value.utf8.count<=20,value.range(of:#"^(?:[0-9]{1,20}|0[xX][0-9A-Fa-f]{1,8})$"#,options:.regularExpression) != nil { xboxErrorCode=value } else { xboxErrorCode=nil }
        let header = response.value(forHTTPHeaderField:"x-ms-request-id") ?? response.value(forHTTPHeaderField:"ms-cv")
        if let header, header.count <= 128, header.range(of:#"^[A-Za-z0-9+/.=_-]+$"#,options:.regularExpression) != nil { correlation = header } else { correlation = nil }
        // Short server body for Diagnostics only; never shown in alerts.
        // Token-shaped runs are redacted before it can be copied anywhere.
        if !data.isEmpty, data.count <= 65536, let text = String(data: data, encoding: .utf8) {
            var clean = text.replacingOccurrences(of: #"(?i)(xbl3\.0|bearer)\s+\S+"#, with: "$1 -", options: .regularExpression)
            clean = clean.replacingOccurrences(of: #"[A-Za-z0-9_+/=-]{80,}"#, with: "-", options: .regularExpression)
            clean = clean.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
            responseBody = clean.isEmpty ? nil : String(clean.prefix(500))
        } else { responseBody = nil }
    }
}

