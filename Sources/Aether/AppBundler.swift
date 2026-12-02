import AppKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Sorgt dafür, dass in Menüleiste und Dock „Steam (Aether)“ statt „wine“ steht.
///
/// macOS nimmt den App-Namen aus dem Bundle, in dem die ausführbare Datei liegt. Jeder
/// Windows-Prozess ist unter Wine ein eigener Mac-Prozess, gestartet vom Loader
/// `lib/wine/x86_64-unix/wine`. ntdll startet neue Prozesse immer mit dem Loader, der neben
/// seiner eigenen (aufgelösten) `ntdll.so` liegt.
///
/// Darum baut Aether pro Programm ein kleines .app-Bundle:
///
///     Steam (Aether).app/
///       Contents/Info.plist        CFBundleName „Steam (Aether)“, Icon aus der exe
///       Contents/MacOS/wine        Hardlink auf den Loader der Engine
///       Contents/MacOS/*.so        Hardlinks auf alle Unix-Module (ntdll.so, win32u.so, …)
///       Contents/MacOS/x86_64-unix → .        (ntdll sucht die Module dort)
///       Contents/MacOS/*.dylib → Engine/lib   (FreeType, MoltenVK, GnuTLS … per @loader_path/)
///       Contents/MacOS/x86_64-windows, i386-windows → Engine (Windows-DLLs)
///       bin, share → Engine        (wineserver, wine.inf, NLS-Dateien)
///
/// Hardlinks statt Symlinks: Sonst löst macOS den Pfad zur Engine auf und der Name ist wieder
/// „wine“. Hardlinks statt Kopien: kostet keinen Platz. Alle Module müssen im Bundle liegen,
/// weil win32u.so & Co. `@rpath/ntdll.so` neben sich laden – zwei ntdll-Kopien stürzen ab.
enum AppBundler {
    static let root = AetherPaths.root.appendingPathComponent("Launchers", isDirectory: true)

    enum BundleError: LocalizedError {
        case unsupportedEngine

        var errorDescription: String? {
            switch self {
            case .unsupportedEngine: "diese Engine hat einen älteren Aufbau"
            }
        }
    }

    /// Ordner, in dem die Bundles eines Programms liegen.
    static func directory(for programID: Program.ID) -> URL {
        root.appendingPathComponent(programID.uuidString, isDirectory: true)
    }

    static func remove(programID: Program.ID) {
        try? FileManager.default.removeItem(at: directory(for: programID))
    }

