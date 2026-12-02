import Foundation

/// Was beim Löschen eines Spiels entfernt wird – mit Größen, damit der Dialog es zeigen kann.
struct RemovalPlan {
    enum Kind: String {
        case game = "Spiel"
        case steam = "Steam-Daten"
        case aether = "Aether"
        case saves = "Spielstände & Einstellungen"
    }

    struct Item: Identifiable, Hashable {
        let url: URL
        let label: String
        let kind: Kind
        let bytes: Int64
        var id: String { url.path }
    }

    let game: SteamGame
    var items: [Item]        // wird immer gelöscht
    var saveItems: [Item]    // nur mit Häkchen

    func bytes(includingSaves: Bool) -> Int64 {
        (items + (includingSaves ? saveItems : [])).reduce(0) { $0 + $1.bytes }
    }
}

/// Löscht Spiele ohne Reste: Spielordner, Steam-Verwaltungsdaten, Aethers eigene Dateien und auf
/// Wunsch Spielstände. Endgültig (kein Papierkorb) – deshalb gibt es vorher den Dialog.
enum GameRemover {
    /// Plan erstellen. `steamWillUninstall`: Steam räumt Spielordner/Manifest selbst auf (läuft gerade).
    static func plan(for game: SteamGame, in bottle: Bottle) -> RemovalPlan {
        let fm = FileManager.default
        var items: [RemovalPlan.Item] = []
        func add(_ url: URL, _ label: String, _ kind: RemovalPlan.Kind) {
            guard fm.fileExists(atPath: url.path), !items.contains(where: { $0.url == url }) else { return }
            items.append(.init(url: url, label: label, kind: kind, bytes: SteamLibrary.folderSize(url)))
        }

        // Spiel und Steams Verwaltungsdaten – in allen Bibliotheksordnern
        for library in SteamLibrary.libraryFolders(in: bottle) {
            add(library.appendingPathComponent("common/\(game.installDir)", isDirectory: true), "Spielordner", .game)
            add(library.appendingPathComponent("appmanifest_\(game.appID).acf"), "Steam-Eintrag", .steam)
            add(library.appendingPathComponent("downloading/\(game.appID)", isDirectory: true), "Unfertiger Download", .steam)
            add(library.appendingPathComponent("temp/\(game.appID)", isDirectory: true), "Temporäre Dateien", .steam)
            add(library.appendingPathComponent("shadercache/\(game.appID)", isDirectory: true), "Shader-Cache", .steam)
            add(library.appendingPathComponent("workshop/appworkshop_\(game.appID).acf"), "Workshop-Eintrag", .steam)
            add(library.appendingPathComponent("workshop/content/\(game.appID)", isDirectory: true), "Workshop-Inhalte", .steam)
            add(library.appendingPathComponent("workshop/downloads/\(game.appID)", isDirectory: true), "Workshop-Downloads", .steam)
        }

        // Verknüpfungen in der Flasche (Desktop, Startmenü), die auf dieses Spiel zeigen
        for shortcut in shortcuts(for: game, in: bottle) { add(shortcut, "Verknüpfung „\(shortcut.deletingPathExtension().lastPathComponent)“", .aether) }

        // Aethers Mac-Apps (beide möglichen Ordner)
        for folder in [GameAppMaker.userFolder, GameAppMaker.systemFolder] {
            for app in GameAppMaker.existingApps(in: folder)
            where app.appID == game.appID && app.bottleID == bottle.id.uuidString {
                add(app.app, "Mac-App „\(app.app.deletingPathExtension().lastPathComponent)“", .aether)
            }
        }

        let saves = saveFolders(for: game, in: bottle).map {
            RemovalPlan.Item(url: $0, label: displayPath($0, in: bottle), kind: .saves, bytes: SteamLibrary.folderSize($0))
        }
        return RemovalPlan(game: game, items: items, saveItems: saves)
    }

    /// Führt den Plan aus. Gibt freigewordene Bytes und Fehlermeldungen zurück.
    static func execute(_ plan: RemovalPlan, includingSaves: Bool) -> (freed: Int64, errors: [String]) {
        let fm = FileManager.default
        var freed: Int64 = 0
        var errors: [String] = []
        for item in plan.items + (includingSaves ? plan.saveItems : []) where fm.fileExists(atPath: item.url.path) {
            do {
                try fm.removeItem(at: item.url)   // endgültig, kein Papierkorb
                freed += item.bytes
                // Leeren Hersteller-Ordner (…/LocalLow/<Studio>/<Spiel>) ebenfalls entfernen.
                let parent = item.url.deletingLastPathComponent()
                let roots: Set<String> = ["Local", "LocalLow", "Roaming", "My Games", "Documents", "Saved Games"]
                if item.kind == .saves, !roots.contains(parent.lastPathComponent),
                   (try? fm.contentsOfDirectory(atPath: parent.path))?.isEmpty == true {
                    try? fm.removeItem(at: parent)
                }
            } catch {
                errors.append("\(item.label): \(error.localizedDescription)")
            }
        }
        return (freed, errors)
    }

