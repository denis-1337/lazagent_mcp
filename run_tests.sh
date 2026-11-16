#!/bin/bash
# lazagent_mcp — Headless-Tests (ohne IDE, ohne Bildschirm).
# Baut tests/test_mcp.lpr und lässt die fpcunit-Suiten laufen:
# Protokoll-Framing, initialize, Herkunft/Zugang, Werkzeug-Schemata,
# Werkzeug-Aufruf und die Verweigerung der Hauptthread-Uebergabe.
# Kein Build, kein Anzeigen eines IDE-Fensters: die IDE-API-Einheiten werden
# nur kompiliert, aber keine IDE-Funktion aufgerufen.
set -u
cd "$(dirname "$0")"

LAZ="${LAZARUS_SOURCE_DIR:-/usr/share/lazarus/4.8.0}"
FPCTARGET="$(fpc -iTP 2>/dev/null || echo x86_64)"
FPCVERSION="$(fpc -iV 2>/dev/null || echo 3.2.2)"
# Der Zielordner, den FPC und Lazarus benutzen, ist CPU-OS (z. B. x86_64-linux).
# "fpc -iTP" alone liefert nur den CPU-Teil — damit waren die folgenden Pfade
# stillschweigend falsch (die Fundstellen-Tests brauchten CodeTools aus
# components/codetools/units/x86_64-linux).
LAZTRIPLE="${FPCTARGET}-$(fpc -iTO 2>/dev/null || echo linux)"
LAZUTILS="$LAZ/components/lazutils/lib/$LAZTRIPLE"
TIMEOUT_BUILD="${TIMEOUT_BUILD:-240}"
TIMEOUT_RUN="${TIMEOUT_RUN:-180}"

# Stille Fehler zuerst: sie erreichen die Tests sonst als seltsame leere Antwort.
./check_sources.sh src || exit 1

OUT="build/test_mcp"
UNITS="build/units_tests"
LOG="build/run_tests.build.log"

if [ ! -d "$LAZUTILS" ]; then
  echo "Error: vorgefertigte Lazarus-Einheiten nicht gefunden: $LAZUTILS"
  echo "Setze LAZARUS_SOURCE_DIR auf die Lazarus-Quelle (z.B. /usr/share/lazarus/4.8.0)."
  exit 2
fi
mkdir -p "$UNITS"

# lm.projops (ueber lm.tools.ide) reicht bis an die IDE-internen Projektobjekte
# heran. Die fertigen .ppu dazu liegen in jeder Lazarus-Installation unter
# ide/packages/*/lib/<Triple>/<Widget> und units/<Triple>/<Widget>, deshalb ist
# $LAZ die Antwort; LAZARUS_BUILD_DIR zeigt auf einen eigenen Bau.
LAZBUILD_DIR="${LAZARUS_BUILD_DIR:-$LAZ}"
IDEPK_UNITS="$LAZBUILD_DIR/ide/packages/ideproject/lib/$LAZTRIPLE/gtk2"
IDE_UNITS="$LAZBUILD_DIR/units/$LAZTRIPLE/gtk2"
EXTRA=()
if [ -d "$IDEPK_UNITS" ]; then
  EXTRA=( -Fu"$IDEPK_UNITS" -Fu"$IDE_UNITS" -dLM_HAS_IDEPROJECT )
  for p in ideproject ideutils ideconfig idedebugger idepackager; do
    d="$LAZBUILD_DIR/ide/packages/$p/lib/$LAZTRIPLE/gtk2"
    [ -d "$d" ] && EXTRA+=( -Fu"$d" )
  done
  # lm.dbg spricht den IDE-eigenen Debugger-Manager an. Dessen Kopf-Einheiten
  # (DbgIntfDebuggerBase, LazDebuggerIntfBaseTypes) sind normale Komponenten-
  # pakete; die fertigen .ppu liegen in der Installation unter
  # components/debuggerintf/lib/<tripel> und components/lazdebuggers/
  # lazdebuggerintf/lib/<tripel>.
  # lm.dbg: die Kopf-Einheiten des Debuggers plus die Kette, die idedebugger
  # mitbringt (fpdebugconvdebugforjson aus lazdebuggerfp, dort nogui gebaut).
  for d in "$LAZBUILD_DIR/components/debuggerintf/lib/$LAZTRIPLE" \
           "$LAZBUILD_DIR/components/lazdebuggers/lazdebuggerintf/lib/$LAZTRIPLE" \
           "$LAZBUILD_DIR/components/lazdebuggers/lazdebuggerfp/lib/$LAZTRIPLE/nogui" \
           "$LAZBUILD_DIR/components/fpdebug/lib/$LAZTRIPLE"; do
    [ -d "$d" ] && EXTRA+=( -Fu"$d" )
  done
