# Changelog — lazagent_mcp

The numbers follow the package in `lazagent_mcp.lpk`. Every state is verified on
this machine (Lazarus 4.8.0, FPC 3.2.2, Linux x86_64); measurements and proof
steps are in `PROGRESS.md`, checked limits in `LIMITATIONS.md`.

## 0.14.0 — 2026-11-30

### Apache-2.0, and a build that finds the Lazarus of the machine

- **License:** Apache-2.0 (full text in `LICENSE`, third-party note in
  `NOTICE`). Every unit starts with `{ SPDX-License-Identifier: Apache-2.0 }`,
  the `.lpk` says `<License Value="Apache-2.0 - see LICENSE and NOTICE"/>`. The
  package's own code originates here; it only *links* FPC and Lazarus, and their
  GPL licences carry the FPC/Lazarus linking exception, which permits a separate
  licence for the package. The modified-LGPL text of 0.13.1 stays in the git
  history.
- **`lazenv.sh` is new:** one place finds the Lazarus of the machine — its
  directory, its target triple (`fpc -iTP -iTO`) and its widgetset. The
  widgetset comes from the IDE binary (`ldd`: `libQt6Pas` → qt6), otherwise from
  the richest prebuilt unit tree. `compile_mcp.sh`, `run_tests.sh`,
  `run_e2e.sh`, `install_ide.sh`, `uninstall_ide.sh` and `run_live_check.sh` all
  use it. Before that, they assumed `/usr/share/lazarus/4.8.0` and gtk2; on a
  Qt machine that alone broke the build (`lm.config.pas(20,49) Fatal: Can't find
  unit LazFileUtils`).
- **`project_create` takes `widgetset`:** the name is checked against
  `gtk2, gtk3, qt5, qt6, qt2, cocoa, win32, win64, carbon, fpgui` (anything else
  is refused before a single file is written) and lands in the `<MacroValues>`
  of the build mode of the `.lpi`, so the IDE opens the project on the right
  widgetset. `lazbuild` does not read that value — it wants `--ws=<name>`
  (measured on lazarus 4.8: a project macro keeps `-dLCLgtk2`, `--ws=qt6`
  reaches qt6), so the scripts pass `--ws` themselves.
- **CI:** `.github/workflows/build.yml`, `docker/Dockerfile` and
  `ci_in_container.sh` build on Arch, because the apt of Debian and Ubuntu ships
  no Lazarus 4.8. Measured in that image on 2026-11-30: source check, unit
  compile, 94 unit tests and the HTTP e2e run green; the slow half (package
  build, `install_ide.sh`, live check against a scratch IDE on Xvfb) reached 77
  of 89 checks there, the same twelve as on the desktop. Rehearsed again on
  2026-12-01, after the debugger and the FPC sources were seeded: **91 checks,
  none missing** in the image and on the desktop, so both jobs are gates now.
  Measured on GitHub the same day (run 46669621622, first push): both jobs
  green, 94 tests in one and 91 checks in the other, 3½ minutes for the run.
- **Documentation in two languages:** `README.md` opens with what the service
  brings an agent and with a plain comparison against an agent that only reads
  text; `README.de.md` mirrors it in German and `TOOLS.de.md` groups all 86
  tools. English stays the source of truth.
- **Tests:** 92 → 94 (the widgetset of the written `.lpi`, and the refusal of an
  unknown name).
- **Release polish:** the numbers in the documentation match the code again (86
  tools — the IDE log names that number, 94 tests, 91 checks), `README.de.md` is
  a German companion to the English documentation, `examples/README.md` now
  explains all five fixtures, comments no longer point into a `docs/` folder
  that does not exist, and `smoke_mcp.sh` writes its response headers to its own
  temporary file instead of a fixed path in `/tmp`.

### Debugger and code tools (measured 2026-12-01)

- **The debugger that ships with Lazarus is the target.** In the IDE the entry is
  *Lazarus Debugger*, class `TFpDebugDebugger` (lazarus
  `components/lazdebuggers/lazdebuggerfp/fpdebugdebugger.pas:5084`). Measured with
  the same live check: **91 checks, none missing** with it, 77 with the GNU
  debugger, 62 with no backend at all. `run_live_check.sh` seeds it, and
  `LM_DEBUG_BACKEND=gdb` switches to the GNU debugger on purpose.
