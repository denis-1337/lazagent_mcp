{ SPDX-License-Identifier: Apache-2.0 }
unit lm.dbg;

{Level 3: Data and control side of the IDE debugger for the MCP tools.

  The IDE captures its debugger manager at launch (ide/main.pp:1645)
  `DebugBossManager:=DebugBoss;`. The global pointer `DebugBossManager` comes from
  the component unit DbgIntfDebuggerBase (debuggerIntf package),
  is a descendant of TBaseDebugManager (package idedebugger, unit)
  BaseDebugManager, class name there:111). about the manager, what
  Agent needs: state, the commands allowed in the current state, breakpoints,
  Aufrufstapel.

  Intentionally NOT used: TDebuggerIntf directly. Its access is source-side
  protected with IFDEF DBG WITH DEBUGGER DEBUG
  (ide/packages/idedebugger/basedebugmanager.pas:134, ide/debugmanager.pas:212),
  a package does not get past it - and the manager methods do the same,
  but including the IDE own rework (source markings, windows, menu).

  Intentionally NOT used: RunDebugger. The Declaration says
  "waits till program ends" (ide/debugmanager.pas:267); in the main thread of the IDE
  It would be an act that no one can break off. Approaching debug run or
  ide command, here only state, breakpoints and stacks.}

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpjson, CompOptsIntf, ProjectIntf;

function DbgManagerFound: Boolean;
{Fuellt in aOut `state`, `allowed commands`, `debugger backend` and `note`
  (and when the program is stationary, the execution point fields). False if in
  This IDE is not a manager accessible.}
function DbgStateFields(aOut: TJSONObject): Boolean;
{All breakpoints, as the IDE wears them - not the stored .lps.}
function DbgBreakpointArray: TJSONArray;
{The call stack of the stopped program. aErr, if there is none.}
function DbgFrameArray(out aErr: string): TJSONArray;
function DbgAddBreakpoint(const aFile: string; aLine: Integer;
  const aCondition: string; out aErr: string): Boolean;
{A question that would put the debugger start in a window, but which
  Agent can answer: the answer is then '' (nothing in the way) or the text
  Ask them about the order that makes them obsolete.}
function DbgBlockingQuestion: string;
{The format names as project options understands it.}
function DbgInfoTypeName(aType: TCompilerDbgSymbolType): string;
function DbgInfoTypeFromName(const aName: string; out aType: TCompilerDbgSymbolType): Boolean;

{Get the last lines from the log window of the debugger: the IDE holds
  it in a file under its configuration. aNote wears the honest statement,
  If there was nothing to fetch (no file, locked, empty).}
function DbgOutputTail(aMaxLines, aMaxChars: Integer; out aPath, aNote: string): TStrings;

function DbgRemoveBreakpoint(const aFile: string; aLine: Integer;
  out aErr: string): Boolean;
function DbgSetBreakpointFlag(const aFile: string; aLine: Integer;
  const aFlag, aValue: string; out aErr: string): Boolean;

{The stopped program data: local variables, registers, threads,
  Register values and the console. All of this talks to the debugger that the IDE
  Wearing yourself – not with your own.}
function DbgLocalsArray(aThread, aFrame: Integer; out aErr: string): TJSONArray;
function DbgRegistersArray(aThreadId, aFrame: Integer;
  const aFormat: string; out aErr: string): TJSONArray;
function DbgThreadsArray(out aErr: string): TJSONArray;
{An expression is requested and comes back later: DbgEvaluateStart says,
  that the question is asked, DbgEvalValuesArray picks up the answers.}
function DbgEvaluateStart(const aExpr: string; out aErr: string): string;
function DbgEvalValuesArray(out aNote: string; out aRun: Integer;
  out aSkipped: Integer): TJSONArray;
{Several outlets, but one after the other: the built-in debugger
  Only ever answers an evaluation at once.}
function DbgEvaluateSpread(aExprs: TStrings; out aErr: string): string;
function DbgModifyValue(const aExpr, aValue: string; out aErr: string): string;
{The state changes reported by the debugger and the program’s console.}
{If the debugger reports: this call logs it, from there
  the ring also counts the change of state. The tools already do this at the
  Registration so that an agent does not change.}
procedure DbgWatchNow;
function DbgEventArray: TJSONArray;
function DbgConsoleText(aMaxChars: Integer; out aNote: string): string;
{Before the start: have your own pseudo-terminal to the fpdebug-ConsoleTty.
  This is the only way to get a channel without IDE source text; the
  Debugger reads the slave, the package the master.}
function DbgConsolePrepare(out aErr: string): string;

{Exception stopping points: the three switches used by the fpdebug when loading
  program from the debugger properties reads. The property is protected;
  a descendant is allowed to read/write it, and Assign copies the value without
  IDE source patch.}
function DbgExceptionBreakpoints(const aAction, aNames: string;
  out aErr: string): TJSONArray;

{Breakpoint actions: the automatic actions that the IDE takes when hitting
  performed. The output comes via the EventLogHandler, which the package is sent to the
  Debugger hangs; It will be heard and passed on to the IDE.}
function DbgSetBreakpointActions(const aFile: string; aLine: Integer;
  const aActions, aLogMessage, aEvalExpr: string; aLogStack, aAutoContinueMs: Integer;
  out aErr: string): string;
function DbgBreakpointLog(out aNote: string): TJSONArray;

{The remaining buttons: run up to the cursor line or step, the
  change frame of the stack, a running program in the hand
  take or release, name the programs that the debugger sees, and
  Type something into your console.}
function DbgRunToCursor(const aFile: string; aLine: Integer;
  out aErr: string): string;
function DbgStepToCursor(const aFile: string; aLine: Integer;
  out aErr: string): string;
function DbgSelectFrame(aIndex: Integer; out aErr: string): string;
function DbgDetach(out aErr: string): string;
function DbgAttach(const aPid: string; out aErr: string): string;
{Stop without the detour via ecStopProgram: the public DoStopProject
  Also stops a session that is stopped without command.}
function DbgForceStop(out aErr: string): string;
function DbgProcessArray(out aErr, aNote: string): TJSONArray;
function DbgConsoleSend(const aText: string; out aErr: string): string;

implementation




uses
  {$IFDEF LM_HAS_IDEPROJECT}
  System.UITypes, LCLType, LazConf, IDEIntf, LazIDEIntf, LazDebuggerIntfBaseTypes, LazDebuggerIntf,
  DbgIntfDebuggerBase,
  DbgIntfMiscClasses, DbgIntfPseudoTerminal, BaseDebugManager,
  Debugger, IDEDebuggerBase, IdeDebuggerWatchResult, IDEDebuggerWatchValueIntf,
  IdeDebuggerOpts, ProjectDebugLink,
  FpDebugDebugger, FpDebugDebuggerUtils,
  {$ENDIF}
  lm.ideapi, lm.maintread, lm.log;

{$IFDEF LM_HAS_IDEPROJECT}

{The display formats that a register value offers - as a name for the answer.}
function DbgSupportedFormats(rv: TRegisterValue): string;
const
  Names: array[TRegisterDisplayFormat] of string =
    ('default', 'hex', 'binary', 'octal', 'decimal', 'raw');
var
  f: TRegisterDisplayFormat;
begin
  Result := '';
  for f := Low(TRegisterDisplayFormat) to High(TRegisterDisplayFormat) do
    if rv.HasValueFormat[f] then
    begin
      if Result <> '' then Result := Result + ',';
      Result := Result + Names[f];
    end;
end;

{A number from the text that the debugger calls the register.}
function DbgNumberFromText(const s: string; out aNum: Int64): Boolean;
var
  t: string;
  neg, hex: Boolean;
  i: Integer;
  d: Int64;
begin
  Result := False;
  aNum := 0;
  t := Trim(s);
  if t = '' then Exit;
  neg := False;
  if t[1] = '-' then
  begin
    neg := True;
    Delete(t, 1, 1);
  end;
  hex := False;
  if (Length(t) >= 2) and (t[1] = '0') and ((t[2] = 'x') or (t[2] = 'X')) then
  begin
    hex := True;
    Delete(t, 1, 2);
  end
  else if (Length(t) >= 1) and (t[1] = '$') then
  begin
    hex := True;
    Delete(t, 1, 1);
  end
  else if Pos('A', UpperCase(t)) > 0 then
    hex := True;
  if t = '' then Exit;
  for i := 1 to Length(t) do
    if not (t[i] in ['0'..'9', 'A'..'F', 'a'..'f']) then Exit;
  d := 0;
  if hex then
  begin
    for i := 1 to Length(t) do
      if t[i] in ['0'..'9'] then
        d := d * 16 + (Ord(t[i]) - Ord('0'))
      else
        d := d * 16 + (Ord(UpperCase(t)[i]) - Ord('A') + 10);
  end
  else
    for i := 1 to Length(t) do
      d := d * 10 + (Ord(t[i]) - Ord('0'));
  if neg then d := -d;
  aNum := d;
  Result := True;
end;

function DbgToBin(aNum: QWord): string;
var
  v: QWord;
begin
  Result := '';
  v := aNum;
  if v = 0 then Exit('0');
  while v > 0 do
  begin
    Result := Chr(Ord('0') + Integer(v and 1)) + Result;
    v := v shr 1;
  end;
end;

{Number types that makes the package from the number of the debugger - the debugger
  itself usually only offers its standard text image.}
function DbgDerivedForms(rv: TRegisterValue): string;
var
  n: Int64;
begin
  Result := '';
  if not DbgNumberFromText(rv.Value, n) then Exit;
  Result := 'hex $' + IntToHex(n, 8) + ', bin ' + DbgToBin(QWord(n));
end;

{Short text from a file, null bytes as spaces.}
function RegisterSizeBytes(const aName: string): Integer;
var
  n: string;
begin
  Result := 0;
  n := LowerCase(aName);
  if (n = 'rax') or (n = 'rbx') or (n = 'rcx') or (n = 'rdx') or
     (n = 'rsi') or (n = 'rdi') or (n = 'rbp') or (n = 'rsp') or
     (n = 'rip') or (n = 'r8') or (n = 'r9') or (n = 'r10') or
     (n = 'r11') or (n = 'r12') or (n = 'r13') or (n = 'r14') or
     (n = 'r15') or (n = 'rflags') then
    Result := 8
  else if (n = 'eax') or (n = 'ebx') or (n = 'ecx') or (n = 'edx') or
          (n = 'esi') or (n = 'edi') or (n = 'ebp') or (n = 'esp') or
          (n = 'eip') or (n = 'eflags') then
    Result := 4
  else if (n = 'ax') or (n = 'bx') or (n = 'cx') or (n = 'dx') or
          (n = 'si') or (n = 'di') or (n = 'bp') or (n = 'sp') or
          (n = 'cs') or (n = 'ds') or (n = 'es') or (n = 'fs') or
          (n = 'gs') or (n = 'ip') or (n = 'flags') then
    Result := 2
  else if (n = 'al') or (n = 'ah') or (n = 'bl') or (n = 'bh') or
          (n = 'cl') or (n = 'ch') or (n = 'dl') or (n = 'dh') or
          (n = 'sil') or (n = 'sih') or (n = 'dil') or (n = 'dih') or
          (n = 'bpl') or (n = 'bph') or (n = 'spl') or (n = 'sph') or
          (n = 'r8b') or (n = 'r9b') or (n = 'r10b') or (n = 'r11b') or
          (n = 'r12b') or (n = 'r13b') or (n = 'r14b') or (n = 'r15b') then
    Result := 1;
end;

function RawBytesHex(aNum: QWord; aSize: Integer): string;
var
  i: Integer;
begin
  Result := '';
  for i := 0 to aSize - 1 do
  begin
    if Result <> '' then Result := Result + ' ';
    Result := Result + IntToHex((aNum shr (i * 8)) and $FF, 2);
  end;
end;

{The eflags display of fpdebug is text (CF, ZF, ...). From there, they will
  Bits rebuilt so that the agent does not display text after the bit position
  Must ask. IOPL is the only value that is not a single bit.}
function EFflagsBits(const aText: string; out aFlags: string; out aBits: QWord): Boolean;
var
  t, tok: string;
  p, i, v: Integer;
  bits: QWord;

  procedure AddFlag(const aFlag: string; aBit: Integer);
  begin
    if aFlag <> '' then
    begin
      if aFlags <> '' then aFlags := aFlags + ' ';
      aFlags := aFlags + aFlag;
      bits := bits or (QWord(1) shl aBit);
    end;
  end;

begin
  Result := False;
  aFlags := '';
  aBits := 0;
  bits := 0;
  t := Trim(aText);
  if t = '' then Exit;
  p := 1;
  while p <= Length(t) do
  begin
    while (p <= Length(t)) and (t[p] in [' ', ',', ';']) do Inc(p);
    if p > Length(t) then Break;
    i := p;
    while (i <= Length(t)) and not (t[i] in [' ', ',', ';']) do Inc(i);
    tok := UpperCase(Copy(t, p, i - p));
    if tok = 'CF' then AddFlag('CF', 0)
    else if tok = 'PF' then AddFlag('PF', 2)
    else if tok = 'AF' then AddFlag('AF', 4)
    else if tok = 'ZF' then AddFlag('ZF', 6)
    else if tok = 'SF' then AddFlag('SF', 7)
    else if tok = 'TF' then AddFlag('TF', 8)
    else if tok = 'IF' then AddFlag('IF', 9)
    else if tok = 'DF' then AddFlag('DF', 10)
    else if tok = 'OF' then AddFlag('OF', 11)
    else if tok = 'NT' then AddFlag('NT', 14)
    else if tok = 'RF' then AddFlag('RF', 16)
    else if tok = 'VM' then AddFlag('VM', 17)
    else if tok = 'AC' then AddFlag('AC', 18)
    else if tok = 'VIF' then AddFlag('VIF', 19)
    else if tok = 'VIP' then AddFlag('VIP', 20)
    else if tok = 'ID' then AddFlag('ID', 21)
    else if (Length(tok) > 5) and (Copy(tok, 1, 5) = 'IOPL=') then
    begin
      v := StrToIntDef(Copy(tok, 6, MaxInt), 0);
      bits := bits or ((QWord(v) and 3) shl 12);
      if aFlags <> '' then aFlags := aFlags + ' ';
      aFlags := aFlags + 'IOPL=' + IntToStr(v and 3);
    end;
    p := i;
  end;
  aBits := bits;
  Result := aFlags <> '';
