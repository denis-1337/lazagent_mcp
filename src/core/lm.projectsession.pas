{ SPDX-License-Identifier: Apache-2.0 }
{lazagent_mcp – lm.projectsession
  Reading the Lazarus session file (`.lps`): which design name the session,
  what units it runs as a store name, what a tag-head of properties
  wears, and when an element belongs to the active session. It is read as
  Text: a second real XML parser would be a second half tree in the
  Project, and the answers lazagent needs, stand in a tag-head.
  Since round 246 (point 24: split too large files), before in lm.roots.
  Level 0, headless-testable.}
unit lm.projectsession;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes;

{The construction method that was set up in a project ZULETZT - without IDE
  Questions. Measured against 377 real project files (/home/muckl/PDC/PDC src, log)
  build/probe r209 session.log: no one mentions the set way in
  the project file itself (0 of 377 with `BuildModes Active=`), all 377
  write `SessionStorage Value='InProjectDir'', and is next to 361 of 377
  a `.lps' which calls one wise man - in 225 cases another than the
  Standard way of the file (in the file it is always the first piece, 377 of
  377). The IDE restores exactly this way when it
  opens (Log build/probe r209 lazbuild.log: lazbuild prints it first, and
  build/probe r209 ide modes.log: the IDE calls what the session file calls.
  The names of the filings are in ProjectSessionStorageNames
  (/usr/share/lazarus/4.8.0/components/buildintf/projectintf.pas:282-287):
  `InProjectInfo` = session in the project file itself, `InProjectDir` =
  Session file `.lps` in the project folder, `InIDEConfig` = session file in the
  Filing the IDE, `None` = no session at all. Measured at 488
  real project files of the Lazarus tree: 383 `InProjectDir`, 87
  `InIDEConfig`, not a single `InProjectInfo` or `None`; at the 377
  Project files of your own probe exclusively `InProjectDir`.
  The storage of the IDE is measured (Log build/probe r211 naming.log with
  `lazbuild --get-build-modes`): a flat folder
  `<ConfigDir>/projectsessions`, filename exactly the project name with `.lps` -
  a capital letter `.LPS`, another name and a subfolder will not
  read. According to this filing, two projects with the same name in
  different folders share ONE session (measured, log)
  build/probe r211 collide.log - the path of the project is in the
  session file not, so this is not to be checked; The message is always
  the file that was read. A project file without this note applies as follows:
  `InProjectInfo` (DefaultProjectSessionStorage, line 297). True and
  aModeName if a manner is named; aWhere says where it was read.
  False and aWhere with the reason if none is to be read - no reason to
  Guess, but a message for the reader. aSessionText (may be nile)
  gets the raw text of the session file if one has been read: it can
  the blocks of the construction sages ALL carry their search paths themselves - at 13 of 361
  real files, the project file does not know the set way,
  the session file specifies its entire block (Log build/probe r210 session modes.log).
  The same experience applies in the filing of the IDE: your block moves the block
  of the project file - measured on the living IDE bm live has other=True against
  bm core has other=False (Log build/probe r211 store run.log). A meeting in
  of the project file itself (`InProjectInfo`) does not fill the list: then read
  the project file itself - on the surveyed stock not a single
  Project file such a session share. Dafu call 4 out of 865 real
  Files the Active attribute in their OWN Build Wise Wear, and none of
  which carries a session (Log build/probe r217 store paths.log): aWhere calls
  then this wear by name and not a sitting - it is chosen by
  lazbuild anyway (fixture /tmp/r217 bm/act with Active="Beta" in the
  Project Carriage prints --get-build-modes Beta before Alpha and Gamma.
  aStoreDir (standard empty) is the explicitly named storage of the
  IDE session (SessionStorage InIDEConfig): the IDE holds it at its
  --pcp, and the environment does not know lazbuild (log)
  build/probe r211 naming.log. Who - test, probe or later the
  IDE level - knows its own filing folder, passes it through here; Without
  Indication is the environment.}
function ProjectSessionBuildMode(const aProjectFile, aProjectText: string;
  out aModeName, aWhere: string; aSessionText: TStrings = nil;
  const aStoreDir: string = ''): Boolean;
{The filing folder that the IDE uses for its sessions, as well as the
  Terminal CLI can only guess from the environment: LAZARUS CONFIG DIR, otherwise
  LOCALAPPDATA/lazarus (Windows), otherwise HOME/.lazarus, otherwise empty. The IDE
  If this shelf is on your --pcp -- from the outside, you don't know:
  lazbuild does not observe any environment variable (log)
  build/probe r211 naming.log), and the probe has an IDE with --pcp without
  And then, as the Scriptures say,
  build/probe r211 nopcp run.log. Who knows his filing - test, probe or
  the IDE level — it submits to ReadProjectSearchPaths.}
function IDESessionStoreDir: string;
{The filing rule itself, without environment: express specification, otherwise
  `aConfigDir` (LAZARUS CONFIG DIR), otherwise `aLocalAppData` (LOCALAPPDATA, **only)
  on Windows** — finding PS-03 in findings qwen flash unsloth q6), otherwise
  `aHome` (HOME) with .lazarus, otherwise empty.}
