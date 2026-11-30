#!/bin/bash
# lazagent_mcp — driver for the end-to-end check AGAINST THE RUNNING IDE.
# Runs a real development flow through the MCP service: open a project, build,
# read messages, find usages, hover, rename, edit through the editor, reload
# after a disk write, build again.
# Requirement: the IDE with the package is running and listens on PORT (4571).
# Prepared project directory: PROJ (default /tmp/lazproj_e2e).
set -u
PORT="${PORT:-4571}"
TOKEN="${TOKEN:-}"
PROJ="${PROJ:-/tmp/lazproj_e2e}"
URL="http://127.0.0.1:$PORT/mcp"
FAIL=0
hdr=(-H 'Content-Type: application/json' -H "Origin: http://localhost:$PORT")
[ -n "$TOKEN" ] && hdr+=(-H "Authorization: Bearer $TOKEN")

say() { printf '%-40s %s\n' "$1" "$2"; }
last=''
mcp() { # mcp <json-body>  -> answer in $last
  last=$(curl -s -m 90 -X POST "$URL" "${hdr[@]}" -H "Mcp-Session-Id: $SID" -d "$1")
}
tool() { # tool <name> <arguments>
  mcp "{\"jsonrpc\":\"2.0\",\"id\":5,\"method\":\"tools/call\",\"params\":{\"name\":\"$1\",\"arguments\":$2}}"
}
ok()   { if printf '%s' "$last" | grep -q "$1"; then return 0; else return 1; fi; }
chk()  { if printf '%s' "$last" | grep -q "$2"; then say "$1" "ok"; else say "$1" "FAIL"; printf '%s\n' "$last" | head -c 300; echo; FAIL=1; fi; }

# 1) login
init=$(curl -s -D /tmp/lazagent_mcp.h -X POST "$URL" "${hdr[@]}" \
  -d '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","clientInfo":{"name":"driver","version":"1"}}}')
SID=$(grep -i '^Mcp-Session-Id:' /tmp/lazagent_mcp.h | tr -d '\r' | cut -d' ' -f2)
if [ -n "$SID" ]; then say "initialize" "ok  $SID"; else say "initialize" "FAIL"; echo "$init"; exit 1; fi

# 2) open project
tool open_project "{\"filename\":\"$PROJ/project1.lpi\"}"
chk "open_project" '"project1"'

# 3) project state
tool project_info '{}'
chk "project_info" '"project_name" *: *"project1"'
printf '%s' "$last" | sed -n 's/.*"project_filename" *: *"\([^"]*\)".*/  file: \1/p'

# 4) build (full build), wait at most 30 s
t0=$(date +%s)
tool build_project '{"build_all":true,"wait_ms":30000}'
chk "build_project" '"finished" *: *true'
printf '  build took %s s\n' "$(( $(date +%s) - t0 ))"
printf '%s' "$last" | sed -n 's/.*"success" *: *\([a-z]*\).*/  success: \1/p;s/.*"error_count" *: *\([0-9]*\).*/  errors: \1/p;s/.*"status" *: *"\([a-z]*\)".*/  status: \1/p'

# 5) IDE status and messages
tool build_status '{}'
chk "build_status" '"ide_building"'
tool build_messages '{"all":true}'
chk "build_messages" '"messages"'
printf '%s' "$last" | sed -n 's/.*"line" *: *\([0-9]*\).*/  message on line \1/p' | head -3

# 6) CodeTools: usages and hover
tool find_usages "{\"unit_file\":\"$PROJ/umain.pas\",\"line\":4,\"column\":10}"
chk "find_usages" '"count" *: *[3-9]'
printf '%s' "$last" | grep -o '"file" *:[^,]*' | sort | uniq -c | sed 's/^/  /' | head -4
tool hover_info "{\"unit_file\":\"$PROJ/umain.pas\",\"line\":4,\"column\":10}"
chk "hover_info" 'function AnswerValue'

