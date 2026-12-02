import AppKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Ein in Windows-Steam installiertes Spiel (aus steamapps/appmanifest_<appid>.acf).
struct SteamGame: Identifiable, Hashable {
    let appID: String
    let name: String
    let installDir: String
    /// StateFlags 4 = fertig installiert (andere Werte: lädt, Update nötig, …).
    let isInstalled: Bool
    /// Fortschritt beim Herunterladen (0…1), falls bekannt.
    let downloadProgress: Double?
    var stateFlags: Int = 0
    var bytesDownloaded: Int64 = 0
    var bytesToDownload: Int64 = 0
    var bytesStaged: Int64 = 0
    var bytesToStage: Int64 = 0
    /// Steam hat das Spiel schon einmal komplett installiert (z.B. läuft nur ein Update).
    var hasInstallation = false

    var id: String { appID }

    /// Was Steam gerade mit dem Spiel macht (aus den StateFlags).
    enum Phase: Equatable {
        case installed, queued, preparing, downloading, installing, paused, validating, uninstalling
    }

    var phase: Phase {
        let f = stateFlags
        if f & 2048 != 0 { return .uninstalling }
        if f & 512 != 0 { return .paused }
        if f & 131072 != 0 { return .validating }
        if f & (2097152 | 4194304) != 0 { return .installing }      // Staging / Committing
        if f & 1048576 != 0 { return .downloading }
        if f & (524288 | 262144) != 0 { return .preparing }        // Platz reservieren / Dateien anlegen
        if f == 4 { return .installed }
        if f & (2 | 1024 | 256) != 0 { return bytesToDownload > 0 && bytesDownloaded > 0 ? .downloading : .queued }
        return isInstalled ? .installed : .queued
    }

    /// Läuft gerade ein Download/Update (auch pausiert)?
    var isBusy: Bool { phase != .installed }

    /// Ein Update eines bereits spielbaren Spiels (statt Erstinstallation).
    var isUpdate: Bool { isBusy && hasInstallation }

    var phaseLabel: String {
        switch phase {
        case .installed: "Installiert"
        case .queued: isUpdate ? "Update wartet" : "Wartet"
        case .preparing: "Wird vorbereitet"
        case .downloading: isUpdate ? "Update wird geladen" : "Wird geladen"
        case .installing: "Wird installiert"
        case .paused: "Pausiert"
        case .validating: "Wird überprüft"
        case .uninstalling: "Wird deinstalliert"
        }
    }

    /// Fortschritt der aktuellen Phase (0…1).
    var phaseProgress: Double? {
        switch phase {
        case .installing:
            return bytesToStage > 0 ? min(Double(bytesStaged) / Double(bytesToStage), 1) : nil
        default:
            return bytesToDownload > 0 ? min(Double(bytesDownloaded) / Double(bytesToDownload), 1) : nil
        }
    }
}

/// Liest die Steam-Bibliothek einer Flasche.
enum SteamLibrary {
    /// Voreinstellungen für Spiele, die auf dem Mac bestimmte Argumente brauchen.
    /// Train Sim World 7 startet sonst mit DirectX 12, das es unter der Aether Engine nicht gibt.
    static let defaultArguments: [String: [String]] = [
        "4678800": ["-dx11"],
    ]

    /// Interne Steam-Pakete, die keine Spiele sind.
    private static let ignoredAppIDs: Set<String> = ["228980"]   // Steamworks Common Redistributables

    static func steamRoot(in bottle: Bottle) -> URL? {
        let root = bottle.driveC.appendingPathComponent("Program Files (x86)/Steam", isDirectory: true)
        return FileManager.default.fileExists(atPath: root.appendingPathComponent("steam.exe").path) ? root : nil
    }

