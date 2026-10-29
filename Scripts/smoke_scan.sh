#!/usr/bin/env bash
# Quick console check of ProcessScanner-equivalent signals (no secrets).
set -euo pipefail

echo "=== extension-host candidates ==="
/bin/ps -axo pid=,command= | grep -i 'extension-host' | grep -i 'Cursor' | while read -r pid rest; do
  # Pull only CURSOR_WORKSPACE_LABEL / ROLE via python KERN_PROCARGS2
  python3 - "$pid" <<'PY'
import sys, ctypes, ctypes.util, struct, os
pid = int(sys.argv[1])
libc = ctypes.CDLL(ctypes.util.find_library('c'), use_errno=True)
CTL_KERN, KERN_PROCARGS2 = 1, 49
mib = (ctypes.c_int * 3)(CTL_KERN, KERN_PROCARGS2, pid)
buf = ctypes.create_string_buffer(256 * 1024)
size = ctypes.c_size_t(len(buf))
if libc.sysctl(mib, 3, buf, ctypes.byref(size), None, 0) != 0:
    sys.exit(0)
data = buf.raw[4:size.value]
parts = [p.decode('utf-8', 'replace') for p in data.split(b'\x00') if p]
label = role = None
for s in parts:
    if s.startswith('CURSOR_WORKSPACE_LABEL='):
        label = s.split('=', 1)[1]
    elif s.startswith('CURSOR_EXTENSION_HOST_ROLE='):
        role = s.split('=', 1)[1]
if label:
    print(f"pid={pid} label={label} role={role}")
PY
done

echo
echo "=== recent transcripts (top 8, no subagents) ==="
find "$HOME/.cursor/projects" -path '*/agent-transcripts/*/*.jsonl' ! -path '*/subagents/*' -type f -print0 \
  2>/dev/null | xargs -0 stat -f '%m %N' 2>/dev/null | sort -rn | head -8 | while read -r mtime path; do
  echo "$(date -r "$mtime" '+%H:%M:%S')  $path"
done
