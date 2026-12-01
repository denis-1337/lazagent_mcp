# Limits — what is not proven to work, and how to work around it

Every point was checked on this machine (Lazarus 4.8.0, FPC 3.2.2, Linux
x86_64), not guessed. The verification steps are included.

## 0.14.0: builds on other machines, the headless IDE, and what still fails

- **`lazbuild` does not read the widgetset of the project.** A `.lpi` with
  `<MacroValues><Macro1 Name="LCLWidgetType" Value="qt6"/></MacroValues>` still
  builds with `-Fu.../lcl/units/x86_64-linux/gtk2 -dLCLgtk2` (measured with the
  smallest GUI program). `lazbuild --ws=qt6` reaches qt6. The IDE does honour
  the project value, so `project_create` writes it and the scripts pass `--ws`.
- **A store that `lazbuild` wrote is a store the IDE asks questions about.**
  Three came up in turn: the FPC and Lazarus directories, "Welcome to Lazarus
  IDE" and "Upgrade configuration" (lazarus `ide/main.pp:1345`). The last one is
  not skippable: it compares the stored version with the version of the running
  IDE, and that version sits as an **attribute** in a store the IDE upgraded
  (`<Version Value="112" Lazarus="4.8"/>`), while a lazbuild store has no Version
  node at all (lazarus `ide/packages/ideconfig/environmentopts.pp:992`).
  `run_live_check.sh` seeds the attribute, starts with `--skip-checks=All` and
  sets `LazarusDirectory` to the tree of the binary it starts.
- **A terminal window is only needed when the project asks for one.** The IDE
  starts a console program directly as long as Project Options > Run Parameters
  > Launching application is off, and the check passes all 91 of its checks on a
  machine without any X terminal (measured 2026-12-01, `LM_NO_TERMINAL_SHIM=1`).
  A project that does ask, and the plain IDE with a console program under the
  debugger (`ide/packages/idedebugger/processdebugger.pp:195` shows
  `Exception while creating process: …`), need a terminal program: the process
  layer takes `x-terminal-emulator, xterm, aterm, wterm, rxvt, xfce4-terminal`
  and `konsole` only when `DESKTOP_SESSION` mentions kde, and raises
  `Could not detect X-Terminal program` otherwise (lazarus
  `components/debuggerintf/fcl-proc331/unix_process.inc:153-187`). The IDE run
  command looks for the program named by `$TERM`, so `xterm-256color` in a plain
  shell finds nothing (`ide/packages/ideproject/runparamoptions.pas:121`). An
  installed `konsole` is then passed by, which is why a KDE machine can still
  fail. `run_without_debugger` names the missing program and the two ways out
  instead of standing in the IDE, and `debug_run` needs no window here at all:
  the package hands the debugger a console of its own.
- **An IDE store without a debugger backend has no debugger.** Its
  `debuggeroptions.xml` carries `<Backends Version="1"/>`, so the manager answers
  `debugger_backend: "(none)"`: that is `TProcessDebugger`, Caption '(none)'
  (lazarus `ide/packages/idedebugger/processdebugger.pp:234`), commands only run,
  stop and environment (:215). Nothing stands still then, so no breakpoint, frame
  or local value of the check can succeed. Seeding a backend moved the live check
  from 62 green checks to 77 (gdb) and to all 91 (the Lazarus debugger).
