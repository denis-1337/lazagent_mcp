# TODO — state 0.14.0 (2026-11-30)

All 20 items that were open for 0.12, the 0.13 agent capabilities, the 0.13.1
blocking protection and the 0.14 release preparation (licence, environment
discovery, CI, debugger and code tools) are implemented and covered by unit
tests and by the live check against a running Lazarus IDE: **91 checks, all of
them green** on 2026-12-01. What stays open is listed at the end of this file;
measured limits are in `LIMITATIONS.md` under 0.14.0.

## Verification state

- `./check_sources.sh src` — rc 0.
- `./compile_mcp.sh` — rc 0 for both proofs (with and without IDE units).
- `./run_tests.sh` — **Tests 94 0 0**, log `build/run_tests.run.log`.
- `./run_e2e.sh` — rc 0 (WITHOUT IDE, separate server on port 4599).
- `LM_SCRATCH_IDE=1 ./run_live_check.sh` — measured 2026-12-01 on the second
  machine: **91 checks, none missing** (2026-11-30, before the debugger backend
  and the FPC sources were seeded: 62 ok, then 77 ok with the GNU debugger).
  The script now seeds the debugger that ships with Lazarus and an FPC source
  tree, and installs the package of the repository first.
- `lazbuild lazagent_mcp.lpk` — rc 0, package version 0.14.0.
- CI rehearsal in the Arch image (`docker/Dockerfile`, `ci_in_container.sh`):
  source check, unit compile, 94 tests and the HTTP e2e green.

## 0.13.1: blocking protection

- **Indefinite waiting through stdin/pipes:** `src/core/lm.tools.run.pas` writes
  stdin with `O_NONBLOCK` and a 5 s deadline (`WriteInputWithDeadline`), both in
  `run_program` and in `process_send`/`process_start`; on timeout the process
  tree is stopped. The session lock is not held during the write. Unit test
  `TestProcessSendTimesOutOnUnreadStdin`.
- **FIFOs and devices:** `DiskFileIsRegular` (`src/core/lm.tools.fsread.pas`)
  checks `fpStat`/`fpS_ISREG`; all file tools plus `open_file` and
  `open_project` refuse non-regular files because reading or writing them can
  block forever. Unit test `TestFifoIsRefused`, live check for `open_file`.
- **Already running IDE actions:** `src/ide/lm.maintread.pas` gives up after the
  45 s tool deadline even when the IDE action has already been accepted
  (`FFinished`/`FAbandoned`, `AbandonStarted`); the IDE side frees the handoff
  object itself after the action ends. The answer says that the action may still
  run and change the IDE, instead of “nothing happened”. Unit test
  `TestHandoffGivesUpAfterStartedDeadline`.
- **Bounded waiting times:** `process_read` max. 5 s, `process_stop` bounded,
  `run_program` stops the process tree at `timeoutSec` and returns the partial
  output; `build_project` polls max. 55 s, `build_status`/`ModalCaptionNow`
  wait at most 5 s for the main thread.
- **Tests/proofs:** 92 fpcunit tests, 91 live checks; the new live checks verify
  `open_file` on a FIFO and the cancellation of a `sleep 10` program with
  `timeoutSec=1` (answer and runtime < 5 s).

## 0.13: agent capabilities

- **File tools:** `delete_file`, `move_file`, `copy_file`, `create_directory`
  in `src/core/lm.tools.fs.pas`; IDE conflict query, force/overwrite, no
  directory deletion. Unit tests `TTestFileTools`.
- **stdin and persistent processes:** `run_program` accepts `stdin`; new tools
  `process_start`, `process_send`, `process_read`, `process_stop`,
  `process_list` with reader thread, output buffer (max. 60,000 characters),
  session lock and stop via `StopProcessTree`. Unit test
  `TTestProcessSessions` (cat roundtrip, list, stop).
- **Project scaffolder:** `project_create` writes console, GUI and library
  templates (`.lpi`, `.lpr`, for GUI additionally `.pas`/`.lfm`) with
  `dsDwarf3` and `-gl`, checks names and existing files. Unit tests
  `TTestProjectScaffold` build all three kinds with `lazbuild`.
- **Not in scope (optional):** screenshots and UI automation were not built
  according to user decision m02663; they remain possible but are not open items
  of this release.

## Completed items

