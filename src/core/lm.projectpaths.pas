{ lazagent_mcp – lm.projectpaths
  Die Pfad-Mechanik einer Lazarus-Projektdatei (`.lpi`): Eintraege in Pfadlisten
  (Strichpunkt-getrennt, so wie LazCompilerOptions.OtherUnitFiles, IncludePath
  und SrcPath sie liefern), Makros eretzen, Ziel-Verzeichnisse und Bauweisen
  bestimmen, relative Pfadzeilen bilden, Tragenamen der Projektdatei sammeln.
  Gelesen wird als Text (derselbe Grund wie in lm.projectsession).
  Seit Runde 246 (Punkt 24: zu große Dateien aufteilen), vorher in lm.roots.
  Ebene 0, headless testbar. }
unit lm.projectpaths;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes;

{ Eine Pfadliste zerlegen, so wie die Projektdatei sie haelt: Eintraege stehen
  mit ';' getrennt darin (Phase 54 nachgemessen - LazCompilerOptions.
  OtherUnitFiles, IncludePath und SrcPath liefern genau diese Form).
  Ein Doppelpunkt ist KEIN Trenner: Projekte, die auf einem Windows-Rechner
  angelegt wurden, tragen Laufwerkspfaden wie Z:\source\PDC\PDC_src. Der
  fruehere zweite Trenner PathSep (hier ':') hat so einen Eintrag in "Z" und
  "\source\PDC\PDC_src" zerschnitten - nachgemessen am Projekt des Nutzers.
  Leere Stuecke und Leerzeichen fallen weg; Rueckgabe ist die Zahl der
  Eintraege in aList. }
function SplitProjectPathList(const aRaw: string; aList: TStrings): Integer;
{ Einen einzelnen Suchpfad-Eintrag so fertig machen, dass man hier etwas mit
  ihm anfangen kann. Ruckstriche gelten als Trenner, relative Eintraege werden
  gegen den Ordner der Projektdatei (aBaseDir) aufgeloest, absolute bleiben wie
  sie sind. Die Ruckstriche sind keine Marzchen, sie stammen von einem anderen
  Rechner: gemessen am echten Projektbaum des Nutzers (348 .lpi-Dateien, 2635
  Eintraege) sind mit Trenner-Deutung 1470 Eintraege ein vorhandener Ordner, ohne
  Trenner-Deutung nur 620. Ordner oder Dateien mit einem Ruckstrich im Namen gibt
  es in diesem Baum nicht (je 0), die Deutung kann also nichts kaputtmachen. Ein
  Laufwerkseintrag (C:/..., Z:/...) bleibt stehen, weil er hier kein Ordner ist -
  den Grund meldet der Aufrufer. Ein Eintrag mit Makro wird erst aufgeloest
  (ExpandProjectPathMacros unten), der Rest wird geloest wie oben; ein Makro,
  das hier nicht bekannt ist, bleibt ungeraten: False und der Grund in aWhy.
  aOut ist der aufgeloeste Pfad, auch wenn daraus hier kein Ordner wird; das
  entscheidet der Aufrufer. False ausserdem bei leerem Eintrag. aProjectText
  ist der rohe Text der Projektdatei, aus der der Eintrag stammt - ohne ihn
  weiss niemand, wofuer $(ProjOutDir) steht. aLazarusDir ist die installierte
  Lazarus-Version ('' heisst: hier nicht bekannt). }
