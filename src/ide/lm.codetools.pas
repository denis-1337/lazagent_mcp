{ lazagent_mcp – lm.codetools (Ebene 4)
  Der direkte Zugang zu CodeTools (`CodeToolBoss`) fuer die drei Werkzeuge
  find_usages, rename_symbol und hover_info. Alles hier laeuft im IDE-Hauptthread
  (der Aufrufer uebergibt per lm.maintread), denn CodeTools kennt keine eigenen
  Threads.

  Nachgemessen mit einer Compilier- und Laufzeitsonde (build/ct/ct_probe2,
  Fixtures /tmp/ctfix/a.pas und b.pas, 2026-11-13):
   - `FindSmartHint(Code, X, Y)` liefert den Typ eines Bezeichners
     (z. B. 'var GlobalThing: integer'); X = Spalte, Y = Zeile, beide ab 1.
   - `FindReferencesInFiles(Files, DeclCode, DeclCaretXY, SearchInComments, Tree)`
     arbeitet und haelt die Fundstellen in einem TAVLTree aus `PCodeXYPosition`
     (Felde `.Code`, `.X`, `.Y`).
   - `RenameIdentifier(Tree, Alt, Neu, DeclCode, @DeclCaretXY, DottedIdents)`
     und `ApplyChanges` laufen durch und melden Fehler ueber `ErrorMessage`
     (gemessen: 'expected FooBar, but ZzzRenamed found'). OHNE laufende IDE
     schreiben sie die Dateien aber NICHT zurueck (apply=True, Datei unveraendert)
     - ohne die IDE-Plugin-Seite von CodeTools fehlt das Halten der Puffer.
     Darum prueft `CTRenameSymbol` nach dem Schreiben nach und faellt auf ein
     nachpruefbares Umbenennen an den gefundenen Stellen zurueck; die Antwort
     nennt, welcher Weg benutzt wurde. In der laufenden IDE (dem echten Einsatz)
     ist der CodeTools-Weg der richtige: er erhaelt Undo-Stapel und
     "geaendert"-Markierung der Editoren. }
unit lm.codetools;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Types, AVL_Tree, fpjson,
  CodeToolManager, CodeCache, CodeTree, CTUnitGraph;

{ Die Fundstelle als Textzeile: 'pfad:zeile:spalte: text'. }
function CTFindUsages(const aDeclFile: string; aLine, aCol: Integer;
  aFiles: TStrings; aOut: TStrings; out aErr: string): Integer;

{ Prueft die Form einer Dateiliste (eine Datei pro Eintrag, kein Eintrag mit
  Zeilensprung) — schaue sich die Begruendung bei der Implementation an. }
function CheckFileList(aList: TStrings; out aErr: string): Boolean;

{ Liefert den Typ/die Deklaration des Bezeichners an der Stelle. }
function CTHoverInfo(const aUnitFile: string; aLine, aCol: Integer;
  out aText, aErr: string): Boolean;

{ Benennt den Bezeichner an der Stelle um. aFiles = die Dateien, die durchsucht
  werden (Projektdateien und offene Editoren). aChanged nennt die Dateien, die
  wirklich anders sind; aMethod nennt den benutzten Weg ('codetools' oder
  'text_positions'). }
function CTRenameSymbol(const aDeclFile: string; aLine, aCol: Integer;
  const aOldName, aNewName: string; aFiles: TStrings;
  aChanged, aBufferOnly: TStrings; out aMethod, aErr: string): Integer;

{ Ein gueltiger Pascal-Bezeichner? (Pruefung, bevor CodeTools gefragt wird.) }
function IsPascalIdent(const aName: string): Boolean;

implementation

uses
  lm.log;

{ Datei-Inhalt byte-genau lesen und schreiben - dieselbe Regel wie in
  lm.tools.fs: Zeilenenden und das fehlende Newline am Dateiende bleiben
  erhalten. }
function CTReadText(const aPath: string; out aText: string): Boolean;
var
  s: TFileStream;
