import Foundation
import Observation
import Sparkle

/// Automatische Updates mit Sparkle (https://sparkle-project.org).
///
/// Die Update-Liste (appcast.xml) liegt als Datei im neuesten GitHub-Release, die Adresse steht in
/// Info.plist (SUFeedURL). Jedes Update ist mit Aethers EdDSA-Schlüssel signiert (öffentlicher Teil:
/// SUPublicEDKey); Sparkle installiert nur Updates mit gültiger Signatur.
@MainActor
@Observable
final class AppUpdater {
    @ObservationIgnored private let controller: SPUStandardUpdaterController
    @ObservationIgnored private var observation: NSKeyValueObservation?
    private(set) var canCheck = false

    /// Nur in einer richtig gebauten App (mit Feed-Adresse und Schlüssel) aktiv, nicht bei `swift run`.
    static var isConfigured: Bool {
        let info = Bundle.main.infoDictionary ?? [:]
        let key = info["SUPublicEDKey"] as? String ?? ""
        return info["SUFeedURL"] != nil && !key.isEmpty && !key.hasPrefix("AETHER_")
    }

    init() {
        controller = SPUStandardUpdaterController(
            startingUpdater: Self.isConfigured, updaterDelegate: nil, userDriverDelegate: nil)
        observation = controller.updater.observe(\.canCheckForUpdates, options: [.initial, .new]) { [weak self] updater, _ in
            let value = updater.canCheckForUpdates
            Task { @MainActor in self?.canCheck = value && Self.isConfigured }
        }
    }

    func checkForUpdates() {
        controller.checkForUpdates(nil)
    }

    /// Täglich im Hintergrund nach Updates suchen (Standard: an).
    var automaticallyChecks: Bool {
        get { controller.updater.automaticallyChecksForUpdates }
        set { controller.updater.automaticallyChecksForUpdates = newValue }
    }

    var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
    }
}
