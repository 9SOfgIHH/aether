#!/bin/bash
# Konfiguriert die Aether Engine (CrossOver 26.3 / Wine 11.0) als x86_64-Build unter Rosetta.
set -e
B="$HOME/Library/Caches/Aether/build"
export PATH="/opt/homebrew/opt/bison/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin"
export MACOSX_DEPLOYMENT_TARGET=11.0
D="$B/deps"
cd "$B/obj"
"$B/src/sources/wine/configure" \
  --prefix="$B/install" \
  --enable-archs=i386,x86_64 \
  --disable-tests \
  --without-x --without-gstreamer --without-krb5 --without-cups --without-sane --without-gphoto --without-pcap --without-netapi --without-capi --without-usb --without-v4l2 --without-pulse --without-alsa --without-oss --without-udev --without-dbus --without-wayland \
  CC="clang -arch x86_64" CXX="clang++ -arch x86_64" OBJC="clang -arch x86_64" \
  CFLAGS="-O2" \
  LDFLAGS="-L$D/lib -Wl,-rpath,@loader_path/../../" \
  FREETYPE_CFLAGS="-I$D/include/freetype2" FREETYPE_LIBS="-L$D/lib -lfreetype" \
  GNUTLS_CFLAGS="-I$D/include" GNUTLS_LIBS="-L$D/lib -lgnutls" \
  SDL2_CFLAGS="-I$D/include/SDL2" SDL2_LIBS="-L$D/lib -lSDL2" \
  x86_64_CC=x86_64-w64-mingw32-gcc i386_CC=i686-w64-mingw32-gcc
