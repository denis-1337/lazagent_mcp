{ SPDX-License-Identifier: Apache-2.0 }
{lazagent_mcp – lm.tools.ide (level 4)
  IDE tools for the agent: project info, reading/writing the editor, build with
  compiler messages, debugger. Calls go only through lm.ideapi (adapter capsule).

  Important: the agent loop runs in a worker thread; all IDE accesses are
  mirrored into the main thread through the main-thread queue.}
unit lm.tools.ide;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpjson, SyncObjs,
  lm.tools, lm.jsonrpc, lm.ideapi, lm.maintread, lm.procutil, lm.tools.fs,
  lm.tools.fsread, lm.roots;

procedure RegisterIdeTools(aReg: TLMToolRegistry);

{Total number of editor acquisitions of write file/edit file and thereof
  They were in the main IDE thread.}
function EditorWriteTotalCount: Integer;
function EditorWriteMainThreadCount: Integer;

{Number of buffer reloads after plate writing of the core:
  overall, of which in the IDE main thread, of which successfully completed.}
function BufferRefreshTotalCount: Integer;
function BufferRefreshMainThreadCount: Integer;
function BufferRefreshDoneCount: Integer;

{The buffer level from the moment of writing: was the file at all
  in the buffer of the IDE, it had its own unstored changes, and was
  reload successful.}
procedure BufferRefreshState(aList: TStrings);

implementation

uses
  lm.log, lm.textscan, lm.projectpaths, lm.projops, lm.dbg,
  FormEditingIntf, ComponentEditors, PropEdits, TypInfo, Variants,
  StdCtrls, ExtCtrls,
  {Forms brings screen and application - the windows of the IDE only looks like this. Attention:
    LCLType must not here explain TCriticalSection as PtrUInt
    (lcl/lcltype.pp:70) and destroys the SyncObjs class further down in
    this unit.}
  Forms, Controls, System.UITypes, IDECommands;

var
  {The editor takeover counts its runs and of it the main thread.}
  _EditorWriteTotal: Integer = 0;
  _EditorWriteInMain: Integer = 0;
  _RefreshSeen: Boolean = False;
  _RefreshHadBuffer: Boolean = False;
  _RefreshWasModified: Boolean = False;
  _RefreshDoneFlag: Boolean = False;
  _BufferRefreshTotal: Integer = 0;
  _BufferRefreshInMain: Integer = 0;
  _BufferRefreshDone: Integer = 0;

{A path argument as the model writes it: '~' and '~/...' at the beginning
  are for the home directory. Without resolution, the IDE searches for a
  File with a tilde in the name and finds nothing.}
function PathArg(aArgs: TJSONObject; const aName: string): string;
begin
  Result := ExpandUserHome(aArgs.Get(aName, ''));
end;

type
  {Base class: executes Body() synchronously in the main thread.}
  TMainTool = class(TLMTool)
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

function TMainTool.Execute(aArgs: TJSONObject; out aErr: string): string;
begin
  FArgs := aArgs;
  FRes := '';
  FErr := '';
  {Findings ID-01 and MR-01: the transfer can be discarded (the IDE)
    closes). Reporting an empty result as success would be half a step
    in the session file - so a clear rejection to the run.}
  if not RunOnMainThreadTimeout(@RunBody, ToolHandoffBudgetMs) then
  begin
    aErr := HandoffRefusalNote;
    Exit;
  end;
  aErr := FErr;
  Result := FRes;
end;

procedure TMainTool.RunBody;
begin
  FRes := Body(FArgs, FErr);
end;

{--- project_info ---}

type
  TProjectInfoTool = class(TMainTool)
  public
    constructor Create;
    function Body(aArgs: TJSONObject; out aErr: string): string; override;
  end;

constructor TProjectInfoTool.Create;
begin
  inherited Create('project_info',
    'Returns the active Lazarus project: name, filename, units (with main-unit '
    + 'flag and whether the file exists on this machine), search paths as the '
    + 'folders this project really searches here (a path written as a Lazarus '
    + 'macro, for instance $(ProjOutDir), is resolved; an entry with no folder '
    + 'here is named in search_path_problems), and IDE version.');
  Writing := False;  {only reads - the read-only switch of the settings always allows}
  Spec := [];
end;

function TProjectInfoTool.Body(aArgs: TJSONObject; out aErr: string): string;
var
  api: TLMIdeApi;
  o: TJSONObject;
  units, paths, probs: TJSONArray;
  i, j: Integer;
  uo, po: TJSONObject;
  plist, skip: TStringList;
  files, bufOnly, unres: TStringList;
  unitPath, full: string;
  tgt: string;
begin
  aErr := '';
  api := IdeApi;
  if not api.Available then
    Exit('IDE not available (no project open yet?)');
  if not api.HasActiveProject then
    Exit('no project is open in this IDE right now - the empty name, the empty '
      + 'units and the empty search paths are not an unsaved project, they are '
      + 'the absence of one. Open a project with open_project (the .lpi file) or '
      + 'make one in the IDE. Without a project you can still work on the '
      + 'platter (read_file, write_file, run_program) and look at the windows of '
      + 'the IDE (ide_windows).');
  o := TJSONObject.Create;
  try
    o.Add('ide_version', api.IdeVersion);
    o.Add('name', api.ActiveProjectName);
    o.Add('project_file', api.ActiveProjectFile);
    units := TJSONArray.Create;
    {A never-saved project has no project file and therefore no own directory;
      its entries are relative carrier names ('unit1.pas'), and the IDE's
      working directory is rarely where the files actually are. The same
      resolution used by find_usages and hover_info applies here too: without
      it, 'exists' for such an entry is always false, and the model follows a
      trail whose file is long gone - just not on disk.}
    files := TStringList.Create;
    bufOnly := TStringList.Create;
    unres := TStringList.Create;
    try
      CollectSearchFilesEx(files, bufOnly, unres, nil, nil);
      for i := 0 to api.ActiveProjectUnitCount - 1 do
      begin
        unitPath := api.ActiveProjectUnitName(i);
        full := '';
        for j := 0 to files.Count - 1 do
          if SameText(files[j], unitPath) then begin full := files[j]; Break; end;
        if (full = '') and (ExtractFileDir(unitPath) = '') then
          for j := 0 to files.Count - 1 do
            if SameUnitBaseName(files[j], unitPath) then
            begin full := files[j]; Break; end;
        uo := TJSONObject.Create;
        uo.Add('filename', unitPath);
        uo.Add('is_main', api.ActiveProjectUnitIsMain(i));
        if (full <> '') and not SameText(full, unitPath) then
          uo.Add('resolved', full);
        if full <> '' then
          uo.Add('exists', FileExists(full))
        else
          uo.Add('exists', FileExists(unitPath));
        if bufOnly.IndexOf(unitPath) >= 0 then
          uo.Add('in_ide_buffer_only', True);
        {Not every registered file is on this computer: a project,
          which was created on another machine, holds entries as
          C:/lazarus/fpc/... and attach it to the project folder. Without this
          Flag chases the model of a trail that does not exist here.}
        units.Add(uo);
      end;
      o.Add('units', units);
      if unres.Count > 0 then
      begin
        probs := TJSONArray.Create;
        for i := 0 to unres.Count - 1 do
          probs.Add(unres[i]);
        o.Add('units_not_found', probs);
      end;
    finally
      files.Free; bufOnly.Free; unres.Free;
    end;
    paths := TJSONArray.Create;
    probs := TJSONArray.Create;
    {The search paths of the project as the folders that really make this IDE
      searches: the IDE locates its own macros ($(ProjOutDir),
      $(ProjectDir), $(LazarusDir)) — just as when building — and resolves
      relative entries against the project directory. Anything that does not
      resolve here becomes a search-path problem again (the project file
      knows it). Each entry is written in its own way. Previously the raw list
      from the project file was used, and the question was whether a directory
      with exactly this text existed in the IDE's working directory: a
      $(ProjOutDir) was therefore always wrong, and a relative entry depended
      on the start directory.}
    plist := TStringList.Create;
    skip := TStringList.Create;
    try
      api.ProjectSearchPaths(plist, skip);
      for i := 0 to plist.Count - 1 do
      begin
        po := TJSONObject.Create;
        po.Add('path', plist[i]);
        po.Add('exists', True);
        paths.Add(po);
      end;
      for i := 0 to skip.Count - 1 do
        probs.Add(skip[i]);
    finally
      plist.Free;
      skip.Free;
    end;
    o.Add('search_paths', paths);
    if probs.Count > 0 then
      o.Add('search_path_problems', probs);
    tgt := api.TargetExecutable;
    if tgt <> '' then o.Add('target_executable', tgt);
    if api.ActiveProjectFile = '' then
      o.Add('data_note', 'this project has no file on disk: it was never saved, '
        + 'so it knows no folder of its own and its units stand under bare '
        + 'names. "resolved" says which file each name was found as, '
        + '"in_ide_buffer_only" marks a unit that exists only as text in the '
        + 'IDE, and units_not_found names the entries that lead nowhere here. '
        + 'Save it (File > Save As) to make every entry a plain disk path.');
    Result := o.FormatJSON;
  finally
    o.Free;
  end;
end;

{--- editor_list ---}

type
  TEditorListTool = class(TMainTool)
  public
    constructor Create;
    function Body(aArgs: TJSONObject; out aErr: string): string; override;
  end;

constructor TEditorListTool.Create;
begin
  inherited Create('editor_list',
    'Lists all open editor tabs in the IDE with index, filename and modified flag.');
  Writing := False;  {only reads - the read-only switch of the settings always allows}
  Spec := [];
end;

function TEditorListTool.Body(aArgs: TJSONObject; out aErr: string): string;
var
  api: TLMIdeApi;
  arr: TJSONArray;
  i: Integer;
  o: TJSONObject;
begin
  aErr := '';
  api := IdeApi;
  arr := TJSONArray.Create;
  try
    for i := 0 to api.EditorCount - 1 do
    begin
      o := TJSONObject.Create;
      o.Add('index', i);
      o.Add('filename', api.EditorFileName(i));
      o.Add('modified', api.EditorModified(i));
      arr.Add(o);
    end;
    Result := arr.FormatJSON;
  finally
    arr.Free;
  end;
end;

{--- editor_read ---}

type
  TEditorReadTool = class(TMainTool)
  public
    constructor Create;
    function Body(aArgs: TJSONObject; out aErr: string): string; override;
  end;

constructor TEditorReadTool.Create;
begin
  inherited Create('editor_read',
    'Reads the current in-editor text (including unsaved changes) of an open file. Use filename or 0-based index.');
  Writing := False;  {only reads - the read-only switch of the settings always allows}
  SetLength(Spec, 2);
  Spec[0].Name := 'filename'; Spec[0].Typ := ptPath; Spec[0].Required := False;
  Spec[0].Description := 'file path of the open editor tab';
  Spec[1].Name := 'index'; Spec[1].Typ := ptInteger; Spec[1].Required := False;
  Spec[1].Description := '0-based editor index (see editor_list)';
end;

function TEditorReadTool.Body(aArgs: TJSONObject; out aErr: string): string;
var
  api: TLMIdeApi;
  idx: Integer;
  fn: string;
begin
  aErr := '';
  api := IdeApi;
  idx := -1;
  fn := PathArg(aArgs, 'filename');
  if fn <> '' then
    idx := api.EditorIndexOfFile(fn)
  else if aArgs.Find('index') <> nil then
    idx := aArgs.Get('index', -1);
  if idx < 0 then
    Exit('editor not found (use editor_list)');
  Result := api.EditorText(idx);
end;

{--- editor_write ---}

type
  TEditorWriteTool = class(TMainTool)
  public
    constructor Create;
    function Body(aArgs: TJSONObject; out aErr: string): string; override;
  end;

  TEditorEditTool = class(TMainTool)
  public
    constructor Create;
    function Body(aArgs: TJSONObject; out aErr: string): string; override;
  end;

constructor TEditorWriteTool.Create;
begin
  inherited Create('editor_write',
    'Replaces the full text of an open editor tab (keeps undo history, marks modified). Prefer edit_file for small changes. Set save=true to write to disk.');
  SetLength(Spec, 3);
  Spec[0].Name := 'filename'; Spec[0].Typ := ptWritePath; Spec[0].Required := True;
  Spec[0].Description := 'file path of the open editor tab';
  Spec[1].Name := 'text'; Spec[1].Typ := ptString; Spec[1].Required := True;
  Spec[1].Description := 'complete new file content';
  Spec[2].Name := 'save'; Spec[2].Typ := ptBoolean; Spec[2].Required := False;
  Spec[2].Description := 'save the editor to disk after writing (default false)';
end;

function TEditorWriteTool.Body(aArgs: TJSONObject; out aErr: string): string;
var
  api: TLMIdeApi;
  idx: Integer;
  fn, e, neu, vorher: string;
begin
  aErr := '';
  api := IdeApi;
  fn := PathArg(aArgs, 'filename');
  idx := api.EditorIndexOfFile(fn);
  if idx < 0 then
    Exit('editor not open for ' + fn + ' (use write_file + open_file instead)');
  vorher := api.EditorText(idx);
  neu := aArgs.Get('text', '');
  e := api.EditorSetText(idx, neu);
  if e <> '' then Exit(e);
  {What the surface of it shows (diff and numerator), the model does not see.}
  NoteEdit(fn, vorher, neu);
  if aArgs.Get('save', False) then
  begin
    e := api.EditorSave(idx);
    if e <> '' then Exit(e);
    Result := 'written and saved: ' + fn;
  end
  else
    Result := 'written into editor (unsaved): ' + fn;
end;

constructor TEditorEditTool.Create;
begin
  inherited Create('editor_edit',
    'Replaces old_text with new_text inside an OPEN editor tab (keeps undo history, marks modified). old_text must be unique unless replace_all=true. Set save=true to write to disk. Prefer this over editor_write for targeted changes.');
  SetLength(Spec, 5);
  Spec[0].Name := 'filename'; Spec[0].Typ := ptWritePath; Spec[0].Required := True;
  Spec[0].Description := 'file path of the open editor tab';
  Spec[1].Name := 'old_text'; Spec[1].Typ := ptString; Spec[1].Required := True;
  Spec[1].Description := 'exact text to find (must be unique unless replace_all)';
  Spec[2].Name := 'new_text'; Spec[2].Typ := ptString; Spec[2].Required := True;
  Spec[2].Description := 'replacement text';
  Spec[3].Name := 'replace_all'; Spec[3].Typ := ptBoolean; Spec[3].Required := False;
  Spec[3].Description := 'replace every occurrence (default false)';
  Spec[4].Name := 'save'; Spec[4].Typ := ptBoolean; Spec[4].Required := False;
  Spec[4].Description := 'save the editor to disk after editing (default false)';
