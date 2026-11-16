{ lazagent_mcp – lm.tools.ide (Ebene 4)
  IDE-Werkzeuge fuer den Agenten: Projekt-Info, Editor lesen/schreiben,
  Build mit Compiler-Meldungen, Debugger. Rufen ausschliesslich lm.ideapi
  auf (Adapter-Kapselung).

  Wichtig: der Agent-Loop laeuft in einem Worker-Thread; alle IDE-Zugriffe
  werden ueber lm.maintread in den Main-Thread gespiegelt. }
unit lm.tools.ide;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpjson, SyncObjs,
  lm.tools, lm.jsonrpc, lm.ideapi, lm.maintread, lm.procutil, lm.tools.fs,
  lm.roots;

procedure RegisterIdeTools(aReg: TLMToolRegistry);

{ Zahl der Editor-Uebernahmen von write_file/edit_file insgesamt und davon
  die im IDE-Hauptthread liefen. }
function EditorWriteTotalCount: Integer;
function EditorWriteMainThreadCount: Integer;

{ Zahl der Puffer-Nachladevorgaenge nach einem Platten-Schreiben des Kerns:
  insgesamt, davon im IDE-Hauptthread, davon erfolgreich abgeschlossen. }
function BufferRefreshTotalCount: Integer;
function BufferRefreshMainThreadCount: Integer;
function BufferRefreshDoneCount: Integer;

{ Der Pufferstand aus dem Augenblick des Schreibens: lag die Datei ueberhaupt
  im Puffer der IDE, hatte sie eigene ungespeicherte Aenderungen, und war das
  Nachladen erfolgreich. }
procedure BufferRefreshState(aList: TStrings);

implementation

uses
  lm.log, lm.textscan, lm.projectpaths, lm.projops, lm.dbg,
  { Forms bringt Screen und Application - die Fenster der IDE sieht nur so. Achtung:
    LCLType darf hier nicht dazu, es erklaert TCriticalSection als PtrUInt
    (lcl/lcltype.pp:70) und zerstoert damit die SyncObjs-Klasse weiter unten in
    dieser Einheit. }
  Forms, Controls, System.UITypes;

var
  { Die Editor-Uebernahme zaehlt ihre Laeufe und davon die im Hauptthread. }
  _EditorWriteTotal: Integer = 0;
  _EditorWriteInMain: Integer = 0;
  _RefreshSeen: Boolean = False;
  _RefreshHadBuffer: Boolean = False;
  _RefreshWasModified: Boolean = False;
  _RefreshDoneFlag: Boolean = False;
  _BufferRefreshTotal: Integer = 0;
  _BufferRefreshInMain: Integer = 0;
  _BufferRefreshDone: Integer = 0;

{ Ein Pfad-Argument so, wie das Modell es schreibt: '~' und '~/...' am Anfang
  stehen fuer das Home-Verzeichnis. Ohne Aufloesung sucht die IDE nach einer
  Datei mit einer Tilde im Namen und findet nichts. }
function PathArg(aArgs: TJSONObject; const aName: string): string;
begin
  Result := ExpandUserHome(aArgs.Get(aName, ''));
end;

type
  { Basisklasse: fuehrt Body() synchron im Main-Thread aus. }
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
  { Befunde ID-01 und MR-01: die Uebergabe kann verworfen sein (die IDE
    schliesst). Ein leeres Ergebnis als Erfolg melden ware ein halber Schritt
    in der Sitzungsdatei - also eine klare Absage an den Lauf. } 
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

