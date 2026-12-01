#!/bin/bash
# lazagent_mcp — check the IDE tools against a running IDE.
# Without an IDE none of what is checked here can be checked: debugger, editors,
# projects. This script opens a small helper program in /tmp, builds it, stops
# it on a line and checks what the debugger tools return over MCP. Afterwards
# the IDE has no project again and the helper project is gone.
#
#   ./run_live_check.sh                    against 127.0.0.1:4571
#   LM_PORT=4572 ./run_live_check.sh       against another port
#   LM_SCRATCH_IDE=1 ./run_live_check.sh   own IDE in an empty store
#
# The own IDE (LM_SCRATCH_IDE) runs in an empty --pcp directory on its own port
# (LM_PORT, default 4599) and is stopped at the end. It needs an X display
# (DISPLAY, default :0) and the IDE program (LM_LAZARUS_BIN, default
# ~/.lazarus/bin/lazarus). Nothing in the user's normal IDE is touched.
set -u
cd "$(dirname "$0")"

IDE_PID=""
XVFB_PID=""
WM_PID=""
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
    echo "the helper IDE ($IDE_PID) ignores SIGTERM - SIGKILL" >&2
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

stop_wm() {
  [ -n "$WM_PID" ] || return 0
  kill -TERM "$WM_PID" 2>/dev/null || true
  sleep 0.5
  kill -0 "$WM_PID" 2>/dev/null && kill -9 "$WM_PID" 2>/dev/null || true
  WM_PID=""
}