begin
  Result := False;
  aText := '';
  try
    s := TFileStream.Create(aPath, fmOpenRead or fmShareDenyNone);
    try
      if s.Size > 4000000 then Exit;
      SetLength(aText, s.Size);
      if s.Size > 0 then
        s.ReadBuffer(aText[1], s.Size);
      Result := True;
    finally s.Free; end;
  except
    aText := '';
    Result := False;
  end;
end;

function CTWriteText(const aPath, aText: string): Boolean;
var
  s: TFileStream;
begin
  Result := False;
  try
    s := TFileStream.Create(aPath, fmCreate);
    try
      if aText <> '' then
        s.WriteBuffer(aText[1], Length(aText));
      Result := True;
    finally s.Free; end;
  except
    Result := False;
  end;
end;

function IsPascalIdent(const aName: string): Boolean;
var
  i: Integer;
  c: Char;
begin
  Result := aName <> '';
  if not Result then Exit;
  for i := 1 to Length(aName) do
  begin
    c := aName[i];
    if c = '_' then Continue;
    if (c in ['A'..'Z', 'a'..'z']) then Continue;
    if (i > 1) and (c in ['0'..'9']) then Continue;
    Exit(False);
  end;
end;

{ Die Zeile einer Fundstelle, entkernt — und zwar aus dem Text, den die IDE fuer
  die Quelle sieht: der Puffer von CodeTools zuerst (er traegt ungespeicherte
  Editor-Aenderungen und die Quellen eines nie gespeicherten Projekts), sonst
  die Plattendatei. Waehlte man nur die Platte, stuende zu einer Fundstelle in
  einer nie gespeicherten oder geaenderten Quelle kein oder ein falscher Text
  da. Die Zeilen pro Quelle bleiben in aCache stehen (Strings[i] = Name der
  Quelle, Objects[i] = ihre Zeilen), damit mehrere Fundstellen derselben Quelle
  nicht mehrfach dieselbe Datei holen. }
function SourceLineOf(aCode: TCodeBuffer; const aFile: string; aLine: Integer;
  aCache: TStrings): string;
var
  j: Integer;
  lines: TStringList;
  txt: String;
begin
  Result := '';
  if aLine < 1 then Exit;
  j := aCache.IndexOf(aFile);
  if j < 0 then
  begin
    lines := TStringList.Create;
    txt := '';
    if (aCode <> nil) and (aCode.Source <> '') then
      txt := aCode.Source
    else
      CTReadText(aFile, txt);
    lines.Text := txt;
    j := aCache.Add(aFile);
    aCache.Objects[j] := lines;
  end;
  lines := TStringList(aCache.Objects[j]);
  if aLine > lines.Count then Exit;
  Result := Trim(lines[aLine - 1]);
end;

{ Die Zeilen-Ablage entleeren — die Listen haengen als Objects an der Liste und
  sonst bleiben sie haengen. }
procedure FreeLineCache(aCache: TStrings);
var
  i: Integer;
begin
  for i := 0 to aCache.Count - 1 do
    if aCache.Objects[i] <> nil then TStringList(aCache.Objects[i]).Free;
  aCache.Clear;
end;

{ Der TAVLTree von CodeToolBoss in eine flache Liste von Fundstellen wenden. }
type
  TPosList = array of TCodeXYPosition;

procedure WalkTree(n: TAVLTreeNode; aList: TList);
begin
  if n = nil then Exit;
  WalkTree(n.Left, aList);
  if n.Data <> nil then aList.Add(n.Data);
  WalkTree(n.Right, aList);
end;

function CTHoverInfo(const aUnitFile: string; aLine, aCol: Integer;
  out aText, aErr: string): Boolean;
var
  buf: TCodeBuffer;