{ --- project_info --- }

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
  Writing := False;  { liest nur - der Read-only-Schalter der Einstellungen laesst es immer zu }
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
    { Ein nie gespeichertes Projekt hat keine Projektdatei und damit keinen
      eigenen Ordner; seine Eintraege sind relative Tragenamen ('unit1.pas'),
      und das Arbeitsverzeichnis der IDE ist selten der Ort, an dem die Dateien
      liegen. Dasselbe Aufloesen, das find_usages und hover_info benutzen, gilt
      auch hier: ohne es ist 'exists' bei so einem Eintrag immer False, und das
      Modell laeuft einer Spur nach, deren Datei langst da ist - nur nicht auf
      der Platte. }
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
        { Nicht jede eingetragene Datei liegt auf diesem Rechner: ein Projekt,
          das auf einer anderen Maschine angelegt wurde, behaelt Eintraege wie
          C:/lazarus/fpc/... und haengt sie an den Projektordner an. Ohne dieses
          Flag jagt das Modell einer Spur nach, die hier nicht existiert. }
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
    { Die Suchpfade des Projekts als die Ordner, die diese IDE wirklich
      absucht: die IDE loest ihre eigenen Makros auf ($(ProjOutDir),
      $(ProjectDir), $(LazarusDir)) — genau wie beim Bauen — und setzt
      relative Eintraege gegen den Projektordner. Was hier keinen Ordner
      nennt, steht in search_path_problems wieder (die Projektdatei kennt
      jeden Eintrag in ihrer eigenen Schreibweise, und die steht in der
      Meldung). Vorher stand hier die rohe Liste der Projektdatei, und
      exists war die Frage, ob ein Ordner mit genau diesem Text im
      Arbeitsverzeichnis der IDE liegt: ein $(ProjOutDir) war damit immer
      falsch, ein relativer Eintrag hing vom Startverzeichnis ab. }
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

{ --- editor_list --- }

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
  Writing := False;  { liest nur - der Read-only-Schalter der Einstellungen laesst es immer zu }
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

{ --- editor_read --- }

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
  Writing := False;  { liest nur - der Read-only-Schalter der Einstellungen laesst es immer zu }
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

{ --- editor_write --- }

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
  { Was die Oberflaeche daraus zeigt (Diff und Zaehler), sieht das Modell nicht. }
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

{ --- open_file --- }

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
  Writing := False;  { liest nur - der Read-only-Schalter der Einstellungen laesst es immer zu }
  SetLength(Spec, 2);
  Spec[0].Name := 'filename'; Spec[0].Typ := ptPath; Spec[0].Required := True;
  Spec[0].Description := 'file path';
  Spec[1].Name := 'line'; Spec[1].Typ := ptInteger; Spec[1].Required := False;
  Spec[1].Description := '1-based line to jump to';
end;

function TOpenFileTool.Body(aArgs: TJSONObject; out aErr: string): string;
var
  e, fn, shown, nm: string;
  idx, i, before: Integer;
begin
  aErr := '';
  fn := PathArg(aArgs, 'filename');
  { Nachgemessen, nicht aus den Schaltern gefolgert: die IDE trage sich beim
    Oeffnen einer Pascal-Datei gern selbst als Projekteinheit ein, und das steht
    dann danach im Projekt - auch wenn wir ofAddToProject weggelassen haben. }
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
  { Nachmessen, nicht glauben: die IDE nennt einen wiederhergestellten Editor
    manchmal nur mit dem Tragenamen, und damit arbeitet alles Weitere. }
  idx := IdeApi.EditorIndexOfFile(fn);
  if idx < 0 then
    Exit('the IDE reports the file as open but lists no editor for ' + fn +
      ' - check editor_list');
  shown := IdeApi.EditorFileName(idx);
  Result := 'opened: ' + shown;
  if not SameText(shown, fn) then
    Result := Result + ' (asked as: ' + fn + ')';
  { Was die IDE beim Oeffnen am Projekt geaendert hat, muss in der Antwort
    stehen: ein gelesenes File ist nicht einfach nur gelesen worden. }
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