    /// Baut (falls nötig) das Bundle und liefert den Loader darin.
    /// - wine: der gefundene `bin/wine` der Engine.
    /// - backend: welche DirectX-Übersetzung das Bundle bekommt. Jede Variante hat einen eigenen
    ///   Unterordner, damit z.B. ein laufendes Steam (DXMT) nicht kaputtgeht, wenn ein anderes
    ///   Bundle (D3DMetal) gebaut wird.
    static func loader(for program: Program, wine: URL, backend requested: RenderBackend = .wined3d) throws -> URL {
        let backend: RenderBackend = switch requested {
        case .dxmt where DXMTInstaller.isInstalled: .dxmt
        case .d3dMetal where D3DMetalInstaller.isInstalled: .d3dMetal
        default: .wined3d
        }
        let fm = FileManager.default
        let engineRoot = wine.resolvingSymlinksInPath()
            .deletingLastPathComponent().deletingLastPathComponent()   // …/wine
        let unixDir = engineRoot.appendingPathComponent("lib/wine/x86_64-unix", isDirectory: true)
        let engineLoader = unixDir.appendingPathComponent("wine")
        let engineNtdll = unixDir.appendingPathComponent("ntdll.so")
        guard fm.isExecutableFile(atPath: engineLoader.path), fm.fileExists(atPath: engineNtdll.path) else {
            throw BundleError.unsupportedEngine
        }

        let displayName = "\(program.name) (Aether)"
        let fileName = displayName
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        let dir = directory(for: program.id).appendingPathComponent(backend.rawValue, isDirectory: true)
        let bundle = dir.appendingPathComponent("\(fileName).app", isDirectory: true)
        let macOS = bundle.appendingPathComponent("Contents/MacOS", isDirectory: true)
        let loader = macOS.appendingPathComponent("wine")

        // Grafik-DLLs, die statt der Engine-Versionen genommen werden (Name → Ordner der Variante).
        let replacementRoot: URL? = switch backend {
        case .dxmt: DXMTInstaller.root
        case .d3dMetal: D3DMetalInstaller.lib.appendingPathComponent("wine", isDirectory: true)
        case .wined3d: nil
        }
        let replacedDLLs: [String] = switch backend {
        case .dxmt: DXMTInstaller.windowsDLLs
        case .d3dMetal: D3DMetalInstaller.windowsDLLs
        case .wined3d: []
        }
        let variant: String = switch backend {
        case .dxmt: "dxmt-\(DXMTInstaller.version)"
        case .d3dMetal: "d3dmetal-\(D3DMetalInstaller.version ?? "?")-\(fileID(D3DMetalInstaller.windowsDir.appendingPathComponent("d3d12.dll")))"
        case .wined3d: "wined3d"
        }

        // Neu bauen, wenn sich Engine (anderer Loader/ntdll), Name oder exe geändert haben.
        let stampURL = bundle.appendingPathComponent("Contents/Resources/aether-stamp.txt")
        let stamp = [
            displayName,
            program.exePath,
            engineRoot.path,
            fileID(engineLoader),
            fileID(engineNtdll),
            fileID(unixDir.appendingPathComponent("winebus.so")),   // Controller-Treiber (EngineFixes)
            variant,
            "layout-8",
        ].joined(separator: "\n")
        if (try? String(contentsOf: stampURL, encoding: .utf8)) == stamp,
           fm.isExecutableFile(atPath: loader.path) {
            return loader
        }

        // Bundles im alten Aufbau (ohne Unterordner je Variante) aufräumen.
        for old in (try? fm.contentsOfDirectory(at: directory(for: program.id), includingPropertiesForKeys: nil)) ?? []
        where old.pathExtension == "app" {
            try? fm.removeItem(at: old)
        }
        try? fm.removeItem(at: dir)
        try fm.createDirectory(at: macOS, withIntermediateDirectories: true)
        let resources = bundle.appendingPathComponent("Contents/Resources", isDirectory: true)
        try fm.createDirectory(at: resources, withIntermediateDirectories: true)

        // Loader und alle Unix-Module als Hardlink (Kopie, falls Hardlinks nicht gehen).
        for item in try fm.contentsOfDirectory(at: unixDir, includingPropertiesForKeys: nil) {
            let target = macOS.appendingPathComponent(item.lastPathComponent)
            do {
                try fm.linkItem(at: item, to: target)
            } catch {
                try fm.copyItem(at: item, to: target)
            }
        }
        try fm.createSymbolicLink(atPath: macOS.appendingPathComponent("x86_64-unix").path, withDestinationPath: ".")
        // Die Unix-Module laden ihre Bibliotheken (FreeType für Schrift, MoltenVK, GnuTLS, …) über
        // @loader_path/ – das ist jetzt Contents/MacOS. Ohne diese Verweise fehlt z.B. jede Schrift
        // und Steams Fenster bleibt schwarz.
        let libDir = engineRoot.appendingPathComponent("lib", isDirectory: true)
        for lib in (try? fm.contentsOfDirectory(at: libDir, includingPropertiesForKeys: nil)) ?? []
        where lib.pathExtension == "dylib" {
            let link = macOS.appendingPathComponent(lib.lastPathComponent)
            if !fm.fileExists(atPath: link.path) {
                try fm.createSymbolicLink(at: link, withDestinationURL: lib)
            }
        }
        for name in ["x86_64-windows", "i386-windows"] {
            let source = engineRoot.appendingPathComponent("lib/wine/\(name)")
            guard fm.fileExists(atPath: source.path) else { continue }
            let replacementDir = replacementRoot?.appendingPathComponent(name, isDirectory: true)
            if let replacementDir, fm.fileExists(atPath: replacementDir.path) {
                // Eigener DLL-Ordner: alles verweist auf die Engine, nur die Grafik-DLLs auf DXMT/D3DMetal.
                let target = macOS.appendingPathComponent(name, isDirectory: true)
                try fm.createDirectory(at: target, withIntermediateDirectories: true)
                for item in try fm.contentsOfDirectory(atPath: source.path) where !item.hasSuffix(".wined3d-backup") {
                    let replacement = replacementDir.appendingPathComponent(item)
                    let from = replacedDLLs.contains(item) && fm.fileExists(atPath: replacement.path)
                        ? replacement : source.appendingPathComponent(item)
                    try fm.createSymbolicLink(at: target.appendingPathComponent(item), withDestinationURL: from)
                }
                for dll in replacedDLLs where !fm.fileExists(atPath: target.appendingPathComponent(dll).path) {
                    let from = replacementDir.appendingPathComponent(dll)
                    if fm.fileExists(atPath: from.path) {
                        try fm.createSymbolicLink(at: target.appendingPathComponent(dll), withDestinationURL: from)
                    }
                }
            } else {
                try fm.createSymbolicLink(at: macOS.appendingPathComponent(name), withDestinationURL: source)
            }
        }
        switch backend {
        case .dxmt:
            // Unix-Teil von DXMT als echte Kopie neben ntdll.so, damit er genau diese ntdll lädt.
            try fm.copyItem(
                at: DXMTInstaller.root.appendingPathComponent("x86_64-unix/\(DXMTInstaller.unixModule)"),
                to: macOS.appendingPathComponent(DXMTInstaller.unixModule))
        case .d3dMetal:
            // D3DMetals Unix-Module (d3d12.so, dxgi.so, …) brauchen keine ntdll: Verweise auf
            // libd3dshared.dylib genügen. Die lädt D3DMetal.framework über @loader_path, also aus
            // Engines/d3dmetal/lib/external (dyld löst den Verweis vorher auf).
            for module in D3DMetalInstaller.unixModules {
                let target = macOS.appendingPathComponent(module)
                try? fm.removeItem(at: target)
                try fm.createSymbolicLink(
                    at: target,
                    withDestinationURL: D3DMetalInstaller.unixDir.appendingPathComponent(module).resolvingSymlinksInPath())
            }
        case .wined3d:
            break
        }
        for name in ["bin", "share"] {
            try fm.createSymbolicLink(
                at: bundle.appendingPathComponent(name),
                withDestinationURL: engineRoot.appendingPathComponent(name))
        }

        let iconURL = resources.appendingPathComponent("AppIcon.icns")
        var hasIcon = writeIcon(fromExe: program.exeURL, to: iconURL)
        // Kein Icon in der exe: Aether-Logo nehmen.
        if !hasIcon, let aetherIcon = Bundle.main.url(forResource: "AppIcon", withExtension: "icns") {
            hasIcon = (try? fm.copyItem(at: aetherIcon, to: iconURL)) != nil
        }

        var info: [String: Any] = [
            "CFBundleName": displayName,
            "CFBundleDisplayName": displayName,
            "CFBundleIdentifier": "app.aether.launcher.\(program.id.uuidString.lowercased())",
            "CFBundleExecutable": "wine",
            "CFBundlePackageType": "APPL",
            "CFBundleShortVersionString": "1.0",
            "NSHighResolutionCapable": true,
            // Wichtig: Ohne das bekäme jeder Wine-Prozess (steamwebhelper, Dienste, …) sofort ein
            // eigenes Dock-Symbol. Mit LSUIElement starten sie unsichtbar; Wines Mac-Treiber macht
            // einen Prozess erst zur normalen App, wenn er wirklich ein Fenster zeigt.
            "LSUIElement": true,
        ]
        if hasIcon { info["CFBundleIconFile"] = "AppIcon" }
        let plist = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try plist.write(to: bundle.appendingPathComponent("Contents/Info.plist"))

        try stamp.write(to: stampURL, atomically: true, encoding: .utf8)
        return loader
    }

