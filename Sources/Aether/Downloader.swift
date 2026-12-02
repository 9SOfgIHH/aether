import Foundation

/// Gemeinsamer Downloader für große Dateien (Wine-Engine, Steam-, Epic-Installer).
///
/// Lädt über einen echten Download-Task direkt auf die Platte (nicht Byte für Byte im Speicher),
/// mit großzügigen Timeouts und einem automatischen zweiten Versuch bei Netzwerkfehlern.
enum Downloader {
    static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 120
        config.timeoutIntervalForResource = 3600
        config.waitsForConnectivity = true
        return URLSession(configuration: config)
    }()

    /// ~/Library/Caches/Aether
    static var cacheDirectory: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Aether", isDirectory: true)
    }

    enum DownloadError: LocalizedError {
        case badResponse(Int)
        case step(String, Error)

        var errorDescription: String? {
            switch self {
            case .badResponse(let code): "Der Server hat mit Fehler \(code) geantwortet."
            case .step(let step, let error): "\(step): \(error.localizedDescription)"
            }
        }
    }

    /// Lädt kleine Antworten (z.B. JSON) und prüft den HTTP-Status.
    static func data(for request: URLRequest, step: String) async throws -> Data {
        try await retrying(step: step) {
            let (data, response) = try await session.data(for: request)
            try check(response)
            return data
        }
    }

    /// Lädt eine Datei nach `target` (wird überschrieben).
    /// - progress: 0…1, höchstens ~10x pro Sekunde, wird auf dem MainActor aufgerufen.
    static func download(
        _ url: URL,
        to target: URL,
        step: String,
        progress: @escaping @MainActor @Sendable (Double) -> Void
    ) async throws -> URL {
        try FileManager.default.createDirectory(
            at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        return try await retrying(step: step) {
            try await downloadOnce(url, to: target, progress: progress)
        }
    }

    // MARK: - Intern

    private static func check(_ response: URLResponse) throws {
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw DownloadError.badResponse(http.statusCode)
        }
    }

    /// Bei Timeout oder Netzwerkfehler einmal automatisch neu versuchen.
    private static func retrying<T>(step: String, _ operation: () async throws -> T) async throws -> T {
        do {
            return try await operation()
        } catch let error as URLError where isTransient(error) {
            try await Task.sleep(for: .seconds(2))
            do {
                return try await operation()
            } catch {
                throw DownloadError.step(step, error)
            }
        } catch {
            throw DownloadError.step(step, error)
        }
    }

    private static func isTransient(_ error: URLError) -> Bool {
        switch error.code {
        case .timedOut, .networkConnectionLost, .notConnectedToInternet,
             .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed,
             .secureConnectionFailed, .resourceUnavailable:
            true
        default:
            false
        }
    }

    private static func downloadOnce(
        _ url: URL,
        to target: URL,
        progress: @escaping @MainActor @Sendable (Double) -> Void
    ) async throws -> URL {
        let throttle = ProgressThrottle(report: progress)
        let box = TaskBox()

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL, Error>) in
                let task = session.downloadTask(with: url) { tempURL, response, error in
                    if let error {
                        continuation.resume(throwing: error)
                        return
                    }
                    guard let tempURL, let response else {
                        continuation.resume(throwing: URLError(.badServerResponse))
                        return
                    }
                    do {
                        try check(response)
                        // Die temporäre Datei wird nach diesem Block gelöscht, also sofort verschieben.
                        let fm = FileManager.default
                        if fm.fileExists(atPath: target.path) {
                            try fm.removeItem(at: target)
                        }
                        try fm.moveItem(at: tempURL, to: target)
                        continuation.resume(returning: target)
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
                box.observation = task.progress.observe(\.fractionCompleted) { prog, _ in
                    throttle.update(prog.fractionCompleted)
                }
                box.task = task
                task.resume()
            }
        } onCancel: {
            box.task?.cancel()
        }
    }

    /// Hält Task und KVO-Beobachtung am Leben, solange der Download läuft.
    private final class TaskBox: @unchecked Sendable {
        var task: URLSessionDownloadTask?
        var observation: NSKeyValueObservation?
    }

    /// Meldet Fortschritt höchstens ~10x pro Sekunde (und immer, sobald 100 % erreicht sind).
    private final class ProgressThrottle: @unchecked Sendable {
        private let lock = NSLock()
        private var lastValue = -1.0
        private var lastTime = Date.distantPast
        private let report: @MainActor @Sendable (Double) -> Void

        init(report: @escaping @MainActor @Sendable (Double) -> Void) {
            self.report = report
        }

        func update(_ value: Double) {
            lock.lock()
            let now = Date()
            let due = (value >= 1 && lastValue < 1)
                || (value != lastValue && now.timeIntervalSince(lastTime) >= 0.1)
            if due {
                lastValue = value
                lastTime = now
            }
            lock.unlock()
            guard due else { return }
            let report = self.report
            Task { @MainActor in report(min(max(value, 0), 1)) }
        }
    }
}
