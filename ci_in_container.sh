#!/bin/bash
# lazagent_mcp — one script that runs the whole Linux chain in a clean
# environment. It is what CI calls and what a release rehearsal calls locally
# (docker run --rm -v "$PWD":/work lazagent-mcp-ci ./ci_in_container.sh).
#
#   WITH_IDE=1 also installs the package into a throw-away IDE profile and
#   checks the IDE tools against a running IDE on Xvfb. That part needs the
#   Lazarus sources to be writable (a distro install is not), so they are
#   copied first. It is the slowest part (a few minutes) and stays optional.
set -u
cd "$(dirname "$0")"
fails=0
step() {
  local name="$1"; shift
  echo
  echo "=================================================="
  echo "== $name"
  echo "=================================================="
  if "$@"; then
    echo "-- $name: ok"
  else
    rc=$?
    echo "-- $name: FAILED (rc=$rc)"
    fails=$((fails + 1))
  fi
}

echo "== environment =="
./lazenv.sh || { echo "no Lazarus found"; exit 1; }
echo "fpc:     $(fpc -iV)  $(fpc -iTP)-$(fpc -iTO)"
echo "kernel:  $(uname -a)"

step "source checks"      ./check_sources.sh src
step "unit compile"       ./compile_mcp.sh
step "unit tests"         ./run_tests.sh
step "http and protocol"  ./run_e2e.sh

if [ "${WITH_IDE:-}" = "1" ]; then
  LAZ="$(./lazenv.sh | awk '/^LazarusDir:/{print $2}')"
  SRCS="${LM_CI_LAZ_SRC:-/root/lazsrc}"
  if [ ! -d "$SRCS" ]; then
    echo "== copying Lazarus sources $LAZ -> $SRCS (must be writable) =="
    cp -a "$LAZ" "$SRCS"
  fi
  # A fresh profile does not know the Lazarus directory, so pass it
  step "package build (lazbuild)" lazbuild --pcp=/root/lazconfig --lazarusdir="$LAZ" --ws="${LM_WIDGETSET:-$(lm_widgetset)}" lazagent_mcp.lpk
  if command -v Xvfb >/dev/null 2>&1; then
    step "IDE install" env LAZARUS_DIR="$SRCS" LAZARUS_CONFIG_DIR=/root/lazconfig \
      TIMEOUT_BUILD=2400 ./install_ide.sh --yes
    # A window manager is needed for the IDE window titles; Xvfb alone has none.
    step "IDE live check" env LM_SCRATCH_IDE=1 LM_LAZARUS_BIN=/root/lazconfig/bin/lazarus \
      LM_SCRATCH_PCP=/tmp/lm_pcp_ci LM_SCRATCH_LOG_DIR=/tmp/lm_log_ci LM_PORT=4599 \
      DISPLAY= \
      ./run_live_check.sh
  else
    echo "-- IDE live check: skipped (no Xvfb)"
  fi
fi

echo
if [ "$fails" = 0 ]; then
  echo "OK: everything green in the container"
else
  echo "FAIL: $fails step(s) failed - see the log above"
fi
exit "$fails"
