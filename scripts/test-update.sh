#!/usr/bin/env bash
# Updates a debug build of Xotch to a made-up newer version, the way a release would.
# Usage: scripts/test-update.sh <results folder>, after scripts/build-app.sh debug
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
mkdir -p "$1"
OUT="$(cd "$1" && pwd)"
WORK="$(mktemp -d)"
APP="$WORK/Apps/Xotch.app"
FAILED=0
trap 'kill "${SERVER:-}" 2>/dev/null || true; pkill -f "$APP" 2>/dev/null || true; rm -rf "$WORK"' EXIT

cat > "$WORK/say.swift" <<'EOF'
import Foundation
DistributedNotificationCenter.default().postNotificationName(
    Notification.Name("com.pranava.xotch.debug"), object: CommandLine.arguments[1], userInfo: nil, deliverImmediately: true)
EOF
swiftc "$WORK/say.swift" -o "$WORK/say"
status() { rm -f "$OUT/update.txt"; "$WORK/say" "status:$OUT/update.txt"; sleep 0.5; grep '^update:' "$OUT/update.txt" 2>/dev/null || true; }
wait_for() { # <seconds> <pattern in the update status>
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
version() { /usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist"; }
answer() { # <tag> <sha-256>: what GitHub says about its newest release
  echo "{\"tag_name\":\"v$1\",\"assets\":[{\"name\":\"Xotch.zip\",\"browser_download_url\":\"http://localhost:48631/Xotch.zip\",\"digest\":\"sha256:$2\",\"size\":$SIZE}]}" > "$WORK/latest.json"
}

mkdir -p "$WORK/Apps" "$WORK/new"
ditto "$ROOT/build/Xotch.app" "$APP"
ditto "$ROOT/build/Xotch.app" "$WORK/new/Xotch.app"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString 99.0.0" "$WORK/new/Xotch.app/Contents/Info.plist"
codesign --force --sign - --preserve-metadata=entitlements,flags "$WORK/new/Xotch.app"
ditto -c -k --sequesterRsrc --keepParent "$WORK/new/Xotch.app" "$WORK/Xotch.zip"
SHA="$(shasum -a 256 "$WORK/Xotch.zip" | cut -d' ' -f1)"
SIZE="$(stat -f %z "$WORK/Xotch.zip")"
OLD="$(version)"

# Hands the download out over about five seconds, so there is progress to see.
cat > "$WORK/serve.py" <<'EOF'
import http.server, socketserver, sys, time
data = open(sys.argv[1], "rb").read()
part = len(data) // 50 + 1
class Slow(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(200)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        for i in range(0, len(data), part):
            self.wfile.write(data[i:i + part])
            time.sleep(0.1)
    def log_message(self, *args): pass
class Server(http.server.ThreadingHTTPServer):
    # The usual one looks up the computer's full name first, which can take half a minute.
    def server_bind(self):
        socketserver.TCPServer.server_bind(self)
        self.server_name, self.server_port = "localhost", 48631
Server(("127.0.0.1", 48631), Slow).serve_forever()
EOF
python3 "$WORK/serve.py" "$WORK/Xotch.zip" > "$OUT/serve.txt" 2>&1 &
SERVER=$!
for _ in $(seq 60); do nc -z 127.0.0.1 48631 2>/dev/null && break; sleep 0.5; done

answer "$OLD" "$SHA"
XOTCH_UPDATES="$WORK/latest.json" "$APP/Contents/MacOS/Xotch" > "$OUT/xotch-update.txt" 2>&1 &
PID=$!
sleep 5
"$WORK/say" update-check
check "the same version is not an update" wait_for 10 "status=upToDate"
answer 99.0.0 "$(printf '0%.0s' $(seq 64))"
"$WORK/say" update-check
check "a download that doesn't match is refused" wait_for 20 "damaged"
answer 99.0.0 "$SHA"
"$WORK/say" update-check
# Some of it has arrived, but not all.
partly() {
  for _ in $(seq 12); do
    if status | awk '/downloading/ { split($0, a, "received="); split(a[2], n, " of "); if (n[1] + 0 > 0 && n[1] + 0 < n[2] + 0) found = 1 } END { exit !found }'; then return 0; fi
  done
  return 1
}
check "it shows how far the download is" partly
check "a new version is downloaded" wait_for 40 'ready("99.0.0")'
check "nothing changes until it is installed" test "$(version)" = "$OLD"
"$WORK/say" update-install
# Not for ever: when the update never got ready, it doesn't quit.
for _ in $(seq 60); do kill -0 $PID 2>/dev/null || break; sleep 0.5; done
check "the app was replaced" test "$(version)" = 99.0.0
check "its signature is whole" codesign --verify --deep --strict "$APP"
check "the new version opened by itself" wait_for 40 "version=99.0.0"
exit $FAILED
