import Foundation

/// Builds the legacy Xbox 360 gamerpic tile key stored in the modern
/// profile setting. The archive at xboxgamer.pics addresses each picture
/// as titles/<title ID>/<pic ID>.png; the setting value is the title ID
/// followed by the pic ID zero-padded to eight characters, twice.
public enum Xbox360Gamerpic {
    public static func tileKey(fromPicURL input: String) throws -> String {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if let cut = text.firstIndex(of: "?") { text = String(text[..<cut]) }
        if let cut = text.firstIndex(of: "#") { text = String(text[..<cut]) }
        while text.hasSuffix("/") { text = String(text.dropLast()) }
        let parts = text.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard let last = parts.last, !last.isEmpty else { throw LabsError.message("Could not parse a title ID and pic ID from that link.") }
        var pic = last
        if pic.hasSuffix(".png") { pic = String(pic.dropLast(4)) }
        let title = parts.count > 1 ? parts[parts.count - 2] : ""
        guard !title.isEmpty, !pic.isEmpty else { throw LabsError.message("Could not parse a title ID and pic ID from that link.") }
        return try tileKey(titleID: title, picID: pic)
    }
    /// Builds the tile key directly from a catalog entry's title ID and pic ID.
    public static func tileKey(titleID: String, picID: String) throws -> String {
        let title = titleID.trimmingCharacters(in: .whitespacesAndNewlines)
        let pic = picID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, !pic.isEmpty else { throw LabsError.message("Could not parse a title ID and pic ID from that link.") }
        guard pic.count <= 8 else { throw LabsError.message("Pic ID \(pic) is longer than 8 characters.") }
        let padded = String(repeating: "0", count: 8 - pic.count) + pic
        return title + padded + padded
    }
    /// The archive image address for a catalog entry; the picture bytes live
    /// on the archive host and are only ever displayed, never uploaded.
    public static func imageURL(titleID: String, picID: String) -> String {
        "https://assets.xboxgamer.pics/titles/\(titleID)/\(picID).png"
    }
    /// Splits a stored tile key (title ID + the pic ID zero-padded to 8,
    /// twice, optional trailing NUL) back into its title and pic IDs, with
    /// the pic ID in its unpadded catalog form. Nil when the key does not
    /// have that shape.
    public static func parseTileKey(_ key: String) -> (titleID: String, picID: String)? {
        let text = key.trimmingCharacters(in: CharacterSet(charactersIn: "\0 \t\r\n"))
        guard text.count > 16 else { return nil }
        let tail = String(text.suffix(16))
        let firstHalf = String(tail.prefix(8)), secondHalf = String(tail.suffix(8))
        guard firstHalf == secondHalf, firstHalf.allSatisfy({ $0.isHexDigit }) else { return nil }
        let title = String(text.dropLast(16))
        guard !title.isEmpty else { return nil }
        let pic = firstHalf.drop(while: { $0 == "0" })
        return (titleID: title, picID: pic.isEmpty ? "0" : String(pic))
    }
}

/// One game's entry in the bundled Xbox 360 gamerpic catalog: its display
/// name, its archive title ID, and the pic IDs that belong to it.
public struct GamerpicTitle: Codable, Equatable {
    public var name: String
    public var title: String
    public var pics: [String]
    public init(name: String, title: String, pics: [String]) { self.name = name; self.title = title; self.pics = pics }
}

public enum GamerpicCatalog {
    /// Decodes the bundled catalog (catalog/gamerpic-catalog.json, staged into
    /// the app's Catalogue folder at build time) sorted by game name.
    public static func load(from data: Data) throws -> [GamerpicTitle] {
        try JSONDecoder().decode([GamerpicTitle].self, from: data)
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}

/// Another profile's current picture, resolved to the write that copies it:
/// a 360 tile when the profile has one, otherwise its public picture URL.
public struct CopiedProfile: Equatable {
    public var gamertag: String
    public var bio: String
    public var location: String
    public var gamerpic: CopiedGamerpic?
    public init(gamertag: String, bio: String, location: String, gamerpic: CopiedGamerpic?) {
        self.gamertag = gamertag; self.bio = bio; self.location = location; self.gamerpic = gamerpic
    }
}

public struct CopiedGamerpic: Equatable {
    public enum Source: Equatable {
        case tile(String)
        case publicPic(String)
    }
    public var gamertag: String
    public var imageURL: String
    public var source: Source
    public init(gamertag: String, imageURL: String, source: Source) {
        self.gamertag = gamertag; self.imageURL = imageURL; self.source = source
    }
    /// Decision from raw profile settings. A parseable 360 tile wins, then
    /// PublicGamerpic, then GameDisplayPicRaw. No usable picture throws.
    public static func decide(gamertag: String, settings: [String: String]) throws -> CopiedGamerpic {
        let name = settings["Gamertag"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        let tag = (name?.isEmpty == false) ? name! : gamertag
        if let raw = settings["Xbox360Gamerpic"], let tile = Xbox360Gamerpic.parseTileKey(raw) {
            return CopiedGamerpic(gamertag: tag,
                imageURL: Xbox360Gamerpic.imageURL(titleID: tile.titleID, picID: tile.picID),
                source: .tile(try Xbox360Gamerpic.tileKey(titleID: tile.titleID, picID: tile.picID)))
        }
        for key in ["PublicGamerpic", "GameDisplayPicRaw"] {
            if let url = Artwork.resolve(settings[key]) {
                return CopiedGamerpic(gamertag: tag, imageURL: url, source: .publicPic(url))
            }
        }
        throw LabsError.message("No gamerpic found for that gamertag.")
    }
}
