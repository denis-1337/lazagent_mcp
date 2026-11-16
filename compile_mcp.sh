#!/bin/bash
# lazagent_mcp — Compilier-Nachweis fuer alle IDE-abhaengigen Einheiten.
# Baut jede Unit gegen die vorgebauten .ppu-Pfade von Lazarus 4.8.0 (gtk2),
# ohne die IDE zu starten. Exit 0 = alle Einheiten kompilieren.
# Vorbild: compile_ide.sh aus lazagent (dieselbe PPU-Liste).
set -u
cd "$(dirname "$0")"
mkdir -p build/ide

PPU_IDE=(
  -Fu/usr/share/lazarus/4.8.0/components/virtualtreeview/lib/x86_64-linux-gtk2
  -Fu/usr/share/lazarus/4.8.0/components/lclextensions/lib/x86_64-linux-gtk2

  -Fu/usr/share/lazarus/4.8.0/components/anchordocking/design/units/x86_64-linux
  -Fu/usr/share/lazarus/4.8.0/components/anchordocking/design/units/x86_64-linux/gtk2
  -Fu/usr/share/lazarus/4.8.0/components/anchordocking/units/x86_64-linux
  -Fu/usr/share/lazarus/4.8.0/components/anchordocking/units/x86_64-linux/gtk2
  -Fu/usr/share/lazarus/4.8.0/components/buildintf/units/x86_64-linux
  -Fu/usr/share/lazarus/4.8.0/components/cairocanvas/lib/x86_64-linux
  -Fu/usr/share/lazarus/4.8.0/components/cairocanvas/lib/x86_64-linux/gtk2
  -Fu/usr/share/lazarus/4.8.0/components/charactermap/design/lib/x86_64-linux
  -Fu/usr/share/lazarus/4.8.0/components/charactermap/design/lib/x86_64-linux/gtk2
  -Fu/usr/share/lazarus/4.8.0/components/charactermap/lib/x86_64-linux
  -Fu/usr/share/lazarus/4.8.0/components/charactermap/lib/x86_64-linux/gtk2
  -Fu/usr/share/lazarus/4.8.0/components/chmhelp/lhelp/lib/x86_64-linux
  -Fu/usr/share/lazarus/4.8.0/components/chmhelp/packages/help/lib/x86_64-linux
  -Fu/usr/share/lazarus/4.8.0/components/chmhelp/packages/help/lib/x86_64-linux/gtk2
  -Fu/usr/share/lazarus/4.8.0/components/chmhelp/packages/idehelp/lib/x86_64-linux
  -Fu/usr/share/lazarus/4.8.0/components/chmhelp/packages/idehelp/lib/x86_64-linux/gtk2
  -Fu/usr/share/lazarus/4.8.0/components/codetools/units/x86_64-linux
  -Fu/usr/share/lazarus/4.8.0/components/datetimectrls/design/lib/x86_64-linux
  -Fu/usr/share/lazarus/4.8.0/components/datetimectrls/design/lib/x86_64-linux/gtk2
  -Fu/usr/share/lazarus/4.8.0/components/datetimectrls/lib/x86_64-linux
  -Fu/usr/share/lazarus/4.8.0/components/datetimectrls/lib/x86_64-linux/gtk2
  -Fu/usr/share/lazarus/4.8.0/components/debuggerintf/lib/x86_64-linux
  -Fu/usr/share/lazarus/4.8.0/components/dockedformeditor/lib/x86_64-linux
  -Fu/usr/share/lazarus/4.8.0/components/dockedformeditor/lib/x86_64-linux/gtk2
  -Fu/usr/share/lazarus/4.8.0/components/exampleswindow/lib/x86_64-linux
  -Fu/usr/share/lazarus/4.8.0/components/exampleswindow/lib/x86_64-linux/gtk2
  -Fu/usr/share/lazarus/4.8.0/components/externhelp/lib/x86_64-linux
  -Fu/usr/share/lazarus/4.8.0/components/externhelp/lib/x86_64-linux/gtk2
  -Fu/usr/share/lazarus/4.8.0/components/fpcunit/ide/lib/x86_64-linux
  -Fu/usr/share/lazarus/4.8.0/components/fpcunit/ide/lib/x86_64-linux/gtk2
  -Fu/usr/share/lazarus/4.8.0/components/fpcunit/lib/x86_64-linux
  -Fu/usr/share/lazarus/4.8.0/components/fpcunit/lib/x86_64-linux/gtk2
  -Fu/usr/share/lazarus/4.8.0/components/fpcunit/testinsight/lib/x86_64-linux
  -Fu/usr/share/lazarus/4.8.0/components/fpdebug/lib/x86_64-linux
  -Fu/usr/share/lazarus/4.8.0/components/freetype/lib/x86_64-linux
  -Fu/usr/share/lazarus/4.8.0/components/ideintf/units/x86_64-linux
  -Fu/usr/share/lazarus/4.8.0/components/ideintf/units/x86_64-linux/gtk2
  -Fu/usr/share/lazarus/4.8.0/components/instantfpc/lib/x86_64-linux
  -Fu/usr/share/lazarus/4.8.0/components/instantfpc/lib/x86_64-linux/gtk2
  -Fu/usr/share/lazarus/4.8.0/components/jcf2/IdePlugin/lazarus/lib/x86_64-linux
  -Fu/usr/share/lazarus/4.8.0/components/jcf2/IdePlugin/lazarus/lib/x86_64-linux/gtk2
  -Fu/usr/share/lazarus/4.8.0/components/jcf2/lib/x86_64-linux
  -Fu/usr/share/lazarus/4.8.0/components/lazcontrols/design/lib/x86_64-linux
  -Fu/usr/share/lazarus/4.8.0/components/lazcontrols/design/lib/x86_64-linux/gtk2
  -Fu/usr/share/lazarus/4.8.0/components/lazcontrols/lib/x86_64-linux
  -Fu/usr/share/lazarus/4.8.0/components/lazcontrols/lib/x86_64-linux/gtk2
  -Fu/usr/share/lazarus/4.8.0/components/lazdebuggergdbmi/units/x86_64-linux
  -Fu/usr/share/lazarus/4.8.0/components/lazdebuggergdbmi/units/x86_64-linux/gtk2
  -Fu/usr/share/lazarus/4.8.0/components/lazdebuggers/cmdlinedebuggerbase/lib/x86_64-linux
  -Fu/usr/share/lazarus/4.8.0/components/lazdebuggers/cmdlinedebuggerbase/lib/x86_64-linux/gtk2
  -Fu/usr/share/lazarus/4.8.0/components/lazdebuggers/lazdebuggerfp/lib/x86_64-linux
  -Fu/usr/share/lazarus/4.8.0/components/lazdebuggers/lazdebuggerfp/lib/x86_64-linux/gtk2
  -Fu/usr/share/lazarus/4.8.0/components/lazdebuggers/lazdebuggerfplldb/lib/x86_64-linux
  -Fu/usr/share/lazarus/4.8.0/components/lazdebuggers/lazdebuggerfplldb/lib/x86_64-linux/gtk2
  -Fu/usr/share/lazarus/4.8.0/components/lazdebuggers/lazdebuggerintf/lib/x86_64-linux
  -Fu/usr/share/lazarus/4.8.0/components/lazdebuggers/lazdebuggerlldb/lib/x86_64-linux
  -Fu/usr/share/lazarus/4.8.0/components/lazdebuggers/lazdebuggerlldb/lib/x86_64-linux/gtk2
  -Fu/usr/share/lazarus/4.8.0/components/lazedit/lib/x86_64-linux
  -Fu/usr/share/lazarus/4.8.0/components/lazutils/lib/x86_64-linux
  -Fu/usr/share/lazarus/4.8.0/components/leakview/lib/x86_64-linux
  -Fu/usr/share/lazarus/4.8.0/components/leakview/lib/x86_64-linux/gtk2
  -Fu/usr/share/lazarus/4.8.0/components/macroscript/lib/x86_64-linux
  -Fu/usr/share/lazarus/4.8.0/components/memds/lib/x86_64-linux
  -Fu/usr/share/lazarus/4.8.0/components/memds/lib/x86_64-linux/gtk2
  -Fu/usr/share/lazarus/4.8.0/components/mouseandkeyinput/lib/x86_64-linux
  -Fu/usr/share/lazarus/4.8.0/components/mouseandkeyinput/lib/x86_64-linux/gtk2
  -Fu/usr/share/lazarus/4.8.0/components/onlinepackagemanager/lib/x86_64-linux
  -Fu/usr/share/lazarus/4.8.0/components/onlinepackagemanager/lib/x86_64-linux/gtk2
  -Fu/usr/share/lazarus/4.8.0/components/PascalScript/Source/lib/x86_64-linux
  -Fu/usr/share/lazarus/4.8.0/components/printers/design/lib/x86_64-linux
  -Fu/usr/share/lazarus/4.8.0/components/printers/design/lib/x86_64-linux/gtk2
  -Fu/usr/share/lazarus/4.8.0/components/printers/lib/x86_64-linux
  -Fu/usr/share/lazarus/4.8.0/components/printers/lib/x86_64-linux/gtk2
  -Fu/usr/share/lazarus/4.8.0/components/projectgroups/lib/x86_64-linux
  -Fu/usr/share/lazarus/4.8.0/components/projectgroups/lib/x86_64-linux/gtk2
  -Fu/usr/share/lazarus/4.8.0/components/projecttemplates/lib/x86_64-linux
  -Fu/usr/share/lazarus/4.8.0/components/projecttemplates/lib/x86_64-linux/gtk2
  -Fu/usr/share/lazarus/4.8.0/components/rtticontrols/lib/x86_64-linux
  -Fu/usr/share/lazarus/4.8.0/components/rtticontrols/lib/x86_64-linux/gtk2
  -Fu/usr/share/lazarus/4.8.0/components/sdf/lib/x86_64-linux
  -Fu/usr/share/lazarus/4.8.0/components/sdf/lib/x86_64-linux/gtk2
  -Fu/usr/share/lazarus/4.8.0/components/simplewebservergui/lib/x86_64-linux
  -Fu/usr/share/lazarus/4.8.0/components/simplewebservergui/lib/x86_64-linux/gtk2
  -Fu/usr/share/lazarus/4.8.0/components/sqldb/lib/x86_64-linux
  -Fu/usr/share/lazarus/4.8.0/components/sqldb/lib/x86_64-linux/gtk2
  -Fu/usr/share/lazarus/4.8.0/components/synedit/design/units/x86_64-linux
  -Fu/usr/share/lazarus/4.8.0/components/synedit/design/units/x86_64-linux/gtk2
  -Fu/usr/share/lazarus/4.8.0/components/synedit/units/x86_64-linux
  -Fu/usr/share/lazarus/4.8.0/components/synedit/units/x86_64-linux/gtk2
  -Fu/usr/share/lazarus/4.8.0/components/tachart/lib/x86_64-linux
  -Fu/usr/share/lazarus/4.8.0/components/tachart/lib/x86_64-linux/gtk2
  -Fu/usr/share/lazarus/4.8.0/components/tdbf/lib/x86_64-linux
  -Fu/usr/share/lazarus/4.8.0/components/tdbf/lib/x86_64-linux/gtk2
  -Fu/usr/share/lazarus/4.8.0/components/todolist/lib/x86_64-linux
  -Fu/usr/share/lazarus/4.8.0/components/todolist/lib/x86_64-linux/gtk2
  -Fu/usr/share/lazarus/4.8.0/components/turbopower_ipro/design/lib/x86_64-linux
  -Fu/usr/share/lazarus/4.8.0/components/turbopower_ipro/design/lib/x86_64-linux/gtk2
  -Fu/usr/share/lazarus/4.8.0/components/turbopower_ipro/units/x86_64-linux
  -Fu/usr/share/lazarus/4.8.0/components/turbopower_ipro/units/x86_64-linux/gtk2
  -Fu/usr/share/lazarus/4.8.0/ide/packages/ideconfig/lib/x86_64-linux
  -Fu/usr/share/lazarus/4.8.0/ide/packages/ideconfig/lib/x86_64-linux/gtk2
  -Fu/usr/share/lazarus/4.8.0/ide/packages/idedebugger/lib/x86_64-linux
  -Fu/usr/share/lazarus/4.8.0/ide/packages/idedebugger/lib/x86_64-linux/gtk2
  -Fu/usr/share/lazarus/4.8.0/ide/packages/idepackager/lib/x86_64-linux
  -Fu/usr/share/lazarus/4.8.0/ide/packages/idepackager/lib/x86_64-linux/gtk2
  -Fu/usr/share/lazarus/4.8.0/ide/packages/ideproject/lib/x86_64-linux
  -Fu/usr/share/lazarus/4.8.0/ide/packages/ideproject/lib/x86_64-linux/gtk2
  -Fu/usr/share/lazarus/4.8.0/ide/packages/ideutils/lib/x86_64-linux
  -Fu/usr/share/lazarus/4.8.0/ide/packages/ideutils/lib/x86_64-linux/gtk2
  -Fu/usr/share/lazarus/4.8.0/lcl/units/x86_64-linux
  -Fu/usr/share/lazarus/4.8.0/lcl/units/x86_64-linux/gtk2
  -Fu/usr/share/lazarus/4.8.0/packager/units/x86_64-linux
  -Fu/usr/share/lazarus/4.8.0/units/x86_64-linux
  -Fu/usr/share/lazarus/4.8.0/units/x86_64-linux/gtk2
)

