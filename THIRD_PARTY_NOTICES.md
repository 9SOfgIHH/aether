# Lizenzen von Drittkomponenten / Third-party notices

Der Quellcode der Aether-App steht unter der MIT-Lizenz (siehe `LICENSE`).
Aether selbst enthält keinen Wine-Code. Die folgenden Komponenten werden getrennt
heruntergeladen und behalten ihre eigenen Lizenzen.

## Aether Engine (Wine)
- **Was:** Wine 11.0 aus dem offenen Quellcode von CodeWeavers CrossOver 26.3.0, mit den Aether-Patches aus `Engine/patches/`.
- **Lizenz:** GNU Lesser General Public License 2.1 oder neuer (LGPL-2.1-or-later), https://www.gnu.org/licenses/old-licenses/lgpl-2.1.html
- **Projekt:** https://www.winehq.org
- **Quellcode:** Der vollständige Quellcode, aus dem die Engine gebaut ist, liegt als Datei
  `crossover-sources-26.3.0.tar.gz` im GitHub-Release
  [engine-26.3.0](https://github.com/9SOfgIHH/aether/releases/tag/engine-26.3.0)
  (Original: https://media.codeweavers.com/pub/crossover/source/crossover-sources-26.3.0.tar.gz,
  SHA-256 `ac99c8ca4b3848f3e81784135f023df266b61c2345726ea55a50b3e030dd6872`).
  Patches und Bauanleitung: `Engine/` in diesem Repository.
- „CrossOver“ und „CodeWeavers“ sind Marken von CodeWeavers, Inc. Aether ist kein Produkt von
  CodeWeavers und wird von CodeWeavers weder unterstützt noch empfohlen.
  „Wine“ ist eine Marke der Wine-Projekt-Autoren.

Die Engine enthält außerdem die Wine-Begleitpakete **Wine Gecko** (MPL 2.0) und **Wine Mono**
(MIT, Teile unter weiteren freien Lizenzen), siehe https://gitlab.winehq.org/wine/wine/-/wikis/Gecko
und https://gitlab.winehq.org/wine-mono/wine-mono.

## Laufzeitbibliotheken in der Engine
Aus den Open-Source-Builds von Gcenx (https://github.com/Gcenx/macOS_Wine_builds):
| Bibliothek | Lizenz | Quelle |
|---|---|---|
| FreeType | FreeType License (FTL) / GPLv2 | https://freetype.org |
| GnuTLS (mit Nettle, GMP, libtasn1, libunistring) | LGPL 2.1+ / LGPL 3+ (bzw. GPL 2+) | https://gnutls.org |
| MoltenVK | Apache 2.0 | https://github.com/KhronosGroup/MoltenVK |
| Vulkan-Loader | Apache 2.0 | https://github.com/KhronosGroup/Vulkan-Loader |
| SDL2 | zlib | https://libsdl.org |
| libpng, zlib | libpng License, zlib | https://libpng.org, https://zlib.net |
| bzip2, LZ4, Zstandard, XZ (liblzma), Brotli | bzip2 License, BSD-2, BSD-3, 0BSD, MIT | jeweilige Projekte |
| ICU | Unicode License v3 | https://icu.unicode.org |
| libiconv, gettext (libintl), libidn2 | LGPL 2.1+ / LGPL 3+ | https://www.gnu.org/software/ |
| libxml2, libxslt, libffi, libinotify-kqueue | MIT | jeweilige Projekte |
| p11-kit, libpcap | BSD-3 | https://p11-glue.github.io, https://www.tcpdump.org |
| MacPorts legacy-support | MIT / APSL 2.0 | https://github.com/macports/macports-legacy-support |

Die Quellen dieser Bibliotheken sind über die Links und über Gcenx/macOS_Wine_builds erhältlich.

## DXMT (Metal-Grafik)
- **Lizenz:** MIT, Copyright (c) 2023 Feifan He
- **Quelle:** https://github.com/3Shain/dxmt
- Aether lädt das offizielle Paket nur auf Knopfdruck herunter und legt die Lizenz daneben.

## Sparkle (automatische Updates)
- **Lizenz:** MIT, Copyright (c) 2006–2013 Andy Matuschak und das Sparkle-Projekt
- **Quelle:** https://github.com/sparkle-project/Sparkle
- Liegt als Sparkle.framework im App-Bundle.

## Apple Game Porting Toolkit / D3DMetal
Wird von Aether **nicht** mitgeliefert und nicht weiterverteilt. Es unterliegt Apples eigener
Lizenz und kann nur von Apple bezogen werden. Für DirectX 12 lädt der Nutzer das GPTK selbst bei
Apple herunter; Aether kopiert D3DMetal daraus nur auf den Mac dieses Nutzers.

## Steam, Epic Games
Aether lädt auf Wunsch die offiziellen Windows-Installer direkt von Valve bzw. Epic Games.
Es gelten deren Nutzungsbedingungen. Aether steht in keiner Verbindung zu Valve oder Epic Games.
