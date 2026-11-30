{ SPDX-License-Identifier: Apache-2.0 }
{lazagent_mcp – lm.projectmacros
  The macro and target folder mechanics of a Lazarus project file (`.lpi`):
  Replace macros that collect target wearers (`OtherUnitFiles`, `IncludeFiles`,
  `IncludePath`, `SrcPath`), read the target directory of the file and
  Play through target folders that use $(TargetCPU) and $(TargetOS)
  and the two target names on which this program itself is built.
  Read as text (same reason as in lm.projectsession).
  Since round 253 (point 24: split too large files), previously in
  lm.projectpaths. Level 0, headless-testable.}
unit lm.projectmacros;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes;

{Find the output path as it is meant on this computer.
  The loosest output path applies to the built-in goal of this program
  (LpiTargetCpu, LpiTargetOs). If a project comes from another machine,
  there is no such folder here, but at the point where the project file
  If your target macro writes, the folder of that target lies.
  Measured by the real tree of the user (377 project files, 391 of them with
  <UnitOutputDirectory>): 376 write target macros into the output path
  ("lib\$(TargetCPU)-$(TargetOS)" 555, with "...\release" 140-, with
  "...\debug" 134-, in slash spelling 26 times, and not a single
  Project file names a target in the file itself (0 carry <Target OS=CPU=>);
  the IDE fetches the values from the set compiler, fTargetCPU/fTargetOS in
  /usr/share/lazarus/4.8.0/ide/buildmanager.pas:675-684). Under these conditions
  188 exactly one target folder, 22 several, 166 none.
  The folder names: x86 64-win64 (157), x86 64-freebsd (11), x86 64-linux (10),
  i386-win32 (8).
  Exactly one suitable folder is taken, several remain a guesswork and
  They are called in aOthers. A folder fits only if it has the shape of the carry
  meets: $(TargetCPU) and $(TargetOS) are each for exactly one folder name,
  the rest of the stretcher must recur word-by-word (one stretcher)
  "lib/$(TargetCPU)-$(TargetOS)/release" looks for lib/<name>-<name>/release
  And not just any folder. This is the number of matching folders.
  aChosen is only set at exactly one.}
function OutputDirTargetVariants(const aProjectText, aProjectDir,
  aLazarusDir: string; out aChosen: string; aOthers: TStrings): Integer;
{The goal on which this program is built, in the spelling of the
  Lazarus macros ('x86 64', 'linux'), for a target that is not considered macro value
  is known. A project file writes lib/$(TargetCPU)-$(TargetOS); who the
  If you want to check, these two values are no different.}
function LpiTargetCpu: string;
function LpiTargetOs: string;
function SubstituteMacros(const aEntry, aOutDir, aProjectDir,
  aLazarusDir: string; out aOut: string; out aWhy: string): Boolean;
function CollectTagValues(const aText, aTag: string; aValues: TStrings): Integer;
function OutDirRawOfText(const aProjectText: string; out aRaw: string): Boolean;

implementation

{The goal on which this program is built: writing a project file
  lib/$(TargetCPU)-$(TargetOS), and FPC already knows both when building. Empty on
  a goal that the IDE does not know as a macro value - then the reason says.}
function LpiTargetCpu: string;
begin
{$IFDEF CPUX64}
  Result := 'x86_64';
{$ELSE}
  {$IFDEF CPU386}
  Result := 'i386';
  {$ELSE}
    {$IFDEF CPUAARCH64}
  Result := 'aarch64';
    {$ELSE}
      {$IFDEF CPUARM}
  Result := 'arm';
      {$ELSE}
  Result := '';
      {$ENDIF}
    {$ENDIF}
  {$ENDIF}
{$ENDIF}
end;

function LpiTargetOs: string;
begin
{$IFDEF LINUX}
  Result := 'linux';
{$ELSE}
  {$IFDEF WINDOWS}
  Result := 'win32';
  {$ELSE}
    {$IFDEF FREEBSD}
  Result := 'freebsd';
    {$ELSE}
  Result := '';
    {$ENDIF}
  {$ENDIF}
{$ENDIF}
end;

{Replaces $(Name) in aEntry by the values the caller knows. One
  unknown macro or a $(without end: false, and aWhy calls this macro).}
function SubstituteMacros(const aEntry, aOutDir, aProjectDir, aLazarusDir: string;
  out aOut: string; out aWhy: string): Boolean;

  function ValueOf(const aName: string; out aVal: string): Boolean;
  var
    v: string;
  begin
    Result := True;
    aVal := '';
    v := LowerCase(aName);
    if v = 'projoutdir' then
    begin
      if aOutDir = '' then Result := False else aVal := aOutDir;
    end
    else if v = 'projectdir' then
    begin
      if aProjectDir = '' then Result := False else aVal := aProjectDir;
    end
    else if v = 'lazarusdir' then
    begin
      if aLazarusDir = '' then Result := False else aVal := aLazarusDir;
    end
    else if v = 'targetcpu' then
    begin
      aVal := LpiTargetCpu;
      if aVal = '' then Result := False;
    end
    else if v = 'targetos' then
    begin
      aVal := LpiTargetOs;
      if aVal = '' then Result := False;
    end
    else
      Result := False;
  end;

