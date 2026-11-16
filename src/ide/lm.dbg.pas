unit lm.dbg;

{ Ebene 3: Daten- und Steuerseite des IDE-Debuggers fuer die MCP-Werkzeuge.

  Die IDE haengt ihren Debugger-Manager beim Start ein (ide/main.pp:1645
  `DebugBossManager:=DebugBoss;`). Der globale Zeiger `DebugBossManager` kommt aus
  der Komponenten-Einheit DbgIntfDebuggerBase (Paket DebuggerIntf), der Manager
  ist ein Nachfahre von TBaseDebugManager (Paket idedebugger, Einheit
  BaseDebugManager, Klassenname dort:111). Ueber den Manager laeuft, was ein
  Agent braucht: Zustand, die im aktuellen Zustand erlaubten Befehle, Haltepunkte,
  Aufrufstapel.

  Absichtlich NICHT benutzt: TDebuggerIntf direkt. Dessen Zugang ist quellseitig
  mit IFDEF DBG_WITH_DEBUGGER_DEBUG geschuetzt
  (ide/packages/idedebugger/basedebugmanager.pas:134, ide/debugmanager.pas:212),
  ein Paket kommt nicht daran vorbei - und die Manager-Methoden tun dasselbe,
  aber inkl. der IDE-eigenen Nacharbeit (Quellmarkierungen, Fenster, Menues).

  Absichtlich NICHT benutzt: RunDebugger. Die Deklaration sagt
  "waits till program ends" (ide/debugmanager.pas:267); im Hauptthread der IDE
  ware das ein Haengen, das niemand abbrechen kann. Anfahrt ueber debug_run bzw.
  ide_command, hier nur Zustand, Haltepunkte und Stapel. }

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpjson, CompOptsIntf, ProjectIntf;

function DbgManagerFound: Boolean;
{ Fuellt in aOut `state`, `allowed_commands`, `debugger_backend` und `note`
  (und wenn das Programm stillsteht die Execution-Point-Felder). False, wenn in
  dieser IDE kein Manager erreichbar ist. }
function DbgStateFields(aOut: TJSONObject): Boolean;
{ Alle Haltepunkte, so wie die IDE sie traegt - nicht die gespeicherte .lps. }
function DbgBreakpointArray: TJSONArray;
{ Der Aufrufstapel des angehaltenen Programms. aErr gesetzt, wenn es keinen gibt. }
function DbgFrameArray(out aErr: string): TJSONArray;
function DbgAddBreakpoint(const aFile: string; aLine: Integer;
  const aCondition: string; out aErr: string): Boolean;
{ Eine Frage, die der Debugger-Start in ein Fenster legen wuerde, die aber kein
  Agent beantworten kann: die Antwort ist dann '' (nichts im Weg) oder der Text
  der Frage mit dem Befehl, der sie ueberfluessig macht. }
function DbgBlockingQuestion: string;
{ Die Formatnamen, wie project_options sie versteht. }
function DbgInfoTypeName(aType: TCompilerDbgSymbolType): string;
function DbgInfoTypeFromName(const aName: string; out aType: TCompilerDbgSymbolType): Boolean;

{ Holt die letzten Zeilen aus dem Protokollfenster des Debugger: die IDE haelt
  es in einer Datei unter ihrer Konfiguration. aNote traegt die ehrliche Erklaerung,
  wenn nichts zu holen war (kein Datei, gesperrt, leer). }
function DbgOutputTail(aMaxLines, aMaxChars: Integer; out aPath, aNote: string): TStrings;

function DbgRemoveBreakpoint(const aFile: string; aLine: Integer;
  out aErr: string): Boolean;
function DbgSetBreakpointFlag(const aFile: string; aLine: Integer;
  const aFlag, aValue: string; out aErr: string): Boolean;

{ Die Daten des angehaltenen Programms: lokale Variablen, Register, Threads,
  Registerwerte und die Konsole. Alles davon redet mit dem Debugger, den die IDE
  selbst trägt - nicht mit einem eigenen. }
function DbgLocalsArray(aThread, aFrame: Integer; out aErr: string): TJSONArray;
function DbgRegistersArray(aThreadId, aFrame: Integer;
  const aFormat: string; out aErr: string): TJSONArray;
function DbgThreadsArray(out aErr: string): TJSONArray;
{ Ein Ausdruck wird angefragt und kommt spaeter zurück: DbgEvaluateStart sagt,
  dass die Frage gestellt ist, DbgEvalValuesArray holt die Antworten ab. }