    /// Alle steamapps-Ordner (Hauptbibliothek + weitere aus libraryfolders.vdf).
    static func libraryFolders(in bottle: Bottle) -> [URL] {
        guard let root = steamRoot(in: bottle) else { return [] }
        var folders = [root.appendingPathComponent("steamapps", isDirectory: true)]
        let vdf = root.appendingPathComponent("steamapps/libraryfolders.vdf")
        if let text = try? String(contentsOf: vdf, encoding: .utf8) {
            for path in values(forKey: "path", in: text) {
                if let unix = unixPath(fromWindows: path, in: bottle) {
                    let apps = unix.appendingPathComponent("steamapps", isDirectory: true)
                    if !folders.contains(where: { $0.standardizedFileURL == apps.standardizedFileURL }) {
                        folders.append(apps)
                    }
                }
            }
        }
        return folders.filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    static func games(in bottle: Bottle) -> [SteamGame] {
        var result: [String: SteamGame] = [:]
        for folder in libraryFolders(in: bottle) {
            let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            for file in files where file.hasPrefix("appmanifest_") && file.hasSuffix(".acf") {
                guard let text = try? String(contentsOf: folder.appendingPathComponent(file), encoding: .utf8),
                      let appID = values(forKey: "appid", in: text).first,
                      !ignoredAppIDs.contains(appID),
                      let name = values(forKey: "name", in: text).first
                else { continue }
                let flags = Int(values(forKey: "StateFlags", in: text).first ?? "") ?? 0
                func number(_ key: String) -> Int64 { Int64(values(forKey: key, in: text).first ?? "") ?? 0 }
                let toDownload = number("BytesToDownload"), downloaded = number("BytesDownloaded")
                let installDir = values(forKey: "installdir", in: text).first ?? name
                var game = SteamGame(
                    appID: appID,
                    name: name,
                    installDir: installDir,
                    isInstalled: flags == 4,
                    downloadProgress: toDownload > 0 ? min(Double(downloaded) / Double(toDownload), 1) : nil)
                game.stateFlags = flags
                game.bytesDownloaded = downloaded
                game.bytesToDownload = toDownload
                game.bytesStaged = number("BytesToStage") > 0 ? number("BytesStaged") : 0
                game.bytesToStage = number("BytesToStage")
                game.hasInstallation = Int64(values(forKey: "SizeOnDisk", in: text).first ?? "") ?? 0 > 0
                    && flags & 4 != 0
                result[appID] = game
            }
        }
        return result.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Einfache VDF-Auswertung: alle Werte zu "key" "value".
    private static func values(forKey key: String, in text: String) -> [String] {
        let pattern = "\"" + NSRegularExpression.escapedPattern(for: key) + "\"\\s+\"((?:[^\"\\\\]|\\\\.)*)\""
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, range: range).compactMap { match in
            Range(match.range(at: 1), in: text).map {
                String(text[$0]).replacingOccurrences(of: "\\\\", with: "\\")
            }
        }
    }

    /// „C:\\Spiele“ → …/drive_c/Spiele
    private static func unixPath(fromWindows path: String, in bottle: Bottle) -> URL? {
        let normalized = path.replacingOccurrences(of: "\\", with: "/")
        guard normalized.lowercased().hasPrefix("c:/") else { return nil }
        return bottle.driveC.appendingPathComponent(String(normalized.dropFirst(3)), isDirectory: true)
    }

    /// Größe von steamapps/downloading/<appid> (dort legt Steam die Dateien während des Ladens ab).
    static func downloadingFolderSize(appID: String, in bottle: Bottle) -> Int64? {
        guard let root = steamRoot(in: bottle) else { return nil }
        let folder = root.appendingPathComponent("steamapps/downloading/\(appID)", isDirectory: true)
        guard FileManager.default.fileExists(atPath: folder.path) else { return nil }
        return folderSize(folder)
    }

    /// Belegter Platz eines Ordners (oder einer Datei) in Bytes.
    static func folderSize(_ url: URL) -> Int64 {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .isRegularFileKey]
        if !isDir.boolValue {
            let v = try? url.resourceValues(forKeys: Set(keys))
            return Int64(v?.totalFileAllocatedSize ?? v?.fileAllocatedSize ?? 0)
        }
        var total: Int64 = 0
        if let walker = fm.enumerator(at: url, includingPropertiesForKeys: keys, options: [], errorHandler: nil) {
            for case let file as URL in walker {
                let v = try? file.resourceValues(forKeys: Set(keys))
                if v?.isRegularFile == true { total += Int64(v?.totalFileAllocatedSize ?? v?.fileAllocatedSize ?? 0) }
            }
        }
        return total
    }

    // MARK: - Spiel-Engine erkennen

