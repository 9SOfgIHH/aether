import GameController
import Observation
import SwiftUI

/// Beobachtet, welche Controller (Xbox, PlayStation, …) mit dem Mac verbunden sind.
///
/// Nur zur Anzeige in Aether. Die Spiele bekommen die Controller über Wines Treiber
/// (winebus.sys mit SDL2, siehe EngineFixes) als normale XInput-Controller.
@MainActor
@Observable
final class ControllerMonitor {
    struct Pad: Identifiable, Equatable {
        let id: ObjectIdentifier
        let name: String
        let kind: Kind
        /// 0…1, nil wenn unbekannt.
        let battery: Float?
        let charging: Bool
    }

    enum Kind {
        case xbox, playstation, nintendo, other

        var symbol: String {
            switch self {
            case .xbox: "logo.xbox"
            case .playstation: "logo.playstation"
            default: "gamecontroller.fill"
            }
        }
    }

    private(set) var pads: [Pad] = []
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var timer: Timer?

    init() {
        // Auch im Hintergrund aktuell bleiben (z.B. während ein Spiel im Vordergrund läuft).
        GCController.shouldMonitorBackgroundEvents = true
        let center = NotificationCenter.default
        for name in [Notification.Name.GCControllerDidConnect, .GCControllerDidDisconnect] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            })
        }
        // Akkustand ändert sich langsam; einmal pro Minute nachsehen.
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        refresh()
    }

    func refresh() {
        let new = GCController.controllers().map { controller in
            Pad(
                id: ObjectIdentifier(controller),
                name: Self.displayName(controller),
                kind: Self.kind(controller),
                battery: controller.battery.map { $0.batteryState == .unknown ? nil : $0.batteryLevel } ?? nil,
                charging: controller.battery?.batteryState == .charging)
        }
        if new != pads { pads = new }
    }

    private static func kind(_ controller: GCController) -> Kind {
        if controller.physicalInputProfile is GCDualSenseGamepad || controller.physicalInputProfile is GCDualShockGamepad {
            return .playstation
        }
        if controller.physicalInputProfile is GCXboxGamepad { return .xbox }
        let text = "\(controller.vendorName ?? "") \(controller.productCategory)".lowercased()
        if text.contains("xbox") { return .xbox }
        if text.contains("dualsense") || text.contains("dualshock") || text.contains("playstation") { return .playstation }
        if text.contains("nintendo") || text.contains("joy-con") || text.contains("pro controller") { return .nintendo }
        return .other
    }

    private static func displayName(_ controller: GCController) -> String {
        switch controller.productCategory {
        case "DualSense": return "PS5-Controller (DualSense)"
        case "DualSense Edge": return "PS5-Controller (DualSense Edge)"
        case "DualShock 4": return "PS4-Controller (DualShock 4)"
        case "Xbox One", "Xbox Series": return "Xbox-Controller"
        default: return controller.vendorName ?? controller.productCategory
        }
    }
}

/// Kleine Anzeige der verbundenen Controller (Seitenleiste).
struct ControllerStatusView: View {
    @Environment(ControllerMonitor.self) private var monitor

    var body: some View {
        if monitor.pads.isEmpty {
            Label("Kein Controller verbunden", systemImage: "gamecontroller")
                .foregroundStyle(.secondary)
                .help("Xbox- und PS5-Controller per Bluetooth koppeln: Systemeinstellungen → Bluetooth. Sie funktionieren dann in den Spielen.")
        } else {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(monitor.pads) { pad in
                    HStack(spacing: 6) {
                        Image(systemName: pad.kind.symbol)
                            .foregroundStyle(Theme.violet)
                        Text(pad.name).lineLimit(1)
                        Spacer(minLength: 4)
                        if let battery = pad.battery {
                            Image(systemName: Self.batterySymbol(battery, charging: pad.charging))
                                .foregroundStyle(battery < 0.2 && !pad.charging ? .red : .secondary)
                                .help("Akku: \(Int(battery * 100)) %")
                        }
                    }
                }
            }
            .help("Verbundene Controller funktionieren in den Spielen wie unter Windows.")
        }
    }

    static func batterySymbol(_ level: Float, charging: Bool) -> String {
        if charging { return "battery.100.bolt" }
        switch level {
        case ..<0.15: return "battery.0"
        case ..<0.4: return "battery.25"
        case ..<0.65: return "battery.50"
        case ..<0.9: return "battery.75"
        default: return "battery.100"
        }
    }
}
