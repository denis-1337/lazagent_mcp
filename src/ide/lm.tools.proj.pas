{ SPDX-License-Identifier: Apache-2.0 }
{lazagent_mcp – lm.tools.proj (Level 5)
  Tools for project, construction process and editor management: build modes,
  project_options, build_file, run_without_debugger, editor_close,
  editor_revert, open_identifier, ide_command.

  Everything here addresses the IDE interface directly (components/ideintf/)
  lazideintf.pas, components/buildintf/projectintf.pas, compoptsintf.pas, and
  It runs on the IDE main thread. The signatures are displayed against Lazarus 4.8.0:
    DoSaveAll(Flags)                                 lazideintf.pas:343
    DoCloseEditorFile(Filename, Flags)               :346
    DoOpenFileAndJumpToIdentifier(F, Ident, Page, Win, Flags) :350
    DoRevertEditorFile(Filename)                     :358
    DoBuildFile(ShowAbort, Filename='')              :365
    DoRunFile(Filename='')                           :368
  The return is TModalResult; mrOk and mrCancel have the same value in LCL
  (2), therefore the numerical value is communicated and the name is said to it.}
unit lm.tools.proj;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, StrUtils, fpjson, Forms, System.UITypes,
  ProjectIntf, CompOptsIntf, LazIDEIntf, IDECommands,
  lm.tools, lm.jsonrpc, lm.ideapi, lm.maintread, lm.config;

procedure RegisterProjTools(aReg: TLMToolRegistry);

implementation

uses
  lm.log, LazFileUtils, lm.dbg;

