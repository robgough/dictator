#!/usr/bin/env bash
# Draw a staged desktop to a 2x PNG, off screen:  render.sh <scene> <out.png>
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"; REPO="$HERE/../.."
CHROME="${CHROME:-/Applications/Google Chrome.app/Contents/MacOS/Google Chrome}"
python3 - "$HERE/scenes.html" "$REPO" "$1" <<'PY'
import re, sys, glob
page, repo, scene = open(sys.argv[1]).read(), sys.argv[2], sys.argv[3]
m = re.search(r'<div class="scene" id="%s"[^>]*>(.*?)(?=<div class="scene"|<script>)' % re.escape(scene), page, re.S)
if not m: sys.exit(f"No scene called {scene}")
squash = lambda s: re.sub(r'\s+', ' ', re.sub(r'\\\n', ' ', s))
fixtures = squash(" ".join(open(f).read() for f in glob.glob(repo + "/Sources/*/Demo/*Fixtures.swift") + glob.glob(repo + "/Sources/*/Screenshots/*Runner.swift")))
for text in re.findall(r'data-fixture[^>]*>(.*?)</', m[1], re.S):
    if squash(text).strip() not in fixtures: sys.exit(f"Not in the demo fixtures any more: {text}")
PY
PROFILE="$(mktemp -d)"; trap 'rm -rf "$PROFILE"' EXIT
# A scene's own size if it has one, else the stylesheet's.
SIZE="$(python3 - "$HERE/scenes.html" "$1" <<'PY'
import re, sys
page = open(sys.argv[1]).read()
own = re.search(r'id="%s" style="width:(\d+)px;height:(\d+)px' % re.escape(sys.argv[2]), page)
print(",".join((own or re.search(r'\.scene \{.*?width: (\d+)px; height: (\d+)px', page)).groups()))
PY
)"
rm -f "$2"
"$CHROME" --headless=new --user-data-dir="$PROFILE" --force-device-scale-factor=2 --window-size="$SIZE" \
  --hide-scrollbars --screenshot="$2" "file://$HERE/scenes.html?$1" >/dev/null 2>&1
[ -s "$2" ] || { echo "Couldn't draw $1" >&2; exit 1; }