- **Two debugger backends answer differently, and the package follows the one
  that comes with Lazarus.** In the IDE the entry is called *Lazarus Debugger*,
  class `TFpDebugDebugger` (lazarus
  `components/lazdebuggers/lazdebuggerfp/fpdebugdebugger.pas:5084`), and it is
  what the IDE writes when the entry is picked by hand
  (`<Config ConfigName="Default" ConfigClass="TFpDebugDebugger" Active="True"/>`).
  Measured 2026-12-01 with the same live check: with it **all 91 checks answer**,
  local values carry their type, `debugger_console` reads the program, and
  `debug_stop` ends the session. Behind the GNU debugger (`TGDBMIDebugger`) the
  same check stops at 77: local values of the kind `preprinted` carry no `type`
  (`TLocalsValue`, lazarus `ide/packages/idedebugger/idedebuggerbase.pas:244`,
  has only name, value and `ResultData`, so `TypeName` stays empty - type and
  value do arrive over `debugger_evaluate` and `debugger_values`), the own
  console of the package stays empty (`debugger_console` answers "nothing
  arrived on the console since the last look"), and `debug_stop` needs longer
  than its deadline. `run_live_check.sh` seeds the Lazarus debugger and only
  takes the GNU one when `LM_DEBUG_BACKEND=gdb` asks for it; the gdb path is
  documented rather than chased, because the debugger that ships with Lazarus is
  the target here.
- **CodeTools needs the FPC sources of the machine, and so does the designer of
  the package.** A store without `FPCSourceDirectory` parses nothing: the IDE
  searches `SearchFPCSrcDirCandidates`, `find_definition` answers "no declaration
  found", `hover_info` refuses, and a new component name in the designer is
  refused with `Die Variable im Quelltext kann nicht umbenannt werden` plus
  `Include-Datei nicht gefunden "lcl_defines.inc"` in the Codetools messages
  (lazarus `lcl/graphics.pp:20`; the rename runs through
  `CodeToolBoss.RenamePublishedVariable` in lazarus `ide/main.pp:12093`, and
  `ApplyBossResult(lisUnableToRenameVariableInSource)` follows at `:12097`).
  Measured: the same store with `<FPCSourceDirectory Value="/usr/lib/fpc/src"/>`
  ran the whole designer chain through (add with the wanted name, set, read back,
  undo, redo, select, delete), while pointing `LazarusDirectory` at another tree
  changed nothing. `run_live_check.sh` now seeds the first FPC tree that carries
  an `rtl` folder (`LM_FPC_SRC_DIR=/path` overrides). In the IDE: Extras >
  Options > Environment > Files > FPC sources.
- **The CI image needs its own steps.** `archlinux:latest` has no git (measured:
  `docker run --rm archlinux:latest command -v git` prints nothing), so
  `actions/checkout` cannot run in it; the workflow checks out on the runner and
  builds `docker/Dockerfile` itself. In the image the IDE lives as a **link** in
  `bin/` of its profile: `dirname` of that link gives `bin/`, and an IDE started
  with such a `LazarusDirectory` builds nothing but answers `internal error:
  Access violation … GETMSG, line 142 of etfpcmsgfilepool.pas`. Following the
  link (`readlink -f`) fixes it. Reading the window titles needs python-xlib,
  answering them needs xdotool.
- **`open_file` refuses a path whose folder is missing.** A buffer in a folder
  that does not exist leaves the IDE asking where the buffer should go, a dialog
  no agent can answer, and the call ran into its deadline (measured 0.14.0 with
  `/tmp/lm_live_check/last/lmcheck.lpr` -> `answer from open_file failed: timed
  out`). A new file inside an existing folder stays allowed: that is the editor
  buffer `write_file` fills.

## 0.13.1: file, process and project limits

- Persistent process sessions use pipes, not a PTY. Interactive programs that
  require a terminal still need `debugger_console` (FpDebug) or a separate PTY
  driver; `process_*` reads/writes stdin/stdout.
- `delete_file`, `move_file` and `copy_file` work on single files; directory
  trees are not deleted recursively.
- `project_create` supplies templates (console/gui/library), not a full project
  wizard with dependencies, compiler options or build modes.
- Screenshots and UI automation are deliberately optional and were not built in
  0.13.1.
- **FIFOs/devices are refused:** `read_file`, `write_file`, `edit_file`,
  `copy_file`, `move_file`, `search_files`, `project_create`, `open_file` and
  `open_project` check `fpS_ISREG` and answer `not a regular file`. A regular but
  very large/slow volume can still take long; that is work, not endless waiting.
- **Already running IDE actions cannot be cancelled:** IDE-main-thread tools give
  up after 45 s and say the action may still continue and change the IDE. A modal
  window stays open until someone answers it in the IDE window; `ide_windows`
  names it.
- **stdin/pipe deadlines:** `run_program` and `process_send` write nonblocking
  with a 5 s deadline; on expiry the process tree is stopped. `process_read`
  waits max. 5 s; `process_stop` ends the tree and waits boundedly for the
  reader. Extremely slow processes can still cost time, but cannot hang a tool
  call forever.

## 1. The server does not only listen on 127.0.0.1 — it **rejects** foreign senders

The installed FPC 3.2.2 `fphttpserver` ppu has no `Address` field at
`TFPCustomHTTPServer`: `Error: identifier idents no member "Address"`. The source
under
`/usr/share/fpcsrc/3.2.2/packages/fcl-web/src/server/http/fphttpserver.pp:188`
already has it — but is newer than the ppu built here. Binding to `127.0.0.1` is
therefore impossible.

Replacement: the service checks the sender address per request
(`ARequest.RemoteAddr`) and answers **403** when it is not loopback
(`127.0.0.0/8`, `::1`, `::ffff:127.0.0.1`). It also checks `Host` and `Origin`
(DNS-rebinding protection) and optionally a bearer token.

Workaround: for another machine, enable `allow_non_loopback` **and** set a
token, or use a tunnel (`ssh -L 4571:127.0.0.1:4571`). Without a token the switch
is open — the options page says so clearly.

## 2. `code_outline` is pattern text, but class structure is included

`code_outline` returns header, sections, uses names, types, routines, global
items **and class members** with line numbers. Measured on a large IDE unit
(`ide/debugmanager.pas`, `max_items 3000`):
`{"counts":{"routines":163,"members":189,"types":20,"uses_names":83,
"globals":1,"sections":3,"other":1},"truncated":false}`. Members by visibility:
`private 83, public 79, protected 24, default 3`; by kind: `field 26,
procedure 104, function 43, const 9, destructor 2, property 3, constructor 2`.
Example: `{'kind':'member','name':'FEventDialog','line':87,
'scope':'TDebugEventLogManager','detail':'private field'}`. In our unit
`src/ide/lm.dbg.pas`: `members 2` (`Res` in `TEvalSink`, `StateChanged` in
`TDbgWatcher`). The live IDE check fixes this with a test unit
('code_outline names class members with visibility',
'a member names its class as scope').

What the pattern text **cannot** do: a forward declaration (`TFwd = class;`) or
a meta type (`TMeta = class of TObject;`) opens no membership range — both are
named as types, but their later definition does not count toward them; a method
body **inside** the class (`procedure TFoo.Bar; begin … end;` on one line) is
named as a member, but its local quantities are not fields; and `default` in the
last column means 'the class had no visibility line before this member', not
'the member is private' (Pascal rules are not applied). Units are not resolved,
directives are not evaluated. `CodeToolBoss.Explore(...)` compiles and returns
`true`, but the node types are inaccessible — the CodeTools outline API depends
on `simpleparser` (`TSimpleParser`, `TCodeTreeNode`), which exists neither as
source nor ppu here (`Fatal: Can't find unit simpleparser`). For verified
declarations use `find_definition`; the `code_outline` answer says this.

Six traps fixed by the scanner (all in tests): string content is ignored
(otherwise `in 'lm.other.pas'` counts as a uses name); a uses clause with several
names on one line; a global `var`/`const` block without a name on the first line;
a routine **declaration** in the interface does not open a body (otherwise local
variables of following routines would look global); `TakeName` swallowed the
separator after a name, so `A, B: Integer;` produced only `A` until
`NameListAdd` got its own cut; and an overflowing parameter list
(`procedure Res(Sender: TObject; ASuccess: Boolean; ResultText: String;` /
`ResultDBGType: TDBGType);`) counted its second leaf as a field until
`ParenDelta` tracked open parentheses across lines.

Workaround: `read_file` with `offset`, `search_files` (regular
`procedure|function|class|interface|implementation`), or `ecViewUnitInfo`
through `ide_command` — that opens an IDE window, which can be closed with
`ide_windows`/`ide_close_window` (item 7).

## 3. Renaming: CodeTools does not write in the IDE either — the text path is the way

Checked in a live IDE (disposable IDE with its own profile):
`CodeToolBoss.RenameIdentifier` and `ApplyChanges` report success, **but files on
disk stay unchanged** — headless as well as in the IDE. The protocol says:
`codetools rename left /tmp/.../umain.pas unchanged; renaming at the found
positions instead`. `rename_symbol` therefore renames textually at the positions
CodeTools reports and answers `"method":"text_positions"`.

A real bug was in our word-boundary check: `WordAt` checked the character at
`aPos + 1` as word end — that is the word's second character, so `RenameInText`
found **nothing everywhere** (yet answered "success"). Replaced by
`WordBoundary(aText, aPos, aWord)` in `src/core/lm.textscan.pas`;
`TestRenameActuallyWritesTheFiles` reads the file after renaming and requires the
new name.

Text-path costs: the IDE undo chain does not know the change, and the "modified"
marker may be wrong. Rule: if the IDE buffer was clean before the call, reload it
after writing (`editors_reloaded` in the answer); if it held its own unsaved
changes, it remains and the answer names `stale_editors` with `stale_note`.
Cross-unit renames remain incomplete while CodeTools cannot resolve units (item
13): the answer uses `complete: false`, `remaining[]` and `missed_note` to name
every place still carrying the old name — a silent partial rename is impossible.

## 4. Debugger: controlled, start needs DWARF, three limits remain

The debugger is controlled through its IDE places: `DebugBossManager` (global,
unit `DbgIntfDebuggerBase`) as `TBaseDebugManager`
(`ide/packages/idedebugger/basedebugmanager.pas`). This provides breakpoints,
call stack, threads, locals, expressions, state events and step commands —
measurements in `PROGRESS.md`.

What the first version could not do is history and is here because the causes
matter: `debug_run` opened a window `Running your application with debugger`,
**no program process** appeared, and the call ran for 120 s. Two causes, both
fixed:

1. **Start synchronously in the main thread** — the start needs the free main
   thread because the IDE collects debugger events there. Today
   `TLMIdeApi.StartCommandDeferred` (`src/ide/lm.ideapi.pas`) hands the command
   from a `TDeferredCmdThread` and the answer comes immediately
   (`last_action_note` names the completed command).
2. **Debug info format did not match the debugger** — `TMainIDE.DoInitProjectRun`
   (`ide/main.pp:7360`) asks whether to switch to DWARF when `dcrDwarfOnly`
   applies and `DebugInfoType` is not `dsDwarf2`/`dsDwarf2Set`/`dsDwarf3`, and
   `DoRunProjectWithDebug` (`ide/main.pp:7723`) silently aborts for anything else
   (`if (DoInitProjectRun <> mrOK) or (ToolStatus <> itDebugger)`). The question
   window was why nothing ran. Today `DbgBlockingQuestion` (`src/ide/lm.dbg.pas`)
   checks exactly these conditions and `debug_run` answers with the way
   (`project_options` → `{"debug_info_type":"dwarf3"}`). Measured: no windows,
   and after the change a breakpoint reliably stops the program.

Limits remaining in 0.13.1: item 18 (raw register data), 19 (console only for
FpDebug), 20 (attach without debugger feedback).

## 5. Form designer: API limits instead of "not formable"

Since 0.12 the form designer is controlled through the public `FormEditingHook`
interface (`components/ideintf/formeditingintf.pas`) and
`TComponentEditorDesigner`. Tools: `ide_show_form`, `designer_list_controls`,
`designer_add_control`, `designer_delete_control`, `designer_select_control`,
`designer_set_property`, `designer_get_property`, `designer_undo`,
`designer_redo`.

What remains: tools work on the **currently open form**, not an arbitrary
`.lfm` file; a designer that is not current is found via `ecToggleFormUnit`
(searching `FormEditingHook.Designer[]`). Tools cover common LCL classes and
published properties; fine designer options without a public API (free position
constraints, non-published properties) remain for `.lfm` editing. For forms
without Pascal source or without a current designer the tool says why instead of
inventing a match.

## 6. `fpcunit`: no IDE runner frame, but an own tool

`run_fpcunit_project` builds the test head itself with `fpc -B` and starts it with
`--all --format=xml --file=<xml>`; suite and test filters come from XML parsing.
This lets a test run be triggered from the IDE without an IDE-internal runner
interface (which still does not exist).

What remains: no integrated fpcunit IDE runner; programs that need another runner
configuration or non-XML output must go through `run_program`/`lazbuild`. The
answer names `built`, `exit_code`, `run`, `passed`, `failed`, `errored`,
`ignored` and `output_slice`; a project that cannot be built or hangs is refused
with a deadline and reason.

## 7. Nobody can dismiss modal IDE dialogs — and our own write tools triggered one

`idedialogs.pas` has no queue and no way to answer an open question from outside.
A tool that triggers a modal dialog blocks the IDE main thread — and therefore
**all** handoffs.

The main case occurred in operation and was self-made: the IDE asks
`Files on disk have changed:` (`ide/diskdiffsdialog.pas:206
ShowDiskDiffsDialog`, called from `ide/main.pp:8891`) when an open editor holds a
different buffer than disk. Exactly what `write_file`, `edit_file` and
`rename_symbol` produce. The result was a build that seemingly never finished
(`build_project` reported 82 s `running`, no fpc child, empty output directory);
only dismissing the dialog let the build finish. Countermeasure: after writing,
reload the IDE buffer (`TLMIdeApi.RefreshCodeBufferFromDisk` /
`ForceRefreshCodeBufferFromDisk` in `src/ide/lm.ideapi.pas`, hook
`SetAfterDiskWriteHook` in `src/core/lm.tools.fs.pas`, IDE side
`IdeAfterDiskWrite` in `src/ide/lm.tools.ide.pas`). Buffers with their own unused
changes deliberately remain; the answer names `stale_editors`. Additionally
`build_project` and `build_status` report an open question as `modal_dialog`
(window title) with `modal_note`, instead of only saying "still running".

Other cases: `editor_close` on an unsaved file, `ecViewUnitInfo`, `ecClean…`.
Editor tools still answer cleanly: they report the modal result
(`modal_result`, `meaning`) and say the IDE asked.

Workaround: `save_all` or `editor_revert` first, then close; before a build, check
`editor_list` (`modified` column). If the IDE hangs in a dialog, the title is in
`build_status`. Since this round, two tools handle the windows themselves:
`ide_windows` counts them including `kind` (a question waiting for an answer) and
`ide_close_window` answers or closes one by index (measured: `window_count` fell
from 11 to 10, the assembler window disappeared; the IDE main window remains
untouched). An external X11 tool is no longer needed.

## 8. Time limits: 55 s per request — but an accepted call is never dropped

An IDE call is handed to the IDE main thread. This handoff gives up after a
deadline **only while the IDE has not yet accepted it**. For the MCP service
`MCP_REQUEST_HANDOFF_MS = 55000` (`src/mcp/lm.mcp.server.pas`) so the answer
arrives before the CLIENT deadline: pi waits 60 s per MCP call by default.

Once the IDE has accepted the handoff, the service waits until the IDE action
finishes; the old logic (and `src/ide/lm.maintread.pas`) gave up only on an abort
flag or deadline **and** `TakeBack(h)`; the comment says: accepted but not
finished — cancelling would be half a result. Measurement: `debug_run` ran past
120 s without answering, `build_project` past 82 s — in both cases a modal IDE
window held it (item 7). Log warning after 5 s:
`main-thread action has been running for 5000 ms (a modal IDE dialog or a long
build holds the main thread)`.

A build blocks the IDE main thread, but the IDE pumps its message loop during
the build (`components/buildintf/ideexterntoolintf.pas:949
TExternalToolGroup.WaitForExit` → `components/ideintf/exttoolside.pas:108
Application.ProcessMessages`). Other tools remain reachable during a build; the
build itself answers after `wait_ms` with `"status":"running"`. Measured build
times for `project1`: first build 38 s, incremental 150–250 ms.

## 9. Transport and protocol: deliberately narrow

* one endpoint `POST /mcp`; **no** SSE line, GET stream, `listChanged`,
  `logging/*` or elicitation messages. GET returns 405.
* **one** request per body: batching is rejected with a clear message (MCP
  2025-06-18 removed it).
* notifications without `id` answer 202 with an empty body.
* negotiated protocol versions: `2025-11-25`, `2025-06-18`, `2025-03-26`,
  `2024-11-05`. Unknown versions fall back to our own template.
* no resources, no prompts, no OAuth — tools only.
* no TLS (HTTP on loopback only, sender check per item 1).

## 10. Concurrency

`TFPHTTPServer.Threaded := True`, `QueueSize := 8`. Several clients can ask at
the same time; IDE matters are serialized by the main-thread handoff. A second
`build_project` during a running build starts nothing new and reports the
running job (`"note"` in the answer).

## 11. Disk tools have no root list

`read_file`, `write_file`, `edit_file`, `list_dir`, `search_files` and
`run_program` work on paths as the caller names them — a root list (the `la.policy`
piece in lazagent) is not translated. The service can read/write any file the IDE
user can, and start any program.

Control is held in two places: the **sender check** (127.0.0.1, otherwise 403)
and the **read-only** switch, which rejects every writing tool. Anyone running
untrusted agents should additionally set a **token** and — if the IDE is not
needed — leave the service off. For a real root list, enforce it outside
(container, separate user) or add it in `ValidateToolArgs`
(`src/core/lm.jsonrpc.pas`, types `ptPath` and `ptWritePath`).

## 12. What happens when the package unloads

When the package unloads (IDE exit), `lm.register` first refuses every new
main-thread handoff in the `finalization` branch and then shuts down the server.
Waiting request threads give up after the deadline; a handoff already accepted is
**not** taken back (half a result would be worse than an error). A call against
an unloaded unit reports `the IDE did not build the server` instead of crashing.

## 13. CodeTools do not resolve units when FPC sources are missing

On this machine `fpc-src 3.2.2` is only partly usable:
`/usr/share/fpcsrc/3.2.2/rtl/` contains a **directory** for `objpas`, but no
`objpas.pas`, and `system.pas` only under `rtl/os2` and `rtl/emx`. The IDE has
`<FPCSourceDirectory Value="/usr/share/fpcsrc/$(FPCVER)/">`
(`/tmp/lazp_mcp/environmentoptions.xml:17`). Consequence: every cross-unit search
aborts with the IDE message — measured `Unit not found: ObjPas` (text from
`components/codetools/codetoolsstrconsts.pas:125
ctsUnitNotFound = 'unit not found: %s'`, raised in
`components/codetools/finddeclarationtool.pas:8427`, German in
`components/codetools/languages/codetoolsstrconsts.de.po:934`). Concretely:
`find_usages` from a declaration in `umain.pas` did not find calls in
`project1.lpr` and `ucall.pas`; `hover_info` and `find_definition` failed above.

Countermeasure in the three CodeTools tools: they do not abort, but return the
verified findings plus a search of the project files and say what is unconfirmed
— `text_match_count`/`text_matches[]`/`note` (`find_usages`),
`declarations[]`/`verified: false`/`note` (`hover_info`), reason plus pattern
lines (`find_definition`). The core remains CodeTools; the addition is marked as
such.

Workaround: install complete FPC sources (package `fpc-src` fully or matching the
FPC version) — then CodeTools resolve again and the pattern additions stay empty.

**Addendum 2026-11-16: the source was retrofitted.** Complete FPC 3.2.2 sources
now live in `/home/muckl/src/fpc_3_2_2` (GitLab
`https://gitlab.com/freepascal.org/fpc/source.git`, tag `release_3_2_2`; it has
`rtl/objpas/objpas.pp`, which the installed `fpc-src` lacks), and
`~/.lazarus/environmentoptions.xml` points to it with `<FPCSourceDirectory
Value="/home/muckl/src/fpc_3_2_2">`. Measured afterwards: `find_definition` on
`TStringList` answers
`defined at /home/muckl/src/fpc_3_2_2/rtl/objpas/classes/classesh.inc:816:3`,
and `find_usages` on `Form1` (unit1.pas:19:3) brings `count: 2` from CodeTools
(`project1.lpr:25`, `unit1.pas:19`) instead of `count: 0` plus two word hits.
Condition: the clone must stay there — the distribution's `fpc-src` package does
not supply `objpas.pp`.

## 14. `DoRunFile` and `DoBuildFile` silently abort in this environment

`TMainIDE.DoRunFile` (`ide/main.pp:8329`) exits `mrCancel` at
`if (not GlobalMacroList.SubstituteStr(RunCommand)) then exit(mrCancel)`
(`ide/main.pp:8405`) because the single-file run command
`IDEDirDefaultRunCommand = '$MakeExe($(EdFile))'`
(`ide/buildfiledlg.pas:106`) cannot be substituted here. `DoBuildFile`
(`ide/main.pp:8227`) starts with `DoSaveProject([])` and ends in the question
from item 7. Measurement: both `modal_result: 2` without feedback; previously the
same behavior was misread as "hangs".

`run_without_debugger` therefore falls back to IDE command
`ecRunWithoutDebugging` and reports it openly (`fallback_command`,
`fallback_executed`); proven: the program really ran (the build target was
restarted).

Workaround: program output needs `run_program` (measured
`exit=0 --output-- 301`) — no tool sees the IDE start buttons' output.

## 15. A source without a disk file can only be searched in the IDE buffer, not renamed on disk

Measured 2026-11-14 with the user's active project: `project_info` named
`project_file: ""` and units `unit1.pas` / `project1.lpr` — a **never-saved
project**. The IDE has no project folder (`TLazProject.GetProjectFile` /
`ProjectInfoFile` are empty), and the IDE process's working directory is quite
different (`readlink /proc/<ide>/cwd` → `/home/muckl`, files in
`/home/muckl/tmp`). The IDE does the same: `ide/findrenameidentifier.pas:176`
skips relative search masks when `ActiveProject.IsVirtual`, otherwise prefixes
`ActiveProject.Directory`.

Since this change the search tools resolve such names themselves — in order:
project folder, folder of an open file with the same carried name, folder of
already-found project sources, folder of files from the IDE session list
(`IDEEnvironmentOptions.GetRecentFiles(irhOpenFiles, …)`, which carries full
paths while editors carry only relative names after restore), finally the IDE
working folder — and every candidate is checked with `FileExists`. The IDE buffer
is read instead of disk when it carries unsaved changes or the disk file is
missing.

Proven in a live IDE (same restored session, IDE cwd `/home/muckl`, files in
`/home/muckl/tmp`): `find_usages` with relative `unit1.pas` (line 19, column 3)
finds `/home/muckl/tmp/project1.lpr:25` (`Application.CreateForm(TForm1, Form1);`)
— the old answer was `count: 1`, `text_match_count: 0`, this place silently
missing. With the full path even CodeTools resolves both places (`count: 2`,
unit1.pas:19 and project1.lpr:25). An editor with unsaved changes is read from
the buffer: in `/home/muckl/tmp/lm_live/buffer_probe.pas` (line 4, column 11) the
search reports line 12, which does not exist on disk (file: 9 lines), with
`text_matches_from_unsaved_buffers: 1`. A source with no disk file
(`never_saved.pas`, deleted after opening) appears in
`unsaved_buffer_files[]` and is still found (`count: 2`).

What does not arrive on disk: **renaming** a source with no disk file. CodeTools
changes only its own buffer; no tool can write into a file that does not exist,
and nothing could be verified on disk. `rename_symbol` says this openly
(`unsaved_buffer_files[]`, `data_note`, `files_written: []` with reason) instead
of claiming a rename that exists nowhere.

Addendum same day: `rename_symbol` — like `find_usages` — also gets the buffer
names into the CodeTools list. Without them it reported `no reference to <name>
found` for a source without a disk file for no reason. Live measured on the same
disposable object (`never_saved.pas`, deleted from disk after opening):
`renamed_count: 2`, `method: codetools`, `files_written: []`,
`note: "no file had to be written: CodeTools kept the changes in the IDE editors
(unsaved)"`, `unsaved_buffer_files:
["/home/muckl/tmp/lm_live/never_saved.pas"]`, `complete: true` — and
`editor_read` really shows the new name in the buffer. The hint now says the
change lives only in the IDE buffer and is gone if the editor is closed without
saving; `unsaved_note` about session-list folders appears only when something was
really written to disk.

Workaround: save the project (`File ▸ Save As`) then rename, or edit the place
directly in the editor (`editor_edit`, then `editor_read` as proof). Because
unit resolution without complete FPC sources remains absent (item 13), word search
is the actual proof — now across all carriers, including unsaved ones.

Second addendum same day: **disk tools** were the last place with the same
mistake — they only asked disk. A `write_file` on a file whose editor holds its
own unsaved changes would replace that work without replacement
(`TLMIdeApi.WriteFileThroughEditor` sets the editor text and saves without asking),
and `edit_file` searched `oldText` in a disk version nobody sees anymore.
Therefore `read_file`, `write_file` and `edit_file` now ask the IDE
(`TLMFSBufferConflict` and `TLMFSBufferText` in `src/core/lm.tools.fs.pas`,
answered by `IdeBufferConflict`/`IdeBufferText` in
`src/ide/lm.tools.ide.pas`): `write_file` answers `refused:` and wants
`force=true` (or first `save_all` / `editor_revert`), `edit_file` wants `base`
(`buffer` or `disk`), `read_file` shows the difference and with
`view="buffer"` reads the editor version. A source **without a disk file** is thus
readable and — through its editor — editable; only renaming on disk remains
impossible.

Live proven (disposable objects under `/home/muckl/tmp/lm_live/`): editor changed
and not saved → `write_file` without `force`
`refused: … the unsaved work in the editor would be gone …`, with `force=true`
`overwrote …` and the editor afterwards no longer modified; `read_file` with
`view="buffer"` shows editor lines, normal `read_file` disk lines plus the hint;
an `edit_file {"base":"buffer"}` on a **saved** editor edits its text (before
this it stopped: `the IDE holds no editor text for …`); a file deleted after
opening is read by `read_file` from the buffer
(`(from the IDE, not from the disk: it has no file on disk: the open IDE
editor is its only carrier)`) and `edit_file` edits it, but says
`base="disk" is not possible here`. `open_file` continues without the project
entry when a never-saved project refuses it — before it stayed at
`could not open` for a file that exists — and measures under which name the IDE
carries the editor.

## 16. Ambiguous carried names: resolution has a rule, not intent

Two `unit1.pas` in different places — easy for a never-saved project because a
relative name in the IDE working directory finds something as well as in the
project folder (measured: `/home/muckl/unit1.pas` and
`/home/muckl/tmp/unit1.pas`). An anchor order picks one of them, and only the
caller knows which was meant. Silently taking the first was the most dangerous
remainder of the old bug: searching in the wrong file, renaming in the wrong file.

Therefore the candidate list is now open. `find_usages` and `rename_symbol`
report `ambiguous_files[]` with `name`, `used` and `also_exists[]` plus
`ambiguity_note`; `rename_symbol` with a relative ambiguous name **refuses**
instead of writing —
`rename_symbol refused: this name exists at more than one place, and a rename
cannot guess which one is meant. Pass unit_file with the full path of the file
you mean; the places this project resolves it to are: …`. `project_info` resolves
the same names and names `resolved`, `in_ide_buffer_only` and
`units_not_found`. The IDE working directory is removed from the first and second
resolution stage (it was the root cause of the old bug) and comes last, only for
names that exist nowhere else.

What remains open: a rule that chooses the *right* one of two same-named files
does not exist — the full path is the answer, and the answer names it as such.
Comparing file headers usually helps.

## 17. Opening a file adds it to the project by itself

`open_file` does more than open: the IDE takes a Pascal file it does not know as
a project unit into the active project — measured 2026-11-16 with
`/tmp/lm_fremd.pas`, which after opening stood among the units in
`project_info`, although the call had **not** set `ofAddToProject` (the first try
without the switch succeeded). The tool does not guess but measures: it counts
project files before and after opening and appends:

`opened: <file> (the IDE lists this file as a project file now - it did that
itself while opening it; project_remove_file takes it out again)`

Anyone who only wanted to look removes it with `project_remove_file`. An IDE
switch to turn this off is not known; the `TOpenFlag` list in
`components/ideintf/lazideintf.pas:83` has no "does-not-belong-to-project"
switch.

## 18. Register raw data: integers up to 64 bits exact, SIMD only with `raw_note`

`debugger_registers` answers with real values while paused. In the IDE check
names `rip`, `rsp`, `rbp` appear with numbers; the supplier of the running
debugger is queried, attached by the IDE at start
(`ide/debugmanager.pas:3674 FRegisters.Supplier := FDebugger.Registers;`):

    regs := rl[tid, frm];            { TRegistersList: Entries[thread, frame] }
    m.Registers.Supplier.RequestData(regs);
    if regs.DataValidity = ddsValid then ...   { regs.Entries[i]: TRegisterValue }

The built-in Dwarf debugger fills this from the thread
(`TFPRegisters.RequestData`,
`components/lazdebuggers/lazdebuggerfp/fpdebugdebugger.pas:2461`): frame 0 from
`thr.RegisterValueList` (via its debug thread), other frames from
`thr.CallStackEntryList[frame].RegisterValueList`.

The package additionally supplies `flags`/`bits` (eflags/rflags, software-decoded),
`size_bytes`, `raw_bytes` for integers up to 64 bits and `raw_note` for SIMD/wide
registers. Limits: registers exist only while the program is paused; the tool
queries per thread (without `thread_id` at most four) and one frame (without
`stack_frame` the outermost). Display formats offered by the debugger are scarce:
usually `formats: "default"`; `other_forms` (hex/binary) and `raw_bytes` are
computed by the package from the debugger's number. The complete SIMD raw list is
private (`TFPRegisters.FRegisterList`); the answer uses `raw_note` instead of
inventing bytes. Flag bits are software values, not raw bytes from the debugger.
If the supplier finds nothing, the answer names the reason (state, number of
queries, whether the supplier is reachable).

## 19. Console: own PT works with FpDebug, not every backend

Since 0.12 `DbgConsolePrepare` creates its own `TPseudoTerminal` and sets
`ConsoleTty` on the global `TFpDebugDebuggerProperties` **and** on
`DbgProjectLink.CurrentDebuggerPropertiesConfig.DebuggerProperties`. The IDE
debugger init (`ide/debugmanager.pas:2758-2761`) assigns the project properties
via `FDebugger.GetProperties`; without the second path our PT path would be
overwritten. The debugger then opens the slave, the program reads/writes there,
and the package reads the master.

Limit: this works with the built-in FpDebug backend, for which properties are
`TFpDebugDebuggerProperties`. Another debugger gets no own PT; then
`debugger_console` explains the limit and names `run_program`/
`run_without_debugger` as the way. The text in the IDE debug window (`FDialogs`)
remains unreadable publicly. Live 0.12: banner `lmconsole ready`, input `grue`,
answer `read: grue`.

## 20. `debug_attach`: status becomes visible, but the debugger reports no success

The selection is no longer absent: `debugger_processes` reads the `/proc` list
when needed and names the source (`these programs come from the operating
system (/proc), not from the debugger ...`). `DbgAttach` calls
`InitDebugger([difInitForAttach])` when needed, then `m.Attach(aPid)`;
`debugger_state` carries `attach {pid,status,since}` with
`pending`/`accepted`/`failed`.

Limit: the built-in Dwarf debugger does not report a takeover. The watchdog
honestly sets `failed` after two seconds without a halt/error and names the
reason; a symbol-less process (a `sleep 30` in the live test) stays `failed`
instead of silently counting as success. An agentic run must check itself:
`debugger_state` and `debugger_threads` show whether the program is now with the
debugger. Why a program without debug information still looks attachable is not
clarified.

## 21. Frames directly after the halt: the package requests them itself

Previously the first look at `debugger_frames` after `debug_run` could stay empty
(guess: look at `debugger_threads` first, then ask again). The reason is the IDE's
design — its call-stack store is filled only when an IDE window needs it.

The package now requests itself when the IDE list is empty:
`TCallStackSupplier` (`components/debuggerintf/dbgintfdebuggerbase.pp:949`) has
exactly the four requests a call stack needs — `RequestCount(ACallstack)`,
`RequestAtLeastCount(ACallstack; ACount)`, `RequestEntries(ACallstack)` and
`RequestCurrent(ACallstack)` — and `TCallStackBase` has the matching state fields:
`CountLimited(ALimit)`, `LowestUnknown`, `HighestUnknown`,
`SetHasAtLeastCountInfo(ANum)` and the public `PrepareRange(AIndex, ACount)`.
Built into `DbgFramesArray` (`src/ide/lm.dbg.pas`): IDE thread, frame -1 (outermost,
the halt point) or a number from `debugger_frames`, then the IDE store list,
otherwise `m.CallStack.Supplier` with the four requests and `PrepareRange`, then
the same list.

Measured after rebuild (dbg36: install rc 0, package version line back, port
after 15 s): the IDE check reports 'frames after 1 attempt(s):
["AddUp(1, 10, '\"\"]", '$main', 'FPC_SysEntry+12', …]' and
'debugger_frames shows AddUp in the top frame' — one attempt, no second look;
rc 0, 29 checks (`/tmp/lm_live21.log`, 12:11:43).

What remains: the second thread of a program is not measured (the `thread_id`
question is built, but the test program has only one thread), and the state field
`FrameDataState` is not returned — when the debugger knows nothing, the answer
gives a line with `note` and a hint to `debugger_threads` and a second attempt.

## 22. A program started by the debugger inherits the MCP port

Measured with `ss -ltnp`:

```
LISTEN 0 8 0.0.0.0:4571 0.0.0.0:* users:(("project1",pid=272961,fd=16),("lazarus",pid=272896,fd=16))
```

The program the IDE starts under the debugger got the MCP socket (fd 16) and held
it while alive. If the program survived the IDE, the next IDE start had a busy
port.

**Fixed.** `MarkListeningSocketCloseOnExec(FCfg.Port, cloNote)` in
`src/core/lm.procutil.pas` sets the `FD_CLOEXEC` flag on exactly the descriptor
holding this port — right after `TFPHTTPServer` listens in `TMCPServer.Start`
(`src/mcp/lm.mcp.server.pas`). The descriptor is found via inode: `/proc/net/tcp`
and `/proc/net/tcp6` name state (`0A` = listen), port as four hex digits and
inode in the tenth field; own descriptors in `/proc/self/fd` show
`socket:[<inode>]`. Searching all of `/proc/self/fd` would be possible but
dangerous: the pipes the debugger passes into the program would close at `exec`.
The tenth field is verified, not guessed
(`awk 'NR==2{for(i=1;i<=12;i++) printf "%d:%s ", i, $i}' /proc/net/tcp`).

Measured in the running IDE (`~/.lazarus/lazagent_mcp/server.log`, not IDE
stderr):

```
lm.mcp.server: listening socket will not survive an exec: 1 listening socket(s)
for port 4571: 1 file descriptor(s) hold this listening socket, 1 marked
```

and at the paused program: `ls -l /proc/<pid>/fd | grep -c socket` is 0,
`ss -ltnp` names only `users:(("lazarus",pid=…,fd=16))` for 4571. The fpcunit
case `TTestListeningSocket.TestListeningSocketIsMarkedOnceAndCounted` keeps this
(real fphttpserver socket: marked once, second call marks nothing new).

## 23. Breakpoint actions and exception breakpoints: built in, with one limit

0.12 sets breakpoint actions via `TIDEBreakPoint.Actions` and reads log lines via
an own `TDebuggerEventLogInterface` sink (`debug_breakpoint action=actions`,
`debug_breakpoint_log`). The sink reattaches to the debugger on every state change
because the IDE resets the event log handler at init. Exception breakpoints
(`raise`, `run_error`, `break_error`) run via
`TExcPropHelper`/`DbgExceptionBreakpoints` and are set on both global and project
debugger properties; the exception dialog is answered with `answer=ok` (Break).

What remains: the fpdebug action `bpaEvalExpression` is an empty action
(`TDBGBreakPoint.DoLogExpression`), so `eval_expression` is not promised to work.
Log text, call stack and auto-continue are live checked (`LM checkpoint`). The
output of IDE's own debug commands remains in the non-public debug window; the
breakpoint sink is the readable path.

## 24. A handwritten `.lpi` must use the IDE's elements

Autonomous runs like to build their project themselves. Two element names are
silent errors: debug info belongs in `<Linking><Debugging><DebugInfoType
Value="dsDwarf3"/>`, custom options in `<Other><CustomOptions Value="…"/>`.
Written as `<Linking><Debug_Info>` and `<OtherOptions><CustomOptions>`, the IDE
reads neither without comment — the project reports `debug_info_type: "auto"`,
and every `debug_run` answers with the DWARF refusal (item 4). Verify with
`project_options {"action": "get"}`, not by absence of an error. On save the IDE
writes its own form: `<PathDelim>` and `<RequiredPackages>` are missing afterwards,
unit paths are relative again. Cheapest is to copy the storage folder:
`examples/live_project` (`lmcheck.lpr`, `lmcheck.lpi`, `notinproject.pas`) is a
project in the form `run_live_check.sh` uses and can be opened by hand. Copy and
adjust is less error-prone than guessing — the IDE writes its own form on save
anyway.

## 25. `debugger_state` directly after `debug_run` may report `stopped`

The start is handed over and not awaited. The first look milliseconds later sees
the state that applied **before** the run: measured first `stopped`, then
`running`, then `paused`. A wait loop that treats `stopped` as the session end
gives up too early and thinks the tool is broken — even though debugger,
breakpoint and program were fine (that is exactly how the impression arose that
the IDE got stuck at `debug_run`). Rule: see `running` first, treat `stopped`/
`none` as the end only afterwards, and sleep between looks. The IDE check
(`./run_live_check.sh`) does this and completes in five seconds.

## 26. A program that ends by itself leaves a window

If the running program ends without a breakpoint, the IDE leaves a window
'Execution finished' (measured as its own window entry:
`0x04e013f3 0 lazarus.Lazarus … execution finished`). No tool asks for it, but
`ide_windows` shows it and `ide_close_window` removes it. An autonomous run that
starts the debugger without a breakpoint should look at windows afterwards —
otherwise it blocks the next step.

## 27. A project folder with old timestamps makes the IDE ask

`build_project` stayed 603 seconds (`elapsed_ms: 603785`) because the IDE asked
'Files on disk have changed:' — the same file paths it had already seen were
freshly written. `build_status` reports this too: `modal_dialog` with title and
`modal_note`. The window was solved with `ide_windows` (entry carries
`kind: 'a question that waits for an answer'`) and `ide_close_window`; afterwards
the build ran, but the four minutes were gone.

A script that repeatedly creates the same helper project at the same paths runs
into this question. The IDE check (`tests/live_ide_check.py`) therefore gets its
own folder per run — `/tmp/lm_live_check/run-<time>` — and cleans old runs itself.
After that the build stayed around one second and the question no longer appeared.
For a real project, choose the other path: look at `editor_list`, reload or close
the editor with `editor_revert`, and answer an already open question with
`ide_windows`/`ide_close_window` before building.

## 28. The IDE rewrites the package — the version line disappears

Anyone maintaining `lazagent_mcp.lpk` with a version line experiences what this
round's development did: the commit that set `0.3` ended up containing neither
`<Version Value="0.3"/>` nor `<APIVersion Value=""/>` — the IDE had rewritten the
file when installing the package and omitted empty fields. A `.lpk` touched by the
IDE is therefore not a reliable place for the version number.

Countermeasure: `install_ide.sh` writes the version (`PKG_VERSION`) back into the
file after installation, and the machine-readable answer comes from the package
itself — `MCP_SERVER_VERSION` in `src/ide/lm.controller.pas` goes into
`serverInfo.version` at `initialize`. For an agentic run: read the version at
`initialize` or in `CHANGELOG.md`, not in the `.lpk`.

## 29. An IDE in a foreign storage asks for its own program

`LM_SCRATCH_IDE=1 ./run_live_check.sh` starts its own IDE in an empty storage on
its own port. If one takes over another storage's settings files (without them
the first setup), the IDE asks: 'Incorrect configuration directory found'. The
reason is in `ide/main.pp:1307-1345`: the storage remembers in
`environmentoptions.xml` under `LastCalledByLazarusFullPath` which program last
used it, and compares that with the running program and with `PCP/bin/<name>`.
If neither matches, the question appears — and nobody answers it in an agentic
run.