end;

procedure AddRegisterRawInfo(aOut: TJSONObject; rv: TRegisterValue);
var
  num: Int64;
  sz: Integer;
  bits: QWord;
  fl, n: string;
begin
  sz := RegisterSizeBytes(rv.Name);
  n := LowerCase(rv.Name);
  if (n = 'eflags') or (n = 'rflags') or (n = 'flags') then
  begin
    if EFflagsBits(rv.Value, fl, bits) then
    begin
      aOut.Add('flags', fl);
      aOut.Add('bits', IntToHex(bits, 8));
      aOut.Add('size_bytes', sz);
      Exit;
    end;
  end;
  if (sz = 0) or not DbgNumberFromText(rv.Value, num) then
  begin
    aOut.Add('raw_note', 'raw bytes need an integer register value; this one is text only');
    Exit;
  end;
  aOut.Add('raw_bytes', RawBytesHex(QWord(num), sz));
  aOut.Add('size_bytes', sz);
end;

function ReadShortFile(const aName: string; aMax: Integer): string;
var
  fs: TFileStream;
  buf: array[0..511] of Char;
  n, i: Integer;
begin
  Result := '';
  if not FileExists(aName) then Exit;
  fs := nil;
  try
    fs := TFileStream.Create(aName, fmOpenRead or fmShareDenyNone);
  except
    fs := nil;
  end;
  if fs = nil then Exit;
  try
    n := fs.Read(buf, High(buf));
    if n <= 0 then Exit;
    for i := 0 to n - 1 do
      if buf[i] = #0 then buf[i] := ' ';
    SetLength(Result, n);
    Move(buf, Result[1], n);
    if Length(Result) > aMax then Result := Copy(Result, 1, aMax);
  finally
    fs.Free;
  end;
end;

{Programs that the operating system core knows if the debugger itself does not
  called. The answer clearly says this: this is not the debugger.}
function ProcOsList(aItems: TJSONArray): Integer;
var
  rec: TSearchRec;
  pid, comm, cmd, base: string;
  o: TJSONObject;
  i: Integer;
  ok: Boolean;
begin
  Result := 0;
  if aItems = nil then Exit;
  if FindFirst('/proc/*', faDirectory, rec) <> 0 then Exit;
  try
    repeat
      if Result >= 300 then Break;
      if (rec.Attr and faDirectory) = 0 then Continue;
      base := rec.Name;
      if base = '.' then Continue;
      ok := Length(base) > 0;
      for i := 1 to Length(base) do
        if not CharInSet(base[i], ['0' .. '9']) then ok := False;
      if not ok then Continue;
      pid := base;
      comm := ReadShortFile('/proc/' + pid + '/comm', 60);
      cmd := ReadShortFile('/proc/' + pid + '/cmdline', 140);
      o := TJSONObject.Create;
      o.Add('pid', pid);
      if comm <> '' then o.Add('program', comm);
      if cmd <> '' then o.Add('command', cmd);
      o.Add('source', 'the operating system (/proc), not the debugger');
      aItems.Add(o);
      Inc(Result);
    until FindNext(rec) <> 0;
  finally
    FindClose(rec);
  end;
end;

function DbgMgr: TBaseDebugManager;
begin
  Result := nil;
  if DebugBossManager = nil then Exit;
  if DebugBossManager is TBaseDebugManager then
    Result := TBaseDebugManager(DebugBossManager);
end;

function StateName(aState: TDBGState): string;
begin
  case aState of
    dsNone: Result := 'none';
    dsIdle: Result := 'idle';
    dsStop: Result := 'stopped';
    dsPause: Result := 'paused';
    dsInternalPause: Result := 'internally_paused';
    dsInit: Result := 'starting';
    dsRun: Result := 'running';
    dsError: Result := 'error';
    dsDestroying: Result := 'shutting_down';
  else
    Result := 'unknown';
  end;
end;

function CommandNames(c: TDBGCommands): TJSONArray;
var
  a: TJSONArray;
begin
  a := TJSONArray.Create;
  if dcRun in c then a.Add('run');
  if dcPause in c then a.Add('pause');
  if dcStop in c then a.Add('stop');
  if dcStepOver in c then a.Add('step_over');
  if dcStepInto in c then a.Add('step_into');
  if dcStepOut in c then a.Add('step_out');
  if dcStepTo in c then a.Add('step_to_cursor');
  if dcRunTo in c then a.Add('run_to_cursor');
  if dcJumpto in c then a.Add('jump_to');
  if dcAttach in c then a.Add('attach');
  if dcDetach in c then a.Add('detach');
  if dcBreak in c then a.Add('break_now');
  if dcWatch in c then a.Add('watch');
  if dcLocal in c then a.Add('local');
  if dcEvaluate in c then a.Add('evaluate');
  if dcModify in c then a.Add('modify');
  if dcEnvironment in c then a.Add('environment');
  if dcSetStackFrame in c then a.Add('set_stack_frame');
  if dcDisassemble in c then a.Add('disassemble');
  if dcStepOverInstr in c then a.Add('step_over_instruction');
  if dcStepIntoInstr in c then a.Add('step_into_instruction');
  if dcSendConsoleInput in c then a.Add('send_console_input');
  Result := a;
end;

function KindName(k: TDBGBreakPointKind): string;
begin
  case k of
    bpkSource: Result := 'source';
    bpkAddress: Result := 'address';
    bpkData: Result := 'data';
  else
    Result := 'unknown';
  end;
end;

function DbgManagerFound: Boolean;
begin
  Result := DbgMgr <> nil;
end;

{Where is the programme? The guidance literature for this is the call stack:
  TCallStackList (components/debuggerintf/dbgintfdebuggerbase.pp:929) is a
  List per thread, each entry a TCallStackBase with Count, CurrentIndex and
  Entries[i]: TCallStackEntry (there: 830 with FunctionName/Source/Line/Argument*).
  TIDELineInfo, on the other hand, can only look up addresses; there is no
  "current file" field.}
function FirstStack(aList: TCallStackList): TCallStackBase;
begin
  Result := nil;
  if aList = nil then Exit;
  if aList.Count <= 0 then Exit;
  Result := aList.Entries[0];
end;

procedure AddExecutionPoint(aOut: TJSONObject);
var
  m: TBaseDebugManager;
  st: TCallStackBase;
  e: TCallStackEntry;
  idx: Integer;
begin
  m := DbgMgr;
  if (m = nil) or (m.CallStack = nil) or (m.CallStack.CallStackList = nil) then Exit;
  st := FirstStack(m.CallStack.CallStackList);
  if (st = nil) or (st.Count <= 0) then Exit;
  idx := st.CurrentIndex;
  if (idx < 0) or (idx >= st.Count) then idx := 0;
  e := st.Entries[idx];
  if e = nil then Exit;
  if e.Source <> '' then aOut.Add('execution_point_file', e.Source);
  if e.Line > 0 then aOut.Add('execution_point_line', e.Line);
  if e.FunctionName <> '' then aOut.Add('execution_point_function', e.FunctionName);
end;

const
  {How long a takeover may stay pending before the answer calls it "failed".
    gdb first reads the debug symbols of the program and of every library, and
    that costs seconds even for a small program. The first draft waited two
    seconds and judged a healthy gdb takeover as failed (measured 0.14.0 with
    the GNU debugger behind the IDE); the wait here costs nothing, because it
    only decides how the answer is worded - the debugger thread is never held.}
  AttachGraceSeconds: Double = 25;

type
  TAttachStatus = (asNone, asPending, asAccepted, asFailed);

var
  FAttachStatus: TAttachStatus = asNone;
  FAttachPid: string = '';
  FAttachSince: TDateTime = 0;

function AttachStatusName(aStatus: TAttachStatus): string;
begin
  case aStatus of
    asPending: Result := 'pending';
    asAccepted: Result := 'accepted';
    asFailed: Result := 'failed';
  else
    Result := 'none';
  end;
end;

{The attach back message as a field: not a new tool, but what the
  He knows about the last takeover. After two seconds without stopping or
  Error is the acceptance no longer honest "pending"; She is “failed”.}
procedure AddAttachField(aOut: TJSONObject; m: TBaseDebugManager);
var
  o: TJSONObject;
  elapsed: Double;
begin
  if FAttachStatus = asNone then Exit;
  if (FAttachStatus = asPending) and (m <> nil) then
  begin
    if m.State in [dsPause, dsInternalPause] then
      FAttachStatus := asAccepted
    else if m.State in [dsError, dsStop, dsNone] then
      FAttachStatus := asFailed;
  end;
  if FAttachStatus = asPending then
  begin
    elapsed := (Now - FAttachSince) * 86400;
    if elapsed > AttachGraceSeconds then FAttachStatus := asFailed;
  end;
  o := TJSONObject.Create;
  o.Add('pid', FAttachPid);
  o.Add('status', AttachStatusName(FAttachStatus));
  o.Add('since', FormatDateTime('hh:nn:ss', FAttachSince));
  if FAttachStatus = asFailed then
    o.Add('note', 'the debugger reported no stop and no error within '
      + IntToStr(Round(AttachGraceSeconds)) + ' seconds; gdb may still be '
      + 'reading the debug symbols, the process may have stayed untouched (no '
      + 'debug symbols), or the attach was refused. debugger_state repeats '
      + 'this field, so looking again is the way to wait.');
  aOut.Add('attach', o);
end;

function DbgStateFields(aOut: TJSONObject): Boolean;
var
  m: TBaseDebugManager;
  note: string;
begin
  Result := False;
  m := DbgMgr;
  if m = nil then Exit;
  aOut.Add('state', StateName(m.State));
  aOut.Add('allowed_commands', CommandNames(m.Commands));
  AddAttachField(aOut, m);
  note := IdeApi.DeferredNote;
  if note <> '' then aOut.Add('last_action_note', note);
  if m.DebuggerClass <> nil then
    aOut.Add('debugger_backend', m.DebuggerClass.Caption);
  if m.State in [dsNone, dsIdle, dsStop, dsError] then
  begin
    aOut.Add('note', 'nothing stands still right now: call stack, locals and '
      + 'expression values exist only while the program is paused, stopped on a '
      + 'breakpoint or after a step. Set a breakpoint with debug_breakpoint '
      + '(action=set) and start with debug_run.');
    Result := True;
    Exit;
  end;
  AddExecutionPoint(aOut);
  if m.State = dsRun then
    aOut.Add('note', 'the program runs free: it stands still only where a '
      + 'breakpoint, a step or debug_pause holds it, and until then there are no '
      + 'frames, no locals and no values to read.')
  else
    aOut.Add('note', 'the program stands still: debugger_frames now carries data.');
  Result := True;
end;

var
  FBreakpointLogLines: TStringList = nil;

function FindBp(m: TBaseDebugManager; const aFile: string;
  aLine: Integer): TIDEBreakPoint; forward;

function BpActionName(aAction: TIDEBreakPointAction): string;
begin
  case aAction of
    bpaStop: Result := 'stop';
    bpaEnableGroup: Result := 'enable_group';
    bpaDisableGroup: Result := 'disable_group';
    bpaLogMessage: Result := 'log_message';
    bpaEValExpression: Result := 'evaluate_expression';
    bpaLogCallStack: Result := 'log_call_stack';
    bpaTakeSnapshot: Result := 'take_snapshot';
  else Result := 'unknown';
  end;
end;

function BpActionsText(aSet: TIDEBreakPointActions): string;
var
  a: TIDEBreakPointAction;
begin
  Result := '';
  for a := Low(TIDEBreakPointAction) to High(TIDEBreakPointAction) do
    if a in aSet then
    begin
      if Result <> '' then Result := Result + ',';
      Result := Result + BpActionName(a);
    end;
end;

function BpActionSetFromNames(const aNames: string; out aSet: TIDEBreakPointActions;
  out aUnknown: string): Boolean;
var
  p, i: Integer;
  tok: string;
begin
  Result := False;
  aSet := [];
  aUnknown := '';
  p := 1;
  while p <= Length(aNames) do
  begin
    while (p <= Length(aNames)) and (aNames[p] in [' ', ',', ';']) do Inc(p);
    if p > Length(aNames) then Break;
    i := p;
    while (i <= Length(aNames)) and not (aNames[i] in [' ', ',', ';']) do Inc(i);
    tok := LowerCase(Copy(aNames, p, i - p));
    if tok = 'stop' then aSet := aSet + [bpaStop]
    else if tok = 'enable_group' then aSet := aSet + [bpaEnableGroup]
    else if tok = 'disable_group' then aSet := aSet + [bpaDisableGroup]
    else if tok = 'log_message' then aSet := aSet + [bpaLogMessage]
    else if (tok = 'evaluate_expression') or (tok = 'eval_expression') then
      aSet := aSet + [bpaEValExpression]
    else if tok = 'log_call_stack' then aSet := aSet + [bpaLogCallStack]
    else if tok = 'take_snapshot' then aSet := aSet + [bpaTakeSnapshot]
    else
    begin
      if aUnknown <> '' then aUnknown := aUnknown + ', ';
      aUnknown := aUnknown + tok;
    end;
    p := i;
  end;
  if aUnknown <> '' then
  begin
    aUnknown := 'unknown breakpoint action(s): ' + aUnknown
      + ' (stop, enable_group, disable_group, log_message, evaluate_expression, log_call_stack, take_snapshot)';
    Exit;
  end;
  Result := True;
