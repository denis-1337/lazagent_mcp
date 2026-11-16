{ lazagent_mcp – lm.projectmacros
  Die Makro- und Ziel-Ordner-Mechanik einer Lazarus-Projektdatei (`.lpi`):
  Makros ersetzen, die Ziel-Tragen sammeln (`OtherUnitFiles`, `IncludeFiles`,
  `IncludePath`, `SrcPath`), das Ziel-Verzeichnis der Datei lesen und die
  Ziel-Ordner durchspielen, die `$(TargetCPU)` und `$(TargetOS)` einsetzen,
  und die beiden Zielnamen, auf denen dieses Programm selbst gebaut ist.
  Gelesen wird als Text (derselbe Grund wie in lm.projectsession).
  Seit Runde 253 (Punkt 24: zu große Dateien aufteilen), vorher in
  lm.projectpaths. Ebene 0, headless testbar. }
unit lm.projectmacros;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes;

{ Den Ausgabepfad so finden, wie er auf DIESEM Rechner gemeint ist.
  Der geloeste Ausgabepfad gilt fuer das eingebaute Ziel dieses Programms
  (LpiTargetCpu, LpiTargetOs). Kommt ein Projekt von einer anderen Maschine,
  gibt es diesen Ordner hier nicht, aber an der Stelle, an der die Projektdatei
  ihr Ziel-Makro schreibt, liegt der Ordner jenes Ziels.
  Gemessen am echten Baum des Nutzers (377 Projektdateien, 391 davon mit
  <UnitOutputDirectory>): 376 schreiben Ziel-Makros in den Ausgabepfad
  ("lib\$(TargetCPU)-$(TargetOS)" 555-, mit "...\release" 140-, mit
  "...\debug" 134-, in Slash-Schreibweise 26-mal), und keine einzige
  Projektdatei nennt ein Ziel in der Datei selbst (0 Tragen <Target OS= CPU=>;
  die IDE holt die Werte aus dem eingestellten Compiler, fTargetCPU/fTargetOS in
  /usr/share/lazarus/4.8.0/ide/buildmanager.pas:675-684). Unter diesen Tragen
  liegen auf diesem Rechner: 188 genau EIN Ziel-Ordner, 22 mehrere, 166 keiner.
  Die Ordnernamen: x86_64-win64 (157), x86_64-freebsd (11), x86_64-linux (10),
  i386-win32 (8).
  Genau ein passender Ordner wird genommen, mehrere bleiben eine Raterei und
  werden in aOthers genannt. Ein Ordner passt nur, wenn er die FORM der Trage
  erfuellt: $(TargetCPU) und $(TargetOS) stehen je fuer genau einen Ordnernamen,
  der Rest der Trage muss wortgleich wiederkehren (eine Trage
  "lib/$(TargetCPU)-$(TargetOS)/release" sucht also lib/<name>-<name>/release
  und nicht irgendeinen Ordner). Rueckgabe ist die Zahl der passenden Ordner,
  aChosen ist nur bei genau einem gesetzt. }
function OutputDirTargetVariants(const aProjectText, aProjectDir,
  aLazarusDir: string; out aChosen: string; aOthers: TStrings): Integer;
{ Das Ziel, auf dem dieses Programm gebaut ist, in der Schreibweise der
  Lazarus-Makros ('x86_64', 'linux'), '' fuer ein Ziel, das als Makro-Wert nicht
  bekannt ist. Eine Projektdatei schreibt lib/$(TargetCPU)-$(TargetOS); wer das
  nachpruefen will, kommt an diese beiden Werte nicht anders heran. }
function LpiTargetCpu: string;
function LpiTargetOs: string;
function SubstituteMacros(const aEntry, aOutDir, aProjectDir,
  aLazarusDir: string; out aOut: string; out aWhy: string): Boolean;
function CollectTagValues(const aText, aTag: string; aValues: TStrings): Integer;
function OutDirRawOfText(const aProjectText: string; out aRaw: string): Boolean;

