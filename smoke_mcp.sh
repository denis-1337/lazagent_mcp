#!/bin/bash
# lazagent_mcp — End-zu-End-Pruefung gegen den laufenden IDE-Dienst.
# Setzt voraus: Lazarus laeuft mit dem installierten Paket und der Dienst
# hoert auf 127.0.0.1:PORT (Standard 4571). Die Anfrage wird mit curl gestellt.
#   ./smoke_mcp.sh                 gegen Port 4571 ohne Token
#   PORT=4600 TOKEN=abc ./smoke_mcp.sh
set -u
PORT="${PORT:-4571}"
TOKEN="${TOKEN:-}"
# welches Werkzeug in Schritt 3 aufgerufen wird (in der IDE: project_info)
TOOL="${TOOL:-project_info}"
ARGS="${ARGS:-{}}"
# wie viele Werkzeuge mindestens gezaehlt werden muessen (IDE: 42)
MIN_TOOLS="${MIN_TOOLS:-20}"
URL="http://127.0.0.1:$PORT/mcp"
# Verzeichnis fuer die Platten-Werkzeuge (eigener Quelltext, immer lesbar)
SRCDIR="${SRCDIR:-$(cd "$(dirname "$0")" && pwd)}"
FAIL=0

say() { printf '%-46s %s\n' "$1" "$2"; }
hdr_auth=()
[ -n "$TOKEN" ] && hdr_auth=(-H "Authorization: Bearer $TOKEN")

# 1) initialize: Protokoll aushandeln, Session abholen
init=$(curl -s -m 20 -D /tmp/lazagent_mcp.headers -X POST "$URL" \
  -H 'Content-Type: application/json' \
  -H "Origin: http://localhost:$PORT" \
  "${hdr_auth[@]}" \
  -d '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","clientInfo":{"name":"smoke","version":"1"}}}')
sid=$(grep -i '^Mcp-Session-Id:' /tmp/lazagent_mcp.headers | tr -d '\r' | cut -d' ' -f2)
if [ -n "$sid" ]; then say "initialize (Session)" "ok  $sid"; else say "initialize (Session)" "FEHLER"; echo "$init"; FAIL=1; fi

# 2) werkzeuge zaehlen
lst=$(curl -s -m 20 -X POST "$URL" -H 'Content-Type: application/json' \
  -H "Origin: http://localhost:$PORT" -H "Mcp-Session-Id: $sid" \
  -H 'MCP-Protocol-Version: 2025-06-18' \
  "${hdr_auth[@]}" -d '{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}')
