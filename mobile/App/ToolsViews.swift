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
            }.listRowBackground(LabsGlassSurface())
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
                Text("Tags that don't resolve are left out of the results.").font(.caption2).foregroundStyle(.secondary)
            }.listRowBackground(LabsGlassSurface())
            if !results.isEmpty {
                Section("Results") {
                    ForEach(results) { result in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(result.gamertag.isEmpty ? "(no gamertag returned)" : result.gamertag).font(.headline)
                            Text("XUID \(result.xuid)").font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                    }
                }.listRowBackground(LabsGlassSurface())
            }
            if m.account == nil { Section { Text("Sign in first — lookups use your Xbox authorization.").font(.caption).foregroundStyle(.secondary) }.listRowBackground(LabsGlassSurface()) }
        }.navigationTitle("XUID ↔ Gamertag").navigationBarTitleDisplayMode(.inline).labsPage()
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
            }.listRowBackground(LabsGlassSurface())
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
            }.listRowBackground(LabsGlassSurface())
            if !status.isEmpty { Section { Text(status).font(.caption).foregroundStyle(.secondary) }.listRowBackground(LabsGlassSurface()) }
            if !results.isEmpty {
                Section("Matches") {
                    ForEach(results) { match in
                        VStack(alignment: .leading, spacing: 2) {
                            if !match.name.isEmpty { Text(match.name).font(.headline) }
                            Text("Product ID \(match.productID)").font(.caption).textSelection(.enabled)
                            Text("Title ID \(match.titleID)").font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                    }
                }.listRowBackground(LabsGlassSurface())
            }
            Section { Text("Reads Microsoft's public Store catalog — no sign-in needed and nothing is sent to Xbox Live.").font(.caption2).foregroundStyle(.secondary) }.listRowBackground(LabsGlassSurface())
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
    var body: some View {
        Form {
            Section("Game") {
                if !gamesLoaded {
                    Button("Load my games") {
                        working = true
                        Task {
                            if let found = await m.runTool({ account, api in try await TitleListExtractor(service: api).titles(xuid: account.xuid, account: account) }) {
                                games = found.filter { !$0.serviceConfigID.isEmpty }
                                gamesLoaded = true
                                status = games.isEmpty ? "None of your games came back with an SCID, so there is nothing to pick — use the manual SCID below." : ""
                            }
                            working = false
                        }
                    }.disabled(working || m.account == nil)
                    Text("Pick the game from your own title history — its SCID fills in automatically, no UUID to hunt down.").font(.caption2).foregroundStyle(.secondary)
                } else {
                    TextField("Search your games", text: $gameQuery).textInputAutocapitalization(.never).autocorrectionDisabled()
                    ForEach(filteredGames) { game in
                        Button {
                            selected = game
                        } label: {
                            HStack {
                                Text(game.name.isEmpty ? "(unnamed)" : game.name).foregroundStyle(.primary)
                                Spacer()
                                if selected?.titleID == game.titleID { Image(systemName: "checkmark").foregroundStyle(.secondary) }
                            }
                        }
                    }
                    if let selected {
                        Text("Posting for \(selected.name.isEmpty ? "the selected game" : selected.name).").font(.caption2).foregroundStyle(.secondary)
                    } else {
                        Text("Tap a game to select it.").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                DisclosureGroup("Enter a SCID manually") {
                    TextField("Game SCID (UUID)", text: $manualSCID).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Text("Only needed for a game that is not in your title history. When filled in, it overrides the picker.").font(.caption2).foregroundStyle(.secondary)
                }
            }.listRowBackground(LabsGlassSurface())
            Section("Find posts") {
                Button("Search LFG posts") {
                    working = true
                    Task {
                        let target = effectiveSCID
                        if let found = await m.runTool({ account, api in try await LFGService(service: api).search(scid: target, account: account) }) { posts = found; status = found.isEmpty ? "No posts found for that game right now." : "" }
                        working = false
                    }
                }.disabled(effectiveSCID.isEmpty || working || m.account == nil)
            }.listRowBackground(LabsGlassSurface())
            if !posts.isEmpty {
                Section("Posts (\(posts.count))") {
                    ForEach(posts) { post in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(post.description.isEmpty ? "(no description)" : post.description).font(.body)
                            Text("Session \(post.sessionName)").font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }.listRowBackground(LabsGlassSurface())
            }
            Section("Create a post") {
                TextField("What are you looking to play?", text: $postText, axis: .vertical).lineLimit(2...5)
                Button("Post it") {
                    working = true
                    Task {
                        let target = effectiveSCID
                        if let created = await m.runTool({ account, api in try await LFGService(service: api).create(scid: target, description: postText, account: account) }) { mine.append(created); postText = ""; status = "Posted. It is listed under Your posts below." }
                        working = false
                    }
                }.disabled(effectiveSCID.isEmpty || postText.isEmpty || working || m.account == nil)
                Text("Xbox limits search-handle writes to about 20 per 5 minutes — posting and deleting both count.").font(.caption2).foregroundStyle(.secondary)
            }.listRowBackground(LabsGlassSurface())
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
                                    _ = await m.runTool { account, api in try await LFGService(service: api).deleteOwn(target, account: account); return true }
                                    mine.removeAll { $0.sessionName == target.sessionName }
                                    working = false
                                }
                            }.disabled(working || m.account == nil)
                        }
                    }
                }.listRowBackground(LabsGlassSurface())
            }
            if !status.isEmpty { Section { Text(status).font(.caption).foregroundStyle(.secondary) }.listRowBackground(LabsGlassSurface()) }
            if m.account == nil { Section { Text("Sign in first — LFG uses your Xbox authorization.").font(.caption).foregroundStyle(.secondary) }.listRowBackground(LabsGlassSurface()) }
        }.navigationTitle("Looking for Group").navigationBarTitleDisplayMode(.inline).labsPage()
    }
}

