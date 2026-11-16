{ lazagent_mcp – lm.projectsession
  Lesen der Lazarus-Sitzungsdatei (`.lps`): welche Bauweise die Sitzung nennt,
  welche Einheiten sie als Store-Namen fuehrt, was ein Tag-Kopf an Eigenschaften
  traegt, und wann ein Element zur aktiven Sitzung gehoert. Gelesen wird als
  Text: ein zweiter richtiger XML-Parser waer ein zweiter halber Baum im
  Projekt, und die Antworten, die lazagent braucht, stehen in einem Tag-Kopf.
  Seit Runde 246 (Punkt 24: zu große Dateien aufteilen), vorher in lm.roots.
  Ebene 0, headless testbar. }
unit lm.projectsession;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes;

{ Die Bau-Weise, die in einem Projekt ZULETZT eingestellt war - ohne IDE zu
  fragen. Gemessen an 377 echten Projektdateien (/home/muckl/PDC/PDC_src, Log
  build/probe_r209_session.log): keine einzige nennt die eingestellte Weise in
  der Projektdatei selbst (0 von 377 mit `BuildModes Active=`), alle 377
  schreiben `SessionStorage Value="InProjectDir"`, und neben 361 von 377 liegt
  eine `.lps`, die eine Weise nennt - in 225 Faellen eine andere als die
  Standard-Weise der Datei (in der Datei ist es immer das erste Stueck, 377 von
  377). Die IDE stellt genau diese Weise wieder her, wenn sie die Projektdatei
  oeffnet (Log build/probe_r209_lazbuild.log: lazbuild druckt sie zuerst, und
  build/probe_r209_ide_modes.log: die IDE nennt, was die Sitzungsdatei nennt).
  Die Namen der Ablagen stehen in ProjectSessionStorageNames
  (/usr/share/lazarus/4.8.0/components/buildintf/projectintf.pas:282-287):
  `InProjectInfo` = Sitzung in der Projektdatei selbst, `InProjectDir` =
  Sitzungsdatei `.lps` im Projektordner, `InIDEConfig` = Sitzungsdatei in der
  Ablage der IDE, `None` = ueberhaupt keine Sitzung abgelegt. Gemessen an 488
  echten Projektdateien des Lazarus-Baums: 383 `InProjectDir`, 87
  `InIDEConfig`, keine einzige `InProjectInfo` oder `None`; an den 377
  Projektdateien der eigenen Sonde ausschliesslich `InProjectDir`.
  Die Ablage der IDE ist vermessen (Log build/probe_r211_naming.log mit
  `lazbuild --get-build-modes`): ein flacher Ordner
  `<ConfigDir>/projectsessions`, Dateiname genau der Projektname mit `.lps` -
  ein Gross-Buchstabe `.LPS`, ein anderer Name und ein Unterordner werden nicht
  gelesen. Nach dieser Ablage gilt: zwei Projekte mit demselben Namen in
  verschiedenen Ordnern teilen sich EINE Sitzung (gemessen, Log
  build/probe_r211_collide.log) - der Pfad des Projekts steht in der
  Sitzungsdatei nicht, also ist das nicht zu pruefen; die Meldung nennt immer
  die Datei, die gelesen wurde. Eine Projektdatei ohne diesen Vermerk gilt wie
  `InProjectInfo` (DefaultProjectSessionStorage, ebenda Zeile 297). True und
  aModeName, wenn eine Weise genannt ist; aWhere sagt, wo sie gelesen wurde.
  False und aWhere mit dem Grund, wenn keine zu lesen ist - kein Grund zu
  raten, sondern eine Meldung fuer die Leserin. aSessionText (darf nil sein)
  bekommt den rohen Text der Sitzungsdatei, wenn eine gelesen wurde: sie kann
  die Blocke der Bau-Weisen SAMT ihren Suchpfaden selbst tragen - an 13 von 361
  echten Dateien kennt die Projektdatei die eingestellte Weise ueberhaupt nicht,
  die Sitzungsdatei nennt ihren ganzen Block (Log build/probe_r210_session_modes.log).
  Dieselbe Erfahrung gilt in der Ablage der IDE: ihr Block verdraengt den Block
  der Projektdatei - an der lebenden IDE gemessen bm_live_has_other=True gegen
  bm_core_has_other=False (Log build/probe_r211_store_run.log). Eine Sitzung in
  der Projektdatei selbst (`InProjectInfo`) fuellt die Liste nicht: dann liest
  die Projektdatei sich selbst - am vermessenen Bestand traegt keine einzige
  Projektdatei einen solchen Sitzungsanteil. Dafuer nennen 4 von 865 echten
  Dateien das Active-Attribut in ihrer EIGENEN Bau-Weisen-Trage, und keine von
  denen traegt eine Sitzung (Log build/probe_r217_store_paths.log): aWhere nennt
  dann diese Trage beim Namen und nicht eine Sitzung - gewaehlt wird sie von
  lazbuild trotzdem (Fixture /tmp/r217_bm/act mit Active="Beta" in der
  Projekt-Trage druckt --get-build-modes Beta vor Alpha und Gamma).
  aStoreDir (Standard leer) ist die ausdruecklich genannte Ablage der
  IDE-Sitzung (SessionStorage InIDEConfig): die IDE haengt sie an ihren
  --pcp, und die Umgebung kennt lazbuild nicht (Log
  build/probe_r211_naming.log). Wer - Test, Sonde oder spaeter die
  IDE-Ebene - seinen eigenen Ablageordner kennt, reicht ihn hier durch; ohne
  Angabe gilt die Umgebung. }
