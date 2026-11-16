unit lm.projops;
{$mode objfpc}{$H+}
{
   Ebene 3 - nur in der IDE baubar.

   Diese Einheit geht an die Projektobjekte der IDE heran (unit `Project`,
   `ProjectDefs` aus ide/packages/ideproject). Das sind keine zugesagten
   Paket-Schnittstellen, deshalb ist dieser Teil mit LM_HAS_IDEPROJECT
   geschuetzt: das .lpk setzt den Schalter und sucht die fertigen .ppu der
   Installation ueber Makros; ohne Schalter baut die Einheit weiter und sagt
   absage statt zu fehlen. So bleibt das Paket auf jeder Installation baubar.

   Warum es sie braucht: ein nie gespeichertes Projekt hat keine Projektdatei,
   und seine Einheiten laufen unter nackten Namen (unit1.pas). Jede IDE-eigene
   "Speichern"-Strasse oeffnet dann einen Speichern-unter-Dialog - gemessen am
   Fenster "Projekt project1 speichern" mit der Endung .lpi, das ein
   DoSaveEditorFile in so einem Projekt geoeffnet hat. Ein Agent kann den
   Dialog nicht beantworten, also bleibt der Aufruf stehen und die IDE wartet.
   Der Weg hier fuehrt an dem Dialog vorbei: erst der Text der Einheiten auf
   die Platte, dann dieselben Einheiten auf einen echten Pfad umhaengen, dann
   die Projektdatei schreiben. }

interface

uses
  Classes;

{ Macht aus dem aktiven (nie gespeicherten) Projekt ein echtes Projekt unter
  aDir/aBaseName.lpi. aWritten bekommt die Dateien, die dabei entstanden sind.
  Der Rueckgabewert ist '' bei Erfolg, sonst ein Grund, warum nichts geaendert
  wurde oder ab welchem Punkt abgebrochen werden musste. }
function LMProjectSaveAs(const aDir, aBaseName: string;
  aWritten: TStrings; out aNote: string): string;

implementation

uses
  SysUtils, LazFileUtils, lm.ideapi
  {$IFDEF LM_HAS_IDEPROJECT}
  , System.UITypes, LCLType, LazIDEIntf, LazLoggerBase, IDEIntf, CodeCache,
    CodeToolManager, Project, ProjectDefs
  {$ENDIF}
  ;

{$IFDEF LM_HAS_IDEPROJECT}
function WriteTextFile(const aPath, aText: string): Boolean;
var
  s: TFileStream;
begin
  Result := False;
  try
    s := TFileStream.Create(aPath, fmCreate);
    try
      if aText <> '' then
        s.WriteBuffer(aText[1], Length(aText));
      Result := True;
    finally
      s.Free;
    end;
  except
    Result := False;
  end;
end;

function LMProjectSaveAs(const aDir, aBaseName: string;
  aWritten: TStrings; out aNote: string): string;
var
  prj: TProject;
  ui: TUnitInfo;
  cb, nb, res: TCodeBuffer;
  oldnames: TStringList;
  i: Integer;
  dir, lpi, tgt, nm: string;
  j: Integer;
  mr: TModalResult;
