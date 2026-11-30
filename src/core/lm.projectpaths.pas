{ SPDX-License-Identifier: Apache-2.0 }
{lazagent_mcp – lm.projectpaths
  The path mechanics of a Lazarus project file (`.lpi`): Entries into path lists
  (semicolon-separated, as LazCompilerOptions.OtherUnitFiles, IncludePath
  and SrcPath provide them), create macros, target directories and construction methods
  determine, form relative path lines, and collect parts of the project file.
  Read as text (same reason as in lm.projectsession).
  Since round 246 (point 24: split too large files), before in lm.roots.
  Level 0, headless-testable.}
unit lm.projectpaths;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes;

{Break down a path list as the project file holds it: Standing in
  with ';' separated therein (Phase 54 remeasured - LazCompilerOptions).
  OtherUnitFiles, IncludePath and SrcPath provide exactly this form.
  A colon is NOT a disconnector: Projects that work on a Windows machine
  have been created carrying drive paths such as Z:\source\PDC\PDC src. The
  earlier second separator PathSep (here ':') split such an entry into "Z" and
  "\source\PDC\PDC_src" — measured against the user's project.
  Empty pieces and spaces are omitted; return is the number of entries in aList.}
function SplitProjectPathList(const aRaw: string; aList: TStrings): Integer;
{Make a single search path entry so that you can do something with
  can start with him. Screws are considered separators, relative inputs are
  against the folder of the project file (aBaseDir), remain absolute as
  they are. The jerks are not marquees, they are from another
  Calculator: measured by the real project tree of the user (348 .lpi files, 2635)
  Entries) with separator interpretation 1470 Entries are an existing folder, without
  Divider interpretation only 620. Folders or files with a jolt in the name
  It is not in this tree (each 0), so the interpretation can not ruin anything. One
  Drive entry (C:/..., Z:/...) stops because it is not a folder here -
  the reason is reported by the caller. An entry with macro is only resolved
  (ExpandProjectPathMacros below), the rest is solved as above; a macro,
  that is not known here, remains unadvised: False and the reason in aWhy.
  aOut is the loosest path, even if it does not become a folder here; that
  The caller decides. False also with empty entry. aProjectText
  is the raw text of the project file from which the entry came - without it
  No one knows what $(ProjOutDir) is for. aLazarusYour is the installed
  Lazarus version ('' means: not known here).}
function ResolveProjectPathEntry(const aEntry, aBaseDir: string;
  out aOut: string; out aWhy: string;
  const aProjectText: string = ''; const aLazarusDir: string = ''): Boolean;
{The macros of a search path entry in folder names on this machine
  transform. Measured by the real project tree of the user (round 203/204: 3452)
  Entries into the four search path ports of 377 project files, 849 of them with
  a macro), the macro there is always exactly $(ProjOutDir): an entry that
  nowhere, because the project file does not name the folder, but
  The IDE makes it its output path.
  Known macros: $(ProjOutDir) = the output path of the same project file
  (<UnitOutputDirectory>), $(ProjectDir) = the folder of the project file,
  $(LazarusDir) = the built-in version (only if the caller knows),
  $(TargetCPU) and $(TargetOS) = the target on which this program is built.
  An unknown macro lets drop the whole entry: a half-loester
  Path is dangerous as a search path because it points into a foreign folder
  can. A $(without end and macro layers beyond eight depths)
  errors as well. aWhy calls the macro by name; AOut is ungracious at False.}
function ExpandProjectPathMacros(const aEntry, aProjectText, aProjectDir,
  aLazarusDir: string; out aOut: string; out aWhy: string): Boolean;
{The output path provided by a project file: the carrier
  <UnitOutputDirectory> (909 carry in the measured tree), with the macros in it
  (lib/$(TargetCPU)-$(TargetOS) is the usual form) and to the folder
  of the project file. False and the reason in aWhy if the carry
  is missing or your path calls a macro that is not known here.}