function ProjectSessionBuildMode(const aProjectFile, aProjectText: string;
  out aModeName, aWhere: string; aSessionText: TStrings = nil;
  const aStoreDir: string = ''): Boolean;
{ Der Ablageordner, den die IDE fuer ihre Sitzungen benutzt, so wie ihn die
  Terminal-CLI nur aus der Umgebung raten kann: LAZARUS_CONFIG_DIR, sonst
  LOCALAPPDATA/lazarus (Windows), sonst HOME/.lazarus, sonst leer. Die IDE
  haengt diese Ablage an ihren --pcp — von aussen ist der nicht zu wissen:
  lazbuild beachtet dafuer keine Umgebungsvariable (Log
  build/probe_r211_naming.log), und die Sonde ueber eine IDE mit --pcp ohne
  Umgebung misst, wie die Lesung daneben greift (Log
  build/probe_r211_nopcp_run.log). Wer seine Ablage kennt — Test, Sonde oder
  die IDE-Ebene —, reicht sie an ReadProjectSearchPaths durch. } 
function IDESessionStoreDir: string;
{ Die Ablage-Regel selbst, ohne Umgebung: ausdrueckliche Vorgabe, sonst
  `aConfigDir` (LAZARUS_CONFIG_DIR), sonst `aLocalAppData` (LOCALAPPDATA, **nur
  auf Windows** — Befund PS-03 in findings_qwen_flash_unsloth_q6), sonst
  `aHome` (HOME) mit '.lazarus', sonst leer. }
function SessionStoreDirFromEnv(const aExplicitDir, aConfigDir,
  aLocalAppData, aHome: string): string;
{ Die Einheits-Dateien, die ein Text nennt, nacktnamig und klein geschrieben:
  die Projektdatei unter <Units>, die Sitzungsdatei ebenfalls (die IDE
  schreibt jeden Dateinamen in jede Sitzung, project.pp:1849 mit
  XMLConfig.SetValue(Path+'Filename/Value',...)). Gemessen an 393 echten
  Sitzungsdateien unter /home/muckl/PDC/PDC_src (Log
  build/probe_r213_signature.log): 393 von 393 nennen Dateinamen, 0 von 393
  nennen in der Sitzung einen Titel - der Titel taugt nicht als Merkmal.
  Gebunden wird an '<Filename', damit ein <UsageFilename> nicht mitzaehlt.
  Rueckstriche gelten als Trenner, weil die IDE auf Windows schreibt. }
function SessionUnitNames(const aText: string; aNames: TStrings): Integer;
{ False, wenn die Sitzungsdatei dasselbe Projekt nennt wie die Projektdatei
  (gemeinsamer Einheits-Name) oder wenn eine von beiden gar keine
  Einheits-Datei nennt - dann ist nichts zu vergleichen und nichts belegt.
  True nur, wenn beide Dateien nennen und kein einziger Name gemeinsam ist;
  aSig nennt dann bis zu drei Sitzungs-Dateien fuer die Meldung. }
