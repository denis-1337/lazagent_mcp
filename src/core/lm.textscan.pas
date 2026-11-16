{ lazagent_mcp – lm.textscan (Ebene 1, reine RTL)
  Ein kleiner Wort-Scan über Quelldateien: Fundstellen eines Bezeichners und
  deklarativen Zeilen, ohne CodeTools.

  Warum diese Unit existiert (Befund in der laufenden IDE, 2026-11-14):
  CodeTools kann in dieser Umgebung Einheiten der RTL nicht auflösen. Das
  installierte fpc-src 3.2.2 bringt `/usr/share/fpcsrc/3.2.2/rtl/objpas` als
  Ordner, aber keine `objpas.pas`; die IDE meldet beim Nachschlagen über
  Einheiten hinweg `unit not found: ObjPas` (gemeldet in
  components/codetools/finddeclarationtool.pas:8434 über
  codetoolsstrconsts.pas:125 `ctsUnitNotFound = 'unit not found: %s'`; die
  deutsche Meldung in der Ausgabe war `Unit nicht gefunden: ObjPas`).
  Folge: `FindReferencesInFiles` findet Stellen nur innerhalb EINER Datei,
  `FindSmartHint` schlägt bei einem Verweis aus einer anderen Datei fehl.
  Ein Werkzeug, das damit einfach fehlschlägt, lässt den Agenten blind. Diese
  Unit liefert das Muster, nach dem wir selbst suchen, und die Antwort der
  Werkzeuge unterscheidet sauber zwischen "von CodeTools geprüft" und "nur als
  Muster gefunden". }
unit lm.textscan;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils;

{ Die Spalten, an denen ein Wort in einer Zeile beginnt. Eine dynamische Liste
  statt TList: keine Zeiger-Umwandlungen, keine Warnungen, und die Zahl ist
  genau das, was der Aufrufer braucht. }
type
  TWordCols = array of Integer;

{ true, wenn der Buchstabe zu einem Pascal-Bezeichner gehören darf }
function IsIdentChar(const c: Char): Boolean;

{ Zählt ganze Vorkommen von aWord in aText und schreibt jede Anfangsspalte
  (1-basiert) in aCols; aCols wird dabei neu gesetzt. Groß/klein ist
  gleichgültig. Ein Wort gilt als "ganz", wenn links und rechts kein
  Bezeichner-Zeichen steht — Punkte sind keine Bezeichner-Zeichen, darum trifft
  'Add' auch in 'TCalc.Add'. }
function WordColsInLine(const aText, aWord: string; out aCols: TWordCols): Integer;

{ Liest aFile zeilenweise in aLines. False und der Grund in aErr, wenn die
  Datei nicht zu lesen ist (existiert nicht, keine Leseberechtigung). }
function ReadTextLines(const aFile: string; aLines: TStringList;
  out aErr: string): Boolean;

{ Der Bezeichner an einer Stelle: aWord = das ganze Wort, das aLine/aCol
  (1-basiert; die Spalte darf mitten im Wort stehen) enthält. False, wenn die
  Stelle außerhalb der Datei liegt oder auf keinem Bezeichner sitzt. }
function WordAtPosition(const aFile: string; aLine, aCol: Integer;
  out aWord: string): Boolean;

{ Wie WordAtPosition, aber ueber einem Text, den der Aufrufer schon hat — den
  Puffer eines Editors mit ungespeicherten Aenderungen oder eine Quelle ohne
  Plattendatei (ein nie gespeichertes Projekt). aFile nennt hier nur den Grund
  fuer den Aufrufer, es wird nichts gelesen. }
function WordAtTextPosition(const aText: string; aLine, aCol: Integer;
  out aWord: string): Boolean;

{ Hängt jede Zeile von aFile, die aWord als ganzes Wort enthält, an aHits an —
  im Format 'pfad:zeile:spalte: text' (text rechts ohne Leerzeichen).
  aSkip (darf nil sein) enthält wegzulassende Stellen als 'pfad:zeile:spalte'.
  Zählt die neu hingesetzten Zeilen. }
function ScanFileForWord(const aFile, aWord: string; aSkip, aHits: TStringList): Integer;

{ Wie ScanFileForWord, aber ueber einem Text, den der Aufrufer schon hat: der
  Editor-Puffer einer ungeänderten, aber ungespeicherten Datei ist auf der
  Platte nicht zu finden (ReadTextLines gibt still 0), und was der Nutzer im
  Editor sieht, ist nicht das, was auf der Platte steht. Darum wird hier der
  Text durchsucht, den die IDE trägt; aFile ist nur das Etikett der Fundstellen. }
function ScanTextForWord(const aFile, aText, aWord: string;
  aSkip, aHits: TStringList): Integer;

{ Der eigentliche Durchsucher: aLines liegt schon fertig da (aus einer Datei
  oder aus einem Editor-Puffer). Zaehlt die neu hingesetzten Fundstellen. }
function ScanLinesForWord(const aFile: string; aLines: TStringList;
  const aWord: string; aSkip, aHits: TStringList): Integer;

{ true, wenn aZeile wie eine Deklaration von aIdent aussieht: der Name steht am
  Zeilenanfang und ihm folgt ':' oder '=' (Variable, Parameter, Typ), oder ein
  Deklarations-Schlüsselwort (function, procedure, constructor, destructor,
  property, operator, class) steht vor dem Namen. Eine Zeile wie '  Twice(1);'
  ist keine Deklaration. Nur Muster, keine Bedeutungsprüfung. }
function DeclLineMatches(const aLine, aIdent: string): Boolean;

{ true, wenn eine CodeTools-Meldung sagt, dass eine Einheit nicht aufzulösen
  war — englisch und deutsch, denn die IDE übersetzt die Meldung. }
function UnitResolutionErrorMsg(const aMsg: string): Boolean;

{ True bei jeder Antwort der Deklarationssuche, bei der ein Suchen in den
  Projektdateien Sinn ergibt: Einheiten-Fehler, 'nicht gefunden', Datei nicht
  im CodeTools-Puffer. }
function DeclarationSearchFailed(const aMsg: string): Boolean;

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
        { Wortgrenzen: links und rechts darf kein Bezeichner-Zeichen stehen. }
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
      aLines.Add(line);   { eine Zeile pro Eintrag, keine Zeilensprünge }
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
  { Erste Form: der Name steht am Zeilenanfang (nach Leerzeichen) und ihm folgt
    ':' oder '=' — eine Variable, ein Parameter, ein Typ. Eine Zeile wie
    'Twice(1);' ist damit keine Deklaration, auch wenn sie mit dem Namen
    beginnt. }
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
  { Zweite Form: ein Schluesselwort steht vor dem Namen — 'function Twice(...)',
    'class function ...', 'property Foo ...'. }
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
  PATS: array[0..7] of string =
    ('no declaration found', 'keine deklaration', 'keine deklaration gefunden',
     'not in codetools cache', 'file not in codetools cache',
     'unable to load', 'unit not found', 'unit nicht gefunden');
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
  pats: array[0..3] of string;
begin
  Result := False;
  if aMsg = '' then Exit;
  m := LowerCase(aMsg);
  pats[0] := 'unit not found';
  pats[1] := 'unit nicht gefunden';
  pats[2] := 'einheit nicht gefunden';
  pats[3] := 'unable to load';
  for i := 0 to High(pats) do
    if Pos(pats[i], m) > 0 then Exit(True);
end;

end.