    /// Inode + Änderungsdatum: ändert sich, wenn die Engine neu installiert wird.
    private static func fileID(_ url: URL) -> String {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let inode = (attrs?[.systemFileNumber] as? NSNumber)?.stringValue ?? "?"
        let date = (attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        return "\(inode)-\(Int(date))"
    }

    // MARK: - Icon aus der exe

    /// Liest das größte Icon aus der exe und schreibt es als .icns. Gibt false zurück, wenn es keins gibt.
    static func writeIcon(fromExe exe: URL, to target: URL) -> Bool {
        guard let ico = PEIconReader.icoData(fromExe: exe),
              let image = NSImage(data: ico) else { return false }

        // Größte Darstellung im .ico finden.
        let best = image.representations.max { $0.pixelsWide * $0.pixelsHigh < $1.pixelsWide * $1.pixelsHigh }
        guard let best, best.pixelsWide > 0 else { return false }
        var rect = CGRect(x: 0, y: 0, width: best.pixelsWide, height: best.pixelsHigh)
        guard let source = best.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return false }

        guard let dest = CGImageDestinationCreateWithURL(
            target as CFURL, UTType.icns.identifier as CFString, 4, nil) else { return false }
        for size in [32, 128, 256, 512] {
            if let scaled = scale(source, to: size) {
                CGImageDestinationAddImage(dest, scaled, nil)
            }
        }
        return CGImageDestinationFinalize(dest)
    }

