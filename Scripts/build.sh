#!/usr/bin/env bash
# Build MeoCursor.app via xcodebuild into ./build
#
# Usage:
#   ./Scripts/build.sh
#   ./Scripts/build.sh --open
#   CONFIGURATION=Release ./Scripts/build.sh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

CONFIGURATION="${CONFIGURATION:-Debug}"
DERIVED="$ROOT/build"
OPEN_AFTER=0

for arg in "$@"; do
  case "$arg" in
    --open|-o) OPEN_AFTER=1 ;;
    --help|-h)
      cat <<EOF
Usage: $0 [--open]

  Builds $DERIVED/Build/Products/$CONFIGURATION/MeoCursor.app

Environment:
  CONFIGURATION   Debug (default) or Release
EOF
      exit 0
      ;;
  esac
done

if [[ ! -d "$ROOT/MeoCursor.xcodeproj" ]]; then
  echo "[build] project missing — running generate.sh"
  "$ROOT/Scripts/generate.sh"
fi

# Build may use ad-hoc; Scripts/install.sh re-signs with the stable local identity.
echo "[build] xcodebuild ($CONFIGURATION) ..."
xcodebuild \
  -project MeoCursor.xcodeproj \
  -scheme MeoCursor \
  -configuration "$CONFIGURATION" \
  -derivedDataPath "$DERIVED" \
  CODE_SIGN_IDENTITY="-" \
  CODE_SIGNING_ALLOWED=YES \
  CODE_SIGNING_REQUIRED=NO \
  build

APP="$DERIVED/Build/Products/$CONFIGURATION/MeoCursor.app"
echo "[build] OK — $APP"

if [[ "$OPEN_AFTER" -eq 1 ]]; then
  open "$APP"
fi
