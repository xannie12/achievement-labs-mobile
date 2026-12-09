import Foundation

/// EXPERIMENTAL presence write through the documented userpresence
/// endpoint, as distinct from the presence-heartbeat route the app
/// already uses for spoofing.
///
/// The heartbeat route refuses this token class (403) because its only
/// legitimate caller is a first-party platform component. This sibling
/// endpoint — POST users/xuid({xuid})/devices/current/titles/current on
/// userpresence.xboxlive.com — is documented for setting the title on
/// the current device, but it has never been tried from the mobile
/// token. It may refuse exactly the same way; the result is reported
/// as-is and nothing here is presented as working spoofing.
public struct PresenceExperiment {
    private let service: XboxService
    public init(service: XboxService = XboxService()) { self.service = service }

    public func setCurrentTitle(_ titleID: String, account: Account) async throws {
        let value = titleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard JSON.numeric(value) else { throw LabsError.message("Enter a numeric Title ID.") }
        _ = try await service.toolRequest("https://userpresence.xboxlive.com/users/xuid(\(account.xuid))/devices/current/titles/current", account: account, version: "3", method: "POST", body: ["titleId": value, "state": "Active"])
    }
}
