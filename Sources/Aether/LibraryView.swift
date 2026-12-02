import AppKit
import SwiftUI

/// Bereits geladene Cover (auch für das Vorschaubild).
@MainActor
enum CoverCache {
    static var images: [String: NSImage] = [:]
}

/// Ein Spiel samt Flasche, für die Bibliothek.
struct LibraryEntry: Identifiable, Hashable {
    let game: SteamGame
    let bottleID: Bottle.ID
    var id: String { "\(bottleID.uuidString)-\(game.appID)" }
}

/// Spiele-Bibliothek: Raster großer Karten mit den Steam-Covern.
struct LibraryView: View {
    @Environment(BottleStore.self) private var store
    @Environment(\.colorScheme) private var scheme
    var onShowLaunchers: () -> Void = {}
    /// Für das Vorschaubild: ohne Scrollen und ohne „lazy“ Raster (ImageRenderer zeichnet die nicht).
    var staticLayout = false

    @State private var running: Set<String> = []
    @State private var deleting: LibraryEntry?

    private var entries: [LibraryEntry] {
        store.bottles.flatMap { bottle in
            (store.steamGames[bottle.id] ?? []).map { LibraryEntry(game: $0, bottleID: bottle.id) }
        }
        .sorted { $0.game.name.localizedCaseInsensitiveCompare($1.game.name) == .orderedAscending }
    }

    var body: some View {
        Group {
            if staticLayout {
                content.frame(maxHeight: .infinity, alignment: .top)
            } else {
                ScrollView { content }
            }
        }
        .background(Theme.canvas(scheme))
        .navigationTitle("Bibliothek")
        .sheet(item: $deleting) { entry in DeleteGameSheet(entry: entry) }
        .task { await watchRunningGames() }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 22) {
            header
            let busy = entries.map(\.game).filter(\.isBusy)
            if !busy.isEmpty { DownloadsBanner(games: busy) }
            if entries.isEmpty {
                emptyState
            } else if staticLayout {
                let rows = stride(from: 0, to: entries.count, by: 4).map { Array(entries[$0..<min($0 + 4, entries.count)]) }
                VStack(alignment: .leading, spacing: 24) {
                    ForEach(rows.indices, id: \.self) { row in
                        HStack(alignment: .top, spacing: 20) {
                            ForEach(rows[row]) { entry in
                                GameCard(entry: entry, isRunning: running.contains(entry.id), previewHover: entry == entries.first)
                                    .frame(width: 196)
                            }
                        }
                    }
                }
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 168, maximum: 220), spacing: 20)], spacing: 24) {
                    ForEach(entries) { entry in
                        GameCard(entry: entry, isRunning: running.contains(entry.id), onDelete: { deleting = entry })
                    }
                }
            }
        }
        .padding(28)
    }

    private var header: some View {
        HStack(alignment: .lastTextBaseline) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Bibliothek")
                    .font(Theme.rounded(34, .heavy))
                Text(entries.isEmpty ? "Noch keine Spiele" : "\(entries.count) Spiel\(entries.count == 1 ? "" : "e")")
                    .font(Theme.rounded(14, .medium))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if let free = store.freeDiskSpace { DiskSpacePill(bytes: free) }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "gamecontroller")
                .font(.system(size: 46, weight: .light))
                .foregroundStyle(Theme.brandGradient)
            Text("Deine Spiele erscheinen hier")
                .font(Theme.rounded(20, .bold))
            Text("Installiere Steam und lade Spiele herunter – Aether zeigt sie automatisch an und legt für jedes eine Mac-App an.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 420)
            Button("Zu den Launchern", action: onShowLaunchers)
                .buttonStyle(BrandButtonStyle())
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 60)
        .card(cornerRadius: 22)
    }

    /// Prüft alle paar Sekunden, welche Spiele gerade laufen.
    private func watchRunningGames() async {
        while !Task.isCancelled {
            let snapshot = store.bottles.map { ($0.id, $0.prefixURL, store.steamGames[$0.id] ?? []) }
            let found = await Task.detached { () -> Set<String> in
                var ids: Set<String> = []
                for (bottleID, prefix, games) in snapshot where !games.isEmpty {
                    let commands = BottleProcesses.list(prefix: prefix).map { $0.commandLine.lowercased() }
                    for game in games {
                        let marker = "\\common\\\(game.installDir.lowercased())\\"
                        if commands.contains(where: { $0.contains(marker) }) {
                            ids.insert("\(bottleID.uuidString)-\(game.appID)")
                        }
                    }
                }
                return ids
            }.value
            if found != running { running = found }
            try? await Task.sleep(for: .seconds(4))
        }
    }
}

/// Große Spielekarte mit Cover, Hover-Effekt und „Spielen“-Knopf.
struct GameCard: View {
    @Environment(BottleStore.self) private var store
    let entry: LibraryEntry
    let isRunning: Bool
    var onDelete: () -> Void = {}
    /// Nur fürs Vorschaubild: Karte so zeigen, als läge die Maus darauf.
    var previewHover = false