- **CodeTools need the FPC sources.** A store without `FPCSourceDirectory` parses
  nothing, and that is also why the form designer refused a component name
  (`Include-Datei nicht gefunden "lcl_defines.inc"`, see `LIMITATIONS.md` 0.14.0).
  The check seeds the first FPC tree carrying an `rtl` folder, `LM_FPC_SRC_DIR`
  overrides. With it the whole designer chain answers: add with the wanted name,
  set a property, read it back, undo, redo, select, delete.
- **`debug_attach` waits longer before it judges.** The GNU debugger reads debug
  symbols first, so a healthy takeover looked failed after two seconds. The
  deadline is now 25 s (`AttachGraceSeconds` in `src/ide/lm.dbg.pas`), and the
  note in the answer names the three possible causes.
- **`open_file` refuses a path whose folder is missing.** The IDE answers such a
  request with a question about the buffer, and the call ran into its deadline
  (`answer from open_file failed: timed out`). A new file in an existing folder
  stays allowed.
- **A terminal window is only needed when the project wants one.** The live
  check runs its 91 checks on a machine without any X terminal
  (`LM_NO_TERMINAL_SHIM=1`, measured 2026-12-01): a console program whose project
  does not ask for a window is started directly, and `debug_run` brings its own
  console. Where a window is wanted and none exists, `run_without_debugger` now
  names the missing program and the two ways out instead of waiting in an IDE
  dialog. An installed `konsole` is not enough by itself: the IDE looks for the
  name held in `$TERM` (lazarus `ide/packages/ideproject/runparamoptions.pas:121`)
  and the process layer takes `konsole` only when `DESKTOP_SESSION` mentions kde
  (`components/debuggerintf/fcl-proc331/unix_process.inc:153-187`).

## 0.13.1 — 2026-11-18

### Blocking protection: no endless tool calls

- **stdin and process pipes:** `run_program`, `process_start` and `process_send`
  write stdin nonblocking with a 5 s deadline (`WriteInputWithDeadline` in
  `src/core/lm.tools.run.pas`). If the pipe is full and the child does not read,
  the process tree is stopped instead of holding the call forever. The session
  lock is not held during the write.
- **FIFOs and devices:** `DiskFileIsRegular` (`src/core/lm.tools.fsread.pas`)
  checks `fpStat`/`fpS_ISREG`; `read_file`, `write_file`, `edit_file`,
  `copy_file`, `move_file`, `search_files`, `project_create`, `open_file` and
  `open_project` refuse non-regular files. Reading/writing a FIFO can block
  forever.
- **IDE main thread:** `src/ide/lm.maintread.pas` gives up after 45 s even when
  the IDE action has already been accepted (`FFinished`/`FAbandoned`); the IDE
  side frees the handoff object itself after the action ends. The answer honestly
  says that the action may keep running and change the IDE, instead of "nothing
  happened". Modal dialogs must still be answered in the IDE window.
- **Build and status:** `build_project` takes at most `wait_ms` (default 20 s,
  max. 55 s); `build_status` and `ModalCaptionNow` wait at most 5 s for the main
  thread.
- **Tests:** 92 fpcunit cases, including `TestFifoIsRefused`,
  `TestProcessSendTimesOutOnUnreadStdin` and
  `TestHandoffGivesUpAfterStartedDeadline`; 91 live checks with FIFO/timeout
  sections.
- **Version:** 0.13.1 in `src/ide/lm.controller.pas`, `install_ide.sh`,
  `lazagent_mcp.lpk`; `run_tests.sh` checks equality.

## 0.13 — 2026-11-18

### Agent capabilities: files, processes and projects

- **Ten new tools (files and processes):** `delete_file`, `move_file`,
  `copy_file`, `create_directory` and `project_create` in
  `src/core/lm.tools.fs.pas`; `delete_file`/`move_file`/`copy_file` ask about IDE
  buffer conflicts and refuse without `force` before touching disk.
  `create_directory` creates parent directories, refuses file paths and deletes
  no trees.
