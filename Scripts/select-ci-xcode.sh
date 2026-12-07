#!/bin/bash
set -euo pipefail
test "$(uname -m)" = arm64
developer_dir="$(python3 - <<'PYCODE'
import glob, plistlib, re
candidates = []
for app in glob.glob("/Applications/Xcode*.app"):
    if re.search(r"beta|RC", app, re.I):
        continue
    with open(app + "/Contents/Info.plist", "rb") as stream:
        version = plistlib.load(stream)["CFBundleShortVersionString"]
    candidates.append((tuple(map(int, version.split("."))), app + "/Contents/Developer"))
if not candidates or max(candidates)[0] < (27, 2):
    raise SystemExit("Stable Xcode 27.2 or later is required on this runner")
print(max(candidates)[1])
PYCODE
)"
printf 'DEVELOPER_DIR=%s\n' "$developer_dir" >> "$GITHUB_ENV"
DEVELOPER_DIR="$developer_dir" xcodebuild -version