# Die IDE-internen Projektobjekte (unit `Project`, `ProjectDefs` aus
# ide/packages/ideproject, und die IDE-Einheiten unter units/) liefert ein
# installiertes Lazarus mit: /usr/share/lazarus/4.8.0/{ide/packages/*/lib,units}/
# x86_64-linux/gtk2 enthaelt die fertigen .ppu. lm.projops braucht sie, weil nur
# sie ein nie gespeichertes Projekt an einen Zielordner binden koennen, ohne den
# Speichern-unter-Dialog zu oeffnen. Standard ist deshalb die Installation; wer
# einen eigenen Lazarus gebaut hat, sagt es mit LAZARUS_BUILD_DIR.
LAZBUILD_DIR="${LAZARUS_BUILD_DIR:-${LAZARUS_DIR:-/usr/share/lazarus/4.8.0}}"
TRI="${LAZTRIPLE:-x86_64-linux}"
IDEPK_UNITS="$LAZBUILD_DIR/ide/packages/ideproject/lib/$TRI/gtk2"
IDE_UNITS="$LAZBUILD_DIR/units/$TRI/gtk2"
if [ -d "$IDEPK_UNITS" ]; then
  for p in ideproject ideutils ideconfig idedebugger idepackager; do
    d="$LAZBUILD_DIR/ide/packages/$p/lib/$TRI/gtk2"
    [ -d "$d" ] && PPU_IDE+=( -Fu"$d" )
  done
  PPU_IDE+=( -Fu"$IDEPK_UNITS" -Fu"$IDE_UNITS" )
  # lm.dbg spricht den IDE-eigenen Debugger-Manager an. Nötig sind die Kopf-
  # Einheiten (DbgIntfDebuggerBase aus components/debuggerintf,
  # LazDebuggerIntfBaseTypes aus components/lazdebuggers/lazdebuggerintf) und
  # die Kette, die das IDE-Paket idedebugger mitbringt
  # (fpdebugconvdebugforjson aus lazdebuggerfp - dort in einem nogui-Zweig
  # gebaut). Alles normale Komponenten-Pakete; die Installation liefert die
  # fertigen .ppu.
  for d in "$LAZBUILD_DIR/components/debuggerintf/lib/$TRI" \
           "$LAZBUILD_DIR/components/lazdebuggers/lazdebuggerintf/lib/$TRI" \
           "$LAZBUILD_DIR/components/lazdebuggers/lazdebuggerfp/lib/$TRI/nogui" \
           "$LAZBUILD_DIR/components/fpdebug/lib/$TRI"; do
    [ -d "$d" ] && PPU_IDE+=( -Fu"$d" )
  done
  # lm.projops schuetzt seinen IDE-internen Teil mit diesem Schalter; ohne ihn
  # baut die Einheit mit einer ehrlichen Absage statt zu fehlen.
  PPU_IDE+=( -dLM_HAS_IDEPROJECT )
  HAS_IDEPROJECT=1
