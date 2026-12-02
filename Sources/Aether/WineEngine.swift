import Foundation

/// Spricht mit Wine. Startet Programme in einer Flasche und liefert ihre Ausgabe zurück.
struct WineEngine {
    enum EngineError: LocalizedError {
        case notInstalled

        var errorDescription: String? {
            switch self {
            case .notInstalled:
                "Die Aether Engine wurde nicht gefunden (erwartet in „\(AetherPaths.engine.path)“)."
            }
        }
    }

    /// Es gibt genau eine Engine: die Aether Engine in AetherPaths.engine.
    private var candidates: [URL] {
        let bin = AetherPaths.engine.appendingPathComponent("wine/bin", isDirectory: true)
        return [bin.appendingPathComponent("wine")]
    }

    func locate() -> URL? {
        candidates.first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    var isInstalled: Bool { locate() != nil }

    /// Wine-Builds für den Mac sind Intel-Code und brauchen auf M-Chips Rosetta 2.
    var isRosettaInstalled: Bool {
        FileManager.default.fileExists(atPath: "/Library/Apple/usr/share/rosetta/rosetta")
    }

    private func environment(for bottle: Bottle) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["WINEPREFIX"] = bottle.prefixURL.path
        env["WINEDEBUG"] = "fixme-all"   // weniger Lärm im Log
        env["WINEMSYNC"] = "1"           // schnellere Synchronisation, wenn der Wine-Build es kann
        // Controller laufen über SDL2 in winedevice.exe, einem Hintergrundprozess. Ohne diesen
        // Hinweis bekäme SDL von Apples GameController-Framework (Xbox-, PS5-Controller per
        // Bluetooth) nur Eingaben, solange es selbst im Vordergrund ist – also nie.
        env["SDL_JOYSTICK_ALLOW_BACKGROUND_EVENTS"] = "1"

        switch bottle.graphics {
        case .automatic, .dxmt, .d3dMetal:
            // DXMT kommt über das App-Bundle (eigener DLL-Ordner), keine Overrides nötig.
            break
        case .dxvk:
            // Nutzt die DXVK-DLLs im Prefix statt Wines eigener Versionen.
            env["WINEDLLOVERRIDES"] = "d3d9,d3d10core,d3d11,dxgi=n,b"
        case .wined3d:
            env["WINEDLLOVERRIDES"] = "d3d9,d3d10core,d3d11,dxgi=b"
        }
        return env
    }

    /// Startet Wine mit den gegebenen Argumenten in einer Flasche.
    /// - output: wird bei jeder neuen Zeile Log-Ausgabe aufgerufen (nicht auf dem Main-Thread).
    /// - completion: wird aufgerufen, wenn das Programm beendet ist.
    /// - loader: statt `bin/wine` diesen Loader nehmen (aus einem Aether-App-Bundle, siehe AppBundler).
    @discardableResult
    func launch(
        arguments: [String],
        workingDirectory: URL? = nil,
        in bottle: Bottle,
        loader: URL? = nil,
        output: @escaping @Sendable (String) -> Void,
        completion: @escaping @Sendable (Int32) -> Void
    ) throws -> Process {
        guard let wine = locate() else { throw EngineError.notInstalled }

        try FileManager.default.createDirectory(at: bottle.prefixURL, withIntermediateDirectories: true)

        let process = Process()
        process.executableURL = loader ?? wine
        process.arguments = arguments
        var env = environment(for: bottle)
        if loader != nil {
            // Die Unix-Module im Bundle finden Bibliotheken wie GStreamer/FFmpeg sonst nicht
            // (sie suchen relativ zu sich selbst unter ../../).
            let lib = wine.resolvingSymlinksInPath()
                .deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("lib").path
            env["DYLD_FALLBACK_LIBRARY_PATH"] = [lib, env["DYLD_FALLBACK_LIBRARY_PATH"]]
                .compactMap { $0 }.joined(separator: ":")
        }
        process.environment = env
        if let workingDirectory {
            process.currentDirectoryURL = workingDirectory
        }

        // Ausgabe in eine Logdatei pro Flasche, NICHT in eine Pipe: Alle Kindprozesse (wineserver,
        // steamwebhelper, …) erben diese Ausgabe. Bei einer Pipe bekämen sie einen Schreibfehler
        // (SIGPIPE), sobald Aether die Pipe schließt – z.B. wenn steam.exe sich neu startet oder
        // Aether beendet wird. Dann stirbt der wineserver und alle Fenster frieren schwarz ein.
        let logURL = Self.logFile(for: bottle)
        try FileManager.default.createDirectory(at: logURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: logURL.path) {
            FileManager.default.createFile(atPath: logURL.path, contents: nil)
        }
        let writer = try FileHandle(forWritingTo: logURL)
        try writer.seekToEnd()
        process.standardOutput = writer
        process.standardError = writer
        process.standardInput = FileHandle.nullDevice

        // Neue Zeilen für das Live-Log in Aether mitlesen.
        let reader = try FileHandle(forReadingFrom: logURL)
        try reader.seek(toOffset: try writer.offset())
        let tail = LogTail(reader: reader, output: output)

        process.terminationHandler = { proc in
            // Kindprozesse schreiben oft noch nach; kurz weiterlesen, dann aufhören.
            tail.stop(after: 3)
            completion(proc.terminationStatus)
        }

        try process.run()
        try? writer.close()   // Aether selbst braucht den Schreib-Handle nicht mehr
        tail.start()
        return process
    }

    /// Logdatei einer Flasche: ~/Library/Application Support/Aether/Logs/<Flasche>.log
    static func logFile(for bottle: Bottle) -> URL {
        AetherPaths.logs.appendingPathComponent("\(bottle.id.uuidString).log")
    }

    /// Beendet alle Windows-Programme in einer Flasche.
    func killAll(in bottle: Bottle) {
        guard let wine = locate() else { return }
        let wineserver = wine.deletingLastPathComponent().appendingPathComponent("wineserver")
        guard FileManager.default.isExecutableFile(atPath: wineserver.path) else { return }

        let process = Process()
        process.executableURL = wineserver
        process.arguments = ["-k"]
        process.environment = environment(for: bottle)
        try? process.run()
    }
}

/// Liest neue Zeilen aus einer Logdatei (wie `tail -f`), bis `stop` aufgerufen wird.
final class LogTail: @unchecked Sendable {
    private let reader: FileHandle
    private let output: @Sendable (String) -> Void
    private let queue = DispatchQueue(label: "aether.logtail")
    private var timer: DispatchSourceTimer?

    init(reader: FileHandle, output: @escaping @Sendable (String) -> Void) {
        self.reader = reader
        self.output = output
    }

    func start() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 0.3, repeating: 0.5)
        timer.setEventHandler { [weak self] in self?.poll() }
        self.timer = timer
        timer.resume()
    }

    private func poll() {
        let data = reader.availableData
        if !data.isEmpty { output(String(decoding: data, as: UTF8.self)) }
    }

    func stop(after seconds: Double) {
        queue.asyncAfter(deadline: .now() + seconds) { [self] in
            poll()
            timer?.cancel()
            timer = nil
            try? reader.close()
        }
    }
}
