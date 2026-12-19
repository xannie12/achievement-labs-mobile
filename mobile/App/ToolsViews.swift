import SwiftUI
import LabsMobileCore

/// Toolkit pages reached from the Tools settings category. Each page
/// follows the Gamerpic pattern: Core service does the network work, the
/// page holds only input/result state, and account access goes through
/// MobileModel.runTool so failures land in the shared error banner.

struct IdentityLookupView: View {
    @EnvironmentObject var m: MobileModel
    @State private var single = ""
    @State private var bulk = ""
    @State private var results: [ProfileLookup] = []
    @State private var working = false
    var body: some View {
        Form {
            Section("Single lookup") {
                TextField("Gamertag or XUID", text: $single).textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("Look up") {
                    working = true
                    Task {
                        let input = single
                        let found = await m.runTool { account, api -> ProfileLookup in
                            let lookup = IdentityLookup(service: api)
                            return JSON.numeric(input.trimmingCharacters(in: .whitespacesAndNewlines))
                                ? try await lookup.lookup(xuid: input, account: account)
                                : try await lookup.lookup(gamertag: input, account: account)
                        }
                        if let found { results = [found] }
                        working = false
                    }
                }.disabled(single.isEmpty || working || m.account == nil)
            }
            Section("Bulk gamertags") {
                TextField("One gamertag per line (max 25)", text: $bulk, axis: .vertical).lineLimit(4...10).textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("Look up all") {
                    working = true
                    Task {
                        let tags = bulk.split(whereSeparator: \.isNewline).map(String.init)
                        if let found = await m.runTool({ account, api in try await IdentityLookup(service: api).lookupBulk(gamertags: tags, account: account) }) { results = found }
                        working = false
                    }
                }.disabled(bulk.isEmpty || working || m.account == nil)
            }
            if !results.isEmpty {
                Section("Results") {
                    ForEach(results) { result in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(result.gamertag.isEmpty ? "(no gamertag returned)" : result.gamertag).font(.headline)
                            Text("XUID \(result.xuid)").font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                    }
                }
            }
            if m.account == nil { Section { Text("Sign in first.").font(.caption).foregroundStyle(.secondary) } }
        }.navigationTitle("XUID ↔ Gamertag").navigationBarTitleDisplayMode(.inline).labsPage()
    }
}

struct ProfileEditorView: View {
    @EnvironmentObject var m: MobileModel
    @State private var bio = ""
    @State private var location = ""
    @State private var loaded = false
    @State private var working = false
    @State private var status = ""
    @State private var copyTag = ""
    @State private var copyPreview: CopiedProfile?
    var body: some View {
        Form {
            Section("Bio") {
                TextEditor(text: $bio).font(.body.monospaced()).frame(minHeight: 160)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Text("\(bio.count) / 1000 characters").font(.caption).foregroundStyle(bio.count > 1000 ? .red : .secondary)
            }
            Section("Location") {
                TextField("Location", text: $location).font(.body.monospaced())
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Text("\(location.count) characters").font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Button("Save profile") {
                    working = true; status = ""
                    Task {
                        let text = (bio, location)
                        if await m.runTool({ account, api in try await api.setProfileText(account, bio: text.0, location: text.1) }) != nil {
                            status = "Profile saved. It can take a little while to show everywhere."
                        }
                        working = false
                    }
                }.disabled(!loaded || working || bio.count > 1000 || m.account == nil)
                if !status.isEmpty { Text(status).font(.caption).foregroundStyle(.secondary) }
            }
            Section("Copy profile") {
                TextField("Gamertag", text: $copyTag).textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("Preview") {
                    working = true; status = ""; copyPreview = nil
                    Task {
                        copyPreview = await m.runTool { account, api in try await api.copiedProfile(gamertag: copyTag, account: account) }
                        working = false
                    }
                }.disabled(copyTag.isEmpty || working || m.account == nil)
                if let preview = copyPreview {
                    if let pic = preview.gamerpic, let url = URL(string: pic.imageURL) {
                        HStack(spacing: 12) {
                            AsyncImage(url: url) { image in image.resizable().scaledToFill() } placeholder: { Color.secondary.opacity(0.2) }
                                .frame(width: 56, height: 56).clipShape(Circle())
                            Text(preview.gamertag).font(.headline)
                        }
                    } else {
                        Text(preview.gamertag).font(.headline)
                        Text("No gamerpic found. Bio and location only.").font(.caption).foregroundStyle(.secondary)
                    }
                    if !preview.bio.isEmpty { Text(preview.bio).font(.caption.monospaced()).textSelection(.enabled) }
                    if !preview.location.isEmpty { Text("Location: " + preview.location).font(.caption.monospaced()).textSelection(.enabled) }
                    if preview.bio.isEmpty && preview.location.isEmpty { Text("That profile has no bio or location.").font(.caption).foregroundStyle(.secondary) }
                    Button("Copy to my profile") {
                        working = true; status = ""
                        Task {
                            if await m.runTool({ account, api in try await api.applyCopiedProfile(account, profile: preview) }) != nil {
                                bio = preview.bio; location = preview.location; loaded = true
                                status = "Profile copied from " + preview.gamertag + ". It can take a little while to show everywhere."
                            }
                            working = false
                        }
                    }.disabled(working || m.account == nil)
                }
            }
            if m.account == nil { Section { Text("Sign in first.").font(.caption).foregroundStyle(.secondary) } }
        }.navigationTitle("Profile Editor").navigationBarTitleDisplayMode(.inline).labsPage()
        .task {
            guard m.account != nil, !loaded else { return }
            if let text = await m.runTool({ account, api in try await api.profileText(account) }) {
                bio = text.bio; location = text.location; loaded = true
            }
        }
    }
}