end;

function DbgSetBreakpointActions(const aFile: string; aLine: Integer;
  const aActions, aLogMessage, aEvalExpr: string; aLogStack, aAutoContinueMs: Integer;
  out aErr: string): string;
var
  m: TBaseDebugManager;
  b, sl: TIDEBreakPoint;
  mb: TDBGBreakPoint;
  acts: TIDEBreakPointActions;
  unk: string;
  j: Integer;
begin
  Result := '';
  aErr := '';
  m := DbgMgr;
  if (m = nil) or m.Destroying or (m.BreakPoints = nil) then
  begin
    aErr := 'this IDE carries no debugger manager (or it is shutting down)';
    Exit;
  end;
  if (aFile = '') or (aLine < 1) then
  begin
    aErr := 'actions need filename and line of an existing breakpoint';
    Exit;
  end;
  b := FindBp(m, aFile, aLine);
  if b = nil then
  begin
    aErr := 'no breakpoint at ' + aFile + ':' + IntToStr(aLine)
      + ' - set it first with debug_breakpoint action=set';
    Exit;
  end;
  if not BpActionSetFromNames(aActions, acts, unk) then
  begin
    aErr := unk;
    Exit;
  end;
  {The IDE list item stores the settings, but the breakpoint that the debugger
    actually hits is linked in the debugger-side master list. Apply the settings
    to the IDE-side object and to every linked slave with the same source line.}
  try
    b.Actions := acts;
    if aLogMessage <> '' then b.LogMessage := aLogMessage;
    if aLogStack > 0 then b.LogCallStackLimit := aLogStack;
    if aEvalExpr <> '' then b.LogEvalExpression := aEvalExpr;
    if aAutoContinueMs > 0 then b.AutoContinueTime := Cardinal(aAutoContinueMs);
    if (m.BreakPoints.Master <> nil) then
      for j := 0 to m.BreakPoints.Master.Count - 1 do
      begin
        mb := TDBGBreakPoint(m.BreakPoints.Master.Items[j]);
        if (mb = nil) or (mb.Slave = nil) then Continue;
        if not (mb.Slave is TIDEBreakPoint) then Continue;
        sl := TIDEBreakPoint(mb.Slave);
        if (CompareText(mb.Source, b.Source) = 0) and
           (IntToStr(mb.Line) = IntToStr(b.Line)) then
        begin
          sl.Actions := acts;
          if aLogMessage <> '' then sl.LogMessage := aLogMessage;
          if aLogStack > 0 then sl.LogCallStackLimit := aLogStack;
          if aEvalExpr <> '' then sl.LogEvalExpression := aEvalExpr;
          if aAutoContinueMs > 0 then
            sl.AutoContinueTime := Cardinal(aAutoContinueMs);
        end;
      end;
    Result := 'breakpoint actions now: ' + aActions;

  except
    on E: Exception do
      aErr := 'the debugger refused the breakpoint actions: ' + E.Message;
  end;
end;

function DbgBreakpointLog(out aNote: string): TJSONArray;
var
  i: Integer;
  o: TJSONObject;
begin
  Result := TJSONArray.Create;
  aNote := '';
  if FBreakpointLogLines = nil then
  begin
    aNote := 'no breakpoint-log lines are captured yet: the first state change '
      + 'of the debugger installs the listener; set a breakpoint and run';
    Exit;
  end;
  for i := 0 to FBreakpointLogLines.Count - 1 do
  begin
    o := TJSONObject.Create;
    o.Add('line', FBreakpointLogLines[i]);
    Result.Add(o);
  end;
  if Result.Count = 0 then
    aNote := 'the listener is installed but no breakpoint message arrived yet';
end;

function DbgBreakpointArray: TJSONArray;
var
  m: TBaseDebugManager;
  i: Integer;
  b: TIDEBreakPoint;
  o: TJSONObject;
begin
  Result := TJSONArray.Create;
  m := DbgMgr;
  if (m = nil) or m.Destroying or (m.BreakPoints = nil) then Exit;
  {After a project closure or when closing the IDE, the list can still
    They are showing up, but their objects have already gone down. The
    Tools are then not allowed to respond with an AccessViolation.}
  try
    for i := 0 to m.BreakPoints.Count - 1 do
    begin
      b := m.BreakPoints.Items[i];
      if b = nil then Continue;
    o := TJSONObject.Create;
    o.Add('file', b.Source);
    o.Add('line', b.Line);
    o.Add('enabled', b.Enabled);
    o.Add('kind', KindName(b.Kind));
    if b.Expression <> '' then o.Add('condition', b.Expression);
    if b.Actions <> [] then o.Add('actions', BpActionsText(b.Actions));
    if b.LogMessage <> '' then o.Add('log_message', b.LogMessage);
    if b.HitCount <> 0 then o.Add('hit_count', b.HitCount);
      Result.Add(o);
    end;
  except
    on E: Exception do
      Result.Clear;
  end;
end;

function DbgFrameArray(out aErr: string): TJSONArray;
var
  m: TBaseDebugManager;
  lst: TCallStackList;
  st: TCallStackBase;
  e: TCallStackEntry;
  i, k, j, stacks: Integer;
  o: TJSONObject;
  args: TJSONArray;
  requested: Boolean;
begin
  Result := TJSONArray.Create;
  aErr := '';
  requested := False;
  m := DbgMgr;
  if m = nil then
  begin
    aErr := 'this IDE carries no debugger manager';
    Exit;
  end;
  if (m.CallStack = nil) or (m.CallStack.CallStackList = nil) then
  begin
    aErr := 'the IDE has no call stack for the current state';
    Exit;
  end;
  lst := m.CallStack.CallStackList;
  stacks := lst.Count;
  for k := 0 to stacks - 1 do
  begin
    st := lst.Entries[k];
    if st = nil then Continue;
    if st.Count <= 0 then
    begin
      {The IDE fills the stack only for its own windows. Whoever directs him
        reads, must request it from the debugger - the same way that the IDE
        itself does (components/lazdebuggers/lazdebuggerfp/fpdebugdebugger.pas
        :813 'UpdateCallstack_DecRef; // This trigger PrepareRange').}
      try
        st.PrepareRange(0, 24);
        requested := True;
      except
      end;
    end;
    if st.Count <= 0 then Continue;
    for i := 0 to st.Count - 1 do
    begin
      e := st.Entries[i];
      if e = nil then Continue;
      o := TJSONObject.Create;
      o.Add('index', e.Index);
      o.Add('is_current', i = st.CurrentIndex);
      if stacks > 1 then o.Add('thread_stack', k);
      o.Add('function', e.FunctionName);
      if e.Source <> '' then o.Add('file', e.Source);
      if e.Line > 0 then o.Add('line', e.Line);
      if e.ArgumentCount > 0 then
      begin
        args := TJSONArray.Create;
        for j := 0 to e.ArgumentCount - 1 do
          args.Add(e.ArgumentNames[j] + ' = ' + e.ArgumentValues[j]);
        o.Add('arguments', args);
      end;
      Result.Add(o);
    end;
  end;
  if Result.Count = 0 then
  begin
    if requested and (m.State in [dsPause, dsInternalPause, dsStop]) then
      aErr := 'the frames were asked of the debugger just now; they arrive in '
        + 'its own time, so call debugger_frames once more. debugger_state '
        + 'already names the line the program stands on (''execution_point_line'').'
    else if m.State in [dsPause, dsInternalPause, dsStop] then
      aErr := 'the stack of this stop is not with the IDE yet: it asks its '
        + 'debugger thread for the frames in its own time, and the answer comes '
        + 'a moment later - ask again. debugger_state already names the line the '
        + 'program stands on (''execution_point_line'').'
    else
      aErr := 'the call stack is empty: the program does not stand still. Set a '
        + 'breakpoint with debug_breakpoint (action=set), start with debug_run '
        + 'and ask again once debugger_state says paused.';
  end;
end;

function FindBp(m: TBaseDebugManager; const aFile: string;
  aLine: Integer): TIDEBreakPoint;
begin
  Result := nil;
  if (m = nil) or m.Destroying then Exit;
  try
    if m.BreakPoints <> nil then
      Result := m.BreakPoints.Find(aFile, aLine);
  except
    on E: Exception do Result := nil;
  end;
end;

function DbgAddBreakpoint(const aFile: string; aLine: Integer;
  const aCondition: string; out aErr: string): Boolean;
var
  m: TBaseDebugManager;
  b: TIDEBreakPoint;
begin
  Result := False;
  aErr := '';
  m := DbgMgr;
  if (m = nil) or m.Destroying or (m.BreakPoints = nil) then
  begin
    aErr := 'this IDE carries no debugger manager (or it is shutting down)';
    Exit;
  end;
  if aFile = '' then begin aErr := 'missing filename'; Exit; end;
  if aLine < 1 then begin aErr := 'line must be 1 or greater'; Exit; end;
  b := FindBp(m, aFile, aLine);
  if b = nil then
  try
    b := m.BreakPoints.Add(aFile, aLine);
  except
    on E: Exception do
    begin
      aErr := 'the debugger refused the breakpoint request: ' + E.Message;
      Exit;
    end;
  end;
  if b = nil then
  begin
    aErr := 'the IDE refused the breakpoint at ' + aFile + ':' + IntToStr(aLine)
      + ' - the file has to belong to the open project or at least exist';
    Exit;
  end;
  try
    if aCondition <> '' then b.Expression := aCondition;
    Result := True;
  except
    on E: Exception do
      aErr := 'the debugger refused the breakpoint setting: ' + E.Message;
  end;
end;

function DbgInfoTypeName(aType: TCompilerDbgSymbolType): string;
begin
  case aType of
    dsAuto: Result := 'auto';
    dsStabs: Result := 'stabs';
    dsDwarf2: Result := 'dwarf2';
    dsDwarf2Set: Result := 'dwarf2_set';
    dsDwarf3: Result := 'dwarf3';
  else
    Result := 'unknown';
  end;
end;

function DbgInfoTypeFromName(const aName: string;
  out aType: TCompilerDbgSymbolType): Boolean;
begin
  Result := True;
  if SameText(aName, 'auto') then aType := dsAuto
  else if SameText(aName, 'stabs') then aType := dsStabs
  else if SameText(aName, 'dwarf2') then aType := dsDwarf2
  else if SameText(aName, 'dwarf2_set') or SameText(aName, 'dwarf2set')
    then aType := dsDwarf2Set
  else if SameText(aName, 'dwarf3') then aType := dsDwarf3
  else
  begin
    Result := False;
    aType := dsAuto;
  end;
end;

function DbgBlockingQuestion: string;
var
  m: TBaseDebugManager;
  prj: TLazProject;
  co: TLazCompilerOptions;
  req: TDebugCompilerRequirements;
  want: string;
