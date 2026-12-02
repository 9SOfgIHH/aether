import Foundation

/// Wo Aether seine Daten ablegt: ~/Library/Application Support/Aether
enum AetherPaths {
    static let root: URL = FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Aether", isDirectory: true)

    /// Jede Flasche ist ein eigener Wine-Prefix (eine kleine Windows-Welt mit eigenem C:-Laufwerk).
    static let bottles = root.appendingPathComponent("Bottles", isDirectory: true)
    /// Die Aether Engine (eigener Build aus dem CrossOver-Quellcode, siehe Engine/ im Projekt).
    static let engine = root.appendingPathComponent("Engines/aether", isDirectory: true)
    static let logs = root.appendingPathComponent("Logs", isDirectory: true)
    static let database = root.appendingPathComponent("bottles.json")

    static func ensureExists() {
        for dir in [root, bottles, engine, logs] {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
    }
}

/// Wie DirectX-Grafik auf dem Mac übersetzt wird.
enum GraphicsBackend: String, Codable, CaseIterable, Identifiable {
    case automatic
    case dxmt
    case d3dMetal
    case dxvk
    case wined3d

    var id: String { rawValue }

    /// In der Auswahl angeboten (D3DMetal/DXVK sind noch nicht eingebaut).
    static var selectable: [GraphicsBackend] { [.automatic, .dxmt, .wined3d] }

    var label: String {
        switch self {
        case .automatic: "Automatisch (Metal, falls verfügbar)"
        case .dxmt: "Metal – DXMT (DirectX 10/11)"
        case .d3dMetal: "D3DMetal (DirectX 11/12)"
        case .dxvk: "DXVK + MoltenVK (DirectX 9–11)"
        case .wined3d: "OpenGL (langsam, Rückfallebene)"
        }
    }

    /// DirectX 10/11 über DXMT (Metal) übersetzen.
    var usesDXMT: Bool { self == .automatic || self == .dxmt }
}

/// Ein Windows-Programm oder Spiel, das in einer Flasche liegt.
struct Program: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var exePath: String
    var addedAt = Date()
    /// Zusätzliche Startargumente. Optional, damit ältere bottles.json weiter geladen werden.
    var arguments: [String]?
    /// Eigenes App-Bundle, damit Menüleiste und Dock „<Name> (Aether)“ zeigen.
    /// nil = Standard (siehe `appBundleDefault`). Optional, damit ältere bottles.json weiter laden.
    var useAppBundle: Bool?

    /// Standard für Programme ohne eigene Einstellung.
    static let appBundleDefault = true

    var usesAppBundle: Bool { useAppBundle ?? Program.appBundleDefault }

    var exeURL: URL { URL(fileURLWithPath: exePath) }
}

/// Eine Flasche = eine eigene Windows-Umgebung.
struct Bottle: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var createdAt = Date()
    var graphics: GraphicsBackend = .automatic
    var programs: [Program] = []
    /// Eigene Startargumente pro Steam-Spiel (AppID → Argumente). Optional für ältere bottles.json.
    var gameArguments: [String: [String]]?

    var prefixURL: URL {
        AetherPaths.bottles.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    var driveC: URL {
        prefixURL.appendingPathComponent("drive_c", isDirectory: true)
    }
}