end;

function TEditorEditTool.Body(aArgs: TJSONObject; out aErr: string): string;
var
  api: TLMIdeApi;
  idx: Integer;
  fn, e, vorher: string;
begin
  aErr := '';
  api := IdeApi;
  fn := PathArg(aArgs, 'filename');
  idx := api.EditorIndexOfFile(fn);
  if idx < 0 then
    Exit('editor not open for ' + fn + ' (use open_file first, or edit_file for files not open)');
  vorher := api.EditorText(idx);
  e := api.EditorEditText(idx, aArgs.Get('old_text', ''), aArgs.Get('new_text', ''),
    aArgs.Get('replace_all', False));
  if e <> '' then Exit(e);
  NoteEdit(fn, vorher, api.EditorText(idx));
  if aArgs.Get('save', False) then
  begin
    e := api.EditorSave(idx);
    if e <> '' then Exit(e);
    Result := 'edit applied and saved: ' + fn;
  end
  else
    Result := 'edit applied (unsaved): ' + fn;
end;

{--- open_file ---}

type
  TOpenFileTool = class(TMainTool)
  public
    constructor Create;
    function Body(aArgs: TJSONObject; out aErr: string): string; override;
  end;

constructor TOpenFileTool.Create;
begin
  inherited Create('open_file',
    'Opens a file in the IDE editor (adds to project if needed) and optionally jumps to a line.');
  Writing := False;  {only reads - the read-only switch of the settings always allows}
  SetLength(Spec, 2);
  Spec[0].Name := 'filename'; Spec[0].Typ := ptPath; Spec[0].Required := True;
  Spec[0].Description := 'file path';
  Spec[1].Name := 'line'; Spec[1].Typ := ptInteger; Spec[1].Required := False;
  Spec[1].Description := '1-based line to jump to';
end;

function TOpenFileTool.Body(aArgs: TJSONObject; out aErr: string): string;
var
  e, fn, shown, nm, regErr, d: string;
  idx, i, before: Integer;
begin
  aErr := '';
  fn := PathArg(aArgs, 'filename');
  {A FIFO/Device can block the opening of the IDE; regular files and
    non-existent paths (editor buffers) continue.}
  if FileExists(fn) and not DiskFileIsRegular(fn, regErr) then
    Exit('open_file refused: ' + regErr);
  {A path whose folder is missing leaves the IDE asking where the buffer should
    go - a dialog no agent can answer, and the call ran into its deadline
    (measured 0.14.0 with /tmp/lm_live_check/last/lmcheck.lpr). A new file in an
    existing folder stays allowed: that is the editor buffer write_file fills.}
  d := ExtractFileDir(fn);
  if (d <> '') and not DirectoryExists(d) then
    Exit('open_file refused: the folder ' + d + ' does not exist; make it first '
      + '(make_directory) or name a file inside a folder that does exist');
  {Re-measured, not from the switches inferred: the IDE carries on the
    Open a Pascal file yourself as a project unit, and that is
    then in the project - even if we have omitted ofAddToProject.}
  before := -1;
  for i := 0 to IdeApi.ActiveProjectUnitCount - 1 do
  begin
    nm := IdeApi.ActiveProjectUnitName(i);
    if SameText(nm, fn) or SameText(ExtractFileName(nm), ExtractFileName(fn)) then
    begin
      before := i;
      Break;
    end;
  end;
  e := IdeApi.OpenFile(fn, aArgs.Get('line', 0));
  if e <> '' then Exit(e);
  {Remeasure, do not believe: the IDE calls a restored editor
    Sometimes only with thetragamen, and with that everything else works.}
  idx := IdeApi.EditorIndexOfFile(fn);
  if idx < 0 then
    Exit('the IDE reports the file as open but lists no editor for ' + fn +
      ' - check editor_list');
  shown := IdeApi.EditorFileName(idx);
  Result := 'opened: ' + shown;
  if not SameText(shown, fn) then
    Result := Result + ' (asked as: ' + fn + ')';
  {What the IDE changed when opening on the project must be included in the answer
    A read file has not simply been read.}
  if (before < 0) and (IdeApi.ActiveProjectUnitCount > 0) then
  begin
    for i := 0 to IdeApi.ActiveProjectUnitCount - 1 do
    begin
      nm := IdeApi.ActiveProjectUnitName(i);
      if SameText(nm, fn) or SameText(ExtractFileName(nm), ExtractFileName(fn)) then
      begin
        Result := Result + ' (the IDE lists this file as a project file now - it '
          + 'did that itself while opening it; project_remove_file takes it out '
          + 'again)';
        Break;
      end;
    end;
  end;
  if IdeApi.OpenedFileWasAddedToProject and (before >= 0) then
    Result := Result + ' (the IDE added this file to the active project as a '
      + 'project file: project_info now lists it. Remove it with '
      + 'project_remove_file if that was not wanted.)';
end;

{--- find_definition ---}

type
  TFindDefinitionTool = class(TMainTool)
  public
    constructor Create;
    function Body(aArgs: TJSONObject; out aErr: string): string; override;
  end;

constructor TFindDefinitionTool.Create;
begin
  inherited Create('find_definition',
    'Resolves the DECLARATION of an identifier using the IDE CodeTools parser ' +
    '(semantic, understands units/uses/inheritance - better than text search). ' +
    'Point line/column AT the identifier usage in the given file.');
  Writing := False;  {only reads - the read-only switch of the settings always allows}
  SetLength(Spec, 4);
  Spec[0].Name := 'filename'; Spec[0].Typ := ptPath; Spec[0].Required := True;
  Spec[0].Description := 'file containing the usage (must be open or on disk)';
  Spec[1].Name := 'line'; Spec[1].Typ := ptInteger; Spec[1].Required := True;
  Spec[1].Description := '1-based line of the identifier usage';
  Spec[2].Name := 'column'; Spec[2].Typ := ptInteger; Spec[2].Required := True;
  Spec[2].Description := '1-based column of the identifier usage';
  Spec[3].Name := 'identifier'; Spec[3].Typ := ptString; Spec[3].Required := False;
  Spec[3].Description := 'identifier name (for error messages only)';
end;

function TFindDefinitionTool.Body(aArgs: TJSONObject; out aErr: string): string;
var
  e, fileOut, fn, ident: string;
  ln, col: Integer;
  decls: TStringList;
  i: Integer;
begin
  aErr := '';
  fn := PathArg(aArgs, 'filename');
  e := IdeApi.OpenFile(fn, 0);  {Ensure that file is geo-opened/loaded}
  {OpenFile error is okay: CodeTools can also load the file from the disk.}
  if IdeApi.FindDefinition(fn, aArgs.Get('line', 0), aArgs.Get('column', 0),
      aArgs.Get('identifier', ''), e, fileOut, ln, col) then
    Exit('defined at ' + fileOut + ':' + IntToStr(ln) + ':' + IntToStr(col));
  {Fails back to the declaration lines in the project when CodeTools
    Units not dissolved. In this installation, this happens regularly:
    the installed fpc-src 3.2.2 has rtl/objpas only as a folder, therefore
    The search ends with 'Unit not found: ObjPas'. Without this lookup
    the tool answers with half an error and the agent sees the
    Declaration nowhere — measured on 2026-11-14 with Twice in ucall.pas.}
  if not DeclarationSearchFailed(e) then Exit(e);
  ident := Trim(aArgs.Get('identifier', ''));
  if ident = '' then
    if not WordAtPosition(fn, aArgs.Get('line', 0), aArgs.Get('column', 0), ident) then
      Exit(e);
  decls := TStringList.Create;
  try
    if CollectDeclarationLines(ident, 6, decls) = 0 then
      Exit(e + ' and no declaration line for ' + ident
        + ' was found in the project files by a text scan');
    Result := 'CodeTools could not resolve the units here (' + e + ') - these '
      + 'lines in the project files carry the name ' + ident
      + ', checked by pattern only, not by the parser:';
    for i := 0 to decls.Count - 1 do
      Result := Result + LineEnding + decls[i];
  finally
    decls.Free;
  end;
end;

{--- build project / build status: the construction in the background --------------
  The IDE (LazarusIDE.DoBuildProject, ide/main.pp:6909) blocks the
  IDE main thread until the compiler process is ready - at a large
  Project minutes. An MCP client waits per request but only 60 s
  (ref/pi/packages/coding-agent/src/extensions/mcp/runtime.ts:
  DEFAULT TIMEOUT SECONDS = 60. A blocking build project was after a
  long build a client error without statement, and the IDE window was while
  the waiting time cannot be operated.
  That is why the construction runs in its own worker thread, which the IDE action like
  every other IDE tool is handed over via RunOnMainThread. build_project waits
  only `wait ms` (Default 20 s) and then reports `status: running`; the worker
  stays alive until the construction end and carries the result in his job object.
  During construction, the IDE pumps messages
  (components/buildintf/ideexterntoolintf.pas:949 TExternalToolGroup.WaitForExit
  -> ide/exttoolside.pas:108 Application.ProcessMessages, therefore come
  build status and build messages also in the middle of construction.}

type
  TBuildJob = class
  public
    Id: Integer;
    BuildAll: Boolean;
    StartMs: QWord;
    {Read and write all the following fields only under  BuildLck.}
    Running: Boolean;
    Done: Boolean;
    Success: Boolean;
    ErrCount: Integer;
    WarnCount: Integer;
    Status: string;     {Error of BuildProject itself}
    Error: string;      {Handoff was denied o.a.}
  end;

  {The build runner: transfers the IDE action to the main thread and waits.}
  TBuildWorker = class(TThread)
  private
    FJob: TBuildJob;
    procedure RunInMain;
  public
    constructor Create(aJob: TBuildJob);
    procedure Execute; override;
  end;

var
  _BuildLck: TCriticalSection = nil;
  _BuildSeq: Integer = 0;
  _CurBuild: TBuildJob = nil;   {the current or last completed}

procedure EnsureBuildLock;
begin
  if _BuildLck = nil then _BuildLck := TCriticalSection.Create;
end;

{Start a construction, if not one is running. Give the job back,
  The new one, the new one, or the new one.
  aStarted False and the tool only reports the current status.}
function StartBuildJob(aBuildAll: Boolean; out aStarted: Boolean): TBuildJob;
var
  w: TBuildWorker;
begin
  EnsureBuildLock;
  _BuildLck.Enter;
  try
    if (_CurBuild <> nil) and _CurBuild.Running then
      Exit(_CurBuild);
    if _CurBuild <> nil then FreeAndNil(_CurBuild);
    Inc(_BuildSeq);
    _CurBuild := TBuildJob.Create;
    _CurBuild.Id := _BuildSeq;
    _CurBuild.BuildAll := aBuildAll;
    _CurBuild.StartMs := GetTickCount64;
    _CurBuild.Running := True;
    Result := _CurBuild;
  finally
    _BuildLck.Leave;
  end;
  w := TBuildWorker.Create(_CurBuild);
  w.FreeOnTerminate := True;
  {The result of this process is created in a suspended form (‘inherited Create(True)’).
    Line lower) — without `Start` he never started. Findings in the ongoing IDE
    (2026-11-14): build project reported "running" over 95 seconds, the IDE
    compiled nothing (build messages: 0 lines, no target program), and
    The server.log was not one of the three tracks from RunInMain. lm.tools.run
    does it correctly (reader.Start at line 330).}
  w.Start;
  aStarted := True;
end;

constructor TBuildWorker.Create(aJob: TBuildJob);
begin
  inherited Create(True);
  FJob := aJob;
end;

procedure TBuildWorker.RunInMain;
var
  msgs: TJSONArray;
  st: string;
  ec, wc: Integer;
begin
  {The three log lines are the trail for the finding "build never finishes":
    they show whether the handoff arrived in the IDE and whether DoBuildProject
    returned.}
  LogLn(llInfo, 'build job ' + IntToStr(FJob.Id) + ': DoBuildProject starts '
    + '(build_all=' + BoolToStr(FJob.BuildAll, True) + ')');
  st := IdeApi.BuildProject(FJob.BuildAll, msgs, ec, wc);
  LogLn(llInfo, 'build job ' + IntToStr(FJob.Id) + ': DoBuildProject returned '
    + '(errors=' + IntToStr(ec) + ', warnings=' + IntToStr(wc)
    + ', status=' + st + ', running_now=' + BoolToStr(IdeApi.IsBuildRunning, True) + ')');
  if msgs <> nil then msgs.Free;   {The messages view remains in the IDE}
  _BuildLck.Enter;
  try
    FJob.Status := st;
    FJob.ErrCount := ec;
    FJob.WarnCount := wc;
    FJob.Success := (st = '') and (ec = 0);
  finally
    _BuildLck.Leave;
  end;
end;

procedure TBuildWorker.Execute;
var
  ok: Boolean;
begin
  ok := RunOnMainThread(@RunInMain);
  if ok then
    LogLn(llInfo, 'build job ' + IntToStr(FJob.Id) + ': the main-thread call answered')
  else
    LogLn(llInfo, 'build job ' + IntToStr(FJob.Id) + ': the main-thread call was refused');
  _BuildLck.Enter;
  try
    FJob.Running := False;
    FJob.Done := True;
    if not ok then
      FJob.Error := 'the IDE refused the build call (is the IDE closing?)';
  finally
    _BuildLck.Leave;
  end;
end;

{Status of Job as JSON - read under the lock so that no half stand
  in the reply.}
function BuildJobJSON(aJob: TBuildJob): TJSONObject;
var
  el: QWord;
begin
  Result := TJSONObject.Create;
  Result.Add('job_id', aJob.Id);
  el := GetTickCount64 - aJob.StartMs;
  Result.Add('elapsed_ms', Int64(el));
  _BuildLck.Enter;
  try
    Result.Add('running', aJob.Running);
    Result.Add('finished', aJob.Done);
    if aJob.Done then
    begin
      Result.Add('success', aJob.Success);
      Result.Add('error_count', aJob.ErrCount);
      Result.Add('warning_count', aJob.WarnCount);
      {'build result' is not 'status': 'status' says whether construction is ongoing or not.
        is finished, 'build result' what the construction yielded ('ok', 'build', 'build')
        Failed'. They both had a double member.
        occur (fpjson: 'Duplicate object member: "status"').}
      if aJob.Status <> '' then Result.Add('build_result', aJob.Status);
    end;
    if aJob.Error <> '' then Result.Add('error', aJob.Error);
  finally
    _BuildLck.Leave;
  end;
end;

type
  {Not derived from TMainTool: waiting for `wait ms` must NOT be
    pass IDE main thread, otherwise the thread will not work,
    who shall carry out the construction.}
  TBuildProjectTool = class(TLMTool)
  public
    constructor Create;
    function Execute(aArgs: TJSONObject; out aErr: string): string; override;
  end;

constructor TBuildProjectTool.Create;
begin
  inherited Create('build_project',
    'Compiles the active project in the IDE (build_all=true = full rebuild). ' +
    'Runs in the background: waits at most wait_ms (default 20000, max 55000) ' +
    'and answers {"status":"running"} if the build is still going - then poll ' +
    'with build_status and read compiler output with build_messages. ' +
    'Finished builds answer {"status":"finished","success":...,"error_count":...}.');
  SetLength(Spec, 2);
  Spec[0].Name := 'build_all'; Spec[0].Typ := ptBoolean; Spec[0].Required := False;
  Spec[0].Description := 'true = Build (clean+rebuild all), false = Compile (default)';
  Spec[1].Name := 'wait_ms'; Spec[1].Typ := ptInteger; Spec[1].Required := False;
  Spec[1].Description := 'how long to wait for the build (default 20000, max 55000)';
end;

type
  {Read the title of an open modal dialog box in the main thread so that
    A waiting IDE action is declared instead of as Haengen.}
  TModalProbe = class
  public
    Cap: string;
    procedure Run;
  end;

procedure TModalProbe.Run;
begin
  Cap := IdeApi.ModalDialogCaption;
end;

function ModalCaptionNow: string;
var
  p: TModalProbe;
begin
  p := TModalProbe.Create;
  try
    p.Cap := '';
    {The status response must not hang in the blocked main thread; after
      5 s the field remains empty and the caller just says 'no answer'.}
    if not RunOnMainThreadTimeout(@p.Run, 5000) then Exit('');
    Result := p.Cap;
  finally
    p.Free;
  end;
end;

function TBuildProjectTool.Execute(aArgs: TJSONObject; out aErr: string): string;
const
  WAIT_DEFAULT_MS = 20000;
  WAIT_MAX_MS = 55000;      {below the 60-s limit of the MCP client}
var
  job: TBuildJob;
  started: Boolean;
  waitms, waited: Integer;
  modal: string;
  o: TJSONObject;
begin
  aErr := '';
  waitms := aArgs.Get('wait_ms', WAIT_DEFAULT_MS);
  if waitms < 0 then waitms := 0;
  if waitms > WAIT_MAX_MS then waitms := WAIT_MAX_MS;
  job := StartBuildJob(aArgs.Get('build_all', False), started);
  if job = nil then
  begin
    aErr := 'could not start the build';
    Exit;
  end;
  waited := 0;
  while (waited < waitms) do
  begin
    _BuildLck.Enter;
    try
      if job.Done then Break;
    finally
      _BuildLck.Leave;
    end;
    Sleep(50);
    Inc(waited, 50);
  end;
  o := BuildJobJSON(job);
  try
    _BuildLck.Enter;
    try
      if job.Done then o.Add('status', 'finished') else o.Add('status', 'running');
    finally
      _BuildLck.Leave;
    end;
    if not started then
      o.Add('note', 'a build was already running; this is that build');
    if o.Get('status', '') = 'running' then
    begin
      o.Add('hint', 'build still running - call build_status again or build_messages afterwards');
      modal := ModalCaptionNow;
      if modal <> '' then
      begin
        o.Add('modal_dialog', modal);
        o.Add('modal_note', 'the build waits for this IDE dialog - it cannot '
          + 'finish until someone answers it in the IDE window, and an agent '
          + 'cannot click it. Common cause: files were changed on disk while '
          + 'the IDE held them in an editor');
      end;
    end;
    Result := o.FormatJSON;
  finally
    o.Free;
  end;
end;

type
  TBuildStatusTool = class(TLMTool)
  private
    FRunningNow: Boolean;
    FModal: string;
    procedure FetchRunning;
  public
    constructor Create;
    function Execute(aArgs: TJSONObject; out aErr: string): string; override;
  end;

constructor TBuildStatusTool.Create;
begin
  inherited Create('build_status',
    'Tells whether a build is running in the IDE right now and how the last ' +
    'build launched through build_project ended (job_id, success, error and ' +
    'warning counts). Use it to poll a build that answered "running".');
  Writing := False;  {only reads - the read-only switch of the settings always allows}
  SetLength(Spec, 0);
end;

{Read the IDE's own building status (ExternalToolList) and an open modal
  dialog box in the main thread. Both need the main thread; the modal field
  even lets Handoffs through (measured 2026-11-14: save all answered while)
  of the field), so the answer also comes in the blocked state.}