begin
  {The IDE checks before the start with debugger whether the project is the right
    Debug information writes, and otherwise asks in a window (see
    DoInitProjectRun in ide/main.pp with dcrDwarfOnly / dcrNoExternalDbgInfo /
    dcrExternalDbgInfoOnly and TTaskDialog. If the question remains unanswered,
    the start stops silently: the agent only sees a program that never runs.
    Therefore, the question is here before the start, with the order that it excites.}
  Result := '';
  m := DbgMgr;
  if m = nil then Exit;
  if LazarusIDE = nil then Exit;
  prj := LazarusIDE.ActiveProject;
  if prj = nil then Exit;
  co := prj.LazCompilerOptions;
  if co = nil then Exit;
  req := m.RequiredCompilerOpts(co.TargetCPU, co.TargetOS);

  if (dcrDwarfOnly in req)
    and not (co.DebugInfoType in [dsDwarf2, dsDwarf2Set, dsDwarf3]) then
  begin
    if dcrPreferDwarf3 in req then want := 'dwarf3' else want := 'dwarf2_set';
    Result := 'the debugger of this IDE (' + m.DebuggerClass.Caption + ') reads '
      + 'only DWARF debug information, but this project writes "'
      + DbgInfoTypeName(co.DebugInfoType) + '". Starting anyway would put a '
      + 'question window in front of the user and nothing would run, so this '
      + 'call stopped. Choose the format first - project_options with '
      + '"action": "set" and "options": {"debug_info_type": "' + want + '"} - '
      + 'then start again. What the format switch costs: DWARF is what FPC 3.2 '
      + 'writes by default anyway, so the build does not change much.';
    Exit;
  end;
  if (dcrNoExternalDbgInfo in req) and co.UseExternalDbgSyms then
  begin
    Result := 'the debugger of this IDE (' + m.DebuggerClass.Caption + ') cannot '
      + 'read external debug symbol files, but this project writes them. '
      + 'project_options with "action": "set" and "options": '
      + '{"external_debug_info": false} turns that off; then start again.';
    Exit;
  end;
  if (dcrExternalDbgInfoOnly in req) and not co.UseExternalDbgSyms then
  begin
    Result := 'the debugger of this IDE (' + m.DebuggerClass.Caption + ') reads '
      + 'only external debug symbol files, and this project does not write them. '
      + 'project_options with "action": "set" and "options": '
      + '{"external_debug_info": true} turns that on; then start again.';
    Exit;
  end;
end;

function DebugOutputLogName: string;
begin
  {The IDE remembers the path of its debugger protocol in its own
    configuration; The standard value there is called the same.}
  Result := IncludeTrailingPathDelimiter(GetPrimaryConfigPath)
    + 'debugoutputlineinfo.log';
end;

function DbgOutputTail(aMaxLines, aMaxChars: Integer;
  out aPath, aNote: string): TStrings;
var
  f: TFileStream;
  size, take: QWord;
  buf: string;
  n, i, got: Integer;
  lines, src: TStringList;

  function Finish: TStrings;
  begin
    Result := lines;
    lines := nil;          {Now belongs to the caller}
  end;

begin
  Result := nil;
  lines := nil;
  src := nil;
  f := nil;
  aNote := '';
  if aMaxLines < 1 then aMaxLines := 200;
  if aMaxLines > 5000 then aMaxLines := 5000;
  if aMaxChars < 500 then aMaxChars := 500;
  aPath := DebugOutputLogName;
  try
    if not FileExists(aPath) then
    begin
      aNote := 'there is no debugger log yet at ' + aPath + ': the IDE starts '
        + 'writing one only with a debug session';
      Exit;
    end;
    {No lock checks before: the file is read with fmShareDenyNone, and
    If the IDE holds them exclusively, the exception below says.}
    f := TFileStream.Create(aPath, fmOpenRead or fmShareDenyNone);
    size := f.Size;
    if size = 0 then
    begin
      aNote := 'the log file is empty';
      Exit;
    end;
    take := size;
    if take > QWord(aMaxChars) then take := QWord(aMaxChars);
    if take > 200000 then take := 200000;
    if size > take then f.Seek(Int64(size - take), soFromBeginning);
    SetLength(buf, Int64(take));
    got := f.Read(PChar(buf)^, Int64(take));
    if got = 0 then
    begin
      aNote := 'nothing could be read from the log';
      Exit;
    end;
    SetLength(buf, got);
    src := TStringList.Create;
    lines := TStringList.Create;
    src.Text := buf;
    n := src.Count;
    if n > aMaxLines then n := aMaxLines;
    for i := 0 to n - 1 do
      lines.Add(src[src.Count - n + i]);
    if size > take then
      aNote := 'this is the tail: the log holds more above';
    Result := Finish;
  except
    on E: Exception do
    begin
      aNote := 'the log could not be read: ' + E.Message;
      Result := nil;
    end;
  end;
  f.Free;
  src.Free;
  if Result = nil then lines.Free;
end;

function DbgRemoveBreakpoint(const aFile: string; aLine: Integer;
  out aErr: string): Boolean;
var
  m: TBaseDebugManager;
  b: TIDEBreakPoint;
begin
  Result := False;
  aErr := '';
  m := DbgMgr;
  if (m = nil) or m.Destroying then
  begin
    aErr := 'this IDE carries no debugger manager (or it is shutting down)';
    Exit;
  end;
  b := FindBp(m, aFile, aLine);
  if b = nil then
  begin
    aErr := 'no breakpoint at ' + aFile + ':' + IntToStr(aLine)
      + ' - debug_breakpoint with action=list shows what stands where';
    Exit;
  end;
  {Destroying is the way the IDE itself goes: a TIDEBreakPoint calls at
    Doom NotifyRemove on (Comment on NotifyRemove in)
    ide/packages/idedebugger/debugger.pp: "called by breakpoint when destructed").}
  try
    b.Free;
    Result := True;
  except
    on E: Exception do
      aErr := 'the debugger refused to remove the breakpoint: ' + E.Message;
  end;
end;

function DbgSetBreakpointFlag(const aFile: string; aLine: Integer;
  const aFlag, aValue: string; out aErr: string): Boolean;
var
  b: TIDEBreakPoint;
  onoff: Boolean;
begin
  Result := False;
  aErr := '';
  if (DbgMgr = nil) or DbgMgr.Destroying then
  begin
    aErr := 'this IDE carries no debugger manager (or it is shutting down)';
    Exit;
  end;
  b := FindBp(DbgMgr, aFile, aLine);
  if b = nil then
  begin
    aErr := 'no breakpoint at ' + aFile + ':' + IntToStr(aLine);
    Exit;
  end;
  try
    if aFlag = 'enabled' then
    begin
      onoff := (aValue = 'true') or (aValue = '1') or (aValue = 'yes');
      b.Enabled := onoff;
      Result := True;
      Exit;
    end;
    if aFlag = 'condition' then
    begin
      b.Expression := aValue;
      Result := True;
      Exit;
    end;
  except
    on E: Exception do
    begin
      aErr := 'the debugger refused to change the breakpoint: ' + E.Message;
      Exit;
    end;
  end;
  aErr := 'unknown flag "' + aFlag + '" - use enabled or condition';
end;

{------------------------- new debugger interface -------------------------
   All of this talks to the manager the IDE is wearing, and not to one
   your own debugger: an agent should see exactly what the person in the debugger
   The window of the IDE looks.}

function PauseNeeded(m: TBaseDebugManager; const what: string): string;
begin
  Result := 'the program does not stand still, so ' + what + ' cannot be read '
    + '(state: ' + StateName(m.State) + '). Set a breakpoint with '
    + 'debug_breakpoint (action=set), start with debug_run, and ask again when '
    + 'debugger_state says paused.';
end;

{The arguments of a frame, as the IDE received them with the stack.
  The path is the same as debugger frames.}
procedure FrameArguments(aOut: TJSONArray; aThread, aFrame: Integer);
var
  m: TBaseDebugManager;
  lst: TCallStackList;
  st: TCallStackBase;
  e: TCallStackEntry;
  k, i, j: Integer;
  o: TJSONObject;
begin
  m := DbgMgr;
  if (m = nil) or (m.CallStack = nil) or (m.CallStack.CallStackList = nil) then Exit;
  lst := m.CallStack.CallStackList;
  for k := 0 to lst.Count - 1 do
  begin
    st := lst.Entries[k];
    if st = nil then Continue;
    if (aThread >= 0) and (st.ThreadId <> aThread) then Continue;
    for i := 0 to st.Count - 1 do
    begin
      e := st.Entries[i];
      if (e = nil) or (e.Index <> aFrame) then Continue;
      for j := 0 to e.ArgumentCount - 1 do
      begin
        o := TJSONObject.Create;
        o.Add('name', e.ArgumentNames[j]);
        o.Add('value', e.ArgumentValues[j]);
        o.Add('kind', 'argument of the frame');
        aOut.Add(o);
      end;
      Exit;
    end;
  end;
end;

function WatchKindName(aKind: TWatchResultDataKind): string;
begin
  case aKind of
    rdkUnknown: Result := 'unknown';
    rdkError: Result := 'error';
    rdkPrePrinted: Result := 'preprinted';
    rdkMemDump: Result := 'memdump';
    rdkString: Result := 'string';
    rdkWideString: Result := 'widestring';
    rdkChar: Result := 'char';
    rdkSignedNumVal: Result := 'signed_number';
    rdkUnsignedNumVal: Result := 'unsigned_number';
    rdkPointerVal: Result := 'pointer';
    rdkFloatVal: Result := 'float';
    rdkBool: Result := 'boolean';
    rdkEnum: Result := 'enum';
    rdkEnumVal: Result := 'enum_value';
    rdkSet: Result := 'set';
    rdkVariant: Result := 'variant';
    rdkPCharOrString: Result := 'pchar_or_string';
    rdkArray: Result := 'array';
    rdkStruct: Result := 'struct';
    rdkConvertRes: Result := 'converted';
    rdkFunction: Result := 'function';
    rdkProcedure: Result := 'procedure';
    rdkFunctionRef: Result := 'function_ref';
    rdkProcedureRef: Result := 'procedure_ref';
  else
    Result := 'unknown';
  end;
end;

function DbgLocalsArray(aThread, aFrame: Integer; out aErr: string): TJSONArray;
var
  m: TBaseDebugManager;
  ll: TLocalsList;
  ent: TDbgEntityValuesList;
  lv: TLocalsValue;
  rd: TWatchResultData;
  o: TJSONObject;
  i: Integer;
begin
  Result := TJSONArray.Create;
  aErr := '';
  m := DbgMgr;
  if m = nil then
  begin
    aErr := 'this IDE carries no debugger manager, so nothing can be read';
    Exit;
  end;
  if m.State <> dsPause then
  begin
    aErr := PauseNeeded(m, 'local values');
    Exit;
  end;
  {The list the IDE has in mind is the one it fills when it stops -
    The resting list next to it often remains empty.}
  if m.Locals.CurrentLocalsList <> nil then
    ll := TLocalsList(m.Locals.CurrentLocalsList)
  else
    ll := TLocalsList(m.Locals.LocalsList);
  if ll = nil then
  begin
    aErr := 'the IDE has no place for local values right now';
    Exit;
  end;
  if (aThread < 0) or (aFrame < 0) then
  begin
    if ll.Count > 0 then
    begin
      ent := ll.EntriesByIdx[0];
      if ent <> nil then
      begin
        aThread := ent.ThreadId;
        aFrame := ent.StackFrame;
      end;
    end;
  end;
  if not ll.HasEntry[aThread, aFrame] then
  begin
    {The debugger only issues local names if someone wants them – the
      IDE gets them through their own observation windows. Whatever it is:
      the arguments of the frame that the IDE notices with the stack.}
    FrameArguments(Result, aThread, aFrame);
    o := TJSONObject.Create;
    o.Add('thread_id', aThread);
    o.Add('stack_frame', aFrame);
    if Result.Count = 0 then
      o.Add('note', 'this frame carries no values of its own. The debugger hands '
        + 'out local names only to the IDE''s own watch windows, so name what you '
        + 'want and ask debugger_evaluate for it - it answers with type and value.')
    else
      o.Add('note', 'these are the arguments the frame arrived with; the local '
        + 'names a function declares are only handed out to the IDE''s own watch '
        + 'windows, so name them and ask debugger_evaluate');
    Result.Add(o);
    Exit;
  end;
  ent := ll.Entries[aThread, aFrame];
  if ent = nil then
  begin
    aErr := 'no value list for thread ' + IntToStr(aThread) + ' frame '
      + IntToStr(aFrame);
    Exit;
  end;
  for i := 0 to ent.Count - 1 do
  begin
    if not (ent.Entries[i] is TLocalsValue) then Continue;
    lv := TLocalsValue(ent.Entries[i]);
    o := TJSONObject.Create;
    o.Add('name', lv.Name);
    rd := lv.ResultData;
    if rd <> nil then
    begin
      if rd.TypeName <> '' then
        o.Add('type', rd.TypeName);
      o.Add('value_kind', WatchKindName(rd.ValueKind));
      if rd is TWatchResultDataError then
        o.Add('reported_by_debugger', 'error')
      else if rd.ValueKind = rdkUnknown then
        o.Add('reported_by_debugger', 'no value yet');
    end;
    o.Add('value', lv.Value);
    Result.Add(o);
  end;
  {A framework without its own values usually means: the IDE created it, but
      nothing asked. What remains are the arguments with which the framework
      called - the stack always has.}
  if Result.Count = 0 then
    FrameArguments(Result, aThread, aFrame);
  o := TJSONObject.Create;
  o.Add('thread_id', aThread);
  o.Add('stack_frame', aFrame);
  if Result.Count = 0 then
    o.Add('note', 'this frame shows no values of its own. The debugger names '
      + 'local variables only to the IDE''s own watch windows, so name what you '
      + 'want and ask debugger_evaluate - it answers with type and value.')
  else if Pos('argument of the frame', Result.FormatJSON) > 0 then
    o.Add('note', 'these are the arguments the frame arrived with; the local '
      + 'names a function declares are only handed to the IDE''s own watch '
      + 'windows, so name them and ask debugger_evaluate')
  else
    o.Add('note', 'these are the values the IDE itself shows for this frame. A '
      + 'variable the program has not written yet shows whatever memory holds - '
      + 'the line of the frame says whether the assignment ran. `type` is the '
      + 'type the debugger knows, `reported_by_debugger: error` marks a row the '
      + 'debugger itself refuses, and a blank value means the debugger sent no '
      + 'text for that name.');
  Result.Add(o);
end;

function DbgRegistersArray(aThreadId, aFrame: Integer;
  const aFormat: string; out aErr: string): TJSONArray;

  {The display format that the caller wants; Unknown names are a rejection.}
  function WantFormat(const aName: string; out aFmt: TRegisterDisplayFormat): Boolean;
  begin
    case LowerCase(aName) of
      '', 'default', 'text': aFmt := rdDefault;
      'hex', 'hexadecimal': aFmt := rdHex;
      'binary': aFmt := rdBinary;
      'octal': aFmt := rdOctal;
      'decimal': aFmt := rdDecimal;
      'raw': aFmt := rdRaw;
    else
      Exit(False);
    end;
    Result := True;
  end;

var
  m: TBaseDebugManager;
  wantfmt: TRegisterDisplayFormat;
  fs, rawForms: string;
  rl: TRegistersList;
  regs: TRegisters;
  ent: TDbgEntityValuesList;
  rv: TRegisterValue;
  o: TJSONObject;
  tids: array of Integer;
  i, j, n, tid, frm, asked: Integer;
  te: TThreadEntry;
  how: string;