    // MARK: - Suche

    /// Vergleichsform: nur Buchstaben/Ziffern, klein (z.B. „Bus Manager 26“ → „busmanager26“).
    static func normalized(_ name: String) -> String {
        name.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) && $0.isASCII }
            .map(String.init).joined()
    }

    /// Spielstand-/Einstellungsordner, die eindeutig zum Spiel gehören (Name stimmt exakt überein).
    static func saveFolders(for game: SteamGame, in bottle: Bottle) -> [URL] {
        let fm = FileManager.default
        let wanted = Set([normalized(game.name), normalized(game.installDir)].filter { $0.count >= 4 })
        guard !wanted.isEmpty else { return [] }
        let blocked: Set<String> = ["steam", "microsoft", "valve", "temp", "packages", "crashdumps", "wine"]

        var result: [URL] = []
        let users = bottle.driveC.appendingPathComponent("users", isDirectory: true)
        for user in (try? fm.contentsOfDirectory(at: users, includingPropertiesForKeys: nil)) ?? [] {
            let roots = ["AppData/Local", "AppData/LocalLow", "AppData/Roaming",
                         "Documents/My Games", "Documents", "Saved Games"].map { user.appendingPathComponent($0, isDirectory: true) }
            for root in roots {
                // Ebene 1 (…/Spiel) und Ebene 2 (…/Hersteller/Spiel)
                for level1 in (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [] {
                    let n1 = normalized(level1.lastPathComponent)
                    if blocked.contains(n1) { continue }
                    if wanted.contains(n1) { result.append(level1); continue }
                    guard root.lastPathComponent != "Documents" else { continue }
                    for level2 in (try? fm.contentsOfDirectory(at: level1, includingPropertiesForKeys: nil)) ?? []
                    where wanted.contains(normalized(level2.lastPathComponent)) {
                        result.append(level2)
                    }
                }
            }
        }
        return result.filter { url in
            var isDir: ObjCBool = false
            return fm.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
        }
    }

    /// .url/.lnk-Dateien in der Flasche, die auf steam://rungameid/<appid> zeigen oder so heißen wie das Spiel.
    static func shortcuts(for game: SteamGame, in bottle: Bottle) -> [URL] {
        let fm = FileManager.default
        var folders: [URL] = [bottle.driveC.appendingPathComponent("ProgramData/Microsoft/Windows/Start Menu/Programs", isDirectory: true)]
        let users = bottle.driveC.appendingPathComponent("users", isDirectory: true)
        for user in (try? fm.contentsOfDirectory(at: users, includingPropertiesForKeys: nil)) ?? [] {
            folders.append(user.appendingPathComponent("Desktop", isDirectory: true))
            folders.append(user.appendingPathComponent("AppData/Roaming/Microsoft/Windows/Start Menu/Programs", isDirectory: true))
        }
        let name = normalized(game.name)
        var result: [URL] = []
        for folder in folders {
            guard let walker = fm.enumerator(at: folder, includingPropertiesForKeys: nil) else { continue }
            for case let file as URL in walker where ["url", "lnk"].contains(file.pathExtension.lowercased()) {
                let content = (try? String(contentsOf: file, encoding: .utf8)) ?? (try? String(contentsOf: file, encoding: .isoLatin1)) ?? ""
                if content.contains("rungameid/\(game.appID)") || normalized(file.deletingPathExtension().lastPathComponent) == name {
                    result.append(file)
                }
            }
        }
        return result
    }

    /// „…/drive_c/users/arved/AppData/Roaming/bus-manager-26“ → „C:\users\arved\AppData\Roaming\bus-manager-26“
    static func displayPath(_ url: URL, in bottle: Bottle) -> String {
        let base = bottle.driveC.path
        guard url.path.hasPrefix(base) else { return url.path }
        return "C:" + url.path.dropFirst(base.count).replacingOccurrences(of: "/", with: "\\")
    }
}