- **Project scaffolder:** `project_create` creates `console`, `gui` and
  `library` projects with `.lpi`/`.lpr` (GUI additionally `.pas`/`.lfm`),
  `dsDwarf3` and `-gl`; existing template files only with `overwrite=true`.
- **stdin:** `run_program` has an optional `stdin` up to 65,536 bytes, sent
  byte-for-byte to the child before `CloseInput`.
- **Persistent processes:** `process_start`, `process_send`, `process_read`,
  `process_stop`, `process_list` in `src/core/lm.tools.run.pas`; reader thread,
  ring buffer (max. 60,000 characters), session lock, IDs `p1`…, stop via
  `StopProcessTree`, max. 32 sessions; tests with a `cat` roundtrip.
- **Tests:** 89 fpcunit cases (`TTestFileTools`, `TTestProcessSessions`,
  `TTestProjectScaffold` builds console/GUI/library with `lazbuild`), all green.
- **Live check:** 89 checks; new sections for file/process/scaffolder tools.
  `run_e2e.sh` reports 17 tools in the IDE-less server.
- **Version:** 0.13 in `src/ide/lm.controller.pas`, `install_ide.sh`,
  `lazagent_mcp.lpk`; `run_tests.sh` checks equality.

## 0.12 — 2026-11-18

### All 20 open TODO items — with an IDE that debugs itself

- **Registers (1):** `debugger_registers` returns `flags`/`bits` (eflags/rflags,
  software-decoded), `size_bytes`, `raw_bytes` for integers up to 64 bits and
  `raw_note` for SIMD/wide registers; the private
  `TFPRegisters.FRegisterList` is not invented.
- **Frames (2):** `TFramesPreloader` requests up to 24 frames via
  `TThread.Queue` on `dsPause`/`dsInternalPause` without blocking the debugger;
  the second look at `debugger_frames` is no longer the normal case.
- **Console (3):** own `TPseudoTerminal` with `ConsoleTty` on the global and
  project debugger properties; `lazagent_mcp.lpk` needs `LazDebuggerFp` and
  `Idedebugger`. Live: banner, input and answer from `lmconsole`.
- **Attach (4):** `InitDebugger([difInitForAttach])` when needed, `attach` in
  `debugger_state` with pid/status/since; the watchdog names `failed` after two
  seconds without a halt instead of silently claiming `accepted`.
- **Breakpoint actions (5):** `Actions`, `LogMessage`, `LogCallStackLimit`,
  `AutoContinueTime` and the event-log sink (`FInstalledSink` is reattached to
  the debugger on every state change); `debug_breakpoint_log` reads
  `LM checkpoint`. `bpaEvalExpression` remains the fpdebug dummy action.
- **Exception breakpoints (6):** `TExcPropHelper`, `DbgExceptionBreakpoints`
  for `raise`/`run_error`/`break_error` on global and project properties; the
  exception dialog is answered with `answer=ok` (Break). Live: set stops, clear
  lets the run continue.
- **Outline (8):** the three new fpcunit tests cover forward owner, method body
  and `default` visibility; `PascalOutline` in `src/core/lm.textscan.pas` is the
  verified parser.
- **Designer (9):** `ide_show_form`, `designer_list_controls`,
  `designer_add_control`, `designer_delete_control`, `designer_select_control`,
  `designer_set_property`, `designer_get_property`, `designer_undo`,
  `designer_redo`; `DesignerReady` searches the current or a loaded designer,
  `AddUndoAction` and `PersistentAdded(..., False)` avoid duplicates/GTK AV.
  Live with `examples/live_form`.
- **fpcunit (10):** `run_fpcunit_project` builds itself, starts with
  `--all --format=xml --file=<xml>` and returns `built/run/passed/failed/
  errored/ignored/output_slice`; suite/test filters checked live.
- **Root fields (11):** `read_file`/`list_dir`/`search_files`/`find_usages`
  carry `root` or `file`/`searched root`; `find_usages` uses the project
  directory.