procedure TBuildStatusTool.FetchRunning;
begin
  FRunningNow := IdeApi.IsBuildRunning;
  FModal := IdeApi.ModalDialogCaption;
end;

function TBuildStatusTool.Execute(aArgs: TJSONObject; out aErr: string): string;
var
  o: TJSONObject;
  runningNow: Boolean;
  got: Boolean;
begin
  aErr := '';
  EnsureBuildLock;
  o := TJSONObject.Create;
  try
    _BuildLck.Enter;
    try
      if _CurBuild <> nil then
        o.Add('last_job', BuildJobJSON(_CurBuild))
      else
        o.Add('last_job', TJSONNull.Create);
    finally
      _BuildLck.Leave;
    end;
    {IsBuildRunning also sees a build that the user started in the IDE
      has. The handover can hang during a building: then the value remains
      unknown, the answer is still useful.}
    runningNow := False;
    got := RunOnMainThreadTimeout(@FetchRunning, 5000);
    if got then o.Add('ide_building', runningNow) else
    begin
      o.Add('ide_building', TJSONNull.Create);
      o.Add('note', 'the IDE did not answer the state call in time');
    end;
    if FModal <> '' then
    begin
      o.Add('modal_dialog', FModal);
      o.Add('modal_note', 'the IDE has this dialog open and is waiting for an '
        + 'answer; a build or any other IDE action stays stopped until someone '
        + 'answers it in the IDE window - an agent cannot click it');
    end;
    Result := o.FormatJSON;
  finally
    o.Free;
  end;
end;

{--- build_messages ---}

type
  TBuildMessagesTool = class(TMainTool)
  public
    constructor Create;
    function Body(aArgs: TJSONObject; out aErr: string): string; override;
  end;

constructor TBuildMessagesTool.Create;
begin
  inherited Create('build_messages',
    'Reads the current IDE Messages window (compiler output of the last build) without rebuilding. action=clear empties it. By default only warnings/errors are returned; all=true includes info/hint lines too.');
  Writing := False;  {only reads - the read-only switch of the settings always allows}
  SetLength(Spec, 2);
  Spec[0].Name := 'action'; Spec[0].Typ := ptString; Spec[0].Required := False;
  Spec[0].Description := 'read (default) or clear';
  Spec[1].Name := 'all'; Spec[1].Typ := ptBoolean; Spec[1].Required := False;
  Spec[1].Description := 'true = include info/hint lines (default false)';
end;

function TBuildMessagesTool.Body(aArgs: TJSONObject; out aErr: string): string;
var
  api: TLMIdeApi;
  errs: TJSONArray;
  ec, wc: Integer;
  o: TJSONObject;
  e: string;
begin
  aErr := '';
  api := IdeApi;
  if aArgs.Get('action', 'read') = 'clear' then
  begin
    e := api.ClearBuildMessages;
    if e <> '' then Exit(e);
    Exit('messages cleared');
  end;
  o := TJSONObject.Create;
  try
    e := api.ReadBuildMessages(errs, ec, wc, aArgs.Get('all', False));
    if e <> '' then
    begin
      o.Add('status', e);
      Exit(o.FormatJSON);
    end;
    o.Add('error_count', ec);
    o.Add('warning_count', wc);
    if errs <> nil then
    begin
      if errs.Count > 0 then o.Add('messages', errs) else errs.Free;
    end;
    Result := o.FormatJSON;
  finally
    o.Free;
  end;
end;

{--- debug_* ---}

type
  TDebugTool = class(TMainTool)
  private
    FAction: string;
  public
    constructor Create(const aAction, aDesc: string);
    function Body(aArgs: TJSONObject; out aErr: string): string; override;
  end;

constructor TDebugTool.Create(const aAction, aDesc: string);
begin
  inherited Create('debug_' + aAction, aDesc);
  {Only the state is queried; running, stopping, gradual and
    Stop points change the sequence control of the IDE.}
  Writing := aAction <> 'state';
  FAction := aAction;
  Spec := [];
  if aAction = 'run' then
  begin
    SetLength(Spec, 1);
    Spec[0].Name := 'build_if_needed';
    Spec[0].Typ := ptBoolean;
    Spec[0].Required := False;
    Spec[0].Description := 'build the active project before starting the debugger';
  end;
end;

function TDebugTool.Body(aArgs: TJSONObject; out aErr: string): string;
var
  api: TLMIdeApi;
  e, q: string;
  consoleNote, cErr: string;
  errs: TJSONArray;
  ec, wc: Integer;
begin
  aErr := '';
  api := IdeApi;
  if FAction = 'state' then
    Exit('debugger state: ' + api.DbgStateName);
  if FAction = 'run' then
  begin
    {Before the start, there is the question that the IDE otherwise puts in a window:
      the debug info format does not match the debugger, otherwise the start will break
      silently and the agent only sees a program that never runs.}
    q := DbgBlockingQuestion;
    if q <> '' then Exit(q);
    if aArgs.Get('build_if_needed', False) then
    begin
      errs := nil;
      ec := 0; wc := 0;
      e := api.BuildProject(False, errs, ec, wc);
      if e <> '' then
      begin
        if errs <> nil then errs.Free;
        Exit('build before debug_run failed: ' + e + ' (' + IntToStr(ec) +
          ' error(s), ' + IntToStr(wc) + ' warning(s))');
      end;
      if errs <> nil then errs.Free;
    end;
    {Open your own pseudo-terminal and hang on to fpdebug before starting
      Without this, debugger console remains empty. An error blocks the
      Do not start, but is in the sentence afterwards.}
    cErr := '';
    consoleNote := DbgConsolePrepare(cErr);
    if cErr <> '' then consoleNote := 'console not attached: ' + cErr;
    {Not to synchronize: the IDE action is waiting for the emergence of
      program, and this step is only after their return.
      That is why it is included and this answer comes immediately.}
    e := api.DebugStartDeferred;
    if e <> '' then Exit(e);
    Exit('started: the IDE now brings the program up under its own debugger. '
      + 'This call did not wait for it. Ask debugger_state: it says running, '
      + 'and paused when a breakpoint stops the program; debugger_frames then '
      + 'carries the stack. debug_stop ends the session, and a refused or '
      + 'failed start shows up in debugger_state as last_action_note. '
      + consoleNote);
  end
  else if FAction = 'pause' then e := api.DbgPause
  else if FAction = 'step_over' then e := api.DbgStepOver
  else if FAction = 'step_into' then e := api.DbgStepInto
  else if FAction = 'step_out' then e := api.DbgStepOut
  else if FAction = 'stop' then
  begin
    e := api.DbgStop;
    if e <> '' then e := DbgForceStop(aErr);
  end
  else e := 'unknown action';
  if e <> '' then Exit(e);
  Result := 'ok, state: ' + api.DbgStateName;
end;

type
  TBreakpointTool = class(TMainTool)
  public
    function WritesFor(aArgs: TJSONObject): Boolean; override;
    constructor Create;
    function Body(aArgs: TJSONObject; out aErr: string): string; override;
  end;

constructor TBreakpointTool.Create;
begin
  inherited Create('debug_breakpoint',
    'Breakpoints of the open project, set directly in the IDE. action=set '
    + 'does not overwrite and does not toggle: it makes sure the breakpoint '
    + 'stands (if it already exists, it stays). action=remove removes it, '
    + 'action=enable/disable turns it off or on, action=condition sets an '
    + 'expression (empty expression = none). action=list shows all of them as '
    + 'the IDE carries them - including the ones just set and without the '
    + 'project session having to be saved.');
  SetLength(Spec, 10);
  Spec[0].Name := 'action'; Spec[0].Typ := ptString; Spec[0].Required := True;
  Spec[0].Description := 'set, list, remove, enable, disable or condition';
  Spec[1].Name := 'filename'; Spec[1].Typ := ptPath; Spec[1].Required := False;
  Spec[1].Description := 'source file (every action but list)';
  Spec[2].Name := 'line'; Spec[2].Typ := ptInteger; Spec[2].Required := False;
  Spec[2].Description := '1-based line (every action but list)';
  Spec[3].Name := 'condition'; Spec[3].Typ := ptString; Spec[3].Required := False;
  Spec[3].Description := 'expression for action=condition ("" removes it)';
  Spec[4].Name := 'state'; Spec[4].Typ := ptString; Spec[4].Required := False;
  Spec[4].Description := 'true or false, for action=enable/disable';
  Spec[5].Name := 'actions'; Spec[5].Typ := ptString; Spec[5].Required := False;
  Spec[5].Description := 'for action=actions: stop, enable_group, disable_group, '
    + 'log_message, evaluate_expression, log_call_stack, take_snapshot';
  Spec[6].Name := 'log_message'; Spec[6].Typ := ptString; Spec[6].Required := False;
  Spec[6].Description := 'message text for log_message action';
  Spec[7].Name := 'eval_expression'; Spec[7].Typ := ptString; Spec[7].Required := False;
  Spec[7].Description := 'expression for evaluate_expression action';
  Spec[8].Name := 'log_call_stack'; Spec[8].Typ := ptInteger; Spec[8].Required := False;
  Spec[8].Description := 'stack frame count for log_call_stack action';
  Spec[9].Name := 'auto_continue_ms'; Spec[9].Typ := ptInteger; Spec[9].Required := False;
  Spec[9].Description := 'milliseconds before the debugger continues automatically';
end;

function TBreakpointTool.WritesFor(aArgs: TJSONObject): Boolean;
begin
  Result := aArgs.Get('action', '') <> 'list';
end;

{Check the line before setting: a stopping point on an empty line,
  A comment or declaration can never fire. The source becomes so
  Read how the IDE sees it (editor buffer before plate).}
function BreakpointSourceWarning(const aFile: string; aLine: Integer): string;
var
  txt, origin: string;
