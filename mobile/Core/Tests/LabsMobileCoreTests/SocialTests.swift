import XCTest
@testable import LabsMobileCore
final class SocialTests:XCTestCase {
    func testFollowProfileDecorationFields() {
        let root:[String:Any] = ["people":[["gamertag":"Alpha","gamerScore":"12345",
            "displayPicRaw":"https://example.com/a.png","followerCount":400,
            "followingCount":12,"friendCount":3,
            "presenceDetail":["presenceText":"Online"]]]]
        let profile = SocialCleanup.followProfile(from:root,xuid:"111",gamertag:"alpha",isFollowing:true)
        XCTAssertEqual(profile.gamertag,"Alpha")
        XCTAssertEqual(profile.gamerscore,12345)
        XCTAssertEqual(profile.followers,400)
        XCTAssertEqual(profile.following,12)
        XCTAssertEqual(profile.friends,3)
        XCTAssertEqual(profile.presence,"Online")
        XCTAssertTrue(profile.isFollowing)
    }
    func testFollowProfileBareFallback() {
        let profile = SocialCleanup.followProfile(from:[:],xuid:"222",gamertag:"Beta",isFollowing:false)
        XCTAssertEqual(profile.gamertag,"Beta")
        XCTAssertNil(profile.gamerscore)
        XCTAssertNil(profile.followers)
        XCTAssertEqual(profile.presence,"")
        XCTAssertFalse(profile.isFollowing)
    }
}
