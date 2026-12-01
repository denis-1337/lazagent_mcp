# PROGRESS — state of lazagent_mcp

## What exists

A standalone design-time package `/home/muckl/lazagent_mcp` (package ID
`lazagent_mcp`, units `lm.*`) that runs an MCP service (streamable HTTP,
`POST /mcp`, port 4571) inside the running Lazarus 4.8.0 IDE process. 86 tools:
disk/programs, IDE project/editors/build, debugger (breakpoints, step commands,
call stack, locals, expressions, state events, attach), IDE windows, CodeTools
(find usages, hover, rename), build modes, compiler switches, IDE commands from
an allowlist. No UI beyond the options page
(`Tools ▸ Options ▸ Environment ▸ lazagent_mcp`), no LLM client.

27 units: 11 taken from the core of `/home/muckl/lazarus_agent` and renamed
(`la.*` → `lm.*`), 9 new for IDE and MCP, 5 registration/options.

## State 0.14.0 (2026-11-30)

Release preparation: licence, build on any machine, CI. Work happened on a
second machine (CachyOS, Lazarus 4.8 **Qt6**, FPC 3.2.2, gcc 16) instead of the
Debian-style tree the scripts assumed.

- **Measurements after the change** (`~/Projekte/lazagent_mcp`):
  `./check_sources.sh src` rc 0; `./compile_mcp.sh` rc 0 with both proofs;
  `./run_tests.sh` **Tests 94 0 0** (`build/run_tests.run.log`); `./run_e2e.sh`
  rc 0 (port 4599); `lazbuild lazagent_mcp.lpk` rc 0 (23296 lines, 0.8 s).
- **Why the old scripts broke here:** they listed
  `-Fu/usr/share/lazarus/4.8.0/...-gtk2` by hand. That directory does not exist
  on this machine and there is no gtk2 unit tree at all (`units/x86_64-linux/`
  carries `nogui, qt5, qt6`), so `compile_mcp.sh` died with
  `lm.config.pas(20,49) Fatal: Can't find unit LazFileUtils`. `lazenv.sh`
  replaces the guesses: directory from `lazbuild`/`readlink`, triple from
  `fpc -iTP -iTO`, widgetset from `ldd` of the `lazarus` binary
  (`libQt6Pas` -> qt6) or from the richest prebuilt tree.
- **Widgetset in the project:** `ScaffoldLpi` now writes
  `<MacroValues><Macro1 Name="LCLWidgetType" Value="qt6"/></MacroValues>` into
  the Default build mode. Proof of the limit: the smallest GUI project kept
  `-Fu…/lcl/units/x86_64-linux/gtk2 -dLCLgtk2` under plain `lazbuild`, while
  `lazbuild --ws=qt6` produced a 28 MB qt6 binary. Tests 93/94 cover the written
  value and the refusal of an unknown name; the scaffold build in the test suite
  passes because `run_tests.sh` exports `LM_WIDGETSET` and the test adds
  `--ws=`.
- **Headless IDE:** `LAZARUS_CONFIG_DIR` outranks `--pcp` for the package
  (`src/ide/lm.config.pas:150` reads it before `_BaseDir`): giving the install
  profile to a scratch IDE moved its service to port 4571 and the live check
  found nothing on 4599. Seeding the store (Version **attribute**, since
  `environmentopts.pp:992` reads `Version/Lazarus`; `LazarusDirectory` of the
  started binary; `--skip-checks=All`) removed every first-run dialog; an X
  terminal shim removed `Could not detect X-Terminal program`.
- **Debugger backend:** without a `<Config …>` entry the IDE debugs through
  `TProcessDebugger` (Caption '(none)', commands run/stop/environment). Seeding
  one is the difference between 62 and a full run. The GNU debugger reached 77:
  frames, registers (also hex), locals, evaluate, values and `debugger_set`
  worked, but local values had no type, the console stayed empty and
  `debug_stop` missed its deadline. The debugger that ships with Lazarus
  (`TFpDebugDebugger`, the entry is *Lazarus Debugger*) reaches **91 checks, none
  missing**, and that is what `run_live_check.sh` seeds now
  (`LM_DEBUG_BACKEND=gdb` asks for the other one on purpose).
- **CodeTools need the FPC sources.** The store of the scratch IDE had no
  `FPCSourceDirectory`, and that was the whole cause of the designer failures:
  the IDE refuses the wanted component name through
  `CodeToolBoss.RenamePublishedVariable` (ide/main.pp:12093) with `Include-Datei
  nicht gefunden "lcl_defines.inc"`, `find_definition` says "no declaration
  found", `hover_info` refuses. Seeding `/usr/lib/fpc/src` (any tree with an
  `rtl` folder) made add-with-name, set, read back, undo, redo, select and delete
  work; pointing `LazarusDirectory` at a different tree changed nothing.