function SessionStoreNamesForeignProject(const aProjectText, aSessionText: string;
  out aSig: string): Boolean;
implementation

{ Der Wert eines Attributes in einer Trage. Die IDE schreibt `Name="Debug"` und
  `Active="Release"` — ohne Leerzeichen um das Gleichzeichen, mit doppeltem
  Anfuehrungszeichen. **Nachsichtig seit Runde 266** (Befund PS-05 in
  findings_qwen_flash_unsloth_q6): die enge Fassung las z. B. `Active = "Beta"`
  und `Active='Beta'` nicht und meldete dann, die **Datei** nenne keine
  eingestellte Bau-Weise — eine Aussage ueber den Leser. Das ist gefaehrlich,
  weil lazbuild (lazxml) genau diese Schreibweisen akzeptiert: die Datei nennt
  die Weise, nur der Leser verstand sie nicht. Erlaubt sind jetzt Leerraum um
  das Gleichzeichen, einfache wie doppelte Anfuehrungszeichen und eine andere
  Gross-/Kleinschreibung des Namens; der Name muss weiter an einer Grenze stehen
  (`Value=` trifft nicht `MainValue=`). aOddSpelling sagt, wenn die Trage das
  Attribut nannte, aber kein lesbarer Wert dabei herauskam — die Meldung darf
  dann nicht behaupten, die Datei nenne das nicht. }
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

{ Das Zeichen an der Stelle, #0 ausserhalb — fuer die Grenze nach einem
  Trage-Namen. }