struct StoreConverterView: View {
    @State private var productID = ""
    @State private var titleID = ""
    @State private var results: [StoreTitleMatch] = []
    @State private var status = ""
    @State private var working = false
    var body: some View {
        Form {
            Section("Product ID → Title ID") {
                TextField("Store product ID", text: $productID).textInputAutocapitalization(.characters).autocorrectionDisabled()
                Button("Convert") {
                    working = true
                    Task {
                        do { results = try await StoreConverter().titleID(forProductID: productID); status = "" }
                        catch { status = error.localizedDescription }
                        working = false
                    }
                }.disabled(productID.isEmpty || working)
            }
            Section("Title ID → Product ID") {
                TextField("Xbox Title ID (decimal)", text: $titleID).keyboardType(.numberPad).autocorrectionDisabled()
                Button("Convert back") {
                    working = true
                    Task {
                        do { results = try await StoreConverter().productIDs(forTitleID: titleID); status = "" }
                        catch { status = error.localizedDescription }
                        working = false
                    }
                }.disabled(titleID.isEmpty || working)
            }
            if !status.isEmpty { Section { Text(status).font(.caption).foregroundStyle(.secondary) } }
            if !results.isEmpty {
                Section("Matches") {
                    ForEach(results) { match in
                        VStack(alignment: .leading, spacing: 2) {
                            if !match.name.isEmpty { Text(match.name).font(.headline) }
                            Text("Product ID \(match.productID)").font(.caption).textSelection(.enabled)
                            Text("Title ID \(match.titleID)").font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                    }
                }
            }
        }.navigationTitle("Store ID Converter").navigationBarTitleDisplayMode(.inline).labsPage()
    }
}

struct LFGView: View {
    @EnvironmentObject var m: MobileModel
    @State private var games: [TitleListEntry] = []
    @State private var gamesLoaded = false
    @State private var gameQuery = ""
    @State private var selected: TitleListEntry?
    @State private var manualSCID = ""
    @State private var postText = ""
    @State private var posts: [LFGPost] = []
    @State private var mine: [LFGPost] = []
    @State private var status = ""
    @State private var working = false
    @State private var searchQuery = ""
    @State private var searchResults: [Game] = []
    @State private var searching = false
    @State private var showUnsupported = false
    private var effectiveSCID: String {
        let manual = manualSCID.trimmingCharacters(in: .whitespacesAndNewlines)
        return manual.isEmpty ? (selected?.serviceConfigID ?? "") : manual
    }
    private var filteredGames: [TitleListEntry] {
        let all = games.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        let q = gameQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return Array(all.prefix(12)) }
        return Array(all.filter { $0.name.localizedCaseInsensitiveContains(q) }.prefix(12))
    }
    private var rankedResults: [Game] {
        searchResults.sorted { (m.searchRank($0), $0.name) < (m.searchRank($1), $1.name) }
    }
    private var visibleResults: [Game] {
        if showUnsupported { return rankedResults }
        let supported = rankedResults.filter { m.searchRank($0) < 2 }
        return supported.isEmpty ? rankedResults : supported
    }
    private func selectSearched(_ game: Game) {
        working = true
        Task {
            if let scid = await m.runTool({ account, api in try await TitleListExtractor(service: api).serviceConfigID(titleID: game.id, account: account) }) {
                selected = TitleListEntry(titleID: game.id, name: game.name, productID: "", serviceConfigID: scid)
                status = ""
            } else {
                status = "No SCID found for \(game.name). Pick another edition or enter a SCID manually."
            }
            working = false
        }
    }
    private func runSearch() async {
        searching = true; showUnsupported = false; searchResults = []
        defer { searching = false }
        do {
            let response = try await PublicSync().searchTitleResults(searchQuery)
            searchResults = response.games
            status = searchResults.isEmpty ? "No games found. Try another name or enter a Title ID." : ""
        } catch {
            status = "Search unavailable. Try again, or enter a Title ID."
        }
    }
    var body: some View {
        Form {
            Section("Search any game") {
                TextField("Game name or Title ID", text: $searchQuery).textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.search)
                    .onSubmit { if !searching { Task { await runSearch() } } }
                Button("Search all games") { Task { await runSearch() } }
                    .disabled(searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || searching || working)
                if searching { ProgressView() }
                ForEach(visibleResults) { game in
                    Button { selectSearched(game) } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(game.name).foregroundStyle(.primary)
                                Text("Title ID \(game.id) · \(game.platforms.isEmpty ? "Platform unavailable" : game.platforms.joined(separator: " / "))").font(.caption).foregroundStyle(.secondary)
                                if let badge = m.searchBadge(game) { Text(badge).font(.caption2).foregroundStyle(.secondary) }
                            }
                            Spacer()
                            if selected?.titleID == game.id { Image(systemName: "checkmark").foregroundStyle(.secondary) }
                        }
                    }.disabled(working || searching || m.account == nil)
                }
                if rankedResults.count > visibleResults.count {
                    Button(showUnsupported ? "Hide unsupported results" : "Show \(rankedResults.count - visibleResults.count) unsupported results") { showUnsupported.toggle() }
                        .font(.caption)
                }
            }
            Section("Game") {
                if !gamesLoaded {
                    Button("Load my games") {
                        working = true
                        Task {
                            if let found = await m.runTool({ account, api in try await TitleListExtractor(service: api).titles(xuid: account.xuid, account: account) }) {
                                games = found
                                gamesLoaded = true
                                status = games.isEmpty ? "Title history is empty. Use the manual SCID below." : ""
                            }
                            working = false
                        }
                    }.disabled(working || m.account == nil)
                } else {
                    TextField("Search your games", text: $gameQuery).textInputAutocapitalization(.never).autocorrectionDisabled()
                    ForEach(filteredGames) { game in
                        Button {
                            if !game.serviceConfigID.isEmpty { selected = game; status = "" }
                            else {
                                working = true
                                Task {
                                    if let scid = await m.runTool({ account, api in try await TitleListExtractor(service: api).serviceConfigID(titleID: game.titleID, account: account) }) {
                                        var filled = game; filled.serviceConfigID = scid
                                        if let idx = games.firstIndex(where: { $0.titleID == game.titleID }) { games[idx] = filled }
                                        selected = filled; status = ""
                                    } else {
                                        status = "No SCID for \(game.name.isEmpty ? "that game" : game.name). Enter it manually below."
                                    }
                                    working = false
                                }
                            }
                        } label: {
                            HStack {
                                Text(game.name.isEmpty ? "(unnamed)" : game.name).foregroundStyle(.primary)
                                Spacer()
                                if selected?.titleID == game.titleID { Image(systemName: "checkmark").foregroundStyle(.secondary) }
                            }
                        }.disabled(working || m.account == nil)
                    }
                    if let selected {
                        Text("Posting for \(selected.name.isEmpty ? "the selected game" : selected.name).").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                DisclosureGroup("Enter a SCID manually") {
                    TextField("Game SCID (UUID)", text: $manualSCID).textInputAutocapitalization(.never).autocorrectionDisabled()
                }
            }
            Section("Find posts") {
                Button("Search LFG posts") {
                    working = true
                    Task {
                        let target = effectiveSCID
                        if let found = await m.runTool({ account, api in try await LFGService(service: api).search(scid: target, account: account) }) { posts = found; status = found.isEmpty ? "No posts found for that game right now." : "" }
                        working = false
                    }
                }.disabled(effectiveSCID.isEmpty || working || m.account == nil)
            }
            if !posts.isEmpty {
                Section("Posts (\(posts.count))") {
                    ForEach(posts) { post in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(post.description.isEmpty ? "(no description)" : post.description).font(.body)
                            Text("Session \(post.sessionName)").font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            Section("Create a post") {
                TextField("What are you looking to play?", text: $postText, axis: .vertical).lineLimit(2...5)
                Button("Post it") {
                    working = true
                    Task {
                        let target = effectiveSCID
                        if let created = await m.runTool({ account, api in try await LFGService(service: api).create(scid: target, description: postText, account: account) }) { mine.append(created); postText = ""; status = "Posted." }
                        working = false
                    }
                }.disabled(effectiveSCID.isEmpty || postText.isEmpty || working || m.account == nil)
                Text("Limit: about 20 posts and deletes per 5 minutes.").font(.caption2).foregroundStyle(.secondary)
            }
            if !mine.isEmpty {
                Section("Your posts this session") {
                    ForEach(mine) { post in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) { Text(post.description).font(.body); Text(post.sessionName).font(.caption2).foregroundStyle(.secondary) }
                            Spacer()
                            Button("Delete", role: .destructive) {
                                working = true
                                Task {
                                    let target = post
                                    if await m.runTool({ account, api in try await LFGService(service: api).deleteOwn(target, account: account); return true }) != nil {
                                        mine.removeAll { $0.sessionName == target.sessionName }
                                        status = "Post deleted."
                                    }
                                    working = false
                                }
                            }.disabled(working || m.account == nil)
                        }
                    }
                }
            }
            if !status.isEmpty { Section { Text(status).font(.caption).foregroundStyle(.secondary) } }
            if m.account == nil { Section { Text("Sign in first.").font(.caption).foregroundStyle(.secondary) } }
        }.navigationTitle("Looking for Group").navigationBarTitleDisplayMode(.inline).labsPage()
    }
}