    enum GameEngine: String {
        case unity = "Unity", unreal = "Unreal Engine", chromium = "Electron/Chromium", godot = "Godot", unknown = ""
    }

    static func gameFolder(_ game: SteamGame, in bottle: Bottle) -> URL? {
        for library in libraryFolders(in: bottle) {
            let folder = library.appendingPathComponent("common/\(game.installDir)", isDirectory: true)
            if FileManager.default.fileExists(atPath: folder.path) { return folder }
        }
        return nil
    }

    /// Erkennt die Spiel-Engine an typischen Dateien im Spielordner.
    static func engine(of game: SteamGame, in bottle: Bottle) -> GameEngine {
        guard let folder = gameFolder(game, in: bottle) else { return .unknown }
        let fm = FileManager.default
        let top = (try? fm.contentsOfDirectory(atPath: folder.path)) ?? []
        if top.contains("UnityPlayer.dll") { return .unity }
        if top.contains("v8_context_snapshot.bin") { return .chromium }
        if top.contains("Engine") || top.contains(where: { $0.hasPrefix("WindowsNoEditor") || $0 == "Windows" }),
           fm.fileExists(atPath: folder.appendingPathComponent(top.first { $0.hasPrefix("WindowsNoEditor") } ?? "Engine").path) {
            // Unreal: <Spiel>/Engine/Binaries oder WindowsNoEditor/Engine/Binaries
            let paths = ["Engine/Binaries", "WindowsNoEditor/Engine/Binaries"]
            if paths.contains(where: { fm.fileExists(atPath: folder.appendingPathComponent($0).path) }) { return .unreal }
        }
        if top.contains(where: { $0.lowercased().hasSuffix(".pck") }) || top.contains(where: { $0.lowercased().contains("godot") }) {
            return .godot
        }
        return .unknown
    }

    /// Passendes Startargument, damit das Spiel DirectX 11 statt 12 nutzt (läuft über Metal).
    static func automaticArguments(for engine: GameEngine) -> [String] {
        switch engine {
        case .unity: ["-force-d3d11"]
        case .unreal: ["-dx11"]
        case .chromium, .godot, .unknown: []   // Electron: regelt die Engine selbst
        }
    }

    // MARK: - Steam-Startoptionen

    /// Trägt Startoptionen (Rechtsklick → Eigenschaften → Startoptionen in Steam) in localconfig.vdf
    /// aller Steam-Konten der Flasche ein. Nur aufrufen, wenn Steam NICHT läuft – Steam überschreibt
    /// die Datei beim Beenden.
    @discardableResult
    static func applyLaunchOptions(_ options: [String: [String]], in bottle: Bottle) -> Int {
        guard let root = steamRoot(in: bottle) else { return 0 }
        let userdata = root.appendingPathComponent("userdata", isDirectory: true)
        let accounts = (try? FileManager.default.contentsOfDirectory(atPath: userdata.path)) ?? []
        var changed = 0
        for account in accounts {
            let file = userdata.appendingPathComponent("\(account)/config/localconfig.vdf")
            guard var text = try? String(contentsOf: file, encoding: .utf8) else { continue }
            let original = text
            for (appID, args) in options where !args.isEmpty {
                text = setLaunchOptions(args.joined(separator: " "), appID: appID, in: text)
            }
            if text != original {
                try? FileManager.default.copyItem(at: file, to: file.appendingPathExtension("aether-backup"))
                if (try? text.write(to: file, atomically: true, encoding: .utf8)) != nil { changed += 1 }
            }
        }
        return changed
    }