- **Live check on this machine: 91 checks, none missing (2026-12-01).** Path:
  `install_ide.sh` (package 0.14.0 into the user profile), then
  `LM_SCRATCH_IDE=1 LM_LAZARUS_BIN=/home/muckl/lazarus-src/lazarus ./run_live_check.sh`
  with the store seeded for version, debugger, FPC sources and `LazarusDirectory`.
- **Terminal question measured (2026-12-01):** the same check passes with
  `LM_NO_TERMINAL_SHIM=1` on a machine holding no `xterm`, no `rxvt` and no
  `x-terminal-emulator` (only `konsole` and `alacritty`, and the IDE looks for
  neither: it takes `$TERM`, here `xterm-256color`). `run_without_debugger`
  answers with the missing name and the two ways out instead of standing in a
  dialog.
- **CI:** `docker/Dockerfile` (archlinux:latest + `fpc lazarus qt6pas gcc …
  xorg-server-xvfb openbox wmctrl xdotool`) and `.github/workflows/build.yml`.
  In the image: source check, unit compile, 94 tests and the HTTP e2e green.
  The IDE half was rehearsed in the image too (2026-11-30, `/tmp/ci_ide3.log`):
  `lazbuild` of the package rc 0, `install_ide.sh` rc 0, the scratch IDE answers
  on port 4599 after 3 s and the live check reached **77 ok, 12 missing there as
  well** - the same twelve checks and the same three causes as on the desktop.
  Rehearsed again on 2026-12-01 after the seeds above: **91 checks, none missing
  in the image too** (`FPC sources for the CodeTools of the helper IDE:
  /usr/lib/fpc/src`, `debugger backend of the helper IDE: fpdebug`), so the
  `continue-on-error: true` of that job is gone and both jobs gate.
  Three fixes came out of that rehearsal: `LAZARUS_CONFIG_DIR` has to point at
  the install profile so `run_live_check.sh` finds a store to seed (it still
  starts the scratch IDE with its own store), `LazarusDirectory` has to follow
  the `bin/lazarus` link (see `LIMITATIONS.md`, 0.14.0), and the image needs
  python-xlib. The workflow no longer uses `container: archlinux:latest`,
  because that image has no git for `actions/checkout`.
- **Licence:** Apache-2.0 (see `CHANGELOG.md`); SPDX header in all 39 source
  files; `NOTICE` names the FPC/Lazarus linking exception.

## State 0.13.1 (2026-11-18)

The 20 open TODO items from 0.12 are implemented: register flags/raw bytes,
frame preloading, program console through its own PT, attach status, breakpoint
actions and log, exception breakpoints, outline tests, designer tools, fpcunit
tool, root fields, window manager, language policy, example debug info, tool
texts, breakpoint warning, `value_kind`, sinks per expression, `build_if_needed`
and AV protection. New in 0.13: file tools (`delete_file`, `move_file`,
`copy_file`, `create_directory`), `project_create` for console/GUI/library,
`stdin` in `run_program` and persistent process sessions
(`process_start/send/read/stop/list`). 0.13.1 hardens blocking boundaries:
stdin writes with a 5 s deadline, FIFO/device guards, a deadline after IDE
actions that have already started, and bounded build/status waits. 92 fpcunit
tests, 91 live checks against the fresh IDE, `run_e2e.sh` without IDE
(17 tools). See `TODO.md`, `CHANGELOG.md` and `LIMITATIONS.md`.

## Checks (automated, without IDE)

| Check | Command | Result |
|---|---|---|
| IDE API chain complete | `./compile_mcp.sh` | **OK: all units compile**, 0 warnings (`build/compile_mcp.log`) — includes `lm.ideapi`, `lm.tools.ide/code/proj`, `lm.codetools`, `lm.mcp.*`, `lm.controller`, `lm.options`, `lm.register`, `lazagent_mcp` |
| Protocol and harness | `./run_tests.sh` | **92 tests, 0 failures, 0 errors** (`build/run_tests.run.log`) |
| HTTP in practice | `./run_e2e.sh` | **OK** (`build/e2e.out`): `initialize` with session, `tools/list` 17 tools, `tools/call read_file` → `1|muckl-System-Product-Name`, foreign Origin **403**, `GET /mcp` **405**, `DELETE` **204**; with token: missing **401**, wrong **403**, correct **200** |