else
  HAS_IDEPROJECT=0
  echo "HINWEIS: kein Lazarus-Bau mit IdePackager-Einheiten gefunden ($IDEPK_UNITS);"
  echo "         lm.projops kann ohne sie nicht gepueft werden."
fi

# Die Sonde (tests/compile_probe.lpr) benutzt jede IDE-abhaengige Unit:
# kompiliert sie, ist die API-Kette gegen Lazarus 4.8.0 dicht.
PROBE=tests/compile_probe.lpr
if [ ! -f "$PROBE" ]; then echo "FEHLER: Sonde fehlt: $PROBE"; exit 1; fi

RC=0
echo "== lazagent_mcp Compilier-Nachweis (nur Compilierung, ohne Bindung) == "

# Stille Fehler, die der Compiler durchlaesst — beide haben schon die IDE
# gestoert, einer hat sie zum Absturz gebracht, einer hat leer geantwortet.
# Stille Fehler, die der Compiler durchlaesst — siehe check_sources.sh.
./check_sources.sh src || exit 1
# rtl-objpas: die Unit System.UITypes (mrNone/mrOk ...) liegt in FPC 3.2.2 dort,
# nicht im rtl-Zweig; ohne diesen Pfad heisst es "Can't find unit".
if timeout "${TIMEOUT_BUILD:-900}" \
   fpc -Cn -Fu/usr/lib/fpc/3.2.2/units/x86_64-linux/rtl-objpas \
       -Fusrc/core -Fusrc/ide -Fusrc/mcp -Fu. \
     "${PPU_IDE[@]}" -FUbuild/ide -FEbuild "$PROBE" > build/compile_mcp.log 2>&1; then
  echo "OK: alle Einheiten kompilieren (build/compile_mcp.log)"
