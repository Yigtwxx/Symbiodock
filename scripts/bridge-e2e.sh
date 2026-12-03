#!/bin/bash
# Checks symbiodock-bridge against a throwaway Unix-socket server (Debug build only).
set -u
cd "$(dirname "$0")/.."
BRIDGE="build/Build/Products/Debug/Symbiodock.app/Contents/MacOS/symbiodock-bridge"
[ -x "$BRIDGE" ] || { echo "missing $BRIDGE; build the app first" >&2; exit 1; }

DIR=$(mktemp -d /tmp/sbd.XXXXXX)
SOCK="$DIR/a.sock"
trap 'kill $SERVER 2>/dev/null; rm -rf "$DIR"' EXIT
ok=0

# $1 = reply mode (reply | close | silent)
serve() {
  python3 -I - "$SOCK" "$1" "$DIR/seen.json" <<'PY' &
import json, os, socket, struct, sys
path, mode, seen = sys.argv[1:4]
srv = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
srv.bind(path); srv.listen(1)
conn, _ = srv.accept()
head = b""
while len(head) < 4: head += conn.recv(4 - len(head))
n = struct.unpack(">I", head)[0]
body = b""
while len(body) < n: body += conn.recv(n - len(body))
open(seen, "wb").write(body)
if mode == "reply":
    out = b'{"decision":"allow"}'
    conn.sendall(struct.pack(">I", len(out)) + out)
if mode == "silent":
    # Never replies; waits until the bridge closes its end.
    while conn.recv(1): pass
conn.close(); srv.close()
PY
  SERVER=$!
  for _ in $(seq 50); do [ -S "$SOCK" ] && break; sleep 0.1; done
}

export SYMBIODOCK_ANSWER_SOCKET="$SOCK"

# 1. reply is printed verbatim
serve reply
OUT=$(echo '{"q":1}' | "$BRIDGE" --source claude); RC=$?
wait $SERVER 2>/dev/null
SEEN=$(python3 -I -c 'import json,sys; e=json.load(open(sys.argv[1])); print(e["source"])' "$DIR/seen.json" 2>/dev/null)
if [ "$RC" = 0 ] && [ "$OUT" = '{"decision":"allow"}' ] && [ "$SEEN" = claude ]; then ok=$((ok+1)); else echo "case 1 failed (rc=$RC out=$OUT seen=$SEEN)"; fi
rm -f "$SOCK"

# 2. no server
OUT=$(echo '{"q":1}' | "$BRIDGE" --source codex); RC=$?
if [ "$RC" = 0 ] && [ -z "$OUT" ]; then ok=$((ok+1)); else echo "case 2 failed (rc=$RC)"; fi

# 3. server closes without reply
serve close
OUT=$(echo '{"q":1}' | "$BRIDGE" --source codex); RC=$?
wait $SERVER 2>/dev/null
if [ "$RC" = 0 ] && [ -z "$OUT" ]; then ok=$((ok+1)); else echo "case 3 failed (rc=$RC)"; fi

# 4. Codex source against a server that never replies: gives up at the deadline, no output
rm -f "$SOCK"
serve silent
START=$SECONDS
OUT=$(echo '{"q":1}' | SYMBIODOCK_BRIDGE_DEADLINE=1 "$BRIDGE" --source codex); RC=$?
ELAPSED=$((SECONDS-START))
wait $SERVER 2>/dev/null   # returns only because the bridge closed the socket
if [ "$RC" = 0 ] && [ -z "$OUT" ] && [ "$ELAPSED" -le 5 ]; then ok=$((ok+1)); else echo "case 4 failed (rc=$RC elapsed=$ELAPSED)"; fi

echo "$ok/4 ok"
[ "$ok" = 4 ]
