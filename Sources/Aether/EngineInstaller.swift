import Foundation
import CryptoKit

/// Lädt die fertig gebaute Aether Engine aus dem GitHub-Release von Aether und legt sie nach
/// ~/Library/Application Support/Aether/Engines/aether.
///
/// Die Engine ist Wine (LGPL 2.1) aus dem offenen CrossOver-Quellcode, Bauanleitung und Patches
/// liegen im Ordner Engine/ des Projekts. Der Quellcode der Engine liegt im selben Release.
@MainActor
@Observable
final class EngineInstaller {
    enum Phase: Equatable {
        case idle
        case downloading(progress: Double)
        case verifying
        case extracting
        case done
        case failed(message: String)
    }

    nonisolated static let version = "26.3.0"
    nonisolated static let url = URL(string:
        "https://github.com/9SOfgIHH/aether/releases/download/engine-\(version)/aether-engine-\(version).tar.xz")!
    /// SHA-256 des Pakets, schützt vor kaputten oder untergeschobenen Downloads.
    nonisolated static let sha256 = "9c77fae42d60080db29bd68396129680e8c2406128aff2cc7de366e02becf63d"

    var phase: Phase = .idle

    var isBusy: Bool {
        switch phase {
        case .downloading, .verifying, .extracting: true
        default: false
        }
    }

    func install() async {
        guard !isBusy else { return }
        phase = .downloading(progress: 0)
        do {
            let archive = Downloader.cacheDirectory.appendingPathComponent("aether-engine-\(Self.version).tar.xz")
            _ = try await Downloader.download(Self.url, to: archive, step: "Aether Engine laden") { [weak self] p in
                self?.phase = .downloading(progress: p)
            }
            phase = .verifying
            try await Self.verify(archive)
            phase = .extracting
            try await Self.extract(archive)
            try? FileManager.default.removeItem(at: archive)
            phase = .done
        } catch {
            phase = .failed(message: error.localizedDescription)
        }
    }

    enum InstallError: LocalizedError {
        case checksum
        case tar(String)

        var errorDescription: String? {
            switch self {
            case .checksum: "Der Download ist beschädigt (Prüfsumme stimmt nicht). Bitte erneut versuchen."
            case .tar(let output): "Entpacken fehlgeschlagen: \(output)"
            }
        }
    }

    /// Prüfsumme in Blöcken berechnen, die Datei ist mehrere hundert MB groß.
    private nonisolated static func verify(_ file: URL) async throws {
        try await Task.detached(priority: .userInitiated) {
            let handle = try FileHandle(forReadingFrom: file)
            defer { try? handle.close() }
            var hasher = SHA256()
            while let chunk = try handle.read(upToCount: 8 << 20), !chunk.isEmpty {
                hasher.update(data: chunk)
            }
            let hex = hasher.finalize().map { String(format: "%02x", $0) }.joined()
            guard hex == sha256 else {
                try? FileManager.default.removeItem(at: file)
                throw InstallError.checksum
            }
        }.value
    }

    /// Entpackt erst in einen Nachbarordner und tauscht dann aus, damit nie eine halbe Engine liegt.
    private nonisolated static func extract(_ archive: URL) async throws {
        try await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            let target = AetherPaths.engine
            let staging = target.deletingLastPathComponent()
                .appendingPathComponent("aether-neu", isDirectory: true)
            try? fm.removeItem(at: staging)
            try fm.createDirectory(at: staging, withIntermediateDirectories: true)

            let tar = Process()
            tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
            tar.arguments = ["-xJf", archive.path, "-C", staging.path]
            let pipe = Pipe()
            tar.standardError = pipe
            tar.standardOutput = FileHandle.nullDevice
            try tar.run()
            tar.waitUntilExit()
            guard tar.terminationStatus == 0 else {
                let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                try? fm.removeItem(at: staging)
                throw InstallError.tar(output.trimmingCharacters(in: .whitespacesAndNewlines))
            }

            if fm.fileExists(atPath: target.path) {
                try fm.removeItem(at: target)
            }
            try fm.moveItem(at: staging, to: target)
        }.value
    }
}