- **Window manager (12):** `run_live_check.sh` starts `metacity` under Xvfb
  (fallbacks openbox/xfwm4/icewm) with `WM_PID` and traps.
- **Language (13):** tool texts/JSON fields English, README/TODO/CHANGELOG/
  LIMITATIONS/TOOLS German.
- **Version (14):** 0.12 in `src/ide/lm.controller.pas`, `install_ide.sh`,
  `lazagent_mcp.lpk` and CHANGELOG; `run_tests.sh` checks equality.
- **Example debug info (15):** `examples/live_project/lmcheck.lpi` has
  `dsDwarf3` and `-gl`, verified by
  `TestShippedExampleHoldsWhatTheIdeCheckNeeds`.
- **Tool texts (16):** `locals[]`, `value_kind`, `values[]`, `asked`, `flags`,
  `bits`, `raw_bytes`, `size_bytes`, `attach`, designer/FPCUnit tools are named
  in `TOOLS.md` and the answer texts.
- **Breakpoint line (18):** `BreakpointLineWarning`/`StripPascalLine` warn about
  empty/comment/declaration lines and lines past the end of the file;
  `breakpoint not set: <warn>` instead of silent success.
- **`value_kind` (19):** `WatchKindName` + `DbgLocalsArray`; `rdkUnknown` means
  `no value yet`, error means `error`.
- **Sink per expression (20):** `TEvalSink`/`FEvalSinks`, assignment via
  `asked`, missing answers as `asked but never answered`.
- **Build before debug (21):** `debug_run {build_if_needed: true}` builds first
  and answers `build before debug_run failed: ...` instead of a late error.
- **AV protection (23):** guards in breakpoint/register paths, `DbgForceStop`
  via `DoStopProject`, tools after project end return refusals instead of AV.

### Packaging

- `lazagent_mcp.lpk` listed `src/ide/lm.dbg.pas` twice; the duplicate `<Item>`
  entry is removed (`lazbuild lazagent_mcp.lpk` rc 0) so the release manifest
  carries no duplicate unit.

### Checks

- `./check_sources.sh src` rc 0.
- `./compile_mcp.sh` rc 0 (with/without IDE units).
- `./run_tests.sh` **Tests 79 0 0**.
- `./run_e2e.sh` rc 0 without IDE.
- `LM_SCRATCH_IDE=1 LM_LIVE_TIMEOUT=1200 ./run_live_check.sh` **rc 0, 80
  checks** against the `install_ide.sh` IDE: project/build, debugger, registers
  (flags/raw), locals (`value_kind`), expressions, breakpoint log, exception,
  designer, fpcunit, console PT, attach and AV guard.

## 0.11 — 2026-11-16

### Practice with an own project: evaluations, frames, state texts
- Exercise: "build a small program and test the functionality in practice".
  Result is a GUI project of five files (`/home/muckl/mcp_praxis/lmbudget`:
  `lmbudget.lpr`, `lmbudget.lpi`, `ubudget.pas`, `umain.pas`, `umain.lfm`),
  built via `build_project` (0 errors, initially two `DecimalSeparator`
  warnings, fixed via `edit_file`), stopped at `ubudget.pas:57` by clicking the
  `Auswerten` button (`xdotool`, window-specific), read via
  `debugger_frames`, `debugger_locals`, `debugger_registers`,
  `debugger_evaluate`, `debugger_values`.
- `debugger_evaluate` now also accepts `expressions` (list). Expressions are
  asked individually with 1.2 s spacing (`DbgEvaluateSpread`, `TEvalSpreadThread`)
  because the built-in debugger answers only one evaluation at a time
  (LIMITATIONS item 34, measured: four questions in one go — three answers lost).
- Answers in `debugger_values` carry the expression (`asked`) and the program's
  start number (`run`); the ring buffer was changed to six fields, text stays
  last so text containing `|` remains whole. The memo (`run`,
  `skipped_empty_answers`) sits at the top of the answer and no longer as the last
  line in the `values[]` ring — the IDE check otherwise counted the memos as
  answers and lost three checks.
