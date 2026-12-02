import AppKit
import Foundation
import Observation

/// Das Gehirn der App: verwaltet Flaschen, Programme, laufende Prozesse und das Log.
@MainActor
@Observable
final class BottleStore {
    var bottles: [Bottle] = []
    var selection: Bottle.ID?
    var log: String = ""
    var lastError: String?
    var engineInstalled = false
    var rosettaInstalled = true
    /// Status-Text je Launcher, solange er installiert wird (nil = gerade nichts los).
    var launcherStatus: [Launcher: String] = [:]
    /// Installierte Steam-Spiele pro Flasche (aus den appmanifest-Dateien).
    var steamGames: [Bottle.ID: [SteamGame]] = [:]
    /// Spiele-Apps auch nach /Applications statt ~/Applications (nur wenn ohne Passwort schreibbar).
    var gameAppsInSystemFolder: Bool = UserDefaults.standard.bool(forKey: "gameAppsInSystemFolder") {
        didSet {
            UserDefaults.standard.set(gameAppsInSystemFolder, forKey: "gameAppsInSystemFolder")
            syncGameApps()
        }
    }
    @ObservationIgnored private var gameTimer: Timer?
    let dxmt = DXMTInstaller()
    let d3dMetal = D3DMetalInstaller()
    /// Läuft/Tricks/Läuft nicht pro Spiel (compatibility.json aus dem GitHub-Repo).
    let compatibility = CompatibilityStore()
    /// Ein Spiel braucht DirectX 12, aber D3DMetal fehlt noch: Aether zeigt dann den Hinweis zum GPTK.
    var gptkRequest: GPTKRequest?
    /// Mit welcher Grafik ein laufendes Programm (vor allem Steam) gestartet wurde.
    @ObservationIgnored private var activeBackend: [Program.ID: RenderBackend] = [:]
    private(set) var runningPrograms: Set<Program.ID> = []

    let engine = WineEngine()
    @ObservationIgnored private var processes: [Program.ID: Process] = [:]
    /// Wann ein Programm zuletzt gestartet wurde (für die Erkennung von Steam-Selbstupdates).
    @ObservationIgnored private var launchDates: [Program.ID: Date] = [:]
    /// Wie oft ein Programm seit dem letzten Klick automatisch neu gestartet wurde.
    @ObservationIgnored private var autoRestarts: [Program.ID: Int] = [:]
    @ObservationIgnored private var lastAutoRestart: [Program.ID: Date] = [:]
    private let maxAutoRestarts = 3
    private let maxLogLength = 200_000

