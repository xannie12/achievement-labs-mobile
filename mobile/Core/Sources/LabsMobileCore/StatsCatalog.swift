import Foundation
import CryptoKit

/// One title in the signed v1 catalog manifest. Editable stats live in
/// bundles listed under both `titles` and `statsTitles`, so both sections
/// are decoded and validated.
public struct StatsManifestEntry: Codable, Equatable {
    public let name: String?
    public let path: String?
    public let sha256: String?
    public let size: Int?
    public let revision: Int?
    public init(name: String? = nil, path: String? = nil, sha256: String? = nil, size: Int? = nil, revision: Int? = nil) {
        self.name = name; self.path = path; self.sha256 = sha256; self.size = size; self.revision = revision
    }
}
public struct StatsManifest: Codable {
    public let schema: Int
    public let revision: Int
    public let generatedUtc: String?
    public let titles: [String: StatsManifestEntry]
    public let statsTitles: [String: StatsManifestEntry]
    /// Both manifest sections merged by title id. A title listed in both
    /// keeps its `statsTitles` entry.
    public var entries: [String: StatsManifestEntry] {
        titles.merging(statsTitles) { _, statsEntry in statsEntry }
    }
}
extension StatsManifest {
    private enum CodingKeys: String, CodingKey { case schema, revision, generatedUtc, titles, statsTitles }
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schema = try container.decode(Int.self, forKey: .schema)
        revision = try container.decode(Int.self, forKey: .revision)
        generatedUtc = try container.decodeIfPresent(String.self, forKey: .generatedUtc)
        titles = try container.decodeIfPresent([String: StatsManifestEntry].self, forKey: .titles) ?? [:]
        statsTitles = try container.decodeIfPresent([String: StatsManifestEntry].self, forKey: .statsTitles) ?? [:]
    }
}

public enum StatValueType: String, Equatable {
    case integer, double, boolean, string, unknown
    public init(raw: String?) {
        let value = (raw ?? "").lowercased()
        if value.contains("bool") { self = .boolean }
        else if value.contains("int") || value.contains("long") || value.contains("uint") { self = .integer }
        else if value.contains("double") || value.contains("float") || value.contains("single") || value.contains("decimal") || value.contains("number") { self = .double }
        else if value.contains("string") { self = .string }
        else { self = .unknown }
    }
    /// Desktop inference for stats whose catalog type is missing or unknown.
    public static func inferred(fromCurrent current: String?) -> StatValueType {
        guard let text = current?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return .string }
        if ["true", "false"].contains(text.lowercased()) { return .boolean }
        if Int64(text) != nil { return .integer }
        if let number = Double(text), number.isFinite { return .double }
        return .string
    }
    public var label: String {
        switch self {
        case .integer: return "whole number"
        case .double: return "number"
        case .boolean: return "true or false"
        case .string, .unknown: return "text"
        }
    }
}

