# Test fixture for the check and for trying things yourself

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
