#!/bin/bash
# lazagent_mcp — End-zu-End-Pruefung von HTTP-Rahmen und Protokoll OHNE IDE.
# Baut tests/e2e_server.lpr (derselbe Server aus lm.mcp.server, nur mit den
# Platten-Werkzeugen), laesst ihn auf Port 4599 horchen und laeuft die
# curl-Kette aus smoke_mcp.sh dagegen. Die IDE-Werkzeuge fehlen hier: ohne
# laufende IDE ist LazarusIDE nil. Was hier bewiesen wird, ist der Rahmen:
# Session, Notifications, Herkunft/Zugang, Werkzeuge, Plattenzugriff.
set -u

# Ein Sonde-Prozess darf nicht bleiben: zusehen, bis er weg ist, dann
# hart abholen. Ein blolles `wait` wuerde ewig horchen, wenn er nicht hoert.
stop_pid() {
  local p="$1" i
  [ -z "$p" ] && return 0
  kill "$p" 2>/dev/null
  for i in $(seq 1 20); do kill -0 "$p" 2>/dev/null || { wait "$p" 2>/dev/null; return 0; }; sleep 0.5; done
  echo "Sonde $p hoert nicht auf SIGTERM - SIGKILL" >&2
  kill -9 "$p" 2>/dev/null; wait "$p" 2>/dev/null
  return 0
}
cd "$(dirname "$0")"

LAZ="${LAZARUS_SOURCE_DIR:-/usr/share/lazarus/4.8.0}"
FPCTARGET="$(fpc -iTP 2>/dev/null || echo x86_64-linux)"
FPCVERSION="$(fpc -iV 2>/dev/null || echo 3.2.2)"
LAZUTILS="$LAZ/components/lazutils/lib/x86_64-linux"
UNITS="build/units_e2e"
PORT="${PORT:-4599}"

mkdir -p "$UNITS"
echo "== Sonde bauen =="
timeout 240 fpc -Fusrc/core -Fusrc/ide -Fusrc/mcp \
  -Fu"/usr/lib/fpc/$FPCVERSION/units/$FPCTARGET/rtl-objpas" \
  -Fu"$LAZUTILS" -FU"$UNITS" -FEbuild tests/e2e_server.lpr > build/e2e_server.build.log 2>&1
if [ $? -ne 0 ]; then
  echo "Bauen fehlgeschlagen:"; grep -E "Error|Fatal" build/e2e_server.build.log | tail -10; exit 1
fi

rm -f /tmp/e2e_stop
E2E_TOKEN="${E2E_TOKEN:-}" ./build/e2e_server > build/e2e_server.run.log 2>&1 &
pid=$!

# bis "listening" in der Ausgabe steht (max. 15 s)
for i in $(seq 1 30); do
  grep -q 'listening' build/e2e_server.run.log && break
  sleep 0.5
done
if ! grep -q 'listening' build/e2e_server.run.log; then
  echo "Sonde horcht nicht:"; cat build/e2e_server.run.log; kill $pid 2>/dev/null; exit 1
fi
head -2 build/e2e_server.run.log

echo
echo "== curl-Kette gegen Port $PORT =="
PORT="$PORT" MIN_TOOLS=5 TOOL=read_file ARGS='{"path":"/etc/hostname"}' ./smoke_mcp.sh
rc=$?

echo
echo "== zweiter Lauf mit Token =="
stop_pid $pid
rm -f /tmp/e2e_stop
E2E_TOKEN=geheim ./build/e2e_server > build/e2e_server_token.run.log 2>&1 &
pid=$!
for i in $(seq 1 30); do grep -q 'listening' build/e2e_server_token.run.log && break; sleep 0.5; done
head -2 build/e2e_server_token.run.log
url="http://127.0.0.1:$PORT/mcp"
o="timeout 20 curl -s -m 20 -o /dev/null -w %{http_code} -X POST $url -H 'Content-Type: application/json' -H 'Origin: http://localhost:$PORT' -H 'Mcp-Session-Id: x'"
c1=$(eval "$o -d '{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"ping\"}'")
c2=$(eval "$o -H 'Authorization: Bearer falsch' -d '{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"ping\"}'")
c3=$(eval "$o -d '{\"jsonrpc\":\"2.0\",\"id\":9,\"method\":\"initialize\",\"params\":{\"protocolVersion\":\"2025-06-18\",\"clientInfo\":{\"name\":\"curl\",\"version\":\"1\"}}}' -H 'Authorization: Bearer geheim'")
printf '%-46s %s\n' "ohne Token" "$c1 (soll 401)"
printf '%-46s %s\n' "falsches Token" "$c2 (soll 403)"
printf '%-46s %s\n' "richtiges Token (initialize)" "$c3 (soll 200)"
[ "$c1" = 401 ] && [ "$c2" = 403 ] && [ "$c3" = 200 ] || rc=1
echo
echo "== Sonde stoppen =="
stop_pid $pid   # horcht hochstens zehn Sekunden auf das Ende
tail -2 build/e2e_server_token.run.log
rm -f /tmp/e2e_stop
echo
if [ $rc -eq 0 ]; then echo "OK: HTTP-Rahmen und Protokoll arbeiten wie erwartet."; else echo "FEHLER: siehe oben."; fi
exit $rc
