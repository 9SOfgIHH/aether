import AppKit
import Foundation

/// D3DMetal: Apples Übersetzung von DirectX 11/12 nach Metal aus dem „Game Porting Toolkit“ (GPTK).
///
/// Apples Lizenz erlaubt nicht, D3DMetal mit Aether weiterzugeben. Darum lädt der Nutzer das GPTK
/// selbst (kostenlos, mit Apple-Account) von developer.apple.com, und Aether kopiert aus der
/// DMG nur den Ordner `redist/lib` nach Engines/d3dmetal:
///
///     Engines/d3dmetal/lib/external/D3DMetal.framework, libd3dshared.dylib
///     Engines/d3dmetal/lib/wine/x86_64-unix/d3d12.so → ../../external/libd3dshared.dylib  (usw.)
///     Engines/d3dmetal/lib/wine/x86_64-windows/d3d12.dll, dxgi.dll, d3d11.dll, …
///
/// Die Aether Engine selbst bleibt unverändert: Das App-Bundle eines Programms bekommt bei
/// D3DMetal einen eigenen DLL-Ordner (siehe AppBundler), so wie bei DXMT.
@MainActor
@Observable
final class D3DMetalInstaller {
    nonisolated static let root = AetherPaths.root.appendingPathComponent("Engines/d3dmetal", isDirectory: true)
    nonisolated static var lib: URL { root.appendingPathComponent("lib", isDirectory: true) }
    nonisolated static var unixDir: URL { lib.appendingPathComponent("wine/x86_64-unix", isDirectory: true) }
    nonisolated static var windowsDir: URL { lib.appendingPathComponent("wine/x86_64-windows", isDirectory: true) }

    /// Hier lädt man das Game Porting Toolkit (Anmeldung mit Apple-Account nötig, kostenlos).
    nonisolated static let downloadPage = URL(string: "https://developer.apple.com/download/all/?q=game%20porting%20toolkit")!