    /// Setzt "LaunchOptions" im Block "<appid>" { … } (nur wenn der Block existiert).
    private static func setLaunchOptions(_ value: String, appID: String, in text: String) -> String {
        let escaped = value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        guard let header = try? NSRegularExpression(
            pattern: "^([\\t ]*)\"\(appID)\"[\\t ]*\\n[\\t ]*\\{[\\t ]*\\n", options: [.anchorsMatchLines]),
              let match = header.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range, in: text),
              let indentRange = Range(match.range(at: 1), in: text)
        else { return text }
        let indent = String(text[indentRange]) + "\t"
        // Ende des Blocks finden (Klammern zählen).
        var depth = 1
        var index = range.upperBound
        while index < text.endIndex, depth > 0 {
            if text[index] == "{" { depth += 1 } else if text[index] == "}" { depth -= 1 }
            if depth > 0 { index = text.index(after: index) }
        }
        let body = String(text[range.upperBound..<index])
        let line = "\(indent)\"LaunchOptions\"\t\t\"\(escaped)\"\n"
        if let existing = try? NSRegularExpression(pattern: "^[\\t ]*\"LaunchOptions\"[^\\n]*\\n", options: [.anchorsMatchLines]),
           let m = existing.firstMatch(in: body, range: NSRange(body.startIndex..., in: body)),
           let r = Range(m.range, in: body) {
            var newBody = body
            newBody.replaceSubrange(r, with: line)
            return text.replacingCharacters(in: range.upperBound..<index, with: newBody)
        }
        return text.replacingCharacters(in: range.upperBound..<range.upperBound, with: line)
    }

    // MARK: - Bilder aus Steams Cache

    /// Bestes Bild für ein App-Symbol: Cover (hochkant), sonst Kopfbild, sonst kleines Icon.
    static func artwork(for appID: String, in bottle: Bottle) -> URL? {
        guard let root = steamRoot(in: bottle) else { return nil }
        let cache = root.appendingPathComponent("appcache/librarycache", isDirectory: true)
        let fm = FileManager.default
        let folder = cache.appendingPathComponent(appID, isDirectory: true)
        // Neues Steam legt die Bilder in Unterordnern mit Hash-Namen ab (…/<hash>/library_capsule.jpg).
        var found: [String: URL] = [:]
        if let walker = fm.enumerator(at: folder, includingPropertiesForKeys: nil) {
            for case let url as URL in walker { found[url.lastPathComponent.lowercased()] = url }
        }
        for name in ["library_600x900_2x.jpg", "library_600x900.jpg", "library_capsule.jpg",
                     "header.jpg", "library_header.jpg"] {
            if let url = found[name] { return url }
        }
        for name in ["\(appID)_library_600x900.jpg", "\(appID)_header.jpg", "\(appID)_icon.jpg"] {
            let url = cache.appendingPathComponent(name)
            if fm.fileExists(atPath: url.path) { return url }
        }
        // Neues Steam: kleines Icon als <hash>.jpg im Ordner der App
        if let files = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) {
            return files.first { $0.pathExtension.lowercased() == "jpg" }
        }
        return nil
    }
}

/// Legt pro Spiel eine kleine Mac-App an, die Aether bittet, das Spiel zu starten.
/// So erscheinen Spiele in Launchpad, Spotlight und im Dock wie normale Mac-Apps.
enum GameAppMaker {
    static let userFolder = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Applications/Aether Games", isDirectory: true)
    static let systemFolder = URL(fileURLWithPath: "/Applications/Aether Games", isDirectory: true)

    /// Darf ohne Passwort nach /Applications geschrieben werden?
    static var canUseSystemFolder: Bool {
        FileManager.default.isWritableFile(atPath: "/Applications")
    }

    static func folder(useSystemFolder: Bool) -> URL {
        useSystemFolder && canUseSystemFolder ? systemFolder : userFolder
    }

    private static let markerName = "aether-game.txt"

