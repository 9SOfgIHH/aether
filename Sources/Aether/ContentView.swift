import SwiftUI

/// Bereiche der Seitenleiste.
enum SidebarItem: Hashable {
    case library
    case launchers
    case bottle(Bottle.ID)
}

struct ContentView: View {
    @Environment(BottleStore.self) private var store
    @State private var sidebar: SidebarItem? = .library
    @State private var showingNewBottle = false
    @State private var newBottleName = ""

    var body: some View {
        NavigationSplitView {
            List(selection: $sidebar) {
                BrandHeader()
                    .listRowSeparator(.hidden)
                    .selectionDisabled()

                Section("Spielen") {
                    Label("Bibliothek", systemImage: "square.grid.2x2.fill")
                        .badge(gameCount)
                        .tag(SidebarItem.library)
                    Label("Launcher", systemImage: "gamecontroller.fill")
                        .tag(SidebarItem.launchers)
                }

                Section("Flaschen") {
                    ForEach(store.bottles) { bottle in
                        Label(bottle.name, systemImage: bottleSymbol(bottle))
                            .badge(bottle.programs.count)
                            .tag(SidebarItem.bottle(bottle.id))
                    }
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 210, ideal: 240)
            .safeAreaInset(edge: .bottom) {
                VStack(alignment: .leading, spacing: 10) {
                    ControllerStatusView()
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                    Divider()
                    HStack {
                        SettingsLink {
                            Label("Einstellungen", systemImage: "gearshape")
                        }
                        .buttonStyle(.borderless)
                        Spacer()
                        Button {
                            newBottleName = ""
                            showingNewBottle = true
                        } label: {
                            Image(systemName: "plus")
                        }
                        .buttonStyle(.borderless)
                        .help("Neue Flasche anlegen")
                    }
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }
        } detail: {
            VStack(spacing: 0) {
                if !store.engineInstalled || !store.rosettaInstalled {
                    EngineBanner()
                }
                detail
            }
        }
        .tint(Theme.violet)
        .onChange(of: sidebar) { _, item in
            if case .bottle(let id) = item { store.selection = id }
        }
        .alert("Neue Flasche", isPresented: $showingNewBottle) {
            TextField("Name, z.B. Spiele", text: $newBottleName)
            Button("Anlegen") {
                let bottle = store.createBottle(named: newBottleName)
                sidebar = .bottle(bottle.id)
            }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("Jede Flasche ist eine eigene kleine Windows-Welt.")
        }
        .alert(
            "Hoppla",
            isPresented: Binding(
                get: { store.lastError != nil },
                set: { if !$0 { store.lastError = nil } }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(store.lastError ?? "")
        }
        .alert(
            "Erledigt",
            isPresented: Binding(
                get: { store.notice != nil },
                set: { if !$0 { store.notice = nil } }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(store.notice ?? "")
        }
        .sheet(item: Binding(
            get: { store.gptkRequest },
            set: { if $0 == nil { store.dismissGPTKRequest(tryAnyway: false) } }
        )) { request in
            GPTKSheet(request: request) { store.dismissGPTKRequest(tryAnyway: false) }
                .environment(store)
        }
        .onAppear { store.refreshEngineStatus() }
    }

    @ViewBuilder
    private var detail: some View {
        switch sidebar {
        case .launchers:
            LaunchersView()
        case .bottle(let id) where store.bottle(id) != nil:
            BottleDetailView(bottleID: id).id(id)
        default:
            LibraryView(onShowLaunchers: { sidebar = .launchers })
        }
    }

    private var gameCount: Int {
        store.steamGames.values.reduce(0) { $0 + $1.count }
    }

    private func bottleSymbol(_ bottle: Bottle) -> String {
        if bottle.name == Launcher.steam.bottleName { return "cloud.fill" }
        if bottle.name == Launcher.epic.bottleName { return "bolt.shield.fill" }
        return "shippingbox.fill"
    }
}
