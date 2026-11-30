#!/bin/sh
# lazenv.sh — one place that answers "where is FPC, where is Lazarus, which
# widgetset does this installation ship". Every script here sources it.
#
# Why: the first version of these scripts carried a hand-written list of
# 130 absolute paths (/usr/share/lazarus/4.8.0/.../x86_64-linux/gtk2). That
# list is true for exactly one distribution. On an Arch/CachyOS installation
# the same Lazarus 4.8 lives in /usr/lib/lazarus and its prebuilt units are
# built for qt5/qt6 instead of gtk2 — every path in the list is then wrong and
# the compiler reports "Can't find unit LazFileUtils" although everything is
# installed. Discovery instead of a list is what makes the build work on Debian,
# Arch and in CI (see .github/workflows).
#
# Usage:
#   . ./lazenv.sh          (source it from a bash script)
#   ./lazenv.sh            (print what was found — useful in CI logs)
#
# Overrides (environment):
#   LAZARUS_DIR | LAZARUS_SOURCE_DIR   Lazarus installation that has its sources
#   LM_WIDGETSET                       gtk2 | qt2 | qt5 | qt6 | carbon | nogui
#   LAZTRIPLE                          e.g. x86_64-linux
#   LM_LAZ_BUILD_DIR                   dir with an own Lazarus build (its .ppu)

lm_laz_dir() {
  # The installation that owns the lazbuild we are using, with a few common
  # fallbacks. $LAZARUS_DIR wins, so a source copy stays possible.
  if [ -n "${LAZARUS_DIR:-}" ]; then echo "$LAZARUS_DIR"; return 0; fi
  if [ -n "${LAZARUS_SOURCE_DIR:-}" ]; then echo "$LAZARUS_SOURCE_DIR"; return 0; fi
  if [ -n "${LM_LAZ_BUILD_DIR:-}" ]; then echo "$LM_LAZ_BUILD_DIR"; return 0; fi
  lb="$(command -v lazbuild 2>/dev/null)"
  if [ -n "$lb" ]; then
    d="$(dirname "$(readlink -f "$lb" 2>/dev/null || echo "$lb")")"
    [ -f "$d/package.lrs" ] || [ -d "$d/components" ] || [ -d "$d/lcl" ] || {
      # some packaging styles keep lazbuild in /usr/bin and the tree elsewhere
      for c in /usr/lib/lazarus /usr/share/lazarus "$d/../lazarus"; do
        [ -d "$c/components" ] && { d="$c"; break; }
      done
    }
    if [ -d "$d/components" ] || [ -d "$d/lcl" ]; then echo "$d"; return 0; fi
  fi
  # distribution layouts with a version directory: /usr/share/lazarus/4.8.0
  for c in /usr/lib/lazarus/*/ /usr/share/lazarus/*/ /usr/local/share/lazarus/*/; do
    [ -d "${c}components" ] && { echo "${c%/}"; return 0; }
  done
  return 1
}

lm_laz_version() {
  lazbuild --version 2>/dev/null | head -1 | tr -d '\r'
}

lm_triple() {
  if [ -n "${LAZTRIPLE:-}" ]; then echo "$LAZTRIPLE"; return 0; fi
  cpu="$(fpc -iTP 2>/dev/null || echo x86_64)"
  os="$(fpc -iTO 2>/dev/null || echo linux)"
  echo "$cpu-$os"
}

lm_fpc_units() {
  v="$(fpc -iV 2>/dev/null || echo '')"
  for d in /usr/lib/fpc/${v}/units/$(lm_triple) /usr/local/lib/fpc/${v}/units/$(lm_triple) \
           /usr/lib64/fpc/${v}/units/$(lm_triple); do
    [ -d "$d" ] && { echo "$d"; return 0; }
  done
  return 1
}

lm_widgetset() {
  # The widgetset of the installed IDE. Prebuilt .ppu files exist per widgetset
  # (units/x86_64-linux/qt6, .../gtk2, ...); mixing them gives unit-version
  # errors, so exactly one is chosen. ldd on the IDE binary tells the truth.
  if [ -n "${LM_WIDGETSET:-}" ]; then echo "$LM_WIDGETSET"; return 0; fi
  bin="$(readlink -f "$(command -v lazarus 2>/dev/null)" 2>/dev/null || echo '')"
  if [ -n "$bin" ] && [ -f "$bin" ]; then
    if ldd "$bin" 2>/dev/null | grep -q 'libQt6Pas'; then echo qt6; return 0; fi
    if ldd "$bin" 2>/dev/null | grep -q 'libQt5Pas'; then echo qt5; return 0; fi
    if ldd "$bin" 2>/dev/null | grep -q 'libgtk'; then echo gtk2; return 0; fi
  fi
  # no binary (lazbuild-only install): take the richest widgetset that exists
  laz="$(lm_laz_dir)"; tri="$(lm_triple)"; best=""; bestn=-1
  for w in qt6 qt5 qt2 gtk2 gtk3 carbon nogui win32; do
    n=$(find "$laz/units/$tri/$w" -name '*.ppu' 2>/dev/null | wc -l)
    [ "$n" -gt "$bestn" ] && { bestn=$n; best=$w; }
  done
  [ -n "$best" ] && { echo "$best"; return 0; }
  echo nogui
}

lm_ppu_dirs() {
  # All prebuilt unit directories of this installation, one per line.
  # Only directories that actually hold .ppu files are reported, so the -Fu
  # list stays short and no "unit not found" is masked by an empty directory.
  laz="$1"; tri="$2"; w="$3"
  for base in components ide/packages packager/units lcl/units units; do
    [ -d "$laz/$base" ] || continue
    # two layouts exist for the same thing:
    #   Debian: .../lib/x86_64-linux (common) + .../lib/x86_64-linux/gtk2 (widget)
    #   Arch:   .../lib/x86_64-linux (common) + .../lib/x86_64-linux/qt6 (widget)
    #           and for some packages .../lib/x86_64-linux-qt6 (suffixed)
    find "$laz/$base" -maxdepth 5 -type d \( -name "$tri" -o -name "$tri-$w" \) 2>/dev/null
  done | while read -r d; do
    ls "$d"/*.ppu > /dev/null 2>&1 && echo "$d"
    [ -d "$d/$w" ] && ls "$d/$w"/*.ppu > /dev/null 2>&1 && echo "$d/$w"
  done | sort -u
}

if [ "${BASH_SOURCE:-$0}" = "$0" ]; then
  # executed, not sourced: report the findings (this is what CI prints)
  laz="$(lm_laz_dir)" || { echo "no Lazarus installation found"; exit 1; }
  tri="$(lm_triple)"; w="$(lm_widgetset)"
  echo "LazarusDir:  $laz"
  echo "version:     $(lm_laz_version)"
  echo "triple:      $tri"
  echo "widgetset:   $w"
  echo "fpc units:   $(lm_fpc_units)"
  echo "ppu dirs:    $(lm_ppu_dirs "$laz" "$tri" "$w" | wc -l)"
  exit 0
fi
