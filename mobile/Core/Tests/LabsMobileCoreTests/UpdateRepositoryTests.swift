import XCTest
@testable import LabsMobileCore

final class UpdateRepositoryTests: XCTestCase {
    func testAppAndEventChecksUseOfficialRepositoryWithoutAccountHeaders() async throws {
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [UpdateRepositoryProtocol.self]
        let updates = PublicSync(session:URLSession(configuration:config))
        let release = try await updates.release(); XCTAssertNil(release)
        let index = try await updates.catalog(CatalogFeed.index,limit:CatalogFeed.indexLimit); XCTAssertEqual(String(decoding:index,as:UTF8.self),"{}")
        do { _ = try await updates.catalog(URL(string:"https://achievement-labs.github.io/achievement-labs-catalog/mobile/catalogue.json")!,limit:1024); XCTFail("Only signed catalog files may be requested") } catch {}
        XCTAssertFalse(CatalogFeed.allowed(URL(string:CatalogFeed.base + "titles/7.json")!))
        XCTAssertTrue(CatalogFeed.allowed(URL(string:CatalogFeed.base + "titles/7.0123456789ab.json")!))
    }
}
private final class UpdateRepositoryProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        XCTAssertEqual(request.httpMethod,"GET"); XCTAssertNil(request.httpBody)
        XCTAssertNil(request.value(forHTTPHeaderField:"Authorization")); XCTAssertNil(request.value(forHTTPHeaderField:"tickets"))
        let data: Data
        if request.url?.absoluteString == "https://api.github.com/repos/xannie12/achievement-labs-mobile/releases?per_page=100" { data = Data("[]".utf8) }
        else {
            XCTAssertEqual(request.url?.absoluteString,"https://achievement-labs.github.io/achievement-labs-catalog/mobile/v2/index.json")
            data = Data("{}".utf8)
        }
        client?.urlProtocol(self,didReceive:HTTPURLResponse(url:request.url!,statusCode:200,httpVersion:nil,headerFields:nil)!,cacheStoragePolicy:.notAllowed)
        client?.urlProtocol(self,didLoad:data); client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
