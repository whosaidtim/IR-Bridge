#!/usr/bin/env bash
# Installiert Desktop-Entry + Delfin-Symbol für IR Bridge (Linux/GNOME Wayland).
# Wichtig: ~/.local/share/icons/hicolor braucht eine index.theme, sonst
# ignoriert die Shell das lokale Icon-Verzeichnis (generisches Zahnrad).
set -euo pipefail

APP_ID="de.whosaidtim.irbridge"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ICON_SRC="$ROOT/flutter_app/ir_learn_bridge/assets/icon.png"
BIN="$ROOT/flutter_app/ir_learn_bridge/build/linux/x64/release/bundle/ir_learn_bridge"

for size in 16 24 32 48 64 128 256 512 1024; do
  dir="$HOME/.local/share/icons/hicolor/${size}x${size}/apps"
  mkdir -p "$dir"
  cp "$ICON_SRC" "$dir/$APP_ID.png"
done
mkdir -p "$HOME/.local/share/icons/hicolor/scalable/apps"
cp "$ICON_SRC" "$HOME/.local/share/icons/hicolor/scalable/apps/$APP_ID.png"

if [ ! -f "$HOME/.local/share/icons/hicolor/index.theme" ] && [ -f /usr/share/icons/hicolor/index.theme ]; then
  cp /usr/share/icons/hicolor/index.theme "$HOME/.local/share/icons/hicolor/index.theme"
fi

mkdir -p "$HOME/.local/share/applications"
cat > "$HOME/.local/share/applications/$APP_ID.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=IR Bridge
Comment=Flipper Zero IR lernen per USB (Material You)
Exec="$BIN"
Icon=$APP_ID
Terminal=false
Categories=Utility;
StartupWMClass=$APP_ID
EOF
chmod +x "$HOME/.local/share/applications/$APP_ID.desktop"

gtk-update-icon-cache -f "$HOME/.local/share/icons/hicolor" 2>/dev/null || true
update-desktop-database "$HOME/.local/share/applications" 2>/dev/null || true
echo "Installiert: $APP_ID.desktop + Symbol (Delfin). Startmenü ggf. neu öffnen."
