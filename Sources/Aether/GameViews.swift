import SwiftUI

/// Formatierungen für Downloads.
enum DownloadFormat {
    static func bytes(_ value: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
    }

    static func speed(_ bytesPerSecond: Double) -> String {
        bytes(Int64(bytesPerSecond)) + "/s"
    }

    static func remaining(_ seconds: TimeInterval) -> String {
        if seconds < 60 { return "noch unter 1 Min." }
        let minutes = Int((seconds / 60).rounded())
        if minutes < 60 { return "noch ca. \(minutes) Min." }
        return "noch ca. \(minutes / 60) Std. \(minutes % 60) Min."
    }

    /// „1,2 GB von 7,6 GB · 8,4 MB/s · noch ca. 12 Min.“
    static func detail(_ game: SteamGame, stats: BottleStore.DownloadStats?) -> String {
        var parts: [String] = []
        let installing = game.phase == .installing
        let done = installing ? game.bytesStaged : game.bytesDownloaded
        let total = installing ? game.bytesToStage : game.bytesToDownload
        if total > 0 { parts.append("\(bytes(done)) von \(bytes(total))") }
        if let stats, stats.bytesPerSecond > 1024 { parts.append(speed(stats.bytesPerSecond)) }
        if let seconds = stats?.remaining { parts.append(remaining(seconds)) }
        return parts.joined(separator: " · ")
    }
}

/// Fortschritt eines ladenden/aktualisierenden Spiels (auf der Karte und im Banner).
struct DownloadProgressView: View {
    @Environment(BottleStore.self) private var store
    let game: SteamGame
    var compact = false

    var body: some View {
        let stats = store.downloadStats[game.appID]
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 11, weight: .bold))
                Text(game.phaseLabel).font(.system(size: compact ? 11 : 12, weight: .semibold, design: .rounded))
                Spacer(minLength: 4)
                if let progress = game.phaseProgress {
                    Text("\(Int(progress * 100)) %").font(.system(size: compact ? 11 : 12, weight: .bold, design: .rounded)).monospacedDigit()
                }
            }
            if let progress = game.phaseProgress {
                ProgressView(value: progress).tint(game.phase == .paused ? .orange : Theme.glow)
            } else {
                ProgressView().progressViewStyle(.linear).tint(Theme.glow)
            }
            let detail = DownloadFormat.detail(game, stats: stats)
            if !detail.isEmpty {
                Text(detail).font(.system(size: compact ? 10 : 11, design: .rounded)).monospacedDigit()
                    .foregroundStyle(compact ? .white.opacity(0.85) : .secondary)
                    .lineLimit(compact ? 2 : 1)
            }
        }
    }

    private var icon: String {
        switch game.phase {
        case .paused: "pause.fill"
        case .installing: "shippingbox.fill"
        case .queued: "clock.fill"
        case .validating: "checkmark.shield.fill"
        case .uninstalling: "trash.fill"
        default: "arrow.down.circle.fill"
        }
    }
}

/// Banner oben in der Bibliothek, solange Steam etwas lädt.
struct DownloadsBanner: View {
    @Environment(BottleStore.self) private var store
    let games: [SteamGame]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(games.count == 1 ? "Steam lädt gerade" : "Steam lädt gerade \(games.count) Spiele",
                  systemImage: "arrow.down.circle.fill")
                .font(Theme.rounded(15, .bold))
                .foregroundStyle(Theme.brandGradient)
            ForEach(games) { game in
                VStack(alignment: .leading, spacing: 4) {
                    Text(game.name).font(Theme.rounded(13, .semibold))
                    DownloadProgressView(game: game)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(cornerRadius: 18, highlighted: true)
    }
}

/// Bestätigungsdialog „Spiel löschen“ mit allem, was entfernt wird.
struct DeleteGameSheet: View {
    @Environment(BottleStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let entry: LibraryEntry

    @State private var plan: RemovalPlan?
    @State private var includeSaves = false
    @State private var steamRunning = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.red.gradient).frame(width: 52, height: 52)
                    Image(systemName: "trash.fill").font(.system(size: 22, weight: .semibold)).foregroundStyle(.white)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("„\(entry.game.name)“ löschen?").font(Theme.rounded(20, .heavy))
                    Text("Wird endgültig entfernt – nicht in den Papierkorb.").font(.callout).foregroundStyle(.secondary)
                }
            }

            if let plan {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        group("Wird gelöscht", plan.items)
                        Toggle(isOn: $includeSaves) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Spielstände und Einstellungen auch löschen").font(.system(size: 13, weight: .semibold))
                                Text(plan.saveItems.isEmpty
                                     ? "Keine Spielstand-Ordner gefunden, die eindeutig zu diesem Spiel gehören."
                                     : "Spielstände sind danach weg – außer das Spiel nutzt die Steam Cloud.")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .toggleStyle(.checkbox)
                        .disabled(plan.saveItems.isEmpty)
                        if includeSaves { group("Spielstände", plan.saveItems) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 260)

                if steamRunning {
                    Label("Steam läuft: Steam deinstalliert das Spiel und fragt dich dort noch einmal. Danach räumt Aether die Reste weg.",
                          systemImage: "info.circle")
                        .font(.caption).foregroundStyle(.secondary)
                }

                HStack {
                    Text("Wird frei: \(DownloadFormat.bytes(plan.bytes(includingSaves: includeSaves)))")
                        .font(Theme.rounded(14, .bold))
                    Spacer()
                    Button("Abbrechen", role: .cancel) { dismiss() }
                        .keyboardShortcut(.cancelAction)
                    Button(role: .destructive) {
                        store.deleteGame(entry.game, in: entry.bottleID, includingSaves: includeSaves)
                        dismiss()
                    } label: {
                        Label("Endgültig löschen", systemImage: "trash")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                }
            } else {
                HStack { ProgressView().controlSize(.small); Text("Ermittle, was gelöscht wird …").foregroundStyle(.secondary) }
                    .frame(maxWidth: .infinity, minHeight: 120)
            }
        }
        .padding(24)
        .frame(width: 520)
        .task {
            guard let bottle = store.bottle(entry.bottleID) else { return }
            let game = entry.game
            steamRunning = BottleProcesses.isRunning(exeName: "steam.exe", prefix: bottle.prefixURL)
            plan = await Task.detached { GameRemover.plan(for: game, in: bottle) }.value
        }
    }

    private func group(_ title: String, _ items: [RemovalPlan.Item]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title.uppercased()).font(.caption.bold()).foregroundStyle(.secondary)
            ForEach(items) { item in
                HStack(alignment: .firstTextBaseline) {
                    Image(systemName: symbol(item.kind)).foregroundStyle(Theme.violet).frame(width: 18)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.label).font(.system(size: 12, weight: .medium))
                        if item.kind == .saves || item.kind == .game {
                            Text(item.url.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                                .font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        }
                    }
                    Spacer()
                    Text(DownloadFormat.bytes(item.bytes)).font(.system(size: 11, design: .rounded)).foregroundStyle(.secondary).monospacedDigit()
                }
            }
        }
        .padding(12)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
    }

    private func symbol(_ kind: RemovalPlan.Kind) -> String {
        switch kind {
        case .game: "gamecontroller.fill"
        case .steam: "doc.fill"
        case .aether: "app.fill"
        case .saves: "externaldrive.fill"
        }
    }
}
