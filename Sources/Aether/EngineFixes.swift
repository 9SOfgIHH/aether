import Foundation

/// Kleine Verbesserungen an der installierten Aether Engine, die mit der App ausgeliefert werden.
///
/// - `winebus.so`: Wines Treiber für Controller, gebaut aus demselben Quellcode (CrossOver 26.3.0),
///   aber mit SDL2-Unterstützung (der Engine-Build 26.3.0 hatte sie versehentlich nicht). Erst damit
///   erscheinen Xbox- und PlayStation-Controller in Spielen als normale XInput-Controller.
///   Bauanleitung: Engine/README.md, Abschnitt „Controller (SDL2)“.
///
/// Aether ersetzt die Datei in der Engine, wenn sie abweicht, und behält das Original als `.orig`.
/// Laufende Programme nutzen ihre alte Kopie weiter (Ersetzen per Umbenennen).
enum EngineFixes {
    static let files = ["winebus.so"]

    private static var bundled: URL? {
        Bundle.main.url(forResource: "EngineFixes", withExtension: nil)
    }

    /// Wendet die Verbesserungen an. Gibt die Namen der ersetzten Dateien zurück.
    @discardableResult
    static func apply() -> [String] {
        guard let bundled else { return [] }
        let fm = FileManager.default
        let unixDir = AetherPaths.engine.appendingPathComponent("wine/lib/wine/x86_64-unix", isDirectory: true)
        guard fm.fileExists(atPath: unixDir.appendingPathComponent("ntdll.so").path) else { return [] }
        var replaced: [String] = []
        for name in files {
            let source = bundled.appendingPathComponent(name)
            let target = unixDir.appendingPathComponent(name)
            guard fm.fileExists(atPath: source.path), !fm.contentsEqual(atPath: source.path, andPath: target.path) else { continue }
            let backup = unixDir.appendingPathComponent(name + ".orig")
            if !fm.fileExists(atPath: backup.path), fm.fileExists(atPath: target.path) {
                try? fm.copyItem(at: target, to: backup)
            }
            let temp = unixDir.appendingPathComponent(".\(name).aether-new")
            try? fm.removeItem(at: temp)
            do {
                try fm.copyItem(at: source, to: temp)
                _ = try fm.replaceItemAt(target, withItemAt: temp)
                replaced.append(name)
            } catch {
                try? fm.removeItem(at: temp)
            }
        }
        return replaced
    }
}
