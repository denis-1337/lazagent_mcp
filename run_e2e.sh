#!/bin/bash
# lazagent_mcp — end-to-end check of the HTTP envelope and protocol WITHOUT an IDE.
# Builds tests/e2e_server.lpr (the same server from lm.mcp.server, with only the
# disk tools), lets it listen on port 4599 and runs the curl chain from
# smoke_mcp.sh against it. IDE tools are absent here: without a running IDE
# LazarusIDE is nil. What is proven here is the envelope: session,
# notifications, origin/access, tools, disk access.
set -u

# A probe process must not remain: watch until it is gone, then collect it
# hard. A plain `wait` would listen forever if it ignores SIGTERM.
stop_pid() {
  local p="$1" i
  [ -z "$p" ] && return 0
  kill "$p" 2>/dev/null
  for i in $(seq 1 20); do kill -0 "$p" 2>/dev/null || { wait "$p" 2>/dev/null; return 0; }; sleep 0.5; done
  echo "probe $p ignores SIGTERM - SIGKILL" >&2
  kill -9 "$p" 2>/dev/null; wait "$p" 2>/dev/null
  return 0
}
cd "$(dirname "$0")"
. ./lazenv.sh

LAZ="$(lm_laz_dir)" || { echo "no Lazarus installation found (set LAZARUS_DIR)"; exit 1; }
TRI="$(lm_triple)"
FPCVER="$(fpc -iV 2>/dev/null || echo 3.2.2)"
FPCUNITS="$(lm_fpc_units)"
LAZUTILS="$LAZ/components/lazutils/lib/$TRI"
UNITS="build/units_e2e"
PORT="${PORT:-4599}"
echo "Lazarus: $LAZ  fpc: $FPCVER  target: $TRI"

mkdir -p "$UNITS"
echo "== build probe =="
timeout 240 fpc -Fusrc/core -Fusrc/ide -Fusrc/mcp \
  -Fu"$FPCUNITS/rtl-objpas" \
  -Fu"$LAZUTILS" -FU"$UNITS" -FEbuild tests/e2e_server.lpr > build/e2e_server.build.log 2>&1
if [ $? -ne 0 ]; then
  echo "build failed:"; grep -E "Error|Fatal" build/e2e_server.build.log | tail -10; exit 1
fi

rm -f /tmp/e2e_stop
E2E_TOKEN="${E2E_TOKEN:-}" ./build/e2e_server > build/e2e_server.run.log 2>&1 &
pid=$!

# until "listening" appears in output (max 15 s)
for i in $(seq 1 30); do
  grep -q 'listening' build/e2e_server.run.log && break
  sleep 0.5
done
if ! grep -q 'listening' build/e2e_server.run.log; then
  echo "probe is not listening:"; cat build/e2e_server.run.log; kill $pid 2>/dev/null; exit 1
fi
head -2 build/e2e_server.run.log

echo
echo "== curl chain against port $PORT =="
PORT="$PORT" MIN_TOOLS=5 TOOL=read_file ARGS='{"path":"/etc/hostname"}' ./smoke_mcp.sh
rc=$?

echo
echo "== second run with token =="
stop_pid $pid
rm -f /tmp/e2e_stop
E2E_TOKEN=secret ./build/e2e_server > build/e2e_server_token.run.log 2>&1 &
pid=$!
for i in $(seq 1 30); do grep -q 'listening' build/e2e_server_token.run.log && break; sleep 0.5; done
head -2 build/e2e_server_token.run.log
url="http://127.0.0.1:$PORT/mcp"
o="timeout 20 curl -s -m 20 -o /dev/null -w %{http_code} -X POST $url -H 'Content-Type: application/json' -H 'Origin: http://localhost:$PORT' -H 'Mcp-Session-Id: x'"
c1=$(eval "$o -d '{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"ping\"}'")
c2=$(eval "$o -H 'Authorization: Bearer wrong' -d '{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"ping\"}'")
c3=$(eval "$o -d '{\"jsonrpc\":\"2.0\",\"id\":9,\"method\":\"initialize\",\"params\":{\"protocolVersion\":\"2025-06-18\",\"clientInfo\":{\"name\":\"curl\",\"version\":\"1\"}}}' -H 'Authorization: Bearer secret'")
printf '%-46s %s\n' "without token" "$c1 (should be 401)"
printf '%-46s %s\n' "wrong token" "$c2 (should be 403)"
printf '%-46s %s\n' "correct token (initialize)" "$c3 (should be 200)"
[ "$c1" = 401 ] && [ "$c2" = 403 ] && [ "$c3" = 200 ] || rc=1
echo
echo "== stop probe =="
stop_pid $pid   # waits at most ten seconds for the end
tail -2 build/e2e_server_token.run.log
rm -f /tmp/e2e_stop
echo
if [ $rc -eq 0 ]; then echo "OK: HTTP envelope and protocol work as expected."; else echo "FAIL: see above."; fi
exit $rc
