# Fixtures for the live check (and for trying things yourself)

Five directories, and `tests/live_ide_check.py` uses each of them for its own
part of the run:

| directory | what it is | what the check does with it |
|---|---|---|
| `live_project` | console program `lmcheck.lpr` + `lmcheck.lpi`, one function with local values | open, build, breakpoint, frames, local values, evaluate, set a value, threads, state changes (details below) |
| `live_console` | console program `lmconsole.lpr` + `lmconsole.lpi`, it prints `lmconsole ready` | runs under the debugger: `debug_run`, `debugger_console` reads its own pseudo terminal, `debug_stop` ends it |
| `live_form` | GUI project `lmform.lpr` + `lmformunit.pas`/`.lfm` | form designer: `designer_list_controls`, `designer_add_control`, `designer_set_property`/`get`, undo, redo, select, delete |
| `live_exception` | console program `lmexception.lpr` that raises an exception | `debug_exception_breakpoints`: break where the program really stops |
| `fpcunit_project` | one program `fpcunit_example.lpr` with a green and a red fpcunit suite | `run_fpcunit_project`: build, run the runner, read the XML results |

The compiled programs (`lmcheck`, `lmconsole`, `lmform`, `lmexception`) are build
leftovers: they are ignored by git and appear again after the first `lazbuild`.

`live_project` is a tiny console program (`lmcheck.lpr`) with a matching project
(`lmcheck.lpi`). It has exactly one function with local values so the debugger
can show them:

```pascal
function AddUp(a, b: Integer; const tag: string): Integer;
var
  sum, twice: Integer;
begin
  sum := a + b;              { the check places its breakpoint here }
  twice := sum * 2;
  …
```

The check `tests/live_ide_check.py` (called by `run_live_check.sh`) copies this
directory into a scratch directory — `/tmp/lm_live_check/run-<time>` or what
`LM_WORK_DIR` specifies — and runs through everything an agentic run needs:
open the project, build, set a breakpoint, pause, inspect frames and local values,
evaluate an expression and set a value, query threads and state changes,
continue, run to a cursor position, stop. It also runs the outline check in this
directory: `code_outline` on `lmcheck.lpr` and on `notinproject.pas` (a class
with `private`/`public` sections that does **not** belong to the project).

Opened by hand in the IDE, the same directory is useful for trying the tools:
breakpoint on the line that computes the sum, `debug_run`, then
`debugger_frames`, `debugger_locals`, `debugger_evaluate`, `debugger_set`,
`debug_run_to_cursor`.

## Why the project is written the way it is

- `<DebugInfoType Value="dsDwarf3"/>` in the project: the IDE's built-in Dwarf
  debugger reads nothing else, and without this line every `debug_run` refuses
  with an explanation (`LIMITATIONS.md`, item 4).
- Console program (`<ConsoleApplication Value="True"/>`): the IDE only gives the
  program a console that `debugger_console` could read when the built-in debugger
  supports one — with the built-in debugger that does not happen at all
  (item 19).
- The `Sleep(1200)` at the start of the main block is intentional: a program
  that finishes before the debugger takes the session with it, and the check
  then sees only `stopped`.
- The `hello` parameter in the run parameters shows that `ParamStr(1)` comes
  from the project and does not have to be set by the agent.

A hand-written project also needs the IDE's element names:
`<Linking><Debugging><DebugInfoType …>` inside the compiler options and
`<Other><CustomOptions …>` — other forms (`<Debug_Info>`, `<OtherOptions>`) are
silently not read by the IDE (item 24). The cheapest approach is to copy this
example and adapt it: when saving, the IDE writes its own form, and the check
then sees its own format instead of a guess.