var
  s, name, val: string;
  round, p, e, k: Integer;
begin
  Result := False;
  aOut := '';
  aWhy := '';
  s := Trim(aEntry);
  for round := 1 to 8 do
  begin
    p := Pos('$(', s);
    if p = 0 then
    begin
      aOut := s;
      Result := True;
      Exit;
    end;
    e := -1;
    for k := p + 2 to Length(s) do
      if s[k] = ')' then
      begin
        e := k;
        Break;
      end;
    if e < 0 then
    begin
      aWhy := 'macro without end in search path: ' + s;
      Exit;
    end;
    name := Copy(s, p + 2, e - p - 2);
    if not ValueOf(name, val) then
    begin
      aWhy := 'macro in search path remains unknown: $(' + name + ')';
      Exit;
    end;
    s := Copy(s, 1, p - 1) + val + Copy(s, e + 1, MaxInt);
  end;
  aWhy := 'a search-path entry does not tolerate too many macro layers: ' + aEntry;
end;

{The values of all carry with this name, in the order of the text. The
  Wear name must be completed (empty, tab, changeover, '/' or '>') so that
  Not a longer name. The value attribute must be within the
  part lies.}
function CollectTagValues(const aText, aTag: string; aValues: TStrings): Integer;
var
  rest, v, val: string;
  i, p, p2, gt, q, step: Integer;
begin
  Result := 0;
  if (aValues = nil) or (aTag = '') then Exit;
  i := 1;
  while i <= Length(aText) do
  begin
    rest := Copy(aText, i, MaxInt);
    p := Pos(aTag, rest);
    if p = 0 then Break;
    step := p + Length(aTag);
    if step <= Length(rest) then
    begin
      case rest[step] of
        ' ', #9, #13, #10, '/', '>':
        begin
          v := Copy(rest, step, MaxInt);
          gt := Pos('>', v);
          p2 := Pos('Value="', v);
          if (p2 > 0) and ((gt = 0) or (p2 < gt)) then
          begin
            val := Copy(v, p2 + 7, MaxInt);
            q := Pos('"', val);
            if q > 0 then val := Copy(val, 1, q - 1);
            if val <> '' then
            begin
              aValues.Add(val);
              Inc(Result);
            end;
          end;
        end;
      end;
    end;
    Inc(i, step);
  end;
end;

{The raw value of <UnitOutputDirectory> as the project file
  Write (“when the stretcher is missing or empty”).}
function OutDirRawOfText(const aProjectText: string; out aRaw: string): Boolean;
var
  vals: TStringList;
begin
  Result := False;
  aRaw := '';
  if Pos('UnitOutputDirectory', aProjectText) = 0 then Exit;
  vals := TStringList.Create;
  try
    if CollectTagValues(aProjectText, 'UnitOutputDirectory', vals) > 0 then
    begin
      aRaw := Trim(vals[0]);
      Result := aRaw <> '';
    end;
  finally
    vals.Free;
  end;
end;

