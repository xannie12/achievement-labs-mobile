import XCTest
import CryptoKit
@testable import LabsMobileCore

final class StatsCatalogTests: XCTestCase {
    private static let scid = "0ae30100-050e-4005-b0ce-ffa83c54c2a7"
    private static let template = #"{"ver":"4.0","name":"REPLACEEVENTNAME","time":"REPLACETIME","ext":{"utc":{"seq":REPLACESEQ},"user":{"localId":"m:REPLACEXUID"},"metadata":REPLACEMETADATA},"data":REPLACEDATA}"#
    private func bundleData(mode: String = "EventBased") throws -> Data {
        let dataReplacement = #"{"baseType":"Microsoft.XboxLive.InGame","baseData":{"name":"BMStatRuleSum","serviceConfigId":"\#(Self.scid)","playerSessionId":"REPLACESESSIONGUID","titleId":"1012187815","userId":"REPLACEXUID","ver":1,"properties":{},"measurements":{"AchievementID":"STATPAYLOADINPUT"}}}"#
        let stat: [String: Any] = [
            "Type": "Integer", "PayloadField": "AchievementID", "SuggestedValue": 22,
            "DisplayName": "Total\n Enemies Killed [AchievementID]",
            "Request1": [
                "EventName": ["ReplacementType": "Replace", "Target": "REPLACEEVENTNAME", "Replacement": "BMStatRuleSum"],
                "Metadata": ["ReplacementType": "Replace", "Target": "REPLACEMETADATA", "Replacement": #"{"policies":0}"#],
                "Data": ["ReplacementType": "Replace", "Target": "REPLACEDATA", "Replacement": dataReplacement],
            ],
        ]
        return try JSON.data([
            "titleId": "1012187815", "revision": 16, "data": NSNull(), "template": Self.template,
            "stats": ["TitleName": "Syndrome", "ServiceConfigId": Self.scid, "StatsMode": mode,
                      "Stats": ["BMStatRuleSum.AchievementID.22": stat], "StatTemplate": Self.template],
        ])
    }
    private func entry(for data: Data) -> StatsManifestEntry {
        let sha = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        return StatsManifestEntry(name: "Syndrome", path: "titles/1012187815.\(sha.prefix(12)).json", sha256: sha, size: data.count, revision: 16)
    }

    func testAllowedStatsCatalogURLs() {
        XCTAssertTrue(CatalogFeed.allowed(StatsCatalog.manifestURL))
        XCTAssertTrue(CatalogFeed.allowed(StatsCatalog.signatureURL))
        XCTAssertTrue(CatalogFeed.allowed(URL(string: StatsCatalog.base + "titles/1012187815.0123456789ab.json")!))
        XCTAssertFalse(CatalogFeed.allowed(URL(string: StatsCatalog.base + "titles/1012187815.json")!))
        XCTAssertFalse(CatalogFeed.allowed(URL(string: StatsCatalog.base + "manifest.json?x=1")!))
        XCTAssertFalse(CatalogFeed.allowed(URL(string: "https://example.com/mobile-catalog/v1/manifest.json")!))
        XCTAssertTrue(CatalogFeed.allowed(CatalogFeed.index))
    }

    func testSignedManifestAndBundleVerification() throws {
        let key = P256.Signing.PrivateKey()
        CatalogFeed.publicKey = key.publicKey.derRepresentation.base64EncodedString()
        defer { CatalogFeed.publicKey = CatalogFeed.releaseKey }
        let bundle = try bundleData()
        let manifestEntry = entry(for: bundle)
        let manifestData = try JSON.data([
            "schema": 1, "revision": 21, "generatedUtc": "2026-12-13T16:37:11Z",
            "titles": ["1012187815": ["name": "Syndrome (titles copy)", "path": manifestEntry.path!, "sha256": manifestEntry.sha256!, "size": manifestEntry.size!, "revision": 16],
                       "267695549": ["name": "Fortnite", "path": "titles/267695549.0123456789ab.json", "sha256": String(repeating: "0123456789ab", count: 5) + "0123", "size": 1024, "revision": 16]],
            "statsTitles": ["1012187815": ["name": "Syndrome", "path": manifestEntry.path!, "sha256": manifestEntry.sha256!, "size": manifestEntry.size!, "revision": 16]],
        ])
        let signature = Data((try key.signature(for: manifestData).rawRepresentation.base64EncodedString() + "\n").utf8)
        let manifest = try StatsCatalog.manifest(manifestData, signature: signature, minimumRevision: 21)
        XCTAssertEqual(manifest.statsTitles["1012187815"]?.path, manifestEntry.path)
        // Stats in the titles section are found too, and a duplicate id
        // keeps its statsTitles entry.
        XCTAssertEqual(manifest.entries["267695549"]?.name, "Fortnite")
        XCTAssertEqual(manifest.entries["1012187815"]?.name, "Syndrome")
        XCTAssertEqual(manifest.entries.count, 2)
        XCTAssertThrowsError(try StatsCatalog.manifest(manifestData, signature: signature, minimumRevision: 22))
        var tampered = manifestData; tampered[tampered.count - 2] ^= 1
        XCTAssertThrowsError(try StatsCatalog.manifest(tampered, signature: signature, minimumRevision: 0))

        let parsed = try StatsCatalog.bundle("1012187815", entry: manifestEntry, data: bundle)
        XCTAssertEqual(parsed.serviceConfigId, Self.scid)
        XCTAssertEqual(parsed.writeMode, .event)
        XCTAssertEqual(parsed.stats.first?.displayName, "Total Enemies Killed [AchievementID]")
        XCTAssertEqual(parsed.stats.first?.suggestedValue, "22")
        XCTAssertThrowsError(try StatsCatalog.bundle("1012187815", entry: manifestEntry, data: Data(bundle.dropLast())))
        XCTAssertThrowsError(try StatsCatalog.parseBundle("7", data: bundle))
    }

    func testEventPayloadSubstitutesTypedValueAfterBuild() throws {
        let data = try bundleData()
        let bundle = try StatsCatalog.bundle("1012187815", entry: entry(for: data), data: data)
        let stat = try XCTUnwrap(bundle.stats.first)
        let bodies = try StatsCatalog.payloads(bundle: bundle, stat: stat, value: .integer(22), rawInput: "22", xuid: "123", date: Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertEqual(bodies.count, 1)
        XCTAssertFalse(bodies[0].contains("REPLACE"))
        XCTAssertFalse(bodies[0].contains("STATPAYLOADINPUT"))
        let event = try JSON.object(Data(bodies[0].utf8))
        XCTAssertEqual(event["name"] as? String, "BMStatRuleSum")
        let base = (event["data"] as! [String: Any])["baseData"] as! [String: Any]
        XCTAssertEqual(base["titleId"] as? String, "1012187815")
        let measurements = base["measurements"] as! [String: Any]
        XCTAssertEqual((measurements["AchievementID"] as? NSNumber)?.intValue, 22)
        XCTAssertTrue(bodies[0].contains(#""AchievementID":22"#))
        XCTAssertEqual(base["name"] as? String, "BMStatRuleSum")
        let metadata = (event["ext"] as! [String: Any])["metadata"] as! [String: Any]
        XCTAssertEqual((metadata["policies"] as? NSNumber)?.intValue, 0)
        let schema = ((metadata["f"] as! [String: Any])["baseData"] as! [String: Any])["f"] as! [String: Any]
        let schemaFields = (schema["measurements"] as! [String: Any])["f"] as! [String: Any]
        XCTAssertEqual((schemaFields["AchievementID"] as? NSNumber)?.intValue, 4)
    }

    func testMetadataFieldSchema() {
        // 1001 Spikes discriminating test case: bare NumDeaths event,
        // measurements Value, metadata f schema present.
        let schema = StatsCatalog.metadataFieldSchema(
            base: ["name": "NumDeaths", "properties": [String: Any](), "measurements": ["Value": 7]],
            value: .integer(7))
        let sections = (schema?["baseData"] as? [String: Any])?["f"] as? [String: Any]
        let fields = (sections?["measurements"] as? [String: Any])?["f"] as? [String: Any]
        XCTAssertEqual((fields?["Value"] as? NSNumber)?.intValue, 4)
        XCTAssertNil(sections?["properties"])
        let propertySchema = StatsCatalog.metadataFieldSchema(
            base: ["properties": ["Value": "390152200"], "measurements": [String: Any]()],
            value: .string("390152200"))
        let propertySections = (propertySchema?["baseData"] as? [String: Any])?["f"] as? [String: Any]
        let propertyFields = (propertySections?["properties"] as? [String: Any])?["f"] as? [String: Any]
        XCTAssertEqual((propertyFields?["Value"] as? NSNumber)?.intValue, 4)
        XCTAssertNil(StatsCatalog.metadataFieldSchema(base: [:], value: .integer(1)))
    }

    func testTitleBasedModeAndEmptyStatsDiscovery() throws {
        let titleData = try bundleData(mode: "TitleBased")
        let titleBundle = try StatsCatalog.bundle("1012187815", entry: entry(for: titleData), data: titleData)
        XCTAssertEqual(titleBundle.writeMode, .title)
        let empty = try JSON.data([
            "titleId": "1003487612", "revision": 16, "template": Self.template,
            "stats": ["TitleName": "Korgan", "ServiceConfigId": Self.scid, "StatsMode": "Event", "Stats": [String: Any]()],
        ])
        let emptyBundle = try StatsCatalog.parseBundle("1003487612", data: empty)
        XCTAssertEqual(emptyBundle.writeMode, .title)
    }

    func testTypedValueParsing() throws {
        XCTAssertEqual(try StatTypedValue.parse(" 42 ", type: .integer), .integer(42))
        XCTAssertThrowsError(try StatTypedValue.parse("4.2", type: .integer))
        XCTAssertThrowsError(try StatTypedValue.parse("99999999999999999999", type: .integer))
        XCTAssertEqual(try StatTypedValue.parse("4.25", type: .double), .double(4.25))
        XCTAssertEqual(try StatTypedValue.parse("2", type: .double).jsonLiteral, "2.0")
        XCTAssertThrowsError(try StatTypedValue.parse("nan", type: .double))
        XCTAssertThrowsError(try StatTypedValue.parse("inf", type: .double))
        XCTAssertEqual(try StatTypedValue.parse("True", type: .boolean), .boolean(true))
        XCTAssertThrowsError(try StatTypedValue.parse("yes", type: .boolean))
        XCTAssertEqual(try StatTypedValue.parse("a \"quoted\" value", type: .string).jsonLiteral, #""a \"quoted\" value""#)
        XCTAssertEqual(try StatTypedValue.parse("7", type: .unknown, current: "3"), .integer(7))
        XCTAssertEqual(try StatTypedValue.parse("7.5", type: .unknown, current: "3.5"), .double(7.5))
        XCTAssertThrowsError(try StatTypedValue.parse("  ", type: .string))
        XCTAssertTrue(StatTypedValue.integer(22).matches(observed: "22"))
        XCTAssertTrue(StatTypedValue.double(2).matches(observed: "2.0"))
        XCTAssertTrue(StatTypedValue.boolean(true).matches(observed: "True"))
        XCTAssertFalse(StatTypedValue.boolean(true).matches(observed: "false"))
    }

    func testUserStatsParsingAndRevision() throws {
        let list = Data(#"{"stats":[{"name":"MinutesPlayed","value":120,"type":"Integer"},{"name":"BestScore","properties":{"value":"9.5"}},{"name":"minutesplayed","value":999},{"name":"Unlocked","value":true}]}"#.utf8)
        let parsed = try StatsCatalog.parseUserStats(list)
        XCTAssertEqual(parsed.map(\.name), ["BestScore", "MinutesPlayed", "Unlocked"])
        XCTAssertEqual(parsed.first { $0.name == "MinutesPlayed" }?.value, "120")
        XCTAssertEqual(parsed.first { $0.name == "Unlocked" }?.value, "true")
        let single = Data(#"{"name":"BestScore","value":"9.5","metadata":{"revision":41}}"#.utf8)
        let read = try StatsCatalog.parseUserStat(single, name: "bestscore")
        XCTAssertEqual(read.value, "9.5")
        XCTAssertEqual(read.revision, 41)
    }

    func testRealShapedSourcesMatchGtaStats() throws {
        // Batch endpoint shape (statListsCollection), TitleHub profile
        // stats shape (statName/displayValue + display labels), and the
        // dictionary-shaped section, against GTA catalog definitions.
        let batch = Data(#"{"statListsCollection":[{"xuid":"123","stats":[{"name":"HighestRankMP","scid":"00000000-0000-0000-0000-000069ff73ad","titleId":1778348973,"type":"Integer","value":120},{"name":"MPPLYTOTALEVC","titleId":1778348973,"type":"String","value":"390152196"}]}]}"#.utf8)
        let hub = Data(#"{"titles":[{"titleId":"1778348973","scid":{"scid":"11111111-2222-3333-4444-555555555555"},"stats":[{"statName":"Arch Enemy In GTA Online","displayValue":"ST4NCEH4RRY"},{"statisticName":"Playing Time In GTA Online","currentValue":"21d 13h 52m 56"}]}]}"#.utf8)
        let dict = Data(#"{"stats":{"title":{"ARCHENEMY":{"value":"ST4NCEH4RRY"},"STARSATTAINED":0}}}"#.utf8)
        let batchValues = try StatsCatalog.parseUserStats(batch)
        let hubParsed = try StatsCatalog.parseTitleHubStats(hub, titleId: "1778348973")
        XCTAssertEqual(hubParsed.serviceConfigId, "11111111-2222-3333-4444-555555555555")
        let all = batchValues + hubParsed.values + (try StatsCatalog.parseUserStats(dict))
        func definition(_ name: String, _ display: String) -> StatDefinition {
            StatDefinition(name: name, displayName: display, type: .unknown)
        }
        XCTAssertEqual(StatsCatalog.currentValue(for: definition("HighestRankMP", "Character Rank In GTA Online [Rank]"), in: all), "120")
        XCTAssertEqual(StatsCatalog.currentValue(for: definition("MPPLYTOTALEVC", "Total Cash Earned In GTA Online [Value]"), in: all), "390152196")
        XCTAssertEqual(StatsCatalog.currentValue(for: definition("ARCHENEMY", "Arch Enemy In GTA Online [Value]"), in: all), "ST4NCEH4RRY")
        XCTAssertEqual(StatsCatalog.currentValue(for: definition("MPPLAYINGTIME", "Playing Time In GTA Online [Value]"), in: all), "21d 13h 52m 56")
        XCTAssertEqual(StatsCatalog.currentValue(for: definition("STARSATTAINED", "Stars Attained In GTA V [Value]"), in: all), "0")
        XCTAssertNil(StatsCatalog.currentValue(for: definition("TOTALCASHEARNED", "Total Cash Earned In GTA V [Value]"), in: all))
    }

    func testSubmittedValuePendingUntilXboxConfirms() {
        let definition = StatDefinition(name: "CollectionBookProgress", displayName: "Collection Book Progress", type: .integer)
        var row = StatEditorRow(titleId: "267695549", definition: definition, currentValue: nil, mode: .event,
                                serviceConfigId: Self.scid, submittedValue: "2", submittedAt: Date(timeIntervalSince1970: 100))
        XCTAssertEqual(row.pendingSubmittedValue, "2")
        row.currentValue = "1"
        XCTAssertEqual(row.pendingSubmittedValue, "2")
        row.currentValue = "2"
        XCTAssertNil(row.pendingSubmittedValue)
        XCTAssertTrue(StatEditorRow.submitted("2.0", type: .double, matches: "2"))
        XCTAssertTrue(StatEditorRow.submitted("true", type: .boolean, matches: "True"))
        XCTAssertFalse(StatEditorRow.submitted("2", type: .integer, matches: "3"))
    }

    func testTitleWriteBody() throws {
        let body = StatsCatalog.titleWriteBody(name: "BestScore", value: .double(9.5), previousRevision: 41, now: Date(timeIntervalSince1970: 100))
        XCTAssertEqual(body["$schema"] as? String, "http://stats.xboxlive.com/2017-1/schema#")
        XCTAssertEqual((body["previousRevision"] as? NSNumber)?.int64Value, 41)
        XCTAssertEqual((body["revision"] as? NSNumber)?.int64Value, 100)
        let title = (body["stats"] as! [String: Any])["title"] as! [String: Any]
        XCTAssertEqual((title["BestScore"] as! [String: Any])["value"] as? String, "9.5")
        let later = StatsCatalog.titleWriteBody(name: "BestScore", value: .integer(3), previousRevision: 41, now: Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertEqual((later["revision"] as? NSNumber)?.int64Value, 1_700_000_000)
    }
}
