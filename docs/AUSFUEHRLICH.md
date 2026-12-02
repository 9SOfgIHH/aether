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
- **Grafik-Auswahl** pro Flasche: Automatisch, DXMT (DirectX 10/11), D3DMetal (DirectX 11/12) oder OpenGL.
- **DirectX 12** über D3DMetal aus Apples Game Porting Toolkit (siehe unten).
- **Werkzeuge**: winecfg, Registry-Editor, Task-Manager, C:-Laufwerk im Finder.
- **Live-Log**, damit man sieht, warum etwas nicht startet.
- **Steam und Epic Games mit einem Klick** (Seitenleiste „Launcher“ oder Menü „Ablage“): installiert die Windows-Version in ihrer eigenen Flasche, unabhängig von der Mac-Steam-App.

Aether braucht die Aether Engine. Am einfachsten im gelben Hinweis auf „Aether Engine installieren“ klicken. Sie landet in `~/Library/Application Support/Aether/Engines/aether/`. Wer sie selbst bauen möchte: Anleitung und Patches in [`Engine/`](../Engine/README.md).

## Fahrplan
1. ✅ Grundgerüst: Oberfläche, Flaschen, .exe starten
2. ✅ Aether Engine automatisch herunterladen (Knopf „Aether Engine installieren“), Updates folgen
3. 🟡 Grafik: DXMT ✅, D3DMetal (Game Porting Toolkit) ✅, DXVK + MoltenVK offen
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
| `DXMTInstaller.swift` | Lädt DXMT (DirectX 10/11 → Metal) |
| `D3DMetal.swift` | Übernimmt D3DMetal aus Apples GPTK-DMG, erkennt DirectX-12-Spiele |
| `GPTKViews.swift` | Fenster „DirectX 12 einrichten“ |
| `Compatibility.swift` | Kompatibilitätsliste laden, Schilder, „Kompatibilität melden“ |
| `Controllers.swift` | Zeigt verbundene Controller an |
| `EngineFixes.swift` | Spielt verbesserte Engine-Dateien ein (Controller-Treiber mit SDL2) |
| `Updater.swift` | Automatische Updates (Sparkle) |
| `AppBundler.swift` | Baut pro Programm ein kleines App-Bundle mit den passenden Grafik-DLLs |

