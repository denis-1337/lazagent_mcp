#!/bin/bash
# lazagent_mcp — headless tests (no IDE, no display).
# Builds tests/test_mcp.lpr and runs the fpcunit suites:
# protocol framing, initialize, origin/access, tool schemas,
# tool calls and refusal of a main-thread handoff.
# No IDE build and no IDE window: the IDE API units are compiled but no IDE
# function is called.
set -u
cd "$(dirname "$0")"

. ./lazenv.sh
LAZ="$(lm_laz_dir)" || { echo "Error: no Lazarus installation found (set LAZARUS_DIR)"; exit 2; }
FPCTARGET="$(fpc -iTP 2>/dev/null || echo x86_64)"
FPCVERSION="$(fpc -iV 2>/dev/null || echo 3.2.2)"
# The target folder used by FPC and Lazarus is CPU-OS (e.g. x86_64-linux).
# "fpc -iTP" alone returns only the CPU part — the following paths were
# silently wrong with it (the find-location tests needed CodeTools from
# components/codetools/units/x86_64-linux).
LAZTRIPLE="$(lm_triple)"
WIDGET="$(lm_widgetset)"
FPCUNITS="$(lm_fpc_units)"
LAZUTILS="$LAZ/components/lazutils/lib/$LAZTRIPLE"
TIMEOUT_BUILD="${TIMEOUT_BUILD:-240}"
TIMEOUT_RUN="${TIMEOUT_RUN:-180}"

# Silent errors first: they would otherwise reach the tests as strange empty
# answers.
./check_sources.sh src || exit 1

OUT="build/test_mcp"
UNITS="build/units_tests"
LOG="build/run_tests.build.log"

if [ ! -d "$LAZUTILS" ]; then
  echo "Error: prebuilt Lazarus units not found: $LAZUTILS"
  echo "Set LAZARUS_SOURCE_DIR to the Lazarus source (e.g. /usr/share/lazarus/4.8.0)."
  exit 2
fi
mkdir -p "$UNITS"

# lm.projops (via lm.tools.ide) reaches IDE-internal project objects. The
# finished .ppu files for it lie in every Lazarus installation under
# ide/packages/*/lib/<triple>/<widget> and units/<triple>/<widget>, so $LAZ is
# the answer; LAZARUS_BUILD_DIR points to an own build.
LAZBUILD_DIR="${LAZARUS_BUILD_DIR:-$LAZ}"
IDEPK_UNITS="$LAZBUILD_DIR/ide/packages/ideproject/lib/$LAZTRIPLE/$WIDGET"
IDE_UNITS="$LAZBUILD_DIR/units/$LAZTRIPLE/$WIDGET"
if [ ! -d "$IDEPK_UNITS" ] && [ -d "$LAZBUILD_DIR/ide/packages/ideproject/lib/$LAZTRIPLE" ]; then
  IDEPK_UNITS="$LAZBUILD_DIR/ide/packages/ideproject/lib/$LAZTRIPLE"
  IDE_UNITS="$LAZBUILD_DIR/units/$LAZTRIPLE"
fi
EXTRA=()
if [ -d "$IDEPK_UNITS" ]; then
  EXTRA=( -Fu"$IDEPK_UNITS" -Fu"$IDE_UNITS" -dLM_HAS_IDEPROJECT )
  for p in ideproject ideutils ideconfig idedebugger idepackager; do
    for d in "$LAZBUILD_DIR/ide/packages/$p/lib/$LAZTRIPLE/$WIDGET" \
             "$LAZBUILD_DIR/ide/packages/$p/lib/$LAZTRIPLE"; do
      [ -d "$d" ] && EXTRA+=( -Fu"$d" )
    done
  done
  # lm.dbg talks to the IDE's own debugger manager. Its header units
  # (DbgIntfDebuggerBase, LazDebuggerIntfBaseTypes) are normal component
  # packages; the finished .ppu files lie in the installation under
  # components/debuggerintf/lib/<triple> and components/lazdebuggers/
  # lazdebuggerintf/lib/<triple>.
  # lm.dbg: the debugger header units plus the chain that idedebugger brings
  # (fpdebugconvdebugforjson from lazdebuggerfp, built nogui there).
  for d in "$LAZBUILD_DIR/components/debuggerintf/lib/$LAZTRIPLE" \
           "$LAZBUILD_DIR/components/lazdebuggers/lazdebuggerintf/lib/$LAZTRIPLE" \
           "$LAZBUILD_DIR/components/lazdebuggers/lazdebuggerfp/lib/$LAZTRIPLE/nogui" \
           "$LAZBUILD_DIR/components/lazdebuggers/lazdebuggerfp/lib/$LAZTRIPLE/$WIDGET" \
           "$LAZBUILD_DIR/components/fpdebug/lib/$LAZTRIPLE"; do
    [ -d "$d" ] && EXTRA+=( -Fu"$d" )
  done
