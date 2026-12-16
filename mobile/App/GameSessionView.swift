import SwiftUI
import LabsMobileCore

struct QueueView: View {
    @EnvironmentObject var m:MobileModel
    @EnvironmentObject var appearance:MobileAppearance
    @State private var settings=false
    @State private var queueSearch=""
    @State private var selectedStat:StatEditorRow?
    private var game:Game? { m.gameForTitle(m.presenceTitle) ?? m.gameForTitle(m.queueTitle) ?? m.nextQueueItem?.game }
    /// View-only filter over the live queue: searching never reorders, edits or removes
    /// hidden items — clearing the search restores the full queue in its original order.
    private var visibleQueue:[QueueItem] {
        let query=queueSearch.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !query.isEmpty else { return m.queue }
        return m.queue.filter { $0.achievement.name.localizedCaseInsensitiveContains(query) || $0.achievement.detail.localizedCaseInsensitiveContains(query) || $0.game.name.localizedCaseInsensitiveContains(query) }
    }
    private var searchingQueue:Bool { !queueSearch.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty }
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
                        LazyVGrid(columns:Array(repeating:GridItem(.flexible(),alignment:.top),count:window.size.width >= 650 && window.size.width > window.size.height ? 2 : 1),alignment:.leading,spacing:12) {
                            queueTile
                        }
                        if let game, m.statsTitleID == game.id, !m.statsRows.isEmpty { statsTile }
                        VStack(alignment:.leading,spacing:10) {
                            HStack { Text("Queue").font(.headline);Spacer();Text(searchingQueue ? "\(visibleQueue.count) of \(m.queue.count) achievements" : "\(m.queue.count) achievements").font(.caption).foregroundStyle(.secondary) }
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
            .sheet(item:$selectedStat) { row in StatEditSheet(row:row) }
            .onAppear {
                #if DEBUG
                if ProcessInfo.processInfo.arguments.contains("--ui-preview=session-settings") { settings=true }
                #endif
            }
            .task(id:m.queueTitle) { do { try await Task.sleep(nanoseconds:400_000_000);try Task.checkCancellation();await m.lookupTitle(m.queueTitle) } catch {} }
            .task(id:(game?.id ?? "") + "|" + (m.account?.xuid ?? "")) {
                if let game {
                    async let stats: Void = m.loadStats(game)
                    async let playtime: Void = m.readPlaytime(game.id)
                    await stats; await playtime
                }
            }
        }
    }
    private func sessionStat(_ label:String,value:String)->some View {
        VStack(spacing:2) {
            Text(value).font(.subheadline.weight(.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            Text(label).font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
        }.frame(maxWidth:.infinity)
    }
    private var statsTile:some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Text("Stats Editor").font(.headline);Spacer()
                if m.statsLoading || m.statsWriting { ProgressView().controlSize(.small) }
                Button("Refresh") { Task { await m.refreshStats(); await m.readPlaytime(m.statsTitleID,force:true) } }
                    .font(.caption).disabled(m.statsLoading || m.statsWriting)
            }
            ForEach(m.statsRows) { row in
                Button { selectedStat=row } label: {
                    HStack(spacing:8) {
                        VStack(alignment:.leading,spacing:3) {
                            Text(row.definition.displayName).font(.subheadline.weight(.semibold)).multilineTextAlignment(.leading)
                            VStack(alignment:.leading,spacing:2) {
                                if let current=row.currentValue { Text("Current: " + current) }
                                if let submitted=row.pendingSubmittedValue { Text("Submitted: \(submitted), not confirmed by Xbox yet") }
                                if row.currentValue == nil && row.pendingSubmittedValue == nil { Text("Not confirmed") }
                                if let suggested=row.definition.suggestedValue, !suggested.isEmpty { Text("Suggested: " + suggested) }
                            }.font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                        }
                        Spacer(minLength:4)
                        Image(systemName:"chevron.right").font(.caption).foregroundStyle(.tertiary)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(m.busy || m.running || m.statsWriting)
                .accessibilityLabel("Edit " + row.definition.displayName)
                if row.id != m.statsRows.last?.id { Divider() }
            }
            if !m.statsStatus.isEmpty { Text(m.statsStatus).font(.caption).foregroundStyle(.secondary) }
        }.labsTile()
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
/// Edit one stat: enter a value, review old against new, then write. The
/// suggested value is shown as a hint only and is never filled in; a
/// submitted-but-unconfirmed value is prefilled.
struct StatEditSheet:View {
    @EnvironmentObject var m:MobileModel
    @Environment(\.dismiss) private var dismiss
    let row:StatEditorRow
    @State private var value:String
    @State private var confirming=false
    @State private var finished=false
    @State private var message=""
    init(row:StatEditorRow) {
        self.row=row
        // A submitted-but-unconfirmed value is prefilled so reopening the
        // editor shows what was sent instead of a blank field.
        _value=State(initialValue:row.pendingSubmittedValue ?? "")
    }
    private var typed:StatTypedValue? { try? StatTypedValue.parse(value,type:row.definition.type,current:row.currentValue ?? row.submittedValue) }
    var body:some View {
        NavigationStack {
            ScrollView {
                VStack(alignment:.leading,spacing:14) {
                    VStack(alignment:.leading,spacing:4) {
                        Text(row.definition.displayName).font(.headline)
                        if row.definition.displayName != row.definition.name { Text(row.definition.name).font(.caption).foregroundStyle(.secondary) }
                        if let current=row.currentValue { Text("Current: " + current).font(.subheadline).foregroundStyle(.secondary) }
                        if let submitted=row.pendingSubmittedValue { Text("Submitted: \(submitted), not confirmed by Xbox yet").font(.subheadline).foregroundStyle(.secondary) }
                        if row.currentValue == nil && row.pendingSubmittedValue == nil { Text("Current value not confirmed").font(.subheadline).foregroundStyle(.secondary) }
                        if let suggested=row.definition.suggestedValue, !suggested.isEmpty {
                            Text("Suggested: " + suggested).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    if finished {
                        Text(message).font(.subheadline)
                        Button("Done") { dismiss() }.frame(maxWidth:.infinity).buttonStyle(.borderedProminent).tint(Color(hex:"2E7D52"))
                    } else if confirming, let typed {
                        VStack(alignment:.leading,spacing:6) {
                            Text("Review before writing").font(.subheadline.weight(.semibold))
                            HStack { Text("Current");Spacer();Text(row.currentValue ?? "Not confirmed").foregroundStyle(.secondary) }
                            if let submitted=row.pendingSubmittedValue {
                                HStack { Text("Submitted");Spacer();Text(submitted).foregroundStyle(.secondary) }
                            }
                            HStack { Text("New");Spacer();Text(typed.display).fontWeight(.semibold) }
                        }.font(.subheadline)
                        if !message.isEmpty { Text(message).font(.caption).foregroundStyle(.secondary) }
                        Button(m.statsWriting ? "Writing" : "Write stat") {
                            Task {
                                let accepted=await m.writeStat(row,input:value)
                                message=m.statsStatus
                                if accepted { finished=true }
                            }
                        }.frame(maxWidth:.infinity).buttonStyle(.borderedProminent).tint(Color(hex:"2E7D52"))
                        .disabled(m.statsWriting || m.busy || m.running)
                        Button("Back") { confirming=false;message="" }.frame(maxWidth:.infinity).disabled(m.statsWriting)
                    } else {
                        if row.definition.type == .boolean {
                            HStack(spacing:10) {
                                ForEach(["true","false"],id:\.self) { option in
                                    Button(option == "true" ? "True" : "False") { value=option }
                                        .frame(maxWidth:.infinity)
                                        .buttonStyle(.bordered)
                                        .tint(value == option ? Color(hex:"2E7D52") : Color.secondary)
                                }
                            }
                        } else {
                            TextField("New value",text:$value)
                                .keyboardType(row.definition.type == .integer ? .numbersAndPunctuation : row.definition.type == .double ? .decimalPad : .default)
                                .textInputAutocapitalization(.never).autocorrectionDisabled()
                                .padding(.horizontal,10).padding(.vertical,10)
                                .background(.quaternary,in:RoundedRectangle(cornerRadius:10))
                                .accessibilityLabel("New value for " + row.definition.displayName)
                        }
                        if !message.isEmpty { Text(message).font(.caption).foregroundStyle(.secondary) }
                        Button("Review") {
                            do { _=try StatTypedValue.parse(value,type:row.definition.type,current:row.currentValue ?? row.submittedValue);message="";confirming=true }
                            catch { message=error.localizedDescription }
                        }.frame(maxWidth:.infinity).buttonStyle(.borderedProminent).tint(Color(hex:"2E7D52"))
                        .disabled(value.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                    }
                }.padding(16).frame(maxWidth:560).frame(maxWidth:.infinity)
            }.labsPage().navigationTitle("Stats Editor").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement:.cancellationAction) { Button("Close") { dismiss() }.disabled(m.statsWriting) } }
        }.presentationDetents([.medium,.large])
    }
}
