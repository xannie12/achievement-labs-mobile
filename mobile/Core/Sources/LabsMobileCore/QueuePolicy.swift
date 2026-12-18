import Foundation

public enum QueueDecision: Equatable { case send(Int), verify(Int), review(Int), done }
public enum QueuePolicy {
    public static func needsReview(_ status: String) -> Bool {
        ["Failed", "Interrupted", "Unconfirmed", "Needs review"].contains { status.hasPrefix($0) }
    }
    public static func pendingVerification(_ status: String) -> Bool {
        ["Accepted", "Verifying", "Unconfirmed", "Interrupted", "Submitting"].contains { status.hasPrefix($0) }
    }
    public static func terminal(_ status: String) -> Bool {
        ["Already unlocked", "Confirmed", "Skipped by user"].contains { status.hasPrefix($0) }
    }
    public static func next(_ items: [QueueItem], stopOnFailure: Bool) -> QueueDecision {
        for (index,item) in items.enumerated() where item.status == "Waiting" { return .send(index) }
        for (index,item) in items.enumerated() {
            if pendingVerification(item.status) { return .verify(index) }
            if needsReview(item.status), stopOnFailure { return .review(index) }
        }
        return .done
    }
}