| No. | Item | Implementation and evidence |
|---:|---|---|
| 1 | Register raw data and flags | `src/ide/lm.dbg.pas`: `DbgNumberFromText` (decimal/hex `$`/`0x`/A-F), `RegisterSizeBytes`, `RawBytesHex`, `EFflagsBits`, `AddRegisterRawInfo`. `debugger_registers` returns `flags`, `bits`, `size_bytes`, `raw_bytes` or `raw_note`. Live: `debugger_registers` checks `flags`/`bits` for `eflags/rflags` and `raw_bytes`/`raw_note` for `eax/rax/rsp/rip/rbp`. Limit: exact raw bytes only for integers up to 64 bits; SIMD/wide registers carry `raw_note` because `TFPRegisters.FRegisterList` is private. |
| 2 | Frames directly after halt | `src/ide/lm.dbg.pas`: `TFramesPreloader.PrepareInMain` is triggered by `TThread.Queue` on `dsPause`/`dsInternalPause` without blocking the debugger; `PrepareRange(0,24)`. Live: `debugger_frames` names the call stack on the second attempt. |
| 3 | Program console under the debugger | `src/ide/lm.dbg.pas`: own `TPseudoTerminal` (`FConsolePT`), `DbgConsolePrepare` sets `TFpDebugDebuggerProperties.ConsoleTty` and additionally `DbgProjectLink.CurrentDebuggerPropertiesConfig.DebuggerProperties.ConsoleTty` so the IDE debugger init's `Assign` does not overwrite the path. `lazagent_mcp.lpk` RequiredPkgs contains `LazDebuggerFp` and `Idedebugger`. Live: `debugger_console` reads `lmconsole ready`, `debug_console_input` writes `grue\n`, then `read: grue`. Fallback for non-fpdebug debuggers: text remains in the IDE debug output, the tool explains this. |
| 4 | Attach status | `src/ide/lm.dbg.pas`: `TAttachStatus=(asNone,asPending,asAccepted,asFailed)`, globals `FAttachPid/FAttachSince/FAttachStatus`; `DbgAttach` initializes `InitDebugger([difInitForAttach])` if needed, then `m.Attach(aPid)`. `debugger_state` carries `attach {pid,status,since}`; the watchdog sets `failed` after 2 s and names the reason. Live: attach section after `open_project`/`build_project`, status `failed` for a symbol-less `sleep` process (honest instead of silent), no endless `pending`. |
| 5 | Breakpoints with actions and log | `src/ide/lm.dbg.pas`: `BpActionName`, `BpActionSetFromNames`, `DbgSetBreakpointActions`, `TBreakpointLogSink` (event log handler filters `ecBreakpoint`, ring max. 200), `DbgBreakpointLog`. `src/ide/lm.tools.ide.pas`: `debug_breakpoint` specs `actions`, `log_message`, `eval_expression`, `log_call_stack`, `auto_continue_ms`; tool `debug_breakpoint_log`. Live: log action `LM checkpoint` appears in the log. Limit: the fpdebug dummy action `bpaEvalExpression` (`TDBGBreakPoint.DoLogExpression`) is not invented; log text/stack/auto continue work. |
| 6 | Exception breakpoints | `src/ide/lm.dbg.pas`: `TExcPropHelper` with `SetBreaks/GetBreaks`, `DbgExceptionBreakpoints` (`list/set/clear`) for `raise`, `run_error`, `break_error`; additionally sets `DbgProjectLink.CurrentDebuggerPropertiesConfig.DebuggerProperties` so the IDE init does not overwrite the state. Tool `debug_exception_breakpoints`. Live: `set raise` stops the raising program, the IDE dialog is answered with `answer=ok` (Break), `clear` lets the run continue. |
| 8 | Outline parser | `src/core/lm.textscan.pas`: `PascalOutline` with `owners`, `inRoutine`, `inType`, `vis`; three new fpcunit tests in `tests/test_mcp.lpr`: forward + later full definition (`member|Go|7|TFwd|public procedure`), method body keeps local `var`/nested `type` out of globals, missing visibility line stays `default`. All green. |
| 9 | Form designer | `src/ide/lm.tools.ide.pas`: `TDesignerControlTool`, `TDesignerShowFormTool`; tools `designer_list_controls`, `designer_add_control`, `designer_delete_control`, `designer_select_control`, `designer_set_property`, `designer_get_property`, `designer_undo`, `designer_redo`, `ide_show_form`. `DesignerReady` searches `GetCurrentDesigner`, toggles `ecToggleFormUnit` if needed and scans `FormEditingHook.Designer[]`. `designer_set_property` adds `AddUndoAction`; `PersistentAdded(..., False)` avoids the GTK AV on selection change. Live: `examples/live_form` (TButton `LMButton`), list/add/set/get/undo/redo/select/delete/list-after-delete green. A duplicate designer `count` was removed. |
| 10 | fpcunit from the IDE | `src/core/lm.tools.run.pas`: `TRunFpcUnitTool`, `ParseFpcUnitReport`; specs `project`, `suite`, `test`, `build`, `timeoutSec`; builds with `fpc -B -Fu<cwd> -o<exe>`, starts `--all --format=xml --file=<xml>`; JSON `{built,exit_code,run,passed,failed,errored,ignored,project,suite,test,output_slice}`. Example `examples/fpcunit_project/fpcunit_example.lpr`; live suite `TRedSuite.TestRed` (failed) and `TGreenSuite.TestGreen` (passed) green. Project path is made absolute (`ExpandFileName(ExpandUserHome(...))`). |
| 11 | Root fields | `src/core/lm.tools.fsread.pas`: `read_file` appends `(file: <path>; root: <dir>)`, `list_dir` `(root: ...)`, `search_files` `(searched root: ...)` (reserve 400/400/420); `src/ide/lm.tools.code.pas`: `find_usages` adds `root: IdeApi.ActiveProjectFolder`. Descriptions name the fields. Unit tests green. |
| 12 | Window manager in live run | `run_live_check.sh`: `WM_PID`, traps, `stop_wm`, starts `metacity --sm-disable` with fallbacks `openbox`/`xfwm4`/`icewm` under Xvfb; `bash -n` OK. Live run with WM rc 0 (the designer needs it). |
| 13 | Language policy | Tool texts and JSON fields are English; `README.md`, `TODO.md`, `TOOLS.md`, `CHANGELOG.md`, `LIMITATIONS.md` remain German. Recorded in the README structure and `TOOLS.md`; tool descriptions name English field names. |
| 14 | Version carriers | 0.12 was the 0.12 state; currently 0.13.1 in `src/ide/lm.controller.pas:24` (`MCP_SERVER_VERSION`), `install_ide.sh:68` (`PKG_VERSION`), `lazagent_mcp.lpk` (`<Version Value="0.13.1"/>`) and in `CHANGELOG.md`. `run_tests.sh` checks equality of all carriers; the 0.11/0.12/0.13 sections remain historical. |
| 15 | Example project with debug info | `examples/live_project/lmcheck.lpi` is loaded in `tests/test_mcp.lpr` by `TestShippedExampleHoldsWhatTheIdeCheckNeeds`: `dsDwarf3` and `-gl` must be in the `.lpi`. The live run builds `lmcheck` and stops in `AddUp`. |
| 16 | Tool list and answer fields | `TOOLS.md`/README name the actual 79 tools and fields (`locals[]`, `value_kind`, `values[]`, `asked`, `flags`, `bits`, `raw_bytes`, `size_bytes`, `attach`, `lines[]`, designer/FPCUnit tools). `debugger_locals`/`debugger_values`/`debugger_registers` descriptions name the keys. |
| 18 | Breakpoint on a code line | `src/core/lm.textscan.pas`: `BreakpointLineWarning`, `StripPascalLine`; `src/ide/lm.tools.ide.pas`: `BreakpointSourceWarning` reads the editor buffer before `DbgSetBreakpoint`/`DbgAddBreakpoint`. Warns on empty/comment/declaration lines and `line N is past the end of the source: the text has M lines`; answer `breakpoint not set: <warn>`. Compile green. |
| 19 | `value_kind` for locals | `src/ide/lm.dbg.pas`: `WatchKindName(TWatchResultDataKind)` for all rdk values; `DbgLocalsArray` adds `value_kind`; `rdkUnknown` → `reported_by_debugger='no value yet'`, `TWatchResultDataError` → `'error'`. Live: locals carry `value_kind`. |
| 20 | Sink per expression / order | `src/ide/lm.dbg.pas`: `TEvalSink` with `FExpr`/`FAnswered`, `FEvalSinks`, `AddEvalSink`, `DropEvalSink`, `PendingEvalNames`; answers are tied via `asked`, not via `EvalAsked[0]`; missing answers name `asked but never answered: ...`. Live: series evaluation green; answer order is not assumed from a shared buffer. |
| 21 | Build before debug start | `src/ide/lm.tools.ide.pas`: `TDebugTool` spec `build_if_needed` (optional Boolean); on `debug_run` it builds via `api.BuildProject(False, errs, ec, wc)`, on error `build before debug_run failed: ...`. Live: `debug_run {build_if_needed: True}` rebuilds the deleted `lmconsole` and starts. |
| 23 | AV protection | `src/ide/lm.dbg.pas`: guards in `DbgBreakpointArray`, `FindBp`, `DbgAddBreakpoint`, `DbgRemoveBreakpoint`, `DbgSetBreakpointFlag`: `m.Destroying`, `m.BreakPoints=nil`, try/except; clear errors instead of AV after project/session end. `debug_stop` in `src/ide/lm.tools.ide.pas` falls back to `DbgForceStop` (`m.DoStopProject`) when the IDE command is unavailable. Live: tools after project end return refusals instead of AV; designer delete AV in the IDE log is no longer passed on as an MCP crash. |

