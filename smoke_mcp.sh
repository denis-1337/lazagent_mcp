#!/bin/bash
# lazagent_mcp — end-to-end check against the running IDE service.
# Assumes Lazarus is running with the installed package and the service listens
# on 127.0.0.1:PORT (default 4571). Requests are made with curl.
#   ./smoke_mcp.sh                 against port 4571 without token
#   PORT=4600 TOKEN=abc ./smoke_mcp.sh
set -u
PORT="${PORT:-4571}"
TOKEN="${TOKEN:-}"
# which tool is called in step 3 (in the IDE: project_info)
TOOL="${TOOL:-project_info}"
ARGS="${ARGS:-{}}"
# how many tools must at least be counted (the IDE offers 86)
MIN_TOOLS="${MIN_TOOLS:-20}"
URL="http://127.0.0.1:$PORT/mcp"
# directory for disk tools (own source tree, always readable)
SRCDIR="${SRCDIR:-$(cd "$(dirname "$0")" && pwd)}"
FAIL=0
# response headers of the initialize call: own temporary file, no fixed path
HDR=$(mktemp /tmp/lazagent_mcp_headers.XXXXXX)
trap 'rm -f "$HDR"' EXIT

say() { printf '%-46s %s\n' "$1" "$2"; }
hdr_auth=()
[ -n "$TOKEN" ] && hdr_auth=(-H "Authorization: Bearer $TOKEN")

# 1) initialize: negotiate protocol, obtain session
init=$(curl -s -m 20 -D "$HDR" -X POST "$URL" \
  -H 'Content-Type: application/json' \
  -H "Origin: http://localhost:$PORT" \
  "${hdr_auth[@]}" \
  -d '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","clientInfo":{"name":"smoke","version":"1"}}}')
sid=$(grep -i '^Mcp-Session-Id:' "$HDR" | tr -d '\r' | cut -d' ' -f2)
if [ -n "$sid" ]; then say "initialize (session)" "ok  $sid"; else say "initialize (session)" "FAIL"; echo "$init"; FAIL=1; fi

# 2) count tools
lst=$(curl -s -m 20 -X POST "$URL" -H 'Content-Type: application/json' \
  -H "Origin: http://localhost:$PORT" -H "Mcp-Session-Id: $sid" \
  -H 'MCP-Protocol-Version: 2025-06-18' \
  "${hdr_auth[@]}" -d '{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}')
# Count tools from the JSON, not from '"name"' occurrences: schemas also contain
# "name" fields, which counts too much (44 instead of 42).
n=$(printf '%s' "$lst" | python3 -c 'import json,sys
try:
    d = json.load(sys.stdin)
    print(len(d["result"]["tools"]))
except Exception:
    print(0)')
if [ "$n" -gt "$MIN_TOOLS" ]; then say "tools/list" "ok  $n tools"; else say "tools/list" "FAIL ($n)"; printf '%s\n' "$lst" | head -c 400; FAIL=1; fi

# 3) one reading tool against the real IDE
call=$(curl -s -m 20 -X POST "$URL" -H 'Content-Type: application/json' \
  -H "Origin: http://localhost:$PORT" -H "Mcp-Session-Id: $sid" \
  "${hdr_auth[@]}" \
  -d "{\"jsonrpc\":\"2.0\",\"id\":3,\"method\":\"tools/call\",\"params\":{\"name\":\"$TOOL\",\"arguments\":$ARGS}}")
if printf '%s' "$call" | grep -q '"content"'; then
  say "tools/call $TOOL" "ok"
  printf '%s' "$call" | sed -n 's/.*"project_name" *: *"\([^"]*\)".*/  project: \1/p'
  printf '  answer: %s\n' "$(printf '%s' "$call" | head -c 160 | tr '\n' ' ')"
else
  say "tools/call $TOOL" "FAIL"; printf '%s\n' "$call" | head -c 400; FAIL=1
fi

# 3b) further reading tools — each only if the peer provides it
#     (the headless service from run_e2e.sh knows only the disk tools).
check_answer() {
  printf '%s' "$2" | python3 -c 'import json,sys
name = sys.argv[1]
try:
    d = json.load(sys.stdin)
except Exception as e:
    print("FAIL (no JSON: %s)" % e); raise SystemExit(1)
r = d.get("result") or {}
if d.get("error"):
    print("FAIL (" + str(d["error"].get("message")) + ")"); raise SystemExit(1)
if r.get("isError"):
    txt = (r.get("content") or [{}])[0].get("text", "")
    print("FAIL (" + txt[:120] + ")"); raise SystemExit(1)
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
print("yes" if any(t.get("name") == name for t in tools) else "no")' "$tname")
  if [ "$present" != "yes" ]; then
    say "tools/call $tname" "skipped (not present)"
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

# 4) foreign origin must be refused (DNS rebinding protection)
bad=$(curl -s -m 20 -o /dev/null -w '%{http_code}' -X POST "$URL" \
  -H 'Content-Type: application/json' -H 'Origin: http://evil.example' \
  -H "Mcp-Session-Id: $sid" "${hdr_auth[@]}" \
  -d '{"jsonrpc":"2.0","id":4,"method":"ping"}')
if [ "$bad" = "403" ]; then say "Origin http://evil.example" "ok  403"; else say "Origin http://evil.example" "FAIL ($bad)"; FAIL=1; fi

# 5) GET on /mcp: no event line, but a clear answer
getcode=$(curl -s -m 20 -o /dev/null -w '%{http_code}' "$URL" \
  -H "Origin: http://localhost:$PORT" "${hdr_auth[@]}")
if [ "$getcode" = "405" ]; then say "GET /mcp" "ok  405"; else say "GET /mcp" "FAIL ($getcode)"; FAIL=1; fi

# 6) end session
del=$(curl -s -m 20 -o /dev/null -w '%{http_code}' -X DELETE "$URL" \
  -H "Origin: http://localhost:$PORT" -H "Mcp-Session-Id: $sid" "${hdr_auth[@]}")
if [ "$del" = "204" ]; then say "DELETE (session gone)" "ok  204"; else say "DELETE (session gone)" "FAIL ($del)"; FAIL=1; fi

echo
if [ "$FAIL" = 0 ]; then echo "OK: the MCP service in the IDE answers as expected."; else echo "FAIL: see above."; fi
exit $FAIL