function SessionStoreDirFromEnv(const aExplicitDir, aConfigDir,
  aLocalAppData, aHome: string): string;
{The unit files, which a text calls, nude and small written:
  the project file under <Units>, the session file as well (the IDE)
  writes each filename in each session, project.pp:1849 with
  XMLConfig.SetValue(Path+'Filename/Value',...)). Measured against 393 real
  Session files at /home/muckl/PDC/PDC src (log)
  build/probe r213 signature.log: 393 out of 393 call file names, 0 out of 393
  name a title in the session - the title is not suitable as a feature.
  It is linked to 'Filename' so that a 'UsageFilename' does not count.
  Rucks are considered disconnectors because the IDE writes on Windows.}
function SessionUnitNames(const aText: string; aNames: TStrings): Integer;
{False if the session file names the same project as the project file
  (common unit name) or if one of the two does not
  Unity file - then nothing to compare and nothing occupied.
  True only if both files are named and no single name is common;
  aSig then calls up to three session files for the message.}
function SessionStoreNamesForeignProject(const aProjectText, aSessionText: string;
  out aSig: string): Boolean;
implementation

{The value of an attribute in a carry. The IDE writes `Name="Debug" and
  `Active="Release"" — without space around the same character, with double
  Reference mark. **Indulgent since round 266** (finding PS-05 in
  findings qwen flash unsloth q6): the narrow version read e.g. `Active = "Beta"`
  and `Active='Beta'' and then reported the **file** does not name any
  set construction mode — a statement about the reader. This is dangerous.
  because lazbuild (lazxml) accepts exactly these spellings: the file name
  The wise man, only the reader did not understand it. Empty space is now allowed
  The same sign, simple as double characters and another
  upper/lower case of the name; The name must remain on the border
  ('Value=' does not match 'MainValue='). aOddSpelling says if the wearer
  Name of the attribute, but no readable value came out of it – the message must be
  then do not claim that the file does not name it.}
function AttrOfTagHeadInfo(const aHead, aAttr: string;
  out aOddSpelling: Boolean): string;
var i, n, m, stop: Integer;
  q: Char;
begin
  Result := '';
  aOddSpelling := False;
  n := Length(aAttr);
  i := 1;
  while i + n - 1 <= Length(aHead) do
  begin
    if (CompareText(Copy(aHead, i, n), aAttr) = 0)
      and ((i = 1) or (aHead[i - 1] in [' ', #9, '<', '"', #39]))
      and ((i + n > Length(aHead)) or (aHead[i + n] in [' ', #9, '='])) then
    begin
      m := i + n;
      while (m <= Length(aHead)) and (aHead[m] in [' ', #9]) do Inc(m);
      if (m <= Length(aHead)) and (aHead[m] = '=') then
      begin
        Inc(m);
        while (m <= Length(aHead)) and (aHead[m] in [' ', #9]) do Inc(m);
        if (m <= Length(aHead)) and (aHead[m] in ['"', #39]) then
        begin
          q := aHead[m];
          Inc(m);
          stop := m;
          while (stop <= Length(aHead)) and (aHead[stop] <> q) do Inc(stop);
          if stop <= Length(aHead) then
          begin
            Result := Copy(aHead, m, stop - m);
            aOddSpelling := False;
            Exit;
          end;
        end;
      end;
      aOddSpelling := True;
    end;
    Inc(i);
  end;
end;

function AttrOfTagHead(const aHead, aAttr: string): string;
var odd: Boolean;
begin
  Result := AttrOfTagHeadInfo(aHead, aAttr, odd);
end;

{The sign on the spot, #0 outside — for the border after a
  part name.}
function TextCharAt(const aText: string; aIndex: Integer): Char;
begin
  if (aIndex < 1) or (aIndex > Length(aText)) then Exit(#0);
  Result := aText[aIndex];
end;

{The place of the `>' that closes the head of the carrier opening at aOpen.}
function ElementHeadEnd(const aText: string; aOpen: Integer): Integer;
begin
  Result := Pos('>', aText, aOpen + 1);
end;

{Does the wearer opening at aOpen end self-closing (`/>`)?}
function SelfClosedElement(const aText: string; aOpen: Integer): Boolean;
var stop: Integer;
begin
  stop := ElementHeadEnd(aText, aOpen);
  Result := (stop > 0) and (TextCharAt(aText, stop - 1) = '/');
end;

{Is aPos in a ProjectSession wear? The IDE writes its session in
  a separate carry: in the session file it is the root in which
  Project file (SessionStorage InProjectInfo) a subset. Without
  Closing wear, the rest of the file is considered a session.}
function InsideSessionElement(const aText: string; aPos: Integer): Boolean;
var at, open, close: Integer;
begin
  Result := False;
  at := 1;
  while at <= Length(aText) do
  begin
    {The number form of `Pos` searches in the same text from a digit without the
      Rest to copy (finding PS-02 in findings qwen flash unsloth q6): pro
      Fund copied the old version of the rest of the file and searched it. See also:
      Reads about **all** session wears of the file. The finds now count
      throughout the file.}
    open := Pos('<ProjectSession', aText, at);
    if open = 0 then Exit;
    if open > aPos then Exit;          {The find is in front of every stretcher here}
    {Finding PS-04 in findings qwen flash unsloth q6: the mere subtext met
      also a name like <ProjectSessionExtra, and a ** itself
      `<ProjectSession Items="3" />` which the IDE writes,
      if a session has no shares) has no end - the old version
      This explained each later status in the file as a session share.
      Therefore: ask for the name of a border, and before the end search
      look at the head.}
    case TextCharAt(aText, open + Length('<ProjectSession')) of
      ' ', '/', '>': ;                 {The name ends here.}
    else
      at := open + Length('<ProjectSession');
      Continue;
    end;
    if SelfClosedElement(aText, open) then
    begin
      {an empty stretcher contains nothing—only the place within her
        Head (for example, an attribute value) lies in it}
      if (aPos >= open) and (aPos <= ElementHeadEnd(aText, open)) then
        Exit(True);
      at := ElementHeadEnd(aText, open) + 1;
      Continue;
    end;
    close := Pos('</ProjectSession>', aText, open);
    if close = 0 then
    begin
      Result := True;                  {open part: the rest counts as a session}
      Exit;
    end;
    if aPos <= close then
    begin
      Result := True;
      Exit;
    end;
    at := close + 1;
  end;
