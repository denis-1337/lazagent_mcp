{ SPDX-License-Identifier: Apache-2.0 }
{lazagent_mcp – lm.tools.code (Level 5)
  The three code tools about CodeTools: find usages, rename symbol,
  hover info. They run in the IDE main thread (lm.maintread) because CodeTools does not
  knows its own threads, and ask the IDE for the file list: the files of the
  active project and open editors.

  No code outline: CodeTools tree nodes (simpleparser/CodeTreeNode)
  are not accessible on this system - the unit `simpleparser` is missing
  (neither source code nor .ppu), so an overview of the explanations
  not reliably fetch a unit from CodeTools. Instead of guessing
  (to search lines with `procedure`/`function`) the tool does not exist;
  For this purpose, hover info and find usages provide the places where something stands.}
unit lm.tools.code;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, StrUtils, fpjson,
  lm.tools, lm.jsonrpc, lm.ideapi, lm.maintread, lm.codetools, lm.config;

procedure RegisterCodeTools(aReg: TLMToolRegistry);

implementation

uses
  lm.log, LazFileUtils, lm.textscan, lm.projectpaths;

{Collect the project files and open editors: CollectSearchFiles and
  CollectDeclarationLines are now in lm.ideapi (you only need IdeApi),
  thus find definition, hover info, find usages and the compiler dialogue
  use the same list.}

type
  {Base class: executes Body() in the IDE main thread.}
  TCodeBodyTool = class(TLMTool)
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

function TCodeBodyTool.Execute(aArgs: TJSONObject; out aErr: string): string;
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

procedure TCodeBodyTool.RunBody;
begin
  FRes := Body(FArgs, FErr);
end;

{True, if the IDE carries the source itself: an open editor or an
  CodeTools buffer. A never saved unit (a project without .lpi) and
  There is no unstored editor change on the disk — or
  Not in the version that the user sees. Without this path would be the place,
  which is currently being worked on, cannot be found for the tools (finding
  2026-11-14: a never-saved project; find_usages found the identifier only in
  its own file).}
function IdeHoldsSource(const aFile: string): Boolean;
begin
  Result := (IdeApi.EditorIndexOfSourceName(aFile) >= 0)
    or (IdeApi.CodeBufferForFile(aFile) <> nil);
end;

{The identifier at the point — from the text that the IDE sees for the source
  (Editor buffer with unstored changes, otherwise the disk file).}
function WordAtSourcePosition(const aFile: string; aLine, aCol: Integer;
  out aWord: string): Boolean;
var
  txt, origin: string;
begin
  if SourceTextForScan(aFile, txt, origin) then
    Exit(WordAtTextPosition(txt, aLine, aCol, aWord));
  aWord := '';
  Result := False;
end;

{Word scan over the sources that the IDE sees: files on the disk and
  Buffer without disk file. aBufferHits (a numerator of the caller, here)
  counts the locations that came from an unstored buffer.}
function ScanSourcesForWord(aSources: TStrings; const aWord: string;
  aSkip, aHits: TStringList; var aBufferHits: Integer): Integer;
var
  n, i: Integer;
  txt, origin: string;
begin
  Result := 0;
  for i := 0 to aSources.Count - 1 do
  begin
    if not SourceTextForScan(aSources[i], txt, origin) then Continue;
    if origin = 'disk' then
      n := ScanFileForWord(aSources[i], aWord, aSkip, aHits)
    else
      n := ScanTextForWord(aSources[i], txt, aWord, aSkip, aHits);
    Inc(Result, n);
    if origin <> 'disk' then
      Inc(aBufferHits, n);
  end;
end;

function PositionArgs(aArgs: TJSONObject; out aFile: string; out aLine, aCol: Integer;
  out aErr: string): Boolean;
begin
  Result := False;
  aErr := '';
  aFile := aArgs.Get('unit_file', '');
  aLine := aArgs.Get('line', 0);
  aCol := aArgs.Get('column', 0);
  if aFile = '' then
  begin
    aErr := 'unit_file is required (a source file of the open project)';
    Exit;
  end;
  if (aLine < 1) or (aCol < 1) then
  begin
    aErr := 'line and column are required and must be >= 1 (column of the identifier)';
    Exit;
  end;
  if not FileExistsUTF8(aFile) and not IdeHoldsSource(aFile) then
  begin
    {A name that neither the plate nor the IDE knows is a typo or
      a file from another project — no reason to guess.}
    aErr := 'file not found: ' + aFile
      + ' - no such file on disk, and the IDE holds no open editor or CodeTools '
      + 'buffer under this name either';
    Exit;
  end;
  Result := True;
end;

{The source files of the open project, as the IDE understands them — for a
  tool that only needs the candidates and does not report on buffer or
  ambiguity.}
procedure ProjectSourceCandidates(aOut: TStrings);
var
  junk: TStringList;
