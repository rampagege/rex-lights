#!/usr/bin/env bash
# Records the README's pictures from the real app, in demo mode (made-up
# agents, see DemoScript.swift), on a Retina screen over a stand-in wallpaper:
#
#   docs/media/bar-en.webp, bar-zh.webp   light bar + caption + pet, one 16 s loop
#   docs/media/preview-en.webp, …-zh      a light's hover preview, answer buttons and all
#   docs/media/overview-en.webp, …-zh     the overview of every agent's screen
#   docs/media/pets.webp                  the built-in pets side by side
#   docs/media/menubar.png                the menu bar icon (drawn by the app's own code)
#
# Rex Lights is quit while it runs and your settings are put back afterwards;
# everything the demo shows comes from launch arguments, not your settings.
# Needs a Retina screen, Screen Recording permission for the terminal, ffmpeg
# and img2webp (brew install ffmpeg webp). Takes a few minutes. The backdrop
# can't cover a full-screen app, so look at the pictures before committing.
#
#   scripts/readme-media.sh                   everything
#   scripts/readme-media.sh previews icon     only some of: bar previews pets icon
set -euo pipefail
cd "$(dirname "$0")/.."
PARTS="${*:-bar previews pets icon}"
want() { [[ " $PARTS " == *" $1 "* ]]; }
# ffmpeg waits forever on a bad crop; give every capture a deadline.
capture() { perl -e 'alarm shift; exec @ARGV' "$@"; }
ROOT="$PWD"
OUT="$ROOT/docs/media"
WORK="$(mktemp -d)"
BUNDLE_ID="dev.rexlights.RexLights"
APP="$ROOT/build/Rex Lights.app"
BACKDROP="$ROOT/.build/readme-media/Backdrop"
mkdir -p "$OUT" "$(dirname "$BACKDROP")"

scripts/build-app.sh >/dev/null
swiftc -O scripts/readme-media/Backdrop.swift -o "$BACKDROP"
read -r SX SY SW SH MAINH < <("$BACKDROP" screen)

# ffmpeg's number for that screen (for the recordings): the one whose frames
# are its size in pixels.
SCREEN=""
if want bar || want pets; then for i in 0 1 2 3 4 5; do
  capture 20 ffmpeg -v quiet -y -f avfoundation -framerate 30 -i "$i:none" -frames:v 1 "$WORK/screen$i.png" </dev/null || continue
  if [ "$(sips -g pixelWidth -g pixelHeight "$WORK/screen$i.png" | awk '/pixel/ {printf "%s ", $2}')" = "$((SW * 2)) $((SH * 2)) " ]; then
    SCREEN=$i
    break
  fi
done
[ -n "$SCREEN" ] || { echo "can't find the Retina screen in ffmpeg" >&2; exit 1; }
fi