## DirectX 12 (D3DMetal)
Apple erlaubt nicht, D3DMetal mit Aether weiterzugeben. Darum lädt jeder Nutzer das kostenlose
**Game Porting Toolkit** selbst von [developer.apple.com](https://developer.apple.com/download/all/?q=game%20porting%20toolkit)
(Apple-Account nötig). Aether zeigt das Fenster „DirectX 12 einrichten“, sobald ein Spiel es braucht
(oder unter Flasche → Erweitert). Dort wählt man die heruntergeladene `.dmg`; Aether öffnet sie
(auch die zweite DMG „Evaluation environment for Windows games“ darin), kopiert `redist/lib/external`
und die D3DMetal-Module aus `redist/lib/wine` nach `~/Library/Application Support/Aether/Engines/d3dmetal`
und wirft die DMGs wieder aus. Die Engine bleibt unverändert: Das App-Bundle des Programms bekommt
einen eigenen DLL-Ordner, in dem `d3d12`, `dxgi`, `d3d11`, `d3d10` und `atidxx64` auf D3DMetal zeigen,
und Verweise `d3d12.so` usw. auf `libd3dshared.dylib`. Die D3DMetal-Module brauchen keine Wine-Interna,
darum passen auch neuere GPTK-Versionen.

Wann D3DMetal genutzt wird:
- Grafik „D3DMetal“: immer.
- Grafik „Automatisch“: wenn die exe `d3d12.dll` einbindet, aber nicht `d3d11.dll`, oder neben ihr
  das Agility SDK (`D3D12/D3D12Core.dll`) liegt. Sonst DXMT. Unity- und Unreal-Spiele starten wie
  bisher mit `-force-d3d11`/`-dx11` über DXMT.
- Steam-Spiele laufen mit Steams Grafik-DLLs. Startet man ein DirectX-12-Spiel über Aether, während
  Steam mit DXMT läuft, startet Aether Steam einmal mit D3DMetal neu. Wer Spiele direkt in Steam
  startet, stellt die Steam-Flasche am besten auf „D3DMetal“.

## Kompatibilitätsliste
Auf den Spielkarten zeigt Aether ein Schild: **Läuft**, **Läuft mit Tricks** oder **Läuft nicht**.
Die Liste ist die Datei [`compatibility.json`](../compatibility.json) hier im Repo, ganz ohne eigenen
Server. Aether liefert eine Kopie mit und lädt einmal am Tag die aktuelle Fassung von GitHub
(`Compatibility.swift`). Steht bei einem Eintrag `args` (z.B. `["-dx11"]`), nutzt Aether diese
Startargumente automatisch, solange der Nutzer keine eigenen gesetzt hat.

**Melden:** Rechtsklick auf ein Spiel → „Kompatibilität melden …“ (oder „Melden …“ in der Flasche).
Aether öffnet ein vorausgefülltes [GitHub-Issue](https://github.com/9SOfgIHH/aether/issues?q=label%3Akompatibilit%C3%A4t)
mit Spiel, Status, Aether-/macOS-Version und Mac-Modell. Der Nutzer sieht alles vor dem Abschicken.

**Eintragen (Maintainer):** bestätigte Meldung in `compatibility.json` übernehmen, `updated` auf das
heutige Datum setzen, committen und pushen. Ab dem nächsten Tag sehen alle Aether-Nutzer den Eintrag.

```json
{ "steam": "4678800", "name": "Train Sim World 7", "status": "tricks",
  "note": "Startet mit -dx11 über Metal.", "args": ["-dx11"], "tested": "2026-12-01" }
```
`status` ist `laeuft`, `tricks` oder `laeuft-nicht`. Spiele ohne Steam statt `steam` mit `"exe": "Spiel.exe"`.

## Controller
Xbox- und PS5-Controller (und die meisten anderen) einfach in den macOS-Systemeinstellungen per
Bluetooth koppeln. Aether zeigt verbundene Controller samt Akkustand unten in der Seitenleiste
(`Controllers.swift`, Apples GameController-Framework). In den Spielen erscheinen sie über Wines
`winebus.sys` mit SDL2 als XInput-Controller, so wie ein Xbox-Controller unter Windows. Details zum
nachgebauten Treiber: [Engine/README.md](../Engine/README.md#controller-sdl2).

## Updates (Sparkle)
Aether sucht täglich nach Updates (abschaltbar in den Einstellungen, „Nach Updates suchen …“ im
App-Menü). Dafür nutzt es [Sparkle](https://sparkle-project.org) (MIT-Lizenz). Die Update-Liste
`appcast.xml` liegt im neuesten GitHub-Release neben `Aether.dmg`
(`releases/latest/download/appcast.xml`, siehe `SUFeedURL` in `Support/Info.plist`).

Jedes Update ist mit einem EdDSA-Schlüssel signiert. Der geheime Teil liegt nur im Schlüsselbund des
Maintainers (Konto „aether“), der öffentliche steht als `SUPublicEDKey` in `Support/Info.plist`.
Einmalig anlegen: `.build/artifacts/sparkle/Sparkle/bin/generate_keys --account aether`
(öffentlichen Teil später mit `-p --account aether` anzeigen).

Neue Version: `CFBundleShortVersionString` **und** `CFBundleVersion` (Zahl, immer größer) in
`Support/Info.plist` erhöhen, `scripts/release.sh` ausführen, dann
`gh release create v<Version> dist/Aether.dmg dist/appcast.xml`.

## Lizenz
Der Quellcode von Aether steht unter der [MIT-Lizenz](../LICENSE). Details zu allen Fremdkomponenten: [THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md).

Die Aether Engine basiert auf dem freien [Wine-Projekt](https://www.winehq.org) (GNU LGPL 2.1), gebaut aus dem offenen CrossOver-Quellcode von CodeWeavers (siehe `Engine/README.md`). Der vollständige Quellcode der Engine liegt im Release [engine-26.3.0](https://github.com/9SOfgIHH/aether/releases/tag/engine-26.3.0). Apples Game Porting Toolkit (D3DMetal) wird nicht mitgeliefert; jeder Nutzer lädt es selbst bei Apple. Die Metal-Grafik nutzt [DXMT](https://github.com/3Shain/dxmt) von Feifan He (MIT-Lizenz); Aether lädt sie auf Wunsch nach `Engines/dxmt`. Die mitgelieferten Laufzeitbibliotheken (FreeType, GnuTLS, MoltenVK, SDL2) stammen aus den Open-Source-Builds von [Gcenx/macOS_Wine_builds](https://github.com/Gcenx/macOS_Wine_builds).

## Grenzen
Spiele mit Kernel-Anti-Cheat (z.B. Fortnite, Valorant, GTA Online) laufen mit Wine nicht. Das liegt an den Spieleherstellern, nicht an Aether.

## Release bauen (für Maintainer)
```bash
bash scripts/release.sh
```
Baut, signiert (Developer ID, Hardened Runtime) und notarisiert `dist/Aether.dmg`. Ohne Notarisierung: `SKIP_NOTARIZE=1 bash scripts/release.sh`. Einmalig nötig: `xcrun notarytool store-credentials aether --apple-id … --team-id …`.

Aether steht in keiner Verbindung zu CodeWeavers, Valve, Epic Games oder Apple.