Measured: storage `/tmp/lm_pcp_man2` with files from `~/.lazarus`
(`LastCalledByLazarusFullPath Value="/usr/share/lazarus/4.8.0/lazarus"`) and
started `~/.lazarus/bin/lazarus` — a window with exactly this title, no MCP
service on the port, check ended after 120 s with rc 2. The same constellation
runs in `~/.lazarus` itself because `PCP/bin/lazarus` matches the running program.

The check therefore rewrites the value (`sed` on
`LastCalledByLazarusFullPath`, `run_live_check.sh`). Anyone starting an IDE
manually in a foreign storage has the same one-line task.

## 30. Two IDEs on one port cannot be distinguished

The check run checks before start whether the port is occupied and gives up
('port 4599 is already occupied - the check does not know who answers there').
Which process holds a port is in `ss -ltnp`; the IDE itself never names its port
in an answer, and `project_info` says nothing about it.

## 31. The profile holds an older IDE binary, and the check notices

`install_ide.sh` builds the IDE binary where the Lazarus sources are. If one then
starts `~/.lazarus/bin/lazarus`, a piece from yesterday may run: measured, the
running IDE reported `"version":"0.8"` at `initialize`, while the repository had
`MCP_SERVER_VERSION = '0.9'` and the freshly built binary was in the source
folder. Breakpoints, tools and answers then come from the old binary, and the
check still passes — it measures something other than the current source.

