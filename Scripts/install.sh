#!/usr/bin/env bash
# Build latest MeoCursor and install into the Applications folder.
#
# Signs with a stable local identity ("MeoCursor Local") so TCC permissions
# (辅助功能 / 屏幕录制 / 设备与数据访问) survive rebuilds. Ad-hoc (`-`) is
# only a last resort — it changes the CDHash every install and forces re-auth.
#
# Usage:
#   ./Scripts/install.sh
#   ./Scripts/install.sh --no-open
#   ./Scripts/install.sh --debug          # install Debug build (default: Release)
#   INSTALL_DIR="$HOME/Applications" ./Scripts/install.sh
#   CODESIGN_IDENTITY="MeoCursor Local" ./Scripts/install.sh
#
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

INSTALL_DIR="${INSTALL_DIR:-/Applications}"
DEST="$INSTALL_DIR/MeoCursor.app"
CONFIGURATION="${CONFIGURATION:-Release}"
OPEN_AFTER=1
SUDO_PASS="${SUDO_PASS:-dddd}"
export SUDO_PASS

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
  3) stable codesign (MeoCursor Local)
  4) copy → $INSTALL_DIR/MeoCursor.app
  5) open installed app (default; pass --no-open to skip)

Environment:
  INSTALL_DIR           default /Applications  (e.g. \$HOME/Applications)
  CONFIGURATION         default Release
  SUDO_PASS             sudo / keychain unlock (default: from local admin rule)
  CODESIGN_IDENTITY     stable local codesign name (default: MeoCursor Local)
EOF
      exit 0
      ;;
    *)
      echo "Unknown option: $arg" >&2
      exit 2
      ;;
  esac
done

sign_app() {
  local app="$1"
  xattr -cr "$app" 2>/dev/null || true
  if ! command -v codesign >/dev/null 2>&1; then
    return 0
  fi
  if [[ -n "${SIGN_IDENTITY:-}" && "$SIGN_IDENTITY" != "-" ]]; then
    if codesign --force --deep --sign "$SIGN_IDENTITY" "$app" 2>/dev/null; then
      return 0
    fi
    echo "    codesign with \"$SIGN_IDENTITY\" failed — falling back to ad-hoc" >&2
  fi
  codesign --force --deep --sign - "$app" 2>/dev/null || true
}

echo "==> [1/5] Generate Xcode project"
"$ROOT/Scripts/generate.sh"

echo "==> [2/5] Build ($CONFIGURATION)"
CONFIGURATION="$CONFIGURATION" "$ROOT/Scripts/build.sh"
SRC="$ROOT/build/Build/Products/$CONFIGURATION/MeoCursor.app"
if [[ ! -d "$SRC" ]]; then
  echo "error: build product missing: $SRC" >&2
  exit 1
fi

echo "==> [3/5] Stable local code sign (keeps TCC across rebuilds)"
SIGN_IDENTITY="-"
if SIGN_IDENTITY="$("$ROOT/Scripts/ensure_codesign_identity.sh")"; then
  :
else
  echo "    (no stable identity — ad-hoc; 设备与数据访问 may reset each install)" >&2
  SIGN_IDENTITY="-"
fi
sign_app "$SRC"
echo "    signed as: $(codesign -dv "$SRC" 2>&1 | awk -F= '/^Authority=/{print $2; exit} /^Signature=/{print $2; exit}')"

echo "==> [4/5] Quit running MeoCursor (if any)"
osascript -e 'tell application "MeoCursor" to quit' >/dev/null 2>&1 || true
pkill -x MeoCursor >/dev/null 2>&1 || true
sleep 0.4

echo "==> [5/5] Install → $DEST"
install_copy() {
  local dest_parent stage
  dest_parent="$(dirname "$DEST")"
  mkdir -p "$dest_parent"
  stage="${DEST}.installing"
  rm -rf "$stage"
  ditto "$SRC" "$stage"
  rm -rf "$DEST"
  mv "$stage" "$DEST"
  # Re-sign at destination as the installing user (do NOT use ad-hoc `-` here).
  sign_app "$DEST"
}

if [[ -w "$(dirname "$DEST")" ]] || [[ -w "$DEST" ]]; then
  install_copy
elif [[ "$INSTALL_DIR" == "/Applications" ]] || [[ "$INSTALL_DIR" == /Applications/* ]]; then
  export SRC DEST
  # shellcheck disable=SC2016
  echo "$SUDO_PASS" | sudo -S -p '' bash -c '
    set -euo pipefail
    rm -rf "${DEST}.installing" "$DEST"
    ditto "$SRC" "$DEST"
    # Own as installing user so later codesign / updates need less sudo.
    chown -R "'"$(id -u):$(id -g)"'" "$DEST" 2>/dev/null || true
  '
  # Sign as the real user (login keychain identity is not visible under sudo).
  sign_app "$DEST"
else
  echo "error: cannot write to $INSTALL_DIR (not writable, and not using sudo path)" >&2
  exit 1
fi

# Refresh Launch Services registration
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister \
  -f "$DEST" >/dev/null 2>&1 || true

REQ_HINT="$(codesign -display -r- "$DEST" 2>&1 | awk -F ' => ' '/designated/{print $2; exit}')"
echo "==> Done"
echo "    Source : $SRC"
echo "    Installed: $DEST"
echo "    Identity: ${SIGN_IDENTITY}"
if [[ -n "$REQ_HINT" ]]; then
  echo "    Requirement: $REQ_HINT"
fi
if [[ "$SIGN_IDENTITY" != "-" ]]; then
  echo "    Tip: 固定签名已启用。首次仍需在「隐私与安全性」勾选 MeoCursor；"
  echo "         之后同一证书升级安装一般不必重授权。"
else
  echo "    Tip: 当前为临时签名，每次安装可能要求重新授权「设备与数据访问」。"
  echo "         请检查 Scripts/ensure_codesign_identity.sh 是否创建成功。"
fi

if [[ "$OPEN_AFTER" -eq 1 ]]; then
  # Brief settle after quit/replace so Launch Services picks up the new binary.
  sleep 0.5
  echo "    Opening $DEST …"
  open "$DEST" || open -a "$DEST" || {
    echo "    warning: open failed — launch manually: open \"$DEST\"" >&2
  }
else
  echo "    (skipped open; re-run without --no-open to launch)"
fi
