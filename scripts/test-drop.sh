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
status() { rm -f "$OUT/status.txt"; say status "$OUT/status.txt"; sleep 0.5; grep '^drop:' "$OUT/status.txt" || true; }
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

XOTCH_DOWNLOADS="$WORK/mac" "$ROOT/build/Xotch.app/Contents/MacOS/Xotch" > "$OUT/xotch.txt" 2>&1 &
APP=$!
trap 'kill $APP 2>/dev/null || true; rm -rf "$WORK"' EXIT
sleep 6
check "nothing listens before pairing" wait_for 5 "port=- "

say drop-pair
check "it listens for a PC" wait_for 20 "port=48620 pairing=open"
"$PEER" pc 127.0.0.1 48620 "$WORK/pc" "$WORK/From the PC.bin" > "$OUT/peer.txt" 2>&1 &
PC=$!
check "it shows a code" wait_for 10 "pairing=compare"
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

say drop-forget
check "it stops listening once the PC is removed" wait_for 5 "port=- "

say drop-selftest "$OUT/selftest.txt"
mkdir -p "$OUT/snapshots"
say drop-snapshot "$OUT/snapshots"
for _ in $(seq 30); do [[ -s "$OUT/snapshots/4-open-shelf-sending.png" ]] && break; sleep 1; done
cat "$OUT/selftest.txt" || true
check "the self-test's file and update checks pass" test "$(grep -c 'PASS$' "$OUT/selftest.txt")" = 4
check "the shelf is drawn with a PC" test -s "$OUT/snapshots/4-open-shelf-sending.png"
check "Xotch is still running" kill -0 $APP
if [[ $FAILED != 0 ]]; then
  tail -30 "$OUT/xotch.txt"
  # What the main thread is doing, deepest last: it says what a stuck Xotch waits for.
  sample $APP 1 2>/dev/null | awk '/^Call graph/{on=1;next} on&&/Thread_/{if(++n==2)exit} on' | sed 's/^[ +!:|]*//' | tail -45 || true
fi
exit $FAILED
