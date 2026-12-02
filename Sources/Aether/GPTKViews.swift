import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Führt durch das Einrichten von D3DMetal: GPTK bei Apple laden, dann die DMG auswählen.
struct GPTKSheet: View {
    @Environment(BottleStore.self) private var store
    /// Gesetzt, wenn ein bestimmtes Spiel D3DMetal braucht.
    var request: GPTKRequest?
    var onClose: () -> Void

    @State private var showingImporter = false
    @State private var isDropTargeted = false
    @State private var foundInDownloads: URL?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Image(systemName: "cube.transparent.fill")
                    .font(.system(size: 34))
                    .foregroundStyle(Theme.violet)
                VStack(alignment: .leading, spacing: 2) {
                    Text(request == nil ? "DirectX 12 einrichten" : "\(request!.gameName) braucht DirectX 12")
                        .font(Theme.rounded(20, .heavy))
                    Text("Dafür nutzt Aether D3DMetal aus Apples kostenlosem „Game Porting Toolkit“. Apple erlaubt nicht, es mitzuliefern – du lädst es einmal selbst.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            step(1, "Bei Apple herunterladen",
                 "Mit deinem Apple-Account anmelden (kostenlos) und die neueste Datei „Game Porting Toolkit“ (.dmg) laden.") {
                Button("Download-Seite öffnen") { NSWorkspace.shared.open(D3DMetalInstaller.downloadPage) }
            }

            step(2, "Datei an Aether geben",
                 "Die heruntergeladene .dmg auswählen oder hierher ziehen. Aether kopiert nur D3DMetal heraus, die Datei kannst du danach löschen.") {
                HStack {
                    if let found = foundInDownloads {
                        Button("„\(found.lastPathComponent)“ übernehmen") { store.importGPTK(from: found) }
                            .buttonStyle(.borderedProminent)
                    }
                    Button("Datei auswählen …") { showingImporter = true }
                }
            }

            status

            HStack {
                if request != nil {
                    Button("Ohne D3DMetal versuchen") {
                        store.dismissGPTKRequest(tryAnyway: true)
                        onClose()
                    }
                    .help("Startet das Spiel trotzdem. Reine DirectX-12-Spiele starten dann meist nicht.")
                }
                Spacer()
                Button(D3DMetalInstaller.isInstalled ? "Fertig" : "Abbrechen") {
                    store.dismissGPTKRequest(tryAnyway: false)
                    onClose()
                }
                .keyboardShortcut(.cancelAction)
            }
        }
        .padding(24)
        .frame(width: 520)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(isDropTargeted ? Color.accentColor : .clear, lineWidth: 3)
        )
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            guard let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                Task { @MainActor in store.importGPTK(from: url) }
            }
            return true
        }
        .fileImporter(isPresented: $showingImporter,
                      allowedContentTypes: [.diskImage, .folder, .volume]) { result in
            if case .success(let url) = result {
                let access = url.startAccessingSecurityScopedResource()
                store.importGPTK(from: url)
                if access {
                    // Der Import läuft im Hintergrund weiter; Aether ist nicht in der Sandbox.
                    url.stopAccessingSecurityScopedResource()
                }
            }
        }
        .onAppear { foundInDownloads = Self.findInDownloads() }
        .onChange(of: store.d3dMetal.phase) { _, phase in
            // Nach dem Einrichten startet BottleStore das Spiel selbst; das Fenster schließt sich.
            if phase == .done, request != nil { onClose() }
        }
    }

    @ViewBuilder
    private var status: some View {
        switch store.d3dMetal.phase {
        case .working(let text):
            ProgressView(text).controlSize(.small)
        case .failed(let message):
            Label(message, systemImage: "xmark.octagon.fill")
                .foregroundStyle(.red)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
        case .done:
            Label("D3DMetal \(D3DMetalInstaller.version ?? "") ist eingerichtet.", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .idle:
            if D3DMetalInstaller.isInstalled {
                Label("D3DMetal \(D3DMetalInstaller.version ?? "") ist schon eingerichtet. Eine neuere GPTK-Version kannst du hier einfach übernehmen.",
                      systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .font(.callout)
            }
        }
    }

    private func step(_ number: Int, _ title: String, _ text: String,
                      @ViewBuilder action: () -> some View) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(number)")
                .font(Theme.rounded(15, .heavy))
                .frame(width: 28, height: 28)
                .background(Circle().fill(Theme.violet.opacity(0.18)))
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.headline)
                Text(text).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                action()
            }
        }
    }

    /// Neueste GPTK-DMG im Download-Ordner, falls schon geladen.
    static func findInDownloads() -> URL? {
        let fm = FileManager.default
        guard let downloads = fm.urls(for: .downloadsDirectory, in: .userDomainMask).first,
              let items = try? fm.contentsOfDirectory(at: downloads, includingPropertiesForKeys: [.contentModificationDateKey])
        else { return nil }
        return items
            .filter {
                let name = $0.lastPathComponent.lowercased()
                return $0.pathExtension.lowercased() == "dmg"
                    && (name.contains("game_porting_toolkit") || name.contains("game porting toolkit"))
            }
            .max {
                let a = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let b = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return a < b
            }
    }
}