end;

{The first BuildModes wearer that calls an Active attribute. In the
  Session file it looks like this: `<BuildModes Active="Release"/>`. The
  Project file usually does NOT call the same attribute in its own
  Carry - on the measured stock do it but 4 of 865 real files,
  for example /usr/share/lazarus/4.8.0/tools/icons to html/IconTable.lpi with
  `BuildModes Count="2" Active="Release"", and none of the 865 wears
  a separate session (Log build/probe r217 store paths.log). The probe holds
  such a find for a read manner; aFromSessionElement says where it
  It really stood. At the project wear, the find is not a reading error: lazbuild
  chooses exactly this way first (fixture /tmp/r217 bm/act with Active="Beta")
  in the project wear and without any session --get-build-modes prints beta
  before Alpha and Gamma. What is another source but must be reported differently
  A meeting that is not there must not be the source.}
function ActiveModeOfSessionText(const aText: string; out aModeName: string;
  out aFromSessionElement: Boolean; out aOddAttr: Boolean): Boolean;
var at, stop, start: Integer; head: string; odd: Boolean;
begin
  Result := False;
  aModeName := '';
  aOddAttr := False;
  aFromSessionElement := False;
  start := 1;
  while start <= Length(aText) do
  begin
    {Again, the number form of `Pos`: no copied remainder, no copy per
      Round (finding PS-02). The findings count throughout the file.}
    at := Pos('<BuildModes', aText, start);
    if at = 0 then Exit;
    {stop is the location of the `>` in the whole file; the carrier is
      `stop - at + 1` characters long.}
    stop := Pos('>', aText, at);
    if stop = 0 then Exit;
    head := Copy(aText, at, stop - at + 1);
    aModeName := Trim(AttrOfTagHeadInfo(head, 'Active', odd));
    if odd then aOddAttr := True;   {Finding PS-05: part named, value unreadable}
    if aModeName <> '' then
    begin
      Result := True;
      aFromSessionElement := InsideSessionElement(aText, at);
      Exit;
    end;
    start := at + Length('<BuildModes');   {Further behind the name}
  end;
end;

{The folder in which the Lazarus-IDE holds its sessions; This is below the
  Subfolder 'project sessions'. Consciously WITHOUT LCL sought (GetAppConfigYou are
  the path of the IDE, but the terminal CLI does not include an LCL): measured default
  is ~/.lazarus - lazbuild without --pcp reads and writes right there (log)
  build/probe r211 naming.log. Empty if the environment gives nothing. In
  Lazarus itself takes this deposit from --pcp; an environment variable for
  does not notice lazbuild (i.e. measured), the IDE put them in all
  previous runs together with --pcp.
  WARNING when changing: Pascal compares names large/small-loss. A local
  'storeDir' in a calling routine silently conceals this function and
  tacitly - the call becomes self-assignment to an empty
  local value without the compiler showing even one message. Just like that
  was the first state of this round wrong; The opposite is called
  'cfgDir'.}
function SessionStoreDirFromEnv(const aExplicitDir, aConfigDir,
  aLocalAppData, aHome: string): string;
var d: string;
begin
  d := Trim(aExplicitDir);
  if d <> '' then Exit(d);
  d := Trim(aConfigDir);
  if d <> '' then Exit(d);
  {Finding PS-03 in findings qwen flash unsloth q6: `LOCALAPPDATA` was queried
    **without platform validation**. On Linux, this variable exists in real
    environments (Wine runs, mixed containers, CI templates) that launch
    Windows tools with the same environment. The function then searches in
    <LOCALAPPDATA>/lazarus, finds nothing there and reports
    'the environment preset is read' with a path that was never the preset:
    the search falls back to 'what all platforms call together'
    (src/core/lm.projectscan.pas), i.e. more shared folders than the IDE
    releases.}
  {$IFDEF WINDOWS}
  d := Trim(aLocalAppData);
  if d <> '' then Exit(IncludeTrailingPathDelimiter(d) + 'lazarus');
  {$ENDIF}
  d := Trim(aHome);
  if d <> '' then Exit(IncludeTrailingPathDelimiter(d) + '.lazarus');
  Result := '';
end;

{Same rule, only brought from the environment. The rule itself is in the
  pure function above: FPC 3.2.2 does not have a reliable environment setter in
  Process (round 211, Log build/probe r211 store.nolog.sh), therefore a
  Testing the four values can pass through instead of bending the environment.}
function StoreDir(const aExplicitDir: string): string;
begin
  Result := SessionStoreDirFromEnv(aExplicitDir,
    GetEnvironmentVariable('LAZARUS_CONFIG_DIR'),
    GetEnvironmentVariable('LOCALAPPDATA'),
    GetEnvironmentVariable('HOME'));
end;

{External environment specification: same rule that StoreDir uses internally
  used, only without express specification.}
{External environment specification: same rule that StoreDir uses internally
  used, only without express specification.}
function IDESessionStoreDir: string;
begin
  Result := StoreDir('');
end;

function SessionUnitNames(const aText: string; aNames: TStrings): Integer;
var i, p, base, gt, q, e: Integer;
  val, nm: string;
begin
  Result := 0;
  if (aNames = nil) or (aText = '') then Exit;
  i := 1;
  while i <= Length(aText) do
  begin
    {Finding PS-02 in findings_qwen_flash_unsloth_q6: for each hit two copies of
      the rest text were built here (:267 and :270 of the old version). In the
      measured corpus (header :86-89, 393 real session files), all file names
      are named; large projects have several hundred to a thousand. The
      function therefore scaled with hit count times file size, and
      `SessionStoreNamesForeignProject` calls it twice per check,
      `ProjectSessionBuildMode` runs this check for each IDE session file during
      the first project open. Now `Pos` searches with a number in the same text;
      count all digits throughout the file.}
    p := Pos('<Filename', aText, i);
    if p = 0 then Break;
    base := p + 1;                     {wie damals `Copy(rest, p + 1, …)`:
                                         behind the '<' of the part name}
    gt := Pos('>', aText, base);
    q := Pos('Value="', aText, base);
    if (q > 0) and ((gt = 0) or (q < gt)) then
    begin
      e := Pos('"', aText, q + 7);
      if e > 0 then val := Copy(aText, q + 7, e - (q + 7))
      else val := Copy(aText, q + 7, MaxInt);
      val := Trim(val);
      if val <> '' then
      begin
        {the naked file remains: call the real session files
  Windows paths (Log build/probe r213 abs.log), and FPCs ExtractFileName
  decomposed also on Linux on the back stroke - measured on the probe:
  ExtractFileName('src\EIGEN1.Pas') = 'EIGEN1.Pas' (Log
  build/probe r213 exfn.log. A conversion of their own backwardness would be
  dead weight.}
        nm := ExtractFileName(val);
        if nm <> '' then
        begin
          aNames.Add(LowerCase(nm));
          Inc(Result);
        end;
      end;
    end;
    i := p + Length('<Filename');     {Behind the name of the}
  end;
end;

function SessionStoreNamesForeignProject(const aProjectText, aSessionText: string;
  out aSig: string): Boolean;
var projV, sessV: TStringList;
  i, j, n, shared, sharedSource: Integer;
  ext: string;
  seen, projSorted: TStringList;
begin
  Result := False;
  aSig := '';
  projV := TStringList.Create;
  sessV := TStringList.Create;
  seen := TStringList.Create;
  projSorted := TStringList.Create;
  {Both lookup lists are sorted: `IndexOf` then searches binary instead
    line for line. Without that, the number of comparisons would be session names times
    Project names plus session names times session names — for a large
    Project (the IDE filing easily holds several thousand names) exactly the
    square shape, denouncing the finding PS-02 for the search.}
  seen.Sorted := True;
  projSorted.Sorted := True;
  try
    SessionUnitNames(aProjectText, projV);
    SessionUnitNames(aSessionText, sessV);
    projSorted.Assign(projV);
    if (projV.Count = 0) or (sessV.Count = 0) then Exit;
    {Finding PS-01 in findings qwen flash unsloth q6: the old answer
      'No stranger' already gave *** a coincident nude name. The filing
      but after the project name
      (`<ConfigDir>/projectsessions/<ProjectName>.lps`, below in
      `ProjectSessionBuildMode`), and have two projects of the same name
      Typically identical units — `project1.lpr`, `unit1.pas` and
      `main.pas` writes the IDE itself when creating. Exactly the case where the
      Comment given as an occasion (two projects, same name, different folders),
      So let the test pass: about `ReadProjectSearchPaths `
      (src/core/lm.projectscan.pas) were thus search paths of a foreign tree
      divided. The project path is not in the session file, is completely checked
      Impossible - but the answer 'foreign' must not already be given to a single
      random hits are taken back.}
    shared := 0;
    sharedSource := 0;
    for j := 0 to sessV.Count - 1 do
    begin
      if seen.IndexOf(sessV[j]) >= 0 then Continue;   {Each name only once}
      seen.Add(sessV[j]);
      i := projSorted.IndexOf(sessV[j]);
      if i >= 0 then
      begin
        Inc(shared);
        ext := LowerCase(ExtractFileExt(projSorted[i]));
        if (ext = '.lpr') or (ext = '.lpk') or (ext = '.lpi') then
          Inc(sharedSource);
      end;
    end;
    {Two characters name the same source: a common **project source**
      file (`.lpr`, `.lpk`, `.lpi`) — which names a session only if it had the
      same project open) or a significant share of common names (at least one
      quarter of the session names).}
    if sharedSource > 0 then Exit;
    if (shared > 0) and (shared * 4 >= sessV.Count) then Exit;
    Result := True;
    {The message gives the numbers: how many files the session calls, how
      Many of them know this project, and a few names as evidence.}
    aSig := IntToStr(sessV.Count) + ' named, ' + IntToStr(shared) +
      ' from this project: ';
    n := 0;
    for j := 0 to sessV.Count - 1 do
    begin
      if n > 0 then aSig := aSig + ', ';
      aSig := aSig + sessV[j];
      Inc(n);
      if n >= 3 then Break;
    end;
  finally
    projV.Free;
    sessV.Free;
    seen.Free;
    projSorted.Free;
  end;
end;

function ProjectSessionBuildMode(const aProjectFile, aProjectText: string;
  out aModeName, aWhere: string; aSessionText: TStrings;
  const aStoreDir: string): Boolean;
var
  storage, sessFile, val, cfgDir, storeSig: string;
  at, stop: Integer;
  sess: TStringList;
  fromStore, fromSession, storageOdd, modeOdd: Boolean;
begin
  Result := False;
  aModeName := '';
  aWhere := '';
  fromStore := False;
  storageOdd := False;
  modeOdd := False;
  storage := '';
  at := Pos('<SessionStorage', aProjectText);
  if at > 0 then
  begin
    stop := Pos('>', Copy(aProjectText, at, MaxInt));
    if stop > 0 then
      storage := Trim(AttrOfTagHeadInfo(Copy(aProjectText, at, stop), 'Value',
        storageOdd));
  end;
  if storage = '' then storage := 'InProjectInfo';
  if CompareText(storage, 'InProjectDir') = 0 then
    sessFile := ChangeFileExt(aProjectFile, '.lps')
  else if CompareText(storage, 'InProjectInfo') = 0 then
    sessFile := ''
  else if CompareText(storage, 'InIDEConfig') = 0 then
  begin
    cfgDir := StoreDir(aStoreDir);
    if cfgDir = '' then
    begin
      aWhere := 'the IDE store cannot be determined: neither '
        + 'LAZARUS_CONFIG_DIR nor HOME (or LOCALAPPDATA on Windows) is '
        + 'named, SessionStorage ' + storage;
      Exit;
    end;
    fromStore := True;
    sessFile := IncludeTrailingPathDelimiter(
      IncludeTrailingPathDelimiter(cfgDir) + 'projectsessions') +
      ChangeFileExt(ExtractFileName(aProjectFile), '.lps');
  end
  else if CompareText(storage, 'None') = 0 then
  begin
    aWhere := 'SessionStorage None: the project file stores no session at all; '
      + 'the configured build mode cannot be read anywhere';
    Exit;
  end
  else
  begin
    aWhere := 'SessionStorage ' + storage +
      ' does not store the session in the project directory';
    Exit;
  end;
  if sessFile = '' then
  begin
    if ActiveModeOfSessionText(aProjectText, aModeName, fromSession,
      modeOdd) then
    begin
      {Two basics, measured on 18 real files without SessionStorage-
        Note: 4 of these call Active in their OWN Build Wise Wear, one
        only session in the project file does not find the stock (log)
        build/probe_r217_store_paths.log).}
      if fromSession then
        aWhere := 'session in the project file itself'
      else
        aWhere := 'build-mode entry of the project file itself (no separate '
          + 'session in it)';
      Result := True;
    end
    else
    begin
      aWhere := 'the project file itself names no configured build mode' +
        ' (SessionStorage InProjectInfo)';
      if modeOdd then
        {Finding PS-05 in findings qwen flash unsloth q6: without this addition
          If the statement about the file is a statement about the reader.}
        aWhere := aWhere + ' - the build-mode entry named `Active`, but not'
          + ' in a spelling this reader understands';
      if storageOdd then
        aWhere := aWhere + '; the same applies to the value of the'
          + ' SessionStorage entry';
    end;
    Exit;
  end;
  if not FileExists(sessFile) then
  begin
    if fromStore then
    begin
      if Trim(aStoreDir) <> '' then
        aWhere := 'no IDE session file ' + sessFile
          + ' - the supplied store was searched'
      else
        aWhere := 'no IDE session file ' + sessFile + ' - the store follows '
          + 'the IDE --pcp; the environment default was read';
    end
    else
      aWhere := 'no session file ' + ExtractFileName(sessFile) +
        ' in the project directory';
    Exit;
  end;
  sess := TStringList.Create;
  try
    try
      sess.LoadFromFile(sessFile);
    except
      on E: Exception do
      begin
        aWhere := 'session file ' + ExtractFileName(sessFile) +
          ' not readable (' + E.Message + ')';
        Exit;
      end;
    end;
    if fromStore and SessionStoreNamesForeignProject(aProjectText, sess.Text,
      storeSig) then
    begin
      {The filing is only after the project name: two projects
        The same name shares a file. A meeting of his
        units hardly name any of this project and no common
        Project source file (.lpr, .lpk, .lpi), belongs to another - and
        their blocks would release folders that this project never seeks
        (Finding PS-01 in findings_qwen_flash_unsloth_q6).}
      aWhere := 'the IDE session file ' + sessFile + ' names too few '
        + 'unit files of this project (' + storeSig + ') and no '
        + 'shared project source file - it '
        + 'apparently comes from another project with the same name: the '
        + 'store keys only by the project name';
      Exit;
    end;
    if aSessionText <> nil then
    begin
      aSessionText.Clear;
      aSessionText.Text := sess.Text;
    end;
    if ActiveModeOfSessionText(sess.Text, aModeName, fromSession,
      modeOdd) then
    begin
      if fromStore then
        aWhere := 'IDE session file ' + sessFile
      else
        aWhere := 'session file ' + ExtractFileName(sessFile);
      Result := True;
    end
    else
    begin
      val := 'session file ' + ExtractFileName(sessFile) +
        ' names no configured build mode';
      if fromStore then
        val := 'IDE session file ' + sessFile +
          ' names no configured build mode';
      if modeOdd then
        {Finding PS-05 in findings qwen flash unsloth q6: the file named the
          Wise, only the reading did not understand its spelling—without this
          In addition, the message claims the wrong thing.}
        val := val + ' - it named `Active`, but not in a spelling that'
          + ' this reader understands';
      aWhere := val;
      aModeName := '';
    end;
  finally
    sess.Free;
  end;
end;

{Is one folder in another? Compared without separators, the
  '/project' is an inside of '/project2' - a falsely shared folder is
  This is exactly the case that root verification is supposed to prevent.}
end.
