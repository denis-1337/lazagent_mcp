{ lazagent_mcp – lm.tools.code (Ebene 5)
  Die drei Code-Werkzeuge ueber CodeTools: find_usages, rename_symbol,
  hover_info. Sie laufen im IDE-Hauptthread (lm.maintread), weil CodeTools keine
  eigenen Threads kennt, und fragen die IDE nach der Dateiliste: die Dateien des
  aktiven Projekts und die offenen Editoren.

  Kein code_outline: die Baum-Knoten von CodeTools (simpleparser/CodeTreeNode)
  sind auf diesem System nicht erreichbar - die Unit `simpleparser` fehlt
  (weder Quelltext noch .ppu), also ist ein Ueberblick ueber dieerklaerungen
  einer Einheit nicht zuverlaessig aus CodeTools zu holen. Statt zu raten
  (Zeilen mit `procedure`/`function` abzusuchen) gibt es das Werkzeug nicht;
  dafuer liefern hover_info und find_usages die Stellen, an denen etwas steht. }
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

{ Die Projektdateien und offenen Editoren einsammeln: CollectSearchFiles und
  CollectDeclarationLines stehen jetzt in lm.ideapi (sie brauchen nur IdeApi),
  damit find_definition, hover_info, find_usages und der Compiler-Dialog
  dieselbe Liste verwenden. }

type
  { Basisklasse: fuehrt Body() im IDE-Hauptthread aus. }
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

{ True, wenn die IDE die Quelle selbst traegt: ein offener Editor oder ein
  CodeTools-Puffer. Eine nie gespeicherte Einheit (ein Projekt ohne .lpi) und
  eine ungespeicherte Editor-Aenderung gibt es auf der Platte nicht — oder
  nicht in der Fassung, die der Nutzer sieht. Ohne diesen Weg waere die Stelle,
  an der gerade gearbeitet wird, fuer die Werkzeuge nicht auffindbar (Befund
  2026-11-14: ein nie gespeichertes Projekt, find_usages fand den Bezeichner in
  seiner eigenen Datei nicht). }
function IdeHoldsSource(const aFile: string): Boolean;
begin
  Result := (IdeApi.EditorIndexOfSourceName(aFile) >= 0)
    or (IdeApi.CodeBufferForFile(aFile) <> nil);
end;

{ Der Bezeichner an der Stelle — aus dem Text, den die IDE fuer die Quelle sieht
  (Editor-Puffer mit ungespeicherten Aenderungen, sonst die Plattendatei). }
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

{ Wort-Scan ueber die Quellen, die die IDE sieht: Dateien auf der Platte und
  Puffer ohne Plattendatei. aBufferHits (ein Zaehler des Aufrufers, hier
  erhoeht) zaehlt die Fundstellen, die aus einem ungespeicherten Puffer kamen. }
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
    { Ein Name, den weder die Platte noch die IDE kennt, ist ein Tippfehler oder
      eine Datei eines anderen Projekts — kein Grund zu raten. } 
    aErr := 'file not found: ' + aFile
      + ' - no such file on disk, and the IDE holds no open editor or CodeTools '
      + 'buffer under this name either';
    Exit;
  end;
  Result := True;
end;

{ Die Quelldateien des offenen Projekts, so wie die IDE sie versteht — fuer ein
  Werkzeug, das nur die Kandidaten braucht und keinen Bericht ueber Puffer oder
  Mehrdeutigkeit will. } 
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

{ Die Mehrdeutigkeits-Antwort von CollectSearchFilesEx: ein Objekt pro Name, mit
  name / used / also_exists[]. } 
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

{ Dieselbe Stelle, aber mit den Kandidaten, die das Projekt hergibt: ein
  relativer Name aus einem nie gespeicherten Projekt kann an mehreren Orten
  existieren (der Projektordner fehlt, und die IDE arbeitet als Prozess in
  einem ganz anderen Ordner). Der erste Kandidat ist eine Regel, keine
  Erkenntnis. Darum fragt die Stelle nach: ein Kandidat, der hier keinen
  Bezeichner traegt, kann nicht gemeint sein, und findet sich gar keiner, sagt
  die Antwort, welche Orte gemeint sein koennen — suchen und benennen in der
  falschen gleichnamigen Datei ist der teuerste Fehler, den diese Werkzeuge
  machen koennen. } 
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
    { Ein Exit(Result) an dieser Stelle waer eine stillen False-Antwort ohne
      Fehler: Result ist hier nie gesetzt worden, nur found. Genau das hat die
      Probe am laufenden IDE-Server gefunden — find_usages und hover_info
      antworteten leer. }
    Result := True;
    Exit;
  end;
  aErr := 'no identifier at ' + want + ':' + IntToStr(aLine) + ':'
    + IntToStr(aCol) + ' - put line/column on the identifier itself';
  if other then
  begin
    { Der Name existiert woanders auch: das muss hier stehen, sonst haelt der
      Aufrufer die untersuchte Datei fuer die einzige. }
    aErr := aErr + LineEnding + 'this name stands at more than one place and '
      + 'none of them carries an identifier at this position. Candidates from '
      + 'the open project:';
    for i := 0 to aCandidates.Count - 1 do
      if SameUnitBaseName(aCandidates[i], want) then
        aErr := aErr + LineEnding + '  ' + aCandidates[i];
  end;
