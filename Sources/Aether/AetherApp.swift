import SwiftUI
import AppKit

@main
struct AetherApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup("Aether") {
            ContentView()
                .environment(appDelegate.store)
                .environment(appDelegate.controllers)
                .preferredColorScheme(AppearanceSetting.current.colorScheme)
                .frame(minWidth: 860, minHeight: 560)
        }
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("Über Aether") { AboutPanel.show() }
                Button("Nach Updates suchen …") { appDelegate.updater.checkForUpdates() }
                    .disabled(!appDelegate.updater.canCheck)
            }
            CommandGroup(replacing: .newItem) {
                Button("Neue Flasche") {
                    appDelegate.store.createBottle(named: "Neue Flasche")
                }
                .keyboardShortcut("n")
            }
            CommandGroup(after: .newItem) {
                Divider()
                ForEach(Launcher.allCases) { launcher in
                    Button("\(launcher.displayName) installieren") {
                        appDelegate.store.installLauncher(launcher)
                    }
                }
            }
        }

        Settings {
            SettingsView()
                .environment(appDelegate.store)
                .environment(appDelegate.updater)
                .preferredColorScheme(AppearanceSetting.current.colorScheme)
        }
    }
}

/// Kümmert sich um Dinge, die SwiftUI allein nicht gut kann:
/// z.B. wenn im Finder eine .exe per Doppelklick mit Aether geöffnet wird.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = BottleStore()
    let updater = AppUpdater()
    let controllers = ControllerMonitor()
    private var emergency: EmergencyQuit?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Vorschaubild der Bibliothek erzeugen: Aether --render-preview <Pfad.png>
        if let index = CommandLine.arguments.firstIndex(of: "--render-preview"),
           CommandLine.arguments.count > index + 1 {
            PreviewRenderer.render(store: store, to: URL(fileURLWithPath: CommandLine.arguments[index + 1]))
            NSApp.terminate(nil)
            return
        }
        emergency = EmergencyQuit(store: store)
        // Nötig, damit das Fenster auch beim Start über `swift run` / Xcode nach vorne kommt.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            if url.scheme == "aether" {
                store.handleURL(url)   // z.B. aus einer Spiele-App in Launchpad
            } else {
                store.openExecutable(url)
            }
        }
    }

    /// Solange ein Spiel läuft, bleibt Aether im Hintergrund (Menüleiste + Notausgang ⌃⌥⌘Q).
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !store.hasRunningGames
    }
}

/// „Über Aether“: Standardfenster von macOS mit dem Pflichthinweis auf Wine (LGPL).
enum AboutPanel {
    @MainActor static func show() {
        let credits = NSMutableAttributedString(
            string: "Windows-Programme und Spiele auf dem Mac.\n\nDie Aether Engine basiert auf dem freien Wine-Projekt, lizenziert unter der GNU LGPL 2.1 (Quellcode: CodeWeavers CrossOver 26.3.0). Metal-Grafik: DXMT von Feifan He, MIT-Lizenz (github.com/3Shain/dxmt). ",
            attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor])
        credits.append(NSAttributedString(
            string: "winehq.org",
            attributes: [.font: NSFont.systemFont(ofSize: 11), .link: URL(string: "https://www.winehq.org")!]))
        credits.append(NSAttributedString(
            string: "\n\nAether ist Open Source (MIT). Quellcode von Aether und der Aether Engine: ",
            attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor]))
        credits.append(NSAttributedString(
            string: "github.com/9SOfgIHH/aether",
            attributes: [.font: NSFont.systemFont(ofSize: 11), .link: URL(string: "https://github.com/9SOfgIHH/aether")!]))
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        credits.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: credits.length))
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
        NSApp.activate(ignoringOtherApps: true)
    }
}

/// Erscheinungsbild: Dunkel ist Standard, Hell oder System wählbar (Einstellungen).
enum AppearanceSetting: String, CaseIterable, Identifiable {
    case dark, light, system
    var id: String { rawValue }
    var label: String {
        switch self {
        case .dark: "Dunkel"
        case .light: "Hell"
        case .system: "Wie macOS"
        }
    }
    var colorScheme: ColorScheme? {
        switch self {
        case .dark: .dark
        case .light: .light
        case .system: nil
        }
    }
    static var current: AppearanceSetting {
        AppearanceSetting(rawValue: UserDefaults.standard.string(forKey: "appearance") ?? "") ?? .dark
    }
}

/// Rendert die Bibliothek mit echten Daten in eine PNG-Datei (für Design/preview.png).
@MainActor
enum PreviewRenderer {
    static func render(store: BottleStore, to url: URL) {
        // Cover vorladen (die Karten laden sie sonst asynchron).
        for bottle in store.bottles {
            for game in store.steamGames[bottle.id] ?? [] {
                if let art = SteamLibrary.artwork(for: game.appID, in: bottle),
                   let image = NSImage(contentsOf: art), image.size.width >= 150 {
                    CoverCache.images["\(bottle.id.uuidString)-\(game.appID)"] = image
                }
            }
        }
        let view = HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                BrandHeader()
                Label("Bibliothek", systemImage: "square.grid.2x2.fill")
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.violet.opacity(0.35), in: RoundedRectangle(cornerRadius: 7))
                Label("Launcher", systemImage: "gamecontroller.fill").padding(.horizontal, 10)
                Text("FLASCHEN").font(.caption.bold()).foregroundStyle(.secondary).padding(.top, 8).padding(.horizontal, 10)
                ForEach(store.bottles) { bottle in
                    Label(bottle.name, systemImage: "shippingbox.fill").padding(.horizontal, 10)
                }
                Spacer()
            }
            .font(.system(size: 13, weight: .medium, design: .rounded))
            .padding(14)
            .frame(width: 230)
            .background(Color(white: 0.11))
            LibraryView(staticLayout: true)
                .frame(width: 950)
        }
        .frame(width: 1180, height: 760)
        .environment(store)
        .environment(\.colorScheme, .dark)
        .background(Color(white: 0.08))

        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        if let image = renderer.nsImage,
           let tiff = image.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: url)
        }
    }
}
