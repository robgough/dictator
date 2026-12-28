#!/usr/bin/env bash
# Films the homepage video (docs/media/dictator-demo.mp4) with the real app:
# a filming copy of Dictator, on a throwaway data folder, hears a spoken script
# through a real microphone and types into a stage window.
#
#   ./scripts/demo-video.sh              # build and film
#   NO_BUILD=1 ./scripts/demo-video.sh   # reuse the last build
#   PLACE=1 ./scripts/demo-video.sh      # copy the last take into docs/media
#   REHEARSE=1 ./scripts/demo-video.sh   # play it through without recording
#
# It takes over the main screen for about a minute and plays speech out loud,
# so leave the Mac alone, unlocked, somewhere quiet. Only the stage and the
# filming copy are visible to the recorder. Needs the installed Dictator's
# models (cloned, not downloaded), Screen Recording for the terminal, and
# Developer ID signing in .env (that's what lets the copy use the microphone
# and Accessibility permission Dictator already has).
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
W="$PWD/.screenshots-work"; S="$W/stage"; APP="$PWD/.derivedData/Build/Products/Release/Dictator.app"
MIC="${MIC:-MacBook Pro Microphone}"; SPEAKER="${SPEAKER:-MacBook Pro Speakers}"; VOICE="${VOICE:-Daniel}"
mkdir -p "$S"

# Puts the last take on the site; films nothing.
if [ -n "${PLACE:-}" ]; then
  cp "$S/dictator-demo.mp4" docs/media/dictator-demo.mp4
  ffmpeg -v error -y -ss "${POSTER_AT:-11.6}" -i "$S/dictator-demo.mp4" -frames:v 1 -q:v 3 docs/media/dictator-demo-poster.jpg
  exit 0
fi
set -a; . ./.env; set +a

[ -n "${NO_BUILD:-}" ] || CONFIG=Release DD="$PWD/.derivedData" BUILD_ONLY=1 ./scripts/mac-screenshots.sh silent-mic
codesign --force --deep --options runtime --sign "$DICTATOR_CODE_SIGN_IDENTITY" "$APP" 2>/dev/null
codesign --force --options runtime --entitlements Sources/Dictator/Dictator.entitlements --sign "$DICTATOR_CODE_SIGN_IDENTITY" "$APP" 2>/dev/null
cp scripts/demo-film/Stage.swift "$S/main.swift"
xcrun swiftc -swift-version 5 -target arm64-apple-macos26.0 "$S/main.swift" -o "$S/Stage"

DICTATE="Um, so, the planning meeting is moving to Thursday, [[slnc 150]] sorry, Friday afternoon. [[slnc 350]] Callum is bringing the budget numbers, [[slnc 200]] Roger will take the notes, [[slnc 200]] and, um, I'll book the meeting room."
say -v "$VOICE" -r 172 -o "$S/dictate.wav" --data-format=LEI16@44100 "${SAY_DICTATE:-$DICTATE}"
say -v "$VOICE" -r 172 -o "$S/assist.wav" --data-format=LEI16@44100 "${SAY_ASSIST:-Turn this into an email to Joanna, with the actions as a bullet list.}"
UID_OUT=$(swift -e 'import AVFoundation; import CoreAudio
var a = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal, mElement: 0); var n: UInt32 = 0
AudioObjectGetPropertyDataSize(1, &a, 0, nil, &n); var ids = [AudioDeviceID](repeating: 0, count: Int(n) / 4); AudioObjectGetPropertyData(1, &a, 0, nil, &n, &ids)
func s(_ d: AudioDeviceID, _ k: AudioObjectPropertySelector) -> String { var a = AudioObjectPropertyAddress(mSelector: k, mScope: kAudioObjectPropertyScopeGlobal, mElement: 0); var v: Unmanaged<CFString>?; var n = UInt32(8); AudioObjectGetPropertyData(d, &a, 0, nil, &n, &v); return v?.takeRetainedValue() as String? ?? "" }
for d in ids where s(d, kAudioObjectPropertyName) == CommandLine.arguments[1] { print(s(d, kAudioDevicePropertyDeviceUID)) }' "$SPEAKER")
[ -n "$UID_OUT" ] || { echo "No speaker called '$SPEAKER'" >&2; exit 1; }

DATA="$W/data-live-demo"; rm -rf "$DATA"; mkdir -p "$DATA/Application Support/Dictator"
cp -cR "$HOME/Library/Application Support/Dictator/Models" "$DATA/Application Support/Dictator/Models"
# The writing model, from Hugging Face's cache if Dictator hasn't got all of it:
# otherwise the filming copy downloads gigabytes on every run.
LLM="${LLM:-mlx-community/Qwen3.5-9B-4bit}"
MODEL="$DATA/Application Support/Dictator/Models/llm/models/$LLM"
CACHED="$(ls -d "$HOME/.cache/huggingface/hub/models--${LLM/\//--}"/snapshots/*/ 2>/dev/null | head -1 || true)"
if [ ! -s "$MODEL/config.json" ] && [ -n "$CACHED" ]; then rm -rf "$MODEL"; mkdir -p "$MODEL"; cp -cRL "$CACHED" "$MODEL/"; fi
trap 'pkill -f "$APP/Contents/MacOS/Dictator" 2>/dev/null || true; rm -rf "$DATA"' EXIT
rm -f "$S/take.mov"
# `open`, so macOS treats the copy as Dictator itself when it checks permissions.
open -n -g "$APP" --stderr "$S/dictator.log" --env DICTATOR_SCREENSHOT=live-demo --env DICTATOR_SCREENSHOT_DATA="$DATA" \
  --env DICTATOR_FILM_MIC="$MIC" --env DICTATOR_HUD_STYLE="${HUD:-pill}" --env DICTATOR_FILM_POLISHED=1 --env DICTATOR_FILM_LLM="$LLM"
for _ in $(seq 50); do PID=$(pgrep -f "$APP/Contents/MacOS/Dictator" || true); [ -n "$PID" ] && break; sleep 0.1; done
STAGE_HUD="${HUD:-pill}" STAGE_OUT="$S/take.mov" STAGE_DICTATOR_PID="$PID" STAGE_AUDIO="$S" STAGE_SPEAKER="$UID_OUT" ${REHEARSE:+env STAGE_REHEARSE=1} "$S/Stage" | tee "$S/stage.log"
[ -z "${REHEARSE:-}" ] || exit 0

# Yes to 30 fps: the page has always used it, and it halves the file.
ffmpeg -v error -y -i "$S/take.mov" -an -vf "fps=30,scale=1440:-2:flags=lanczos,format=yuv420p" -c:v libx264 -preset slow -crf 22 -movflags +faststart "$S/dictator-demo.mp4"
ls -l "$S/dictator-demo.mp4"
echo "Look at it, then run: PLACE=1 ./scripts/demo-video.sh"