# Zahl der Werkzeuge aus dem JSON, nicht aus '"name"'-Vorkommen: die Schemata
# enthalten ebenfalls "name"-Felder, das zaehlt zu viel (44 statt 42).
n=$(printf '%s' "$lst" | python3 -c 'import json,sys
try:
    d = json.load(sys.stdin)
    print(len(d["result"]["tools"]))
except Exception:
    print(0)')
if [ "$n" -gt "$MIN_TOOLS" ]; then say "tools/list" "ok  $n werkzeuge"; else say "tools/list" "FEHLER ($n)"; printf '%s\n' "$lst" | head -c 400; FAIL=1; fi

# 3) ein lesendes Werkzeug gegen die echte IDE
call=$(curl -s -m 20 -X POST "$URL" -H 'Content-Type: application/json' \
  -H "Origin: http://localhost:$PORT" -H "Mcp-Session-Id: $sid" \
  "${hdr_auth[@]}" \
  -d "{\"jsonrpc\":\"2.0\",\"id\":3,\"method\":\"tools/call\",\"params\":{\"name\":\"$TOOL\",\"arguments\":$ARGS}}")
if printf '%s' "$call" | grep -q '"content"'; then
  say "tools/call $TOOL" "ok"
  printf '%s' "$call" | sed -n 's/.*"project_name" *: *"\([^"]*\)".*/  Projekt: \1/p'
  printf '  Antwort: %s\n' "$(printf '%s' "$call" | head -c 160 | tr '\n' ' ')"
else
  say "tools/call $TOOL" "FEHLER"; printf '%s\n' "$call" | head -c 400; FAIL=1
fi

# 3b) weitere lesende Werkzeuge — jedes nur, wenn es die Gegenstelle gibt
#     (der Headless-Dienst aus run_e2e.sh kennt nur die Platten-Werkzeuge).
check_answer() {
  printf '%s' "$2" | python3 -c 'import json,sys
name = sys.argv[1]
try:
    d = json.load(sys.stdin)
except Exception as e:
    print("FEHLER (kein JSON: %s)" % e); raise SystemExit(1)
r = d.get("result") or {}
if d.get("error"):
    print("FEHLER (" + str(d["error"].get("message")) + ")"); raise SystemExit(1)
if r.get("isError"):
    txt = (r.get("content") or [{}])[0].get("text", "")
    print("FEHLER (" + txt[:120] + ")"); raise SystemExit(1)
print("ok")' "$1"
}
for spec in 'list_dir|{"path":"%DIR%"}' \
            'search_files|{"path":"%DIR%","pattern":"RegisterFileTools","maxOpens":50}' \
            'clear_build_messages|{}' 'debug_state|{}'; do
  tname=${spec%%|*}; targs=${spec#*|}
  targs=${targs//%DIR%/$SRCDIR}
  present=$(printf '%s' "$lst" | python3 -c 'import json,sys
name = sys.argv[1]
try:
    d = json.load(sys.stdin)
    tools = d["result"]["tools"]
except Exception:
    tools = []
print("ja" if any(t.get("name") == name for t in tools) else "nein")' "$tname")
  if [ "$present" != "ja" ]; then
    say "tools/call $tname" "uebersprungen (nicht vorhanden)"
    continue
  fi
  one=$(curl -s -m 20 -X POST "$URL" -H 'Content-Type: application/json' \
    -H "Origin: http://localhost:$PORT" -H "Mcp-Session-Id: $sid" \
    "${hdr_auth[@]}" \
    -d "{\"jsonrpc\":\"2.0\",\"id\":31,\"method\":\"tools/call\",\"params\":{\"name\":\"$tname\",\"arguments\":$targs}}")
  verdict=$(check_answer "$tname" "$one")
  say "tools/call $tname" "$verdict"
  [ "${verdict#ok}" = "$verdict" ] && FAIL=1
done

# 4) fremde Herkunft muss abgewiesen werden (DNS-Rebinding-Schutz)
bad=$(curl -s -m 20 -o /dev/null -w '%{http_code}' -X POST "$URL" \
  -H 'Content-Type: application/json' -H 'Origin: http://evil.example' \
  -H "Mcp-Session-Id: $sid" "${hdr_auth[@]}" \
  -d '{"jsonrpc":"2.0","id":4,"method":"ping"}')
if [ "$bad" = "403" ]; then say "Origin http://evil.example" "ok  403"; else say "Origin http://evil.example" "FEHLER ($bad)"; FAIL=1; fi

# 5) GET auf /mcp: keine Ereignislinie, aber eine klare Antwort
getcode=$(curl -s -m 20 -o /dev/null -w '%{http_code}' "$URL" \
  -H "Origin: http://localhost:$PORT" "${hdr_auth[@]}")
if [ "$getcode" = "405" ]; then say "GET /mcp" "ok  405"; else say "GET /mcp" "FEHLER ($getcode)"; FAIL=1; fi

# 6) Session beenden
del=$(curl -s -m 20 -o /dev/null -w '%{http_code}' -X DELETE "$URL" \
  -H "Origin: http://localhost:$PORT" -H "Mcp-Session-Id: $sid" "${hdr_auth[@]}")
if [ "$del" = "204" ]; then say "DELETE (Session weg)" "ok  204"; else say "DELETE (Session weg)" "FEHLER ($del)"; FAIL=1; fi

echo
if [ "$FAIL" = 0 ]; then echo "OK: der MCP-Dienst in der IDE antwortet wie erwartet."; else echo "FEHLER: siehe oben."; fi
exit $FAIL