Tests cover: `initialize` (version, session, `capabilities`, `serverInfo`),
notifications → 202 with no body, batching → clear refusal, broken JSON → -32700,
empty request → -32600, request without session → -32602, `ping`, unknown method
→ -32601, `DELETE` session, sender/Host/Origin rules, token rules, tool schemas
(`required`, types, `items`, `listChanged: false`), hiding tools, character budget
(`MCP_MAX_RESULT_CHARS = 40000`), `tools/call` with `content[]` +
`structuredContent`, tool errors as `isError`, missing required parameters,
unknown tool, and that a main-thread handoff is refused in a foreign wire, gives
up at the deadline, and the reclaimed action does not run later.

## Findings from the work (corrections forced by the tests)

* `tools/call` answered without a JSON-RPC envelope (only the bare result).
  Fixed in `src/mcp/lm.mcp.protocol.pas`: `ToolResultObject(...)` +
  `ResultText(idd, …)`.
* `HostIsLocal` dropped `[::1]:4571` (split at a colon). Fixed (bracket branch).
* `RunOnMainThreadTimeout` ignored its own deadline
  (`src/ide/lm.maintread.pas:385` compared against `_HandoffTimeoutMs` instead
  of `aTimeoutMs`) — without the fix the MCP service's 55 s boundary existed only
  on paper.
* The prebuilt FPC 3.2.2 units are **older** than the source under
  `/usr/share/fpcsrc`: `TFPHTTPServer` has no `Address` field there, the answer
  field is `Code` (not `ResponseNo`), `TRequest` has no `Document`. So binding to
  127.0.0.1 is impossible (see `LIMITATIONS.md` item 1) and the sender check is
  needed.
* The IDE registration page: `TIDEOptionsFrame` does not exist in 4.8.0; the base
  is `TAbstractIDEOptionsEditor` (`components/ideintf/ideopteditorintf.pas:70`);
  register with `RegisterIDEOptionsEditor(GroupEnvironment, TLMOptionsFrame, 2140)`.
  `TApplication.AddIdleHandler` does not exist — auto-start runs directly in
  `TLMController.Create`, because a listening port needs nothing from the IDE.
* Headless (without IDE) `CodeToolBoss.RenameIdentifier` + `ApplyChanges` return
  `true`, but do not write to disk. The error path is correct
  (`ErrorMessage = 'expected FooBar, but ZzzRenamed found'`). Therefore
  `rename_symbol` verifies afterwards and reports in `method` which path worked.

## Not yet proven (needs the IDE)

1. That the package starts in the IDE: `lazbuild --add-package` +
   `--build-ide=`, then the IDE start. Everything compiles; **linked** and started
   are separate questions.
2. That the IDE tools answer in a real IDE (`project_info`, `editor_*`,
   `build_project`/`build_status`/`build_messages`, `find_usages`, `hover_info`,
   `rename_symbol` on the success path, `ide_command`).
3. That the options page appears under `Tools ▸ Options ▸ Environment`, its
   buttons (start/stop/log) work, and read-only blocks writing tools.
4. That the server shuts down cleanly at IDE exit and restarts without an IDE
   restart.

These are exactly what `./install_ide.sh` and then `./smoke_mcp.sh` plus a pi
connection test show. Building the IDE binary takes minutes and changes the IDE
profile (backup to `~/.lazarus.bak`) — so it only runs after explicit approval.

## Deliberately out of scope

`LIMITATIONS.md` records them: no binding to 127.0.0.1 (sender check instead), no
`code_outline` from CodeTools (unit `simpleparser` missing on this system),
designer not formable (historical; since 0.12 via public FormEditingHook), no
fpcunit runs from the IDE (own tool since 0.12), no modal IDE dialogs answerable
from outside (windows tools since 0.12), debugger command-level, and disk tools
without a root list.

## Addendum: proof in a real IDE (disposable profile, `~/.lazarus` untouched)

Built into `/tmp/lazsrc_mcp` (source copy) with profile `/tmp/lazp_mcp`, binary
`/tmp/lazsrc_mcp/lazarus`; `--build-ide=` rc 0, 24 own units without warnings.
The IDE starts, the service listens by itself on 4571 (`GET` → 405, listener
`0.0.0.0:4571`), `smoke_mcp.sh` fully green (initialize/session, **44** tools,
`project_info` with `ide_version 4.8.0.0 (LCL)`, foreign origin 403, DELETE 204).
`tests/ide_drive.sh` additionally shows: `open_project`, `project_info`,
`editor_list/read`, `open_file`, `write_file`, `editor_edit` (change on disk),
`editor_revert`, `build_modes`, `project_options`, `build_status`, `save_all`
work; SIGTERM shuts everything down cleanly (port free again). Screen:
`/tmp/pi-shot-1794604803.png` — IDE with project, no modal dialog.