function DbgEvaluateStart(const aExpr: string; out aErr: string): string;
function DbgEvalValuesArray(out aNote: string; out aRun: Integer;
  out aSkipped: Integer): TJSONArray;
{ Mehrere Ausdroecke, aber einer nach dem anderen: der eingebaute Debugger
  beantwortet immer nur eine Auswertung auf einmal. } 
function DbgEvaluateSpread(aExprs: TStrings; out aErr: string): string;
function DbgModifyValue(const aExpr, aValue: string; out aErr: string): string;
{ Die Zustandswechsel, die der Debugger meldete, und die Konsole des Programms. }
{ Haelt die Meldungen des Debuggers fest: dieser Aufruf meldet ihn an, ab dort
  zaehlt der Ring der Zustandswechsel mit. Die Werkzeuge tun das schon bei der
  Registrierung, damit ein Agent den Wechsel nicht versaet. }
procedure DbgWatchNow;
function DbgEventArray: TJSONArray;
function DbgConsoleText(aMaxChars: Integer; out aNote: string): string;

{ Die restenden Knopfe: bis zur Cursorzeile laufen oder schritteln, den
  angesprochenen Rahmen des Stapels wechseln, ein laufendes Programm in die Hand
  nehmen oder loslassen, die Programme nennen, die der Debugger sieht, und dem
  Programm etwas in seine Konsole tippen. }
function DbgRunToCursor(const aFile: string; aLine: Integer;
  out aErr: string): string;
function DbgStepToCursor(const aFile: string; aLine: Integer;
  out aErr: string): string;
function DbgSelectFrame(aIndex: Integer; out aErr: string): string;
function DbgDetach(out aErr: string): string;
function DbgAttach(const aPid: string; out aErr: string): string;
function DbgProcessArray(out aErr, aNote: string): TJSONArray;
function DbgConsoleSend(const aText: string; out aErr: string): string;

implementation


uses
  {$IFDEF LM_HAS_IDEPROJECT}
  LazConf, IDEIntf, LazIDEIntf, LazDebuggerIntfBaseTypes, LazDebuggerIntf,
  DbgIntfDebuggerBase,
  DbgIntfMiscClasses, DbgIntfPseudoTerminal, BaseDebugManager,
  Debugger, IDEDebuggerBase, IdeDebuggerWatchResult,
  {$ENDIF}
  lm.ideapi, lm.maintread, lm.log;

{$IFDEF LM_HAS_IDEPROJECT}

{ Die Anzeigformate, die ein Registerwert anbietet - als Namen fuer die Antwort. }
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

{ Eine Zahl aus dem Text, den der Debugger fuers Register nennt. }
function DbgNumberFromText(const s: string; out aNum: Int64): Boolean;
var
  t: string;
  neg: Boolean;
  i: Integer;
  c: Char;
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
  if (Length(t) > 2) and (t[1] = '0') and (UpCase(t[2]) = 'X') then
    Delete(t, 1, 2)
  else if (Length(t) > 1) and (t[1] = '$') then
    Delete(t, 1, 1);
  if t = '' then Exit;
  for i := 1 to Length(t) do
  begin
    c := t[i];
    if CharInSet(c, ['0' .. '9']) then
      aNum := aNum * 10 + (Ord(c) - Ord('0'))
    else if CharInSet(c, ['a' .. 'f']) then
      aNum := aNum * 16 + (Ord(c) - Ord('a') + 10)
    else if CharInSet(c, ['A' .. 'F']) then
      aNum := aNum * 16 + (Ord(c) - Ord('A') + 10)
    else
      Exit;
  end;
  if neg then aNum := -aNum;
  Result := True;
end;

{ Zahlenarten, die das Paket aus der Zahl des Debuggers macht - der Debugger
  selbst bietet dafuer meist nur sein Standardtextbild. }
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

{ Zahlenarten, die das Paket aus der Zahl des Debuggers macht - der Debugger
  selbst bietet dafuer meist nur sein Standardtextbild. }
function DbgDerivedForms(rv: TRegisterValue): string;
var
  n: Int64;
begin
  Result := '';
  if not DbgNumberFromText(rv.Value, n) then Exit;
  Result := 'hex $' + IntToHex(n, 8) + ', bin ' + DbgToBin(QWord(n));
end;

{ Kurzer Text aus einer Datei, Nullbyte als Leerzeichen. }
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

{ Programme, die der Betriebssystem-Kern kennt, wenn der Debugger selbst keine
  nennt. Die Antwort sagt das deutlich dazu: das ist nicht der Debugger. }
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