end;

{ Prueft nicht die Stelle, sondern die Datei: eine, die die IDE haelt, ist auch
  ohne Plattendatei eine Datei. } 

function PathEndsWithSource(const aFile: string): Boolean;
var
  e: string;
begin
  e := LowerCase(ExtractFileExt(aFile));
  Result := (e = '.pas') or (e = '.pp') or (e = '.inc') or (e = '.lpr') or
            (e = '.dpr') or (e = '.p');
end;

{ 'C:\x\a.pas:12:5' oder '/x/a.pas:12:5' in Datei, Zeile, Spalte wenden. }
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

{ --- code_outline --- }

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
  Writing := False;  { liest nur }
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
{ --- find_usages --- }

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
    + 'Answers {count, usages:[{file,line,column,text}]} - the place to start '
    + 'before a rename or when following a symbol.');
  Writing := False;  { liest nur - der Read-only-Schalter der Einstellungen laesst es immer zu }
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

{ Der Identifier an der gewünschten Stelle: ohne ihn kann kein Wort-Scan helfen.
  FindUsages braucht ihn für die Nachprüfung über alle Projektdateien. }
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
    { Erst die Kandidaten des Projekts, dann die Stelle: ein relativer Name aus
      einem nie gespeicherten Projekt ist erst nach dieser Aufloesung weissbar. } 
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
    { CodeTools kennt auch Quellen ohne Plattendatei — es haelt sie selbst im
      Speicher. Ohne den Puffernamen in der Liste waere die Liste leer und
      CodeTools wuerde mit 'the file list is empty' abbrechen, genau bei dem
      Fall, den der Nutzer gerade hat (ein nie gespeichertes Projekt). } 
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
      { Ein echter CodeTools-Fehler (nicht nur die AuflösungsLücke) bleibt eine
        Fehlerantwort — sonst verschleieren wir einen Defekt. }
      aErr := ctErr;
      Exit;
    end;
    o := TJSONObject.Create;
    arr := TJSONArray.Create;
    try
      for i := 0 to hits.Count - 1 do
      begin
        { 'pfad:zeile:spalte' in die drei Felder wenden. Der Pfad kann selbst
          Doppelpunkte tragen (ein Laufwerk), deshalb wird von hinten gelesen. }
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
      { Wort-Scan über dieselben Dateien: CodeTools sieht in dieser Umgebung
        nur Stellen in EINER Datei (Einheiten-Auflösung fehlt, siehe
        lm.textscan) — was der Scan findet, kommt als ungeprüfte Zusatzliste. }
      nt := 0;
      nbuf := 0;
      ScanSourcesForWord(files, ident, skip, more, nbuf);
      ScanSourcesForWord(buffers, ident, skip, more, nbuf);
      o.Add('identifier', ident);
      o.Add('count', n);
      o.Add('usages', arr);
      o.Add('text_match_count', nt);
      o.Add('files_searched', files.Count + buffers.Count);
      if nbuf > 0 then o.Add('text_matches_from_unsaved_buffers', nbuf);
      if buffers.Count > 0 then
      begin
        { Quellen, die es auf der Platte nicht gibt: nur im IDE-Editor. } 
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
        { Dieses Projekt hat keinen eigenen Ordner (nie gespeichert): diese
          Dateien lagen im Ordner einer Datei, die sich die IDE gemerkt hat. } 
        arr := TJSONArray.Create;
        for i := 0 to fromHist.Count - 1 do arr.Add(fromHist[i]);
        o.Add('found_via_ide_open_files_history', arr);
      end;
      if amb.Count > 0 then
      begin
        { Derselbe Tragename liegt an mehreren Orten. Suchen kann man in so einer
          Lage nur in einer der Dateien — welche gemeint war, weiss allein der
          Aufrufer, also nennt die Antwort die gewaehlte und den Rest. } 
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