    nonisolated static var isInstalled: Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: lib.appendingPathComponent("external/D3DMetal.framework").path)
            && fm.fileExists(atPath: windowsDir.appendingPathComponent("d3d12.dll").path)
            && fm.fileExists(atPath: unixDir.appendingPathComponent("d3d12.so").path)
    }

    /// Die Windows-DLLs, die D3DMetal ersetzt (alle, für die es auch ein Unix-Modul gibt).
    nonisolated static var windowsDLLs: [String] {
        let items = (try? FileManager.default.contentsOfDirectory(atPath: windowsDir.path)) ?? []
        return items.filter { $0.hasSuffix(".dll") }.sorted()
    }

    /// Die Unix-Module (d3d12.so, dxgi.so, …), alles Verweise auf libd3dshared.dylib.
    nonisolated static var unixModules: [String] {
        let items = (try? FileManager.default.contentsOfDirectory(atPath: unixDir.path)) ?? []
        return items.filter { $0.hasSuffix(".so") }.sorted()
    }

    /// Version von D3DMetal (aus dem Framework), z.B. „3.0“.
    nonisolated static var version: String? {
        let plist = lib.appendingPathComponent("external/D3DMetal.framework/Resources/version.plist")
        guard let data = try? Data(contentsOf: plist),
              let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return nil }
        return dict["CFBundleShortVersionString"] as? String
    }

    enum Phase: Equatable {
        case idle, working(String), done, failed(String)
    }

    var phase: Phase = .idle
    var isBusy: Bool {
        if case .working = phase { return true }
        return false
    }

    enum ImportError: LocalizedError {
        case notFound, mount(String), copy(String)
        var errorDescription: String? {
            switch self {
            case .notFound:
                "In dieser Datei wurde D3DMetal nicht gefunden. Bitte die DMG „Game Porting Toolkit“ von Apple auswählen."
            case .mount(let text): "Die DMG konnte nicht geöffnet werden: \(text)"
            case .copy(let text): "Kopieren fehlgeschlagen: \(text)"
            }
        }
    }

    /// Übernimmt D3DMetal aus einer GPTK-DMG, einem geöffneten GPTK-Laufwerk oder einem Ordner.
    func importFrom(_ source: URL) async {
        phase = .working("Lese das Game Porting Toolkit …")
        do {
            try await Task.detached { try Self.importSync(source) }.value
            phase = .done
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    private nonisolated static func importSync(_ source: URL) throws {
        var mounted: [URL] = []
        defer { mounted.reversed().forEach(detach) }

        var searchRoots = [source]
        if source.pathExtension.lowercased() == "dmg" {
            let volume = try attach(source)
            mounted.append(volume)
            searchRoots = [volume]
        }
        var found = searchRoots.lazy.compactMap(findRedistLib).first
        // GPTK 2 und neuer: Die eigentlichen Dateien liegen in einer zweiten DMG
        // („Evaluation environment for Windows games x.y.dmg“) innerhalb der ersten.
        if found == nil {
            for root in searchRoots {
                for inner in nestedDMGs(in: root) {
                    guard let volume = try? attach(inner) else { continue }
                    mounted.append(volume)
                    if let lib = findRedistLib(volume) { found = lib; break }
                }
                if found != nil { break }
            }
        }
        guard let found else { throw ImportError.notFound }
        try install(from: found)
    }

    /// Sucht einen Ordner `lib`, der `external/D3DMetal.framework` und `wine/x86_64-unix` enthält.
    private nonisolated static func findRedistLib(_ root: URL) -> URL? {
        let fm = FileManager.default
        func isLib(_ url: URL) -> Bool {
            fm.fileExists(atPath: url.appendingPathComponent("external/D3DMetal.framework").path)
                && fm.fileExists(atPath: url.appendingPathComponent("wine/x86_64-unix").path)
        }
        if isLib(root) { return root }
        guard let walker = fm.enumerator(
            at: root, includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsPackageDescendants, .skipsHiddenFiles]) else { return nil }
        for case let url as URL in walker {
            if walker.level > 5 { walker.skipDescendants(); continue }
            if url.lastPathComponent == "lib", isLib(url) { return url }
        }
        return nil
    }

    private nonisolated static func nestedDMGs(in root: URL) -> [URL] {
        let fm = FileManager.default
        guard let walker = fm.enumerator(at: root, includingPropertiesForKeys: nil,
                                         options: [.skipsPackageDescendants, .skipsHiddenFiles]) else { return [] }
        var result: [URL] = []
        for case let url as URL in walker {
            if walker.level > 3 { walker.skipDescendants(); continue }
            if url.pathExtension.lowercased() == "dmg" { result.append(url) }
        }
        // Die „Evaluation environment“ zuerst probieren.
        return result.sorted { a, _ in a.lastPathComponent.lowercased().contains("evaluation") }
    }

    /// Kopiert external + die D3DMetal-Teile von wine/ nach Engines/d3dmetal.
    private nonisolated static func install(from source: URL) throws {
        let fm = FileManager.default
        let work = AetherPaths.root.appendingPathComponent("Engines/.d3dmetal-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: work) }
        let workLib = work.appendingPathComponent("lib", isDirectory: true)
        do {
            try fm.createDirectory(at: workLib.appendingPathComponent("wine/x86_64-unix"), withIntermediateDirectories: true)
            try fm.createDirectory(at: workLib.appendingPathComponent("wine/x86_64-windows"), withIntermediateDirectories: true)
            try ditto(source.appendingPathComponent("external"), workLib.appendingPathComponent("external"))

            // Ein D3DMetal-Modul ist ein Verweis auf libd3dshared.dylib. So nimmt Aether nur diese
            // Dateien – auch wenn der Ordner (z.B. aus einer anderen App) noch ganz Wine enthält.
            let srcUnix = source.appendingPathComponent("wine/x86_64-unix")
            let srcWindows = source.appendingPathComponent("wine/x86_64-windows")
            for item in try fm.contentsOfDirectory(atPath: srcUnix.path) where item.hasSuffix(".so") {
                let url = srcUnix.appendingPathComponent(item)
                guard url.resolvingSymlinksInPath().lastPathComponent == "libd3dshared.dylib" else { continue }
                let dll = String(item.dropLast(3)) + ".dll"
                let dllURL = srcWindows.appendingPathComponent(dll)
                guard fm.fileExists(atPath: dllURL.path) else { continue }
                try fm.createSymbolicLink(
                    atPath: workLib.appendingPathComponent("wine/x86_64-unix/\(item)").path,
                    withDestinationPath: "../../external/libd3dshared.dylib")
                try fm.copyItem(at: dllURL, to: workLib.appendingPathComponent("wine/x86_64-windows/\(dll)"))
            }
        } catch {
            throw ImportError.copy(error.localizedDescription)
        }
        guard fm.fileExists(atPath: workLib.appendingPathComponent("wine/x86_64-windows/d3d12.dll").path) else {
            throw ImportError.notFound
        }
        // Aus der DMG kopierte Dateien tragen eine Quarantäne-Markierung; die würde das Laden blockieren.
        let xattr = Process()
        xattr.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
        xattr.arguments = ["-dr", "com.apple.quarantine", work.path]
        try? xattr.run()
        xattr.waitUntilExit()

        try? fm.removeItem(at: root)
        try fm.moveItem(at: work, to: root)
    }

    private nonisolated static func ditto(_ from: URL, _ to: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = [from.path, to.path]
        let pipe = Pipe()
        process.standardError = pipe
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw ImportError.copy(String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
        }
    }

    private nonisolated static func attach(_ dmg: URL) throws -> URL {
        let mountPoint = FileManager.default.temporaryDirectory
            .appendingPathComponent("aether-gptk-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: mountPoint, withIntermediateDirectories: true)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        process.arguments = ["attach", dmg.path, "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", mountPoint.path]
        let out = Pipe()
        process.standardOutput = out
        process.standardError = out
        // Manche Apple-DMGs zeigen erst eine Lizenz an; „Y“ stimmt ihr wie im Finder zu.
        let input = Pipe()
        process.standardInput = input
        try process.run()
        input.fileHandleForWriting.write(Data("Y\n".utf8))
        try? input.fileHandleForWriting.close()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            try? FileManager.default.removeItem(at: mountPoint)
            throw ImportError.mount(String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return mountPoint
    }

    private nonisolated static func detach(_ mountPoint: URL) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        process.arguments = ["detach", mountPoint.path, "-force"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
        process.waitUntilExit()
        try? FileManager.default.removeItem(at: mountPoint)
    }
}

/// Erkennt Spiele, die nur mit DirectX 12 laufen (und darum D3DMetal brauchen).
enum DX12Detector {
    /// Braucht diese exe DirectX 12? Ja, wenn sie d3d12.dll fest einbindet und d3d11.dll nicht,
    /// oder wenn neben ihr Microsofts „Agility SDK“ (D3D12/D3D12Core.dll) liegt.
    static func needsDX12(exe: URL) -> Bool {
        let imports = PEImports.names(of: exe)
        if imports.contains("d3d11.dll") { return false }
        if imports.contains("d3d12.dll") { return true }
        let folder = exe.deletingLastPathComponent()
        return FileManager.default.fileExists(atPath: folder.appendingPathComponent("D3D12/D3D12Core.dll").path)
    }

    /// Für einen Spielordner (z.B. von Steam): die größeren exe-Dateien bis drei Ebenen tief prüfen.
    static func needsDX12(folder: URL) -> Bool {
        let fm = FileManager.default
        guard let walker = fm.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey],
                                         options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return false }
        let skip = ["unins", "crash", "redist", "setup", "vc_", "dxsetup", "dotnet", "report", "helper", "easyanticheat", "be_"]
        var exes: [URL] = []
        for case let url as URL in walker {
            if walker.level > 3 { walker.skipDescendants(); continue }
            guard url.pathExtension.lowercased() == "exe" else { continue }
            let name = url.lastPathComponent.lowercased()
            if skip.contains(where: name.contains) { continue }
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            if size > 1_000_000 { exes.append(url) }
        }
        guard !exes.isEmpty else { return false }
        // DX12-only nur, wenn keine der exe-Dateien DirectX 11 einbindet.
        var anyDX12 = false
        for exe in exes {
            let imports = PEImports.names(of: exe)
            if imports.contains("d3d11.dll") { return false }
            if imports.contains("d3d12.dll")
                || fm.fileExists(atPath: exe.deletingLastPathComponent().appendingPathComponent("D3D12/D3D12Core.dll").path) {
                anyDX12 = true
            }
        }
        return anyDX12
    }
}

/// Liest die Namen der eingebundenen DLLs (Import- und Delay-Import-Tabelle) einer Windows-exe.
enum PEImports {
    static func names(of url: URL) -> Set<String> {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return [] }
        return names(in: data)
    }

    static func names(in data: Data) -> Set<String> {
        func u16(_ o: Int) -> Int { o >= 0 && o + 2 <= data.count ? Int(data[o]) | Int(data[o + 1]) << 8 : 0 }
        func u32(_ o: Int) -> Int { u16(o) | u16(o + 2) << 16 }
        guard data.count > 0x40, u16(0) == 0x5A4D else { return [] }
        let pe = u32(0x3C)
        guard pe + 24 < data.count, u32(pe) == 0x4550 else { return [] }
        let sectionCount = u16(pe + 6)
        let optional = pe + 24
        let dirs: Int
        switch u16(optional) {
        case 0x10B: dirs = optional + 96
        case 0x20B: dirs = optional + 112
        default: return []
        }
        let table = optional + u16(pe + 20)
        var sections: [(va: Int, size: Int, raw: Int)] = []
        for i in 0..<min(sectionCount, 96) {
            let s = table + i * 40
            sections.append((u32(s + 12), max(u32(s + 8), u32(s + 16)), u32(s + 20)))
        }
        func offset(_ rva: Int) -> Int? {
            for s in sections where rva >= s.va && rva < s.va + s.size { return rva - s.va + s.raw }
            return nil
        }
        func string(at rva: Int) -> String? {
            guard let start = offset(rva), start < data.count else { return nil }
            var end = start
            while end < data.count, end - start < 256, data[end] != 0 { end += 1 }
            return String(decoding: data[start..<end], as: UTF8.self).lowercased()
        }
        var result: Set<String> = []
        // Normale Imports: 20 Byte pro Eintrag, Name bei +12.
        if let start = offset(u32(dirs + 8)) {
            var e = start
            for _ in 0..<512 {
                let nameRVA = u32(e + 12)
                if nameRVA == 0 { break }
                if let name = string(at: nameRVA) { result.insert(name) }
                e += 20
            }
        }
        // Delay-Imports: 32 Byte pro Eintrag, Name bei +4.
        if let start = offset(u32(dirs + 13 * 8)) {
            var e = start
            for _ in 0..<512 {
                let nameRVA = u32(e + 4)
                if nameRVA == 0 { break }
                if let name = string(at: nameRVA) { result.insert(name) }
                e += 32
            }
        }
        return result
    }
}