    @State private var hoveringState = false
    @State private var reporting = false
    private var hovering: Bool { hoveringState || previewHover }
    @State private var cover: NSImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Festes Hochformat 2:3; Bild, Verlauf und Knopf liegen darüber (keine eigene Höhe).
            Color.clear
                .aspectRatio(2 / 3, contentMode: .fit)
                .overlay { artwork }
                .overlay {
                    LinearGradient(colors: [.clear, .black.opacity(hovering ? 0.75 : 0.0)],
                                   startPoint: .center, endPoint: .bottom)
                        .allowsHitTesting(false)
                }
                .overlay(alignment: .bottom) { cardAction }
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(alignment: .topLeading) {
                if isRunning { StatusPill(text: "Läuft", color: .green).padding(10) }
            }
            .overlay(alignment: .topTrailing) {
                if let compat = store.compatibility.entry(steamAppID: entry.game.appID), !isRunning || hovering {
                    CompatibilityBadge(entry: compat, compact: true).padding(10)
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(hovering ? Theme.violet : Color.white.opacity(0.08), lineWidth: hovering ? 2 : 1)
            )
            .shadow(color: hovering ? Theme.violet.opacity(0.5) : .black.opacity(0.25), radius: hovering ? 18 : 8, y: hovering ? 10 : 4)
            .scaleEffect(hovering ? 1.03 : 1)

            VStack(alignment: .leading, spacing: 2) {
                Text(entry.game.name)
                    .font(Theme.rounded(14, .semibold))
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 11, design: .rounded))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 2)
        }
        .animation(.spring(duration: 0.25), value: hovering)
        .onHover { hoveringState = $0 }
        .contextMenu {
            if entry.game.isInstalled {
                Button("Spielen") { store.runSteamGame(appID: entry.game.appID, in: entry.bottleID) }
                Button("Mac-App (neu) erstellen") { store.createGameApp(entry.game, in: entry.bottleID) }
            }
            Button("Kompatibilität melden …") { reporting = true }
            Divider()
            Button("Spiel löschen …", role: .destructive, action: onDelete)
                .disabled(store.deletingGames[entry.game.appID] != nil)
            Divider()
            Button("Spieleordner im Finder zeigen") {
                if let bottle = store.bottle(entry.bottleID), let folder = SteamLibrary.gameFolder(entry.game, in: bottle) {
                    NSWorkspace.shared.activateFileViewerSelecting([folder])
                }
            }
        }
        .task(id: entry.id) { await loadCover() }
        .sheet(isPresented: $reporting) {
            CompatibilityReportSheet(
                gameName: entry.game.name, steamAppID: entry.game.appID,
                graphics: store.bottle(entry.bottleID)?.graphics.label ?? "?",
                current: store.compatibility.entry(steamAppID: entry.game.appID))
        }
    }

    @ViewBuilder
    private var cardAction: some View {
        if let status = store.deletingGames[entry.game.appID] {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small).tint(.white)
                Text(status).font(.caption.weight(.semibold)).foregroundStyle(.white).lineLimit(2)
            }
            .padding(10)
            .frame(maxWidth: .infinity)
            .background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 10))
            .padding(10)
        } else if entry.game.isBusy {
            DownloadProgressView(game: entry.game, compact: true)
                .foregroundStyle(.white)
                .padding(12)
                .background(.black.opacity(0.62), in: RoundedRectangle(cornerRadius: 12))
                .padding(10)
        } else if entry.game.isInstalled {
            Button {
                store.runSteamGame(appID: entry.game.appID, in: entry.bottleID)
            } label: {
                Label(isRunning ? "Läuft" : "Spielen", systemImage: isRunning ? "checkmark" : "play.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(BrandButtonStyle())
            .disabled(isRunning)
            .padding(12)
            .opacity(hovering || isRunning ? 1 : 0)
            .offset(y: hovering || isRunning ? 0 : 8)
        }
    }

    private var subtitle: String {
        if entry.game.isBusy { return entry.game.phaseLabel }
        if !entry.game.isInstalled { return "Wird installiert" }
        if GameAppMaker.exists(for: entry.game, in: store.gameAppsFolder) { return "Steam · auch in Launchpad" }
        return "Steam"
    }

    @ViewBuilder
    private var artwork: some View {
        if let cover = cover ?? CoverCache.images[entry.id] {
            Image(nsImage: cover)
                .resizable()
                .aspectRatio(contentMode: .fill)
        } else {
            ZStack {
                Theme.brandGradient
                VStack(spacing: 10) {
                    Image(systemName: "gamecontroller.fill")
                        .font(.system(size: 34))
                    Text(entry.game.name)
                        .font(Theme.rounded(17, .heavy))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 12)
                }
                .foregroundStyle(.white.opacity(0.95))
            }
        }
    }

    private func loadCover() async {
        if let cached = CoverCache.images[entry.id] { cover = cached; return }
        guard let bottle = store.bottle(entry.bottleID) else { return }
        let appID = entry.game.appID
        let url = await Task.detached { SteamLibrary.artwork(for: appID, in: bottle) }.value
        guard let url else { return }
        // Winzige Icons (32 px) sehen als Cover schlecht aus – dann lieber den Verlauf zeigen.
        if let image = NSImage(contentsOf: url), image.size.width >= 150 {
            cover = image
            CoverCache.images[entry.id] = image
        }
    }
}