All defects open at the time are now **fixed and proven in the IDE** (next
section): buggy file list (`aList.Add(u.Text)` instead of `aList.Assign(u)`) plus
pre-check `CheckFileList`, `ide_command` via the numeric ID instead of the
translated name, `save_all` answers `ok`, `server.log` now lives in the profile
(and falls back to temp if the profile is not writable), and the tool count is
**42** — counting in the running IDE confirms 42; the earlier 44 was a miscount.

## Proof round in the running IDE (2026-11-14)

Disposable IDE: sources `/tmp/lazsrc_mcp`, profile `/tmp/lazp_mcp`, binary
`/tmp/lazsrc_mcp/lazarus`, example project `/tmp/lmct_proj` (`project1.lpr`,
`umain.pas`, `ucall.pas`). Driver was `curl` against `POST /mcp` with the
session ID from the answer header. Always **one** IDE; side windows closed.

### Logged tool check (live, with answer excerpts)

| Tool | Evidence |
|---|---|
| `initialize` / `tools/list` | `serverInfo lazagent_mcp`, protocol `2025-06-18`, **42** tools, every one with an `inputSchema` object |
| `project_info` | `ide_version 4.8.0.0 (LCL)`, units with `is_main`, `search_paths` after build with `lib` |
| `build_project` | First build 38 s (`job_id`, `elapsed_ms 38437`, `success true`, `error_count 0`), incremental 150–250 ms; output directory `lib/{project1.compiled,project1.o,umain.o,umain.ppu}` really new; after `unit_output_dir` change, `lib2` filled |
| `build_status` | `last_job` + `ide_building`; with open IDE question `modal_dialog` + `modal_note` |
| `build_messages` | error as `{"severity":"error","file":"…/project1.lpr","line":9,"column":11,"message":"Identifier not found \"Quadruple\""}` |
| `build_file` | `{"call":"DoBuildFile","modal_result":1,"meaning":"mrOk: …"}` |
| `run_program` | `exit=0 --output-- 301` after `editor_write` + build — the program really ran |
| `run_without_debugger` | `DoRunFile` → `mrCancel`, fallback `ecRunWithoutDebugging` executed (program start observed) |
| `ide_command` | `ecRunWithoutDebugging` → `enabled true, executed true`; `ecSave`/`ecSaveAll` → `enabled false` with clear text, nothing executed; forbidden name → refusal with allowlist in text |
| `editor_list/read/edit/write/close/revert` | followed `modified` changes, `edit applied (unsaved)`, `written and saved: …`, `DoCloseEditorFile`/`DoRevertEditorFile` with `modal_result 1` |
| `save_all` | `ok` |
| `open_file`, `open_identifier`, `find_definition` | tabs appeared; `open_identifier` → `mrOk`; `find_definition` with text fallback plus CodeTools reason |
| `project_add_file` / `project_remove_file` | `uextra.pas` in `project_info` then out again |
| `open_project` / `close_project` | after `close_project` `project_info` empty; after `open_project` back; build runs |
| `build_modes` | `list` (one build mode, options summarized), `set mode:"Default"` → `{"active_build_mode":"Default"}` |
| `project_options` | `get` (compiler switches), `set unit_output_dir` → `changed:["unit_output_dir"]` + rebuild in new folder |
| `find_usages` | declaration in `umain.pas` → `count 2` (CodeTools) **plus** `text_match_count 1-2` (project1.lpr, ucall.pas) with `note` |
| `hover_info` | `var aValue: Integer` on declaration; across unit boundary `declarations[]` with `verified: false` |
| `rename_symbol` | `renamed_count 2`, `method text_positions`, `editors_reloaded 1`, `complete false` + `remaining[]` (other files), green again after `edit_file` rebuild |
| `debug_state`, `debug_breakpoint` | `debugger state: none`; breakpoint via `ecToggleBreakPoint`; `list` names `source` (`.lps`) and `note` |
| Read-only | with `read_only: true`: `write_file`, `edit_file`, `run_program`, `editor_write`, `build_project`, `ide_command`, `project_options set` refused; `read_file`, `project_options get`, `build_modes list`, `debug_breakpoint list`, `find_usages` work |

### Defects this round found and fixed

1. **The build never finished.** Cause: the IDE held a modal window
   `Files on disk have changed:` open — triggered by our own disk-writing tools.
   Countermeasure: reload IDE buffers after writing (`RevertBuffer`,
   `RefreshCodeBufferFromDisk`, `ForceRefreshCodeBufferFromDisk` in
   `src/ide/lm.ideapi.pas`; IDE side `IdeAfterDiskWrite` in
   `src/ide/lm.tools.ide.pas`, installed only by that unit), answer fields
   `editors_reloaded` / `stale_editors` / `stale_note`, and
   `build_project`/`build_status` report `modal_dialog`.