{ --- find_definition --- }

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
  Writing := False;  { liest nur - der Read-only-Schalter der Einstellungen laesst es immer zu }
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
  e := IdeApi.OpenFile(fn, 0);  { sicherstellen, dass Datei geoeffnet/geladen ist }
  { OpenFile-Fehler ist okay: CodeTools kann die Datei auch vom Disk laden. }
  if IdeApi.FindDefinition(fn, aArgs.Get('line', 0), aArgs.Get('column', 0),
      aArgs.Get('identifier', ''), e, fileOut, ln, col) then
    Exit('defined at ' + fileOut + ':' + IntToStr(ln) + ':' + IntToStr(col));
  { Faellt auf die Deklarationszeilen im Projekt zurueck, wenn CodeTools die
    Einheiten nicht aufloest. In dieser Installation passiert das regelmaessig:
    das installierte fpc-src 3.2.2 hat rtl/objpas nur als Ordner, deshalb
    endet die Suche mit 'Unit nicht gefunden: ObjPas'. Ohne diesen Nachschlag
    antwortet das Werkzeug mit einem halben Fehler und der Agent sieht die
    Deklaration nirgends — gemessen am 2026-11-14 mit Twice in ucall.pas. }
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

{ --- build_project / build_status: der Bau im Hintergrund -------------
  Der IDE-Bau (LazarusIDE.DoBuildProject, ide/main.pp:6909) blockiert den
  IDE-Hauptthread, bis der Compiler-Prozess fertig ist - bei einem grossen
  Projekt Minuten. Ein MCP-Client wartet pro Anfrage aber nur 60 s
  (ref/pi/packages/coding-agent/src/extensions/mcp/runtime.ts:
  DEFAULT_TIMEOUT_SECONDS = 60). Ein blockender build_project waere nach einem
  langen Bau ein Client-Fehler ohne Aussage, und das IDE-Fenster waere waehrend
  der Wartezeit nicht bedienbar.
  Darum laeuft der Bau in einem eigenen Worker-Thread, der die IDE-Aktion wie
  jedes andere IDE-Werkzeug per RunOnMainThread uebergibt. build_project wartet
  nur `wait_ms` (Default 20 s) und meldet dann `status: running`; der Worker
  bleibt bis zum Bau-Ende am Leben und traegt das Ergebnis in seinem Job-Objekt.
  Waehrend des Baus pumpt die IDE Nachrichten
  (components/buildintf/ideexterntoolintf.pas:949 TExternalToolGroup.WaitForExit
  -> ide/exttoolside.pas:108 Application.ProcessMessages), deshalb kommen
  build_status und build_messages auch mitten im Bau durch. }

type
  TBuildJob = class
  public
    Id: Integer;
    BuildAll: Boolean;
    StartMs: QWord;
    { Alle folgenden Felder nur unter _BuildLck lesen und schreiben. }
    Running: Boolean;
    Done: Boolean;
    Success: Boolean;
    ErrCount: Integer;
    WarnCount: Integer;
    Status: string;     { Fehler von BuildProject selbst }
    Error: string;      { Handoff wurde verweigert o.a. }
  end;

  { Der Bau-Ablaeufer: uebergibt die IDE-Aktion in den Hauptthread und wartet. }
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
  _CurBuild: TBuildJob = nil;   { der laufende oder der letzte abgeschlossene }

procedure EnsureBuildLock;
begin
  if _BuildLck = nil then _BuildLck := TCriticalSection.Create;
end;

{ Startet einen Bau, falls nicht gerade einer laeuft. Gibt den Job zurueck,
  der fuer den Aufruferzaehlt: den neuen, oder den schon laufenden (dann ist
  aStarted False und das Werkzeug meldet nur den laufenden Stand). }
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
  { Der Ablaeufer wird suspendiert erzeugt (`inherited Create(True)`, eine
    Zeile tiefer) — ohne `Start` lief er nie an. Befund in der laufenden IDE
    (2026-11-14): build_project meldete "running" ueber 95 Sekunden, die IDE
    kompilierte nichts (build_messages: 0 Zeilen, kein Zielprogramm), und in
    der server.log stand keine der drei Spuren aus RunInMain. lm.tools.run
    macht es richtig (reader.Start in Zeile 330). }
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
  { Die drei Logzeilen sind die Spur fuer den Befund "Bau laeuft nie aus":
    sie zeigen, ob der Handoff in der IDE ankam und ob DoBuildProject
    zurueckkam. }
  LogLn(llInfo, 'build job ' + IntToStr(FJob.Id) + ': DoBuildProject starts '
    + '(build_all=' + BoolToStr(FJob.BuildAll, True) + ')');
  st := IdeApi.BuildProject(FJob.BuildAll, msgs, ec, wc);
  LogLn(llInfo, 'build job ' + IntToStr(FJob.Id) + ': DoBuildProject returned '
    + '(errors=' + IntToStr(ec) + ', warnings=' + IntToStr(wc)
    + ', status=' + st + ', running_now=' + BoolToStr(IdeApi.IsBuildRunning, True) + ')');
  if msgs <> nil then msgs.Free;   { die Messages-View bleibt in der IDE stehen }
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