# 7) rename through the IDE
tool rename_symbol "{\"unit_file\":\"$PROJ/umain.pas\",\"line\":4,\"column\":10,\"old_name\":\"AnswerValue\",\"new_name\":\"Guesstimate\",\"confirm\":true}"
chk "rename_symbol" '"renamed_count"'
printf '%s' "$last" | sed -n 's/.*"method" *: *"\([a-z_]*\)".*/  path: \1/p;s/.*"renamed_count" *: *\([0-9]*\).*/  renamed: \1/p'
n_old=$(grep -c "AnswerValue" "$PROJ/umain.pas" "$PROJ/project1.lpr" 2>/dev/null | awk -F: '{s+=$2} END {print s+0}')
n_new=$(grep -c "Guesstimate" "$PROJ/umain.pas" "$PROJ/project1.lpr" 2>/dev/null | awk -F: '{s+=$2} END {print s+0}')
if [ "$n_old" = 0 ] && [ "$n_new" -ge 4 ]; then say "rename on disk" "ok  ($n_new places)"; else say "rename on disk" "FAIL (old=$n_old new=$n_new)"; FAIL=1; fi

# 8) edit through the editor (undo and modified marker remain intact)
tool open_file "{\"filename\":\"$PROJ/umain.pas\"}"
chk "open_file" 'umain.pas'
tool editor_edit "{\"filename\":\"$PROJ/umain.pas\",\"old_text\":\"Result := 40 + aBase;\",\"new_text\":\"Result := 41 + aBase;\",\"save\":true}"
chk "editor_edit" '"edited" *: *true\|"saved" *: *true\|ok'
if grep -q "Result := 41 + aBase;" "$PROJ/umain.pas"; then say "editor change on disk" "ok"; else say "editor change on disk" "FAIL"; FAIL=1; fi

# 9) disk first, editor follows (buffer reload)
tool write_file "{\"path\":\"$PROJ/umain.pas\",\"content\":\"unit umain;\\n{\$mode objfpc}{\$H+}\\ninterface\\nfunction Guesstimate(aBase: Integer): Integer;\\nfunction Twice(aValue: Integer): Integer;\\nimplementation\\nfunction Guesstimate(aBase: Integer): Integer;\\nbegin\\n  Result := 42 + aBase;\\nend;\\nfunction Twice(aValue: Integer): Integer;\\nbegin\\n  Result := aValue * 2;\\nend;\\nend.\\n\"}"
chk "write_file" 'ok\|"bytes"'
tool editor_read "{\"filename\":\"$PROJ/umain.pas\"}"
if printf '%s' "$last" | grep -q "42 + aBase"; then say "editor sees disk state" "ok"; else say "editor sees disk state" "FAIL"; fi
tool editor_revert "{\"file\":\"$PROJ/umain.pas\",\"confirm\":true}"
chk "editor_revert" 'ok\|modal_result'

# 10) build again after the rename
tool build_project '{"build_all":true,"wait_ms":30000}'
chk "second build_project" '"finished" *: *true'
printf '%s' "$last" | sed -n 's/.*"success" *: *\([a-z]*\).*/  success: \1/p;s/.*"error_count" *: *\([0-9]*\).*/  errors: \1/p'
tool build_messages '{"all":true}'
printf '%s' "$last" | sed -n 's/.*"error_count" *: *\([0-9]*\).*/  messages window errors: \1/p' | head -1

# 11) project/build tools
tool build_modes '{"action":"list"}'
chk "build_modes" 'Default'
tool project_options '{"action":"get"}'
chk "project_options" '"unit_output_dir"\|"target_filename"'
printf '%s' "$last" | sed -n 's/.*"unit_output_dir" *: *"\([^"]*\)".*/  unit output: \1/p' | head -1
tool ide_command '{"name":"ecSaveAll"}'
chk "ide_command ecSaveAll" '"executed"'
tool save_all '{}'
chk "save_all" 'ok'

# 12) end session
del=$(curl -s -o /dev/null -w '%{http_code}' -X DELETE "$URL" "${hdr[@]}" -H "Mcp-Session-Id: $SID")
if [ "$del" = 204 ]; then say "DELETE (session gone)" "ok"; else say "DELETE (session gone)" "FAIL ($del)"; FAIL=1; fi

echo
if [ "$FAIL" = 0 ]; then echo "OK: the development flow ran through the MCP service in the IDE."; else echo "FAIL: see above."; fi
exit $FAIL
