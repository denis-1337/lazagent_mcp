{ SPDX-License-Identifier: Apache-2.0 }
{lazagent_mcp – lm.tools.fsread
  Reading date system tools: read file, list dir, search files. See also:
  Read, count and search, they change nothing. The release of folders
  is not sitting in this unit, but in the agent hang
  (src/core/lm.agentloop.pas:846); a tool that is called directly,
  It does not check itself. Cutting too much output MAX READ BYTES
  and MAX READ LINES, and what looks like Binary leaves out the search - otherwise it delivers lines full of control characters that the
  The model cannot read and can pay its context budget.
  The helpers of these three tools are here. Publicly it is only
  PathArg: the writing half in lm.tools.fs needs the same
  Path argument text and the same error text.
  Level 2 (without IDE), headless testable.}
unit lm.tools.fsread;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Math, strutils, masks, regexpr, fpjson, lazfileutils,
  baseunix, lm.tools, lm.jsonrpc, lm.procutil, lm.textcut;

const
  MAX_READ_BYTES = 200000;   {hard upper bound per read}
  MAX_READ_LINES = 2000;

{The path argument of a tool: from the set of arguments that
  Take off HOME shortening, and an empty path is not a path. The error text
  wears the tool name so that the model sees which tool meant
  is.}
function PathArg(aArgs: TJSONObject; const aTool: string;
  out aErr: string): string;

{True when aPath points to a more regular file type. FIFOs, Geraete and
  Sockets are rejected: Open or read can be there without any limit
  waiting that a tool still sees after returning.}
function DiskFileIsRegular(const aPath: string; out aErr: string): Boolean;

type
  TReadFileTool = class(TLMTool)
  public
    constructor Create;
    function Execute(aArgs: TJSONObject; out aErr: string): string; override;
  end;

  TListDirTool = class(TLMTool)
  public
    constructor Create;
    function Execute(aArgs: TJSONObject; out aErr: string): string; override;
  end;

  TSearchFilesTool = class(TLMTool)
  public
    constructor Create;
    function Execute(aArgs: TJSONObject; out aErr: string): string; override;
  end;

implementation