{ Stand des Jobs als JSON - unter der Sperre gelesen, damit kein halber Stand
  in der Antwort steht. }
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
      { 'build_result' ist nicht 'status': 'status' sagt, ob der Bau laeuft oder
        fertig ist, 'build_result' was der Bau ergeben hat ('ok', 'build
        failed'). Beide in einem Schluessel haetten ein doppeltes Mitglied
        ergeben (fpjson: 'Duplicate object member: "status"'). }
      if aJob.Status <> '' then Result.Add('build_result', aJob.Status);
    end;
    if aJob.Error <> '' then Result.Add('error', aJob.Error);
  finally
    _BuildLck.Leave;
  end;
end;

type
  { Nicht von TMainTool abgeleitet: das Warten auf `wait_ms` darf NICHT im
    IDE-Hauptthread passieren, sonst arbeitet genau der Thread nicht weiter,
    der den Bau ausfuehren soll. }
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
  { Liest den Titel eines offenen modalen Dialogfelds im Hauptthread, damit
    eine wartende IDE-Aktion erklaert ist statt als Haengen dazustehen. } 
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
    if not RunOnMainThread(@p.Run) then Exit('');
    Result := p.Cap;
  finally
    p.Free;
  end;
end;

function TBuildProjectTool.Execute(aArgs: TJSONObject; out aErr: string): string;
const
  WAIT_DEFAULT_MS = 20000;
  WAIT_MAX_MS = 55000;      { unter der 60-s-Grenze des MCP-Clients }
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
  Writing := False;  { liest nur - der Read-only-Schalter der Einstellungen laesst es immer zu }
  SetLength(Spec, 0);
end;

{ Liest den IDE-eigenen Baustatus (ExternalToolList) und ein offenes modales
  Dialogfeld im Hauptthread. Beides braucht den Hauptthread; das modale Feld
  selbst laesst Handoffs durch (gemessen 2026-11-14: save_all antwortete waehrend
  des Felds), die Antwort kommt also auch im blockierten Zustand. } 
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
    { IsBuildRunning sieht auch einen Bau, den der Nutzer in der IDE gestartet
      hat. Die Uebergabe kann waehrend eines Baus haengen: dann bleibt der Wert
      unknown, die Antwort ist trotzdem brauchbar. }
    runningNow := False;
    got := RunOnMainThread(@FetchRunning);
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

{ --- build_messages --- }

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
  Writing := False;  { liest nur - der Read-only-Schalter der Einstellungen laesst es immer zu }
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

{ --- debug_* --- }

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
  { Nur der Zustand wird abgefragt; laufen, anhalten, schrittweise und
    Haltepunkte setzen aendern die Ablaufsteuerung der IDE. }
  Writing := aAction <> 'state';
  FAction := aAction;
  Spec := [];
end;

function TDebugTool.Body(aArgs: TJSONObject; out aErr: string): string;
var
  api: TLMIdeApi;
  e, q: string;
begin
  aErr := '';
  api := IdeApi;
  if FAction = 'state' then
    Exit('debugger state: ' + api.DbgStateName);
  if FAction = 'run' then
  begin
    { Vor dem Start steht die Frage, die die IDE sonst in ein Fenster legt: 
      passt das Debug-Info-Format nicht zum Debugger, bricht der Start sonst 
      still ab und der Agent sieht nur ein Programm, das nie laeuft. } 
    q := DbgBlockingQuestion;
    if q <> '' then Exit(q);
    { Nicht synchron uebergeben: die IDE-Aktion wartet auf das Hochkommen des
      Programms, und dieser Schritt ist erst nach ihrer Rueckkehr an der Reihe.
      Darum wird sie eingereiht und diese Antwort kommt sofort. }
    e := api.DebugStartDeferred;
    if e <> '' then Exit(e);
    Exit('started: the IDE now brings the program up under its own debugger. '
      + 'This call did not wait for it. Ask debugger_state: it says running, '
      + 'and paused when a breakpoint stops the program; debugger_frames then '
      + 'carries the stack. debug_stop ends the session, and a refused or '
      + 'failed start shows up in debugger_state as last_action_note.');
  end
  else if FAction = 'pause' then e := api.DbgPause
  else if FAction = 'step_over' then e := api.DbgStepOver
  else if FAction = 'step_into' then e := api.DbgStepInto
  else if FAction = 'step_out' then e := api.DbgStepOut
  else if FAction = 'stop' then e := api.DbgStop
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
    'Haltepunkte des offenen Projekts, direkt in der IDE gesetzt. action=set '
    + 'ueberschreibt nichts und schaltet nicht um: er sorgt dafuer, dass der '
    + 'Punkt steht (existiert er schon, bleibt er). action=remove nimmt ihn, '
    + 'action=enable/disable schaltet ihn aus oder ein, action=condition gibt '
    + 'einen Ausdruck an (leerer Ausdruck = keiner). action=list zeigt alle, so '
    + 'wie die IDE sie traegt - inklusive der gerade gesetzten und ohne dass '
    + 'die Projekt-Session gespeichert sein muss.');
  SetLength(Spec, 5);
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
end;