fi

# Every other prebuilt unit of this installation (LCL, CodeTools, lazutils,
# the component packages) comes from the discovered list — a written-out path
# list is wrong on any distribution but the one it was written for.
while read -r d; do EXTRA+=( -Fu"$d" ); done < <(lm_ppu_dirs "$LAZ" "$LAZTRIPLE" "$WIDGET")

# The package must match the sources. The IDE drops the version line of the
# .lpk when installing and our install_ide.sh restores it; if replacement is
# missing, a series of version lines ends up in the same .lpk (measured:
# 0.10 over 0.9, 0.8 and 0.7). The .lpk must also say the same as the source
# the server delivers.
LPK="lazagent_mcp.lpk"
if [ -f "$LPK" ]; then
  n=$(grep -cE '^    <Version Value="0[.0-9]*"/>' "$LPK")
  lpkv=$(sed -n 's/^    <Version Value="\(0[.0-9]*\)"\/>$/\1/p' "$LPK" | head -1)
  srcv=$(sed -n "s/^ *MCP_SERVER_VERSION = '\([^']*\)';/\1/p" src/ide/lm.controller.pas | head -1)
  if [ "$n" != "1" ]; then
    echo "ERROR: $LPK carries $n package-level version lines instead of exactly one"
    exit 1
  fi
  if [ "$lpkv" != "$srcv" ]; then
    echo "ERROR: $LPK says $lpkv, the source says $srcv"
    exit 1
  fi
  echo "Package matches: .lpk and source on $lpkv"
fi

echo "== Build tests =="
timeout "$TIMEOUT_BUILD" fpc \
  -Fusrc/core -Fusrc/ide -Fusrc/mcp \
  -Fu"$FPCUNITS/rtl-objpas" \
  -Fu"$LAZUTILS" \
  "${EXTRA[@]}" -FU"$UNITS" -FEbuild tests/test_mcp.lpr > "$LOG" 2>&1
rc=$?
if [ $rc -ne 0 ]; then
  echo "Build failed (rc=$rc). Last lines:"
  grep -E "Error|Fatal|Warning" "$LOG" | tail -20
  exit 1
fi
warn=$(grep -cE "Warning|Hint:" "$LOG" || true)
echo "built: $OUT (warnings: $warn, log: $LOG)"

echo
echo "== Run tests (${TIMEOUT_RUN}s limit) =="
# The tests scaffold a gui project and build it with lazbuild. lazbuild's own
# default widgetset is gtk2 even on installations that prebuild qt5/qt6 only,
# so the test pins the widgetset of THIS installation instead (project_create
# argument "widgetset", see lazenv.sh).
export LM_WIDGETSET="${LM_WIDGETSET:-$WIDGET}"
# The scaffold tests build their fixtures with lazbuild, and a fresh profile
# does not know the Lazarus directory (CI container: `Invalid Lazarus directory
# ""`). Tell the tests where it is.
export LM_LAZARUS_DIR="${LM_LAZARUS_DIR:-$LAZ}"
echo "widgetset for scaffold tests: $LM_WIDGETSET"
timeout "$TIMEOUT_RUN" "$OUT" --all > build/run_tests.run.log 2>&1
rc=$?
grep -o "<NumberOfRunTests>[0-9]*</NumberOfRunTests>\|<NumberOfErrors>[0-9]*</NumberOfErrors>\|<NumberOfFailures>[0-9]*</NumberOfFailures>" \
  build/run_tests.run.log | sed 's/<[^>]*>//g' | paste -sd' ' - | \
  sed 's/^/Result: tests /'
fails=$(grep -o '<Message>[^<]*</Message>' build/run_tests.run.log | sed 's/<[^>]*>//g')
if [ -n "$fails" ]; then
  echo "Error messages:"
  echo "$fails" | sed 's/^/  /'
fi
if [ $rc -eq 0 ]; then
  echo "OK: all tests green (log: build/run_tests.run.log)"
else
  echo "ERROR: tests not green (rc=$rc, log: build/run_tests.run.log)"
fi
exit $rc