/// A user-entered stat value with its catalog type applied. Event payloads
/// embed `jsonLiteral`; title-based writes send `writeString` as the string
/// value, matching the desktop statswrite body.
public enum StatTypedValue: Equatable {
    case integer(Int64), double(Double), boolean(Bool), string(String)
    public static func parse(_ input: String, type: StatValueType, current: String? = nil) throws -> StatTypedValue {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 1024 else { throw LabsError.message("Enter a value.") }
        let resolved = type == .unknown ? StatValueType.inferred(fromCurrent: current) : type
        switch resolved {
        case .integer:
            guard text.range(of: #"^[+-]?[0-9]+$"#, options: .regularExpression) != nil, let value = Int64(text) else {
                throw LabsError.message("Enter a whole number.")
            }
            return .integer(value)
        case .double:
            guard text.range(of: #"^[+-]?([0-9]+(\.[0-9]*)?|\.[0-9]+)([eE][+-]?[0-9]+)?$"#, options: .regularExpression) != nil,
                  let value = Double(text), value.isFinite else {
                throw LabsError.message("Enter a number, using a decimal point if needed.")
            }
            return .double(value)
        case .boolean:
            switch text.lowercased() {
            case "true", "1": return .boolean(true)
            case "false", "0": return .boolean(false)
            default: throw LabsError.message("Enter true or false.")
            }
        case .string, .unknown:
            return .string(text)
        }
    }
    public var display: String {
        switch self {
        case .integer(let value): return String(value)
        case .double(let value): return value == value.rounded() && abs(value) < 1e15 ? String(format: "%.1f", value) : String(value)
        case .boolean(let value): return value ? "true" : "false"
        case .string(let value): return value
        }
    }
    public var writeString: String { display }
    /// The typed JSON literal that replaces the quoted "STATPAYLOADINPUT"
    /// token in a built event payload.
    public var jsonLiteral: String {
        switch self {
        case .string(let value):
            return (try? JSONEncoder().encode(value)).map { String(decoding: $0, as: UTF8.self) } ?? "\"\""
        default:
            return display
        }
    }
    /// Readback comparison against a userstats value, which arrives as text.
    public func matches(observed: String) -> Bool {
        switch self {
        case .string(let value): return observed == value
        case .integer(let value): return Int64(observed.trimmingCharacters(in: .whitespaces)) == value
        case .double(let value): return Double(observed.trimmingCharacters(in: .whitespaces)) == value
        case .boolean(let value): return ["true", "1"].contains(observed.lowercased()) == value && ["true", "false", "1", "0"].contains(observed.lowercased())
        }
    }
}

public struct StatReplacementOp: Equatable {
    public let type: String
    public let target: String
    public let replacement: String
    public let minimum: Double?
    public let maximum: Double?
    public init(type: String, target: String, replacement: String, minimum: Double? = nil, maximum: Double? = nil) {
        self.type = type; self.target = target; self.replacement = replacement; self.minimum = minimum; self.maximum = maximum
    }
}

public struct StatDefinition: Equatable, Identifiable {
    public let name: String
    public let displayName: String
    public let type: StatValueType
    public let payloadField: String?
    public let suggestedValue: String?
    public let requests: [[StatReplacementOp]]
    /// Event name from the first request, when mapped. userstats sometimes
    /// keys the current value by event name instead of stat name.
    public let eventName: String?
    public var id: String { name }
    public init(name: String, displayName: String, type: StatValueType, payloadField: String? = nil, suggestedValue: String? = nil, requests: [[StatReplacementOp]] = [], eventName: String? = nil) {
        self.name = name; self.displayName = displayName; self.type = type
        self.payloadField = payloadField; self.suggestedValue = suggestedValue; self.requests = requests
        self.eventName = eventName
    }
}

public enum StatsWriteMode: Equatable { case event, title }

/// One dormant stat row (editor UI removed 2026-12-16; writes proven not to take).
public struct StatEditorRow: Equatable, Identifiable {
    public let titleId: String
    public let definition: StatDefinition
    public var currentValue: String?
    /// Last value this app submitted for the stat, kept locally until Xbox
    /// confirms it: an accepted event write may not appear in userstats
    /// right away (or at all), so the row shows it as submitted/pending
    /// instead of dropping back to Not confirmed.
    public var submittedValue: String?
    public var submittedAt: Date?
    public let mode: StatsWriteMode
    public let serviceConfigId: String?
    public var id: String { titleId + "/" + definition.name }
    /// The submitted value while Xbox has not confirmed it. Once the
    /// current value matches, the submission is confirmed and this is nil.
    public var pendingSubmittedValue: String? {
        guard let submittedValue else { return nil }
        if let currentValue, Self.submitted(submittedValue, type: definition.type, matches: currentValue) { return nil }
        return submittedValue
    }
    public static func submitted(_ submitted: String, type: StatValueType, matches observed: String) -> Bool {
        (try? StatTypedValue.parse(submitted, type: type, current: observed))?.matches(observed: observed) ?? (submitted == observed)
    }
    public init(titleId: String, definition: StatDefinition, currentValue: String?, mode: StatsWriteMode, serviceConfigId: String?, submittedValue: String? = nil, submittedAt: Date? = nil) {
        self.titleId = titleId; self.definition = definition; self.currentValue = currentValue
        self.mode = mode; self.serviceConfigId = serviceConfigId
        self.submittedValue = submittedValue; self.submittedAt = submittedAt
    }
}

/// A verified per-title bundle from the signed v1 catalog: the stats section
/// plus the event envelope template its stat requests apply to.
public struct StatsTitleBundle: Equatable {
    public let titleId: String
    public let revision: Int?
    public let titleName: String?
    public let serviceConfigId: String?
    public let statsMode: String?
    public let template: String?
    public let stats: [StatDefinition]
    public var eventStats: [StatDefinition] { stats.filter { !$0.requests.isEmpty } }
    /// Title-based when the catalog says so, or when there are no event
    /// requests but a service config id to discover stats through.
    public var writeMode: StatsWriteMode? {
        let mode = (statsMode ?? "").lowercased()
        if mode == "titlebased" || mode == "title" { return serviceConfigId == nil ? nil : .title }
        if !eventStats.isEmpty, template != nil { return .event }
        return serviceConfigId == nil ? nil : .title
    }
}

public struct UserStatValue: Equatable {
    public let name: String
    public let value: String
    public let type: String?
    public init(name: String, value: String, type: String? = nil) { self.name = name; self.value = value; self.type = type }
}

/// Signed stats catalog (Gamerscore Labs catalog v1). The manifest is
/// verified with the same catalog key and signature format as mobile/v2
/// (see CatalogFeed.verify); each title bundle is checked against the
/// sha256 and size in its signed manifest entry.
public enum StatsCatalog {
    public static let root = "/mobile-catalog/v1/"
    public static let base = "https://xannie12.github.io" + root
    public static let manifestURL = URL(string: base + "manifest.json")!
    public static let signatureURL = URL(string: base + "manifest.json.sig")!
    public static let manifestLimit = 8*1024*1024, bundleLimit = 8*1024*1024, maxTitles = 20000