struct SocialCleanupView: View {
    @EnvironmentObject var m: MobileModel
    @State private var counts: [SocialList: Int] = [:]
    @State private var pending: SocialList?
    @State private var status = ""
    @State private var working = false
    var body: some View {
        Form {
            Section {
                Text("Three separate lists, three separate actions. Each one is permanent and cannot be undone from here — people would have to be added back one by one. Load the counts first, then clear only the list you mean to clear.").font(.caption).foregroundStyle(.secondary)
            }.listRowBackground(LabsGlassSurface())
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
                        Text(list.rawValue)
                        Spacer()
                        if let count = counts[list] { Text("\(count)").foregroundStyle(.secondary) }
                        Button("Clear", role: .destructive) { pending = list }.disabled(working || m.account == nil || (counts[list] ?? 0) == 0)
                    }
                }
            }.listRowBackground(LabsGlassSurface())
            if !status.isEmpty { Section { Text(status).font(.caption).foregroundStyle(.secondary) }.listRowBackground(LabsGlassSurface()) }
            if m.account == nil { Section { Text("Sign in first — this acts on your own account only.").font(.caption).foregroundStyle(.secondary) }.listRowBackground(LabsGlassSurface()) }
        }.navigationTitle("Delete All Friends").navigationBarTitleDisplayMode(.inline).labsPage()
        .confirmationDialog("Clear this list?", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }), titleVisibility: .visible) {
            Button("Delete all \(pending?.rawValue ?? "")", role: .destructive) {
                guard let list = pending else { return }
                pending = nil; working = true
                Task {
                    if let removed = await m.runTool({ account, api in try await SocialCleanup(service: api).removeAll(of: list, account: account) }) {
                        status = "Removed \(removed) from \(list.rawValue). Reload counts to verify."
                        counts[list] = nil
                    }
                    working = false
                }
            }
            Button("Cancel", role: .cancel) { pending = nil }
        } message: {
            if let pending { Text("This permanently removes every \(pending.rawValue.lowercased()) entry shown (\(counts[pending] ?? 0)). The other two lists are not touched.") }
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
                Text("If this fails with a refusal, that profile's game history isn't visible to you — Xbox enforces their privacy setting on the server, and no tool can read around it.").font(.caption2).foregroundStyle(.secondary)
            }.listRowBackground(LabsGlassSurface())
            if !status.isEmpty { Section { Text(status).font(.caption).foregroundStyle(.secondary) }.listRowBackground(LabsGlassSurface()) }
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
                }.listRowBackground(LabsGlassSurface())
            }
        }.navigationTitle("Title ID List").navigationBarTitleDisplayMode(.inline).labsPage()
    }
}
struct PresenceExperimentView: View {
    @EnvironmentObject var m: MobileModel
    @State private var titleID = ""
    @State private var status = ""
    @State private var working = false
    var body: some View {
        Form {
            Section {
                Text("Experimental. The app's normal spoofing route (presence heartbeat) refuses this token class — only first-party Xbox components may call it. This page tries the other documented presence write, on userpresence, which has never been tested from the mobile token. It may refuse in exactly the same way; whatever Xbox answers is what gets shown here.").font(.caption).foregroundStyle(.secondary)
            }.listRowBackground(LabsGlassSurface())
            Section("Appear in a title") {
                TextField("Title ID (decimal)", text: $titleID).keyboardType(.numberPad).autocorrectionDisabled()
                Button("Set current title (experimental)") {
                    working = true
                    Task {
                        let target = titleID
                        let sent = await m.runTool { account, api in try await PresenceExperiment(service: api).setCurrentTitle(target, account: account); return true }
                        status = sent == true ? "Xbox accepted the write. Check your profile from another account to see whether it actually shows — acceptance here is not proof the spoof is visible." : "Xbox refused or the request failed — see the error above. That is the expected outcome if this endpoint gates on the same platform identity as the heartbeat."
                        working = false
                    }
                }.disabled(titleID.isEmpty || working || m.account == nil)
            }.listRowBackground(LabsGlassSurface())
            if !status.isEmpty { Section { Text(status).font(.caption).foregroundStyle(.secondary) }.listRowBackground(LabsGlassSurface()) }
        }.navigationTitle("Presence (Experimental)").navigationBarTitleDisplayMode(.inline).labsPage()
    }
}