begin
  Result := TJSONArray.Create;
  aErr := '';
  if not WantFormat(aFormat, wantfmt) then
  begin
    aErr := 'unknown register format "' + aFormat + '" - the debugger offers '
      + 'default, hex, binary, octal, decimal and raw';
    Exit;
  end;
  m := DbgMgr;
  if m = nil then
  begin
    aErr := 'this IDE carries no debugger manager, so nothing can be read';
    Exit;
  end;
  if m.Registers = nil then
  begin
    aErr := 'this debugger does not hand out registers';
    Exit;
  end;
  if m.Registers.CurrentRegistersList <> nil then
    rl := TRegistersList(m.Registers.CurrentRegistersList)
  else
    rl := m.Registers.RegistersList;
  if rl = nil then
  begin
    aErr := 'the IDE has no register list yet - it fills one when a program stands still';
    Exit;
  end;
  {Anyone who calls a frame expressively gets it: the list of IDE
    only if no frame is selected, otherwise there were the values
    of the outermost frame and the asked frame waet remained unaffected.}
  if aFrame < 0 then
    for i := 0 to rl.Count - 1 do
    begin
      ent := rl.EntriesByIdx[i];
      if ent = nil then Continue;
      for j := 0 to ent.Count - 1 do
      begin
        if not (ent.Entries[j] is TRegisterValue) then Continue;
      rv := TRegisterValue(ent.Entries[j]);
      if not rv.HasValue then Continue;
      o := TJSONObject.Create;
      o.Add('name', rv.Name);
      if wantfmt <> rdDefault then
      begin
        if rv.HasValueFormat[wantfmt] then rv.DisplayFormat := wantfmt;
        fs := DbgSupportedFormats(rv);
        if fs <> '' then o.Add('formats', fs);
        rawForms := DbgDerivedForms(rv);
        if rawForms <> '' then o.Add('other_forms', rawForms);
      end;
      AddRegisterRawInfo(o, rv);
      o.Add('value', rv.Value);
      o.Add('thread_id', ent.ThreadId);
      o.Add('stack_frame', ent.StackFrame);
      Result.Add(o);
    end;
  end;
  if Result.Count > 0 then Exit;

  {The IDE fills its register list only for its own CPU window. The
    Supplier of the running debugger can set the values but itself: a question
    by thread and frame, then they are in the same list.}
  asked := 0;
  if m.Registers.Supplier <> nil then
  begin
    SetLength(tids, 0);
    if aThreadId >= 0 then
    begin
      SetLength(tids, 1);
      tids[0] := aThreadId;
    end
    else if (m.Threads <> nil) and (m.Threads.Threads <> nil) then
      for i := 0 to m.Threads.Threads.Count - 1 do
      begin
        if Length(tids) >= 4 then Break;
        te := m.Threads.Threads.Entries[i];
        if te = nil then Continue;
        SetLength(tids, Length(tids) + 1);
        tids[High(tids)] := te.ThreadId;
      end;
    if Length(tids) = 0 then
    begin
      SetLength(tids, 1);
      tids[0] := 0;
    end;
    for n := 0 to High(tids) do
    begin
      tid := tids[n];
      if aFrame < 0 then
        frm := 0
      else
        frm := aFrame;
      regs := rl[tid, frm];
      if regs = nil then Continue;
      m.Registers.Supplier.RequestData(regs);
      Inc(asked);
      if regs.DataValidity <> ddsValid then Continue;
      for i := 0 to regs.Count - 1 do
      begin
        rv := regs.Entries[i];
        if (rv = nil) or not rv.HasValue then Continue;
        o := TJSONObject.Create;
        o.Add('name', rv.Name);
        if wantfmt <> rdDefault then
        begin
          if rv.HasValueFormat[wantfmt] then rv.DisplayFormat := wantfmt;
          fs := DbgSupportedFormats(rv);
          if fs <> '' then o.Add('formats', fs);
          rawForms := DbgDerivedForms(rv);
          if rawForms <> '' then o.Add('other_forms', rawForms);
        end;
        AddRegisterRawInfo(o, rv);
        o.Add('value', rv.Value);
        o.Add('thread_id', tid);
        o.Add('stack_frame', frm);
        Result.Add(o);
      end;
    end;
  end;
  if Result.Count = 0 then
  begin
    if m.Registers.Supplier <> nil then
      how := 'its supplier is reachable'
    else
      how := 'its supplier is missing';
    aErr := 'no register values to show - they exist while the program stands '
      + 'still (state: ' + StateName(m.State) + ', the debugger was asked '
      + IntToStr(asked) + ' time(s) and answered without values; ' + how + ')';
  end;
end;

function DbgThreadsArray(out aErr: string): TJSONArray;
var
  m: TBaseDebugManager;
  th: TThreads;
  te: TThreadEntry;
  o: TJSONObject;
  i: Integer;
begin
  Result := TJSONArray.Create;
  aErr := '';
  m := DbgMgr;
  if m = nil then
  begin
    aErr := 'this IDE carries no debugger manager, so nothing can be read';
    Exit;
  end;
  if m.Threads = nil then
  begin
    aErr := 'this debugger does not report threads';
    Exit;
  end;
  th := m.Threads.Threads;
  if th = nil then
  begin
    aErr := 'no thread list yet - it comes with a running or stopped program';
    Exit;
  end;
  for i := 0 to th.Count - 1 do
  begin
    te := th.Entries[i];
    if te = nil then Continue;
    o := TJSONObject.Create;
    o.Add('thread_id', te.ThreadId);
    o.Add('os_thread_id', IntToStr(te.ThreadTargetId));
    o.Add('number', te.ThreadNum);
    if te.ThreadName <> '' then o.Add('name', te.ThreadName);
    case te.ThreadState of
      dtsRunning: o.Add('state', 'running');
      dtsPaused: o.Add('state', 'paused');
      dtsSuspended: o.Add('state', 'suspended');
    else
      o.Add('state', 'unknown');
    end;
    if te.TopFrame <> nil then
    begin
      o.Add('top_function', te.TopFrame.FunctionName);
      if te.TopFrame.Source <> '' then o.Add('top_file', te.TopFrame.Source);
      o.Add('top_line', te.TopFrame.Line);
    end;
    o.Add('current', te.ThreadId = th.CurrentThreadId);
    Result.Add(o);
  end;
  if Result.Count = 0 then
    aErr := 'the debugger reports no threads right now (state: '
      + StateName(m.State) + ')';
end;

type
  {The answer to an evaluation comes later: the debugger pushes it,
    when his own work is done. Therefore, this object holds the
    Reply firmly until the agent picks them up.}
  TEvalSink = class
  public
    FExpr: string;
    FAnswered: Boolean;
    constructor Create(const aExpr: string);
    procedure Res(Sender: TObject; ASuccess: Boolean; ResultText: String;
      ResultDBGType: TDBGType);
  end;

var
  FEvalSink: TEvalSink = nil;
  FEvalSinks: TList = nil;
  FEvalAnswers: TStrings = nil;
  {What was asked, in order of questions: the debugger sends his
    Answer without the question, so it is added here.}
  FEvalAsked: TStrings = nil;
  {Counts the empty failure messages that the debugger has about every question
    Send them along: they are passed over and mentioned in the answer.}
  FGhostAnswers: Integer = 0;
  {Counts the beginnings of new programs: the answers in the ring belong otherwise
    different meetings and are no longer attributable.}
  FRunTag: Integer = 0;

function EvalAsked: TStrings;
begin
  if FEvalAsked = nil then FEvalAsked := TStringList.Create;
  Result := FEvalAsked;
end;

constructor TEvalSink.Create(const aExpr: string);
begin
  inherited Create;
  FExpr := aExpr;
  FAnswered := False;
end;

function AddEvalSink(const aExpr: string): TEvalSink;
var
  i: Integer;
begin
  if FEvalSinks = nil then FEvalSinks := TList.Create;
  Result := TEvalSink.Create(aExpr);
  {Old answered questions do not hold unlimited; The answer is longest
    in EvalAnswers and the object no one needs anymore.}
  if FEvalSinks.Count >= 40 then
    for i := 0 to FEvalSinks.Count - 1 do
      if TEvalSink(FEvalSinks[i]).FAnswered then
      begin
        TEvalSink(FEvalSinks[i]).Free;
        FEvalSinks.Delete(i);
        Break;
      end;
  FEvalSinks.Add(Result);
  if FEvalSink = nil then FEvalSink := Result;
end;

procedure DropEvalSink(aSink: TEvalSink);
var
  i: Integer;
begin
  if (FEvalSinks <> nil) and (aSink <> nil) then
    for i := 0 to FEvalSinks.Count - 1 do
      if TEvalSink(FEvalSinks[i]) = aSink then
      begin
        FEvalSinks.Delete(i);
        Break;
      end;
  if FEvalSink = aSink then FEvalSink := nil;
  aSink.Free;
end;

function PendingEvalNames: string;
var
  i, n: Integer;
begin
  Result := '';
  if FEvalSinks = nil then Exit;
  n := 0;
  for i := 0 to FEvalSinks.Count - 1 do
    if not TEvalSink(FEvalSinks[i]).FAnswered then
    begin
      if Result <> '' then Result := Result + ', ';
      Result := Result + TEvalSink(FEvalSinks[i]).FExpr;
      Inc(n);
      if n >= 5 then Break;
    end;
end;

function EvalAnswers: TStrings;
begin
  if FEvalAnswers = nil then FEvalAnswers := TStringList.Create;
  Result := FEvalAnswers;
end;

procedure TEvalSink.Res(Sender: TObject; ASuccess: Boolean; ResultText: String;
  ResultDBGType: TDBGType);
var
  s, asked: string;
begin
  {The answer comes without the question: the oldest open question is the assignment,
    The evaluations of the IDE run in sequence.}
  s := FormatDateTime('hh:nn:ss', Now) + '|';
  if ASuccess then s += 'yes' else s += 'no';
  if (not ASuccess) and (ResultText = '') then
  begin
    {The built-in debugger first reports an empty
      Failure to report and then the real answer: measured on 2026-11-16
      18:41 brought each of the five questions such an empty line and their answer.
      A blank line is not a clue, so it stays away - the open question
      It is otherwise a rejection that the debugger never gave.}
    Inc(FGhostAnswers);
    LogLn(llInfo, 'lm.dbg: the debugger sent an answer with no text and no '
      + 'success - it is left out of the answers');
    Exit;
  end;
  asked := FExpr;
  s += '|' + asked;
  s += '|' + IntToStr(FRunTag);
  s += '|';
  if ResultDBGType <> nil then s += ResultDBGType.TypeName;
  s += '|';
  s += ResultText;
  EvalAnswers.Add(s);
  FAnswered := True;
  while EvalAnswers.Count > 40 do
    EvalAnswers.Delete(0);
end;

function DbgEvaluateStart(const aExpr: string; out aErr: string): string;
var
  m: TBaseDebugManager;
  ok: Boolean;
  sink: TEvalSink;
begin
  Result := '';
  aErr := '';
  m := DbgMgr;
  if m = nil then
  begin
    LogLn(llWarn, 'lm.dbg: no debugger manager, the question ' + aExpr +
      ' cannot be asked');
    aErr := 'this IDE carries no debugger manager';
    Exit;
  end;
  if not (dcEvaluate in m.Commands) then
  begin
    LogLn(llWarn, 'lm.dbg: the debugger in state ' + StateName(m.State) +
      ' does not allow the evaluation of ' + aExpr);
    aErr := 'this debugger cannot evaluate expressions in its current state '
      + '(state: ' + StateName(m.State) + ') - debugger_state lists what it '
      + 'does allow right now';
    Exit;
  end;
  sink := AddEvalSink(aExpr);
  ok := m.Evaluate(aExpr, @sink.Res);
  if not ok then
  begin
    LogLn(llWarn, 'lm.dbg: the debugger said no to ' + aExpr + ' in state ' +
      StateName(m.State));
    DropEvalSink(sink);
    aErr := 'the debugger refused "' + aExpr + '": it is not a name it knows in '
      + 'the frame where the program stands, or the debugger does not answer '
      + 'this kind of question';
    Exit;
  end;
  Result := 'asked; the debugger answers in its own time, so the value is not '
    + 'here yet - debugger_values shows it a moment later';
end;

function DbgEvalValuesArray(out aNote: string; out aRun: Integer;
  out aSkipped: Integer): TJSONArray;
var
  i: Integer;
  o: TJSONObject;
  parts: TStringList;
  src, note: string;
  p, f, upto: Integer;