begin
  aText := '';
  aErr := '';
  if (aLine < 1) or (aCol < 1) then
  begin
    aErr := 'line and column must be >= 1';
    Exit(False);
  end;
  buf := CodeToolBoss.LoadFile(aUnitFile, True, False);
  if buf = nil then
  begin
    aErr := 'CodeTools cannot open ' + aUnitFile;
    Exit(False);
  end;
  aText := CodeToolBoss.FindSmartHint(buf, aCol, aLine);
  if aText = '' then
  begin
    aErr := CodeToolBoss.ErrorMessage;
    if aErr = '' then
      aErr := 'no declaration found at ' + aUnitFile + ':' + IntToStr(aLine) +
        ':' + IntToStr(aCol);
    Exit(False);
  end;
  Result := True;
end;

{ Prueft die Form einer Dateiliste, bevor CodeTools sie bekommt: eine Datei pro
  Eintrag, kein leerer Eintrag, kein Eintrag mit Zeilensprung. Der Befund aus
  der laufenden IDE war `TCodeToolManager.FindReferencesInFiles unable to load
  "…/project1.lpr\n…/umain.pas"` — die Liste war als EIN Eintrag mit
  Zeilensprung angekommen (frueher `aList.Add(u.Text)` in lm.tools.code) und
  endete tief in CodeTools als `EStringListError: List index (0) out of bounds`. }
function CheckFileList(aList: TStrings; out aErr: string): Boolean;
var
  i: Integer;
  s: string;
