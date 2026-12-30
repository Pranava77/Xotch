#!/usr/bin/env bash
# Runs a debug build and works the timer's ruler with a real pointer: a drag, a
# click on a mark, a two-finger swipe, then starting and cancelling a timer.
# Needs Accessibility for the shell that runs it, and skips without.
# Usage: scripts/test-timer.sh <results folder>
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
# "trusted", "to <x> <y>", "drag <dx>" (slow, and still at the end), "click", "swipe <dx>", "under"
cat > "$WORK/hand.swift" <<'EOF'
import AppKit
let a = CommandLine.arguments
func post(_ event: CGEvent?, _ wait: UInt32 = 20_000) { event?.post(tap: .cghidEventTap); usleep(wait) }
func mouse(_ type: CGEventType, _ at: CGPoint) -> CGEvent? {
    CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: at, mouseButton: .left)
}
let here = CGEvent(source: nil)!.location
switch a[1] {
case "trusted": exit(AXIsProcessTrusted() ? 0 : 1)
case "to":
    let to = CGPoint(x: Double(a[2])!, y: Double(a[3])!)
    for step in 1...10 {
        let part = CGFloat(step) / 10
        post(mouse(.mouseMoved, CGPoint(x: here.x + (to.x - here.x) * part, y: here.y + (to.y - here.y) * part)))
    }
case "click":
    post(mouse(.leftMouseDown, here))
    post(mouse(.leftMouseUp, here))
case "drag":
    let dx = Double(a[2])!
    post(mouse(.leftMouseDown, here))
    for step in 1...20 { post(mouse(.leftMouseDragged, CGPoint(x: here.x + dx * CGFloat(step) / 20, y: here.y))) }
    usleep(400_000)
    post(mouse(.leftMouseDragged, CGPoint(x: here.x + dx, y: here.y)), 200_000)
    post(mouse(.leftMouseUp, CGPoint(x: here.x + dx, y: here.y)))
case "swipe":
    func scroll(_ dx: Int32, _ phase: Int64) {
        let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: dx, wheel3: 0)
        event?.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        event?.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
        post(event)
    }
    scroll(0, 1)
    for _ in 0..<13 { scroll(Int32(a[2])! / 13, 2) }
    scroll(0, 4)
case "under": // The pointer, and every window at that point from the front.
    let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
    let found = windows.compactMap { window -> String? in
        guard let bounds = window[kCGWindowBounds as String] as? NSDictionary,
              let frame = CGRect(dictionaryRepresentation: bounds), frame.contains(here) else { return nil }
        return "\(window[kCGWindowOwnerName as String] ?? "?")#\(window[kCGWindowOwnerPID as String] ?? 0) level \(window[kCGWindowLayer as String] ?? 0) \(Int(frame.width))x\(Int(frame.height))"
    }
    print("pointer \(Int(here.x)),\(Int(here.y)) over: \(found.joined(separator: " | "))")
default: exit(2)
}
EOF
swiftc "$WORK/say.swift" -o "$WORK/say"
swiftc "$WORK/hand.swift" -o "$WORK/hand"
say() { "$WORK/say" "$1${2:+:$2}"; }
# A Mac in the cloud has nobody to answer macOS's questions, and one of those
# windows over the ruler takes the click meant for it.
hand() {
  if [[ -n "${CI:-}" && "$1" != under ]] && killall UserNotificationCenter 2>/dev/null; then sleep 0.5; fi
  "$WORK/hand" "$@"
}
timer() { rm -f "$OUT/status.txt"; say status "$OUT/status.txt"; sleep 0.5; grep '^timer:' "$OUT/status.txt" || true; }
timer_is() { for _ in $(seq 6); do if timer | grep -q -- "$1"; then return 0; fi; done; return 1; }
module_is() { timer > /dev/null; grep -q "module=$1" "$OUT/status.txt"; }
picture() { screencapture -x "$OUT/timer-$1.png" || true; }
check() { # <what> <command...>
  local what="$1"
  shift
  if "$@"; then echo "pass  $what"; else echo "FAIL  $what  ($(timer))"; echo "      Xotch is $APP; $(hand under)"; FAILED=1; fi
}

if ! hand trusted; then
  echo "skip  the timer's ruler: this shell isn't allowed Accessibility"
  exit 0
fi

# Starts from ten minutes, with the welcome out of the way.
defaults write com.pranava.xotch countdownMinutes -int 10
defaults write com.pranava.xotch welcomeSeen -bool true
"$ROOT/build/Xotch.app/Contents/MacOS/Xotch" > "$OUT/xotch-timer.txt" 2>&1 &
APP=$!
trap 'kill $APP 2>/dev/null || true; rm -rf "$WORK"' EXIT
sleep 6

say open:timers
sleep 1.5
picture focus
say click:timers.timer
sleep 1
check "it starts from what was set last" timer_is "set=10 kind=- "
RULER="$(timer | sed -n 's/.*ruler=\([0-9-]*\),\([0-9-]*\).*/\1 \2/p')"
read -r X Y <<<"$RULER"
hand to "$X" "$Y"
hand drag -65
sleep 0.6
check "dragging five marks sets 15 minutes" timer_is "set=15 "
picture set
hand to "$((X + 65))" "$Y"
hand click
sleep 0.6
check "clicking a mark goes to it" timer_is "set=20 "
hand to "$X" "$Y"
hand swipe -65
sleep 0.8
check "a two-finger swipe moves the ruler" timer_is "set=25 "
check "and doesn't change the module" module_is timers
say click:timers.play
sleep 1.5
check "it starts at the length on the ruler" timer_is "kind=countdown running=true total=1500 "
picture running
hand drag -65
sleep 0.6
check "the ruler stays put while the timer runs" timer_is "set=25 kind=countdown running=true total=1500 "
say click:timers.cancel
sleep 1
check "cancelling goes back to setting it" timer_is "set=25 kind=- "
check "Xotch is still running" kill -0 $APP
exit $FAILED
