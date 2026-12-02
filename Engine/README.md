# Aether Engine – Bauanleitung

Die Aether Engine ist Wine aus dem offenen CrossOver-Quellcode von CodeWeavers (LGPL 2.1),
mit drei kleinen Aether-Patches. Sie liegt nach dem Bau in
`~/Library/Application Support/Aether/Engines/aether/wine`.

Stand: CrossOver 26.3.0 (Wine 11.0), x86_64 (läuft auf Apple-Chips über Rosetta 2).

## Patches (`patches/`)
| Datei | Wozu |
|---|---|
| `0001-steam-ein-dock-symbol.patch` | `winemac.drv`: steam.exe bekommt kein eigenes Dock-Symbol (nutzt CodeWeavers' vorhandenen Mechanismus „CW HACK 24141“). |
| `0002-chromium-in-process-gpu.patch` | `kernelbase`: startet Chromium-/Electron-Programme (Steams Oberfläche, Electron-Spiele wie Bus Manager 26, Launcher; erkannt an `v8_context_snapshot.bin` neben der exe) mit `--in-process-gpu`. **Behebt schwarze/durchsichtige Fenster von Steam und Electron-Spielen.** Chromium malt sonst aus einem separaten GPU-Prozess in das Fenster; Zeichnen in Fenster anderer Prozesse kommt mit Wines Mac-Treiber nie an. |
| `0003-cmd-q-und-kein-display-capture.patch` | `winemac.drv`: ⌘Q beendet Spiele sauber (Launcher wie Steam bleiben verschont), und Vollbild-Spiele „kapern“ den Bildschirm nicht mehr (kein Display-Capture). |

Zusätzlich nach `configure`: in `obj/include/config.h` `HAVE_PIPE2` entfernen, wenn mit einem neueren
macOS-SDK gebaut wird, als auf dem Ziel-Mac läuft (z. B. SDK 27, macOS 26). Sonst stürzt jeder Start
in `ntdll.so` ab (`pipe2` ist zur Laufzeit NULL). Außerdem die `SONAME_LIB…`-Einträge auf reine
Dateinamen setzen (`libfreetype.dylib`, `libgnutls.dylib`, `libvulkan.dylib`).

## Werkzeuge
```bash
brew install bison mingw-w64 pkgconf
```
Xcode (clang) wird vorausgesetzt. Die x86_64-Laufzeitbibliotheken (FreeType, GnuTLS, MoltenVK,
SDL2, Vulkan-Loader) stammen aus den Open-Source-Builds von Gcenx (`Gcenx/macOS_Wine_builds`,
`lib/*.dylib`) und liegen beim Bau unter `deps/lib`, Header aus Homebrew unter `deps/include`.

## Ablauf
1. Quellen laden: `https://media.codeweavers.com/pub/crossover/source/crossover-sources-26.3.0.tar.gz`
   (SHA-256 `ac99c8ca4b3848f3e81784135f023df266b61c2345726ea55a50b3e030dd6872`), entpacken.
2. Patches anwenden: `cd sources/wine && for p in …/patches/*.patch; do patch -p1 < "$p"; done`
3. `arch -x86_64 bash configure.sh` (siehe Datei hier), danach `config.h` wie oben anpassen.
4. `arch -x86_64 make -j8` und `make install` (in einen Ordner ohne Leerzeichen im Pfad).
5. In den Engine-Ordner kopieren: `bin/wine`, `bin/wineserver`, `lib/wine`, `share/wine`,
   die `lib/*.dylib` von oben, `share/wine/gecko` und `share/wine/mono` (Mono-Ordner zusätzlich als
   `wine-mono-10.4.1` verlinken). Debug-Infos mit `strip` entfernen (~1,1 GB statt 1,9 GB).

## Lizenz
Wine/CrossOver-Quellcode: GNU LGPL 2.1. Wer die Engine weitergibt, muss den Quellcode samt dieser
Patches mitliefern oder anbieten. „CrossOver“ und „CodeWeavers“ sind Marken von CodeWeavers;
die Engine heißt deshalb „Aether Engine“.

## Metal-Grafik (DXMT)
DXMT (github.com/3Shain/dxmt, MIT-Lizenz, Copyright (c) 2023 Feifan He) übersetzt DirectX 10/11
nach Metal. Aether lädt auf Knopfdruck das offizielle Paket `dxmt-v0.80-builtin.tar.gz`
(SHA-256 `8f260e36b5739e68f3bad613381441385c4dc7b85b78ba8de653d5a6a264529d`) nach
`~/Library/Application Support/Aether/Engines/dxmt` und legt die Lizenz dazu. Die Engine bleibt
unverändert: Das App-Bundle eines Programms bekommt einen eigenen DLL-Ordner, in dem d3d11, dxgi,
d3d10core und winemetal auf DXMT zeigen, und eine Kopie von winemetal.so neben ntdll.so.