- A single access error in `debug_breakpoint` immediately after the IDE check is
  recorded in `TODO.md` item 23; three reproductions did not bring it out.
- `debugger_locals` names the type (`type`) and marks lines the debugger itself
  rejects (`reported_by_debugger: error`); the answer warns that values the
  program has not written yet are raw memory contents.
- `debugger_state` distinguishes a running program from a halt: the text "the
  program stands still …" previously also applied to `running`.
- `debug_run` immediately refuses an impossible action instead of queueing it
  and hiding the refusal later in the note field (`CommandRefusal`,
  `src/ide/lm.ideapi.pas:1740`; measured after an IDE restart, when the debugger
  button only became available after a build).
- New guard rule in the source checker: rule 6 in `check_sources.sh` reports
  comparing a function result with the empty text in a condition when the
  function has an `out` parameter (LIMITATIONS item 35).
- Recorded what remains open in practice: `TODO.md` items 17 to 22 (empty answer
  line in series evaluation, breakpoint on a code line, unverified local values,
  order of expression answers, debugger button after restart, foreign client
  with a dead session).

## 0.10 — 2026-11-16

### Answer keys and the socket that is not inherited
- `debugger_locals` answers under `locals`, `debugger_values` under `values`
  (previously both under `answers`); tool texts name the keys, `TOOLS.md` now does
  too.
- `MarkListeningSocketCloseOnExec` in `src/core/lm.procutil.pas` sets the
  `FD_CLOEXEC` flag on exactly the listening MCP descriptor (inode from
  `/proc/net/tcp[6]`, descriptor from `/proc/self/fd`), called in
  `TMCPServer.Start`. A program started under the debugger no longer holds the
  port (`LIMITATIONS.md` item 22 on 'fixed').
- New fpcunit case
  `TTestListeningSocket.TestListeningSocketIsMarkedOnceAndCounted` on a real
  fphttpserver socket; found: `TFPHTTPServer.Active := True` does not finish on
  the main thread, and the accept thread remains stuck in `accept` after
  `Active := False` until a real connection wakes it.
- Tool count corrected: it is 64, not 66. The number comes from the IDE log
  (`lm.controller: 64 tools are registered`); a `grep -c` on the word names in the
  tools/list answer also counts schema fields.
- New items in `LIMITATIONS.md`: 33 (a breakpoint on a line without code never
  stops, and the IDE says nothing about it).

## 0.9 — 2026-11-16

### The profile takes over the built binary, and the check notices
- `install_ide.sh` copies the freshly built IDE binary into the profile
  (`~/.lazarus/bin/lazarus`), otherwise the next start runs an old piece without
  the new package (`LIMITATIONS.md`, item 31).
- `run_live_check.sh` compares the version of the running IDE with the one from
  `src/ide/lm.controller.pas` before every run and reports the difference;
  `LM_STRICT_VERSION=1` aborts with rc 3.
- Own Xvfb: without `DISPLAY`, `LM_SCRATCH_IDE` runs bring up their own display
  (item 32), measured 31 checks with rc 0.
- A new fpcunit case ties storage and check together:
  `TestShippedExampleHoldsWhatTheIdeCheckNeeds` checks on
  `examples/live_project` the breakpoint line outside comments, the routine
  AddUp, the program header and the members of `notinproject.pas` (73 cases).

### The check takes a project from storage
- `examples/live_project` (`lmcheck.lpr`, `lmcheck.lpi`,
  `notinproject.pas`, `examples/README.md`) is now the template that
  `tests/live_ide_check.py` copies, instead of constructing the project in the
  script. The same files can be opened by hand in the IDE; the examples explain
  their own particulars (DWARF line, console feature, the 1.2 second start).
- The class check by `code_outline` is now on `notinproject.pas`, which is
  deliberately not part of the project.
