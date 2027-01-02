#!/usr/bin/env bash
# Runs a debug build, its self-test, and a real exchange of files with WinNotch's
# side of the protocol (tests/WinNotch.Peer in the WinNotch repository).
# It uses its own copy of the settings folder, so run it on a Mac without a paired PC.
# Usage: scripts/test-drop.sh <WinNotch.Peer> <results folder>
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PEER="$1"
mkdir -p "$2"
OUT="$(cd "$2" && pwd)"
WORK="$(mktemp -d)"
FAILED=0

# What scripts/debug.sh sends, compiled once because this asks for the status often.
cat > "$WORK/say.swift" <<'EOF'
import Foundation
DistributedNotificationCenter.default().postNotificationName(
    Notification.Name("com.pranava.xotch.debug"), object: CommandLine.arguments[1], userInfo: nil, deliverImmediately: true)
EOF
swiftc "$WORK/say.swift" -o "$WORK/say"
say() { "$WORK/say" "$1${2:+:$2}"; }
# A busy Mac in the cloud sometimes needs longer than half a second to answer.
answer() { # <line>
  rm -f "$OUT/status.txt"
  say status "$OUT/status.txt"
  sleep 0.5
  for _ in $(seq 45); do [[ -s "$OUT/status.txt" ]] && break; sleep 0.1; done
  grep "^$1:" "$OUT/status.txt" || true
}
status() { answer drop; }
wait_for() { # <seconds> <pattern in the drop status>
  for _ in $(seq "$1"); do
    if status | grep -q -- "$2"; then return 0; fi
    sleep 0.5
  done
  return 1
}
check() { # <what> <command...>
  local what="$1"
  shift
  if "$@"; then echo "pass  $what"; else echo "FAIL  $what  ($(status))"; FAILED=1; fi
}

if [[ -e "$HOME/Library/Application Support/Xotch/drop.json" ]]; then
  echo "This Mac already has a paired PC; the test would replace it." >&2
  exit 1
fi

mkdir -p "$WORK/mac" "$WORK/pc" "$WORK/Fotos é/sub"
head -c 50000000 /dev/urandom > "$WORK/From the PC.bin"
head -c 30000000 /dev/urandom > "$WORK/Fotos é/sub/big.bin"
echo hi > "$WORK/Fotos é/note.txt"

XOTCH_READS_CLIPBOARD=1 XOTCH_DOWNLOADS="$WORK/mac" "$ROOT/build/Xotch.app/Contents/MacOS/Xotch" > "$OUT/xotch.txt" 2>&1 &
APP=$!
trap 'kill $APP 2>/dev/null || true; rm -rf "$WORK"' EXIT
sleep 6
check "nothing listens before pairing" wait_for 5 "port=- "

say drop-pair
check "it listens for a PC" wait_for 20 "port=48620 pairing=open"
"$PEER" pc 127.0.0.1 48620 "$WORK/pc" "$WORK/From the PC.bin" > "$OUT/peer.txt" 2>&1 &
PC=$!
# The made-up PC usually answers in 2 seconds, but its first start on a busy Mac in the cloud once took over 14.
check "it shows a code" wait_for 40 "pairing=compare"
CODE="$(sed -n 's/^code \([0-9]*\) .*/\1/p' "$OUT/peer.txt")"
say settings-pane shelf
say settings "$OUT/window.txt"
sleep 4
screencapture -x -l "$(grep -o '[0-9]*' "$OUT/window.txt" | head -1)" "$OUT/settings-code.png" || true
check "both show the same code" wait_for 2 "code: \"${CODE:0:3} ${CODE:3:3}\""
say drop-confirm
check "they connect" wait_for 10 "pc=Test PC connected=true"
check "the file is announced" wait_for 20 "From the PC.bin is in Downloads"
check "the file from the PC is the same" cmp "$WORK/From the PC.bin" "$WORK/mac/From the PC.bin"
say drop-send "$WORK/Fotos é"
check "the PC got the folder" wait_for 20 "Sent Fotos é to Test PC"
check "the folder is the same" diff -r "$WORK/Fotos é" "$WORK/pc/Fotos é"
wait $PC || true
check "it notices when the PC goes away" wait_for 10 "connected=false"
cat "$OUT/peer.txt"

# ---- This Mac's mouse and keyboard on the PC ----
# Plays input the way hardware does: "move <dx> <times>", "scroll <dx> <dy> <times>", "click", "key <code>", "where".
cat > "$WORK/hand.swift" <<'EOF'
import AppKit
let a = CommandLine.arguments
func post(_ event: CGEvent?) { event?.post(tap: .cghidEventTap); usleep(20_000) }
let here = CGEvent(source: nil)!.location
switch a[1] {
case "move":
    let dx = Int64(a[2])!, screen = CGDisplayBounds(CGMainDisplayID())
    var x = here.x
    for _ in 0..<Int(a[3])! {
        x = min(max(x + CGFloat(dx), 0), screen.maxX - 0.01)
        let e = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: CGPoint(x: x, y: here.y), mouseButton: .left)
        e?.setIntegerValueField(.mouseEventDeltaX, value: dx)
        post(e)
    }
case "scroll":
    for _ in 0..<Int(a[4])! {
        let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: Int32(a[3])!, wheel2: Int32(a[2])!, wheel3: 0)
        e?.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        post(e)
    }
case "click":
    post(CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: here, mouseButton: .left))
    post(CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: here, mouseButton: .left))
case "key":
    post(CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(a[2])!, keyDown: true))
    post(CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(a[2])!, keyDown: false))
