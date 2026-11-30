#!/bin/bash
# lazagent_mcp — install into the user's IDE profile (Linux).
# Design-time packages are built into the IDE binary: lazbuild attaches the
# package to the profile and rebuilds the IDE binary. The system Lazarus under
# /usr/share/lazarus remains unchanged; the new binary lives in the profile.
set -eu
cd "$(dirname "$0")"
. ./lazenv.sh

PCP="${LAZARUS_CONFIG_DIR:-$HOME/.lazarus}"
# The widgetset of this installation (lazbuild default is gtk2, but Arch and
# friends build their IDE and its prebuilt units for qt5/qt6). Without --ws the
# IDE rebuild looks for gtk2 units that are not there.
WS="${LM_WIDGETSET:-$(lm_widgetset)}"

PCP="${LAZARUS_CONFIG_DIR:-$HOME/.lazarus}"
# Lazarus sources: the system Lazarus under /usr/share/lazarus is not writable.
# If you have your own source directory (or a copy like the test run), set
# LAZARUS_DIR here. Without it lazbuild builds the IDE binary of the Lazarus it
# belongs to.
LDIR=()
if [ -n "${LAZARUS_DIR:-}" ]; then LDIR=(--lazarusdir="$LAZARUS_DIR"); fi
PKG="$PWD/lazagent_mcp.lpk"

echo "== lazagent_mcp installation =="
echo "Profile (PCP): $PCP"
echo "Package:       $PKG"
echo "Widgetset:     $WS"
[ ${#LDIR[@]} -gt 0 ] && echo "Lazarus sources: $LAZARUS_DIR"
echo "Warning: the IDE binary is rebuilt (this takes several minutes)."
if [ "${1:-}" != "--yes" ]; then
  read -p "Continue? [y/N] " ans
  [ "${ans:-}" = "y" ] || { echo aborted; exit 1; }
fi

if [ -d "$PCP" ]; then
  cp -a "$PCP" "$PCP.bak" 2>/dev/null || true
  echo "Profile backup: $PCP.bak"
fi

# Remove compilates from the source directories (otherwise lazbuild complains)
find src lib \( -name "*.ppu" -o -name "*.o" -o -name "*.compiled" \) -delete 2>/dev/null || true

TIMEOUT_BUILD="${TIMEOUT_BUILD:-1500}"
# No build may run forever: a prompt or a hung compiler would otherwise leave
# the IDE in an unfinished state.
timeout "$TIMEOUT_BUILD" lazbuild --pcp="$PCP" "${LDIR[@]}" --ws="$WS" --add-package "$PKG" || {
  rc=$?; echo "ABORTED: package attachment after ${TIMEOUT_BUILD}s (rc=$rc)" >&2; exit $rc; }
timeout "$TIMEOUT_BUILD" lazbuild --pcp="$PCP" "${LDIR[@]}" --ws="$WS" --build-ide= || {
  rc=$?; echo "ABORTED: IDE build after ${TIMEOUT_BUILD}s (rc=$rc)" >&2; exit $rc; }

echo
echo "== done =="
# lazbuild places the newly built IDE binary where the Lazarus sources live,
# not in the profile. Measure instead of guessing:
BIN=""
for c in "${LAZARUS_DIR:-/nonexistent}/lazarus" "$PCP/bin/lazarus"          "$(dirname "$(readlink -f "$(command -v lazbuild)")")/../../lazarus"; do
  if [ -x "$c" ]; then BIN="$c"; break; fi
done
if [ -n "$BIN" ]; then
  echo "Built IDE binary:             $BIN"
  # The profile knows only its own binary under $PCP/bin. If an older piece
  # remains there, the IDE runs without the package just built and reports,
  # for example, an old version. Take it over instead of hoping. On a first
  # install the directory does not even exist - then the printed start command
  # points to nothing (measured on Arch: nothing was adopted because
  # ~/.lazarus/bin was absent). A link is enough and stays honest about where
  # the binary really lives.
  if [ "$BIN" != "$PCP/bin/lazarus" ]; then
    mkdir -p "$PCP/bin"
    if ! { [ -f "$PCP/bin/lazarus" ] && cmp -s "$BIN" "$PCP/bin/lazarus"; } then
      ln -sf "$BIN" "$PCP/bin/lazarus" &&
        echo "IDE binary linked:            $PCP/bin/lazarus -> $BIN"
    fi
  fi
  echo "Start Lazarus from now on with: $PCP/bin/lazarus --pcp=$PCP"
else
  echo "Start Lazarus from now on with: $PCP/bin/lazarus"
fi
# The IDE rewrites lazagent_mcp.lpk during installation and drops the version
# line. Track it instead of mourning it: the version comes from the package file,
# so it cannot drift from the source.
PKG_VERSION="$(sed -n 's/.*<Version Value="\([0-9.]*\)".*/\1/p' lazagent_mcp.lpk | head -1)"
LPK="lazagent_mcp.lpk"
if [ -f "$LPK" ] && grep -q '<Author Value=' "$LPK"; then
  # Keep exactly one version line. The IDE throws it out during installation;
  # blindly adding it every round stacks a series on top of each other
  # (measured: 0.10 over 0.9, 0.8 and 0.7 in the same lpk). Remove first, then
  # add exactly one.
  sed -i "/^    <Version Value=\"0\./d" "$LPK"
  sed -i "/<Author Value=/a\\    <Version Value=\"$PKG_VERSION\"/>" "$LPK"
  echo "Package version in $LPK:      $PKG_VERSION ($(grep -c '^    <Version Value="0' "$LPK") package-level line)"
fi
echo "Settings:                      $PCP/lazagent_mcp/config.json"
echo "Uninstall:                     ./uninstall_ide.sh (profile backup $PCP.bak)"
echo "(The desktop launcher often still points to the system Lazarus without the package.)"
echo "The MCP service then listens on http://127.0.0.1:4571/mcp"
echo "Settings: Extras -> Options -> Environment -> lazagent_mcp"
echo "Check:         ./smoke_mcp.sh   (against the running IDE service)"