function OutputDirTargetVariants(const aProjectText, aProjectDir,
  aLazarusDir: string; out aChosen: string; aOthers: TStrings): Integer;

  {A path in carry-writing (strokes as separators) into its pieces
    dismantling; empty pieces and '.' fall away. Count the pieces.}
  function Segments(const aPath: string; aList: TStrings): Integer;
  var
    s, piece: string;
    p: Integer;
  begin
    aList.Clear;
    s := StringReplace(Trim(aPath), '\', '/', [rfReplaceAll]);
    p := 1;
    while p <= Length(s) do
    begin
      piece := '';
      while (p <= Length(s)) and (s[p] <> '/') do
      begin
        piece := piece + s[p];
        Inc(p);
      end;
      Inc(p);
      if (piece <> '') and (piece <> '.') then aList.Add(piece);
    end;
    Result := aList.Count;
  end;

  {Check a piece of shape with placeholders against a folder name:
    '*' stands for the name that a macro of wear demands, and covers everything
    except for a disconnector ('$(TargetCPU)-$(TargetOS)' becomes available in the form of
    '*-*' and thus seeks a name with a hyphen in the middle. What Between
    standing on the placeholders, shall be the same word; large and
    Lower case is equal.}
  function PieceMatches(const aPattern, aName: string): Boolean;
  var
    piece: string;
    p, q, start, left: Integer;
  begin
    Result := False;
    if aPattern = '' then Exit(aName = '');
    start := 1;
    left := Length(aName);
    p := 1;
    while p <= Length(aPattern) do
    begin
      if aPattern[p] = '*' then
      begin
        Inc(p);
        Continue;
      end;
      q := p;
      while (q <= Length(aPattern)) and (aPattern[q] <> '*') do Inc(q);
      piece := Copy(aPattern, p, q - p);
      p := q;
      if p > Length(aPattern) then
      begin
        {the last piece must reach to the name end, otherwise the name hoards
          Sooner than before, when it comes.}
        if (left >= Length(piece)) and
           (CompareText(Copy(aName, Length(aName) - Length(piece) + 1,
             Length(piece)), piece) = 0) then
          Break
        else
          Exit;
      end;
      q := Pos(LowerCase(piece), LowerCase(Copy(aName, start, left)));
      if q = 0 then Exit;
      start := start + q - 1 + Length(piece);
      left := Length(aName) - start + 1;
    end;
    Result := True;
  end;

  {Compare form and folder path for piece; Various
    Staple numbers do not fit.}
  function ShapeMatches(const aForm, aName: string): Boolean;
  var
    f, n: TStringList;
    i: Integer;
  begin
    Result := False;
    f := TStringList.Create;
    n := TStringList.Create;
    try
      if Segments(aForm, f) <> Segments(aName, n) then Exit;
      for i := 0 to f.Count - 1 do
        if not PieceMatches(f[i], n[i]) then Exit;
      Result := True;
    finally
      f.Free;
      n.Free;
    end;
  end;

  {From aYour work the pieces of aForm in sequence. Discontinuation
    40 hits: a tree with hundreds of target folders is not a free choice, and
    the search should not wander through project speeds.}
  procedure Walk(const aDir, aForm: string; aFound: TStrings);
  var
    sr: TSearchRec;
    rc, k: Integer;
    rest, form: string;
    f: TStringList;
  begin
    {The cap applies when adding, not when entering the folder:
      The only folder with several matching destination folders was otherwise completely
      by, and the search counted more than the forty which they break off
      wants (measured in round 253 with 45 matching folders).}
    f := TStringList.Create;
    try
      Segments(aForm, f);
      if f.Count = 0 then Exit;
      rc := FindFirst(IncludeTrailingPathDelimiter(aDir) + '*', faDirectory, sr);
      while (rc = 0) and (aFound.Count < 40) do
      begin
        if (sr.Name <> '.') and (sr.Name <> '..') and
           ShapeMatches(f[0], sr.Name) then
        begin
          if f.Count = 1 then
            aFound.Add(IncludeTrailingPathDelimiter(aDir) + sr.Name)
          else
          begin
            rest := '';
            for k := 1 to f.Count - 1 do
              rest := rest + '/' + f[k];
            Walk(IncludeTrailingPathDelimiter(aDir) + sr.Name, rest, aFound);
          end;
        end;
        rc := FindNext(sr);
      end;
      FindClose(sr);
    finally
      f.Free;
    end;
  end;

var
  raw, starred, after, sub, why, head, form, base: string;
  seg: TStringList;
  found: TStringList;
  i, k: Integer;
begin
  Result := 0;
  aChosen := '';
  if aOthers <> nil then aOthers.Clear;
  if not OutDirRawOfText(aProjectText, raw) then Exit;
  starred := StringReplace(raw, '\', '/', [rfReplaceAll]);
  after := StringReplace(starred, '$(TargetCPU)', '*', [rfReplaceAll, rfIgnoreCase]);
  after := StringReplace(after, '$(TargetOS)', '*', [rfReplaceAll, rfIgnoreCase]);
  if after = starred then Exit;   {this part knows no target macro}
  base := Trim(aProjectDir);
  if base = '' then base := GetCurrentDir;
  {Loose the remaining macros (about $(ProjectDir)) first; a macro that
    is not known, makes the form unreadable - then is not sought.}
  if Pos('$(', after) > 0 then
  begin
    sub := '';
    if not SubstituteMacros(after, '', base, aLazarusDir, sub, why) then Exit;
    after := sub;
  end;
  seg := TStringList.Create;
  found := TStringList.Create;
  try
    Segments(after, seg);
    i := 0;
    while (i < seg.Count) and (Pos('*', seg[i]) = 0) do Inc(i);
    if i = seg.Count then Exit;   {No wildcard: not applicable}
    head := base;
    for k := 0 to i - 1 do
      head := IncludeTrailingPathDelimiter(head) + seg[k];
    if not DirectoryExists(head) then Exit;
    form := '';
    for k := i to seg.Count - 1 do
    begin
      if form = '' then form := seg[k] else form := form + '/' + seg[k];
    end;
    Walk(head, form, found);
    if found.Count = 0 then Exit;
    if aOthers <> nil then aOthers.AddStrings(found);
    Result := found.Count;
    if found.Count = 1 then aChosen := ExpandFileName(found[0]);
  finally
    seg.Free;
    found.Free;
  end;
end;
end.