function TextCharAt(const aText: string; aIndex: Integer): Char;
begin
  if (aIndex < 1) or (aIndex > Length(aText)) then Exit(#0);
  Result := aText[aIndex];
end;

{ Die Stelle des `>`, das den Kopf der bei aOpen oeffnenden Trage schliesst. }
function ElementHeadEnd(const aText: string; aOpen: Integer): Integer;
begin
  Result := Pos('>', aText, aOpen + 1);
end;

{ Endet die bei aOpen oeffnende Trage selbstschliessend (`/>`)? }
function SelfClosedElement(const aText: string; aOpen: Integer): Boolean;
var stop: Integer;
begin
  stop := ElementHeadEnd(aText, aOpen);
  Result := (stop > 0) and (TextCharAt(aText, stop - 1) = '/');
end;

{ Steht aPos in einer `ProjectSession`-Trage? Die IDE schreibt ihre Sitzung in
  eine eigene Trage: in der Sitzungsdatei ist es die Wurzel, in der
  Projektdatei (SessionStorage InProjectInfo) ein Unteranteil. Ohne
  Schluss-Trage gilt der Rest der Datei als Sitzung. }
function InsideSessionElement(const aText: string; aPos: Integer): Boolean;
var at, open, close: Integer;
begin
  Result := False;
  at := 1;
  while at <= Length(aText) do
  begin
    { Die Zahl-Form von `Pos` sucht im selben Text ab einer Stelle, ohne den
      Rest zu kopieren (Befund PS-02 in findings_qwen_flash_unsloth_q6): pro
      Fund kopierte die alte Fassung den Rest der Datei und suchte darin. Sie
      laeuft ueber **alle** Sitzungs-Tragen der Datei. Die Funde zaehlen jetzt
      in der ganzen Datei. }
    open := Pos('<ProjectSession', aText, at);
    if open = 0 then Exit;
    if open > aPos then Exit;          { der Fund liegt vor jeder Trage hier }
    { Befund PS-04 in findings_qwen_flash_unsloth_q6: der blosse Teiltext traf
      auch einen Namen wie <ProjectSessionExtra, und eine **selbst
      geschlossene** Trage (`<ProjectSession Items="3" />`, die die IDE schreibt,
      wenn eine Sitzung keine Anteile hat) hat keinen Schluss - die alte Fassung
      erklaerte damit jeden spaeteren Stand in der Datei als Sitzungsanteil.
      Darum: nach dem Namen eine Grenze verlangen, und vor dem Schluss-Suchen
      den Kopf ansehen. }
    case TextCharAt(aText, open + Length('<ProjectSession')) of
      ' ', '/', '>': ;                 { der Trage-Namen endet hier }
    else
      at := open + Length('<ProjectSession');
      Continue;
    end;
    if SelfClosedElement(aText, open) then
    begin
      { eine leere Trage enthaelt nichts — nur die Stelle innerhalb ihres
        Kopfes (zum Beispiel ein Attributwert) liegt in ihr }
      if (aPos >= open) and (aPos <= ElementHeadEnd(aText, open)) then
        Exit(True);
      at := ElementHeadEnd(aText, open) + 1;
      Continue;
    end;
    close := Pos('</ProjectSession>', aText, open);
    if close = 0 then
    begin
      Result := True;                  { offene Trage: Rest gilt als Sitzung }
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

{ Die erste `BuildModes`-Trage, die ein Active-Attribut nennt. In der
  Sitzungsdatei sieht sie so aus: `<BuildModes Active="Release"/>`. Die
  Projektdatei nennt dasselbe Attribut normalerweise NICHT in ihrer eigenen
  Trage - am vermessenen Bestand tun es aber doch 4 von 865 echten Dateien,
  zum Beispiel /usr/share/lazarus/4.8.0/tools/icons_to_html/IconTable.lpi mit
  `BuildModes Count="2" Active="Release"`, und keine einzige der 865 traegt
  eine eigene Sitzung (Log build/probe_r217_store_paths.log). Die Sonde haelt
  so einen Fund fuer eine gelesene Weise; aFromSessionElement sagt, wo er
  wirklich stand. An der Projekt-Trage ist der Fund kein Lesefehler: lazbuild
  waehlt genau diese Weise zuerst (Fixture /tmp/r217_bm/act mit Active="Beta"
  in der Projekt-Trage und ohne jede Sitzung - --get-build-modes druckt Beta
  vor Alpha und Gamma). Was eine andere Quelle ist, muss aber anders gemeldet
  werden: eine Sitzung, die gar nicht da ist, darf nicht als Quelle stehen. } 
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
    { Wieder die Zahl-Form von `Pos`: kein kopierter Rest, keine Kopie pro
      Runde (Befund PS-02). Die Funde zaehlen in der ganzen Datei. }
    at := Pos('<BuildModes', aText, start);
    if at = 0 then Exit;
    { stop ist die Stelle des `>` in der ganzen Datei; die Trage ist
      `stop - at + 1` Zeichen lang. }
    stop := Pos('>', aText, at);
    if stop = 0 then Exit;
    head := Copy(aText, at, stop - at + 1);
    aModeName := Trim(AttrOfTagHeadInfo(head, 'Active', odd));
    if odd then aOddAttr := True;   { Befund PS-05: Trage genannt, Wert unlesbar }
    if aModeName <> '' then
    begin
      Result := True;
      aFromSessionElement := InsideSessionElement(aText, at);
      Exit;
    end;
    start := at + Length('<BuildModes');   { weiter hinter dem Namen }
  end;
end;

{ Der Ordner, in dem die Lazarus-IDE ihre Sitzungen ablegt; darunter liegt der
  Unterordner 'projectsessions'. Bewusst OHNE LCL gesucht (GetAppConfigDir ist
  der Weg der IDE, aber die Terminal-CLI bindet kein LCL ein): gemessene Vorgabe
  ist ~/.lazarus - lazbuild ohne --pcp liest und schreibt genau dort (Log
  build/probe_r211_naming.log). Leer, wenn die Umgebung nichts hergibt. Bei
  Lazarus selbst haengt diese Ablage von --pcp ab; eine Umgebungsvariable dafuer
  beachtet lazbuild nicht (ebenda gemessen), die IDE setzte sie in allen
  bisherigen Laeufen zusammen mit --pcp.
  WARNUNG beim Aendern: Pascal vergleicht Namen gross/klein-los. Ein lokales
  'storeDir' in einer aufrufenden Routine verdeckt diese Funktion still und
  stillschweigend - der Aufruf wird zur Selbstzuweisung an einen leeren
  lokalen Wert, ohne dass der Compiler auch nur eine Meldung zeigt. Genau so
  war der erste Stand dieser Runde falsch; das Gegenstueck heisst darum
  'cfgDir'. } 
function SessionStoreDirFromEnv(const aExplicitDir, aConfigDir,
  aLocalAppData, aHome: string): string;
var d: string;
begin
  d := Trim(aExplicitDir);
  if d <> '' then Exit(d);
  d := Trim(aConfigDir);
  if d <> '' then Exit(d);
  { Befund PS-03 in findings_qwen_flash_unsloth_q6: `LOCALAPPDATA` fragte die
    Funktion **ohne Plattformpruefung** ab. Auf Linux existiert die Variable in
    echten Umgebungen (Wein-Laeufe, Misch-Container, CI-Vorlagen, die
    Windows-Werkzeuge mit derselben Umgebung starten). Dann sucht die Funktion
    in <LOCALAPPDATA>/lazarus, findet dort nichts und meldt
    'gelesen wird die Vorgabe der Umgebung' mit einem Pfad, der nie die Vorgabe
    der Umgebung war - die Suche faellt auf 'was alle Weisen zusammen nennen'
    zurueck (src/core/lm.projectscan.pas), also auf mehr freigegebene Ordner,
    als die IDE freigaebe. }
  {$IFDEF WINDOWS}
  d := Trim(aLocalAppData);
  if d <> '' then Exit(IncludeTrailingPathDelimiter(d) + 'lazarus');
  {$ENDIF}
  d := Trim(aHome);
  if d <> '' then Exit(IncludeTrailingPathDelimiter(d) + '.lazarus');
  Result := '';
end;

{ Dieselbe Regel, nur aus der Umgebung geholt. Die Regel selbst steht in der
  reinen Funktion oben: FPC 3.2.2 hat keinen zuverlaessigen Umgebungs-Setter im
  Prozess (Runde 211, Log build/probe_r211_store.nolog.sh), darum muss eine
  Pruefung die vier Werte durchgeben koennen, statt die Umgebung zu verbiegen. }
function StoreDir(const aExplicitDir: string): string;
begin
  Result := SessionStoreDirFromEnv(aExplicitDir,
    GetEnvironmentVariable('LAZARUS_CONFIG_DIR'),
    GetEnvironmentVariable('LOCALAPPDATA'),
    GetEnvironmentVariable('HOME'));
end;

{ Die Umgebungsvorgabe nach aussen: dieselbe Regel, die StoreDir intern
  benutzt, nur ohne ausdriueckliche Vorgabe. } 
{ Die Umgebungsvorgabe nach aussen: dieselbe Regel, die StoreDir intern
  benutzt, nur ohne ausdriueckliche Vorgabe. } 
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
    { Befund PS-02 in findings_qwen_flash_unsloth_q6: pro Fund wurden hier
      **zwei** Kopien des Resttextes gebaut (:267 und :270 der alten Fassung).
      Am vermessenen Bestand (Kopftext :86-89, 393 echte Sitzungsdateien) nennen
      alle Dateinamen, grosse Projekte mehrere Hundert bis Tausend — die
      Funktion skalierte damit mit Trefferzahl mal Dateigroesse, und
      `SessionStoreNamesForeignProject` ruft sie zweimal pro Pruefung,
      `ProjectSessionBuildMode` diese Pruefung fuer jede Datei der IDE-Ablage
      beim ersten Projektoeffnen. Jetzt sucht `Pos` mit Zahl im selben Text;
      alle Stellen zaehlen in der ganzen Datei. }
    p := Pos('<Filename', aText, i);
    if p = 0 then Break;
    base := p + 1;                     { wie damals `Copy(rest, p + 1, …)`:
                                         hinter dem '<' des Tragen-Namens }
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
        { uebrig bleibt die nackte Datei: die echten Sitzungsdateien nennen
  Windows-Pfade (Log build/probe_r213_abs.log), und FPCs ExtractFileName
  zerlegt auch auf Linux am Ruckstrich - an der Sonde gemessen: 
  ExtractFileName('src\EIGEN1.Pas') = 'EIGEN1.Pas' (Log
  build/probe_r213_exfn.log). Eine eigene Umwandlung der Ruckstriche waere
  toter Ballast. } 
        nm := ExtractFileName(val);
        if nm <> '' then
        begin
          aNames.Add(LowerCase(nm));
          Inc(Result);
        end;
      end;
    end;
    i := p + Length('<Filename');     { hinter dem Namen der Trage weiter }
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
  { Beide Nachschlage-Listen sind sortiert: `IndexOf` sucht dann binar statt
    Zeile fuer Zeile. Ohne das ware die Zahl der Vergleiche Sitzungs-Namen mal
    Projekt-Namen plus Sitzungs-Namen mal Sitzungs-Namen — bei einem grossen
    Projekt (die IDE-Ablage haelt leicht mehrere Tausend Namen) genau die
    quadratische Form, die Befund PS-02 fuer die Suche anprangert. }
  seen.Sorted := True;
  projSorted.Sorted := True;
  try
    SessionUnitNames(aProjectText, projV);
    SessionUnitNames(aSessionText, sessV);
    projSorted.Assign(projV);
    if (projV.Count = 0) or (sessV.Count = 0) then Exit;
    { Befund PS-01 in findings_qwen_flash_unsloth_q6: die alte Antwort
      'nicht fremd' gab schon **ein** zusammenfallender Nacktnamen. Die Ablage
      schluesselt aber nach dem Projektnamen
      (`<ConfigDir>/projectsessions/<Projektname>.lps`, unten in
      `ProjectSessionBuildMode`), und zwei Projekte gleichen Namens haben
      typisch gleich heissende Einheiten — `projekt1.lpr`, `unit1.pas` und
      `main.pas` schreibt die IDE beim Anlegen selbst. Genau der Fall, den der
      Kommentar als Anlass nannte (zwei Projekte, gleicher Name, anderer Ordner),
      liess die Pruefung also durch: ueber `ReadProjectSearchPaths`
      (src/core/lm.projectscan.pas) waren damit Suchpfade eines fremden Baums
      geteilt. Der Projektpfad steht in der Sitzungsdatei nicht, ganz pruefen ist
      unmoeglich — aber die Antwort 'fremd' darf nicht schon bei einem einzigen
      Zufallstreffer zurueckgenommen werden. }
    shared := 0;
    sharedSource := 0;
    for j := 0 to sessV.Count - 1 do
    begin
      if seen.IndexOf(sessV[j]) >= 0 then Continue;   { jeder Name nur einmal }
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
    { Zwei Zeichen nennen dieselbe Quelle: eine gemeinsame **Projektquell-**
      datei (`.lpr`, `.lpk`, `.lpi` — die nennt eine Sitzung nur, wenn sie
      dasselbe Projekt offen hatte) oder ein deutlicher Anteil gemeinsamer
      Namen (mindestens ein Viertel der Sitzungs-Namen). }
    if sharedSource > 0 then Exit;
    if (shared > 0) and (shared * 4 >= sessV.Count) then Exit;
    Result := True;
    { Die Meldung nennt die Zahlen: wie viele Dateien die Sitzung nennt, wie
      viele davon dieses Projekt kennt, und ein paar Namen als Beleg. }
    aSig := IntToStr(sessV.Count) + ' genannt, ' + IntToStr(shared) +
      ' aus diesem Projekt: ';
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
      aWhere := 'die Ablage der IDE ist nicht zu bestimmen: weder '
        + 'LAZARUS_CONFIG_DIR noch HOME (oder LOCALAPPDATA auf Windows) ist '
        + 'genannt, SessionStorage ' + storage;
      Exit;
    end;
    fromStore := True;
    sessFile := IncludeTrailingPathDelimiter(
      IncludeTrailingPathDelimiter(cfgDir) + 'projectsessions') +
      ChangeFileExt(ExtractFileName(aProjectFile), '.lps');
  end
  else if CompareText(storage, 'None') = 0 then
  begin
    aWhere := 'SessionStorage None: die Projektdatei legt ueberhaupt keine '
      + 'Sitzung ab, die eingestellte Bau-Weise ist nirgends zu lesen';
    Exit;
  end
  else
  begin
    aWhere := 'SessionStorage ' + storage +
      ' legt die Sitzung nicht in den Projektordner';
    Exit;
  end;
  if sessFile = '' then
  begin
    if ActiveModeOfSessionText(aProjectText, aModeName, fromSession,
      modeOdd) then
    begin
      { Zwei Grundlagen, gemessen an 18 echten Dateien ohne SessionStorage-
        Vermerk: 4 davon nennen Active in ihrer EIGENEN Bau-Weisen-Trage, eine
        einzige Sitzung in der Projektdatei findet der Bestand nicht (Log
        build/probe_r217_store_paths.log). } 
      if fromSession then
        aWhere := 'Sitzung in der Projektdatei selbst'
      else
        aWhere := 'Bau-Weisen-Trage der Projektdatei selbst (keine eigene '
          + 'Sitzung darin)';
      Result := True;
    end
    else
    begin
      aWhere := 'die Projektdatei selbst nennt keine eingestellte Bau-Weise' +
        ' (SessionStorage InProjectInfo)';
      if modeOdd then
        { Befund PS-05 in findings_qwen_flash_unsloth_q6: ohne diesen Zusatz
          waere die Aussage ueber die Datei eine Aussage ueber den Leser. }
        aWhere := aWhere + ' - die Bau-Weisen-Trage nannte `Active`, aber nicht'
          + ' in einer Schreibweise, die diese Lesung versteht';
      if storageOdd then
        aWhere := aWhere + '; dasselbe gilt fuer den Wert der'
          + ' SessionStorage-Trage';
    end;
    Exit;
  end;
  if not FileExists(sessFile) then
  begin
    if fromStore then
    begin
      if Trim(aStoreDir) <> '' then
        aWhere := 'keine IDE-Sitzungsdatei ' + sessFile
          + ' - die vorgelegte Ablage ist durchsucht'
      else
        aWhere := 'keine IDE-Sitzungsdatei ' + sessFile + ' - die Ablage folgt '
          + 'dem --pcp der IDE, gelesen wird die Vorgabe der Umgebung';
    end
    else
      aWhere := 'keine Sitzungsdatei ' + ExtractFileName(sessFile) +
        ' im Projektordner';
    Exit;
  end;
  sess := TStringList.Create;
  try
    try
      sess.LoadFromFile(sessFile);
    except
      on E: Exception do
      begin
        aWhere := 'Sitzungsdatei ' + ExtractFileName(sessFile) +
          ' nicht lesbar (' + E.Message + ')';
        Exit;
      end;
    end;
    if fromStore and SessionStoreNamesForeignProject(aProjectText, sess.Text,
      storeSig) then
    begin
      { Die Ablage schluesselt nur nach dem Projektnamen: zwei Projekte
        gleichen Namens teilen sich eine Datei. Eine Sitzung, die von ihren
        Einheiten kaum eine dieses Projekts nennt und keine gemeinsame
        Projektquelldatei (.lpr, .lpk, .lpi), gehoert zu einem anderen - und
        ihre Blocke wuerden Ordner freigeben, die dieses Projekt nie sucht
        (Befund PS-01 in findings_qwen_flash_unsloth_q6). } 
      aWhere := 'die IDE-Sitzungsdatei ' + sessFile + ' nennt zu wenig '
        + 'Einheits-Dateien dieses Projekts (' + storeSig + ') und keine '
        + 'gemeinsame Projektquelldatei - sie '
        + 'stammt offenbar von einem anderen Projekt gleichen Namens: die '
        + 'Ablage schluesselt nur nach dem Projektnamen';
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
        aWhere := 'IDE-Sitzungsdatei ' + sessFile
      else
        aWhere := 'Sitzungsdatei ' + ExtractFileName(sessFile);
      Result := True;
    end
    else
    begin
      val := 'Sitzungsdatei ' + ExtractFileName(sessFile) +
        ' nennt keine eingestellte Bau-Weise';
      if fromStore then
        val := 'IDE-Sitzungsdatei ' + sessFile +
          ' nennt keine eingestellte Bau-Weise';
      if modeOdd then
        { Befund PS-05 in findings_qwen_flash_unsloth_q6: die Datei nannte die
          Weise, nur die Lesung verstand ihre Schreibweise nicht — ohne diesen
          Zusatz behauptet die Meldung das Falsche. }
        val := val + ' - sie nannte `Active`, aber nicht in einer Schreibweise,'
          + ' die diese Lesung versteht';
      aWhere := val;
      aModeName := '';
    end;
  finally
    sess.Free;
  end;
end;

{ Liegt ein Ordner in einem anderen? Ohne Trenner verglichen, waehre
  '/projekt' ein Innen von '/projekt2' - ein falsch freigegebener Ordner ist
  genau der Fall, den die Wurzel-Pruefung verhindern soll. }
end.
