import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct BottleDetailView: View {
    @Environment(BottleStore.self) private var store
    @Environment(\.colorScheme) private var scheme
    let bottleID: Bottle.ID
    @State private var showingAdvanced = false
    @State private var showingLog = false

    @State private var isDropTargeted = false
    @State private var showingImporter = false
    @State private var confirmingDelete = false
    @State private var showingGPTK = false

    private var bottle: Bottle? { store.bottle(bottleID) }

    private static let windowsTypes: [UTType] = [
        UTType("com.microsoft.windows-executable"),
        UTType(filenameExtension: "exe"),
        UTType(filenameExtension: "msi"),
    ].compactMap { $0 }

    var body: some View {
        if let bottle {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    header(bottle)
                    gameList(bottle)
                    programList(bottle)
                    dropZone
                    advanced(bottle)
                    logSection
                }
                .padding(28)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Theme.canvas(scheme))
            .navigationTitle(bottle.name)
            .toolbar { toolbar(bottle) }
            .dropDestination(for: URL.self) { urls, _ in
                handleDrop(urls)
            } isTargeted: { isDropTargeted = $0 }
            .fileImporter(
                isPresented: $showingImporter,
                allowedContentTypes: Self.windowsTypes,
                allowsMultipleSelection: true
            ) { result in
                if case .success(let urls) = result {
                    urls.forEach { store.addProgram($0, to: bottleID) }
                }
            }
            .confirmationDialog(
                "„\(bottle.name)“ wirklich löschen?",
                isPresented: $confirmingDelete
            ) {
                Button("Flasche löschen", role: .destructive) {
                    store.deleteBottle(bottleID)
                }
            } message: {
                Text("Alles, was in dieser Flasche installiert wurde, wird gelöscht. Deine .exe-Dateien selbst bleiben erhalten.")
            }
        }
    }

    // MARK: - Teile

    private func header(_ bottle: Bottle) -> some View {
        HStack(alignment: .center, spacing: 16) {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Theme.brandGradient)
                    .frame(width: 60, height: 60)
                    .shadow(color: Theme.violet.opacity(0.5), radius: 12, y: 4)
                Image(systemName: "shippingbox.fill")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(.white)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(bottle.name)
                    .font(Theme.rounded(30, .heavy))
                Text(summary(bottle))
                    .font(Theme.rounded(13, .medium))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if let free = store.freeDiskSpace { DiskSpacePill(bytes: free) }
        }
    }

    private func summary(_ bottle: Bottle) -> String {
        let games = store.steamGames[bottle.id]?.count ?? 0
        var parts = ["\(bottle.programs.count) Programm\(bottle.programs.count == 1 ? "" : "e")"]
        if games > 0 { parts.append("\(games) Spiel\(games == 1 ? "" : "e")") }
        let metal = (bottle.graphics.usesDXMT && DXMTInstaller.isInstalled)
            || (bottle.graphics == .d3dMetal && D3DMetalInstaller.isInstalled)
        parts.append("Grafik: \(metal ? "Metal" : bottle.graphics == .wined3d ? "OpenGL" : "Standard")")
        return parts.joined(separator: " · ")
    }

    /// Technische Einstellungen, standardmäßig eingeklappt.
    private func advanced(_ bottle: Bottle) -> some View {
        DisclosureGroup(isExpanded: $showingAdvanced) {
            VStack(alignment: .leading, spacing: 14) {
                Picker("Grafik", selection: Binding(
                    get: { bottle.graphics },
                    set: { store.setGraphics($0, for: bottleID) }
                )) {
                    ForEach(GraphicsBackend.selectable) { backend in
                        Text(backend.label).tag(backend)
                    }
                }
                .frame(maxWidth: 420)
                dxmtStatus(bottle.graphics)
                d3dMetalStatus(bottle.graphics)
                HStack(spacing: 10) {
                    Button("Windows-Einstellungen") { store.runTool("winecfg", in: bottleID) }
                    Button("Registry-Editor") { store.runTool("regedit", in: bottleID) }
                    Button("Task-Manager") { store.runTool("taskmgr", in: bottleID) }
                    Button("C:-Laufwerk öffnen") {
                        try? FileManager.default.createDirectory(at: bottle.driveC, withIntermediateDirectories: true)
                        NSWorkspace.shared.open(bottle.driveC)
                    }
                }
                .buttonStyle(.bordered)
                HStack(spacing: 10) {
                    Button("Alle Programme beenden") { store.killAll(in: bottleID) }
                    Button("Flasche löschen …", role: .destructive) { confirmingDelete = true }
                }
                .buttonStyle(.bordered)
            }
            .padding(.top, 12)
        } label: {
            Label("Erweitert", systemImage: "slider.horizontal.3")
                .font(Theme.rounded(15, .semibold))
        }
        .padding(16)
        .card()
    }

    /// Protokoll der Engine, standardmäßig eingeklappt.
    private var logSection: some View {
        DisclosureGroup(isExpanded: $showingLog) {
            LogView()
                .frame(height: 240)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .padding(.top, 10)
        } label: {
            Label("Protokoll", systemImage: "text.alignleft")
                .font(Theme.rounded(15, .semibold))
        }
        .padding(16)
        .card()
    }

    /// Hinweis/Knopf, wenn Metal-Grafik gewählt, aber DXMT noch nicht geladen ist.
    @ViewBuilder
    private func dxmtStatus(_ graphics: GraphicsBackend) -> some View {
        switch store.dxmt.phase {
        case .downloading(let progress):
            ProgressView(value: progress) { Text("Lade Metal-Grafik … \(Int(progress * 100)) %").font(.caption) }
        case .installing:
            ProgressView("Richte Metal-Grafik ein …").controlSize(.small).font(.caption)
        default:
            if graphics.usesDXMT && !DXMTInstaller.isInstalled {
                Button("Metal-Grafik laden (DXMT, 17 MB)") { store.installDXMT() }
                    .help("Übersetzt DirectX 10/11 nach Metal – deutlich schneller als OpenGL. Open Source (MIT).")
                if case .failed(let message) = store.dxmt.phase {
                    Text(message).font(.caption).foregroundStyle(.red).lineLimit(2)
                }
            }
        }
    }

    /// DirectX 12 (D3DMetal aus Apples Game Porting Toolkit): Status und Knopf zum Einrichten.
    @ViewBuilder
    private func d3dMetalStatus(_ graphics: GraphicsBackend) -> some View {
        if graphics == .automatic || graphics == .d3dMetal {
            HStack(spacing: 8) {
                if D3DMetalInstaller.isInstalled {
                    Label("DirectX 12: D3DMetal \(D3DMetalInstaller.version ?? "") eingerichtet", systemImage: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("Aktualisieren …") { showingGPTK = true }
                        .buttonStyle(.link)
                        .font(.caption)
                } else {
                    Button("DirectX 12 einrichten (Apple GPTK) …") { showingGPTK = true }
                        .help("Für Spiele, die nur mit DirectX 12 laufen. Nutzt D3DMetal aus Apples Game Porting Toolkit.")
                }
            }
            .sheet(isPresented: $showingGPTK) {
                GPTKSheet(request: nil) { showingGPTK = false }
                    .environment(store)
            }
        }
    }

    private var dropZone: some View {
        VStack(spacing: 10) {
            Image(systemName: "sparkles")
                .font(.system(size: 34))
                .symbolEffect(.bounce, value: isDropTargeted)
            Text("Zieh eine .exe hier rein")
                .font(.headline)
            Button("Oder Datei auswählen …") { showingImporter = true }
                .buttonStyle(.link)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
        .background(
            RoundedRectangle(cornerRadius: 14)
                .fill(isDropTargeted ? Color.accentColor.opacity(0.15) : Color.secondary.opacity(0.06))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(
                    isDropTargeted ? Color.accentColor : Color.secondary.opacity(0.3),
                    style: StrokeStyle(lineWidth: 2, dash: [7, 5])
                )
        )
        .animation(.easeOut(duration: 0.15), value: isDropTargeted)
    }

    /// Installierte Steam-Spiele mit Start-Knopf und Mac-App.
    @ViewBuilder
    private func gameList(_ bottle: Bottle) -> some View {
        if let games = store.steamGames[bottle.id], !games.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Spiele").font(.title3.bold())
                    Spacer()
                    Button {
                        NSWorkspace.shared.open(store.gameAppsFolder)
                    } label: {
                        Label("Spiele-Apps im Finder", systemImage: "folder")
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                }
                ForEach(games) { game in
                    GameRow(game: game, bottleID: bottleID)
                }
            }
        }
    }

    @ViewBuilder
    private func programList(_ bottle: Bottle) -> some View {
        if !bottle.programs.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Programme")
                    .font(.title3.bold())
                ForEach(bottle.programs) { program in
                    ProgramRow(program: program, bottleID: bottleID)
                }
            }
        }
    }

    @ToolbarContentBuilder
    private func toolbar(_ bottle: Bottle) -> some ToolbarContent {
        ToolbarItem {
            Menu {
                Button("Windows-Einstellungen") { store.runTool("winecfg", in: bottleID) }
                Button("Registry-Editor") { store.runTool("regedit", in: bottleID) }
                Button("Task-Manager") { store.runTool("taskmgr", in: bottleID) }
                Divider()
                Button("C:-Laufwerk im Finder öffnen") {
                    try? FileManager.default.createDirectory(at: bottle.driveC, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(bottle.driveC)
                }
                Button("Alle Programme beenden") { store.killAll(in: bottleID) }
                Divider()
                Button("Flasche löschen …", role: .destructive) { confirmingDelete = true }
            } label: {
                Label("Werkzeuge", systemImage: "wrench.and.screwdriver")
            }
        }
    }

    private func handleDrop(_ urls: [URL]) -> Bool {
        let exes = urls.filter(BottleStore.isWindowsExecutable)
        guard !exes.isEmpty else {
            store.lastError = "Bitte eine .exe-, .msi- oder .bat-Datei reinziehen."
            return false
        }
        exes.forEach { store.addProgram($0, to: bottleID) }
        return true
    }
}