    init() {
        AetherPaths.ensureExists()
        load()
        if bottles.isEmpty {
            createBottle(named: "Standard")
        }
        selection = bottles.first?.id
        refreshEngineStatus()
        refreshGames()
        // Spiele-Liste und Mac-Apps regelmäßig abgleichen (neu installiert / deinstalliert).
        // Alle 2 s: Download-Fortschritt; das Lesen der kleinen .acf-Dateien kostet kaum etwas.
        gameTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshGames() }
        }
    }

    // MARK: - Speichern & Laden

    private func load() {
        guard
            let data = try? Data(contentsOf: AetherPaths.database),
            let decoded = try? JSONDecoder().decode([Bottle].self, from: data)
        else { return }
        bottles = decoded
        // Nie eingebaute Grafik-Optionen (DXVK) auf „Automatisch“ umstellen.
        for index in bottles.indices where !GraphicsBackend.selectable.contains(bottles[index].graphics) {
            bottles[index].graphics = .automatic
        }
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            let data = try encoder.encode(bottles)
            try data.write(to: AetherPaths.database, options: .atomic)
        } catch {
            lastError = "Konnte Flaschen nicht speichern: \(error.localizedDescription)"
        }
    }

    func refreshEngineStatus() {
        engineInstalled = engine.isInstalled
        if engineInstalled {
            for name in EngineFixes.apply() {
                appendLog("ℹ Engine verbessert: \(name) (Controller-Unterstützung über SDL2)\n")
            }
        }
        rosettaInstalled = engine.isRosettaInstalled
    }

    // MARK: - Flaschen

    func bottle(_ id: Bottle.ID?) -> Bottle? {
        bottles.first { $0.id == id }
    }

    @discardableResult
    func createBottle(named name: String) -> Bottle {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let bottle = Bottle(name: trimmed.isEmpty ? "Neue Flasche" : trimmed)
        try? FileManager.default.createDirectory(at: bottle.prefixURL, withIntermediateDirectories: true)
        bottles.append(bottle)
        selection = bottle.id
        save()
        return bottle
    }

    func renameBottle(_ id: Bottle.ID, to name: String) {
        guard let index = bottles.firstIndex(where: { $0.id == id }) else { return }
        bottles[index].name = name
        save()
    }

    func setGraphics(_ backend: GraphicsBackend, for id: Bottle.ID) {
        guard let index = bottles.firstIndex(where: { $0.id == id }) else { return }
        bottles[index].graphics = backend
        save()
        appendLog("ℹ Grafik für „\(bottles[index].name)“: \(backend.label) – gilt ab dem nächsten Start der Programme\n")
    }

    /// Löscht die Flasche samt ihrem C:-Laufwerk. Alles, was darin installiert wurde, ist danach weg.
    func deleteBottle(_ id: Bottle.ID) {
        guard let bottle = bottle(id) else { return }
        engine.killAll(in: bottle)
        try? FileManager.default.removeItem(at: bottle.prefixURL)
        bottle.programs.forEach { AppBundler.remove(programID: $0.id) }
        bottles.removeAll { $0.id == id }
        if selection == id { selection = bottles.first?.id }
        save()
    }

    // MARK: - Programme

    static func isWindowsExecutable(_ url: URL) -> Bool {
        ["exe", "msi", "bat"].contains(url.pathExtension.lowercased())
    }

    @discardableResult
    func addProgram(_ url: URL, to bottleID: Bottle.ID) -> Program? {
        guard Self.isWindowsExecutable(url) else {
            lastError = "„\(url.lastPathComponent)“ ist keine Windows-Datei (.exe, .msi oder .bat)."
            return nil
        }
        guard let index = bottles.firstIndex(where: { $0.id == bottleID }) else { return nil }

        if let existing = bottles[index].programs.first(where: { $0.exePath == url.path }) {
            return existing
        }
        let program = Program(name: url.deletingPathExtension().lastPathComponent, exePath: url.path)
        bottles[index].programs.append(program)
        save()
        return program
    }

    func removeProgram(_ programID: Program.ID, from bottleID: Bottle.ID) {
        guard let index = bottles.firstIndex(where: { $0.id == bottleID }) else { return }
        bottles[index].programs.removeAll { $0.id == programID }
        AppBundler.remove(programID: programID)
        save()
    }

    /// Wird aufgerufen, wenn im Finder eine .exe per Doppelklick mit Aether geöffnet wird:
    /// in die ausgewählte Flasche aufnehmen und direkt starten.
    func openExecutable(_ url: URL) {
        let target = bottle(selection) ?? bottles.first ?? createBottle(named: "Standard")
        guard let program = addProgram(url, to: target.id) else { return }
        selection = target.id
        run(program, in: target.id)
    }

    // MARK: - Starten & Stoppen

    func isRunning(_ program: Program) -> Bool {
        runningPrograms.contains(program.id)
    }

    /// - backend: Grafik für diesen Start (nil = aus der Einstellung der Flasche und der exe ermitteln).
    func run(_ program: Program, in bottleID: Bottle.ID, extraArguments: [String] = [], backend: RenderBackend? = nil) {
        guard let bottle = bottle(bottleID) else { return }
        // Nie doppelt starten: weder wenn Aether es schon gestartet hat,
        // noch wenn es (z.B. nach einem Neustart von Aether) noch in der Flasche läuft.
        if runningPrograms.contains(program.id) {
            appendLog("ℹ \(program.name) läuft schon\n")
            return
        }
        if BottleProcesses.isRunning(exeName: program.exeURL.lastPathComponent, prefix: bottle.prefixURL) {
            appendLog("ℹ \(program.name) läuft schon in „\(bottle.name)“ – starte nicht noch einmal\n")
            runningPrograms.insert(program.id)
            waitUntilFinished(program, in: bottleID, status: nil)
            return
        }
        autoRestarts[program.id] = 0
        lastAutoRestart[program.id] = nil
        // Steam startet gleich (läuft also gerade nicht): Startoptionen der Spiele eintragen,
        // damit auch Steams eigener „Spielen“-Knopf z.B. -dx11 nutzt.
        if program.name == Launcher.steam.programName {
            var options = SteamLibrary.defaultArguments
            for entry in compatibility.entries {
                if let id = entry.steam, let args = entry.args, options[id] == nil { options[id] = args }
            }
            for game in steamGames[bottleID] ?? [] where options[game.appID] == nil {
                let auto = SteamLibrary.automaticArguments(for: SteamLibrary.engine(of: game, in: bottle))
                if !auto.isEmpty { options[game.appID] = auto }
            }
            for (appID, args) in bottle.gameArguments ?? [:] { options[appID] = args }
            let count = SteamLibrary.applyLaunchOptions(options, in: bottle)
            if count > 0 { appendLog("ℹ Steam-Startoptionen für Spiele aktualisiert\n") }
        }
        let isLauncher = Launcher.allCases.contains { $0.programName == program.name }
        guard let chosen = backend ?? resolveBackend(
            for: bottle, needsDX12: !isLauncher && DX12Detector.needsDX12(exe: program.exeURL),
            name: program.name,
            retry: { [weak self] in self?.run(program, in: bottleID, extraArguments: extraArguments) },
            fallback: { [weak self] in self?.run(program, in: bottleID, extraArguments: extraArguments, backend: .dxmt) })
        else { return }
        launch(updatedLauncherArguments(program, in: bottleID), in: bottleID, extraArguments: extraArguments, backend: chosen)
    }

    /// Welche Grafik ein Start bekommt. nil = nicht starten, weil D3DMetal erst geholt werden muss
    /// (dann erscheint der GPTK-Hinweis; „Trotzdem starten“ ruft retry mit DXMT auf).
    private func resolveBackend(
        for bottle: Bottle, needsDX12: Bool, name: String,
        retry: @escaping @MainActor () -> Void, fallback: @escaping @MainActor () -> Void
    ) -> RenderBackend? {
        switch bottle.graphics {
        case .wined3d, .dxvk: return .wined3d
        case .dxmt: return .dxmt
        case .d3dMetal, .automatic:
            let wantsD3DMetal = bottle.graphics == .d3dMetal || needsDX12
            guard wantsD3DMetal else { return .dxmt }
            if D3DMetalInstaller.isInstalled { return .d3dMetal }
            if gptkRequest == nil {
                appendLog("ℹ \(name) braucht DirectX 12 – dafür fehlt noch D3DMetal aus Apples Game Porting Toolkit\n")
                gptkRequest = GPTKRequest(gameName: name, retry: retry, fallback: fallback)
            }
            return nil
        }
    }

    /// Bei Steam/Epic die aktuellen Standard-Startargumente übernehmen (auch für ältere Einträge).
    private func updatedLauncherArguments(_ program: Program, in bottleID: Bottle.ID) -> Program {
        guard let launcher = Launcher.allCases.first(where: { $0.programName == program.name }),
              program.arguments != launcher.launchArguments,
              let b = bottles.firstIndex(where: { $0.id == bottleID }),
              let p = bottles[b].programs.firstIndex(where: { $0.id == program.id })
        else { return program }
        bottles[b].programs[p].arguments = launcher.launchArguments
        save()
        appendLog("ℹ Startargumente für \(program.name) aktualisiert: \(launcher.launchArguments.joined(separator: " "))\n")
        return bottles[b].programs[p]
    }

    private func launch(_ program: Program, in bottleID: Bottle.ID, extraArguments: [String] = [], backend: RenderBackend = .dxmt) {
        guard let bottle = bottle(bottleID) else { return }
        guard FileManager.default.fileExists(atPath: program.exePath) else {
            lastError = "Datei nicht gefunden: \(program.exePath)"
            return
        }

        var arguments = [program.exePath]
        if program.exeURL.pathExtension.lowercased() == "msi" {
            arguments = ["msiexec", "/i", program.exePath]
        }
        arguments += program.arguments ?? []
        arguments += extraArguments

        appendLog("▶ Starte \(program.name) in „\(bottle.name)“\n")
        do {
            let process = try engine.launch(
                arguments: arguments,
                workingDirectory: program.exeURL.deletingLastPathComponent(),
                in: bottle,
                loader: program.usesAppBundle ? bundleLoader(for: program, backend: backend) : nil,
                output: { [weak self] text in
                    Task { @MainActor in self?.appendEngineOutput(text) }
                },
                completion: { [weak self] status in
                    Task { @MainActor in self?.loaderExited(program, in: bottleID, status: status) }
                }
            )
            activeBackend[program.id] = backend
            processes[program.id] = process
            launchDates[program.id] = Date()
            runningPrograms.insert(program.id)
        } catch {
            lastError = error.localizedDescription
            appendLog("✖ \(error.localizedDescription)\n")
        }
    }

    /// Eigenes App-Bundle, damit in Menüleiste und Dock „<Name> (Aether)“ steht statt „wine“.
    /// Klappt das nicht (z.B. Wine aus Homebrew), startet Aether ganz normal mit „wine“.
    private func bundleLoader(for program: Program, backend: RenderBackend) -> URL? {
        guard let wine = engine.locate() else { return nil }
        let owner = bottles.first { $0.programs.contains { $0.id == program.id } }
        if backend == .dxmt, DXMTInstaller.isInstalled, let owner {
            DXMTInstaller.preparePrefix(owner)
        }
        if backend == .d3dMetal {
            appendLog("ℹ Grafik: D3DMetal (DirectX 11/12 über Metal)\n")
        }
        do {
            return try AppBundler.loader(for: program, wine: wine, backend: backend)
        } catch {
            appendLog("ℹ Eigener App-Name nicht möglich (\(error.localizedDescription)), starte ohne eigenen Namen\n")
            return nil
        }
    }

    /// Schaltet um, ob ein Programm mit eigenem App-Bundle („<Name> (Aether)“) oder als „wine“ startet.
    func setUseAppBundle(_ value: Bool, for programID: Program.ID, in bottleID: Bottle.ID) {
        guard let b = bottles.firstIndex(where: { $0.id == bottleID }),
              let p = bottles[b].programs.firstIndex(where: { $0.id == programID }) else { return }
        bottles[b].programs[p].useAppBundle = value
        save()
        appendLog("ℹ \(bottles[b].programs[p].name): \(value ? "startet mit eigenem App-Namen" : "startet ohne eigenen App-Namen")\n")
    }

    func stop(_ program: Program) {
        processes[program.id]?.terminate()
        // Programme wie Steam starten sich selbst neu oder laufen in Unterprozessen weiter:
        // alle Prozesse dieser exe in den Flaschen beenden.
        let exeName = program.exeURL.lastPathComponent
        for bottle in bottles where bottle.programs.contains(where: { $0.id == program.id }) {
            for info in BottleProcesses.list(prefix: bottle.prefixURL)
            where BottleProcesses.matches(info, exeName: exeName) {
                kill(info.pid, SIGTERM)
            }
        }
    }

    func killAll(in bottleID: Bottle.ID) {
        guard let bottle = bottle(bottleID) else { return }
        engine.killAll(in: bottle)
        appendLog("■ Beende alle Programme in „\(bottle.name)“ …\n")
        // wineserver -k reicht nicht, wenn der wineserver schon weg ist: Dann hängen die Prozesse
        // verwaist herum (Fenster schwarz). Nach kurzer Wartezeit alles Übrige per pid beenden.
        let prefix = bottle.prefixURL
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            let leftovers = await Task.detached { BottleProcesses.list(prefix: prefix) }.value
            for info in leftovers { kill(info.pid, SIGKILL) }
            self?.appendLog(leftovers.isEmpty
                ? "■ Alle Programme in „\(bottle.name)“ beendet\n"
                : "■ \(leftovers.count) hängende Prozesse in „\(bottle.name)“ hart beendet\n")
        }
    }

    /// Startet ein Wine-Werkzeug wie winecfg, regedit oder taskmgr.
    func runTool(_ tool: String, in bottleID: Bottle.ID) {
        guard let bottle = bottle(bottleID) else { return }
        appendLog("▶ \(tool) in „\(bottle.name)“\n")
        do {
            try engine.launch(
                arguments: [tool],
                in: bottle,
                output: { [weak self] text in
                    Task { @MainActor in self?.appendEngineOutput(text) }
                },
                completion: { _ in }
            )
        } catch {
            lastError = error.localizedDescription
        }
    }

    /// Der von Aether gestartete Wine-Prozess ist beendet. Das Programm kann aber noch laufen
    /// (Steam startet sich z.B. selbst neu, Hilfsprozesse laufen weiter).
    private func loaderExited(_ program: Program, in bottleID: Bottle.ID, status: Int32) {
        processes[program.id] = nil
        waitUntilFinished(program, in: bottleID, status: status)
    }

    /// Meldet das Programm erst als beendet, wenn in der Flasche keine Programm-Prozesse mehr laufen
    /// (Wines eigene Dienste wie services.exe oder explorer.exe zählen nicht).
    private func waitUntilFinished(_ program: Program, in bottleID: Bottle.ID, status: Int32?) {
        guard let prefix = bottle(bottleID)?.prefixURL else {
            programFinished(program, in: bottleID, status: status)
            return
        }
        Task { [weak self] in
            while true {
                let busy = await Task.detached { BottleProcesses.hasProgramProcesses(prefix: prefix) }.value
                if !busy { break }
                try? await Task.sleep(for: .seconds(2))
            }
            self?.programFinished(program, in: bottleID, status: status)
        }
    }

    private func programFinished(_ program: Program, in bottleID: Bottle.ID, status: Int32?) {
        guard processes[program.id] == nil else { return }   // inzwischen neu gestartet
        runningPrograms.remove(program.id)
        appendLog("■ \(program.name) beendet\(status.map { " (Code \($0))" } ?? "")\n")

        // Windows-Steam beendet sich nach jedem Selbstupdate, um neu zu starten. Unter Wine stürzt
        // der alte Prozess dabei ab („nested exception“, Code 1) und der Neustart passiert nie.
        // Darum startet Aether Steam selbst neu – aber nur, wenn das Log seit dem letzten Start
        // ein frisch installiertes Update zeigt, höchstens 3× pro Klick, mit Abstand, nie parallel.
        guard let started = launchDates[program.id],
              let launcher = Launcher.allCases.first(where: { $0.programName == program.name }),
              let bottle = bottle(bottleID)
        else { return }
        let since = max(started, lastAutoRestart[program.id] ?? .distantPast)
        guard launcher.finishedSelfUpdate(exePath: program.exePath, since: since) else { return }

        let count = autoRestarts[program.id, default: 0]
        guard count < maxAutoRestarts else {
            appendLog("✖ \(launcher.displayName) hat sich \(count)× aktualisiert und startet nicht durch. Bitte noch einmal öffnen.\n")
            return
        }
        if let last = lastAutoRestart[program.id], Date().timeIntervalSince(last) < 20 {
            appendLog("✖ \(launcher.displayName) hat sich gerade erst neu gestartet – kein weiterer automatischer Neustart.\n")
            return
        }
        autoRestarts[program.id] = count + 1
        lastAutoRestart[program.id] = Date()
        appendLog("↻ \(launcher.displayName) hat sich aktualisiert – starte neu (\(count + 1)/\(maxAutoRestarts)) …\n")
        let exeName = program.exeURL.lastPathComponent
        let prefix = bottle.prefixURL
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard let self, !self.runningPrograms.contains(program.id), self.processes[program.id] == nil,
                  !BottleProcesses.isRunning(exeName: exeName, prefix: prefix)
            else { return }
            self.launch(program, in: bottleID, backend: self.activeBackend[program.id] ?? .dxmt)
        }
    }

    // MARK: - Launcher (Steam, Epic)

    /// Flasche und Programm eines schon installierten Launchers.
    func installedLauncher(_ launcher: Launcher) -> (bottle: Bottle, program: Program)? {
        guard let bottle = bottles.first(where: { $0.name == launcher.bottleName }),
              let program = bottle.programs.first(where: { $0.name == launcher.programName }),
              FileManager.default.fileExists(atPath: program.exePath)
        else { return nil }
        return (bottle, program)
    }

    func isInstallingLauncher(_ launcher: Launcher) -> Bool {
        launcherStatus[launcher] != nil
    }

    func openLauncher(_ launcher: Launcher) {
        guard let (bottle, program) = installedLauncher(launcher) else {
            lastError = "\(launcher.displayName) ist noch nicht installiert."
            return
        }
        selection = bottle.id
        run(program, in: bottle.id)
    }

    /// Lädt den Windows-Installer herunter, installiert ihn still in einer eigenen Flasche
    /// und nimmt den Launcher als Programm auf.
    func installLauncher(_ launcher: Launcher) {
        guard !isInstallingLauncher(launcher) else { return }
        refreshEngineStatus()
        guard engineInstalled else {
            lastError = "Bitte zuerst die Aether Engine installieren."
            return
        }

        let bottle = bottles.first { $0.name == launcher.bottleName }
            ?? createBottle(named: launcher.bottleName)
        selection = bottle.id

        launcherStatus[launcher] = "Lade Installer herunter …"
        appendLog("⬇ Lade \(launcher.displayName)-Installer: \(launcher.installerURL.absoluteString)\n")

        Task { [weak self] in
            let installer: URL
            do {
                installer = try await launcher.downloadInstaller { [weak self] progress in
                    self?.launcherStatus[launcher] = "Lade herunter … \(Int(progress * 100)) %"
                }
            } catch {
                self?.launcherFailed(launcher, error.localizedDescription)
                return
            }
            guard let self else { return }

            launcherStatus[launcher] = "Installiere …"
            appendLog("▶ Installiere \(launcher.displayName) in „\(bottle.name)“\n")
            do {
                try engine.launch(
                    arguments: launcher.installArguments(installerPath: installer.path),
                    workingDirectory: installer.deletingLastPathComponent(),
                    in: bottle,
                    output: { [weak self] text in
                        Task { @MainActor in self?.appendEngineOutput(text) }
                    },
                    completion: { [weak self] status in
                        Task { @MainActor in self?.launcherInstallFinished(launcher, bottleID: bottle.id, status: status) }
                    }
                )
            } catch {
                launcherFailed(launcher, error.localizedDescription)
            }
        }
    }

    private func launcherInstallFinished(_ launcher: Launcher, bottleID: Bottle.ID, status: Int32) {
        appendLog("■ \(launcher.displayName)-Installer beendet (Code \(status))\n")
        guard let index = bottles.firstIndex(where: { $0.id == bottleID }) else {
            launcherFailed(launcher, "Die Flasche „\(launcher.bottleName)“ gibt es nicht mehr.")
            return
        }
        guard let exe = launcher.findInstalledExe(in: bottles[index]) else {
            let searched = launcher.expectedExePaths
                .map { bottles[index].driveC.appendingPathComponent($0).path }
                .joined(separator: "\n")
            launcherFailed(launcher, "\(launcher.displayName) wurde nach der Installation nicht gefunden (Code \(status)). Gesucht in:\n\(searched)")
            return
        }

        if let existing = bottles[index].programs.firstIndex(where: { $0.name == launcher.programName }) {
            bottles[index].programs[existing].exePath = exe.path
            bottles[index].programs[existing].arguments = launcher.launchArguments
        } else {
            bottles[index].programs.append(
                Program(name: launcher.programName, exePath: exe.path, arguments: launcher.launchArguments)
            )
        }
        save()
        selection = bottleID
        launcherStatus[launcher] = nil
        appendLog("✓ \(launcher.programName) installiert: \(exe.path)\n")
    }

    private func launcherFailed(_ launcher: Launcher, _ message: String) {
        launcherStatus[launcher] = nil
        lastError = message
        appendLog("✖ \(message)\n")
    }

    // MARK: - Notausgang

    /// Namen der laufenden Spiele/Programme (ohne Steam/Epic und Wines Dienste).
    func runningGameNames() -> [String] {
        var names: [String] = []
        for bottle in bottles {
            for info in BottleProcesses.gameProcesses(prefix: bottle.prefixURL) {
                let name = BottleProcesses.programName(of: info)
                if !names.contains(name) { names.append(name) }
            }
        }
        return names
    }

    var hasRunningGames: Bool { !runningGameNames().isEmpty }

    /// Beendet alle Spiele sofort (Steam/Epic laufen weiter). Gibt die Anzahl beendeter Prozesse zurück.
    @discardableResult
    func killRunningGames() -> Int {
        var count = 0
        for bottle in bottles {
            let victims = BottleProcesses.gameProcesses(prefix: bottle.prefixURL)
            for info in victims { kill(info.pid, SIGKILL); count += 1 }
            if !victims.isEmpty {
                let names = Set(victims.map(BottleProcesses.programName)).sorted().joined(separator: ", ")
                appendLog("■ Notausgang: \(names) in „\(bottle.name)“ sofort beendet\n")
            }
        }
        return count
    }

    // MARK: - Metal-Grafik (DXMT)

    func installDXMT() {
        guard !dxmt.isBusy else { return }
        appendLog("⬇ Lade Metal-Grafik (DXMT \(DXMTInstaller.version)) …\n")
        Task {
            await dxmt.install()
            switch dxmt.phase {
            case .done:
                appendLog("✓ DXMT installiert. Programme nutzen es ab ihrem nächsten Start (Steam einmal beenden und neu öffnen).\n")
            case .failed(let message):
                appendLog("✖ \(message)\n")
                lastError = message
            default: break
            }
        }
    }

    // MARK: - Steam-Spiele

    var gameAppsFolder: URL { GameAppMaker.folder(useSystemFolder: gameAppsInSystemFolder) }

    /// Liest die Spiele aller Flaschen neu und gleicht die Mac-Apps ab.
    func refreshGames() {
        var all: [Bottle.ID: [SteamGame]] = [:]
        for bottle in bottles {
            let games = SteamLibrary.games(in: bottle)
            if !games.isEmpty { all[bottle.id] = games }
        }
        updateDownloadStats(all)
        if all != steamGames { steamGames = all }
        // Mac-Apps nur abgleichen, wenn sich die Menge der fertigen Spiele geändert hat.
        let installed = Set(all.flatMap { bottleID, games in
            games.filter(\.isInstalled).map { "\(bottleID.uuidString)-\($0.appID)" } })
        if installed != lastInstalledGames {
            lastInstalledGames = installed
            syncGameApps()
        }
    }

    // MARK: - Spiele löschen

    /// Spiele, die gerade gelöscht werden (für die Anzeige). Schlüssel: AppID
    var deletingGames: [String: String] = [:]
    /// Hinweis nach erfolgreichem Löschen (wird als Meldung gezeigt).
    var notice: String?

    func isGameRunning(_ game: SteamGame, in bottle: Bottle) -> Bool {
        let marker = "\\common\\\(game.installDir.lowercased())\\"
        return BottleProcesses.list(prefix: bottle.prefixURL).contains { $0.commandLine.lowercased().contains(marker) }
    }

    /// Löscht ein Spiel endgültig. Läuft Steam, deinstalliert Steam es selbst (Steam fragt dann noch
    /// einmal nach), damit Steams Bibliothek stimmt; danach räumt Aether alle Reste weg.
    func deleteGame(_ game: SteamGame, in bottleID: Bottle.ID, includingSaves: Bool) {
        guard let bottle = bottle(bottleID), deletingGames[game.appID] == nil else { return }
        if isGameRunning(game, in: bottle) {
            lastError = "\(game.name) läuft noch. Bitte erst beenden (⌘Q oder ⌃⌥⌘Q)."
            return
        }
        let freeBefore = freeDiskSpace ?? 0
        deletingGames[game.appID] = "Wird gelöscht …"
        appendLog("🗑 Lösche \(game.name) …\n")

        Task { [weak self] in
            guard let self else { return }
            let steamRunning = BottleProcesses.isRunning(exeName: "steam.exe", prefix: bottle.prefixURL)
            if steamRunning, let steam = bottle.programs.first(where: { $0.name == Launcher.steam.programName }) {
                self.deletingGames[game.appID] = "Steam deinstalliert … (bitte in Steam bestätigen)"
                _ = try? self.engine.launch(
                    arguments: [steam.exePath, "steam://uninstall/\(game.appID)"],
                    workingDirectory: steam.exeURL.deletingLastPathComponent(), in: bottle,
                    loader: steam.usesAppBundle ? self.bundleLoader(for: steam, backend: self.activeBackend[steam.id] ?? .dxmt) : nil,
                    output: { _ in }, completion: { _ in })
                // Warten, bis Steam das Spiel entfernt hat (höchstens 3 Minuten).
                let manifests = SteamLibrary.libraryFolders(in: bottle).map { $0.appendingPathComponent("appmanifest_\(game.appID).acf") }
                var removed = false
                for _ in 0..<90 {
                    try? await Task.sleep(for: .seconds(2))
                    if !manifests.contains(where: { FileManager.default.fileExists(atPath: $0.path) }) { removed = true; break }
                }
                if !removed {
                    self.deletingGames[game.appID] = nil
                    self.lastError = "Steam hat \(game.name) nicht deinstalliert (abgebrochen?). Es wurde nichts gelöscht."
                    self.appendLog("✖ Löschen von \(game.name) abgebrochen\n")
                    return
                }
            }

            // Reste (bzw. alles, wenn Steam aus ist) selbst entfernen
            self.deletingGames[game.appID] = "Räume Reste auf …"
            let plan = await Task.detached { GameRemover.plan(for: game, in: bottle) }.value
            let result = await Task.detached { GameRemover.execute(plan, includingSaves: includingSaves) }.value

            // Windows-Registry: Deinstallations-Eintrag des Spiels
            for key in ["HKLM\\Software\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\Steam App \(game.appID)",
                        "HKLM\\Software\\Wow6432Node\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\Steam App \(game.appID)"] {
                _ = try? self.engine.launch(arguments: ["reg", "delete", key, "/f"], in: bottle,
                                            output: { _ in }, completion: { _ in })
            }

            // Aethers eigene Einträge
            if let index = self.bottles.firstIndex(where: { $0.id == bottleID }) {
                self.bottles[index].gameArguments?[game.appID] = nil
                self.save()
            }
            CoverCache.images["\(bottleID.uuidString)-\(game.appID)"] = nil
            self.deletingGames[game.appID] = nil
            self.refreshGames()

            let freedNow = max((self.freeDiskSpace ?? 0) - freeBefore, result.freed)
            let freed = ByteCountFormatter.string(fromByteCount: freedNow, countStyle: .file)
            for error in result.errors { self.appendLog("✖ \(error)\n") }
            self.appendLog("✓ \(game.name) gelöscht – \(freed) frei\(includingSaves ? " (inkl. Spielstände)" : "")\n")
            self.notice = result.errors.isEmpty
                ? "\(game.name) wurde gelöscht. \(freed) sind wieder frei."
                : "\(game.name) wurde gelöscht, aber nicht alles ließ sich entfernen (siehe Protokoll). \(freed) frei."
        }
    }

    // MARK: - Download-Geschwindigkeit

    /// Geschwindigkeit (Bytes/s, gleitend gemittelt) und Restzeit pro Spiel.
    struct DownloadStats: Equatable {
        var bytesPerSecond: Double = 0
        var remaining: TimeInterval?
    }

    var downloadStats: [String: DownloadStats] = [:]   // Schlüssel: AppID
    @ObservationIgnored private var lastInstalledGames: Set<String> = []
    @ObservationIgnored private var lastSample: [String: (time: Date, bytes: Int64, phase: SteamGame.Phase)] = [:]

    private func updateDownloadStats(_ all: [Bottle.ID: [SteamGame]]) {
        let now = Date()
        var stats: [String: DownloadStats] = [:]
        for (bottleID, games) in all {
            for game in games where game.isBusy {
                // Fortschritt der aktuellen Phase; schreibt Steam selten, zählt der Download-Ordner mit.
                var bytes = game.phase == .installing ? game.bytesStaged : game.bytesDownloaded
                var total = game.phase == .installing ? game.bytesToStage : game.bytesToDownload
                if game.phase == .downloading, let bottle = bottle(bottleID),
                   let folder = SteamLibrary.downloadingFolderSize(appID: game.appID, in: bottle), folder > bytes {
                    bytes = folder
                    total = max(total, folder)
                }
                var entry = downloadStats[game.appID] ?? DownloadStats()
                if let last = lastSample[game.appID], last.phase == game.phase {
                    let dt = now.timeIntervalSince(last.time)
                    let delta = Double(bytes - last.bytes)
                    if dt > 0.5, delta >= 0 {
                        let instant = delta / dt
                        // Gleitender Mittelwert, damit die Anzeige nicht springt.
                        entry.bytesPerSecond = entry.bytesPerSecond == 0 ? instant : entry.bytesPerSecond * 0.8 + instant * 0.2
                    }
                } else {
                    entry.bytesPerSecond = 0
                }
                if game.phase == .paused || game.phase == .queued { entry.bytesPerSecond = 0 }
                entry.remaining = entry.bytesPerSecond > 1024 && total > bytes
                    ? Double(total - bytes) / entry.bytesPerSecond : nil
                lastSample[game.appID] = (now, bytes, game.phase)
                stats[game.appID] = entry
            }
        }
        lastSample = lastSample.filter { stats[$0.key] != nil }
        if stats != downloadStats { downloadStats = stats }
    }

    /// Fertig installierte Spiele bekommen eine Mac-App, deinstallierte verlieren sie.
    func syncGameApps() {
        let folder = gameAppsFolder
        var wanted: [String: (SteamGame, Bottle)] = [:]   // appID → Spiel
        for bottle in bottles {
            for game in steamGames[bottle.id] ?? [] where game.isInstalled {
                wanted[game.appID] = (game, bottle)
            }
        }
        // Löschen: von Aether angelegte Apps, deren Spiel nicht mehr installiert ist (beide Ordner).
        for dir in Set([GameAppMaker.userFolder, GameAppMaker.systemFolder, folder]) {
            for existing in GameAppMaker.existingApps(in: dir) {
                let keep = dir == folder && wanted[existing.appID] != nil
                if !keep {
                    GameAppMaker.remove(existing.app)
                    appendLog("🗑 Mac-App entfernt: \(existing.app.lastPathComponent)\n")
                }
            }
        }
        // Anlegen: fehlende Apps für installierte Spiele.
        for (game, bottle) in wanted.values where !GameAppMaker.exists(for: game, in: folder) {
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let app = try GameAppMaker.create(for: game, bottle: bottle, in: folder)
                appendLog("✓ Mac-App erstellt: \(app.path)\n")
            } catch {
                appendLog("✖ Mac-App für \(game.name) nicht möglich: \(error.localizedDescription)\n")
            }
        }
    }

    /// Manuell (neu) anlegen, z.B. per Knopf.
    func createGameApp(_ game: SteamGame, in bottleID: Bottle.ID) {
        guard let bottle = bottle(bottleID) else { return }
        do {
            try FileManager.default.createDirectory(at: gameAppsFolder, withIntermediateDirectories: true)
            let app = try GameAppMaker.create(for: game, bottle: bottle, in: gameAppsFolder)
            appendLog("✓ Mac-App erstellt: \(app.path)\n")
            NSWorkspace.shared.activateFileViewerSelecting([app])
        } catch {
            lastError = "Mac-App konnte nicht erstellt werden: \(error.localizedDescription)"
        }
    }

    /// Startet ein Steam-Spiel: läuft Steam schon, bekommt es die Adresse weitergereicht,
    /// sonst startet Aether Steam (ohne Fenster) direkt mit dem Spiel.
    func runSteamGame(appID: String, in bottleID: Bottle.ID) {
        guard let bottle = bottle(bottleID),
              let steam = bottle.programs.first(where: { $0.name == Launcher.steam.programName })
        else {
            lastError = "In dieser Flasche ist Steam nicht eingerichtet."
            return
        }
        // -applaunch reicht (anders als steam://rungameid) eigene Startargumente an das Spiel weiter.
        let launch = ["-applaunch", appID] + gameArguments(appID: appID, in: bottleID)
        let game = steamGames[bottleID]?.first { $0.appID == appID }
        let name = game?.name ?? appID
        // DirectX-12-Spiele brauchen D3DMetal. Steams Spiele laufen mit Steams Grafik-DLLs,
        // also muss dafür Steam selbst mit D3DMetal laufen.
        let needsDX12 = game.map { steamGameNeedsDX12($0, in: bottle) } ?? false
        guard let backend = resolveBackend(
            for: bottle, needsDX12: needsDX12, name: name,
            retry: { [weak self] in self?.runSteamGame(appID: appID, in: bottleID) },
            fallback: { [weak self] in self?.runSteamGame(appID: appID, in: bottleID, backend: .dxmt) })
        else { return }
        runSteamGame(appID: appID, in: bottleID, backend: backend)
    }

    private func runSteamGame(appID: String, in bottleID: Bottle.ID, backend: RenderBackend) {
        guard let bottle = bottle(bottleID),
              let steam = bottle.programs.first(where: { $0.name == Launcher.steam.programName })
        else { return }
        let launch = ["-applaunch", appID] + gameArguments(appID: appID, in: bottleID)
        let name = steamGames[bottleID]?.first { $0.appID == appID }?.name ?? appID
        let steamRunning = BottleProcesses.isRunning(exeName: "steam.exe", prefix: bottle.prefixURL)
        // Läuft Steam mit der falschen Grafik, Steam beenden und passend neu starten. D3DMetal kann
        // auch DirectX 11; darum bleibt ein Steam mit D3DMetal für alle Spiele so, wie es ist.
        let current = activeBackend[steam.id]
        if steamRunning, backend == .d3dMetal, current != .d3dMetal {
            appendLog("↻ \(name) braucht DirectX 12: Steam wird mit D3DMetal neu gestartet …\n")
            restartSteam(steam, in: bottleID) { [weak self] in
                self?.run(steam, in: bottleID, extraArguments: ["-silent"] + launch, backend: .d3dMetal)
            }
            return
        }
        appendLog("▶ Starte \(name) über Steam\n")
        if steamRunning {
            // Ein zweites steam.exe übergibt die Adresse an das laufende Steam und beendet sich.
            do {
                try engine.launch(
                    arguments: [steam.exePath] + launch,
                    workingDirectory: steam.exeURL.deletingLastPathComponent(),
                    in: bottle,
                    loader: steam.usesAppBundle ? bundleLoader(for: steam, backend: current ?? backend) : nil,
                    output: { [weak self] text in Task { @MainActor in self?.appendEngineOutput(text) } },
                    completion: { _ in })
            } catch {
                lastError = error.localizedDescription
            }
        } else {
            run(steam, in: bottleID, extraArguments: ["-silent"] + launch, backend: backend)
        }
    }

    /// Braucht ein Steam-Spiel DirectX 12? Nicht bei Unity/Unreal mit Aethers „-dx11“-Voreinstellung
    /// und nicht, wenn eigene Startargumente gesetzt sind (die entscheiden dann selbst).
    private func steamGameNeedsDX12(_ game: SteamGame, in bottle: Bottle) -> Bool {
        let args = gameArguments(appID: game.appID, in: bottle.id)
        if args.contains(where: { ["-dx12", "-d3d12", "-force-d3d12"].contains($0.lowercased()) }) { return true }
        if !args.isEmpty { return false }
        guard let folder = SteamLibrary.gameFolder(game, in: bottle) else { return false }
        return DX12Detector.needsDX12(folder: folder)
    }

    /// Beendet Steam (samt Hilfsprozessen) und ruft danach `then` auf.
    private func restartSteam(_ steam: Program, in bottleID: Bottle.ID, then: @escaping @MainActor () -> Void) {
        guard let bottle = bottle(bottleID) else { return }
        let prefix = bottle.prefixURL
        stop(steam)
        Task { [weak self] in
            for attempt in 0..<30 {
                let running = await Task.detached {
                    BottleProcesses.list(prefix: prefix).contains {
                        BottleProcesses.matches($0, exeName: "steam.exe") || BottleProcesses.matches($0, exeName: "steamwebhelper.exe")
                    }
                }.value
                if !running { break }
                if attempt == 20 {
                    for info in BottleProcesses.list(prefix: prefix)
                    where BottleProcesses.matches(info, exeName: "steam.exe") || BottleProcesses.matches(info, exeName: "steamwebhelper.exe") {
                        kill(info.pid, SIGKILL)
                    }
                }
                try? await Task.sleep(for: .seconds(0.5))
            }
            guard let self else { return }
            self.runningPrograms.remove(steam.id)
            self.processes[steam.id] = nil
            try? await Task.sleep(for: .seconds(1))
            then()
        }
    }

    // MARK: - D3DMetal (Game Porting Toolkit)

    /// Übernimmt D3DMetal aus der GPTK-DMG, die der Nutzer ausgewählt hat.
    func importGPTK(from url: URL) {
        guard !d3dMetal.isBusy else { return }
        appendLog("⬇ Übernehme D3DMetal aus „\(url.lastPathComponent)“ …\n")
        Task {
            await d3dMetal.importFrom(url)
            switch d3dMetal.phase {
            case .done:
                appendLog("✓ D3DMetal \(D3DMetalInstaller.version ?? "") eingerichtet. DirectX-12-Spiele laufen jetzt über Metal.\n")
                if let request = gptkRequest {
                    gptkRequest = nil
                    request.retry()
                }
            case .failed(let message):
                appendLog("✖ \(message)\n")
            default: break
            }
        }
    }

    /// GPTK-Hinweis schließen; mit `tryAnyway` das Spiel trotzdem ohne D3DMetal starten.
    func dismissGPTKRequest(tryAnyway: Bool) {
        guard let request = gptkRequest else { return }
        gptkRequest = nil
        if tryAnyway { request.fallback() }
    }

    /// Startargumente eines Spiels: eigene Einstellung, sonst Aethers Voreinstellung.
    func gameArguments(appID: String, in bottleID: Bottle.ID) -> [String] {
        guard let bottle = bottle(bottleID) else { return [] }
        if let own = bottle.gameArguments?[appID] { return own }
        if let preset = SteamLibrary.defaultArguments[appID] { return preset }
        // Trick aus der Kompatibilitätsliste (z.B. „-dx11“).
        if let args = compatibility.entry(steamAppID: appID)?.args { return args }
        // Sonst je nach Spiel-Engine automatisch DirectX 11 erzwingen.
        guard let game = steamGames[bottleID]?.first(where: { $0.appID == appID }) else { return [] }
        return SteamLibrary.automaticArguments(for: SteamLibrary.engine(of: game, in: bottle))
    }

    func setGameArguments(_ text: String, appID: String, in bottleID: Bottle.ID) {
        guard let index = bottles.firstIndex(where: { $0.id == bottleID }) else { return }
        let args = text.split(separator: " ").map(String.init)
        var all = bottles[index].gameArguments ?? [:]
        all[appID] = args
        bottles[index].gameArguments = all
        save()
        appendLog("ℹ Startargumente für Spiel \(appID): \(args.isEmpty ? "(keine)" : args.joined(separator: " "))\n")
    }

    /// Verarbeitet aether://run-steam-game/<Flasche>/<AppID> (von den Spiele-Apps).
    func handleURL(_ url: URL) {
        guard url.scheme == "aether" else { return }
        let parts = url.pathComponents.filter { $0 != "/" }
        if url.host == "run-steam-game", parts.count >= 2, let bottleID = UUID(uuidString: parts[0]) {
            runSteamGame(appID: parts[1], in: bottleID)
        }
    }

    /// Freier Speicherplatz auf dem Laufwerk mit den Flaschen.
    var freeDiskSpace: Int64? {
        let values = try? AetherPaths.root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }

    // MARK: - Log

    func appendLog(_ text: String) {
        log += text
        if log.count > maxLogLength {
            log = String(log.suffix(maxLogLength))
        }
    }

    /// Ausgabe der Engine ins Log – ohne die langen MoltenVK-/Vulkan-Infoblöcke.
    @ObservationIgnored private var partialEngineLine = ""

    func appendEngineOutput(_ text: String) {
        let combined = partialEngineLine + text
        var lines = combined.components(separatedBy: "\n")
        partialEngineLine = lines.removeLast()   // unvollständige letzte Zeile aufheben
        let kept = lines.filter { line in
            !(line.hasPrefix("[mvk-") || line.hasPrefix("\t") || line.hasPrefix("  ")
              || line.contains("VK_") || line.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        if !kept.isEmpty {
            let text = kept.joined(separator: "\n")
                .replacingOccurrences(of: "wine: ", with: "Engine: ")
                .replacingOccurrences(of: "Wine ", with: "Engine ")
            appendLog(text + "\n")
        }
    }

    func clearLog() {
        log = ""
    }
}

/// Hinweis „Dieses Spiel braucht DirectX 12 – bitte Game Porting Toolkit laden“.
struct GPTKRequest: Identifiable {
    let id = UUID()
    let gameName: String
    /// Nach dem Einrichten von D3DMetal: noch einmal versuchen (dann mit D3DMetal).
    let retry: @MainActor () -> Void
    /// Trotzdem ohne D3DMetal starten.
    let fallback: @MainActor () -> Void
}
