#!/usr/bin/env bash
# Updates a git checkout of CrabForge: pull, rebuild, start. (update.cmd on Windows.)
set -euo pipefail
cd "$(dirname "$0")"

echo "CrabForge Updater"
echo "-----------------"

echo "[1/3] Closing running CrabForge instances..."
pkill -x crabforge_gui 2>/dev/null || true
sleep 1

echo "[2/3] Pulling latest changes from Git..."
git pull --ff-only || { echo; echo "[!] Git pull failed."; exit 1; }

echo "[3/3] Building with goose..."
goose build crabforge_gui.goose -o crabforge_gui && goose build crabforge.goose -o crabforge \
    || { echo; echo "[!] Build failed."; exit 1; }

echo "Done. Starting CrabForge..."
setsid ./crabforge_gui >/dev/null 2>&1 &
