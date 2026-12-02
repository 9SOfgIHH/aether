# Aether – ausführliche Infos

Für Entwickler und Neugierige. Die einfache Anleitung steht in der [README](../README.md).

Windows-Programme und Spiele auf dem Mac ans Licht bringen.
Aether ist eine kostenlose, quelloffene Mac-App (nur Apple-Chips ab M1, macOS 14 Sonoma oder neuer), die `.exe`-Dateien mit der Aether Engine (auf Basis von Wine) startet.

> **English:** Aether is a free, open-source macOS app (Apple silicon, macOS 14+) that runs Windows programs and games using the Aether Engine, a build of Wine. Download the latest `.dmg` from [Releases](https://github.com/9SOfgIHH/aether/releases), drag Aether into Applications (first launch: System Settings → Privacy & Security → “Open Anyway”, the app is signed but not yet notarized) and click “Install Aether Engine” on first launch. App code: MIT. Engine: Wine, LGPL 2.1 (source in the release). See `THIRD_PARTY_NOTICES.md`.

> ⚠️ **Hinweis:** Aether ist mit einer Apple-Developer-ID signiert, aber **noch nicht von Apple notarisiert**. Beim ersten Öffnen zeigt macOS deshalb eine Warnung. Die App muss einmal von Hand freigegeben werden (siehe Schritt 3 unten). Danach startet sie ganz normal.

## Herunterladen
1. Die neueste `Aether.dmg` unter [Releases](https://github.com/9SOfgIHH/aether/releases) laden.
2. Öffnen und Aether in den Ordner „Programme“ ziehen.
3. **Erster Start:** Die App ist mit einer Apple-Developer-ID signiert, aber noch nicht notarisiert. macOS zeigt deshalb beim ersten Öffnen eine Warnung. So geht es trotzdem: Aether einmal öffnen, die Meldung schließen, dann **Systemeinstellungen → Datenschutz & Sicherheit** und unten bei „Aether“ auf **„Dennoch öffnen“** klicken. Das ist nur einmal nötig.
4. Danach oben im gelben Hinweis auf **„Aether Engine installieren“** klicken (einmalig, etwa 235 MB).
5. Falls noch nicht vorhanden, Rosetta 2 installieren: `softwareupdate --install-rosetta`

## Selbst bauen

**In Xcode (am einfachsten):**
1. `Package.swift` doppelklicken, dann öffnet sich das Projekt in Xcode.
2. Oben „Aether“ und „My Mac“ auswählen, dann ⌘R drücken.

**Als richtige App (mit Doppelklick auf .exe):**
```bash
git clone https://github.com/9SOfgIHH/aether.git
cd aether
bash build.sh
open build/Aether.app
```
Danach im Finder auf eine `.exe` rechtsklicken, „Öffnen mit“ und dann „Aether“ wählen.

## Was schon geht (Version 0.1)
- **Flaschen**: Jede Flasche ist eine eigene Windows-Umgebung mit eigenem C:-Laufwerk.
- **.exe reinziehen** oder auswählen, dann mit einem Klick starten und stoppen.
- **Doppelklick im Finder** öffnet die .exe direkt in Aether.
- **Grafik-Auswahl** pro Flasche (D3DMetal, DXVK, WineD3D). Noch Vorbereitung, siehe Schritt 3.
- **Werkzeuge**: winecfg, Registry-Editor, Task-Manager, C:-Laufwerk im Finder.
- **Live-Log**, damit man sieht, warum etwas nicht startet.
- **Steam und Epic Games mit einem Klick** (Seitenleiste „Launcher“ oder Menü „Ablage“): installiert die Windows-Version in ihrer eigenen Flasche, unabhängig von der Mac-Steam-App.

Aether braucht die Aether Engine. Am einfachsten im gelben Hinweis auf „Aether Engine installieren“ klicken. Sie landet in `~/Library/Application Support/Aether/Engines/aether/`. Wer sie selbst bauen möchte: Anleitung und Patches in [`Engine/`](../Engine/README.md).

## Fahrplan
1. ✅ Grundgerüst: Oberfläche, Flaschen, .exe starten
2. ✅ Aether Engine automatisch herunterladen (Knopf „Aether Engine installieren“), Updates folgen
3. ⬜ Grafik: D3DMetal (Game Porting Toolkit) und DXVK + MoltenVK richtig einbinden
4. ⬜ Programme als eigene Mac-Verknüpfung ins Dock / den Programme-Ordner legen
5. 🟡 Steam und Epic Games mit einem Klick installieren (Feintuning folgt), Controller-Unterstützung
6. 🟡 App-Icon ✅, Open-Source-Veröffentlichung ✅, Feinschliff

## Aufbau
| Datei | Aufgabe |
|---|---|
| `AetherApp.swift` | Start der App, Doppelklick auf .exe im Finder |
| `Models.swift` | Flasche, Programm, Grafik-Backend, Speicherorte |
| `LauncherInstaller.swift` | Steam und Epic Games: Download-Adressen, stille Installation |
| `EngineInstaller.swift` | Lädt die Aether Engine aus dem GitHub-Release und prüft die Prüfsumme |
| `BottleStore.swift` | Verwaltet Flaschen, startet Programme, sammelt das Log |
| `WineEngine.swift` | Findet die Aether Engine und startet Programme mit den richtigen Einstellungen |
| `ContentView.swift` | Hauptfenster mit Seitenleiste |
| `BottleDetailView.swift` | Ansicht einer Flasche mit Drag & Drop |
| `SupportViews.swift` | Hinweis-Banner, Log, Einstellungen |

## Lizenz
Der Quellcode von Aether steht unter der [MIT-Lizenz](../LICENSE). Details zu allen Fremdkomponenten: [THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md).

Die Aether Engine basiert auf dem freien [Wine-Projekt](https://www.winehq.org) (GNU LGPL 2.1), gebaut aus dem offenen CrossOver-Quellcode von CodeWeavers (siehe `Engine/README.md`). Der vollständige Quellcode der Engine liegt im Release [engine-26.3.0](https://github.com/9SOfgIHH/aether/releases/tag/engine-26.3.0). Apples Game Porting Toolkit (D3DMetal) wird nicht mitgeliefert. Die Metal-Grafik nutzt [DXMT](https://github.com/3Shain/dxmt) von Feifan He (MIT-Lizenz); Aether lädt sie auf Wunsch nach `Engines/dxmt`. Die mitgelieferten Laufzeitbibliotheken (FreeType, GnuTLS, MoltenVK, SDL2) stammen aus den Open-Source-Builds von [Gcenx/macOS_Wine_builds](https://github.com/Gcenx/macOS_Wine_builds).

## Grenzen
Spiele mit Kernel-Anti-Cheat (z.B. Fortnite, Valorant, GTA Online) laufen mit Wine nicht. Das liegt an den Spieleherstellern, nicht an Aether.

## Release bauen (für Maintainer)
```bash
bash scripts/release.sh
```
Baut, signiert (Developer ID, Hardened Runtime) und notarisiert `dist/Aether.dmg`. Ohne Notarisierung: `SKIP_NOTARIZE=1 bash scripts/release.sh`. Einmalig nötig: `xcrun notarytool store-credentials aether --apple-id … --team-id …`.

Aether steht in keiner Verbindung zu CodeWeavers, Valve, Epic Games oder Apple.