{ Wo steht das Programm? Die Fuehrungsliteratur dafuer ist der Aufrufstapel:
  TCallStackList (components/debuggerintf/dbgintfdebuggerbase.pp:929) ist eine
  Liste pro Thread, jeder Eintrag ein TCallStackBase mit Count, CurrentIndex und
  Entries[i]: TCallStackEntry (dort:830 mit FunctionName/Source/Line/Argument*).
  TIDELineInfo kann dagegen nur Adressen nachschlagen, es gibt dort kein
  "aktuelle Datei"-Feld. }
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

function DbgBreakpointArray: TJSONArray;
var
  m: TBaseDebugManager;
  i: Integer;
  b: TIDEBreakPoint;
  o: TJSONObject;
begin
  Result := TJSONArray.Create;
  m := DbgMgr;
  if (m = nil) or (m.BreakPoints = nil) then Exit;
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
    if b.HitCount <> 0 then o.Add('hit_count', b.HitCount);
    Result.Add(o);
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
      { Die IDE fuellt den Stapel nur fuer ihre eigenen Fenster. Wer ihn direkt
        liest, muss ihn beim Debugger anfordern - derselbe Weg, den die IDE
        selbst geht (components/lazdebuggers/lazdebuggerfp/fpdebugdebugger.pas
        :813 'UpdateCallstack_DecRef; // This trigger PrepareRange'). }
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
  if (m = nil) or (m.BreakPoints = nil) then Exit;
  Result := m.BreakPoints.Find(aFile, aLine);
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
  if (m = nil) or (m.BreakPoints = nil) then
  begin
    aErr := 'this IDE carries no debugger manager';
    Exit;
  end;
  if aFile = '' then begin aErr := 'missing filename'; Exit; end;
  if aLine < 1 then begin aErr := 'line must be 1 or greater'; Exit; end;
  b := FindBp(m, aFile, aLine);
  if b = nil then
    b := m.BreakPoints.Add(aFile, aLine);
  if b = nil then
  begin
    aErr := 'the IDE refused the breakpoint at ' + aFile + ':' + IntToStr(aLine)
      + ' - the file has to belong to the open project or at least exist';
    Exit;
  end;
  if aCondition <> '' then b.Expression := aCondition;
  Result := True;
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
  { Die IDE prueft vor dem Start mit Debugger, ob das Projekt die richtigen
    Debug-Informationen schreibt, und fragt sonst in einem Fenster nach (siehe
    DoInitProjectRun in ide/main.pp mit dcrDwarfOnly / dcrNoExternalDbgInfo /
    dcrExternalDbgInfoOnly und TTaskDialog). Bleibt die Frage unbeantwortet,
    bricht der Start still ab: der Agent sieht nur ein Programm, das nie laeuft.
    Desshalb steht die Frage hier vor dem Start, mit dem Befehl der sie eruebrigt. }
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
  { Die IDE merkt sich den Pfad ihres Debugger-Protokolls in ihrer eigenen
    Konfiguration; der Standartwert dort heisst genau so. }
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
    lines := nil;          { gehoert jetzt dem Aufrufer }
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
    { Kein Sperr-Pruefen vorher: die Datei wird mit fmShareDenyNone gelesen, und
    wenn die IDE sie doch exclusiv haelt, sagt die Ausnahme unten Bescheid. }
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
  b := FindBp(m, aFile, aLine);
  if b = nil then
  begin
    aErr := 'no breakpoint at ' + aFile + ':' + IntToStr(aLine)
      + ' - debug_breakpoint with action=list shows what stands where';
    Exit;
  end;
  { Zerstoeren ist der Weg, den die IDE selbst geht: ein TIDEBreakPoint ruft beim
    Untergang NotifyRemove auf (Kommentar bei NotifyRemove in
    ide/packages/idedebugger/debugger.pp: "called by breakpoint when destructed"). }
  b.Free;
  Result := True;
end;

function DbgSetBreakpointFlag(const aFile: string; aLine: Integer;
  const aFlag, aValue: string; out aErr: string): Boolean;
var
  b: TIDEBreakPoint;
  onoff: Boolean;
begin
  Result := False;
  aErr := '';
  b := FindBp(DbgMgr, aFile, aLine);
  if b = nil then
  begin
    aErr := 'no breakpoint at ' + aFile + ':' + IntToStr(aLine);
    Exit;
  end;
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
  aErr := 'unknown flag "' + aFlag + '" - use enabled or condition';