function TBreakpointTool.WritesFor(aArgs: TJSONObject): Boolean;
begin
  Result := aArgs.Get('action', '') <> 'list';
end;

{ Hilft aus, wenn diese build-Version die IDE-eigenen Debugger-Einheiten nicht
  hat: dann bleibt es beim alten Weg ueber den IDE-Befehl und die gespeicherte
  Projekt-Session, und die Antwort sagt das. } 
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
    { Zwei Wege, und die Antwort sagt, welcher es war: mit den IDE-eigenen
      Debugger-Einheiten wird die lebende Liste der IDE gelesen (alles drin, was
      gerade steht, auch ohne gesicherte Projekt-Session). Ohne sie bleibt nur
      die gespeicherte Projekt-Session (.lps) - da fehlt der gerade gesetzte
      Punkt, und das steht dann auch in der Antwort. }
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
  Result := 'unknown action "' + act + '" - use set, list, remove, enable, '
    + 'disable or condition';
end;

{ --- debugger_state und debugger_frames --- }

type
  TDebugStateTool = class(TMainTool)
  public
    constructor Create;
    function Body(aArgs: TJSONObject; out aErr: string): string; override;
  end;

  { Alles, was ein stehendes Programm ueber sich weiss: lokale Variablen,
    Register, Threads, die Antworten auf eigene Ausduescke, die Meldungen des
    Debuggers und seine Konsole. Ein Werkzeug fuer jedes davon, damit ein Agent
    nach dem Namen greift und nicht raten muss. }
  { Ein Blick auf die Fenster, die die IDE gerade auf dem Schirm hat. Eine Frage,
    die niemand beantwortet, haelt die IDE fest: ein Agent sieht daran, warum
    nichts mehr laeuft, und kann sie mit ide_close_window wegnehmen. }
  TIDEWindowsTool = class(TMainTool)
  public
    constructor Create;
    function Body(aArgs: TJSONObject; out aErr: string): string; override;
  end;

  { Nimmt ein Fenster von der Platte, das im Weg steht: eine ungeantwortete
    Frage, das Panel eines beendeten Programms, ein uebrig gebliebenes Dialog-
    fenster. }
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

