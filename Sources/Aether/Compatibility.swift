import AppKit
import Foundation
import Observation
import SwiftUI

/// Kompatibilitätsliste: Läuft ein Spiel in Aether, nur mit Tricks oder gar nicht?
///
/// Ganz ohne eigenen Server: Die Liste ist die Datei `compatibility.json` im GitHub-Repo. Aether
/// liefert eine Kopie mit, lädt einmal am Tag die aktuelle Fassung von GitHub und merkt sie sich.
/// Nutzer melden ihre Erfahrung über ein vorausgefülltes GitHub-Issue; der Maintainer trägt
/// bestätigte Meldungen in die Datei ein (siehe docs/AUSFUEHRLICH.md, „Kompatibilitätsliste“).
@MainActor
@Observable
final class CompatibilityStore {
    static let remoteURL = URL(string: "https://raw.githubusercontent.com/9SOfgIHH/aether/main/compatibility.json")!
    static let cacheURL = AetherPaths.root.appendingPathComponent("compatibility.json")

    private(set) var entries: [CompatibilityEntry] = []
    @ObservationIgnored private var bySteamID: [String: CompatibilityEntry] = [:]
    @ObservationIgnored private var byExe: [String: CompatibilityEntry] = [:]

    init() {
        // Neuere von beiden nehmen: Cache (von GitHub) oder mitgelieferte Kopie.
        let candidates = [Self.cacheURL, Bundle.main.url(forResource: "compatibility", withExtension: "json")]
            .compactMap { $0 }
            .compactMap { url in (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(CompatibilityFile.self, from: $0) } }
        if let best = candidates.max(by: { $0.updated < $1.updated }) { apply(best) }
        Task { await refreshIfNeeded() }
    }

    func entry(steamAppID: String) -> CompatibilityEntry? { bySteamID[steamAppID] }

    func entry(exe: URL) -> CompatibilityEntry? { byExe[exe.lastPathComponent.lowercased()] }

    /// Höchstens einmal am Tag von GitHub laden.
    func refreshIfNeeded() async {
        let attrs = try? FileManager.default.attributesOfItem(atPath: Self.cacheURL.path)
        if let date = attrs?[.modificationDate] as? Date, Date().timeIntervalSince(date) < 86_400 { return }
        await refresh()
    }

    func refresh() async {
        var request = URLRequest(url: Self.remoteURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("Aether", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let file = try? JSONDecoder().decode(CompatibilityFile.self, from: data)
        else { return }
        try? data.write(to: Self.cacheURL, options: .atomic)
        apply(file)
    }

    private func apply(_ file: CompatibilityFile) {
        entries = file.games
        bySteamID = [:]
        byExe = [:]
        for entry in file.games {
            if let id = entry.steam { bySteamID[id] = entry }
            if let exe = entry.exe { byExe[exe.lowercased()] = entry }
        }
    }

    // MARK: - Melden

    /// Öffnet ein vorausgefülltes GitHub-Issue. Der Nutzer sieht alles, bevor er es abschickt.
    static func report(game: String, steamAppID: String?, status: CompatibilityStatus, note: String, graphics: String) {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let system = "Aether \(version), macOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion), \(macModel()), Grafik: \(graphics)"
        var components = URLComponents(string: "https://github.com/9SOfgIHH/aether/issues/new")!
        components.queryItems = [
            URLQueryItem(name: "template", value: "kompatibilitaet.yml"),
            URLQueryItem(name: "title", value: "[Kompatibilität] \(game): \(status.label)"),
            URLQueryItem(name: "spiel", value: game),
            URLQueryItem(name: "steam_appid", value: steamAppID ?? ""),
            URLQueryItem(name: "status", value: status.label),
            URLQueryItem(name: "notiz", value: note),
            URLQueryItem(name: "system", value: system),
        ]
        if let url = components.url { NSWorkspace.shared.open(url) }
    }

    /// z.B. „MacBookAir10,1“ (Mac-Modell, damit man Unterschiede zwischen M1/M3 sieht).
    private static func macModel() -> String {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        var buffer = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("hw.model", &buffer, &size, nil, 0)
        return String(cString: buffer)
    }
}

enum CompatibilityStatus: String, Codable, CaseIterable, Identifiable {
    case works = "laeuft"
    case tricks = "tricks"
    case broken = "laeuft-nicht"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .works: "Läuft"
        case .tricks: "Läuft mit Tricks"
        case .broken: "Läuft nicht"
        }
    }