begin
  Result := '';
  if (aFile = '') or (aLine < 1) then Exit;
  if SourceTextForScan(aFile, txt, origin) then
    Result := BreakpointLineWarning(txt, aLine);
end;

{Helps if this build version does not have the IDE-owned debugger units
  has: then it remains the old way over the IDE command and the stored
  Project session, and the answer says so.}
function TBreakpointTool.Body(aArgs: TJSONObject; out aErr: string): string;
var
  api: TLMIdeApi;
  act, fn, val, e, lps, note: string;
  ln: Integer;
  o: TJSONObject;
begin
  aErr := '';
  api := IdeApi;
  act := aArgs.Get('action', '');
  if (act <> 'list') and not DbgManagerFound then
  begin
    if act = 'set' then
    begin
      e := api.DbgSetBreakpoint(PathArg(aArgs, 'filename'), aArgs.Get('line', 0));
      if e <> '' then Exit(e);
      Exit('breakpoint set (the IDE''s own toggle command: this build has no '
        + 'access to the live breakpoint list, so a second call on the same line ' + 'removes it again)');
    end;
    if act <> 'list' then
      Exit('this build cannot change breakpoints: it was built without the ' + 'IDE''s own debugger units (LM_HAS_IDEPROJECT)');
  end;
  if act = 'list' then
  begin
    {Two ways, and the answer says which it was: with the IDE's own
      Debugger units will read the living list of the IDE (everything in it that
      even without a secured project session. Without it, only
      the saved project session (.lps) - the currently set
      Point, and that is also in the answer.}
    o := TJSONObject.Create;
    try
      if DbgManagerFound then
      begin
        o.Add('breakpoints', DbgBreakpointArray);
        o.Add('source', 'the live breakpoint list of the running IDE');
        o.Add('note', 'set, remove, enable, disable and condition act on this '
          + 'same list');
      end
      else
      begin
        o.Add('breakpoints', api.DbgBreakpointList);
        lps := api.DbgSessionFileName;
        if lps = '' then
          o.Add('source', 'no project session file (.lps) for the open project')
        else
          o.Add('source', lps);
        o.Add('note', 'read from the saved project session, not from the live IDE '
          + 'state: a breakpoint set in this session shows up only after the '
          + 'project session is saved (save_all does not do it)');
      end;
      Result := o.FormatJSON;
    finally
      o.Free;
    end;
    Exit;
  end;
  fn := PathArg(aArgs, 'filename');
  ln := aArgs.Get('line', 0);
  if act = 'set' then
  begin
    note := BreakpointSourceWarning(fn, ln);
    if note <> '' then Exit('breakpoint not set: ' + note);
    if not DbgAddBreakpoint(fn, ln, aArgs.Get('condition', ''), e) then Exit(e);
    note := IdeApi.BreakpointFileNote(fn);
    if note = '' then
      Exit('breakpoint at ' + fn + ':' + IntToStr(ln) + ' now stands; '
        + 'debugger_state shows when the program stops on it')
    else
      Exit('breakpoint at ' + fn + ':' + IntToStr(ln) + ' set, but: ' + note);
  end;
  if act = 'remove' then
  begin
    if not DbgRemoveBreakpoint(fn, ln, e) then Exit(e);
    Exit('breakpoint at ' + fn + ':' + IntToStr(ln) + ' removed');
  end;
  if (act = 'enable') or (act = 'disable') then
  begin
    val := 'true';
    if act = 'disable' then val := 'false';
    if not DbgSetBreakpointFlag(fn, ln, 'enabled', val, e) then Exit(e);
    Exit('breakpoint at ' + fn + ':' + IntToStr(ln) + ' ' + val);
  end;
  if act = 'condition' then
  begin
    val := aArgs.Get('condition', '');
    if not DbgSetBreakpointFlag(fn, ln, 'condition', val, e) then Exit(e);
    if val = '' then
      Exit('condition removed from the breakpoint at ' + fn + ':' + IntToStr(ln))
    else
      Exit('breakpoint at ' + fn + ':' + IntToStr(ln) + ' now stops only when '
        + val);
  end;
  if act = 'actions' then
  begin
    e := DbgSetBreakpointActions(fn, ln, aArgs.Get('actions', ''),
      aArgs.Get('log_message', ''), aArgs.Get('eval_expression', ''),
      aArgs.Get('log_call_stack', 0), aArgs.Get('auto_continue_ms', 0), aErr);
    if e = '' then Exit;
    Exit(e);
  end;
  Result := 'unknown action "' + act + '" - use set, list, remove, enable, '
    + 'disable or condition';
end;

{--- debugger state and debugger frames ---}

type
  TExceptionBreakpointsTool = class(TMainTool)
  public
    constructor Create;
    function WritesFor(aArgs: TJSONObject): Boolean; override;
    function Body(aArgs: TJSONObject; out aErr: string): string; override;
  end;

  TDebugBreakpointLogTool = class(TMainTool)
  public
    constructor Create;
    function WritesFor(aArgs: TJSONObject): Boolean; override;
    function Body(aArgs: TJSONObject; out aErr: string): string; override;
  end;

  TDebugStateTool = class(TMainTool)
  public
    constructor Create;
    function Body(aArgs: TJSONObject; out aErr: string): string; override;
  end;

  {Everything a standing program knows about itself: local variables,
    Register, threads, the responses to your own exterior, the messages of the
    Debuggers and its console. A tool for each of them so that an agent
    He has the name and does not have to guess.}
  {A look at the windows that the IDE has on the screen right now. One question,
    which no one answers, holds the IDE: an agent sees why
    nothing is running anymore, and can take it away with ide close window.}
  TIDEWindowsTool = class(TMainTool)
  public
    constructor Create;
    function Body(aArgs: TJSONObject; out aErr: string): string; override;
  end;

  {Takes a window off the plate that stands in the way: an unanswered
    Question, the panel of a completed program, a dialogue that remains
    window.}
  TIDEWindowCloseTool = class(TMainTool)
  public
    constructor Create;
    function Body(aArgs: TJSONObject; out aErr: string): string; override;
  end;

  TDbgInfoTool = class(TMainTool)
  private
    FKind: string;
  public
    constructor Create(const aName, aDesc, aKind: string);
    function Body(aArgs: TJSONObject; out aErr: string): string; override;
  end;

  TDebugFramesTool = class(TMainTool)
  public
    constructor Create;
    function Body(aArgs: TJSONObject; out aErr: string): string; override;
  end;


constructor TExceptionBreakpointsTool.Create;
begin
  inherited Create('debug_exception_breakpoints',
    'The three exception breakpoints of the debugger: raise, run_error and '
    + 'break_error. action=list (default) shows which are set; action=set turns '
    + 'on exactly the names in names; action=clear turns all off. The setting '
    + 'takes effect at the next debug_run because fpdebug reads it when loading '
    + 'the program.');
  SetLength(Spec, 2);
  Spec[0].Name := 'action'; Spec[0].Typ := ptString; Spec[0].Required := False;
  Spec[0].Description := 'list (default), set or clear';
  Spec[1].Name := 'names'; Spec[1].Typ := ptString; Spec[1].Required := False;
  Spec[1].Description := 'comma separated: raise, run_error, break_error';
end;

function TExceptionBreakpointsTool.WritesFor(aArgs: TJSONObject): Boolean;
begin
  Result := LowerCase(aArgs.Get('action', 'list')) <> 'list';
end;

function TExceptionBreakpointsTool.Body(aArgs: TJSONObject; out aErr: string): string;
var
  arr: TJSONArray;
  o: TJSONObject;
  act: string;
begin
  aErr := '';
  act := aArgs.Get('action', 'list');
  arr := DbgExceptionBreakpoints(act, aArgs.Get('names', ''), aErr);
  if aErr <> '' then
  begin
    arr.Free;
    Exit;
  end;
  o := TJSONObject.Create;
  try
    o.Add('exception_breakpoints', arr);
    o.Add('action', act);
    Result := o.FormatJSON;
  finally
    o.Free;
  end;
end;

constructor TDebugBreakpointLogTool.Create;
begin
  inherited Create('debug_breakpoint_log',
    'The output that breakpoint actions leave behind: log_message, '
    + 'evaluate_expression and log_call_stack write into the event log of the '
    + 'debugger. The package listens on the EventLogHandler and passes every '
    + 'line on to the IDE; this answer reads the ring buffer.');
  SetLength(Spec, 0);
end;

function TDebugBreakpointLogTool.WritesFor(aArgs: TJSONObject): Boolean;
begin
  Result := False;
end;

function TDebugBreakpointLogTool.Body(aArgs: TJSONObject; out aErr: string): string;
var
  arr: TJSONArray;
  o: TJSONObject;
begin
  aErr := '';
  arr := nil;
  o := TJSONObject.Create;
  try
    arr := DbgBreakpointLog(aErr);
    if aErr <> '' then
    begin
      o.Add('lines', arr);
      o.Add('note', aErr);
      aErr := '';
      Result := o.FormatJSON;
      Exit;
    end;
    o.Add('lines', arr);
    Result := o.FormatJSON;
  finally
    o.Free;
  end;
end;

constructor TDebugStateTool.Create;
begin
  inherited Create('debugger_state',
    'Detailed debugger state of the IDE: the state itself, which commands the ' + 'IDE allows in this state (allowed_commands), which debugger is running and ' + '- when the program is paused - where it stands (file, line, routine). An ' + 'agent needs this before every step: while running it can see neither ' + 'variables nor the call stack.');
  Writing := False;
  Spec := [];
end;

constructor TDbgInfoTool.Create(const aName, aDesc, aKind: string);
begin
  inherited Create(aName, aDesc);
  FKind := aKind;
  Writing := False;
  ResultCharBudget := 8000;
  if aKind = 'evaluate' then
  begin
    SetLength(Spec, 2);
    Spec[0].Name := 'expression'; Spec[0].Typ := ptString;
    Spec[0].Required := False;
    Spec[0].Description := 'the expression the debugger should work out in the '
      + 'place where the program stands: a name, a field, a pointer, an array '
      + 'element';
    Spec[1].Name := 'expressions'; Spec[1].Typ := ptStringArray;
    Spec[1].Required := False;
    Spec[1].Description := 'several expressions in one call - the debugger '
      + 'answers one at a time, so these questions go out one after another with '
      + 'a pause between them; debugger_values names the expression each answer '
      + 'belongs to';
  end
  else if aKind = 'set' then
  begin
    SetLength(Spec, 2);
    Spec[0].Name := 'expression'; Spec[0].Typ := ptString;
    Spec[0].Required := True;
    Spec[0].Description := 'the name to write';
    Spec[1].Name := 'value'; Spec[1].Typ := ptString;
    Spec[1].Required := True;
    Spec[1].Description := 'the new value as text, for example 42 or a name';
  end
  else if aKind = 'locals' then
  begin
    SetLength(Spec, 2);
    Spec[0].Name := 'thread_id'; Spec[0].Typ := ptInteger;
    Spec[0].Required := False;
    Spec[0].Description := 'which thread (see debugger_threads); the first one '
      + 'the IDE holds is used when left out';
    Spec[1].Name := 'stack_frame'; Spec[1].Typ := ptInteger;
    Spec[1].Required := False;
    Spec[1].Description := 'which frame of that thread (see debugger_frames)';
  end
  else if aKind = 'registers' then
  begin
    SetLength(Spec, 3);
    Spec[0].Name := 'thread_id'; Spec[0].Typ := ptInteger;
    Spec[0].Required := False;
    Spec[0].Description := 'which thread (see debugger_threads); every thread '
      + 'the IDE holds is asked when left out';
    Spec[1].Name := 'stack_frame'; Spec[1].Typ := ptInteger;
    Spec[1].Required := False;
    Spec[1].Description := 'which frame of that thread (see debugger_frames); '
      + 'the outermost frame is used when left out';
    Spec[2].Name := 'format'; Spec[2].Typ := ptString;
    Spec[2].Required := False;
    Spec[2].Description := 'how the debugger should write each value: default, '
      + 'hex, binary, octal, decimal or raw; the answer names the formats the '
      + 'debugger offers for that register';
  end
  else if aKind = 'console' then
  begin
    SetLength(Spec, 1);
    Spec[0].Name := 'max_chars'; Spec[0].Typ := ptInteger;
    Spec[0].Required := False;
    Spec[0].Description := 'how much of the console to take at most '
      + '(default 8000)';
  end
  else if (aKind = 'run_to_cursor') or (aKind = 'step_to_cursor') then
  begin
    SetLength(Spec, 2);
    Spec[0].Name := 'filename'; Spec[0].Typ := ptString;
    Spec[0].Required := True;
    Spec[0].Description := 'the file holding the line to reach';
    Spec[1].Name := 'line'; Spec[1].Typ := ptInteger;
    Spec[1].Required := True;
    Spec[1].Description := 'that line - the IDE goes to wherever its editor '
      + 'caret stands, so this call places the caret there first';
  end
  else if aKind = 'select_frame' then
  begin
    SetLength(Spec, 1);
    Spec[0].Name := 'index'; Spec[0].Typ := ptInteger;
    Spec[0].Required := True;
    Spec[0].Description := 'the frame number out of debugger_frames';
  end
  else if aKind = 'attach' then
  begin
    SetLength(Spec, 1);
    Spec[0].Name := 'pid'; Spec[0].Typ := ptString;
    Spec[0].Required := True;
    Spec[0].Description := 'the process number of the running program - '
      + 'debugger_processes names what the debugger can take';
  end
  else if aKind = 'console_input' then
  begin
    SetLength(Spec, 1);
    Spec[0].Name := 'text'; Spec[0].Typ := ptString;
    Spec[0].Required := True;
    Spec[0].Description := 'what to type into the program''s console';
  end
  else
    Spec := [];
end;

function TDbgInfoTool.Body(aArgs: TJSONObject; out aErr: string): string;
var
  o: TJSONObject;
  arr: TJSONArray;
  list: TStringList;
  txt, note, key, metanote: string;
  runtag, skipped: Integer;
  i: Integer;
begin
  note := '';
  aErr := '';
  if FKind = 'evaluate' then
  begin
    {Multiple triangles in one call: the debugger only answers
      one at a time, so the request function asks them individually with pause.}
    arr := TJSONArray(aArgs.Find('expressions'));
    if (arr <> nil) and (arr.Count > 0) then
    begin
      list := TStringList.Create;
      try
        for i := 0 to arr.Count - 1 do
          list.Add(arr.Items[i].AsString);
        txt := DbgEvaluateSpread(list, aErr);
      finally
        list.Free;
      end;
      if aErr <> '' then Exit('');
      o := TJSONObject.Create;
      o.Add('started', txt);
      Result := o.FormatJSON;
      o.Free;
      Exit;
    end;
    if aArgs.Get('expression', '') = '' then
    begin
      aErr := 'say what to work out: expression (one) or expressions (several) '
        + 'must be given';
      Exit('');
    end;
    txt := DbgEvaluateStart(aArgs.Get('expression', ''), aErr);
    if aErr <> '' then Exit('');
    o := TJSONObject.Create;
    o.Add('started', txt);
    Result := o.FormatJSON;
    o.Free;
    Exit;
  end;
  if FKind = 'set' then
  begin
    txt := DbgModifyValue(aArgs.Get('expression', ''), aArgs.Get('value', ''),
      aErr);
    if aErr <> '' then Exit('');
    o := TJSONObject.Create;
    o.Add('done', txt);
    Result := o.FormatJSON;
    o.Free;
    Exit;
  end;
  if FKind = 'console' then
  begin
    txt := DbgConsoleText(aArgs.Get('max_chars', 8000), note);
    o := TJSONObject.Create;
    o.Add('text', txt);
    if note <> '' then o.Add('note', note);
    Result := o.FormatJSON;
    o.Free;
    Exit;
  end;
  if (FKind = 'run_to_cursor') or (FKind = 'step_to_cursor') then
  begin
    if FKind = 'run_to_cursor' then
      txt := DbgRunToCursor(PathArg(aArgs, 'filename'), aArgs.Get('line', 0), aErr)
    else
      txt := DbgStepToCursor(PathArg(aArgs, 'filename'), aArgs.Get('line', 0),
        aErr);
    if aErr <> '' then Exit('');
    o := TJSONObject.Create;
    o.Add('done', txt);
    Result := o.FormatJSON;
    o.Free;
    Exit;
  end;
  if FKind = 'select_frame' then
  begin
    txt := DbgSelectFrame(aArgs.Get('index', -1), aErr);
    if aErr <> '' then Exit('');
    o := TJSONObject.Create;
    o.Add('done', txt);
    Result := o.FormatJSON;
    o.Free;
    Exit;
  end;
  if FKind = 'detach' then
  begin
    txt := DbgDetach(aErr);
    if aErr <> '' then Exit('');
    o := TJSONObject.Create;
    o.Add('done', txt);
    Result := o.FormatJSON;
    o.Free;
    Exit;
  end;
  if FKind = 'attach' then
  begin
    txt := DbgAttach(aArgs.Get('pid', ''), aErr);
    if aErr <> '' then Exit('');
    if txt = '' then
    begin
      aErr := 'the attach call gave no answer at all: the debugger accepted '
        + 'the request in silence. debugger_state shows the state and what the '
        + 'IDE allows now; if the state did not change, the program was not '
        + 'taken over.';
      Exit('');
    end;
    o := TJSONObject.Create;
    o.Add('done', txt);
    Result := o.FormatJSON;
    o.Free;
    Exit;
  end;
  if FKind = 'console_input' then
  begin
    txt := DbgConsoleSend(aArgs.Get('text', ''), aErr);
    if aErr <> '' then Exit('');
    o := TJSONObject.Create;
    o.Add('done', txt);
    Result := o.FormatJSON;
    o.Free;
    Exit;
  end;
  key := 'values';
  case FKind of
    'locals':
      begin
        key := 'locals';
        arr := DbgLocalsArray(aArgs.Get('thread_id', -1),
          aArgs.Get('stack_frame', 0), aErr);
      end;
    'registers':
      begin
        arr := DbgRegistersArray(aArgs.Get('thread_id', -1),
          aArgs.Get('stack_frame', -1), aArgs.Get('format', ''), aErr);
        key := 'registers';
        if (aArgs.Get('format', '') <> '') and (aErr = '') then
          note := 'the value is what the debugger writes; other_forms holds '
            + 'hex and binary that the package worked out from that number, '
            + 'formats lists what the debugger offers itself';
      end;
    'threads':
      begin arr := DbgThreadsArray(aErr); key := 'threads'; end;
    'processes':
      begin
        arr := DbgProcessArray(aErr, note);
        key := 'processes';
      end;
    'values':
      begin
        arr := DbgEvalValuesArray(metanote, runtag, skipped);
        key := 'values';
      end;
  else
    begin arr := DbgEventArray; key := 'events'; end;
  end;
  o := TJSONObject.Create;
  try
    if aErr <> '' then o.Add('note', aErr)
    else if note <> '' then o.Add('note', note)
    else if metanote <> '' then o.Add('note', metanote);
    if key = 'values' then
    begin
      o.Add('run', runtag);
      if skipped > 0 then o.Add('skipped_empty_answers', skipped);
    end;
    o.Add(key, arr);
    Result := o.FormatJSON;
  finally
    o.Free;
  end;
end;

constructor TDebugFramesTool.Create;
begin
  inherited Create('debugger_frames',
    'The call stack of the paused program as the IDE has it: index, routine, ' + 'file, line and the arguments of every frame. An empty stack is not an ' + 'error by itself; it means the program is not paused.');
  Writing := False;
  Spec := [];
end;

function TDebugStateTool.Body(aArgs: TJSONObject; out aErr: string): string;
var
  o: TJSONObject;
  got: Boolean;
begin
  aErr := '';
  o := TJSONObject.Create;
  got := DbgStateFields(o);
  if not got then
    o.Add('state', IdeApi.DbgStateName);
  o.Add('command_level_state', IdeApi.DbgStateName);
  Result := o.FormatJSON;
  o.Free;
end;

function TDebugFramesTool.Body(aArgs: TJSONObject; out aErr: string): string;
var
  o: TJSONObject;
  arr: TJSONArray;
  e: string;
begin
  aErr := '';
  arr := DbgFrameArray(e);
  if e <> '' then
  begin
    arr.Free;
    Exit(e);
  end;
  o := TJSONObject.Create;
  o.Add('frames', arr);
  o.Add('frame_count', arr.Count);
  Result := o.FormatJSON;
  o.Free;
end;

{--- save_all ---}

type
  TSaveAllTool = class(TMainTool)
  public
    constructor Create;
    function Body(aArgs: TJSONObject; out aErr: string): string; override;
  end;

  {Saves a single file - the one that was just worked on. Without
    this tool is left to an agent only save all, and that throws the same
    any other half-finished work of the user on the record.}
  TSaveFileTool = class(TMainTool)
  public
    constructor Create;
    function Body(aArgs: TJSONObject; out aErr: string): string; override;
  end;

  {Gives a never-saved project a place on the record without a
    open only dialogue: the texts of the units are written which
    Buffers get real paths, then the IDE writes their project file.}
  TSaveProjectAsTool = class(TMainTool)
  public
    constructor Create;
    function Body(aArgs: TJSONObject; out aErr: string): string; override;
  end;

  TProjectAddFileTool = class(TMainTool)
  public
    constructor Create;
    function Body(aArgs: TJSONObject; out aErr: string): string; override;
  end;

  TProjectRemoveFileTool = class(TMainTool)
  public
    constructor Create;
    function Body(aArgs: TJSONObject; out aErr: string): string; override;
  end;

  TAddSearchPathTool = class(TMainTool)
  public
    constructor Create;
    function Body(aArgs: TJSONObject; out aErr: string): string; override;
  end;

  TClearBuildMessagesTool = class(TMainTool)
  public
    constructor Create;
    function Body(aArgs: TJSONObject; out aErr: string): string; override;
  end;

  TOpenProjectTool = class(TMainTool)
  public
    constructor Create;
    function Body(aArgs: TJSONObject; out aErr: string): string; override;
  end;

  TCloseProjectTool = class(TMainTool)
  public
    constructor Create;
    function Body(aArgs: TJSONObject; out aErr: string): string; override;
  end;

constructor TSaveAllTool.Create;
begin
  inherited Create('save_all',
    'Saves every modified editor of the project to disk. Refuses when the '
    + 'active project was never saved (no project file on the disk): the IDE '
    + 'would ask for a location and an agent cannot answer that dialog.');
  SetLength(Spec, 0);
end;

constructor TSaveFileTool.Create;
begin
  inherited Create('save_file',
    'Saves ONE file: the editor of this file writes its current text to the '
    + 'disk and nothing else is touched. Use it after write_file or edit_file '
    + 'when the change must really reach the disk (before a build, for '
    + 'example). A source that lives only in an IDE editor (a project that was '
    + 'never saved) cannot be saved by this tool.');
  SetLength(Spec, 1);
  Spec[0].Name := 'filename';
  Spec[0].Typ := ptPath;
  Spec[0].Description := 'the open editor to save; for a project unit a bare '
    + 'file name is enough';
end;

function TSaveAllTool.Body(aArgs: TJSONObject; out aErr: string): string;
begin
  aErr := '';
  Result := IdeApi.SaveAll;
  {The API reports '' = everything saved. An empty answer is for a
    Agents not readable, so make a clear word out of it.}
  if Result = '' then Result := 'ok';
end;

function TSaveFileTool.Body(aArgs: TJSONObject; out aErr: string): string;
var
  api: TLMIdeApi;
  fn, e: string;
  idx: Integer;
begin
  aErr := '';
  api := IdeApi;
  fn := PathArg(aArgs, 'filename');
  idx := api.EditorIndexOfSourceName(fn);
  if idx < 0 then
    Exit('no editor open for ' + fn + ' - nothing to save (write_file writes '
      + 'a file the IDE does not hold, and that one is already on the disk)');
  fn := api.EditorFileName(idx);
  if not api.EditorModified(idx) then
    Exit('already saved: the editor of ' + fn + ' has no changes');
  e := api.EditorSaveOne(fn);
  if e <> '' then
  begin
    aErr := e;
    Exit;
  end;
  Result := 'saved: ' + fn;
end;

constructor TSaveProjectAsTool.Create;
begin
  inherited Create('save_project_as',
    'Gives the active project a place on the disk when it has none yet (a '
    + 'never-saved project has no project file and its units stand under bare '
    + 'names). Writes the unit texts (and any form resource) into dir, gives '
    + 'every unit that real path, and writes the project file dir/base.lpi - all '
    + 'without opening the Save-As dialog that every IDE save path would open in '
    + 'this situation. Needs confirm=true. It is the way out of a project that '
    + 'has no folder: afterwards read, search, edit and rename need no guessing.');
  SetLength(Spec, 3);
  Spec[0].Name := 'dir';
  Spec[0].Typ := ptPath;
  Spec[0].Required := True;
  Spec[0].Description := 'target folder for the project file and the units; it is created if missing';
  Spec[1].Name := 'base';
  Spec[1].Typ := ptString;
  Spec[1].Required := True;
  Spec[1].Description := 'project file name without the .lpi ending';
  Spec[2].Name := 'confirm';
  Spec[2].Typ := ptBoolean;
  Spec[2].Required := True;
  Spec[2].Description := 'must be true: this writes files and decides which project file the IDE holds';
end;

function TSaveProjectAsTool.Body(aArgs: TJSONObject; out aErr: string): string;
var
  written: TStringList;
  note, err: string;
  i: Integer;
begin
  aErr := '';
  if not aArgs.Get('confirm', False) then
    Exit('save_project_as writes a project folder and decides which project file the IDE holds: pass confirm=true to go ahead');
  written := TStringList.Create;
  try
    err := LMProjectSaveAs(PathArg(aArgs, 'dir'), aArgs.Get('base', ''),
      written, note);
    if err <> '' then
    begin
      if written.Count = 0 then Exit(err);
      Result := err + LineEnding + 'written before the stop:' + LineEnding;
      for i := 0 to written.Count - 1 do
        Result += '  ' + written[i] + LineEnding;
      Exit;
    end;
    Result := 'the project is a real project now.' + LineEnding + note;
    if written.Count > 0 then
    begin
      Result += LineEnding + 'files written:' + LineEnding;
      for i := 0 to written.Count - 1 do
        Result += '  ' + written[i] + LineEnding;
    end;
    Result += 'Nothing else was saved: an editor that was left with changes still holds them, and save_file moves one of them to the disk.';
  finally
    written.Free;
  end;
end;

constructor TProjectAddFileTool.Create;
begin
  inherited Create('project_add_file',
    'Adds an existing file (e.g. a new .pas unit) to the active project and saves the project. Set add_to_uses=true to insert it into the main program uses clause.');
  SetLength(Spec, 2);
  Spec[0].Name := 'filename'; Spec[0].Typ := ptPath; Spec[0].Required := True;
  Spec[0].Description := 'file path (absolute)';
  Spec[1].Name := 'add_to_uses'; Spec[1].Typ := ptBoolean; Spec[1].Required := False;
  Spec[1].Description := 'also add to project uses clause (default false)';
end;

function TProjectAddFileTool.Body(aArgs: TJSONObject; out aErr: string): string;
var
  e: string;
  fn: string;
begin
  aErr := '';
  fn := PathArg(aArgs, 'filename');
  e := IdeApi.AddFileToProject(fn, aArgs.Get('add_to_uses', False));
  if e <> '' then Exit(e);
  Result := 'added to project: ' + fn;
end;

constructor TProjectRemoveFileTool.Create;
begin
  inherited Create('project_remove_file',
    'Removes a file from the active project (does not delete it from disk) and saves the project.');
  SetLength(Spec, 1);
  Spec[0].Name := 'filename'; Spec[0].Typ := ptPath; Spec[0].Required := True;
  Spec[0].Description := 'file path (absolute)';
end;

function TProjectRemoveFileTool.Body(aArgs: TJSONObject; out aErr: string): string;
var
  e: string;
  fn: string;
begin
  aErr := '';
  fn := PathArg(aArgs, 'filename');
  e := IdeApi.RemoveFileFromProject(fn);
  if e <> '' then Exit(e);
  Result := 'removed from project: ' + fn;
end;

constructor TAddSearchPathTool.Create;
begin
  inherited Create('add_search_path',
    'Adds a unit search path to the active project compiler options and saves '
    + 'the project. The entry is written relative to the project folder when '
    + 'both share a root, so a project copied to another machine keeps working; '
    + 'the reply says which form ended up in the project file.');
  SetLength(Spec, 1);
  Spec[0].Name := 'path'; Spec[0].Typ := ptPath; Spec[0].Required := True;
  Spec[0].Description := 'directory path (absolute)';
end;

function TAddSearchPathTool.Body(aArgs: TJSONObject; out aErr: string): string;
var
  e, written: string;
  pa: string;
  rel: Boolean;
begin
  aErr := '';
  pa := PathArg(aArgs, 'path');
  e := IdeApi.AddSearchPath(pa, written);
  if e <> '' then Exit(e);
  {The message indicates the form that is in the project file – otherwise it says
    A path that the file will never carry. 'relative' is a piece without
    Root: no leading disconnector and no drive letter before the ':'}
  rel := (written <> '') and (written[1] <> '/') and
         not ((Length(written) >= 2) and (written[2] = ':'));
  if written = '' then written := pa;
  if rel then
    Result := 'search path added: ' + written +
      ' (relative to the project folder)'
  else
    Result := 'search path added: ' + written;
end;

constructor TClearBuildMessagesTool.Create;
begin
  inherited Create('clear_build_messages',
    'Clears the IDE build/message window so the next build starts with a clean log.');
  SetLength(Spec, 0);
end;

function TClearBuildMessagesTool.Body(aArgs: TJSONObject; out aErr: string): string;
var
  e: string;
begin
  aErr := '';
  e := IdeApi.ClearBuildMessages;
  if e <> '' then Exit(e);
  Result := 'messages cleared';
end;

constructor TOpenProjectTool.Create;
begin
  inherited Create('open_project',
    'Opens a project file (.lpi) in the IDE, replacing the current project. '
    + 'A project that was never saved blocks this on purpose, because the IDE '
    + 'would ask where to put it; with discard_unsaved the empty standard '
    + 'project the IDE makes when it starts without one is given up quietly - '
    + 'nothing is asked and nothing of value is lost, because such a project '
    + 'has no file at all.');
  SetLength(Spec, 2);
  Spec[0].Name := 'filename'; Spec[0].Typ := ptPath; Spec[0].Required := True;
  Spec[0].Description := 'path to the .lpi project file';
  Spec[1].Name := 'discard_unsaved'; Spec[1].Typ := ptBoolean;
  Spec[1].Required := False;
  Spec[1].Description := 'give up a project without a file on disk instead of refusing it';
end;

function TOpenProjectTool.Body(aArgs: TJSONObject; out aErr: string): string;
var
  e: string;
  fn: string;
  regErr: string;
begin
  aErr := '';
  fn := PathArg(aArgs, 'filename');
  if FileExists(fn) and not DiskFileIsRegular(fn, regErr) then
    Exit('open_project refused: ' + regErr);
  e := IdeApi.OpenProject(fn, aArgs.Get('discard_unsaved', False));
  if e <> '' then
  begin
    if Pos('no file on the disk', e) > 0 then
      e := e + ' This tool has a third way: discard_unsaved with true gives '
        + 'that empty project up - the IDE asks nothing about it, because '
        + 'there is no file to put anywhere.';
    Exit(e);
  end;
  Result := 'opened project: ' + fn;
end;

constructor TCloseProjectTool.Create;
begin
  inherited Create('close_project',
    'Closes the currently open project (saves modified files first). A project '
    + 'with no file on disk is refused unless discard_unsaved is set: the IDE '
    + 'would otherwise ask where to save it, and the empty standard project of '
    + 'a fresh IDE is exactly that case.');
  SetLength(Spec, 1);
  Spec[0].Name := 'discard_unsaved'; Spec[0].Typ := ptBoolean;
  Spec[0].Required := False;
  Spec[0].Description := 'give up a project that has no file on disk';
end;

function TCloseProjectTool.Body(aArgs: TJSONObject; out aErr: string): string;
var
  e: string;
begin
  aErr := '';
  e := IdeApi.CloseProject(aArgs.Get('discard_unsaved', False));
  if e <> '' then
  begin
    if Pos('no file on the disk', e) > 0 then
      e := e + ' This tool has a third way: discard_unsaved with true gives '
        + 'that empty project up - the IDE asks nothing about it, because '
        + 'there is no file to put anywhere.';
    Exit(e);
  end;
  Result := 'project closed';
end;

constructor TIDEWindowsTool.Create;
begin
  inherited Create('ide_windows',
    'Which windows the IDE has on screen just now, in the order the screen keeps '
    + 'them: title, class, whether it is visible, and whether it is a question '
    + 'waiting for an answer. An unanswered question holds the IDE still, so '
    + 'this is where to look when a tool stops answering. ide_close_window takes '
    + 'one of them away.');
  Writing := False;
  ResultCharBudget := 6000;
end;

function TIDEWindowsTool.Body(aArgs: TJSONObject; out aErr: string): string;
var
  o, fo: TJSONObject;
  arr: TJSONArray;
  f: TForm;
  i, waiting: Integer;
begin
  aErr := '';
  arr := TJSONArray.Create;
  waiting := 0;
  for i := 0 to Screen.FormCount - 1 do
  begin
    f := Screen.Forms[i];
    if f = nil then Continue;
    fo := TJSONObject.Create;
    fo.Add('index', i);
    fo.Add('title', f.Caption);
    fo.Add('class', f.ClassName);
    fo.Add('visible', f.IsVisible);
    if f = Application.MainForm then
      fo.Add('kind', 'the main window of the IDE')
    else if fsModal in f.FormState then
    begin
      fo.Add('kind', 'a question that waits for an answer');
      Inc(waiting);
    end
    else
      fo.Add('kind', 'a window of the IDE');
    arr.Add(fo);
  end;
  o := TJSONObject.Create;
  o.Add('window_count', arr.Count);
  o.Add('windows', arr);
  if waiting > 0 then
    o.Add('note', IntToStr(waiting) + ' of them wait for an answer. While such '
      + 'a question stands, the IDE does nothing else - ide_close_window with '
      + 'its index ends it, and cancel is the answer that gets given unless '
      + 'another is asked for.')
  else
    o.Add('note', 'nothing on screen waits for an answer right now.');
  Result := o.FormatJSON;
  o.Free;
end;

constructor TIDEWindowCloseTool.Create;
begin
  inherited Create('ide_close_window',
    'Takes one window off the screen, by the index out of ide_windows: a '
    + 'question of the IDE that nobody answered, the panel of a program that '
    + 'finished, a dialog left behind. For a question, "answer" says how it is '
    + 'answered - cancel, ok, yes or no - and cancel is what happens when no '
    + 'answer is given. Needs "confirm": true. The main window of the IDE cannot '
    + 'be closed this way.');
  Writing := True;
  SetLength(Spec, 3);
  Spec[0].Name := 'index'; Spec[0].Typ := ptInteger;
  Spec[0].Required := True;
  Spec[0].Description := 'which window, out of ide_windows';
  Spec[1].Name := 'answer'; Spec[1].Typ := ptString;
  Spec[1].Required := False;
  Spec[1].Description := 'for a question window: cancel (the default), ok, yes '
    + 'or no';
  Spec[2].Name := 'confirm'; Spec[2].Typ := ptBoolean;
  Spec[2].Required := True;
  Spec[2].Description := 'must be true: a window goes away';
end;

function TIDEWindowCloseTool.Body(aArgs: TJSONObject; out aErr: string): string;
var
  idx: Integer;
  ans, title, want: string;
  f: TForm;
  o: TJSONObject;
  mr: TModalResult;
begin
  aErr := '';
  if Screen = nil then
  begin
    aErr := 'the IDE has no screen to look at right now';
    Exit('');
  end;
  idx := aArgs.Get('index', -1);
  if (idx < 0) or (idx >= Screen.FormCount) then
  begin
    aErr := 'no window carries the index ' + IntToStr(idx) + ' - ide_windows '
      + 'numbers them from 0 to ' + IntToStr(Screen.FormCount - 1);
    Exit('');
  end;
  f := Screen.Forms[idx];
  if f = nil then
  begin
    aErr := 'the window at index ' + IntToStr(idx) + ' is gone already';
    Exit('');
  end;
  if f = Application.MainForm then
  begin
    aErr := 'the window at this index is the main window of the IDE: closing it '
      + 'closes the IDE and the MCP service with it. That step stays with the '
      + 'user.';
    Exit('');
  end;
  if aArgs.Get('confirm', False) <> True then
  begin
    aErr := 'closing a window needs "confirm": true - the window is gone '
      + 'afterwards, and the IDE does not ask again.';
    Exit('');
  end;
  ans := LowerCase(Trim(aArgs.Get('answer', 'cancel')));
  mr := mrCancel;
  want := 'cancel';
  if ans = 'ok' then
  begin
    mr := mrOk;
    want := 'ok';
  end
  else if ans = 'yes' then
  begin
    mr := mrYes;
    want := 'yes';
  end
  else if ans = 'no' then
  begin
    mr := mrNo;
    want := 'no';
  end
  else if (ans = 'cancel') or (ans = 'close') then
  begin
    mr := mrCancel;
    want := 'cancel';
  end
  else
  begin
    aErr := 'answer has to be cancel, ok, yes or no - not "' + ans + '"';
    Exit('');
  end;
  title := f.Caption;
  if fsModal in f.FormState then
    f.ModalResult := mr
  else
    f.Close;
  o := TJSONObject.Create;
  o.Add('window', title);
  o.Add('answer', want);
  o.Add('note', 'the window was asked to go away; ide_windows shows whether it '
    + 'did, and a question that the IDE asked on purpose stays in the IDE''s own '
    + 'memory as answered');
  Result := o.FormatJSON;
  o.Free;
end;
{--- Form designer: the public IDE interface --------------------------------------------------}

type
  TDesignerShowFormTool = class(TMainTool)
  public
    constructor Create;
    function Body(aArgs: TJSONObject; out aErr: string): string; override;
  end;

  TDesignerControlTool = class(TMainTool)
    FWrite: Boolean;
  public
    constructor Create(const aName, aDescription: string; aWrite: Boolean);
    function WritesFor(aArgs: TJSONObject): Boolean; override;
    function Body(aArgs: TJSONObject; out aErr: string): string; override;
  end;

constructor TDesignerShowFormTool.Create;
begin
  inherited Create('ide_show_form',
    'Switches the IDE to the form designer of the current unit. Use it after '
    + 'open_file on a form unit when designer_list_controls says no form is '
    + 'current.');
  Writing := False;
  SetLength(Spec, 0);
end;

function TDesignerShowFormTool.Body(aArgs: TJSONObject; out aErr: string): string;
var
  e: string;
  d: TIDesigner;
begin
  aErr := '';
  if FormEditingHook <> nil then
  begin
    d := FormEditingHook.GetCurrentDesigner;
    if d <> nil then
      Exit('the form designer is already current');
  end;
  e := IdeApi.RunIdeCommand(ecToggleFormUnit, 'switch to the form designer');
  if e <> '' then Exit(e);
  Result := 'asked the IDE to switch to the form designer; designer_list_controls '
    + 'now names the form it carries';
end;

function DesignerReady(out aDesigner: TComponentEditorDesigner; out aErr: string): Boolean;
var
  d: TIDesigner;
  i: Integer;
  cand: TComponentEditorDesigner;
begin
  Result := False;
  aErr := '';
  aDesigner := nil;
  if FormEditingHook = nil then
  begin
    aErr := 'this IDE has no form-editing hook: open a form or a data module in '
      + 'the designer first';
    Exit;
  end;
  {The IDE takes the designer out of the current window. After an access
    the current window may again be the source code; The designer remains
    but loaded and is still readable via designer[i].}
  d := FormEditingHook.GetCurrentDesigner;
  if (d is TComponentEditorDesigner)
    and (TComponentEditorDesigner(d).LookupRoot <> nil)
    and (TComponentEditorDesigner(d).Form <> nil) then
  begin
    aDesigner := TComponentEditorDesigner(d);
    Result := True;
    Exit;
  end;
  if d = nil then
  begin
    if IdeApi.RunIdeCommand(ecToggleFormUnit, 'switch to the form designer') = '' then
      d := FormEditingHook.GetCurrentDesigner;
  end;
  if (d is TComponentEditorDesigner)
    and (TComponentEditorDesigner(d).LookupRoot <> nil)
    and (TComponentEditorDesigner(d).Form <> nil) then
  begin
    aDesigner := TComponentEditorDesigner(d);
    Result := True;
    Exit;
  end;
  for i := 0 to FormEditingHook.DesignerCount - 1 do
  begin
    if not (FormEditingHook.Designer[i] is TComponentEditorDesigner) then Continue;
    cand := TComponentEditorDesigner(FormEditingHook.Designer[i]);
    if (cand.LookupRoot <> nil) and (cand.Form <> nil) then
    begin
      aDesigner := cand;
      Result := True;
      Exit;
    end;
  end;
  aErr := 'no form is current in the designer';
end;

function FindDesignerComponent(aRoot: TComponent; const aName: string): TComponent;
var
  i: Integer;
  c: TComponent;
begin
  Result := nil;
  if (aRoot = nil) or (aName = '') then Exit;
  if CompareText(aRoot.Name, aName) = 0 then Exit(aRoot);
  for i := 0 to aRoot.ComponentCount - 1 do
  begin
    c := aRoot.Components[i];
    if c <> nil then
    begin
      Result := FindDesignerComponent(c, aName);
      if Result <> nil then Exit;
    end;
  end;
end;

procedure AddDesignerComponent(aRoot: TComponent; aList: TJSONArray);
var
  i: Integer;
  c: TComponent;
  o: TJSONObject;
begin
  for i := 0 to aRoot.ComponentCount - 1 do
  begin
    c := aRoot.Components[i];
    if c = nil then Continue;
    o := TJSONObject.Create;
    o.Add('name', c.Name);
    o.Add('class', c.ClassName);
    if c is TControl then
    begin
      o.Add('kind', 'control');
      o.Add('left', TControl(c).Left);
      o.Add('top', TControl(c).Top);
      o.Add('width', TControl(c).Width);
      o.Add('height', TControl(c).Height);
      if TControl(c).Parent <> nil then o.Add('parent', TControl(c).Parent.Name);
    end
    else
      o.Add('kind', 'component');
    if c.Owner <> nil then o.Add('owner', c.Owner.Name);
    aList.Add(o);
    AddDesignerComponent(c, aList);
  end;
end;

function DesignerClassNameToClass(const aName: string): TComponentClass;
var
  c: TClass;
begin
  Result := nil;
  if CompareText(aName, 'TButton') = 0 then Result := TComponentClass(TButton)
  else if CompareText(aName, 'TLabel') = 0 then Result := TComponentClass(TLabel)
  else if CompareText(aName, 'TEdit') = 0 then Result := TComponentClass(TEdit)
  else if CompareText(aName, 'TMemo') = 0 then Result := TComponentClass(TMemo)
  else if CompareText(aName, 'TCheckBox') = 0 then Result := TComponentClass(TCheckBox)
  else if CompareText(aName, 'TRadioButton') = 0 then Result := TComponentClass(TRadioButton)
  else if CompareText(aName, 'TListBox') = 0 then Result := TComponentClass(TListBox)
  else if CompareText(aName, 'TComboBox') = 0 then Result := TComponentClass(TComboBox)
  else if CompareText(aName, 'TScrollBar') = 0 then Result := TComponentClass(TScrollBar)
  else if CompareText(aName, 'TGroupBox') = 0 then Result := TComponentClass(TGroupBox)
  else if CompareText(aName, 'TPanel') = 0 then Result := TComponentClass(TPanel)
  else if CompareText(aName, 'TImage') = 0 then Result := TComponentClass(TImage)
  else
  begin
    c := GetClass(aName);
    if (c <> nil) and c.InheritsFrom(TComponent) then
      Result := TComponentClass(c);
  end;
end;

constructor TDesignerControlTool.Create(const aName, aDescription: string; aWrite: Boolean);
begin
  inherited Create(aName, aDescription);
  FWrite := aWrite;
  Writing := aWrite;
  if aName = 'designer_add_control' then
  begin
    SetLength(Spec, 7);
    Spec[0].Name := 'class'; Spec[0].Typ := ptString; Spec[0].Required := True;
    Spec[0].Description := 'TButton, TLabel, TEdit, TMemo, TCheckBox, TRadioButton, TListBox, TComboBox, TScrollBar, TGroupBox, TPanel, TImage, or a registered TComponent class';
    Spec[1].Name := 'name'; Spec[1].Typ := ptString; Spec[1].Required := False;
    Spec[1].Description := 'optional component name';
    Spec[2].Name := 'parent'; Spec[2].Typ := ptString; Spec[2].Required := False;
    Spec[2].Description := 'parent control name (default: root form)';
    Spec[3].Name := 'left'; Spec[3].Typ := ptInteger; Spec[3].Required := False;
    Spec[3].Description := 'left position (default 10)';
    Spec[4].Name := 'top'; Spec[4].Typ := ptInteger; Spec[4].Required := False;
    Spec[4].Description := 'top position (default 10)';
    Spec[5].Name := 'width'; Spec[5].Typ := ptInteger; Spec[5].Required := False;
    Spec[5].Description := 'width (default 0 = class default)';
    Spec[6].Name := 'height'; Spec[6].Typ := ptInteger; Spec[6].Required := False;
    Spec[6].Description := 'height (default 0 = class default)';
  end
  else if (aName = 'designer_delete_control') or (aName = 'designer_select_control') then
  begin
    SetLength(Spec, 1);
    Spec[0].Name := 'name'; Spec[0].Typ := ptString; Spec[0].Required := True;
    Spec[0].Description := 'component name shown by designer_list_controls';
  end
  else if aName = 'designer_get_property' then
  begin
    SetLength(Spec, 2);
    Spec[0].Name := 'component'; Spec[0].Typ := ptString; Spec[0].Required := True;
    Spec[0].Description := 'component name shown by designer_list_controls';
    Spec[1].Name := 'property'; Spec[1].Typ := ptString; Spec[1].Required := True;
    Spec[1].Description := 'published property name, e.g. Caption, Left, Visible';
  end
  else if (aName = 'designer_undo') or (aName = 'designer_redo') then
    SetLength(Spec, 0)
  else if aName = 'designer_set_property' then
  begin
    SetLength(Spec, 3);
    Spec[0].Name := 'component'; Spec[0].Typ := ptString; Spec[0].Required := True;
    Spec[0].Description := 'component name shown by designer_list_controls';
    Spec[1].Name := 'property'; Spec[1].Typ := ptString; Spec[1].Required := True;
    Spec[1].Description := 'published property name, e.g. Caption, Left, Visible';
    Spec[2].Name := 'value'; Spec[2].Typ := ptString; Spec[2].Required := True;
    Spec[2].Description := 'value as text; booleans true/false and numbers are parsed';
  end
  else
    SetLength(Spec, 0);
end;

function TDesignerControlTool.WritesFor(aArgs: TJSONObject): Boolean;
begin
  Result := FWrite;
end;

function TDesignerControlTool.Body(aArgs: TJSONObject; out aErr: string): string;
var
  d: TComponentEditorDesigner;
  root: TComponent;
  c: TComponent;
  cls: TComponentClass;
  compName, parentName, prop, value: string;
  x, y, w, h: Integer;
  arr: TJSONArray;
  o: TJSONObject;
  pi: PPropInfo;
  v, oldV: Variant;
  b: Boolean;
  i64: Int64;
  f: Double;
begin
  aErr := '';
  if not DesignerReady(d, aErr) then Exit('');
  root := d.LookupRoot;
  case Name of
    'designer_list_controls':
      begin
        o := TJSONObject.Create;
        arr := TJSONArray.Create;
        try
          o.Add('root', root.Name);
          o.Add('root_class', root.ClassName);
          AddDesignerComponent(root, arr);
          o.Add('controls', arr);
          o.Add('count', arr.Count);
          Result := o.FormatJSON;
        finally
          o.Free;
        end;
      end;
    'designer_add_control':
      begin
        compName := aArgs.Get('class', '');
        cls := DesignerClassNameToClass(compName);
        if cls = nil then
        begin
          aErr := 'unknown component class: ' + compName
            + ' (known: TButton, TLabel, TEdit, TMemo, TCheckBox, TRadioButton, '
            + 'TListBox, TComboBox, TScrollBar, TGroupBox, TPanel, TImage)';
          Exit;
        end;
        parentName := aArgs.Get('parent', '');
        if parentName = '' then
          parentName := root.Name;
        c := FindDesignerComponent(root, parentName);
        if (c = nil) or not (c is TWinControl) then
        begin
          aErr := 'parent control not found: ' + parentName;
          Exit;
        end;
        if not FormEditingHook.ParentAcceptsChildClass(c, cls, root) then
        begin
          aErr := 'the form designer refuses this child: ' + compName + ' in ' + parentName;
          Exit;
        end;
        x := aArgs.Get('left', 10);
        y := aArgs.Get('top', 10);
        w := aArgs.Get('width', 0);
        h := aArgs.Get('height', 0);
        c := FormEditingHook.CreateComponent(c, cls, '', x, y, w, h, False);
        if c = nil then
        begin
          aErr := 'the form designer refused to create ' + compName;
          Exit;
        end;
        if aArgs.Get('name', '') <> '' then
        try
          c.Name := aArgs.Get('name', '');
        except
          on E: Exception do
            aErr := 'created as ' + c.Name + '; the requested name was refused: ' + E.Message;
        end;
        {Without selection: the IDE updates its
          intermediate storage commands; On the GTK display, this leads to a
          Removed button to an AV. The component itself is already
          in the form and in the source text.}
        GlobalDesignHook.PersistentAdded(c, False);
        o := TJSONObject.Create;
        try
          o.Add('name', c.Name);
          o.Add('class', c.ClassName);
          o.Add('parent', parentName);
          o.Add('added', True);
          if aErr <> '' then o.Add('note', aErr);
          Result := o.FormatJSON;
        finally
          o.Free;
        end;
      end;
    'designer_delete_control':
      begin
        compName := aArgs.Get('name', '');
        c := FindDesignerComponent(root, compName);
        if c = nil then
        begin
          aErr := 'no component named ' + compName;
          Exit;
        end;
        if c = root then
        begin
          aErr := 'the root form itself cannot be deleted';
          Exit;
        end;
        try
          d.SelectOnlyThisComponent(c);
          if not d.DeleteSelection then
          begin
            aErr := 'the designer refused to delete ' + compName;
            Exit;
          end;
          Result := 'deleted control: ' + compName;
        except
          on E: Exception do
            aErr := 'the designer failed to delete ' + compName + ': ' + E.Message;
        end;
      end;
    'designer_select_control':
      begin
        compName := aArgs.Get('name', '');
        c := FindDesignerComponent(root, compName);
        if c = nil then
        begin
          aErr := 'no component named ' + compName;
          Exit;
        end;
        try
          d.SelectOnlyThisComponent(c);
          d.PropertyEditorHook.SelectOnlyThis(c);
          Result := 'selected: ' + compName;
        except
          on E: Exception do
            aErr := 'the designer refused to select ' + compName + ': ' + E.Message;
        end;
      end;
    'designer_get_property':
      begin
        compName := aArgs.Get('component', '');
        prop := aArgs.Get('property', '');
        c := FindDesignerComponent(root, compName);
        if c = nil then
        begin
          aErr := 'no component named ' + compName;
          Exit;
        end;
        pi := GetPropInfo(c, prop);
        if pi = nil then
        begin
          aErr := 'no published property ' + prop + ' on ' + c.ClassName;
          Exit;
        end;
        try
          o := TJSONObject.Create;
          o.Add('component', compName);
          o.Add('property', prop);
          o.Add('value', VarToStr(Variants.GetPropValue(c, pi, False)));
          Result := o.FormatJSON;
        finally
          o.Free;
        end;
      end;
    'designer_undo':
      begin
        if not d.CanUndo then
        begin
            aErr := 'the designer has nothing to undo';
          Exit;
        end;
        if d.Undo then Result := 'undo done' else aErr := 'the designer refused undo';
      end;
    'designer_redo':
      begin
        if not d.CanRedo then
        begin
          aErr := 'the designer has nothing to redo';
          Exit;
        end;
        if d.Redo then Result := 'redo done' else aErr := 'the designer refused redo';
      end;
    'designer_set_property':
      begin
        compName := aArgs.Get('component', '');
        prop := aArgs.Get('property', '');
        value := aArgs.Get('value', '');
        c := FindDesignerComponent(root, compName);
        if c = nil then
        begin
          aErr := 'no component named ' + compName;
          Exit;
        end;
        pi := GetPropInfo(c, prop);
        if pi = nil then
        begin
          aErr := 'no published property ' + prop + ' on ' + c.ClassName;
          Exit;
        end;
        case pi^.PropType^.Kind of
          tkInteger, tkInt64, tkQword:
            begin
              if not TryStrToInt64(value, i64) then
              begin
                aErr := 'not an integer: ' + value;
                Exit;
              end;
              v := i64;
            end;
          tkBool:
            begin
              if not TryStrToBool(value, b) then
              begin
                aErr := 'not a boolean: ' + value;
                Exit;
              end;
              v := b;
            end;
          tkFloat:
            begin
              if not TryStrToFloat(value, f) then
              begin
                aErr := 'not a number: ' + value;
                Exit;
              end;
              v := f;
            end;
          else
            v := value;
        end;
        try
          {The property must be as its own designer step in the
            standing back aisle list; without AddUndoAction marks Modified only
            the form as modified, and CanUndo remains false.}
          oldV := Variants.GetPropValue(c, pi, False);
          SetPropValue(c, pi, v);
          d.AddUndoAction(c, uopChange, True, prop, oldV, v);
          d.PropertyEditorHook.Modified(c, prop);
          Result := 'set ' + compName + '.' + prop + ' = ' + value;
        except
          on E: Exception do
            aErr := 'could not set ' + compName + '.' + prop + ': ' + E.Message;
        end;
      end;
    else
      aErr := 'unknown designer action';
  end;
end;

procedure RegisterIdeTools(aReg: TLMToolRegistry);
begin
  {The messages of the debugger from the beginning: an agent who later
    asks, should also see the change that happened before his first call.}
  DbgWatchNow;
  aReg.Add(TProjectInfoTool.Create);
  aReg.Add(TEditorListTool.Create);
  aReg.Add(TEditorReadTool.Create);
  aReg.Add(TEditorWriteTool.Create);
  aReg.Add(TEditorEditTool.Create);
  aReg.Add(TOpenFileTool.Create);
  aReg.Add(TFindDefinitionTool.Create);
  aReg.Add(TBuildProjectTool.Create);
  aReg.Add(TBuildStatusTool.Create);
  aReg.Add(TBuildMessagesTool.Create);
  aReg.Add(TIDEWindowsTool.Create);
  aReg.Add(TIDEWindowCloseTool.Create);
  aReg.Add(TDebugTool.Create('state', 'Returns the current debugger state (none/running/paused...).'));
  aReg.Add(TDebugTool.Create('run', 'Starts debugging the project and runs until stop/exit.'));
  aReg.Add(TDebugTool.Create('pause', 'Pauses the running debugged program.'));
  aReg.Add(TDebugTool.Create('step_over', 'Executes one source line (step over).'));
  aReg.Add(TDebugTool.Create('step_into', 'Steps into the called function.'));
  aReg.Add(TDebugTool.Create('step_out', 'Steps out of the current function.'));
  aReg.Add(TDebugTool.Create('stop', 'Stops the debugged program.'));
  aReg.Add(TBreakpointTool.Create);
  aReg.Add(TExceptionBreakpointsTool.Create);
  aReg.Add(TDebugBreakpointLogTool.Create);
  aReg.Add(TDesignerShowFormTool.Create);
  aReg.Add(TDesignerControlTool.Create('designer_list_controls',
    'Lists the components of the current form designer: names, classes, '
    + 'positions and parents. Reads only.', False));
  aReg.Add(TDesignerControlTool.Create('designer_add_control',
    'Adds a control to the open form designer, in Pascal source and in the '
    + 'live designer. The class is the LCL class, e.g. TButton.', True));
  aReg.Add(TDesignerControlTool.Create('designer_delete_control',
    'Deletes a component from the open form designer and from the Pascal source.',
    True));
  aReg.Add(TDesignerControlTool.Create('designer_select_control',
    'Selects a component in the open form designer (shows its properties).',
    False));
  aReg.Add(TDesignerControlTool.Create('designer_set_property',
    'Sets a published property of a designer component (via RTTI, marks the '
    + 'designer modified, keeps undo).', True));
  aReg.Add(TDesignerControlTool.Create('designer_get_property',
    'Returns one published property of a component in the current designer.',
    False));
  aReg.Add(TDesignerControlTool.Create('designer_undo',
    'Undoes the last designer step (component or property change).', True));
  aReg.Add(TDesignerControlTool.Create('designer_redo',
    'Redoes the last undone designer step.', True));
  aReg.Add(TDebugStateTool.Create);
  aReg.Add(TDebugFramesTool.Create);
  aReg.Add(TDbgInfoTool.Create('debugger_locals',
    'The local variables of the frame where the program stands, as the IDE''s own '
    + 'local window shows them: name, the type the debugger knows (`type`) and '
    + 'the value. A variable the program has not written yet shows whatever '
    + 'memory holds, and the line of the frame says whether the assignment ran; '
    + '`reported_by_debugger: error` marks a row the debugger itself refuses. '
    + 'The answer carries the rows in `locals[]`; a row the debugger cannot '
    + 'format yet has `value_kind` and `reported_by_debugger: no value yet`. '
    + 'Needs a stopped program (debug_breakpoint, debug_run); debugger_threads '
    + 'and debugger_frames say which thread and frame to ask for.', 'locals'));
  aReg.Add(TDbgInfoTool.Create('debugger_registers',
    'The CPU registers of the stopped program - name and value per register, '
    + 'with the thread and frame they belong to. The values come from the '
    + 'debugger the IDE runs, asked for the thread and frame you name (see '
    + 'debugger_threads, debugger_frames); a program that stands still answers. '
    + 'Every row also carries `flags`/`bits` for eflags and, where the value is '
    + 'a known integer register, `raw_bytes` and `size_bytes`; a register whose '
    + 'bytes cannot be derived carries `raw_note` instead of invented bytes.',
    'registers'));
  aReg.Add(TDbgInfoTool.Create('debugger_threads',
    'The threads of the program as its debugger reports them: id, OS id, number, '
    + 'name, running or paused, and where each one stands. Also names the thread '
    + 'the debugger looks at, which is the one locals and frames come from.',
    'threads'));
  aReg.Add(TDbgInfoTool.Create('debugger_evaluate',
    'Asks the debugger what an expression means in the place where the program '
    + 'stands: a variable, a field, a dereferenced pointer, an array element. '
    + 'One expression in `expression` or several at once in `expressions`, which '
    + 'then go out one after another because the debugger answers a single '
    + 'question at a time. The debugger answers in its own time, so this call '
    + 'only starts the question - debugger_values carries the answer a moment '
    + 'later.',
    'evaluate'));
  aReg.Add(TDbgInfoTool.Create('debugger_values',
    'The answers the debugger gave to debugger_evaluate: the time, whether it '
    + 'worked, the expression the answer belongs to (`asked`), which program '
    + 'start it came from (`run`), the type it found and the text. The answers '
    + 'stay in a ring, so nothing is lost between calls; rows of an earlier '
    + 'program start stay visible and carry a smaller run number. The rows are '
    + 'returned in `values[]`; `asked` names the expression, so answers can '
    + 'arrive out of order.', 'values'));
  aReg.Add(TDbgInfoTool.Create('debugger_set',
    'Writes a variable of the stopped program through the debugger: the name and '
    + 'the new value as text. Use it to walk a program past a state that would '
    + 'otherwise need a code change and a new run.', 'set'));
  aReg.Add(TDbgInfoTool.Create('debugger_events',
    'What the debugger reported since this IDE runs: every change of its state '
    + 'with the time, for example running -> paused or running -> stopped. This '
    + 'is how a finished or a failed session shows itself instead of an empty '
    + 'state.', 'events'));
  aReg.Add(TDbgInfoTool.Create('debugger_console',
    'The console of the debugged program: what it wrote since the last look. '
    + 'Only a console program is given a console by the IDE, and the answer says '
    + 'so when the program has none.', 'console'));
  aReg.Add(TDbgInfoTool.Create('debug_run_to_cursor',
    'Lets the program run to one named line without a breakpoint: the file and '
    + 'the line. The IDE runs to wherever its editor caret stands, so this call '
    + 'places the caret first and then starts - the short way through a function '
    + 'an agent does not want to step through line by line.', 'run_to_cursor'));
  aReg.Add(TDbgInfoTool.Create('debug_step_to_cursor',
    'Steps, line by line, to a named line: the same target as '
    + 'debug_run_to_cursor but entering every function on the way.',
    'step_to_cursor'));
  aReg.Add(TDbgInfoTool.Create('debugger_select_frame',
    'Chooses which frame of the call stack is the one being spoken about: from '
    + 'then on locals, expressions and registers come from that frame. The '
    + 'number is the index out of debugger_frames.', 'select_frame'));
  aReg.Add(TDbgInfoTool.Create('debug_detach',
    'The debugger lets go of the program and stops watching it while the program '
    + 'runs on under its own steam - the gentle way out of a session, where '
    + 'debug_stop takes the program with it.', 'detach'));
  aReg.Add(TDbgInfoTool.Create('debug_attach',
    'Takes over a program that already runs: give it the process number out of '
    + 'debugger_processes. The same path the IDE''s Run | Attach to Process '
    + 'dialog takes, without the dialog.', 'attach'));
  aReg.Add(TDbgInfoTool.Create('debugger_processes',
    'The programs the debugger could take over right now, with their process '
    + 'numbers - the list the IDE shows in its Attach dialog.', 'processes'));
  aReg.Add(TDbgInfoTool.Create('debug_console_input',
    'Types into the console of the program that stands under the debugger, so a '
    + 'console program can be walked through its own input prompts. Only a '
    + 'console program has such a console; the answer says when it has none.',
    'console_input'));
  aReg.Add(TSaveAllTool.Create);
  aReg.Add(TSaveFileTool.Create);
  aReg.Add(TSaveProjectAsTool.Create);
  aReg.Add(TProjectAddFileTool.Create);
  aReg.Add(TProjectRemoveFileTool.Create);
  aReg.Add(TAddSearchPathTool.Create);
  aReg.Add(TClearBuildMessagesTool.Create);
  aReg.Add(TOpenProjectTool.Create);
  aReg.Add(TCloseProjectTool.Create);
end;

{Write transfer for write file and edit file: the file is in a
  open editor, the IDE writes it through its own buffer and stores
  themselves. The IDE does not see the change as foreign on the plate
  and does not ask modally whether to reload; The agent edits
  Immediately via the IDE. Without an open editor, the core writes byte-accurately.
  The core calls this takeover from its worker thread: the editor access
  has to go into the IDE main thread, otherwise the worker thread speaks directly
  with the surface (GTK breaks off).}
type
  TEditorWriteJob = class
  public
    FileName: string;
    NewText: string;
    Done: Boolean;
    procedure Run;
  end;

procedure TEditorWriteJob.Run;
begin
  Inc(_EditorWriteTotal);
  if IsInMainThread then Inc(_EditorWriteInMain);
  Done := IdeApi.WriteFileThroughEditor(FileName, NewText);
end;

function IdeWriteThroughEditor(const aFileName: string;
  const aNewText: string): Boolean;
var
  job: TEditorWriteJob;
begin
  job := TEditorWriteJob.Create;
  try
    job.FileName := aFileName;
    job.NewText := aNewText;
    {Denied delivery = False: the core then writes itself byte-accurately
      on the disk (the path that applies without an open editor anyway) - a
      a closing IDE gets no UI access.}
    if RunOnMainThreadTimeout(@job.Run, ToolHandoffBudgetMs) then
      Result := job.Done
    else
      Result := False;
  finally
    job.Free;
  end;
end;

{After writing the core, the IDE brings its code buffer to the
  Stand of the plate. Otherwise, she sees the file as foreign and asks
  the next building modal according to "files on the data carrier were changed";
  The agent run is then up to one click. The buffer access belongs to the
  IDE main thread (see editor takeover above).}
type
  TBufferRefreshJob = class
  public
    FileName: string;
    Done: Boolean;
    {the state of the buffer at the moment when the core is finished
      has - only from this the practical situation can be proven from the point of view}
    HadBuffer: Boolean;
    WasModified: Boolean;
    procedure Run;
  end;

procedure TBufferRefreshJob.Run;
begin
  Inc(_BufferRefreshTotal);
  if IsInMainThread then Inc(_BufferRefreshInMain);
  HadBuffer := IdeApi.CodeBufferExistsForFile(FileName);
  WasModified := IdeApi.CodeBufferIsModified(FileName);
  Done := IdeApi.RefreshCodeBufferFromDisk(FileName);
  if Done then Inc(_BufferRefreshDone);
  _RefreshSeen := True;
  _RefreshHadBuffer := HadBuffer;
  _RefreshWasModified := WasModified;
  _RefreshDoneFlag := Done;
end;

procedure IdeAfterDiskWrite(const aFileName: string);
var
  job: TBufferRefreshJob;
  why: string;
begin
  job := TBufferRefreshJob.Create;
  try
    job.FileName := aFileName;
    {Denied delivery: the IDE closes, its buffer then interests
      No one anymore. The numerator remains unmoved, the practical situation is not
      simulated.}
    if not RunOnMainThreadTimeout(@job.Run, ToolHandoffBudgetMs) then
      LogLn(llWarn, 'lm.tools.ide: the code buffer for "' + aFileName +
        '" was not refreshed: the IDE did not answer the call in time')
    else if not job.Done then
    begin
      {Without this message, the reason is later not to reconstruct, and
        the sequence is shown in the running IDE: the IDE holds the file for
        "modified on the data carrier" and asks before the next construction modal
        a building then looks like a Haengen (82 s on 2026-11-14).}
      if job.HadBuffer and job.WasModified then
        why := 'the IDE editor holds its own unsaved changes for it'
      else if not job.HadBuffer then
        why := 'the IDE holds no code buffer for it'
      else
        why := 'the IDE refused the reload';
      LogLn(llInfo, 'lm.tools.ide: the code buffer for "' + aFileName +
        '" was not refreshed: ' + why + ' - before its next build the IDE may '
        + 'ask in a dialog whether to reload the file');
    end;
  finally
    job.Free;
  end;
end;

function EditorWriteTotalCount: Integer;
begin
  Result := _EditorWriteTotal;
end;

{What the IDE wears for a file, if that is something other than the disk:
  an editor with its own unstored changes, or a source that
  not on the record (a never saved project, one after the
  Open the file. read file, write file and edit file ask for this,
  before they read or write - otherwise an agent writes over irrevocably
  the work that the user currently has in his editor.}
type
  TBufferStateJob = class
  public
    FileName: string;
    WantText: Boolean;   {True = also show the pure reading version of the editor}
    Found: Boolean;
    Why: string;
    BufferText: string;
    BufferOnly: Boolean;
    procedure Run;
  end;

procedure TBufferStateJob.Run;
var
  idx: Integer;
  onDisk: Boolean;
begin
  onDisk := FileExists(FileName);
  {Asking for the exact name is not enough here: a never stored
    Project runs its editors under naked names, and the caller arrives
    Usually with the full path. Same reference as in the writer.}
  idx := IdeApi.EditorIndexOfSameFile(FileName);
  if idx >= 0 then
  begin
    {A source without a disk file always pays - their only carrier is the
      Editor, whether his text is saved or not. An editor with the
      Plate agrees, pays only when expressively asked for his text
      will.}
    if (not onDisk) or IdeApi.EditorModified(idx) or WantText then
    begin
      Found := True;
      BufferText := IdeApi.EditorText(idx);
      BufferOnly := not onDisk;
      if BufferOnly then
        Why := 'it has no file on disk: the open IDE editor is its only carrier'
      else if IdeApi.EditorModified(idx) then
        Why := 'the open IDE editor holds changes that are not on the disk'
      else
        Why := 'the IDE editor holds this text';
    end;
    Exit;
  end;
  {not an open editor, but a CodeTools buffer: a modified buffer
    pays, a pure reading version of the disk file status only on question.}
  if not IdeApi.CodeBufferExistsForFile(FileName) then Exit;
  if (not onDisk) or IdeApi.CodeBufferIsModified(FileName) or WantText then
  begin
    Found := True;
    BufferText := IdeApi.CodeBufferText(FileName);
    BufferOnly := not onDisk;
    if BufferOnly then
      Why := 'it has no file on disk: the IDE code buffer is its only carrier'
    else if IdeApi.CodeBufferIsModified(FileName) then
      Why := 'the IDE code buffer holds changes that are not on the disk'
    else
      Why := 'the IDE code buffer holds this text';
  end;
end;

function IdeBufferConflict(const aFileName: string; out aWhy: string;
  out aBufferText: string; out aBufferOnly: Boolean): Boolean;
var
  job: TBufferStateJob;
begin
  aWhy := '';
  aBufferText := '';
  aBufferOnly := False;
  Result := False;
  job := TBufferStateJob.Create;
  try
    job.FileName := aFileName;
    {Denied surrender (the IDE is closing): then the IDE knows nothing,
      So there's no reason to stop a reading or writing tool.}
    if not RunOnMainThreadTimeout(@job.Run, ToolHandoffBudgetMs) then Exit;
    Result := job.Found;
    aWhy := job.Why;
    aBufferText := job.BufferText;
    aBufferOnly := job.BufferOnly;
  finally
    job.Free;
  end;
end;

function IdeBufferText(const aFileName: string; out aText: string): Boolean;
var
  job: TBufferStateJob;
begin
  aText := '';
  Result := False;
  job := TBufferStateJob.Create;
  try
    job.FileName := aFileName;
    job.WantText := True;
    {Refused handover: the IDE knows nothing, so no text.}
    if not RunOnMainThreadTimeout(@job.Run, ToolHandoffBudgetMs) then Exit;
    if not job.Found then Exit;
    aText := job.BufferText;
    Result := True;
  finally
    job.Free;
  end;
end;

function EditorWriteMainThreadCount: Integer;
begin
  Result := _EditorWriteInMain;
end;

function BufferRefreshTotalCount: Integer;
begin
  Result := _BufferRefreshTotal;
end;

function BufferRefreshMainThreadCount: Integer;
begin
  Result := _BufferRefreshInMain;
end;

function BufferRefreshDoneCount: Integer;
begin
  Result := _BufferRefreshDone;
end;

procedure BufferRefreshState(aList: TStrings);
begin
  if not _RefreshSeen then Exit;
  aList.Add('dw_buf_has=' + BoolToStr(_RefreshHadBuffer, True));
  aList.Add('dw_buf_mod=' + BoolToStr(_RefreshWasModified, True));
  aList.Add('dw_refresh_result=' + BoolToStr(_RefreshDoneFlag, True));
end;

initialization
  SetExternalWriter(@IdeWriteThroughEditor);
  SetAfterDiskWriteHook(@IdeAfterDiskWrite);
  SetBufferConflictQuery(@IdeBufferConflict);
  SetBufferTextQuery(@IdeBufferText);

finalization
  SetExternalWriter(nil);
  SetAfterDiskWriteHook(nil);
  SetBufferConflictQuery(nil);
  SetBufferTextQuery(nil);

end.