begin
  Result := '';
  aNote := '';
  if aWritten = nil then
    Exit('internal error: the caller must hand over a list for the written files');
  aWritten.Clear;
  if (LazarusIDE = nil) or (LazarusIDE.ActiveProject = nil) then
    Exit('refused: the IDE has no active project that could get a file');
  if not (LazarusIDE.ActiveProject is TProject) then
    Exit('refused: the active project is not of the IDE project type; nothing was changed');
  if (aDir = '') or (aBaseName = '') then
    Exit('refused: both parts are needed - dir is the target folder, base is the '
      + 'project file name without .lpi');
  dir := IncludeTrailingPathDelimiter(CleanAndExpandFilename(aDir));
  if not DirectoryExists(dir) then
    if not ForceDirectories(dir) then
      Exit('refused: the folder could not be created: ' + dir);
  lpi := dir + aBaseName + '.lpi';
  if FileExists(lpi) then
    Exit('refused: ' + lpi + ' already exists - choose another base, nothing was changed');

  prj := TProject(LazarusIDE.ActiveProject);
  oldnames := TStringList.Create;

  { Schritt 1: was die IDE nur im Kopf hat, kommt erst auf die Platte und
    bekommt dann einen echten Pfad. Den virtuellen Puffer umbenennen moegte
    man gern, aber das hat hier schon mit einem Zugriffsfehler geblutet: die
    Bestandsliste der CodeTools findet einen nackten Namen nicht wieder
    (TCodeCache.OnBufferSetFileName ruehrt Find(nil) durch, und genau dort
    steht die Assertio TNameToItemTree.Find(Nil) 10028). Also lädt man die
    gerade geschriebene Datei als echten Puffer und haengt die Baustein-
    einheit darauf um. }
  for i := 0 to prj.UnitCount - 1 do
  begin
    ui := prj.Units[i];
    if (ui = nil) or (not ui.IsPartOfProject) then Continue;
    if not ui.IsVirtual then Continue;
    cb := ui.Source;
    if cb = nil then
      Exit('refused: the unit ' + ui.Filename + ' carries no text in the IDE; '
        + 'nothing was changed beyond the files already written');
    tgt := dir + ExtractFileName(ui.Filename);
    if not WriteTextFile(tgt, cb.Source) then
      Exit('refused: the text of ' + ui.Filename + ' could not be written to '
        + tgt + '; the rest was left as it was');
    aWritten.Add(tgt);
    oldnames.Add(cb.Filename);
    nb := CodeToolBoss.LoadFile(tgt, False, False);
    if nb = nil then
      Exit('refused: the IDE could not take ' + tgt + ' into its source list; '
        + 'the files are written, but the project is still without a file');
    ui.Source := nb;
    DebugLn(['lm.projops: unit ', ui.Filename, ' nach ', tgt,
      ' geschrieben und auf den echten Puffer umgehaengt']);
    { Die Bausteine eines Formulars wohnen im Ressourcen-Puffer derselben
      Einheit; ohne sie baut das Projekt kein Formular. Der Ressourcen-Puffer
      wird nicht umgehaengt - ein Formular ohne seine .lfm-Quelle ist nicht
      vollstaendig, also bleibt er, wo er ist, und die Datei dazu liegt jetzt
      daneben. }
    res := prj.GetResourceFile(ui, 1);
    if (res <> nil) and (res.Source <> '') then
    begin
      nm := ChangeFileExt(tgt, '.lfm');
      if WriteTextFile(nm, res.Source) then
        aWritten.Add(nm);
    end;
  end;

  { Schritt 2: die Projektdatei. Die Methode selbst ist in TProject nicht
    oeffentlich; die Eigenschaft der Elternklasse (TLazProject.ProjectInfoFile,
    components/buildintf/projectintf.pas:608) fuehrt virtual trotzdem hinein. }
  prj.ProjectInfoFile := lpi;
  mr := prj.WriteProject([pwfIgnoreModified], '', nil);
  DebugLn(['lm.projops: WriteProject Antwort ', IntToStr(Ord(mr))]);
  if mr <> mrOK then
  begin
    Result := 'the unit files were written, but the IDE would not write ' + lpi +
      ' (it answered with code ' + IntToStr(Ord(mr)) + ') - the project is still '
      + 'half virtual, finish it in the IDE with File > Save As';
    oldnames.Free;
    Exit;
  end;

  { Ohne diesen Schritt bleibt die eigentliche Falle stehen: der Editor zeigt
    weiter die alte virtuelle Datei, das Projekt benutzt jetzt die auf der
    Platte. Wer dann in diesen Editor schreibt, schreibt am Projekt vorbei.
    Also den alten Editor zumachen - sein Text steht gerade erst auf der
    Platte, es geht nichts verloren - und die echte Datei wieder aufmachen. }
  for i := 0 to oldnames.Count - 1 do
  begin
    { Nach dem Namen schliessen kann man hier nicht: die IDE vergleicht den
     namen den sie selbst fuehrt, und der war bisher nackig. Also die Stelle
     des Editors nachschlagen und sie schliessen. }
    j := IdeApi.EditorIndexOfFile(oldnames[i]);
    if j >= 0 then
    begin
      nm := IdeApi.EditorCloseAt(j);
      if nm <> '' then
      begin
        aNote += ' ' + nm + ' The project now works with ' + dir + ', so close '
          + 'that editor in the IDE before you use the old name again.';
        Continue;
      end;
    end;
    nm := IdeApi.OpenFile(dir + ExtractFileName(oldnames[i]), 0);
    if nm <> '' then
      aNote += ' ' + nm;
  end;
  aNote := 'project file is now ' + lpi + '. Every unit of this project has a '
    + 'real path, so reading, searching, editing and renaming no longer depends '
    + 'on guessing which folder a bare name means.' + aNote;
  oldnames.Free;
end;
{$ELSE}
{ Ohne die IDE-internen Projektobjekte fehlt jedes Mittel, einem Projekt ohne
  Plattendatei einen Ordner zu geben, ohne den Speichern-unter-Dialog zu
  oeffnen. Dann ist die Absage ehrlicher als ein halber Versuch. }
function LMProjectSaveAs(const aDir, aBaseName: string;
  aWritten: TStrings; out aNote: string): string;
begin
  aNote := '';
  if aWritten <> nil then
    aWritten.Clear;
  Result := 'refused: this lazagent_mcp was built without the IDE''s own project '
    + 'units (the switch LM_HAS_IDEPROJECT is off), so it cannot give a project '
    + 'that has no file on the disk a folder without the save-as dialog. A normal '
    + 'Lazarus installation ships those units - the search paths in '
    + 'lazagent_mcp.lpk take them from $(LazarusDir)/ide/packages/ideproject - '
    + 'or use File > Save As in the IDE.';
end;
{$ENDIF}

end.
