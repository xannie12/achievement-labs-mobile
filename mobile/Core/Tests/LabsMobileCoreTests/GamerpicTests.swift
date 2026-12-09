import XCTest
@testable import LabsMobileCore
final class GamerpicTests:XCTestCase {
    func testBuildsTileKeyFromArchiveURL() throws {
        XCTAssertEqual(try Xbox360Gamerpic.tileKey(fromPicURL:"https://assets.xboxgamer.pics/titles/584108cf/1234.png"),"584108cf0000123400001234")
    }
    func testPadsPicIDAndIgnoresQueryAndTrailingSlash() throws {
        XCTAssertEqual(try Xbox360Gamerpic.tileKey(fromPicURL:"https://assets.xboxgamer.pics/titles/4d5307d6/20004.png/?download=1"),"4d5307d60002000400020004")
    }
    func testKeepsFullLengthPicID() throws {
        XCTAssertEqual(try Xbox360Gamerpic.tileKey(fromPicURL:"https://assets.xboxgamer.pics/titles/584108cf/28004abc.png"),"584108cf28004abc28004abc")
    }
    func testRejectsOverlongPicID() {
        XCTAssertThrowsError(try Xbox360Gamerpic.tileKey(fromPicURL:"https://assets.xboxgamer.pics/titles/584108cf/123456789.png"))
    }
    func testRejectsUnparseableInput() {
        XCTAssertThrowsError(try Xbox360Gamerpic.tileKey(fromPicURL:"1234.png"))
        XCTAssertThrowsError(try Xbox360Gamerpic.tileKey(fromPicURL:""))
    }
    func testBuildsTileKeyFromIDs() throws {
        XCTAssertEqual(try Xbox360Gamerpic.tileKey(titleID:"584108cf",picID:"1234"),"584108cf0000123400001234")
        XCTAssertThrowsError(try Xbox360Gamerpic.tileKey(titleID:"584108cf",picID:"123456789"))
        XCTAssertThrowsError(try Xbox360Gamerpic.tileKey(titleID:"",picID:"1234"))
    }
    func testImageURLMatchesArchiveLayout() {
        XCTAssertEqual(Xbox360Gamerpic.imageURL(titleID:"4d5307d6",picID:"20004"),"https://assets.xboxgamer.pics/titles/4d5307d6/20004.png")
    }
    func testCatalogDecodesAndSorts() throws {
        let json = "[{\"name\":\"B Game\",\"title\":\"11111111\",\"pics\":[\"20000\"]},{\"name\":\"a Game\",\"title\":\"22222222\",\"pics\":[\"20000\",\"20001\"]}]"
        let titles = try GamerpicCatalog.load(from: Data(json.utf8))
        XCTAssertEqual(titles.map(\.name), ["a Game","B Game"])
        XCTAssertEqual(titles[0].pics.count, 2)
    }
}
