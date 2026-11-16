#!/bin/bash
# lazagent_mcp — Treiber fuer die End-zu-End-Pruefung GEGEN DIE LAUFENDE IDE.
# Spielt einen echten Entwicklungsablauf durch den MCP-Dienst durch: Projekt
# oeffnen, bauen, Meldungen lesen, Fundstellen, Hover, Umbenennen, Aenderung
# durch den Editor, Nachladen nach einem Platten-Schreiben, Build erneut.
# Voraussetzung: die IDE mit dem Paket laeuft und horcht auf PORT (4571).
# Vorgefertigte Projektmappe: PROJ (Standard /tmp/lazproj_e2e).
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
mcp() { # mcp <json-koerper>  -> Antwort in $last
  last=$(curl -s -m 90 -X POST "$URL" "${hdr[@]}" -H "Mcp-Session-Id: $SID" -d "$1")
}
tool() { # tool <name> <argumente>
  mcp "{\"jsonrpc\":\"2.0\",\"id\":5,\"method\":\"tools/call\",\"params\":{\"name\":\"$1\",\"arguments\":$2}}"
}
ok()   { if printf '%s' "$last" | grep -q "$1"; then return 0; else return 1; fi; }
chk()  { if printf '%s' "$last" | grep -q "$2"; then say "$1" "ok"; else say "$1" "FEHLER"; printf '%s\n' "$last" | head -c 300; echo; FAIL=1; fi; }

# 1) Anmeldung
init=$(curl -s -D /tmp/lazagent_mcp.h -X POST "$URL" "${hdr[@]}" \
  -d '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","clientInfo":{"name":"driver","version":"1"}}}')
SID=$(grep -i '^Mcp-Session-Id:' /tmp/lazagent_mcp.h | tr -d '\r' | cut -d' ' -f2)
if [ -n "$SID" ]; then say "initialize" "ok  $SID"; else say "initialize" "FEHLER"; echo "$init"; exit 1; fi

# 2) Projekt oeffnen
tool open_project "{\"filename\":\"$PROJ/project1.lpi\"}"
chk "open_project" '"project1"'

# 3) Projektstand
tool project_info '{}'
chk "project_info" '"project_name" *: *"project1"'
printf '%s' "$last" | sed -n 's/.*"project_filename" *: *"\([^"]*\)".*/  Datei: \1/p'

# 4) bauen (Vollbau), hochstens 30 s warten
t0=$(date +%s)
tool build_project '{"build_all":true,"wait_ms":30000}'
chk "build_project" '"finished" *: *true'
printf '  Bau dauerte %s s\n' "$(( $(date +%s) - t0 ))"
printf '%s' "$last" | sed -n 's/.*"success" *: *\([a-z]*\).*/  success: \1/p;s/.*"error_count" *: *\([0-9]*\).*/  Fehler: \1/p;s/.*"status" *: *"\([a-z]*\)".*/  status: \1/p'

# 5) Status und Meldungen der IDE
tool build_status '{}'
chk "build_status" '"ide_building"'
tool build_messages '{"all":true}'
chk "build_messages" '"messages"'
printf '%s' "$last" | sed -n 's/.*"line" *: *\([0-9]*\).*/  Meldung in Zeile \1/p' | head -3

# 6) CodeTools: Fundstellen und Hover
tool find_usages "{\"unit_file\":\"$PROJ/umain.pas\",\"line\":4,\"column\":10}"
chk "find_usages" '"count" *: *[3-9]'
printf '%s' "$last" | grep -o '"file" *:[^,]*' | sort | uniq -c | sed 's/^/  /' | head -4
tool hover_info "{\"unit_file\":\"$PROJ/umain.pas\",\"line\":4,\"column\":10}"
chk "hover_info" 'function AnswerValue'

