#!/usr/bin/env bash
# Build latest MeoCursor and install into the Applications folder.
#
# Usage:
#   ./Scripts/install.sh
#   ./Scripts/install.sh --no-open
#   ./Scripts/install.sh --debug          # install Debug build (default: Release)
#   INSTALL_DIR="$HOME/Applications" ./Scripts/install.sh
#
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

INSTALL_DIR="${INSTALL_DIR:-/Applications}"
DEST="$INSTALL_DIR/MeoCursor.app"
CONFIGURATION="${CONFIGURATION:-Release}"
OPEN_AFTER=1

for arg in "$@"; do
  case "$arg" in
    --no-open) OPEN_AFTER=0 ;;
    --debug|-d) CONFIGURATION="Debug" ;;
    --release|-r) CONFIGURATION="Release" ;;
    --help|-h)
      cat <<EOF
Usage: $0 [--no-open] [--debug|--release]

  1) xcodegen generate
  2) xcodebuild ($CONFIGURATION)
  3) copy → $INSTALL_DIR/MeoCursor.app
  4) optionally open

Environment:
  INSTALL_DIR      default /Applications  (e.g. \$HOME/Applications)
  CONFIGURATION    default Release
  SUDO_PASS        used when writing to /Applications (default: from local admin rule)
EOF
      exit 0
      ;;
    *)
      echo "Unknown option: $arg" >&2
      exit 2
      ;;
  esac
done

SUDO_PASS="${SUDO_PASS:-dddd}"

echo "==> [1/4] Generate Xcode project"
"$ROOT/Scripts/generate.sh"

echo "==> [2/4] Build ($CONFIGURATION)"
CONFIGURATION="$CONFIGURATION" "$ROOT/Scripts/build.sh"
SRC="$ROOT/build/Build/Products/$CONFIGURATION/MeoCursor.app"
if [[ ! -d "$SRC" ]]; then
  echo "error: build product missing: $SRC" >&2
  exit 1
fi

echo "==> [3/4] Quit running MeoCursor (if any)"
osascript -e 'tell application "MeoCursor" to quit' >/dev/null 2>&1 || true
# Also kill leftover binaries from build/ or Applications
pkill -x MeoCursor >/dev/null 2>&1 || true
sleep 0.4

echo "==> [4/4] Install → $DEST"
install_copy() {
  local dest_parent
  dest_parent="$(dirname "$DEST")"
  mkdir -p "$dest_parent"
  rm -rf "$DEST"
  ditto "$SRC" "$DEST"
  # Ad-hoc sign so Launch Services / Accessibility TCC can track a stable identity.
  codesign --force --deep --sign - "$DEST" >/dev/null 2>&1 || true
  xattr -cr "$DEST" >/dev/null 2>&1 || true
}

if [[ -w "$(dirname "$DEST")" ]] || [[ -w "$DEST" ]]; then
  install_copy
elif [[ "$INSTALL_DIR" == "/Applications" ]] || [[ "$INSTALL_DIR" == /Applications/* ]]; then
  # Need admin to write into /Applications
  export SRC DEST SUDO_PASS
  # shellcheck disable=SC2016
  echo "$SUDO_PASS" | sudo -S -p '' bash -c '
    set -euo pipefail
    rm -rf "$DEST"
    ditto "$SRC" "$DEST"
    codesign --force --deep --sign - "$DEST" >/dev/null 2>&1 || true
    xattr -cr "$DEST" >/dev/null 2>&1 || true
    chown -R root:wheel "$DEST" 2>/dev/null || true
  '
else
  echo "error: cannot write to $INSTALL_DIR (not writable, and not using sudo path)" >&2
  exit 1
fi

# Refresh Launch Services registration
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister \
  -f "$DEST" >/dev/null 2>&1 || true

echo "==> Done"
echo "    Source : $SRC"
echo "    Installed: $DEST"
echo "    Tip: 每次重新安装后签名会变，系统可能要求重新授权「辅助功能」。"
echo "         若已勾选仍无效：取消勾选 → 再勾选 → 完全退出 MeoCursor 后重开。"
echo "         路径：系统设置 → 隐私与安全性 → 辅助功能（或设备与数据访问）"

if [[ "$OPEN_AFTER" -eq 1 ]]; then
  echo "    Opening…"
  open "$DEST"
fi