struct ProgramRow: View {
    @Environment(BottleStore.self) private var store
    let program: Program
    let bottleID: Bottle.ID

    var body: some View {
        let running = store.isRunning(program)

        HStack(spacing: 12) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: program.exePath))
                .resizable()
                .frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(program.name).font(.headline)
                    if let compat = store.compatibility.entry(exe: program.exeURL) {
                        CompatibilityBadge(entry: compat, compact: true)
                    }
                }
                Text(program.exePath)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            if running {
                ProgressView().controlSize(.small)
                Button("Stopp") { store.stop(program) }
            } else {
                Button {
                    store.run(program, in: bottleID)
                } label: {
                    Label("Start", systemImage: "play.fill")
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.06)))
        .contextMenu {
            Button("Im Finder zeigen") {
                NSWorkspace.shared.activateFileViewerSelecting([program.exeURL])
            }
            Toggle("Eigener Name in Menüleiste & Dock", isOn: Binding(
                get: { program.usesAppBundle },
                set: { store.setUseAppBundle($0, for: program.id, in: bottleID) }
            ))
            Button("Aus Flasche entfernen", role: .destructive) {
                store.removeProgram(program.id, from: bottleID)
            }
        }
    }
}

/// Eine Zeile in „Spiele“: Name, Status, Start-Knopf, Mac-App.
struct GameRow: View {
    @Environment(BottleStore.self) private var store
    let game: SteamGame
    let bottleID: Bottle.ID
    @State private var argumentText = ""
    @State private var reporting = false

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "gamecontroller.fill")
                .font(.title2)
                .foregroundStyle(.tint)
                .frame(width: 32)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(game.name).font(.headline)
                    if let compat = store.compatibility.entry(steamAppID: game.appID) {
                        CompatibilityBadge(entry: compat, compact: true)
                    }
                }
                if game.isInstalled {
                    Text(GameAppMaker.exists(for: game, in: store.gameAppsFolder)
                         ? "Mac-App in Launchpad vorhanden" : "Installiert")
                        .font(.caption).foregroundStyle(.secondary)
                } else if let progress = game.downloadProgress {
                    ProgressView(value: progress) {
                        Text("Wird von Steam geladen … \(Int(progress * 100)) %").font(.caption)
                    }
                    .frame(maxWidth: 260)
                } else {
                    Text("Wird installiert oder aktualisiert …").font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if game.isInstalled {
                TextField("Startargumente", text: $argumentText)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 130)
                    .help("Werden beim Start an das Spiel übergeben, z.B. -dx11")
                    .onSubmit { store.setGameArguments(argumentText, appID: game.appID, in: bottleID) }
                    .onAppear {
                        argumentText = store.gameArguments(appID: game.appID, in: bottleID).joined(separator: " ")
                    }
                Button("Mac-App erstellen") { store.createGameApp(game, in: bottleID) }
                    .buttonStyle(.borderless)
                Button("Melden …") { reporting = true }
                    .buttonStyle(.borderless)
                    .help("Wie läuft das Spiel? Deine Erfahrung hilft anderen.")
                Button {
                    store.runSteamGame(appID: game.appID, in: bottleID)
                } label: {
                    Label("Spielen", systemImage: "play.fill")
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.06)))
        .sheet(isPresented: $reporting) {
            CompatibilityReportSheet(
                gameName: game.name, steamAppID: game.appID,
                graphics: store.bottle(bottleID)?.graphics.label ?? "?",
                current: store.compatibility.entry(steamAppID: game.appID))
        }
    }
}
