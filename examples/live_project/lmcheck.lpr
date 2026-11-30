{ SPDX-License-Identifier: Apache-2.0 }
{lmcheck — a tiny fixture the IDE can be driven through over MCP.

  The check `tests/live_ide_check.py` copies this directory into a scratch
  directory (`/tmp/lm_live_check/run-<time>` or `LM_WORK_DIR`) and runs through
  open project, build, breakpoint, pause, frames, locals, evaluate, set,
  continue and stop. You can also open it by hand in the IDE and test the tools
  yourself. The check places its breakpoint on the line that computes the sum.

  The 1.2 s sleep is intentional: a program that finishes before the debugger
  stops it takes the session with it.}
program lmcheck;

{$mode objfpc}{$H+}

uses
  SysUtils;

function AddUp(a, b: Integer; const tag: string): Integer;
var
  sum, twice: Integer;
begin
  sum := a + b;
  twice := sum * 2;
  if tag <> '' then
    WriteLn(tag, ': ', sum, ' / ', twice)
  else
    WriteLn(sum, ' / ', twice);
  Result := sum;
end;

var
  i: Integer;
  s: string;
begin
  Sleep(1200);
  for i := 1 to 5 do
  begin
    s := ParamStr(1);
    if AddUp(i, 10, s) > 12 then
      Break;
  end;
end.
