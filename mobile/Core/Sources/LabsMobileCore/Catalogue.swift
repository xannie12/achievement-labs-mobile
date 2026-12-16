import Foundation

public struct MappingStatus: Codable {
    public var count: Int; public var classification: String; public var reason: String?
    public var underConstruction: Bool = false
    /// Upstream Under Construction label (catalog PR #23): warning instead of plain Partially Supported.
    public var displayClassification: String { underConstruction ? "Under Construction" : classification }
}
public struct Replacement: Codable { public let target: String; public let value: String }
public struct MobileRecipes: Codable {
    public let recipes: [String: [[Replacement]]]
    /// Optional per-achievement Loop count (upstream catalog format): total sends of the request list.
    public let loops: [String: Int]?
    public init(recipes: [String: [[Replacement]]], loops: [String: Int]? = nil) { self.recipes = recipes; self.loops = loops }
}
public struct PackDocument: Codable {
    public let schemaVersion: Int; public let titles: [PackTitle]
}
public struct PackTitle: Codable {
    public let titleId: String; public let platforms: [String]; public let packs: [Pack]
}
public struct Pack: Codable {
    public let name: String; public let kind: String; public let achievements: [PackAchievement]
}
public struct PackAchievement: Codable { public let id: String; public let name: String }

/// Event data comes only from the signed catalog (CatalogFeed). The verified index and downloaded title files are kept
/// in `storage`; a title's recipes are downloaded by `prepare` when it is first opened. Imported offline packs fill
/// titles the signed catalog does not provide. The bundled `folder` holds only achievement packs, hubs and totals.
public final class Catalogue {
    public private(set) var index: [String: MappingStatus] = [:]
    public private(set) var revision = 0
    private var entries: [String: CatalogEntry] = [:]
    private var signed: [String: SyncedTitle] = [:]
    private var synced: [String:SyncedTitle] = [:]
    private let storage: URL?
    private let packs: [PackTitle]
    private let hubIDs: Set<String>
    private let totals: [TotalEntry]
    public init(folder: URL, storage: URL? = nil) throws {
        self.storage = storage
        hubIDs = Set(try JSONDecoder().decode(PackDocument.self, from: Data(contentsOf: folder.appendingPathComponent("achievement-hubs.json"))).titles.map(\.titleId))
        totals = (try? JSONDecoder().decode(TotalDocument.self, from: Data(contentsOf: folder.appendingPathComponent("achievement-totals.json"))).entries) ?? []
        packs = try ["achievement-packs.json", "achievement-hubs.json"].flatMap {
            try JSONDecoder().decode(PackDocument.self, from: Data(contentsOf: folder.appendingPathComponent($0))).titles
        }
        try? loadIndex()
    }
    public var isEmpty: Bool { entries.isEmpty }
    /// True when the signed catalog has ready event data for this title.
    public func hasEventData(_ title: String) -> Bool {
        if signed[title] != nil || synced[title] != nil { return true }
        guard let status = index[title] else { return false }
        return status.reason == nil
    }
    /// True when the bundled packs know this title's achievement list.
    public func hasKnownAchievements(_ title: String) -> Bool {
        packs.contains { $0.titleId == title }
    }
    public var readyTitles: Int { entries.values.filter { $0.reason == nil }.count }
    /// The cached index is verified again on every start, so a modified file is never trusted.
    public func loadIndex() throws {
        guard let storage else { return }
        let file = storage.appendingPathComponent("index.json"), sig = storage.appendingPathComponent("index.json.sig")
        guard FileManager.default.fileExists(atPath:file.path), FileManager.default.fileExists(atPath:sig.path) else { return }
        apply(try CatalogFeed.index(Data(contentsOf:file),signature:Data(contentsOf:sig),minimumRevision:0))
    }
    /// Installs a newer signed index and removes title files it no longer lists; returns titles with mobile recipes.
    @discardableResult public func install(_ data: Data, signature: Data) throws -> Int {
        let verified = try CatalogFeed.index(data,signature:signature,minimumRevision:revision)
        if let storage {
            try FileManager.default.createDirectory(at:storage,withIntermediateDirectories:true)
            try signature.write(to:storage.appendingPathComponent("index.json.sig"),options:.atomic)
            try data.write(to:storage.appendingPathComponent("index.json"),options:.atomic)
            let keep = Set(["index.json","index.json.sig"] + verified.titles.values.compactMap { $0.reason == nil ? $0.path.map { String($0.dropFirst("titles/".count)) } : nil })
            for name in (try? FileManager.default.contentsOfDirectory(atPath:storage.path)) ?? [] where !keep.contains(name) { try? FileManager.default.removeItem(at:storage.appendingPathComponent(name)) }
        }
        apply(verified)
        return readyTitles
    }
    private func apply(_ verified: CatalogIndex) {
        entries = verified.titles; revision = verified.revision; signed = [:]
        refreshIndex()
    }
    private func refreshIndex() {
        var next: [String: MappingStatus] = [:]
        for (title, entry) in entries { next[title] = MappingStatus(count:entry.count,classification:entry.classification,reason:entry.reason,underConstruction:entry.underConstruction == true) }
        for (title, value) in synced where entries[title] == nil { next[title] = MappingStatus(count:value.recipes.recipes.count,classification:"Testing · synced",reason:nil) }
        index = next
    }
    /// Makes a title's signed recipes available to `recipes` and `payloads`: from the verified cache, else downloaded.
    public func prepare(_ title: String, fetch: (URL, Int) async throws -> Data) async throws {
        guard signed[title] == nil, let entry = entries[title], entry.reason == nil, let path = entry.path else { return }
        let file = storage?.appendingPathComponent(String(path.dropFirst("titles/".count)))
        if let file, let data = try? Data(contentsOf:file) {
            if let value = try? CatalogFeed.title(title,entry:entry,data:data) { signed[title] = value; return }
            try? FileManager.default.removeItem(at:file)
        }
        let data = try await fetch(URL(string:CatalogFeed.base + path)!,CatalogFeed.titleLimit)
        let value = try CatalogFeed.title(title,entry:entry,data:data)
        if let storage, let file {
            try? FileManager.default.createDirectory(at:storage,withIntermediateDirectories:true)
            try? data.write(to:file,options:.atomic)
        }
        signed[title] = value
    }
    private func value(_ title: String) throws -> SyncedTitle {
        guard JSON.numeric(title) else { throw LabsError.message("Invalid title.") }
        if let entry = entries[title] {
            if let reason = entry.reason { throw LabsError.message(reason) }
            if let value = signed[title] { return value }
            throw LabsError.message("This game's event data has not been downloaded yet. Open it again while online.")
        }
        if let value = synced[title] { return value }
        throw LabsError.message(entries.isEmpty ? "Event data has not been downloaded yet. Connect to the internet, then sync events in Settings." : "No mobile event data is available for this title.")
    }
    public func recipes(_ title: String) throws -> MobileRecipes { try value(title).recipes }
    public func payloads(title: String, achievement: String, xuid: String) throws -> [String] {
        let value = try value(title)
        guard let requests = value.recipes.recipes[achievement] else { throw LabsError.message("No verified mobile mapping for this achievement.") }
        return try Self.build(template: value.template, requests: requests, loop: value.recipes.loops?[achievement] ?? 1, title: title, xuid: xuid)
    }
    /// Loop is the total number of sends of the request list (upstream catalog PR #20 / desktop PR #119),
    /// each send with a fresh sequence value; capped at 2,000 sends. Loop absent means one send.
    public static func build(template: String, requests: [[Replacement]], loop: Int = 1, title: String, xuid: String, date: Date = Date()) throws -> [String] {
        guard JSON.numeric(title), JSON.numeric(xuid), !requests.isEmpty, requests.count <= 1000,
              loop >= 1, requests.count * loop <= 2000 else { throw LabsError.message("Invalid mapping identity or request count.") }
        let requests = Array(repeating: requests, count: loop).flatMap { $0 }
        let formatter = ISO8601DateFormatter(); formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let stamp = formatter.string(from: date); let session = UUID().uuidString.lowercased()
        return try requests.enumerated().map { n, operations in
            var body = template
            guard !operations.isEmpty else { throw LabsError.message("Empty mapping.") }
            for op in operations {
                guard body.utf8.count <= 2*1024*1024, op.value.utf8.count <= 1024*1024 else { throw LabsError.message("Event payload exceeds its size limit.") }
                guard !op.target.isEmpty, body.contains(op.target) else { throw LabsError.message("Mapping target does not match the template.") }
                let occurrences = body.components(separatedBy:op.target).count - 1
                let estimate = body.utf8.count + occurrences * (op.value.utf8.count - op.target.utf8.count)
                guard estimate <= 2*1024*1024 else { throw LabsError.message("Event payload expansion limit exceeded.") }
                body = body.replacingOccurrences(of: op.target, with: op.value)
            }
            for (target, value) in ["REPLACESEQ":String(Int64(date.timeIntervalSince1970 * 1000) + Int64(n)), "REPLACETIME":stamp, "REPLACEXUID":xuid, "REPLACESESSIONGUID":session] { body = body.replacingOccurrences(of: target, with: value) }
            guard body.range(of: "REPLACE[A-Z0-9_]+", options: .regularExpression) == nil else { throw LabsError.message("Unresolved event placeholder.") }
            let j = try JSON.object(Data(body.utf8)); let data = j["data"] as? [String: Any] ?? [:]; let base = data["baseData"] as? [String: Any] ?? [:]
            guard JSON.string(base["titleId"]) == title, UUID(uuidString: JSON.string(base["serviceConfigId"])) != nil else { throw LabsError.message("Event title or service identity does not match.") }
            // OneCollector consumes newline-delimited records. Match desktop framing.
            return String(decoding: try JSON.data(j), as: UTF8.self)
        }
    }
    public func merge(_ feed: EventFeed, cache: URL) throws -> Int {
        guard feed.schemaVersion == 1, feed.archiveSHA256.range(of:#"^[a-f0-9]{64}$"#,options:.regularExpression) != nil,
              let date = ServiceDates.parse(feed.generatedAt), date < Date().addingTimeInterval(86400), feed.titles.count <= 5000 else { throw LabsError.message("Unsupported event feed. Existing data retained.") }
        var merged = synced; var count = 0; var recipeCount = 0
        for (title,value) in feed.titles where (entries[title] == nil || entries[title]?.reason != nil) && merged[title] == nil {
            guard JSON.numeric(title), title.count <= 10, value.template.utf8.count <= 1024*1024, value.recipes.recipes.count <= 10000 else { throw LabsError.message("Event feed limit exceeded.") }
            for (id,requests) in value.recipes.recipes {
                recipeCount += 1
                guard JSON.numeric(id), recipeCount <= 50000, !requests.isEmpty, requests.count <= 100, requests.allSatisfy({ !$0.isEmpty && $0.count <= 100 }) else { throw LabsError.message("Invalid synced recipe.") }
                _ = try Self.build(template:value.template,requests:requests,loop:value.recipes.loops?[id] ?? 1,title:title,xuid:"0")
            }
            guard !value.recipes.recipes.isEmpty else { continue }; merged[title] = value; count += 1
        }
        var saved = feed; saved.titles = merged
        let data = try JSONEncoder().encode(saved)
        guard data.count <= 64*1024*1024 else { throw LabsError.message("Event cache limit exceeded.") }
        try data.write(to:cache,options:.atomic)
        synced = merged
        refreshIndex()
        return count
    }
    public func loadCache(_ cache: URL) throws {
        let values = try cache.resourceValues(forKeys:[.fileSizeKey]); guard values.fileSize ?? 0 <= 64*1024*1024 else { throw LabsError.message("Event cache is too large.") }
        let data = try Data(contentsOf:cache); _ = try merge(JSONDecoder().decode(EventFeed.self,from:data),cache:cache)
    }
    private func definition(_ game: Game) -> PackTitle? { packs.first { $0.titleId == game.id && !$0.platforms.filter(game.platforms.contains).isEmpty } }
    public static func normalized(_ name: String) -> String { name.lowercased().unicodeScalars.filter(CharacterSet.alphanumerics.contains).map(String.init).joined() }
    public func group(_ achievement: Achievement, game: Game) -> String {
        guard let title = definition(game) else { return "Achievements" }
        return title.packs.first { $0.achievements.contains { $0.id == achievement.id && Self.normalized($0.name) == Self.normalized(achievement.name) } }?.name ?? "Unclassified"
    }
    public func groups(_ game: Game) -> [String] { (definition(game)?.packs.map(\.name) ?? ["Achievements"]) + ["Unclassified"] }
    public func isHub(_ game: Game) -> Bool { hubIDs.contains(game.id) }
    public func applyingTotal(_ input: Game) -> Game {
        var game = input
        if game.total <= 0, let entry = totals.first(where: { $0.titleId == game.id && !$0.platforms.filter(game.platforms.contains).isEmpty }), entry.total >= game.unlocked { game.total = entry.total }
        return game
    }
    public func baseComplete(_ rows: [Achievement], game: Game) -> Bool {
        guard !rows.isEmpty, !isHub(game) else { return false }
        if rows.allSatisfy(\.unlocked) { return true }
        guard let base = definition(game)?.packs.first(where: { $0.kind == "base" }), !base.achievements.isEmpty else { return false }
        return base.achievements.allSatisfy { item in rows.contains { $0.id == item.id && Self.normalized($0.name) == Self.normalized(item.name) && $0.unlocked } }
    }
}

private struct TotalDocument: Decodable { let entries: [TotalEntry] }
private struct TotalEntry: Decodable { let titleId: String; let platforms: [String]; let total: Int }

