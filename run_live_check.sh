#!/bin/bash
# lazagent_mcp — Pruefung der IDE-Werkzeuge gegen eine laufen IDE.
# Ohne IDE ist nichts von dem, was hier geprueft wird, pruefbar: Debugger,
# Editoren, Projekt. Dieses Skript oeffnet ein kleines Hilfsprogramm im /tmp,
# baut es, haelt es auf einer Zeile an und prueft, was die Debugger-Werkzeuge
# ueber MCP zurueckgeben. Danach ist die IDE wieder ohne Projekt und das
# Hilfsprojekt ist weg.
#
#   ./run_live_check.sh                    gegen 127.0.0.1:4571
#   LM_PORT=4572 ./run_live_check.sh       gegen einen anderen Port
#   LM_SCRATCH_IDE=1 ./run_live_check.sh   eigene IDE in einer leeren Ablage
#
# Die eigene IDE (LM_SCRATCH_IDE) laeuft in einem leeren --pcp-Ordner auf einem
# eigenen Hafen (LM_PORT, Default 4599) und wird am Ende wieder beendet. Das
# braucht ein X-Display (DISPLAY, Default :0) und das IDE-Programm
# (LM_LAZARUS_BIN, Default ~/.lazarus/bin/lazarus). Nichts an der normalen IDE
# des Benutzers wird dabei angefasst.
set -u
cd "$(dirname "$0")"

IDE_PID=""
XVFB_PID=""
PCPBASE="${LM_SCRATCH_PCP:-/tmp/lm_pcp_check}"
LOGDIR="${LM_SCRATCH_LOG_DIR:-/tmp/lm_scratch_ide}"

stop_scratch_ide() {
  [ -n "$IDE_PID" ] || return 0
  kill -TERM "$IDE_PID" 2>/dev/null || true
  for _ in $(seq 1 20); do
    kill -0 "$IDE_PID" 2>/dev/null || break
    sleep 0.5
  done
  if kill -0 "$IDE_PID" 2>/dev/null; then
    echo "die Hilfs-IDE ($IDE_PID) hoert nicht auf SIGTERM - SIGKILL" >&2
    kill -9 "$IDE_PID" 2>/dev/null || true
  fi
  IDE_PID=""
}

stop_xvfb() {
  [ -n "$XVFB_PID" ] || return 0
  kill -TERM "$XVFB_PID" 2>/dev/null || true
  sleep 1
  kill -0 "$XVFB_PID" 2>/dev/null && kill -9 "$XVFB_PID" 2>/dev/null || true
  XVFB_PID=""
}

