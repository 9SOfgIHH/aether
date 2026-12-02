import CryptoKit
import Foundation

/// DXMT: übersetzt DirectX 10/11 nach Metal (Open Source, MIT-Lizenz, github.com/3Shain/dxmt).
/// Viel schneller als Wines eigene Übersetzung über OpenGL; CrossOver nutzt es ebenfalls.
///
/// Aether lädt eine fest geprüfte Version (Prüfsumme) nach Engines/dxmt. Die Aether Engine selbst
/// bleibt unverändert: Das App-Bundle eines Programms zeigt für d3d11/dxgi/d3d10core/winemetal auf
/// DXMT, wenn die Flasche „Automatisch“ oder „DXMT“ als Grafik nutzt (siehe AppBundler).
@MainActor
@Observable
final class DXMTInstaller {
    nonisolated static let version = "v0.80"
    nonisolated static let url = URL(string: "https://github.com/3Shain/dxmt/releases/download/v0.80/dxmt-v0.80-builtin.tar.gz")!
    nonisolated static let sha256 = "8f260e36b5739e68f3bad613381441385c4dc7b85b78ba8de653d5a6a264529d"

    nonisolated static let root = AetherPaths.root.appendingPathComponent("Engines/dxmt", isDirectory: true)
    /// Die DLLs, die DXMT ersetzt. nvapi64/nvngx (DLSS über MetalFX) bewusst nicht.
    nonisolated static let windowsDLLs = ["d3d11.dll", "dxgi.dll", "d3d10core.dll", "winemetal.dll"]
    nonisolated static let unixModule = "winemetal.so"

    nonisolated static var isInstalled: Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: root.appendingPathComponent("x86_64-unix/\(unixModule)").path)
            && windowsDLLs.allSatisfy { fm.fileExists(atPath: root.appendingPathComponent("x86_64-windows/\($0)").path) }
    }

    /// Wine sucht DLLs zuerst in C:\windows\system32. Für eingebaute DLLs liegt dort normalerweise
    /// eine Platzhalter-Datei (beim Anlegen der Flasche erzeugt). winemetal.dll gibt es in der Engine
    /// nicht, also fehlt der Platzhalter – ohne ihn meldet Wine „winemetal.dll not found“.
    /// DXMTs winemetal.dll ist als „Wine builtin DLL“ markiert und dient selbst als Platzhalter.
    nonisolated static func preparePrefix(_ bottle: Bottle) {
        let fm = FileManager.default
        let windows = bottle.driveC.appendingPathComponent("windows", isDirectory: true)
        for (arch, dir) in [("x86_64-windows", "system32"), ("i386-windows", "syswow64")] {
            let source = root.appendingPathComponent("\(arch)/winemetal.dll")
            let folder = windows.appendingPathComponent(dir, isDirectory: true)
            let target = folder.appendingPathComponent("winemetal.dll")
            guard fm.fileExists(atPath: source.path), fm.fileExists(atPath: folder.path) else { continue }
            if !fm.contentsEqual(atPath: source.path, andPath: target.path) {
                try? fm.removeItem(at: target)
                try? fm.copyItem(at: source, to: target)
            }
        }
    }

    enum Phase: Equatable {
        case idle, downloading(Double), installing, done, failed(String)
    }

    var phase: Phase = .idle
    var isBusy: Bool {
        switch phase {
        case .downloading, .installing: true
        default: false
        }
    }

    enum DXMTError: LocalizedError {
        case checksum, unpack(String), incomplete
        var errorDescription: String? {
            switch self {
            case .checksum: "Die heruntergeladene DXMT-Datei hat nicht die erwartete Prüfsumme."
            case .unpack(let text): "Entpacken fehlgeschlagen: \(text)"
            case .incomplete: "Im DXMT-Paket fehlen Dateien."
            }
        }
    }

    func install() async {
        do {
            phase = .downloading(0)
            let archive = try await Downloader.download(
                Self.url, to: Downloader.cacheDirectory.appendingPathComponent("dxmt-\(Self.version).tar.gz"),
                step: "DXMT herunterladen"
            ) { [weak self] progress in self?.phase = .downloading(progress) }

            phase = .installing
            let data = try Data(contentsOf: archive)
            let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            guard digest == Self.sha256 else { throw DXMTError.checksum }

            try await Self.unpack(archive)
            try? FileManager.default.removeItem(at: archive)
            phase = .done
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    private nonisolated static func unpack(_ archive: URL) async throws {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("aether-dxmt-\(UUID().uuidString)")
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }

        let tar = Process()
        tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        tar.arguments = ["-xzf", archive.path, "-C", work.path]
        let pipe = Pipe()
        tar.standardError = pipe
        try tar.run()
        tar.waitUntilExit()
        guard tar.terminationStatus == 0 else {
            throw DXMTError.unpack(String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
        }

        // Paket: <version>/{x86_64-windows,i386-windows,x86_64-unix}/…
        let top = work.appendingPathComponent(version, isDirectory: true)
        guard fm.fileExists(atPath: top.appendingPathComponent("x86_64-unix/\(unixModule)").path) else {
            throw DXMTError.incomplete
        }
        try? fm.removeItem(at: root)
        try fm.createDirectory(at: root.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.moveItem(at: top, to: root)
        try license.write(to: root.appendingPathComponent("LICENSE"), atomically: true, encoding: .utf8)
    }

    /// MIT-Lizenz von DXMT (muss bei Weitergabe beiliegen).
    nonisolated static let license = """
    DXMT \(version) – https://github.com/3Shain/dxmt

    MIT License

    Copyright (c) 2023 Feifan He

    Permission is hereby granted, free of charge, to any person obtaining a copy
    of this software and associated documentation files (the "Software"), to deal
    in the Software without restriction, including without limitation the rights
    to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
    copies of the Software, and to permit persons to whom the Software is
    furnished to do so, subject to the following conditions:

    The above copyright notice and this permission notice shall be included in all
    copies or substantial portions of the Software.

    THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
    IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
    FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
    AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
    LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
    OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
    SOFTWARE.
    """
}