begin
  Result := False;
  aErr := '';
  if (aList = nil) or (aList.Count = 0) then
  begin
    aErr := 'the file list is empty';
    Exit;
  end;
  for i := 0 to aList.Count - 1 do
  begin
    s := aList[i];
    if Trim(s) = '' then
    begin
      aErr := 'the file list has an empty entry at position ' + IntToStr(i);
      Exit;
    end;
    if (Pos(#10, s) > 0) or (Pos(#13, s) > 0) then
    begin
      aErr := 'the file list must hold one file per entry - entry ' +
        IntToStr(i) + ' holds a line ending';
      Exit;
    end;
  end;
  Result := True;
end;

function CTFindUsages(const aDeclFile: string; aLine, aCol: Integer;
  aFiles: TStrings; aOut: TStrings; out aErr: string): Integer;
var
  decl: TCodeBuffer;
  files: TStringList;
  tree: TAVLTree;
  found: TList;
  i: Integer;
  p: PCodeXYPosition;
  cache: TStringList;
  caret: TPoint;
  ok: Boolean;
begin
  Result := 0;
  aErr := '';
  if not CheckFileList(aFiles, aErr) then Exit;
  decl := CodeToolBoss.LoadFile(aDeclFile, True, False);
  if decl = nil then
  begin
    aErr := 'CodeTools cannot open ' + aDeclFile;
    Exit;
  end;
  files := TStringList.Create;
  tree := nil;
  found := TList.Create;
  cache := TStringList.Create;
  try
    if (aFiles = nil) or (aFiles.Count = 0) then
      files.Add(aDeclFile)
    else
      files.Assign(aFiles);
    caret := Point(aCol, aLine);
    ok := CodeToolBoss.FindReferencesInFiles(files, decl, caret, False, tree);
    if not ok then
    begin
      aErr := CodeToolBoss.ErrorMessage;
      if aErr = '' then aErr := 'CodeTools could not search the references';
      Exit;
    end;
    if tree <> nil then WalkTree(tree.Root, found);
    for i := 0 to found.Count - 1 do
    begin
      p := PCodeXYPosition(found.Items[i]);
      if p = nil then Continue;
      aOut.Add(p^.Code.Filename + ':' +
        IntToStr(p^.Y) + ':' + IntToStr(p^.X) + ': ' +
        SourceLineOf(p^.Code, p^.Code.Filename, p^.Y, cache));
      Inc(Result);
    end;
  finally
    if tree <> nil then CodeToolBoss.FreeTreeOfPCodeXYPosition(tree);
    { Die Abbruchpfade (fehlgeschlagene Suche, schlechte Liste) liegen VOR dem
      Anlegen der Ablage: ohne diese Zahl-Pruefung warf das Auraeumen selbst
      `EStringListError: List index (0) out of bounds` und ueberdeckte damit
      die ehrliche Fehlermeldung — genau der Befund aus der laufenden IDE. }
    FreeLineCache(cache);
    found.Free;
    cache.Free;
    files.Free;
  end;
end;

{ Zehn Stellen hintereinander im Text: Ist dort ein ganzes Wort? }
{ Ist aWord an der Stelle aPos (ab 1) ein eigenes Wort? Der Buchstabe VOR dem
  Wort und der Buchstabe NACH DEM ENDE des Wortes duerfen kein Bezeichnerzeichen
  sein. (Ein frueherer Assistent pruefte `aPos + 1` — das ist der zweite Buchstabe
  des gesuchten Wortes selbst, darum schlug die Pruefung IMMER fehl und das
  Umbenennen auf den Fundstellen wurde nie ausgefuehrt.) }
function WordBoundary(const aText: string; aPos: Integer;
  const aWord: string): Boolean;
  function IsIdentChar(c: Char): Boolean;
  begin
    Result := (c = '_') or (c in ['A'..'Z', 'a'..'z', '0'..'9']);
  end;
var
  before, after: Integer;
begin
  Result := False;
  if (aPos < 1) or (aWord = '') then Exit;
  if aPos + Length(aWord) - 1 > Length(aText) then Exit;
  before := aPos - 1;
  if (before >= 1) and IsIdentChar(aText[before]) then Exit;
  after := aPos + Length(aWord);
  if (after <= Length(aText)) and IsIdentChar(aText[after]) then Exit;
  Result := True;
end;

{ Zaehlt, wie viele der Fundstellen in aText bereits aName tragen. Das ist der
  Nachweis, dass CodeTools wirklich geschrieben hat — ein fehlender Treffer ist
  kein Erfolg. }
function NameAtPositions(const aText, aName: string; aPositions: TList): Integer;
var
  lines: TStringList;
  i, ln, col: Integer;
  s: String;
  p: PCodeXYPosition;
begin
  Result := 0;
  lines := TStringList.Create;
  try
    lines.Text := aText;
    for i := 0 to aPositions.Count - 1 do
    begin
      p := PCodeXYPosition(aPositions.Items[i]);
      if p = nil then Continue;
      ln := p^.Y; col := p^.X;
      if (ln < 1) or (ln > lines.Count) then Continue;
      s := lines.Strings[ln - 1];
      if Copy(s, col, Length(aName)) <> aName then Continue;
      if not WordBoundary(s, col, aName) then Continue;
      Inc(Result);
    end;
  finally
    lines.Free;
  end;
end;

{ Umbenennen an den gefundenen Stellen: Zeile fuer Zeile von hinten nach vorne,
  damit die vorderen Stellen gueltige Nummern behalten. Zaehlt die Stellen, die
  wirklich das alte Wort tragen. }
function RenameInText(const aText, aOld, aNew: string; aPositions: TList;
  out aOutText: string): Integer;
var
  lines: TStringList;
  i, ln, col: Integer;
  s: String;
  pos: PCodeXYPosition;
begin
  Result := 0;
  lines := TStringList.Create;
  try
    lines.Text := aText;
    for i := aPositions.Count - 1 downto 0 do
    begin
      pos := PCodeXYPosition(aPositions.Items[i]);
      if pos = nil then Continue;
      ln := pos^.Y;
      col := pos^.X;
      if (ln < 1) or (ln > lines.Count) then Continue;
      s := lines.Strings[ln - 1];
      if (col < 1) or (col > Length(s)) then Continue;
      if Copy(s, col, Length(aOld)) <> aOld then Continue;
      if not WordBoundary(s, col, aOld) then Continue;
      s := Copy(s, 1, col - 1) + aNew + Copy(s, col + Length(aOld), MaxInt);
      lines.Strings[ln - 1] := s;
      Inc(Result);
    end;
    aOutText := lines.Text;
  finally
    lines.Free;
  end;
end;

function CTRenameSymbol(const aDeclFile: string; aLine, aCol: Integer;
  const aOldName, aNewName: string; aFiles: TStrings;
  aChanged, aBufferOnly: TStrings; out aMethod, aErr: string): Integer;
var
  decl: TCodeBuffer;
  cb: TCodeBuffer;
  onDisk: Boolean;
  files: TStringList;
  tree: TAVLTree;
  found: TList;
  i: Integer;
  p: PCodeXYPosition;
  caret: TPoint;
  ok: Boolean;
  perFile: TStrings;      { datei -> zahl der funde }
  byFile: TList;          { datei -> TList der Fundstellen }
  j: Integer;
  fn, txt, newtxt: String;
  done, changed, already, missed: Integer;
  list: TList;
begin
  Result := 0;
  aMethod := '';
  aErr := '';
  if not CheckFileList(aFiles, aErr) then Exit;
  if not IsPascalIdent(aOldName) then
  begin
    aErr := 'old name is not a Pascal identifier: ' + aOldName;
    Exit;
  end;
  if not IsPascalIdent(aNewName) then
  begin
    aErr := 'new name is not a Pascal identifier: ' + aNewName;
    Exit;
  end;
  if SameText(aOldName, aNewName) then
  begin
    aErr := 'old and new name are the same';
    Exit;
  end;
  decl := CodeToolBoss.LoadFile(aDeclFile, True, False);
  if decl = nil then
  begin
    aErr := 'CodeTools cannot open ' + aDeclFile;
    Exit;
  end;

  { Schritt 1: die Fundstellen einsammeln. Der Tree gehoert CodeToolBoss und
    wird beim Umbenennen verbraucht, deshalb die Positionen vorher sichern. }
  files := TStringList.Create;
  tree := nil;
  found := TList.Create;
  perFile := TStringList.Create;
  byFile := TList.Create;
  try
    if (aFiles = nil) or (aFiles.Count = 0) then
      files.Add(aDeclFile)
    else
      files.Assign(aFiles);
    caret := Point(aCol, aLine);
    if not CodeToolBoss.FindReferencesInFiles(files, decl, caret, False, tree) then
    begin
      aErr := CodeToolBoss.ErrorMessage;
      if aErr = '' then aErr := 'CodeTools could not find the references';
      Exit;
    end;
    if tree <> nil then WalkTree(tree.Root, found);
    if found.Count = 0 then
    begin
      aErr := 'no reference to ' + aOldName + ' found at ' + aDeclFile + ':' +
        IntToStr(aLine) + ':' + IntToStr(aCol);
      Exit;
    end;

    { Schritt 2: der Weg ueber CodeTools - er erhaelt Undo-Stapel und
      Editor-Markierung. }
    ok := CodeToolBoss.RenameIdentifier(tree, aOldName, aNewName, decl, @caret, False);
    if not ok then
    begin
      aErr := CodeToolBoss.ErrorMessage;
      if aErr = '' then aErr := 'CodeTools refused the rename';
      Exit;
    end;
    ok := CodeToolBoss.ApplyChanges;
    aMethod := 'codetools';
    if not ok then
      LogLn(llWarn, 'codetools ApplyChanges said false: ' + CodeToolBoss.ErrorMessage);

    { Schritt 3: nachpruefen, ob die Dateien wirklich anders sind. Ohne die
      IDE-Seite von CodeTools schreibt ApplyChanges nichts (gemessen); dann
      bleibt der Weg ueber die gefundenen Stellen. }
    for i := 0 to found.Count - 1 do
    begin
      p := PCodeXYPosition(found.Items[i]);
      if p = nil then Continue;
      fn := p^.Code.Filename;
      j := perFile.IndexOf(fn);
      if j < 0 then
      begin
        j := perFile.Add(fn);
        byFile.Add(TList.Create);
      end;
      TList(byFile.Items[j]).Add(p);
    end;
    done := 0;
    missed := 0;
    for i := 0 to perFile.Count - 1 do
    begin
      fn := perFile[i];
      list := TList(byFile.Items[i]);
      txt := '';
      onDisk := FileExists(fn);
      if onDisk then
      begin
        if not CTReadText(fn, txt) then
        begin
          aErr := 'cannot read ' + fn + ' for the check after the rename';
          Exit;
        end;
      end
      else
      begin
        { Kein Stand auf der Platte: die Quelle lebt nur im Puffer der IDE — ein
          nie gespeichertes Projekt oder eine nie gespeicherte Einheit (Befund
          2026-11-14: ein Projekt ohne .lpi traegt 'unit1.pas'). Nachzupruefen
          geht hier nur in dem Puffer, den CodeTools selbst bearbeitet hat;
          geschrieben wird nichts, denn eine Datei gibt es nicht. Der Aufrufer
          erfahrt es ueber aBufferOnly. }
        cb := CodeToolBoss.FindFile(ExpandFileName(fn));
        if cb = nil then
        begin
          aErr := 'cannot read ' + fn + ' for the check after the rename';
          Exit;
        end;
        txt := cb.Source;
        if aBufferOnly <> nil then aBufferOnly.Add(fn);
      end;
      changed := RenameInText(txt, aOldName, aNewName, list, newtxt);
      if changed = 0 then
      begin
        { Der einzige Nachweis dafuer, dass der CodeTools-Weg geschrieben hat:
          der neue Name steht an den Fundstellen. Gemessen in dieser Sitzung
          (2026-11-14): ohne die IDE-Seite von CodeTools melden
          `RenameIdentifier` und `ApplyChanges` Erfolg, aber die Datei auf der
          Platte bleibt unveraendert — das als Erfolg zu zaehlen war ein Fehler
          (die Antwort nannte renamed=2, method=codetools, und nichts war
          geschehen). }
        already := NameAtPositions(txt, aNewName, list);
        if already = list.Count then
        begin
          Inc(done, already);
          Continue;
        end;
        LogLn(llWarn, 'codetools rename changed nothing in ' + fn + ' (' +
          IntToStr(list.Count - already) + ' of ' + IntToStr(list.Count) +
          ' found place(s) unverified)');
        Inc(missed, list.Count - already);
        Continue;
      end;
      { Der CodeTools-Weg hat nichts geschrieben (oder nur teilweise). }
      if aMethod = 'codetools' then
      begin
        LogLn(llWarn, 'codetools rename left ' + fn + ' unchanged; ' +
          'renaming at the found positions instead');
        aMethod := 'text_positions';
      end;
      if not onDisk then
      begin
        { Es gibt keine Datei, in die man schreiben koennte: die Stelle bleibt,
          wie CodeTools ihren Puffer hinterlassen hat, und der Aufrufer muss es
          sagen koennen (Projekt speichern oder editor_edit benutzen). }
        Inc(missed, list.Count - already);
        Continue;
      end;
      if not CTWriteText(fn, newtxt) then
      begin
        aErr := 'cannot write ' + fn;
        Exit;
      end;
      aChanged.Add(fn);
      Inc(done, changed);
    end;
    Result := done;
    if (Result = 0) and (aErr = '') then
    begin
      if (aBufferOnly <> nil) and (aBufferOnly.Count > 0) then
        aErr := 'nothing was renamed on disk: every found place stands in a '
          + 'source with no file on disk (' + aBufferOnly.Text + ') — CodeTools '
          + 'can only change its IDE buffer there, so save the project '
          + '(File > Save As) or change it with editor_edit'
      else
        aErr := 'nothing was renamed: ' + IntToStr(missed) +
          ' found place(s) could not be verified in the file(s)';
    end;
  finally
    if tree <> nil then CodeToolBoss.FreeTreeOfPCodeXYPosition(tree);
    for i := 0 to byFile.Count - 1 do TList(byFile.Items[i]).Free;
    byFile.Free;
    perFile.Free;
    found.Free;
    files.Free;
  end;
end;

end.
