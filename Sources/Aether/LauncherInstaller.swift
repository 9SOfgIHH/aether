import Foundation

/// Spiele-Launcher, die Aether mit einem Klick einrichten kann.
/// Es ist jeweils die Windows-Version, in ihrer eigenen Flasche.
enum Launcher: String, CaseIterable, Identifiable, Hashable {
    case steam, epic

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .steam: "Steam"
        case .epic: "Epic Games"
        }
    }

    /// Name des Programms in der Flasche.
    var programName: String {
        switch self {
        case .steam: "Steam"
        case .epic: "Epic Games Launcher"
        }
    }

    var symbol: String {
        switch self {
        case .steam: "gamecontroller"
        case .epic: "bolt.shield"
        }
    }

    /// Jeder Launcher bekommt eine eigene Flasche, damit nichts kollidiert.
    var bottleName: String {
        switch self {
        case .steam: "Steam"
        case .epic: "Epic Games"
        }
    }

    var installerURL: URL {
        switch self {
        case .steam:
            URL(string: "https://cdn.cloudflare.steamstatic.com/client/installer/SteamSetup.exe")!
        case .epic:
            URL(string: "https://launcher-public-service-prod06.ol.epicgames.com/launcher/api/installer/download/EpicGamesLauncherInstaller.msi")!
        }
    }

    /// Dateiname im Cache.
    var installerFileName: String {
        switch self {
        case .steam: "SteamSetup.exe"
        case .epic: "EpicGamesLauncherInstaller.msi"
        }
    }

    /// Wine-Argumente für eine stille Installation.
    func installArguments(installerPath: String) -> [String] {
        switch self {
        case .steam: [installerPath, "/S"]
        case .epic: ["msiexec", "/i", installerPath, "/qn"]
        }
    }

    /// Mögliche Orte der installierten exe, relativ zu drive_c, in Suchreihenfolge.
    var expectedExePaths: [String] {
        switch self {
        case .steam:
            [
                "Program Files (x86)/Steam/steam.exe",
                "Program Files/Steam/steam.exe",
            ]
        case .epic:
            [
                "Program Files (x86)/Epic Games/Launcher/Portal/Binaries/Win64/EpicGamesLauncher.exe",
                "Program Files/Epic Games/Launcher/Portal/Binaries/Win64/EpicGamesLauncher.exe",
                "Program Files (x86)/Epic Games/Launcher/Portal/Binaries/Win32/EpicGamesLauncher.exe",
                "Program Files/Epic Games/Launcher/Portal/Binaries/Win32/EpicGamesLauncher.exe",
            ]
        }
    }

    /// Startargumente für den Launcher.
    /// Steam: Die Oberfläche (CEF) will unter Wine GLES 3.0, bekommt aber nur 2.0 und bleibt schwarz,
    /// bis Steam nach ~1 Minute selbst auf Software umschaltet. Darum gleich ohne GPU starten
    /// (rendert dann über SwiftShader).
    var launchArguments: [String] {
        switch self {
        case .steam: ["-cef-disable-gpu", "-cef-disable-gpu-compositing"]
        case .epic: []
        }
    }

    /// Sucht die installierte exe in einer Flasche.
    func findInstalledExe(in bottle: Bottle) -> URL? {
        expectedExePaths
            .map { bottle.driveC.appendingPathComponent($0) }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// Hat sich der Launcher seit `since` selbst aktualisiert und danach beendet?
    /// Steam schreibt dann in logs/bootstrap_log.txt „Committing NTFS transaction“ und kurz darauf „Shutdown“.
    /// (Diese beiden Zeilen sind in allen Sprachen englisch.)
    func finishedSelfUpdate(exePath: String, since: Date) -> Bool {
        guard self == .steam else { return false }
        let log = URL(fileURLWithPath: exePath).deletingLastPathComponent()
            .appendingPathComponent("logs/bootstrap_log.txt")
        guard let text = try? String(contentsOf: log, encoding: .utf8) else { return false }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let threshold = since.addingTimeInterval(-5)

        var updated = false
        var lastLine = ""
        for line in text.split(whereSeparator: \.isNewline).suffix(3000) {
            guard line.hasPrefix("["), line.count > 21,
                  let date = formatter.date(from: String(line.dropFirst().prefix(19))),
                  date >= threshold
            else { continue }
            if line.contains("Committing NTFS transaction") { updated = true }
            lastLine = String(line)
        }
        return updated && lastLine.hasSuffix("Shutdown")
    }

    /// Lädt den Installer nach ~/Library/Caches/Aether herunter (gemeinsamer Downloader, mit Fortschritt).
    func downloadInstaller(progress: @escaping @MainActor @Sendable (Double) -> Void) async throws -> URL {
        let target = Downloader.cacheDirectory.appendingPathComponent(installerFileName)
        return try await Downloader.download(
            installerURL, to: target, step: "\(displayName)-Installer herunterladen", progress: progress)
    }
}