else
  echo "FEHLER: Compilierung (build/compile_mcp.log)"
  grep -E "Fatal:|Error:" build/compile_mcp.log | head -30
  RC=1
fi

# Zweiter Nachweis: dieselben Einheiten ohne die IDE-internen Projektobjekte.
# Eine Installation ohne ide/packages-.ppu oder ein Bau ohne den Schalter muss
# trotzdem durchlaufen - lm.projops sagt dann absage statt zu fehlen.
if [ "${HAS_IDEPROJECT:-0}" = "1" ]; then
  mkdir -p build/ide_plain
  if timeout "${TIMEOUT_BUILD:-900}" \
       fpc -Cn -Fu/usr/lib/fpc/3.2.2/units/x86_64-linux/rtl-objpas \
           -Fusrc/core -Fusrc/ide -Fusrc/mcp -Fu. \
         "${PPU_IDE[@]}" -uLM_HAS_IDEPROJECT -FUbuild/ide_plain -FEbuild \
         "$PROBE" > build/compile_mcp_plain.log 2>&1; then
    echo "OK: derselbe Nachweis ohne die IDE-internen Einheiten (build/compile_mcp_plain.log)"
  else
    echo "FEHLER: Compilierung ohne die IDE-internen Einheiten (build/compile_mcp_plain.log)"
    grep -E "Fatal:|Error:" build/compile_mcp_plain.log | head -30
    RC=1
  fi
fi
exit $RC