{The question about the IDE buffer is in lm.tools.fs (the same level, and
  write file/edit file already ask. This is not a circle: both
  Units bind each other only here, in the implementation part.}
uses
  lm.tools.fs;

const
  MAX_HITS_PER_FILE = 5;
  {The number of find lines that a search shows: a limit for the
    Result, no statement about the tree. Whatever happens under it, they report.
    Search since round 296 with SearchStopNote (probe build/probe r296 before.log)
    Section A: 30 files with 7 rows each, shown 100 from 20 files,
    10 files remained unopened, reported only "(stopped at 100 matches)".}
  MAX_SHOWN_HITS = 100;
  {Place the list of references for their own footers
    Recall: cancellation message, copy message, counted file line. The
    The list ends before the character limit, so that these lines are not
    do not land in the agent hang cut.}
  SEARCH_NOTES_RESERVE = 420;
  {The number of files a search opens and reads. Measured by the real
    Tree `/home/muckl/.hermes/hermes-agent/node modules` with 91 400 files and
    a reference nowhere: **25 074 ms and 20 300 kB more** largest memory,
    and the message was the same two-word information `no matches` as for a
    only file (build/probe r306 previously.log case D). A sample which:
    If it is found early, the search for 4775 opened files and
    costs 1299 ms (case E) - the limit of the shown finds caps the work
    So **only when finds come**.}
  MAX_SEARCH_OPENS_DEFAULT = 4000;
  MIN_SEARCH_OPENS = 1;
  MAX_SEARCH_OPENS_LIMIT = 20000;
  {The time that the tour may take overall. Measured on the whole
    House folder `/home/muckl` (1 655 798 files, 1 875 544 entries because the
    Reference folder can be used) **234 462 ms** for a search that does not
    finds - without opening a file (build/probe r306 walk previously.log case I);
    the folder `/home/muckl/.cache` with 170 687 entries already costs
    2465 ms (Case H).}
  SEARCH_TIME_MS_DEFAULT = 10000;
  MIN_SEARCH_TIME_MS = 200;
  MAX_SEARCH_TIME_MS = 60000;

function FileLooksBinary(const aPath: string): Boolean;
var
  probe: file;
  pb: array[0..511] of Byte;
  pn, k: Integer;
begin
  Result := False;
  AssignFile(probe, aPath);
  {$I-}
  Reset(probe, 1);
  if IOResult <> 0 then Exit;
  BlockRead(probe, pb, SizeOf(pb), pn);
  IOResult;
  {$I+}
  CloseFile(probe);
  for k := 0 to pn - 1 do
    if pb[k] = 0 then Exit(True);
end;

function EndsWithLC(const aText, aSuffix: string): Boolean;
begin
  Result := (Length(aText) >= Length(aSuffix)) and
    (CompareText(Copy(aText, Length(aText) - Length(aSuffix) + 1,
      Length(aSuffix)), aSuffix) = 0);
end;


function IsLazarusCopy(const aPath: string): Boolean;
var
  n: string;
begin
  n := LowerCase(aPath);
  Result := (Pos('/backup/', n) > 0) or EndsWithLC(n, '.bak') or
    EndsWithLC(n, '.lps');
end;

function SkippedNote(aCount: Integer): string;
begin
  if aCount = 1 then
    Result := '(1 file skipped: binary or unreadable)'
  else
    Result := '(' + IntToStr(aCount) + ' files skipped: binary or unreadable)';
end;

{Same number with the word for one or more files.}
function FilesNote(aCount: Integer): string;
begin
  if aCount = 1 then
    Result := '1 file'
  else
    Result := IntToStr(aCount) + ' files';
end;


function LimitNote(aBudget, aHits: Integer): string;
begin
  Result := '(stopped after ' + IntToStr(aHits) + ' matches: the result hit the '
    + 'character limit of ' + IntToStr(aBudget) + ' for one tool result; '
    + 'narrow the path or the fileGlob to see more)';
end;

{What a search that ends earlier owes the model: the number of
  Lines of discovery, the number of locations they find in the opened files
  and the number of files she no longer opened. Before
  This message was only "(stopped at 100 matches)" in a limited search:
  a number that the model could read as "the file has a hundred finds", although
  the search had seen 210 locations and ten files not opened at all
  had (build/probe r296 previously.log section A). A tool message shall contain:
  Name number that used the model after her.}
function SearchStopNote(aShown, aFound, aSearched, aNotSearched: Integer): string;
begin
  Result := '(stopped: ' + IntToStr(aShown) + ' match lines shown, '
    + IntToStr(aFound) + ' found in ' + FilesNote(aSearched) + ' searched';
  if aNotSearched > 0 then
    Result := Result + ', ' + FilesNote(aNotSearched) + ' not opened';
  Result := Result + ': narrow the path or the fileGlob)';
end;

{An entry that is a reference to another folder. The tour of
  FindFirst reports it as a folder (Attrib 48, like a real folder), first
  fpLstat shows the reference (probe build/probe r306 attr.pas). Without these
  It will be a folder that will point to itself until the longest.
  Entering path length of operation: the answer showed
  `/tmp/laz r306 ring/ring/ring/ring/.../under/file.txt` and paid 41 files in
  a tree with **two** files (build/probe r306 ring previously.log). The folder
  `.cache` was the difference in the number of entries 110,781 real
  files versus 170,687 entries in the earlier run (build/probe_r306_vorher.log,
  build/probe_r306_walk_vorher.log Case H).}
function IsSymlinkEntry(const aPath: string): Boolean;
var
  st: Stat;
begin
  Result := (fpLstat(aPath, st) = 0) and fpS_ISLNK(st.st_mode);
end;

function DiskFileIsRegular(const aPath: string; out aErr: string): Boolean;
var
  st: Stat;
begin
  Result := False;
  if fpStat(aPath, st) <> 0 then
  begin
    aErr := 'cannot stat file: ' + aPath;
    Exit;
  end;
  if not fpS_ISREG(st.st_mode) then
  begin
    aErr := 'not a regular file: ' + aPath + ' - special files (FIFOs, '
      + 'devices, sockets) are refused because reading or writing them can '
      + 'block forever';
    Exit;
  end;
  Result := True;
end;

{What a search that stands at its work owes the model: what limit
  First came what it cost and how many files it therefore did not
  touched. The limit of the displayed finds reports SearchStopNote; those:
  Message heard because she talks about the **work**, not about the
  result.}
function SearchWorkNote(aOpens, aNotOpened, aLinkDirs: Integer;
  aSpentMs: QWord; aOpensUp, aTimeUp: Boolean; aTimeBudget: Integer): string;
begin
  Result := '';
  if aTimeUp then
    Result := '(search cut: the time limit of ' + IntToStr(aTimeBudget) +
      ' ms came first after ' + IntToStr(Int64(aSpentMs)) + ' ms, ' +
      FilesNote(aOpens) + ' opened, ' + FilesNote(aNotOpened) +
      ' not opened and the rest of the tree was not walked at all: narrow the ' +
      'path or raise timeBudgetMs)';
  if aOpensUp then
  begin
    if Result <> '' then
      Result := Result + LineEnding;
    Result := Result + '(search cut: ' + FilesNote(aOpens) +
      ' opened is the limit, ' + FilesNote(aNotOpened) +
      ' were not opened in ' + IntToStr(Int64(aSpentMs)) +
      ' ms: narrow the path or raise maxOpens)';
  end;
  if aLinkDirs > 0 then
  begin
    if Result <> '' then
      Result := Result + LineEnding;
    Result := Result + '(symlinked folders not entered: ' +
      IntToStr(aLinkDirs) + ' - this search does not follow them)';
  end;
end;

function RegExprMatch(re: TRegExpr; const aText: string): Boolean;
begin
  try
    Result := re.Exec(aText);
  except
    on ERegExpr do Result := False;
  end;
end;

function PathArg(aArgs: TJSONObject; const aTool: string;
  out aErr: string): string;
begin
  Result := ExpandUserHome(aArgs.Get('path', ''));
  if Trim(Result) = '' then
  begin
    aErr := aTool + ': path missing (an empty path is not a path)';
    Result := '';
  end;
end;


{---- read_file ---------------------------------------------------------}

constructor TReadFileTool.Create;
begin
  inherited Create('read_file',
    'Read a text file. Returns content with LINE_NUM| prefix. ' +
    'Use offset/limit for large files; reading also stops at the character ' +
    'limit for one tool result and names the line to continue with. '
    + 'The answer names the file and its root folder.');
  Writing := False;  {reads only - with read only allowed in the settings}
  SetLength(Spec, 4);
  Spec[0].Name := 'path'; Spec[0].Typ := ptPath; Spec[0].Required := True;
  Spec[0].Description := 'file path';
  Spec[1].Name := 'offset'; Spec[1].Typ := ptInteger; Spec[1].Required := False;
  Spec[1].Description := 'first line (1-based, default 1)';
  Spec[2].Name := 'limit'; Spec[2].Typ := ptInteger; Spec[2].Required := False;
  Spec[2].Description := 'max lines (default 2000)';
  Spec[3].Name := 'view'; Spec[3].Typ := ptString; Spec[3].Required := False;
  Spec[3].Description := '''disk'' (default) or ''buffer'': ''buffer'' reads the text '
    + 'the IDE editor holds — required for a source with no file on disk (a '
    + 'never-saved project), and honest for a file whose editor has unsaved '
    + 'changes';
end;

{Lines of text that the caller already has — same line structure with
  'line|' as the plate reading, same character and line limit. For the
  IDE buffer of a source without disk file (there is no file to open) and
  for the editor, who holds own unstored changes.}
function ReadEditTextAsLines(const aText: string; aOffset, aLimit, aBudget: Integer;
  out aMore: Integer): string;
var
  lines: TStringList;
  i, lineNo: Integer;
  line: string;
begin
  Result := '';
  aMore := 0;
  lines := TStringList.Create;
  try
    lines.Text := aText;
    lineNo := 0;
    for i := 0 to lines.Count - 1 do
    begin
      lineNo := i + 1;
      if lineNo < aOffset then Continue;
      if lineNo >= aOffset + aLimit then begin Inc(aMore); Continue; end;
      line := lines[i];
      Result := Result + IntToStr(lineNo) + '|' + line + LineEnding;
      if (aBudget > 0) and (Length(Result) > aBudget) then
      begin
        Result := SafeCutText(Result, aBudget);
        aMore := -1;
        Break;
      end;
    end;
    if aMore > 0 then
      Result := Result + '... (' + IntToStr(aMore) + ' more lines, continue with offset='
        + IntToStr(aOffset + aLimit) + ')'
    else if aMore = -1 then
      Result := Result + '... (stopped early: the result hit the character limit, '
        + 'continue with offset=' + IntToStr(lineNo + 1) + ')';
    if Result = '' then
      if lines.Count = 0 then
        Result := '(the editor text is empty: it has no lines)'
      else if aOffset > lines.Count then
        Result := '(nothing to read: the editor text has ' + IntToStr(lines.Count) +
          ' lines and offset ' + IntToStr(aOffset) + ' is past the end)'
      else
        Result := '(no lines in this range: offset ' + IntToStr(aOffset) +
          ', limit ' + IntToStr(aLimit) + ')';
  finally
    lines.Free;
  end;
end;


function TReadFileTool.Execute(aArgs: TJSONObject; out aErr: string): string;
var
  path, why, btxt, view: string;
  offset, limit, lineNo: Integer;
  line: string;
  f: Text;
  more: Integer;
  budget: Integer;
  bonly, conflict: Boolean;
  q: TLMFSBufferConflict;
  bt: TLMFSBufferText;
  t2: string;
const
  MAX_LINE_CHARS = 4000;
  {Place that read file holds back for its own cancellation message:
    if the file ends at the character limit of a tool result, the
    Continuation line to stand instead of in a cut of the agent hang
    land.}
  READ_NOTE_RESERVE = 400;
begin
  aErr := '';
  budget := ResultCharBudget;
  path := PathArg(aArgs, 'read_file', aErr);
  if path = '' then Exit('');
  offset := aArgs.Get('offset', 1);
  limit := aArgs.Get('limit', MAX_READ_LINES);
  if offset < 1 then offset := 1;
  if (limit < 1) or (limit > MAX_READ_LINES) then limit := MAX_READ_LINES;
  {What the IDE wears for the file: a source without disk file has nothing
    Open on the record, your carrier is the editor. And an editor with
    own unstored changes shows something different than the plate - both
    says the tool instead of blurring two truths.}
  conflict := False;
  why := ''; btxt := ''; bonly := False;
  q := BufferConflictQuery;
  if q <> nil then conflict := q(path, why, btxt, bonly);
  view := LowerCase(aArgs.Get('view', ''));
  if (view = 'buffer') or bonly then
  begin
    if btxt = '' then
    begin
      {view="buffer" wants the editor text, even if it does not
        has ahead: the conflict issue is silent if editor and record agree
        are. So ask directly for the text.}
      bt := BufferTextQuery;
      if bt <> nil then bt(path, t2);
      if t2 <> '' then
      begin
        btxt := t2;
        if why = '' then
          why := 'the caller asked for the editor text, and the editor holds it';
      end;
    end;
    if btxt = '' then
    begin
      if bonly then
        aErr := 'no file on disk and no editor text in the IDE for ' + path
      else
        aErr := 'the IDE holds no editor text for ' + path;
      Exit('');
    end;
    Result := ReadEditTextAsLines(btxt, offset, limit, budget, more);
    if bonly then
      Result := Result + LineEnding
        + '(from the IDE, not from the disk: ' + why + ')'
    else
      Result := Result + LineEnding + '(from the IDE editor, not from the disk: '
        + why + ')';
    Result := Result + LineEnding + '(file: ' + path + '; root: ' +
      ExcludeTrailingPathDelimiter(ExtractFileDir(ExpandFileName(path))) + ')';
    Exit;
  end;
  if not FileExists(path) then
  begin
    aErr := 'file not found: ' + path;
    Exit('');
  end;
  if not DiskFileIsRegular(path, why) then
  begin
    aErr := why;
    Exit('');
  end;
  {Binary check: same rule as everywhere in this unit (NUL in the
    First 512 bytes. For a non-openable file says later the
    the usual open error is reported.}
  if FileLooksBinary(path) then
  begin
    aErr := 'file appears to be binary (NUL byte found): ' + path;
    Exit('');
  end;
  {Streaming: reads only the necessary area, counts the rest line by line}
  AssignFile(f, path);
  {$I-}
  Reset(f);
  if IOResult <> 0 then
  begin
    aErr := 'read failed: cannot open ' + path;
    Exit('');
  end;
  try
    Result := '';
    lineNo := 0;
    more := 0;
    while not Eof(f) do
    begin
      ReadLn(f, line);
      Inc(lineNo);
      if lineNo < offset then Continue;
      if lineNo < offset + limit then
      begin
        if Length(line) > MAX_LINE_CHARS then
          {same as for the find line below: the interface ends on
            the beginning of a UTF-8 sequence, not in the middle of it (probe)
            build/probe r295a.log Section 1, byte around the border
            `61 61 61 61 61 C3 2E 2E 2E`)}
          line := KeepHeadText(line, MAX_LINE_CHARS) + '... (line truncated)';
        {The limit for a single tool result (max tool result chars)
          is communicated before the execution: another line does not fit
          more into it, so the reading ends here instead of cutting the file
          in the middle.}
        if (budget > 0) and
           (Length(Result) + Length(line) + Length(IntToStr(lineNo)) + 3 +
            READ_NOTE_RESERVE > budget) then
        begin
          more := -2;
          Break;
        end;
        Result := Result + IntToStr(lineNo) + '|' + line + LineEnding;
        if Length(Result) > MAX_READ_BYTES then
        begin
          {Character limit: Rest of the file no longer read}
          more := -1;
          Break;
        end;
      end
      else
        Inc(more);
    end;
    {First cancel the content, then pick up the hint: otherwise disappears
      the continuation hint behind the cut and the model does not know,
      that it must continue reading with offset=.}
    if more > 0 then
      Result := SafeCutText(Result, MAX_READ_BYTES - 512) + '... (' + IntToStr(more) +
        ' more lines, continue with offset=' + IntToStr(offset + limit) + ')'
    else if more = -1 then
      Result := SafeCutText(Result, MAX_READ_BYTES - 512) +
        '... (output limit reached, continue with offset=' + IntToStr(lineNo + 1) + ')'
    else if more = -2 then
      {The file was longer than a tool can carry result. Not the
        Hang cuts, but the reading ends itself - and calls the line,
        with which the model continues to read.}
      if Result = '' then
        Result := '(this line does not fit the character limit of ' + IntToStr(budget) +
          ' for one tool result; read a smaller range with offset and limit)'
      else
        Result := Result + '... (stopped at line ' + IntToStr(lineNo - 1) + ': the result '
          + 'hit the character limit of ' + IntToStr(budget) + ' for one tool result, '
          + 'continue with offset=' + IntToStr(lineNo) + ')';
    {If the status is beyond the file end, there were previously zero characters and
      no reason (probe build/probe r295a.log section 5), and a model
      can then only guess if the file is empty, the area was wrong or
      The tool was silent.}
    if (Result = '') and (more = 0) then
    begin
      if lineNo = 0 then
        Result := '(the file is empty: it has no lines)'
      else if offset > lineNo then
        Result := '(nothing to read: the file has ' + IntToStr(lineNo) +
          ' lines and offset ' + IntToStr(offset) + ' is past the end; '
          + 'read with a smaller offset)'
      else
        Result := '(no lines in this range: offset ' + IntToStr(offset) +
          ', limit ' + IntToStr(limit) + ')';
    end;
    {The plate is read, but the IDE holds other text: this must be here
      otherwise an agent will read a version that is no longer in the IDE
      gilt.}
    if conflict then
      Result := Result + LineEnding + '(note: the IDE editor for this file holds '
        + 'different, unsaved text (' + why + ') — read it with view="buffer")';
    Result := Result + LineEnding + '(file: ' + path + '; root: ' +
      ExcludeTrailingPathDelimiter(ExtractFileDir(ExpandFileName(path))) + ')';
  finally
    CloseFile(f);
  end;
end;


{---- list_dir ----------------------------------------------------------}

constructor TListDirTool.Create;
begin
  inherited Create('list_dir',
    'List a directory: one entry per line, dirs end with "/". '
    + 'The answer names the root folder.');
  Writing := False;  {reads only - with read only allowed in the settings}
  SetLength(Spec, 1);
  Spec[0].Name := 'path'; Spec[0].Typ := ptPath; Spec[0].Required := True;
  Spec[0].Description := 'directory to list';
end;

const
  LIST_NOTE_RESERVE = 400;  {Place for slicing and rooting}

function TListDirTool.Execute(aArgs: TJSONObject; out aErr: string): string;
var
  path: string;
  sr: TSearchRec;
  sl: TStringList;
  cap, used, shown, total, i: Integer;
begin
  aErr := '';
  path := PathArg(aArgs, 'list_dir', aErr);
  if path = '' then Exit('');
  if not DirectoryExists(path) then
  begin
    aErr := 'directory not found: ' + path;
    Exit('');
  end;
  sl := TStringList.Create;
  try
    if FindFirst(IncludeTrailingPathDelimiter(path) + '*', faAnyFile, sr) = 0 then
    repeat
      if (sr.Name = '.') or (sr.Name = '..') then Continue;
      if (sr.Attr and faDirectory) <> 0 then
        sl.Add(sr.Name + '/')
      else
        sl.Add(sr.Name);
    until FindNext(sr) <> 0;
    FindClose(sr);
    sl.Sort;
    {A folder with a thousand entries was as long as it was:
      the limit communicated to the tool (max tool result chars) knew this
      Unity not, and the Haeng silently cut off in the middle of the list (probe)
      build/probe r295a.log Section 3: 3000 inputs = 42000 bytes at
      reported 600, without notification; after 416 bytes with message
      build/probe_r295a_nachher_final.log).}
    cap := MAX_READ_BYTES;
    if (ResultCharBudget > 0) and (ResultCharBudget < cap) then cap := ResultCharBudget;
    total := sl.Count;
    used := 0;
    shown := 0;
    while (shown < total) and
          (used + Length(sl[shown]) + 1 + LIST_NOTE_RESERVE <= cap) do
    begin
      Inc(used, Length(sl[shown]) + 1);
      Inc(shown);
    end;
    if shown < total then
    begin
      {From the end to the end: what should remain, do not jerk}
      for i := total - 1 downto shown do
        sl.Delete(i);
      Result := sl.Text + '(showed ' + IntToStr(shown) + ' of ' + IntToStr(total) +
        ' entries: the result hit the character limit of ' + IntToStr(cap) +
        ' for one tool result, ' + IntToStr(total - shown) +
        ' entries are not listed; narrow the path)';
    end
    else
      Result := sl.Text;
    Result := Result + LineEnding + '(root: ' +
      ExcludeTrailingPathDelimiter(ExpandFileName(path)) + ')';
  finally
    sl.Free;
  end;
end;


{---- search_files ------------------------------------------------------}

constructor TSearchFilesTool.Create;
begin
  inherited Create('search_files',
    'Search a regex in files under a directory (recursive). ' +
    'Returns file:line:match, max 100 shown hits and max 5 per file; ' +
    'binary files are skipped; Lazarus backup copies (backup folders, .bak, ' +
    '.lps) are searched last; a search that stops early (100 shown hits or the ' +
    'character limit for one tool result) reports the places it found and the ' +
    'files it did not open; it opens at most maxOpens files (default 4000) and ' +
    'walks at most timeBudgetMs milliseconds (default 10000), reports which of ' +
    'those limits cut it, and does not follow symlinked folders. '
    + 'The answer names the searched root folder.');
  Writing := False;  {reads only - with read only allowed in the settings}
  SetLength(Spec, 5);
  Spec[0].Name := 'path'; Spec[0].Typ := ptPath; Spec[0].Required := True;
  Spec[0].Description := 'directory to search';
  Spec[1].Name := 'pattern'; Spec[1].Typ := ptString; Spec[1].Required := True;
  Spec[1].Description := 'regex (case-insensitive)';
  Spec[2].Name := 'fileGlob'; Spec[2].Typ := ptString; Spec[2].Required := False;
  Spec[2].Description := 'file name filter, e.g. *.pas';
  Spec[3].Name := 'maxOpens'; Spec[3].Typ := ptInteger; Spec[3].Required := False;
  Spec[3].Description := 'how many files to open and read at most (1..20000, ' +
    'default 4000); the rest is counted and reported';
  Spec[4].Name := 'timeBudgetMs'; Spec[4].Typ := ptInteger;
  Spec[4].Required := False;
  Spec[4].Description := 'how long the walk may take in milliseconds ' +
    '(200..60000, default 10000); when it cuts, the answer says so';
end;


function TSearchFilesTool.Execute(aArgs: TJSONObject; out aErr: string): string;
var
  dir, pattern, glob: string;
  sl: TStringList;
  hits, skipped, searched, missed: Integer;
  found, notSearched, filesBeforeCopies: Integer;
  maxOpens, timeBudget: Integer;
  startedAt: QWord;
  opensUp, timeUp: Boolean;
  linkDirs: Integer;
  budget, used: Integer;
  OverLimit, CopiesSearched: Boolean;
  SawCopies: Boolean;
  re: TRegExpr;

  {The search stands still if the number of finds shown or the
    drawing budget is reached. The tour continues afterwards so that the
    At the end of the message can count the files that were not opened.}
  function StoppedNow: Boolean;
  begin
    Result := (hits >= MAX_SHOWN_HITS) or OverLimit;
  end;

  {A line may only enter the result, if it together with its own footers
    It fits into the drawing budget. Without border (0) everything fits as before.}
  function Take(const aLine: string): Boolean;
  begin
    if (budget > 0) and
       (used + Length(aLine) + 1 + SEARCH_NOTES_RESERVE > budget) then
      Exit(False);
    Inc(used, Length(aLine) + 1);
    sl.Add(aLine);
    Result := True;
  end;

  {First round: everything except the Lazarus copies. Second round: only the
    Copies, and only as long as places are still free.}
  procedure Walk(const aDir: string; aCopiesNow: Boolean);
  var
    sr: TSearchRec;
    f, line: string;
    ls: TStringList;
    i, inFile, shown: Integer;
  begin
    {An expired time limit ends the tour immediately: it is the
      only limit that also covers the passage over the folders alone (measured)
      234 462 ms on the house folder without a single opening.}
    if timeUp then Exit;
    {No early exit: the tour counts the files that are after the
      The cut is no longer open. It is read only up to the cut.}
    if FindFirst(IncludeTrailingPathDelimiter(aDir) + '*', faAnyFile, sr) <> 0 then Exit;
    try
      repeat
        if (sr.Name = '.') or (sr.Name = '..') then Continue;
        if QWord(GetTickCount64 - startedAt) > QWord(timeBudget) then
        begin
          timeUp := True;
          Break;
        end;
        f := IncludeTrailingPathDelimiter(aDir) + sr.Name;
        if (sr.Attr and faDirectory) <> 0 then
        begin
          {A reference folder is not entered: FindFirst reports it as
            folder, and a circle runs to the operating limit of the path.
            He is counted only in the first round, the second round sees
            the same entry again.}
          if IsSymlinkEntry(f) then
          begin
            if not aCopiesNow then Inc(linkDirs);
            Continue;
          end;
          if aCopiesNow then
            Walk(f, True)
          else if CompareText(sr.Name, 'backup') = 0 then
            SawCopies := True
          else
            Walk(f, False);
        end
        else if (glob <> '') and not MatchesMask(sr.Name, glob) then
        begin
          {The file never takes the pattern. It is only counted in the
            first round: the second round sees the same file a second time.}
          if not aCopiesNow then Inc(missed);
        end
        else if (glob = '') or MatchesMask(sr.Name, glob) then
        begin
          {Copy in the first round, real file in the second: nothing here
            The other round gets them.}
          if aCopiesNow <> IsLazarusCopy(f) then
          begin
            if not aCopiesNow then SawCopies := True;
            Continue;
          end;
          {A binary file might hit, but its line is
            Control sign muell: jump over and as a number memorandum
            The same rule as read file and edit file.}
          if StoppedNow then
          begin
            {The file may still be in question, but the search has
              And then they have their cut behind them: counted, not opened. Before
              Then, the test is done, so that it does not follow.
              File opennet: measured on the large tree 15 ms before and 141 ms
              when opening each file (build/probe r296 previously timing.log), and
              build/probe_r296_nachher.log Section E, 9416 files in
              /usr/share/lazarus/4.8.0/components).}
            Inc(notSearched);
            Continue;
          end;
          {The number of openings: a limit of **work**, not of
            Result. The tour continues to count so that the message will say
            It is possible how many files have not been opened.}
          if searched + skipped >= maxOpens then
          begin
            opensUp := True;
            Inc(notSearched);
            Continue;
          end;
          if not DiskFileIsRegular(f, line) then
          begin
            Inc(skipped);
            Continue;
          end;
          if FileLooksBinary(f) then
          begin
            Inc(skipped);
            Continue;
          end;
          ls := TStringList.Create;
          try
            try
              ls.LoadFromFile(f);
            except
              Inc(skipped); {unreadable: also jumping and counting}
              Continue;
            end;
            Inc(searched);
            inFile := 0;
            shown := 0;
            for i := 0 to ls.Count - 1 do
            begin
              line := ls[i];
              if RegExprMatch(re, line) then
              begin
                Inc(inFile);
                Inc(found);
                if (shown < MAX_HITS_PER_FILE) and (hits < MAX_SHOWN_HITS) then
                begin
                  if Take(f + ':' + IntToStr(i + 1) + ':' +
                       Trim(KeepHeadText(line, 200))) then
                  begin
                    Inc(shown);
                    Inc(hits);
                  end
                  else
                  begin
                    {The limit is reached: another site does not fit
                      more, so both rounds stop completely.}
                    OverLimit := True;
                    Break;
                  end;
                end;
              end;
            end;
            {What is not shown remains memorandum visible: the
              The model knows that it should search more closely or read the file.}
            if (inFile > shown) and not OverLimit then
              if not Take(f + ': ' + IntToStr(inFile) + ' matches in this file, ' +
                  IntToStr(shown) + ' shown') then
                OverLimit := True;
          finally
            ls.Free;
          end;
        end;
      until (FindNext(sr) <> 0);
    finally
      FindClose(sr);
    end;
  end;

begin
  aErr := '';
  dir := PathArg(aArgs, 'search_files', aErr);
  if dir = '' then Exit('');
  pattern := aArgs.Get('pattern', '');
  glob := aArgs.Get('fileGlob', '');
  {The two limits of work: built-in as specifications, clampable to the outside.
    Without it, a search of the whole tree could take 25 seconds and 20 MB and
    on the house folder 234 seconds (build/probe r306 previously.log Case D),
    build/probe_r306_walk_vorher.log Case I).}
  maxOpens := aArgs.Get('maxOpens', MAX_SEARCH_OPENS_DEFAULT);
  if maxOpens < MIN_SEARCH_OPENS then maxOpens := MIN_SEARCH_OPENS;
  if maxOpens > MAX_SEARCH_OPENS_LIMIT then maxOpens := MAX_SEARCH_OPENS_LIMIT;
  timeBudget := aArgs.Get('timeBudgetMs', SEARCH_TIME_MS_DEFAULT);
  if timeBudget < MIN_SEARCH_TIME_MS then timeBudget := MIN_SEARCH_TIME_MS;
  if timeBudget > MAX_SEARCH_TIME_MS then timeBudget := MAX_SEARCH_TIME_MS;
  if Trim(pattern) = '' then
  begin
    aErr := 'search_files: pattern missing';
    Exit('');
  end;
  if not DirectoryExists(dir) then
  begin
    aErr := 'directory not found: ' + dir;
    Exit('');
  end;
  {Compile the regex once: report invalid patterns as an error instead of
    letting them escape the tool as ERegExpr.}
  re := TRegExpr.Create(pattern);
  try
    re.ModifierI := True;
    try
      re.Compile;
    except
      on E: ERegExpr do
      begin
        aErr := 'invalid regex: ' + E.Message;
        Exit('');
      end;
    end;
    sl := TStringList.Create;
    hits := 0;
    skipped := 0;
    searched := 0;
    missed := 0;
    found := 0;
    notSearched := 0;
      linkDirs := 0;
      opensUp := False;
      timeUp := False;
      startedAt := GetTickCount64;
      used := 0;
    budget := ResultCharBudget;
    try
      SawCopies := False;
      OverLimit := False;
      CopiesSearched := False;
      Walk(dir, False);
      {The second round gets the copies only if for the first place
        were free. Was the drawing budget or the number of finds shown
        before it ended, the copies have never been opened - reported that
        by the number of opened files, not by the guess.}
      filesBeforeCopies := searched;
      if not timeUp then Walk(dir, True);
      CopiesSearched := searched > filesBeforeCopies;
      if (hits = 0) and not OverLimit then
      begin
        {"no matches" alone is too little: measured on the big real tree
          (19 693 files, 22 seconds for a search without reference, 0.2
          seconds with a file pattern) is the same two-word message
          Just like searching in a single file. The number of searched files and not because of the fileGlob
          searched tells the model whether to search further or search more closely.}
        Result := 'no matches';
        if searched > 0 then
          Result := Result + ': ' + FilesNote(searched) + ' searched';
        if (glob <> '') and (missed > 0) then
        begin
          if searched > 0 then
            Result := Result + ', '
          else
            Result := Result + ': ';
          Result := Result + FilesNote(missed) + ' did not match the fileGlob';
        end;
        if skipped > 0 then
          Result := Result + ' ' + SkippedNote(skipped);
      end
      else
      begin
        Result := sl.Text;
        if OverLimit then
        begin
          Result := Result + LineEnding + LimitNote(budget, hits);
          Result := Result + LineEnding +
            SearchStopNote(hits, found, searched, notSearched);
          {The copy message tells you what happened to the copies: the
            The second round was already running, or the drawing budget came before her.}
          if CopiesSearched then
            Result := Result + LineEnding +
              '(copies in backup folders and .bak/.lps files searched last)'
          else if SawCopies then
            Result := Result + LineEnding +
              '(backup folders, .bak and .lps files were not searched: the '
              + 'character limit came first)';
        end
        else
        begin
          if hits >= MAX_SHOWN_HITS then
          begin
            Result := Result + LineEnding +
              SearchStopNote(hits, found, searched, notSearched);
            {The message about the copies must fit the status: has the limit
              of the finds shown stopped the second round, the copies were
              It was never your turn, and "searched last" could not stand.}
            if CopiesSearched then
              Result := Result + LineEnding +
                '(copies in backup folders and .bak/.lps files searched last)'
            else if SawCopies then
              Result := Result + LineEnding +
                '(backup folders, .bak and .lps files were not searched: the '
                + 'limit of 100 shown hits came first)';
          end;
        end;
        if skipped > 0 then
          Result := Result + LineEnding + SkippedNote(skipped);
      end;
      {What has gnawed at work is at the end: which border came first,
        What it cost, and what the tour therefore did not touch.}
      if opensUp or timeUp or (linkDirs > 0) then
        Result := Result + LineEnding +
          SearchWorkNote(searched, notSearched, linkDirs,
            GetTickCount64 - startedAt, opensUp, timeUp, timeBudget);
      {The search root is in every success answer: an agent must know
        which folder the numbers and hits concern.}
      Result := Result + LineEnding + '(searched root: ' +
        ExcludeTrailingPathDelimiter(ExpandFileName(dir)) + ')';
    finally
      sl.Free;
    end;
  finally
    re.Free;
  end;
end;

end.