struct SocialCleanupView: View {
    @EnvironmentObject var m: MobileModel
    @State private var counts: [SocialList: Int] = [:]
    @State private var pendingClear: SocialList?
    @State private var status = ""
    @State private var working = false
    @State private var followTag = ""
    @State private var followProfile: FollowProfile?
    var body: some View {
        Form {
            Section("Follow a gamertag") {
                TextField("Gamertag", text: $followTag).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .onSubmit { searchFollow() }
                Button("Search") { searchFollow() }
                    .disabled(working || m.account == nil || followTag.trimmingCharacters(in: .whitespaces).isEmpty)
                if let profile = followProfile {
                    HStack(spacing: 12) {
                        GameArt(url: profile.gamerpic, size: 56).clipShape(Circle())
                        VStack(alignment: .leading, spacing: 2) {
                            Text(profile.gamertag).font(.headline)
                            if let score = profile.gamerscore { Text("\(score.formatted())G").font(.caption).foregroundStyle(.secondary) }
                            if !profile.presence.isEmpty { Text(profile.presence).font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                    HStack(spacing: 16) {
                        if let n = profile.followers { Text("\(n.formatted()) followers").font(.caption) }
                        if let n = profile.following { Text("\(n.formatted()) following").font(.caption) }
                        if let n = profile.friends { Text("\(n.formatted()) friends").font(.caption) }
                    }
                    Button(profile.isFollowing ? "Unfollow" : "Follow") { toggleFollow(profile) }
                        .disabled(working)
                }
            }
            Section("Your lists") {
                Button("Load counts") {
                    working = true
                    Task {
                        var loaded: [SocialList: Int] = [:]
                        for list in SocialList.allCases {
                            if let count = await m.runTool({ account, api in try await SocialCleanup(service: api).count(of: list, account: account) }) { loaded[list] = count }
                        }
                        counts = loaded
                        working = false
                    }
                }.disabled(working || m.account == nil)
                ForEach(SocialList.allCases) { list in
                    HStack {
                        NavigationLink { SocialListView(list: list) } label: {
                            HStack {
                                Text(list.rawValue)
                                Spacer()
                                if let count = counts[list] { Text(count.formatted()).foregroundStyle(.secondary) }
                            }
                        }
                        Button("Clear", role: .destructive) { pendingClear = list }
                            .buttonStyle(.borderless)
                            .disabled(working || m.account == nil || counts[list] == 0)
                    }
                }
            }
            if !status.isEmpty { Section { Text(status).font(.caption).foregroundStyle(.secondary) } }
            if m.account == nil { Section { Text("Sign in first.").font(.caption).foregroundStyle(.secondary) } }
        }.navigationTitle("Friends and followers").navigationBarTitleDisplayMode(.inline).labsPage()
        .task { if counts.isEmpty && m.account != nil { working = true; var loaded: [SocialList: Int] = [:]; for list in SocialList.allCases { if let count = await m.runTool({ account, api in try await SocialCleanup(service: api).count(of: list, account: account) }) { loaded[list] = count } }; counts = loaded; working = false } }
        .confirmationDialog("Clear this list?", isPresented: Binding(get: { pendingClear != nil }, set: { if !$0 { pendingClear = nil } }), titleVisibility: .visible) {
            Button("Remove all \(pendingClear?.rawValue ?? "")", role: .destructive) {
                guard let list = pendingClear else { return }
                pendingClear = nil; working = true
                Task {
                    if let removed = await m.runTool({ account, api in try await SocialCleanup(service: api).removeAll(of: list, account: account) }) {
                        status = "Removed \(removed.formatted()) from \(list.rawValue). Reload counts to verify."
                        counts[list] = nil
                    }
                    working = false
                }
            }
            Button("Cancel", role: .cancel) { pendingClear = nil }
        } message: {
            if let pendingClear {
                Text("This permanently removes \(counts[pendingClear].map { "all \($0.formatted()) people" } ?? "everyone") on your \(pendingClear.rawValue) list. The other lists are not touched. This cannot be undone.")
            }
        }
    }
    private func searchFollow() {
        working = true
        Task {
            let tag = followTag
            if let found = await m.runTool({ account, api in try await SocialCleanup(service: api).followProfile(gamertag: tag, account: account) }) {
                followProfile = found; status = ""
            }
            working = false
        }
    }
    private func toggleFollow(_ profile: FollowProfile) {
        working = true
        Task {
            let done = await m.runTool { account, api -> Bool in
                try await SocialCleanup(service: api).setFollowing(!profile.isFollowing, target: profile.xuid, account: account)
                return true
            }
            if done == true {
                followProfile?.isFollowing.toggle()
                status = profile.isFollowing ? "Unfollowed \(profile.gamertag)." : "Following \(profile.gamertag)."
                counts[.following] = nil
            }
            working = false
        }
    }
}

struct SocialListView: View {
    @EnvironmentObject var m: MobileModel
    let list: SocialList
    @State private var people: [SocialPerson] = []
    @State private var total: Int?
    @State private var nextSkip = 0
    @State private var hasMore = true
    @State private var loaded = false
    @State private var working = false
    @State private var pendingRemove: SocialPerson?
    @State private var pendingClear = false
    @State private var status = ""
    var body: some View {
        Form {
            Section {
                if !loaded {
                    Text(m.account == nil ? "Sign in first." : "Loading...")
                        .font(.caption).foregroundStyle(.secondary)
                } else if people.isEmpty {
                    Text("Nobody on this list.").font(.caption).foregroundStyle(.secondary)
                }
                ForEach(people) { person in
                    HStack(spacing: 12) {
                        GameArt(url: person.gamerpic, size: 40).clipShape(Circle())
                        VStack(alignment: .leading, spacing: 2) {
                            Text(person.gamertag.isEmpty ? "XUID \(person.xuid)" : person.gamertag)
                            if !person.gamertag.isEmpty {
                                Text("XUID \(person.xuid)").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Button("Remove", role: .destructive) { pendingRemove = person }
                            .buttonStyle(.borderless)
                            .disabled(working)
                    }
                }
                if loaded && hasMore {
                    Button(working ? "Loading..." : "Load more") { loadMore(reset: false) }
                        .disabled(working)
                }
                if loaded, let total {
                    Text("Showing \(people.count.formatted()) of \(total.formatted()).")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if loaded && !people.isEmpty {
                Section {
                    Button("Remove all \(list.rawValue.lowercased())", role: .destructive) { pendingClear = true }
                        .disabled(working)
                }
            }
            if !status.isEmpty { Section { Text(status).font(.caption).foregroundStyle(.secondary) } }
            if m.account == nil { Section { Text("Sign in first.").font(.caption).foregroundStyle(.secondary) } }
        }.navigationTitle(list.rawValue).navigationBarTitleDisplayMode(.inline).labsPage()
        .task { if !loaded && m.account != nil { loadMore(reset: true) } }
        .confirmationDialog("Remove this person?", isPresented: Binding(get: { pendingRemove != nil }, set: { if !$0 { pendingRemove = nil } }), titleVisibility: .visible) {
            Button("Remove \(pendingRemove?.gamertag.isEmpty == false ? pendingRemove!.gamertag : "person")", role: .destructive) {
                guard let person = pendingRemove else { return }
                pendingRemove = nil; working = true
                Task {
                    let done = await m.runTool { account, api -> Bool in
                        try await SocialCleanup(service: api).remove(person, account: account)
                        return true
                    }
                    if done == true {
                        people.removeAll { $0.xuid == person.xuid }
                        if let total { self.total = max(0, total - 1) }
                        status = "Removed \(person.gamertag.isEmpty ? person.xuid : person.gamertag)."
                    }
                    working = false
                }
            }
            Button("Cancel", role: .cancel) { pendingRemove = nil }
        } message: {
            if let pendingRemove {
                Text("Remove \(pendingRemove.gamertag.isEmpty ? "XUID \(pendingRemove.xuid)" : pendingRemove.gamertag) from your \(list.rawValue) list? This cannot be undone.")
            }
        }
        .confirmationDialog("Clear this list?", isPresented: $pendingClear, titleVisibility: .visible) {
            Button("Remove all \(list.rawValue.lowercased())", role: .destructive) {
                pendingClear = false; working = true
                Task {
                    if let removed = await m.runTool({ account, api in try await SocialCleanup(service: api).removeAll(of: list, account: account) }) {
                        status = "Removed \(removed.formatted()) from \(list.rawValue)."
                        people = []; total = 0; hasMore = false
                    }
                    working = false
                }
            }
            Button("Cancel", role: .cancel) { pendingClear = false }
        } message: {
            Text("This permanently removes \(total.map { "all \($0.formatted()) people" } ?? "everyone") on your \(list.rawValue) list. This cannot be undone.")
        }
    }
    private func loadMore(reset: Bool) {
        working = true
        Task {
            let skip = reset ? 0 : nextSkip
            if let page = await m.runTool({ account, api in try await SocialCleanup(service: api).page(of: list, skip: skip, account: account) }) {
                if reset { people = page.people } else {
                    let known = Set(people.map(\.xuid))
                    people += page.people.filter { !known.contains($0.xuid) }
                }
                if let pageTotal = page.total { total = pageTotal }
                nextSkip = page.nextSkip
                hasMore = page.hasMore
                loaded = true
                if page.people.isEmpty && page.hasMore { status = "No \(list.rawValue.lowercased()) in this batch. Load more to keep looking." }
                else { status = "" }
            }
            working = false
        }
    }
}

struct TitleListExtractorView: View {
    @EnvironmentObject var m: MobileModel
    @State private var who = ""
    @State private var entries: [TitleListEntry] = []
    @State private var status = ""
    @State private var working = false
    var body: some View {
        Form {
            Section("Profile") {
                TextField("Gamertag or XUID", text: $who).textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("Extract title list") {
                    working = true
                    Task {
                        let input = who
                        let found = await m.runTool { account, api -> [TitleListEntry] in
                            let xuid: String
                            if JSON.numeric(input.trimmingCharacters(in: .whitespacesAndNewlines)) { xuid = input.trimmingCharacters(in: .whitespacesAndNewlines) }
                            else { xuid = try await IdentityLookup(service: api).lookup(gamertag: input, account: account).xuid }
                            return try await TitleListExtractor(service: api).titles(xuid: xuid, account: account)
                        }
                        if let found { entries = found; status = found.isEmpty ? "That profile's list came back empty." : "\(found.count) titles." }
                        working = false
                    }
                }.disabled(who.isEmpty || working || m.account == nil)
                Text("Private game history cannot be read.").font(.caption2).foregroundStyle(.secondary)
            }
            if !status.isEmpty { Section { Text(status).font(.caption).foregroundStyle(.secondary) } }
            if !entries.isEmpty {
                Section("Titles (\(entries.count))") {
                    ForEach(entries) { entry in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.name.isEmpty ? "(unnamed)" : entry.name).font(.headline)
                            Text("Title ID \(entry.titleID)").font(.caption).textSelection(.enabled)
                            if !entry.productID.isEmpty { Text("Product ID \(entry.productID)").font(.caption).foregroundStyle(.secondary).textSelection(.enabled) }
                            if !entry.serviceConfigID.isEmpty { Text("SCID \(entry.serviceConfigID)").font(.caption2).foregroundStyle(.secondary).textSelection(.enabled) }
                        }
                    }
                }
            }
        }.navigationTitle("Title ID List").navigationBarTitleDisplayMode(.inline).labsPage()
    }
}