begin
  junk := TStringList.Create;
  try
    CollectSearchFilesEx(aOut, junk, junk, nil, nil);
  finally
    junk.Free;
  end;
end;

{The ambiguity answer of CollectSearchFilesEx: one object per name, with
  name / used / also_exists[].}
function AmbiguousEntry(aAmb: TJSONArray; const aName: string): TJSONObject;
var
  i: Integer;
  o: TJSONObject;
begin
  Result := nil;
  if (aAmb = nil) or (aName = '') then Exit;
  for i := 0 to aAmb.Count - 1 do
  begin
    if not (aAmb.Items[i] is TJSONObject) then Continue;
    o := TJSONObject(aAmb.Items[i]);
    if SameUnitBaseName(o.Get('name', ''), aName) then Exit(o);
  end;
end;

function AmbiguousForName(aAmb: TJSONArray; const aName: string): Boolean;
begin
  Result := AmbiguousEntry(aAmb, aName) <> nil;
end;

function AmbiguousList(aAmb: TJSONArray; const aName: string): string;
var
  o: TJSONObject;
  a: TJSONArray;
  i: Integer;
begin
  Result := '';
  o := AmbiguousEntry(aAmb, aName);
  if o = nil then Exit;
  Result := o.Get('used', '');
  if o.Find('also_exists') is TJSONArray then
  begin
    a := TJSONArray(o.Find('also_exists'));
    for i := 0 to a.Count - 1 do Result := Result + ' | ' + a.Strings[i];
  end;
end;

