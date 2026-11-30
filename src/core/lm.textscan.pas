{ SPDX-License-Identifier: Apache-2.0 }
{lazagent_mcp – lm.textscan (Level 1, pure RTL)
  A small word scan about source files: locations of an identifier and
  Declarative lines, without CodeTools.

  Why this unit exists (finding in the ongoing IDE, 2026-11-14):
  CodeTools cannot resolve units of the RTL in this environment. The
  installed fpc-src 3.2.2 brings `/usr/share/fpcsrc/3.2.2/rtl/objpas` as
  folders, but not `objpas.pas`; The IDE reports on the
  units across `unit not found: ObjPas` (reported in
  components/codetools/finddeclarationtool.pas:8434 about
  codetoolsstrconsts.pas:125 `ctsUnitNotFound = 'unit not found: %s'`;
  German message in the edition was `Unit not found: ObjPas`.
  `FindReferencesInFiles` finds positions only within ONE file,
  `FindSmartHint` fails in a reference from another file.
  A tool that simply fails leaves the agent blind. These
  Unit provides the pattern we are looking for ourselves and the answer of the
  Tools distinguishes neatly between "checked by CodeTools" and "only as"
  pattern found".}
unit lm.textscan;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils;

{The columns where a word begins in a row. A Dynamic List
  instead of TList: no pointer conversions, no warnings, and the number is
  Just what the caller needs.}
type
  TWordCols = array of Integer;

{true if the letter may belong to a Pascal identifier}
function IsIdentChar(const c: Char): Boolean;

{Counts entire occurrences of aWord in aText and writes each initial column
  (1-based) in aCols; aCols is reset. Large/small is
  indifferent. A word is considered "whole" if left and right no
  Identifier character is — Points are not identifier signs, therefore hits
  'Add' also in 'TCalc.Add'.}
function WordColsInLine(const aText, aWord: string; out aCols: TWordCols): Integer;

{Read aFile line by line in aLines. False and cause in aErr, if the
  file cannot be read (does not exist, no reading permission).}
function ReadTextLines(const aFile: string; aLines: TStringList;
  out aErr: string): Boolean;

{The identifier in one place: aWord = the whole word that aLine/aCol
  (1-based; the column may be in the middle of the word). False if the
  Location outside the file or sitting on no identifier.}
function WordAtPosition(const aFile: string; aLine, aCol: Integer;
  out aWord: string): Boolean;

{Like WordAtPosition, but over a text that the caller already has — the
  buffer of an editor with unstored changes or a source without
  Disk file (a never saved project). aFile only gives the reason
  For the caller, nothing is read.}
function WordAtTextPosition(const aText: string; aLine, aCol: Integer;
  out aWord: string): Boolean;

{Appends each line of aFile containing aWord as a whole word to aHits —
  in the format 'path:line:column: text' (text to the right without spaces).
  aSkip (may be nile) contains digits to be omitted as 'path:line:column'.
  Count the new lines.}
function ScanFileForWord(const aFile, aWord: string; aSkip, aHits: TStringList): Integer;

{Like ScanFileForWord, but about a text that the caller already has: the
  Editor buffer of an unchanged but unstored file is on the
  plate not to be found (ReadTextLines still gives 0), and what the user in the
  Editor sees is not what is on the record. This is why the
  browsing text bearing the IDE; aFile is only the label of the references.}
function ScanTextForWord(const aFile, aText, aWord: string;
  aSkip, aHits: TStringList): Integer;

{The actual searcher: aLines is already there (from a file)
  Or from an editor buffer. Count the newly added references.}
function ScanLinesForWord(const aFile: string; aLines: TStringList;
  const aWord: string; aSkip, aHits: TStringList): Integer;

{true, if aline looks like a declaration of aIdent: the name is on
  start of the line and follows it ':' or '=' (variable, parameter, type), or
  Function, procedure, constructor, destructor,
  property, operator, class is before the name. A line like 'Twice(1); '
  It is not a declaration. Samples only, no meaning check.}
function DeclLineMatches(const aLine, aIdent: string): Boolean;

{True if a CodeTools message says that a unit could not be resolved.}
function UnitResolutionErrorMsg(const aMsg: string): Boolean;

{True for every declaration-search answer where searching the project files
  makes sense: unit error, 'not found', file not in the CodeTools buffer.}
function DeclarationSearchFailed(const aMsg: string): Boolean;

{A rough overview of a source text (pattern text, not the parser of the
  IDE): kind|name|line|range[|detail] per match in aItems.}
procedure PascalOutline(const aText: string; aMaxItems: Integer;
  aItems: TStrings; out aTruncated: Boolean);

{Warns if a stop line does not carry a code: empty, comment only
  Or just a declaration. The review reads the text that the IDE for the
  See source; '' means "the line can carry code".}
function BreakpointLineWarning(const aText: string; aLine: Integer): string;

implementation


const
  DECL_KEYWORDS: array[0..6] of string =
    ('function', 'procedure', 'constructor', 'destructor', 'property',
     'operator', 'class');

function IsIdentChar(const c: Char): Boolean;
begin
  Result := (c in ['a'..'z', 'A'..'Z', '0'..'9', '_']);
end;

function WordColsInLine(const aText, aWord: string; out aCols: TWordCols): Integer;
var
  n, wl, i, j: Integer;
  same: Boolean;
begin
  Result := 0;
  aCols := nil;
  n := Length(aText);
  wl := Length(aWord);
  if (n = 0) or (wl = 0) then Exit;
  i := 1;
  while i <= n - wl + 1 do
  begin
    if (aText[i] = aWord[1]) or (UpCase(aText[i]) = UpCase(aWord[1])) then
    begin
      same := True;
      for j := 2 to wl do
        if not ((aText[i + j - 1] = aWord[j]) or
                (UpCase(aText[i + j - 1]) = UpCase(aWord[j]))) then
        begin
          same := False;
          Break;
        end;
      if same then
      begin
        {Word boundaries: left and right must not be an identifier character.}
        if ((i = 1) or not IsIdentChar(aText[i - 1])) and
           ((i + wl > n) or not IsIdentChar(aText[i + wl])) then
        begin
          Inc(Result);
          SetLength(aCols, Result);
          aCols[Result - 1] := i;
        end;
      end;
    end;
    Inc(i);
  end;
end;

function ReadTextLines(const aFile: string; aLines: TStringList;
  out aErr: string): Boolean;
var
  f: TextFile;
  line: string;
  code: Integer;
begin
  Result := False;
  aErr := '';
  aLines.Clear;
  if not FileExists(aFile) then
  begin
    aErr := 'file not found: ' + aFile;
    Exit;
  end;
  {$I-}
  AssignFile(f, aFile);
  Reset(f);
  code := IOResult;
  if code = 0 then
  begin
    while not Eof(f) do
    begin
      ReadLn(f, line);
      aLines.Add(line);   {One line per entry, no line jumps}
    end;
    CloseFile(f);
    code := IOResult;
  end;
  {$I+}
  if code <> 0 then
  begin
    aErr := 'cannot read ' + aFile + ' (io result ' + IntToStr(code) + ')';
    aLines.Clear;
    Exit;
  end;
  Result := True;
end;

function WordAtPosition(const aFile: string; aLine, aCol: Integer;
  out aWord: string): Boolean;
var
  lines: TStringList;
  err: string;
begin
  aWord := '';
  lines := TStringList.Create;
  try
    if not ReadTextLines(aFile, lines, err) then Exit;
    Result := WordAtTextPosition(lines.Text, aLine, aCol, aWord);
  finally
    lines.Free;
  end;
end;

function WordAtTextPosition(const aText: string; aLine, aCol: Integer;
  out aWord: string): Boolean;
var
  lines: TStringList;
  s: string;
  i, e: Integer;
begin
  Result := False;
  aWord := '';
  if (aLine < 1) or (aCol < 1) then Exit;
  lines := TStringList.Create;
  try
    lines.Text := aText;
    if aLine > lines.Count then Exit;
    s := lines[aLine - 1];
    if (aCol > Length(s)) or (not IsIdentChar(s[aCol])) then Exit;
    i := aCol;
    while (i > 1) and IsIdentChar(s[i - 1]) do Dec(i);
    e := aCol;
    while (e < Length(s)) and IsIdentChar(s[e + 1]) do Inc(e);
    aWord := Copy(s, i, e - i + 1);
    Result := aWord <> '';
  finally
    lines.Free;
  end;
end;

function ScanFileForWord(const aFile, aWord: string; aSkip, aHits: TStringList): Integer;
var
  lines: TStringList;
  err: string;
begin
  Result := 0;
  if (aWord = '') or (aHits = nil) then Exit;
  lines := TStringList.Create;
  try
    if not ReadTextLines(aFile, lines, err) then Exit;
    Result := ScanLinesForWord(aFile, lines, aWord, aSkip, aHits);
  finally
    lines.Free;
  end;
end;

function ScanTextForWord(const aFile, aText, aWord: string;
  aSkip, aHits: TStringList): Integer;
var
  lines: TStringList;
begin
  Result := 0;
  if (aWord = '') or (aHits = nil) then Exit;
  lines := TStringList.Create;
  try
    lines.Text := aText;
    Result := ScanLinesForWord(aFile, lines, aWord, aSkip, aHits);
  finally
    lines.Free;
  end;
end;

function ScanLinesForWord(const aFile: string; aLines: TStringList;
  const aWord: string; aSkip, aHits: TStringList): Integer;
var
  cols: TWordCols;
  i, j: Integer;
  key: string;
begin
  Result := 0;
  if (aWord = '') or (aHits = nil) then Exit;
  for i := 0 to aLines.Count - 1 do
  begin
    if WordColsInLine(aLines[i], aWord, cols) = 0 then Continue;
    for j := 0 to High(cols) do
    begin
      key := aFile + ':' + IntToStr(i + 1) + ':' + IntToStr(cols[j]);
      if (aSkip <> nil) and (aSkip.IndexOf(key) >= 0) then Continue;
      aHits.Add(key + ': ' + TrimRight(aLines[i]));
      Inc(Result);
    end;
  end;
end;

function DeclLineMatches(const aLine, aIdent: string): Boolean;
var
  s: string;
  tok: string;
  i, k, start, after: Integer;
  cols: TWordCols;
  nextc: Char;
begin
  Result := False;
  if aIdent = '' then Exit;
  s := aLine;
  if Trim(s) = '' then Exit;
  {First form: the name is at the beginning of the line (after space) and follows it
    ':' or '=' — a variable, a parameter, a type. A line like
    'Twice(1);' is thus not a declaration, even if it is named
    beginnt.}
  start := 1;
  while (start <= Length(s)) and (s[start] = ' ') do Inc(start);
  if (start <= Length(s)) and (s[start] = aIdent[1]) then
  begin
    if (WordColsInLine(Copy(s, start, MaxInt), aIdent, cols) = 1) and (cols[0] = 1) then
    begin
      after := start + Length(aIdent);
      while (after <= Length(s)) and (s[after] = ' ') do Inc(after);
      nextc := #0;
      if after <= Length(s) then nextc := s[after];
      if (nextc = ':') or (nextc = '=') then Exit(True);
    end;
  end;
  {Second form: a key word precedes the name — 'function Twice(...)',
    'class function ...', 'property Foo ...'.}
  for k := 0 to High(DECL_KEYWORDS) do
  begin
    tok := DECL_KEYWORDS[k];
    i := 1;
    while i + Length(tok) - 1 <= Length(s) do
    begin
      if CompareText(Copy(s, i, Length(tok)), tok) = 0 then
      begin
        if WordColsInLine(Copy(s, i + Length(tok), MaxInt), aIdent, cols) > 0 then
          Exit(True);
      end;
      Inc(i);
    end;
  end;
end;

function DeclarationSearchFailed(const aMsg: string): Boolean;
var
  m: string;
  i: Integer;
const
  PATS: array[0..4] of string =
    ('no declaration found', 'not in codetools cache',
     'file not in codetools cache', 'unable to load', 'unit not found');
begin
  Result := False;
  if aMsg = '' then Exit;
  m := LowerCase(aMsg);
  for i := 0 to High(PATS) do
    if Pos(PATS[i], m) > 0 then Exit(True);
end;

function UnitResolutionErrorMsg(const aMsg: string): Boolean;
var
  m: string;
  i: Integer;
  pats: array[0..1] of string;
begin
  Result := False;
  if aMsg = '' then Exit;
  m := LowerCase(aMsg);
  pats[0] := 'unit not found';
  pats[1] := 'unable to load';
  for i := 0 to High(pats) do
    if Pos(pats[i], m) > 0 then Exit(True);
end;

{Remove comments and strings of a line; aBlock carries the
  state across lines (0 = outside, 1 = curly-brace comment, 2 = parenthesis comment). }
function StripPascalLine(const aLine: string; var aBlock: Integer): string;
var
  p: Integer;
  c: Char;
  inStr: Boolean;
begin
  Result := '';
  p := 1;
  inStr := False;
  while p <= Length(aLine) do
  begin
    c := aLine[p];
    if aBlock = 1 then
    begin
      if c = '}' then aBlock := 0;
      Inc(p);
      Continue;
    end;
    if aBlock = 2 then
    begin
      if (c = '*') and (p < Length(aLine)) and (aLine[p + 1] = ')') then
      begin
        aBlock := 0;
        Inc(p, 2);
      end
      else
        Inc(p);
      Continue;
    end;
    if inStr then
    begin
      if c = '''' then
      begin
        inStr := False;
        Result := Result + ' ';
      end;
      Inc(p);
      Continue;
    end;
    if c = '''' then
    begin
      inStr := True;
      Result := Result + ' ';
      Inc(p);
      Continue;
    end;
    if (c = '/') and (p < Length(aLine)) and (aLine[p + 1] = '/') then Break;
    if c = '{' then
    begin
      aBlock := 1;
      Inc(p);
      Continue;
    end;
    if (c = '(') and (p < Length(aLine)) and (aLine[p + 1] = '*') then
    begin
      aBlock := 2;
      Inc(p, 2);
      Continue;
    end;
    Result := Result + c;
    Inc(p);
  end;
end;

function BreakpointLineWarning(const aText: string; aLine: Integer): string;
const
  DECL_WORDS: array[0..15] of string =
    ('unit', 'interface', 'implementation', 'uses', 'type', 'var', 'const',
     'label', 'private', 'protected', 'public', 'published', 'strict',
     'property', 'class', 'record');
  DECL_ROUTINE: array[0..5] of string =
    ('procedure', 'function', 'constructor', 'destructor', 'operator',
     'generic');
var
  lines: TStringList;
  i, block, p: Integer;
  code, s, first: string;

  function FirstWordOf(const aCode: string): string;
  var q: Integer;
  begin
    Result := '';
    q := 1;
    while (q <= Length(aCode)) and
      not CharInSet(aCode[q], ['a'..'z', 'A'..'Z', '_']) do
      Inc(q);
    while (q <= Length(aCode)) and
      CharInSet(aCode[q], ['a'..'z', 'A'..'Z', '0'..'9', '_']) do
    begin
      Result := Result + aCode[q];
      Inc(q);
    end;
    Result := LowerCase(Result);
  end;

begin
  Result := '';
  if aLine < 1 then
  begin
    Result := 'line must be >= 1';
    Exit;
  end;
  lines := TStringList.Create;
  try
    lines.Text := aText;
    if aLine > lines.Count then
    begin
      Result := 'line ' + IntToStr(aLine) + ' is past the end of the source: '
        + 'the text has ' + IntToStr(lines.Count) + ' lines';
      Exit;
    end;
    block := 0;
    code := '';
    for i := 1 to aLine do
      code := StripPascalLine(lines[i - 1], block);
    s := Trim(code);
    if s = '' then
    begin
      Result := 'line ' + IntToStr(aLine) + ' holds no code: it is empty, a '
        + 'comment, or only whitespace';
      Exit;
    end;
    first := FirstWordOf(s);
    for p := 0 to High(DECL_ROUTINE) do
      if first = DECL_ROUTINE[p] then
      begin
        Result := 'line ' + IntToStr(aLine) + ' holds only a declaration '
          + '(''' + first + '''): the debugger will not stop there';
        Exit;
      end;
    for p := 0 to High(DECL_WORDS) do
      if first = DECL_WORDS[p] then
      begin
        Result := 'line ' + IntToStr(aLine) + ' holds only a declaration '
          + '(''' + first + '''): the debugger will not stop there';
        Exit;
      end;
  finally
    lines.Free;
  end;
end;


{A rough overview of a source code: headers, sections, uses names,
  Types, routines, global sizes — with line numbers. Model text, not the
  Parser of the IDE: comments and strings are jumped over, it is
  Nothing solved and nothing evaluated. For a secured declaration
  `find definition' the way.
  aItems gets one line 'art|name|line|area[|detail]' per fund.}
procedure PascalOutline(const aText: string; aMaxItems: Integer;
  aItems: TStrings; out aTruncated: Boolean);

  function FirstWord(const s: string): string;
  var p: Integer;
  begin
    Result := '';
    p := 1;
    while (p <= Length(s)) and not CharInSet(s[p], ['a' .. 'z', 'A' .. 'Z', '_']) do
      Inc(p);
    while (p <= Length(s)) and CharInSet(s[p],
      ['a' .. 'z', 'A' .. 'Z', '0' .. '9', '_', '.']) do
    begin
      Result := Result + s[p];
      Inc(p);
    end;
  end;

  {The name at the beginning, cut out of the line.}
  function TakeName(var aCode: string): string;
  var p, e: Integer;
  begin
    Result := '';
    p := 1;
    while (p <= Length(aCode)) and
      not CharInSet(aCode[p], ['a' .. 'z', 'A' .. 'Z', '_']) do Inc(p);
    e := p;
    while (e <= Length(aCode)) and CharInSet(aCode[e],
      ['a' .. 'z', 'A' .. 'Z', '0' .. '9', '_', '.']) do Inc(e);
    Result := Copy(aCode, p, e - p);
    Delete(aCode, 1, e);
  end;

  {Comments and strings out. aBlock carries the state over lines:
    0 = outside, 1 = curly-brace comment, 2 = parenthesis comment. }
  function StripComments(const aLine: string; var aBlock: Integer): string;
  var
    p: Integer;
    c: Char;
    inStr: Boolean;
    outS: string;
  begin
    outS := '';
    inStr := False;
    p := 1;
    while p <= Length(aLine) do
    begin
      c := aLine[p];
      if aBlock = 0 then
      begin
        if inStr then
        begin
          {the contents of a string fall away: what is written in it is not
            Code (a filename in a uses clause, a key word in
            a text,}
          if c = '''' then
          begin
            inStr := False;
            outS := outS + ' ';
          end;
          Inc(p);
          Continue;
        end;
        if c = '''' then
        begin
          inStr := True;
          outS := outS + ' ';
          Inc(p);
          Continue;
        end;
        if (c = '/') and (p < Length(aLine)) and (aLine[p + 1] = '/') then Break;
        if c = '{' then
        begin
          aBlock := 1;
          Inc(p);
          Continue;
        end;
        if (c = '(') and (p < Length(aLine)) and (aLine[p + 1] = '*') then
        begin
          aBlock := 2;
          Inc(p);
          Continue;
        end;
        outS := outS + c;
        Inc(p);
      end
      else if aBlock = 1 then
      begin
        if c = '}' then aBlock := 0;
        Inc(p);
      end
      else
      begin
        if (c = '*') and (p < Length(aLine)) and (aLine[p + 1] = ')') then
          aBlock := 0;
        Inc(p);
      end;
    end;
    Result := Trim(outS);
  end;

  {Name before a ':' or '=': fields and constants, also "(a, b): type".
     Enter one line 'art|name|line|area|detail' per name.}
  function NameListAdd(const aCode, aKind, aOwner, aDetail: string;
    aLine: Integer): Integer;
  var
    work, nm: string;
    p, e, q, last: Integer;
  begin
    Result := 0;
    work := aCode;
    if (work <> '') and (work[1] = '(') then
    begin
      {"(a, b): type" — the names are in brackets}
      last := Pos(')', work);
      if last > 2 then work := Copy(work, 2, last - 2);
    end;
    while True do
    begin
      p := 1;
      while (p <= Length(work)) and
        not CharInSet(work[p], ['a' .. 'z', 'A' .. 'Z', '_']) do Inc(p);
      q := Pos(':', work);
      if (q > 0) and (q < p) then Break;
      e := p;
      while (e <= Length(work)) and CharInSet(work[e],
        ['a' .. 'z', 'A' .. 'Z', '0' .. '9', '_', '.']) do Inc(e);
      nm := Copy(work, p, e - p);
      if nm = '' then Break;
      aItems.Add(aKind + '|' + nm + '|' + IntToStr(aLine) + '|' + aOwner +
        '|' + aDetail);
      Inc(Result);
      {only cut off the name itself: TakeName swallows that too
        separator after that, and that needs the list}
      Delete(work, 1, e - 1);
      if work = '' then Break;
      if work[1] = ',' then Delete(work, 1, 1)
      else Break;
    end;
  end;

  {Count brackets outside strings: a row that appears in a
    If the parameter list continues, there is no field.}
  function ParenDelta(const s: string): Integer;
  var
    i: Integer;
    inStr: Boolean;
  begin
    Result := 0;
    inStr := False;
    i := 1;
    while i <= Length(s) do
    begin
      if s[i] = '''' then inStr := not inStr
      else if not inStr then
      begin
        if s[i] = '(' then Inc(Result)
        else if s[i] = ')' then Dec(Result);
      end;
      Inc(i);
    end;
  end;

var
  lines: TStringList;
  i, n, block, q: Integer;
  code, w, name, scope, detail, orig, head: string;
  inUses, inType, inVar, inRoutine: Boolean;
  varKind: string;
  owners: array[0..7] of string;   {Classes whose members are currently being read}
  paren, before: Integer;   {open brackets over lines}
  depth: Integer;
  vis, outer: string;
begin
  aTruncated := False;
  if aItems = nil then Exit;
  aItems.Clear;
  block := 0;
  inUses := False;
  inType := False;
  inVar := False;
  inRoutine := False;
  varKind := '';
  depth := 0;
  vis := 'default';
  outer := '';
  paren := 0;
  before := 0;
  {what does not have a section title, tells of the file itself}
  scope := 'file';
  lines := TStringList.Create;
  try
    lines.Text := aText;
    for i := 0 to lines.Count - 1 do
    begin
      n := i + 1;
      orig := lines[i];
      code := StripComments(orig, block);
      if code = '' then Continue;
      before := paren;
      Inc(paren, ParenDelta(code));
      if paren < 0 then paren := 0;
      if (aMaxItems > 0) and (aItems.Count >= aMaxItems) then
      begin
        aTruncated := True;
        Break;
      end;
      if inUses then
      begin
        while True do
        begin
          q := Pos(';', code);
          if q = 0 then
          begin
            {the clause runs beyond the line: what is written here are
              Names, and the next line continues}
            while True do
            begin
              name := TakeName(code);
              if name = '' then Break;
              if LowerCase(name) <> 'in' then
                aItems.Add('uses|' + name + '|' + IntToStr(n) + '|' + scope);
            end;
            Break;
          end;
          head := Copy(code, 1, q - 1);
          while True do
          begin
            name := TakeName(head);
            if name = '' then Break;
            if LowerCase(name) <> 'in' then
              aItems.Add('uses|' + name + '|' + IntToStr(n) + '|' + scope);
          end;
          Delete(code, 1, q);
          if LowerCase(FirstWord(code)) = 'uses' then
            Delete(code, 1, Length('uses'))
          else
          begin
            inUses := False;
            Break;
          end;
        end;
        Continue;
      end;
      w := LowerCase(FirstWord(code));
      if w = '' then Continue;
      if w = 'class' then
      begin
        {'class procedure ...' counts as a routine of the same kind}
        Delete(code, 1, Length('class'));
        w := LowerCase(FirstWord(code));
        if w = '' then Continue;
      end;
      {---- Membership of a class ----}
      if depth > 0 then
      begin
        if w = 'end' then
        begin
          Dec(depth);
          owners[depth] := '';
          if depth = 0 then scope := outer;
          Continue;
        end
        else if w = 'const' then
        begin
          Delete(code, 1, Length('const'));
          if Trim(code) <> '' then
            NameListAdd(code, 'member', owners[depth - 1], vis + ' const', n);
          Continue;
        end
        else if (w = 'public') or (w = 'private') or (w = 'protected') or
                (w = 'published') then
        begin
          vis := w;
          Continue;
        end
        else if w = 'strict' then
        begin
          Delete(code, 1, Length('strict'));
          if LowerCase(FirstWord(code)) <> '' then
            vis := 'strict ' + LowerCase(FirstWord(code));
          Continue;
        end
        else if w = 'property' then
        begin
          Delete(code, 1, Length('property'));
          name := TakeName(code);
          if name <> '' then
            aItems.Add('member|' + name + '|' + IntToStr(n) + '|' +
              owners[depth - 1] + '|' + vis + ' property');
          Continue;
        end
        else if (w = 'procedure') or (w = 'function') or (w = 'constructor') or
                (w = 'destructor') then
        begin
          Delete(code, 1, Length(w));
          name := TakeName(code);
          if name <> '' then
            aItems.Add('member|' + name + '|' + IntToStr(n) + '|' +
              owners[depth - 1] + '|' + vis + ' ' + w);
          Continue;
        end
        else if (before = 0) and (Pos(':', code) > 1) and
                (Pos('(', code) = 0) then
        begin
          {a field: 'Name: Type;' or '(a, b): Type;' — a line with
            Braces would be something else}
          NameListAdd(code, 'member', owners[depth - 1], vis + ' field', n);
          Continue;
        end;
        {'type' goes through: the nesting works with the name of the
          Class as a division}
      end;
      if (w = 'unit') or (w = 'program') or (w = 'library') then
      begin
        Delete(code, 1, Length(w));
        name := TakeName(code);
        aItems.Add('unit|' + name + '|' + IntToStr(n) + '|header|' + w);
        Continue;
      end;
      if (w = 'interface') or (w = 'implementation') or
         (w = 'initialization') or (w = 'finalization') then
      begin
        scope := w;
        aItems.Add('section|' + w + '|' + IntToStr(n) + '|' + scope);
        Continue;
      end;
      if w = 'uses' then
      begin
        inUses := True;
        Delete(code, 1, Length('uses'));
        Continue;
      end;
      if w = 'type' then
      begin
        Delete(code, 1, Length('type'));
        if Trim(code) = '' then
        begin
          {a block: the names are in the lines after}
          inType := True;
          Continue;
        end;
        name := TakeName(code);
        if name = '' then Continue;
        detail := LowerCase(TakeName(code));
        if detail = 'packed' then detail := LowerCase(TakeName(code));
        aItems.Add('type|' + name + '|' + IntToStr(n) + '|' + scope + '|' + detail);
        Continue;
      end;
      if inType and (Pos('=', code) > 0) then
      begin
        {a name followed by a '=' declares a type — 'FA = 3;' in a
          Class case is not a type declaration, therefore, what is after the
          '=' stands to be a word}
        name := FirstWord(code);
        detail := '';
        q := Pos('=', code);
        while (q <= Length(code)) and (code[q] <> '=') do Inc(q);
        if q <= Length(code) then
        begin
          Delete(code, 1, q);
          detail := LowerCase(TakeName(code));
          if detail = 'packed' then detail := LowerCase(TakeName(code));
        end;
        if (name <> '') and (detail <> '') and
           not CharInSet(detail[1], ['0' .. '9', '''']) then
          aItems.Add('type|' + name + '|' + IntToStr(n) + '|' + scope + '|' +
            detail);
        if (detail = 'class') and (name <> '') and (depth <= High(owners)) then
        begin
          {a 'TFoo = class;' and a metatype type;
            ('= class of ...') do not open anything; a line ending with 'class',
            opens the class against it - its hull begins in the next}
          if (Trim(code) = '') or ((Trim(code)[1] <> ';') and
             (LowerCase(FirstWord(code)) <> 'of')) then
          begin
            if depth = 0 then outer := scope;
            owners[depth] := name;
            Inc(depth);
            scope := name;
            vis := 'default';
          end;
        end;
        Continue;
      end;
      if (w = 'procedure') or (w = 'function') or (w = 'constructor') or
         (w = 'destructor') then
      begin
        Delete(code, 1, Length(w));
        if (Trim(code) <> '') and (Trim(code)[1] = '=') then Continue;
        name := TakeName(code);
        if name = '' then Continue;
        aItems.Add('routine|' + name + '|' + IntToStr(n) + '|' + scope + '|' + w);
        {a line without reference in a section carrying the body,
         opens a Kojper — an explanation in the interface does not}
        if (Length(orig) > 0) and (orig[1] <> ' ') and (orig[1] <> #9) and
           (scope <> 'interface') then inRoutine := True;
        Continue;
      end;
      if inRoutine and (w = 'end') and (Length(orig) > 0) and (orig[1] <> ' ') and
         (orig[1] <> #9) then
        inRoutine := False;
      if (w = 'implementation') or (w = 'initialization') or (w = 'finalization')
         or ((w = 'var') or (w = 'const')) and (Length(orig) > 0) and
         ((orig[1] = ' ') = False) then
        inType := False;
      if ((w = 'var') or (w = 'const')) and (Length(orig) > 0) and
         (orig[1] <> ' ') and (orig[1] <> #9) and not inRoutine then
      begin
        {only what stands without correction and outside a routine body,
          is considered global — locally it was noise}
        Delete(code, 1, Length(w));
        if Trim(code) = '' then
        begin
          {a block: the names are in the lines after}
          inVar := True;
          varKind := w;
          Continue;
        end;
        name := TakeName(code);
        if name = '' then Continue;
        aItems.Add('global|' + name + '|' + IntToStr(n) + '|' + scope + '|' + w);
        Continue;
      end;
      if inVar then
      begin
        {the end of a global block indicates a line without indentation,
          Which brings forth a word.}
        if (Length(orig) > 0) and (orig[1] <> ' ') and (orig[1] <> #9) and
           ((w = 'begin') or (w = 'end') or (w = 'type') or (w = 'var') or
            (w = 'const') or (w = 'procedure') or (w = 'function') or
            (w = 'implementation') or (w = 'interface') or (w = 'unit') or
            (w = 'initialization') or (w = 'finalization')) then
        begin
          inVar := False;
          Continue;
        end;
        q := Pos(':', code);
        detail := '';
        if q > 0 then detail := ':';
        if Pos('=', code) > 0 then detail := '=';
        if detail = '' then Continue;
        head := code;
        while True do
        begin
          name := TakeName(head);
          if name = '' then Break;
          if Pos(name, detail) > 0 then Break;
          aItems.Add('global|' + name + '|' + IntToStr(n) + '|' + scope + '|' +
            varKind);
          if Pos(',', head) <> 1 then
          begin
            while (Length(head) > 0) and (head[1] <> ',') and
              (Pos(':', head) <> 1) and (Pos('=', head) <> 1) do Delete(head, 1, 1);
            if Length(head) = 0 then Break;
            if head[1] = ',' then Delete(head, 1, 1) else Break;
          end;
        end;
        Continue;
      end;
    end;
  finally
    lines.Free;
  end;
end;
end.
