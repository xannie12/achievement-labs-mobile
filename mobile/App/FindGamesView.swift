import SwiftUI
import LabsMobileCore

struct FindGamesView: View {
    @EnvironmentObject var m: MobileModel
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [Game] = []
    @State private var message = "Search by game name or enter a decimal Xbox Title ID. Games do not need to be on your profile."
    @State private var searching = false
    @State private var opening = false
    @State private var request = 0
    @State private var selected: Game?
    @State private var platforms = Set(TitlePlatform.allCases)
    @State private var directLookup = false
    @State private var showUnsupported = false
    @State private var lastSearched = ""
    @AppStorage("findGames.recentSearches") private var recentSearchesJSON = "[]"
    private var recentSearches: [String] { (try? JSONSerialization.jsonObject(with:Data(recentSearchesJSON.utf8))) as? [String] ?? [] }
    private func rememberSearch(_ raw: String) {
        let term = raw.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !term.isEmpty else { return }
        var list = recentSearches.filter { $0.caseInsensitiveCompare(term) != .orderedSame }
        list.insert(term,at:0)
        if list.count > 10 { list = Array(list.prefix(10)) }
        if let data = try? JSONSerialization.data(withJSONObject:list), let text = String(data:data,encoding:.utf8) { recentSearchesJSON = text }
    }
    private func forgetSearches(at offsets: IndexSet) {
        var list = recentSearches
        list.remove(atOffsets:offsets)
        if let data = try? JSONSerialization.data(withJSONObject:list), let text = String(data:data,encoding:.utf8) { recentSearchesJSON = text }
    }
    private var ranked: [Game] {
        results.filter { directLookup || !TitlePlatform.groups($0.platforms).isDisjoint(with:platforms) }
            .sorted { (m.searchRank($0), $0.name) < (m.searchRank($1), $1.name) }
    }
    /// Empty shells (no event data, no known achievements) stay hidden when a
    /// supported result exists, unless the user asks to see everything.
    private var visible: [Game] {
        if directLookup || showUnsupported { return ranked }
        let supported = ranked.filter { m.searchRank($0) < 2 }
        return supported.isEmpty ? ranked : supported
    }
    private var hiddenCount: Int { ranked.count - visible.count }
    private var offlinePreview: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains { $0.hasPrefix("--ui-preview=") }
        #else
        return false
        #endif
    }
    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("Game name or Title ID",text:$query).textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.search).onSubmit { if !searching { request += 1 } }
                    Button("Search all games",systemImage:"magnifyingglass") { request += 1 }.font(.body.weight(.semibold)).frame(maxWidth:.infinity).padding(.vertical,4).buttonStyle(.borderedProminent).tint(Color(hex:"2E7D52")).disabled(query.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || searching || opening)
                    if searching || opening { ProgressView() }
                    Text(message).font(.caption).foregroundStyle(.secondary)
                }
                Section {
                    HStack {
                        Text("Platforms").font(.headline)
                        Spacer()
                        Button("All") { platforms = Set(TitlePlatform.allCases) }
                        Button("None") { platforms = [] }
                    }.buttonStyle(.borderless)
                    LazyVGrid(columns:[GridItem(.adaptive(minimum:125))],alignment:.leading,spacing:8) {
                        ForEach(TitlePlatform.allCases) { platform in
                            Toggle(platform.label,isOn:Binding(get:{ platforms.contains(platform) },set:{ if $0 { platforms.insert(platform) } else { platforms.remove(platform) } }))
                                .toggleStyle(.button).font(.caption)
                        }
                    }
                    Text("Filters apply to name searches. A Title ID lookup shows the exact title, even before its platform is known.").font(.caption).foregroundStyle(.secondary)
                }
                if results.isEmpty && !recentSearches.isEmpty {
                    Section {
                        ForEach(recentSearches,id:\.self) { term in
                            Button {
                                if !searching { query = term; request += 1 }
                            } label: {
                                Label(term,systemImage:"clock.arrow.circlepath").foregroundStyle(.primary)
                            }
                        }.onDelete(perform:forgetSearches)
                    } header: {
                        HStack {
                            Text("Recent searches")
                            Spacer()
                            Button("Clear") { recentSearchesJSON = "[]" }.font(.caption)
                        }
                    }
                }
                Section("Results · \(visible.count) / \(results.count)") {
                    if !results.isEmpty && visible.isEmpty { Text(platforms.isEmpty ? "Select at least one platform." : "No matches on the selected platforms. Try All.").foregroundStyle(.secondary) }
                    ForEach(visible) { game in
                        Button {
                            opening = true
                            Task {
                                defer { opening = false }
                                do { selected = try await m.resolveFoundGame(game) }
                                catch { message = error.localizedDescription }
                            }
                        } label: {
                            VStack(alignment:.leading,spacing:4) {
                                Text(game.name).foregroundStyle(.primary)
                                Text("Title ID \(game.id) · \(game.platforms.isEmpty ? "Platform unavailable" : game.platforms.joined(separator:" / "))").font(.caption).foregroundStyle(.secondary)
                                if let badge = m.searchBadge(game) { Text(badge).font(.caption2).foregroundStyle(.secondary) }
                            }
                        }.disabled(opening || m.busy || m.account == nil)
                    }
                    if hiddenCount > 0 {
                        Button(showUnsupported ? "Hide unsupported results" : "Show \(hiddenCount) unsupported results") { showUnsupported.toggle() }
                            .font(.caption)
                    }
                }
                Section {
                    Text("Choose the correct edition to open its achievements. Xbox sign-in is required to view account progress. Search results do not confirm achievement or event support and do not add games to your profile.").font(.caption).foregroundStyle(.secondary)
                }
            }.labsPage().listSectionSpacing(4).navigationTitle("Find any game").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement:.cancellationAction) { Button("Done") { dismiss() } } }
            .navigationDestination(item:$selected) { AchievementView(game:$0) }
            .task(id:request) {
                guard request > 0 else { return }
                // Returning from a game re-runs this task; keep the existing
                // results instead of clearing and searching again.
                if query == lastSearched && !results.isEmpty { return }
                lastSearched = query
                if !offlinePreview { rememberSearch(query) }
                searching = true; results = []; showUnsupported = false; message = "Searching the public game catalogue…"
                directLookup = (try? TitleSearch.direct(query)) != nil
                defer { searching = false }
                do {
                    let found: [Game]
                    if offlinePreview {
                        found = try TitleSearch.parse(Data(#"{"items":[{"title_id":"00000009","name":"Example game outside your profile","systems":["XBOXONE"]},{"title_id":"0000000A","name":"Example PC edition","systems":["PC"]}]}"#.utf8))
                    } else {
                        let response = try await PublicSync().searchTitleResults(query)
                        try Task.checkCancellation(); results = response.games
                        message = "\(results.count) results (up to 300 across spellings)." + (response.partial ? " Some spellings were unavailable; results may be incomplete." : "")
                        if results.isEmpty { message = response.partial ? "Search was incomplete. Retry or enter a Title ID." : "No games found. Try another name or enter a Title ID." }
                        return
                    }
                    try Task.checkCancellation(); results = found
                    message = found.isEmpty ? "No games found. Try another name or enter a Title ID." : "\(found.count) results. Choose the correct platform and edition."
                } catch is CancellationError { }
                catch { message = "Search unavailable: \(error.localizedDescription) You can also enter a Title ID." }
            }
            .onAppear {
                if offlinePreview && request == 0 { query = "Example"; request = 1 }
            }
        }
    }
}
