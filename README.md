# lazagent_mcp — your running Lazarus IDE, as an MCP service

[![build](https://github.com/denis-1337/lazagent_mcp/actions/workflows/build.yml/badge.svg)](https://github.com/denis-1337/lazagent_mcp/actions/workflows/build.yml)
[![release](https://img.shields.io/github/v/release/denis-1337/lazagent_mcp?label=release)](https://github.com/denis-1337/lazagent_mcp/releases)
[![license](https://img.shields.io/badge/license-Apache--2.0-blue)](LICENSE)

[**English**](README.md) · [**Deutsch**](README.de.md)

A design-time package for the Lazarus IDE. It starts an MCP server (Streamable
HTTP) inside the IDE process at `http://127.0.0.1:4571/mcp`, and an agent — pi,
Codex, Claude, any MCP client — drives the IDE that is sitting in front of you:
it builds, reads the real compiler messages, works in the open editors, asks
CodeTools for definitions and usages, sets breakpoints and steps, changes the
form designer, and answers with what actually happened.

You keep writing the code. The IDE stops being the place where a human has to
click, compile, and read error lists by hand.

## What an agent gets

* **The real build**: `build_project`, `build_status`, `build_messages` —
  severity, file, line, column, and the CodeTools view separately.
* **The full debugger**: breakpoints, run, pause, step into/over/out, call
  stack, registers (also as hex), locals with types, evaluate expressions, set
  a value, threads, attach to a running pid, a console it can read and write.
* **The code tools, not a regex**: `find_definition`, `find_usages`,
  `hover_info`, `rename_symbol` — the same engine the IDE uses, and it reports
  which method it took.
* **The form designer**: add a control, set and read a property, select,
  delete, undo, redo — on the live form, not on `.lfm` text.
* **The editor as it stands**: open files, read and replace text, jump to a
  line, list and close buffers, revert an unsaved buffer.
* **Projects and options**: create a project from a template, change build
  modes, compiler options, unit output paths, run parameters.
* **Programs outside the IDE too**: `run_program` with a deadline, and
  persistent process sessions (`process_start`, `process_send`, `process_read`)
  so a REPL-like program keeps its state between calls.
* **The IDE itself**: window list, close a dialog, show the form designer,
  run an IDE command, read the IDE log — and every answer says what it did, so
  a wrong path is visible instead of silent.

## With and without

| | agent on text alone | agent with lazagent_mcp |
|---|---|---|
| "does it compile?" | reads the source, guesses, asks you to build | builds and reads the messages: file, line, column, severity |
| a crash on line 40 | adds print statements, restarts, hopes | breakpoint on line 40, stop there, read the locals and the stack, set a value, continue |
| rename across the project | search and replace, misses the hidden call sites | CodeTools rename and `find_usages`, with the method it used |
| a button on a form | writes `.lfm` text and hopes the layout holds | `designer_add_control`, `designer_set_property`, undo/redo, then build |
| what the IDE shows | asks you | `ide_windows`, `build_messages`, `editor_list`, `ide_log` |
| watching the work | a diff afterwards | the IDE on screen: editors, messages, designer, debugger — and you can take over at any point |
| a program that waits for input | a pipe it has to babysit | process sessions with a deadline; the answer says when the deadline was the reason |

It does not write the program for the agent and it knows no model: it is the
workbench, not the craftsman.

## Quick start

```bash
./install_ide.sh      # build the package into a writable Lazarus tree, links the new IDE binary
./smoke_mcp.sh        # against the running IDE: tools/list, Origin guard, session handling
```

Then point the client at `http://127.0.0.1:4571/mcp` — for pi see
"Connect with pi" below. The IDE settings live under
*Tools ▸ Options ▸ Environment ▸ lazagent_mcp*.

## How it is built

**No Lazarus fork.** Not a single line of Lazarus source is changed; the
installation builds the package into the IDE via `lazbuild`, exactly like any
other IDE package. Only two units import IDE-internal units:
`src/ide/lm.projops.pas` (`Project`, `ProjectDefs` from
`ide/packages/ideproject`) and `src/ide/lm.dbg.pas` (`BaseDebugManager`,
`Debugger`, `IDEDebuggerBase` from `ide/packages/idedebugger`). Both are guarded
by `-dLM_HAS_IDEPROJECT`; `compile_mcp.sh` proves both build modes (with and
without these units). Everything else uses the stable package interfaces
(`IDEIntf`, `CodeTools`, `ProjectIntf`, `LazIDEIntf`). Search paths in the `.lpk`
use macros (`$(LazarusDir)/ide/packages/…/lib/$(TargetCPU)-$(TargetOS)/$(LCLWidgetType)`)
so the package compiles on any installation.

| | |
|---|---|
| Version | 0.14.0 |
| Package | `lazagent_mcp` (design time), 27 units `lm.*` |
| Tools | 86 (see `TOOLS.md`) |
| Transport | Streamable HTTP, one endpoint `POST /mcp`, JSON-RPC 2.0 |
| Protocol versions | negotiated: `2025-11-25`, `2025-06-18` (own template), `2025-03-26`, `2024-11-05` |
| Tested with | Lazarus 4.8.0, FPC 3.2.2, Linux x86_64 (Qt6 and gtk2 installations measured) |
| Proven by | 94 unit tests, 91 live checks against a running IDE, one end-to-end HTTP run |
| Configuration | `Tools ▸ Options ▸ Environment ▸ lazagent_mcp` (Ctrl+Shift+O) |
| Licence | Apache-2.0, see `LICENSE` and `NOTICE` |

**Documentation — English is the default and the source of truth.**

| | | |
|---|---|---|
| overview | `README.md` | `README.de.md` (Deutsch) |
| every tool, parameters, returns | `TOOLS.md` | `TOOLS.de.md` (Deutsch, Gruppenüberblick) |
| IDE integration, headless runs | `IDE_INTEGRATION.md` | — |
| measured limits | `LIMITATIONS.md` | — |
| history, progress, open points | `CHANGELOG.md`, `PROGRESS.md`, `TODO.md` | — |

The German files are a companion: they keep the same structure and the same
numbers, but they can lag behind an English detail.

## Requirements

* Lazarus **4.8.0** and FPC **3.2.2**, with the prebuilt units of that
  installation present (`components/*/units/<cpu>-<os>[/<widgetset>]`); without
  them there is no compile proof. `lazenv.sh` finds the directory, the target
  triple and the widgetset of the machine - it reads them from `lazbuild`,
  `fpc -iTP -iTO` and the `lazarus` binary, so no script assumes
  `/usr/share/lazarus/4.8.0` or gtk2 any more.
* For `install_ide.sh`: the Lazarus source tree must be present **and writable**
  (`--build-ide=` rebuilds the IDE binary; that takes about two minutes). The
  distribution tree (`/usr/lib/lazarus`, `/usr/share/lazarus/4.8.0`) is not
  writable — then set `LAZARUS_DIR` to a copy, for example
  `cp -a /usr/lib/lazarus /tmp/lazsrc && LAZARUS_DIR=/tmp/lazsrc
  ./install_ide.sh`.
* `fphttpserver`/`httpdefs` from `fcl-web`, included with FPC 3.2.2.

## Build and verify (without an IDE)

```bash
./compile_mcp.sh     # compile every unit against the prebuilt IDE .ppu — compile proof, no linking
./check_sources.sh   # five rules against the errors that have already occurred in this program
./run_tests.sh       # 94 fpcunit tests: protocol, origin/access, schemas, tool calls, handoff refusal, read-only switch, text replacement, ring buffer, sample-text outline, socket pair, file/process/scaffolder tools
./run_e2e.sh         # same server on port 4599, without an IDE: curl chain against HTTP and protocol
./run_live_check.sh  # 91 checks against a running IDE: open project, build, breakpoint, pause, frames, registers (also hex format), locals, expression, set value, threads, process list, console, continue, stop, outline, windows, file/process/scaffolder tools, form designer
LM_SCRATCH_IDE=1 ./run_live_check.sh  # same with a separate IDE: separate profile
                                     # (/tmp/lm_pcp_check), separate port (4599),
                                     # stopped again at the end of the run
env -u DISPLAY LM_SCRATCH_IDE=1 ./run_live_check.sh  # no desktop at all: separate
                                     # Xvfb display, separate IDE, separate port
```

None of this waits indefinitely: `compile_mcp.sh` and `run_tests.sh` build and
run with `TIMEOUT_BUILD`/`TIMEOUT_RUN` (default 900, 240 and 180 s),
`run_e2e.sh` limits curl (`-m 20`) and kills its probe at the latest after ten
seconds with SIGKILL, and `run_live_check.sh` runs with `LM_LIVE_TIMEOUT`
(script deadline, 900 s) and `LM_LIMIT_SEC` (deadline inside the program,
600 s) — every wait there aborts at that deadline. A hanging run ends with
rc 124 instead of remaining an open state.

`run_e2e.sh` starts `tests/e2e_server.lpr` — the same server as
`lm.mcp.server`, but with the disk tools — and plays the curl chain from
`smoke_mcp.sh` against it (session, tools, a real `read_file`, foreign origin,
GET, DELETE) and then the token rules (401 / 403 / 200). That is the broad test
for everything that can be checked without an IDE.

The compile proof (`build/compile_mcp.log`) proves that the IDE API chain is
consistent: signatures, field names, package exports. The program cannot be
executed as a standalone program — without a running IDE, `LazarusIDE` is nil.

## CI

`.github/workflows/build.yml` runs on GitHub as two jobs on `ubuntu-latest`,
both inside the image of `docker/Dockerfile` (Arch with `fpc`, `lazarus`,
`qt6pas`, `gcc` — apt on Debian and Ubuntu carries no Lazarus 4.8):

* **unit (20 min):** `lazenv.sh`, `check_sources.sh`, `compile_mcp.sh`,
  `run_tests.sh`, `run_e2e.sh`.
* **ide (45 min):** `lazbuild` of the package, `install_ide.sh` and the live
  check against a scratch IDE on Xvfb (openbox, wmctrl, xdotool, python-xlib).
  The store of that IDE is seeded — version attribute, `LazarusDirectory`,
  debugger backend, FPC sources — because an IDE that asks a question never
  opens a port (`LIMITATIONS.md`, 0.14.0 section).
* Each job builds the image itself through `docker/build-push-action` with the
  Actions cache, and neither mounts the workspace. Not a `container:` job:
  `archlinux:latest` has no git, so `actions/checkout` could not fetch the
  repository inside it, and a bind mount only leaves root-owned files behind.

**Measured on GitHub, 2026-12-01** (run 46669621622, the first push): both jobs
green — `Result: tests 94 0 0` in one job, `OK: checks against the running IDE
are fulfilled` with **91 checks and none missing** in the other, the whole run
three and a half minutes. Every check line is in the step log of the `ide` job;
the IDE side logs (Xvfb, window manager, IDE log) come back as the artifacts
`logs-unit` and `logs-ide`. Before that it was rehearsed in the same image on
the development machine.

Same image by hand:

```bash
docker build -t lazagent-mcp-ci -f docker/Dockerfile .
docker run --rm -e WITH_IDE=1 -v "$PWD":/work lazagent-mcp-ci   # all steps
```

Without `LM_CI_LOG_DIR` the IDE logs stay in `/tmp/lm_log_ci` inside the
container. A local rehearsal usually uses a bind mount; the files that come back
are then owned by root, because the container runs as root. CI does not mount
anything, so nothing of that kind lands in the repository.

## Installing into the IDE

```bash
./install_ide.sh            # asks first; profile backup to ~/.lazarus.bak
# or autonomously:
./install_ide.sh --yes
# with distribution Lazarus (source not writable):
LAZARUS_DIR=/tmp/lazsrc ./install_ide.sh --yes
```

Then start Lazarus with the newly built binary — `lazbuild` places it **next to
the source** (measured: `/tmp/lazsrc_mcp/lazarus`; a `~/.lazarus/bin/lazarus`
does not appear that way). The installation script prints the path it found.
The desktop launcher usually still points to the system Lazarus without the
package.

Rollback: `./uninstall_ide.sh`. With a profile backup (`<profile>.bak`) it
restores that backup. Without a backup it removes the package from all three
places in the profile — `packagefiles.xml`, `staticpackages.inc` and
`miscellaneousoptions.xml` (`StaticAutoInstallPackages`; if the entry is missing,
the rebuild fails with `Cannot load package … It was marked for installation`) —
and rebuilds; the edited files remain as `*.uninstallbak`. `lazbuild` 4.8.0 has
**no** `--remove-package`, so the old route failed. The settings and log folder
`<profile>/lazagent_mcp/` remains and is named by the script.

Once the package is installed, the IDE process listens on port 4571 at startup
unless the setting disables it.

## Configuration

`Tools ▸ Options ▸ Environment ▸ lazagent_mcp`

* **Run the MCP server inside the IDE process**
* **Start when the IDE starts**
* **Read-only: no tool may write (editor, files, options)**
* **Port** (only 127.0.0.1 is served; other senders get 403)
* **Token** (empty = no check; otherwise `Authorization: Bearer <token>`), plus
  the **new token** button — the new token is visible in the field line before
  OK and is gone after OK
* **Also allow senders outside 127.0.0.1** (warning: the server does not bind to
  127.0.0.1; without a token this is open)
* **Log level** (choose `debug`, `info`, `warn`, `error`; default `info`) —
  without `debug`, messages about IDE buffers and handoffs are not visible
* Status line, **start server** / **stop server** (restart without restarting
  the IDE), **fetch log**, and the log below

Settings live in `<IDE profile>/lazagent_mcp/config.json`
(default `~/.lazarus/lazagent_mcp/config.json`; the profile unit is named
`lm.register` on load because `LazarusIDE` is still nil during login), and the
log sits beside it in `server.log`. If the profile is not writable, the service
writes the log to `<Temp>/lazagent_mcp/server.log` and writes the chosen file as
the first line of the log (`the log file is …`). The environment variable
`LAZAGENT_MCP_LOG` takes precedence over both.

Keys (as written by the options page): `enabled`, `port`, `token`, `autostart`,
`read_only`, `allow_non_loopback`, `log_level`. A changed port restarts the
server; read-only, token and log level take effect without a restart. Read-only
checks tool execution **centrally** (`TLMToolRegistry.ExecuteTool` in
`src/core/lm.tools.pas`): every tool reports whether it can change something
(`Writing`, default yes; read-only tools set `Writing := False`), and
action-driven tools (`build_modes`, `project_options`, `debug_breakpoint`)
decide per call (`WritesFor`).

## The service

```
POST /mcp                 one request per body (MCP 2025-06-18 removed batching)
Mcp-Session-Id: …         from initialize; without it the service answers -32602
MCP-Protocol-Version: …   in every request after initialize
DELETE /mcp               end session (204)
GET  /mcp                 405 — this service sends no event line
```

Protection against DNS rebinding and foreign senders, in this order:

1. **Sender address**: only `127.0.0.0/8`, `::1`, `::ffff:127.0.0.1`. Otherwise
   403 (unless `allow_non_loopback`).
2. **Host and Origin**: host must be local; a set `Origin` must have a local
   scheme/host. Otherwise 403.
3. **Token**: if set but no `Authorization: Bearer …` is present → 401; wrong
   token → 403.

Notifications without `id` are answered with **202 and an empty body**. A tool
that reports an error answers as an MCP result with `isError: true` — not as a
JSON-RPC error; that is the protocol rule. If a tool returns a JSON object, it
also appears as `structuredContent`.

### Check by hand

```bash
curl -s -X POST http://127.0.0.1:4571/mcp \
  -H 'Content-Type: application/json' \
  -H 'Origin: http://localhost:4571' \
  -d '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","clientInfo":{"name":"curl","version":"1"}}}'
# The response copies the Mcp-Session-Id header
```

The rest is exercised in `smoke_mcp.sh`: initialize, count tools,
`project_info` against the real IDE, a foreign origin must get 403, GET must get
405, DELETE must return 204.

```bash
./smoke_mcp.sh                                  # port 4571, no token
PORT=4600 TOKEN=abc ./smoke_mcp.sh              # different port, with token
TOOL=build_messages MIN_TOOLS=40 ./smoke_mcp.sh # different tool, stricter count
```

The chain checks: `initialize` (session in the header), `tools/list`
(`MIN_TOOLS`, default 20 — the IDE offers 86), one tool call (`TOOL`, `ARGS`), a
foreign `Origin` must get 403, `GET /mcp` must get 405, `DELETE` must return
204.

### What stands out in operation

* The session ID is in the **response header** (`Mcp-Session-Id`); `curl` needs
  `-D` for that. Without the ID in the request, the service answers `-32602`.
* After an IDE restart the old session is dead: every call with the old
  `Mcp-Session-Id` answers `-32602` (`unknown or missing session: send the
  Mcp-Session-Id header that initialize answered`). The server does not invent a
  new one; a client must send `initialize` again and take the new ID from the
  response header.
* The IDE asks modally when an open file was changed on disk
  (`Files on disk were changed:`). The write tools refresh the IDE buffer
  against this; if a file still remains, the answer names it in `stale_editors`.
  Before a build, `editor_list` (column `modified`) and `save_all` are useful.
* If the IDE is in a modal question, `build_project` and `build_status` report
  `modal_dialog` (window title) and `modal_note` instead of just "still running".
* A called tool is completed: once the IDE has accepted the handoff, the service
  waits until the action finishes (`src/ide/lm.maintread.pas`). A warning in the
  log comes after 5 s (`main-thread action has been running for 5000 ms …`).

### Connect with pi

```bash
pi mcp add lazarus-ide --url http://127.0.0.1:4571/mcp
pi mcp list
```

Keeping 86 tools directly in the context costs a lot of space. The useful
setting in `~/.pi/agent/mcp.json`:

```json
{
  "mcpServers": {
    "lazarus-ide": {
      "url": "http://127.0.0.1:4571/mcp",
      "timeout": 120,
      "exposure": "deferred",
      "description": "Drives the running Lazarus IDE: build, messages, editors, CodeTools references, rename, project options, debug commands.",
      "headers": { "Authorization": "Bearer ${LAZAGENT_MCP_TOKEN}" }
    }
  }
}
```

* `timeout`: pi waits **60 s** by default for an MCP call. A build that is still
  running answers after `wait_ms` (default 20 s, at most 55 s) with
  `"status":"running"` — that is close to the deadline. With `timeout: 120` it
  is not.
* `exposure: "deferred"` holds the tools back until `tool_search` fetches them.
  `codemode` passes them to a script. Fetch individual tools with `toolExposure`,
  for example `"mcp__lazarus-ide__build_messages": "direct"`.
* Set `headers` only when a token is set in the options. The origin check lets
  pi through anyway (the client sends no browser origin).

## Poll a build, do not block

`build_project` starts a build in the IDE and waits `wait_ms` (default
20,000 ms, at most 55,000 ms). If that is not enough, the answer is
`{"status":"running", …}`; ask again: `build_status` (one is still running, how
the last one ended) and `build_messages` (errors and warnings from the IDE
messages window). The IDE build blocks the IDE main thread, but the IDE pumps its
message loop during the build — other tools are reachable during a build.

## Blocking protection for tool calls

Every call that waits for a process, a pipe or the IDE main thread has a
deadline:

* `run_program` terminates the process tree on timeout (SIGTERM, grace period,
  SIGKILL) and returns the output already read. The optional `stdin` write is
  nonblocking and aborts after 5 s; the child is stopped then.
* `process_send` writes nonblocking with the same 5 s deadline without holding
  the session lock during the write. `process_read` waits at most 5 s for
  output; `process_stop` ends the process tree and waits for the reader thread
  for a bounded time.
* `read_file`, `write_file`, `edit_file`, `copy_file`, `move_file`,
  `search_files`, `project_create`, `open_file` and `open_project` refuse FIFOs,
  devices and sockets (`not a regular file`); such files can block reads or
  writes forever.
* Tools that work in the IDE main thread give up after 45 s if the IDE action has
  already started. The answer then honestly says that the action may still run
  and change the IDE; it no longer claims nothing happened. An IDE action that is
  already running cannot be rolled back. A modal window still must be answered in
  the IDE window (`ide_windows` names it).
* `build_project` waits at most `wait_ms` (default 20 s, maximum 55 s) and polls
  afterwards; `build_status` names an open modal window.

These deadlines prevent indefinite waiting, not every long task: a large but
regular file or compiler run can still take a long time while the respective
deadline is not reached.

## Limits

`LIMITATIONS.md` lists the limits that still apply in 0.14.0 (its first
section: building on other machines, the headless IDE, the debugger backends,
and what the GNU debugger leaves different): no binding to
127.0.0.1 without loopback-only, `code_outline` only as sample text (class
members with visibility, but without unit resolution), CodeTools rename without
the IDE side, modal IDE dialogs (handled with `ide_windows`/`ide_close_window`),
raw registers only for integers up to 64 bits (`raw_note` for SIMD/wide
registers) and console only for the fpdebug debugger. The form designer and
`fpcunit` runs have been possible since 0.12 via `designer_*` and
`run_fpcunit_project`, with the limits named in `TODO.md` points 9 and 10. For
autonomous runs note: a handwritten `.lpi` must use the IDE element names
(point 24), `debugger_state` directly after start may report `stopped` (point
25), and a program that ends by itself leaves a window (point 26).

## License

Apache License 2.0 — see [LICENSE](LICENSE) and [NOTICE](NOTICE).

The package contains no source code of FPC or Lazarus; it is compiled and
linked against them. Their own licenses stay with them: GPL v2 with the FPC
linking exception for the RTL/FCL and the Lazarus IDE units, LGPL v2 with the
FPC/Lazarus linking exception for the LCL. That linking exception is exactly
what permits a separately licensed package under Apache-2.0 to be built against
them and distributed. Every source file carries
`SPDX-License-Identifier: Apache-2.0`.

## Files

```
lazagent_mcp.lpk            package (design time), 27 units
lazagent_mcp.pas            package registration (RegisterPackage)
lazagent_mcp_design.pas     IDE registration (RegisterUnit for lm.register)
src/core/   lm.log, lm.jsonrpc, lm.tools, lm.textcut, lm.textscan, lm.roots,
            lm.procutil, lm.projectmacros, lm.projectpaths, lm.projectsession,
            lm.tools.fs, lm.tools.fsread, lm.tools.run
src/ide/    lm.maintread, lm.ideapi, lm.codetools, lm.config, lm.controller,
            lm.dbg, lm.options (+ .lfm), lm.register, lm.tools.ide,
            lm.tools.code, lm.tools.proj, lm.projops
src/mcp/    lm.mcp.protocol, lm.mcp.server
tests/      compile_probe.lpr (compile proof), test_mcp.lpr (fpcunit),
            live_ide_check.py (check against a running IDE)
examples/   live_project/ (throwaway program lmcheck, notinproject.pas,
            lmcheck.lpi) and README.md - copied by the check, open by hand
compile_mcp.sh  check_sources.sh  run_tests.sh  run_e2e.sh  run_live_check.sh
install_ide.sh  uninstall_ide.sh  smoke_mcp.sh
lazenv.sh       environment discovery (directory, triple, widgetset)
ci_in_container.sh  docker/Dockerfile  .github/workflows/build.yml
LICENSE  NOTICE
README.md  README.de.md  TOOLS.md  TOOLS.de.md  IDE_INTEGRATION.md
CHANGELOG.md  LIMITATIONS.md  PROGRESS.md  TODO.md
```
