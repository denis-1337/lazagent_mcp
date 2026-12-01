# Tools of lazagent_mcp

86 tools. The IDE log names that number ('lm.controller: 86 tools are
registered'); a bare `grep -c` on the word names in the tools/list answer also
counts schema fields — do not use it. All answers are text; if a tool returns a
JSON object, it is also present as `structuredContent` in the answer. A tool
error comes as an MCP result with `isError: true` and a readable sentence in
`content[0].text` — never as a JSON-RPC error.

Required parameters are marked. `path` and `write path` differ in validation: a
write path creates missing directories, a read path raises an error when the
directory does not exist. `~` at the start of a path means the home directory.

If **Read-only** is checked in the options, all writing tools raise
`refused: the server runs in read-only mode (Tools > Options > Environment >
lazagent_mcp)`. This is checked **centrally** in `TLMToolRegistry.ExecuteTool`
(`src/core/lm.tools.pas`), not in the individual tools: a tool reports with
`Writing` whether it changes files, project, build or command control (default:
yes), and only read-only tools set `Writing := False` in their constructor.
Tools whose effect depends on the action (`build_modes`, `project_options`,
`debug_breakpoint`) decide per call with `WritesFor`. Measured 2026-11-14: before
this, only four IDE tools had their own check, and `write_file` wrote despite
read-only.

---

## Files and programs on disk

| Tool | Parameters | What it does |
|---|---|---|
| `read_file` | `path` (path, **required**), `offset` (number), `limit` (number), `view` (text) | Read a text file, lines prefixed with `LINE|`; `offset`/`limit` handles large files; `view="buffer"` reads the text the IDE holds for the file (the answer then names the source) |
| `write_file` | `path` (write path, **required**), `content` (text, **required**), `force` (switch) | Write the whole file. If the file is open in the IDE editor, the IDE writes it (Undo and the "modified" marker stay correct). If the editor holds its own unsaved work or the disk file is missing entirely, the answer first comes as `refused:` — with `force=true` it writes |
| `edit_file` | `path` (write path, **required**), `oldText` (text, **required**), `newText` (text, **required**), `base` (text) | Exact replacement; `oldText` must occur exactly once, otherwise an error names the found positions. If the IDE text differs from disk, `base` must name `buffer` (editor version) or `disk` (disk version); without it the answer asks instead of guessing |
| `list_dir` | `path` (path, **required**) | Directory contents; directories end with `/` |
| `search_files` | `path` (path, **required**), `pattern` (text, **required**), `fileGlob` (text), `maxOpens` (number), `timeBudgetMs` (number) | Regular search across files, recursive; time and open budget |
| `delete_file` | `path` (write path, **required**), `force` (switch) | Deletes exactly one file; directories are refused. If the IDE editor holds unsaved changes, only with `force=true` |
| `move_file` | `path` (path, **required**), `destination` (write path, **required**), `overwrite` (switch), `force` (switch) | Moves/renames a file; missing target directories are created, an existing target is replaced only with `overwrite=true` |
| `copy_file` | `path` (path, **required**), `destination` (write path, **required**), `overwrite` (switch) | Copies byte-for-byte; missing target directories are created, an existing target only with `overwrite=true` |
| `create_directory` | `path` (write path, **required**), `recursive` (switch) | Creates a directory; `recursive` (default true) creates missing parents, `false` only the last level |
| `project_create` | `directory` (write path, **required**), `name` (text, **required**), `kind` (text), `overwrite` (switch), `widgetset` (text) | Writes a console, GUI or library project (`.lpi`, `.lpr`; GUI with `.pas`/`.lfm`) with `dsDwarf3` and `-gl`; existing template files only with `overwrite=true`. `widgetset` (empty = the widgetset of the building IDE) is checked against `gtk2, gtk3, qt5, qt6, qt2, cocoa, win32, win64, carbon, fpgui` before anything is written and lands in the build-mode `<MacroValues>` of the `.lpi`. Command line builds still need `--ws=<name>`: `lazbuild` does not read that value (see `LIMITATIONS.md`, 0.14 section) |
| `run_program` | `command` (text, **required**), `args` (text list), `cwd` (write path), `stdin` (text), `timeoutSec` (number) | Starts a program with an argument list (no shell); `stdin` is written nonblocking with a 5 s deadline up to 65,536 bytes; on timeout or blocked stdin the whole process group is stopped |

## Process sessions

For programs that wait for input or live longer, instead of a one-shot `run_program`:

| Tool | Parameters | What it does |
|---|---|---|
| `process_start` | `command` (text, **required**), `args` (text list), `cwd` (write path), `stdin` (text) | Starts a process with an output pipe and reader thread; answer with `session` (`p1`, `p2`, …), pid and `state` |
| `process_send` | `session` (text, **required**), `input` (text, **required**), `eof` (switch) | Writes nonblocking into the session's stdin (5 s deadline, then process tree stop); `eof=true` closes input |
| `process_read` | `session` (text, **required**), `waitSec` (number), `maxChars` (number) | Reads the ring buffer (max. 60,000 characters, head and tail); `waitSec` waits for fresh output |
| `process_stop` | `session` (text, **required**), `force` (switch) | Ends the whole process group and removes the session from the list |
| `process_list` | — | Sessions with `session`, `pid`, `state` (`running`/`exited`/`stopped`), exit code and output length |

Sessions are limited to 32 simultaneously; the global structures are cleaned up
in the `initialization`/`finalization` of `src/core/lm.tools.run.pas`.

### Blocking protection and deadlines

- **Files:** `read_file`, `write_file`, `edit_file`, `copy_file`, `move_file`,
  `search_files`, `project_create`, `open_file` and `open_project` check before
  opening whether the path is a regular file. FIFOs, devices and sockets are
  refused with `not a regular file`; reading/writing them can block forever.
  Regular but very large files can still take a long time.
- **stdin/pipes:** `run_program` and `process_send` write nonblocking with a
  5 s deadline. If the pipe is full and the child does not read, the process tree
  is stopped instead of blocking the tool call. `process_read` waits max. 5 s,
  `process_stop` ends the tree and waits boundedly for the reader.
- **Process tree:** `run_program` ends the whole tree at `timeoutSec` (SIGTERM,
  grace period, SIGKILL) and returns the partial output read so far; a grandchild
  can keep the output pipe open, and the reader is given up after 2 s.
- **IDE main thread:** tools that hand an IDE action to the main thread wait at
  most 45 s. If the action has already been accepted, the answer says it may keep
  running and change the IDE; an already running action cannot be rolled back.
  Modal dialogs must be answered in the IDE window (`ide_windows` names them).
- **Build:** `build_project` waits at most `wait_ms` (default 20 s, maximum
  55 s) and polls afterwards; `build_status` names an open modal window.

## IDE: project, editors, build

| Tool | Parameters | What it does |
|---|---|---|
| `project_info` | — | Active project: name, file, units (with main-unit marker, `resolved` = the file this name really means here, `in_ide_buffer_only` = source only in the IDE text, `exists` at the resolved path), search paths, executable; for a never-saved project `data_note` explains the state, unresolvable entries are in `units_not_found` |
| `editor_list` | — | All open editor tabs: index, filename, modified |
| `editor_read` | `filename` (path), `index` (number) | Text **in the editor** (including unsaved changes) |
| `editor_write` | `filename` (write path, **required**), `text` (text, **required**), `save` (switch) | Replaces the whole editor, Undo remains; `save: true` also writes to disk |
| `editor_edit` | `filename` (write path, **required**), `old_text` (text, **required**), `new_text` (text, **required**), `replace_all` (switch), `save` (switch) | Replacement in the open editor |
| `open_file` | `filename` (path, **required**), `line` (number) | Opens a file in the editor (and adds it to the project if needed). FIFOs/devices are refused beforehand, and so is a path whose folder is missing: the IDE would ask where such a buffer belongs, and a call that asks runs into its deadline (measured 0.14.0). A never-saved project refuses the project entry — the tool tries without it and reports both. Afterwards it measures again: the answer names the name under which the IDE keeps the editor (`opened: … (asked as: …)`) |
| `editor_close` | `file` (text, **required**) | Closes the editor. Answer `{"call":"DoCloseEditorFile","modal_result":1,"meaning":"mrOk: the IDE carried out the call"}`; `modal_result: 2` means `mrCancel` — almost always the IDE asks modally, which an agent cannot answer |
| `editor_revert` | `file` (text, **required**), `confirm` (switch, **required**) | Discards unsaved changes and reloads from disk |
| `open_identifier` | `file` (text, **required**), `identifier` (text, **required**) | Opens a file and jumps to an identifier (`DoOpenFileAndJumpToIdentifier`) |
| `find_definition` | `filename` (path, **required**), `line` (number, **required**), `column` (number, **required**), `identifier` (text) | Location of the **declaration** via IDE CodeTools. If CodeTools cannot find the unit (missing FPC sources), a text search across the project files follows: the answer then names CodeTools' reason and the lines containing the identifier pattern — unverified |
| `save_all` | — | Saves all modified editors to disk (refuses a never-saved project) |
| `save_file` | `filename` (path, **required**) | Saves exactly this one file, no other editor is touched |
| `save_project_as` | `dir` (path, **required**), `base` (text, **required**), `confirm` (switch, **required**) | Turns a never-saved project into a real project under `dir/base.lpi` — without any dialog |
| `open_project` | `filename` (path, **required**), `discard_unsaved` (switch) | Opens `.lpi` (replaces the current project). If the open project itself has no file on disk (the default case after IDE start without a project), the call refuses: otherwise the IDE would ask for a target. With `discard_unsaved: true` the package gives up this empty project — no dialog, and the run opens its own project |
| `close_project` | `discard_unsaved` (switch) | Closes the current project (saves first). A project without a disk file is refused because the IDE would otherwise show a save dialog; `discard_unsaved: true` closes it while answering ('project closed'), since there is nothing to save |
| `project_add_file` | `filename` (path, **required**), `add_to_uses` (switch) | Adds an existing file to the project |
| `project_remove_file` | `filename` (path, **required**) | Removes a file from the project (does not delete it from disk) |
| `add_search_path` | `path` (path, **required**) | Adds a unit search path to the compiler switches and remembers it |
| `clear_build_messages` | — | Clears the IDE messages window |
| `build_project` | `build_all` (switch), `wait_ms` (number) | Build in the IDE (full build with `build_all`), waits at most `wait_ms` (default 20,000, max. 55,000). Answer: `job_id`, `elapsed_ms`, `running`, `finished`, `success`, `error_count`, `warning_count`, `status` (`running`/`finished`) and `build_result` (`ok`/`build failed`). If the IDE is stuck on a modal question, the answer names `modal_dialog` (window title) and `modal_note` |
| `build_status` | — | `last_job` (last own build: ran/finished/success/error/warning counters, `elapsed_ms`, `build_result`) and `ide_building` (is the IDE building right now, also manually triggered); for a modal IDE question additionally `modal_dialog` and `modal_note` |
| `build_messages` | `action` (text), `all` (switch) | IDE messages window: `messages[]` with `view`, `file`, `line`, `column`, `message`, plus `error_count`, `warning_count`; `action: clear` clears |

## Debugger

The debugger is controlled by the IDE itself — the tools call the same places the
IDE windows use (`DebugBossManager`, `TBaseDebugManager`). Therefore: what the IDE
shows, the tools show; what the IDE does not fetch, they do not fetch either.

Two things matter during startup and are measured in the answers:

* **Start handoff.** `debug_run` hands the start to the IDE main thread and
  returns immediately — synchronously it would deadlock (the start needs the free
  main thread). `debugger_state` says what became of it (`running`, `paused`), and
  `last_action_note` names the completed command.
* **Debug info format.** The internal Dwarf debugger of this IDE can only read
  DWARF. If the project is set to something else (the project template supplies
  `auto`), the IDE silently aborts the start and leaves a question window.
  `debug_run` checks this beforehand and answers with the way: `project_options`
  with `{"action": "set", "options": {"debug_info_type": "dwarf3"}, "confirm": true}`
  (or `dwarf2_set`), then start again.
* **Which debugger the IDE is set to matters.** The debugger that ships with
  Lazarus (the entry is called *Lazarus Debugger*, class `TFpDebugDebugger`) is
  what these tools are written and measured against: it answers every debugger
  check of `run_live_check.sh`, it names the type of a local value, and it reads
  and ends the program. Behind the GNU debugger (`TGDBMIDebugger`) the same
  checks stop earlier: local values of the kind `preprinted` carry no `type`, the
  text of `debugger_console` stays empty, and `debug_stop` needs longer than its
  deadline (measured 0.14.0, `LIMITATIONS.md` 0.14.0).

| Tool | Parameters | What it does |
|---|---|---|
| `debugger_state` | — | `state` (`none`, `starting`, `running`, `paused`, `stopped`, …), `allowed_commands[]` (what the debugger currently accepts), `debugger_backend`, `execution_point_file`/`execution_point_line` (where the program is), `last_action_note` and a `note` explaining why there is no call stack, for example |
| `debug_state` | — | The same state as a short text |
| `debug_breakpoint` | `action` (text, **required**), `filename` (path), `line` (number), `condition` (text), `actions` (text), `log_message` (text), `eval_expression` (text), `log_call_stack` (switch), `auto_continue_ms` (number) | `set`, `list`, `remove`, `enable`, `disable`, `condition`, `actions` — all on the **live** breakpoint list of the IDE (`source: "the live breakpoint list of the running IDE"`). Answer names the line and when it applies: `enabled: false`, and when set during a run: the next run that reaches the line stops. A file the open project does not build is **said** instead of silently accepted (`breakpoint at … set, but: the open project does not build this file at all …`). `actions` sets breakpoint log (`log_message`, `log_call_stack`, `auto_continue_ms`) and/or `eval_expression`; the fpdebug dummy action for `bpaEvalExpression` stays honestly empty. |
| `debug_run` | `build_if_needed` (switch) | Start with the debugger (handoff to the main thread, see above); `build_if_needed` builds the project first (via `build_project`) and answers on error `build before debug_run failed: …`; checks the debug info format beforehand |
| `debug_run_to_cursor` | `filename` (text, **required**), `line` (number, **required**) | Runs to the line under the IDE cursor; the tools set the cursor first (in the open file) and make that file the addressed one — otherwise an old cursor from an earlier look applies |
| `debug_step_to_cursor` | `filename` (text, **required**), `line` (number, **required**) | Steps to this line, same cursor behavior |
| `debug_pause` | — | Pauses the running program |
| `debug_step_over` / `debug_step_into` / `debug_step_out` | — | Step over one line / into the called function / out of the current one |
| `debug_stop` | — | Ends the program (the debugger no longer lets it run). With the debugger that ships with Lazarus this ends the session; behind the GNU debugger it ran into its deadline (measured 0.14.0, `LIMITATIONS.md` 0.14.0) |
| `debug_detach` | — | The debugger releases the program, which keeps running; a still running program must be terminated by pid |
| `debug_attach` | `pid` (text, **required**) | Debugger attaches to a running pid; the IDE allows this only in a ready state. `debugger_state` carries `attach {pid,status,since}`, status `pending`/`accepted`/`failed`; a symbol-less process is honestly reported `failed` instead of pretending `accepted`. An attempt that reports neither a stop nor an error is called `failed` after 25 seconds, because the GNU debugger first reads the debug symbols — `debugger_state` repeats the field, so looking again is the way to wait. `debugger_threads` checks the rest. |
| `debug_exception_breakpoints` | `action` (text, **required**), `names` (text) | `list`, `set`, `clear` for `raise`, `run_error`, `break_error`; answer `exception_breakpoints[]` with `name`/`enabled`. The IDE init `Assign` is corrected via the project debugger properties; live: `set raise` stops the raising program, `clear` lets it through. |
| `debug_breakpoint_log` | — | Lines of the breakpoint log action (`lines[]`, ring max. 200). The listener attaches itself to the debugger again on every state change (`FInstalledSink`) so `debug_breakpoint action=actions` with `log_message` becomes visible; live: `LM checkpoint`. |
| `debugger_processes` | `max_items` (number) | Programs the debugger could attach to; if the debugger names none, the list from `/proc` helps, and the answer says where it comes from |
| `debugger_frames` | — | Call stack of the paused program: `frames[]` with `index`, `is_current`, `function` (including argument values, e.g. `AddUp(1, 10, '')`), `file`, `line`, plus `frame_count`. Directly after a halt the IDE may still fetch its call stack — the answer says so, and a second look brings it |
| `debugger_select_frame` | `index` (number, **required**) | Select the frame that expressions and local variables refer to afterwards; measured: `is_current` moves |
| `debugger_locals` | `thread_id` (number), `stack_frame` (number) | Values the IDE has for this frame: `locals[]` with `name`/`value` (own variable **and** the frame's arguments, e.g. `a=1`, `b=10`, `sum=11`), plus `type`, `value_kind` (kind of the debugger value; for `rdkUnknown` `reported_by_debugger: no value yet`, for an error `error`), `thread_id`, `stack_frame` and a `note`. `type` only appears when the debugger names one: the debugger that ships with Lazarus names it, the GNU debugger leaves preprinted values without one (measured 0.14.0, TODO.md point 28). Warning in the answer: values the program has not written yet are raw memory contents (measured at function start: `sum 2.39014344996191E-315`). An empty list explains why (no frame, IDE has not asked yet) |
| `debugger_evaluate` | `expression` (text) **or** `expressions` (list of texts) | Asks expressions in the context of the paused program (e.g. `sum`, `Application.Title`, `a+b`). Two-stage: the IDE answers at its own pace, the values appear shortly afterwards in `debugger_values`. Multiple expressions are asked individually (the debugger answers only one at a time, LIMITATIONS item 34), so plan 1–2 s per expression. An empty `expression`/`expressions` value is refused with `say what to work out: …` |
| `debugger_values` | — | The debugger's answers: `values[]` with `at`, `ok` (`yes`/`no`), `asked` (the expression this answer answers), `run` (number of the program start — a second `debug_run` increments it), `type` (`LongInt`, `ANSISTRING`, `TForm1`, …) and `text`; the debugger's error message is unchanged in `text` (e.g. `Identifier not found: "ParamCount" at start of expression`). Expressions have their own sink (`TEvalSink`), so the answer order can differ from the question order; assignment is via `asked`. If the debugger sent empty messages, the answer also names `skipped_empty_answers` above |
| `debugger_set` | `expression` (text, **required**), `value` (text, **required**) | Changes a value in the paused program (measured: set `sum` to `42`, afterwards `debugger_evaluate` returns `42`) |
| `debugger_threads` | — | `threads[]` with `thread_id`, `os_thread_id`, `number`, `name`, `state` (`running`, `paused`, `suspended`, `unknown`), `top_function`/`top_file`/`top_line`, `current` |
| `debugger_registers` | `thread_id`, `stack_frame`, `format` | Register values of the paused program, fetched from the IDE debugger; without these fields every thread (at most four) and the outermost frame. `format` (default, hex, binary, octal, decimal, raw) is barely offered by the debugger — `other_forms` with hex and binary is computed by the package instead. Additionally `flags`/`bits` (eflags/rflags), `size_bytes`, `raw_bytes`/`raw_note`; exact raw bytes only for integers up to 64 bits, SIMD/wide registers carry `raw_note` (`LIMITATIONS.md` item 18). |
| `debugger_console` | `max_chars` (number) | Text from the fpdebug debugger's own pseudo terminal; the tool connects `ConsoleTty` both on the global debugger properties and on `DbgProjectLink.CurrentDebuggerPropertiesConfig.DebuggerProperties` so the IDE init does not overwrite it. A non-fpdebug backend explains the limit and names `run_program`: behind the GNU debugger the text stays empty (measured 0.14.0). |
| `debug_console_input` | `text` (text, **required**) | Writes into the same pseudo terminal; `debugger_console` reads the answer. |
| `debugger_events` | — | The state transitions since IDE start as lines (`05:26:19 running -> paused`), because the tools register with the debugger at IDE start. A run can be traced this way without blocking it |

## Designer and fpcunit

The designer tools work on the **currently open form** (not on a file) and switch
the form editor via `ecToggleFormUnit` if needed. `designer_add_control` writes
into Pascal source and the live designer; `undo`/`redo` refer to the designer
step.

| Tool | Parameters | What it does |
|---|---|---|
| `ide_show_form` | — | Shows the form editor of the current form (or says the designer is already current) |
| `designer_list_controls` | — | `controls[]` of the current form with `name`, `class`, `kind`, `left`/`top`/`width`/`height`, `parent`, `owner`, plus `count`; read-only |
| `designer_add_control` | `class` (**required**), `name`, `parent`, `left`, `top`, `width`, `height` | Creates the LCL class (`TButton`, `TLabel`, `TEdit`, `TMemo`, `TCheckBox`, `TRadioButton`, `TListBox`, `TComboBox`, `TScrollBar`, `TGroupBox`, `TPanel`, `TImage`) in the designer and in the Pascal source; `PersistentAdded(..., False)` avoids the GTK AV on selection change |
| `designer_delete_control` / `designer_select_control` | `name` (**required**) | Deletes or selects a component of the current form |
| `designer_set_property` | `component` (**required**), `property` (**required**), `value` (**required**) | Sets a published property via RTTI; booleans/numbers are parsed, `AddUndoAction` keeps the designer undo |
| `designer_get_property` | `component` (**required**), `property` (**required**) | Reads a published property (`component`, `property`, `value`) |
| `designer_undo` / `designer_redo` | — | Reverts or repeats the last designer step |
| `run_fpcunit_project` | `project` (**required**), `suite`, `test`, `build`, `timeoutSec` | Builds an fpcunit program with `fpc -B ...` and starts it with `--all --format=xml --file=<xml>`; answer `{built, exit_code, run, passed, failed, errored, ignored, project, suite, test, output_slice}`. `suite` goes to the runner, `test` filters the XML test names. |

## IDE windows

A question the IDE puts on screen and nobody answers keeps the IDE stuck — some
tool answers have already reported this. These two tools make the windows visible
and removable.

| Tool | Parameters | What it does |
|---|---|---|
| `ide_windows` | — | `window_count` and `windows[]` with `index`, `title`, `class`, `visible` and `kind` (`the main window of the IDE`, `a question that waits for an answer`, `a window of the IDE`); the `note` counts the waiting ones |
| `ide_close_window` | `index` (number, **required**), `confirm` (switch, **required**), `answer` (text) | Removes the window with this index from the screen: a waiting question is answered with `answer` (default `cancel`, also `ok`, `yes`, `no`), an ordinary window is closed. The IDE main window is left untouched — otherwise the IDE and the service would go with it. Measured: an assembler window (index 6) disappears, `window_count` falls from 11 to 10 |

## CodeTools (references, hover, rename)

These four work on source files, not on IDE editors. The search set is the current
project plus the open editors; it runs in the IDE because the IDE side of
CodeTools (buffers, project graph) lives there.

| Tool | Parameters | What it does |
|---|---|---|
| `code_outline` | `filename` (text, **required**), `max_items` (number) | Outline of a file: header, sections, uses names, types, routines, global variables and the members of a class — per entry `kind`, `name`, `line`, `scope` (class name for members), `detail` (visibility for members: `private field`, `public function`, `strict private field`, `property`, `default` because no visibility line preceded); sample text instead of CodeTools outline, the answer says this, `counts` counts `members` |
| `find_usages` | `unit_file` (text, **required**), `line` (number, **required**), `column` (number, **required**), `include_implementations` (switch) | Every occurrence of the identifier: `identifier`, `count`, `usages[]` with `file`, `line`, `column`, `text` (`FindReferencesInFiles`). In an IDE without complete FPC sources CodeTools does not find the units — then additionally `text_match_count` and `text_matches[]` (word-for-word hits from a plain search of the project files) and a `note` that orders both. Without an identifier at the named position: `no identifier at <file>:<line>:<column>`. **Unsaved data is considered**: `files_searched` (readable carriers searched), `unsaved_buffer_files[]` (searched in the IDE buffer because no disk file exists), `text_matches_from_unsaved_buffers`, `unreadable_project_files[]` (project entry found neither on disk nor in the editor — it was **not** searched) and `data_note` explaining this |
| `hover_info` | `unit_file` (text, **required**), `line` (number, **required**), `column` (number, **required**) | What the IDE shows as a hint (`FindSmartHint`), e.g. `var aValue: Integer`; the column must point at the identifier. If CodeTools is not enough, the tool answers `{"declarations":["file:line: text", …],"verified":false,"note":…}` — declaration pattern search, unverified. The position may also name a source that only exists in the IDE buffer (never saved, no disk file) |
| `rename_symbol` | `unit_file` (text, **required**), `line` (number, **required**), `column` (number, **required**), `old_name` (text, **required**), `new_name` (text, **required**), `confirm` (switch, **required**) | Rename via CodeTools. Answer: `renamed_count`, `method` (`codetools` only when the files on disk really carry the new name, otherwise `text_positions`), `files_written[]`, `editors_reloaded` and — if the IDE holds buffers with their own unsaved changes — `stale_editors[]` with `stale_note`. Previously unmodified IDE buffers are reloaded after writing so the IDE does not ask at the next build. `complete: false` plus `remaining[]` and `missed_note` reports every place where the old name remained — a silent partial rename is excluded. Sources without a disk file **cannot** be renamed on disk: they are in `unsaved_buffer_files[]` with `data_note` (save the project or use `editor_edit`), and `complete`/`remaining` count them honestly. Without `confirm: true` it does nothing; read-only refuses |

Line and column are 1-based; the column points at the identifier.

## Project, build and editor commands

| Tool | Parameters | What it does |
|---|---|---|
| `build_modes` | `action` (text), `mode` (text), `confirm` (switch) | Lists the project's build modes (`list`) or sets the active one (`set` + `mode`) |
| `project_options` | `action` (text), `options` (object), `confirm` (switch) | Reads (`get`) or sets (`set`) compiler switches of the active build mode. Allowed: `target_filename`, `custom_options`, `unit_output_dir`, `unit_search_paths`, `include_paths`, `src_paths`, `compiler_path`, `target_cpu`, `target_os`, `optimization_level`, `generate_debug_info`, `range_checks`, `io_checks`, `overflow_checks`, `stack_checks`. The change affects the IDE session; the `.lpi` is not written |
| `build_file` | `file` (text) | Builds a single file (`Build ▸ Build File`); empty `file` = the active file |
| `run_without_debugger` | `file` (text) | Runs the built program without the debugger (`DoRunFile`). In the measurement `DoRunFile` aborts with `mrCancel` (the IDE cannot replace the run command `$MakeExe($(EdFile))`), so the tool falls back to the IDE command `ecRunWithoutDebugging` and reports it openly: `modal_result`, `fallback_command`, `fallback_executed`, `note`. The start-button command runs the **open project's** build target, not the named file, and nobody sees its output — use `run_program` for program output. When the project asks for a terminal window and the machine has none, the tool answers with the name of the missing program and the two ways out (`run_program`, or a terminal under Project Options > Run Parameters > Launching application) instead of letting the IDE stand in a dialog |
| `ide_command` | `name` (text, **required**) | Triggers an IDE command from the **allowed list**. Answer: `name`, `command` (IDE category name), `found_by` (`command_id`), `enabled`, `executed`; if the command is greyed out, come `note: "the IDE has the command disabled right now (it is greyed out)"` and **nothing** is executed |

Allowed command names (`ide_command`): `ecBuild`, `ecCleanUpAndBuild`,
`ecRun`, `ecRunWithDebugging`,
`ecRunWithoutDebugging`, `ecPause`, `ecStepInto`, `ecStepOver`, `ecStepOut`,
`ecStepToCursor`, `ecRunToCursor`, `ecStopProgram`, `ecToggleBreakPoint`,
`ecToggleBreakPointEnabled`, `ecSave`, `ecSaveAll`, `ecSaveProject`,
`ecFindDeclaration`, `ecFindIdentifierRefs`, `ecFindBlockStart`,
`ecFindBlockOtherEnd`, `ecGotoLineNumber`, `ecViewUnitInfo`,
`ecViewUnitDependencies`, `ecViewJumpHistory`, `ecNextEditor`. Destructive
(`ecCleanDirectory`) and pure editor chores (formatting, indentation) are not
included; the list is in `src/ide/lm.tools.proj.pas` at `ALLOWED_COMMANDS`.
`ecBuildFile` and `ecRunFile` are deliberately not included: they have no
identifier in the key mapping, their name is only in the IDE source. The list is
stored as a pair (name, numeric ID) in the source, looked up via
`IDECommandList.FindIDECommand(<ID>)` — `FindCommandByName` only finds the IDE's
translated name ("Save All") and would produce different hits depending on the
IDE language.

---

## Examples

Start a build and poll:

```json
{"method":"tools/call","params":{"name":"build_project","arguments":{"build_all":false,"wait_ms":15000}}}
{"method":"tools/call","params":{"name":"build_status","arguments":{}}}
{"method":"tools/call","params":{"name":"build_messages","arguments":{"all":true}}}
```

Find a reference and rename:

```json
{"method":"tools/call","params":{"name":"find_usages","arguments":{"unit_file":"/tmp/ctfix/a.pas","line":5,"column":10}}}
{"method":"tools/call","params":{"name":"rename_symbol","arguments":{"unit_file":"/tmp/ctfix/a.pas","line":5,"column":10,"old_name":"FooBar","new_name":"FooBaz","confirm":true}}}
```

Editor path instead of disk: first `editor_edit` (or `edit_file`/`write_file`,
which go through the editor for an open file), then `save_file` for exactly the
file to be built — this keeps the undo chain in the IDE intact, and the
"modified" marker is correct.

---

## What to keep in mind in a running IDE

All measurements for this are in `LIMITATIONS.md`; the most important points:

- Session ID in the **response header** (`Mcp-Session-Id`); without it in the
  request the server answers with a JSON-RPC error.
- The IDE asks modally when an open file was changed on disk. Exactly what our
  own write tools do — therefore they reload the IDE buffers after writing
  (`edit_file`, `write_file`, `rename_symbol`). If the IDE holds its own unsaved
  changes, the buffer remains and `stale_editors` or the log says so.
- A **never-saved project** (`project_info` answers `project_file: ""`) and open
  editors without a disk file: their units carry only the relative name the IDE
  knows (`unit1.pas`), and the IDE process's working directory is not their
  directory (measured 2026-11-14: IDE cwd `/home/muckl`, files in
  `/home/muckl/tmp`). The search tools resolve such names in this order: project
  directory, directory of an open file with the same carried name, directory of
  the already-found project sources, directory of the files from the IDE session
  list (full paths the IDE remembered), IDE working directory — and only what
  exists counts. Hits from the last step are named by the answer in
  `found_via_ide_open_files_history[]`. The IDE buffer is searched, not disk, when
  the buffer carries unsaved changes or the disk file is missing
  (`text_matches_from_unsaved_buffers`, `unsaved_buffer_files[]`); unresolvable
  entries are in `unreadable_project_files[]` instead of silently finding
  nothing. Renaming stops before sources without a disk file
  (`unsaved_buffer_files[]`) — save first (`File ▸ Save As`), then rename.
- The disk tools ask the IDE what it holds for the same file before reading or
  writing (`TLMFSBufferConflict` and `TLMFSBufferText` in
  `src/core/lm.tools.fs.pas`, answered by `IdeBufferConflict`/`IdeBufferText` in
  `src/ide/lm.tools.ide.pas`). Without these questions `write_file` would
  overwrite the user's unsaved editor work, and `edit_file` would search for
  `oldText` in a disk version nobody sees anymore. Therefore: `write_file` with
  `refused:` and the hint to `force=true`, `save_all` or `editor_revert`;
  `edit_file` wants `base` when the two versions differ; `read_file` notes the
  difference and can show the editor version with `view="buffer"`. A source
  without a disk file is thus readable and editable via the editor — renaming on
  disk remains impossible until the project is saved.
- **Nothing is saved that the user did not trigger themselves.** The IDE paths
  that used to trigger `DoSaveAll([])` silently (write hook, `EditorSave`,
  `save_all`) are gone: a switch goes into the open editor and leaves it dirty,
  `save_file` is the only forced write to disk. The answer names the place where
  the change now is (editor version, disk version, or both).
- A modal question makes a build or run stall; `build_project` and
  `build_status` report it as `modal_dialog`. An agent cannot answer the dialog.
  Where a question is known in advance, the tool refuses beforehand:
  `save_file`, `save_all`, `open_project`, `close_project`, `project_add_file`,
  `project_remove_file`, `add_search_path` and `build_project` say `refused:` for
  a never-saved project and point to `save_project_as`
  (`src/ide/lm.ideapi.pas`, `VirtualProjectWorkNote`/`UnsavableWorkNote`).
- An accepted tool is carried through to the end even if the answer is already
  running (`src/ide/lm.maintread.pas`): half a result is worse than a late
  answer.