{Same job, but with the candidates that the project gives: a
  relative name from a never saved project can be found in several places
  exist (the project folder is missing, and the IDE works as a process in
  A completely different folder. The first candidate is a rule, no
  Knowledge. Therefore, the position asks: a candidate who does not
  The name bears, can not be meant, and no one can be found, says
  the answer, which places can be meant - search and name in the
  The wrong file of the same name is the most expensive error that these tools
  You can do it.}
function PositionArgsAmong(aArgs: TJSONObject; aCandidates: TStrings;
  out aFile: string; out aLine, aCol: Integer; out aErr: string): Boolean;

  function TryOne(const aName: string): Boolean;
  var ident: string;
  begin
    Result := WordAtSourcePosition(aName, aLine, aCol, ident);
    if Result then aFile := aName;
  end;

  function ExistsElsewhere(aList: TStrings; const aWant: string): Boolean;
  var j: Integer;
  begin
    Result := False;
    for j := 0 to aList.Count - 1 do
      if SameUnitBaseName(aList[j], aWant) and not SameText(aList[j], aWant) then
        Exit(True);
  end;
var
  want: string;
  i: Integer;
  found, other: Boolean;
begin
  Result := False;
  if not PositionArgs(aArgs, aFile, aLine, aCol, aErr) then Exit;
  want := aFile;
  found := TryOne(want);
  other := (aCandidates <> nil) and ExistsElsewhere(aCandidates, want);
  if (not found) and (aCandidates <> nil) then
  begin
    for i := 0 to aCandidates.Count - 1 do
    begin
      if not SameUnitBaseName(aCandidates[i], want) then Continue;
      if SameText(aCandidates[i], want) then Continue;
      other := True;
      if TryOne(aCandidates[i]) then begin found := True; Break; end;
    end;
  end;
  if found then
  begin
    {An exit (result) at this point would be a silent false answer without
      Error: Result has never been set here, only found. This is exactly what they have
      Sample found on running IDE server — find usages and hover info
      antworteten leer.}
    Result := True;
    Exit;
  end;
  aErr := 'no identifier at ' + want + ':' + IntToStr(aLine) + ':'
    + IntToStr(aCol) + ' - put line/column on the identifier itself';
  if other then
  begin
    {The name also exists elsewhere: it must be here, otherwise the
      Caller the examined file for the only one.}
    aErr := aErr + LineEnding + 'this name stands at more than one place and '
      + 'none of them carries an identifier at this position. Candidates from '
      + 'the open project:';
    for i := 0 to aCandidates.Count - 1 do
      if SameUnitBaseName(aCandidates[i], want) then
        aErr := aErr + LineEnding + '  ' + aCandidates[i];
  end;
end;

{Check not the location, but the file: one that holds the IDE is also
  without disk file a file.}

function PathEndsWithSource(const aFile: string): Boolean;
var
  e: string;
begin
  e := LowerCase(ExtractFileExt(aFile));
  Result := (e = '.pas') or (e = '.pp') or (e = '.inc') or (e = '.lpr') or
            (e = '.dpr') or (e = '.p');
end;

  {'C:\x\a.pas:12:5' or '/x/a.pas:12:5' into file, line and column.}
procedure AddPosParts(aObj: TJSONObject; const aHead: string);
var
  c1, c2: Integer;
  tail: string;
begin
  c2 := LastDelimiter(':', aHead);
  if (c2 <= 0) or (c2 = Length(aHead)) then
  begin
    aObj.Add('raw', aHead);
    Exit;
  end;
  tail := Copy(aHead, c2 + 1, MaxInt);
  c1 := LastDelimiter(':', Copy(aHead, 1, c2 - 1));
  if (c1 <= 0) or (c1 = c2 - 1) then
  begin
    aObj.Add('raw', aHead);
    Exit;
  end;
  aObj.Add('file', Copy(aHead, 1, c1 - 1));
  aObj.Add('line', StrToIntDef(Copy(aHead, c1 + 1, c2 - c1 - 1), 0));
  aObj.Add('column', StrToIntDef(tail, 0));
end;

{--- code_outline ---}

type
  TCodeOutlineTool = class(TCodeBodyTool)
  public
    constructor Create;
    function Body(aArgs: TJSONObject; out aErr: string): string; override;
  end;

constructor TCodeOutlineTool.Create;
begin
  inherited Create('code_outline',
    'Structural view of one source file: header, sections, uses names, types, '
    + 'class members with their visibility (public, private, protected, published), '
    + 'routines and globals with line numbers. The text comes through the IDE, so '
    + 'an editor with unsaved changes is seen as it stands (origin says which). '
    + 'Pattern based, not the IDE''s parser: comments and strings are skipped and '
    + 'nothing is resolved or evaluated - for a declaration you can rely on, use '
    + 'find_definition. Answers {file, origin, outline:[{kind,name,line,scope,'
    + 'detail}], counts, truncated, note}.');
  Writing := False;  {read only}
  ResultCharBudget := 12000;
  SetLength(Spec, 2);
  Spec[0].Name := 'filename'; Spec[0].Typ := ptString; Spec[0].Required := True;
  Spec[0].Description := 'the source file to outline (absolute path)';
  Spec[1].Name := 'max_items'; Spec[1].Typ := ptInteger; Spec[1].Required := False;
  Spec[1].Description := 'how many entries at most (default 400, highest 5000)';
end;

function TCodeOutlineTool.Body(aArgs: TJSONObject; out aErr: string): string;
var
  fn, txt, origin: string;
  items, parts: TStringList;
  maxn, i, cu, ct, cr, cg, cs, cnn, cmm: Integer;
  o, counts: TJSONObject;
  arr: TJSONArray;
  trunc: Boolean;
begin
  aErr := '';
  fn := Trim(aArgs.Get('filename', ''));
  if fn = '' then
  begin
    aErr := 'filename: the file to outline is needed.';
    Exit('');
  end;
  maxn := aArgs.Get('max_items', 400);
  if maxn <= 0 then maxn := 400;
  if maxn > 5000 then maxn := 5000;
  if not SourceTextForScan(fn, txt, origin) then
  begin
    aErr := 'no text for ' + fn + ': the IDE holds no editor for it and the file '
      + 'could not be read from disk.';
    Exit('');
  end;
  items := TStringList.Create;
  parts := TStringList.Create;
  try
    parts.StrictDelimiter := True;
    parts.Delimiter := '|';
    PascalOutline(txt, maxn, items, trunc);
    arr := TJSONArray.Create;
    cu := 0; ct := 0; cr := 0; cg := 0; cs := 0; cnn := 0; cmm := 0;
    for i := 0 to items.Count - 1 do
    begin
      parts.DelimitedText := items[i];
      if parts.Count < 3 then Continue;
      o := TJSONObject.Create;
      o.Add('kind', parts[0]);
      o.Add('name', parts[1]);
      o.Add('line', StrToIntDef(parts[2], 0));
      if parts.Count > 3 then o.Add('scope', parts[3]);
      if parts.Count > 4 then o.Add('detail', parts[4]);
      arr.Add(o);
      if parts[0] = 'routine' then Inc(cr)
      else if parts[0] = 'member' then Inc(cmm)
      else if parts[0] = 'type' then Inc(ct)
      else if parts[0] = 'uses' then Inc(cnn)
      else if parts[0] = 'global' then Inc(cg)
      else if parts[0] = 'section' then Inc(cs)
      else Inc(cu);
    end;
    counts := TJSONObject.Create;
    counts.Add('routines', cr);
    counts.Add('members', cmm);
    counts.Add('types', ct);
    counts.Add('uses_names', cnn);
    counts.Add('globals', cg);
    counts.Add('sections', cs);
    counts.Add('other', cu);
    o := TJSONObject.Create;
    o.Add('file', fn);
    o.Add('origin', origin);
    o.Add('outline', arr);
    o.Add('counts', counts);
    o.Add('truncated', trunc);
    o.Add('note', 'the shape comes from text patterns, not from the parser of the '
      + 'IDE: comments and strings are skipped, but a macro or a strange line can '
      + 'fool it and no name is resolved. For a declaration you can lean on, ask '
      + 'find_definition; for a whole unit hover_info names the type at a place.');
    Result := o.FormatJSON;
  finally
    items.Free;
    parts.Free;
  end;
end;
{--- find_usages ---}

type
  TFindUsagesTool = class(TCodeBodyTool)
  public
    constructor Create;
    function Body(aArgs: TJSONObject; out aErr: string): string; override;
  end;

constructor TFindUsagesTool.Create;
begin
  inherited Create('find_usages',
    'Finds every reference to the identifier at unit_file/line/column, searching '
    + 'the files of the active project and the open editors (CodeTools plus a '
    + 'whole-word scan). Handles unsaved data: a project that was never saved and '
    + 'an editor with unsaved changes are searched from the IDE buffers, and the '
    + 'answer names what could not be read at all. '
    + 'Answers {root, count, usages:[{file,line,column,text}]} - the place to start '
    + 'before a rename or when following a symbol; root names the project folder '
    + 'that was searched ("" if the project was never saved).');
  Writing := False;  {only reads - the read-only switch of the settings always allows}
  ResultCharBudget := 12000;
  SetLength(Spec, 4);
  Spec[0].Name := 'unit_file'; Spec[0].Typ := ptString; Spec[0].Required := True;
  Spec[0].Description := 'absolute path of the source file holding the identifier';
  Spec[1].Name := 'line'; Spec[1].Typ := ptInteger; Spec[1].Required := True;
  Spec[1].Description := 'line of the identifier (1-based)';
  Spec[2].Name := 'column'; Spec[2].Typ := ptInteger; Spec[2].Required := True;
  Spec[2].Description := 'column where the identifier starts (1-based)';
  Spec[3].Name := 'include_implementations'; Spec[3].Typ := ptBoolean;
  Spec[3].Required := False;
  Spec[3].Description := 'unused yet, reserved: CodeTools already returns interface and implementation hits';
end;

{The identifier in the desired place: without it, no word scan can help.
  FindUsages needs it for verification of all project files.}
function TFindUsagesTool.Body(aArgs: TJSONObject; out aErr: string): string;
var
  fn, ident, ctErr: string;
  ln, cl, n, nt, nbuf: Integer;
  files, buffers, unresolved, ctfiles, fromHist, cands: TStringList;
  hits: TStringList;
  skip: TStringList;
  more: TStringList;
  o: TJSONObject;
  arr: TJSONArray;
  amb: TJSONArray;
  one: TJSONObject;
  i: Integer;
  p: Integer;
  head, tail: string;
  broke: Boolean;
begin
  aErr := '';
  files := TStringList.Create;
  buffers := TStringList.Create;
  unresolved := TStringList.Create;
  ctfiles := TStringList.Create;
  cands := TStringList.Create;
  fromHist := TStringList.Create;
  hits := TStringList.Create;
  skip := TStringList.Create;
  more := TStringList.Create;
  amb := TJSONArray.Create;
  try
    nbuf := 0;
    {First the candidates of the project, then the job: a relative name from
      a never saved project is only known after this solution.}
    CollectSearchFilesEx(files, buffers, unresolved, fromHist, amb);
    cands.Assign(files);
    for i := 0 to buffers.Count - 1 do
      if cands.IndexOf(buffers[i]) < 0 then cands.Add(buffers[i]);
    if not PositionArgsAmong(aArgs, cands, fn, ln, cl, aErr) then Exit;
    if not PathEndsWithSource(fn) then
    begin
      aErr := 'only source files can be searched (.pas, .pp, .inc, .lpr): ' + fn;
      Exit;
    end;
    if not WordAtSourcePosition(fn, ln, cl, ident) then
    begin
      aErr := 'no identifier at ' + fn + ':' + IntToStr(ln) + ':' + IntToStr(cl)
        + ' - put line/column on the identifier itself';
      Exit;
    end;
    {CodeTools also knows sources without disk file – it keeps them in the
      Memory. Without the buffer name in the list, the list would be empty and
      CodeTools was cancelled with 'the file list is empty', just like the
      Case that the user currently has (a never saved project).}
    ctfiles.Assign(files);
    for i := 0 to buffers.Count - 1 do
      if ctfiles.IndexOf(buffers[i]) < 0 then ctfiles.Add(buffers[i]);
    if ctfiles.Count = 0 then
      n := 0
    else
      n := CTFindUsages(fn, ln, cl, ctfiles, hits, ctErr);
    broke := (ctErr <> '');
    if broke and not UnitResolutionErrorMsg(ctErr) then
    begin
      {A real CodeTools error (not just the resolution gap) remains a
        Error response — otherwise we will hide a defect.}
      aErr := ctErr;
      Exit;
    end;
    o := TJSONObject.Create;
    arr := TJSONArray.Create;
    try
      for i := 0 to hits.Count - 1 do
      begin
        {Turn 'path:line:column' into the three fields. The path itself can
          Colon points carry (a drive), therefore it is read from behind.}
        p := PosEx(': ', hits[i]);
        one := TJSONObject.Create;
        if p > 0 then
        begin
          head := TrimRight(Copy(hits[i], 1, p - 1));
          tail := Trim(Copy(hits[i], p + 2, MaxInt));
          AddPosParts(one, head);
          one.Add('text', tail);
          skip.Add(head);
        end
        else
          one.Add('raw', hits[i]);
        arr.Add(one);
      end;
      {Word scan over the same files: CodeTools looks in this environment
        only digits in ONE file (unit resolution missing, see
        lm.textscan) — what the scan finds comes as an unchecked additional list.}
      nt := 0;
      nbuf := 0;
      ScanSourcesForWord(files, ident, skip, more, nbuf);
      ScanSourcesForWord(buffers, ident, skip, more, nbuf);
      o.Add('identifier', ident);
      o.Add('count', n);
      o.Add('usages', arr);
      o.Add('text_match_count', nt);
      o.Add('files_searched', files.Count + buffers.Count);
      {The root against which was sought: in a saved project of the
        Project folder, for a never saved project (no own)
        folder. Without this, the model reads the number of searched files,
        Not knowing which tree was meant.}
      o.Add('root', IdeApi.ActiveProjectFolder);
      if nbuf > 0 then o.Add('text_matches_from_unsaved_buffers', nbuf);
      if buffers.Count > 0 then
      begin
        {Sources that do not exist on the plate: only in the IDE editor.}
        arr := TJSONArray.Create;
        for i := 0 to buffers.Count - 1 do arr.Add(buffers[i]);
        o.Add('unsaved_buffer_files', arr);
      end;
      if unresolved.Count > 0 then
      begin
        arr := TJSONArray.Create;
        for i := 0 to unresolved.Count - 1 do arr.Add(unresolved[i]);
        o.Add('unreadable_project_files', arr);
      end;
      if fromHist.Count > 0 then
      begin
        {This project does not have its own folder (never saved): these
          Files were in the folder of a file that the IDE remembered.}
        arr := TJSONArray.Create;
        for i := 0 to fromHist.Count - 1 do arr.Add(fromHist[i]);
        o.Add('found_via_ide_open_files_history', arr);
      end;
      if amb.Count > 0 then
      begin
        {The same worm is in several places. You can search in such a
          Location only in one of the files — which was meant, only the
          Caller, so the answer calls the selected and the rest.}
        o.Add('ambiguous_files', amb);
        amb := nil;
        o.Add('ambiguity_note', 'the same file name exists in more than one '
          + 'folder: ambiguous_files says which one was searched and which '
          + 'others carry the same name - pass the full path to search another one');
      end;
      if more.Count > 0 then
      begin
        arr := TJSONArray.Create;
        for i := 0 to more.Count - 1 do
        begin
          p := PosEx(': ', more[i]);
          one := TJSONObject.Create;
          if p > 0 then
          begin
            AddPosParts(one, TrimRight(Copy(more[i], 1, p - 1)));
            one.Add('text', Trim(Copy(more[i], p + 2, MaxInt)));
          end
          else
            one.Add('raw', more[i]);
          arr.Add(one);
        end;
        o.Add('text_matches', arr);
      end;
      if broke then
        o.Add('note', 'CodeTools could not resolve the units here (' + ctErr +
          ') — only this file was checked by the IDE; text_matches are whole-word '
          + 'matches from a plain scan and can be comments, strings or '
          + 'identifiers of the same name')
      else
        o.Add('note', 'usages are checked by CodeTools; text_matches are '
          + 'whole-word matches CodeTools did not report (it misses references '
          + 'in other units when the FPC unit sources are incomplete) and can '
          + 'include comments and strings');
      if (buffers.Count > 0) or (unresolved.Count > 0) or (fromHist.Count > 0)
        or (ctfiles.Count = 0) then
      begin
        tail := 'unsaved data: ' + IntToStr(buffers.Count)
          + ' source(s) were searched in the IDE editor buffer because they have '
          + 'no file on disk, ' + IntToStr(unresolved.Count)
          + ' project entry(ies) name a file that is neither on disk nor open in '
          + 'the editor (NOT searched), and ' + IntToStr(fromHist.Count)
          + ' file(s) were located through the folders of files the IDE had open '
          + 'before - a project that was never saved shows project_file "" in '
          + 'project_info and knows no folder of its own. Save it (File > Save '
          + 'As) to make every entry findable.';
        if ctfiles.Count = 0 then
          tail := tail + ' CodeTools had no readable source to search, so '
            + 'usages come from the plain whole-word scan only.';
        o.Add('data_note', tail);
      end;
      Result := o.FormatJSON;
    finally
      o.Free;
    end;
  finally
    files.Free;
    buffers.Free;
    unresolved.Free;
    ctfiles.Free;
    fromHist.Free;
    hits.Free;
    skip.Free;
    more.Free;
    amb.Free;
  end;
end;

{--- hover_info ---}

type
  THoverInfoTool = class(TCodeBodyTool)
  public
    constructor Create;
    function Body(aArgs: TJSONObject; out aErr: string): string; override;
  end;

constructor THoverInfoTool.Create;
begin
  inherited Create('hover_info',
    'What the IDE would show as a hint for the identifier at unit_file/line/' +
    'column: its declaration or type (CodeTools FindSmartHint). Cheap way to ' +
    'check a symbol without opening the file.');
  Writing := False;  {only reads - the read-only switch of the settings always allows}
  ResultCharBudget := 4000;
  SetLength(Spec, 3);
  Spec[0].Name := 'unit_file'; Spec[0].Typ := ptString; Spec[0].Required := True;
  Spec[0].Description := 'absolute path of the source file';
  Spec[1].Name := 'line'; Spec[1].Typ := ptInteger; Spec[1].Required := True;
  Spec[1].Description := 'line of the identifier (1-based)';
  Spec[2].Name := 'column'; Spec[2].Typ := ptInteger; Spec[2].Required := True;
  Spec[2].Description := 'column where the identifier starts (1-based)';
end;

function THoverInfoTool.Body(aArgs: TJSONObject; out aErr: string): string;
var
  fn, txt, ctErr, ident: string;
  ln, cl: Integer;
  decls: TStringList;
  cands: TStringList;
  i: Integer;
  o: TJSONObject;
  arr: TJSONArray;
  found: Integer;
begin
  aErr := '';
  {The name can be relative (a never-saved project) and stand in several places:
    first resolve, then take the place where the identifier is stored.}
  cands := TStringList.Create;
  try
    ProjectSourceCandidates(cands);
    if not PositionArgsAmong(aArgs, cands, fn, ln, cl, aErr) then Exit;
  finally
    cands.Free;
  end;
  if CTHoverInfo(fn, ln, cl, txt, ctErr) then
    Exit(txt);
  if not UnitResolutionErrorMsg(ctErr) then
  begin
    aErr := ctErr;
    Exit;
  end;
  {Fallback (lm.textscan): in this IDE, lookup over
    Units fail — let’s find the word’s declaration line by pattern.}
  if not WordAtSourcePosition(fn, ln, cl, ident) then
  begin
    aErr := ctErr;
    Exit;
  end;
  decls := TStringList.Create;
  try
    found := CollectDeclarationLines(ident, 6, decls);
    if found = 0 then
    begin
      aErr := ctErr + ' and no declaration line for ' + ident
        + ' was found in the project files by a text scan';
      Exit;
    end;
    o := TJSONObject.Create;
    arr := TJSONArray.Create;
    try
      for i := 0 to decls.Count - 1 do arr.Add(decls[i]);
      o.Add('declarations', arr);
      o.Add('verified', False);
      o.Add('note', 'CodeTools cannot resolve units in this IDE (' + ctErr
        + ') — these lines match the name by pattern and may include same-named '
        + 'identifiers or comments');
      Result := o.FormatJSON;
    finally
      o.Free;
    end;
  finally
    decls.Free;
  end;
end;

{--- rename_symbol ---}

type
  TRenameSymbolTool = class(TCodeBodyTool)
  public
    constructor Create;
    function Body(aArgs: TJSONObject; out aErr: string): string; override;
  end;

constructor TRenameSymbolTool.Create;
begin
  inherited Create('rename_symbol',
    'Renames the identifier at unit_file/line/column through CodeTools in every '
    + 'file of the active project and every open editor, then checks the files '
    + 'on disk and reports how many places changed and which way was used '
    + '("codetools" keeps the IDE undo stack; "text_positions" is the checked '
    + 'fallback). Needs confirm=true and is refused in read-only mode.');
  ResultCharBudget := 6000;
  SetLength(Spec, 6);
  Spec[0].Name := 'unit_file'; Spec[0].Typ := ptString; Spec[0].Required := True;
  Spec[0].Description := 'absolute path of the file holding the identifier';
  Spec[1].Name := 'line'; Spec[1].Typ := ptInteger; Spec[1].Required := True;
  Spec[1].Description := 'line of the identifier (1-based)';
  Spec[2].Name := 'column'; Spec[2].Typ := ptInteger; Spec[2].Required := True;
  Spec[2].Description := 'column where the identifier starts (1-based)';
  Spec[3].Name := 'old_name'; Spec[3].Typ := ptString; Spec[3].Required := True;
  Spec[3].Description := 'the identifier as it is now (must stand at that place)';
  Spec[4].Name := 'new_name'; Spec[4].Typ := ptString; Spec[4].Required := True;
  Spec[4].Description := 'the new identifier (a Pascal identifier)';
  Spec[5].Name := 'confirm'; Spec[5].Typ := ptBoolean; Spec[5].Required := True;
  Spec[5].Description := 'must be true: this changes several files';
end;

function TRenameSymbolTool.Body(aArgs: TJSONObject; out aErr: string): string;
var
  fn, oldn, newn, method: string;
  ln, cl, n: Integer;
  files, changed: TStringList;
  buffers, unresolved, fromHist, ctfiles, cands: TStringList;
  remain: TStringList;
  held: TStringList;
  premod: TStringList;
  renamesBuf: TStringList;
  nbuf: Integer;
  k, reloaded: Integer;
  o: TJSONObject;
  arr: TJSONArray;
  amb: TJSONArray;
  rem: TJSONArray;
  st: TJSONArray;
  one: TJSONObject;
  i: Integer;
  p: Integer;
  head: string;
begin
  aErr := '';
  if not aArgs.Get('confirm', False) then
    Exit('rename_symbol changes files: pass confirm=true to go ahead');
  if Cfg.ReadOnly then
    Exit('refused: the server runs in read-only mode (Tools > Options > Environment > lazagent_mcp)');
  oldn := aArgs.Get('old_name', '');
  newn := aArgs.Get('new_name', '');
  if not IsPascalIdent(newn) then
  begin
    aErr := 'new_name is not a Pascal identifier: ' + newn;
    Exit;
  end;
  files := TStringList.Create;
  changed := TStringList.Create;
  remain := TStringList.Create;
  buffers := TStringList.Create;
  unresolved := TStringList.Create;
  cands := TStringList.Create;
  renamesBuf := TStringList.Create;
  fromHist := TStringList.Create;
  premod := TStringList.Create;
  amb := TJSONArray.Create;
  ctfiles := nil; {is produced later; The finally block always calls
    .Free for on — an uninitialized pointer there is an access
    Violation of the IDE, not an error message (2026-11-14 in the ambiguous)
    Branch of rename symbol runs}
  try
    CollectSearchFilesEx(files, buffers, unresolved, fromHist, amb);
    cands.Assign(files);
    for i := 0 to buffers.Count - 1 do
      if cands.IndexOf(buffers[i]) < 0 then cands.Add(buffers[i]);
    if not PositionArgsAmong(aArgs, cands, fn, ln, cl, aErr) then Exit;
    if AmbiguousForName(amb, aArgs.Get('unit_file', '')) then
    begin
      {Renaming writes to files. Among several eponymous files
        The choice would be a guess, and that costs the work of the user.}
      aErr := 'rename_symbol refused: this name exists at more than one place, '
        + 'and a rename cannot guess which one is meant. Pass unit_file with the '
        + 'full path of the file you mean; the places this project resolves it '
        + 'to are: ' + AmbiguousList(amb, aArgs.Get('unit_file', ''));
      Exit;
    end;
    {CodeTools also keeps sources without disk file in memory. Without his name
      in the list, the list would be empty for a never saved project and
      CodeTools does not make a reference — exactly the case in which the tool
      otherwise it would report 'no reference found' without reason.}
    ctfiles := TStringList.Create;
    ctfiles.Assign(files);
    for i := 0 to buffers.Count - 1 do
      if ctfiles.IndexOf(buffers[i]) < 0 then ctfiles.Add(buffers[i]);
    {First remember which buffers the IDE own unstored changes
      trust: only with a previously clean buffer, according to our writing-
      The process is forcibly reloaded.}
    for i := 0 to files.Count - 1 do
      premod.Add(BoolToStr(IdeApi.CodeBufferIsModified(files[i]), True));
    n := CTRenameSymbol(fn, ln, cl, oldn, newn, ctfiles, changed, renamesBuf,
      method, aErr);
    if aErr <> '' then Exit;
    o := TJSONObject.Create;
    arr := TJSONArray.Create;
    rem := TJSONArray.Create;
    try
      for i := 0 to changed.Count - 1 do arr.Add(changed[i]);
      o.Add('renamed_count', n);
      o.Add('method', method);
      o.Add('files_written', arr);
      if changed.Count = 0 then
        o.Add('note', 'no file had to be written: CodeTools kept the changes in the IDE editors (unsaved)');
      if (buffers.Count > 0) or (renamesBuf.Count > 0) then
      begin
        {Sources without disk file — a never saved project, a never
          stored unit. The renaming path over the plate ends before
          to them, and that must be in the answer.}
        arr := TJSONArray.Create;
        for i := 0 to buffers.Count - 1 do arr.Add(buffers[i]);
        for i := 0 to renamesBuf.Count - 1 do
          if buffers.IndexOf(renamesBuf[i]) < 0 then arr.Add(renamesBuf[i]);
        o.Add('unsaved_buffer_files', arr);
        o.Add('data_note', 'these sources have no file on disk: the rename can '
          + 'only change the IDE editor buffer, and that change is lost when the '
          + 'editor closes without saving. Save the project (File > Save As) to '
          + 'get them onto the disk, then rename again to be sure.');
      end;
      if fromHist.Count > 0 then
      begin
        {Caution is appropriate here: the files are on the disk, but
          the IDE knows them only under a relative name, because the project
          was never stored. Saving from the IDE editor can
          the renaming status, and a storage under a
          The new folder pulls the project file.}
        arr := TJSONArray.Create;
        for i := 0 to fromHist.Count - 1 do arr.Add(fromHist[i]);
        o.Add('found_via_ide_open_files_history', arr);
        if changed.Count > 0 then
          o.Add('unsaved_note', 'this project has no saved .lpi, so its files were '
            + 'located through the folders of files the IDE had open before. The '
            + 'rename was written to those disk files, but the IDE editors still '
            + 'name them relatively: save the project (File > Save As) first and '
            + 'rename again if the IDE shows the old name afterwards.');
      end;
      if amb.Count > 0 then
      begin
        {For a renaming, this is the most dangerous case: it is written
          in one of several files of the same name, and which was meant,
          Only the caller knows. So name both - but without claiming,
          the renamed file would be one of them: the list describes the
          Project names, not necessarily the objective of the call.}
        o.Add('ambiguous_files', amb);
        amb := nil;
        o.Add('ambiguity_note', 'the project resolves some of its own file names '
          + 'to more than one place: ambiguous_files names each such file name, '
          + 'the place that was used and the other places that exist '
          + '(also_exists). That list does not mean the renamed file was '
          + 'ambiguous - pass the full path when one of these names is what you '
          + 'meant, and check the other places by hand');
      end;
      {Remove the IDE buffers of the written files, otherwise the IDE applies
        the file as "modified on the disk" and it asks before the
        next building modal (finding 2026-11-14: this dialog field held up)
        DoBuildProject 82 seconds. This branch is already in the main thread,
        Therefore, here directly and not via the rewrite hook.}
      held := TStringList.Create;
      try
        reloaded := 0;
        for i := 0 to changed.Count - 1 do
        begin
          k := files.IndexOf(changed[i]);
          if (k >= 0) and (k < premod.Count) and (premod[k] = 'False') then
          begin
            if IdeApi.ForceRefreshCodeBufferFromDisk(changed[i]) then
              Inc(reloaded)
            else
              held.Add(changed[i]);
          end
          else if IdeApi.RefreshCodeBufferFromDisk(changed[i]) then
            Inc(reloaded)
          else
            held.Add(changed[i]);
        end;
        if reloaded > 0 then
          o.Add('editors_reloaded', reloaded);
        if held.Count > 0 then
        begin
          st := TJSONArray.Create;
          for i := 0 to held.Count - 1 do st.Add(held[i]);
          o.Add('stale_editors', st);
          o.Add('stale_note', 'the IDE did not reload these files from disk '
            + '(its editor holds its own unsaved changes, or the reload was '
            + 'refused): save or revert them (editor_revert) before building, '
            + 'or the IDE will ask in a modal dialog that an agent cannot answer');
        end;
      finally
        held.Free;
      end;
      {Honest assessment: is the old name still in a project file or
      in an IDE buffer without disk file, the renaming has this location
      (in this IDE, the unit solution fails)
      Let us not hide it.}
      ScanSourcesForWord(files, oldn, nil, remain, nbuf);
      ScanSourcesForWord(buffers, oldn, nil, remain, nbuf);
      o.Add('complete', remain.Count = 0);
      if remain.Count > 0 then
      begin
        for i := 0 to remain.Count - 1 do
        begin
          p := PosEx(': ', remain[i]);
          if p > 0 then head := TrimRight(Copy(remain[i], 1, p - 1))
          else head := remain[i];
          one := TJSONObject.Create;
          AddPosParts(one, head);
          if p > 0 then one.Add('text', Trim(Copy(remain[i], p + 2, MaxInt)));
          rem.Add(one);
        end;
        o.Add('remaining', rem);
        o.Add('missed_note', 'the old name still stands at ' + IntToStr(remain.Count)
          + ' place(s) that the rename did not change (CodeTools could not resolve '
          + 'them here, or they live in an editor buffer without a file on disk) — '
          + 'fix them with edit_file or editor_edit, or check them by hand');
      end;
      Result := o.FormatJSON;
    finally
      o.Free;
    end;
  finally
    files.Free;
    changed.Free;
    remain.Free;
    premod.Free;
    ctfiles.Free;
    buffers.Free;
    unresolved.Free;
    cands.Free;
    fromHist.Free;
    renamesBuf.Free;
    amb.Free;
  end;
end;

procedure RegisterCodeTools(aReg: TLMToolRegistry);
begin
  aReg.Add(TCodeOutlineTool.Create);
  aReg.Add(TFindUsagesTool.Create);
  aReg.Add(THoverInfoTool.Create);
  aReg.Add(TRenameSymbolTool.Create);
end;

end.