# Asks LaunchServices, so `RexLights mcp` servers don't count.
app_running() { [ "$(osascript -e "application id \"$BUNDLE_ID\" is running")" = true ]; }
quit_app() {
  osascript -e "tell application id \"$BUNDLE_ID\" to quit" >/dev/null 2>&1 || true
  for _ in $(seq 1 50); do app_running || return 0; sleep 0.1; done
  echo "Rex Lights didn't quit" >&2
  exit 1
}

# Put things back however this ends.
defaults export "$BUNDLE_ID" "$WORK/prefs.plist"
WAS_RUNNING=false
if app_running; then WAS_RUNNING=true; fi
BACKDROP_PID=""
restore() {
  [ -n "$BACKDROP_PID" ] && kill "$BACKDROP_PID" 2>/dev/null || true
  quit_app
  defaults import "$BUNDLE_ID" "$WORK/prefs.plist"
  if $WAS_RUNNING; then open -b "$BUNDLE_ID"; fi
  rm -rf "$WORK"
}
trap restore EXIT

backdrop() { # x y w h style (Cocoa coordinates)
  [ -n "$BACKDROP_PID" ] && kill "$BACKDROP_PID" 2>/dev/null || true
  "$BACKDROP" show "$@" &
  BACKDROP_PID=$!
  sleep 1
  kill -0 "$BACKDROP_PID" 2>/dev/null || { echo "the backdrop didn't start" >&2; exit 1; }
}

# Launch arguments override settings for this run only. Typed values need
# plist syntax: a bare YES or 1 arrives as a string.
YES='<true/>' NO='<false/>'
COMMON=(--demo -barScale '<real>1</real>' -ledHeight '<real>6</real>' -ledMaxLength '<real>20</real>'
        -ledMinLength '<real>8</real>' -captionWidth '<real>240</real>' -petScale '<real>1</real>'
        -separatorsVisible "$YES" -showResting "$YES" -overviewButton "$YES" -allowAnswers "$YES"
        -previewScale '<real>1</real>' -checkForUpdates "$NO")

demo() { # extra launch arguments…
  quit_app
  open -n "$APP" --args "${COMMON[@]}" "$@"
  sleep 3
}

record() { # x y w h seconds out.mov (Cocoa rect), without the pointer
  local cx=$((($1 - SX) * 2)) cy=$(((SY + SH - $2 - $4) * 2))
  capture $(($5 + 20)) ffmpeg -v error -y -f avfoundation -capture_cursor 0 -framerate 30 -i "$SCREEN:none" -t "$5" \
    -vf "crop=$(($3 * 2)):$(($4 * 2)):$cx:$cy" -c:v libx264 -preset ultrafast -crf 6 -pix_fmt yuv444p "$6" </dev/null
}

still() { # x y w h out.webp (top-left origin, as CGWindowList gives them); stills leave out the pointer
  local top=$((MAINH - SY - SH))
  # Kept on the screen.
  local x=$(($1 < SX ? SX : $1)) y=$(($2 < top ? top : $2))
  local w=$(($1 + $3 > SX + SW ? SX + SW - x : $1 + $3 - x)) h=$(($2 + $4 > top + SH ? top + SH - y : $2 + $4 - y))
  screencapture -x -R "$x,$y,$w,$h" "$WORK/still.png"
  img2webp -lossy -q 85 "$WORK/still.png" -o "$5" >/dev/null
}

to_webp() { # in.mov out.webp fps quality [seconds to skip]
  local frames="$WORK/frames-$(basename "$2")"
  mkdir -p "$frames"
  ffmpeg -v error -y -ss "${5:-0}" -i "$1" -vf "fps=$3" "$frames/%04d.png"
  img2webp -loop 0 -lossy -q "$4" -m 4 -d $((1000 / $3)) "$frames"/*.png -o "$2" >/dev/null
}

# The light bar, caption and pet over a wallpaper, one loop of the script.
if want bar; then
W=720 H=160
X=$((SX + (SW - W) / 2)) Y=$((SY + (SH - H) / 2))
backdrop "$X" "$Y" "$W" "$H" wallpaper
for lang in en zh; do
  [ "$lang" = en ] && language=english || language=chinese
  demo -language "$language" -barVisible "$YES" -petVisible "$YES" -captionVisible "$YES" -petPack rexy -hoverPreview "$NO" \
    -barOrigin "\"{{$((X + 28)), $((Y + H / 2 - 17))}, {500, 34}}\"" -petOrigin "\"{$((X + W - 140)), $((Y + 14))}\""
  record "$X" "$Y" "$W" "$H" 17 "$WORK/bar-$lang.mov"
  to_webp "$WORK/bar-$lang.mov" "$OUT/bar-$lang.webp" 20 72 1
done
fi

# The preview of the agent that needs you (second 6 of the script), kept open
# without a hover, and the overview of every screen.
if want previews; then
# The overview at second 6 too: the waiting agent first, its answers over its
# tile. The menu bar is left out.
for lang in en zh; do
  [ "$lang" = en ] && language=english || language=chinese
  backdrop "$SX" "$SY" "$SW" "$SH" wallpaper
  demo -language "$language" -barVisible "$YES" -petVisible "$NO" -captionVisible "$NO" -hoverPreview "$YES" \
    --demo-hold 6 --demo-preview b3 -barOrigin "\"{{$((SX + SW / 2 - 150)), $((SY + SH - 110))}, {300, 34}}\""
  read -r WX WY WW WH < <("$BACKDROP" windows "$SX" "$SW")
  still $((WX - 28)) $((WY - 28)) $((WW + 56)) $((WH + 56)) "$OUT/preview-$lang.webp"

  # The overview closes when it loses the keyboard (a click elsewhere), so
  # check it covers the screen before taking the picture, and try again. If
  # it never stays open, the old picture is kept: the screen would show
  # whatever is behind it.
  shown=no
  for attempt in 1 2 3; do
    demo -language "$language" -barVisible "$YES" -petVisible "$NO" -captionVisible "$NO" -hoverPreview "$NO" \
      --demo-hold 6 --demo-overview -barOrigin "\"{{$((SX + 40)), $((SY + 40))}, {300, 34}}\""
    read -r _ _ OW OH < <("$BACKDROP" windows "$SX" "$SW")
    if [ "$OW" -ge "$SW" ] && [ "$OH" -ge "$SH" ]; then shown=yes; break; fi
    echo "the overview didn't stay open (try $attempt)" >&2
  done
  if [ "$shown" != yes ]; then
    echo "gave up on overview-$lang.webp; the old one is kept" >&2
    exit 1
  fi
  still "$SX" $((MAINH - SY - SH + 34)) "$SW" $((SH - 34)) "$OUT/overview-$lang.webp"
done
fi

# Each built-in pet at work, side by side over a plain backdrop.
if want pets; then
PW=150 PH=150
PX=$((SX + (SW - PW) / 2)) PY=$((SY + (SH - PH) / 2))
backdrop "$PX" "$PY" "$PW" "$PH" plain
pets=(rexy orange-cat glimmer inko beep builtin)
for pet in "${pets[@]}"; do
  demo -language english -barVisible "$NO" -petVisible "$YES" -petPack "$pet" -hoverPreview "$NO" --demo-hold 1 \
    -petOrigin "\"{$((PX + 20)), $((PY + 12))}\""
  record "$PX" "$PY" "$PW" "$PH" 4 "$WORK/pet-$pet.mov"
done
inputs=() stack=""
for i in "${!pets[@]}"; do inputs+=(-ss 0.5 -i "$WORK/pet-${pets[$i]}.mov"); stack+="[$i:v]"; done
ffmpeg -v error -y "${inputs[@]}" -filter_complex "${stack}hstack=inputs=${#pets[@]}" -t 3 \
  -c:v libx264 -preset ultrafast -crf 6 -pix_fmt yuv444p "$WORK/pets.mov"
to_webp "$WORK/pets.mov" "$OUT/pets.webp" 15 75
fi

if want icon; then "$APP/Contents/MacOS/RexLights" readme-icon "$OUT/menubar.png"; fi
ls -lh "$OUT"