SCRATCH="${LM_SCRATCH_IDE:-}"
if [ -n "$SCRATCH" ]; then
  LAZBIN="${LM_LAZARUS_BIN:-$HOME/.lazarus/bin/lazarus}"
  PORT="${LM_PORT:-4599}"
  if [ ! -x "$LAZBIN" ]; then
    echo "kein IDE-Programm zum Starten: $LAZBIN"
    echo "mit install_ide.sh bauen, dann liegt es in ~/.lazarus/bin/lazarus"
    exit 2
  fi
  if ss -ltn 2>/dev/null | grep -q ":$PORT "; then
    echo "Hafen $PORT ist schon belegt - die Pruefung weiss nicht, wer dort antwortet"
    exit 2
  fi
  rm -rf "$PCPBASE"
  mkdir -p "$PCPBASE/lazagent_mcp" "$LOGDIR"
  # Was die IDE beim ersten Start fragen wuerde, wird uebernommen, nicht
  # beantwortet: ohne ihre Einstellungsdateien kommt die Ersteinrichtung, und
  # die kann niemand beantworten. Kopiert werden die Dateien der Ablage, nicht
  # ihre Bauordner.
  find "$HOME/.lazarus" -maxdepth 1 -type f \
    \( -name '*.xml' -o -name '*.cfg' \) -exec cp {} "$PCPBASE/" \;
  # Die IDE merkt sich in environmentoptions.xml, mit welchem Programm sie
  # zuletzt in dieser Ablage lief. Aus einer anderen Ablage uebernommen passt
  # dieser Pfad nicht, und die IDE fragt nach ('Incorrect configuration
  # directory found', ide/main.pp:1320) - eine Frage, die niemand beantwortet.
  if [ -f "$PCPBASE/environmentoptions.xml" ]; then
    sed -i "s|<LastCalledByLazarusFullPath Value=\"[^\"]*\"/>|<LastCalledByLazarusFullPath Value=\"$LAZBIN\"/>|" \
      "$PCPBASE/environmentoptions.xml"
  fi
  printf '{"enabled": true, "autostart": true, "port": %s, "read_only": false, "log_level": "error"}\n' \
    "$PORT" > "$PCPBASE/lazagent_mcp/config.json"
  export LAZAGENT_MCP_LOG="$LOGDIR/mcp.log"
  # Die IDE ist ein Programm mit Fenstern: ohne Display kommt sie nicht hoch.
  # Fehl das Display des Benutzers, geht ein eigener Xvfb hoch, damit die
  # Pruefung auch auf einem Rechner ohne Desktop laeuft.
  if [ -z "${DISPLAY:-}" ]; then
    if ! command -v Xvfb >/dev/null 2>&1; then
      echo "kein Display gesetzt und kein Xvfb auf diesem Rechner - die Pruefung"
      echo "braucht eines (DISPLAY=:0 ./run_live_check.sh oder Xvfb installieren)"
      exit 2
    fi
    NUM=99
    while [ -e "/tmp/.X${NUM}-lock" ]; do NUM=$((NUM + 1)); done
    Xvfb ":$NUM" -screen 0 1280x1024x24 > "$LOGDIR/xvfb.log" 2>&1 &
    XVFB_PID=$!
    trap 'stop_scratch_ide; stop_xvfb' EXIT INT TERM
    export DISPLAY=":$NUM"
    sleep 2
    echo "eigener Display $DISPLAY (Xvfb, pid $XVFB_PID)"
  fi
  echo "Hilfs-IDE in $PCPBASE auf Hafen $PORT (Protokolle: $LOGDIR, Display $DISPLAY)"
  DISPLAY="${DISPLAY:-:0}" setsid "$LAZBIN" --pcp="$PCPBASE" \
    > "$LOGDIR/ide.log" 2>&1 &
  IDE_PID=$!
  START=$(date +%s)
  trap 'stop_scratch_ide; stop_xvfb' EXIT INT TERM
  hoch=0
  for _ in $(seq 1 60); do
    if ss -ltn 2>/dev/null | grep -q ":$PORT "; then hoch=1; break; fi
    # Eine IDE, die nach ihrem Konfigurationsordner oder nach einem Verzeichnis
    # fragt, bringt keinen Dienst hervor: ihre Fenster nennt sie ueber den Titel.
    if DISPLAY="${DISPLAY:-:0}" wmctrl -l 2>/dev/null | grep -qiE         'configure|konfiguration|wizard|assistent|willkommen|directory'; then
      echo "die Hilfs-IDE fragt etwas (Titel ihrer Fenster):"
      DISPLAY="${DISPLAY:-:0}" wmctrl -l 2>/dev/null | head -4
      echo "sie braucht einen fertigen Ablageordner (LM_SCRATCH_PCP) - siehe unten"
      exit 2
    fi
    sleep 2
  done
  if [ "$hoch" != 1 ]; then
    echo "die Hilfs-IDE bringt keinen MCP-Dienst auf Hafen $PORT hervor"
    echo "letzte Zeilen aus $LOGDIR/ide.log:"
    tail -12 "$LOGDIR/ide.log" 2>/dev/null
    exit 2
  fi
  echo "Hilfs-IDE antwortet nach $(( $(date +%s) - START ))s auf Hafen $PORT"
  LM_URL="http://127.0.0.1:$PORT/mcp"
  export LM_URL
fi

if [ -z "${LM_URL:-}" ] && ! pgrep -x lazarus >/dev/null; then
  echo "es laeuft keine Lazarus-IDE auf diesem Rechner."
  echo "starten: DISPLAY=:0 ~/.lazarus/bin/lazarus --pcp=/home/$USER/.lazarus"
  echo "oder selbst auflassen: LM_SCRATCH_IDE=1 ./run_live_check.sh"
  exit 2
fi
# Laeuft die IDE wirklich mit dem Quelltext von hier? Die IDE nennt ihre eigene
# Version in der Antwort auf initialize; weicht sie ab, ist das Binaer aelter als
# der Quelltext und die Pruefung misst etwas anderes als das Lager.
SRCVER=$(sed -n "s/.*MCP_SERVER_VERSION = '\([^']*\)'.*/\1/p" \
  src/ide/lm.controller.pas | head -1)
PROBE_URL="${LM_URL:-http://127.0.0.1:${LM_PORT:-4571}/mcp}"
RUNVER=$(curl -s -m 10 -X POST -H 'Content-Type: application/json' \
  -d '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"pruefung","version":"1"}}}' \
  "$PROBE_URL" 2>/dev/null | tr -d '\n ' | sed -n 's/.*"version":"\([^"]*\)".*/\1/p')
if [ -n "$SRCVER" ] && [ -n "$RUNVER" ] && [ "$SRCVER" != "$RUNVER" ]; then
  echo "ACHTUNG: die laufende IDE meldet Version $RUNVER, das Lager hat $SRCVER -" \
       "das IDE-Binaer ist aelter als der Quelltext (install_ide.sh uebernimmt es" \
       "ins Profil). Neu installieren oder mit LM_STRICT_VERSION=1 abbrechen." >&2
  if [ "${LM_STRICT_VERSION:-0}" = "1" ]; then exit 3; fi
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
stop_scratch_ide
exit $rc