function ResolveProjectPathEntry(const aEntry, aBaseDir: string;
  out aOut: string; out aWhy: string;
  const aProjectText: string = ''; const aLazarusDir: string = ''): Boolean;
{ Die Makros eines Suchpfad-Eintrags in Ordnernamen auf diesem Rechner
  verwandeln. Gemessen am echten Projektbaum des Nutzers (Runde 203/204: 3452
  Eintraege in den vier Suchpfad-Tragen von 377 Projektdateien, 849 davon mit
  einem Makro) ist das Makro dort immer genau $(ProjOutDir): ein Eintrag, der
  nirgendshin fuehrt, weil die Projektdatei den Ordner nicht nennt, sondern
  die IDE daraus ihren Ausgabepfad macht.
  Bekannte Makros: $(ProjOutDir) = der Ausgabepfad derselben Projektdatei
  (<UnitOutputDirectory>), $(ProjectDir) = der Ordner der Projektdatei,
  $(LazarusDir) = die eingebaute Version (nur wenn der Aufrufer sie weiss),
  $(TargetCPU) und $(TargetOS) = das Ziel, auf dem dieses Programm gebaut ist.
  Ein unbekanntes Makro laesst den ganzen Eintrag fallen: ein halb aufgeloester
  Pfad ist als Suchpfad gefaehrlich, weil er in einen fremden Ordner zeigen
  kann. Ein $( ohne Ende und Makro-Schichten ueber acht Tiefe hinaus sind
  ebenso Fehler. aWhy nennt das Makro beim Namen; aOut ist bei False ungueltig. }
function ExpandProjectPathMacros(const aEntry, aProjectText, aProjectDir,
  aLazarusDir: string; out aOut: string; out aWhy: string): Boolean;
{ Der Ausgabepfad, den eine Projektdatei fuer sich vorsieht: die Trage
  <UnitOutputDirectory> (909 Tragen im gemessenen Baum), mit den Makros darin
  geloest (lib/$(TargetCPU)-$(TargetOS) ist die uebliche Form) und zum Ordner
  der Projektdatei aufgeloest. False und der Grund in aWhy, wenn die Trage
  fehlt oder ihr Pfad ein Makro nennt, das hier nicht bekannt ist. }
function ProjectOutputDir(const aProjectText, aProjectDir: string;
  out aOut: string; out aWhy: string): Boolean;
{ Einen geloesten Ordner zurueck in die Schreibweise relativ zum Projektordner
  bringen. Die IDE schreibt einen neuen Suchpfad ein, und ein Projekt wird
  zwischen zwei Rechnern benutzt (echter Fall: OtherUnitFiles
  "Z:\source\PDC\PDC_src\;Z:\source\PDC\lazarus_komponenten\..." in
  /home/muckl/PDC/PDC_src/tests/dtus_calc_test/Project1.lpi): ein absoluter
  Pfad von diesem Rechner ist auf dem anderen Rechner nichts wert, ein
  relativer funktioniert auf beiden. Getrennt wird mit '/', weil Windows und
  Linux beide Trenner gelten lassen. aOut ist ohne Abschluss-Trenner; '.' ist
  der Ordner selbst. False bei zwei verschiedenen Wurzeln (zwei Laufwerke, oder
  einer der beiden Pfade hat gar keine Wurzel) — dann bleibt nur der absolute
  Pfad als Form. Ebenso False, wenn ausser der Wurzel nichts gemeinsam ist
  (Ziel /opt/lib, Projektordner /home/muckl/proj): ein solcher Pfad ist eine
  Kette von Aufstiegen aus dem Projekt heraus und ins Niemandsland hinein, und
  auf dem anderen Rechner gilt er erst recht nicht. Ein gemeinsamer Ordner
  unterhalb der Wurzel (bei Windows das Stueck nach dem Laufwerk) ist die
  Bedingung, die ein relativer Suchpfad erfuellen muss. Verglichen wird die
  Wurzel ohne Gross-/Kleinschreibung (C: und
  c: sind dasselbe Laufwerk), die Ordnernamen darunter auf diesem Rechner mit
  (Linux unterscheidet sie), auf einem Laufwerk ohne. aTarget und aBaseDir sind
  geloeste Pfade, Rueckstriche gelten als Trenner. }
function RelativeSearchPathEntry(const aTarget, aBaseDir: string;
  out aOut: string): Boolean;
{ Welche Suchpfad-Eintraege einer Projektdatei gezaehlt werden, und was dabei
  aussen vor bleibt. Gemessen an 377 echten Projektdateien
  (/home/muckl/PDC/PDC_src, Log build/probe_r209_session.log): alle 377
  schreiben einen `<BuildModes>`-Block mit 856 Weisen, und in 145 Dateien
  nennen die Blocke der Weisen UNTERSCHIEDliche Suchpfade. Ein Beispiel
  (DLLProc/DLLProcSVC/DLLPROCSVC.lpi): seine Release-Weise legt `..\..` und
  `..\..\..\lazarus_komponenten` ins Projekt, was die Default-Weise nicht
  nennt. Der Kopf der Datei (ausserhalb des Bau-Weisen-Blocks) gilt nur fuer
  eine Weise OHNE eigene `CompilerOptions`-Trage. 479 der 856 Weisen nennen
  eine solche Trage, und in 272 Faellen sind Kopf und Block verschieden
  (build/probe_r209_blocks.py, Log build/probe_r209_blocks.log): fuer diese
  Weisen gilt der Block allein, der Kopf faellt weg. Nachgemessen an der IDE
  (build/probe_r209_ide_modes.log): ein Block mit zwei eigenen Suchpfaden
  gegen einen Kopf mit zwei andern gibt der IDE genau seine zwei Ordner, und
  ein Block ohne jede Suchpfad-Trage gibt ihr gar keinen. Rueckgabe:
  0 = die Datei kennt keine Bau-Weisen (es zaehlt die ganze Datei), 1 = die
  genannte Weise ist vorhanden (es zaehlt ihr Block allein, sobald er eine
  eigene `CompilerOptions`-Trage nennt, sonst der Kopf plus ihr Block),
  2 = die Datei kennt Bau-Weisen, aber keine mit diesem Namen (es
  zaehlt nur der Kopf), 3 = es ist kein Name genannt (es zaehlen Kopf und alle
  Weisen zusammen). aOtherModes nennt die Weisen, deren Block nicht gezaehlt
  wurde; aOtherValues (darf nil sein) bekommt deren rohe Suchpfad-Wertelisten.
  aHeadValues (darf nil sein) bekommt die rohen Suchpfad-Wertelisten des
  Kopfes, wenn der Block der genannten Weise sie verdraengt. Beide Listen
  werden vorher geleert: drin steht danach, was aussen vor bleibt, und nichts
  sonst. } 
function ProjectPathScanText(const aProjectText, aBuildMode: string;
  out aScanText: string; out aOtherModes: string;
  aOtherValues, aHeadValues: TStrings): Integer;
{ Dasselbe mit einer zusaetzlichen Aussage: aBlockOwnsOptions ist wahr, wenn der
  Block der gefundenen Weise eine eigene `CompilerOptions`-Trage nennt - dann
  verdraengt er den Kopf der Datei (479 von 856 Weisen an 377 echten Dateien,
  Log build/probe_r209_blocks.log). } 
function ProjectPathScanTextEx(const aProjectText, aBuildMode: string;
  out aScanText: string; out aOtherModes: string;
  out aBlockOwnsOptions: Boolean; aOtherValues, aHeadValues: TStrings): Integer;
{ Der Kopf einer Projektdatei: ihr Text ausserhalb der ersten
  `BuildModes`-Trage. Alle 377 echten Dateien nennen eine solche Trage (Log
  build/probe_r209_session.log); ihr Kopf enthaelt die Suchpfade, die gelten,
  solange eine Weise keine eigenen `CompilerOptions` nennt. Eine Datei ohne
  diese Trage hat keinen eigenen Kopf - ihr ganzer Text ist ihr Kopf. } 
function ProjectHeaderText(const aProjectText: string): string;
{ Zahl der rohen Suchpfad-Eintraege, die aFromText nennt und aIntoText nicht.
  Verglichen wird der rohe Eintrag vor jedem Loesen - es geht um die Zahl der
  Eintraege, die eine Lesart aussen vor laesst, und ein geloester Vergleich
  haette Raterei in die Meldung gebracht (dasselbe Verfahren wie bei den
  Meldungen ueber andere Bau-Weisen). } 
function UnusedPathEntries(const aFromText, aIntoText: string): Integer;

{ --- Tragenamen, wie die IDE sie traegt (nicht immer ein Pfad auf der Platte)

  Nachgemessen in der laufenden IDE am 2026-11-14: ein nie gespeichertes Projekt
  (`project1`, ProjectInfoFile = '' und darum kein Projektordner) traegt seine
  Quellen relativ — 'project1.lpr' und 'unit1.pas' — und der Editor derselben
  Einheit ebenso. Die IDE als Prozess arbeitet in einem anderen Ordner
  (/home/muckl), die fertigen Dateien liegen in /home/muckl/tmp. Eine Suche,
  die solche Namen ungeroestet in ihre Dateiliste nimmt, findet nichts und sagt
  nichts davon (der Fund in find_usages: text_match_count 0, waehrend
  project1.lpr:25 den Bezeichner traegt). Die Funktionen hier legen die
  Kandidaten offen, die ein Aufrufer durchprobieren muss — geraten wird hier
  nichts, ob ein Kandidat existiert, entscheidet der Aufrufer. }

{ True, wenn aPath von sich aus ein gangbarer Pfad ist: ein Laufwerk
  ('C:/..' oder 'C:\..') oder ein fuehrendes Trennzeichen ('/..'). } 
function PathIsAbsolute(const aPath: string): Boolean;

{ True, wenn a und b derselbe Trageiname sind — ohne Ordner, Groess/Kleingleich.
  Der Weg, an dem ein offener Editor und ein Projekteintrag einander erkennen. } 
function SameUnitBaseName(const a, b: string): Boolean;

{ Die Kandidaten, unter denen die IDE eine Quelle auf der Platte findet, in
  dieser Reihenfolge (Leerpfade und Dubletten fallen weg, Rueckgabe ist die
  Zahl der Kandidaten in aOut):
  1. aName selbst, wenn er schon ein gangbarer Pfad ist;
  2. geloest gegen aProjectDir — den Ordner der Projektdatei ('' wenn das
     Projekt nie gespeichert war und es deshalb keinen Ordner hat);
  3. geloest gegen den Ordner jedes absoluten Namens aus aKnownNames, der
     denselben Tragenamen traegt wie aName: haelt die IDE ausgerechnet diese
     Datei offen, dann weiss ihr Editor, wo sie liegt (kein Raten);
  4. geloest gegen jeden Ordner aus aExtraDirs — die Ordner, in denen der
     Aufrufer andere Quellen desselben Projekts schon gefunden hat (eine
     Vermutung, aber die naechstliegende);
  5. geloest gegen aCwd — das Arbeitsverzeichnis der IDE, die letzte Vermutung.
  aKnownNames und aExtraDirs duerfen nil sein. } 
function SourceFileCandidates(const aName, aProjectDir: string;
  aKnownNames, aExtraDirs: TStrings; const aCwd: string;
  aOut: TStrings; aWithCwd: Boolean = True): Integer;

{ Von denselben Kandidaten nur die, die es auf der Platte wirklich gibt, in
  derselben Reihenfolge; Rueckgabe ist ihre Zahl.
  Mehr als einer heisst mehrdeutig: derselbe Tragename liegt an zwei Orten. Die
  Reihenfolge ist eine Regel, keine Entscheidung — wer den ersten nimmt, ohne es
  zu sagen, sucht oder benennt moeglichst in der falschen Datei. Darum gibt diese
  Funktion alle her, und der Aufrufer meldet, welchen er benutzt und was sonst
  noch gleich heisst. }
function ExistingSourceFiles(const aName, aProjectDir: string;
  aKnownNames, aExtraDirs: TStrings; const aCwd: string;
  aExisting: TStrings; aWithCwd: Boolean = True): Integer;

const
  { Die Tragenamen, wie die Projektdatei sie schreibt: `IncludeFiles` ist der
    Name dort (902 Tragen im gemessenen Baum), `IncludePath` ist der IDE-Name
    fuer denselben Eintrag (0 Tragen) - beide stehen in der Liste, damit keine
    Projektdatei mit dem einen oder dem anderen Namen ueberrumpelt wird. }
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

{ Das Ziel, auf dem dieses Programm gebaut ist: eine Projektdatei schreibt
  lib/$(TargetCPU)-$(TargetOS), und FPC weiss beides schon beim Bauen. Leer auf
  einem Ziel, das die IDE nicht als Makro-Wert kennt - dann sagt der Grund Bescheid. }


{ Ersetzt $(Name) in aEntry durch die Werte, die der Aufrufer weiss. Ein
  unbekanntes Makro oder ein $( ohne Ende: False, und aWhy nennt das Makro. }

{ Die Werte aller Trage mit diesem Namen, in der Reihenfolge des Textes. Der
  Tragenname muss abgeschlossen sein (Leer, Tab, Umbruch, '/' oder '>'), damit
  ein laengerer Name nicht mitzaehlt. Das Value-Attribut muss innerhalb der
  Trage liegen. }
{ Der rohe Value-Wert von <UnitOutputDirectory>, wie die Projektdatei ihn
  schreibt ('' wenn die Trage fehlt oder leer ist). }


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
    aWhy := 'die Projektdatei nennt keinen Ausgabepfad (UnitOutputDirectory)';
    Exit;
  end;
  if not SubstituteMacros(raw, '', aProjectDir, '', sub, aWhy) then Exit;
  Result := ResolveProjectPathEntry(sub, aProjectDir, aOut, ignored);
  if not Result then
  begin
    aWhy := 'der Ausgabepfad der Projektdatei ist kein Pfad: ' + raw;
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
    { Der geloeste Ausgabepfad gilt fuer das eingebaute Ziel DIESES Programms.
      Ein Projekt von einer anderen Maschine hat diesen Ordner nicht, wohl aber
      den Ordner ihres Ziels an derselben Stelle. Genau ein solcher Ordner wird
      genommen; mehrere bleiben ungeraten und werden spater genannt. }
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
      aWhy := 'Makro $(ProjOutDir) braucht den Text der Projektdatei'
    else
      aWhy := 'Makro $(ProjOutDir) bleibt unbekannt: die Projektdatei nennt '
        + 'keinen Ausgabepfad (UnitOutputDirectory)';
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
    aWhy := 'leerer Suchpfad-Eintrag';
    Exit;
  end;
  { Erst die Makros, dann der Rest: ein $(ProjOutDir) aus der Projektdatei ist
    auf diesem Rechner ein ganz normaler Ordner, und erst danach entscheidet
    sich, ob es ihn hier gibt. }
  if Pos('$(', p) > 0 then
  begin
    { Ein eigener Holder fuer das Ergebnis: dieselbe Variable als Eingang und
      als Ausgabe zu uebergeben macht den Eingang leer, bevor die Makros
      ueberhaupt schauen. } 
    expanded := '';
    if not ExpandProjectPathMacros(p, aProjectText, aBaseDir, aLazarusDir,
      expanded, aWhy) then
    begin
      if aWhy = '' then
        aWhy := 'Makro im Suchpfad bleibt unbekannt: ' + Trim(aEntry);
      Exit;
    end;
    p := expanded;
    if p = '' then
    begin
      aWhy := 'der Suchpfad-Eintrag bleibt nach dem Makro leer: ' + Trim(aEntry);
      Exit;
    end;
  end;
  { Ruckstriche sind in der Projektdatei Trenner, keine Namenszeichen. }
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

{ Trennt einen mit '/' getrennten Pfad in Wurzel und die Stuecke dahinter. Eine
  Wurzel ist hier ein Laufwerkbuchstabe mit ':' (die Schreibweise, die ein
  Windows-Ordner in einer Projektdatei hinterlaesst) oder die '/'-Wurzel. Ohne
  Wurzel (ein relatives Stueck) bleibt aRoot leer. Leere Stuecke fallen weg. }
{ Trennt einen mit '/' getrennten Pfad in Wurzel und die Stuecke dahinter. Eine
  Wurzel ist hier ein Laufwerkbuchstabe mit ':' (die Schreibweise, die ein
  Windows-Ordner in einer Projektdatei hinterlaesst) oder die '/'-Wurzel. Ohne
  Wurzel (ein relatives Stueck) bleibt aRoot leer. Leere Stuecke fallen weg. }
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
    { Ausser der Wurzel nichts gemeinsam: der relative Pfad fuehrt nirgends
      hin. Der absolute bleibt die einzige Form, die etwas hergibt. } 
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

{ Der Tragenname einer Bau-Weise endet am ersten Leer, Tab, Umbruch, '/' oder
  '>' nach '<Item'; nur dasselbe Schluss-Tag schliesst (ein Item1 macht kein
  Item2 auf). Eine selbstschliessende Item-Trage ist vorhanden, bringt aber
  keine eigenen Suchpfade mit: fuer sie gilt, was im Kopf der Datei steht.
  Nennt das Stueck dagegen eine eigene CompilerOptions-Trage, gilt es fuer sich
  allein, und der Kopf der Datei gilt nicht mehr. }
{ Der Tragenname einer Bau-Weise endet am ersten Leer, Tab, Umbruch, '/' oder
  '>' nach '<Item'; nur dasselbe Schluss-Tag schliesst (ein Item1 macht kein
  Item2 auf). Eine selbstschliessende Item-Trage ist vorhanden, bringt aber
  keine eigenen Suchpfade mit: fuer sie gilt, was im Kopf der Datei steht.
  Nennt das Stueck dagegen eine eigene CompilerOptions-Trage, gilt es fuer sich
  allein, und der Kopf der Datei gilt nicht mehr. }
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
    { Der Name OHNE die spitze Klammer: das Schluss-Tag wird daraus
      zusammengesetzt. } 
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
      { Eine Weise mit eigener CompilerOptions-Trage gilt fuer sich allein: die
        IDE uebernimmt ihre Optionen vollstaendig, und was der Kopf der Datei
        sonst suchte, sucht sie nicht mehr (gemessen mit drei Sonden,
        build/probe_r209_ide_modes.log). Ohne eigene Trage gilt der Kopf. } 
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
    { Ein absolut getragener Name ist sein eigener Kandidat — keine weitere
      Loesung, sonst haette 'C:/x/unit1.pas' ploetzlich den Projektordner vor
      dem Laufwerk. }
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

{ Der Wert eines Attributes in einer Trage: `Name="Debug"` und `Active="Release"`
  schreibt die IDE so, ohne HTML-Einheit und ohne Anfuehrungszeichen im Wert. }
end.
