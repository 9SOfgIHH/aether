import SwiftUI
import AppKit

/// Gelber Hinweis oben, wenn Wine oder Rosetta 2 fehlt.
struct EngineBanner: View {
    @Environment(BottleStore.self) private var store
    @State private var installer = EngineInstaller()

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.yellow)
                .font(.title2)
            VStack(alignment: .leading, spacing: 4) {
                if !store.rosettaInstalled {
                    Text("Rosetta 2 fehlt").font(.headline)
                    Text("Im Terminal installieren: softwareupdate --install-rosetta")
                        .font(.callout.monospaced())
                        .textSelection(.enabled)
                }
                if !store.engineInstalled {
                    Text("Aether Engine fehlt").font(.headline)
                    switch installer.phase {
                    case .downloading(let progress):
                        ProgressView(value: progress) {
                            Text("Lädt die Aether Engine … \(Int(progress * 100)) %").font(.callout)
                        }
                        .frame(maxWidth: 320)
                    case .verifying:
                        Text("Prüft den Download …").font(.callout).foregroundStyle(.secondary)
                    case .extracting:
                        Text("Entpackt die Aether Engine …").font(.callout).foregroundStyle(.secondary)
                    case .failed(let message):
                        Text(message).font(.callout).foregroundStyle(.red)
                    case .idle, .done:
                        Text("Einmaliger Download, etwa 235 MB. Danach laufen Windows-Programme direkt in Aether.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Spacer()
            if !store.engineInstalled {
                Button("Aether Engine installieren") {
                    Task {
                        await installer.install()
                        store.refreshEngineStatus()
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(installer.isBusy)
            }
            Button("Erneut prüfen") { store.refreshEngineStatus() }
        }
        .padding(14)
        .background(.yellow.opacity(0.12))
    }

}

/// Zeigt, was Wine gerade ausgibt. Hilfreich, wenn etwas nicht startet.
struct LogView: View {
    @Environment(BottleStore.self) private var store

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label("Log", systemImage: "text.alignleft")
                    .font(.caption.bold())
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Leeren") { store.clearLog() }
                    .buttonStyle(.borderless)
                    .font(.caption)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)

            ScrollViewReader { proxy in
                ScrollView {
                    Text(store.log.isEmpty ? "Noch nichts passiert." : store.log)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(store.log.isEmpty ? Color.secondary : Color.primary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                    Color.clear.frame(height: 1).id("end")
                }
                .onChange(of: store.log) {
                    proxy.scrollTo("end", anchor: .bottom)
                }
            }
        }
        .background(Color(nsColor: .textBackgroundColor).opacity(0.5))
    }
}

/// Einstellungsfenster (⌘,).
struct SettingsView: View {
    @Environment(BottleStore.self) private var store
    @Environment(AppUpdater.self) private var updater
    @State private var autoUpdate = true

    var body: some View {
        Form {
            Section("Status") {
                LabeledContent("Aether Engine", value: store.engineInstalled ? "gefunden" : "fehlt")
                if let wine = store.engine.locate() {
                    LabeledContent("Pfad", value: wine.path)
                }
                LabeledContent("Rosetta 2", value: store.rosettaInstalled ? "installiert" : "fehlt")
            }
            Section("Updates") {
                Toggle("Automatisch nach Updates suchen", isOn: $autoUpdate)
                    .onChange(of: autoUpdate) { _, value in updater.automaticallyChecks = value }
                    .disabled(!AppUpdater.isConfigured)
                HStack {
                    Text("Version \(updater.currentVersion)").foregroundStyle(.secondary)
                    Spacer()
                    Button("Jetzt suchen") { updater.checkForUpdates() }
                        .disabled(!updater.canCheck)
                }
            }
            Section("Darstellung") {
                Picker("Erscheinungsbild", selection: Binding(
                    get: { AppearanceSetting.current },
                    set: { UserDefaults.standard.set($0.rawValue, forKey: "appearance") }
                )) {
                    ForEach(AppearanceSetting.allCases) { Text($0.label).tag($0) }
                }
                Text("Gilt nach einem Neustart von Aether.").font(.caption).foregroundStyle(.secondary)
            }
            Section("Spiele") {
                @Bindable var store = store
                Toggle("Spiele-Apps in /Programme statt ~/Programme ablegen", isOn: $store.gameAppsInSystemFolder)
                    .disabled(!GameAppMaker.canUseSystemFolder)
                Text("Für jedes fertig installierte Steam-Spiel legt Aether eine Mac-App in „\(store.gameAppsFolder.path)“ an. Sie erscheint in Launchpad und Spotlight.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Über die Engine") {
                Text("Die Aether Engine basiert auf dem freien Wine-Projekt (LGPL 2.1, Quellcode von CodeWeavers CrossOver 26.3.0). Metal-Grafik: DXMT von Feifan He (MIT-Lizenz).")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Link("winehq.org", destination: URL(string: "https://www.winehq.org")!)
                    .font(.callout)
                Link("Quellcode von Aether und der Aether Engine", destination: URL(string: "https://github.com/9SOfgIHH/aether")!)
                    .font(.callout)
            }
            Section("Ordner") {
                LabeledContent("Daten", value: AetherPaths.root.path)
                Button("Datenordner im Finder öffnen") {
                    NSWorkspace.shared.open(AetherPaths.root)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .onAppear {
            store.refreshEngineStatus()
            autoUpdate = updater.automaticallyChecks
        }
    }
}