function ProjectOutputDir(const aProjectText, aProjectDir: string;
  out aOut: string; out aWhy: string): Boolean;
{A detached folder back into the spelling relative to the project folder
  bring. The IDE writes a new search path and a project is
  Used between two computers (real case: OtherUnitFiles)
  "Z:\source\PDC\PDC_src\;Z:\source\PDC\lazarus_komponenten\..." in
  /home/muckl/PDC/PDC src/tests/dtus calc test/Project1.lpi: an absolute
  path from this computer is worth nothing on the other computer, a
  More relative works on both. Separate with '/' because Windows and
  Linux both disconnectors apply. aOut is without terminating separator; '.' is
  The folder itself. false for two different roots (two drives), or
  one of the two paths has no root at all — then only the absolute
  Path as form. Also false if there is nothing in common except the root
  (Goal /opt/lib, project folder /home/muckl/proj): such a path is a
  chain of ascents out of the project and into no man’s land, and
  It certainly does not apply on the other computer. A common folder
  Below the root (in Windows the piece after the drive) is the
  Condition that a relative search path must fulfill. Compared to the
  root without upper case (C): and
  c: are the same drive), the folder names below on this machine with
  (Linux distinguishes them), on a drive without. aTarget and aBaseYou are
  Removed paths, back strokes are considered to be separators.}
