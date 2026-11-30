#!/bin/bash
# lazagent_mcp — compile proof for all IDE-dependent units.
# Builds every unit against the prebuilt .ppu files of the installed Lazarus,
# without starting the IDE. Exit 0 = all units compile.
#
# The unit search paths come from lazenv.sh (discovery), not from a written-out
# list: the same Lazarus lives in /usr/share/lazarus/4.8.0 on Debian and in
# /usr/lib/lazarus on Arch, and its prebuilt units are built for gtk2 there,
# for qt5/qt6 here. A fixed list is wrong everywhere but one machine.
set -u
cd "$(dirname "$0")"
mkdir -p build/ide

. ./lazenv.sh
LAZ="$(lm_laz_dir)" || { echo "ERROR: no Lazarus installation found (set LAZARUS_DIR)"; exit 1; }
TRI="$(lm_triple)"
W="$(lm_widgetset)"
FPCU="$(lm_fpc_units)"
FPCV="$(fpc -iV 2>/dev/null || echo 3.2.2)"
[ -n "$FPCU" ] || { echo "ERROR: no FPC unit dir for $TRI (fpc -iV=$(fpc -iV 2>/dev/null))"; exit 1; }

echo "== lazagent_mcp compile proof (compilation only, no linking) =="
echo "Lazarus:   $LAZ ($(lm_laz_version))"
echo "target:    $TRI, widgetset $W"

PPU_IDE=()
while read -r d; do PPU_IDE+=( -Fu"$d" ); done < <(lm_ppu_dirs "$LAZ" "$TRI" "$W")
[ ${#PPU_IDE[@]} -gt 0 ] || { echo "ERROR: no prebuilt .ppu dirs under $LAZ"; exit 1; }

# rtl-objpas: unit System.UITypes (mrNone/mrOk ...) lives there in FPC 3.2.2,
# not in the rtl branch; without this path it says "Can't find unit".
BASE=(-Cn -Fu"$FPCU/rtl-objpas" -Fusrc/core -Fusrc/ide -Fusrc/mcp -Fu.)

# The IDE-internal project objects (unit `Project`, `ProjectDefs` from
# ide/packages/ideproject, and the IDE units under units/) are supplied by an
# installed Lazarus: {ide/packages/*/lib,units}/<triple>/<widget> holds the
# finished .ppu files. lm.projops needs them because only those units can bind
# a never-saved project to a target directory without opening the save-as
# dialog. The installation is the default; a custom Lazarus build is selected
# with LAZARUS_BUILD_DIR.
LAZBUILD_DIR="${LAZARUS_BUILD_DIR:-$LAZ}"
IDEPK_UNITS="$LAZBUILD_DIR/ide/packages/ideproject/lib/$TRI/$W"
IDE_UNITS="$LAZBUILD_DIR/units/$TRI/$W"
if [ ! -d "$IDEPK_UNITS" ] && [ -d "$LAZBUILD_DIR/ide/packages/ideproject/lib/$TRI" ]; then
  # some installations keep these units without a widget subdirectory
  IDEPK_UNITS="$LAZBUILD_DIR/ide/packages/ideproject/lib/$TRI"
  IDE_UNITS="$LAZBUILD_DIR/units/$TRI"
fi
if [ -d "$IDEPK_UNITS" ]; then
  for p in ideproject ideutils ideconfig idedebugger idepackager; do
    for d in "$LAZBUILD_DIR/ide/packages/$p/lib/$TRI/$W" "$LAZBUILD_DIR/ide/packages/$p/lib/$TRI"; do
      [ -d "$d" ] && PPU_IDE+=( -Fu"$d" )
    done
  done
  PPU_IDE+=( -Fu"$IDEPK_UNITS" -Fu"$IDE_UNITS" )
  # lm.dbg talks to the IDE's own debugger manager. The head units are needed
  # (DbgIntfDebuggerBase from components/debuggerintf,
  # LazDebuggerIntfBaseTypes from components/lazdebuggers/lazdebuggerintf) and
  # the chain supplied by the IDE package idedebugger
  # (fpdebugconvdebugforjson from lazdebuggerfp - built there in a nogui branch).
  # These are normal component packages; the installation supplies the finished
  # .ppu files.
  for d in "$LAZBUILD_DIR/components/debuggerintf/lib/$TRI" \
           "$LAZBUILD_DIR/components/lazdebuggers/lazdebuggerintf/lib/$TRI" \
           "$LAZBUILD_DIR/components/lazdebuggers/lazdebuggerfp/lib/$TRI/nogui" \
           "$LAZBUILD_DIR/components/lazdebuggers/lazdebuggerfp/lib/$TRI/$W" \
           "$LAZBUILD_DIR/components/fpdebug/lib/$TRI"; do
    [ -d "$d" ] && PPU_IDE+=( -Fu"$d" )
  done
  # lm.projops guards its IDE-internal part with this switch; without it the
  # unit builds with an honest refusal instead of missing.
  PPU_IDE+=( -dLM_HAS_IDEPROJECT )
  HAS_IDEPROJECT=1
else
  HAS_IDEPROJECT=0
  echo "NOTE: no Lazarus build with IdePackager units found ($IDEPK_UNITS);"
  echo "      lm.projops cannot be checked without them."
fi

# The probe (tests/compile_probe.lpr) uses every IDE-dependent unit:
# if it compiles, the API chain of this Lazarus is closed.
PROBE=tests/compile_probe.lpr
if [ ! -f "$PROBE" ]; then echo "ERROR: probe missing: $PROBE"; exit 1; fi

RC=0

# Silent errors that the compiler lets through — both have already disturbed
# the IDE, one crashed it, one answered empty. See check_sources.sh.
./check_sources.sh src || exit 1

if timeout "${TIMEOUT_BUILD:-900}" \
   fpc "${BASE[@]}" "${PPU_IDE[@]}" -FUbuild/ide -FEbuild "$PROBE" > build/compile_mcp.log 2>&1; then
  echo "OK: all units compile (build/compile_mcp.log)"
else
  echo "ERROR: compilation (build/compile_mcp.log)"
  grep -E "Fatal:|Error:" build/compile_mcp.log | head -30
  RC=1
fi

# Second proof: the same units without the IDE-internal project objects.
# An installation without ide/packages .ppu or a build without the switch must
# still run - lm.projops then says refusal instead of missing. -u comes last,
# so it undoes the -dLM_HAS_IDEPROJECT from the list above.
if [ "${HAS_IDEPROJECT:-0}" = "1" ]; then
  mkdir -p build/ide_plain
  if timeout "${TIMEOUT_BUILD:-900}" \
       fpc "${BASE[@]}" "${PPU_IDE[@]}" -uLM_HAS_IDEPROJECT -FUbuild/ide_plain -FEbuild \
       "$PROBE" > build/compile_mcp_plain.log 2>&1; then
    echo "OK: same proof without the IDE-internal units (build/compile_mcp_plain.log)"
  else
    echo "ERROR: compilation without the IDE-internal units (build/compile_mcp_plain.log)"
    grep -E "Fatal:|Error:" build/compile_mcp_plain.log | head -30
    RC=1
  fi
fi
exit $RC