constructor TDebugStateTool.Create;
begin
  inherited Create('debugger_state',
    'Ausfuehrlicher Debugger-Zustand der IDE: der Zustand selbst, welche ' + 'Befehle die IDE in diesem Zustand zulaesst (allowed_commands), welcher ' + 'Debugger laeuft und - wenn das Programm stillsteht - wo es steht ' + '(Datei, Zeile, Funktion). Ein Agent braucht das vor jedem Schritt: ' + 'laufend kann er weder Variables noch den Stapel sehen.');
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
    { Mehrere Ausdroecke in einem Aufruf: der Debugger beantwortet immer nur
      einen auf einmal, also fragt die Anfrage-Funktion sie einzeln mit Pause. } 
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
    'Der Aufrufstapel des angehaltenen Programms, wie die IDE ihn hat: index, ' + 'Funktion, Datei, Zeile und die argumente jedes Rahmens. Leerer Stapel ist ' + 'kein Fehler an sich, sondern heisst: das Programm steht nicht.');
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

{ --- save_all --- }

type
  TSaveAllTool = class(TMainTool)
  public
    constructor Create;
    function Body(aArgs: TJSONObject; out aErr: string): string; override;
  end;

  { Speichert eine einzige Datei - die, an der gerade gearbeitet wurde. Ohne
    dieses Werkzeug bleibt einem Agenten nur save_all, und das wirft gleich
    jede andere halbfertige Arbeit des Nutzers auf die Platte. }
  TSaveFileTool = class(TMainTool)
  public
    constructor Create;
    function Body(aArgs: TJSONObject; out aErr: string): string; override;
  end;

  { Gibt einem nie gespeicherten Projekt einen Ort auf der Platte, ohne einen
    einzigen Dialog zu oeffnen: die Texte der Einheiten werden geschrieben, die
    Puffer bekommen echte Pfade, dann schreibt die IDE ihre Projektdatei. }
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
  { Die API meldet '' = alles gespeichert. Eine leere Antwort ist fuer einen
    Agenten nicht lesbar, also ein klares Wort daraus machen. }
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
  { Die Meldung nennt die Form, die in der Projektdatei steht — sonst steht da
    ein Pfad, den die Datei so nie tragen wird. 'relativ' ist ein Stueck ohne
    Wurzel: kein fuehrender Trenner und kein Laufwerkbuchstabe vor dem ':' }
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
begin
  aErr := '';
  fn := PathArg(aArgs, 'filename');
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
procedure RegisterIdeTools(aReg: TLMToolRegistry);
begin
  { Die Meldungen des Debuggers von Anfang an mitzaehlen: ein Agent, der spaeter
    fragt, soll auch den Wechsel sehen, der vor seinem ersten Anruf passierte. }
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
  aReg.Add(TDebugStateTool.Create);
  aReg.Add(TDebugFramesTool.Create);
  aReg.Add(TDbgInfoTool.Create('debugger_locals',
    'The local variables of the frame where the program stands, as the IDE''s own '
    + 'local window shows them: name, the type the debugger knows (`type`) and '
    + 'the value. A variable the program has not written yet shows whatever '
    + 'memory holds, and the line of the frame says whether the assignment ran; '
    + '`reported_by_debugger: error` marks a row the debugger itself refuses. '
    + 'Needs a stopped program (debug_breakpoint, debug_run); debugger_threads '
    + 'and debugger_frames say which thread and frame to ask for.', 'locals'));
  aReg.Add(TDbgInfoTool.Create('debugger_registers',
    'The CPU registers of the stopped program - name and value per register, '
    + 'with the thread and frame they belong to. The values come from the '
    + 'debugger the IDE runs, asked for the thread and frame you name (see '
    + 'debugger_threads, debugger_frames); a program that stands still answers.',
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
    + 'program start stay visible and carry a smaller run number.', 'values'));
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

{ Schreib-Uebernahme fuer write_file und edit_file: liegt die Datei in einem
  offenen Editor, schreibt die IDE sie durch ihren eigenen Puffer und speichert
  sie selbst. Die IDE sieht die Aenderung dann nicht als fremd auf der Platte
  und fragt nicht modal, ob neu geladen werden soll; der Agent editiert
  unmittelbar ueber die IDE. Ohne offenen Editor schreibt der Kern byte-genau.
  Der Kern ruft diese Uebernahme aus seinem Worker-Thread: der Editor-Zugriff
  muss in den IDE-Hauptthread hinueber, sonst redet der Worker-Thread direkt
  mit der Oberflaeche (GTK bricht daran ab). }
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
    { Verweigerte Uebergabe = False: der Kern schreibt dann selbst byte-genau
      auf die Platte (der Pfad, der ohne offenen Editor ohnehin gilt) - eine
      schliessende IDE bekommt keinen Oberflaechenzugriff. } 
    if RunOnMainThread(@job.Run) then
      Result := job.Done
    else
      Result := False;
  finally
    job.Free;
  end;
