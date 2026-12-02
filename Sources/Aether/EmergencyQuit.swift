import AppKit
import Carbon

/// Notausgang: globales Tastenkürzel ⌃⌥⌘Q und ein Symbol in der Menüleiste.
/// Beendet laufende Spiele sofort – auch wenn sie im Vollbild Maus und Tastatur festhalten.
/// Carbons RegisterEventHotKey braucht keine Bedienungshilfen-Berechtigung.
@MainActor
final class EmergencyQuit: NSObject, NSMenuDelegate {
    private let store: BottleStore
    private var statusItem: NSStatusItem?
    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?

    static let shortcutText = "⌃⌥⌘Q"

    init(store: BottleStore) {
        self.store = store
        super.init()
        installStatusItem()
        registerHotKey()
    }

    // MARK: - Tastenkürzel

    private func registerHotKey() {
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let userData = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, _, userData in
            guard let userData else { return noErr }
            let controller = Unmanaged<EmergencyQuit>.fromOpaque(userData).takeUnretainedValue()
            Task { @MainActor in controller.quitAllGames() }
            return noErr
        }, 1, &eventType, userData, &handlerRef)

        let id = EventHotKeyID(signature: OSType(0x4145_5448), id: 1)   // 'AETH'
        let modifiers = UInt32(cmdKey | optionKey | controlKey)
        RegisterEventHotKey(UInt32(kVK_ANSI_Q), modifiers, id, GetApplicationEventTarget(), 0, &hotKeyRef)
    }

    // MARK: - Menüleiste

    private func installStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            let image = NSImage(systemSymbolName: "sparkle", accessibilityDescription: "Aether")
            image?.isTemplate = true
            button.image = image
            button.toolTip = "Aether – Notausgang: \(Self.shortcutText) beendet alle Spiele"
        }
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        statusItem = item
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let running = store.runningGameNames()

        let title = NSMenuItem(title: running.isEmpty ? "Keine Spiele aktiv" : "Laufende Spiele", action: nil, keyEquivalent: "")
        title.isEnabled = false
        menu.addItem(title)
        for name in running {
            let entry = NSMenuItem(title: "   \(name)", action: nil, keyEquivalent: "")
            entry.isEnabled = false
            menu.addItem(entry)
        }
        menu.addItem(.separator())

        let quitGames = NSMenuItem(title: "Spiele sofort beenden", action: #selector(quitGamesAction), keyEquivalent: "q")
        quitGames.keyEquivalentModifierMask = [.control, .option, .command]
        quitGames.target = self
        quitGames.isEnabled = !running.isEmpty
        menu.addItem(quitGames)

        let quitAll = NSMenuItem(title: "Alles beenden (auch Steam)", action: #selector(quitEverythingAction), keyEquivalent: "")
        quitAll.target = self
        menu.addItem(quitAll)

        menu.addItem(.separator())
        let open = NSMenuItem(title: "Aether öffnen", action: #selector(openAether), keyEquivalent: "")
        open.target = self
        menu.addItem(open)
    }

    @objc private func quitGamesAction() { quitAllGames() }

    @objc private func quitEverythingAction() {
        for bottle in store.bottles { store.killAll(in: bottle.id) }
        restoreDisplays()
    }

    @objc private func openAether() {
        NSApp.activate(ignoringOtherApps: true)
        NSApp.windows.first { $0.canBecomeMain }?.makeKeyAndOrderFront(nil)
    }

    func quitAllGames() {
        let count = store.killRunningGames()
        restoreDisplays()
        if count > 0 { NSSound(named: "Pop")?.play() }
    }

    /// Falls ein Spiel die Auflösung umgestellt hat.
    private func restoreDisplays() {
        CGRestorePermanentDisplayConfiguration()
    }
}