default: print("\(Int(here.x)),\(Int(here.y)) of \(CGDisplayBounds(CGMainDisplayID()))")
}
EOF
swiftc "$WORK/hand.swift" -o "$WORK/hand"
control() { answer control; }
control_is() { for _ in $(seq "$1"); do if control | grep -q -- "$2"; then return 0; fi; sleep 0.5; done; echo "      $(control)"; return 1; }
heard() { for _ in $(seq 10); do if grep -q -- "$1" "$OUT/peer-control.txt"; then return 0; fi; sleep 0.3; done; return 1; }

say drop-pair
wait_for 10 "pairing=open" || true
NOTCH_CONTROL=1 "$PEER" pc 127.0.0.1 48620 "$WORK/pc" > "$OUT/peer-control.txt" 2>&1 &
PC=$!
wait_for 40 "pairing=compare" || true
say drop-confirm
check "the PC says it may be controlled" control_is 10 "allowed=true"

# ---- The shared clipboard ----
pasted() { for _ in $(seq 10); do if [[ "$(pbpaste)" == "$1" ]]; then return 0; fi; sleep 0.3; done; echo "      clipboard: $(pbpaste | head -c 80)"; return 1; }
check "the PC shares its clipboard, the Mac doesn't yet" wait_for 6 "clipboard=false/true"
printf 'Before sharing' | pbcopy
sleep 2
say clipboard-share on
check "the PC hears that the Mac shares too" heard "clipboard on"
check "what was copied on the PC is on the Mac's clipboard" pasted "Copied on the PC"
printf 'Copied on the Mac: é 你好' | pbcopy
check "what is copied on the Mac arrives on the PC" heard "clip Copied on the Mac: é 你好"
check "nothing copied before, and nothing sent back" test "$(grep -c '^clip ' "$OUT/peer-control.txt")" = 1
# The way password managers mark what they copy.
osascript -l JavaScript -e 'ObjC.import("AppKit"); const p = $.NSPasteboard.generalPasteboard; p.clearContents; p.setStringForType("a secret", "public.utf8-plain-text"); p.setStringForType("", "org.nspasteboard.ConcealedType")' > /dev/null
sleep 3
check "a password stays on the Mac" test -z "$(grep secret "$OUT/peer-control.txt")"
say clipboard-share off
check "and it stops" heard "clipboard off"

"$WORK/hand" move 200 12
check "the edge does nothing until it's turned on" control_is 2 "watching=false active=false visit=0"
say control-on
sleep 1
if control | grep -q "trusted=true"; then
  "$WORK/hand" move -100 3
  "$WORK/hand" move 100 6
  check "pushing past the edge goes to the PC" control_is 6 "active=true visit=1"
  check "it comes in at the PC's left edge" heard "input Enter .*right=False"
  BEFORE="$("$WORK/hand" where)"
  "$WORK/hand" move 25 4
  "$WORK/hand" key 4
  "$WORK/hand" scroll 1 -5 10
  check "moves arrive" heard "input Move x=[1-9]"
  check "keys arrive as Windows keys" heard "input Key .*code=23 down=True"
  check "scrolling arrives, without the fingers' sway" heard "input Scroll x=0 y=-[1-9]"
  check "and never goes sideways" test -z "$(grep "input Scroll x=-*[1-9]" "$OUT/peer-control.txt")"
  check "the Mac's own pointer stays put" test "$BEFORE" = "$("$WORK/hand" where)"
  sleep 4
  check "it lasts while nothing happens" control_is 2 "active=true"
  "$WORK/hand" click
  check "a click arrives" heard "input Button .*down=True"
  check "the PC gives the pointer back" control_is 6 "active=false"
  "$WORK/hand" move 100 6
  check "it can go again" control_is 6 "active=true visit=2"
  say control-end
  check "leaving tells the PC" heard "input Leave"
  sleep 1
  "$WORK/hand" move 100 6
  check "and again" control_is 6 "active=true visit=3"
  kill -STOP $PC
  check "a silent PC gives the Mac back" control_is 12 "active=false"
  kill -CONT $PC
  echo "      pointer: $("$WORK/hand" where)"
else
  echo "skip  controlling the PC: this Mac doesn't allow Accessibility ($(control))"
fi
sort "$OUT/peer-control.txt" | uniq -c | sort -rn | head -30
say control-off
kill $PC 2>/dev/null || true
wait_for 10 "connected=false" || true

say drop-forget
check "it stops listening once the PC is removed" wait_for 5 "port=- "

say drop-selftest "$OUT/selftest.txt"
mkdir -p "$OUT/snapshots"
say drop-snapshot "$OUT/snapshots"
for _ in $(seq 30); do [[ -s "$OUT/snapshots/4-open-shelf-sending.png" ]] && break; sleep 1; done
cat "$OUT/selftest.txt" || true
check "the self-test's file and update checks pass" test "$(grep -c 'PASS$' "$OUT/selftest.txt")" = 7
check "the shelf is drawn with a PC" test -s "$OUT/snapshots/4-open-shelf-sending.png"
check "Xotch is still running" kill -0 $APP
if [[ $FAILED != 0 ]]; then
  tail -30 "$OUT/xotch.txt"
  # What the main thread is doing, deepest last: it says what a stuck Xotch waits for.
  sample $APP 1 2>/dev/null | awk '/^Call graph/{on=1;next} on&&/Thread_/{if(++n==2)exit} on' | sed 's/^[ +!:|]*//' | tail -45 || true
fi
exit $FAILED