2. **Read-only was holey.** `write_file`/`edit_file`/`run_program` wrote despite
   `read_only: true`, because the check existed only in four IDE tools. Now
   `TLMToolRegistry.ExecuteTool` checks centrally via `Writing`/`WritesFor`
   (`src/core/lm.tools.pas`), with four new tests (`TTestReadOnlyGate`).
3. **Rename reported success without writing.** `WordAt` checked the wrong
   position for word end; `RenameInText` found nothing, and the CodeTools path
   was interpreted as "already written". New: `WordBoundary` in
   `src/core/lm.textscan.pas`, honest verification against disk (`method`,
   `complete`, `remaining`, `missed_note`), tests `TestRenameActuallyWritesTheFiles`.
4. **`build_project` answer had `status` twice** — fpjson threw
   `Duplicate object member: "status"`. The job field is now `build_result`.
5. **`debug_breakpoint action:list`** read the stored `.lps` and said nothing
   about it. Now the answer names `source` and `note`, and the tool description
   says `set` is a toggle.
6. **`FindDefinition` without reason.** The message only said "no declaration
   found"; now the CodeTools reason is appended (`… - CodeTools says: Unit not
   found: ObjPas`) and the search supplies declaration lines.
7. Small items: `log_level` as option (before there was no way to reach debug
   level, so the buffer dispute was invisible), `WritableLogFileName` (profile
   not writable → temp folder), `SetConfigBaseDir` via `lm.register` (before,
   `LazarusIDE` was still `nil` when the unit loaded, the option lived in home).

### State of automated checks

`./compile_mcp.sh` → OK, 0 warnings. `./run_tests.sh` → **53 tests, 0 failures,
0 errors** (new: `TTestTextScan`, `TTestCodeTools`, `TTestConfigLog` incl.
`TestRingKeepsAndCountsLines`, `TTestReadOnlyGate`). `./run_e2e.sh` → green
(HTTP without IDE).

### Proof round in the GUI (2026-11-14, 05:00–05:20)

The IDE came from the disposable build `/tmp/lazsrc_mcp/lazarus` with profile
`/tmp/lazp_inst` and test project `/tmp/lmct_proj`.

1. **Options page exists**: `Tools ▸ Options` (Ctrl+Shift+O) →
   `Environment ▸ lazagent_mcp`. Visible: checkbox for server operation,
   auto-start and read-only, port (4571), token plus "new token", switch for
   senders outside 127.0.0.1, log level (`info`), plus "Start server",
   "Stop server", "Fetch log" and the log memo.
2. **Server restart without IDE restart** verified: "Stop server" →
   `ss -ltnp` shows no listener on 4571, `curl` returns `connection refused`,
   log says `mcp: the server stopped`, status line "Status: not listening",
   note "The server is stopped."; "Start server" →
   `lazagent_mcp listening on 127.0.0.1:4571 (42 tools)`, new session ID,
   `tools/list` again 42 tools. Repeated twice because a stray click can produce
   the same line as a hit.
3. **"Fetch log" works**: the note says
   `Log: 6 lines from memory, 0 failed write attempts, file: /tmp/lazp_inst/lazagent_mcp/server.log`.
   The count is new (`LogBufferLineCount` in `src/core/lm.log.pas`), because a
   memo with one visible line could not be distinguished from six lines. The ring
   itself was always fine — the new test `TestRingKeepsAndCountsLines` proves
   filling, overflow and clearing.
4. **"Apply" writes the options file**: `/tmp/lazp_inst/lazagent_mcp/config.json`
   with `enabled`, `port`, `token`, **`autostart`** (one word, not `auto_start`),
   `read_only`, `allow_non_loopback`, `log_level`.

### Install and uninstall (disposable profiles, never `~/.lazarus`)

* `LAZARUS_CONFIG_DIR=/tmp/lazp_inst LAZARUS_DIR=/tmp/lazsrc_mcp
  ./install_ide.sh --yes` → rc 0, profile backup `/tmp/lazp_inst.bak`, package
  registered in profile, IDE rebuilt (136620520 bytes), and the started IDE
  answered `smoke_mcp.sh` completely (`tools/list ok 42 tools`).
* **`lazbuild` 4.8.0 has no `--remove-package`** — the old path ended without
  effect with `Error: (lazbuild) Invalid option at position 3:
  "remove-package"`. The profile keeps the package in three places, and
  `uninstall_ide.sh` now rebuilds all three cleanly (`.uninstallbak` backup):
  `packagefiles.xml` (`UserPkgLinks`), `staticpackages.inc` and
  `miscellaneousoptions.xml` (`StaticAutoInstallPackages` — if the entry is
  missing there, the rebuild fails with `Error: (lazbuild) Cannot load package …
  It was marked for installation`).
* Both branches tested: with backup the script restores the profile (package
  gone), without backup it removes the three entries and rebuilds — IDE prefix
  shrinks from 136621080 to **133222688 bytes**, profile no longer names
  `lazagent_mcp`, and the started IDE does **not** listen on 4571 (`curl
  code=000`). The options/log folder is deliberately left and its path named.

### Smoke sequence extended (2026-11-14, 12:45–12:50)

`smoke_mcp.sh` now additionally calls **list_dir**, **search_files**,
**clear_build_messages** and **debug_state** — each only if the counterpart
exists (the headless service from `run_e2e.sh` knows only six disk tools, the IDE
answers with 42). Previously the question whether a tool exists was asked with
`grep '"name":"list_dir"'` — but fpjson writes `"name" : "list_dir"` with spaces,
so four lines said `skipped (not present)` even though the IDE listed 42 tools.
Now a Python evaluator decides via `result.tools[].name`. Result against the
running IDE: all four **ok**, `smoke_mcp.sh` rc 0. Thus all disk and read tools
have gone through the HTTP frame at least once live; only the debugger step tools
(`debug_step_into/-over/-out/-pause`) remain unproven, because no debug session
comes about in that environment (`LIMITATIONS.md` item 4).

The cycle **install → uninstall → reinstall** was also run on disposable profile
`/tmp/lazp_mcp`: after uninstall the package was absent everywhere and the IDE did
not listen on 4571; after `install_ide.sh --yes` (12:46, 0 errors) the binary was
136621080 bytes again and `tools/list` delivered 42 tools.

### Unsaved data: blind find locations fixed (2026-11-14, 13:20–14:20)

**Finding (live, in the user's IDE).** The active project was a **never-saved**
project: `project_info` answered `project_file: ""` with units `project1.lpr` and
`unit1.pas` (relative names, no project folder), the IDE process working folder
was `/home/muckl`, the files were in `/home/muckl/tmp`. `find_usages` on `Form1`
in `unit1.pas:19` answered `count: 1`, `text_match_count: 0` — the location
`/home/muckl/tmp/project1.lpr:25` (`Application.CreateForm(TForm1, Form1);`) was
silently missing. Cause: without a project folder, relative unit names went
unresolved into the file list, `ReadTextLines` did not find them and said nothing,
and `PositionArgs` allowed disk files only (`file not found: unit1.pas`).

**Fix (five units, no new IDE assumption invented).**

* `src/core/lm.projectpaths.pas`: `PathIsAbsolute`, `SameUnitBaseName` and
  `SourceFileCandidates(aName, aProjectDir, aKnownNames, aExtraDirs, aCwd, aOut)`
  — candidates in this order: the absolute name itself, the project folder, the
  folder of an open IDE file with the same carried name, folders of already
  resolved files, finally the IDE working folder. Nothing is guessed; the caller
  checks existence.
* `src/ide/lm.ideapi.pas`: `CollectSearchFilesEx(aList, aBufferOnly, aUnresolved,
  aFromHistory)` (three passes — direct anchors first, then learned folders,
  finally folders of open files remembered by the IDE:
  `TLMIdeApi.RecentOpenFileNames` via `IDEEnvironmentOptions.GetRecentFiles
  (irhOpenFiles, …)`; needed because restored editors of a never-saved project
  carry only `unit1.pas`).
* `src/ide/lm.ideapi.pas`: `ReadEditorTextByFileName` first checks the IDE editor
  list; disk only as fallback; `TLMIdeApi.WriteFileThroughEditor` writes through
  the editor (`RevertBuffer`, change text, `DoSaveEditorFile`) instead of
  `TStringList.SaveToFile`.
* `src/core/lm.projectpaths.pas`: `CandidateList` carries all folders; duplicates
  removed; `path`/`root` fields in `find_usages` and `read_file`.
* Tests: `TestProjectPathCandidates`, `TestProjectPathFindFile`, plus live IDs
  from the IDE session list. Result: 53 tests, 0 errors (from 53 before the fixes;
  no new failures). Live IDE: `find_usages` finds project1.lpr now, `count 2`,
  `root: /home/muckl/tmp`; rename from disk writes both files, `editors_reloaded 1`.
  A file with unsaved editor changes is read from the buffer (`source:
  ide_buffer`); a never-saved source with no disk file is reported as
  `unsaved_buffer_files` and remains readable.

### Silent sources fixed: ambiguity, overwritten IDE work, two access errors (2026-11-14, 14:30–17:40)

* **Ambiguous carried names** (two `unit1.pas`): `find_usages`/`rename_symbol`
  now list `ambiguous_files[]` (`name`, `used`, `also_exists[]`) plus
  `ambiguity_note`; rename with a relative ambiguous name refuses instead of
  writing; `project_info` resolves names and marks `resolved`,
  `in_ide_buffer_only`, `units_not_found`. IDE working folder moved to last
  resolution stage.
* **Never-saved source** `never_saved.pas`: `rename_symbol` includes buffer names
  in CodeTools; live result `renamed_count 2`, `method codetools`,
  `files_written []`, `unsaved_buffer_files [...]`, `complete true`; editor shows
  new name. Disk tools read/edit buffer with `base`/`view`; `write_file` refuses
  unsaved editor work unless `force=true`; `edit_file` needs `base`; `read_file`
  `view="buffer"` reads editor text.
* **Two AVs** in `find_usages`/`hover_info` when IDE manager/editor structures
  were nil; guarded with early checks and try/except, clear errors.
* **Silent CodeTools failure**: unit resolution missing due incomplete FPC source
  (`objpas.pp`); tools now return text matches plus reason instead of `count 0`.
* **Tests**: 67 tests at that point, 0 failures; new tests for ambiguity,
  unsaved buffers, and no-code warnings.

### Real IDE integration from original sources: working without storage pitfalls (2026-11-15, 22:00 – 2026-11-16, 01:30)

* Built with `/home/muckl/src/lazarus_4_8` and profile `~/.lazarus` after backup;
  install/uninstall scripts, package version restored after IDE rewrites.
* IDE startup, options page, server restart, read-only gate and tool count 69 all
  proven live.
* Pitfalls solved: IDE rewrites `.lpk` and drops empty version fields; package
  metadata saved in profile; `install_ide.sh` restores version; `run_tests.sh`
  checks `.lpk`/source version equality; uninstall removes three profile lists.
* `run_live_check.sh` starts scratch IDE on port 4599 with own profile; Xvfb/WM
  handling; version warnings; port occupancy check.

### Still open

* Debugger step tools (`debug_step_into/-over/-out/-pause`) not exercised live
  until 0.12; now covered by 0.12 live checks.
* Attach status only `failed` for symbol-less processes (item 20).
* Console only FpDebug (item 19).
* Raw register data limited to integers up to 64 bits (item 18).
* UI automation/screenshots deliberately not built.

## Outline from pattern text: `code_outline` (2026-11-16)

`code_outline` returns sections, uses names, types, routines, globals and class
members with line numbers. Large IDE unit `ide/debugmanager.pas` with
`max_items 3000`: `counts {routines 163, members 189, types 20, uses_names 83,
globals 1, sections 3, other 1}`, `truncated false`; members by visibility
`private 83, public 79, protected 24, default 3`, by kind `field 26, procedure
104, function 43, const 9, destructor 2, property 3, constructor 2`. Example
`{'kind':'member','name':'FEventDialog','line':87,
'scope':'TDebugEventLogManager','detail':'private field'}`. In
`src/ide/lm.dbg.pas`: members 2 (`Res` in `TEvalSink`, `StateChanged` in
`TDbgWatcher`). Live check uses test unit to verify class members and scope.

Limits: forward declaration/meta type opens no member range; method body inside
class names members but locals are not fields; `default` means no visibility line,
not private. CodeTools outline API needs missing `simpleparser`; `Explore` returns
true but nodes inaccessible. Six parser traps fixed: strings ignored, multi-name
uses, global var/const first-line names, interface declaration not opening body,
`TakeName` separator bug (`A, B: Integer;`), parameter parentheses across lines.
Workaround: `read_file` offset, `search_files`, `ecViewUnitInfo`.

## Debugger round in the running IDE (2026-11-16)

Proven (disposable project `/home/muckl/tmp/lmcon`, breakpoint line 14):
- `debug_run` paused, execution point line 16, real `lmcon` process, FpDebug
  internal Dwarf backend, no leftover IDE window.
- frames 5, top `AddUp(1, 10, '')`; locals `a=1,b=10,sum=11,twice=0`; set `sum:=42`
  then evaluate `42`; threads; frame selection; run/step-to-cursor line 16;
  events trace; `ide_windows` count 11→10 after closing assembler window; `ide_read`
  and console text work; `process_list` sees the program; `debug_stop` clean.
- 21 debugger tools at that time; 29 live checks; `run_live_check.sh` timeout
  900 s, program limit 600 s; request clamped to remaining time; `LM_LIMIT_SEC=3`
  rc1 after 4 s, dead port rc2 after 1 s.
- Causes fixed: deferred start thread + DWARF debug-info requirement;
  `DbgBlockingQuestion`; 0.11 gaps register/console/attach/frames/MCP-port
  inherited.

## Registers while paused: path to the debugger supplier (2026-11-16)

`FRegisters.Supplier := FDebugger.Registers` at `ide/debugmanager.pas:3674`;
`TRegistersList` entries per thread/frame; `RequestData`; `ddsValid`;
`TFPRegisters.RequestData` fills frame 0 from thread register list, other frames
from call stack entry register lists. `TDebuggerDataState` in
`LazDebuggerIntf`. Display formats: enum exists but FpDebug usually only
`default`; package computes hex/binary, `DbgNumberFromText`, `DbgToBin`;
`IntToBin` absent here. Register raw data 0.12: flags/bits for eflags/rflags,
raw bytes integers up to 64 bits, raw_note for SIMD/wide; limits remain.

## Frames per frame and own folder per run (2026-11-16)

Live check creates own `/tmp/lm_live_check/run-<time>` folder per run and cleans
old runs; build no longer sees timestamp changes/questions. Frame selection
parameter works; registers per frame verified; IDE check uses separate folder and
fresh project copy from `/home/muckl/lazcheck`.

## Formats, programs and the open console (2026-11-16)

`debugger_registers` format enum: default/hex/binary/octal/decimal/raw; FpDebug
mostly supports default; package supplies `other_forms` (hex/binary). Console:
debugger's `GetPseudoTerminal` nil, only GDB/MI creates PT,
`TDebugManager.InitPseudoTerminal` empty in 4.8, `HasConsoleSupport` compiled;
package since 0.12 creates own PT and sets both global/project properties; banner
`lmconsole ready`, input `grue`, answer `read: grue`. Without PT, console
answer names `run_program`/`run_without_debugger`.

## Request frames instead of waiting (2026-11-16)

Call stack supplier `TCallStackSupplier` with `RequestCount`,
`RequestAtLeastCount`, `RequestEntries`, `RequestCurrent`; `TCallStackBase` has
`CountLimited`, `LowestUnknown`, `HighestUnknown`,
`SetHasAtLeastCountInfo`, `PrepareRange`. `DbgFramesArray` uses these when IDE
list empty. Live: frames after 1 attempt; no second look; rc0 29 checks.

## The check creates its own IDE (2026-11-16)

Scratch IDE profile `/tmp/lm_pcp_check`, port 4599, Xvfb display 99; version
warning; own folder per run; no modal question. `run_live_check.sh` rc0 with 38
checks at that time.

## Call stack while paused: request it ourselves (2026-11-16)

Same supplier path; `TCallStackBase.PrepareRange`; live frames AddUp etc.; 1
attempt. Remaining: second thread and `FrameDataState` not returned.

## Outline with class membership (2026-11-16)

Parser supports class members with visibility and scope; live `code_outline`
finds `Count` property etc. Six traps fixed as above; test unit
`lm_outline_probe.pas`.

## The check uses a shipped project (2026-11-16)

`examples/live_project` with `lmcheck.lpi/.lpr`, `notinproject.pas`; check copies
it to `/tmp/lm_live_check`; project has DebugInfo dsDwarf3 and CustomOptions
`-gl`; check builds and stops at `AddUp`.

## The profile adopts the binary, check watches display/storage (2026-11-16)

`install_ide.sh` copies binary into `~/.lazarus/bin/lazarus`; check compares
running IDE version with `MCP_SERVER_VERSION`; `LM_STRICT_VERSION=1` aborts rc3;
Xvfb fallback; trap fixes.

## Unified answer keys, socket survives no exec (2026-11-16)

`debugger_*` answers use `asked`/`values[]`, `locals[]` with `value_kind`,
`registers[]`; `FD_CLOEXEC` on listening socket found via `/proc/net/tcp` and
inode; fpcunit `TTestListeningSocket`; port not inherited by debugged program.

## Practice: a GUI project through all tools (2026-11-16)

Created GUI project, added button, set caption, selected/deleted, opened form,
built with `lazbuild`, debugger run, console etc. 0.12 live check 80 checks all
green; designer tools and fpcunit run.

## 0.13/0.13.1: file, process, scaffolder and blocking protection (2026-11-18)

- 10 file tools, project_create templates (console/gui/library), run_program
  stdin, persistent process sessions (max 32, 60k chars, bounded read/stop).
- Blocking audit: stdin nonblocking + 5 s deadline, FIFO/device guards via
  `fpS_ISREG`, IDE handoff 45 s after start, IDE hooks 45 s, modal/build status
  5 s, build poll max 55 s, `process_stop` bounded reader wait.
- 92 fpcunit tests, 91 live checks green; version 0.13.1; all docs English as of
  this translation pass.
