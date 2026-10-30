#!/usr/bin/env bash
# Smoke: launch MeoCursor, verify a portal window exists, toggle toolbar via menu applescript if possible.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="${INSTALL_DIR:-/Applications}/MeoCursor.app"

pkill -x MeoCursor 2>/dev/null || true
sleep 0.4

defaults write com.meetrice.meocursor meocursor.displayMode portal
defaults write com.meetrice.meocursor meocursor.activityPanelVisible -bool true
defaults delete com.meetrice.meocursor meocursor.toolbarFrame 2>/dev/null || true

open "$APP"
sleep 2

if ! pgrep -x MeoCursor >/dev/null; then
  echo "FAIL: MeoCursor not running"
  exit 1
fi

# List on-screen windows owned by MeoCursor via Swift / CoreGraphics
swift - <<'SWIFT'
import CoreGraphics
import Foundation

let opts: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
guard let info = CGWindowListCopyWindowInfo(opts, kCGNullWindowID) as? [[String: Any]] else {
    fputs("FAIL: no window info\n", stderr)
    exit(1)
}
let mine = info.filter { ($0[kCGWindowOwnerName as String] as? String) == "MeoCursor" }
print("MeoCursor on-screen windows: \(mine.count)")
for w in mine {
    let name = w[kCGWindowName as String] as? String ?? "(no title)"
    let bounds = w[kCGWindowBounds as String] as? [String: Any] ?? [:]
    let layer = w[kCGWindowLayer as String] as? Int ?? -1
    print(" - \(name) layer=\(layer) bounds=\(bounds)")
}
if mine.isEmpty {
    fputs("FAIL: no on-screen MeoCursor window (portal should be visible)\n", stderr)
    exit(2)
}
let tall = mine.contains { w in
    let b = w[kCGWindowBounds as String] as? [String: Any] ?? [:]
    let h = (b["Height"] as? NSNumber)?.doubleValue ?? 0
    return h >= 200
}
if !tall {
    fputs("FAIL: no portal-sized window (height>=200)\n", stderr)
    exit(3)
}
print("OK: portal-sized window present")
SWIFT

echo "smoke_toolbar: portal launch OK"
