#!/usr/bin/env bash
set -e
cd "$(dirname "$0")"
python3 -m pip install --upgrade pyinstaller qrcode
python3 -m PyInstaller \
  --noconfirm \
  --windowed \
  --onefile \
  --name ClaudeBridge \
  claude_bridge_app.py

echo "Built macOS app at: dist/ClaudeBridge.app"
