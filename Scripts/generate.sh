#!/usr/bin/env bash
# Generate MeoCursor.xcodeproj from project.yml (XcodeGen).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

if ! command -v xcodegen >/dev/null 2>&1; then
  echo "error: xcodegen not found on PATH" >&2
  echo "  install: curl -sL https://github.com/yonaskolb/XcodeGen/releases/latest/download/xcodegen.zip -o /tmp/xcodegen.zip" >&2
  echo "           unzip -q /tmp/xcodegen.zip -d /tmp && cp /tmp/xcodegen/bin/xcodegen ~/.local/bin/" >&2
  exit 1
fi

echo "[generate] xcodegen $(xcodegen --version 2>/dev/null || true)"
xcodegen generate --spec project.yml
echo "[generate] OK — $ROOT/MeoCursor.xcodeproj"