end;

{ ------------------------- neue Debugger-Oberflaeche -------------------------
   Alles davon spricht mit dem Manager, den die IDE traegt, und nicht mit einem
   eigenen Debugger: ein Agent soll genau das sehen, was der Mensch im Debugger-
   Fenster der IDE sieht. }

function PauseNeeded(m: TBaseDebugManager; const what: string): string;
begin
  Result := 'the program does not stand still, so ' + what + ' cannot be read '
    + '(state: ' + StateName(m.State) + '). Set a breakpoint with '
    + 'debug_breakpoint (action=set), start with debug_run, and ask again when '
    + 'debugger_state says paused.';
end;

{ Die Argumente eines Rahmens, so wie die IDE sie mit dem Stapel erhalten hat.
  Der Weg ist derselbe, den debugger_frames geht. }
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
  { Die Liste, die die IDE im Auge hat, ist die, die sie beim Anhalten fuellt -
    die ruhende Liste daneben bleibt oft leer. }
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
    { Der Debugger gibt lokale Namen nur heraus, wenn jemand sie haben will - die
      IDE holt sie sich ueber ihre eigenen Beobachtungsfenster. Was immer da ist:
      die Argumente des Rahmens, die die IDE mit dem Stapel mitbekommt. }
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
      if rd is TWatchResultDataError then
        o.Add('reported_by_debugger', 'error');
    end;
    o.Add('value', lv.Value);
    Result.Add(o);
  end;
  { Ein Rahmen ohne eigene Werte heisst meist: die IDE hat ihn zwar angelegt, aber
      nichts gefragt. Was bleibt, sind die Argumente, mit denen der Rahmen
      aufgerufen wurde - die hat der Stapel immer. }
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

  { Das Anzeigformat, das der Anrufer will; unbekannte Namen sind eine Absage. }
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
  fs, der: string;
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
  { Wer einen Rahmen ausdrtulich nennt, bekommt ihn auch: die Liste der IDE
    holt man nur, wenn kein Rahmen gewaehlt ist, sonst standen dort die Werte
    des aeussersten Rahmens und der fragte Rahmen waet unberuehrt geblieben. }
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
        der := DbgDerivedForms(rv);
        if der <> '' then o.Add('other_forms', der);
      end;
      o.Add('value', rv.Value);
      o.Add('thread_id', ent.ThreadId);
      o.Add('stack_frame', ent.StackFrame);
      Result.Add(o);
    end;
  end;
  if Result.Count > 0 then Exit;

  { Die IDE fuellt ihre Registerliste nur fuer ihr eigenes CPU-Fenster. Der
    Lieferant des laufenden Debuggers kann die Werte aber selbst: eine Frage
    nach Faden und Rahmen, dann liegen sie in derselben Liste. }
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
          der := DbgDerivedForms(rv);
          if der <> '' then o.Add('other_forms', der);
        end;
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
  { Die Antwort auf eine Auswertung kommt spaeter: der Debugger schiebt sie nach,
    wenn seine eigene Arbeit erledigt ist. Deshalb haelt dieses Objekt die
    Antworten fest, bis der Agent sie abholt. }
  TEvalSink = class
  public
    procedure Res(Sender: TObject; ASuccess: Boolean; ResultText: String;
      ResultDBGType: TDBGType);
  end;

var
  FEvalSink: TEvalSink = nil;
  FEvalAnswers: TStrings = nil;
  { Was gefragt wurde, in der Reihenfolge der Fragen: der Debugger schickt seine
    Antwort ohne die Frage zurueck, also wird sie hier nachgetragen. }
  FEvalAsked: TStrings = nil;
  { Zaehlt die leeren Nichterfolgsmeldungen, die der Debugger zu jeder Frage
    mitschickt: sie werden uebergangen und in der Antwort erwaehnt. }
  FGhostAnswers: Integer = 0;
  { Zaehlt die Anfange neuer Programme: die Antworten im Ring gehoeren sonst
    verschiedenen Sitzungen und sind nicht mehr zuzuordnen. }
  FRunTag: Integer = 0;

function EvalAsked: TStrings;
begin
  if FEvalAsked = nil then FEvalAsked := TStringList.Create;
  Result := FEvalAsked;
end;

