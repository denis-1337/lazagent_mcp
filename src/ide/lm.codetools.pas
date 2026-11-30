{ SPDX-License-Identifier: Apache-2.0 }
{lazagent_mcp – lm.codetools (Level 4)
  Direct access to CodeTools (CodeToolBoss) for the three tools
  find usages, rename symbol and hover info. Everything here is in the IDE main thread
  (the caller passes via lm.maintread), because CodeTools knows no own
  Threads.

  re-measured with a compilation and transit time probe (build/ct/ct probe2),
  Fixtures /tmp/ctfix/a.pas and b.pas, 2026-11-13:
   - `FindSmartHint(Code, X, Y)` returns the type of an identifier
     (e.g. 'var GlobalThing: integer'); X = column, Y = line, both 1-based.
   - `FindReferencesInFiles(Files, DeclCode, DeclCaretXY, SearchInComments, Tree)`
     works and holds the locations in a TAVLTree from `PCodeXYPosition `
     (fields `.Code`, `.X`, `.Y`).
   - `RenameIdentifier(Tree, Old, New, DeclCode, @DeclCaretXY, DottedIdents)`
     and `ApplyChanges` go through and report errors about `ErrorMessage `
     (measured: 'expected FooBar, but ZzzRenamed found'). Without an ongoing IDE
     Write the files but NOT back (apply=True, file unmodified)
     - without the IDE plugin page of CodeTools, the holding of the buffers is missing.
     This is why `CTRenameSymbol` checks after writing and turns to a
     renaming at the locations found; the answer
     It tells you which way was used. In the ongoing IDE (real use)
     the CodeTools way is the right one: it gets undo stack and
     "modified" marking of the editors.}
unit lm.codetools;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Types, AVL_Tree, fpjson,
  CodeToolManager, CodeCache, CodeTree, CTUnitGraph;

{The reference as text line: 'path:line:column: text'.}
function CTFindUsages(const aDeclFile: string; aLine, aCol: Integer;
  aFiles: TStrings; aOut: TStrings; out aErr: string): Integer;

{Checks the form of a file list (one file per entry, no entry with
  Line jump) — look at the welcome on implementation.}
function CheckFileList(aList: TStrings; out aErr: string): Boolean;

{Provides the type/declaration of the identifier in place.}
function CTHoverInfo(const aUnitFile: string; aLine, aCol: Integer;
  out aText, aErr: string): Boolean;

{Renames the identifier at the location. aFiles = the files searched
  become (project files and open editors). aChanged calls the files that
  are really different; aMethod refers to the path used ('codetools') or
  'text_positions').}
function CTRenameSymbol(const aDeclFile: string; aLine, aCol: Integer;
  const aOldName, aNewName: string; aFiles: TStrings;
  aChanged, aBufferOnly: TStrings; out aMethod, aErr: string): Integer;

{A gullous Pascal identifier? (Check before CodeTools is asked.)}
function IsPascalIdent(const aName: string): Boolean;

implementation

uses
  lm.log;

{File content byte-read and write exactly - same rule as in
  lm.tools.fs: line ending and missing newline remaining at the file end
  preserved.}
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

{The line of a reference, gutted — from the text that the IDE for
  sees the source: the buffer of CodeTools first (it carries unstored)
  Editor changes and the sources of a never saved project, otherwise
  the plate file. If you only picked the plate, you would find a place in
  a never stored or modified source no or a false text
  there. The lines per source remain in aCache (Strings[i] = name of the
  Source, Objects[i] = their lines, so that several references of the same source
  Do not get the same file several times.}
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

{Empty the row space — the lists hang as objects on the list and
  Otherwise they will stay.}
procedure FreeLineCache(aCache: TStrings);
var
  i: Integer;
begin
  for i := 0 to aCache.Count - 1 do
    if aCache.Objects[i] <> nil then TStringList(aCache.Objects[i]).Free;
  aCache.Clear;
end;

{Turn the TAVLTree from CodeToolBoss into a flat list of references.}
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

{Check the form of a file list before CodeTools gets it: one file per
  Entry, no empty entry, no entry with line jump. The findings of:
  The current IDE was `TCodeToolManager.FindReferencesInFiles unable to load
  ".../project1.lpr\n.../umain.pas"` — the list was as ONE entry with
  line jump arrived (earlier `aList.Add(u.Text)` in lm.tools.code) and
  It ended deep in CodeTools as `EStringListError: List index (0) out of bounds`.}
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
    {The paths (failed search, bad list) are before the
      Creation of the filing: without this number test, the auraeum threw itself
      EStringListError: List index (0) out of bounds
      the honest error message — exactly the result from the ongoing IDE.}
    FreeLineCache(cache);
    found.Free;
    cache.Free;
    files.Free;
  end;
end;

{Ten points in a row in the text: Is there a whole word?}
{Is aWord aPos (from 1) its own word? The letter before the
  The word and the letter AFTER the end of the word may not be an identifier
  be. (An earlier assistant checked `aPos + 1` — this is the second letter)
  of the sought word itself, therefore the judgment always failed and the
  Renaming on the sites was never carried out.}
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

{Counts how many of the references in aText already have aName. This is the
  Proof that CodeTools really wrote — a missing hit is
  no success.}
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

{renaming at the points found: line for line from back to front,
  so that the front digits retain gullible numbers. Numbers of entities that
  It really does carry the old word.}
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
  perFile: TStrings;      {File -> Number of Finds}
  byFile: TList;          {file -> TList of references}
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

  {Step 1: collect the references. The tree belongs to CodeToolBoss and
    is consumed when renaming, therefore secure the positions beforehand.}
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

    {Step 2: the way over CodeTools - it gets Undo stack and
      editor mark.}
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

    {Step 3: Check if the files are really different. Without the
      CodeTools IDE page does not write anything to ApplyChanges (measured); then
      The path remains over the found places.}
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
        {No stand on the plate: the source lives only in the buffer of the IDE — a
          never saved project or unit (finding)
          2026-11-14: a project without .lpi wears 'unit1.pas'. To be checked
          only in the buffer that CodeTools itself has edited;
          Nothing is written, because there is no file. The caller
          Find out about aBufferOnly.}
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
        {The only proof that the CodeTools path has written:
          The new name appears at the sites. Measured in this session
          (2026-11-14): without reporting the IDE page of CodeTools
          `RenameIdentifier` and `ApplyChanges` Success, but the file on the
          Plate remains unchanged — counting as success was a mistake
          (the answer was called renamed=2, method=codetools, and nothing was
          happened).}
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
      {The CodeTools way did not write anything (or only partially).}
      if aMethod = 'codetools' then
      begin
        LogLn(llWarn, 'codetools rename left ' + fn + ' unchanged; ' +
          'renaming at the found positions instead');
        aMethod := 'text_positions';
      end;
      if not onDisk then
      begin
        {There is no file to write into: the place remains,
          how CodeTools left their buffer, and the caller must
          say (save project or use editor edit).}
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