{ --- hover_info --- }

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
  Writing := False;  { liest nur - der Read-only-Schalter der Einstellungen laesst es immer zu }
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
  { Der Name kann relativ sein (ein nie gespeichertes Projekt) und an mehreren
    Orten stehen: erst aufloesen, dann die Stelle nehmen, die dort einen
    Bezeichner traegt. } 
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
  { Fallback (lm.textscan): in dieser IDE schlägt das Nachschlagen über
    Einheiten fehl — suchen wir die Deklarationszeile des Wortes per Muster. }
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

{ --- rename_symbol --- }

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
  ctfiles := nil; { wird erst spaeter erzeugt; der finally block ruft immer
    .Free dafuer auf — ein nicht initialisierter Zeiger dort ist ein Access
    Violation der IDE, nicht eine Fehlermeldung (2026-11-14 im mehrdeutigen
    Zweig von rename_symbol gelaufen) }
  try
    CollectSearchFilesEx(files, buffers, unresolved, fromHist, amb);
    cands.Assign(files);
    for i := 0 to buffers.Count - 1 do
      if cands.IndexOf(buffers[i]) < 0 then cands.Add(buffers[i]);
    if not PositionArgsAmong(aArgs, cands, fn, ln, cl, aErr) then Exit;
    if AmbiguousForName(amb, aArgs.Get('unit_file', '')) then
    begin
      { Umbenennen schreibt in Dateien. Unter mehreren gleichnamigen Dateien
        waer die Wahl eine Vermutung, und die kostet Arbeit des Nutzers. } 
      aErr := 'rename_symbol refused: this name exists at more than one place, '
        + 'and a rename cannot guess which one is meant. Pass unit_file with the '
        + 'full path of the file you mean; the places this project resolves it '
        + 'to are: ' + AmbiguousList(amb, aArgs.Get('unit_file', ''));
      Exit;
    end;
    { CodeTools haelt auch Quellen ohne Plattendatei im Speicher. Ohne ihren Namen
      in der Liste waere die Liste bei einem nie gespeicherten Projekt leer und
      CodeTools faende keine Referenz — genau der Fall, in dem das Werkzeug
      sonst grundlos 'no reference found' meldete. }
    ctfiles := TStringList.Create;
    ctfiles.Assign(files);
    for i := 0 to buffers.Count - 1 do
      if ctfiles.IndexOf(buffers[i]) < 0 then ctfiles.Add(buffers[i]);
    { Vorher merken, welchen Puffern die IDE eigene ungespeicherte Aenderungen
      zutraut: nur bei einem vorher sauberen Puffer darf nach unserem Schreib-
      vorgang zwangsweise neu geladen werden. }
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
        { Quellen ohne Plattendatei — ein nie gespeichertes Projekt, eine nie
          gespeicherte Einheit. Der Umbenennungs-Weg ueber die Platte endet vor
          ihnen, und das muss in die Antwort. } 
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
        { Hier ist Vorsicht angebracht: die Dateien liegen auf der Platte, aber
          die IDE kennt sie nur unter einem relativen Namen, weil das Projekt
          nie gespeichert wurde. Ein Speichern aus dem IDE-Editor heraus kann
          den Umbenennungsstand zurueckschreiben, und ein Speichern unter einem
          neuen Ordner zieht die Projektdatei nach. } 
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
        { Fuer eine Umbenennung ist das der gefaehrlichste Fall: geschrieben wird
          in eine von mehreren gleichnamigen Dateien, und welche gemeint war,
          weiss nur der Aufrufer. Also beide nennen - aber ohne zu behaupten,
          die umbenannte Datei waere eine davon: die Liste beschreibt die
          Projekt-Namen, nicht unbedingt das Ziel des Aufrufs. }
        o.Add('ambiguous_files', amb);
        amb := nil;
        o.Add('ambiguity_note', 'the project resolves some of its own file names '
          + 'to more than one place: ambiguous_files names each such file name, '
          + 'the place that was used and the other places that exist '
          + '(also_exists). That list does not mean the renamed file was '
          + 'ambiguous - pass the full path when one of these names is what you '
          + 'meant, and check the other places by hand');
      end;
      { Die IDE-Puffer der geschriebenen Dateien nachziehen, sonst gilt der IDE
        die Datei als "auf dem Datenträger geaendert" und sie fragt vor dem
        nächsten Bauen modal nach (Befund 2026-11-14: dieses Dialogfeld hielt
        DoBuildProject 82 Sekunden). Dieser Zweig sitzt schon im Hauptthread,
        deshalb hier direkt und nicht über den Nachschreibe-Haken. }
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
      { Ehrliche Pruefung: steht der alte Name noch in einer Projektdatei oder
      in einem IDE-Puffer ohne Plattendatei, hat die Umbenennung diese Stelle
      uebersehen (in dieser IDE schlaegt die Einheiten-Aufloesung fehl) — das
      verschweigen wir nicht. } 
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