# 7) Umbenennen durch die IDE
tool rename_symbol "{\"unit_file\":\"$PROJ/umain.pas\",\"line\":4,\"column\":10,\"old_name\":\"AnswerValue\",\"new_name\":\"Guesstimate\",\"confirm\":true}"
chk "rename_symbol" '"renamed_count"'
printf '%s' "$last" | sed -n 's/.*"method" *: *"\([a-z_]*\)".*/  Weg: \1/p;s/.*"renamed_count" *: *\([0-9]*\).*/  umbenannt: \1/p'
n_old=$(grep -c "AnswerValue" "$PROJ/umain.pas" "$PROJ/project1.lpr" 2>/dev/null | awk -F: '{s+=$2} END {print s+0}')
n_new=$(grep -c "Guesstimate" "$PROJ/umain.pas" "$PROJ/project1.lpr" 2>/dev/null | awk -F: '{s+=$2} END {print s+0}')
if [ "$n_old" = 0 ] && [ "$n_new" -ge 4 ]; then say "Umbenennung auf der Platte" "ok  ($n_new Stellen)"; else say "Umbenennung auf der Platte" "FEHLER (alt=$n_old neu=$n_new)"; FAIL=1; fi

# 8) Aenderung durch den Editor (Undo und "geaendert"-Merkung bleiben heil)
tool open_file "{\"filename\":\"$PROJ/umain.pas\"}"
chk "open_file" 'umain.pas'
tool editor_edit "{\"filename\":\"$PROJ/umain.pas\",\"old_text\":\"Result := 40 + aBase;\",\"new_text\":\"Result := 41 + aBase;\",\"save\":true}"
chk "editor_edit" '"edited" *: *true\|"saved" *: *true\|ok'
if grep -q "Result := 41 + aBase;" "$PROJ/umain.pas"; then say "Editoraenderung auf der Platte" "ok"; else say "Editoraenderung auf der Platte" "FEHLER"; FAIL=1; fi

# 9) Platte zuerst, Editor nachziehen (Puffer-Nachladen)
tool write_file "{\"path\":\"$PROJ/umain.pas\",\"content\":\"unit umain;\\n{\$mode objfpc}{\$H+}\\ninterface\\nfunction Guesstimate(aBase: Integer): Integer;\\nfunction Twice(aValue: Integer): Integer;\\nimplementation\\nfunction Guesstimate(aBase: Integer): Integer;\\nbegin\\n  Result := 42 + aBase;\\nend;\\nfunction Twice(aValue: Integer): Integer;\\nbegin\\n  Result := aValue * 2;\\nend;\\nend.\\n\"}"
chk "write_file" 'ok\|"bytes"'
tool editor_read "{\"filename\":\"$PROJ/umain.pas\"}"
if printf '%s' "$last" | grep -q "42 + aBase"; then say "Editor sieht den Plattenstand" "ok"; else say "Editor sieht den Plattenstand" "FEHLER"; fi
tool editor_revert "{\"file\":\"$PROJ/umain.pas\",\"confirm\":true}"
chk "editor_revert" 'ok\|modal_result'

# 10) nach der Umbenennung erneut bauen
tool build_project '{"build_all":true,"wait_ms":30000}'
chk "erneuter build_project" '"finished" *: *true'
printf '%s' "$last" | sed -n 's/.*"success" *: *\([a-z]*\).*/  success: \1/p;s/.*"error_count" *: *\([0-9]*\).*/  Fehler: \1/p'
tool build_messages '{"all":true}'
printf '%s' "$last" | sed -n 's/.*"error_count" *: *\([0-9]*\).*/  Meldungsfenster Fehler: \1/p' | head -1

# 11) Projekt-/Bauwerkzeuge
tool build_modes '{"action":"list"}'
chk "build_modes" 'Default'
tool project_options '{"action":"get"}'
chk "project_options" '"unit_output_dir"\|"target_filename"'
printf '%s' "$last" | sed -n 's/.*"unit_output_dir" *: *"\([^"]*\)".*/  Unit-Ausgabe: \1/p' | head -1
tool ide_command '{"name":"ecSaveAll"}'
chk "ide_command ecSaveAll" '"executed"'
tool save_all '{}'
chk "save_all" 'ok'

# 12) Session zu
del=$(curl -s -o /dev/null -w '%{http_code}' -X DELETE "$URL" "${hdr[@]}" -H "Mcp-Session-Id: $SID")
if [ "$del" = 204 ]; then say "DELETE (Session weg)" "ok"; else say "DELETE (Session weg)" "FEHLER ($del)"; FAIL=1; fi

echo
if [ "$FAIL" = 0 ]; then echo "OK: der Entwicklungsablauf lief durch den MCP-Dienst in der IDE."; else echo "FEHLER: siehe oben."; fi
exit $FAIL
