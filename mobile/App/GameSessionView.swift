import SwiftUI
import LabsMobileCore

struct QueueView: View {
    @EnvironmentObject var m:MobileModel
    @EnvironmentObject var appearance:MobileAppearance
    @State private var settings=false
    @State private var queueSearch=""
    private var game:Game? { m.gameForTitle(m.presenceTitle) ?? m.gameForTitle(m.queueTitle) ?? m.nextQueueItem?.game }
    /// View-only filter over the live queue: searching never reorders, edits or removes
    /// hidden items — clearing the search restores the full queue in its original order.
    private var visibleQueue:[QueueItem] {
        let query=queueSearch.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !query.isEmpty else { return m.queue }
        return m.queue.filter { $0.achievement.name.localizedCaseInsensitiveContains(query) || $0.achievement.detail.localizedCaseInsensitiveContains(query) || $0.game.name.localizedCaseInsensitiveContains(query) }
    }
    private var searchingQueue:Bool { !queueSearch.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty }
    /// Row title without the catalog's trailing [Value]/[Rank] field tag;
    /// display only, matching keeps the full display name.
    private func statTitle(_ displayName:String) -> String {
        var title=displayName.trimmingCharacters(in:.whitespacesAndNewlines)
        for suffix in ["[Value]","[Rank]"] where title.hasSuffix(suffix) {
            title=String(title.dropLast(suffix.count)).trimmingCharacters(in:.whitespacesAndNewlines)
            break
        }
        return title.isEmpty ? displayName : title
    }
    var body:some View {
        NavigationStack {
            GeometryReader { window in
                ScrollView {
                    VStack(alignment:.leading,spacing:12) {
                        if let game {
                            VStack(alignment:.leading,spacing:10) {
                                GameHeader(game:game)
                                Divider()
                                HStack(spacing:0) {
                                    sessionStat("Time played",value:m.playedHours[game.id].map { Playtime.text(hours:$0) } ?? "—")
                                    Divider().frame(height:32)
                                    sessionStat("Achievements",value:"\(game.unlocked)/\(game.total > 0 ? String(game.total) : "?")")
                                    Divider().frame(height:32)
                                    sessionStat("Completion",value:game.completionPercent.map { "\($0)%" } ?? "—")
                                    if let gamerscore=game.currentGamerscore {
                                        Divider().frame(height:32)
                                        sessionStat("Gamerscore",value:game.totalGamerscore.map { "\(gamerscore.formatted())/\($0.formatted()) G" } ?? "\(gamerscore.formatted()) G")
                                    }
                                }
                            }.labsTile()
                        }
                        else { VStack(alignment:.leading,spacing:8) { Text("Choose a game").font(.headline); Text("Open a game from Library, or enter a Title ID in Session Settings.").font(.subheadline).foregroundStyle(.secondary) }.labsTile() }
                        if let game, m.statsTitleID == game.id, !m.statsRows.isEmpty {
                            VStack(alignment:.leading,spacing:10) {
                                HStack { Text("Stats").font(.headline); Spacer(); Button("Refresh") { Task { await m.refreshStats() } }.font(.caption).disabled(m.statsLoading) }
                                ForEach(m.statsRows) { row in
                                    HStack { Text(statTitle(row.definition.displayName)).font(.subheadline); Spacer(); Text(row.currentValue ?? "Not confirmed").font(.subheadline).foregroundStyle(.secondary) }
                                    if row.id != m.statsRows.last?.id { Divider() }
                                }
                                if !m.statsStatus.isEmpty { Text(m.statsStatus).font(.caption).foregroundStyle(.secondary) }
                            }.labsTile()
                        }
                        LazyVGrid(columns:Array(repeating:GridItem(.flexible(),alignment:.top),count:window.size.width >= 650 && window.size.width > window.size.height ? 2 : 1),alignment:.leading,spacing:12) {
                            queueTile
                        }
                        VStack(alignment:.leading,spacing:10) {
                            HStack { Text("Queue").font(.headline);Spacer(); if !m.queue.isEmpty { Button("Check all") { Task { await m.checkQueueProgress() } }.font(.caption); Button("Remove all",role:.destructive) { m.clearQueue() }.font(.caption).disabled(m.running) };Text(searchingQueue ? "\(visibleQueue.count) of \(m.queue.count) achievements" : "\(m.queue.count) achievements").font(.caption).foregroundStyle(.secondary) }
                            if m.queue.isEmpty { Text("Select achievements from Library, or load reference timing in Session Settings.").font(.subheadline).foregroundStyle(.secondary) }
                            else {
                                HStack(spacing:6) {
                                    Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                                    TextField("Search queue",text:$queueSearch).textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.search).accessibilityLabel("Search queue")
                                    if !queueSearch.isEmpty { Button { queueSearch="" } label: { Image(systemName:"xmark.circle.fill").foregroundStyle(.secondary) }.accessibilityLabel("Clear queue search") }
                                }.font(.subheadline).padding(.horizontal,10).padding(.vertical,8).background(.quaternary,in:RoundedRectangle(cornerRadius:10))
                                if visibleQueue.isEmpty { Text("No achievements in the queue match “\(queueSearch.trimmingCharacters(in:.whitespacesAndNewlines))”.").font(.subheadline).foregroundStyle(.secondary) }
                            }
                            ForEach(visibleQueue) { item in QueueRow(itemID:item.id); if item.id != visibleQueue.last?.id { Divider() } }
                        }.labsTile()
                    }.padding(14).frame(maxWidth:900).frame(maxWidth:.infinity)
                }.scrollDismissesKeyboard(.interactively)
            }.labsPage().navigationTitle("Game Session").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement:.topBarTrailing) { Button("Session Settings") { settings=true }.font(.caption) } }
            .sheet(isPresented:$settings) { SessionSettingsView() }
            .onAppear {
                #if DEBUG
                if ProcessInfo.processInfo.arguments.contains("--ui-preview=session-settings") { settings=true }
                #endif
            }
            .task(id:m.queueTitle) { do { try await Task.sleep(nanoseconds:400_000_000);try Task.checkCancellation();await m.lookupTitle(m.queueTitle) } catch {} }
            .task(id:(game?.id ?? "") + "|" + (m.account?.xuid ?? "")) {
                if let game { await m.readPlaytime(game.id); await m.loadStats(game) }
            }
        }
    }
    private func sessionStat(_ label:String,value:String)->some View {
        VStack(spacing:2) {
            Text(value).font(.subheadline.weight(.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            Text(label).font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
        }.frame(maxWidth:.infinity)
    }
    private var queueTile:some View {
        VStack(alignment:.leading,spacing:10) {
            HStack { Text("Auto unlock").font(.headline);Spacer();Text(m.running ? "Running" : "Paused").font(.caption).foregroundStyle(.secondary) }
            if let next=m.nextQueueItem ?? m.queue.first(where:{$0.status == "Waiting"}) { Text(next.achievement.name).font(.subheadline.weight(.semibold));Text(next.game.name).font(.caption).foregroundStyle(.secondary) }
            TimelineView(.periodic(from:.now,by:1)) { timeline in
                VStack(alignment:.leading,spacing:5) {
                    if let next=m.nextAction { HStack { Text("Next action");Spacer();Text(timerInterval:next.addingTimeInterval(-31_536_000)...next,countsDown:true).monospacedDigit().id(next) } }
                    let left=remaining(at:timeline.date)
                    if left > 0 { Text("Estimated finish: " + timeline.date.addingTimeInterval(left).formatted(date:.omitted,time:.shortened)).foregroundStyle(.secondary) }
                }.font(.caption)
            }
            Button(m.running ? "Pause queue" : "Start / Resume queue",systemImage:m.running ? "pause.fill" : "play.fill") { if m.running { m.pauseQueue() } else { m.startQueue() } }
                .font(.body.weight(.semibold)).frame(maxWidth:.infinity).padding(.vertical,4).buttonStyle(.borderedProminent).tint(Color(hex:"2E7D52")).disabled(m.account == nil || m.busy || m.queue.isEmpty || m.editingQueueDelay)
            Text(m.status).font(.caption).foregroundStyle(.secondary)
            if m.continueQueueInBackground { Text(m.continuedQueue.status).font(.caption2).foregroundStyle(.secondary) }
        }.labsTile()
    }
    private func remaining(at date:Date)->Double {
        var value=m.queue.filter { $0.status == "Waiting" }.reduce(0) { $0 + ($1.remainingDelay ?? $1.delay) }
        if let next=m.nextAction, let first=m.queue.first(where:{$0.status == "Waiting"}) { value=value-(first.remainingDelay ?? first.delay)+max(0,next.timeIntervalSince(date)) }
        return value
    }
}
struct SessionTitleSettings:View {
    @EnvironmentObject var m:MobileModel
    var body:some View {
        Section("Queue tools") { Button("Remove completed items") { Task { await m.removeCompleted() } }.disabled(m.running || m.busy) }
    }
}