- Checks by the IDE check: 31 points, both against a manually started IDE and
  with `LM_SCRATCH_IDE=1` on its own storage and port (measured rc 0, 'help IDE
  answers on port 4599 after 2s').
- Pitfall when taking over a template: the check looked for the breakpoint line
  with marker `sum := a + b` and first found the sentence in the header comment
  — a breakpoint in a comment never fires, the program ran through (`last state:
  idle`). The check now takes the last line with the marker, and the comment in
  the example no longer names the marker literally.

## 0.8 — 2026-11-16

### Outline of a source including class membership
- `code_outline` now names fields, properties, constants and methods of a class
  with their visibility (`private`, `protected`, `public`, `published`,
  `strict private/protected`, `default`) and the class as scope.
- Measured on `ide/debugmanager.pas`: `members 189` (private 83, public 79,
  protected 24, default 3; field 26, procedure 104, function 43, const 9,
  destructor 2, property 3, constructor 2). On `src/ide/lm.dbg.pas`: `members 2`.
- Two traps fixed: `TakeName` swallowed the separator after a name
  (`A, B: Integer;` yielded only `A`), and an overflowing parameter list counted
  its second leaf as a field — `NameListAdd` now cuts itself, `ParenDelta` tracks
  open parentheses across lines.
- Tests: 72 fpcunit cases (two new for membership, two new assertions against
  overflowing lists), IDE check 31 points with two new checks on a throw unit
  with a class.

## 0.7 — 2026-11-16

### Frames directly after the halt
- `debugger_frames` now requests call stack and frames from the debugger itself
  (`TCallStackSupplier.RequestCount/RequestAtLeastCount/RequestEntries/
  RequestCurrent`, `TCallStackBase.CountLimited/LowestUnknown/HighestUnknown/
  SetHasAtLeastCountInfo`, `PrepareRange`); previously the first look could come
  back empty. Measured: 'frames after 1 attempt(s)' with `AddUp` on top
  (`LIMITATIONS.md` item 21).

### The check brings up its own IDE
- `LM_SCRATCH_IDE=1 ./run_live_check.sh` starts an IDE in its own storage on its
  own port, checks against it and shuts it down again (measured: rc 0, 29 checks,
  port reachable after 2 s).
- Needed for this: set `LastCalledByLazarusFullPath` in the adopted
  `environmentoptions.xml` to the started program, otherwise the IDE asks for its
  storage (`LIMITATIONS.md` item 29), and a look at window titles so a question
  does not wait until the deadline.
- Port occupancy is checked before the start (item 30).

## 0.6 — 2026-11-16

### Request frames instead of waiting
- `debugger_frames` asks the stack from the debugger itself
  (`st.PrepareRange(0, 24)`) when the IDE list is empty, and says openly that a
  second look is enough — instead of only pointing to the IDE.
- The IDE check counts the attempts and reports them ('frames after 1
  attempt(s): …'); it repeats up to three times.
- `LIMITATIONS.md` item 21 rewritten, `TODO.md` item 2 reduced.

## 0.5 — 2026-11-16

Registers with format, program list from `/proc`, and the truth about attaching
and console.

* `debugger_registers` understands `format` (default, hex, binary, octal,
  decimal, raw). The built-in debugger offers only its standard text picture per
  register, so the package also supplies `other_forms` with hex and binary
  computed from the debugger's number (`"hex $00481C20, bin
  10010000001110000100000"`).
* `debugger_processes` no longer stays empty: when the debugger names no
  programs, the package supplies the list from `/proc` (measured 300 entries) and
  says clearly in the note where it comes from. `max_items` counts.
* `debug_attach` now says openly that the debugger does not report a takeover,
  and after an empty answer asks for a check via `debugger_state`/
  `debugger_threads`. Measured: in the ready state the IDE accepts the attempt,
  nothing further happens — a program without debug information is silently
  ignored.
* The console is finally explained: the built-in Dwarf debugger creates no
  pseudo terminal (`TDebuggerIntf.GetPseudoTerminal` returns `nil`); in the whole
  IDE source only the GDB/MI debugger builds one. The IDE check records that the
  answer names the reason.
* IDE check grew to 29 points (registers in hex format, program list, console)
  and runs in five seconds; `LIMITATIONS.md` items 18, 19 and 20 were rechecked
  against the sources and rewritten.
* Packaging trap found: the IDE rewrites `lazagent_mcp.lpk` during installation,
  and the version line disappears (the commit with `0.3` ended without
  `<Version>`). `install_ide.sh` writes `PKG_VERSION` back after installation,
  and `MCP_SERVER_VERSION` in `src/ide/lm.controller.pas` is the source for
  `serverInfo.version` — measured `"version" : "0.5"` at `initialize`.

## 0.4 — 2026-11-16

### Raw registers from the running debugger

* `debugger_registers` no longer asks only the list the IDE fills for its CPU
  window, but the supplier of the running debugger (`TRegisterSupplier.
  RequestData`, `m.Registers.Supplier`). At a halt real values arrive: `rip`,
  `rsp`, `rbp` with numbers.
* New fields `thread_id` and `stack_frame`. Without them the package asks up to
  four threads and the outermost frame. If it finds nothing, the answer names the
  reason: state, number of questions, whether the supplier is reachable.
* The IDE check records what it sees: `debugger_registers reports real register
  values` and one point for frame 1 — it now answers its own values, unlike the
  outermost frame. Without a frame specification the tool collects what the IDE
  list already has.
* New in the IDE check: it clears the last session before opening (`close_project`
  with `discard_unsaved`) and gets its own project directory per run. Otherwise
  the IDE asks 'files changed on disk' and the build stalls on this question —
  measured with 603 s of standstill. After that: 26 checks in about four seconds,
  rc 0. Limits: `LIMITATIONS.md` 27.
* Path and limits are in `LIMITATIONS.md` item 18.

## 0.3 — 2026-11-16

### The running IDE is checked, not only measured

* New `tests/live_ide_check.py` with `run_live_check.sh`: 23 checks against a
  running IDE — open project, build, set breakpoint, pause, frames, local values,
  evaluate expression, set and confirm value, threads, state events, continue,
  `debug_stop`, `code_outline`, `ide_windows`, clean up (help project away, no
  child process). Measured: 'OK: the checks against the running IDE are
  fulfilled', five seconds against a warm IDE.
* `open_project` and `close_project` accept `discard_unsaved`: after an IDE start
  without a project the IDE holds a standard project with no file on disk, and
  previously the way to an own project was closed by the refusal (save dialog,
  which no agent can answer). Without a project `project_info` now clearly reports
  'no project is open in this IDE'.
* `debug_breakpoint` says when the named file is not built by the open project at
  all — a breakpoint that can never stop was the quietest dead end for autonomous
  runs (new: `BreakpointFileNote` in `src/ide/lm.ideapi.pas`).
* Deadlines everywhere: `run_live_check.sh` with `LM_LIVE_TIMEOUT` (900 s) and
  `LM_LIMIT_SEC` (600 s, every wait loop and every HTTP request caps itself at
  the remaining time), curl calls with `-m 20` (`smoke_mcp.sh`, `lmcall` pattern),
  `run_e2e.sh` listens to its probe and fetches it after at most ten seconds with
  SIGKILL (`stop_pid`). Proofs: `LM_LIMIT_SEC=3` -> rc 1 after 4 s, dead port ->
  rc 2 after 1 s.
* Newly documented traps (LIMITATIONS 24-26): element names of a handwritten
  `.lpi` (`DebugInfoType` in `<Linking><Debugging>`, `CustomOptions` in
  `<Other>`), `stopped` directly after `debug_run` (first see `running`), and the
  window 'execution finished' after a program that ends by itself.

## 0.2 — 2026-11-16

### Debugger over MCP

* New unit `src/ide/lm.dbg.pas`: talks to `DebugBossManager` /
  `TBaseDebugManager` of the IDE (replacement branch when IDE-internal units are
  missing).
* New and changed tools: `debugger_state` (including `allowed_commands`,
  `execution_point_file`/`-line`, `last_action_note`), `debugger_frames`,
  `debugger_select_frame`, `debugger_locals`, `debugger_evaluate`,
  `debugger_values`, `debugger_set`, `debugger_threads`, `debugger_registers`,
  `debugger_events`, `debugger_console`, `debug_console_input`,
  `debug_breakpoint` (set/list/remove/enable/disable/condition on the **live**
  list), `debug_run`, `debug_run_to_cursor`, `debug_step_to_cursor`,
  `debug_pause`, `debug_step_over`, `debug_step_into`, `debug_step_out`,
  `debug_stop`, `debug_detach`, `debug_attach`, `debugger_processes`.
* The start now hands the IDE action to a `TDeferredCmdThread`
  (`TLMIdeApi.StartCommandDeferred`) — synchronously the IDE deadlocked.
* New check before start: `DbgBlockingQuestion` recognizes the debug info format
  the IDE's debugger requires and names the way (`project_options` →
  `{"debug_info_type": "dwarf3"}`). Without it the IDE silently aborts the start
  and leaves a question window (`ide/main.pp:7360`, `ide/main.pp:7723`).
* `project_options` can now read and set debug info: `debug_info_type` (`auto`,
  `stabs`, `dwarf2`, `dwarf2_set`, `dwarf3`) and `external_debug_info`.
* Runs to the right line: `TLMIdeApi.EditorPlaceCaret` sets the caret in the open
  file and makes it the addressed one — the IDE runs to its caret line, and a
  tool call previously did not bring the caret there.

### Outline of a source

* `code_outline`: header, sections, uses names, types, routines and global
  variables of a file with line numbers — read through the IDE, an unsaved editor
  counts as the state being worked on.
* The outline itself lives in the core unit: `PascalOutline` in
  `src/core/lm.textscan.pas`, so it is testable without an IDE. Three new cases
  in `tests/test_mcp.lpr` (total 70) cover comments, strings, multi-line uses
  clauses, global `var`/`const` blocks and the distinction between declaration
  and body.
* Limit expressed, not hidden: no class membership, no unit resolution; the
  answer text says this and points to `find_definition`.

### IDE windows

* `ide_windows` shows what the IDE has on screen, including the questions waiting
  for an answer; `ide_close_window` answers or closes an index (with `confirm`,
  the main window is left untouched). This completes the old workaround
  "push the dialog away by hand" on the agent side.

### Working without pitfalls on unsaved files

* No implicit saving anymore: the editor tools use
  `LazarusIDE.DoSaveEditorFile` instead of `DoSaveAll`; writing happens when the
  caller says `save_file`/`save_all`.
* `save_project_as` makes a never-saved project real, without a question (units
  on disk, `CodeToolBoss.LoadFile` + `ui.Source`, `WriteProject`).
* New refusal patterns instead of dialogs: `VirtualProjectWorkNote` /
  `UnsavableWorkNote` in `save_all`, `close_project`, `open_project`,
  `add_search_path`, `project_add_file`, `build_project`.
* Ambiguous carried names in `find_usages`/`rename_symbol`: the answer names
  `ambiguous_files[]` and requires `unit_file` with a full path instead of
  guessing.
* Buffer view in the disk tools: `read_file view="buffer"`,
  `edit_file base=buffer|disk`, `write_file force=true`, `stale_editors[]`.

### Build and proof

* `check_sources.sh` (runs before `compile_mcp.sh` and `run_tests.sh`) checks
  five recurring error patterns (including `Exit(Result)` without assignment,
  `Spec[i]` beyond the end, freeing before use).
* `compile_mcp.sh` proves both build modes: with and without the IDE-internal
  units (`-dLM_HAS_IDEPROJECT`).
* Search paths in the `.lpk` as macros (`$(LazarusDir)/ide/packages/…`) — the same
  package builds on another installation without manual work.
* Tests: 67 fpcunit cases, all green.

## 0.1 — 2026-11-13/14

* First state of the package: MCP service (Streamable HTTP, `POST /mcp`, port
  4571) in the IDE process, 44 tools — disk and programs, IDE
  project/editors/build, debugger commands, CodeTools (references, hover,
  rename), build modes, compiler switches, IDE commands from an allowlist; options
  page (`Tools ▸ Options ▸ Environment ▸ lazagent_mcp`).
* Core units taken over from `/home/muckl/lazarus_agent` (`la.*` → `lm.*`).
* Proof of installation into a real IDE profile (`install_ide.sh`,
  `uninstall_ide.sh`), rollback documented.
