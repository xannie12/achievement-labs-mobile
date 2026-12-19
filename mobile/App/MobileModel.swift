import SwiftUI
import LabsMobileCore
import UserNotifications
import UIKit
import WebKit
import Combine

final class NotificationPresentation: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationPresentation()
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) { completionHandler([.banner, .sound]) }
}

@MainActor final class MobileModel: ObservableObject {
    @Published private(set) var account: Account?
    @Published var games: [Game] = []
    @Published var rows: [Achievement] = []
    @Published var selectedGame: Game?
    @Published var queue: [QueueItem] = []
    @Published var queueBook = SavedQueueBook()
    @Published var pendingQueueItems: [QueueItem] = []
    private var pendingQueueReplacesTitle = false
    private var queueBookURL: URL? { account.map { directory.appendingPathComponent("queue-library-\($0.xuid).json") } }
    @Published var status = "Connect an Xbox account in Settings."
    @Published var busy = false
    @Published var running = false
    @Published var presenceTitle = ""
    @Published var presenceStarted: Date?
    @Published var presenceRunning = false
    @Published var nextAction: Date?
    @Published var rowResults: [String: String] = [:]
    @Published var baseCompleted = Set<String>()
    @Published var selectedTab = 0
    /// Bumped when Open Game Session is tapped so any pushed achievements
    /// page or Find any game sheet dismisses instead of covering the tab.
    @Published var gameSessionNavigation = 0
    @Published var error: String? {
        didSet {
            // Navigation cancels in-flight loads; that is not a user error.
            if let value = error, value.contains("CancellationError") { error = nil; return }
            guard let value = error, let range = value.range(of: " Server said:") else { return }
            error = String(value[..<range.lowerBound]) + " Details are in Settings, then Diagnostics."
        }
    }
    @AppStorage("queueDelay") var queueDelay = 60.0
    @AppStorage("stopOnFailure") var stopOnFailure = true
    @AppStorage("gpdContribute") var gpdContribute = false
    @AppStorage("stopOnPresenceFailure") var stopOnPresenceFailure = true
    @AppStorage("notifyCompletion") var notifyCompletion = true
    @AppStorage("notifyUnlockFailure") var notifyUnlockFailure = true
    @Published var nextQueueItemID: String?
    @Published var lastHeartbeat: Date?
    @AppStorage("notifyPresenceFailure") var notifyPresenceFailure = true
    @AppStorage("showMythic") var showMythic = true
    @AppStorage("highlightCompleted") var highlightCompleted = true
    @Published var queueTitle = ""
    @Published var referenceGamertag = ""
    @Published var referenceInfo = ""
    @Published var eventsSyncing = false
    @Published var eventSyncStatus = "Event catalog not downloaded yet."
    @Published var pendingPCSignInOnly = false
    @Published var pendingPCEventOnly = false
    @Published var pendingPCAccount: Account?
    private var pendingPCExpiry: Date?
    @Published var pcSyncStatus = ""
    @AppStorage("autoSyncEvents") var autoSyncEvents = true
    @AppStorage("autoRefreshLibrary") var autoRefreshLibrary = true
    private var lifecycleRunning = false
    private var lastLibraryRefresh = Date.distantPast
    private var lastEventsCheck = Date.distantPast
    private var lastEventsAttempt = Date.distantPast
    @Published var refreshingSignIn = false
    @Published var sessionStatus = ""
    @Published var eventTokenProbeStatus = ""
    @Published var gamerpicStatus = ""
    /// Bumped whenever the account picture may have changed behind its
    /// (unchanging) URL, so profile-picture views refetch instead of
    /// serving the cached image.
    @Published var profileArtVersion = 0
    @Published var gamerpicCatalog: [GamerpicTitle] = []
    @Published var copiedGamerpic: CopiedGamerpic?
    @Published var spoofDiagnostics = ""
    @AppStorage("launchPage") var launchPage = 4
    @AppStorage("rememberSignIn") var rememberSignIn = true
    @AppStorage("signInBrowser") var signInBrowser = "In app"
    private var renewalTask: Task<Account,Error>?
    private var lastEventTokenAttempt: Date = .distantPast
    @Published var spoofStatus = "No heartbeat sent."
    @Published var playedHours: [String:Double] = [:]
    @Published var titleDetails: [String:Game] = [:]
    @Published var checkedCompletion = Set<String>()
    @Published var scanningCompletion = false
    @AppStorage("loginProfile") var loginProfile = LoginProfile.desktop.rawValue
    private var savedTotals: [String:Int] = [:]
    private var verifiedUnlocked: [String:Int] = [:]
    private var verifiedNames: [String:String] = [:]
    private var verifiedPlatforms: [String:[String]] = [:]
    private var verifiedArt: [String:String] = [:]
    private func saveCompletionCache() {
        guard let url = completionURL else { return }
        try? JSONEncoder().encode(CompletionCache(mythic:baseCompleted,checked:checkedCompletion,totals:savedTotals,unlocked:verifiedUnlocked,names:verifiedNames,platforms:verifiedPlatforms,art:verifiedArt)).write(to:url,options:[.atomic,.completeFileProtection])
    }
    let api: XboxService = {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains(where: { $0.hasPrefix("--ui-preview=") }) {
            let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [PreviewOfflineProtocol.self]
            return XboxService(session:URLSession(configuration:config))
        }
        #endif
        return XboxService()
    }()
    let catalogue: Catalogue?
    private var generation = UUID()
    @AppStorage("continueQueueInBackground") var continueQueueInBackground = false
    @Published var transportDiagnostics = ""
    /// Read-only Stats viewer rows. Editing proven not to take (2026-12-16);
    /// write code dormant for a future captured-schema mapping effort.
    @Published var statsRows: [StatEditorRow] = []
    @Published var statsTitleID = ""
    @Published var statsLoading = false
    @Published var statsWriting = false
    @Published var statsStatus = ""
    @Published var statsDiagnostics = ""
    @Published var playtimeDiagnostics = ""
    @Published var titleUnlockDiagnostics = ""
    /// Locally persisted stat submissions (pending values + last write
    /// outcome for Diagnostics), keyed by account, title and stat.
    private var statSubmissions = StatSubmissionStore()
    private var statsBundle: StatsTitleBundle?
    /// Live SCID from TitleHub when it differs from the catalog one.
    private var statsServiceConfigId: String?
    private var statsManifest: StatsManifest?
    private var statsManifestChecked = Date.distantPast
    private var statsLoadToken = UUID()
    @Published var checkingConnections = false
    @Published var editingQueueDelay = false
    @AppStorage("continueSpoofInBackground") var continueSpoofInBackground = false
    @AppStorage("spoofBackgroundMinutes") var spoofBackgroundMinutes = 30.0
    @Published var spoofStopReason = ""
    @Published var spoofCleanupStatus = ""
    private var presenceDeadline: Date?
    private var sessionStatusTask: Task<Void,Never>?
    private var sessionStatusGeneration = UUID()
    private var backgroundHadFailure = false
    @AppStorage("continueSpoofWithQueue") var continueSpoofWithQueue = true
    let continuedQueue = ContinuedQueue()
    private var continuedObservation: AnyCancellable?
    private var audioObservation: AnyCancellable?
    @AppStorage("useExtendedAudio") var useExtendedAudio = false
    let extendedAudio = ExtendedAudioSession()
    let liveStatus = SessionLiveStatus()
    var extendedBackgroundAllowed: Bool { useExtendedAudio && extendedAudio.active && (presenceDeadline ?? .distantPast) > Date() }
    var queueBackgroundAllowed: Bool { continueQueueInBackground && running && queueTask?.isCancelled != true && (continuedQueue.active || extendedBackgroundAllowed) }
    var presenceBackgroundAllowed: Bool { presenceRunning && presenceTask?.isCancelled != true && (extendedBackgroundAllowed || (continuedQueue.active && ((continueSpoofInBackground && (presenceDeadline ?? .distantPast) > Date()) || (continueSpoofWithQueue && queueBackgroundAllowed)))) }
    private var queueTask: Task<Void, Never>?
    private var presenceTask: Task<Void, Never>?
    private var foreground = true
    private var presenceStopping = false
    private var presenceCleanupNeeded = false
    private let directory: URL
    private var queueURL: URL? { account.map { directory.appendingPathComponent("queue-\($0.xuid).json") } }
    init() {
        UNUserNotificationCenter.current().delegate = NotificationPresentation.shared
        directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("AchievementLabs", isDirectory: true)
        let catalogStorage = directory.appendingPathComponent("Catalog", isDirectory: true)
        catalogue = Bundle.main.resourceURL.map { try? Catalogue(folder: $0.appendingPathComponent("Catalogue"), storage: catalogStorage) } ?? nil
        continuedObservation = continuedQueue.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send(); Task { @MainActor [weak self] in self?.updateSessionCard() } }
        audioObservation = extendedAudio.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send(); Task { @MainActor [weak self] in self?.updateSessionCard() } }
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--storage-self-test") {
            do {
                guard try SecureStore.read() == nil else { throw LabsError.message("Synthetic storage check requires an empty simulator Keychain.") }
                let fixture = Data("synthetic-storage-fixture".utf8)
                try SecureStore.save(fixture)
                guard try SecureStore.read() == fixture else { throw LabsError.message("Synthetic storage read did not match.") }
                try SecureStore.remove()
                guard try SecureStore.read() == nil else { throw LabsError.message("Synthetic storage delete failed.") }
            } catch { fatalError("Synthetic Keychain check failed: \(error.localizedDescription)") }
        }
        #endif
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            if !rememberSignIn { try SecureStore.remove() }
            if rememberSignIn, let data = try SecureStore.read() { account = try JSONDecoder().decode(Account.self, from: data); status = "Saved account loaded."; loadQueue(); loadCompletion() }
        } catch { self.error = "Could not load protected account or queue storage." }
        if catalogue == nil { error = "App resources could not be read. Event actions remain unavailable." }
        else if let catalogue, !catalogue.isEmpty { eventSyncStatus = "Event catalog revision \(catalogue.revision) · \(catalogue.readyTitles) games with mobile event data." }
        if catalogue != nil, FileManager.default.fileExists(atPath:directory.appendingPathComponent("synced-events.json").path) {
            do { try catalogue?.loadCache(directory.appendingPathComponent("synced-events.json")); eventSyncStatus = "Imported event packs loaded alongside the signed catalog." }
            catch { eventSyncStatus = "Imported event pack cache could not be validated and was ignored." }
        }
        loadStatSubmissions(); seedPendingFromLastWrite()
        selectedTab = account == nil ? 4 : ([0,1,2,3,4,5].contains(launchPage) ? (launchPage == 2 ? 1 : launchPage) : 4)
        #if DEBUG
        if let argument = ProcessInfo.processInfo.arguments.first(where: { $0.hasPrefix("--ui-preview=") }) { configurePreview(String(argument.dropFirst("--ui-preview=".count))) }
        #endif
    }
    private func saveAccount(_ input: Account) throws {
        var next = input
        if let previous=account,previous.xuid == next.xuid {
            if previous.eventToken == next.eventToken && next.eventTokenExpiryHash == nil { next.eventTokenExpiresAt=previous.eventTokenExpiresAt;next.eventTokenExpiryHash=previous.eventTokenExpiryHash }
        }
        if EventTokenLifetime.expiry(next) == nil { next.eventTokenExpiresAt=nil;next.eventTokenExpiryHash=nil }
        if rememberSignIn { try SecureStore.save(JSONEncoder().encode(next),allowBackground:continueQueueInBackground || continueSpoofInBackground) }
        else { next.refreshToken = nil; try SecureStore.remove() }
        if account?.xuid != next.xuid { eventTokenProbeStatus = ""; gamerpicStatus = ""; copiedGamerpic = nil; lastEventTokenAttempt = .distantPast }
        account = next
    }
    private func authorizedAccount(force: Bool = false) async throws -> Account {
        if let renewalTask { return try await renewalTask.value }
        guard let current = account else { throw LabsError.message("Connect your Xbox account first.") }
        guard force || current.needsRefresh() else { return current }
        guard rememberSignIn, current.refreshToken?.isEmpty == false, let profile = current.loginProfile.flatMap(LoginProfile.init(rawValue:)) else {
            if force || current.needsRefresh() { throw LabsError.message("Sign in once with Remember sign-in enabled to renew this session.") }; return current
        }
        let version = generation; refreshingSignIn = true; sessionStatus = "Renewing remembered sign-in…"
        let task = Task { @MainActor [self] () async throws -> Account in
            defer { renewalTask = nil; refreshingSignIn = false }
            do {
                let next = try await BrowserLogin(profile:profile).refresh(current) { rotated in
                    guard version == self.generation, self.account?.xuid == current.xuid, self.rememberSignIn else { throw CancellationError() }
                    var saved = rotated; saved.eventToken = self.account?.eventToken ?? rotated.eventToken
                    try self.saveAccount(saved)
                }
                guard version == generation, account?.xuid == current.xuid else { throw CancellationError() }
                var saved = next; saved.eventToken = account?.eventToken ?? next.eventToken
                try saveAccount(saved); sessionStatus = "Remembered sign-in renewed."; return saved
            } catch {
                sessionStatus = "Could not renew sign-in. A browser sign-in may be needed."; freshSignInPending = true; throw error
            }
        }
        renewalTask = task
        return try await task.value
    }
    /// Only read operations may be repeated after a 401; unlocks and failed heartbeats are never replayed here.
    func openGameSession(_ game:Game) {
        titleDetails[game.id] = game
        if !running && !presenceRunning && !busy {
            if queueBook.shouldRestore(game.id, current:queue, active:running || presenceRunning) {
                loadGameQueue(game.id, append:false)
            }
            queueTitle = game.id; presenceTitle = game.id
        }
        else if queueTitle != game.id || presenceTitle != game.id { status = "Stop active sessions before changing games." }
        gameSessionNavigation += 1
        selectedTab = 1
    }
    private func readWithAccount<T>(_ operation: (Account) async throws -> T) async throws -> T {
        let current = try await authorizedAccount()
        do { return try await operation(current) }
        catch let error as XboxHTTPFailure where error.status == 401 && current.refreshToken?.isEmpty == false && rememberSignIn {
            let refreshed = try await authorizedAccount(force:true)
            return try await operation(refreshed)
        }
    }
    /// Runs one toolkit operation with the signed-in account, renewing the
    /// session on a 401 like other reads, and surfaces any failure in the
    /// shared error banner. Returns nil on failure.
    func runTool<T>(_ operation: (Account, XboxService) async throws -> T) async -> T? {
        do { return try await readWithAccount { account in try await operation(account, api) } }
        catch { self.error = error.localizedDescription; return nil }
    }
    func renewSignIn() async {
        guard !busy, !running, !presenceRunning else { return }; busy = true; defer { busy = false }
        do { _ = try await authorizedAccount(force:true); status = "Sign-in renewed." }
        catch { self.error = error.localizedDescription }
    }
    func updateRememberSignIn() async {
        guard !refreshingSignIn else { return }
        do {
            if let current = account { try saveAccount(current) } else if !rememberSignIn { try SecureStore.remove() }
            if !rememberSignIn { await clearMicrosoftCookies(); sessionStatus = "Sign-in will be forgotten when the app closes." }
            else { sessionStatus = account?.refreshToken == nil ? "Sign in once to enable automatic renewal." : "Sign-in remembered." }
        } catch { self.error = error.localizedDescription }
    }
    private func clearMicrosoftCookies() async {
        let store = WKWebsiteDataStore.default(); let types = WKWebsiteDataStore.allWebsiteDataTypes()
        let records = await store.dataRecords(ofTypes:types)
        let microsoft = records.filter { record in
            ["live.com","microsoft.com","microsoftonline.com","msauth.net","msftauth.net"].contains { record.displayName == $0 || record.displayName.hasSuffix("." + $0) }
        }
        await store.removeData(ofTypes:types,for:microsoft)
    }
    func connect(_ token: String) async {
        guard !busy, !refreshingSignIn, !running, !presenceRunning else { return }; busy = true; defer { busy = false }
        browserLogin = nil; browserPending = false
        let version = generation
        do {
            var next = try await api.connect(token)
            guard version == generation else { return }
            if next.xuid == account?.xuid { next.eventToken = account?.eventToken ?? "" }
            try saveAccount(next); sessionStatus = rememberSignIn && next.refreshToken != nil ? "Sign-in remembered." : "Session saved."; generation = UUID(); games = []; rows = []; selectedGame = nil; baseCompleted = []; rowResults = [:]; queue = []; titleDetails = [:]; playedHours = [:]; referenceInfo = ""; clearStats(); loadQueue(); loadCompletion()
            status = "Connected as \(next.gamertag)."
            Task { await maintainOnOpen(forceLibrary:true) }
        } catch { self.error = error.localizedDescription }
    }
    @Published var browserPending = false
    /// Set when remembered sign-in renewal is rejected, so Settings can
    /// offer a fresh browser sign-in instead of dead-ending on the error.
    @Published var freshSignInPending = false
    private var browserLogin: BrowserLogin?
    func beginBrowserLogin() -> URL? {
        guard !busy, !refreshingSignIn, !running, !presenceRunning else { return nil }
        let login = BrowserLogin(profile:LoginProfile(rawValue:loginProfile) ?? .desktop); browserLogin = login; browserPending = true
        return login.startURL
    }
    func cancelBrowserLogin() { guard !busy else { return }; browserLogin = nil; browserPending = false }
    func finishBrowserLogin(_ redirect: String) async {
        guard let login = browserLogin, !busy, !refreshingSignIn, !running, !presenceRunning else { return }
        busy = true; defer { busy = false; browserPending = false; browserLogin = nil; Task { await maintainOnOpen(forceLibrary:true) } }
        do {
            var next = try await login.complete(redirect)
            if next.xuid == account?.xuid { next.eventToken = account?.eventToken ?? "" }
            try saveAccount(next); sessionStatus = rememberSignIn && next.refreshToken != nil ? "Sign-in remembered." : "Session saved."; generation = UUID(); games = []; rows = []; selectedGame = nil; baseCompleted = []; rowResults = [:]; queue = []; titleDetails = [:]; playedHours = [:]; referenceInfo = ""; clearStats(); loadQueue(); loadCompletion()
            status = "Connected as \(next.gamertag). Refresh the library."
            if next.loginProfile != nil, rememberSignIn, next.refreshToken?.isEmpty == false {
                // Fetch the event token in the background once, right after
                // sign-in, so the first event unlock does not have to wait
                // for it. A saved token that is still current is reused
                // and no request is made.
                Task { _ = try? await self.ensureEventToken() }
            }
        } catch { self.error = error.localizedDescription }
    }
    private func eventTokenNeedsRefresh(_ current: Account) -> Bool {
        if current.eventToken.isEmpty { return true }
        return EventTokenLifetime.expiry(current).map { $0 <= Date().addingTimeInterval(300) } ?? false
    }
    private func refreshMobileEventToken(force: Bool = false) async throws -> Account {
        guard let current = account else { throw LabsError.message("Connect your Xbox account first.") }
        guard foreground, rememberSignIn, let profile = current.loginProfile.flatMap(LoginProfile.init(rawValue:)), current.refreshToken?.isEmpty == false else {
            throw LabsError.message("Sign in with Remember sign-in enabled to request an event token.")
        }
        if !force && (!eventTokenNeedsRefresh(current) || Date().timeIntervalSince(lastEventTokenAttempt) < 600) { return current }
        if let renewalTask { return try await renewalTask.value }
        lastEventTokenAttempt = Date()
        refreshingSignIn = true
        eventTokenProbeStatus = "Requesting event token…"
        let version = generation
        let task = Task { @MainActor [self] () async throws -> Account in
            defer { renewalTask = nil; refreshingSignIn = false }
            let next = try await BrowserLogin(profile:profile).acquireEventToken(current) { rotated in
                guard version == self.generation, self.account?.xuid == current.xuid, self.rememberSignIn else { throw CancellationError() }
                var saved = rotated; saved.eventToken = self.account?.eventToken ?? rotated.eventToken
                try self.saveAccount(saved)
            }
            guard version == generation, account?.xuid == current.xuid, rememberSignIn else { throw CancellationError() }
            try saveAccount(next); return next
        }
        renewalTask = task
        do {
            let next = try await task.value
            eventTokenProbeStatus = "Event token saved."
            return next
        } catch {
            eventTokenProbeStatus = "Event token request failed: " + error.localizedDescription
            throw error
        }
    }
    /// The fork's original call sites (the post-sign-in prefetch and the
    /// manual send path) go through the same refresh as everything else.
    func ensureEventToken() async throws -> Account { try await refreshMobileEventToken() }
    func testMobileEventToken() async {
        guard !busy, !refreshingSignIn, !running, !presenceRunning else { return }
        busy = true; defer { busy = false }
        _ = try? await refreshMobileEventToken(force: true)
    }
    func saveEventToken(_ input: String) {
        guard var current = account, !running, !busy else { return }
        do { current.eventToken = try Tokens.normalize(input, event: true); try saveAccount(current); status = "Event token saved." }
        catch { self.error = error.localizedDescription }
    }
    func removeEventToken() { guard var current = account, !running, !busy else { return }; current.eventToken = ""; do { try saveAccount(current) } catch { self.error = error.localizedDescription } }
    /// Sets the account's displayed picture to an original Xbox 360 gamerpic
    /// from the xboxgamer.pics archive. The profile service is pointed at the
    /// existing tile; nothing is uploaded. Choosing any picture in the Xbox
    /// app undoes it.
    func setXbox360Gamerpic(_ input: String) async {
        guard let current = account, !busy, !running, !presenceRunning else { return }
        do { try await applyXbox360Gamerpic(tileKey: Xbox360Gamerpic.tileKey(fromPicURL: input), account: current) }
        catch { gamerpicStatus = error.localizedDescription }
    }
    /// Sets the account's displayed picture to the catalog entry picked in
    /// the gamerpic gallery. Same write as the pasted-link path.
    func setXbox360Gamerpic(titleID: String, picID: String) async {
        guard let current = account, !busy, !running, !presenceRunning else { return }
        do { try await applyXbox360Gamerpic(tileKey: Xbox360Gamerpic.tileKey(titleID: titleID, picID: picID), account: current) }
        catch { gamerpicStatus = error.localizedDescription }
    }
    private func applyXbox360Gamerpic(tileKey: String, account current: Account) async throws {
        busy = true; defer { busy = false }
        try await api.setXbox360Gamerpic(current, tileKey: tileKey)
        gamerpicStatus = "Gamerpic set. It may take a while to appear."
        if let fresh = try? await api.connect(current.authorization), fresh.xuid == current.xuid, var updated = account, updated.xuid == current.xuid {
            updated.gamerpic = fresh.gamerpic; updated.gamerscore = fresh.gamerscore; try? saveAccount(updated)
        }
        profileArtVersion += 1
    }
    func searchCopiedGamerpic(_ gamertag: String) async {
        guard let current = account, !busy, !running, !presenceRunning else { return }
        busy = true; defer { busy = false }
        do { copiedGamerpic = try await api.copiedGamerpic(gamertag: gamertag, account: current); gamerpicStatus = "" }
        catch { copiedGamerpic = nil; gamerpicStatus = error.localizedDescription }
    }
    func useCopiedGamerpic() async {
        guard let current = account, let copied = copiedGamerpic, !busy, !running, !presenceRunning else { return }
        busy = true; defer { busy = false }
        do {
            switch copied.source {
            case .tile(let key): try await api.setXbox360Gamerpic(current, tileKey: key)
            case .publicPic(let url): try await api.setPublicGamerpic(current, url: url)
            }
            gamerpicStatus = "Gamerpic set. It may take a while to appear."
            if let fresh = try? await api.connect(current.authorization), fresh.xuid == current.xuid, var updated = account, updated.xuid == current.xuid {
                updated.gamerpic = fresh.gamerpic; updated.gamerscore = fresh.gamerscore; try? saveAccount(updated)
            }
            profileArtVersion += 1
        } catch { gamerpicStatus = error.localizedDescription }
    }
    /// Loads the bundled Xbox 360 gamerpic catalog once, the first time the
    /// gallery is opened. A missing or unreadable file leaves the gallery
    /// empty; the pasted-link path keeps working either way.
    func loadGamerpicCatalog() {
        guard gamerpicCatalog.isEmpty,
              let url = Bundle.main.resourceURL?.appendingPathComponent("Catalogue").appendingPathComponent("gamerpic-catalog.json"),
              let data = try? Data(contentsOf: url),
              let titles = try? GamerpicCatalog.load(from: data) else { return }
        gamerpicCatalog = titles
    }
    func disconnect() async {
        guard !busy else { return }
        busy = true; defer { busy = false }
        browserLogin = nil; browserPending = false; generation = UUID(); renewalTask?.cancel()
        pauseQueue(); if let queueTask { await queueTask.value }; await stopPresence(); generation = UUID()
        do { try SecureStore.remove(); await clearMicrosoftCookies(); account = nil; games = []; rows = []; queue = []; queueBook = SavedQueueBook(); pendingQueueItems = []; selectedGame = nil; baseCompleted = []; checkedCompletion = []; savedTotals = [:]; verifiedUnlocked = [:]; verifiedNames = [:]; verifiedPlatforms = [:]; verifiedArt = [:]; titleDetails = [:]; playedHours = [:]; clearStats(); status = "Disconnected." }
        catch { self.error = "Could not remove the Keychain session." }
    }
    func refreshGames() async {
        guard let account, !busy else { return }; busy = true; defer { busy = false }; let version = generation
        status = "Downloading library…"
        do { let loaded = try await readWithAccount { try await api.games($0) }; guard version == generation else { return }; games = loaded.map(withTotal)
            // App-added rows: titles the achievements service has verified
            // unlocks for but title history has no entry for (unlocked
            // without being played) are listed from the saved name and
            // counts, so they appear in the Library like any other title.
            // They carry no last-played date, so they stay out of
            // "Recently played"; once title history gains the title, its
            // own row replaces this one.
            let known = Set(games.map(\.id))
            let extras = verifiedUnlocked.filter { !known.contains($0.key) && $0.value > 0 }.compactMap { (id,count) -> Game? in
                guard let name = verifiedNames[id], let total = savedTotals[id] else { return nil }
                return try? Game(["titleId":id,"name":name,"devices":verifiedPlatforms[id] ?? [],"displayImage":verifiedArt[id] ?? "","achievement":["currentAchievements":count,"totalAchievements":total]])
            }
            if !extras.isEmpty { games += extras }
            // One-time Store lookup fills in box art for app-added rows;
            // the URL is cached with the completion data, so later
            // refreshes skip the lookup.
            var artChanged = false
            for extra in extras where extra.image.isEmpty {
                guard version == generation else { break }
                if let candidates = try? await StoreArtwork.lookup(extra.id), let url = StoreArtwork.best(candidates,width:200,height:200), let i = games.firstIndex(where: { $0.id == extra.id }) {
                    games[i].image = url.absoluteString; verifiedArt[extra.id] = url.absoluteString; artChanged = true
                }
            }
            if artChanged { saveCompletionCache() }
            do { let credentials = self.account ?? account
                var profile = try await api.connect(credentials.authorization)
                guard profile.xuid == credentials.xuid else { throw LabsError.message("Profile identity changed.") }
                profile.eventToken = credentials.eventToken; profile.loginProfile = credentials.loginProfile; profile.refreshToken = credentials.refreshToken; profile.authorizationExpiresAt = credentials.authorizationExpiresAt; try saveAccount(profile); profileArtVersion += 1 }
            catch { status = "Library loaded; profile details could not refresh." }
            lastLibraryRefresh = Date(); status = "Loaded \(games.count) titles." }
        catch is CancellationError { }
        catch { if !Task.isCancelled { self.error = error.localizedDescription; status = "Refresh failed; previous library retained." } }
    }
    func load(_ game: Game) async {
        guard let account, !busy else { return }; busy = true; defer { busy = false }; let version = generation
        do {
            var loaded = try await readWithAccount { try await api.achievements(game,account:$0) }
            if loaded.contains(where: \.eventBased) { await prepareEvents(game) }
            if loaded.contains(where: \.eventBased) { for i in loaded.indices { loaded[i].eventBased = true } }
            guard version == generation else { return }
            rows = loaded; selectedGame = game; rowResults = [:]
            if !games.contains(where:{ $0.id == game.id }) {
                let found = TitleSearch.applyingProgress(game,rows:loaded)
                titleDetails[game.id] = found; selectedGame = found
            }
            rememberCompletion(loaded, game:game)
            // Never overwrite valid legacy/library progress with an empty response.
            if !loaded.isEmpty, (!game.legacy || loaded.filter(\.unlocked).count >= game.unlocked), let i = games.firstIndex(where: { $0.id == game.id }) { games[i].unlocked = loaded.filter(\.unlocked).count; games[i].total = loaded.count }
            status = "Loaded \(loaded.count) achievements."
        } catch is CancellationError { }
        catch { if !Task.isCancelled { self.error = error.localizedDescription } }
    }
    func unavailable(_ row: Achievement, game: Game) -> String? {
        if game.legacy { return "Xbox 360/GFWL achievements are read-only on mobile." }
        if row.eventBased {
            guard let catalogue else { return "Event catalogue unavailable." }
            do { guard try catalogue.recipes(game.id).recipes[row.id] != nil else { return "No mapped mobile event data." } }
            catch { return error.localizedDescription }
            if account?.eventToken.isEmpty != false { return "Save a current event token in Settings." }
        } else if UUID(uuidString: row.serviceConfigID) == nil { return "Missing service configuration." }
        return nil
    }
    private func send(_ row: Achievement, game: Game, account: Account, allowBackground: Bool = false) async throws {
        guard foreground || (allowBackground && queueBackgroundAllowed) else { throw CancellationError() }
        if row.eventBased { await prepareEvents(game) }
        var active = account
        if row.eventBased {
            // Refresh a missing or expired event token before the unlock
            // is checked, so an event achievement is not silently skipped
            // for a token the app can re-issue itself.
            active = try await ensureEventToken()
        }
        if let reason = unavailable(row, game: game) { throw LabsError.message(reason) }
        if row.eventBased {
            guard !account.eventToken.isEmpty else { throw LabsError.message("Sign in on this device to request an event token.") }
            if let expiry = EventTokenLifetime.expiry(account), expiry <= Date() { throw LabsError.message("The event token expired. Open the app to refresh it before sending an event.") }
            guard let catalogue else { throw LabsError.message("Catalogue unavailable.") }
            let bodies = try catalogue.payloads(title: game.id, achievement: row.id, xuid: active.xuid)
            for body in bodies { try Task.checkCancellation(); guard foreground || (allowBackground && queueBackgroundAllowed) else { throw CancellationError() }; try await api.sendEvent(body, account: active,route:.windows) }
        } else {
            do { try await api.titleUnlock(row, game: game, account: account); titleUnlockDiagnostics = "Title unlock succeeded for \(game.name) (Title \(game.id), achievement \(row.id)) · profile \(account.loginProfile ?? "unknown") · " + Date().formatted(date:.numeric,time:.standard) }
            catch {
                if let failure = error as? XboxHTTPFailure {
                    titleUnlockDiagnostics = "Title unlock failed for \(game.name) (Title \(game.id), achievement \(row.id)). " + failure.diagnostic.replacingOccurrences(of: "\n", with: " · ")
                } else { titleUnlockDiagnostics = "Title unlock failed for \(game.name) (Title \(game.id), achievement \(row.id)). " + error.localizedDescription }
                if let failure = error as? XboxHTTPFailure, failure.status == 412, account.loginProfile == LoginProfile.ios.rawValue {
                    throw LabsError.message("Title unlocks need the Xbox desktop sign-in profile. Switch it in Settings, sign in again, then retry.")
                }
                throw error
            }
        }
    }
    func unlock(_ row: Achievement, game: Game) async { await unlockTogether([row],game:game) }
    func unlockTogether(_ selected: [Achievement], game: Game) async {
        guard account != nil, !busy, !running, foreground, !selected.isEmpty else { return }
        busy = true; defer { busy = false }
        do {
            _ = try await authorizedAccount()
            if selected.contains(where: \.eventBased), account != nil { _ = try? await refreshMobileEventToken() }
            guard let active = account else { throw LabsError.message("Connect your Xbox account first.") }
            let eligible = selected.filter { unavailable($0,game:game) == nil }
            // Concurrent achievements, but ordered event recipes within each achievement.
            for start in stride(from:0,to:eligible.count,by:3) {
                let chunk = Array(eligible[start..<min(start+3,eligible.count)])
                await withTaskGroup(of:(String,String).self) { group in
                    for row in chunk { group.addTask { [self] in
                        do { try await self.send(row,game:game,account:active); return (row.id,"Request accepted; refresh to verify progress.") }
                        catch { return (row.id,"Request not confirmed: " + error.localizedDescription + ". Refresh progress before retrying.") }
                    } }
                    for await (id,result) in group { rowResults[id] = result }
                }
            }
            status = "Finished. Refresh Xbox to verify."
        } catch { self.error = error.localizedDescription }
    }
    var nextQueueItem: QueueItem? { nextQueueItemID.flatMap { id in queue.first { $0.id == id } } }
    private func uncertain(_ error: Error) -> Bool {
        if error is XboxTransportFailure { return true }
        if let http = error as? XboxHTTPFailure { return http.status >= 500 || http.status == 408 }
        return (error as NSError).domain == NSURLErrorDomain
    }
    private func failQueue(_ index: Int, error: Error, mayHaveSent: Bool) async {
        rememberTransport(error); nextAction = nil
        let item = queue[index]
        if mayHaveSent {
            if let rows = try? await readWithAccount({ try await api.achievements(item.game,account:$0) }), rows.contains(where:{ $0.id == item.achievement.id && $0.unlocked }) {
                queue[index].status = "Confirmed unlocked after connection interruption"; _ = saveQueue(); return
            }
            queue[index].status = "Unconfirmed — connection interrupted; refresh before retrying"
        } else { queue[index].status = "Failed: " + error.localizedDescription }
        backgroundHadFailure = true; _ = saveQueue(); status = "Auto Unlock stopped at " + item.achievement.name + ": " + queue[index].status
        if notifyUnlockFailure { await notify("Auto Unlock needs attention",body:item.game.name + " · " + item.achievement.name + ". Open the app to review; no automatic retry was sent.") }
    }
    func skipQueueItem(_ id: String) {
        guard !running, !busy, let i = queue.firstIndex(where:{ $0.id == id }) else { return }
        queue[i].status = "Skipped by user"; queue[i].remainingDelay = nil; _ = saveQueue()
    }
    func exportQueueTransfer() throws -> Data {
        guard let account, !running, !busy else { throw LabsError.message("Pause Auto Unlock before exporting queues.") }
        guard saveQueue() else { throw LabsError.message("Could not save queues before export.") }
        let transfer = QueueTransfer(ownerXuid:account.xuid,games:queueBook.sorted.map(TransferGame.init))
        try transfer.validate(owner:account.xuid)
        return try JSONEncoder().encode(transfer)
    }
    func importQueueTransfer(_ data: Data) async {
        guard let account, !running, !busy, data.count <= 8*1024*1024 else { error = "Pause Auto Unlock and choose a queue file smaller than 8 MB."; return }
        busy = true; defer { busy = false }
        do {
            let transfer = try JSONDecoder().decode(QueueTransfer.self,from:data); try transfer.validate(owner:account.xuid)
            var imported: [QueueItem] = []
            for (index,saved) in transfer.games.enumerated() {
                guard !queue.contains(where:{ $0.game.id == saved.titleId }) else { throw LabsError.message("This transfer includes a game in the active queue. Load a different saved game before importing; current progress was retained.") }
                guard foreground else { throw LabsError.message("Keep the app open while importing. Existing queues retained.") }
                status = "Checking imported game \(index+1)/\(transfer.games.count)…"
                let game = try await readWithAccount { try await api.game(saved.titleId,account:$0) }
                let fresh = try await readWithAccount { try await api.achievements(game,account:$0) }
                for entry in saved.items {
                    guard var row = fresh.first(where:{ $0.id == entry.achievementId && Catalogue.normalized($0.name) == Catalogue.normalized(entry.name) }) else { throw LabsError.message("Imported achievement does not match this edition: " + entry.name) }
                    row.eventBased = fresh.contains(where: \.eventBased)
                    var item = QueueItem(game:game,achievement:row,delay:entry.delaySeconds)
                    item.remainingDelay = entry.remainingDelaySeconds; item.status = QueueTransfer.importedStatus(entry.status,unlocked:row.unlocked); imported.append(item)
                }
            }
            guard self.account?.xuid == account.xuid else { throw LabsError.message("Account changed during import.") }
            queueBook.saveSeparate(imported); guard writeQueueBook() else { return }
            status = "Imported \(transfer.games.count) saved game queues."
        } catch { self.error = error.localizedDescription }
    }
    func enqueue(_ selected: [Achievement], game: Game) {
        guard !running else { return }; queueTitle = game.id; titleDetails[game.id] = game
        let items = selected.filter { unavailable($0,game:game) == nil }.map { QueueItem(game:game,achievement:$0,delay:max(30,min(queueDelay,86400))) }
        offerQueue(items, replaceTitle:false); gameSessionNavigation += 1; selectedTab = 1
    }
    private func offerQueue(_ items: [QueueItem], replaceTitle: Bool) {
        guard !items.isEmpty else { return }
        if queue.contains(where:{ $0.game.id != items[0].game.id }) && !queue.contains(where:{ $0.game.id == items[0].game.id }) {
            pendingQueueItems = items; pendingQueueReplacesTitle = replaceTitle
        } else { applyQueueItems(items,replaceTitle:replaceTitle) }
    }
    func resolveQueueAddition(separate: Bool) {
        guard !running, !pendingQueueItems.isEmpty else { return }
        let items = pendingQueueItems; pendingQueueItems = []
        if separate { queueBook.saveSeparate(items); _ = writeQueueBook(); status = "Saved a separate game queue." }
        else { applyQueueItems(items,replaceTitle:pendingQueueReplacesTitle) }
    }
    private func applyQueueItems(_ items: [QueueItem], replaceTitle: Bool) {
        if replaceTitle, let title = items.first?.game.id { queue.removeAll { $0.game.id == title } }
        for item in items where !queue.contains(where:{ $0.id == item.id }) { queue.append(item) }
        _ = saveQueue(); status = "Queue saved."
    }
    func loadGameQueue(_ id: String, append: Bool) {
        guard !running, !busy, let saved = queueBook.games[id] else { return }
        guard saveQueue() else { return }
        if !append { queueBook.current = []; queue = [] }
        var items = saved.items
        for i in items.indices where items[i].status == "Submitting" { items[i].status = "Interrupted — refresh before retrying" }
        applyQueueItems(items,replaceTitle:false); queueTitle = id
        status = append ? "Saved game added to end of queue." : "Saved game loaded."
    }
    func removeQueueItem(_ id: String) {
        guard !running, !busy else { return }
        queue.removeAll { $0.id == id }; _ = saveQueue()
    }
    func deleteSavedGameQueue(_ id: String) {
        guard !running, !busy, account != nil, queueBook.games[id] != nil else { return }
        guard saveQueue() else { return }
        let previous = queueBook
        queueBook.deleteGame(id)
        guard writeQueueBook() else { queueBook = previous; return }
        queue = queueBook.current
        status = "Saved game queue deleted."
    }
    func resetQueueItem(_ id: String) {
        guard !running, !busy, let i = queue.firstIndex(where:{ $0.id == id }) else { return }
        queue[i].status = QueuePolicy.pendingVerification(queue[i].status) ? "Unconfirmed — awaiting Xbox verification" : "Waiting"; queue[i].remainingDelay = nil; _ = saveQueue()
    }
    func editQueueItem(_ id: String, seconds: Double) {
        guard !running, let i = queue.firstIndex(where:{ $0.id == id }), seconds.isFinite, (0...31_536_000).contains(seconds) else { return }
        queue[i].delay = seconds; queue[i].remainingDelay = nil; _ = saveQueue()
    }
    @discardableResult func saveQueue() -> Bool {
        guard account != nil else { return false }
        queueBook.capture(queue); return writeQueueBook()
    }
    @discardableResult private func writeQueueBook() -> Bool {
        guard let url = queueBookURL else { return false }
        do {
            try queueBook.validate()
            try JSONEncoder().encode(queueBook).write(to:url,options:[.atomic,(continueQueueInBackground || continueSpoofInBackground) ? .completeFileProtectionUntilFirstUserAuthentication : .completeFileProtection])
            return true
        } catch { self.error = "Could not save queue changes."; queueTask?.cancel(); return false }
    }
    private func loadQueue() {
        queueBook = SavedQueueBook(); pendingQueueItems = []
        do {
            if let url = queueBookURL, FileManager.default.fileExists(atPath:url.path) {
                queueBook = try JSONDecoder().decode(SavedQueueBook.self,from:Data(contentsOf:url))
            } else if let url = queueURL, FileManager.default.fileExists(atPath:url.path) {
                // Preserve the original file while migrating the former one-queue format.
                queueBook.capture(try JSONDecoder().decode([QueueItem].self,from:Data(contentsOf:url)))
            }
            try queueBook.validate(); queue = queueBook.current
            for i in queue.indices where queue[i].status == "Submitting" { queue[i].status = "Interrupted — refresh before retrying" }
            queueTitle = queue.first?.game.id ?? ""; _ = saveQueue()
        } catch { self.error = "The saved queue could not be read. Existing files were retained." }
    }
    func startQueue() {
        guard let account, foreground, !running, !busy else { return }
        if case .review(let i) = QueuePolicy.next(queue,stopOnFailure:stopOnFailure) { status = "Review " + queue[i].achievement.name + " before continuing. Use Retry or Skip."; error = status; return }
        guard queue.contains(where:{ $0.status == "Waiting" || QueuePolicy.pendingVerification($0.status) }) else { status = "No waiting achievements. Review failed or unconfirmed items before retrying."; return }
        running = true; let version = generation
        queueTask = Task { [weak self] in
            guard let self else { return }
            defer {
                let success = !Task.isCancelled && !self.queue.contains { !QueuePolicy.terminal($0.status) }
                if !success { self.backgroundHadFailure = true }
                self.running = false; self.nextAction = nil; self.nextQueueItemID = nil; self.queueTask = nil; self.updateSessionCard()
                UIApplication.shared.isIdleTimerDisabled = self.presenceStarted != nil
                self.finishSessionIfIdle()
                if !self.foreground && !self.presenceBackgroundAllowed { self.presenceTask?.cancel(); Task { await self.stopPresence(reason:"Queue ended without separate background spoofing permission.") } }
            }
            UIApplication.shared.isIdleTimerDisabled = true
            if self.continueQueueInBackground && !self.extendedBackgroundAllowed && self.queue.contains(where:{ $0.status == "Waiting" }) {
                do {
                    if self.queue.contains(where:{ $0.status == "Waiting" && $0.achievement.eventBased }) { try await self.api.checkCollector(.windows) }
                    try Task.checkCancellation()
                    guard self.foreground else { return }
                    self.requestBackgroundSession(units:self.queue.filter { $0.status == "Waiting" }.count)
                } catch {
                    if Task.isCancelled || error is CancellationError { return }
                    self.rememberTransport(error)
                    if let first = self.queue.firstIndex(where:{ $0.status == "Waiting" }) { self.queue[first].status = "Failed: \(error.localizedDescription)"; self.saveQueue() }
                    self.status = "Connection check failed before an unlock request was created."
                    if self.notifyUnlockFailure { await self.notify("Auto Unlock stopped",body:self.status) }; return
                }
            }
            queueLoop: while true {
                let index: Int; let verificationOnly: Bool
                switch QueuePolicy.next(self.queue,stopOnFailure:self.stopOnFailure) {
                case .send(let i): index=i; verificationOnly=false
                case .verify(let i): index=i; verificationOnly=true
                default: break queueLoop
                }
                if Task.isCancelled || (!self.foreground && !self.queueBackgroundAllowed) || version != self.generation { break }
                let item = self.queue[index]; self.nextQueueItemID = item.id; var submitted = verificationOnly
                let wait = max(0,min(item.remainingDelay ?? item.delay,31_536_000))
                self.nextAction = Date().addingTimeInterval(wait); self.startSessionStatusUpdates(); self.updateSessionCard()
                do {
                    if verificationOnly {
                        self.nextAction = nil
                        if !(try await self.verifyQueueItem(index,owner:account.xuid,version:version)) { break }
                        self.continuedQueue.advance(); continue
                    }
                    // Re-read current account progress and event metadata before each action.
                    let current = try await self.readWithAccount { try await self.api.achievements(item.game,account:$0) }
                    guard var row = current.first(where: { $0.id == item.achievement.id }), row.name == item.achievement.name else { throw LabsError.message("Achievement metadata changed; rebuild this queue item.") }
                    row.eventBased = current.contains(where: \.eventBased)
                    if row.unlocked { self.queue[index].status = "Already unlocked"; self.saveQueue(); self.continuedQueue.advance(); continue }
                    while let next = self.nextAction, next > Date() {
                        self.queue[index].remainingDelay = max(0,next.timeIntervalSinceNow)
                        guard self.saveQueue() else { throw LabsError.message("Could not checkpoint queue delay.") }
                        try await Task.sleep(nanoseconds:UInt64(min(10,max(0,next.timeIntervalSinceNow))*1_000_000_000))
                    }
                    self.queue[index].remainingDelay = nil
                    try Task.checkCancellation()
                    self.queue[index].status = "Submitting"; self.nextAction = nil; self.updateSessionCard()
                    guard self.saveQueue() else { throw LabsError.message("Queue could not be saved; action was not sent.") }
                    _ = try await self.authorizedAccount(); try Task.checkCancellation()
                    if row.eventBased, self.foreground { _ = try? await self.refreshMobileEventToken() }
                    guard let active = self.account else { throw LabsError.message("Connect your Xbox account first.") }
                    let fresh = try await self.api.achievements(item.game,account:active)
                    if fresh.contains(where:{ $0.id == row.id && $0.unlocked }) { self.queue[index].status = "Already unlocked"; self.saveQueue(); continue }
                    submitted = true; try await self.send(row, game: item.game, account: active, allowBackground:true)
                    self.queue[index].status = "Accepted — awaiting Xbox verification"; self.saveQueue()
                    if !(try await self.verifyQueueItem(index,owner:account.xuid,version:version)) { break }
                    self.continuedQueue.advance()
                } catch is CancellationError {
                    if self.queue[index].status == "Submitting" { self.queue[index].status = "Interrupted — refresh before retrying"; if self.notifyUnlockFailure { await self.notify("Auto Unlock needs attention",body:item.achievement.name + ": request interrupted; refresh before retrying.") } }; self.saveQueue(); break
                } catch {
                    if Task.isCancelled {
                        if self.queue[index].status == "Submitting" { self.queue[index].status = "Interrupted — refresh before retrying"; if self.notifyUnlockFailure { await self.notify("Auto Unlock needs attention",body:item.achievement.name + ": request interrupted; refresh before retrying.") } }
                        self.saveQueue(); break
                    }
                    guard version == self.generation, self.account?.xuid == account.xuid else { break }
                    await self.failQueue(index,error:error,mayHaveSent:submitted)
                    if QueuePolicy.pendingVerification(self.queue[index].status) || (self.stopOnFailure && QueuePolicy.needsReview(self.queue[index].status)) { break }
                }
            }
            if !Task.isCancelled && !self.queue.contains(where: { !QueuePolicy.terminal($0.status) }) {
                self.status = "Queue finished."
                if self.notifyCompletion { await self.notify("Auto unlock finished", body: "Confirmed and explicitly skipped entries processed.") }
            }
        }
    }
    private func verifyQueueItem(_ index: Int, owner: String, version: UUID) async throws -> Bool {
        let item=queue[index]
        queue[index].status="Verifying — accepted request"; nextAction=nil
        guard saveQueue() else { throw LabsError.message("Could not checkpoint accepted request.") }
        updateSessionCard()
        let result = try await QueueVerification.verify(read: {
            try Task.checkCancellation()
            guard self.generation == version, self.account?.xuid == owner, self.queue.indices.contains(index), self.queue[index].id == item.id,
                  self.foreground || self.queueBackgroundAllowed else { throw CancellationError() }
            let rows = try await self.readWithAccount { try await self.api.achievements(item.game,account:$0) }
            guard self.generation == version, self.account?.xuid == owner else { throw CancellationError() }
            let matches=rows.filter { $0.id == item.achievement.id }
            guard matches.count == 1 else { return nil }
            let row=matches[0]
            return UnlockVerificationSnapshot(achieved:row.unlocked,progress:row.verificationProgress ?? "Xbox progress unavailable")
        })
        queue[index].status=result.achieved ? "Confirmed unlocked" : "Unconfirmed — "+result.progress
        guard saveQueue() else { throw LabsError.message("Could not save Xbox verification.") }
        updateSessionCard()
        if !result.achieved { status="Accepted, Xbox confirmation pending: "+item.achievement.name }
        return true
    }
    func checkQueueProgress() async { guard account != nil else { return }; status = "Checking queue progress..."; for game in Dictionary(grouping: queue, by: { $0.game.id }).values.compactMap({ $0.first?.game }) { if let loaded = try? await readWithAccount({ try await api.achievements(game,account:$0) }) { for row in loaded where row.unlocked { if let i = queue.firstIndex(where: { $0.id == game.id + "/" + row.id }) { queue[i].status = "Confirmed unlocked" } } } }; _ = saveQueue(); status = "Queue progress checked." }
    func clearQueue() { guard !running else { return }; queue.removeAll(); _ = saveQueue(); status = "Queue cleared." }
    func pauseQueue() { if running { backgroundHadFailure = true; if let next = nextAction, let i = queue.firstIndex(where:{ $0.status == "Waiting" }) { queue[i].remainingDelay = max(0,next.timeIntervalSinceNow); _ = saveQueue() } }; queueTask?.cancel(); nextAction = nil; finishSessionIfIdle(); status = "Queue paused." }
    func removeCompleted() async {
        guard let account, !running, !busy else { return }; busy = true; defer { busy = false }
        do {
            var completed = Set<String>()
            for game in Dictionary(grouping: queue, by: { $0.game.id }).values.compactMap({ $0.first?.game }) {
                let loaded = try await readWithAccount { try await api.achievements(game,account:$0) }
                for row in loaded where row.unlocked { completed.insert(game.id + "/" + row.id) }
            }
            queue.removeAll { completed.contains($0.id) }; saveQueue(); status = "Removed completed items."
        } catch { self.error = error.localizedDescription }
    }
    func startPresence(_ title: String) {
        guard let account, presenceTask == nil, !presenceStopping, foreground, JSON.numeric(title) else { return }
        spoofStopReason = ""; spoofCleanupStatus = ""; lastHeartbeat = nil; presenceTitle = title; presenceRunning = true; spoofDiagnostics = ""; spoofStatus = "Sending heartbeat…"
        presenceTask = Task { [weak self] in
            guard let self else { return }
            defer { self.presenceStarted = nil; self.presenceRunning = false; self.presenceTask = nil; self.updateSessionCard(); self.presenceDeadline = nil; if !self.presenceStopping { self.extendedAudio.stop() }; self.finishSessionIfIdle(); if !self.foreground && self.running && !self.queueBackgroundAllowed { self.pauseQueue() }; UIApplication.shared.isIdleTimerDisabled = self.running }
            do {
                let active = try await self.authorizedAccount(); try Task.checkCancellation(); try await self.api.presence(title, account: active); self.presenceStarted = Date(); self.presenceCleanupNeeded = true
                if self.continueSpoofInBackground {
                    let minutes = max(5,min(120,self.spoofBackgroundMinutes)); self.presenceDeadline = Date().addingTimeInterval(minutes*60)
                    if self.useExtendedAudio {
                        try self.extendedAudio.start { [weak self] reason in
                            guard let self else { return }; self.spoofStopReason = reason
                            Task { await self.stopPresence(reason:reason, notifyStop:true); if self.stopOnPresenceFailure { self.pauseQueue() } }
                        }
                        if self.continuedQueue.hasRequest { self.continuedQueue.finish(success:true) }; self.startSessionStatusUpdates(); self.updateSessionCard()
                    } else {
                        self.requestBackgroundSession(units:max(1,Int(ceil(minutes/4))))
                        self.continuedQueue.advance()
                    }
                }
                self.lastHeartbeat = Date(); self.startSessionStatusUpdates(); self.updateSessionCard(); self.spoofStatus = "Heartbeat accepted. Xbox-recorded playtime can update later."; UIApplication.shared.isIdleTimerDisabled = true
                while !Task.isCancelled { try await Task.sleep(nanoseconds: 240_000_000_000); try Task.checkCancellation(); guard self.foreground || self.presenceBackgroundAllowed else { throw CancellationError() }; let active = try await self.authorizedAccount(); try Task.checkCancellation(); try await self.renewHeartbeat(title,account:active); self.lastHeartbeat = Date(); self.spoofStatus = "Heartbeat accepted at " + Date().formatted(date:.omitted,time:.standard); if self.continueSpoofInBackground { self.continuedQueue.advance() }; self.updateSessionCard() }
            } catch is CancellationError { }
            catch {
                if Task.isCancelled { return }
                self.rememberTransport(error); self.backgroundHadFailure = true; self.spoofStopReason = "Heartbeat failed. Details are in Settings, then Diagnostics."; self.spoofStatus = self.spoofStopReason
                if let failure = error as? XboxHTTPFailure {
                    self.spoofDiagnostics = "Title spoofing · " + Date().formatted(date:.numeric,time:.standard) + "\nTitle ID: " + title + "\nSign-in profile: " + (self.account?.loginProfile ?? "Manual / previous beta") + "\nPresence request: " + "Account authorization" + "\n" + failure.diagnostic
                    if failure.status == 403 {
                        do {
                            let current = self.account ?? account
                            let profile = try await self.api.connect(current.authorization)
                            self.spoofDiagnostics += profile.xuid == current.xuid ? "\nIndependent profile check: accepted for the same account.\nThe refusal is specific to heartbeat access; no heartbeat retry was sent." : "\nIndependent profile check: identity mismatch."
                        } catch let probe as XboxHTTPFailure { self.spoofDiagnostics += "\nIndependent profile check: HTTP \(probe.status)." }
                        catch { self.spoofDiagnostics += "\nIndependent profile check: unavailable." }
                    }
                }
                self.error = "Title spoofing stopped. Details are in Settings, then Diagnostics."
                if self.stopOnPresenceFailure { self.pauseQueue() }
                if self.notifyPresenceFailure { await self.notify("Title spoofing stopped", body: "Open Gamerscore Labs to review the heartbeat error.") }
            }
        }
    }
    private func renewHeartbeat(_ title: String, account: Account) async throws {
        for attempt in 0..<3 {
            do { try Task.checkCancellation(); try await api.presence(title,account:account); return }
            catch {
                if Task.isCancelled || !uncertain(error) || attempt == 2 { throw error }
                spoofStatus = "Heartbeat connection interrupted; reconnecting…"; updateSessionCard()
                try await Task.sleep(nanoseconds:UInt64(attempt+1)*2_000_000_000)
            }
        }
    }
    func terminating() { queueTask?.cancel(); presenceTask?.cancel(); liveStatus.end(); extendedAudio.stop() }
    func stopPresence(reason: String = "Stopped by user.", notifyStop: Bool = false) async {
        guard !presenceStopping, presenceTask != nil || presenceStarted != nil || presenceCleanupNeeded else { return }
        presenceStopping = true; presenceCleanupNeeded = false
        defer { presenceStopping = false; extendedAudio.stop(); finishSessionIfIdle(); if !foreground && running && !queueBackgroundAllowed { pauseQueue() } }
        if spoofStopReason.isEmpty { spoofStopReason = reason }
        presenceTask?.cancel()
        if notifyStop && notifyPresenceFailure { await notify("Title spoofing stopped", body:spoofStopReason) }
        if let presenceTask { await presenceTask.value }
        spoofStatus = spoofStopReason
        if let account {
            do { try await api.presence(nil, account: account); spoofCleanupStatus = "Xbox stop request accepted." }
            catch { spoofCleanupStatus = "Xbox stop request failed (\((error as NSError).domain) \((error as NSError).code)). The last heartbeat may take time to expire." }
        }
        extendedAudio.stop()
        spoofDiagnostics = "Stopped: " + spoofStopReason + "\nBackground status: " + continuedQueue.status + "\nAudio mode: " + (useExtendedAudio ? "Extended" : "System task") + " · " + extendedAudio.status + "\n" + spoofCleanupStatus

    }
    func updateBackgroundPreference() {
        guard !running, !presenceRunning else { return }
        do { if let account { try saveAccount(account) }; _ = saveQueue() }
        catch { continueQueueInBackground = false; continueSpoofInBackground = false; self.error = "Could not update protected storage for background access." }
    }
    func requestBackgroundSession(units: Int) {
        guard foreground else { return }
        if !continuedQueue.hasRequest { backgroundHadFailure = false }
        continuedQueue.start(total:units) { [weak self] in
            guard let self else { return }
            if self.extendedBackgroundAllowed { self.updateSessionCard(); return }
            self.pauseQueue(); self.presenceTask?.cancel()
            Task { await self.stopPresence(reason:"iOS ended background permission.", notifyStop:true) }
            self.status = "iOS ended background time. Review before resuming."
            self.spoofStopReason = "iOS ended background permission."
        }
        updateSessionCard(); startSessionStatusUpdates()
    }
    func startSessionStatusUpdates() {
        if sessionStatusTask == nil {
            let token = UUID(); sessionStatusGeneration = token
            sessionStatusTask = Task { [weak self] in
                guard let self else { return }; defer { if self.sessionStatusGeneration == token { self.sessionStatusTask = nil } }
                while (self.running || self.presenceRunning) && !Task.isCancelled {
                    do { try await Task.sleep(nanoseconds:15_000_000_000); try Task.checkCancellation() } catch { return }
                    if let end = self.presenceDeadline, end <= Date(), (self.extendedAudio.active || !(self.continueSpoofWithQueue && self.queueBackgroundAllowed)) { Task { await self.stopPresence(reason:"Configured spoof session limit reached.", notifyStop:true) }; return }
                    if self.extendedAudio.active && !self.extendedAudio.playing { Task { await self.stopPresence(reason:"Extended audio playback stopped. Resume manually.", notifyStop:true) }; return }
                    // Live Activity updates are sent on transitions and heartbeats.
                }
            }
        }
    }
    func updateSessionCard() {
        let accepted = queue.filter { QueuePolicy.terminal($0.status) }.count
        let queueText = running ? "Queue \(accepted)/\(queue.count) processed" : (queue.isEmpty ? "No queue running" : "Queue ready")
        continuedQueue.update(title:"Gamerscore Labs",subtitle:queueText)
        let current = nextQueueItem
        let expiry = SessionTiming.spoofExpiry(lastHeartbeat:lastHeartbeat,started:presenceStarted)
        let stale = SessionTiming.staleDate(now:Date(),spoofExpiry:presenceRunning ? expiry : nil,nextAction:nextAction,queueRunning:running)
        liveStatus.update(.init(spoofStarted:presenceStarted,queueHandled:queue.filter { QueuePolicy.terminal($0.status) }.count,queueTotal:queue.count,queueRunning:running,nextAction:nextAction,spoofGame:gameForTitle(presenceTitle)?.name ?? presenceTitle,queueGame:current?.game.name ?? "",nextAchievement:current?.achievement.name ?? "",updatedAt:Date(),validUntil:stale,spoofExpires:expiry,queueItemID:current?.id),enabled:presenceRunning || running)
    }
    func finishSessionIfIdle() {
        let queueWanted = running && queueTask?.isCancelled != true && continueQueueInBackground
        let spoofWanted = presenceRunning && presenceTask?.isCancelled != true && ((continueSpoofInBackground && (presenceDeadline ?? .distantPast) > Date()) || (continueSpoofWithQueue && queueWanted))
        if queueWanted || spoofWanted || (foreground && (running || presenceRunning)) { updateSessionCard(); return }
        continuedQueue.finish(success:!backgroundHadFailure); liveStatus.end()
        sessionStatusGeneration = UUID(); sessionStatusTask?.cancel(); sessionStatusTask = nil
    }
    func rememberTransport(_ error: Error) {
        if let failure = error as? XboxTransportFailure { transportDiagnostics = failure.localizedDescription }
        else if let failure = error as? XboxHTTPFailure { transportDiagnostics = failure.diagnostic }
    }
    func checkSecureConnections() async {
        guard !checkingConnections, !running, !presenceRunning else { return }
        checkingConnections = true; defer { checkingConnections = false }
        let urls = [CollectorRoute.mobile.url,CollectorRoute.windows.url,URL(string:"https://achievements.xboxlive.com/")!,URL(string:"https://presence-heartbeat.xboxlive.com/")!]
        var lines = ["Unauthenticated TLS checks · " + Date().formatted()]
        for url in urls { lines.append(await api.probe(url)) }
        transportDiagnostics = lines.joined(separator:"\n")
    }
    func background() {
        foreground = false
        if running && !queueBackgroundAllowed { pauseQueue() }
        if !presenceBackgroundAllowed { spoofStopReason = continueSpoofInBackground ? "iOS did not grant or no longer permits background spoofing." : "Background spoofing is off. Enable it in Settings → App."; presenceTask?.cancel(); Task { await stopPresence(reason:spoofStopReason, notifyStop:true) } }
        if queueBackgroundAllowed || presenceBackgroundAllowed { status = "Session continuing while iOS permits background time." }
        else { finishSessionIfIdle(); status = "Paused in background. Review and resume when you return." }
    }
    #if DEBUG
    func audioSelfTest() async {
        guard account == nil else { return }
        var result: [String:Any] = [:]
        do {
            try extendedAudio.start(interrupted:{ _ in })
            try await Task.sleep(nanoseconds:1_000_000_000)
            result["playing"] = extendedAudio.playing && extendedAudio.active
            extendedAudio.stop(); result["stopped"] = !extendedAudio.active && !extendedAudio.playing
        } catch { result["playing"] = false; result["error"] = (error as NSError).domain + " " + String((error as NSError).code) }
        result["audioManifest"] = (Bundle.main.object(forInfoDictionaryKey:"UIBackgroundModes") as? [String])?.contains("audio") == true
        result["liveManifest"] = Bundle.main.object(forInfoDictionaryKey:"NSSupportsLiveActivities") as? Bool == true
        if let url = FileManager.default.urls(for:.documentDirectory,in:.userDomainMask).first?.appendingPathComponent("Audio-self-test.json") { try? JSONSerialization.data(withJSONObject:result).write(to:url,options:.atomic) }
    }
    func collectorSelfTest() async {
        guard account == nil else { return }
        let result = await XboxService().probe(CollectorRoute.windows.url)
        let ats = (Bundle.main.object(forInfoDictionaryKey:"NSAppTransportSecurity") as? [String:Any]) ?? [:]
        let exceptions = ats["NSExceptionDomains"] as? [String:Any] ?? [:]
        let scoped = exceptions.keys.sorted() == ["v20.events.data.microsoft.com"] && ats["NSAllowsArbitraryLoads"] == nil
        let document = ["result":result,"passed":result.contains("TLS accepted"),"scopedATS":scoped] as [String:Any]
        if let url = FileManager.default.urls(for:.documentDirectory,in:.userDomainMask).first?.appendingPathComponent("Collector-self-test.json") { try? JSONSerialization.data(withJSONObject:document).write(to:url,options:.atomic) }
    }
    func backgroundSelfTest() async {
        // Only reachable in offline preview, which blocks every Xbox request.
        guard ProcessInfo.processInfo.arguments.contains("--ui-preview=queue") else { return }
        do { try await Task.sleep(nanoseconds:1_000_000_000) } catch { return }
        continuedQueue.start(total:2,expired:{})
        do { try await Task.sleep(nanoseconds:9_000_000_000) } catch { return }
        let granted = continuedQueue.active
        if granted {
            // Two completed synthetic local jobs, never a heartbeat or unlock.
            _ = Data("offline-one".utf8).base64EncodedString(); continuedQueue.advance()
            _ = Data("offline-two".utf8).base64EncodedString(); continuedQueue.advance()
        }
        continuedQueue.finish(success:granted)
        let identifiers = Bundle.main.object(forInfoDictionaryKey:"BGTaskSchedulerPermittedIdentifiers") as? [String] ?? []
        let modes = Bundle.main.object(forInfoDictionaryKey:"UIBackgroundModes") as? [String] ?? []
        let result: [String:Any] = ["available":continuedQueue.available,"granted":granted,"finishedInactive":!continuedQueue.active,"manifestValid":identifiers.contains("org.gamerscorelabs.app.beta.queue.*") && modes.contains("processing")]
        if let url = FileManager.default.urls(for:.documentDirectory,in:.userDomainMask).first?.appendingPathComponent("Background-self-test.json") {
            try? JSONSerialization.data(withJSONObject:result).write(to:url,options:.atomic)
        }
    }
    #endif
    func active() { foreground = true; updateSessionCard(); Task { await maintainOnOpen() } }
    func requestNotifications() async { do { _ = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert,.sound]) } catch { self.error = error.localizedDescription } }
    private func notify(_ title: String, body: String) async {
        let content = UNMutableNotificationContent(); content.title = title; content.body = body; content.sound = .default
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }
    func gameForTitle(_ id: String) -> Game? {
        if var game = games.first(where: { $0.id == id }) {
            if game.image.isEmpty { game.image = titleDetails[id]?.image ?? "" }
            return game
        }
        return titleDetails[id]
    }
    func hasMythic(_ game: Game) -> Bool { catalogue?.isHub(game) != true && (baseCompleted.contains(game.id) || game.complete) }
    var mythicCount: Int { games.filter(hasMythic).count }
    var libraryAchievements: Int {
        // The headline total counts what the achievements service has
        // verified, not just title history: titles unlocked without being
        // played may have no history entry at all, and history counts lag
        // the service for the ones that do.
        let inLibrary = games.reduce(0) { $0 + max($1.unlocked, verifiedUnlocked[$1.id] ?? 0) }
        let outside = verifiedUnlocked.filter { entry in !games.contains { $0.id == entry.key } }.values.reduce(0, +)
        return inLibrary + outside
    }
    func lookupTitle(_ id: String) async {
        guard let account, JSON.numeric(id) else { return }; let version = generation
        if let game = gameForTitle(id), !game.image.isEmpty { titleDetails[id] = game; return }
        do { let game = try await readWithAccount { try await api.game(id,account:$0) }; guard !Task.isCancelled, version == generation else { return }; titleDetails[id] = withTotal(game) }
        catch { /* Keep typed IDs usable when title lookup is unavailable. */ }
    }
    /// Search ranking: ready event data first, then titles with known
    /// achievement lists, then other modern titles, legacy last.
    func searchRank(_ game: Game) -> Int {
        if catalogue?.hasEventData(game.id) == true { return 0 }
        if catalogue?.hasKnownAchievements(game.id) == true { return 1 }
        return game.legacy ? 3 : 2
    }
    func searchBadge(_ game: Game) -> String? {
        if catalogue?.index[game.id]?.underConstruction == true { return "Under Construction" }
        switch searchRank(game) {
        case 0: return "Event data ready"
        case 1: return "Achievements known"
        case 3: return "Read-only on mobile"
        default: return nil
        }
    }
    /// Copy-paste support report. Contains no tokens or credentials.
    func diagnosticsReport() -> String {
        let version = Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "Unknown"
        let build = Bundle.main.object(forInfoDictionaryKey:"CFBundleVersion") as? String ?? "Unknown"
        var lines = ["Gamerscore Labs diagnostics",
                     "App: \(version) (\(build)) · \(Bundle.main.bundleIdentifier ?? "Unknown")",
                     "iOS: \(UIDevice.current.systemVersion)"]
        if let account {
            lines.append("Account: \(account.gamertag)")
            lines.append("Sign-in profile: \(account.loginProfile ?? "Manual / previous beta")")
            lines.append(Tokens.claimsLine(authorization: account.authorization, profile: account.loginProfile ?? "Manual / previous beta"))
            if let authDiag = UserDefaults.standard.string(forKey: "gslAuthDiagnostic") { lines.append(authDiag) }
            if account.eventToken.isEmpty { lines.append("Event token: none") }
            else if let expiry = EventTokenLifetime.expiry(account) {
                lines.append("Event token: expires \(expiry.formatted(date:.abbreviated,time:.shortened))")
            } else { lines.append("Event token: present, expiry unknown") }
            if let debug = account.gamerpicDebug, !debug.isEmpty { lines.append("Gamerpic: \(debug)") }
        } else { lines.append("Account: signed out") }
        lines.append("")
        lines.append("Catalog: \(eventSyncStatus)")
        if !playtimeDiagnostics.isEmpty { lines.append("Playtime: " + playtimeDiagnostics) }
        if !titleUnlockDiagnostics.isEmpty { lines.append("Title unlock: " + titleUnlockDiagnostics) }
        if !sessionStatus.isEmpty { lines.append("Session: \(sessionStatus)") }
        if !eventTokenProbeStatus.isEmpty { lines.append("Event token status: \(eventTokenProbeStatus)") }
        lines.append("")
        lines.append("Spoofing: \(spoofStatus)")
        if !spoofDiagnostics.isEmpty { lines.append(spoofDiagnostics) }
        if !spoofCleanupStatus.isEmpty { lines.append("Spoof cleanup: \(spoofCleanupStatus)") }
        if !gamerpicStatus.isEmpty { lines.append("Gamerpic status: \(gamerpicStatus)") }
        if !transportDiagnostics.isEmpty { lines.append(""); lines.append("Connections:\n\(transportDiagnostics)") }
        return lines.joined(separator:"\n")
    }
    func resolveFoundGame(_ candidate: Game) async throws -> Game {
        guard account != nil else { throw LabsError.message("Sign in to Xbox to open achievements.") }
        let version = generation
        var game = gameForTitle(candidate.id) ?? candidate
        do { game = try await readWithAccount { try await api.game(candidate.id,account:$0) } }
        catch { try Task.checkCancellation() /* Public metadata remains usable when TitleHub has no history row. */ }
        guard version == generation else { throw LabsError.message("Account changed. Open the game again.") }
        if game.name.isEmpty { game.name = candidate.name }
        if game.platforms.isEmpty { game.platforms = candidate.platforms }
        if candidate.legacy { game.platforms = candidate.platforms }
        game = withTotal(game); titleDetails[game.id] = game
        return game
    }
    func readPlaytime(_ title: String, force: Bool = false) async {
        guard account != nil, JSON.numeric(title) else { return }
        if !force, playedHours[title] != nil { return }
        let version = generation
        do {
            let minutes = try await readWithAccount { try await api.playedMinutes(title,account:$0) }
            guard version == generation, !Task.isCancelled else { return }
            if let minutes { playedHours[title] = minutes / 60; playtimeDiagnostics = "MinutesPlayed \(Int(minutes.rounded())) for Title \(title)." }
            else { playtimeDiagnostics = "Xbox returned no MinutesPlayed for Title \(title); Time played not confirmed." }
        } catch is CancellationError { return
        } catch {
            guard version == generation, !Task.isCancelled else { return }
            playtimeDiagnostics = "MinutesPlayed fetch failed for Title \(title). " + error.localizedDescription
        }
    }
    func buildTimingQueue() async {
        guard let account, !busy, !running, JSON.numeric(queueTitle) else { return }
        busy = true; defer { busy = false }; let version = generation; let title = queueTitle
        status = "Reading reference profile and achievement times…"
        do {
            let game: Game
            if let known = gameForTitle(title) { game = known } else { game = try await readWithAccount { try await api.game(title,account:$0) } }
            let reference = try await readWithAccount { try await api.profile(gamertag:referenceGamertag,account:$0) }
            let dated = try await readWithAccount { try await api.achievements(game,account:$0,xuid:reference.xuid) }
            var own = try await readWithAccount { try await api.achievements(game,account:$0) }
            if own.contains(where: \.eventBased) { for i in own.indices { own[i].eventBased = true } }
            let plan = try TimingPlan.build(game:game,own:own,reference:dated,gamertag:reference.gamertag) { unavailable($0,game:game) == nil }
            guard version == generation else { return }
            guard !plan.items.isEmpty else { throw LabsError.message("No matching locked achievements found.") }
            offerQueue(plan.items,replaceTitle:true); titleDetails[title] = game
            referenceInfo = "\(reference.gamertag) · \(plan.items.count) queued · \(plan.skipped) skipped"
            rememberCompletion(own,game:game); saveQueue(); status = "Timing queue loaded."
        } catch { self.error = error.localizedDescription; status = "Timing import failed; review the existing queue." }
    }
    func maintainOnOpen(forceLibrary: Bool = false) async {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains(where: { $0.hasPrefix("--ui-preview=") || $0 == "--storage-self-test" || $0 == "--web-callback-self-test" }) { return }
        #endif
        guard foreground, !running, !presenceRunning else { return }
        if lifecycleRunning {
            if !busy, let account, eventTokenNeedsRefresh(account) { _ = try? await refreshMobileEventToken() }
            if forceLibrary, autoRefreshLibrary, account != nil, !busy { await refreshGames() }
            return
        }
        lifecycleRunning = true; defer { lifecycleRunning = false }
        if !busy, let account, eventTokenNeedsRefresh(account) { _ = try? await refreshMobileEventToken() }
        if autoRefreshLibrary, account != nil, !busy, forceLibrary || Date().timeIntervalSince(lastLibraryRefresh) > 60 { await refreshGames() }
        // With no catalog yet there is no event data at all, so retry every minute regardless of the auto-sync setting.
        let catalogMissing = catalogue?.isEmpty == true
        if (catalogMissing && Date().timeIntervalSince(lastEventsAttempt) > 60) || (!catalogMissing && autoSyncEvents && Date().timeIntervalSince(lastEventsCheck) > 3600) { await syncEvents() }
    }
    func syncEvents() async {
        guard !eventsSyncing, !running else { return }; eventsSyncing = true; defer { eventsSyncing = false }
        eventSyncStatus = "Downloading the signed event catalog…"; lastEventsAttempt = Date()
        do {
            guard let catalogue else { throw LabsError.message("Event catalogue is unavailable.") }
            let sync = PublicSync()
            let data = try await sync.catalog(CatalogFeed.index,limit:CatalogFeed.indexLimit)
            let signature = try await sync.catalog(CatalogFeed.signature,limit:CatalogFeed.signatureLimit)
            let ready = try catalogue.install(data,signature:signature)
            lastEventsCheck = Date(); eventSyncStatus = "Event catalog revision \(catalogue.revision) · \(ready) games with mobile event data · checked " + Date().formatted(date:.abbreviated,time:.shortened)
        } catch { eventSyncStatus = error.localizedDescription + " Existing event data retained." }
    }
    /// Downloads (once) and verifies the signed event recipes for a game before its achievements are shown or sent.
    func prepareEvents(_ game: Game) async {
        guard !game.legacy, let catalogue else { return }
        let sync = PublicSync()
        do { try await catalogue.prepare(game.id) { url, limit in try await sync.catalog(url,limit:limit) } }
        catch { eventSyncStatus = "Could not download event data for \(game.name): " + error.localizedDescription }
    }
    private func clearStats() {
        statsLoadToken = UUID(); statsRows = []; statsTitleID = ""; statsBundle = nil
        statsLoading = false; statsWriting = false; statsStatus = ""
    }
    private var statSubmissionsURL: URL { directory.appendingPathComponent("stats-submissions.json") }
    private func loadStatSubmissions() {
        guard let data = try? Data(contentsOf:statSubmissionsURL),
              let saved = try? JSONDecoder().decode(StatSubmissionStore.self,from:data) else { return }
        statSubmissions = saved
    }
    private func saveStatSubmissions() {
        try? FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        try? JSONEncoder().encode(statSubmissions).write(to:statSubmissionsURL,options:[.atomic,.completeFileProtection])
    }
    /// A submitted write recorded for Diagnostics must also surface as a
    /// pending row value, even if the pending entry was lost or the write
    /// predates pending storage. Seed it from the last-write record.
    private func seedPendingFromLastWrite() {
        guard let write = statSubmissions.lastWrite, write.status.hasPrefix("submitted") else { return }
        let key = pendingStatKey(xuid:write.xuid,titleId:write.titleId,name:write.name)
        if statSubmissions.pending[key] == nil {
            statSubmissions.pending[key] = PendingStatSubmission(value:write.value,submittedAt:write.at)
            saveStatSubmissions()
        }
    }
    private func pendingStatKey(xuid: String, titleId: String, name: String) -> String {
        xuid + "|" + titleId + "|" + name.lowercased()
    }
    /// Merges locally submitted values into freshly read rows. A submitted
    /// value Xbox now reports is confirmed and cleared; anything else
    /// stays pending beside the current Xbox value.
    private func applyPendingStatSubmissions(to rows: inout [StatEditorRow], xuid: String) {
        var changed = false
        for index in rows.indices {
            let key = pendingStatKey(xuid:xuid,titleId:rows[index].titleId,name:rows[index].definition.name)
            guard let pending = statSubmissions.pending[key] else {
                rows[index].submittedValue = nil; rows[index].submittedAt = nil; continue
            }
            if let current = rows[index].currentValue,
               StatEditorRow.submitted(pending.value,type:rows[index].definition.type,matches:current) {
                statSubmissions.pending[key] = nil; changed = true
                rows[index].submittedValue = nil; rows[index].submittedAt = nil
                if var write = statSubmissions.lastWrite, write.xuid == xuid, write.titleId == rows[index].titleId,
                   write.name.caseInsensitiveCompare(rows[index].definition.name) == .orderedSame, write.status.hasPrefix("submitted") {
                    write.status = "verified"; statSubmissions.lastWrite = write
                }
            } else {
                rows[index].submittedValue = pending.value; rows[index].submittedAt = pending.submittedAt
            }
        }
        if changed { saveStatSubmissions() }
    }
    private func recordStatWrite(_ row: StatEditorRow, value: StatTypedValue, status: String, xuid: String) {
        let text = value.display
        statSubmissions.lastWrite = StatWriteRecord(xuid:xuid,titleId:row.titleId,name:row.definition.name,
            displayName:row.definition.displayName,value:text.count > 80 ? String(text.prefix(80)) + "…" : text,
            status:status,at:Date())
        saveStatSubmissions()
    }
    /// Persists an accepted write as submitted/pending until a refresh
    /// reads the same value back from Xbox.
    private func rememberSubmittedStat(_ row: StatEditorRow, value: StatTypedValue, xuid: String) {
        let now = Date()
        statSubmissions.pending[pendingStatKey(xuid:xuid,titleId:row.titleId,name:row.definition.name)] =
            PendingStatSubmission(value:value.display,submittedAt:now)
        recordStatWrite(row,value:value,status:row.mode == .event ? "submitted with metadata schema, not confirmed by Xbox yet" : "submitted, not confirmed by Xbox yet",xuid:xuid)
        if let index = statsRows.firstIndex(where: { $0.id == row.id }) {
            statsRows[index].submittedValue = value.display; statsRows[index].submittedAt = now
        }
    }
    private func clearSubmittedStat(_ row: StatEditorRow, value: StatTypedValue, xuid: String) {
        statSubmissions.pending[pendingStatKey(xuid:xuid,titleId:row.titleId,name:row.definition.name)] = nil
        recordStatWrite(row,value:value,status:"verified",xuid:xuid)
        if let index = statsRows.firstIndex(where: { $0.id == row.id }) {
            statsRows[index].submittedValue = nil; statsRows[index].submittedAt = nil
        }
    }
    /// The verified v1 manifest: the disk cache is re-verified on use, a
    /// fresh copy is fetched at most hourly, and a failed fetch keeps the
    /// cached manifest. Throws only when no verified manifest exists.
    private func loadStatsManifest() async throws -> StatsManifest {
        let folder = directory.appendingPathComponent("CatalogStats", isDirectory: true)
        let file = folder.appendingPathComponent("manifest.json"), sig = folder.appendingPathComponent("manifest.json.sig")
        if statsManifest == nil, let data = try? Data(contentsOf: file), let signature = try? Data(contentsOf: sig) {
            statsManifest = try? StatsCatalog.manifest(data, signature: signature, minimumRevision: 0)
        }
        if statsManifest == nil || Date().timeIntervalSince(statsManifestChecked) > 3600 {
            statsManifestChecked = Date()
            do {
                let sync = PublicSync()
                let data = try await sync.catalog(StatsCatalog.manifestURL, limit: StatsCatalog.manifestLimit)
                let signature = try await sync.catalog(StatsCatalog.signatureURL, limit: CatalogFeed.signatureLimit)
                let verified = try StatsCatalog.manifest(data, signature: signature, minimumRevision: statsManifest?.revision ?? 0)
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try? signature.write(to: sig, options: .atomic)
                try? data.write(to: file, options: .atomic)
                statsManifest = verified
            } catch {
                if statsManifest == nil { throw error }
                statsDiagnostics = "Stats catalog refresh failed; cached manifest retained. " + error.localizedDescription
            }
        }
        guard let manifest = statsManifest else { throw LabsError.message("Stats catalog is unavailable.") }
        return manifest
    }
    private func loadStatsBundle(_ game: Game, entry: StatsManifestEntry) async throws -> StatsTitleBundle {
        // CatalogStats is separate from the v2 Catalog folder, whose
        // install() cleanup deletes files it does not list.
        let folder = directory.appendingPathComponent("CatalogStats", isDirectory: true)
        let file = folder.appendingPathComponent(String((entry.path ?? "").dropFirst("titles/".count)))
        if let data = try? Data(contentsOf: file), let bundle = try? StatsCatalog.bundle(game.id, entry: entry, data: data) { return bundle }
        try? FileManager.default.removeItem(at: file)
        let data = try await PublicSync().catalog(URL(string: StatsCatalog.base + (entry.path ?? ""))!, limit: StatsCatalog.bundleLimit)
        let bundle = try StatsCatalog.bundle(game.id, entry: entry, data: data)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
        return bundle
    }
    /// Current values from every read source the desktop editor uses,
    /// merged by priority: userstats list under the live SCID, userstats
    /// batch by title id and stat name, then TitleHub profile stats.
    /// The catalog SCID is a placeholder for some titles, so any single
    /// source can legitimately return nothing while another has values.
    /// Throws only when every source failed.
    private func discoverStatValues(bundle: StatsTitleBundle, titleId: String) async throws
        -> (values: [UserStatValue], serviceConfigId: String?) {
        let definitions = bundle.writeMode == .event ? bundle.eventStats : bundle.stats
        var names = definitions.map(\.name)
        names += definitions.compactMap(\.eventName)
        var hubValues: [UserStatValue] = []
        var liveScid: String?
        var failures: [Error] = []; var attempted = 0
        attempted += 1
        do {
            let hub = try await readWithAccount { try await api.titleHubStats(titleId: titleId, account: $0) }
            hubValues = hub.values; liveScid = hub.serviceConfigId
        } catch { failures.append(error) }
        let scid = liveScid ?? bundle.serviceConfigId
        var listValues: [UserStatValue] = []
        if let scid {
            attempted += 1
            do { listValues = try await readWithAccount { try await api.userStats(scid: scid, account: $0) } }
            catch { failures.append(error) }
            // A placeholder catalog SCID reads empty; if the live one was
            // not resolved above, the batch and TitleHub sources below
            // still cover current values.
            if listValues.isEmpty, let catalogScid = bundle.serviceConfigId,
               catalogScid.caseInsensitiveCompare(scid) != .orderedSame {
                listValues = (try? await readWithAccount { try await api.userStats(scid: catalogScid, account: $0) }) ?? []
            }
        }
        var batchValues: [UserStatValue] = []
        attempted += 1
        do { batchValues = try await readWithAccount { try await api.userStatsBatch(titleId: titleId, names: names, account: $0) } }
        catch { failures.append(error) }
        var merged: [UserStatValue] = []
        var seen = Set<String>()
        for value in listValues + batchValues + hubValues {
            if seen.insert(StatsCatalog.normalizedStatKey(value.name)).inserted { merged.append(value) }
        }
        if merged.isEmpty, failures.count >= attempted, let first = failures.first { throw first }
        return (merged, scid)
    }
    /// Loads editable stats for the Game Session title. Unsupported titles
    /// and catalog failures leave no rows, so the section stays hidden; the
    /// reason is kept for Settings, then Diagnostics.
    func loadStats(_ game: Game) async {
        guard let account, JSON.numeric(game.id), !statsWriting else { return }
        if statsTitleID == game.id, statsBundle != nil || !statsRows.isEmpty { seedPendingFromLastWrite(); applyPendingStatSubmissions(to:&statsRows,xuid:account.xuid); return }
        let token = UUID(); statsLoadToken = token; let version = generation
        statsLoading = true; statsStatus = ""
        defer { if statsLoadToken == token { statsLoading = false } }
        func current() -> Bool { statsLoadToken == token && version == generation && self.account?.xuid == account.xuid }
        do {
            let manifest = try await loadStatsManifest()
            guard current() else { return }
            guard let entry = manifest.entries[game.id] else {
                await loadTitleHubStats(titleId: game.id, name: game.name, account: account, token: token, version: version); return
            }
            let bundle = try await loadStatsBundle(game, entry: entry)
            guard current() else { return }
            guard let mode = bundle.writeMode else {
                await loadTitleHubStats(titleId: game.id, name: game.name, account: account, token: token, version: version); return
            }
            var discovered: [UserStatValue] = []
            var resolvedScid = bundle.serviceConfigId
            var discoveryError: Error?
            do {
                let found = try await discoverStatValues(bundle: bundle, titleId: game.id)
                discovered = found.values; resolvedScid = found.serviceConfigId ?? resolvedScid
            } catch is CancellationError { return
            } catch { discoveryError = error }
            guard current() else { return }
            var rows: [StatEditorRow]
            if mode == .event {
                rows = bundle.eventStats.map { StatEditorRow(titleId: game.id, definition: $0, currentValue: StatsCatalog.currentValue(for: $0, in: discovered), mode: .event, serviceConfigId: resolvedScid) }
                let known = Set(rows.map { StatsCatalog.normalizedStatKey($0.definition.name) })
                for stat in discovered where !known.contains(StatsCatalog.normalizedStatKey(stat.name)) {
                    let definition = StatDefinition(name: stat.name, displayName: stat.name, type: StatValueType(raw: stat.type) == .unknown ? StatValueType.inferred(fromCurrent: stat.value) : StatValueType(raw: stat.type))
                    rows.append(StatEditorRow(titleId: game.id, definition: definition, currentValue: stat.value, mode: .event, serviceConfigId: resolvedScid))
                }
            } else {
                rows = bundle.stats.map { StatEditorRow(titleId: game.id, definition: $0, currentValue: StatsCatalog.currentValue(for: $0, in: discovered), mode: .title, serviceConfigId: resolvedScid) }
                let known = Set(rows.map { StatsCatalog.normalizedStatKey($0.definition.name) })
                for stat in discovered where !known.contains(StatsCatalog.normalizedStatKey(stat.name)) {
                    let definition = StatDefinition(name: stat.name, displayName: stat.name, type: StatValueType(raw: stat.type) == .unknown ? StatValueType.inferred(fromCurrent: stat.value) : StatValueType(raw: stat.type))
                    rows.append(StatEditorRow(titleId: game.id, definition: definition, currentValue: stat.value, mode: .title, serviceConfigId: resolvedScid))
                }
                rows.sort { $0.definition.displayName.localizedStandardCompare($1.definition.displayName) == .orderedAscending }
            }
            guard !rows.isEmpty else {
                statsRows = []; statsBundle = nil; statsTitleID = game.id
                if let discoveryError { statsDiagnostics = "Stats discovery failed for \(game.name). " + discoveryError.localizedDescription }
                return
            }
            applyPendingStatSubmissions(to:&rows,xuid:account.xuid)
            statsBundle = bundle; statsServiceConfigId = resolvedScid; statsRows = rows; statsTitleID = game.id
            let matched = rows.filter { $0.currentValue != nil }.count
            statsDiagnostics = "Stats refresh: returned \(discovered.count) values, matched \(matched) of \(rows.count) rows for Title \(game.id)."
            if let discoveryError {
                rememberTransport(discoveryError)
                statsDiagnostics += " Current values could not be read. " + discoveryError.localizedDescription
                statsStatus = "Current values could not be read. Details are in Settings, then Diagnostics."
            }
        } catch is CancellationError { return
        } catch {
            guard current(), !Task.isCancelled else { return }
            await loadTitleHubStats(titleId: game.id, name: game.name, account: account, token: token, version: version)
            if statsRows.isEmpty {
                rememberTransport(error)
                statsDiagnostics = "Stats catalog load failed for \(game.name). " + error.localizedDescription
            }
        }
    }
    private func loadTitleHubStats(titleId: String, name: String, account: Account, token: UUID, version: UUID) async {
        func current() -> Bool { statsLoadToken == token && version == generation && self.account?.xuid == account.xuid }
        do {
            let hub = try await readWithAccount { try await api.titleHubStats(titleId: titleId, account: $0) }
            guard current() else { return }
            var rows: [StatEditorRow] = []
            var seen = Set<String>()
            for stat in hub.values where seen.insert(StatsCatalog.normalizedStatKey(stat.name)).inserted {
                let definition = StatDefinition(name: stat.name, displayName: stat.name, type: StatValueType(raw: stat.type) == .unknown ? StatValueType.inferred(fromCurrent: stat.value) : StatValueType(raw: stat.type))
                rows.append(StatEditorRow(titleId: titleId, definition: definition, currentValue: stat.value, mode: .title, serviceConfigId: hub.serviceConfigId))
            }
            rows.sort { $0.definition.displayName.localizedStandardCompare($1.definition.displayName) == .orderedAscending }
            applyPendingStatSubmissions(to:&rows,xuid:account.xuid)
            statsBundle = nil; statsServiceConfigId = hub.serviceConfigId; statsRows = rows; statsTitleID = titleId
            statsDiagnostics = "Stats refresh: returned \(hub.values.count) values, matched \(rows.count) of \(rows.count) rows for Title \(titleId)."
        } catch is CancellationError { return
        } catch {
            guard current(), !Task.isCancelled else { return }
            statsRows = []; statsBundle = nil; statsTitleID = titleId
            statsDiagnostics = "Stats discovery failed for \(name). " + error.localizedDescription
        }
    }
    /// Re-reads current values for the loaded title from all sources.
    func refreshStats() async {
        guard let account, !statsLoading, !statsWriting, !statsTitleID.isEmpty else { return }
        guard let bundle = statsBundle else {
            let token = UUID(); statsLoadToken = token; let version = generation
            statsLoading = true; defer { if statsLoadToken == token { statsLoading = false } }
            await loadTitleHubStats(titleId: statsTitleID, name: statsTitleID, account: account, token: token, version: version)
            if !statsRows.isEmpty { statsStatus = "Values refreshed." }
            return
        }
        let token = UUID(); statsLoadToken = token; let version = generation; let title = statsTitleID
        statsLoading = true; defer { if statsLoadToken == token { statsLoading = false } }
        do {
            let found = try await discoverStatValues(bundle: bundle, titleId: title)
            guard statsLoadToken == token, version == generation, statsTitleID == title else { return }
            let discovered = found.values
            if let scid = found.serviceConfigId { statsServiceConfigId = scid }
            for index in statsRows.indices {
                if let value = StatsCatalog.currentValue(for: statsRows[index].definition, in: discovered) {
                    statsRows[index].currentValue = value
                }
            }
            if bundle.writeMode == .title {
                let known = Set(statsRows.map { StatsCatalog.normalizedStatKey($0.definition.name) })
                for stat in discovered where !known.contains(StatsCatalog.normalizedStatKey(stat.name)) {
                    let definition = StatDefinition(name: stat.name, displayName: stat.name, type: StatValueType(raw: stat.type) == .unknown ? StatValueType.inferred(fromCurrent: stat.value) : StatValueType(raw: stat.type))
                    statsRows.append(StatEditorRow(titleId: title, definition: definition, currentValue: stat.value, mode: .title, serviceConfigId: statsServiceConfigId))
                }
                statsRows.sort { $0.definition.displayName.localizedStandardCompare($1.definition.displayName) == .orderedAscending }
            }
            applyPendingStatSubmissions(to:&statsRows,xuid:account.xuid)
            let matched = statsRows.filter { $0.currentValue != nil }.count
            statsDiagnostics = "Stats refresh: returned \(discovered.count) values, matched \(matched) of \(statsRows.count) rows for Title \(title)."
            statsStatus = statsRows.contains { $0.pendingSubmittedValue != nil }
                ? "Values refreshed. Submitted value not confirmed by Xbox yet." : "Values refreshed."
        } catch is CancellationError { return
        } catch {
            guard statsLoadToken == token, version == generation, !Task.isCancelled else { return }
            seedPendingFromLastWrite(); applyPendingStatSubmissions(to:&statsRows,xuid:account.xuid)
            rememberTransport(error)
            statsDiagnostics = "Stat values could not be refreshed. " + error.localizedDescription
            statsStatus = "Values could not be refreshed. Details are in Settings, then Diagnostics."
        }
    }
    /// Writes one stat. Returns true when Xbox accepted the write; the
    /// result text is in statsStatus either way.
    func writeStat(_ row: StatEditorRow, input: String) async -> Bool {
        guard let account, !busy, !running, !statsWriting, !statsLoading,
              statsTitleID == row.titleId, let bundle = statsBundle, bundle.titleId == row.titleId,
              statsRows.contains(where: { $0.id == row.id }) else {
            statsStatus = "Pause the queue and reload this game before writing a stat."
            return false
        }
        let value: StatTypedValue
        do { value = try StatTypedValue.parse(input, type: row.definition.type, current: row.currentValue ?? row.submittedValue) }
        catch { statsStatus = error.localizedDescription; return false }
        let version = generation
        var acceptedBodies = 0
        statsWriting = true; defer { statsWriting = false }
        do {
            if row.mode == .event {
                // Refresh a missing or expired event token first, like the
                // unlock path; a saved manual token that is still current
                // is used as-is when renewal is not available.
                _ = try? await refreshMobileEventToken()
                guard version == generation, let active = self.account, active.xuid == account.xuid else { throw CancellationError() }
                guard !active.eventToken.isEmpty else { throw LabsError.message("Sign in on this device to request an event token.") }
                if let expiry = EventTokenLifetime.expiry(active), expiry <= Date() { throw LabsError.message("The event token expired. Open the app to refresh it before sending an event.") }
                let bodies = try StatsCatalog.payloads(bundle: bundle, stat: row.definition, value: value, rawInput: input, xuid: active.xuid)
                for body in bodies {
                    try Task.checkCancellation()
                    guard version == generation, self.account?.xuid == account.xuid, !running else { throw CancellationError() }
                    try await api.sendEvent(body, account: active, route: .windows)
                    acceptedBodies += 1
                }
                rememberSubmittedStat(row,value:value,xuid:account.xuid)
                guard version == generation else { return true }
                statsStatus = "Submitted: \(value.display), not confirmed by Xbox yet."
            } else {
                guard let scid = row.serviceConfigId else { throw LabsError.message("This stat has no service configuration.") }
                let active = try await authorizedAccount()
                guard version == generation, active.xuid == account.xuid, !running else { throw CancellationError() }
                let result = try await api.writeTitleStat(name: row.definition.name, value: value, scid: scid, account: active)
                if result.verified { clearSubmittedStat(row,value:value,xuid:account.xuid) }
                else { rememberSubmittedStat(row,value:value,xuid:account.xuid) }
                guard version == generation, statsTitleID == row.titleId else { return true }
                if let observed = result.observed, let index = statsRows.firstIndex(where: { $0.id == row.id }) {
                    statsRows[index].currentValue = observed
                }
                statsStatus = result.verified ? "Verified." : "Submitted: \(value.display), not confirmed by Xbox yet."
            }
            return true
        } catch is CancellationError {
            if acceptedBodies > 0 { rememberSubmittedStat(row,value:value,xuid:account.xuid) }
            else { recordStatWrite(row,value:value,status:"interrupted, not confirmed",xuid:account.xuid) }
            statsStatus = "The stat write was interrupted. Refresh before retrying."
            return false
        } catch {
            if acceptedBodies > 0 { rememberSubmittedStat(row,value:value,xuid:account.xuid) }
            else { recordStatWrite(row,value:value,status:"failed",xuid:account.xuid) }
            guard version == generation else { return false }
            rememberTransport(error)
            statsDiagnostics = "Stat write failed for \(row.definition.name). " + error.localizedDescription
            let message = error.localizedDescription
            statsStatus = message.hasSuffix("Details are in Settings, then Diagnostics.") ? message : message + " Details are in Settings, then Diagnostics."
            return false
        }
    }
    func importEventPack(_ data: Data) {
        guard !eventsSyncing, !running else { eventSyncStatus = "Pause Auto Unlock before importing event data."; return }
        eventsSyncing = true; defer { eventsSyncing = false }
        do {
            guard data.count <= 32*1024*1024, let catalogue else { throw LabsError.message("Event pack exceeds 32 MB or catalogue is unavailable.") }
            let feed = try JSONDecoder().decode(EventFeed.self,from:data)
            let added = try catalogue.merge(feed,cache:directory.appendingPathComponent("synced-events.json"))
            eventSyncStatus = "Imported \(added) new titles from event pack (Testing)."
        } catch { eventSyncStatus = "Could not import event pack: " + error.localizedDescription }
    }
    func preparePCTransfer(_ data: Data, key: String) async {
        guard !busy, !running, !presenceRunning else { return }; busy = true; defer { busy = false }
        pendingPCAccount = nil; pendingPCEventOnly = false; pendingPCSignInOnly = false; pcSyncStatus = "Verifying the transferred Xbox account…"
        do {
            let transfer = try PCTransfer.open(data,key:key)
            let authorization: String
            if transfer.eventOnly {
                guard account?.xuid == transfer.xuid else { throw LabsError.message("Sign in to the same Xbox account on iOS before importing this event-token-only QR.") }
                authorization = try await authorizedAccount().authorization
            } else { authorization = transfer.authorization }
            var verified = try await api.connect(authorization)
            guard verified.xuid == transfer.xuid else { throw LabsError.message("The transferred authorization belongs to a different account.") }
            verified.eventToken = transfer.signInOnly ? (account?.xuid == transfer.xuid ? account!.eventToken : "") : (transfer.eventToken.isEmpty ? "" : try Tokens.normalize(transfer.eventToken,event:true))
            verified.authorizationExpiresAt = transfer.authorizationExpiresAt.flatMap(ServiceDates.parse)
            pendingPCSignInOnly = transfer.signInOnly
            pendingPCEventOnly = transfer.eventOnly
            verified.loginProfile = "PC transfer"; pendingPCAccount = verified; pendingPCExpiry = Date(timeIntervalSince1970:Double(transfer.expiresAt))
            pcSyncStatus = "Verified \(verified.gamertag)."
        } catch { pcSyncStatus = error.localizedDescription }
    }
    func usePCTransfer(eventOnly: Bool) {
        guard let imported = pendingPCAccount, !busy, !running, !presenceRunning else { return }
        do {
            guard let pendingPCExpiry, pendingPCExpiry > Date() else { pendingPCAccount = nil; throw LabsError.message("The transfer expired. Export a fresh file from PC.") }
            guard !pendingPCEventOnly || eventOnly else { throw LabsError.message("This QR contains only an event token. Choose Import event token only.") }
            if eventOnly {
                guard !pendingPCSignInOnly else { throw LabsError.message("This transfer contains sign-in only.") }
                guard var current = account, current.xuid == imported.xuid else { throw LabsError.message("Event-only sync requires the same Xbox account on both devices.") }
                guard !imported.eventToken.isEmpty else { throw LabsError.message("The PC transfer contains no event token.") }
                current.eventToken = imported.eventToken; try saveAccount(current)
            } else {
                try saveAccount(imported); generation = UUID(); games = []; rows = []; queue = []; selectedGame = nil; titleDetails = [:]; playedHours = [:]; clearStats(); loadQueue(); loadCompletion()
                Task { await maintainOnOpen(forceLibrary:true) }
            }
            pendingPCAccount = nil; pcSyncStatus = eventOnly ? "Event token imported." : "PC account imported."
        } catch { pcSyncStatus = error.localizedDescription }
    }
    #if DEBUG
    private func configurePreview(_ page: String) {
        account = Account(authorization:"synthetic-offline",xuid:"0",gamertag:"Preview profile")
        account?.gamerscore = "12,345"
        let first = try! Game(["titleId":"7","name":"Example completed game","devices":["XboxOne","XboxSeries"],"achievement":["currentAchievements":50,"totalAchievements":50]])
        let second = try! Game(["titleId":"8","name":"A longer example game title for layout checks","devices":["PC","XboxOne"],"achievement":["currentAchievements":24,"totalAchievements":80]])
        games = [first,second]; baseCompleted = [first.id]; titleDetails = [first.id:first,second.id:second]
        queueTitle = second.id; presenceTitle = second.id; referenceGamertag = "Reference profile"
        let row = try! Achievement(["id":"1","name":"First steps","lockedDescription":"Complete the first mission.","serviceConfigId":"00000000-0000-0000-0000-000000000001","gamerscore":20])
        queue = [QueueItem(game:second,achievement:row,delay:120)]
        referenceInfo = "Reference profile · 1 queued · 2 skipped"; status = "Timing queue loaded."
        spoofStatus = "No heartbeat sent."; playedHours[second.id] = 12.5
        selectedTab = (page == "queue" || page == "session-settings") ? 1 : page == "spoof" ? 1 : page.hasPrefix("settings") ? 3 : page == "home" ? 4 : 0
    }
    #endif
    private struct CompletionCache: Codable { var mythic: Set<String>; var checked: Set<String>; var totals: [String:Int]; var unlocked: [String:Int] = [:]; var names: [String:String] = [:]; var platforms: [String:[String]] = [:]; var art: [String:String] = [:] }
    private struct PendingStatSubmission: Codable { var value: String; var submittedAt: Date }
    /// Last stat write outcome for Diagnostics. No tokens or credentials.
    private struct StatWriteRecord: Codable { var xuid: String; var titleId: String; var name: String; var displayName: String; var value: String; var status: String; var at: Date }
    private struct StatSubmissionStore: Codable { var pending: [String:PendingStatSubmission] = [:]; var lastWrite: StatWriteRecord? }
    private var completionURL: URL? { account.map { directory.appendingPathComponent("completion-\($0.xuid).json") } }
    private func loadCompletion() {
        baseCompleted = []; checkedCompletion = []; savedTotals = [:]; verifiedUnlocked = [:]; verifiedNames = [:]; verifiedPlatforms = [:]; verifiedArt = [:]
        guard let url = completionURL, let data = try? Data(contentsOf:url), let saved = try? JSONDecoder().decode(CompletionCache.self,from:data) else { return }
        baseCompleted = saved.mythic; checkedCompletion = saved.checked; savedTotals = saved.totals; verifiedUnlocked = saved.unlocked; verifiedNames = saved.names; verifiedPlatforms = saved.platforms; verifiedArt = saved.art
    }
    private func rememberCompletion(_ loaded: [Achievement], game: Game) {
        guard !loaded.isEmpty, !game.legacy || loaded.filter(\.unlocked).count >= game.unlocked else { return }
        checkedCompletion.insert(game.id); savedTotals[game.id] = loaded.count; verifiedUnlocked[game.id] = loaded.filter(\.unlocked).count
        // Remember how this title presented itself so a title with no
        // title-history entry can still be listed (see refreshGames). The
        // "Title <id>" placeholder from a direct ID lookup never replaces
        // a real name.
        if game.name != "Title \(game.id)" { verifiedNames[game.id] = game.name }
        if !game.platforms.isEmpty { verifiedPlatforms[game.id] = game.platforms }
        if catalogue?.baseComplete(loaded,game:game) == true { baseCompleted.insert(game.id) }
        guard let url = completionURL else { return }
        do { try JSONEncoder().encode(CompletionCache(mythic:baseCompleted,checked:checkedCompletion,totals:savedTotals,unlocked:verifiedUnlocked,names:verifiedNames,platforms:verifiedPlatforms,art:verifiedArt)).write(to:url,options:[.atomic,.completeFileProtection]) }
        catch { self.error = "Could not save completion indicators." }
    }
    private func withTotal(_ input: Game) -> Game {
        var game = catalogue?.applyingTotal(input) ?? input
        if game.total <= 0, let total = savedTotals[game.id], total >= game.unlocked { game.total = total }
        // Title history trails the achievements service (badly for titles
        // unlocked without being played), so a count the app has verified
        // from the service itself wins whenever it is higher.
        if let verified = verifiedUnlocked[game.id], verified > game.unlocked { game.unlocked = verified }
        return game
    }
    func scanCompletion() async {
        guard let account, !busy, !running else { return }; busy = true; scanningCompletion = true; defer { busy = false; scanningCompletion = false }; let version = generation
        let pending = games.filter { !checkedCompletion.contains($0.id) || verifiedUnlocked[$0.id] == nil }
        var failures = 0
        for (n,game) in pending.enumerated() {
            guard scanningCompletion, foreground, version == generation, !Task.isCancelled else { break }
            status = "Completion scan \(n+1)/\(pending.count) · \(game.name)"
            do {
                let loaded = try await readWithAccount { try await api.achievements(game,account:$0) }; rememberCompletion(loaded,game:game)
                if !loaded.isEmpty, (!game.legacy || loaded.filter(\.unlocked).count >= game.unlocked), let i = games.firstIndex(where: { $0.id == game.id }) { games[i].total = loaded.count; games[i].unlocked = loaded.filter(\.unlocked).count }
            } catch { failures += 1; if error.localizedDescription.contains("429") { break } }
            try? await Task.sleep(nanoseconds:300_000_000)
        }
        status = "Completion checked for \(checkedCompletion.count) titles · \(failures) failed this scan."
    }

}

#if DEBUG
/// Screenshot fixtures cannot make network requests, even if a UI task runs.
private final class PreviewOfflineProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() { client?.urlProtocol(self,didFailWithError:URLError(.cancelled)) }
    override func stopLoading() {}
}
#endif