fi

# Die Verpackung muss zu den Quellen passen. Die IDE wirft die Versionszeile des
# .lpk beim Einbau raus und unser install_ide.sh tragt sie nach; fehlt das
# Ersetzen, steht am Ende eine Serie von Versionszeilen im selben .lpk (gemessen:
# 0.10 ueber 0.9, 0.8 und 0.7). Ausserdem muss der .lpk dasselbe sagen wie der
# Quelltext, den der Server ausliefert.
LPK="lazagent_mcp.lpk"
if [ -f "$LPK" ]; then
  n=$(grep -cE '^    <Version Value="0[.0-9]*"/>' "$LPK")
  lpkv=$(sed -n 's/^    <Version Value="\(0[.0-9]*\)"\/>$/\1/p' "$LPK" | head -1)
  srcv=$(sed -n "s/^ *MCP_SERVER_VERSION = '\([^']*\)';/\1/p" src/ide/lm.controller.pas | head -1)
  if [ "$n" != "1" ]; then
    echo "FEHLER: $LPK traegt $n Versionszeilen auf Paketebene statt genau einer"
    exit 1
  fi
  if [ "$lpkv" != "$srcv" ]; then
    echo "FEHLER: $LPK sagt $lpkv, der Quelltext sagt $srcv"
    exit 1
  fi
  echo "Verpackung passend: .lpk und Quelltext auf $lpkv"
fi

echo "== Test bauen =="
timeout "$TIMEOUT_BUILD" fpc \
  -Fusrc/core -Fusrc/ide -Fusrc/mcp \
  -Fu"/usr/lib/fpc/$FPCVERSION/units/$LAZTRIPLE/rtl-objpas" \
  -Fu"$LAZUTILS" \
  -Fu"$LAZ/components/codetools/units/$LAZTRIPLE" \
  "${EXTRA[@]}" -FU"$UNITS" -FEbuild tests/test_mcp.lpr > "$LOG" 2>&1
rc=$?
if [ $rc -ne 0 ]; then
  echo "Bauen fehlgeschlagen (rc=$rc). Letzte Zeilen:"
  grep -E "Error|Fatal|Warning" "$LOG" | tail -20
  exit 1
fi
warn=$(grep -cE "Warning|Hint:" "$LOG" || true)
echo "gebaut: $OUT (Warnungen: $warn, Log: $LOG)"

echo
echo "== Tests laufen lassen (${TIMEOUT_RUN}s Grenze) =="
timeout "$TIMEOUT_RUN" "$OUT" --all > build/run_tests.run.log 2>&1
rc=$?
grep -o "<NumberOfRunTests>[0-9]*</NumberOfRunTests>\|<NumberOfErrors>[0-9]*</NumberOfErrors>\|<NumberOfFailures>[0-9]*</NumberOfFailures>" \
  build/run_tests.run.log | sed 's/<[^>]*>//g' | paste -sd' ' - | \
  sed 's/^/Ergebnis: Tests /'
fails=$(grep -o '<Message>[^<]*</Message>' build/run_tests.run.log | sed 's/<[^>]*>//g')
if [ -n "$fails" ]; then
  echo "Fehlertexte:"
  echo "$fails" | sed 's/^/  /'
fi
if [ $rc -eq 0 ]; then
  echo "OK: alle Tests gruen (Log: build/run_tests.run.log)"
else
  echo "FEHLER: Tests nicht gruen (rc=$rc, Log: build/run_tests.run.log)"
fi
exit $rc