implementation

{ Das Ziel, auf dem dieses Programm gebaut ist: eine Projektdatei schreibt
  lib/$(TargetCPU)-$(TargetOS), und FPC weiss beides schon beim Bauen. Leer auf
  einem Ziel, das die IDE nicht als Makro-Wert kennt - dann sagt der Grund Bescheid. }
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

{ Ersetzt $(Name) in aEntry durch die Werte, die der Aufrufer weiss. Ein
  unbekanntes Makro oder ein $( ohne Ende: False, und aWhy nennt das Makro. }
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
      aWhy := 'Makro ohne Ende im Suchpfad: ' + s;
      Exit;
    end;
    name := Copy(s, p + 2, e - p - 2);
    if not ValueOf(name, val) then
    begin
      aWhy := 'Makro im Suchpfad bleibt unbekannt: $(' + name + ')';
      Exit;
    end;
    s := Copy(s, 1, p - 1) + val + Copy(s, e + 1, MaxInt);
  end;
  aWhy := 'ein Suchpfad-Eintrag haelt zu viele Makro-Schichten nicht aus: ' + aEntry;
end;

{ Die Werte aller Trage mit diesem Namen, in der Reihenfolge des Textes. Der
  Tragenname muss abgeschlossen sein (Leer, Tab, Umbruch, '/' oder '>'), damit
  ein laengerer Name nicht mitzaehlt. Das Value-Attribut muss innerhalb der
  Trage liegen. }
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

{ Der rohe Value-Wert von <UnitOutputDirectory>, wie die Projektdatei ihn
  schreibt ('' wenn die Trage fehlt oder leer ist). }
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

  { Ein Pfad in Tragen-Schreibweise (Ruckstriche als Trenner) in seine Stuecke
    zerlegen; leerer Stuecke und '.' fallen weg. Zaehlt die Stuecke. }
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

  { Ein Stueck der Form mit Platzhaltern gegen einen Ordnernamen pruefen: ein
    '*' steht fuer den Namen, den ein Makro der Trage verlangt, und deckt alles
    ausser einem Trenner ab ('$(TargetCPU)-$(TargetOS)' wird in der Form zu
    '*-*' und sucht damit einen Namen mit Bindestrich in der Mitte). Was zwischen
    den Platzhaltern steht, muss wortgleich wiederkehren; Gross- und
    Kleinschreibung ist gleichgueltig. }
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
        { das letzte Stueck muss bis ans Namenende reichen, sonst hort der Name
          frueher auf als die Trage vorschreibt }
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

  { Form und Ordnerpfad Stueck fuer Stueck vergleichen; verschiedene
    Stueckzahlen passen nicht. }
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

  { Von aDir aus die Stuecke von aForm der Reihe nach abarbeiten. Abbruch bei
    40 Treffern: ein Baum mit Hunderten Ziel-Ordnern ist keine freie Wahl, und
    die Suche soll keine Projektbaeume durchwandern. }
  procedure Walk(const aDir, aForm: string; aFound: TStrings);
  var
    sr: TSearchRec;
    rc, k: Integer;
    rest, form: string;
    f: TStringList;
  begin
    { Die Kappe gilt beim Hinzunehmen, nicht beim Betreten des Ordners: ein
      einziger Ordner mit mehreren passenden Ziel-Ordnern lief sonst ganz
      durch, und die Suche zaehlte mehr als die vierzig, die sie abbrechen
      will (in Runde 253 mit 45 passenden Ordnern nachgemessen). }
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
  if after = starred then Exit;   { diese Trage kennt kein Ziel-Makro }
  base := Trim(aProjectDir);
  if base = '' then base := GetCurrentDir;
  { Die restlichen Makros (etwa $(ProjectDir)) zuerst loesen; ein Makro, das
    nicht bekannt ist, macht die Form unlesbar - dann wird nicht gesucht. }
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
    if i = seg.Count then Exit;   { kein Platzhalter: nicht anwendbar }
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