function EvalSink: TEvalSink;
begin
  if FEvalSink = nil then FEvalSink := TEvalSink.Create;
  Result := FEvalSink;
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
  { Die Antwort kommt ohne die Frage: die aelteste offene Frage ist die Zuordnung,
    die Auswertungen der IDE laufen der Reihe nach durch. }
  s := FormatDateTime('hh:nn:ss', Now) + '|';
  if ASuccess then s += 'yes' else s += 'no';
  if (not ASuccess) and (ResultText = '') then
  begin
    { Der eingebaute Debugger meldet zu jeder Frage zunaechst eine leere
      Nichterfolgsmeldung und danach die echte Antwort: gemessen am 2026-11-16 um
      18:41 brachte jede der fuenf Fragen so eine leere Zeile und ihre Antwort.
      Eine leere Zeile ist kein Bescheid, also bleibt sie weg - die offene Frage
      steht sonst als Absage da, die der Debugger nie gegeben hat. } 
    Inc(FGhostAnswers);
    LogLn(llInfo, 'lm.dbg: the debugger sent an answer with no text and no '
      + 'success - it is left out of the answers');
    Exit;
  end;
  if EvalAsked.Count > 0 then
  begin
    asked := EvalAsked[0];
    EvalAsked.Delete(0);
  end;
  s += '|' + asked;
  s += '|' + IntToStr(FRunTag);
  s += '|';
  if ResultDBGType <> nil then s += ResultDBGType.TypeName;
  s += '|';
  s += ResultText;
  EvalAnswers.Add(s);
  while EvalAnswers.Count > 40 do
    EvalAnswers.Delete(0);
end;

function DbgEvaluateStart(const aExpr: string; out aErr: string): string;
var
  m: TBaseDebugManager;
  ok: Boolean;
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
  EvalAsked.Add(aExpr);
  while EvalAsked.Count > 40 do
    EvalAsked.Delete(0);
  ok := m.Evaluate(aExpr, @EvalSink.Res);
  if not ok then
  begin
    LogLn(llWarn, 'lm.dbg: the debugger said no to ' + aExpr + ' in state ' +
      StateName(m.State));
    { Keine Frage, keine Antwort: die eben eingereihte Frage faellt wieder raus. }
    if (EvalAsked.Count > 0) and (EvalAsked[EvalAsked.Count - 1] = aExpr) then
      EvalAsked.Delete(EvalAsked.Count - 1);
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
      { Sechs Felder, der Text zuletzt: ein Text mit '|' darf nicht zerhackt
        werden, deshalb wird hier von Hand aufgeteilt. }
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
  { Das Merkblatt gehoert nicht zwischen die Antworten: es steht oben an der
    Antwort selbst, damit `values[]` lauter Antworten enthaelt. }
  note := '';
  if FGhostAnswers > 0 then
    note := ' ' + IntToStr(FGhostAnswers) + ' empty answer(s) the debugger '
      + 'sent were left out: they carry no information and are not a refusal.';
  aNote := 'the rows of one run belong to one program start: ' +
    IntToStr(FRunTag) + ' is the current one, a smaller number came from an '
    + 'earlier program. `asked` names the expression the debugger answered; it '
    + 'comes from the order of the questions, because the debugger sends its '
    + 'answer without the question.' + note +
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

{ Was der Debugger meldete: die IDE sagt Bescheid, wenn sich sein Zustand aendert.
  Ein Agent sieht daran, warum eine Sitzung endete (Programm zu Ende, Fehler,
  abgebrochen) statt nur, dass nichts mehr laeuft. }

type
  TDbgWatcher = class
  public
    procedure StateChanged(ADebugger: TDebuggerIntf; AnOldState: TDBGState);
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

procedure TDbgWatcher.StateChanged(ADebugger: TDebuggerIntf;
  AnOldState: TDBGState);
var
  s: string;
begin
  if (ADebugger <> nil) and (ADebugger.State = dsRun) and
     (AnOldState in [dsNone, dsIdle, dsStop, dsError]) then
    Inc(FRunTag);
  s := FormatDateTime('hh:nn:ss', Now) + ' ' + StateName(AnOldState);
  if ADebugger <> nil then s += ' -> ' + StateName(ADebugger.State)
  else s += ' -> (kein Debugger mehr)';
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

{ Die Konsole des Programms: die IDE gibt einem Konolenprogramm einen
  Pseudoterminal, und derselbe Kanal laesst sich hier auslesen. }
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
  pt := m.PseudoTerminal;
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

{ ---------------- die restenden Knopfe der Debugging-Leiste ---------------- }

