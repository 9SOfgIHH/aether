import Darwin
import Foundation

/// Findet die Mac-Prozesse, die zu einer Flasche gehören.
///
/// Jeder Windows-Prozess ist unter Wine ein eigener Mac-Prozess. Alle tragen die Umgebungs-
/// variable WINEPREFIX der Flasche – daran erkennt Aether sie, auch wenn Steam sich selbst
/// neu startet oder Hilfsprozesse (steamwebhelper) startet.
enum BottleProcesses {
    struct Info {
        let pid: pid_t
        /// Kommandozeile, wie Wine sie setzt, z.B. „C:\Program Files (x86)\Steam\steam.exe“.
        let commandLine: String
    }

    /// Alle Prozesse des aktuellen Nutzers mit WINEPREFIX = prefix.
    static func list(prefix: URL) -> [Info] {
        let wanted = "WINEPREFIX=" + prefix.path
        let wantedSlash = wanted.hasSuffix("/") ? String(wanted.dropLast()) : wanted + "/"
        return allPIDs().compactMap { pid in
            guard pid != getpid(), let (args, env) = arguments(of: pid) else { return nil }
            // Wine schreibt die Argumentliste um (z.B. „C:\…\steam.exe“); dadurch können Umgebungs-
            // variablen in die „Argumente“ rutschen. Darum im ganzen Block nach WINEPREFIX suchen.
            let all = args + env
            guard all.contains(wanted) || all.contains(wantedSlash) else { return nil }
            let command = args.filter { !$0.contains("=") || $0.hasPrefix("C:") || $0.hasPrefix("/") }
            return Info(pid: pid, commandLine: command.joined(separator: " "))
        }
    }

    /// Läuft in der Flasche noch irgendein Prozess (inkl. wineserver)?
    static func anyRunning(prefix: URL) -> Bool {
        !list(prefix: prefix).isEmpty
    }

    /// Läuft in der Flasche ein Prozess dieser exe (Vergleich über den Dateinamen, z.B. steam.exe)?
    static func isRunning(exeName: String, prefix: URL) -> Bool {
        list(prefix: prefix).contains { matches($0, exeName: exeName) }
    }

    static func matches(_ info: Info, exeName: String) -> Bool {
        let name = exeName.lowercased()
        let cmd = info.commandLine.lowercased()
        return cmd.contains("\\" + name) || cmd.contains("/" + name) || cmd.hasPrefix(name)
    }

    /// Wines eigene Hintergrunddienste – sie laufen in jeder Flasche und zählen nicht als Programm.
    private static let wineSystemProcesses = [
        "wineserver", "\\services.exe", "\\winedevice.exe", "\\plugplay.exe", "\\svchost.exe",
        "\\explorer.exe", "\\rpcss.exe", "\\conhost.exe", "\\tabtip.exe", "start.exe",
        "\\wineboot.exe", "\\rundll32.exe setupapi",
    ]

    /// Launcher-Prozesse, die beim Notausgang weiterlaufen dürfen.
    private static let launcherProcesses = [
        "\\steam.exe", "/steam.exe", "\\steamwebhelper.exe", "\\steamservice.exe", "\\gldriverquery",
        "\\vulkandriverquery", "\\epicgameslauncher.exe", "\\epicwebhelper.exe", "\\unrealcefsubprocess.exe",
    ]

    /// Prozesse von Spielen/Programmen: ohne Wines Dienste und ohne Launcher (Steam, Epic).
    static func gameProcesses(prefix: URL) -> [Info] {
        list(prefix: prefix).filter { info in
            let cmd = info.commandLine.lowercased()
            return !wineSystemProcesses.contains { cmd.contains($0) }
                && !launcherProcesses.contains { cmd.contains($0) }
                && !cmd.hasSuffix("/wineserver") && !cmd.contains("/bin/wineserver")
        }
    }

    /// „C:\…\Bus Manager 26.exe --type=gpu“ → „Bus Manager 26“
    static func programName(of info: Info) -> String {
        let cmd = info.commandLine
        if let range = cmd.range(of: "[^\\\\/]+\\.exe", options: [.regularExpression, .caseInsensitive]) {
            return String(cmd[range].dropLast(4))
        }
        return String(cmd.prefix(40))
    }

    /// Läuft in der Flasche noch etwas anderes als Wines Hintergrunddienste?
    static func hasProgramProcesses(prefix: URL) -> Bool {
        list(prefix: prefix).contains { info in
            let cmd = info.commandLine.lowercased()
            return !wineSystemProcesses.contains { cmd.contains($0) }
        }
    }

    // MARK: - Intern

    private static func allPIDs() -> [pid_t] {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_UID, Int32(getuid())]
        var size = 0
        guard sysctl(&mib, 4, nil, &size, nil, 0) == 0, size > 0 else { return [] }
        let count = size / MemoryLayout<kinfo_proc>.stride + 16
        var procs = [kinfo_proc](repeating: kinfo_proc(), count: count)
        size = count * MemoryLayout<kinfo_proc>.stride
        guard sysctl(&mib, 4, &procs, &size, nil, 0) == 0 else { return [] }
        let n = size / MemoryLayout<kinfo_proc>.stride
        return procs.prefix(n).map { $0.kp_proc.p_pid }.filter { $0 > 0 }
    }

    /// Argumente und Umgebung eines Prozesses (KERN_PROCARGS2).
    private static func arguments(of pid: pid_t) -> ([String], [String])? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0, size > 4 else { return nil }

        let argc = Int(buffer.withUnsafeBytes { $0.load(as: Int32.self) })
        var index = 4
        // Pfad der ausführbaren Datei überspringen, dann Null-Bytes.
        while index < size && buffer[index] != 0 { index += 1 }
        while index < size && buffer[index] == 0 { index += 1 }

        var strings: [String] = []
        var start = index
        while index < size {
            if buffer[index] == 0 {
                if index > start {
                    strings.append(String(decoding: buffer[start..<index], as: UTF8.self))
                }
                start = index + 1
            }
            index += 1
        }
        guard strings.count >= argc else { return (strings, []) }
        return (Array(strings.prefix(argc)), Array(strings.dropFirst(argc)))
    }
}