## Limits that remain (verified, not hidden)

- **No IDE source patch.** Everything runs through public IDE/debugger interfaces;
  three units sit behind `-dLM_HAS_IDEPROJECT` and the compiler proof builds
  both modes.
- **Raw registers:** exact bytes only for integers up to 64 bits; SIMD/wide
  registers carry `raw_note`, because the debugger register list does not
  expose the raw bytes publicly.
- **Attach:** a symbol-less process is honestly reported by the fpdebug debugger
  as `failed`; the status is visible, but there is no silent success claim.
- **Console:** only the fpdebug debugger gets its own PT. With another backend,
  `debugger_console` explains the limit and points to `run_program`; the IDE's
  own debug-output window interface is not publicly accessible.
- **Form designer:** works via `FormEditingHook`; a designer that loads
  asynchronously needs `ide_show_form`/`ecToggleFormUnit` and is searched by
  `DesignerReady`. Direct `.lfm` editing remains documented for cases outside
  the designer API.
- **fpcunit:** the package builds and starts the test head itself (no IDE-internal
  run framework); XML evaluation counts suite/test filters.

## Acceptance criteria 0.13.1

- 86 tools are registered in the running IDE process and reachable over MCP
  (registered in the core/IDE/project tool modules).
- `./check_sources.sh src`, `./compile_mcp.sh`, `./run_tests.sh`,
  `./run_e2e.sh` and `LM_SCRATCH_IDE=1 ./run_live_check.sh` are green.
