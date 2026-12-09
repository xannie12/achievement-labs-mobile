import SwiftUI
import LabsMobileCore

/// Browsable gallery over the bundled Xbox 360 gamerpic catalog. The game
/// list comes from the bundled index; picture images stream from the
/// xboxgamer.pics archive host through the shared URL cache. Picking a
/// picture asks for confirmation, then points the profile at that tile —
/// nothing is uploaded and the user never leaves the app.
struct GamerpicGalleryView: View {
    @EnvironmentObject var m: MobileModel
    @State private var search = ""
    @State private var pending: PendingPick?
    private struct PendingPick: Identifiable {
        let title: GamerpicTitle
        let pic: String
        var id: String { title.title + "/" + pic }
    }
    private var filtered: [GamerpicTitle] {
        search.isEmpty ? m.gamerpicCatalog : m.gamerpicCatalog.filter { $0.name.localizedCaseInsensitiveContains(search) }
    }
    var body: some View {
        List {
            if !m.gamerpicStatus.isEmpty {
                Section { Text(m.gamerpicStatus).font(.caption).foregroundStyle(.secondary) }
            }
            if m.gamerpicCatalog.isEmpty {
                Section { Text("The bundled gamerpic catalog could not be loaded. The paste-a-link option on the previous screen still works.").font(.caption).foregroundStyle(.secondary) }
            }
            ForEach(filtered, id: \.title) { title in
                NavigationLink {
                    GamerpicGridView(title: title) { pic in pending = PendingPick(title: title, pic: pic) }
                } label: {
                    HStack(spacing: 12) {
                        if let first = title.pics.first { GameArt(url: Xbox360Gamerpic.imageURL(titleID: title.title, picID: first), size: 40) }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(title.name).font(.body)
                            Text("\(title.pics.count) pics").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .navigationTitle("360 Gamerpics")
        .searchable(text: $search, prompt: "Search games")
        .onAppear { m.loadGamerpicCatalog() }
        .confirmationDialog("Set as your gamerpic?", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }), titleVisibility: .visible) {
            Button("Set Gamerpic") {
                if let pick = pending { Task { await m.setXbox360Gamerpic(titleID: pick.title.title, picID: pick.pic) } }
                pending = nil
            }
            Button("Cancel", role: .cancel) { pending = nil }
        } message: {
            if let pick = pending { Text("\(pick.title.name) — this becomes your profile picture on every Xbox surface. Undo it any time by choosing a picture in the Xbox app.") }
        }
    }
}

private struct GamerpicGridView: View {
    let title: GamerpicTitle
    let onPick: (String) -> Void
    private let columns = [GridItem(.adaptive(minimum: 72), spacing: 12)]
    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(title.pics, id: \.self) { pic in
                    Button { onPick(pic) } label: {
                        GameArt(url: Xbox360Gamerpic.imageURL(titleID: title.title, picID: pic), size: 72)
                    }.buttonStyle(.plain)
                }
            }.padding()
        }
        .navigationTitle(title.name)
    }
}