begin
  aNote := '';
  aRun := FRunTag;
  aSkipped := FGhostAnswers;
  Result := TJSONArray.Create;
  for i := 0 to EvalAnswers.Count - 1 do
  begin
    parts := TStringList.Create;
    try
      {Six fields, the text last: a text with '|' must not be hacked
        They are, therefore, divided by hand.}
      src := EvalAnswers[i];
      for f := 1 to 5 do
      begin
        p := Pos('|', src);
        if p = 0 then
        begin
          parts.Add(src);
          src := '';
          for upto := f to 5 do
            parts.Add('');
          Break;
        end;
        parts.Add(Copy(src, 1, p - 1));
        Delete(src, 1, p);
      end;
      if parts.Count = 5 then
        parts.Add(src);
      o := TJSONObject.Create;
      if parts.Count > 0 then o.Add('at', parts[0]);
      if parts.Count > 1 then o.Add('ok', parts[1]);
      if parts.Count > 2 then o.Add('asked', parts[2]);
      if parts.Count > 3 then o.Add('run', StrToIntDef(parts[3], 0));
      if parts.Count > 4 then o.Add('type', parts[4]);
      if parts.Count > 5 then o.Add('text', parts[5]);
      Result.Add(o);
    finally
      parts.Free;
    end;
  end;
  {The leaflet does not belong between the answers: it is at the top of the
    Answer itself, so that `values[]' contains only answers.}
  note := '';
  if FGhostAnswers > 0 then
    note := ' ' + IntToStr(FGhostAnswers) + ' empty answer(s) the debugger '
      + 'sent were left out: they carry no information and are not a refusal.';
  if PendingEvalNames <> '' then
    note := note + ' asked but never answered: ' + PendingEvalNames + '.';
  aNote := 'the rows of one run belong to one program start: ' +
    IntToStr(FRunTag) + ' is the current one, a smaller number came from an '
    + 'earlier program. `asked` names the expression the debugger answered; '
    + 'every question owns its own sink, so an answer keeps its expression '
    + 'even when the debugger answers out of order.' + note +
    ' An expression that is asked but never appears here is still waiting.';
end;

function DbgModifyValue(const aExpr, aValue: string; out aErr: string): string;
var
  m: TBaseDebugManager;
begin
  aErr := '';
  m := DbgMgr;
  if m = nil then
  begin
    aErr := 'this IDE carries no debugger manager';
    Exit;
  end;
  if m.State <> dsPause then
  begin
    aErr := PauseNeeded(m, 'a variable');
    Exit;
  end;
  if not m.Modify(aExpr, aValue) then
  begin
    aErr := 'the debugger would not set "' + aExpr + '" to "' + aValue + '" - '
      + 'the name is unknown here or the debugger cannot write it';
    Exit;
  end;
  Result := 'the debugger was told to set ' + aExpr + ' := ' + aValue
    + '; debugger_values or debugger_locals shows what stands there now';
end;

{What the debugger reported: the IDE says when its state changes.
  An agent sees why a session ended (program to end, error,
  Canceled off) instead of just that nothing is running anymore.}

{Prepare the Staemme when stopping on the main thread. The state callback
  runs in the debugger thread; To call PrepareRange there would be the debugger
  stop, while he himself should provide the answer. TThread.Queue
  work in the main thread queue without waiting.}
procedure PrepareFramesNow;
var
  m: TBaseDebugManager;
  lst: TCallStackList;
  k: Integer;
begin
  m := DbgMgr;
  if (m = nil) or (m.CallStack = nil) or (m.CallStack.CallStackList = nil) then
    Exit;
  lst := m.CallStack.CallStackList;
  if m.Destroying then Exit;
  for k := 0 to lst.Count - 1 do
  begin
    if lst.Entries[k] = nil then Continue;
    try
      lst.Entries[k].PrepareRange(0, 24);
    except
    end;
  end;
end;

type
  TFramesPreloader = class
  public
    procedure PrepareInMain;
  end;
  TDbgWatcher = class
  public
    procedure StateChanged(ADebugger: TDebuggerIntf; AnOldState: TDBGState);
  end;

var
  FFramesPreloader: TFramesPreloader = nil;

procedure TFramesPreloader.PrepareInMain;
begin
  PrepareFramesNow;
end;

var
  FWatcher: TDbgWatcher = nil;
  FWatcherOn: Boolean = False;
  FEvents: TStrings = nil;

function Watcher: TDbgWatcher;
begin
  if FWatcher = nil then FWatcher := TDbgWatcher.Create;
  Result := FWatcher;
end;

function EventLines: TStrings;
begin
  if FEvents = nil then FEvents := TStringList.Create;
  Result := FEvents;
end;

type
  TBreakpointLogSink = class(TInterfacedObject, TDebuggerEventLogInterface)
  private
    FForward: TDebuggerEventLogInterface;
  public
    property Forward: TDebuggerEventLogInterface read FForward write FForward;
    procedure LogCustomEvent(const ACategory: TDBGEventCategory;
      const AEventType: TDBGEventType; const AText: String);
    procedure LogEventBreakPointHit(const ABreakpoint: TDBGBreakPoint;
      const ALocation: TDBGLocationRec);
    procedure LogEventWatchPointTriggered(const ABreakpoint: TDBGBreakPoint;
      const ALocation: TDBGLocationRec; const AOldWatchedVal, ANewWatchedVal: String);
    procedure LogEventWatchPointScope(const ABreakpoint: TDBGBreakPoint;
      const ALocation: TDBGLocationRec);
  end;

var
  FDbgIntf: TDebuggerIntf = nil;
  FBreakpointLogSink: TBreakpointLogSink = nil;
  FInstalledSink: TDebuggerEventLogInterface = nil;

procedure AddBreakpointLogLine(const aText: string);
var
  l: TStringList;
begin
  if FBreakpointLogLines = nil then FBreakpointLogLines := TStringList.Create;
  l := FBreakpointLogLines;
  while l.Count >= 200 do l.Delete(0);
  l.Add(FormatDateTime('hh:nn:ss', Now) + ' ' + aText);
end;

function IdeBreakpointForHit(const aBp: TDBGBreakPoint): TIDEBreakPoint;
var
  m: TBaseDebugManager;
  b: TIDEBreakPoint;
  i, l: Integer;
begin
  Result := nil;
  m := DbgMgr;
  if (m = nil) or m.Destroying or (m.BreakPoints = nil) or (aBp = nil) then
    Exit;
  l := aBp.Line;
  if aBp.Slave <> nil then l := aBp.Slave.Line;
  for i := 0 to m.BreakPoints.Count - 1 do
  begin
    b := m.BreakPoints.Items[i];
    if b = nil then Continue;
    if CompareText(b.Source, aBp.Source) <> 0 then Continue;
    if (IntToStr(b.Line) = IntToStr(aBp.Line)) or
       (IntToStr(b.Line) = IntToStr(l)) then
    begin
      if Result = nil then Result := b;
      if bpaLogMessage in b.Actions then Exit(b);
    end;
  end;
end;

procedure TBreakpointLogSink.LogCustomEvent(const ACategory: TDBGEventCategory;
  const AEventType: TDBGEventType; const AText: String);
begin
  if ACategory = ecBreakpoint then AddBreakpointLogLine(AText);
  if FForward <> nil then FForward.LogCustomEvent(ACategory, AEventType, AText);
end;

procedure TBreakpointLogSink.LogEventBreakPointHit(const ABreakpoint: TDBGBreakPoint;
  const ALocation: TDBGLocationRec);
var
  ideBp: TIDEBreakPoint;
  text: string;
begin
  text := 'breakpoint hit';
  {The IDE keeps the configured actions on the IDE-side breakpoint, while the
    low-level breakpoint that the debugger hits can be a linked copy whose
    action fields are empty. Read the message from the IDE-side list so the
    log reports what the agent configured.}
  ideBp := IdeBreakpointForHit(ABreakpoint);
  if (ideBp <> nil) and (bpaLogMessage in ideBp.Actions) then
    text := text + ': ' + ideBp.LogMessage;
  AddBreakpointLogLine(text);
  if FForward <> nil then FForward.LogEventBreakPointHit(ABreakpoint, ALocation);
end;

procedure TBreakpointLogSink.LogEventWatchPointTriggered(const ABreakpoint: TDBGBreakPoint;
  const ALocation: TDBGLocationRec; const AOldWatchedVal, ANewWatchedVal: String);
begin
  AddBreakpointLogLine('watchpoint triggered');
  if FForward <> nil then
    FForward.LogEventWatchPointTriggered(ABreakpoint, ALocation, AOldWatchedVal, ANewWatchedVal);
end;

procedure TBreakpointLogSink.LogEventWatchPointScope(const ABreakpoint: TDBGBreakPoint;
  const ALocation: TDBGLocationRec);
begin
  AddBreakpointLogLine('watchpoint scope');
  if FForward <> nil then FForward.LogEventWatchPointScope(ABreakpoint, ALocation);
end;

procedure InstallBreakpointLogSink(aDbg: TDebuggerIntf);
var
  old: TDebuggerEventLogInterface;
begin
  if aDbg = nil then Exit;
  if FBreakpointLogSink = nil then FBreakpointLogSink := TBreakpointLogSink.Create;
  old := nil;
  try
    old := aDbg.EventLogHandler;
  except
    old := nil;
  end;
  {The IDE resets its own EventLogManager for each InitDebugger.
    The same debugger instance can also start again after a stop and
    has then again the IDE handler; Therefore, at each change of state
    Compare and have your own sink again.}
  {If the sink is already the trader, do not hang in again: otherwise
    He would pass himself on as a forward and run recursively.}
  if (old <> nil) and (old = FInstalledSink) then
  begin
    FDbgIntf := aDbg;
    Exit;
  end;
  FBreakpointLogSink.Forward := old;
  try
    aDbg.EventLogHandler := FBreakpointLogSink;
    FInstalledSink := aDbg.EventLogHandler;
  except
    FInstalledSink := nil;
  end;
  FDbgIntf := aDbg;
end;

procedure TDbgWatcher.StateChanged(ADebugger: TDebuggerIntf;
  AnOldState: TDBGState);
var
  s: string;
begin
  if ADebugger <> nil then InstallBreakpointLogSink(ADebugger);
  if (ADebugger <> nil) and (ADebugger.State = dsRun) and
     (AnOldState in [dsNone, dsIdle, dsStop, dsError]) then
    Inc(FRunTag);
  if (FAttachStatus = asPending) and (ADebugger <> nil) then
  begin
    if ADebugger.State in [dsPause, dsInternalPause] then
      FAttachStatus := asAccepted
    else if ADebugger.State in [dsError, dsStop, dsNone] then
      FAttachStatus := asFailed;
  end;
  {The stack is prepared at the stop, not only at the first tool call.
    This is a classification, not a wait: the debugger thread remains free.}
  if (ADebugger <> nil) and (ADebugger.State in [dsPause, dsInternalPause])
    and not (AnOldState in [dsPause, dsInternalPause]) then
  begin
    if FFramesPreloader = nil then FFramesPreloader := TFramesPreloader.Create;
    TThread.Queue(nil, @FFramesPreloader.PrepareInMain);
  end;
  s := FormatDateTime('hh:nn:ss', Now) + ' ' + StateName(AnOldState);
  if ADebugger <> nil then s += ' -> ' + StateName(ADebugger.State)
  else s += ' -> (no debugger anymore)';
  EventLines.Add(s);
  while EventLines.Count > 60 do
    EventLines.Delete(0);
end;

function DbgWatchStart: string;
var
  m: TBaseDebugManager;
begin
  Result := '';
  if FWatcherOn then Exit;
  m := DbgMgr;
  if m = nil then Exit;
  m.RegisterStateChangeHandler(@Watcher.StateChanged);
  FWatcherOn := True;
end;

procedure DbgWatchNow;
begin
  DbgWatchStart;
end;

function DbgEventArray: TJSONArray;
var
  i: Integer;
  o: TJSONObject;
begin
  DbgWatchStart;
  Result := TJSONArray.Create;
  for i := 0 to EventLines.Count - 1 do
  begin
    o := TJSONObject.Create;
    o.Add('line', EventLines[i]);
    Result.Add(o);
  end;
end;

type
  TExcPropHelper = class(TCommonDebuggerProperties)
  public
    procedure SetBreaks(aSet: TInternalExceptionBreakPoints);
    function GetBreaks: TInternalExceptionBreakPoints;
  end;

procedure TExcPropHelper.SetBreaks(aSet: TInternalExceptionBreakPoints);
begin
  Self.InternalExceptionBreakPoints := aSet;
end;

function TExcPropHelper.GetBreaks: TInternalExceptionBreakPoints;
begin
  Result := Self.InternalExceptionBreakPoints;
end;

function ExcBreakName(aKind: TInternalExceptionBreakPoint): string;
begin
  case aKind of
    ieRaiseBreakPoint: Result := 'raise';
    ieRunErrorBreakPoint: Result := 'run_error';
    ieBreakErrorBreakPoint: Result := 'break_error';
  else Result := 'unknown';
  end;
end;

function ExcBreakSetFromNames(const aNames: string;
  out aSet: TInternalExceptionBreakPoints; out aUnknown: string): Boolean;
var
  p, i: Integer;
  tok: string;
begin
  Result := False;
  aSet := [];
  aUnknown := '';
  p := 1;
  while p <= Length(aNames) do
  begin
    while (p <= Length(aNames)) and (aNames[p] in [' ', ',', ';']) do Inc(p);
    if p > Length(aNames) then Break;
    i := p;
    while (i <= Length(aNames)) and not (aNames[i] in [' ', ',', ';']) do Inc(i);
    tok := LowerCase(Copy(aNames, p, i - p));
    if tok = 'raise' then aSet := aSet + [ieRaiseBreakPoint]
    else if (tok = 'run_error') or (tok = 'runerror') then
      aSet := aSet + [ieRunErrorBreakPoint]
    else if (tok = 'break_error') or (tok = 'breakerror') then
      aSet := aSet + [ieBreakErrorBreakPoint]
    else
    begin
      if aUnknown <> '' then aUnknown := aUnknown + ', ';
      aUnknown := aUnknown + tok;
    end;
    p := i;
  end;
  if aUnknown <> '' then
  begin
    aUnknown := 'unknown exception break name(s): ' + aUnknown
      + ' (raise, run_error, break_error)';
    Exit;
  end;
  Result := True;
end;

function DbgExceptionBreakpoints(const aAction, aNames: string;
  out aErr: string): TJSONArray;
var
  m: TBaseDebugManager;
  props: TDebuggerProperties;
  helper: TExcPropHelper;
  cfg: TDebuggerPropertiesConfig;
  fset: TInternalExceptionBreakPoints;
  unk: string;
  act: string;
  e: TInternalExceptionBreakPoint;
  o: TJSONObject;
  current: TInternalExceptionBreakPoints;
begin
  Result := TJSONArray.Create;
  aErr := '';
  m := DbgMgr;
  if m = nil then
  begin
    aErr := 'this IDE carries no debugger manager';
    Exit;
  end;
  if m.DebuggerClass = nil then
  begin
    aErr := 'this IDE has no debugger class for the open project';
    Exit;
  end;
  act := LowerCase(Trim(aAction));
  if act = '' then act := 'list';
  props := m.DebuggerClass.GetProperties;
  helper := TExcPropHelper.Create;
  try
    if act = 'set' then
    begin
      if not ExcBreakSetFromNames(aNames, fset, unk) then
      begin
        aErr := unk;
        Exit;
      end;
      helper.SetBreaks(fset);
      props.Assign(helper);
    end
    else if act = 'clear' then
    begin
      helper.SetBreaks([]);
      props.Assign(helper);
    end
    else if act <> 'list' then
    begin
      aErr := 'unknown action "' + aAction + '": list, set or clear';
      Exit;
    end;
    helper.Assign(props);
    current := helper.GetBreaks;
    {The debug manager assigns the project debugger properties at the start
      about FDebugger.GetProperties; This value must also be there, otherwise
      When loading, fpdebug only reads the old project status.}
    try
      cfg := DbgProjectLink.CurrentDebuggerPropertiesConfig;
      if (cfg <> nil) and (cfg.DebuggerProperties is TCommonDebuggerProperties) then
        TExcPropHelper(cfg.DebuggerProperties).SetBreaks(current);
    except
      on E: Exception do
        aErr := 'exception-breakpoint config: ' + E.Message;
    end;
  finally
    helper.Free;
  end;
  for e := Low(TInternalExceptionBreakPoint) to High(TInternalExceptionBreakPoint) do
  begin
    o := TJSONObject.Create;
    o.Add('name', ExcBreakName(e));
    o.Add('enabled', e in current);
    Result.Add(o);
  end;
end;

var
  FConsolePT: TPseudoTerminal = nil;

{The console of the program: the IDE gives a console program
  Pseudoterminal, and the same channel can be read out here.}
function DbgConsolePrepare(out aErr: string): string;
var
  m: TBaseDebugManager;
  props: TFpDebugDebuggerProperties;
  cfg: TDebuggerPropertiesConfig;
begin
  Result := '';
  aErr := '';
  m := DbgMgr;
  if m = nil then
  begin
    aErr := 'this IDE carries no debugger manager';
    Exit;
  end;
  if (m.DebuggerClass = nil) or (m.DebuggerClass <> TFpDebugDebugger) then
  begin
    aErr := 'the debugger behind this IDE is not the fpdebug debugger, so the '
      + 'own pseudo terminal is not wired; console text still comes from the '
      + 'debugger if it offers one';
    Exit;
  end;
  if FConsolePT = nil then FConsolePT := TPseudoTerminal.Create;
  FConsolePT.Close;
  FConsolePT.Open;
  if FConsolePT.Devicename = '' then
  begin
    aErr := 'the pseudo terminal could not be opened';
    Exit;
  end;
  props := TFpDebugDebuggerProperties(m.DebuggerClass.GetProperties);
  props.ConsoleTty := FConsolePT.Devicename;
  {The debug manager assigns the project debugger properties at the start
    FDebugger.GetProperties. Their ConsoleTty must carry the same path, otherwise
    starts the program without our PT.}
  cfg := DbgProjectLink.CurrentDebuggerPropertiesConfig;
  if (cfg <> nil) and (cfg.DebuggerProperties is TFpDebugDebuggerProperties) then
    TFpDebugDebuggerProperties(cfg.DebuggerProperties).ConsoleTty :=
      FConsolePT.Devicename;
  Result := 'console attached: ' + FConsolePT.Devicename +
    ' (read with debugger_console, write with debugger_console_input)';
end;

function DbgConsoleText(aMaxChars: Integer; out aNote: string): string;
var
  m: TBaseDebugManager;
  pt: TPseudoTerminal;
  chunk: string;
begin
  Result := '';
  aNote := '';
  m := DbgMgr;
  if m = nil then
  begin
    aNote := 'this IDE carries no debugger manager';
    Exit;
  end;
  pt := FConsolePT;
  if pt = nil then pt := m.PseudoTerminal;
  if pt = nil then
  begin
    aNote := 'the debugger behind this IDE sets the program no console to read: '
      + 'the IDE offers one only for a debugger that supports it - '
      + 'ide/debugmanager.pas starts InitPseudoTerminal with "if not '
      + 'HasConsoleSupport then exit" - and the internal Dwarf debugger does '
      + 'not. The text the program writes stays in the IDE''s own debug output '
      + 'window, which the IDE keeps to itself. What works over MCP: run_program '
      + 'runs a program outside the debugger and brings its text back, and '
      + 'debugger_evaluate reads the values inside the program.';
    Exit;
  end;
  while Length(Result) < aMaxChars do
  begin
    chunk := pt.Read;
    if chunk = '' then Break;
    Result += chunk;
  end;
  if Result = '' then
    aNote := 'nothing arrived on the console since the last look';
end;

{------------------------------------------------------------------------------}

{The target point: the IDE runs to where the cursor in the source text editor
  stands. An agent does not have a cursor, so it is put down first - with the
  The same path that the editor toolbox takes.}
function PlaceCursor(const aFile: string; aLine: Integer;
  out aErr: string): Boolean;
var
  e: string;
begin
  Result := False;
  aErr := '';
  if (aFile = '') or (aLine <= 0) then
  begin
    aErr := 'this needs the file and the line to run to - the IDE runs to where '
      + 'its editor caret stands, and a tool call has no caret of its own';
    Exit;
  end;
  e := IdeApi.OpenFile(aFile, aLine);
  if e <> '' then
  begin
    aErr := 'the line cannot be shown in an editor: ' + e;
    Exit;
  end;
  {The IDE runs up to the cursor line of the editor it is currently targeting. Opening
    If the file was already open, the jump did not do anything at the opening -
    measured: the program stopped at the old cursor line, not at the wanted one.}
  e := IdeApi.EditorPlaceCaret(aFile, aLine);
  if e <> '' then
  begin
    aErr := 'the line cannot be placed in the editor: ' + e;
    Exit;
  end;
  Result := True;
end;

function DbgRunToCursor(const aFile: string; aLine: Integer;
  out aErr: string): string;
var
  m: TBaseDebugManager;
begin
  Result := '';
  aErr := '';
  m := DbgMgr;
  if m = nil then
  begin
    aErr := 'this IDE carries no debugger manager';
    Exit;
  end;
  if not (dcRunTo in m.Commands) then
  begin
    aErr := 'the debugger does not allow running to a line in its current state '
      + '(state: ' + StateName(m.State) + ') - it allows that only while the '
      + 'program stands still';
    Exit;
  end;
  if not PlaceCursor(aFile, aLine, aErr) then Exit;
  m.DoRunToCursor;
  Result := 'the program runs to ' + aFile + ':' + IntToStr(aLine)
    + '; debugger_state says the moment it stands again, and debugger_events '
    + 'carries the change';
end;

function DbgStepToCursor(const aFile: string; aLine: Integer;
  out aErr: string): string;
var
  m: TBaseDebugManager;
begin
  Result := '';
  aErr := '';
  m := DbgMgr;
  if m = nil then
  begin
    aErr := 'this IDE carries no debugger manager';
    Exit;
  end;
  if not (dcStepTo in m.Commands) then
  begin
    aErr := 'the debugger does not allow stepping to a line in its current state '
      + '(state: ' + StateName(m.State) + ')';
    Exit;
  end;
  if not PlaceCursor(aFile, aLine, aErr) then Exit;
  m.DoStepToCursor;
  Result := 'the program steps to ' + aFile + ':' + IntToStr(aLine);
end;

{A frame of the stack becomes the addressed: from showing it locals,
  Express and register the status of this framework.}
function DbgSelectFrame(aIndex: Integer; out aErr: string): string;
var
  m: TBaseDebugManager;
  lst: TCallStackList;
  st: TCallStackBase;
  e: TCallStackEntry;
  k, i: Integer;
  found: Boolean;
begin
  Result := '';
  aErr := '';
  m := DbgMgr;
  if m = nil then
  begin
    aErr := 'this IDE carries no debugger manager';
    Exit;
  end;
  if (m.CallStack = nil) or (m.CallStack.CallStackList = nil) then
  begin
    aErr := 'the IDE has no call stack for the current state';
    Exit;
  end;
  lst := m.CallStack.CallStackList;
  found := False;
  for k := 0 to lst.Count - 1 do
  begin
    st := lst.Entries[k];
    if st = nil then Continue;
    for i := 0 to st.Count - 1 do
    begin
      e := st.Entries[i];
      if (e <> nil) and (e.Index = aIndex) then
      begin
        st.CurrentIndex := aIndex;
        found := True;
        Break;
      end;
    end;
    if found then Break;
  end;
  if not found then
  begin
    aErr := 'no frame with index ' + IntToStr(aIndex) + ' in this stack - '
      + 'debugger_frames shows the indexes';
    Exit;
  end;
  Result := 'frame ' + IntToStr(aIndex) + ' is the one locals, expressions and '
    + 'registers now speak about';
end;

function DbgDetach(out aErr: string): string;
var
  m: TBaseDebugManager;
begin
  Result := '';
  aErr := '';
  m := DbgMgr;
  if m = nil then
  begin
    aErr := 'this IDE carries no debugger manager';
    Exit;
  end;
  if not (dcDetach in m.Commands) then
  begin
    aErr := 'this debugger cannot let the program go on its own in its current '
      + 'state (state: ' + StateName(m.State) + ') - debug_stop takes the '
      + 'debugger away from it instead';
    Exit;
  end;
  m.Detach;
  Result := 'the debugger let go of the program: it runs on without being '
    + 'watched. debugger_state shows what the IDE believes afterwards.';
end;

{Taking a running program into your hands: the same as the IDE under
  Run | Attach to Process in the window does, here with the process number.}
function DbgAttach(const aPid: string; out aErr: string): string;
var
  m: TBaseDebugManager;
begin
  Result := '';
  aErr := '';
  m := DbgMgr;
  if m = nil then
  begin
    aErr := 'this IDE carries no debugger manager';
    Exit;
  end;
  if aPid = '' then
  begin
    aErr := 'which program? give the process number - debugger_processes lists '
      + 'what the debugger can see';
    Exit;
  end;
  {The IDE button "Attach to program" only initializes the debugger for
    the attachment; in the none state, the manager knows the dcAttach command
    Not yet. Same public InitDebugger([difInitForAttach]) here,
    Only then the question of whether the IDE accepts the takeover.}
  if not (dcAttach in m.Commands) then
    m.InitDebugger([difInitForAttach]);
  if not (dcAttach in m.Commands) then
  begin
    aErr := 'this debugger cannot take over a running program in its current '
      + 'state (state: ' + StateName(m.State) + ')';
    Exit;
  end;
  m.Attach(aPid);
  FAttachPid := aPid;
  FAttachSince := Now;
  FAttachStatus := asPending;
  {The debugger reports back whether he has taken over the program, nowhere:
    Neither a rejection nor an error arrives. The answer says so openly and
    debugger state leads the attach field after a stop or
    deadline names the real outcome.}
  Result := 'attach pending: the debugger was told to take over process ' + aPid
    + '; it answers nothing directly. debugger_state carries attach (pid, '
    + 'status pending/accepted/failed, since), and debugger_events carries the '
    + 'state changes. A program without debug information is taken over '
    + 'silently and stays untouched; the timeout names that honestly.';
end;

function DbgForceStop(out aErr: string): string;
var
  m: TBaseDebugManager;
begin
  Result := '';
  aErr := '';
  m := DbgMgr;
  if m = nil then
  begin
    aErr := 'this IDE carries no debugger manager';
    Exit;
  end;
  if m.Destroying then
  begin
    aErr := 'the debugger manager is already shutting down';
    Exit;
  end;
  if m.DoStopProject <> mrOk then
    aErr := 'the IDE declined to stop the debugger session';
end;

function DbgProcessArray(out aErr, aNote: string): TJSONArray;
var
  m: TBaseDebugManager;
  pl: TRunningProcessInfoList;
  pi: TRunningProcessInfo;
  o: TJSONObject;
  i: Integer;
begin
  Result := TJSONArray.Create;
  aErr := '';
  m := DbgMgr;
  if m = nil then
  begin
    aErr := 'this IDE carries no debugger manager';
    Exit;
  end;
  pl := TRunningProcessInfoList.Create(True);
  try
    aNote := '';
    if not m.FillProcessList(pl) then
    begin
      {The debugger only names programs that he himself has envisaged.
        What the core knows helps with hanging - and clearly says where it comes from
        kommt.}
      if ProcOsList(Result) > 0 then
      begin
        aNote := 'these programs come from the operating system (/proc), not '
          + 'from the debugger: it names programs only once a session is up. '
          + 'Take one of these pids and call debug_attach with it.';
        Exit;
      end;
      aErr := 'the debugger would not name the programs it sees - it does this '
        + 'only when a debugging session is up or ready in the IDE, and the '
        + 'operating system list could not be read either';
      Exit;
    end;
    for i := 0 to pl.Count - 1 do
    begin
      if not (pl[i] is TRunningProcessInfo) then Continue;
      pi := TRunningProcessInfo(pl[i]);
      o := TJSONObject.Create;
      o.Add('pid', IntToStr(Int64(pi.PID)));
      o.Add('program', pi.ImageName);
      Result.Add(o);
    end;
    if Result.Count = 0 then
    begin
      if ProcOsList(Result) > 0 then
        aNote := 'the debugger sees none to take over; these come from the '
          + 'operating system (/proc). Take one of these pids and call '
          + 'debug_attach with it.'
      else
        aErr := 'the debugger reports no programs to take over right now';
    end;
  finally
    pl.Free;
  end;
end;

{What the program is typed in its console.}
function DbgConsoleSend(const aText: string; out aErr: string): string;
var
  m: TBaseDebugManager;
begin
  Result := '';
  aErr := '';
  m := DbgMgr;
  if m = nil then
  begin
    aErr := 'this IDE carries no debugger manager';
    Exit;
  end;
  if not (dcSendConsoleInput in m.Commands) then
  begin
    aErr := 'this program has no console the debugger feeds - only a console '
      + 'program run under the debugger can be given input (state: '
      + StateName(m.State) + ')';
    Exit;
  end;
  {Reproduced: the IDE also reports the command for a program without its own
    Console. Without a real console, every attack fizzles out, so rather said
    as done.}
  if FConsolePT <> nil then
  begin
    FConsolePT.Write(aText + #10);
    Result := 'typed into the program''s console: ' + aText
      + '; debugger_console reads back what it answers';
    Exit;
  end;
  if (m.PseudoTerminal = nil) or (m.PseudoTerminal.Devicename = '') then
  begin
    aErr := 'nothing was typed: the program has no console the debugger feeds. '
      + 'Start the program with debug_run, which opens the package''s own pseudo '
      + 'terminal for the fpdebug backend. A console program without a debugger '
      + 'can be run with run_program.';
    Exit;
  end;
  m.DoSendConsoleInput(aText);
  Result := 'typed into the program''s console: ' + aText
    + '; debugger_console reads back what it answers';
end;

type
  {The built-in debugger answers only one evaluation at a time.
    Whoever asks them about it, they ask them about it.
    last one empty rejection: measured on 2026-11-16 at 18:35 - four outlets
    at a distance of less than one millisecond yields three answers 'no' with
    empty text and a correct one; results in the same extrusion at a distance of 1.3 seconds
    Four correct answers. This thread therefore asks individually in the main thread
    And then the IDE circulates between them.}
  TEvalSpreadThread = class(TThread)
  private
    FExprs: TStringList;
    FCurrent: string;
    procedure AskOne;
  public
    constructor Create(aExprs: TStrings);
    destructor Destroy; override;
    procedure Execute; override;
  end;

constructor TEvalSpreadThread.Create(aExprs: TStrings);
begin
  inherited Create(True);
  FreeOnTerminate := True;
  FExprs := TStringList.Create;
  if aExprs <> nil then
    FExprs.Assign(aExprs);
end;

destructor TEvalSpreadThread.Destroy;
begin
  FExprs.Free;
  inherited Destroy;
end;

procedure TEvalSpreadThread.AskOne;
var
  refused, answer: string;
begin
  {First assign, then check: a direct comparison of the result of this
    Call with '' in the condition has already been in the IDE-Binaer
    Cancellation branch led, although the function 'asked; ...' returned (measured)
    2026-11-16 19:00:53 versus 19:11:55).}
  answer := DbgEvaluateStart(FCurrent, refused);
  if answer <> '' then
    Exit;
  {A rejection belongs in the answers so that the agent can use them with the expression
    can read and not only in condition.}
  LogLn(llWarn, 'lm.dbg: the spread question ' + FCurrent + ' was refused with '
    + 'this reason: ' + refused);
  EvalAnswers.Add(FormatDateTime('hh:nn:ss', Now) + '|no|' + FCurrent + '|' +
    IntToStr(FRunTag) + '||' + refused);
end;

procedure TEvalSpreadThread.Execute;
const
  EVAL_SPREAD_MS = 1200;
var
  i: Integer;
begin
  for i := 0 to FExprs.Count - 1 do
  begin
    FCurrent := FExprs[i];
    if not RunOnMainThreadTimeout(@AskOne, 0) then
    begin
      EvalAnswers.Add(FormatDateTime('hh:nn:ss', Now) + '|no|' + FCurrent + '|' +
        IntToStr(FRunTag) + '||the question never reached the IDE main thread ' +
        '(the IDE is closing, this package was unloaded or the wait ran out)');
      Break;
    end;
    if i < FExprs.Count - 1 then
      Sleep(EVAL_SPREAD_MS);
  end;
end;

function DbgEvaluateSpread(aExprs: TStrings; out aErr: string): string;
var
  m: TBaseDebugManager;
  t: TEvalSpreadThread;
begin
  Result := '';
  aErr := '';
  m := DbgMgr;
  if m = nil then
  begin
    aErr := 'this IDE carries no debugger manager, so nothing can be asked';
    Exit;
  end;
  if (aExprs = nil) or (aExprs.Count = 0) then
  begin
    aErr := 'no expressions to ask: give the names in `expressions`';
    Exit;
  end;
  if not (dcEvaluate in m.Commands) then
  begin
    aErr := 'this debugger cannot evaluate expressions in its current state '
      + '(state: ' + StateName(m.State) + ') - the answers would never arrive';
    Exit;
  end;
  t := TEvalSpreadThread.Create(aExprs);
  t.Start;
  Result := 'asked ' + IntToStr(aExprs.Count) + ' expression(s) one after the '
    + 'other: the debugger answers one at a time, so the questions go out with a '
    + 'pause between them. debugger_values carries every answer with the '
    + 'expression it belongs to.';
end;

{$ELSE}

function DbgSetBreakpointActions(const aFile: string; aLine: Integer;
  const aActions, aLogMessage, aEvalExpr: string; aLogStack, aAutoContinueMs: Integer;
  out aErr: string): string;
begin
  aErr := 'this lazagent_mcp was built without the IDE''s own units '
    + '(LM_HAS_IDEPROJECT is off), so breakpoint actions cannot be set';
  Result := '';
end;

function DbgBreakpointLog(out aNote: string): TJSONArray;
begin
  aNote := 'this lazagent_mcp was built without the IDE''s own units '
    + '(LM_HAS_IDEPROJECT is off), so no breakpoint log can be read';
  Result := TJSONArray.Create;
end;


{Without the IDE’s own debugger units, nothing can be seen: a headless construction
  (the test scripts) does not know the debugger manager. The answer says so, instead of
  To pretend that nothing is working.}

function DbgManagerFound: Boolean;
begin
  Result := False;
end;

function DbgStateFields(aOut: TJSONObject): Boolean;
begin
  Result := False;
end;

function DbgBreakpointArray: TJSONArray;
begin
  Result := TJSONArray.Create;
end;

function DbgFrameArray(out aErr: string): TJSONArray;
begin
  Result := TJSONArray.Create;
  aErr := 'this lazagent_mcp was built without the IDE''s own debugger units '
    + '(LM_HAS_IDEPROJECT is off)';
end;

function DbgAddBreakpoint(const aFile: string; aLine: Integer;
  const aCondition: string; out aErr: string): Boolean;
begin
  Result := False;
  aErr := 'this lazagent_mcp was built without the IDE''s own debugger units '
    + '(LM_HAS_IDEPROJECT is off)';
end;

function DbgRemoveBreakpoint(const aFile: string; aLine: Integer;
  out aErr: string): Boolean;
begin
  Result := False;
  aErr := 'this lazagent_mcp was built without the IDE''s own debugger units '
    + '(LM_HAS_IDEPROJECT is off)';
end;

function DbgSetBreakpointFlag(const aFile: string; aLine: Integer;
  const aFlag, aValue: string; out aErr: string): Boolean;
begin
  Result := False;
  aErr := 'this lazagent_mcp was built without the IDE''s own debugger units '
    + '(LM_HAS_IDEPROJECT is off)';
end;


function DbgOutputTail(aMaxLines, aMaxChars: Integer;
  out aPath, aNote: string): TStrings;
begin
  Result := nil;
  aPath := '';
  aNote := 'this lazagent_mcp was built without the IDE''s own units '
    + '(LM_HAS_IDEPROJECT is off), so its debugger log cannot be read';
end;

function DbgInfoTypeName(aType: TCompilerDbgSymbolType): string;
begin
  Result := '';
end;

function DbgInfoTypeFromName(const aName: string;
  out aType: TCompilerDbgSymbolType): Boolean;
begin
  aType := dsAuto;
  Result := False;
end;

function DbgBlockingQuestion: string;
begin
  Result := '';
end;

function DbgLocalsArray(aThread, aFrame: Integer; out aErr: string): TJSONArray;
begin
  Result := TJSONArray.Create;
  aErr := 'this lazagent_mcp was built without the IDE''s own units '
    + '(LM_HAS_IDEPROJECT is off), so its debugger cannot be read';
end;

function DbgRegistersArray(aThreadId, aFrame: Integer;
  const aFormat: string; out aErr: string): TJSONArray;
begin
  Result := TJSONArray.Create;
  aErr := 'this lazagent_mcp was built without the IDE''s own units '
    + '(LM_HAS_IDEPROJECT is off), so its debugger cannot be read';
end;

function DbgThreadsArray(out aErr: string): TJSONArray;
begin
  Result := TJSONArray.Create;
  aErr := 'this lazagent_mcp was built without the IDE''s own units '
    + '(LM_HAS_IDEPROJECT is off), so its debugger cannot be read';
end;

function DbgEvaluateStart(const aExpr: string; out aErr: string): string;
begin
  aErr := 'this lazagent_mcp was built without the IDE''s own units '
    + '(LM_HAS_IDEPROJECT is off), so its debugger cannot be asked';
  Result := '';
end;

function DbgEvalValuesArray(out aNote: string; out aRun: Integer;
  out aSkipped: Integer): TJSONArray;
begin
  aNote := 'this package was built without the IDE units (LM_HAS_IDEPROJECT is '
    + 'off), so its debugger cannot be asked';
  aRun := 0;
  aSkipped := 0;
  Result := TJSONArray.Create;
end;

function DbgEvaluateSpread(aExprs: TStrings; out aErr: string): string;
begin
  aErr := 'this lazagent_mcp was built without the IDE''s own units '
    + '(LM_HAS_IDEPROJECT is off), so its debugger cannot be asked';
  Result := '';
end;

function DbgModifyValue(const aExpr, aValue: string; out aErr: string): string;
begin
  aErr := 'this lazagent_mcp was built without the IDE''s own units '
    + '(LM_HAS_IDEPROJECT is off), so nothing can be set';
  Result := '';
end;

procedure DbgWatchNow;
begin
  {Without the units of the IDE, there is no debugger to belong to}
end;

function DbgEventArray: TJSONArray;
begin
  Result := TJSONArray.Create;
end;

function DbgExceptionBreakpoints(const aAction, aNames: string;
  out aErr: string): TJSONArray;
begin
  aErr := 'this lazagent_mcp was built without the IDE''s own units '
    + '(LM_HAS_IDEPROJECT is off), so exception breakpoints cannot be read';
  Result := TJSONArray.Create;
end;

function DbgConsolePrepare(out aErr: string): string;
begin
  aErr := 'this lazagent_mcp was built without the IDE''s own units '
    + '(LM_HAS_IDEPROJECT is off), so no console can be attached';
  Result := '';
end;

function DbgConsoleText(aMaxChars: Integer; out aNote: string): string;
begin
  Result := '';
  aNote := 'this lazagent_mcp was built without the IDE''s own units '
    + '(LM_HAS_IDEPROJECT is off), so no console can be read';
end;

function DbgRunToCursor(const aFile: string; aLine: Integer;
  out aErr: string): string;
begin
  aErr := 'this lazagent_mcp was built without the IDE''s own units '
    + '(LM_HAS_IDEPROJECT is off), so it cannot drive the debugger';
  Result := '';
end;

function DbgStepToCursor(const aFile: string; aLine: Integer;
  out aErr: string): string;
begin
  aErr := 'this lazagent_mcp was built without the IDE''s own units '
    + '(LM_HAS_IDEPROJECT is off), so it cannot drive the debugger';
  Result := '';
end;

function DbgSelectFrame(aIndex: Integer; out aErr: string): string;
begin
  aErr := 'this lazagent_mcp was built without the IDE''s own units '
    + '(LM_HAS_IDEPROJECT is off), so no frame can be chosen';
  Result := '';
end;

function DbgDetach(out aErr: string): string;
begin
  aErr := 'this lazagent_mcp was built without the IDE''s own units '
    + '(LM_HAS_IDEPROJECT is off), so the debugger cannot let go';
  Result := '';
end;

function DbgAttach(const aPid: string; out aErr: string): string;
begin
  aErr := 'this lazagent_mcp was built without the IDE''s own units '
    + '(LM_HAS_IDEPROJECT is off), so no program can be taken over';
  Result := '';
end;

function DbgForceStop(out aErr: string): string;
begin
  aErr := 'this lazagent_mcp was built without the IDE''s own units '
    + '(LM_HAS_IDEPROJECT is off), so the debugger cannot be stopped';
  Result := '';
end;

function DbgProcessArray(out aErr, aNote: string): TJSONArray;
begin
  Result := TJSONArray.Create;
  aErr := 'this lazagent_mcp was built without the IDE''s own units '
    + '(LM_HAS_IDEPROJECT is off), so no programs can be listed';
end;

function DbgConsoleSend(const aText: string; out aErr: string): string;
begin
  aErr := 'this lazagent_mcp was built without the IDE''s own units '
    + '(LM_HAS_IDEPROJECT is off), so nothing can be typed';
  Result := '';
end;


{$ENDIF}

end.