PCP="${LAZARUS_CONFIG_DIR:-$HOME/.lazarus}"
SCRATCH="${LM_SCRATCH_IDE:-}"
if [ -n "$SCRATCH" ]; then
  LAZBIN="${LM_LAZARUS_BIN:-$PCP/bin/lazarus}"
  PORT="${LM_PORT:-4599}"
  if [ ! -x "$LAZBIN" ]; then
    echo "no IDE program to start: $LAZBIN"
    echo "build with install_ide.sh; it is then in ~/.lazarus/bin/lazarus"
    exit 2
  fi
  if ss -ltn 2>/dev/null | grep -q ":$PORT "; then
    echo "port $PORT is already taken - the check does not know who answers there"
    exit 2
  fi
  rm -rf "$PCPBASE"
  mkdir -p "$PCPBASE/lazagent_mcp" "$LOGDIR"
  # What the IDE would ask on first start is adopted, not answered: without
  # its settings files the initial setup appears, and nobody can answer it.
  # The settings files come over, and so do the finished package units (lib,
  # packagelinks, packagecache): a Lazarus off the distribution carries no
  # built in package, it loads lazagent_mcp out of those units. Measured on
  # this machine with the ordinary IDE: its log says 'lazagent_mcp 0.14.0 is
  # loaded' and '86 tools are registered', and the units sit in ~/.lazarus/lib.
  # Without them such an IDE starts with no MCP service at all.
  find "$PCP" -maxdepth 1 -type f \
    \( -name '*.xml' -o -name '*.cfg' \) -exec cp {} "$PCPBASE/" \;
  for seededir in lib packagelinks packagecache; do
    if [ -d "$PCP/$seededir" ]; then
      cp -a "$PCP/$seededir" "$PCPBASE/$seededir"
    fi
  done
  if [ ! -f "$PCPBASE/environmentoptions.xml" ]; then
    echo "the store $PCP has no environmentoptions.xml to take the settings from"
    echo "the helper IDE would ask its first-start questions and nobody can"
    echo "answer them. Install first: LAZARUS_CONFIG_DIR=$PCP ./install_ide.sh"
    exit 2
  fi
  # The IDE remembers in environmentoptions.xml with which program it last ran
  # in this store. Taken from another store this path does not fit, and the IDE
  # asks ('Incorrect configuration directory found', ide/main.pp:1320) - a
  # question nobody answers.
  if [ -f "$PCPBASE/environmentoptions.xml" ]; then
    sed -i "s|<LastCalledByLazarusFullPath Value=\"[^\"]*\"/>|<LastCalledByLazarusFullPath Value=\"$LAZBIN\"/>|" \
      "$PCPBASE/environmentoptions.xml"
  fi
  # The IDE compares the version it reads from the store with its own and asks
  # ('Upgrade configuration', lazarus ide/main.pp:1345) when they differ. The
  # store of lazbuild carries no such entry, so the version of the started IDE
  # is entered. The store writes it as attributes of the Version node
  # (<Version Value="112" Lazarus="4.8"/>), and the name of the value is an
  # attribute too (ide/packages/ideconfig/environmentopts.pp:992
  # GetValue('Version/Lazarus')) - a child element is not read.
  VER=$(lazbuild --version 2>/dev/null | grep -o '[0-9]\+\.[0-9]\+' | head -1)
  if [ -n "$VER" ] && [ -f "$PCPBASE/environmentoptions.xml" ]; then
    if grep -q '<Version[^>]*Lazarus=' "$PCPBASE/environmentoptions.xml"; then
      sed -i "s|<Version\([^>]*\)Lazarus=\"[^\"]*\"|<Version\1Lazarus=\"$VER\"|" \
        "$PCPBASE/environmentoptions.xml"
    elif grep -q '<Version ' "$PCPBASE/environmentoptions.xml"; then
      sed -i "s|<Version \([^>]*\)/>|<Version \1 Lazarus=\"$VER\"/>|" \
        "$PCPBASE/environmentoptions.xml"
    else
      sed -i "s|</EnvironmentOptions>|<Version Lazarus=\"$VER\"/></EnvironmentOptions>|" \
        "$PCPBASE/environmentoptions.xml"
    fi
  fi
  printf '{"enabled": true, "autostart": true, "port": %s, "read_only": false, "log_level": "error"}\n' \
    "$PORT" > "$PCPBASE/lazagent_mcp/config.json"
  export LAZAGENT_MCP_LOG="$LOGDIR/mcp.log"
  # The IDE is a program with windows: without a display it does not come up.
  # If the user's display is absent, a separate Xvfb comes up so the check also
  # runs on a machine without a desktop.
  if [ -z "${DISPLAY:-}" ]; then
    if ! command -v Xvfb >/dev/null 2>&1; then
      echo "no display set and no Xvfb on this machine - the check"
      echo "needs one (DISPLAY=:0 ./run_live_check.sh or install Xvfb)"
      exit 2
    fi
    NUM=99
    while [ -e "/tmp/.X${NUM}-lock" ]; do NUM=$((NUM + 1)); done
    Xvfb ":$NUM" -screen 0 1280x1024x24 > "$LOGDIR/xvfb.log" 2>&1 &
    XVFB_PID=$!
    trap 'stop_scratch_ide; stop_wm; stop_xvfb' EXIT INT TERM
    export DISPLAY=":$NUM"
    sleep 2
    echo "own display $DISPLAY (Xvfb, pid $XVFB_PID)"
  fi
  # On an own Xvfb there is no window manager: without one the IDE windows have
  # no title, and question detection (wmctrl -l, titles like "Configure")
  # sees nothing. A light WM is enough; if none exists the check says so
  # instead of silently missing titles.
  if command -v metacity >/dev/null 2>&1; then
    DISPLAY="${DISPLAY:-:0}" setsid metacity --sm-disable \
      > "$LOGDIR/wm.log" 2>&1 &
    WM_PID=$!
  elif command -v openbox >/dev/null 2>&1; then
    DISPLAY="${DISPLAY:-:0}" setsid openbox \
      > "$LOGDIR/wm.log" 2>&1 &
    WM_PID=$!
  elif command -v xfwm4 >/dev/null 2>&1; then
    DISPLAY="${DISPLAY:-:0}" setsid xfwm4 \
      > "$LOGDIR/wm.log" 2>&1 &
    WM_PID=$!
  elif command -v icewm >/dev/null 2>&1; then
    DISPLAY="${DISPLAY:-:0}" setsid icewm \
      > "$LOGDIR/wm.log" 2>&1 &
    WM_PID=$!
  else
    echo "no window manager found (metacity/openbox/xfwm4/icewm) -"
    echo "the IDE window titles remain untitled under Xvfb"
  fi
  if [ -n "$WM_PID" ]; then
    sleep 1
    echo "window manager for the helper display (pid $WM_PID)"
  fi
  echo "helper IDE in $PCPBASE on port $PORT (logs: $LOGDIR, display $DISPLAY)"
  # --skip-checks=All: the store is copied from another installation, so the
  # IDE would inspect and ask for its directories (lazarus
  # ide/packages/ideconfig/idecmdline.pas:80 '--skip-checks='). Measured: the
  # same start without the option sits in the setup dialog forever.
  # A console program of a project that asks for a terminal window needs an X
  # terminal (lazarus components/debuggerintf/fcl-proc331/unix_process.inc:187
  # DetectXterm), and a machine without one answers 'Could not detect
  # X-Terminal program'. The shim only runs the command, so the output stays in
  # the pipes of the IDE and no window is needed. Measured 2026-12-01: the 91
  # checks also pass without it (LM_NO_TERMINAL_SHIM=1) - the projects of the
  # check ask for no window, and debug_run brings a console of its own.
  # LM_NO_TERMINAL_SHIM=1 leaves it out: the check then runs on exactly the
  # terminals the machine really has.
  if [ "${LM_NO_TERMINAL_SHIM:-}" = "1" ]; then
    echo "no terminal shim (LM_NO_TERMINAL_SHIM=1)"
  else
  have_term=0
  # What counts is the program the IDE itself can find, not any terminal on the
  # machine. The run command takes the name held in $TERM (lazarus
  # ide/packages/ideproject/runparamoptions.pas:121), the process layer takes
  # x-terminal-emulator, xterm, aterm, wterm, rxvt, xfce4-terminal and konsole
  # only when DESKTOP_SESSION mentions kde (components/debuggerintf/fcl-proc331/
  # unix_process.inc:153-187). A machine with only konsole and a plain shell
  # ($TERM=xterm-256color) therefore finds nothing, even though a terminal sits
  # in /usr/bin.
  IDE_TERMS=("${TERM:-xterm}" x-terminal-emulator xterm aterm wterm rxvt xfce4-terminal)
  case "$(printf '%s' "${DESKTOP_SESSION:-}" | tr 'A-Z' 'a-z')" in
    *kde*) IDE_TERMS+=(konsole) ;;
  esac
  for t in "${IDE_TERMS[@]}"; do
    command -v "$t" >/dev/null 2>&1 && have_term=1
  done
  if [ "$have_term" != 1 ]; then
    mkdir -p "$LOGDIR/bin"
    cat > "$LOGDIR/bin/x-terminal-emulator" <<'SHIM'