type
  {An entry of the Allowlist: the name that the tool takes, and the
    Numerical value of the EC* command. The number is the allowable way: the IDE
    In `FindCommandByName` only compares the names of your key assignment
    (ide/keymapping.pp:4246 compares Relations[i].Name, and the hot
    translated as 'Build project/program' or 'SaveAll' - see
    keymapping.pp:3277/3340. About `FindIDECommand(number)` the same runs
    Command reliable (keymapping.pp:3873 closes in the cache).}
  TCmdEntry = record
    Name: string;
    ID: word;
  end;

const
  {The ec* commands that the server allows. They are exclusively
    Switches, views and construction/program commands without destructive
    Side effect on files. The list is from
    components/ideintf/idecommands.pas copied (names checked there);
    Nothing else is done, even if the IDE knew it.}
  ALLOWED_COMMANDS: array[0..25] of TCmdEntry = (
    (Name: 'ecBuild'; ID: ecBuild),
    (Name: 'ecCleanUpAndBuild'; ID: ecCleanUpAndBuild),
    (Name: 'ecRun'; ID: ecRun),
    (Name: 'ecRunWithDebugging'; ID: ecRunWithDebugging),
    (Name: 'ecRunWithoutDebugging'; ID: ecRunWithoutDebugging),
    (Name: 'ecPause'; ID: ecPause),
    (Name: 'ecStepInto'; ID: ecStepInto),
    (Name: 'ecStepOver'; ID: ecStepOver),
    (Name: 'ecStepOut'; ID: ecStepOut),
    (Name: 'ecStepToCursor'; ID: ecStepToCursor),
    (Name: 'ecRunToCursor'; ID: ecRunToCursor),
    (Name: 'ecStopProgram'; ID: ecStopProgram),
    (Name: 'ecToggleBreakPoint'; ID: ecToggleBreakPoint),
    (Name: 'ecToggleBreakPointEnabled'; ID: ecToggleBreakPointEnabled),
    (Name: 'ecSave'; ID: ecSave),
    (Name: 'ecSaveAll'; ID: ecSaveAll),
    (Name: 'ecSaveProject'; ID: ecSaveProject),
    (Name: 'ecFindDeclaration'; ID: ecFindDeclaration),
    (Name: 'ecFindIdentifierRefs'; ID: ecFindIdentifierRefs),
    (Name: 'ecFindBlockStart'; ID: ecFindBlockStart),
    (Name: 'ecFindBlockOtherEnd'; ID: ecFindBlockOtherEnd),
    (Name: 'ecGotoLineNumber'; ID: ecGotoLineNumber),
    (Name: 'ecViewUnitInfo'; ID: ecViewUnitInfo),
    (Name: 'ecViewUnitDependencies'; ID: ecViewUnitDependencies),
    (Name: 'ecViewJumpHistory'; ID: ecViewJumpHistory),
    (Name: 'ecNextEditor'; ID: ecNextEditor));
    {ecBuildFile and ecRunFile are deliberately missing: the IDE only knows them as
      Menu points without keys, and for this there are the tools
      build file and run without debugger (about DoBuildFile / DoRunFile).}

function CommandAllowed(const aName: string): Boolean;
var
  i: Integer;
begin
  for i := Low(ALLOWED_COMMANDS) to High(ALLOWED_COMMANDS) do
    if SameText(ALLOWED_COMMANDS[i].Name, aName) then Exit(True);
  Result := False;
end;

{The numerical value of the allowed command, '' name compared before.}
function AllowedCmdID(const aName: string; out aID: word): Boolean;
var
  i: Integer;
begin
  for i := Low(ALLOWED_COMMANDS) to High(ALLOWED_COMMANDS) do
    if SameText(ALLOWED_COMMANDS[i].Name, aName) then
    begin
      aID := ALLOWED_COMMANDS[i].ID;
      Exit(True);
    end;
  aID := 0;
  Result := False;
end;

function CommandListText: string;
var
  i: Integer;
begin
  Result := '';
  for i := Low(ALLOWED_COMMANDS) to High(ALLOWED_COMMANDS) do
  begin
    if Result <> '' then Result += ', ';
    Result += ALLOWED_COMMANDS[i].Name;
  end;
end;

{The numerical values of the return are for these names (FPC 3.2.2,
  packages/rtl-objpas/src/inc/system.uitypes.pp:208-219: mrNone=0, mrOk=1,
  mrCancel=2, mrAbort=3, mrRetry=4, mrIgnore=5, mrYes=6, mrNo=7, mrAll=8).}
function ModalName(aRes: TModalResult): string;
begin
  case aRes of
    mrNone: Result := 'mrNone: the IDE did not carry out the call';
    mrOk: Result := 'mrOk: the IDE carried out the call';
    mrCancel: Result := 'mrCancel: the IDE (or a dialog) cancelled the call';
    mrAbort: Result := 'mrAbort';
    mrRetry: Result := 'mrRetry';
    mrIgnore: Result := 'mrIgnore';
    mrYes: Result := 'mrYes';
    mrNo: Result := 'mrNo';
    mrAll: Result := 'mrAll';
    mrClose: Result := 'mrClose';
  else
    Result := 'other modal result';
  end;
end;

function ModalResultJSON(aCall: string; aRes: TModalResult): string;
var
  o: TJSONObject;
begin
  o := TJSONObject.Create;
  try
    o.Add('call', aCall);
    o.Add('modal_result', Integer(aRes));
    o.Add('meaning', ModalName(aRes));
    if (aRes = mrNone) or (aRes = mrCancel) or (aRes = mrAbort) then
      o.Add('note', 'the call did not go through - often the IDE asks the user '
        + 'in a dialog that the agent cannot answer');
    Result := o.FormatJSON;
  finally
    o.Free;
  end;
end;

{--- Base class: Body() in the IDE main thread ---}

type
  TProjBodyTool = class(TLMTool)
  private
    FArgs: TJSONObject;
    FRes: string;
    FErr: string;
    procedure RunBody;
  protected
    function Body(aArgs: TJSONObject; out aErr: string): string; virtual; abstract;
  public
    function Execute(aArgs: TJSONObject; out aErr: string): string; override;
  end;

function TProjBodyTool.Execute(aArgs: TJSONObject; out aErr: string): string;
begin
  FArgs := aArgs;
  FRes := '';
  FErr := '';
  if not RunOnMainThreadTimeout(@RunBody, ToolHandoffBudgetMs) then
  begin
    aErr := HandoffRefusalNote;
    Exit;
  end;
  aErr := FErr;
  Result := FRes;
end;

procedure TProjBodyTool.RunBody;
begin
  FRes := Body(FArgs, FErr);
end;

function ActiveProject(out aProj: TLazProject; out aErr: string): Boolean;
begin
  Result := False;
  aErr := '';
  aProj := nil;
  if (LazarusIDE = nil) or (LazarusIDE.ActiveProject = nil) then
  begin
    aErr := 'no project is open in the IDE';
    Exit;
  end;
  aProj := LazarusIDE.ActiveProject;
  Result := True;
end;

{Active Build mode: the entry from LazBuildModes, whose identifier
  ActiveBuildModeID corresponds.}
function ActiveBuildMode(aProj: TLazProject): TLazProjectBuildMode;
var
  modes: TLazProjectBuildModes;
  i: Integer;
  id: string;
begin
  Result := nil;
  if aProj = nil then Exit;
  modes := aProj.LazBuildModes;
  if modes = nil then Exit;
  id := aProj.ActiveBuildModeID;
  for i := 0 to modes.Count - 1 do
    if SameText(modes.BuildModes[i].Identifier, id) then Exit(modes.BuildModes[i]);
  if modes.Count > 0 then Result := modes.BuildModes[0];
end;

function EditorFileArg(aArgs: TJSONObject; out aFile: string; out aErr: string): Boolean;
begin
  Result := False;
  aErr := '';
  aFile := aArgs.Get('file', '');
  if aFile = '' then
  begin
    aErr := 'file is required (a file that is open in the IDE editor)';
    Exit;
  end;
  aFile := ExpandFileName(aFile);
  Result := True;
end;

{--- build_modes ---}

type
  TBuildModesTool = class(TProjBodyTool)
  public
    function WritesFor(aArgs: TJSONObject): Boolean; override;
    constructor Create;
    function Body(aArgs: TJSONObject; out aErr: string): string; override;
  end;

constructor TBuildModesTool.Create;
begin
  inherited Create('build_modes',
    'Lists the build modes of the open project (id, caption, compiler-option '
    + 'summary) and can switch the active one: {action:"list"} or '
    + '{action:"set", mode:"<id>", confirm:true}. Switching changes what the '
    + 'next build compiles.');
  Writing := False;  {only reads - the read-only switch of the settings always allows}
  ResultCharBudget := 6000;
  SetLength(Spec, 3);
  Spec[0].Name := 'action'; Spec[0].Typ := ptString; Spec[0].Required := False;
  Spec[0].Description := 'list (default) or set';
  Spec[1].Name := 'mode'; Spec[1].Typ := ptString; Spec[1].Required := False;
  Spec[1].Description := 'the build-mode id for action=set (see action=list)';
  Spec[2].Name := 'confirm'; Spec[2].Typ := ptBoolean; Spec[2].Required := False;
  Spec[2].Description := 'must be true for action=set';
end;

procedure ModeOptionsSummary(aMode: TLazProjectBuildMode; o: TJSONObject);
var
  co: TLazCompilerOptions;
begin
  if aMode = nil then Exit;
  co := aMode.LazCompilerOptions;
  if co = nil then Exit;
  o.Add('target_filename', co.TargetFilename);
  o.Add('target_cpu', co.TargetCPU);
  o.Add('target_os', co.TargetOS);
  o.Add('custom_options', co.CustomOptions);
  o.Add('unit_output_dir', co.UnitOutputDirectory);
  o.Add('range_checks', co.RangeChecks);
  o.Add('generate_debug_info', co.GenerateDebugInfo);
  o.Add('debug_info_type', DbgInfoTypeName(co.DebugInfoType));
  o.Add('external_debug_info', co.UseExternalDbgSyms);
end;

function TBuildModesTool.WritesFor(aArgs: TJSONObject): Boolean;
begin
  {"list" and "get" do not change anything, "set" changes the project.}
  Result := aArgs.Get('action', '') = 'set';
end;

function TBuildModesTool.Body(aArgs: TJSONObject; out aErr: string): string;
var
  proj: TLazProject;
  modes: TLazProjectBuildModes;
  action, want: string;
  i, idx: Integer;
  o: TJSONObject;
  arr: TJSONArray;
  one: TJSONObject;
  found: Boolean;
begin
  aErr := '';
  if not ActiveProject(proj, aErr) then Exit;
  action := LowerCase(Trim(aArgs.Get('action', 'list')));
  if (action <> 'list') and (action <> 'set') then
  begin
    aErr := 'action must be "list" or "set", not: ' + action;
    Exit;
  end;
  modes := proj.LazBuildModes;
  if modes = nil then
  begin
    aErr := 'the project has no build-mode list';
    Exit;
  end;
  if action = 'set' then
  begin
    if not aArgs.Get('confirm', False) then
      Exit('refused: switching the build mode changes the next build; pass confirm=true');
    want := Trim(aArgs.Get('mode', ''));
    if want = '' then
      Exit('mode is required for action=set (see action=list)');
    idx := -1;
    for i := 0 to modes.Count - 1 do
      if SameText(modes.BuildModes[i].Identifier, want) then
      begin
        idx := i;
        Break;
      end;
    if idx < 0 then
    begin
      aErr := 'unknown build mode: ' + want;
      Exit;
    end;
    proj.ActiveBuildModeID := modes.BuildModes[idx].Identifier;
    o := TJSONObject.Create;
    try
      o.Add('active_build_mode', proj.ActiveBuildModeID);
      Result := o.FormatJSON;
    finally
      o.Free;
    end;
    Exit;
  end;
  o := TJSONObject.Create;
  arr := TJSONArray.Create;
  try
    found := False;
    for i := 0 to modes.Count - 1 do
    begin
      one := TJSONObject.Create;
      one.Add('id', modes.BuildModes[i].Identifier);
      one.Add('caption', modes.BuildModes[i].GetCaption);
      if SameText(modes.BuildModes[i].Identifier, proj.ActiveBuildModeID) then
      begin
        one.Add('active', True);
        found := True;
      end;
      ModeOptionsSummary(modes.BuildModes[i], one);
      arr.Add(one);
    end;
    o.Add('active_build_mode', proj.ActiveBuildModeID);
    if not found then o.Add('note', 'the active build mode is not in the list');
    o.Add('modes', arr);
    Result := o.FormatJSON;
  finally
    o.Free;
  end;
end;

{--- project_options ---}

type
  TProjectOptionsTool = class(TProjBodyTool)
  public
    function WritesFor(aArgs: TJSONObject): Boolean; override;
    constructor Create;
    function Body(aArgs: TJSONObject; out aErr: string): string; override;
  end;

constructor TProjectOptionsTool.Create;
begin
  inherited Create('project_options',
    'Reads or changes the compiler options of the active build mode. '
    + '{action:"get"} answers the option keys below; {action:"set", options:{...}, '
    + 'confirm:true} changes them. Keys: target_filename, custom_options, '
    + 'unit_output_dir, unit_search_paths, include_paths, src_paths, compiler_path, '
    + 'target_cpu, target_os, optimization_level, generate_debug_info, '
    + 'debug_info_type (auto, stabs, dwarf2, dwarf2_set, dwarf3), '
    + 'external_debug_info, '
    + 'range_checks, io_checks, overflow_checks, stack_checks. The project stays '
    + 'unsaved: use save_all or the IDE to write the .lpi.');
  Writing := False;  {only reads - the read-only switch of the settings always allows}
  ResultCharBudget := 6000;
  SetLength(Spec, 3);
  Spec[0].Name := 'action'; Spec[0].Typ := ptString; Spec[0].Required := False;
  Spec[0].Description := 'get (default) or set';
  Spec[1].Name := 'options'; Spec[1].Typ := ptObject; Spec[1].Required := False;
  Spec[1].Description := 'JSON object with the keys to change, for action=set';
  Spec[2].Name := 'confirm'; Spec[2].Typ := ptBoolean; Spec[2].Required := False;
  Spec[2].Description := 'must be true for action=set';
end;

{The values from the argument structure into the types of compiler options.
  A number as text ('true' for a switch) is accepted because
  Model answers Numbers and switches like to provide as text.}
function DataStr(aData: TJSONData): string;
begin
  if aData = nil then Exit('');
  case aData.JSONType of
    jtString: Result := aData.AsString;
    jtNumber: Result := FloatToStr(aData.AsFloat);
    jtBoolean: Result := LowerCase(BoolToStr(aData.AsBoolean, True));
    jtNull: Result := '';
  else
    Result := aData.AsJSON;
  end;
end;

function DataBool(aData: TJSONData): Boolean;
var
  s: string;
begin
  if aData = nil then Exit(False);
  case aData.JSONType of
    jtBoolean: Exit(aData.AsBoolean);
    jtNumber: Exit(aData.AsFloat <> 0);
    jtString:
      begin
        s := LowerCase(Trim(aData.AsString));
        Exit((s = 'true') or (s = 'yes') or (s = 'on') or (s = '1'));
      end;
  else
    Exit(False);
  end;
end;

const
  {The usual macro names asked for in the answer.}
  MacroNames: array[0..5] of string = ('TargetOS', 'TargetCPU', 'LCLWidgetType',
    'BuildMode', 'NoDebugInfo', 'DebugInfo');

function OptionsGetJSON(co: TLazCompilerOptions; aBuildMode: string): string;
var
  o: TJSONObject;
  arr: TJSONArray;
  one: TJSONObject;
  i: Integer;
  bm: TLazBuildMacro;
begin
  o := TJSONObject.Create;
  try
    o.Add('build_mode', aBuildMode);
    o.Add('target_filename', co.TargetFilename);
    o.Add('custom_options', co.CustomOptions);
    o.Add('unit_output_dir', co.UnitOutputDirectory);
    o.Add('unit_search_paths', co.OtherUnitFiles);
    o.Add('include_paths', co.IncludePath);
    o.Add('src_paths', co.SrcPath);
    o.Add('compiler_path', co.CompilerPath);
    o.Add('target_cpu', co.TargetCPU);
    o.Add('target_os', co.TargetOS);
    o.Add('optimization_level', co.OptimizationLevel);
    o.Add('generate_debug_info', co.GenerateDebugInfo);
    o.Add('debug_info_type', DbgInfoTypeName(co.DebugInfoType));
    o.Add('external_debug_info', co.UseExternalDbgSyms);
    o.Add('range_checks', co.RangeChecks);
    o.Add('io_checks', co.IOChecks);
    o.Add('overflow_checks', co.OverflowChecks);
    o.Add('stack_checks', co.StackChecks);
    {The list of construction macros is not public in the interface
      readable (TLazBuildMacros.GetItems is protected), but a macro
      Get on the name. The names are mentioned by the IDE in the project inspector; here
      The caller can provide them.}
    if co.BuildMacros <> nil then
    begin
      arr := TJSONArray.Create;
      for i := 0 to High(MacroNames) do
      begin
        bm := co.BuildMacros.VarWithIdentifier(MacroNames[i]);
        if bm = nil then Continue;
        one := TJSONObject.Create;
        one.Add('identifier', bm.Identifier);
        one.Add('description', bm.Description);
        if (bm.Values <> nil) and (bm.Values.Count > 0) then
          one.Add('values', String(bm.Values.CommaText));
        arr.Add(one);
      end;
      if arr.Count > 0 then o.Add('build_macros', arr) else arr.Free;
    end;
    Result := o.FormatJSON;
  finally
    o.Free;
  end;
end;

{Put a lockchair. aKnown False => the locksmith does not exist.}
function OptionsSetOne(co: TLazCompilerOptions; const aKey: string;
  aData: TJSONData; out aErr: string): Boolean;
var
  dt: TCompilerDbgSymbolType;
begin
  Result := True;
  aErr := '';
  if SameText(aKey, 'target_filename') then
    co.TargetFilename := DataStr(aData)
  else if SameText(aKey, 'custom_options') then
    co.CustomOptions := DataStr(aData)
  else if SameText(aKey, 'unit_output_dir') then
    co.UnitOutputDirectory := DataStr(aData)
  else if SameText(aKey, 'unit_search_paths') then
    co.OtherUnitFiles := DataStr(aData)
  else if SameText(aKey, 'include_paths') then
    co.IncludePath := DataStr(aData)
  else if SameText(aKey, 'src_paths') then
    co.SrcPath := DataStr(aData)
  else if SameText(aKey, 'compiler_path') then
    co.CompilerPath := DataStr(aData)
  else if SameText(aKey, 'target_cpu') then
    co.TargetCPU := DataStr(aData)
  else if SameText(aKey, 'target_os') then
    co.TargetOS := DataStr(aData)
  else if SameText(aKey, 'optimization_level') then
  begin
    if aData.JSONType <> jtNumber then
    begin
      aErr := 'optimization_level must be a number (0..3)';
      Exit(False);
    end;
    co.OptimizationLevel := aData.AsInteger;
  end
  else if SameText(aKey, 'generate_debug_info') then
    co.GenerateDebugInfo := DataBool(aData)
  else if SameText(aKey, 'external_debug_info') then
    co.UseExternalDbgSyms := DataBool(aData)
  else if SameText(aKey, 'debug_info_type') then
  begin
    if not DbgInfoTypeFromName(DataStr(aData), dt) then
    begin
      aErr := 'debug_info_type must be one of auto, stabs, dwarf2, dwarf2_set, '
        + 'dwarf3';
      Exit(False);
    end;
    co.DebugInfoType := dt;
  end
  else if SameText(aKey, 'range_checks') then
    co.RangeChecks := DataBool(aData)
  else if SameText(aKey, 'io_checks') then
    co.IOChecks := DataBool(aData)
  else if SameText(aKey, 'overflow_checks') then
    co.OverflowChecks := DataBool(aData)
  else if SameText(aKey, 'stack_checks') then
    co.StackChecks := DataBool(aData)
  else
    Result := False;
  if Result then
    co.Modified := True;
end;

function TProjectOptionsTool.WritesFor(aArgs: TJSONObject): Boolean;
begin
  {"list" and "get" do not change anything, "set" changes the project.}
  Result := aArgs.Get('action', '') = 'set';
end;

function TProjectOptionsTool.Body(aArgs: TJSONObject; out aErr: string): string;
var
  proj: TLazProject;
  bm: TLazProjectBuildMode;
  co: TLazCompilerOptions;
  action: string;
  o: TJSONObject;
  i: Integer;
  key: string;
  changed: TJSONArray;
  ok: Boolean;
  dv: TJSONData;
  jerr: string;
begin
  aErr := '';
  if not ActiveProject(proj, aErr) then Exit;
  bm := ActiveBuildMode(proj);
  if (bm = nil) or (bm.LazCompilerOptions = nil) then
  begin
    aErr := 'the active build mode has no compiler options';
    Exit;
  end;
  co := bm.LazCompilerOptions;
  action := LowerCase(Trim(aArgs.Get('action', 'get')));
  if (action <> 'get') and (action <> 'set') then
  begin
    aErr := 'action must be "get" or "set", not: ' + action;
    Exit;
  end;
  if action = 'get' then
    Exit(OptionsGetJSON(co, bm.Identifier));

  if not aArgs.Get('confirm', False) then
    Exit('refused: changing compiler options affects the next build; pass confirm=true');
  dv := aArgs.Find('options');
  if (dv = nil) or (dv.JSONType <> jtObject) then
    Exit('options must be a JSON object, for example {"range_checks":false}');
  o := TJSONObject(dv);
  changed := TJSONArray.Create;
  try
    for i := 0 to o.Count - 1 do
    begin
      key := o.Names[i];
      if not OptionsSetOne(co, key, o.Items[i], aErr) then
      begin
        changed.Free;
        if aErr = '' then
          aErr := 'unknown option key: ' + key + ' (see project_options with action=get)';
        changed := nil;
        Exit;
      end;
      changed.Add(key);
    end;
  except
    on E: Exception do
    begin
      changed.Free;
      aErr := 'the IDE refused the option change: ' + E.Message;
      Exit;
    end;
  end;
  Result := OptionsGetJSON(co, bm.Identifier);
  {Attach the list of modified locks: for this purpose, rewrite the text.}
  ok := True;
  if ok then
  begin
    jerr := '';
  dv := ParseJSONDataSafe(Result, jerr);
    if (dv <> nil) and (dv.JSONType = jtObject) then
    begin
      TJSONObject(dv).Add('changed', changed);
      TJSONObject(dv).Add('note', 'the options are set in the IDE session; '
        + 'the project file (.lpi) is not written by this call');
      Result := TJSONObject(dv).FormatJSON;
      dv.Free;
    end
    else
      changed.Free;
  end;
end;

{--- build_file ---}

type
  TBuildFileTool = class(TProjBodyTool)
  public
    constructor Create;
    function Body(aArgs: TJSONObject; out aErr: string): string; override;
  end;

constructor TBuildFileTool.Create;
begin
  inherited Create('build_file',
    'Compiles one file through the IDE ("Build | Build File"), file empty uses '
    + 'the file in the active editor. Answers the modal result; read the result '
    + 'of the compile with build_messages.');
  ResultCharBudget := 2000;
  SetLength(Spec, 1);
  Spec[0].Name := 'file'; Spec[0].Typ := ptString; Spec[0].Required := False;
  Spec[0].Description := 'the file to compile; empty = the active editor file';
end;

function TBuildFileTool.Body(aArgs: TJSONObject; out aErr: string): string;
var
  fn: string;
begin
  aErr := '';
  fn := Trim(aArgs.Get('file', ''));
  if (fn <> '') and not FileExistsUTF8(ExpandFileName(fn)) then
    Exit('file not found: ' + fn);
  Exit(ModalResultJSON('DoBuildFile', LazarusIDE.DoBuildFile(True, fn)));
end;

{A console program needs a terminal window. The IDE looks for one on its own:
  it takes $TERM ('xterm-256color' in a plain shell) and looks for a file with
  exactly that name in PATH, then hangs its own options behind it
  (ide/packages/ideproject/runparamoptions.pas:121). The process layer has a
  second way: it tries x-terminal-emulator, xterm, aterm, wterm, rxvt and
  xfce4-terminal, and konsole only when DESKTOP_SESSION mentions kde
  (components/debuggerintf/fcl-proc331/unix_process.inc:153-186). A KDE under
  Wayland brings 'plasma.desktop' there, so konsole is passed by on a KDE
  desktop too and the layer raises 'Could not detect X-Terminal program'
  (:34). The call then stands in the IDE and waits for an answer that an agent
  cannot give: it gets the text of the missing program instead.}

function ConsoleLauncherAnswer(const aHow: string): string;
var
  term, bin: string;
begin
  term := GetEnvironmentVariable('TERM');
  if term = '' then term := 'xterm';
  bin := FileSearchUTF8(term, GetEnvironmentVariable('PATH'), False);
  Result := 'run_without_debugger stopped: the IDE has no terminal program for a'
    + ' console window, and ' + aHow + '. $TERM is "' + term + '"';
  if bin = '' then
    Result += ' and PATH holds no program of that name'
  else
    Result += ', the file behind it is ' + bin;
  Result += '. The process layer does not know the name either; it tries'
    + ' x-terminal-emulator, xterm, aterm, wterm, rxvt and xfce4-terminal, and'
    + ' konsole only when DESKTOP_SESSION mentions kde'
    + ' (unix_process.inc:153-186). Two ways out: read the output yourself with'
    + ' run_program on the built file, or name a terminal in the IDE under'
    + ' Project Options > Run Parameters > Launching application, for example'
    + ' konsole -T "Lazarus Run Output" -e $(LazarusDir)/tools/runwait.sh'
    + ' $(TargetCmdLine). A program started under the debugger needs no such'
    + ' window here: debug_run hands the IDE a console of its own.';
end;

{--- run_without_debugger ---}

type
  TRunFileTool = class(TProjBodyTool)
  public
    constructor Create;
    function Body(aArgs: TJSONObject; out aErr: string): string; override;
  end;

constructor TRunFileTool.Create;
begin
  inherited Create('run_without_debugger',
    'Runs the built program through the IDE without the debugger (Run | Run '
    + 'without debugging). file empty uses the active editor file. For a test '
    + 'binary with output use run_program instead: the IDE starts the program '
    + 'in its own window and the output does not come back here.');
  ResultCharBudget := 2000;
  SetLength(Spec, 1);
  Spec[0].Name := 'file'; Spec[0].Typ := ptString; Spec[0].Required := False;
  Spec[0].Description := 'the program to run; empty = the active editor file';
end;

function TRunFileTool.Body(aArgs: TJSONObject; out aErr: string): string;
var
  fn: string;
  o: TJSONObject;
  cmd: TIDECommand;
  res: TModalResult;
begin
  aErr := '';
  fn := Trim(aArgs.Get('file', ''));
  if (fn <> '') and not FileExistsUTF8(ExpandFileName(fn)) then
    Exit('file not found: ' + fn);
  try
    res := LazarusIDE.DoRunFile(fn);
  except
    on e: Exception do
      if Pos('X-Terminal', e.Message) > 0 then
        Exit(ConsoleLauncherAnswer('DoRunFile raised it'))
      else
        raise;
  end;
  if res = mrOk then
    Exit(ModalResultJSON('DoRunFile', res));
  {DoRunFile silently breaks off if the IDE run command does not resolve
    laesst: The standard is '$MakeExe($(EdFile))' (ide/buildfiledlg.pas:106),
    and main.pp:8405 leaves the function with mrCancel when GlobalMacroList
    cannot replace the command or if the target program does not start
    can be measured on 2026-11-14 with project1.lpr as source AND as
    program file, without any backlog message of the IDE. The button 'Start without
    Debugger' (ecRunWithoutDebugging) runs against it and has the test
    Program rebuilt and launched. So: first the order of the IDE, then the
    button — and clearly say that the button starts the project, not the
    named file.}
  cmd := nil;
  if IDECommandList <> nil then
    cmd := IDECommandList.FindIDECommand(ecRunWithoutDebugging);
  if cmd = nil then
    Exit(ModalResultJSON('DoRunFile', res));
  o := TJSONObject.Create;
  try
    o.Add('call', 'DoRunFile');
    o.Add('modal_result', Integer(res));
    o.Add('meaning', ModalName(res));
    o.Add('file', fn);
    cmd.DoOnUpdate;
    o.Add('fallback_command', 'ecRunWithoutDebugging');
    o.Add('fallback_name', cmd.GetCategoryAndName);
    o.Add('fallback_enabled', cmd.Enabled);
    if cmd.Enabled then
    begin
      try
        cmd.Execute(nil);
      except
        on e: Exception do
          if Pos('X-Terminal', e.Message) > 0 then
            Exit(ConsoleLauncherAnswer('the button "Run without debugging" raised it'))
          else
            raise;
      end;
      o.Add('fallback_executed', True);
    end else
      o.Add('fallback_executed', False);
    o.Add('note', 'DoRunFile did not run "' + fn + '" (the IDE run command of the '
      + 'file could not be used). The fallback is the button "Run | Run without '
      + 'debugging": it starts the current build target of the OPEN project, not '
      + 'necessarily the file you named. For a program whose output you want to '
      + 'read, use run_program with the built executable.');
    Result := o.FormatJSON;
  finally
    o.Free;
  end;
end;

{--- editor_close / editor_revert ---}

type
  TEditorCloseTool = class(TProjBodyTool)
  public
    constructor Create;
    function Body(aArgs: TJSONObject; out aErr: string): string; override;
  end;

constructor TEditorCloseTool.Create;
begin
  inherited Create('editor_close',
    'Closes the editor of a file (IDE: File | Close). An editor with unsaved '
    + 'changes is refused: save_file writes them, editor_revert throws them away, '
    + 'discard_changes=true closes without asking and loses them.');
  ResultCharBudget := 2000;
  SetLength(Spec, 2);
  Spec[0].Name := 'file'; Spec[0].Typ := ptString; Spec[0].Required := True;
  Spec[0].Description := 'the file whose editor should close';
  Spec[1].Name := 'discard_changes'; Spec[1].Typ := ptBoolean;
  Spec[1].Required := False;
  Spec[1].Description := 'close even though the editor holds unsaved changes: '
    + 'they are lost, and the IDE is not asked';
end;

function TEditorCloseTool.Body(aArgs: TJSONObject; out aErr: string): string;
var
  fn: string;
  idx: Integer;
begin
  aErr := '';
  if not EditorFileArg(aArgs, fn, aErr) then Exit;
  idx := IdeApi.EditorIndexOfFile(fn);
  if idx < 0 then
    Exit('the file is not open in an editor: ' + fn);
  {Without this request, the IDE is modal ("save changes?") and
    An agent cannot answer the window.}
  if IdeApi.EditorModified(idx) and not aArgs.Get('discard_changes', False) then
    Exit('refused: the editor of ' + fn + ' holds changes that are not on the '
      + 'disk. save_file writes them, editor_revert throws them away; '
      + 'discard_changes=true closes the editor and loses them, without asking.');
  if LazarusIDE.DoCloseEditorFile(fn, [cfQuiet]) <> mrOK then
    Exit('the IDE would not close the editor of ' + fn);
  Result := 'closed: ' + fn;
  if IdeApi.EditorModified(idx) then
    Result := Result + ' (discard_changes: its unsaved text is gone)';
end;

type
  TEditorRevertTool = class(TProjBodyTool)
  public
    constructor Create;
    function Body(aArgs: TJSONObject; out aErr: string): string; override;
  end;

constructor TEditorRevertTool.Create;
begin
  inherited Create('editor_revert',
    'Throws away the unsaved changes of one editor and reloads the file from '
    + 'disk (IDE: File | Revert). Refused in read-only mode and needs confirm=true: '
    + 'the changes are gone.');
  ResultCharBudget := 2000;
  SetLength(Spec, 2);
  Spec[0].Name := 'file'; Spec[0].Typ := ptString; Spec[0].Required := True;
  Spec[0].Description := 'the file to reload in the editor';
  Spec[1].Name := 'confirm'; Spec[1].Typ := ptBoolean; Spec[1].Required := True;
  Spec[1].Description := 'must be true: unsaved changes are lost';
end;

function TEditorRevertTool.Body(aArgs: TJSONObject; out aErr: string): string;
var
  fn: string;
begin
  aErr := '';
  if not aArgs.Get('confirm', False) then
    Exit('refused: editor_revert throws away unsaved changes; pass confirm=true');
  if not EditorFileArg(aArgs, fn, aErr) then Exit;
  if IdeApi.EditorIndexOfFile(fn) < 0 then
    Exit('the file is not open in an editor: ' + fn);
  Exit(ModalResultJSON('DoRevertEditorFile', LazarusIDE.DoRevertEditorFile(fn)));
end;

{--- open_identifier ---}

type
  TOpenIdentifierTool = class(TProjBodyTool)
  public
    constructor Create;
    function Body(aArgs: TJSONObject; out aErr: string): string; override;
  end;

constructor TOpenIdentifierTool.Create;
begin
  inherited Create('open_identifier',
    'Opens a file in the IDE editor and jumps to an identifier in it (IDE: '
    + 'Jump to identifier). Use it to show the user what you are talking about.');
  Writing := False;  {only reads - the read-only switch of the settings always allows}
  ResultCharBudget := 2000;
  SetLength(Spec, 2);
  Spec[0].Name := 'file'; Spec[0].Typ := ptString; Spec[0].Required := True;
  Spec[0].Description := 'the source file to open';
  Spec[1].Name := 'identifier'; Spec[1].Typ := ptString; Spec[1].Required := True;
  Spec[1].Description := 'the identifier to jump to';
end;

function TOpenIdentifierTool.Body(aArgs: TJSONObject; out aErr: string): string;
var
  fn, ident: string;
begin
  aErr := '';
  if not EditorFileArg(aArgs, fn, aErr) then Exit;
  ident := Trim(aArgs.Get('identifier', ''));
  if ident = '' then Exit('identifier is required');
  if not FileExistsUTF8(fn) then Exit('file not found: ' + fn);
  Exit(ModalResultJSON('DoOpenFileAndJumpToIdentifier',
    LazarusIDE.DoOpenFileAndJumpToIdentifier(fn, ident, -1, -1, [])));
end;

{--- ide_command ---}

type
  TIDECommandTool = class(TProjBodyTool)
  public
    constructor Create;
    function Body(aArgs: TJSONObject; out aErr: string): string; override;
  end;

constructor TIDECommandTool.Create;
begin
  inherited Create('ide_command',
    'Runs one IDE command by name through the IDE command list. Only the '
    + 'commands on the allowlist are accepted (build/run/debug steps, '
    + 'breakpoint toggle, save, jump and view commands) - everything else is '
    + 'refused, because a command could open a modal dialog the agent cannot '
    + 'answer. Answers {name, enabled, executed}.');
  ResultCharBudget := 3000;
  SetLength(Spec, 1);
  Spec[0].Name := 'name'; Spec[0].Typ := ptString; Spec[0].Required := True;
  Spec[0].Description := 'the command id, for example ecBuild or ecToggleBreakPoint';
end;

function TIDECommandTool.Body(aArgs: TJSONObject; out aErr: string): string;
var
  cmdname: string;
  cmd: TIDECommand;
  cmdid: word;
  via: string;
  o: TJSONObject;
begin
  aErr := '';
  cmdname := Trim(aArgs.Get('name', ''));
  if cmdname = '' then Exit('name is required');
  if not AllowedCmdID(cmdname, cmdid) then
    Exit('command not allowed: ' + cmdname + ' - allowed: ' + CommandListText);
  if IDECommandList = nil then
    Exit('the IDE command list is not ready');
  {The allowed path is the number. The name search remains as an additional offer
    The name is the name of the person, but the name is the name of the person.}
  cmd := IDECommandList.FindIDECommand(cmdid);
  via := 'command_id';
  if cmd = nil then
  begin
    cmd := IDECommandList.FindCommandByName(cmdname);
    via := 'command_name';
  end;
  if cmd = nil then
    Exit('the IDE has no command ' + cmdname + ' in its key map - '
      + 'it is not reachable from outside the menus');
  o := TJSONObject.Create;
  try
    o.Add('name', cmdname);
    o.Add('command', cmd.GetCategoryAndName);
    o.Add('found_by', via);
    cmd.DoOnUpdate;
    o.Add('enabled', cmd.Enabled);
    if not cmd.Enabled then
    begin
      o.Add('executed', False);
      o.Add('note', 'the IDE has the command disabled right now (it is greyed out)');
      Exit(o.FormatJSON);
    end;
    cmd.Execute(nil);
    o.Add('executed', True);
    Result := o.FormatJSON;
  finally
    o.Free;
  end;
end;

procedure RegisterProjTools(aReg: TLMToolRegistry);
begin
  aReg.Add(TBuildModesTool.Create);
  aReg.Add(TProjectOptionsTool.Create);
  aReg.Add(TBuildFileTool.Create);
  aReg.Add(TRunFileTool.Create);
  aReg.Add(TEditorCloseTool.Create);
  aReg.Add(TEditorRevertTool.Create);
  aReg.Add(TOpenIdentifierTool.Create);
  aReg.Add(TIDECommandTool.Create);
end;

end.
