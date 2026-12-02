import SwiftUI

/// Launcher-Karten (Steam, Epic) mit Status und Aktionen.
struct LaunchersView: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Launcher")
                        .font(Theme.rounded(34, .heavy))
                    Text("Die Windows-Versionen von Steam und Epic – jeweils in einer eigenen Flasche.")
                        .font(Theme.rounded(14, .medium))
                        .foregroundStyle(.secondary)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 300, maximum: 460), spacing: 20)], spacing: 20) {
                    ForEach(Launcher.allCases) { launcher in
                        LauncherCard(launcher: launcher)
                    }
                }
            }
            .padding(28)
        }
        .background(Theme.canvas(scheme))
        .navigationTitle("Launcher")
    }
}

struct LauncherCard: View {
    @Environment(BottleStore.self) private var store
    let launcher: Launcher
    @State private var hovering = false

    private var installed: (bottle: Bottle, program: Program)? { store.installedLauncher(launcher) }
    private var isRunning: Bool {
        guard let installed else { return false }
        return store.isRunning(installed.program)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(launcher == .steam
                              ? AnyShapeStyle(LinearGradient(colors: [Color(red: 0.09, green: 0.16, blue: 0.27), Color(red: 0.05, green: 0.36, blue: 0.62)], startPoint: .topLeading, endPoint: .bottomTrailing))
                              : AnyShapeStyle(LinearGradient(colors: [Color(white: 0.18), Color(white: 0.05)], startPoint: .topLeading, endPoint: .bottomTrailing)))
                        .frame(width: 56, height: 56)
                    Image(systemName: launcher.symbol)
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(.white)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(launcher.displayName)
                        .font(Theme.rounded(20, .bold))
                    status
                }
                Spacer()
            }

            Text(description)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                if let progress = store.launcherStatus[launcher] {
                    ProgressView().controlSize(.small)
                    Text(progress).font(.callout).foregroundStyle(.secondary)
                } else if let installed {
                    if isRunning {
                        Button("Beenden") { store.stop(installed.program) }
                            .buttonStyle(.bordered)
                    } else {
                        Button {
                            store.openLauncher(launcher)
                        } label: {
                            Label("\(launcher.displayName) öffnen", systemImage: "play.fill")
                        }
                        .buttonStyle(BrandButtonStyle())
                    }
                } else {
                    Button {
                        store.installLauncher(launcher)
                    } label: {
                        Label("Installieren", systemImage: "arrow.down.circle.fill")
                    }
                    .buttonStyle(BrandButtonStyle())
                }
                Spacer()
            }
        }
        .padding(20)
        .card(cornerRadius: 20, highlighted: hovering)
        .scaleEffect(hovering ? 1.01 : 1)
        .animation(.spring(duration: 0.25), value: hovering)
        .onHover { hovering = $0 }
    }

    @ViewBuilder
    private var status: some View {
        if store.launcherStatus[launcher] != nil {
            StatusPill(text: "Wird installiert", color: .orange)
        } else if isRunning {
            StatusPill(text: "Läuft", color: .green)
        } else if installed != nil {
            StatusPill(text: "Installiert", color: Theme.violet)
        } else {
            StatusPill(text: "Nicht installiert", color: .gray)
        }
    }

    private var description: String {
        switch launcher {
        case .steam: "Kauf, lade und starte deine Windows-Spiele aus deiner Steam-Bibliothek. Fertige Spiele landen automatisch in deiner Aether-Bibliothek und in Launchpad."
        case .epic: "Der Epic Games Launcher mit deinen Epic-Spielen und den wöchentlichen Gratis-Spielen."
        }
    }
}