    /// Returns the verified manifest. `minimumRevision` rejects a rollback to
    /// an older signed catalog, as with the v2 index.
    public static func manifest(_ data: Data, signature: Data, minimumRevision: Int) throws -> StatsManifest {
        guard data.count <= manifestLimit, signature.count <= CatalogFeed.signatureLimit else {
            throw LabsError.message("Stats catalog exceeds its size limit.")
        }
        guard CatalogFeed.verify(data, signature: signature) else {
            throw LabsError.message("Stats catalog signature is invalid. Existing stats data retained.")
        }
        let manifest = try JSONDecoder().decode(StatsManifest.self, from: data)
        guard manifest.schema == 1 else { throw LabsError.message("Unsupported stats catalog. Update the app.") }
        guard manifest.revision >= minimumRevision else {
            throw LabsError.message("Stats catalog is older than the installed one. Existing stats data retained.")
        }
        guard manifest.entries.count <= maxTitles else { throw LabsError.message("Stats catalog limit exceeded.") }
        for (id, entry) in manifest.entries {
            let invalid = LabsError.message("Invalid stats catalog title.")
            guard JSON.numeric(id), id.count <= 10,
                  let path = entry.path, let sha = entry.sha256, let size = entry.size,
                  sha.range(of: #"^[0-9a-f]{64}$"#, options: .regularExpression) != nil,
                  path.range(of: CatalogFeed.titlePath, options: .regularExpression) != nil,
                  path == "titles/\(id).\(sha.prefix(12)).json",
                  (1...bundleLimit).contains(size) else { throw invalid }
        }
        return manifest
    }

    /// Checks a downloaded (or cached) bundle against its signed manifest
    /// entry, then parses the stats section.
    public static func bundle(_ id: String, entry: StatsManifestEntry, data: Data) throws -> StatsTitleBundle {
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard data.count == entry.size, digest == entry.sha256 else {
            throw LabsError.message("Stats data does not match the signed catalog.")
        }
        return try parseBundle(id, data: data)
    }

    public static func parseBundle(_ id: String, data: Data) throws -> StatsTitleBundle {
        guard data.count <= bundleLimit else { throw LabsError.message("Stats data exceeds its size limit.") }
        let root = try JSON.object(data)
        guard JSON.string(root["titleId"]) == id else { throw LabsError.message("Stats data is for a different title.") }
        guard let section = root["stats"] as? [String: Any] else { throw LabsError.message("Stats data has no stats section.") }
        let scid = JSON.string(section["ServiceConfigId"])
        let template = (section["StatTemplate"] as? String) ?? (root["template"] as? String)
        if let template, template.utf8.count > 1024*1024 { throw LabsError.message("Stats template exceeds its size limit.") }
        let rawStats = section["Stats"] as? [String: Any] ?? [:]
        guard rawStats.count <= 10000 else { throw LabsError.message("Stats data limit exceeded.") }
        var stats: [StatDefinition] = []
        for (name, raw) in rawStats {
            guard !name.isEmpty, name.count <= 256, let entry = raw as? [String: Any] else { continue }
            stats.append(definition(name: name, entry: entry))
        }
        stats.sort { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
        return StatsTitleBundle(
            titleId: id,
            revision: (root["revision"] as? NSNumber)?.intValue,
            titleName: section["TitleName"] as? String,
            serviceConfigId: UUID(uuidString: scid) != nil ? scid : nil,
            statsMode: section["StatsMode"] as? String,
            template: template,
            stats: stats)
    }

    private static let metadataKeys: Set<String> = ["SuggestedValue", "Confidence", "Type", "PayloadField", "DisplayName", "Source"]
    private static func definition(name: String, entry: [String: Any]) -> StatDefinition {
        let display = (entry["DisplayName"] as? String).map(normalizedDisplay) ?? ""
        var requests: [[StatReplacementOp]] = []
        // Request1...RequestN, each a dictionary of slots (EventName,
        // Metadata, Data) holding one replacement operation.
        let requestKeys = entry.keys.filter { $0.range(of: #"^Request[0-9]+$"#, options: .regularExpression) != nil }
            .sorted { (Int($0.dropFirst("Request".count)) ?? 0) < (Int($1.dropFirst("Request".count)) ?? 0) }
        for key in requestKeys {
            guard let slots = entry[key] as? [String: Any] else { continue }
            let ordered = ["EventName", "Metadata", "Data"].filter { slots[$0] != nil }
                + slots.keys.filter { !["EventName", "Metadata", "Data"].contains($0) }.sorted()
            let ops = ordered.compactMap { slots[$0] as? [String: Any] }.compactMap(operation)
            if !ops.isEmpty { requests.append(ops) }
        }
        if requests.isEmpty {
            // Single-request shape: replacement operations sit directly on
            // the stat entry beside its metadata.
            let ops = entry.keys.filter { !metadataKeys.contains($0) }.sorted()
                .compactMap { entry[$0] as? [String: Any] }.compactMap(operation)
            if !ops.isEmpty { requests = [ops] }
        }
        let eventName = requestKeys.first
            .flatMap { entry[$0] as? [String: Any] }
            .flatMap { $0["EventName"] as? [String: Any] }
            .flatMap { scalarText($0["Replacement"]) }
        return StatDefinition(
            name: name,
            displayName: display.isEmpty ? name : display,
            type: StatValueType(raw: entry["Type"] as? String),
            payloadField: entry["PayloadField"] as? String,
            suggestedValue: scalarText(entry["SuggestedValue"]),
            requests: requests,
            eventName: eventName)
    }
    private static func operation(_ raw: [String: Any]) -> StatReplacementOp? {
        let target = JSON.string(raw["Target"])
        guard !target.isEmpty else { return nil }
        return StatReplacementOp(
            type: JSON.string(raw["ReplacementType"]).isEmpty ? "Replace" : JSON.string(raw["ReplacementType"]),
            target: target,
            replacement: scalarText(raw["Replacement"]) ?? "",
            minimum: (raw["Min"] as? NSNumber)?.doubleValue,
            maximum: (raw["Max"] as? NSNumber)?.doubleValue)
    }
    static func normalizedDisplay(_ text: String) -> String {
        text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }
    /// Display text for a JSON scalar; nil for objects, arrays and null.
    static func scalarText(_ value: Any?) -> String? {
        if let text = value as? String { return text }
        if let number = value as? NSNumber {
            if String(cString: number.objCType) == "c" { return number.boolValue ? "true" : "false" }
            return number.stringValue
        }
        return nil
    }

    /// Builds the event payloads for one stat write. Requests become
    /// Catalogue replacements, so Catalogue.build stamps time, sequence,
    /// xuid and session and validates the title identity and placeholders.
    /// The quoted "STATPAYLOADINPUT" token is not a REPLACE placeholder, so
    /// it survives the build and is swapped for the typed JSON literal
    /// afterwards; the result is parsed again before it can be sent.
    public static func payloads(bundle: StatsTitleBundle, stat: StatDefinition, value: StatTypedValue, rawInput: String, xuid: String, date: Date = Date()) throws -> [String] {
        guard let template = bundle.template, !stat.requests.isEmpty else {
            throw LabsError.message("No event data is available for this stat.")
        }
        let raw = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let requests: [[Replacement]] = try stat.requests.map { ops in
            try ops.map { op in Replacement(target: op.target, value: try replacementValue(op, raw: raw, date: date)) }
        }
        let bodies = try Catalogue.build(template: template, requests: requests, title: bundle.titleId, xuid: xuid, date: date)
        return try bodies.map { body in
            var next = body
            if next.contains("\"STATPAYLOADINPUT\"") {
                next = next.replacingOccurrences(of: "\"STATPAYLOADINPUT\"", with: value.jsonLiteral)
            } else if stat.payloadField != nil {
                throw LabsError.message("Stat event data has no value field.")
            }
            guard !next.contains("STATPAYLOADINPUT") else { throw LabsError.message("Unresolved stat value field.") }
            var parsed = try JSON.object(Data(next.utf8))
            var data = parsed["data"] as? [String: Any] ?? [:]
            var base = data["baseData"] as? [String: Any] ?? [:]
            guard JSON.string(base["titleId"]) == bundle.titleId else { throw LabsError.message("Stat event title does not match.") }
            // Hypothesis test (2026-12-16): stat templates carry only
            // {"policies":0} metadata, while working achievement payloads
            // carry the ext.metadata field schema
            // {"f":{"baseData":{"f":{"properties":{"f":{field:4}}}}}}.
            // Add the schema for the fields actually present, matching
            // properties vs measurements placement. Event name stays the
            // bare template name, isolating this from the failed
            // qualified-name test. Revert by removing this block and
            // metadataFieldSchema.
            var ext = parsed["ext"] as? [String: Any] ?? [:]
            var metadata = ext["metadata"] as? [String: Any] ?? ["policies": 0]
            if metadata["f"] == nil, let schema = Self.metadataFieldSchema(base: base, value: value) {
                metadata["f"] = schema
                ext["metadata"] = metadata
                parsed["ext"] = ext
            }
            return String(decoding: try JSON.data(parsed), as: UTF8.self)
        }
    }
    /// ext.metadata "f" field schema for the properties/measurements
    /// fields present in baseData, in the shape working achievement
    /// payloads carry: {"baseData":{"f":{"measurements":{"f":{"Value":4}}}}}.
    /// Field codes match catalog examples: 4, or 6 for a double
    /// measurement. Nil when the payload carries no fields.
    static func metadataFieldSchema(base: [String: Any], value: StatTypedValue) -> [String: Any]? {
        var sections: [String: Any] = [:]
        for section in ["properties", "measurements"] {
            guard let fields = base[section] as? [String: Any], !fields.isEmpty else { continue }
            var codes: [String: Any] = [:]
            for field in fields.keys {
                if section == "measurements", case .double = value { codes[field] = 6 } else { codes[field] = 4 }
            }
            sections[section] = ["f": codes]
        }
        guard !sections.isEmpty else { return nil }
        return ["baseData": ["f": sections]]
    }
    private static func replacementValue(_ op: StatReplacementOp, raw: String, date: Date) throws -> String {
        switch op.type {
        case "Replace":
            // Desktop substitutes the entered value verbatim for
            // REPLACEVALUE inside a replacement.
            return op.replacement.replacingOccurrences(of: "REPLACEVALUE", with: raw)
        case "StatValue":
            return raw
        case "RangeInt":
            let low = Int64(op.minimum ?? 0), high = Int64(op.maximum ?? 0)
            guard high > low else { throw LabsError.message("Invalid stat event data.") }
            return String(Int64.random(in: low..<high))
        case "RangeFloat":
            let low = op.minimum ?? 0, high = op.maximum ?? 0
            guard high > low, low.isFinite, high.isFinite else { throw LabsError.message("Invalid stat event data.") }
            return String(Double.random(in: low..<high))
        case "StupidFuckingLDAPTimestamp":
            return String(Int64((date.timeIntervalSince1970 + 11_644_473_600) * 10_000_000))
        default:
            throw LabsError.message("Unsupported stat event data.")
        }
    }

    /// Match key for stat names across sources: case, spacing and
    /// punctuation differ between the catalog (ARCHENEMY, AddGold.Value),
    /// userstats and TitleHub profile stats (display names), so compare
    /// letters and digits only.
    public static func normalizedStatKey(_ name: String) -> String {
        String(name.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }
    /// Display name without its trailing [Field] tag, as Xbox profile
    /// surfaces label the stat.
    public static func displayStatKey(_ displayName: String) -> String {
        var text = displayName
        if let open = text.lastIndex(of: "["), text.hasSuffix("]") {
            text = String(text[..<open])
        }
        return normalizedStatKey(text)
    }
    /// Current value for a definition from discovered values, trying the
    /// catalog name, the event name and the profile display name, all
    /// normalized. First source in `discovered` order wins per key, so
    /// callers merge sources by priority.
    public static func currentValue(for definition: StatDefinition, in discovered: [UserStatValue]) -> String? {
        var keys = [normalizedStatKey(definition.name), displayStatKey(definition.displayName)]
        if let eventName = definition.eventName { keys.append(normalizedStatKey(eventName)) }
        let wanted = Set(keys.filter { !$0.isEmpty })
        return discovered.first { wanted.contains(normalizedStatKey($0.name)) }?.value
    }

    /// Parses a userstats / TitleHub-stats response. Desktop walks the
    /// whole document for objects carrying a name and a value, because the
    /// exact nesting varies by contract; the first value for a name wins.
    /// Name keys cover statName/statisticName/id (TitleHub profile stats)
    /// as well as name/Name (userstats list and batch); value keys cover
    /// display/current/number/string variants and properties.value.
    /// Dictionary-shaped stats sections ({"stats":{"ARCHENEMY":120}} or
    /// {"stats":{"title":{"ARCHENEMY":{"value":120}}}}) are read too.
    public static func parseUserStats(_ data: Data) throws -> [UserStatValue] {
        let root = try JSONSerialization.jsonObject(with: data)
        var seen = Set<String>()
        var results: [UserStatValue] = []
        // Structural keys of a stat object, never stat names themselves:
        // walking {"properties":{"value":"9.5"}} must not emit a stat
        // literally named "value".
        let reserved: Set<String> = ["value", "displayvalue", "currentvalue",
                                     "numbervalue", "stringvalue", "properties", "metadata"]
        func add(name: String, raw: Any?, type: String?) {
            guard !name.isEmpty, name.count <= 256, let text = scalarText(raw),
                  !reserved.contains(normalizedStatKey(name)),
                  seen.insert(normalizedStatKey(name)).inserted else { return }
            results.append(UserStatValue(name: name, value: text, type: type))
        }
        func value(of object: [String: Any]) -> Any? {
            for key in ["value", "Value", "displayValue", "currentValue", "numberValue", "stringValue"] {
                if let raw = object[key], !(raw is NSNull) { return raw }
            }
            for key in ["properties", "Properties"] {
                if let nested = object[key] as? [String: Any] {
                    for inner in ["value", "Value", "displayValue", "currentValue"] {
                        if let raw = nested[inner], !(raw is NSNull) { return raw }
                    }
                }
            }
            return nil
        }
        func walk(_ node: Any, inStats: Bool) {
            if let object = node as? [String: Any] {
                let name = ["statName", "statname", "statisticName", "name", "Name", "id"]
                    .lazy.map { JSON.string(object[$0]) }.first { !$0.isEmpty } ?? ""
                if !name.isEmpty, let raw = value(of: object) {
                    add(name: name, raw: raw,
                        type: (object["type"] as? String) ?? (object["valueType"] as? String)
                            ?? (object["statisticType"] as? String) ?? (object["displayFormat"] as? String))
                }
                for key in object.keys.sorted() {
                    let child = object[key]!
                    let childInStats = inStats || ["stats", "Stats"].contains(key)
                    // Only the stats key itself opens a dictionary section.
                    // Inheriting it would read nested objects such as
                    // properties.value or a stat's own {"value": ...}
                    // wrapper as stat-name dictionaries.
                    if ["stats", "Stats"].contains(key), let entries = child as? [String: Any] {
                        // Dictionary-shaped section: keys are stat names,
                        // unless this is the {"title": {...}} wrapper.
                        for (statName, entry) in entries.sorted(by: { $0.key < $1.key }) {
                            if statName == "title", let inner = entry as? [String: Any] {
                                for (innerName, innerEntry) in inner.sorted(by: { $0.key < $1.key }) {
                                    add(name: innerName,
                                        raw: (innerEntry as? [String: Any]).flatMap(value(of:)) ?? innerEntry,
                                        type: (innerEntry as? [String: Any])?["type"] as? String)
                                }
                            } else {
                                add(name: statName,
                                    raw: (entry as? [String: Any]).flatMap(value(of:)) ?? entry,
                                    type: (entry as? [String: Any])?["type"] as? String)
                            }
                        }
                    }
                    walk(child, inStats: childInStats)
                }
            } else if let array = node as? [Any] {
                for item in array { walk(item, inStats: inStats) }
            }
        }
        walk(root, inStats: false)
        return results.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// TitleHub batch response: profile-visible stats for one title plus
    /// the live service config id from the scid decoration. The catalog
    /// SCID is a placeholder for some titles (zero-prefixed title id), so
    /// the live one wins when Xbox sends it. Only the matching title's
    /// stats section is read; other decorations carry id/value pairs that
    /// are not stats.
    public static func parseTitleHubStats(_ data: Data, titleId: String) throws -> (values: [UserStatValue], serviceConfigId: String?) {
        let root = try JSON.object(data)
        let titles = root["titles"] as? [[String: Any]] ?? []
        guard let title = titles.first(where: {
            JSON.string($0["titleId"]) == titleId || JSON.string($0["modernTitleId"]) == titleId
        }) else { return ([], nil) }
        var scid = JSON.string(title["serviceConfigId"] ?? title["scid"])
        if scid.isEmpty, let nested = title["scid"] as? [String: Any] {
            scid = ["scid", "serviceConfigId", "serviceConfigID", "value", "id"]
                .lazy.map { JSON.string(nested[$0]) }.first { !$0.isEmpty } ?? ""
        }
        if scid.isEmpty, let detail = title["detail"] as? [String: Any] {
            scid = ["serviceConfigId", "serviceConfigID", "scid"]
                .lazy.map { JSON.string(detail[$0]) }.first { !$0.isEmpty } ?? ""
        }
        var values: [UserStatValue] = []
        if let stats = title["stats"] ?? title["Stats"] {
            let wrapped = try JSONSerialization.data(withJSONObject: ["stats": stats])
            values = try parseUserStats(wrapped)
        }
        return (values, UUID(uuidString: scid) != nil ? scid : nil)
    }

    /// Current value and revision from a single-stat userstats read, using
    /// the desktop revision search order.
    public static func parseUserStat(_ data: Data, name: String) throws -> (value: String?, revision: Int64) {
        let root = try JSONSerialization.jsonObject(with: data)
        var revision: Int64 = 0
        for key in ["previousRevision", "PreviousRevision", "revision", "Revision"] {
            if let found = findNumber(root, key: key) { revision = found; break }
        }
        let value = try parseUserStats(data).first { normalizedStatKey($0.name) == normalizedStatKey(name) }?.value
        return (value, revision)
    }
    private static func findNumber(_ value: Any, key: String) -> Int64? {
        if let object = value as? [String: Any] {
            if let number = object[key] as? NSNumber, String(cString: number.objCType) != "c" { return number.int64Value }
            if let text = object[key] as? String, let number = Int64(text) { return number }
            for child in object.keys.sorted() { if let found = findNumber(object[child]!, key: key) { return found } }
        } else if let array = value as? [Any] {
            for item in array { if let found = findNumber(item, key: key) { return found } }
        }
        return nil
    }

    /// The statswrite PATCH body for a title-based write. The value travels
    /// as a string; revision moves past both the clock and the read revision.
    public static func titleWriteBody(name: String, value: StatTypedValue, previousRevision: Int64, now: Date = Date()) -> [String: Any] {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return [
            "$schema": "http://stats.xboxlive.com/2017-1/schema#",
            "previousRevision": previousRevision,
            "revision": max(Int64(now.timeIntervalSince1970), previousRevision + 1),
            "timestamp": formatter.string(from: now),
            "stats": ["title": [name: ["value": value.writeString]]],
        ]
    }
}