    private static func scale(_ image: CGImage, to size: Int) -> CGImage? {
        guard let context = CGContext(
            data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
        return context.makeImage()
    }
}

/// Liest Icons aus den Ressourcen einer Windows-exe (PE-Format) und baut daraus eine .ico-Datei.
enum PEIconReader {
    private static let rtIcon: UInt32 = 3
    private static let rtGroupIcon: UInt32 = 14

    static func icoData(fromExe url: URL) -> Data? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        return Parser(data: data)?.largestIconGroup()
    }

    private struct Section {
        let virtualAddress: Int
        let virtualSize: Int
        let rawOffset: Int
        let rawSize: Int
    }

    private struct Parser {
        let data: Data
        let sections: [Section]
        let resourceOffset: Int

        init?(data: Data) {
            self.data = data
            guard data.count > 0x40, data.u16(0) == 0x5A4D else { return nil }   // "MZ"
            let pe = Int(data.u32(0x3C))
            guard pe + 24 < data.count, data.u32(pe) == 0x0000_4550 else { return nil }   // "PE\0\0"
            let sectionCount = Int(data.u16(pe + 6))
            let optionalSize = Int(data.u16(pe + 20))
            let optional = pe + 24
            let magic = data.u16(optional)
            let dataDirs: Int
            switch magic {
            case 0x10B: dataDirs = optional + 96    // PE32
            case 0x20B: dataDirs = optional + 112   // PE32+
            default: return nil
            }
            let resourceRVA = Int(data.u32(dataDirs + 2 * 8))   // Eintrag 2 = Ressourcen
            guard resourceRVA != 0 else { return nil }

            var sections: [Section] = []
            let table = optional + optionalSize
            for i in 0..<sectionCount {
                let s = table + i * 40
                guard s + 40 <= data.count else { break }
                sections.append(Section(
                    virtualAddress: Int(data.u32(s + 12)),
                    virtualSize: Int(data.u32(s + 8)),
                    rawOffset: Int(data.u32(s + 20)),
                    rawSize: Int(data.u32(s + 16))))
            }
            self.sections = sections
            guard let offset = Parser.offset(forRVA: resourceRVA, in: sections) else { return nil }
            self.resourceOffset = offset
        }

        static func offset(forRVA rva: Int, in sections: [Section]) -> Int? {
            for s in sections {
                let size = max(s.virtualSize, s.rawSize)
                if rva >= s.virtualAddress && rva < s.virtualAddress + size {
                    return rva - s.virtualAddress + s.rawOffset
                }
            }
            return nil
        }

        /// Einträge eines Ressourcen-Verzeichnisses: (ID oder nil bei Namen, Offset relativ zur Wurzel, ist Unterverzeichnis)
        func entries(atDirectory dirOffset: Int) -> [(id: UInt32?, offset: Int, isDirectory: Bool)] {
            let base = resourceOffset + dirOffset
            guard base + 16 <= data.count else { return [] }
            let count = Int(data.u16(base + 12)) + Int(data.u16(base + 14))
            var result: [(UInt32?, Int, Bool)] = []
            for i in 0..<min(count, 4096) {
                let e = base + 16 + i * 8
                guard e + 8 <= data.count else { break }
                let name = data.u32(e)
                let target = data.u32(e + 4)
                let id: UInt32? = (name & 0x8000_0000) != 0 ? nil : name
                result.append((id, Int(target & 0x7FFF_FFFF), (target & 0x8000_0000) != 0))
            }
            return result
        }