end;

{ Nach einem Platten-Schreiben des Kerns holt die IDE ihren Code-Puffer auf den
  Stand der Platte. Sonst sieht sie die Datei als fremd geaendert und fragt vor
  dem naechsten Bauen modal nach "Dateien auf dem Datentraeger wurden geaendert";
  der Agent-Lauf steht dann bis zu einem Klick. Der Puffer-Zugriff gehoert in den
  IDE-Hauptthread (siehe Editor-Uebernahme oben). }
type
  TBufferRefreshJob = class
  public
    FileName: string;
    Done: Boolean;
    { der Stand des Puffers in dem Augenblick, in dem der Kern fertig geschrieben
      hat - nur daraus ist die Praxislage von der Nachschau her belegbar }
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
    { Verweigerte Uebergabe: die IDE schliesst, ihr Puffer interessiert dann
      niemanden mehr. Der Zaehler bleibt unbewegt, die Praxislage wird nicht
      vorgetaeuscht. }
    if not RunOnMainThread(@job.Run) then
      LogLn(llWarn, 'lm.tools.ide: the code buffer for "' + aFileName +
        '" was not refreshed: the IDE did not answer the call in time')
    else if not job.Done then
    begin
      { Ohne diese Nachricht ist der Grund spaeter nicht zu rekonstruieren, und
        die Folge ist in der laufenden IDE gezeigt: die IDE haelt die Datei für
        "auf dem Datenträger geaendert" und fragt vor dem naechsten Bauen modal
        nach — ein Bau sieht dann aus wie ein Haengen (82 s am 2026-11-14). }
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

{ Was die IDE fuer eine Datei traegt, wenn das etwas anderes ist als die Platte:
  ein Editor mit eigenen ungespeicherten Aenderungen, oder eine Quelle, die es
  auf der Platte gar nicht gibt (ein nie gespeichertes Projekt, eine nach dem
  Oeffnen geloeschte Datei). read_file, write_file und edit_file fragen das ab,
  bevor sie lesen oder schreiben — sonst ueberschreibt ein Agent unwideruflich
  die Arbeit, die der Nutzer gerade in seinem Editor hat. }
type
  TBufferStateJob = class
  public
    FileName: string;
    WantText: Boolean;   { True = auch die reine Lesefassung des Editors zeigen }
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
  { Nach dem exakten Namen fragen reicht hier nicht: ein nie gespeichertes
    Projekt fuehrt seine Editoren unter nackten Namen, und der Anrufer kommt
    meist mit dem vollen Pfad. Dieselbe Nachschlagerei wie im Schreiber. }
  idx := IdeApi.EditorIndexOfSameFile(FileName);
  if idx >= 0 then
  begin
    { Eine Quelle ohne Plattendatei zahlt immer - ihr einziger Traeger ist der
      Editor, ob sein Text gespeichert ist oder nicht. Ein Editor, der mit der
      Platte einig ist, zahlt nur, wenn ausdruecklich nach seinem Text gefragt
      wird. }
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
  { kein offener Editor, aber ein CodeTools-Puffer: eine geaenderte Pufferfassung
    zahlt, eine reine Lesefassung des Plattendatei-Stands nur auf Frage. }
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
    { Verweigerte Uebergabe (die IDE schliesst gerade): dann weiss die IDE nichts,
      also gibt es keinen Grund, ein Lese- oder Schreibwerkzeug anzuhalten. }
    if not RunOnMainThread(@job.Run) then Exit;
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
    { Verweigerte Uebergabe: die IDE weiss nichts, also auch kein Text. }
    if not RunOnMainThread(@job.Run) then Exit;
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
