#!/bin/bash
# lazagent_mcp — Pruefung der IDE-Werkzeuge gegen eine laufen IDE.
# Ohne IDE ist nichts von dem, was hier geprueft wird, pruefbar: Debugger,
# Editoren, Projekt. Dieses Skript oeffnet ein kleines Hilfsprogramm im
# /tmp, baut es, haelt es auf einer Zeile an und prueft, was die
# Debugger-Werkzeuge ueber MCP zurueckgeben. Danach ist die IDE wieder ohne
# Projekt und das Hilfsprojekt ist weg.
#   ./run_live_check.sh                    gegen 127.0.0.1:4571
#   LM_PORT=4572 ./run_live_check.sh       gegen einen anderen Port
set -u
cd "$(dirname "$0")"
if ! pgrep -x lazarus >/dev/null; then
  echo "es laeuft keine Lazarus-IDE auf diesem Rechner."
  echo "starten: DISPLAY=:0 ~/.lazarus/bin/lazarus --pcp=/home/$USER/.lazarus"
  exit 2
fi
LIMIT="${LM_LIVE_TIMEOUT:-900}"
echo "Lauf der IDE-Pruefung mit Frist ${LIMIT}s (sonst bleibt nichts stehen)"
timeout "$LIMIT" python3 -u tests/live_ide_check.py
rc=$?
if [ $rc -eq 124 ]; then
  echo "ABGEBROCHEN: die IDE-Pruefung hat ${LIMIT}s ueberschritten - die IDE "
       "antwortet nicht mehr (Hilfsprojekt schliessen, IDE neu starten)." >&2
  exit 124
fi
exit $rc