Both sides are closed now: `install_ide.sh` copies the built binary into the
profile (`IDE binary adopted: /home/muckl/.lazarus/bin/lazarus (source:
/home/muckl/src/lazarus_4_8/lazarus)`), and `run_live_check.sh` asks the running
IDE's version before every run and compares it with
`src/ide/lm.controller.pas`:

    WARNING: the running IDE reports version 0.8, the repository has 0.9 - the
    IDE binary is older than the source (install_ide.sh adopts it into the
    profile). Reinstall or abort with LM_STRICT_VERSION=1.

With `LM_STRICT_VERSION=1` the check aborts with rc 3 in such a case (measured);
without the variable it continues and says so clearly.

## 32. The check needs a display; without a desktop its own Xvfb helps

Without `DISPLAY` no IDE comes up, not even the check's helper IDE. If the user's
display is missing and `Xvfb` is installed, an own one comes up in
`LM_SCRATCH_IDE` runs (display 99 or the next free), and the check runs on it:
measured `env -u DISPLAY LM_SCRATCH_IDE=1 LM_LIVE_TIMEOUT=300
./run_live_check.sh` → 'own display :99 (Xvfb, pid 320493)', 'helper IDE in
/tmp/lm_pcp_check on port 4599 (logs: /tmp/lm_scratch_ide, display :99)', 31
checks, rc 0. Without Xvfb it aborts with rc 2 and a clear hint.

