#!/usr/bin/env bash
# Runs a debug build and tries what needs a real Mac: files from a phone, the
# microphone, staying awake, and the volume of one app. It also draws the pages.
# Usage: scripts/test-features.sh <results folder>
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
mkdir -p "$1"
OUT="$(cd "$1" && pwd)"
WORK="$(mktemp -d)"
FAILED=0

cat > "$WORK/say.swift" <<'EOF'
import Foundation
DistributedNotificationCenter.default().postNotificationName(
    Notification.Name("com.pranava.xotch.debug"), object: CommandLine.arguments[1], userInfo: nil, deliverImmediately: true)
EOF
swiftc "$WORK/say.swift" -o "$WORK/say"
say() { "$WORK/say" "$1${2:+:$2}"; }
# A busy Mac in the cloud sometimes needs longer than half a second to answer.
status() { # <line>
  rm -f "$OUT/status.txt"
  say status "$OUT/status.txt"
  sleep 0.5
  for _ in $(seq 45); do [[ -s "$OUT/status.txt" ]] && break; sleep 0.1; done
  grep "^$1:" "$OUT/status.txt" || true
}
wait_for() { # <line> <pattern>
  for _ in $(seq 12); do if status "$1" | grep -q -- "$2"; then return 0; fi; sleep 0.4; done
  echo "      $(status "$1")"
  return 1
}
check() { # <what> <command...>
  local what="$1"
  shift
  if "$@"; then echo "pass  $what"; else echo "FAIL  $what"; FAILED=1; fi
}
answers() { # <expected> <curl arguments...>
  local expected="$1" got
  shift
  got="$(curl -s -m 20 -o "$WORK/answer" -w '%{http_code}' "$@" || true)"
  [[ "$got" == "$expected" ]] || { echo "      got $got"; return 1; }
}

# A Mac in the cloud has nobody to answer macOS's question about sound.
if [[ -n "${CI:-}" ]]; then
  TCC="$HOME/Library/Application Support/com.apple.TCC/TCC.db"
  sqlite3 "$TCC" "INSERT OR REPLACE INTO access (service, client, client_type, auth_value, auth_reason, auth_version, indirect_object_identifier) VALUES ('kTCCServiceAudioCapture', 'com.pranava.xotch', 0, 2, 3, 1, 'UNUSED');" || echo "      couldn't allow sound"
fi

defaults write com.pranava.xotch welcomeSeen -bool true
mkdir -p "$WORK/mac"
# Opened the way a person does, or macOS would ask for the terminal's permissions instead of Xotch's.
open -n --env XOTCH_DOWNLOADS="$WORK/mac" --stdout "$OUT/xotch-features.txt" --stderr "$OUT/xotch-features.txt" "$ROOT/build/Xotch.app"
APP=
SOUND=
trap 'kill $APP $SOUND 2>/dev/null || true; rm -rf "$WORK"' EXIT
sleep 6
APP="$(pgrep -n -x Xotch)"

stuck() { echo "FAIL  Xotch answers"; sample "$APP" 1 -mayDie 2>/dev/null | sed -n '/Call graph/,/^$/p' | cut -c1-240 | head -70; exit 1; }
[[ -n "$(status phone)" ]] || stuck

# ---- From a phone ----
check "nothing listens for a phone at first" wait_for phone "phone: off"
say phone-start
check "the code has an address" wait_for phone "http://"
URL="$(status phone | sed -n 's/^phone: \([^ ]*\) .*/\1/p')"
head -c 20000000 /dev/urandom > "$WORK/photo.bin"
head -c 3000000 /dev/urandom > "$WORK/second.bin"
check "the page opens" answers 200 "$URL"
check "it says where the files go" grep -q "Send to .*</h1>" "$WORK/answer"
check "a wrong key finds nothing" answers 404 "${URL%/*}/00000000000000000000000000000000"
check "a photo arrives" answers 200 -H 'Expect:' --data-binary "@$WORK/photo.bin" "$URL/file?name=IMG%20%C3%A9.heic"
check "it is the same" cmp "$WORK/photo.bin" "$WORK/mac/IMG é.heic"
check "a second with its name doesn't replace it" answers 200 -H 'Expect:' --data-binary "@$WORK/second.bin" "$URL/file?name=IMG%20%C3%A9.heic"
check "it has a name of its own" cmp "$WORK/second.bin" "$WORK/mac/IMG é (2).heic"
check "a name can't leave the folder" answers 200 -H 'Expect:' --data-binary "@$WORK/second.bin" "$URL/file?name=..%2F..%2Fout.bin"
check "it lands inside" test -s "$WORK/mac/.._.._out.bin"
check "two at once both arrive" bash -c "curl -sf -m 20 -H 'Expect:' --data-binary '@$WORK/photo.bin' '$URL/file?name=a.bin' & curl -sf -m 20 -H 'Expect:' --data-binary '@$WORK/second.bin' '$URL/file?name=b.bin' && wait \$! && cmp '$WORK/photo.bin' '$WORK/mac/a.bin' && cmp '$WORK/second.bin' '$WORK/mac/b.bin'"
check "nothing can be read back" answers 404 "$URL/file"
check "all are counted" wait_for phone "received=5"
say phone-stop
check "the page is gone after Done" bash -c "! curl -s -m 3 '$URL'"

