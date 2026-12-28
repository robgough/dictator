#!/bin/bash
# Take the website's iPhone pictures that have words in them: keyboard,
# journal and scratchpad. Everything shown is sample text from here or from
# KeyboardShowcase.swift; names come from scripts/demo-names.md.
#
#   ./scripts/ios-site-screenshots.sh [simulator udid]
#
# The recording picture has no names in it and is still taken by hand (see
# docs/plans/site-screenshots.md).
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
SIM="${1:-$(xcrun simctl list devices available | grep -m1 'iPhone 17 Pro (' | grep -oE '[0-9A-F-]{36}')}"
ID=net.robgough.DictatorIOS
SHOTS=.screenshots-work/ios; mkdir -p "$SHOTS"

xcrun simctl bootstatus "$SIM" -b >/dev/null
xcodebuild -project Dictator.xcodeproj -scheme DictatorIOS -configuration Debug \
  -destination "id=$SIM" -derivedDataPath .derivedDataIOS CODE_SIGNING_ALLOWED=NO build \
  | grep -E 'error:|BUILD' || true
xcrun simctl install "$SIM" .derivedDataIOS/Build/Products/Debug-iphonesimulator/DictatorIOS.app
DATA="$(xcrun simctl get_app_container "$SIM" $ID data)"
# The mic is drawn as unavailable without permission and a speech model. This
# Mac's own copy of the model is cloned in, which takes no disk space.
xcrun simctl privacy "$SIM" grant microphone $ID
MODELS="Library/Application Support/Dictator/Models/parakeet"
mkdir -p "$DATA/$MODELS"
[ -d "$DATA/$MODELS/parakeet-ultra" ] || cp -cR "$HOME/$MODELS/parakeet-ultra" "$DATA/$MODELS/"

DOCS="$DATA/Documents/Dictator"
mkdir -p "$DOCS/Journal/$(date +%Y/%m)"
cat > "$DOCS/Journal/$(date +%Y/%m/%Y-%m-%d).md" <<TXT
# $(date '+%A %-d %B %Y')

## 07:42

Cold, bright morning. Ran the long loop round the reservoir for the first time since August and didn't stop once. Legs heavy by the last hill but it felt good to be back.

## 12:15

Lunch with Nichola. She's taking the job in Lisbon, starts in the new year. Really pleased for her. We talked about visiting in the spring, when the jacarandas are out.

## 18:30

Finished the bookshelf. One shelf is a few millimetres off level and I've decided I don't mind.
TXT
cat > "$DOCS/scratchpad.md" <<'TXT'
Kitchen renovation

Quotes
- Worktop: £1,840 fitted, three weeks
- Tiles: still waiting on the second quote
- Electrician can start the Monday after the units go in

Questions for the fitter
- Can the extractor vent through the side wall instead of the roof?
- Does the sink move need a new waste pipe, or can it reuse the old one?

Decisions
- Oak shelves, not wall cabinets, either side of the window
- Keep the old dresser; it goes on the far wall
TXT

for shot in keyboard:09:41 journal:19:06 scratchpad:09:41; do
  name="${shot%%:*}"
  xcrun simctl status_bar "$SIM" override --time "${shot#*:}" \
    --batteryState charged --batteryLevel 100 --cellularBars 4 --wifiBars 3
  # From the Home Screen, or the status bar offers a way back to the last app.
  xcrun simctl terminate "$SIM" $ID 2>/dev/null || true
  xcrun simctl launch "$SIM" com.apple.springboard >/dev/null 2>&1 || true
  sleep 1
  SIMCTL_CHILD_DICTATOR_SCREENSHOT_STATE="$name" SIMCTL_CHILD_DICTATOR_FORCE_ONBOARDING_DONE=1 \
    xcrun simctl launch "$SIM" $ID \
      -DictatorIOS.selectedModelID parakeet-ultra -DictatorHideSyncNote YES -DictatorIOS.scratchpadSyncHintDismissed YES >/dev/null
  sleep 5
  # The unmasked picture has square corners but no camera island; the masked
  # one has the island. Together they match the App Store set.
  xcrun simctl io "$SIM" screenshot --mask=ignored "$SHOTS/$name-square.png" >/dev/null 2>&1
  xcrun simctl io "$SIM" screenshot --mask=alpha "$SHOTS/$name-island.png" >/dev/null 2>&1
  ffmpeg -v error -y -i "$SHOTS/$name-square.png" -i "$SHOTS/$name-island.png" \
    -filter_complex "[1]crop=iw:200:0:0[top];[0][top]overlay=0:0:format=gbrp,scale=552:1200:flags=lanczos,format=rgb24" \
    -frames:v 1 "docs/media/ios-screenshots/$name.png"
done
xcrun simctl terminate "$SIM" $ID
ls -la docs/media/ios-screenshots