Setup trap: the later line `trap stop_scratch_ide EXIT INT TERM` overwrites a
previously set `trap 'stop_scratch_ide; stop_xvfb' …` — Xvfb stayed alive (pid
320493 continued after the run). Both traps must be in the same trap line.

## 33. Breakpoint on a line without code: the tool now warns

Before: a breakpoint on line 13 of `examples/live_project/lmcheck.lpr`
(`program lmcheck;`) was accepted, and the run never stopped. Today
`BreakpointSourceWarning` in `src/ide/lm.tools.ide.pas` reads the editor buffer
and `BreakpointLineWarning`/`StripPascalLine` in `src/core/lm.textscan.pas` warn
for empty/comment/declaration lines and for
`line N is past the end of the source: the text has M lines`. The answer is then
`breakpoint not set: <warn>` instead of a silent success. The IDE check still
takes the last line with the marker, not the first, and finds its halt line via
`code_outline`/`read_file`.

What remains: the warning is source-text heuristics, not proof from debug
symbols; a line with a marker can be assigned differently depending on compiler
optimization. After `debug_run`, the view of `running`/`paused` is the truth.

## 34. The built-in debugger answers only one evaluation at a time

Four expressions in one call (`debugger_evaluate {"expressions": ["sum","i","v",
"code"]}`) were all accepted immediately on 2026-11-16 at 18:35 ("4 question(s)
are asked, 0 refused"), but the answer ring had three times `"ok": "no"` with
empty text and a value only for `code`. The same expressions individually with
1.3 s spacing (18:36) produced four correct answers: `sum` Double `0`, `i`
LongInt `0`, `v` Double `120`, `aList.Count` `Member not found: Count`. The
built-in FpDebug debugger processes one evaluation after another; questions asked
immediately after each other lose their answers.

What the package does: `DbgEvaluateSpread` in `src/ide/lm.dbg.pas` asks
expressions individually and keeps `EVAL_SPREAD_MS = 1200` between them (own
thread `TEvalSpreadThread`, each question queued to the IDE main thread). The tool
text says answers appear shortly afterwards in `debugger_values`, and each answer
carries the expression it answers (`"asked": "sum"`), so an agent can assign it.
An agent cannot speed up series evaluation with one call: whoever wants all values
asks and then looks again.

## 35. Comparing a function result in a condition with the empty text can take the wrong branch

Measured 2026-11-16 with the same call in the same program: at 19:00:53 the log
said `lm.dbg: the spread question "v" came back with no reason: ` — the refusal
without reason, although none of the three refusal places in `DbgEvaluateStart`
had logged (their texts are proven in the binary with `strings`). At 19:11:55,
after the question was first written into a local variable and then checked, the
same log place showed `brought the answer [asked; the debugger answers in its own
time, …] and the reason []`. The affected line was
`if DbgEvaluateStart(FCurrent, refused) = '' then` — comparing the result of a
function with an `out` parameter directly with `''` in the condition.

Four reproductions did not show it: free function with `out` parameter in the
main program, method form with field variables, thread method, own unit with
interface declaration and call from a thread method; each built with `-O-`,
`-O1`, `-O2` and `-OoREGVAR` (records /tmp/lm_repro/m.pas, /tmp/lm_repro/v.pas,
/tmp/lm_repro2/u.pas). The trigger is therefore unknown, and the guard against it
is the rule: rule 6 in `check_sources.sh` reports every place where a function
result with an `out` parameter is compared with the empty text in an `if`/`while`/
`until` condition (proven with a disposable construct:
`src/ide/lm_ruleproof_tmp.pas:14` was reported; after deletion the run was rc 0).