# ---- Staying awake ----
say awake-toggle
sleep 1
check "macOS keeps the screen on" bash -c "pmset -g assertions | grep -q 'Stay awake is on in Xotch'"
say awake-toggle
sleep 1
check "and lets it sleep again" bash -c "! pmset -g assertions | grep -q 'Stay awake is on in Xotch'"

# ---- Home ----
say open home
sleep 1.5
screencapture -x "$OUT/home-open.png" || true
say click home.awake
check "a switch on Home works" wait_for awake "true"
say click home.awake
check "and goes back" wait_for awake "false"
say click home.add
sleep 0.5
TODO="Buy milk $RANDOM"
say type "$TODO"$'\n'
check "a to-do typed on Home is added" wait_for todos "newest=$TODO"
sleep 0.5
screencapture -x "$OUT/home-typed.png" || true
say todo-remove "$TODO"
say stopwatch-toggle
sleep 1.5
say click home.timer
check "a stopwatch can be paused on Home" wait_for timer "stopwatch=paused"
say click home.timer
check "and carries on" wait_for timer "stopwatch=running"
say stopwatch-reset
say click home.timer
check "the focus timer starts there" wait_for timer "kind=focus running=true"
say click home.timer
check "and pauses" wait_for timer "kind=focus running=false"
screencapture -x "$OUT/home-timer.png" || true
say close
sleep 1

# ---- Sound ----
status microphone; status outputs; status sensors
if status microphone | grep -q "canMute=true"; then
  say mic-toggle
  check "the microphone is muted" wait_for microphone "muted=true"
  say mic-toggle
  check "and on again" wait_for microphone "muted=false"
else
  echo "skip  the microphone: this Mac has none that can be muted"
fi
if status outputs | grep -q "current=-"; then
  echo "skip  the volume of an app: this Mac has nothing to play sound on"
else
  python3 - "$WORK/tone.wav" <<'EOF'
import math, struct, sys, wave
w = wave.open(sys.argv[1], "wb")
w.setparams((2, 2, 48000, 0, "NONE", ""))
w.writeframes(b"".join(struct.pack("<hh", *[int(16000 * math.sin(i * 2 * math.pi * 440 / 48000))] * 2) for i in range(48000 * 60)))
EOF
  afplay "$WORK/tone.wav" &
  SOUND=$!
  check "an app that plays is seen" wait_for audio "plays"
  NAME="$(status audio | sed 's/^audio: //; s/ plays.*//; s/.*, //')"
  echo "      it is called $NAME"
  say app-volume "$NAME=0.5"
  sleep 6
  status volumes
  if status volumes | grep -q "answer while"; then
    echo "skip  the volume of an app: this Mac's sound system doesn't answer"
  elif status volumes | grep -q "permission=allowed"; then
    check "its sound goes through Xotch" wait_for volumes "in=0.[1-9][0-9]* .*running=true"
    LEVELS="$(status volumes | sed -n 's/.*in=\([0-9.]*\) out=\([0-9.]*\).*/\1 \2/p')"
    check "and comes out quieter" awk "BEGIN { split(\"$LEVELS\", l, \" \"); exit !(l[1] > 0 && l[2] / l[1] > 0.22 && l[2] / l[1] < 0.28) }"
    if status outputs | grep -q "Null Audio Device current=Apple"; then
      say output "Null Audio Device"
      check "the sound moves to other speakers" wait_for outputs "current=Null Audio Device"
      sleep 6
      # For the record: this device is the only one on Intel Macs in the cloud, and there it doesn't answer.
      status volumes
      say output "Apple Virtual Sound Device"
      check "and back" wait_for outputs "current=Apple"
    fi
    say app-volume "$NAME=1"
    sleep 1
    check "at full volume it's left alone" test -z "$(status volumes | grep 'in=')"
  else
    echo "skip  the volume of an app: this Mac didn't allow it"
  fi
  kill $SOUND 2>/dev/null || true
fi

# ---- The rest, and the pictures ----
say features-selftest "$OUT/features.txt"
for _ in $(seq 40); do [[ -s "$OUT/features.txt" ]] && break; sleep 1; done
cat "$OUT/features.txt" || true
check "the self-test passes" test "$(grep -c 'PASS$' "$OUT/features.txt")" = 7
# Intel Macs in the cloud never answer when asked for an icon, and every page has some.
if [[ "$(uname -m)" == x86_64 && -n "${CI:-}" ]]; then
  # Home has none until you add favourites.
  mkdir -p "$OUT/features"
  say home-snapshot "$OUT/features"
  for _ in $(seq 20); do [[ -s "$OUT/features/home-least.png" ]] && break; sleep 1; done
  check "Home is drawn" test -s "$OUT/features/home-least.png"
  check "Xotch is still running" kill -0 $APP
  exit $FAILED
fi
mkdir -p "$OUT/features"
rm -f "$OUT/window.txt"
say features-snapshot "$OUT/features"
say settings-pane controls
say settings "$OUT/window.txt"
for _ in $(seq 60); do [[ -s "$OUT/window.txt" ]] && break; sleep 1; done
[[ -s "$OUT/window.txt" ]] || stuck
sleep 1
screencapture -x -l "$(grep -o '[0-9]*' "$OUT/window.txt" | head -1)" "$OUT/features/settings-controls.png" || true
say settings-close
check "the pages are drawn" test -s "$OUT/features/controls.png"
check "Xotch is still running" kill -0 $APP
if [[ $FAILED != 0 ]]; then tail -30 "$OUT/xotch-features.txt"; fi
exit $FAILED