        /// Erste Sprachvariante einer Ressource → Rohdaten.
        func resourceData(directoryOffset: Int) -> Data? {
            var offset = directoryOffset
            var isDir = true
            // Bis zum Datenblatt absteigen (Sprache-Ebene).
            for _ in 0..<3 where isDir {
                guard let first = entries(atDirectory: offset).first else { return nil }
                offset = first.offset
                isDir = first.isDirectory
            }
            let entry = resourceOffset + offset
            guard entry + 16 <= data.count else { return nil }
            let rva = Int(data.u32(entry))
            let size = Int(data.u32(entry + 4))
            guard let start = Parser.offset(forRVA: rva, in: sections), start + size <= data.count, size > 0 else {
                return nil
            }
            return data.subdata(in: start..<(start + size))
        }

        func typeDirectory(_ type: UInt32) -> Int? {
            entries(atDirectory: 0).first { $0.id == type && $0.isDirectory }?.offset
        }

        func largestIconGroup() -> Data? {
            guard let groupDir = typeDirectory(rtGroupIcon),
                  let iconDir = typeDirectory(rtIcon) else { return nil }

            var icons: [UInt32: Int] = [:]   // Icon-ID → Verzeichnis-Offset
            for e in entries(atDirectory: iconDir) {
                if let id = e.id { icons[id] = e.offset }
            }

            var bestICO: Data?
            var bestScore = -1
            for group in entries(atDirectory: groupDir).prefix(20) {
                let start: Int
                if group.isDirectory {
                    start = group.offset
                } else {
                    continue
                }
                guard let dir = resourceData(directoryOffset: start), dir.count >= 6 else { continue }
                let count = Int(dir.u16(4))
                guard count > 0, dir.count >= 6 + count * 14 else { continue }

                var images: [(entry: Data, payload: Data)] = []
                var score = 0
                for i in 0..<count {
                    let e = 6 + i * 14
                    let id = UInt32(dir.u16(e + 12))
                    guard let iconOffset = icons[id],
                          let payload = resourceData(directoryOffset: iconOffset) else { continue }
                    let w = Int(dir[e]) == 0 ? 256 : Int(dir[e])
                    score = max(score, w)
                    images.append((dir.subdata(in: e..<(e + 12)), payload))
                }
                guard !images.isEmpty, score > bestScore else { continue }

                // ICO zusammenbauen: Kopf, Verzeichnis (16 Byte pro Bild), dann die Bilddaten.
                var ico = Data()
                ico.appendLE16(0)
                ico.appendLE16(1)
                ico.appendLE16(UInt16(images.count))
                var offset = 6 + images.count * 16
                for image in images {
                    var entry = image.entry
                    // Größe im Verzeichnis an die tatsächlichen Daten anpassen.
                    entry.replaceSubrange(8..<12, with: le32(UInt32(image.payload.count)))
                    ico.append(entry)
                    ico.append(le32(UInt32(offset)))
                    offset += image.payload.count
                }
                for image in images { ico.append(image.payload) }
                bestICO = ico
                bestScore = score
            }
            return bestICO
        }

        private func le32(_ value: UInt32) -> Data {
            withUnsafeBytes(of: value.littleEndian) { Data($0) }
        }
    }
}

private extension Data {
    func u16(_ offset: Int) -> UInt16 {
        guard offset >= 0, offset + 2 <= count else { return 0 }
        return UInt16(self[startIndex + offset]) | UInt16(self[startIndex + offset + 1]) << 8
    }

    func u32(_ offset: Int) -> UInt32 {
        guard offset >= 0, offset + 4 <= count else { return 0 }
        return UInt32(u16(offset)) | UInt32(u16(offset + 2)) << 16
    }

    mutating func appendLE16(_ value: UInt16) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }
}