    var color: Color {
        switch self {
        case .works: .green
        case .tricks: .orange
        case .broken: .red
        }
    }

    var symbol: String {
        switch self {
        case .works: "checkmark.circle.fill"
        case .tricks: "wrench.and.screwdriver.fill"
        case .broken: "xmark.octagon.fill"
        }
    }
}

struct CompatibilityFile: Codable {
    /// Datum der letzten Änderung (JJJJ-MM-TT), damit Aether die neuere Fassung erkennt.
    var updated: String
    var games: [CompatibilityEntry]
}

struct CompatibilityEntry: Codable, Hashable, Identifiable {
    /// Steam-AppID (bei Steam-Spielen).
    var steam: String?
    /// Name der exe (bei Spielen ohne Steam), z.B. „Game.exe“.
    var exe: String?
    var name: String
    var status: CompatibilityStatus
    /// Kurz und verständlich: was geht, was nicht, welcher Trick hilft.
    var note: String?
    /// Startargumente, die Aether automatisch nutzt (wenn der Nutzer keine eigenen gesetzt hat).
    var args: [String]?
    /// Datum der Prüfung (JJJJ-MM-TT).
    var tested: String?

    var id: String { steam ?? exe ?? name }

    var helpText: String {
        [status.label, note].compactMap { $0 }.joined(separator: ": ")
    }
}

/// Kleines farbiges Schild „Läuft“ / „Läuft mit Tricks“ / „Läuft nicht“.
struct CompatibilityBadge: View {
    let entry: CompatibilityEntry
    var compact = false

    var body: some View {
        Label(entry.status.label, systemImage: entry.status.symbol)
            .labelStyle(.titleAndIcon)
            .font(.system(size: compact ? 10 : 11, weight: .bold, design: .rounded))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .foregroundStyle(.white)
            .background(entry.status.color.opacity(0.9), in: Capsule())
            .help(entry.helpText)
    }
}

/// Fenster „Wie läuft das Spiel?“: Status wählen, optional ein Satz dazu, dann auf GitHub melden.
struct CompatibilityReportSheet: View {
    @Environment(\.dismiss) private var dismiss
    let gameName: String
    let steamAppID: String?
    let graphics: String
    var current: CompatibilityEntry?

    @State private var status: CompatibilityStatus = .works
    @State private var note = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Wie läuft „\(gameName)“?").font(Theme.rounded(20, .heavy))
            if let current {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    CompatibilityBadge(entry: current, compact: true)
                    Text(current.note ?? "Bisheriger Eintrag in der Liste.")
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack(spacing: 10) {
                ForEach(CompatibilityStatus.allCases) { option in
                    Button { status = option } label: {
                        Label(option.label, systemImage: option.symbol)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                    }
                    .buttonStyle(.bordered)
                    .tint(status == option ? option.color : .secondary)
                }
            }
            TextField(status == .tricks ? "Welcher Trick hilft? z.B. „-dx11 als Startargument“"
                      : status == .broken ? "Was passiert? z.B. „schwarzer Bildschirm nach dem Logo“"
                      : "Optional: Anmerkung, z.B. „flüssig mit Controller“",
                      text: $note, axis: .vertical)
                .lineLimit(2...4)
                .textFieldStyle(.roundedBorder)
            Text("Öffnet GitHub im Browser mit einer fertig ausgefüllten Meldung (Spiel, Status, Aether-, macOS-Version und Mac-Modell). Du siehst alles, bevor du sie abschickst. Dafür brauchst du einen kostenlosen GitHub-Account.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Abbrechen", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Auf GitHub melden") {
                    CompatibilityStore.report(game: gameName, steamAppID: steamAppID, status: status,
                                              note: note, graphics: graphics)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 520)
        .onAppear { if let current { status = current.status } }
    }
}