    static func appURL(for game: SteamGame, in folder: URL) -> URL {
        let safe = game.name
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: " -")
        return folder.appendingPathComponent("\(safe).app", isDirectory: true)
    }

    static func exists(for game: SteamGame, in folder: URL) -> Bool {
        FileManager.default.fileExists(atPath: appURL(for: game, in: folder).path)
    }

    /// Erstellt bzw. aktualisiert die Mac-App eines Spiels.
    @discardableResult
    static func create(for game: SteamGame, bottle: Bottle, in folder: URL) throws -> URL {
        let fm = FileManager.default
        let app = appURL(for: game, in: folder)
        let contents = app.appendingPathComponent("Contents", isDirectory: true)
        let macOS = contents.appendingPathComponent("MacOS", isDirectory: true)
        let resources = contents.appendingPathComponent("Resources", isDirectory: true)
        try? fm.removeItem(at: app)
        try fm.createDirectory(at: macOS, withIntermediateDirectories: true)
        try fm.createDirectory(at: resources, withIntermediateDirectories: true)

        // Startskript: öffnet nur die Aether-Adresse; Aether startet das Spiel in der richtigen Flasche.
        let url = "aether://run-steam-game/\(bottle.id.uuidString)/\(game.appID)"
        let script = "#!/bin/sh\n# Startet \(game.name) über Aether\nexec /usr/bin/open \"\(url)\"\n"
        let launcher = macOS.appendingPathComponent("launch")
        try script.write(to: launcher, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: launcher.path)

        let hasIcon = writeIcon(for: game, bottle: bottle, to: resources.appendingPathComponent("AppIcon.icns"))
        var info: [String: Any] = [
            "CFBundleName": game.name,
            "CFBundleDisplayName": game.name,
            "CFBundleIdentifier": "app.aether.game.\(game.appID)",
            "CFBundleExecutable": "launch",
            "CFBundlePackageType": "APPL",
            "CFBundleShortVersionString": "1.0",
            "LSApplicationCategoryType": "public.app-category.games",
            "LSUIElement": true,   // das Skript ist sofort fertig; kein eigenes Dock-Symbol
            "NSHighResolutionCapable": true,
        ]
        if hasIcon { info["CFBundleIconFile"] = "AppIcon" }
        let plist = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try plist.write(to: contents.appendingPathComponent("Info.plist"))
        try "\(bottle.id.uuidString)\n\(game.appID)\n".write(
            to: resources.appendingPathComponent(markerName), atomically: true, encoding: .utf8)

        // Launchpad/Spotlight Bescheid geben.
        LSRegisterURL(app as CFURL, true)
        return app
    }

    /// Von Aether angelegte Spiele-Apps in einem Ordner: (App, Flasche, AppID).
    static func existingApps(in folder: URL) -> [(app: URL, bottleID: String, appID: String)] {
        let apps = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return apps.compactMap { app in
            let marker = app.appendingPathComponent("Contents/Resources/\(markerName)")
            guard let text = try? String(contentsOf: marker, encoding: .utf8) else { return nil }
            let lines = text.split(separator: "\n").map(String.init)
            guard lines.count >= 2 else { return nil }
            return (app, lines[0], lines[1])
        }
    }

    static func remove(_ app: URL) {
        try? FileManager.default.removeItem(at: app)
    }

    // MARK: - Symbol

    /// Rundes App-Symbol aus Steams Cover (mittig quadratisch zugeschnitten), sonst Aether-Logo.
    private static func writeIcon(for game: SteamGame, bottle: Bottle, to target: URL) -> Bool {
        if let art = SteamLibrary.artwork(for: game.appID, in: bottle),
           let source = CGImageSourceCreateWithURL(art as CFURL, nil),
           let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
           let dest = CGImageDestinationCreateWithURL(target as CFURL, UTType.icns.identifier as CFString, 3, nil) {
            for size in [128, 256, 512] {
                if let tile = roundedTile(from: image, size: size) { CGImageDestinationAddImage(dest, tile, nil) }
            }
            if CGImageDestinationFinalize(dest) { return true }
        }
        if let aether = Bundle.main.url(forResource: "AppIcon", withExtension: "icns") {
            return (try? FileManager.default.copyItem(at: aether, to: target)) != nil
        }
        return false
    }

    private static func roundedTile(from image: CGImage, size: Int) -> CGImage? {
        guard let ctx = CGContext(
            data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        let s = CGFloat(size)
        // Wie macOS-Symbole: etwas Rand, abgerundetes Quadrat.
        let inset = s * 0.098
        let rect = CGRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
        ctx.addPath(CGPath(roundedRect: rect, cornerWidth: rect.width * 0.225, cornerHeight: rect.width * 0.225, transform: nil))
        ctx.clip()
        ctx.interpolationQuality = .high
        // Bild so skalieren, dass es das Quadrat füllt (mittig, oberer Teil bei Hochkant-Covern).
        let w = CGFloat(image.width), h = CGFloat(image.height)
        let scale = max(rect.width / w, rect.height / h)
        let drawW = w * scale, drawH = h * scale
        let x = rect.midX - drawW / 2
        let y = h > w ? rect.maxY - drawH : rect.midY - drawH / 2   // Hochkant: oben bündig
        ctx.draw(image, in: CGRect(x: x, y: y, width: drawW, height: drawH))
        return ctx.makeImage()
    }
}