{ Der Zielpunkt: die IDE laeuft bis dorthin, wo der Cursor im Quelltexteditor
  steht. Ein Agent hat keinen Cursor, also wird er zuerst hingesetzt - mit dem
  selben Weg, den der Editor-Werkzeugkasten nimmt. }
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
  { Die IDE laeuft bis zur Cursorzeile des Editors, den sie gerade anspaecht. Oeffnet
    die Datei schon offen gewesen sein, hat der Sprung beim Oeffnen nichts getan -
    gemessen: das Programm hielt an der alten Cursorzeile, nicht an der gewollten. }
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

{ Ein Rahmen des Stapels wird zum Angesprochenen: ab ihm zeigen locals,
  Ausdruecke und Register den Stand dieses Rahmens. }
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

{ Ein laufendes Programm in die Hand nehmen: dasselbe, was die IDE unter
  Run | Attach to Process im Fenster tut, hier mit der Prozessnummer. }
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
  if not (dcAttach in m.Commands) then
  begin
    aErr := 'this debugger cannot take over a running program in its current '
      + 'state (state: ' + StateName(m.State) + ')';
    Exit;
  end;
  m.Attach(aPid);
  { Der Debugger meldet zurueck, ob er das Programm uebernommen hat, nirgends:
    weder eine Absage noch ein Fehler kommt an. Die Antwort sagt das offen, damit
    niemand eine UEbernahme annimmt, die nicht stattfand. }
  Result := 'the debugger was told to take over process ' + aPid + ', and it '
    + 'answers nothing about whether that worked. Check it yourself: '
    + 'debugger_state should leave the state it was in ('
    + StateName(m.State) + ') and debugger_threads should name threads; a '
    + 'program without debug information is taken over silently and stays '
    + 'untouched.';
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
      { Der Debugger nennt nur Programme, die er selbst ins Auge gefasst hat.
        Was der Kern kennt, hilft beim Anhaengen - und sagt deutlich, woher es
        kommt. }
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

{ Was dem Programm in seiner Konsole getippt wird. }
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
  { Nachgemessen: die IDE meldet den Befehl auch fuer ein Programm ohne eigene
    Konsole. Ohne eine echte Konsole verpufft jeder Anschlag, also lieber gesagt
    als getan. }
  if (m.PseudoTerminal = nil) or (m.PseudoTerminal.Devicename = '') then
  begin
    aErr := 'nothing was typed: the program has no console the debugger feeds. '
      + 'The IDE sets such a console only for a debugger that supports it - '
      + 'ide/debugmanager.pas starts InitPseudoTerminal with "if not '
      + 'HasConsoleSupport then exit" - and the internal Dwarf debugger does '
      + 'not. A console program that must be walked through its own input runs '
      + 'outside the debugger with run_program.';
    Exit;
  end;
  m.DoSendConsoleInput(aText);
  Result := 'typed into the program''s console: ' + aText
    + '; debugger_console reads back what it answers';
end;

type
  { Der eingebaute Debugger beantwortet immer nur eine Auswertung auf einmal.
    Wer mehrere unmittelbar hintereinander fragt, bekommt auf alle ausser der
    letzten eine leere Absage: gemessen am 2026-11-16 um 18:35 - vier Ausdroecke
    in einem Abstand unter einer Millisekunde ergeben drei Antworten 'no' mit
    leerem Text und eine richtige; dieselben Ausdrocke mit 1,3 s Abstand ergeben
    vier richtige Antworten. Dieser Thread fragt deshalb einzeln im Hauptthread
    und laesst der IDE dazwischen ihren Umlauf. } 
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
  { Erst zuordnen, dann pruefen: ein direkter Vergleich des Ergebnisses dieses
    Aufrufs mit '' in der Bedingung hat im IDE-Binaer schon einmal in den
    Absage-Zweig gefuehrt, obwohl die Funktion 'asked; …' zurueckgab (gemessen
    2026-11-16 19:00:53 gegen 19:11:55). }
  answer := DbgEvaluateStart(FCurrent, refused);
  if answer <> '' then
    Exit;
  { Eine Absage gehort in die Antworten, damit der Agent sie mit dem Ausdruck
    lesen kann und nicht nur im Zustand. }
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

{ Ohne die IDE-eigenen Debugger-Einheiten ist nichts zu sehen: ein Kopflos-Bau
  (die Testskripte) kennt den Debugger-Manager nicht. Die Antwort sagt das, statt
  so zu tun, als liefe nichts. }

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
  { ohne die Einheiten der IDE gibt es keinen Debugger, dem man zuhoeren koennte }
end;

function DbgEventArray: TJSONArray;
begin
  Result := TJSONArray.Create;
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