function RelativeSearchPathEntry(const aTarget, aBaseDir: string;
  out aOut: string): Boolean;
{Which search path entries of a project file are counted, and what
  Out front. Measured against 377 real project files
  (/home/muckl/PDC/PDC src, Log build/probe r209 session.log): all 377
  write a `<BuildModes>` block with 856 ways, and in 145 files
  The wise men's blocks call different search paths. An example
  (DLLProc/DLLProcSVC/DLLPROCSVC.lpi): its release mode `..\..` and
  `..\..\..\lazarus components` into the project, which the default mode does not
  called. The header of the file (outside the construction-wise block) only applies to
  WITHOUT wearing your own CompilerOptions. Name 479 of the 856 wise men
  such a carrier, and in 272 cases the head and block are different
  (build/probe r209 blocks.py, Log build/probe r209 blocks.log):
  Only the block applies on its own; the header is discarded. Reproduced in the
  IDE (build/probe r209 ide modes.log): a block with two separate search paths
  versus one header with two others, the IDE reports exactly its two folders,
  and a block without any search-path attribute reports none. Return:
  0 = the file does not know any build-mode attribute (counts the whole file), 1 = the
  It is called wise (it counts your block alone as soon as he has a
  calls their own `CompilerOptions` wearer, otherwise the head plus their block,
  2 = the file knows construction sages, but none with this name (it
  counts only the head), 3 = there is no name called (it counts head and all
  wise together. aOtherModes names the sages whose block does not count
  has been; aOtherValues gets their raw search path value lists.
  aHeadValues (may be nile) gets the raw search path value lists of the
  Head, if the block of the said way thrusts them. Both lists
  are emptied beforehand: in it is after what remains outside, and nothing
  otherwise.}
function ProjectPathScanText(const aProjectText, aBuildMode: string;
  out aScanText: string; out aOtherModes: string;
  aOtherValues, aHeadValues: TStrings): Integer;
{The same with an additional statement: aBlockOwnsOptions is true if the
  Block of the found way calls its own `CompilerOptions` wearer - then
  he pushes the head of the file (479 of 856 wise to 377 real files),
  Log build/probe_r209_blocks.log).}
function ProjectPathScanTextEx(const aProjectText, aBuildMode: string;
  out aScanText: string; out aOtherModes: string;
  out aBlockOwnsOptions: Boolean; aOtherValues, aHeadValues: TStrings): Integer;
{The head of a project file: its text outside the first
  BuildModes wear. All 377 real files call such a carry (log)
  build/probe r209 session.log; their head contains the search paths that apply,
  as long as a sage does not call his own `CompilerOptions`. A file without
  This stretcher has no head of its own - her whole text is her head.}
function ProjectHeaderText(const aProjectText: string): string;
{Number of raw search path inputs called aFromText and aIntoText not.
  Compared is the raw entry before each lot - it is about the number of
  Introduction that leaves a reading outside, and a loose comparison
  Then the message was sent out (the same procedure as for the
  messages about other build modes).}
function UnusedPathEntries(const aFromText, aIntoText: string): Integer;

{---- Bearings as the IDE wears them (not always a path on the record)

  Post-measured in the ongoing IDE on 2026-11-14: a never saved project
  (`project1`, ProjectInfoFile = '' and therefore no project folder)
  sources relative — 'project1.lpr' and 'unit1.pas' — and the editor of the same
  Unity as well. The IDE as a process works in a different folder
  (/home/muckl), the finished files are in /home/muckl/tmp. A search,
  takes such names unroasted in their file list, finds nothing and says
  none of this (the find in find usages: text match count 0, during
  project1.lpr:25 carries the identifier. The functions here set the
  Candidates open that a caller must try through — advised here
  nothing, whether a candidate exists, decides the caller.}

{True, if aPath is by itself a viable path: a drive
  ('C:/..' or 'C:\..') or a leading separator ('/..').}
function PathIsAbsolute(const aPath: string): Boolean;

{True, if a and b are the same part name — without folder, size/small match.
  The way in which an open editor and a project entry recognize each other.}
function SameUnitBaseName(const a, b: string): Boolean;

{The candidates among whom the IDE finds a source on the plate, in
  This order (emptiness paths and duplicates fall away, reversal is the
  Number of candidates in aOut:
  1. aName itself, if it is already a viable path;
  Loosed against aProjectDir — the folder of the project file ('' if the
     Project was never saved and therefore it has no folder;
  Loose against the folder of each absolute name from aKnownNames, which
     wears the same worm as aName: holds the IDE exactly this
     file open, then its editor knows where it lies (no guesses);
  4. Each folder in aExtraDirs — the folders in which the
     Caller has already found other sources of the same project (an
     Assumption, but the next;
  5. Loose against aCwd — the working directory of the IDE, the last guess.
  aKnownNames and aExtraDirs may be nil.}
function SourceFileCandidates(const aName, aProjectDir: string;
  aKnownNames, aExtraDirs: TStrings; const aCwd: string;
  aOut: TStrings; aWithCwd: Boolean = True): Integer;

{Of the same candidates, only those who really exist on the plate,
  the same order; Resetting is their number.
  More than one means ambiguous: the same worm is in two places. The
  Order is a rule, not a decision — who takes the first without it
  Say, search or name possibly in the wrong file. Therefore, these
  All function, and the caller reports which one he uses and what else.
  still equal.}
function ExistingSourceFiles(const aName, aProjectDir: string;
  aKnownNames, aExtraDirs: TStrings; const aCwd: string;
  aExisting: TStrings; aWithCwd: Boolean = True): Integer;

const
  {The worms, as the project file writes them: `IncludeFiles` is the
    Name there (902 carry in the measured tree), `IncludePath` is the IDE name
    for the same entry (0 carry) - both are in the list, so that no
    Project file with one or the other name is overtaken.}
  LPI_TAGS: array[0..3] of string =
    ('OtherUnitFiles', 'IncludeFiles', 'IncludePath', 'SrcPath');

implementation

uses
  lm.projectsession, lm.projectmacros;

function SplitProjectPathList(const aRaw: string; aList: TStrings): Integer;
var
  parts: TStringList;
  piece: string;
  i: Integer;
begin
  Result := 0;
  if aList = nil then Exit;
  parts := TStringList.Create;
  try
    parts.Text := StringReplace(aRaw, ';', LineEnding, [rfReplaceAll]);
    for i := 0 to parts.Count - 1 do
    begin
      piece := Trim(parts[i]);
      if piece <> '' then
      begin
        aList.Add(piece);
        Inc(Result);
      end;
    end;
  finally
    parts.Free;
  end;
end;

{The goal on which this program is built: writing a project file
  lib/$(TargetCPU)-$(TargetOS), and FPC already knows both when building. Empty on
  a goal that the IDE does not know as a macro value - then the reason says.}


{Replaces $(Name) in aEntry by the values the caller knows. One
  unknown macro or a $(without end: false, and aWhy calls this macro).}

{The values of all carry with this name, in the order of the text. The
  Wear name must be completed (empty, tab, changeover, '/' or '>') so that
  Not a longer name. The value attribute must be within the
  part lies.}
{The raw value of <UnitOutputDirectory> as the project file
  Write (“when the stretcher is missing or empty”).}


function ProjectOutputDir(const aProjectText, aProjectDir: string;
  out aOut: string; out aWhy: string): Boolean;
var
  raw, sub, ignored: string;
begin
  Result := False;
  aOut := '';
  aWhy := '';
  if not OutDirRawOfText(aProjectText, raw) then
  begin
    aWhy := 'the project file names no output directory (UnitOutputDirectory)';
    Exit;
  end;
  if not SubstituteMacros(raw, '', aProjectDir, '', sub, aWhy) then Exit;
  Result := ResolveProjectPathEntry(sub, aProjectDir, aOut, ignored);
  if not Result then
  begin
    aWhy := 'the project file output directory is not a path: ' + raw;
    aOut := '';
  end;
end;


function ExpandProjectPathMacros(const aEntry, aProjectText, aProjectDir,
  aLazarusDir: string; out aOut: string; out aWhy: string): Boolean;
var
  raw, sub, outdir, why, base, chosen: string;
  variants: TStringList;
begin
  Result := False;
  aOut := '';
  aWhy := '';
  outdir := '';
  if OutDirRawOfText(aProjectText, raw) then
  begin
    base := Trim(aProjectDir);
    if base = '' then base := GetCurrentDir;
    if SubstituteMacros(raw, '', base, aLazarusDir, sub, why) then
      if ResolveProjectPathEntry(sub, base, outdir, why) then
        outdir := ExcludeTrailingPathDelimiter(outdir);
    {The released output path applies to the built-in goal of this program.
      A project from another machine does not have this folder, but
      the folder of their destination in the same place. Exactly such a folder is
      taken; Several remain unspecified and are called later.}
    if (outdir <> '') and not DirectoryExists(outdir) then
    begin
      variants := TStringList.Create;
      try
        if OutputDirTargetVariants(aProjectText, base, aLazarusDir, chosen,
          variants) = 1 then
          outdir := ExcludeTrailingPathDelimiter(chosen);
      finally
        variants.Free;
      end;
    end;
  end;
  if (outdir = '') and (Pos('$(projoutdir)', LowerCase(aEntry)) > 0) then
  begin
    if Trim(aProjectText) = '' then
      aWhy := 'macro $(ProjOutDir) needs the project file text'
    else
      aWhy := 'macro $(ProjOutDir) remains unknown: the project file names '
        + 'no output directory (UnitOutputDirectory)';
    Exit;
  end;
  Result := SubstituteMacros(aEntry, outdir, Trim(aProjectDir), aLazarusDir,
    aOut, aWhy);
end;

function ResolveProjectPathEntry(const aEntry, aBaseDir: string;
  out aOut: string; out aWhy: string;
  const aProjectText: string; const aLazarusDir: string): Boolean;
var
  p, base, expanded: string;
  isDrive: Boolean;
begin
  Result := False;
  aOut := '';
  aWhy := '';
  p := Trim(aEntry);
  if p = '' then
  begin
    aWhy := 'empty search-path entry';
    Exit;
  end;
  {First the macros, then the rest: a $(ProjOutDir) from the project file is
    on this computer a completely normal folder, and only after that decides
    whether he exists here.}
  if Pos('$(', p) > 0 then
  begin
    {A separate holder for the result: the same variable as input and
      To pass as output makes the input empty before the macros
      even look at the macros.}
    expanded := '';
    if not ExpandProjectPathMacros(p, aProjectText, aBaseDir, aLazarusDir,
      expanded, aWhy) then
    begin
      if aWhy = '' then
        aWhy := 'macro in search path remains unknown: ' + Trim(aEntry);
      Exit;
    end;
    p := expanded;
    if p = '' then
    begin
      aWhy := 'the search-path entry remains empty after the macro: ' + Trim(aEntry);
      Exit;
    end;
  end;
  {Screws are separators in the project file, not name marks.}
  p := StringReplace(p, '\', '/', [rfReplaceAll]);
  while (Length(p) >= 2) and (p[1] = '/') and (p[2] = '/') do
    Delete(p, 1, 1);
  isDrive := (Length(p) >= 2) and (p[2] = ':') and
    (((p[1] >= 'A') and (p[1] <= 'Z')) or ((p[1] >= 'a') and (p[1] <= 'z')));
  if ((Length(p) > 1) and (p[1] = '/')) or isDrive then
    aOut := p
  else
  begin
    base := Trim(aBaseDir);
    if base = '' then base := GetCurrentDir;
    aOut := ExpandFileName(IncludeTrailingPathDelimiter(base) + p);
  end;
  Result := True;
end;

{Separate a path separated with '/' into root and the pieces behind it. One
  Root here is a drive letter with ':' (the spelling that a
  Leave Windows folder in a project file) or the '/' root. Without
  Root (a relative piece) remains aRoot empty. Empty pieces fall away.}
{Separate a path separated with '/' into root and the pieces behind it. One
  Root here is a drive letter with ':' (the spelling that a
  Leave Windows folder in a project file) or the '/' root. Without
  Root (a relative piece) remains aRoot empty. Empty pieces fall away.}
procedure SplitPathRoot(const aPath: string; out aRoot: string;
  aRest: TStrings);
var
  parts: TStringList;
  rest, piece: string;
  i: Integer;
begin
  aRoot := '';
  if aRest <> nil then aRest.Clear;
  if aPath = '' then Exit;
  if (Length(aPath) >= 2) and (aPath[2] = ':') and
     (((aPath[1] >= 'A') and (aPath[1] <= 'Z')) or
      ((aPath[1] >= 'a') and (aPath[1] <= 'z')))
  then
  begin
    aRoot := UpperCase(Copy(aPath, 1, 2));
    rest := Copy(aPath, 3, MaxInt);
  end
  else if aPath[1] = '/' then
  begin
    aRoot := '/';
    rest := Copy(aPath, 2, MaxInt);
  end
  else
    rest := aPath;
  parts := TStringList.Create;
  try
    parts.Text := StringReplace(rest, '/', LineEnding, [rfReplaceAll]);
    for i := 0 to parts.Count - 1 do
    begin
      piece := parts[i];
      if piece <> '' then
        if aRest <> nil then aRest.Add(piece);
    end;
  finally
    parts.Free;
  end;
end;

function RelativeSearchPathEntry(const aTarget, aBaseDir: string;
  out aOut: string): Boolean;
var
  t, b, rootT, rootB: string;
  ts, bs, res: TStringList;
  i, common, ups: Integer;
  s: string;

  function SameSeg(const x, y: string): Boolean;
  begin
    if rootT <> '/' then Result := CompareText(x, y) = 0
    else Result := CompareStr(x, y) = 0;
  end;

begin
  Result := False;
  aOut := '';
  t := StringReplace(Trim(aTarget), '\', '/', [rfReplaceAll]);
  b := StringReplace(Trim(aBaseDir), '\', '/', [rfReplaceAll]);
  while (Length(t) > 1) and (t[Length(t)] = '/') do Delete(t, Length(t), 1);
  while (Length(b) > 1) and (b[Length(b)] = '/') do Delete(b, Length(b), 1);
  ts := TStringList.Create;
  bs := TStringList.Create;
  res := TStringList.Create;
  try
    SplitPathRoot(t, rootT, ts);
    SplitPathRoot(b, rootB, bs);
    if (rootT = '') or (rootB = '') then Exit;
    if CompareText(rootT, rootB) <> 0 then Exit;
    common := 0;
    while (common < ts.Count) and (common < bs.Count) and
          SameSeg(ts[common], bs[common]) do Inc(common);
    ups := bs.Count - common;
    {Apart from the root, nothing in common: the relative path leads nowhere
      to. The absolute remains the only form that gives something.}
    if (common = 0) and (ups > 0) then Exit;
    for i := 1 to ups do res.Add('..');
    for i := common to ts.Count - 1 do res.Add(ts[i]);
    if res.Count = 0 then
      aOut := '.'
    else
    begin
      s := '';
      for i := 0 to res.Count - 1 do
      begin
        if i > 0 then s := s + '/';
        s := s + res[i];
      end;
      aOut := s;
    end;
    Result := True;
  finally
    ts.Free;
    bs.Free;
    res.Free;
  end;
end;

{The wearing name of a construction mode ends at the first empty, tab, wrapping, '/' or
  '>' after '<Item'; only the same closing day closes (an Item1 does not
  Item2 on. A self-closing item carrier is available, but brings
  no own search paths: for it applies what is in the head of the file.
  If, on the other hand, the piece calls its own CompilerOptions wear, it applies to itself
  alone, and the head of the file no longer applies.}
{The wearing name of a construction mode ends at the first empty, tab, wrapping, '/' or
  '>' after '<Item'; only the same closing day closes (an Item1 does not
  Item2 on. A self-closing item carrier is available, but brings
  no own search paths: for it applies what is in the head of the file.
  If, on the other hand, the piece calls its own CompilerOptions wear, it applies to itself
  alone, and the head of the file no longer applies.}
function ProjectPathScanTextEx(const aProjectText, aBuildMode: string;
  out aScanText: string; out aOtherModes: string;
  out aBlockOwnsOptions: Boolean; aOtherValues, aHeadValues: TStrings): Integer;

  function NameOf(const aTagHead: string): string;
  var p, q: Integer;
  begin
    Result := '';
    p := Pos('Name="', aTagHead);
    if p = 0 then Exit;
    Inc(p, 6);
    q := Pos('"', Copy(aTagHead, p, MaxInt));
    if q > 0 then Result := Copy(aTagHead, p, q - 1);
  end;

var
  txt, outer, scan, body, head, tag, name, closeTag: string;
  bmStart, bmEnd, i, n, k, e, t: Integer;
  selfClosing, found, owns: Boolean;
begin
  Result := 0;
  aScanText := aProjectText;
  aOtherModes := '';
  aBlockOwnsOptions := False;
  if aOtherValues <> nil then aOtherValues.Clear;
  if aHeadValues <> nil then aHeadValues.Clear;
  txt := aProjectText;
  bmStart := Pos('<BuildModes', txt);
  if bmStart = 0 then Exit;
  bmEnd := Pos('<' + '/BuildModes>', txt);
  if (bmEnd = 0) or (bmEnd < bmStart) then Exit;
  Inc(bmEnd, Length('<' + '/BuildModes>'));
  if Trim(aBuildMode) = '' then
  begin
    Result := 3;
    aScanText := txt;
    Exit;
  end;
  outer := Copy(txt, 1, bmStart - 1) + Copy(txt, bmEnd, MaxInt);
  scan := outer;
  found := False;
  i := bmStart;
  while i < bmEnd do
  begin
    n := Pos('<Item', Copy(txt, i, bmEnd - i));
    if n = 0 then Break;
    n := i + n - 1;
    k := n + 5;
    while (k <= bmEnd) and not (txt[k] in [' ', #9, #13, #10, '/', '>']) do
      Inc(k);
    {The name WITHOUT the pointed bracket: the last day becomes
      assembled.}
    tag := Copy(txt, n + 1, k - n - 1);
    selfClosing := False;
    while (k <= bmEnd) and (txt[k] <> '>') do
    begin
      if (txt[k] = '/') and (k < bmEnd) and (txt[k + 1] = '>') then
        selfClosing := True;
      Inc(k);
    end;
    if k > bmEnd then Break;
    head := Copy(txt, n, k - n + 1);
    Inc(k);
    if selfClosing then
      body := ''
    else
    begin
      closeTag := '<' + '/' + tag + '>';
      e := Pos(closeTag, Copy(txt, k, bmEnd - k));
      if e = 0 then Break;
      body := Copy(txt, k, e - 1);
      Inc(k, e - 1 + Length(closeTag));
    end;
    name := NameOf(head);
    if CompareText(name, Trim(aBuildMode)) <> 0 then
    begin
      if aOtherModes <> '' then aOtherModes := aOtherModes + ', ';
      aOtherModes := aOtherModes + name;
      if aOtherValues <> nil then
        for t := Low(LPI_TAGS) to High(LPI_TAGS) do
          CollectTagValues(body, LPI_TAGS[t], aOtherValues);
    end
    else
    begin
      found := True;
      {A way with its own CompilerOptions wear applies to itself alone: the
        IDE takes over its options completely, and what the head of the file
        He did not seek it any more (measured with three probes).
        build/probe r209 ide modes.log. Without its own carry, the head is.}
      owns := Pos('<' + 'CompilerOptions', body) > 0;
      aBlockOwnsOptions := owns;
      if owns then
      begin
        scan := body;
        if aHeadValues <> nil then
          for t := Low(LPI_TAGS) to High(LPI_TAGS) do
            CollectTagValues(outer, LPI_TAGS[t], aHeadValues);
      end
      else
        scan := outer + body;
    end;
    i := k;
  end;
  aScanText := scan;
  if found then Result := 1 else Result := 2;
end;

function ProjectPathScanText(const aProjectText, aBuildMode: string;
  out aScanText: string; out aOtherModes: string;
  aOtherValues, aHeadValues: TStrings): Integer;
var owns: Boolean;
begin
  Result := ProjectPathScanTextEx(aProjectText, aBuildMode, aScanText,
    aOtherModes, owns, aOtherValues, aHeadValues);
end;

function ProjectHeaderText(const aProjectText: string): string;
var bmStart, bmEnd: Integer;
begin
  Result := aProjectText;
  bmStart := Pos('<BuildModes', aProjectText);
  if bmStart = 0 then Exit;
  bmEnd := Pos('<' + '/BuildModes>', aProjectText);
  if (bmEnd = 0) or (bmEnd < bmStart) then Exit;
  Inc(bmEnd, Length('<' + '/BuildModes>'));
  Result := Copy(aProjectText, 1, bmStart - 1)
    + Copy(aProjectText, bmEnd, MaxInt);
end;

function PathIsAbsolute(const aPath: string): Boolean;
begin
  Result := (aPath <> '') and
    ((aPath[1] = PathDelim) or (ExtractFileDrive(aPath) <> ''));
end;

function SameUnitBaseName(const a, b: string): Boolean;
begin
  Result := (a <> '') and (b <> '') and SameText(ExtractFileName(a), ExtractFileName(b));
end;

function SourceFileCandidates(const aName, aProjectDir: string;
  aKnownNames, aExtraDirs: TStrings; const aCwd: string;
  aOut: TStrings; aWithCwd: Boolean): Integer;
var
  i: Integer;
  n, d: string;

  procedure AddCand(const x: string);
  var
    j: Integer;
  begin
    if x = '' then Exit;
    for j := 0 to aOut.Count - 1 do
      if SameText(aOut[j], x) then Exit;
    aOut.Add(x);
  end;

  procedure AddResolved(const base: string);
  begin
    if base = '' then Exit;
    AddCand(ExcludeTrailingPathDelimiter(base) + PathDelim + aName);
  end;

begin
  aOut.Clear;
  if aName = '' then Exit;
  n := Trim(aName);
  if PathIsAbsolute(n) then
  begin
    {An absolutely worn name is his own candidate — no other
      Solution, otherwise 'C:/x/unit1.pas' would suddenly have the project folder
      on the drive.}
    AddCand(n);
    Result := aOut.Count;
    Exit;
  end;
  AddResolved(aProjectDir);
  if aKnownNames <> nil then
    for i := 0 to aKnownNames.Count - 1 do
    begin
      d := Trim(aKnownNames[i]);
      if (d = n) or not PathIsAbsolute(d) then Continue;
      if not SameUnitBaseName(d, n) then Continue;
      AddResolved(ExtractFilePath(d));
    end;
  if aExtraDirs <> nil then
    for i := 0 to aExtraDirs.Count - 1 do
      AddResolved(aExtraDirs[i]);
  if aWithCwd then AddResolved(aCwd);
  Result := aOut.Count;
end;

function ExistingSourceFiles(const aName, aProjectDir: string;
  aKnownNames, aExtraDirs: TStrings; const aCwd: string;
  aExisting: TStrings; aWithCwd: Boolean): Integer;
var
  cands: TStringList;
  i: Integer;
begin
  if aExisting = nil then Exit(0);
  aExisting.Clear;
  cands := TStringList.Create;
  try
    SourceFileCandidates(aName, aProjectDir, aKnownNames, aExtraDirs, aCwd,
      cands, aWithCwd);
    for i := 0 to cands.Count - 1 do
      if FileExists(cands[i]) then aExisting.Add(cands[i]);
  finally
    cands.Free;
  end;
  Result := aExisting.Count;
end;

function UnusedPathEntries(const aFromText, aIntoText: string): Integer;
var fromV, intoV, fromE, intoE: TStringList;
  i, j, n, t: Integer;
  hit: Boolean;
begin
  Result := 0;
  fromV := TStringList.Create;
  intoV := TStringList.Create;
  fromE := TStringList.Create;
  intoE := TStringList.Create;
  try
    for t := Low(LPI_TAGS) to High(LPI_TAGS) do
    begin
      CollectTagValues(aFromText, LPI_TAGS[t], fromV);
      CollectTagValues(aIntoText, LPI_TAGS[t], intoV);
    end;
    for i := 0 to fromV.Count - 1 do
      SplitProjectPathList(fromV[i], fromE);
    for i := 0 to intoV.Count - 1 do
      SplitProjectPathList(intoV[i], intoE);
    n := 0;
    for i := 0 to fromE.Count - 1 do
    begin
      hit := False;
      for j := 0 to intoE.Count - 1 do
        if fromE[i] = intoE[j] then
        begin
          hit := True;
          Break;
        end;
      if not hit then Inc(n);
    end;
    Result := n;
  finally
    fromV.Free;
    intoV.Free;
    fromE.Free;
    intoE.Free;
  end;
end;

{The value of an attribute in a carrier: `Name="Debug"` and `Active="Release"`
  Writes the IDE like this, without HTML unit and without reference marks in the value.}
end.
