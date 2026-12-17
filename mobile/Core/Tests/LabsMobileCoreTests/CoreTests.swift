import XCTest
@testable import LabsMobileCore

final class CoreTests: XCTestCase {
    func testBrowserCallbackValidation() throws {
        let login = BrowserLogin()
        let query = URLComponents(url: login.startURL, resolvingAgainstBaseURL: false)!.queryItems!
        let state = query.first { $0.name == "state" }!.value!
        let callback = "https://login.live.com/oauth20_desktop.srf?state=\(state)&code=synthetic"
        XCTAssertEqual(try BrowserLogin.validateRedirect(callback, state: state), "synthetic")
        for value in [callback + "&code=other", callback + "&state=other", callback + "&error=denied", callback.replacingOccurrences(of: "https:", with: "http:"), callback.replacingOccurrences(of: "login.live.com", with: "example.com"), callback + "#fragment"] {
            XCTAssertThrowsError(try BrowserLogin.validateRedirect(value, state: state))
        }
        XCTAssertThrowsError(try BrowserLogin.validateRedirect(callback, state: "different"))
    }

    func testTokenNormalizationAndExpiry() throws {
        XCTAssertEqual(try Tokens.normalize("tickets: \"1\"=\"x:XBL3.0 x=synthetic;opaque\"", event: true), "x:XBL3.0 x=synthetic;opaque")
        XCTAssertEqual(try Tokens.normalize("\"XBL3.0 x=abc-123;opaque\"", event: false), "XBL3.0 x=abc-123;opaque")
        XCTAssertThrowsError(try Tokens.normalize("XBL3.0 x=1;secret\r\nOther: value", event: true))
        XCTAssertThrowsError(try Tokens.normalize("not a token", event: true))
        let expired = Data("{\"exp\":1}".utf8).base64EncodedString().replacingOccurrences(of:"=",with:"")
        XCTAssertThrowsError(try Tokens.normalize("x:XBL3.0 x=123;e30.\(expired).sig", event: true))
        XCTAssertNoThrow(try Tokens.normalize("x:XBL3.0 x=123;a.b.c.d.e", event: true))
    }
    func testTokenClaimsLineShowsOnlySafeClaims() throws {
        let line = Tokens.claimsLine(authorization: "XBL3.0 x=hash;eyJhbGciOiAibm9uZSJ9.eyJzYngiOiAiUkVUQUlMIiwgImV4cCI6IDE4OTM0NTYwMDAsICJ4ZGkiOiB7ImR0eSI6ICJpT1MiLCAiZHZyIjogIjAuMC4wIn0sICJ4dGkiOiB7InRpZCI6IDEyMzQ1fSwgInh1aSI6IFt7InhpZCI6ICI5OTkiLCAidWhzIjogInNlY3JldCJ9XX0.sig", profile: "Xbox iOS")
        XCTAssertTrue(line.contains("profile Xbox iOS")); XCTAssertTrue(line.contains("sbx RETAIL"))
        XCTAssertTrue(line.contains("tid 12345")); XCTAssertTrue(line.contains("device iOS 0.0.0"))
        XCTAssertFalse(line.contains("secret")); XCTAssertFalse(line.contains("999")); XCTAssertFalse(line.contains("hash"))
        XCTAssertTrue(Tokens.claimsLine(authorization: "XBL3.0 x=hash;opaque", profile: "Xbox desktop").contains("sbx absent"))
    }
    func testCollectorRejection() throws {
        for response in [#"{"acc":0}"#, #"{"acc":1,"rej":1}"#, #"{"efi":{"0":"all"}}"#, #"{"TokenCrackingFailure":true}"#, #"{"efi":{"0":[1]}}"#] {
            XCTAssertThrowsError(try XboxService.validateCollector(Data(response.utf8)))
        }
        XCTAssertNoThrow(try XboxService.validateCollector(Data(#"{"acc":1,"rej":0,"TokenCrackingFailure":false}"#.utf8)))
    }
    func testPayloadIdentityAndMissingTargets() throws {
        let template = #"{"name":"Unlock","data":{"baseData":{"titleId":"7","serviceConfigId":"00000000-0000-0000-0000-000000000001","xuid":"REPLACEXUID","id":REPLACEID}}}"#
        let op = Replacement(target:"REPLACEID",value:"9")
        let payload = try Catalogue.build(template:template,requests:[[op]],title:"7",xuid:"123")
        XCTAssertEqual(payload.count,1)
        XCTAssertTrue(payload[0].contains("123"))
        XCTAssertThrowsError(try Catalogue.build(template:template,requests:[[op]],title:"8",xuid:"123"))
        XCTAssertThrowsError(try Catalogue.build(template:template,requests:[[Replacement(target:"MISSING",value:"1")]],title:"7",xuid:"123"))
        XCTAssertThrowsError(try Catalogue.build(template:template,requests:[[op]],title:"7",xuid:"injected"))
    }
    func testLoopRecipeSendsTotalCountWithFreshSequence() throws {
        let template = #"{"name":"Unlock","seq":REPLACESEQ,"data":{"baseData":{"titleId":"7","serviceConfigId":"00000000-0000-0000-0000-000000000001","xuid":"REPLACEXUID","id":REPLACEID}}}"#
        let op = Replacement(target:"REPLACEID",value:"9")
        let date = Date(timeIntervalSince1970:1_700_000_000)
        XCTAssertEqual(try Catalogue.build(template:template,requests:[[op]],title:"7",xuid:"123",date:date).count,1)
        let looped = try Catalogue.build(template:template,requests:[[op]],loop:3,title:"7",xuid:"123",date:date)
        XCTAssertEqual(looped.count,3)
        XCTAssertTrue(looped[0].contains(#""seq":1700000000000"#))
        XCTAssertTrue(looped[2].contains(#""seq":1700000000002"#))
        // Soda Drinker Pro achievement 8 needs Loop 1323, under the 2,000 cap.
        XCTAssertEqual(try Catalogue.build(template:template,requests:[[op]],loop:1323,title:"7",xuid:"123",date:date).count,1323)
        XCTAssertThrowsError(try Catalogue.build(template:template,requests:[[op]],loop:0,title:"7",xuid:"123",date:date))
        XCTAssertThrowsError(try Catalogue.build(template:template,requests:[[op]],loop:2001,title:"7",xuid:"123",date:date))
        XCTAssertThrowsError(try Catalogue.build(template:template,requests:[[op],[op]],loop:1001,title:"7",xuid:"123",date:date))
    }
    func testUnderConstructionLabelPresentAndAbsent() throws {
        let flagged = try JSONDecoder().decode(CatalogEntry.self,from:Data(#"{"name":"X","classification":"Partially supported","count":1,"reason":null,"underConstruction":true}"#.utf8))
        XCTAssertEqual(flagged.underConstruction,true)
        let plain = try JSONDecoder().decode(CatalogEntry.self,from:Data(#"{"name":"X","classification":"Partially supported","count":1,"reason":null}"#.utf8))
        XCTAssertNil(plain.underConstruction)
        XCTAssertEqual(MappingStatus(count:1,classification:"Partially supported",reason:nil,underConstruction:true).displayClassification,"Under Construction")
        XCTAssertEqual(MappingStatus(count:1,classification:"Partially supported",reason:nil).displayClassification,"Partially supported")
    }
    func testPayloadBuildStampsChosenDate() throws {
        let template = #"{"name":"Unlock","time":"REPLACETIME","seq":REPLACESEQ,"data":{"baseData":{"titleId":"7","serviceConfigId":"00000000-0000-0000-0000-000000000001","xuid":"REPLACEXUID","id":REPLACEID}}}"#
        let date = Date(timeIntervalSince1970:1_700_000_000)
        let payload = try Catalogue.build(template:template,requests:[[Replacement(target:"REPLACEID",value:"9")]],title:"7",xuid:"123",date:date)
        XCTAssertEqual(payload.count,1)
        XCTAssertTrue(payload[0].contains(#""time":"2023-11-14T22:13:20.000Z""#))
        XCTAssertTrue(payload[0].contains(#""seq":1700000000000"#))
    }
    func testUnknownCountsDoNotProveCompletion() throws {
        let unknown = try Game(["titleId":"7","name":"Test","achievement":["currentAchievements":0,"totalAchievements":0]])
        XCTAssertFalse(unknown.complete)
        let complete = try Game(["titleId":"7","achievement":["currentAchievements":2,"totalAchievements":2]])
        XCTAssertTrue(complete.complete)
        XCTAssertNil(unknown.completionPercent)
        let scored = try Game(["titleId":"7","achievement":["currentAchievements":1,"totalAchievements":4,"currentGamerscore":250,"totalGamerscore":1000]])
        XCTAssertEqual(scored.completionPercent, 25)
        XCTAssertEqual(scored.currentGamerscore, 250)
        XCTAssertEqual(scored.totalGamerscore, 1000)
        XCTAssertNil(complete.currentGamerscore)
        XCTAssertEqual(Playtime.text(hours: 0), "0m")
        XCTAssertEqual(Playtime.text(hours: 0.75), "45m")
        XCTAssertEqual(Playtime.text(hours: 12.5), "12h 30m")
        XCTAssertEqual(Playtime.text(hours: 3), "3h")
    }
    func testLegacyParsingAndEventRequirement() throws {
        let legacy = try Achievement(["id":7,"name":"Test","unlocked":true,"gamerscore":20],legacy:true)
        XCTAssertTrue(legacy.unlocked); XCTAssertEqual(legacy.score,"20")
        let modern = try Achievement(["id":"7","name":"Test","progression":["requirements":[["id":"00000000-0000-0000-0000-000000000001"]]]])
        XCTAssertTrue(modern.eventBased)
    }
    /// CI downloads the published signed index and a sample of title files (LABS_CATALOG_V2) and the bundled packs,
    /// hubs and totals (LABS_CATALOGUE). Every check runs against the real release key.
    func testPublishedCatalog() async throws {
        guard let packs = ProcessInfo.processInfo.environment["LABS_CATALOGUE"], let published = ProcessInfo.processInfo.environment["LABS_CATALOG_V2"] else { throw XCTSkip("Set LABS_CATALOGUE and LABS_CATALOG_V2 for published catalog checks.") }
        let v2 = URL(fileURLWithPath:published)
        let storage = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString); defer { try? FileManager.default.removeItem(at:storage) }
        let c = try Catalogue(folder:URL(fileURLWithPath:packs),storage:storage)
        XCTAssertTrue(c.isEmpty); XCTAssertThrowsError(try c.recipes("2154930"))
        XCTAssertGreaterThan(try c.install(Data(contentsOf:v2.appendingPathComponent("index.json")),signature:Data(contentsOf:v2.appendingPathComponent("index.json.sig"))),500)
        let fetch: (URL, Int) async throws -> Data = { url, limit in
            XCTAssertTrue(CatalogFeed.allowed(url))
            let data = try Data(contentsOf:v2.appendingPathComponent(String(url.path.dropFirst(CatalogFeed.root.count)))); XCTAssertLessThanOrEqual(data.count,limit); return data
        }
        for title in ["796798669","125965001"] { XCTAssertNotNil(c.index[title]?.reason); try await c.prepare(title,fetch:fetch); XCTAssertThrowsError(try c.recipes(title)) }
        // Minecraft: Xbox One Edition (mobile #11) uses the same catalog recipes as desktop once the catalog lifts its old mobile block.
        if c.index["345903534"]?.reason == nil { try await c.prepare("345903534",fetch:fetch); XCTAssertEqual(try c.recipes("345903534").recipes.count,87) }
        else { XCTAssertThrowsError(try c.recipes("345903534")) }
        for (title, expected) in [("1766089184", 49), ("515050978", 200), ("2154930", 50)] {
            XCTAssertNil(c.index[title]?.reason)
            try await c.prepare(title,fetch:fetch)
            XCTAssertEqual(try c.recipes(title).recipes.count, expected)
        }
        // CoD MWR: the catalog's legacy IDs reach mobile keyed by the reviewed Xbox IDs.
        let mwr = try c.recipes("2154930").recipes
        XCTAssertNil(mwr["43"]); XCTAssertNotNil(mwr["1"])
        let first = try c.payloads(title:"2154930",achievement:"1",xuid:"0")
        let event = try JSON.object(Data(first[0].utf8))
        let base = (event["data"] as! [String:Any])["baseData"] as! [String:Any]
        XCTAssertEqual((base["properties"] as! [String:Any])["ID"] as? String,"1")
        var count = 0
        for title in ["1766089184","515050978","2154930"] {
            for id in try c.recipes(title).recipes.keys {
                let bodies = try c.payloads(title:title,achievement:id,xuid:"0")
                XCTAssertFalse(bodies.isEmpty)
                for body in bodies { XCTAssertFalse(body.contains("\n")); XCTAssertFalse(body.contains("\r")) }
                count += 1
            }
        }
        XCTAssertEqual(count,299)
        // A restart verifies the cached index again and serves the downloaded titles offline.
        let restarted = try Catalogue(folder:URL(fileURLWithPath:packs),storage:storage)
        XCTAssertEqual(restarted.revision,c.revision)
        try await restarted.prepare("2154930") { _, _ in throw LabsError.message("offline") }
        XCTAssertEqual(try restarted.recipes("2154930").recipes.count,50)
    }
}