- Each of the 20 items above has a code location, a unit or live evidence; nothing
  is silently left as “does not work”.
- `README.md`, `TOOLS.md`, `CHANGELOG.md`, `LIMITATIONS.md` and the version line
  in `lazagent_mcp.lpk` describe the same state 0.13.1.

## Open items 0.14.0 (measured 2026-11-30 and 2026-12-01)

28. **Resolved as a backend question, not a code question.** `debugger_locals`
    had no `type` behind the GNU debugger: `TLocalsValue` (lazarus
    `ide/packages/idedebugger/idedebuggerbase.pas:244`) carries only name, value
    and `ResultData`, so `TypeName` stays empty there; our answer already adds
    `type` whenever the debugger names one (`src/ide/lm.dbg.pas:1364-1379`).
    With the debugger that ships with Lazarus (entry *Lazarus Debugger*, class
    `TFpDebugDebugger`) the types arrive, so `TOOLS.md` now names the backend as
    the reason and the check seeds that backend.
29. **Resolved by the same choice.** Behind the GNU debugger the own console
    stayed empty and `debug_stop` reached its deadline; with the Lazarus debugger
    `debugger_console` reads banner and answer and `debug_stop` ends the session
    (live check 2026-12-01: 91 checks, all green). `debug_attach` additionally
    waits 25 seconds before it calls an attempt failed, because the GNU debugger
    first reads the debug symbols (`AttachGraceSeconds` in `src/ide/lm.dbg.pas`).
30. **Resolved: the store had no FPC source directory.** CodeTools then parses
    nothing, and the designer rename of lazarus `ide/main.pp:12093`
    (`CodeToolBoss.RenamePublishedVariable`) fails with `Include-Datei nicht
    gefunden "lcl_defines.inc"`. Measured 2026-12-01: the same store with
    `<FPCSourceDirectory Value="/usr/lib/fpc/src"/>` ran add with the wanted
    name, set, read back, undo, redo, select and delete through; pointing
    `LazarusDirectory` at another tree changed nothing. `run_live_check.sh` seeds
    an FPC tree (an `rtl` folder is the test), `LM_FPC_SRC_DIR` overrides.
31. **The CI is a gate for both jobs and it has run on GitHub** (run
    46669621622, 2026-12-01, first push): both jobs green, `tests 94 0 0` and
    91 checks with none missing, 3½ minutes. What is still untested: a pull
    request run, a run after a dependency update in the image, and what happens
    when the Actions image cache is empty.
32. **Windows is not built yet.** Development and CI are Linux only; the
    scaffolder already knows the `win32`/`win64` widgetset names.
33. **The code tools tools do not agree on the parameter name.**
    `find_definition` wants `filename`, while `hover_info` and `find_usages` want
    `unit_file` (measured: `invalid arguments: unit_file: missing required
    parameter`). Task: accept both names, so an agent that guesses still lands.
34. **The GNU debugger path stays explained, not fixed.** `LM_DEBUG_BACKEND=gdb`
    exists for that case; the three differences are written in
    `LIMITATIONS.md` (0.14.0). Task if someone wants gdb equal: the type of
    `preprinted` values, the console text, and the stop path of `debug_stop`.
