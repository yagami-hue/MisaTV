#!/usr/bin/env bash
set -euo pipefail

ROOT="${1:-$(cd "$(dirname "$0")/.." && pwd)}"
shift || true
OUT="${1:-$ROOT/dist/misatv_$(awk '/^version:/ {print $2; exit}' "$ROOT/pubspec.yaml")_amd64.deb}"

BUNDLE="$ROOT/build/linux/x64/release/bundle"
STAGE="$ROOT/.debpkg/misatv"
PKG_NAME="misatv"
VERSION="$(awk '/^version:/ {print $2; exit}' "$ROOT/pubspec.yaml")"
ARCH="amd64"

fail() {
  echo "ERROR: $*" >&2
  exit 1
}

[[ -x "$BUNDLE/MisaTV" ]] || fail "missing $BUNDLE/MisaTV; run flutter build linux --release first"
command -v dpkg-deb >/dev/null || fail "dpkg-deb not found"

rm -rf "$STAGE"
mkdir -p \
  "$STAGE/DEBIAN" \
  "$STAGE/opt/MisaTV" \
  "$STAGE/usr/bin" \
  "$STAGE/usr/share/applications" \
  "$STAGE/usr/share/doc/$PKG_NAME" \
  "$STAGE/usr/share/icons/hicolor/128x128/apps" \
  "$STAGE/usr/share/icons/hicolor/256x256/apps" \
  "$STAGE/usr/share/icons/hicolor/512x512/apps"

cp -a "$BUNDLE/." "$STAGE/opt/MisaTV/"
if [[ -d "$ROOT/runtime" ]]; then
  cp -a "$ROOT/runtime" "$STAGE/opt/MisaTV/runtime"
  echo "[+] bundled runtime included"
else
  echo "[!] no runtime/ directory; packaged app will use system Node/JRE/aria2 where available"
fi

cat > "$STAGE/usr/bin/misatv" <<'EOF'
#!/bin/sh
LD_LIBRARY_PATH=/opt/MisaTV/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}
export LD_LIBRARY_PATH
exec /opt/MisaTV/MisaTV "$@"
EOF
chmod 755 "$STAGE/usr/bin/misatv"

cat > "$STAGE/usr/share/applications/com.kniephos.kniephos.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Version=1.0
Name=MisaTV
GenericName=Video Player
Comment=Flutter desktop media player
Exec=misatv %U
Icon=MisaTV
Terminal=false
Categories=AudioVideo;Video;Player;TV;
StartupWMClass=com.kniephos.kniephos
EOF

for spec in "128:app_icon_128.png" "256:app_icon_256.png" "512:app_icon_512.png"; do
  size="${spec%%:*}"
  src="$ROOT/macos/Runner/Assets.xcassets/AppIcon.appiconset/${spec#*:}"
  [[ -f "$src" ]] || src="$ROOT/docs/icon/misatv-icon-1024.png"
  cp "$src" "$STAGE/usr/share/icons/hicolor/${size}x${size}/apps/MisaTV.png"
done

cp "$ROOT/LICENSE" "$STAGE/usr/share/doc/$PKG_NAME/LICENSE"
cp "$ROOT/THIRD-PARTY-NOTICES.md" "$STAGE/usr/share/doc/$PKG_NAME/THIRD-PARTY-NOTICES.md"
cat > "$STAGE/usr/share/doc/$PKG_NAME/copyright" <<'EOF'
Format: https://www.debian.org/doc/packaging-manuals/copyright-format/1.0/
Upstream-Name: MisaTV
Source: https://github.com/yagami-hue/MisaTV

Files: *
Copyright: MisaTV contributors
License: See /usr/share/doc/misatv/LICENSE and THIRD-PARTY-NOTICES.md
 for full license and third-party notices.
EOF

INSTALLED_SIZE="$(du -sk "$STAGE" | awk '{print $1}')"
cat > "$STAGE/DEBIAN/control" <<EOF
Package: $PKG_NAME
Version: $VERSION
Section: video
Priority: optional
Architecture: $ARCH
Installed-Size: $INSTALLED_SIZE
Depends: libc6, libstdc++6, libgtk-3-0, libglib2.0-0, libpango-1.0-0, libcairo2, libcairo-gobject2, libgdk-pixbuf-2.0-0, libatk1.0-0, libatk-bridge2.0-0, libatspi2.0-0, libharfbuzz0b, libepoxy0, libwayland-client0, libwayland-egl1, libfontconfig1, libx11-6, libxi6, libasound2, libpulse0, default-jre-headless, xdg-utils
Recommends: aria2
Maintainer: MisaTV Maintainers <misatv@example.invalid>
Homepage: https://github.com/yagami-hue/MisaTV
Description: Flutter desktop media player for TVBox-style sources
 MisaTV is a Flutter rewrite of Win-box with immersive TV UI, live and
 VOD parsing, danmaku, subtitles, media library and spider runtimes.
 .
 This package installs the GTK-based Flutter Linux desktop application.
EOF

cat > "$STAGE/DEBIAN/postinst" <<'EOF'
#!/bin/sh
set -e
if command -v update-desktop-database >/dev/null 2>&1; then
  update-desktop-database /usr/share/applications >/dev/null 2>&1 || true
fi
if command -v gtk-update-icon-cache >/dev/null 2>&1; then
  gtk-update-icon-cache -q -f -t /usr/share/icons/hicolor >/dev/null 2>&1 || true
fi
EOF
chmod 755 "$STAGE/DEBIAN/postinst"

mkdir -p "$(dirname "$OUT")"
dpkg-deb --build --root-owner-group "$STAGE" "$OUT"
echo "[+] deb package: $OUT"