#!/bin/sh
# Only runs what the IDE asked for: the options of a terminal (-title, -geometry,
# -e) are stepped over, the program behind -e becomes the process itself.
while [ $# -gt 0 ]; do
  case "$1" in
    -e|-E) shift; break ;;
    -title|-T|-name|-geometry|-fa|-fs|-bg|-fg) shift 2 2>/dev/null || shift ;;
    -*) shift ;;
    *) break ;;
  esac
done
[ $# -eq 0 ] && exit 1
exec "$@"
SHIM
    chmod +x "$LOGDIR/bin/x-terminal-emulator"
    PATH="$LOGDIR/bin:$PATH"
    export PATH
    echo "terminal shim for the console program of the check ($LOGDIR/bin)"
  fi
  fi
  # LAZARUS_CONFIG_DIR for the IDE: the package takes its settings from this
  # variable before the profile of the IDE (src/ide/lm.config.pas:150). Left as
  # it is in the environment, the helper IDE would read the port of the
  # installation (measured: it then sits on 4571 while the check waits for its
  # own port).
  DISPLAY="${DISPLAY:-:0}" LAZARUS_CONFIG_DIR="$PCPBASE" setsid "$LAZBIN" --pcp="$PCPBASE" --skip-checks=All \
    > "$LOGDIR/ide.log" 2>&1 &
  IDE_PID=$!
  START=$(date +%s)
  trap 'stop_scratch_ide; stop_wm; stop_xvfb' EXIT INT TERM
  # The store from lazbuild names the installed Lazarus. The code tools of an
  # IDE read their sources in the tree of the running binary; a check that
  # starts the rebuilt IDE out of a source tree also has to name that tree -
  # otherwise the units of the LCL have no path and the rename of the designer
  # fails (measured: 'Include-Datei nicht gefunden "lcl_defines.inc"' on the
  # line {$I lclDefines} of lcl/graphics.pp:20).
  # The Lazarus tree of the started binary. A profile keeps the IDE as a link in
  # bin/, so the link must be followed: bin/ is no Lazarus tree, and the compiler
  # then answers "internal error: Access violation ... GETMSG, line 142 of
  # etfpcmsgfilepool.pas" (measured in the container, 2026-11-30).
  LAZREAL=$(readlink -f "$LAZBIN" 2>/dev/null || true)
  [ -n "$LAZREAL" ] || LAZREAL="$LAZBIN"
  LAZHOME=$(dirname "$LAZREAL")
  if [ -f "$PCPBASE/environmentoptions.xml" ] \
     && grep -q '<LazarusDirectory Value=' "$PCPBASE/environmentoptions.xml"; then
    sed -i "s|<LazarusDirectory Value=\"[^\"]*\"|<LazarusDirectory Value=\"$LAZHOME\"|" \
      "$PCPBASE/environmentoptions.xml"
  fi
  # CodeTools needs the FPC sources of the machine. Without them the IDE parses
  # nothing: find_definition answers "no declaration found", hover_info refuses,
  # and a new component name in the designer is refused with 'Include-Datei nicht
  # gefunden "lcl_defines.inc"' in the Codetools messages (measured 0.14.0). The
  # whole designer chain went through as soon as the folder was named in the
  # store, so the store gets the first tree that carries an rtl folder.
  if [ -f "$PCPBASE/environmentoptions.xml" ] \
     && ! grep -q '<FPCSourceDirectory Value=' "$PCPBASE/environmentoptions.xml"; then
    FPCSRC="${LM_FPC_SRC_DIR:-}"
    if [ -z "$FPCSRC" ]; then
      for c in /usr/lib/fpc/src /usr/share/fpcsrc /usr/local/lib/fpc/src \
               /usr/lib/fpc/*/src /usr/local/lib/fpc/*/src; do
        if [ -d "$c/rtl" ]; then FPCSRC="$c"; break; fi
      done
    fi
    if [ -n "$FPCSRC" ]; then
      sed -i "s|</EnvironmentOptions>|<FPCSourceDirectory Value=\"$FPCSRC\"/></EnvironmentOptions>|" \
        "$PCPBASE/environmentoptions.xml"
      echo "FPC sources for the CodeTools of the helper IDE: $FPCSRC"
    else
      echo "no FPC source tree found: find_definition, hover_info and the"
      echo "designer rename of the check will refuse. LM_FPC_SRC_DIR=/path names one."
    fi
  fi
  # Debugger backend: an IDE without a backend runs the program through the
  # process debugger, whose Caption is '(none)' (lazarus
  # ide/packages/idedebugger/processdebugger.pp:234) and whose commands are only
  # run, stop and environment (:215). Nothing then stands still, so no
  # breakpoint, frame or local value of the check can succeed. The shape of the
  # entry follows ide/packages/idedebugger/test/testxmlopts.pas:130.
  # The debugger that comes with Lazarus (fpdebug, registered in
  # components/lazdebuggers/lazdebuggerfp/fpdebugdebugger.pas:5084) is the
  # default: it is what the IDE itself writes when the entry is picked by hand
  # (<Config ConfigName="Default" ConfigClass="TFpDebugDebugger" Active="True"/>),
  # and it needs no program of its own. Measured 0.14.0 with this check: with
  # fpdebug every debugger check answers, while behind the GNU debugger the
  # local values carry no type, the console text stays empty and debug_stop runs
  # into its deadline. LM_DEBUG_BACKEND=gdb switches to the GNU debugger on
  # purpose.
  DEBCLASS='TFpDebugDebugger'; DEBNAME='fpdebug'; DEBPATH=''
  if [ "${LM_DEBUG_BACKEND:-}" = 'gdb' ]; then
    DEBCLASS='TGDBMIDebugger'; DEBNAME='gdb'; DEBPATH=$(command -v gdb 2>/dev/null || true)
    if [ -z "$DEBPATH" ]; then
      echo "LM_DEBUG_BACKEND=gdb asked, but no gdb stands in PATH - the check"
      echo "would run without any debugger; take it back."
      exit 2
    fi
  fi
  DEBCFG="      <Config ConfigName=\"$DEBNAME\" ConfigClass=\"$DEBCLASS\""
  if [ -n "$DEBPATH" ]; then
    DEBCFG="$DEBCFG DebuggerFilename=\"$DEBPATH\""
  fi
  DEBCFG="$DEBCFG Active=\"True\"/>"
  echo "debugger backend of the helper IDE: $DEBNAME"
  DEBF="$PCPBASE/debuggeroptions.xml"
  if [ -f "$DEBF" ] && grep -q 'ConfigClass=' "$DEBF"; then
    :
  elif [ -f "$DEBF" ] && grep -q '<Backends Version="1"/>' "$DEBF"; then
    sed -i "s|<Backends Version=\"1\"/>|<Backends Version=\"1\">$DEBCFG</Backends>|" "$DEBF"
  elif [ -f "$DEBF" ] && grep -q '<Backends Version="1">' "$DEBF"; then
    sed -i "s|</Backends>|$DEBCFG</Backends>|" "$DEBF"
  else
    printf '%s\n' '<?xml version="1.0" encoding="UTF-8"?>' '<CONFIG>' \
      '  <Debugger Version="1">' '    <Backends Version="1">' \
      "$DEBCFG" '    </Backends>' '  </Debugger>' '</CONFIG>' > "$DEBF"
  fi
  up=0
  asked=0
  # A cold profile scans the FPC and Lazarus sources before it comes up; in a
  # container that is minutes (measured: no service after 120 s there). The
  # loop leaves as soon as the port answers, so a high limit costs nothing here.
  for _ in $(seq 1 "${LM_IDE_WAIT_ROUNDS:-150}"); do
    if ss -ltn 2>/dev/null | grep -q ":$PORT "; then up=1; break; fi
    # An IDE that asks something produces no service: its windows name it via
    # the title. A copied store always asks once, "Upgrade configuration"
    # (lazarus ide/main.pp:1345). That question has a default button, so a tool
    # that can press keys answers it; without such a tool, waiting for nothing
    # has no sense and the check stops here.
    if command -v wmctrl >/dev/null 2>&1 || python3 -c 'import Xlib' >/dev/null 2>&1; then
      # What the IDE asks shows in the window title. The question names come
      # from the IDE sources: ide/lazarusidestrconsts.pas:1057
      # lisUpgradeConfiguration 'Upgrade configuration', :6050 the warning about
      # another installation, :5871 'Welcome to Lazarus IDE %s'. wmctrl and
      # xdotool are both optional here: without them python3 answers alone.
      asked_names=$(python3 - "${DISPLAY:-:0}" <<'PY'
import re, sys
try:
    from Xlib import display
except Exception:
    sys.exit(0)
d = display.Display(sys.argv[1])
pat = re.compile(r'configure|konfiguration|wizard|assistent|willkommen|welcome'
                 r'|initial setup|environment|fpc source|directory', re.I)
out = []
def walk(w):
    for c in w.query_tree().children:
        try:
            n = c.get_wm_name() or c.get_wm_class() or ''
        except Exception:
            n = ''
        if pat.search(n):
            out.append(c.id)
        walk(c)
walk(d.screen().root)
print(' '.join(str(i) for i in out))
PY
    )
      if [ -n "${asked_names// /}" ]; then
        if command -v xdotool >/dev/null 2>&1 && [ "$asked" -lt 3 ]; then
          for w in $asked_names; do
            echo "the helper IDE asks (window $w) - pressing Return"
            DISPLAY="${DISPLAY:-:0}" xdotool key --window "$w" Return 2>/dev/null
            asked=$((asked + 1))
          done
        else
          echo "the helper IDE asks something - the window titles:"
          DISPLAY="${DISPLAY:-:0}" wmctrl -l 2>/dev/null | head -4
          echo "its store is not complete; the seeding above should have avoided"
          echo "the question (LM_SCRATCH_PCP=$PCPBASE)"
          exit 2
        fi
      fi
    fi
    sleep 2
  done
  if [ "$up" != 1 ]; then
    echo "the helper IDE brings no MCP service on port $PORT"
    echo "last lines from $LOGDIR/ide.log:"
    tail -12 "$LOGDIR/ide.log" 2>/dev/null
    exit 2
  fi
  echo "helper IDE answers on port $PORT after $(( $(date +%s) - START ))s"
  LM_URL="http://127.0.0.1:$PORT/mcp"
  export LM_URL
fi

if [ -z "${LM_URL:-}" ] && ! pgrep -x lazarus >/dev/null; then
  echo "no Lazarus IDE is running on this machine."
  echo "start: DISPLAY=:0 ~/.lazarus/bin/lazarus --pcp=/home/$USER/.lazarus"
  echo "or leave it alone: LM_SCRATCH_IDE=1 ./run_live_check.sh"
  exit 2
fi
# Does the IDE really run the source from here? The IDE names its own version
# in the initialize answer; if it differs, the binary is older than the source
# and the check measures something other than the repository.
SRCVER=$(sed -n "s/.*MCP_SERVER_VERSION = '\([^']*\)'.*/\1/p" \
  src/ide/lm.controller.pas | head -1)
PROBE_URL="${LM_URL:-http://127.0.0.1:${LM_PORT:-4571}/mcp}"
RUNVER=$(curl -s -m 10 -X POST -H 'Content-Type: application/json' \
  -d '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"live-check","version":"1"}}}' \
  "$PROBE_URL" 2>/dev/null | tr -d '\n ' | sed -n 's/.*"version":"\([^"]*\)".*/\1/p')
if [ -n "$SRCVER" ] && [ -n "$RUNVER" ] && [ "$SRCVER" != "$RUNVER" ]; then
  echo "WARNING: the running IDE reports version $RUNVER, the repository has $SRCVER -" \
       "the IDE binary is older than the source (install_ide.sh adopts it" \
       "into the profile). Reinstall or abort with LM_STRICT_VERSION=1." >&2
  if [ "${LM_STRICT_VERSION:-0}" = "1" ]; then exit 3; fi
fi
LIMIT="${LM_LIVE_TIMEOUT:-900}"
echo "running IDE check with deadline ${LIMIT}s (otherwise nothing remains)"
timeout "$LIMIT" python3 -u tests/live_ide_check.py
rc=$?
if [ $rc -eq 124 ]; then
  echo "ABORTED: the IDE check exceeded ${LIMIT}s - the IDE no longer" \
       "answers (close the helper project, restart the IDE)." >&2
  exit 124
fi
stop_scratch_ide
exit $rc
