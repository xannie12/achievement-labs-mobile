import Foundation

/// One of the signed-in user's own feed posts, as listed by userposts.
public struct FeedPost: Equatable, Identifiable {
    public var postID: String
    public var text: String
    public var postedAt: String
    public var id: String { postID }
    public init(postID: String, text: String, postedAt: String) { self.postID = postID; self.text = text; self.postedAt = postedAt }
}

/// Deletes the signed-in user's OWN text posts from their activity feed
/// via userposts.xboxlive.com. Only the user's own posts can ever be
/// listed or deleted here; the unlock/clip stories Xbox generates have
/// no delete for anyone, in any tool.
///
/// UNVERIFIED PATH: the exact post-DELETE shape is not cleanly
/// documented in public sources. The calls below use the best-documented
/// shape (DELETE users/me/posts/{postId}) and are flagged as unverified
/// in the UI; failures are reported as-is.
public struct FeedCleanup {
    private let service: XboxService
    public init(service: XboxService = XboxService()) { self.service = service }

    public func ownPosts(account: Account) async throws -> [FeedPost] {
        let data = try await service.toolRequest("https://userposts.xboxlive.com/users/me/posts", account: account)
        let root = try JSON.object(data)
        let posts = root["posts"] as? [[String: Any]] ?? root["userPosts"] as? [[String: Any]] ?? []
        return posts.compactMap { post in
            let id = JSON.string(post["postId"] ?? post["id"])
            guard !id.isEmpty else { return nil }
            let text = JSON.string(post["text"] ?? post["description"] ?? (post["textPost"] as? [String: Any])?["text"])
            let date = JSON.string(post["date"] ?? post["createdAt"] ?? post["timestamp"])
            return FeedPost(postID: id, text: text, postedAt: date)
        }
    }

    /// UNVERIFIED PATH — see the type comment.
    public func deletePost(_ post: FeedPost, account: Account) async throws {
        _ = try await service.toolRequest("https://userposts.xboxlive.com/users/me/posts/\(post.postID)", account: account, method: "DELETE")
    }

    /// Deletes every listed own post one at a time; stops at the first
    /// failure and reports how many were deleted before it.
    public func deleteAllOwn(account: Account) async throws -> Int {
        let posts = try await ownPosts(account: account)
        var deleted = 0
        for post in posts {
            try Task.checkCancellation()
            do { try await deletePost(post, account: account); deleted += 1 }
            catch { throw LabsError.message("Deleted \(deleted) of \(posts.count) posts before Xbox refused one (\(error.localizedDescription)). The delete path is unverified; the remaining posts were left alone.") }
        }
        return deleted
    }
}
