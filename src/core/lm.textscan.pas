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

{ Eine grobe Uebersicht ueber einen Quelltext (Mustertext, nicht der Parser der
  IDE): art|name|zeile|bereich[|detail] pro Fund in aItems. }
procedure PascalOutline(const aText: string; aMaxItems: Integer;
  aItems: TStrings; out aTruncated: Boolean);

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


{ Eine grobe Uebersicht ueber einen Quelltext: Kopf, Abschnitte, uses-Namen,
  Typen, Routinen, globale Groessen — mit Zeilennummern. Mustertext, nicht der
  Parser der IDE: Kommentare und Zeichenketten werden uebersprungen, es wird
  nichts geloest und nichts bewertet. Fuer eine gesicherte Deklaration ist
  `find_definition` der Weg.
  aItems bekommt pro Fund eine Zeile 'art|name|zeile|bereich[|detail]'. }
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

  { Der Name am Anfang, aus der Zeile herausgeschnitten. }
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

  { Kommentare und Zeichenketten raus. aBlock traegt den Zustand ueber Zeilen
    hinweg: 0 = ausserhalb, 1 = { … }, 2 = (* … *). }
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
          { der Inhalt einer Zeichenkette faellt weg: was darin steht, ist kein
            Code (ein Dateiname in einer uses-Klausel, ein Schluesselwort in
            einem Text) }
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

  { Namen vor einem ':' oder '=': Felder und Konstanten, auch "(a, b): Typ".
     Traegt pro Name eine Zeile 'art|name|zeile|bereich|detail' ein. }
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
      { "(a, b): Typ" — die Namen stehen in der Klammer }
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
      { nur den Namen selbst abschneiden: TakeName verschluckt auch das
        Trennzeichen danach, und das braucht die Liste }
      Delete(work, 1, e - 1);
      if work = '' then Break;
      if work[1] = ',' then Delete(work, 1, 1)
      else Break;
    end;
  end;

  { Klammern ausserhalb von Zeichenketten zaehlen: eine Zeile, die in einer
    Parameterliste weiterlaeuft, ist kein Feld. }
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
  owners: array[0..7] of string;   { Klassen, deren members gerade gelesen werden }
  paren, before: Integer;   { offene Klammern ueber Zeilen hinweg }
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
  { was keine Abschnittsueberschrift hat, erzaehlt von der Datei selbst }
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
            { die Klausel laeuft ueber die Zeile hinaus: was hier steht, sind
              Namen, und die naechste Zeile zaehlt weiter }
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
        { 'class procedure …' zaehlt als Routine derselben Art }
        Delete(code, 1, Length('class'));
        w := LowerCase(FirstWord(code));
        if w = '' then Continue;
      end;
      { ---- memberschaft einer Klasse ---- }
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
          { ein Feld: 'Name: Typ;' oder '(a, b): Typ;' — eine Zeile mit
            Klammern waere etwas anderes }
          NameListAdd(code, 'member', owners[depth - 1], vis + ' field', n);
          Continue;
        end;
        { 'type' faellt durch: die Verschachtelung arbeitet mit dem Namen der
          Klasse als Bereich }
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
          { ein Block: die Namen stehen in den Zeilen danach }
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
        { ein Name, dem ein '=' folgt, erklaert einen Typ — 'FA = 3;' in einem
          Klassenkoffer ist keine Typdeklaration, deshalb muss das, was nach dem
          '=' steht, ein Wort sein }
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
          { eine Vorwaertserklaerung ('TFoo = class;') und ein Metatyptyp
            ('= class of …') oeffnen nichts; eine Zeile, die mit 'class' endet,
            oeffnet die Klasse dagegen — ihr Rumpf beginnt in der naechsten }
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
        { eine Zeile ohne Einrueckung in einem Abschnitt, der Koerper tragt,
         oeffnet einen Kojper — eine Erklaerung im interface tut es nicht }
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
        { nur was ohne Einrueckung dasteht und ausserhalb eines Routinenkorpers,
          gilt als global — lokal waere es Rauschen }
        Delete(code, 1, Length(w));
        if Trim(code) = '' then
        begin
          { ein Block: die Namen stehen in den Zeilen danach }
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
        { das Ende eines globalen Blocks kkuendigt eine Zeile ohne Einrueckung an,
          die ein Schluesselwort bringt }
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
