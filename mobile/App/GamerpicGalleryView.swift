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
                    GamerpicGridView(title: title)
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
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search games")
        .onAppear { m.loadGamerpicCatalog() }
    }
}

private struct GamerpicGridView: View {
    @EnvironmentObject var m: MobileModel
    let title: GamerpicTitle
    @State private var pending: String?
    private let columns = [GridItem(.adaptive(minimum: 72), spacing: 12)]
    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(title.pics, id: \.self) { pic in
                    Button { pending = pic } label: {
                        GameArt(url: Xbox360Gamerpic.imageURL(titleID: title.title, picID: pic), size: 72)
                    }.buttonStyle(.plain)
                }
            }.padding()
        }
        .navigationTitle(title.name)
        .sheet(isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } })) {
            if let pic = pending {
                VStack(spacing: 20) {
                    GameArt(url: Xbox360Gamerpic.imageURL(titleID: title.title, picID: pic), size: 160)
                    Text("Set as your gamerpic?").font(.title3.weight(.semibold))
                    Text("\(title.name) — this becomes your profile picture on every Xbox surface. Undo it any time by choosing a picture in the Xbox app.")
                        .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Button("Set Gamerpic") {
                        Task { await m.setXbox360Gamerpic(titleID: title.title, picID: pic) }
                        pending = nil
                    }.buttonStyle(.borderedProminent).controlSize(.large)
                    Button("Cancel", role: .cancel) { pending = nil }
                }
                .padding(24)
                .presentationDetents([.medium])
            }
        }
    }
}
