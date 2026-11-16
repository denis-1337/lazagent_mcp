{
  lazagent_mcp - IDE-Adapter (Ebene 3)

  Kapselt ALLE Lazarus-IDE-Aufrufe. Keine andere Unit aus Ebene 4/5 darf
  direkt IDEIntf/BuildIntf-Units verwenden. Erleichtert Anpassungen bei
  Lazarus-Versionswechsel und ermoeglicht Headless-Tests der Tool-Ebene.

  Nur Main-Thread-Zugriff (IDE ist single-threaded).

  Lizenz: LGPL v2.1+ mit FPC/Lazarus Linking Exception (siehe docs/LICENSE)
}
unit lm.ideapi;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, StrUtils, Controls, Forms, fpjson,
  LCLType, LCLVersion, LazIDEIntf, ProjectIntf, CompOptsIntf, MacroIntf,
  SrcEditorIntf, IDEMsgIntf,
  IDEExternToolIntf, IDECommands, LazDebuggerIntfBaseTypes,
  LazLoggerBase, LazFileUtils,
  CodeToolManager, CodeCache,
  lm.roots, lm.projectpaths;


type
  { Duenner Adapter ueber die IDE; alle Methoden sind sicher gegen
    "IDE noch nicht bereit" (LazarusIDE = nil). }
  TLMIdeApi = class
  private
    FOpenAddedToProject: Boolean;
    function GetOpenAddedToProject: Boolean; inline;
    procedure CollectMessages(AMessages: TJSONArray;
      out AErrorCount, AWarnCount: Integer;
      AMinUrgency: TMessageLineUrgency);
  public
    function Available: Boolean;
    { Ein Projekt muss nicht gespeichert sein, aber eines muss offen sein,
      sonst sind Name, Einheiten und Suchpfade leer - und die Antwort darf dann
      nicht nach einem nie gespeicherten Projekt klingen. }
    function HasActiveProject: Boolean;
    function IdeVersion: string;
    function ActiveProjectName: string;
    function ActiveProjectFile: string;
    function ActiveProjectUnitCount: Integer;
    function ActiveProjectUnitName(AIndex: Integer): string;
    function ActiveProjectUnitIsMain(AIndex: Integer): Boolean;
    { True, wenn die Datei im Projekt als Teil des Projekts gefuehrt wird. }
    function ActiveProjectUnitIsPart(AIndex: Integer): Boolean;
    { Der Suchpfad-String, wie die Projektdatei ihn haelt (';' getrennt);
      '' ohne Projekt. Zerlegt wird in lm.projectpaths.SplitProjectPathList. }
    { Ordner des offenen Projekts (der Ordner der .lpi); '' ohne Projekt. }
    function ActiveProjectFolder: string;
    { Die im Projekt eingetragenen Suchpfade (-Fu, -Fi, Quelltextpfade),
      Makro und relativ zum Projektordner aufgeloest. aPaths bekommt nur
      vorhandene Ordner; aSkipped jeden Eintrag, der nicht existiert, als
      'roh -> aufgeloest'. Rueckgabe = Anzahl der Ordner in aPaths.
      Ordner abhaengiger Pakete kommen hier nicht vor: gelesen werden nur
      die Eintraege des Projekts selbst. }
    function ProjectSearchPaths(aPaths: TStrings; aSkipped: TStrings): Integer;
    { Der Name der Bau-Weise, die die IDE gerade einstellt ('' wenn kein
      Projekt offen ist oder die IDE keinen Namen nennt). Die IDE haelt die
      eingestellte Weise privat; ihre Makro-Maschine kennt sie als
      $(BuildMode) (registriert in ide/buildmanager.pas:463 und :560). }
    function ActiveBuildModeName: string;
    { Der Ordner, den die IDE als ihre HAUPTABLAGE benutzt: er kommt von ihrem
      --pcp-Schalter, nicht aus der Umgebung. Die Terminal-CLI kann ihn nie
      kennen; die IDE kann ihn dem Kern vorlegen. leer, wenn die IDE nicht
      bereit ist. } 
    function PrimaryConfigDir: string;
    { Das Arbeitsverzeichnis des IDE-Prozesses. Die letzte Vermutung fuer einen
      relativen Tragenamen: nachgemessen am 2026-11-14 laeuft die IDE als
      /home/muckl/.lazarus/bin/lazarus mit cwd /home/muckl, waehrend ein dort
      nie gespeichertes Projekt seine Quellen relativ zu dem Ordner traegt, in
      dem es haette gespeichert werden sollen (/home/muckl/tmp). }
    function WorkingDir: string;
    { Die offenen Dateien, die sich die IDE gemerkt hat (ihre Sitzungsliste) —
      immer absolute Pfade, auch wenn das Projekt nie gespeichert war und die
      Editoren selbst nur relative Namen tragen. Darleihen kann man sich daraus
      nur den Ordner; geprueft wird wie bei jedem Kandidaten mit FileExists. }
    function RecentOpenFileNames(aList: TStrings): Integer;
    { True, wenn der letzte OpenFile-Aufruf die Datei als Einheit ins aktive
      Projekt eingetragen hat - die Antwort des Werkzeugs nennt das. }
    property OpenedFileWasAddedToProject: Boolean read GetOpenAddedToProject;
    { Editor }
    function EditorCount: Integer;
    function EditorFileName(AIndex: Integer): string;
    function EditorCaretLine(AIndex: Integer): Integer;

  { Den Cursor in einer offenen Datei auf eine Zeile setzen und die Datei zum
    angesprochenen Editor machen: die IDE laeuft bis dorthin, wo ihr eigener
    Cursor steht, und ein Werkzeuganruf bringt den Fokus nicht von selbst mit. }
  function EditorPlaceCaret(const AFileName: string; ALine: Integer): string; { -1 }
    function EditorText(AIndex: Integer): string;
    function EditorSetText(AIndex: Integer; const AText: string): string;
    function EditorEditText(AIndex: Integer; const AOld, ANew: string;
      AReplaceAll: Boolean): string; { '' ok }
    function EditorModified(AIndex: Integer): Boolean;
    function EditorSave(AIndex: Integer): string;
    { Speichert genau diese eine Datei. DoSaveAll wirft immer alle Editoren
      auf die Platte und ueberrascht damit halbfertige Arbeit des Nutzers. }
    function EditorCloseAt(AIndex: Integer): string;
    { Schliesst den Editor an dieser Stelle ohne Rueckfrage und ohne zu
      speichern. Nur fuer den Fall, dass sein Text gerade erst auf der Platte
      liegt - sonst waere Arbeit weg. }
    function EditorSaveOne(const AFileName: string): string;
    { True wenn das aktive Projekt keine Datei auf der Platte hat (nie
      gespeichert). Dann oeffnet jedes Speichern in der IDE eine Rueckfrage. }
    function ProjectIsVirtual: Boolean;
    { Grund, warum ein Werkzeug etwas nicht darf, wenn das offene Projekt keine
      Plattendatei hat: jede IDE-eigene Speicherstrasse oeffnet dann einen
      Speichern-unter-Dialog. '' heisst: es geht. }
    function VirtualProjectWorkNote: string;
    { Ein Haltepunkt in einer Datei, die das offene Projekt nicht baut, feuert
      nie - der Debugger der IDE findet den Herkunftscode sonst nicht. Das sieht
      aus wie ein Defekt des Werkzeugs, ist aber die fragwuerdigste Art, wie ein
      agentischer Lauf stillscheitern kann. '' heisst: die Datei gehoert zum
      Projekt; sonst der Hinweis, was die IDE stattdessen kennt. }
    function BreakpointFileNote(const AFileName: string): string;
    { Dasselbe, aber mit den Editoren, die gerade eigene Arbeit halten. }
    function UnsavableWorkNote: string;
    function EditorIndexOfFile(const AFileName: string): Integer; { -1 }
    { Index des offenen Editors, der dieselbe Datei haelt wie ein Name, so wie
      die IDE oder der Nutzer sie nennt: erst der ganze Name, dann - wenn der
      gesuchte Name keinen Ordner nennt - der Tragename allein. Ein nie
      gespeichertes Projekt traegt 'unit1.pas' relativ, der Editor derselben
      Datei heisst genauso; ein absolut getragener Name findet die relativ
      getragene Editor-Datei damit trotzdem. -1 ohne Treffer. Nur zum Lesen
      (Suche, Meldung) - zum Schreiben gehoert der exakte EditorIndexOfFile. }
    function EditorIndexOfSourceName(const AFileName: string): Integer;
    { Wie viele offene Editoren denselben Tragamen haben, und welche: eine
      Mehrzahl heisst, dass ein nackter Name keine Entscheidung ist. }
    function EditorBaseNameCandidates(const AFileName: string;
      aOut: TStrings): Integer;
    { Der Editor, der dieselbe Datei traegt, auch wenn die IDE sie unter einem
      nackten Namen fuehrt (nie gespeichertes Projekt). Aufloesung ueber
      ExistingSourceFiles, zwei Tragenamen in verschiedenen Ordnern treffen
      sich hier nicht. } 
    function EditorIndexOfSameFile(const AFileName: string): Integer; { -1 }
    { Schreibt AText in die Datei, wenn dafuer ein Editor offen ist: der
      Text kommt in den Editor-Puffer, der CodeTools-Puffer wird aktualisiert
      und genau diese Datei wird ueber die IDE gespeichert. Rueckgabe True =
      erledigt. False = kein offener Editor (oder die IDE konnte nicht
      speichern) -> der Aufrufer schreibt selbst auf die Platte. Ohne diesen
      Weg sieht die IDE einen fremden Schreibvorgang auf einer offenen Datei
      und fragt modal, ob neu geladen werden soll. }
    function WriteFileThroughEditor(const AFileName: string;
      const AText: string): Boolean;
    { Zahl der offenen Editoren, deren CodeTools-Puffer die Datei auf der
      Platte als fremd geaendert ansieht — genau das sieht die IDE beim
      Nachschauen, und daraus entsteht die Rueckfrage. }
    function OpenEditorsChangedOnDiskCount: Integer;
    { Der Code-Puffer, den die IDE fuer eine Datei kennt (auch ohne offenen
      Editor), oder nil. }
    function CodeBufferForFile(const AFileName: string): TCodeBuffer;
    function CodeBufferExistsForFile(const AFileName: string): Boolean;
    { True, wenn die IDE ihre Pufferfassung fuer die Datei als veraltet auf der
      Platte sieht - genau das fuehrt bei ihr zur Rueckfrage. }
    function CodeBufferOnDiskIsStale(const AFileName: string): Boolean;
    { Hat der Puffer eigene ungespeicherte Aenderungen? Die bleiben stehen. }
    function CodeBufferIsModified(const AFileName: string): Boolean;
    { Holt die Plattenfassung in den Puffer der IDE. Ein Puffer mit eigenen
      ungespeicherten Aenderungen bleibt unberuehrt. }
    function RefreshCodeBufferFromDisk(const AFileName: string): Boolean;
    function ForceRefreshCodeBufferFromDisk(const AFileName: string): Boolean;
    { Der Text, den die IDE in ihrem Puffer fuer die Datei haelt (leer, wenn
      sie keinen Puffer kennt). }
    function CodeBufferText(const AFileName: string): string;
    { Zahl der Projektquellen, deren Puffer die IDE als auf der Platte
      veraendert ansieht - genau die Liste, aus der ihre Rueckfrage
      "Dateien auf dem Datentraeger wurden geaendert" gemacht wird. }
    function ProjectSourcesChangedOnDiskCount: Integer;
    { Wie ProjectSourcesChangedOnDiskCount, aber vorher mit der Entwertung des
      Datei-Zustands-Caches, die DoCheckFilesOnDisk vor ihrer Rueckfrage macht. }
    function ProjectSourcesChangedOnDiskCountFresh: Integer;
    function OpenFile(const AFileName: string; ALine: Integer): string;
    function SaveAll: string;
    function TargetExecutable: string;
    { Semantische Deklarationssuche ueber CodeTools (CodeToolBoss).
      ALine/ACol = Cursorposition des Identifiers; AIdentifier nur fuer
      die Fehlermeldung. Liefert 'pfad:zeile' oder '' + Fehler in AErr. }
    function FindDefinition(const AFileName: string; ALine, ACol: Integer;
      const AIdentifier: string; out AErr, AFile: string; out ALineOut,
      AColOut: Integer): Boolean;
    function AddFileToProject(const AFileName: string;
      AAddToUses: Boolean): string;
    function RemoveFileFromProject(const AFileName: string): string;
    { Einen Suchpfad zu den Compiler-Optionen des offenen Projekts tun und die
      Projektdatei speichern. AWritten ist die Form, die tatsaechlich in der
      Datei steht: ein relativer Pfad zum Ordner der Projektdatei, wenn beide
      dieselbe Wurzel haben ('vendor/src', '../komponenten'), sonst der
      absolute Pfad. '' wenn nichts eingetragen wurde (fehlerhaft oder schon
      vorhanden). } 
    function AddSearchPath(const APath: string; out AWritten: string): string;
    { ADiscardUnsaved: ein Projekt ohne Plattendatei - meistens das leere
      Standardprojekt, das die IDE ohne Projekt anlegt - still aufgeben, statt
      abzusagen. Die IDE fragt dabei nicht, siehe CloseProject in
      ide/sourcefilemanager.pas. }
    function OpenProject(const AFileName: string;
      ADiscardUnsaved: Boolean): string;
    function CloseProject(ADiscardUnsaved: Boolean): string;
    { Build }
    function IsBuildRunning: Boolean;
    { Titel des modalen Dialogfelds, das die IDE gerade offen hat ('' = keins).
      Ein modales Feld halt den Haupt-Thread: ein Bau in diesem Zustand sieht
      von aussen aus wie ein Hang, und ein Agent kann die Rueckfrage nicht
      beantworten. Befund 2026-11-14: "Dateien auf dem Datenträger wurden
      geaendert:" blockierte DoBuildProject 82 Sekunden, nachdem eigene
      Platten-Schreibvorgaenge die IDE-Puffer veraltet hatten. Nur im
      Haupt-Thread aufrufen (Screen). } 
    function ModalDialogCaption: string;
    function BuildProject(ABuildAll: Boolean; out AErrors: TJSONArray;
      out AErrorCount, AWarnCount: Integer): string;
    function ClearBuildMessages: string;
    { Liest nur die bestehenden Messages-Views (kein Build).
      aAll=True -> auch Info/Hint-Zeilen; sonst ab Warning aufwaerts. }
    function ReadBuildMessages(out AMessages: TJSONArray;
      out AErrorCount, AWarnCount: Integer; aAll: Boolean = False): string;
    { Debugger }
    function DbgStateName: string;
    procedure RememberNote(const aNote: string);
    function DeferredNote: string;
    { Fuehrt einen IDE-Befehl aus der Befehlsliste aus (ecRun, ecPause, ...).
      Fuer Aktionen, die eine Warteschleife drehen, nicht direkt im
      Hauptthread aufrufen - dann wartet die Aktion auf einen Schritt, der erst
      nach ihrer Rueckkehr dran waere; PostOnMainThread (lm.maintread) reicht
      sie ein. }
    function RunIdeCommand(aCmdID: Word; const aWhat: string): string;
    { Reicht einen IDE-Befehl in einen eigenen Thread und kehrt sofort zurueck.
      Fuer Aktionen, die eine Warteschleife drehen (Run mit Debugger): synchron
      im Hauptthread uebergeben wartet die Aktion auf einen Schritt, der erst
      nach ihrer Rueckkehr an der Reihe ist. }
    function StartCommandDeferred(aCmdID: Word; const aWhat: string): string;
    { Bequemer Einstieg fuer die Werkzeuge: das Programm unter dem Debugger
      starten, ohne auf das Ende zu warten. }
    function DebugStartDeferred: string;

    function DbgRun: string;
    function DbgPause: string;
    function DbgStepOver: string;
    function DbgStepInto: string;
    function DbgStepOut: string;
    function DbgStop: string;
    function DbgSetBreakpoint(const AFileName: string; ALine: Integer): string;
    function DbgBreakpointList: TJSONArray;
    function DbgSessionFileName: string;
  end;

function IdeApi: TLMIdeApi;

{ Die Dateien, in denen ein Blick ueber die einzelne Datei hinaus sucht: die
  Dateien des aktiven Projekts und die offenen Editoren. Eine Datei pro
  Eintrag — CodeTools meldet sonst
  "FindReferencesInFiles unable to load <datei mit Zeilensprung>". }
procedure CollectSearchFiles(aList: TStrings);

{ Wie CollectSearchFiles, aber mit der ehrlichen Meldung, was die IDE nicht auf
  der Platte findet. Noetig seit dem Befund vom 2026-11-14: ein nie
  gespeichertes Projekt (ProjectInfoFile = '', darum ActiveProjectFolder = '')
  traegt seine Quellen relativ — 'unit1.pas' — und die alten Loesungen haben
  solche Namen ungeroestet in die Liste gesetzt; die Suche fand nichts und
  schwieg dazu (find_usages meldete text_match_count 0, waehrend project1.lpr:25
  den Bezeichner traegt).
  aList        die Dateien, die man wirklich lesen kann (geloest, existierend);
  aBufferOnly  die Namen, fuer die die IDE nur einen Editor-Puffer haelt — eine
               Quelle, die nie auf der Platte war; sie ist im Text suchbar, aber
               nicht ueber die Platte;
  aUnresolved  die Namen, fuer die es weder die eine noch das andere gibt — die
               Suche hat sie nicht gesehen, und das muss in die Antwort;
  aFromHistory (darf nil sein) die unter aList gefundenen Dateien, die erst durch
               die Ordner der von der IDE gemerkten offenen Dateien auffindbar
               wurden — ein Hinweis, dass das Projekt selbst keinen Ordner kennt;
  aAmbiguous (darf nil sein) bekommt pro mehrdeutigem Namen ein Objekt mit
               name, used und also_exists[]: derselbe Tragename existiert an
               mehreren Orten, benutzt wird der erste, und der Aufrufer muss das
               sagen koennen — sonst sucht oder benennt er still in der falschen
               Datei.
  Aufloesung eines relativen Namens: Projektordner, dann der Ordner einer
  offenen Datei mit demselben Tragenamen (die IDE weiss, wo sie liegt), dann die
  Ordner, in denen andere Quellen des Projekts schon gefunden wurden, dann die
  Ordner der von der IDE gemerkten offenen Dateien, dann das Arbeitsverzeichnis
  der IDE — in dieser Reihenfolge, und nur was existiert, zaehlt. } 
procedure CollectSearchFilesEx(aList, aBufferOnly, aUnresolved,
  aFromHistory: TStrings; aAmbiguous: TJSONArray);

{ Der Text, den die IDE fuer eine Quelle sieht, und woher er kommt: der eigene
  Editor-Puffer, wenn einer offen ist und ungespeicherte Aenderungen traegt oder
  wenn die Plattendatei fehlt; sonst der CodeTools-Puffer, wenn er geaendert
  ist; sonst die Plattendatei. aOrigin = 'editor buffer' | 'codetools buffer' |
  'disk'. False, wenn keine der drei Quellen lesbar ist. } 
function SourceTextForScan(const aFile: string; out aText, aOrigin: string): Boolean;

{ Sucht Deklarationszeilen von aIdent in den Projektdateien und offenen
  Editoren — rein textlich (lm.textscan), ohne CodeTools. Fuellt aOut mit
  'datei:zeile: text', hoechstens aMax Stueck, und zaehlt die Treffer. }
function CollectDeclarationLines(const aIdent: string; aMax: Integer;
  aOut: TStringList): Integer;

implementation

uses
  SyncObjs, lm.textscan, ideoptionsintf, lm.maintread;

var
  _Api: TLMIdeApi = nil;

function IdeApi: TLMIdeApi;
begin
  if _Api = nil then
    _Api := TLMIdeApi.Create;
  Result := _Api;
end;

{ TLMIdeApi }

function TLMIdeApi.Available: Boolean;
begin
  Result := (LazarusIDE <> nil) and LazarusIDE.IDEStarted;
end;

function TLMIdeApi.IdeVersion: string;
begin
  Result := lcl_version + ' (LCL)';
end;

function TLMIdeApi.HasActiveProject: Boolean;
begin
  Result := (LazarusIDE <> nil) and (LazarusIDE.ActiveProject <> nil);
end;

function TLMIdeApi.ActiveProjectName: string;
begin
  Result := '';
  if (LazarusIDE <> nil) and (LazarusIDE.ActiveProject <> nil) then
    Result := LazarusIDE.ActiveProject.Title;
end;

function TLMIdeApi.ActiveProjectFile: string;
begin
  Result := '';
  if (LazarusIDE <> nil) and (LazarusIDE.ActiveProject <> nil) then
    Result := LazarusIDE.ActiveProject.ProjectInfoFile;
end;

function TLMIdeApi.ActiveProjectUnitCount: Integer;
begin
  Result := 0;
  if (LazarusIDE <> nil) and (LazarusIDE.ActiveProject <> nil) then
    Result := LazarusIDE.ActiveProject.FileCount;
end;

function TLMIdeApi.ActiveProjectUnitName(AIndex: Integer): string;
begin
  Result := '';
  if (LazarusIDE = nil) or (LazarusIDE.ActiveProject = nil) then Exit;
  if (AIndex < 0) or (AIndex >= LazarusIDE.ActiveProject.FileCount) then Exit;
  Result := LazarusIDE.ActiveProject.Files[AIndex].FileName;
end;

function TLMIdeApi.ActiveProjectUnitIsMain(AIndex: Integer): Boolean;
begin
  Result := False;
  if (LazarusIDE = nil) or (LazarusIDE.ActiveProject = nil) then Exit;
  if (AIndex < 0) or (AIndex >= LazarusIDE.ActiveProject.FileCount) then Exit;
  Result := LazarusIDE.ActiveProject.Files[AIndex] =
            LazarusIDE.ActiveProject.MainFile;
end;

function TLMIdeApi.ActiveProjectUnitIsPart(AIndex: Integer): Boolean;
begin
  Result := False;
  if (LazarusIDE = nil) or (LazarusIDE.ActiveProject = nil) then Exit;
  if (AIndex < 0) or (AIndex >= LazarusIDE.ActiveProject.FileCount) then Exit;
  Result := LazarusIDE.ActiveProject.Files[AIndex].IsPartOfProject;
end;

function TLMIdeApi.EditorCount: Integer;
begin
  Result := 0;
  if SourceEditorManagerIntf <> nil then
    Result := SourceEditorManagerIntf.SourceEditorCount;
end;

function TLMIdeApi.EditorFileName(AIndex: Integer): string;
begin
  Result := '';
  if (SourceEditorManagerIntf = nil) or (AIndex < 0) or
     (AIndex >= SourceEditorManagerIntf.SourceEditorCount) then Exit;
  Result := SourceEditorManagerIntf.SourceEditors[AIndex].Filename;
end;

{ Zeile des Cursors im Editorfeld (1-basiert); -1 bei ungueltigem Index. }
function TLMIdeApi.EditorCaretLine(AIndex: Integer): Integer;
begin
  Result := -1;
  if (SourceEditorManagerIntf = nil) or (AIndex < 0) or
     (AIndex >= SourceEditorManagerIntf.SourceEditorCount) then Exit;
  Result := SourceEditorManagerIntf.SourceEditors[AIndex].CursorTextXY.Y;
end;

function TLMIdeApi.EditorPlaceCaret(const AFileName: string;
  ALine: Integer): string;
var
  idx: Integer;
  se: TSourceEditorInterface;
begin
  Result := '';
  if Available then
  begin
    if SourceEditorManagerIntf = nil then
      Exit('the IDE has no editors open right now');
    idx := EditorIndexOfFile(AFileName);
    if idx < 0 then
      Exit('no open editor holds ' + AFileName);
    se := SourceEditorManagerIntf.SourceEditors[idx];
    if se = nil then
      Exit('the IDE lists no editor for ' + AFileName);
    if ALine < 1 then
      Exit('line ' + IntToStr(ALine) + ' is not a line of this file');
    if ALine > se.LineCount then
      Exit('the file ' + ExtractFileName(AFileName) + ' has '
        + IntToStr(se.LineCount) + ' lines, so line ' + IntToStr(ALine)
        + ' is not among them');
    se.CursorTextXY := Point(1, ALine);
    { Nachgemessen: die IDE laeuft bis zur Cursorzeile desEditors, der gerade
      angesprochen ist - ohne diesen Schritt gilt die alte Cursorzeile und das
      Programm haelt woanders. }
    SourceEditorManagerIntf.ActiveEditor := se;
  end;
end;

function TLMIdeApi.EditorText(AIndex: Integer): string;
begin
  Result := '';
  if (SourceEditorManagerIntf = nil) or (AIndex < 0) or
     (AIndex >= SourceEditorManagerIntf.SourceEditorCount) then Exit;
  Result := SourceEditorManagerIntf.SourceEditors[AIndex].SourceText;
end;

{ Zeile/Spalte (1-basiert, Byte) -> Zeichenoffset im Text. }
function OffsetOfXY(const aText: string; aLine, aCol: Integer): Integer;
var
  i, line, col: Integer;
begin
  if aLine < 1 then aLine := 1;
  if aCol < 1 then aCol := 1;
  Result := 0; line := 1;
  i := 1;
  while (i <= Length(aText)) and (line < aLine) do
  begin
    if aText[i] = #10 then Inc(line);
    Inc(i);
  end;
  Result := i - 1;
  col := 1;
  while (i <= Length(aText)) and (col < aCol) and (aText[i] <> #10) do
  begin
    Inc(i); Inc(col);
  end;
  Result := i - 1;
end;

{ Offset -> Zeile/Spalte zurueckrechnen und Caret setzen. }
procedure SetXYAtOffset(ed: TSourceEditorInterface; const aText: string;
  aOffset: Integer);
var
  i, line, col: Integer;
  pt: TPoint;
begin
  if aOffset < 0 then aOffset := 0;
  if aOffset > Length(aText) then aOffset := Length(aText);
  line := 1; col := 1;
  for i := 1 to aOffset do
  begin
    if aText[i] = #10 then begin Inc(line); col := 1; end
    else Inc(col);
  end;
  pt.X := col; pt.Y := line;
  ed.CursorTextXY := pt;
end;

function TLMIdeApi.EditorSetText(AIndex: Integer; const AText: string): string;
var
  ed: TSourceEditorInterface;
  pt: TPoint;
  keepOff: Integer;
begin
  Result := '';
  if (SourceEditorManagerIntf = nil) or (AIndex < 0) or
     (AIndex >= SourceEditorManagerIntf.SourceEditorCount) then
    Exit('editor index out of range');
  ed := SourceEditorManagerIntf.SourceEditors[AIndex];
  { Caret-Position halten: SourceText-Zuweisung setzt sie sonst auf 1:1. }
  pt := ed.CursorTextXY;
  keepOff := OffsetOfXY(ed.SourceText, pt.Y, pt.X);
  ed.BeginUpdate;
  try
    ed.SourceText := AText;
  finally
    ed.EndUpdate;
  end;
  ed.Modified := True;
  if keepOff > Length(AText) then keepOff := Length(AText);
  if keepOff < 0 then keepOff := 0;
  SetXYAtOffset(ed, AText, keepOff);
end;

function TLMIdeApi.EditorEditText(AIndex: Integer; const AOld, ANew: string;
  AReplaceAll: Boolean): string;
var
  ed: TSourceEditorInterface;
  txt, res: string;
  cnt, first, p: Integer;
begin
  Result := '';
  if (SourceEditorManagerIntf = nil) or (AIndex < 0) or
     (AIndex >= SourceEditorManagerIntf.SourceEditorCount) then
    Exit('editor index out of range');
  if AOld = '' then Exit('old_text must not be empty');
  ed := SourceEditorManagerIntf.SourceEditors[AIndex];
  txt := ed.SourceText;
  { Vorkommen zaehlen (nicht ueberlappend) }
  cnt := 0; first := -1; p := 1;
  while True do
  begin
    p := PosEx(AOld, txt, p);
    if p = 0 then Break;
    Inc(cnt);
    if first < 0 then first := p;
    p := p + Length(AOld);
  end;
  if cnt = 0 then Exit('old_text not found in editor');
  if (cnt > 1) and not AReplaceAll then
    Exit('old_text matches ' + IntToStr(cnt) + ' times; make it unique or set replace_all=true');
  res := StringReplace(txt, AOld, ANew, [rfReplaceAll]);
  { Caret an die Edit-Stelle halten (SourceText-Zuweisung setzt ihn sonst auf 1:1). }
  ed.BeginUpdate;
  try
    ed.SourceText := res;
  finally
    ed.EndUpdate;
  end;
  ed.Modified := True;
  if first > Length(res) then first := Length(res);
  SetXYAtOffset(ed, res, first - 1);
  { Konvention wie alle Adapter-Methoden: leer = Erfolg, nicht-leer = Fehler. }
  Result := '';
end;

function TLMIdeApi.EditorModified(AIndex: Integer): Boolean;
begin
  Result := False;
  if (SourceEditorManagerIntf = nil) or (AIndex < 0) or
     (AIndex >= SourceEditorManagerIntf.SourceEditorCount) then Exit;
  Result := SourceEditorManagerIntf.SourceEditors[AIndex].Modified;
end;

{ Ein Speichern, das die IDE zu einer Rueckfrage zwingt bevor es anfaengt:
  in einem Projekt ohne Projektdatei oeffnet jede Speichern-Strasse den
  Speichern-unter-Dialog fuer das Projekt (gemessen am Fenster "Projekt
  project1 speichern (*.lpi)"), und eine Quelle, die die IDE nur unter einem
  Namen ohne Ordner kennt, bekommt ihren eigenen Dialog. Ein Agent kann keine
  Dialoge beantworten, also wird vorher abgelehnt und der Ausweg genannt. }

function VirtualSaveRefusal(const ed: TSourceEditorInterface): string;
begin
  Result := '';
  if (ed = nil) or (LazarusIDE = nil) or (LazarusIDE.ActiveProject = nil) then Exit;
  if LazarusIDE.ActiveProject.IsVirtual then
    Exit('refused: this project has no file on the disk yet, so the IDE would ask where to put it - a dialog no agent can answer. save_project_as gives it a folder without any dialog, or use File > Save As in the IDE.')
  else if not FilenameIsAbsolute(ed.FileName) then
    Exit('refused: the IDE knows this source only under the name "' + ed.FileName
      + '" without a folder, so saving it would open the Save As dialog. Give the project a folder first (save_project_as) and this save works.');
end;

function TLMIdeApi.EditorSave(AIndex: Integer): string;
var
  ed: TSourceEditorInterface;
  why: string;
begin
  Result := '';
  if (SourceEditorManagerIntf = nil) or (AIndex < 0) or
     (AIndex >= SourceEditorManagerIntf.SourceEditorCount) then
    Exit('editor index out of range');
  ed := SourceEditorManagerIntf.SourceEditors[AIndex];
  if not ed.Modified then Exit;
  why := VirtualSaveRefusal(ed);
  if why <> '' then Exit(why);
  { DoSaveEditorFile ist der Weg, der nur diese eine Datei auf die Platte
    schreibt. DoSaveAll ([] jeher) wuerfe zusaetzlich jede andere halbfertige
    Arbeit des Nutzers auf die Platte - genau die ueberraschung, die die
    Werkzeuge nicht setzen sollen. }
  if ed.GetProjectFile <> nil then
    ed.UpdateProjectFile;
  if LazarusIDE.DoSaveEditorFile(ed, []) <> mrOK then
    Result := 'the IDE could not save ' + ed.FileName;
end;

function TLMIdeApi.EditorCloseAt(AIndex: Integer): string;
var
  ed: TSourceEditorInterface;
  nm: string;
begin
  Result := '';
  if LazarusIDE = nil then
    Exit('the IDE is not ready: this IDE does not manage editors');
  if (AIndex < 0) or (AIndex >= EditorCount) then
    Exit('no editor at this place: ' + IntToStr(AIndex));
  ed := SourceEditorManagerIntf.SourceEditors[AIndex];
  { Der Name muss VOR dem Schliessen gelesen werden: die IDE gibt den Editor
    dabei frei, und der Zugriff danach hat hier schon mit einem Zugriffsfehler
    geblutet. }
  nm := ed.FileName;
  { cfQuiet: keine Rueckfrage und kein Speichern. Der Aufrufer buergt, dass
    der Text des Editors gerade erst auf die Platte geschrieben wurde. }
  if LazarusIDE.DoCloseEditorFile(ed, [cfQuiet]) <> mrOK then
    Exit('the IDE would not close the editor of ' + nm);
  Result := 'closed the editor of ' + nm;
end;

function TLMIdeApi.EditorSaveOne(const AFileName: string): string;
var
  idx: Integer;
  ed: TSourceEditorInterface;
  why: string;
begin
  Result := '';
  if not Available then Exit('IDE not available');
  idx := EditorIndexOfSameFile(AFileName);
  if idx < 0 then Exit('no editor open for ' + AFileName);
  ed := SourceEditorManagerIntf.SourceEditors[idx];
  if not ed.Modified then Exit;
  why := VirtualSaveRefusal(ed);
  if why <> '' then Exit(why);
  if ed.GetProjectFile <> nil then
    ed.UpdateProjectFile;
  if LazarusIDE.DoSaveEditorFile(ed, []) <> mrOK then
    Result := 'the IDE could not save ' + ed.FileName;
end;

function TLMIdeApi.ProjectIsVirtual: Boolean;
begin
  Result := False;
  if not Available then Exit;
  if LazarusIDE.ActiveProject = nil then Exit;
  Result := LazarusIDE.ActiveProject.IsVirtual;
end;

function TLMIdeApi.VirtualProjectWorkNote: string;
begin
  Result := '';
  if not ProjectIsVirtual then Exit;
  Result := 'refused: the project open in the IDE has no file on the disk '
    + '(project_info shows project_file ""), so the IDE would ask where to put it '
    + '- a dialog no agent can answer. save_project_as gives it a folder without '
    + 'any dialog; File > Save As in the IDE does the same by hand.';
end;

function TLMIdeApi.UnsavableWorkNote: string;
var
  i: Integer;
  ed: TSourceEditorInterface;
  names: TStringList;
  base: string;
begin
  Result := '';
  base := VirtualProjectWorkNote;
  if base = '' then Exit;
  if SourceEditorManagerIntf = nil then begin Result := base; Exit; end;
  names := TStringList.Create;
  try
    for i := 0 to SourceEditorManagerIntf.SourceEditorCount - 1 do
    begin
      ed := SourceEditorManagerIntf.SourceEditors[i];
      if (ed <> nil) and ed.Modified then names.Add(ed.FileName);
    end;
    if names.Count = 0 then begin Result := base; Exit; end;
    Result := 'refused: the project open in the IDE has no file on the disk, and '
      + names.CommaText + ' (' + IntToStr(names.Count) + ' total)'
      + ' IDE editor(s) hold work of their own. The IDE would ask where to put the '
      + 'project before it could write them, and no agent can answer that dialog. '
      + 'save_project_as gives the project a folder without any dialog, or '
      + 'editor_revert throws that editors work away.';
  finally
    names.Free;
  end;
end;

function TLMIdeApi.EditorBaseNameCandidates(const AFileName: string;
  aOut: TStrings): Integer;
var
  i: Integer;
  f: string;
begin
  if aOut <> nil then aOut.Clear;
  Result := 0;
  if SourceEditorManagerIntf = nil then Exit;
  if (ExtractFilePath(Trim(AFileName)) <> '') or (AFileName = '') then Exit;
  for i := 0 to SourceEditorManagerIntf.SourceEditorCount - 1 do
  begin
    f := SourceEditorManagerIntf.SourceEditors[i].Filename;
    if SameUnitBaseName(f, AFileName) then
    begin
      Inc(Result);
      if aOut <> nil then aOut.Add(f);
    end;
  end;
end;

function TLMIdeApi.EditorIndexOfSourceName(const AFileName: string): Integer;
var
  i, hits: Integer;
  f: string;
begin
  Result := EditorIndexOfFile(AFileName);
  if Result >= 0 then Exit;
  Result := -1;
  if SourceEditorManagerIntf = nil then Exit;
  { Nur ein Name ohne Ordner darf ueber den Tragename getroffen werden, und nur
    wenn ihn genau ein offener Editor traegt: zwei gleich getragene Dateien in
    verschiedenen Ordnern sind keine Entscheidung, sondern ein Raten. }
  if (ExtractFilePath(Trim(AFileName)) = '') and (AFileName <> '') then
  begin
    hits := 0;
    Result := -1;
    for i := 0 to SourceEditorManagerIntf.SourceEditorCount - 1 do
    begin
      f := SourceEditorManagerIntf.SourceEditors[i].Filename;
      if SameUnitBaseName(f, AFileName) then
      begin
        Inc(hits);
        Result := i;
      end;
    end;
    if hits > 1 then Result := -1;
  end;
end;

function TLMIdeApi.EditorIndexOfSameFile(const AFileName: string): Integer;
var
  i, hits: Integer;
  ed: TSourceEditorInterface;
  known, cand: TStringList;
  en: string;
begin
  Result := EditorIndexOfFile(AFileName);
  if Result >= 0 then Exit;
  if (SourceEditorManagerIntf = nil) or (AFileName = '') then Exit(-1);
  known := TStringList.Create;
  cand := TStringList.Create;
  try
    CollectSearchFiles(known);
    for i := 0 to SourceEditorManagerIntf.SourceEditorCount - 1 do
    begin
      ed := SourceEditorManagerIntf.SourceEditors[i];
      if ed = nil then Continue;
      en := ed.FileName;
      if (en = '') or SameText(en, AFileName) then Continue;
      if not SameUnitBaseName(en, AFileName) then Continue;
      { Derselbe Tragename heisst noch lange nicht dieselbe Datei: der
        Editor-Name muss sich auf genau die Datei aufloesen, die gemeint ist.
        Mehr als ein Kandidat ist hier kein Treffer, sondern ein Rat. }
      cand.Clear;
      hits := ExistingSourceFiles(en, ActiveProjectFolder, known, nil,
        WorkingDir, cand);
      if (hits = 1) and SameFileName(cand[0], AFileName) then Exit(i);
    end;
    Result := -1;
  finally
    known.Free;
    cand.Free;
  end;
end;

function TLMIdeApi.WriteFileThroughEditor(const AFileName: string;
  const AText: string): Boolean;
var
  idx: Integer;
  ed: TSourceEditorInterface;
begin
  Result := False;
  if SourceEditorManagerIntf = nil then Exit;
  { Ein nie gespeichertes Projekt fuehrt seine Quellen unter nackten Namen -
    der Editor zu /home/muckl/tmp/unit1.pas heisst dann 'unit1.pas'. Ohne
    dieses Nachschlagen fiele das Werkzeug auf die Platte zurueck und
    ueberschriebe die Plattendatei, waehrend der Editor des Nutzers eine andere
    Textfassung hielte. }
  idx := EditorIndexOfSameFile(AFileName);
  if idx < 0 then Exit;
  if EditorSetText(idx, AText) <> '' then Exit;
  ed := SourceEditorManagerIntf.SourceEditors[idx];
  if ed = nil then Exit;
  { Editor -> CodeTools-Puffer, damit derselbe Puffer den neuen Text sieht, den
    die IDE beim Pruefen "auf der Platte geaendert?" ansieht. }
  ed.UpdateCodeBuffer;
  { Es wird NICHTS gespeichert. Die Aenderung steht im Editor, ist dort als
    geaendert gemerkt und laesst sich dort rueckgaengig machen, wie wenn der
    Nutzer selbst geschrieben haette. Speichern ist ein eigener Schritt
    (save_file, save_all). }
  Result := True;
end;

function TLMIdeApi.OpenEditorsChangedOnDiskCount: Integer;
var
  i, n: Integer;
  ed: TSourceEditorInterface;
  buf: TCodeBuffer;
  fn: string;
begin
  Result := 0;
  if SourceEditorManagerIntf = nil then Exit;
  n := 0;
  for i := 0 to SourceEditorManagerIntf.SourceEditorCount - 1 do
    begin
      ed := SourceEditorManagerIntf.SourceEditors[i];
      if ed = nil then Continue;
      fn := ed.Filename;
      if fn = '' then Continue;
      buf := CodeToolBoss.FindFile(CleanAndExpandFilename(fn));
      if buf = nil then buf := CodeToolBoss.FindFile(ExpandFileName(fn));
      if buf = nil then Continue;
      if buf.FileOnDiskHasChanged then Inc(n);
    end;
  Result := n;
end;

function TLMIdeApi.CodeBufferForFile(const AFileName: string): TCodeBuffer;
var
  fn: string;
begin
  Result := nil;
  if AFileName = '' then Exit;
  fn := CleanAndExpandFilename(AFileName);
  Result := CodeToolBoss.FindFile(fn);
  if Result = nil then
    Result := CodeToolBoss.FindFile(ExpandFileName(AFileName));
end;

function TLMIdeApi.CodeBufferExistsForFile(const AFileName: string): Boolean;
begin
  Result := CodeBufferForFile(AFileName) <> nil;
end;

function TLMIdeApi.CodeBufferText(const AFileName: string): string;
var
  buf: TCodeBuffer;
begin
  Result := '';
  buf := CodeBufferForFile(AFileName);
  if buf = nil then Exit;
  Result := buf.Source;
end;

function TLMIdeApi.CodeBufferOnDiskIsStale(const AFileName: string): Boolean;
var
  buf: TCodeBuffer;
begin
  buf := CodeBufferForFile(AFileName);
  Result := (buf <> nil) and buf.FileOnDiskHasChanged;
end;

function TLMIdeApi.CodeBufferIsModified(const AFileName: string): Boolean;
var
  buf: TCodeBuffer;
begin
  buf := CodeBufferForFile(AFileName);
  Result := (buf <> nil) and buf.Modified;
end;

function RevertBuffer(buf: TCodeBuffer; const AFileName: string): Boolean;
begin
  { Die IDE haelt Dateialter in einem eigenen Cache. Ohne seine Entwertung -
    genau die tut DoCheckFilesOnDisk vor seiner Rueckfrage - bliebe dem Puffer
    ein altes Datum, und die Datei staende trotzdem als geaendert da. }
  InvalidateFileStateCache(CleanAndExpandFilename(AFileName));
  InvalidateFileStateCache(ExpandFileName(AFileName));
  Result := buf.Revert;
end;

function TLMIdeApi.RefreshCodeBufferFromDisk(const AFileName: string): Boolean;
var
  buf: TCodeBuffer;
begin
  Result := False;
  buf := CodeBufferForFile(AFileName);
  if buf = nil then Exit;
  if buf.IsVirtual then Exit;
  { eigene ungespeicherte Aenderungen des Nutzers bleiben stehen }
  if buf.Modified then Exit;
  { Die IDE haelt Dateialter in einem eigenen Cache. Ohne seine Entwertung -
    genau die macht DoCheckFilesOnDisk vor ihrer Rueckfrage - bliebe dem Puffer
    ein altes Datum, und die Datei staende trotzdem als geaendert da. }
  Result := RevertBuffer(buf, AFileName);
end;

function TLMIdeApi.ForceRefreshCodeBufferFromDisk(const AFileName: string): Boolean;
var
  buf: TCodeBuffer;
begin
  { Fuer Dateienderungen, die wir selbst im Auftrag des Agenten geschrieben
    haben und bei denen der Puffer vorher sauber war. CodeTools' ApplyChanges
    setzt IDE-Puffer auf "geaendert", obwohl er nichts auf den Datenträger
    schreibt — ohne dieses Nachziehen steht ein schmutziger IDE-Puffer gegen
    unseren neuen Dateiinhalt, und die IDE fragt vor dem naechsten Bauen modal
    nach (Befund 2026-11-14: "Dateien auf dem Datenträger wurden geändert:",
    40 s Bauzeit, danach ein Baufehler, weil die IDE-Auswahl den alten Inhalt
    behielt). }
  Result := False;
  buf := CodeBufferForFile(AFileName);
  if buf = nil then Exit;
  if buf.IsVirtual then Exit;
  Result := RevertBuffer(buf, AFileName);
end;

function TLMIdeApi.EditorIndexOfFile(const AFileName: string): Integer;
var
  i: Integer;
  f: string;
begin
  Result := -1;
  if SourceEditorManagerIntf = nil then Exit;
  for i := 0 to SourceEditorManagerIntf.SourceEditorCount - 1 do
  begin
    f := SourceEditorManagerIntf.SourceEditors[i].Filename;
    if SameFileName(f, AFileName) or SameFileName(ExpandFileName(f), ExpandFileName(AFileName)) then
      Exit(i);
  end;
end;

function ModalResultName(mr: TModalResult): string;
begin
  case mr of
    mrNone: Result := 'mrNone';
    mrOK: Result := 'mrOK';
    mrCancel: Result := 'mrCancel';
    mrAbort: Result := 'mrAbort';
    mrRetry: Result := 'mrRetry';
    mrIgnore: Result := 'mrIgnore';
    mrYes: Result := 'mrYes';
    mrNo: Result := 'mrNo';
    mrAll: Result := 'mrAll';
    mrNoToAll: Result := 'mrNoToAll';
    mrYesToAll: Result := 'mrYesToAll';
  else
    Result := 'mr' + IntToStr(Integer(mr));
  end;
end;

function TLMIdeApi.GetOpenAddedToProject: Boolean;
begin
  Result := FOpenAddedToProject;
end;

function TLMIdeApi.OpenFile(const AFileName: string; ALine: Integer): string;
var
  mr: TModalResult;
  flags: TOpenFlags;
  plain, withProject: string;

  function TryOpen(aFlags: TOpenFlags): TModalResult;
  begin
    if ALine > 0 then
      Result := LazarusIDE.DoOpenFileAndJumpToPos(AFileName, Point(1, ALine), -1, -1,
        -1, aFlags)
    else
      Result := LazarusIDE.DoOpenEditorFile(AFileName, -1, -1, aFlags);
  end;

begin
  Result := '';
  FOpenAddedToProject := False;
  if not Available then Exit('IDE not available');
  if EditorIndexOfFile(AFileName) >= 0 then Exit('');
  { ofRegularFile ist hier der entscheidende Schalter: ohne ihn schaut die IDE,
    was fuer eine Pascal-Datei das ist, und fragt bei einem Programm modal nach
    ("Programm ermittelt", mit passender .lpi daneben "Projekteinstellungsdatei
    gefunden"). Diese Rueckfrage haelt den Haupt-Thread fest: das Werkzeug kommt
    nie zurueck und der Panel-Lauf bleibt stehen (docs/TODO.md Punkt 26).
    ofQuiet unterdrueckt diese Befragung nicht; es wirkt auf das Laden des
    Quelltext-Puffers und darauf, dass eine fehlende Datei gemeldet wird statt
    nachgefragt zu werden. }
  { Erst ohne ofAddToProject: ein Anruf, der eine Datei nur lesen will, darf das
    Projekt nicht um einen Einheitseintrag veraendern.-live gezeigt: geoeffnete
    Dateien landeten als Projekteinheiten. }
  flags := [ofQuiet, ofRegularFile, ofAddToRecent, ofOnlyIfExists];
  plain := ModalResultName(TryOpen(flags));
  if EditorIndexOfFile(AFileName) < 0 then
  begin
    { Ein zweiter Versuch mit Projekt-Eintrag: den braucht ein nie gespeichertes
      Projekt, und er ist auch der Weg, wenn die Datei zum Projekt gehoeren soll.
      Was dieser Weg am Projekt geaendert hat, sagt die Antwort. }
    flags := flags + [ofAddToProject];
    withProject := ModalResultName(TryOpen(flags));
    if EditorIndexOfFile(AFileName) >= 0 then FOpenAddedToProject := True
    else withProject := plain + ' / ' + withProject;
  end;
  if EditorIndexOfFile(AFileName) >= 0 then Exit('');
  Result := 'could not open ' + AFileName + ' (the IDE answered "' + plain +
    '" without a project entry';
  if withProject <> '' then
    Result := Result + ', "' + withProject + '" with one';
  Result := Result + ')';
end;

function TLMIdeApi.FindDefinition(const AFileName: string; ALine, ACol: Integer;
  const AIdentifier: string; out AErr, AFile: string; out ALineOut,
  AColOut: Integer): Boolean;
var
  Code, NewCode: TCodeBuffer;
  NX, NY, NTop, NBTop, NBBottom: Integer;
  fn: string;
  found: Boolean;
  d: Integer;
begin
  Result := False;
  AErr := ''; AFile := ''; ALineOut := 0; AColOut := 0;
  if not Available then begin AErr := 'IDE not available'; Exit; end;
  fn := ExpandFileName(AFileName);
  try
    Code := CodeToolBoss.FindFile(fn);
    if Code = nil then
      Code := CodeToolBoss.LoadFile(fn, True, False);
    if Code = nil then begin
      AErr := 'file not in CodeTools cache: ' + AFileName;
      Exit;
    end;
    if not CodeToolBoss.FindDeclaration(Code, ACol, ALine, NewCode,
        NX, NY, NTop, NBTop, NBBottom) then begin
      { Toleranz: CodeTools zaehlt Spalten 0-basiert, Nutzer/LLM meist
        1-basiert; zusaetzlich innerhalb des Tokens daneben liegen. }
      found := False;
      for d := -1 to 2 do
        if CodeToolBoss.FindDeclaration(Code, ACol + d, ALine, NewCode,
            NX, NY, NTop, NBTop, NBBottom) then begin found := True; Break; end;
      if not found then begin
        AErr := 'no declaration found for identifier at ' + AFileName +
          ':' + IntToStr(ALine) + ':' + IntToStr(ACol) +
          ' (' + AIdentifier + '); put the position ON the identifier usage';
        { Der Grund steht bei CodeTools: FindDeclaration schluckt die Meldung
          ueber eine nicht aufgelesene Einheit (ECodeToolUnitNotFound) und sagt
          nur 'nicht gefunden'. Ohne den Zusatz ist nicht erkennbar, ob die
          Stelle falsch gewaehlt war oder die IDE die RTL-Einheiten nicht kennt
          — gemessen am 2026-11-14 mit Thrice in ucall.pas. }
        if CodeToolBoss.ErrorMessage <> '' then
          AErr := AErr + ' - CodeTools says: ' + CodeToolBoss.ErrorMessage;
        Exit;
      end;
    end;
    AFile := NewCode.Filename;
    ALineOut := NY;
    AColOut := NX;
    Result := True;
  except
    on E: Exception do
      AErr := 'CodeTools error: ' + E.Message;
  end;
end;

function TLMIdeApi.SaveAll: string;
begin
  Result := '';
  if not Available then Exit('IDE not available');
  { Vorpruefung: ein nie gespeichertes Projekt ist virtuell, und Speichern in
    der IDE oeffnet dafuer eine Rueckfrage (save-as), die ein Werkzeug nicht
    beantworten kann. Lieber ablehnen und den Weg zeigen. }
  if ProjectIsVirtual then
    Exit('refused: the active project has no project file on the disk, so the IDE would ask where to save it and no agent can answer that dialog. Save the project in the IDE (File > Save As) first, then save_all works.');
end;

{ Build: Lazarus-Build ist synchron; danach liegen die Meldungen im
  Messages-Window (Views). Wir sammeln alles ab mluWarning aufwaerts. }

procedure TLMIdeApi.CollectMessages(AMessages: TJSONArray;
  out AErrorCount, AWarnCount: Integer; AMinUrgency: TMessageLineUrgency);
var
  views: Integer;
  view: TExtToolView;
  ml: TMessageLine;
  i, n: Integer;
  o: TJSONObject;
begin
  AErrorCount := 0;
  AWarnCount := 0;
  if IDEMessagesWindow = nil then Exit;
  for views := 0 to IDEMessagesWindow.ViewCount - 1 do
  begin
    view := IDEMessagesWindow.Views[views];
    if view = nil then Continue;
    n := view.Lines.Count;
    for i := 0 to n - 1 do
    begin
      ml := view.Lines[i];
      if ml = nil then Continue;
      if ml.Urgency < AMinUrgency then Continue;
      o := TJSONObject.Create;
      if ml.Urgency >= mluError then
      begin
        o.Add('severity', 'error');
        Inc(AErrorCount);
      end
      else
      begin
        o.Add('severity', 'warning');
        Inc(AWarnCount);
      end;
      if view.Caption <> '' then o.Add('view', view.Caption);
      if ml.Filename <> '' then o.Add('file', ml.Filename);
      if ml.Line > 0 then o.Add('line', ml.Line);
      if ml.Column > 0 then o.Add('column', ml.Column);
      o.Add('message', ml.Msg);
      AMessages.Add(o);
    end;
  end;
end;

function TLMIdeApi.ReadBuildMessages(out AMessages: TJSONArray;
  out AErrorCount, AWarnCount: Integer; aAll: Boolean): string;
begin
  AMessages := TJSONArray.Create;
  if not Available then
  begin
    FreeAndNil(AMessages);
    Result := 'IDE not available';
    AErrorCount := 0; AWarnCount := 0;
    Exit;
  end;
  if aAll then
    CollectMessages(AMessages, AErrorCount, AWarnCount, mluHint)
  else
    CollectMessages(AMessages, AErrorCount, AWarnCount, mluWarning);
  Result := '';
end;

function TLMIdeApi.IsBuildRunning: Boolean;
var
  i: Integer;
  st: TExternalToolStage;
begin
  Result := False;
  if ExternalToolList = nil then Exit;
  for i := 0 to ExternalToolList.Count - 1 do
  begin
    st := ExternalToolList.Items[i].Stage;
    case st of
      etsInitializing, etsWaitingForStart, etsStarting, etsRunning,
      etsWaitingForStop:
        Exit(True);
    end;
  end;
end;

function TLMIdeApi.ModalDialogCaption: string;
var
  i: Integer;
  f: TCustomForm;
  main: TCustomForm;
begin
  Result := '';
  { Nur der Haupt-Thread darf Screen lesen; alle Aufrufer dieser Funktion
    sitzen im Haupt-Thread (Handoff). }
  if Application.ModalLevel <= 0 then Exit;
  f := Screen.ActiveForm;
  if (f <> nil) and (f <> Application.MainForm) and f.Visible then
    Exit(f.Caption);
  { Kein aktives Feld (manche Dialoge setzen es nicht): das oberste eigene
    Feld nehmen, das sichtbar ist und nicht das Hauptfenster. }
  main := Application.MainForm;
  for i := Screen.CustomFormCount - 1 downto 0 do
  begin
    f := Screen.CustomForms[i];
    if (f = nil) or (f = main) then Continue;
    if f.Visible and (f.ParentWindow = 0) then
      Exit(f.Caption);
  end;
  { Ein modales Feld ohne greifbaren Titel: immerhin die Zahl melden, damit
    der Grund nicht als Haengen ankommt. }
  Result := '(modal dialog, ' + IntToStr(Application.ModalLevel) + ' level(s))';
end;

function TLMIdeApi.TargetExecutable: string;
var
  proj: TLazProject;
  t: string;
begin
  Result := '';
  if not Available then Exit;
  proj := LazarusIDE.ActiveProject;
  if proj = nil then Exit;
  t := proj.LazCompilerOptions.TargetFilename;
  if t = '' then Exit;
  if (Length(t) >= 1) and (t[1] = PathDelim) then
    Result := t
  else
    Result := ExpandFileName(IncludeTrailingPathDelimiter(
      ExtractFilePath(proj.ProjectInfoFile)) + t);
end;

{ Projekt-Pfade koennen relativ zum .lpi ODER absolut gespeichert sein. }
function ResolveInProjectDir(const projDir, f: string): string;
begin
  if (Length(f) >= 1) and (f[1] = PathDelim) then
    Result := ExpandFileName(f)
  else if ExtractFileDrive(f) <> '' then
    Result := ExpandFileName(f)
  else
    Result := ExpandFileName(projDir + f);
end;

function TLMIdeApi.BreakpointFileNote(const AFileName: string): string;
var
  proj: TLazProject;
  projDir, want, alt, f, full, names: string;
  i, shown: Integer;
begin
  Result := '';
  if (LazarusIDE = nil) or (LazarusIDE.ActiveProject = nil) then
    Exit('no project is open in this IDE: the debugger stops only in code that '
      + 'a project builds, so a breakpoint here can never fire.');
  proj := LazarusIDE.ActiveProject;
  want := ExpandFileName(AFileName);
  projDir := IncludeTrailingPathDelimiter(ExtractFilePath(proj.ProjectInfoFile));
  alt := '';
  names := '';
  shown := 0;
  for i := 0 to proj.FileCount - 1 do
  begin
    f := proj.Files[i].Filename;
    full := ResolveInProjectDir(projDir, f);
    if CompareText(full, want) = 0 then Exit('');
    if CompareText(ExtractFileName(full), ExtractFileName(want)) = 0 then
      alt := full;
    if shown < 6 then
    begin
      if names <> '' then names := names + ', ';
      names := names + f;
      Inc(shown);
    end;
  end;
  if alt <> '' then
    Exit('the breakpoint stands at the path as given, but the open project '
      + 'carries this file as ' + alt + ': the debugger matches the file the '
      + 'project builds. If the program does not stop there, set the breakpoint '
      + 'again with that name.');
  Result := 'the open project does not build this file at all, so the debugger '
    + 'will not stop in it. What the project carries: ' + names + '.';
end;

function TLMIdeApi.ActiveProjectFolder: string;
var
  pf: string;
begin
  Result := '';
  if (LazarusIDE = nil) or (LazarusIDE.ActiveProject = nil) then Exit;
  pf := LazarusIDE.ActiveProject.ProjectInfoFile;
  if pf = '' then Exit;
  Result := ExcludeTrailingPathDelimiter(ExtractFilePath(pf));
end;

function TLMIdeApi.ProjectSourcesChangedOnDiskCount: Integer;
var
  proj: TLazProject;
  projDir, fn: string;
  i, n: Integer;
  buf: TCodeBuffer;
begin
  Result := 0;
  if (LazarusIDE = nil) or (LazarusIDE.ActiveProject = nil) then Exit;
  proj := LazarusIDE.ActiveProject;
  projDir := IncludeTrailingPathDelimiter(ActiveProjectFolder);
  n := 0;
  for i := 0 to proj.FileCount - 1 do
    begin
      fn := proj.Files[i].Filename;
      if fn = '' then Continue;
      buf := CodeBufferForFile(ResolveInProjectDir(projDir, fn));
      if buf = nil then Continue;
      if buf.FileOnDiskHasChanged then Inc(n);
    end;
  Result := n;
end;

function TLMIdeApi.ProjectSourcesChangedOnDiskCountFresh: Integer;
begin
  InvalidateFileStateCache('');
  Result := ProjectSourcesChangedOnDiskCount;
end;

{ Punkt 20f und 58: was das Projekt selbst an Suchpfaden eintraegt, als
  wirkliche Ordner. Die Makro-Maschine der IDE (IDEMacros aus BuildIntf) kennt
  $(ProjPath), $(ProjOutDir) und $(LazarusDir) und macht den Eintrag gegen
  den Projektordner absolut; ohne sie (Terminal-CLI, Headless-Test) loest der
  Kern dieselbe Projektdatei selbst auf (ExpandProjectPathMacros in
  src/core/lm.projectpaths.pas) — beide Wege hoeren sich im Selbsttest gegenseitig
  ab (Phase 66, Marker mp_same_view). Ein Eintrag, der keinen Ordner hier
  findet, wird uebersprungen und in aSkipped genannt ('rohwert -> geloest').
  Die Tragenamen sind nicht gleich: die Projektdatei schreibt ihr Include-
  Verzeichnis ins Tag `IncludeFiles`, im Speicher der IDE heisst dieselbe
  Liste `IncludePath` (Messung an den echten Projekten: 902 von 1633
  Feld-Zeilen sind `IncludeFiles`, `IncludePath` keine einzige; Phase 66
  stellt das Makro absichtlich nur in dieses Tag). }
function TLMIdeApi.ActiveBuildModeName: string;
var
  s: string;
begin
  Result := '';
  if (LazarusIDE = nil) or (LazarusIDE.ActiveProject = nil) then Exit;
  if IDEMacros = nil then Exit;
  { Pruefen, dass das Makro wirklich geloest wurde: die Maschine liefert
    True, auch wenn gar kein Makro im Text stand. }
  s := '$(BuildMode)';
  if not IDEMacros.SubstituteMacros(s) then Exit;
  s := Trim(s);
  if (s <> '') and (Pos('$(', s) = 0) then Result := s;
end;

function TLMIdeApi.WorkingDir: string;
begin
  { Der Kern des Prozesses, in dem dieser Code laeuft: die IDE selbst. Eine
    eigene CLI koennte einen anderen Ordner haben, darum steht der Weg hier und
    nicht bei den Aufrufern. }
  Result := GetCurrentDir;
end;

function TLMIdeApi.RecentOpenFileNames(aList: TStrings): Integer;
begin
  aList.Clear;
  Result := 0;
  if IDEEnvironmentOptions = nil then Exit;
  try
    { Dieselbe Liste, die die IDE beim Start als 'OpenFiles' liest und beim
      Schliessen schreibt; sie fuehrt jede Datei, die je geoeffnet war, mit
      vollem Pfad. } 
    IDEEnvironmentOptions.GetRecentFiles(irhOpenFiles, aList);
    Result := aList.Count;
  except
    aList.Clear;
  end;
end;

function TLMIdeApi.PrimaryConfigDir: string;
begin
  Result := '';
  if LazarusIDE = nil then Exit;
  { Die IDE hat ihren Ablagenordner schon aus --pcp gewaehlt; dieser Aufruf ist
    genau der, den sie selbst fuer ihre Sitzungsdateien benutzt. } 
  try
    Result := Trim(ExcludeTrailingPathDelimiter(LazarusIDE.GetPrimaryConfigPath));
  except
    Result := '';
  end;
end;

function TLMIdeApi.ProjectSearchPaths(aPaths: TStrings; aSkipped: TStrings): Integer;
var
  raws: TStringList;
  baseDir, raw, resolved: string;
  i: Integer;
  ok: Boolean;
  co: TLazCompilerOptions;
begin
  Result := 0;
  if (LazarusIDE = nil) or (LazarusIDE.ActiveProject = nil) then Exit;
  if aPaths = nil then Exit;
  baseDir := ActiveProjectFolder;
  co := LazarusIDE.ActiveProject.LazCompilerOptions;
  raws := TStringList.Create;
  try
    { Nur die Eintraege des Projekts selbst: Unit-Suchpfade (-Fu),
      Include-Pfade (-Fi) und Quelltextpfade. Die Ordner der abhaengigen
      Pakete bleiben aussen vor. }
    SplitProjectPathList(co.OtherUnitFiles, raws);
    SplitProjectPathList(co.IncludePath, raws);
    SplitProjectPathList(co.SrcPath, raws);
    for i := 0 to raws.Count - 1 do
    begin
      raw := raws[i];
      resolved := raw;
      ok := True;
      if IDEMacros <> nil then
        ok := IDEMacros.CreateAbsoluteSearchPath(resolved, baseDir)
      else if baseDir <> '' then
        resolved := ResolveInProjectDir(IncludeTrailingPathDelimiter(baseDir), raw);
      if ok and DirectoryExists(resolved) then
      begin
        if aPaths.IndexOf(resolved) < 0 then
        begin
          aPaths.Add(resolved);
          Inc(Result);
        end;
      end
      else if aSkipped <> nil then
        aSkipped.Add(raw + ' -> ' + resolved);
    end;
  finally
    raws.Free;
  end;
end;

function TLMIdeApi.AddFileToProject(const AFileName: string;
  AAddToUses: Boolean): string;
var
  proj: TLazProject;
  pf: TLazProjectFile;
  projDir: string;
  i: Integer;
begin
  Result := VirtualProjectWorkNote;
  if Result <> '' then Exit;
  Result := '';
  if not Available then Exit('IDE not available');
  proj := LazarusIDE.ActiveProject;
  if proj = nil then Exit('no project open');
  if not FileExists(AFileName) then Exit('file does not exist: ' + AFileName);
  { Projekt-Pfade koennen relativ zum .lpi sein -> beide relativ zum
    Projektverzeichnis normalisieren, bevor verglichen wird. }
  projDir := IncludeTrailingPathDelimiter(ExtractFilePath(proj.ProjectInfoFile));
  for i := 0 to proj.FileCount - 1 do
    if CompareText(ResolveInProjectDir(projDir, proj.Files[i].Filename),
                   ExpandFileName(AFileName)) = 0 then
    begin
      if not AAddToUses then
        Exit('already in project: ' + AFileName);
      { bereits drin, aber Uses-Klausel nachziehen: entfernen und mit
        AddToProjectUsesClause=true wieder anlegen.

        Reihenfolge und nil-Weiche sind Befund IA-04 der statischen Analyse vom
        2026-11-06. `CreateProjectFile` ist in der installierten IDE-Schnitt-
        stelle abstrakt (components/buildintf/projectintf.pas:575) und liefert
        laut Klassen-Doku nil, wenn kein Projektdatei-Beschreiber zur Endung
        passt (.inc, .json, .md, .sh - die Werkzeugbeschreibung nennt nur
        "e.g. a new .pas unit"). Vorher stand `RemoveUnit` und danach der
        Zugriff auf das Ergebnis: eine Access Violation im IDE-Hauptthread, also
        im Prozess des Nutzers, und die Einheit war da schon aus dem Projekt
        raus. Darum: erst das neue Objekt anlegen und pruefen, dann das alte
        entfernen. Die nil-Rueckgabe ist auf diesem Rechner nicht an der Quelle
        nachlesbar (lazproject.pas ist nicht installiert, geprueft mit dpkg -L
        lazarus-project); die Weiche kostet nichts und traegt die Meldung.

        Zweiter Teil desselben Befunds: schlaegt das Speichern fehl, ist der
        Projektzustand im Speicher bereits geaendert. Die Meldung darf dann nicht
        "fehlgeschlagen" sagen, sondern muss benennen, was gilt: geaendert im
        Projekt, Save fehlgeschlagen. } 
      pf := proj.CreateProjectFile(AFileName);
      if pf = nil then
        Exit('no project file type for this file: ' + AFileName +
             ' (extension "' + ExtractFileExt(AFileName) + '")');
      pf.IsPartOfProject := True;
      proj.RemoveUnit(i, False);
      proj.AddFile(pf, True);
      { Uses-Klausel aendert die .lpr im EDITOR; die muss auf Platte sein,
        bevor der naechste Build sie kompiliert. }
      LazarusIDE.DoSaveAll([]);
      if LazarusIDE.DoSaveProject([sfProjectSaving, sfQuietUnitCheck]) <> mrOK then
        Exit('uses clause updated in the open project, but saving the project file '
             + 'failed - save the project by hand before building: ' + AFileName);
      Exit('in project, uses clause updated: ' + AFileName);
    end;
  pf := proj.CreateProjectFile(AFileName);
  if pf = nil then
    Exit('no project file type for this file: ' + AFileName +
         ' (extension "' + ExtractFileExt(AFileName) + '")');
  pf.IsPartOfProject := True;
  proj.AddFile(pf, AAddToUses);
  if AAddToUses then LazarusIDE.DoSaveAll([]);
  if LazarusIDE.DoSaveProject([sfProjectSaving, sfQuietUnitCheck]) <> mrOK then
    Result := 'added, but saving the project failed';
end;

function TLMIdeApi.RemoveFileFromProject(const AFileName: string): string;
var
  proj: TLazProject;
  projDir: string;
  i: Integer;
begin
  Result := VirtualProjectWorkNote;
  if Result <> '' then Exit;
  Result := '';
  if not Available then Exit('IDE not available');
  proj := LazarusIDE.ActiveProject;
  if proj = nil then Exit('no project open');
  projDir := IncludeTrailingPathDelimiter(ExtractFilePath(proj.ProjectInfoFile));
  for i := 0 to proj.FileCount - 1 do
    if CompareText(ResolveInProjectDir(projDir, proj.Files[i].Filename),
                   ExpandFileName(AFileName)) = 0 then
    begin
      proj.RemoveUnit(i, True);
      LazarusIDE.DoSaveProject([sfProjectSaving, sfQuietUnitCheck]);
      Exit('');
    end;
  Result := 'not in project: ' + AFileName;
end;

{ Welche Form ein Suchpfad-Eintrag auf diesem Rechner hat. Zwei Mechanismen,
  beide gesondert: die Makro-Maschine der IDE (MacroIntf; sie kennt
  $(ProjOutDir), $(ProjectDir) und $(LazarusDir) genau so, wie der Bau der IDE
  sie sieht) und der Kern-Helfer ResolveProjectPathEntry (er kennt den
  Rueckstrich als Trenner, so wie ein Windows-Projekt schreibt, und die
  Laufwerkbuchstaben). Keine von beiden kann beides: an der Fixtur
  '..\..\onkel72_65' (Phase 65) gibt die Maschine einen Pfad mit Rueckstrichen
  drin zurueck, und an '$(ProjOutDir)' (Phase 66) gibt der Kern das Makro
  ungeloest zurueck, wenn er den Text der Projektdatei nicht kennt. In aForms
  stehen die geloesten Ordner, beide ohne abschliessenden Trenner. } 
procedure IdePathForms(const aEntry, aBaseDir: string; aForms: TStrings);
var
  q, why: string;
  okm: Boolean;
begin
  if aForms = nil then Exit;
  aForms.Clear;
  q := aEntry;
  okm := False;
  if IDEMacros <> nil then
    okm := IDEMacros.CreateAbsoluteSearchPath(q, aBaseDir);
  if okm and (Trim(q) <> '') then
    aForms.Add(ExcludeTrailingPathDelimiter(ExpandFileName(q)));
  q := aEntry;
  if not ResolveProjectPathEntry(aEntry, aBaseDir, q, why) then
    q := aEntry;
  if Trim(q) <> '' then
    aForms.Add(ExcludeTrailingPathDelimiter(ExpandFileName(q)));
end;

function TLMIdeApi.AddSearchPath(const APath: string; out AWritten: string): string;
var
  proj: TLazProject;
  sp, pf, ep: TStringList;
  i, j, k: Integer;
  p, base, w, rel: string;
begin
  Result := VirtualProjectWorkNote;
  if Result <> '' then
  begin
    AWritten := '';
    Exit;
  end;
  Result := '';
  AWritten := '';
  if not Available then Exit('IDE not available');
  proj := LazarusIDE.ActiveProject;
  if proj = nil then Exit('no project open');
  sp := TStringList.Create;
  { Der Duplikat-Pruef loest auf wie der Kern liest. Zweierlei ging vorher
    schief: die Projektdatei trennt mit ';' (PathSep ':' laesst einen
    Mehrfach-Eintrag als ein Stueck stehen, ein vorhandener Pfad waer nicht
    erkannt), und ein Eintrag in der Schreibweise der Projektdatei —
    '../../onkel72' mit Backslash — ist auf Linux kein Ordnername, den
    ExpandFileName versteht: der Vorhang fiel vom Arbeitsverzeichnis drueber
    (gemessen: '/home/muckl/lazarus_agent/build/..\..\onkel72'), also fand der
    Vergleich den laengst vorhandenen Ordner nie und setze ihn ein zweites Mal
    darunter. Geloesst wird jetzt mit demselben Kern-Helfer wie beim Lesen und
    Freigeben (ResolveProjectPathEntry in src/core/lm.projectpaths.pas): Backslash als
    Trenner, relativ zum Ordner der Projektdatei, Laufwerkbuchstabe bleibt ein
    Laufwerk. Pruef-Grundlage sind alle drei Suchpfad-Tragen der Projektdatei
    (Unit-Eintraege, Include-Pfade, Quelltextpfade — die Include-Trage heisst
    im Speicher `IncludePath`, in der Projektdatei steht sie als Tag
    `IncludeFiles`): die Phase 66 zeigte, dass ein Eintrag, der nur in der
    Include-Trage steht, dem Pruef fehlte und der Ordner ein zweites Mal
    darunter kam. Die vorhandenen Eintraege bleiben
    unangetastet — geschrieben wird
    nur der neue, und die Schreibweise der Datei wird nicht umgebaut. }
  base := ExtractFilePath(ActiveProjectFile);
  if base = '' then base := ExtractFilePath(ExpandFileName(proj.ProjectInfoFile));
  pf := TStringList.Create;
  ep := TStringList.Create;
  try
  IdePathForms(APath, base, pf);
  { Der geloeste Pfad, um den es geht: die Form der Maschine, falls sie einen
    Ordner daraus macht, sonst die des Kerns. } 
  p := APath;
  if pf.Count > 0 then p := pf[0];
  if (pf.Count > 1) and not DirectoryExists(pf[0]) then p := pf[1];
  SplitProjectPathList(proj.LazCompilerOptions.OtherUnitFiles, sp);
  SplitProjectPathList(proj.LazCompilerOptions.IncludePath, sp);
  SplitProjectPathList(proj.LazCompilerOptions.SrcPath, sp);
  for i := 0 to sp.Count - 1 do
  begin
    { Jeder vorhandene Eintrag mit beiden geloesten Formen gegen beide Formen
      des neuen: ohne das zaehlt ein Eintrag wie "$(ProjOutDir)" als etwas
      anderes als der Ordner, den die IDE dafuer benutzt, und ein Eintrag
      '..\..\onkel72' (Windows-Schreibweise) als etwas anderes als der Ordner,
      den der Kern darunter versteht — add_search_path setzte denselben Ordner
      ein zweites Mal unter die Liste. }
    IdePathForms(sp[i], base, ep);
    for j := 0 to ep.Count - 1 do
      for k := 0 to pf.Count - 1 do
        if CompareText(ep[j], pf[k]) = 0 then
        begin
          { Beide Seiten ohne abschliessenden Trenner verglichen, sonst sind
            '/pfad/bau' und '/pfad/bau/' zwei verschiedene Ordner. Die Meldung
            nennt den aufgeloesten Ordner, damit klar ist, welcher vorhandene
            Eintrag gemeint ist — die Projektdatei kennt ihn in ihrer eigenen
            Schreibweise. }
          Exit('already in search paths: ' + ep[j]);
        end;
  end;
  { Der neue Eintrag kommt in die Schreibweise zum Projektordner. Ein Projekt
    wird zwischen zwei Rechnern benutzt (gemessener echter Fall in
    /home/muckl/PDC/PDC_src: OtherUnitFiles
    "Z:\source\PDC\PDC_src\;Z:\source\PDC\lazarus_komponenten\..." in
    tests/dtus_calc_test/Project1.lpi; andere Projekte desselben Baums
    schreiben dieselbe Stufe als '..\..\..\lazarus_komponenten\...'): ein
    absoluter Pfad von
    diesem Rechner ist auf dem anderen nichts wert, ein relativer gilt auf
    beiden. Die Gegenrichtung (relativ -> geloest) liegt im Kern
    (ResolveProjectPathEntry in src/core/lm.projectpaths.pas) und ist dort in
    tests/test_roots.lpr getestet, und der Doppelvergleich oben loest beide
    Seiten auf — ein relativer Eintrag wird also wiedergefunden. Gibt es keine
    gemeinsame Wurzel (zwei Laufwerke), bleibt nur der absolute Pfad. }
  if RelativeSearchPathEntry(p, base, rel) then w := rel else w := p;
  AWritten := w;
  proj.AddSrcPath(w);
  LazarusIDE.DoSaveProject([sfProjectSaving, sfQuietUnitCheck]);
  finally
    sp.Free;
    pf.Free;
    ep.Free;
  end;
end;

function TLMIdeApi.OpenProject(const AFileName: string;
  ADiscardUnsaved: Boolean): string;
var
  note: string;
begin
  Result := '';
  if not Available then Exit('IDE not available');
  if not FileExists(AFileName) then Exit('file does not exist: ' + AFileName);
  note := VirtualProjectWorkNote;
  if note <> '' then
  begin
    if not ADiscardUnsaved then Exit(note);
    { Das Projekt, das hier im Weg steht, hat keine Datei auf der Platte, also
      gibt es nichts zu speichern und die IDE fragt nicht nach: ihr
      CloseEditorFile laeuft beim Projektschliessen ohne cfSaveFirst
      (ide/sourcefilemanager.pas:4422) und verwirft die Puffer, Project1 wird
      frei gegeben. Was verloren geht, ist nur das leere Standardprojekt. }
    if LazarusIDE.DoCloseProject <> mrOK then
      Exit('the unsaved project stayed open, so nothing was changed: ' + note);
  end;
  if LazarusIDE.DoOpenProjectFile(AFileName,
       [ofQuiet, ofAddToRecent, ofOnlyIfExists]) <> mrOK then
    Result := 'could not open project: ' + AFileName;
end;

function TLMIdeApi.CloseProject(ADiscardUnsaved: Boolean): string;
var
  note: string;
begin
  Result := '';
  if not Available then Exit('IDE not available');
  if LazarusIDE.ActiveProject = nil then Exit('no project open');
  note := VirtualProjectWorkNote;
  if (note <> '') and not ADiscardUnsaved then Exit(note);
  if LazarusIDE.DoCloseProject <> mrOK then
    Result := 'close cancelled (unsaved changes?)';
end;

function TLMIdeApi.BuildProject(ABuildAll: Boolean; out AErrors: TJSONArray;
  out AErrorCount, AWarnCount: Integer): string;
var
  mr: TModalResult;
  reason: TCompileReason;
  o: TJSONObject;
begin
  AErrors := TJSONArray.Create;
  AErrorCount := 0;
  AWarnCount := 0;
  Result := '';
  if not Available then
  begin
    FreeAndNil(AErrors);
    Exit('IDE not available');
  end;
  if LazarusIDE.ActiveProject = nil then
  begin
    FreeAndNil(AErrors);
    Exit('no project open');
  end;
  Result := UnsavableWorkNote;
  if Result <> '' then
  begin
    FreeAndNil(AErrors);
    Exit;
  end;
  if IsBuildRunning then
  begin
    FreeAndNil(AErrors);
    Exit('a build is already running; wait and use build_messages to read its output');
  end;
  if ABuildAll then reason := crBuild else reason := crCompile;
  { DoBuildProject arbeitet den Bau im IDE-Hauptthread zu Ende und meldet
    sein Ergebnis erst dann - der Aufruf blockiert also bis zum Bauende. }
  mr := LazarusIDE.DoBuildProject(reason, []);
  { Build-Ergebnis: nur Warnungen+Errors zurueckgeben (Knappheit). }
  CollectMessages(AErrors, AErrorCount, AWarnCount, mluWarning);
  if mr <> mrOK then
  begin
    if AErrorCount = 0 then
    begin
      o := TJSONObject.Create;
      o.Add('severity', 'error');
      o.Add('message', 'build failed (modal result ' + IntToStr(Integer(mr)) + ')');
      AErrors.Add(o);
      AErrorCount := 1;
    end;
    Result := 'build failed';
  end;
end;

function TLMIdeApi.ClearBuildMessages: string;
begin
  Result := '';
  if IDEMessagesWindow = nil then Exit('no messages window');
  IDEMessagesWindow.Clear;
end;

{ Debugger }

{ Debugger-Zugriff nur ueber die oeffentliche Package-API:
  DebugManager selbst ist IDE-intern und wird von der lazarus-Binary nicht
  exportiert. Packages steuern den Debugger ueber die IDE-Kommandos
  (ecPause, ecStepOver, ...), deren Enabled-Zustand zugleich die
  Debugger-Phase naeherungsbestimmt. }

function RunCmd(aCmdID: word; const aWhat: string): string;
var
  c: TIDECommand;
begin
  if IDECommandList = nil then Exit('IDE command list not ready');
  c := IDECommandList.FindIDECommand(aCmdID);
  if c = nil then Exit(aWhat + ': unknown command');
  c.DoOnUpdate;
  if not c.Enabled then Exit(aWhat + ': not available in current IDE state');
  if not c.Execute(nil) then Exit(aWhat + ': execution refused');
  Result := '';
end;

function CmdEnabled(aCmdID: word): Boolean;
var
  c: TIDECommand;
begin
  Result := False;
  if IDECommandList = nil then Exit;
  c := IDECommandList.FindIDECommand(aCmdID);
  if c = nil then Exit;
  c.DoOnUpdate;
  Result := c.Enabled;
end;

{ Ob die IDE einen Knopf in ihrem jetzigen Zustand annimmt, und wenn nicht, was
  dem Agenten zu tun bleibt. Ohne diese Frage antwortet ein verschoepter Start
  'started' und die Absage taucht erst spaeter in debugger_state auf. }
function CommandRefusal(aCmdID: word; const aWhat: string): string;
var
  c: TIDECommand;
begin
  Result := '';
  if IDECommandList = nil then Exit;
  c := IDECommandList.FindIDECommand(aCmdID);
  if c = nil then
  begin
    Result := aWhat + ': the IDE has no such command';
    Exit;
  end;
  c.DoOnUpdate;
  if not c.Enabled then
    Result := aWhat + ': the IDE will not take this step in its current state '
      + '(its own view of the debugger: ' + IdeApi.DbgStateName + '). Common '
      + 'reasons: the project has not been built yet, the IDE is busy with a '
      + 'question or a dialog, or another tool has the IDE at work. ide_windows '
      + 'names a question that waits, build_project builds what is missing, and '
      + 'debugger_state shows the state of a running session.';
end;

function TLMIdeApi.DbgStateName: string;
begin
  if (LazarusIDE = nil) then Exit('none');
  if LazarusIDE.ToolStatus = itBuilder then Exit('building');
  { Reihenfolge wichtig: ohne Debugger-Sitzung sind ecStepOver/ecPause
    teils trotzdem enabled (Start-Kommandos) -> erst ToolStatus pruefen. }
  if LazarusIDE.ToolStatus <> itDebugger then Exit('none');
  if CmdEnabled(ecPause) then Exit('running');
  if CmdEnabled(ecStepOver) then Exit('paused');
  Result := 'debugging';
end;

var
  _NoteLck: TCriticalSection = nil;
  _Note: string = '';

procedure TLMIdeApi.RememberNote(const aNote: string);
begin
  if _NoteLck = nil then _NoteLck := TCriticalSection.Create;
  _NoteLck.Enter;
  try
    _Note := aNote;
  finally
    _NoteLck.Leave;
  end;
end;

function TLMIdeApi.DeferredNote: string;
begin
  Result := '';
  if _NoteLck = nil then Exit;
  _NoteLck.Enter;
  try
    Result := _Note;
  finally
    _NoteLck.Leave;
  end;
end;

{ Ein eigener Thread, der die IDE-Aktion im Hauptthread anfordert und auf ihr
  Ergebnis wartet - nur damit der Anfragende nicht auf ihr Ergebnis wartet.
  Warum nicht die Warteschlange des Hauptthread (lm.maintread) direkt: von dort
  aus, wo die Werkzeuge arbeiten (naemlich im Hauptthread), wird eine
  eingereihte Arbeit sofort ausgefuehrt, die Warteschlange kennt keinen
  Aufschub. Und ein synchroner Aufruf hier waer der alte Fallstrick: die Aktion
  wartet auf das Hochkommen des Programms, dieser Schritt ist aber erst nach
  ihrer Rueckkehr an der Reihe - die IDE steht dann mit ihrem
  Fortschrittsfenster da, ohne dass je ein Programm startet. }
type
  TDeferredCmdThread = class(TThread)
  private
    FCmdID: Word;
    FWhat: string;
    procedure RunInMain;
  public
    constructor Create(aCmdID: Word; const aWhat: string);
    procedure Execute; override;
  end;

constructor TDeferredCmdThread.Create(aCmdID: Word; const aWhat: string);
begin
  inherited Create(True);          { laeuft erst nach Start }
  FreeOnTerminate := True;
  FCmdID := aCmdID;
  FWhat := aWhat;
end;

procedure TDeferredCmdThread.RunInMain;
var
  e: string;
begin
  e := IdeApi.RunIdeCommand(FCmdID, FWhat);
  if e = '' then
    IdeApi.RememberNote('the posted action "' + FWhat + '" ran; what the IDE '
      + 'did shows in debugger_state, editor_list or build_status')
  else
    IdeApi.RememberNote('the posted action "' + FWhat + '" said: ' + e);
end;

procedure TDeferredCmdThread.Execute;
begin
  { aTimeoutMs = 0 nimmt die globale Frist; ein Abbruch der Sitzung fuehrt zu
    keiner halben Antwort, sondern zu einem Bescheid, den debugger_state zeigt }
  if not RunOnMainThreadTimeout(@RunInMain, 0) then
    IdeApi.RememberNote('the posted action "' + FWhat + '" never reached the '
      + 'IDE main thread (the IDE is closing, this package was unloaded or the '
      + 'wait ran out) - nothing changed');
end;

function TLMIdeApi.StartCommandDeferred(aCmdID: Word; const aWhat: string): string;
var
  t: TDeferredCmdThread;
begin
  t := TDeferredCmdThread.Create(aCmdID, aWhat);
  t.Start;
  Result := '';
end;

function TLMIdeApi.RunIdeCommand(aCmdID: Word; const aWhat: string): string;
begin
  Result := RunCmd(aCmdID, aWhat);
end;

function TLMIdeApi.DebugStartDeferred: string;
begin
  { Erst die Frage, ob die IDE den Start annimmt: sonst steht hier 'started' und
    die Absage des IDE-Zustands liest man erst spaeter in debugger_state. }
  Result := CommandRefusal(ecRunWithDebugging, 'run with debugging');
  if Result <> '' then Exit;
  Result := StartCommandDeferred(ecRunWithDebugging, 'run with debugging');
end;

function TLMIdeApi.DbgRun: string;
begin
  { ecRunWithDebugging = Start + Run bis Stop/Exit. }
  Result := RunCmd(ecRunWithDebugging, 'run');
end;

function TLMIdeApi.DbgPause: string;
begin
  Result := RunCmd(ecPause, 'pause');
end;

function TLMIdeApi.DbgStepOver: string;
begin
  Result := RunCmd(ecStepOver, 'step over');
end;

function TLMIdeApi.DbgStepInto: string;
begin
  Result := RunCmd(ecStepInto, 'step into');
end;

function TLMIdeApi.DbgStepOut: string;
begin
  Result := RunCmd(ecStepOut, 'step out');
end;

function TLMIdeApi.DbgStop: string;
begin
  Result := RunCmd(ecStopProgram, 'stop');
end;

{ Breakpoint: oeffentlich nur als Toggle am Caret im Editor. }
function TLMIdeApi.DbgSetBreakpoint(const AFileName: string; ALine: Integer): string;
var
  idx: Integer;
  se: TSourceEditorInterface;
  e: string;
begin
  if ALine < 1 then Exit('line must be >= 1');
  idx := EditorIndexOfFile(AFileName);
  if idx < 0 then
  begin
    e := OpenFile(AFileName, ALine);
    if e <> '' then Exit(e);
    idx := EditorIndexOfFile(AFileName);
    if idx < 0 then Exit('could not open ' + AFileName);
  end;
  se := SourceEditorManagerIntf.SourceEditors[idx];
  if se = nil then Exit('editor lost');
  se.CursorTextXY := Point(1, ALine);
  Result := RunCmd(ecToggleBreakPoint, 'toggle breakpoint');
  if Result = '' then
    Result := 'breakpoint toggled at ' + AFileName + ':' + IntToStr(ALine) +
      ' (toggle semantics: an existing breakpoint on that line is removed)';
end;

{ Breakpoints stehen im Project-Session-File (.lps); die IDE haelt sie live,
  aber es gibt dafuer keine oeffentliche Package-API. Best effort: .lps
  parsen, falls vorhanden. }
function TLMIdeApi.DbgSessionFileName: string;
begin
  { Die IDE haelt Haltepunkte intern; eine geoeffnete Package-API dafuer fehlt
    (die Einheit debugmanager haengt an einem anderen Paketstrang). Deshalb
    wird die gespeicherte Projekt-Session gelesen - und ihr Name mitgegeben. }
  Result := '';
  if (LazarusIDE = nil) or (LazarusIDE.ActiveProject = nil) then Exit;
  Result := LazarusIDE.ActiveProject.ProjectSessionFile;
end;

function TLMIdeApi.DbgBreakpointList: TJSONArray;
var
  pr: TLazProject;
  lps: string;
  sl: TStringList;
  i: Integer;
  inBP: Boolean;
  o: TJSONObject;
  fn, ln: string;
  en: string;
begin
  Result := TJSONArray.Create;
  if (LazarusIDE = nil) or (LazarusIDE.ActiveProject = nil) then Exit;
  pr := LazarusIDE.ActiveProject;
  lps := pr.ProjectSessionFile;
  if (lps = '') or not FileExists(lps) then Exit;
  sl := TStringList.Create;
  try
    try
      sl.LoadFromFile(lps);
    except
      Exit;
    end;
    inBP := False;
    o := nil;
    for i := 0 to sl.Count - 1 do
    begin
      if Pos('<BreakpointList>', sl[i]) > 0 then inBP := True;
      if not inBP then Continue;
      if Pos('<Breakpoint ', sl[i]) > 0 then
      begin
        if o <> nil then Result.Add(o);
        o := TJSONObject.Create;
      end;
      if o = nil then Continue;
      if (Pos('Enabled=', sl[i]) > 0) and (o.Find('enabled') = nil) then
      begin
        en := 'True';
        if Pos('Enabled="False"', sl[i]) > 0 then en := 'False';
        o.Add('enabled', en = 'True');
      end;
      if (Pos('Source="', sl[i]) > 0) and (o.Find('file') = nil) then
      begin
        fn := sl[i];
        fn := Copy(fn, Pos('Source="', fn) + 8, Length(fn));
        fn := Copy(fn, 1, Pos('"', fn) - 1);
        o.Add('file', fn);
      end;
      if (Pos('LineNo="', sl[i]) > 0) and (o.Find('line') = nil) then
      begin
        ln := sl[i];
        ln := Copy(ln, Pos('LineNo="', ln) + 8, Length(ln));
        ln := Copy(ln, 1, Pos('"', ln) - 1);
        o.Add('line', StrToIntDef(ln, 0));
      end;
      if Pos('</Breakpoint>', sl[i]) > 0 then
      begin
        if o <> nil then Result.Add(o);
        o := nil;
      end;
      if Pos('</BreakpointList>', sl[i]) > 0 then Break;
    end;
    if o <> nil then Result.Add(o);
  finally
    sl.Free;
  end;
end;

{ --- Suche ueber die Projektdateien hinweg, ohne CodeTools -------------
  Noetig, weil CodeTools in dieser Umgebung Einheiten der RTL nicht aufloest:
  das installierte fpc-src 3.2.2 hat rtl/objpas als ORDNER, aber keine
  objpas.pas; die IDE meldet dann 'unit not found: ObjPas'
  (components/codetools/finddeclarationtool.pas:8434 mit dem Text aus
  components/codetools/codetoolsstrconsts.pas:125). }

procedure CollectSearchFiles(aList: TStrings);
var
  junk: TStringList;
begin
  junk := TStringList.Create;
  try
    CollectSearchFilesEx(aList, junk, junk, junk, nil);
  finally
    junk.Free;
  end;
end;

procedure CollectSearchFilesEx(aList, aBufferOnly, aUnresolved,
  aFromHistory: TStrings; aAmbiguous: TJSONArray);
var
  api: TLMIdeApi;
  i, k: Integer;
  nm, cwd: string;
  wanted, learned, anchors, hist, resolved, resolvedFull, histNames, existing, ambNames: TStringList;
  o: TJSONObject;
  ja: TJSONArray;

  function AddUnique(l: TStrings; const s: string): Boolean;
  begin
    Result := (s <> '') and (l.IndexOf(s) < 0);
    if Result then l.Add(s);
  end;

  function ResolveWith(const aName: string; aAnchorNames: TStrings;
    aWithCwd: Boolean; out aFull: string): Boolean;
  var
    m: Integer;
  begin
    aFull := '';
    { Das Arbeitsverzeichnis der IDE ist nur dann ein Anker, wenn der Aufrufer
      es ausdruecklich zulaesst: die IDE laeuft als Prozess irgendwo, und ein
      Zufallstreffer dort ist nicht die Projektquelle. }
    ExistingSourceFiles(aName, api.ActiveProjectFolder, aAnchorNames, learned,
      cwd, existing, aWithCwd);
    if existing.Count = 0 then Exit(False);
    aFull := existing[0];
    { Mehr als ein Ort mit demselben Tragenamen: der erste ist die Regel, keine
      Entscheidung. Was sonst noch gleich heisst, muss in die Antwort — der
      Nutzer sonst sucht und benennt in moeglichst der falschen Datei. }
    if (aAmbiguous <> nil) and (existing.Count > 1) and (ambNames.IndexOf(aName) < 0) then
    begin
      ambNames.Add(aName);
      o := TJSONObject.Create;
      o.Add('name', aName);
      o.Add('used', aFull);
      ja := TJSONArray.Create;
      for m := 1 to existing.Count - 1 do ja.Add(existing[m]);
      o.Add('also_exists', ja);
      aAmbiguous.Add(o);
    end;
    Exit(True);
  end;

  { Ein Durchgang ueber alle noch offenen Namen. aMark (darf nil sein) haelt
    fest, welche davon erst mit den Ordnern dieser Ankerliste gefunden wurden. }
  procedure RunPass(aAnchorNames: TStrings; aMark: TStrings;
    aWithCwd: Boolean);
  var
    j: Integer;
    one, f: string;
  begin
    for j := 0 to wanted.Count - 1 do
    begin
      one := wanted[j];
      if resolved.IndexOf(one) >= 0 then Continue;
      if not ResolveWith(one, aAnchorNames, aWithCwd, f) then Continue;
      AddUnique(aList, f);
      resolved.Add(one);
      resolvedFull.Add(f);
      if aMark <> nil then aMark.Add(one);
      AddUnique(learned, ExcludeTrailingPathDelimiter(ExtractFilePath(f)));
    end;
  end;

begin
  api := IdeApi;
  wanted := TStringList.Create;
  learned := TStringList.Create;
  anchors := TStringList.Create;
  hist := TStringList.Create;
  resolved := TStringList.Create;
  resolvedFull := TStringList.Create;
  histNames := TStringList.Create;
  existing := TStringList.Create;
  ambNames := TStringList.Create;
  try
    { Zu suchen ist: erst die offenen Editoren — ihr Ordner ist der, den die
      IDE sicher weiss — dann die Projektquellen. } 
    for i := 0 to api.EditorCount - 1 do
      AddUnique(wanted, api.EditorFileName(i));
    for i := 0 to api.ActiveProjectUnitCount - 1 do
      if api.ActiveProjectUnitIsPart(i) then
        AddUnique(wanted, api.ActiveProjectUnitName(i));
    cwd := api.WorkingDir;
    { Erster Durchgang: was einen direkten Anker hat (eigener Ordner, Projekt-
      ordner oder eine offene Datei mit demselben Tragenamen). Ein Fund leiht
      seinen Ordner den naechsten Namen desselben Projekts. Das
      Arbeitsverzeichnis der IDE ist hier noch nicht dabei: es ist der
      schwachste Anker, den es gibt — die IDE laeuft als Prozess irgendwo, und
      ein Zufallstreffer dort ist nicht die Projektquelle. Gemessen: die IDE
      arbeitet in /home/muckl, die Projektquellen liegen in /home/muckl/tmp. } 
    RunPass(wanted, nil, False);
    { Zweiter Durchgang: die uebrigen mit den Ordnern, die der erste gefunden
      hat — dieselbe Projektquelle liegt meist im selben Ordner. } 
    RunPass(wanted, nil, False);
    { Dritter Durchgang: ein nie gespeichertes Projekt kennt keinen eigenen
      Ordner, und seine Editoren koennen selbst nur den relativen Namen tragen
      (so wiederhergestellt aus der IDE-Sitzung). Dann leiht die IDE ihren
      Ordner aus ihrer eigenen Liste offener Dateien, die volle Pfade fuehrt —
      geprueft wird jeder Kandidat trotzdem mit FileExists. } 
    for i := 0 to wanted.Count - 1 do
      if resolved.IndexOf(wanted[i]) < 0 then Break;
    if wanted.Count > resolved.Count then
    begin
      api.RecentOpenFileNames(hist);
      anchors.Assign(wanted);
      for i := 0 to hist.Count - 1 do
        AddUnique(anchors, hist[i]);
      RunPass(anchors, histNames, False);
      { Letzter Anker: das Arbeitsverzeichnis der IDE. Nur fuer Namen, die sonst
        nirgends zu finden sind. }
      if wanted.Count > resolved.Count then
        RunPass(anchors, nil, True);
      { Und schliesslich die Frage, die keine Regel beantwortet: ein Name, der
        an mehreren Orten existiert, ist mehrdeutig. Gemeldet wird das erst jetzt,
        mit allen Orten zusammen — ein Durchgang fuer sich allein sieht immer nur
        einen. }
      if aAmbiguous <> nil then
      begin
        for i := 0 to resolved.Count - 1 do
        begin
          nm := resolved[i];
          if ambNames.IndexOf(nm) >= 0 then Continue;
          ExistingSourceFiles(nm, api.ActiveProjectFolder, anchors, learned,
            cwd, existing, True);
          if existing.Count < 2 then Continue;
          ambNames.Add(nm);
          o := TJSONObject.Create;
          o.Add('name', nm);
          o.Add('used', resolvedFull[i]);
          ja := TJSONArray.Create;
          for k := 0 to existing.Count - 1 do
            if not SameText(existing[k], o.Get('used', '')) then ja.Add(existing[k]);
          o.Add('also_exists', ja);
          aAmbiguous.Add(o);
        end;
      end;
    end;
    { Was uebrig bleibt: eine Quelle, die nur im Editor-Puffer existiert, oder
      eine, die die Suche nicht gesehen hat. Beides muss der Aufrufer melden. } 
    for i := 0 to wanted.Count - 1 do
    begin
      nm := wanted[i];
      if resolved.IndexOf(nm) >= 0 then Continue;
      if (api.EditorIndexOfSourceName(nm) >= 0) or (api.CodeBufferForFile(nm) <> nil) then
        AddUnique(aBufferOnly, nm)
      else
        AddUnique(aUnresolved, nm);
    end;
    if aFromHistory <> nil then
      for i := 0 to histNames.Count - 1 do
        AddUnique(aFromHistory, histNames[i]);
  finally
    ambNames.Free;
    existing.Free;
    resolvedFull.Free;
    histNames.Free;
    resolved.Free;
    hist.Free;
    anchors.Free;
    learned.Free;
    wanted.Free;
  end;
end;

function SourceTextForScan(const aFile: string; out aText, aOrigin: string): Boolean;
var
  idx: Integer;
  lines: TStringList;
  err: string;
begin
  aText := ''; aOrigin := '';
  Result := False;
  if aFile = '' then Exit;
  { Der Editor-Puffer zehlt, wenn er ungespeicherte Aenderungen traegt oder die
    Plattendatei fehlt — sonst steht auf der Platte mehr, als der Nutzer sieht.
    Ein leerer Puffer ist kein Lesefehler: eine gerade angelegte, noch leere
    Quelle hat nichts zu durchsuchen. } 
  idx := IdeApi.EditorIndexOfSourceName(aFile);
  if (idx >= 0) and (IdeApi.EditorModified(idx) or not FileExistsUTF8(aFile)) then
  begin
    aText := IdeApi.EditorText(idx);
    aOrigin := 'editor buffer';
    Exit(True);
  end;
  if IdeApi.CodeBufferIsModified(aFile) then
  begin
    aText := IdeApi.CodeBufferText(aFile);
    aOrigin := 'codetools buffer';
    Exit(True);
  end;
  lines := TStringList.Create;
  try
    if ReadTextLines(aFile, lines, err) then
    begin
      aText := lines.Text;
      aOrigin := 'disk';
      Result := True;
    end;
  finally
    lines.Free;
  end;
end;

function CollectDeclarationLines(const aIdent: string; aMax: Integer;
  aOut: TStringList): Integer;
const
  SRC_EXT: array[0..5] of string =
    ('.pas', '.pp', '.inc', '.lpr', '.dpr', '.p');
var
  files, buffers, unresolved, lines: TStringList;
  i, j, k: Integer;
  f, ext, txt, origin: string;

  procedure LookIn(const aName: string);
  var
    s: string;
    n: Integer;
  begin
    if Result >= aMax then Exit;
    if not SourceTextForScan(aName, txt, origin) then Exit;
    s := txt;
    lines.Text := s;
    for n := 0 to lines.Count - 1 do
      if DeclLineMatches(lines[n], aIdent) then
      begin
        aOut.Add(aName + ':' + IntToStr(n + 1) + ': ' + TrimRight(lines[n]));
        Inc(Result);
        if Result >= aMax then Exit;
      end;
  end;

begin
  Result := 0;
  if (aIdent = '') or (aOut = nil) or (aMax <= 0) then Exit;
  files := TStringList.Create;
  buffers := TStringList.Create;
  unresolved := TStringList.Create;
  lines := TStringList.Create;
  try
    CollectSearchFilesEx(files, buffers, unresolved, nil, nil);
    for i := 0 to files.Count - 1 do
    begin
      if Result >= aMax then Break;
      f := files[i];
      ext := LowerCase(ExtractFileExt(f));
      k := -1;
      for j := 0 to High(SRC_EXT) do
        if SRC_EXT[j] = ext then begin k := j; Break; end;
      if k < 0 then Continue;
      LookIn(f);
    end;
    { Eine Quelle, die nur im Editor-Puffer steht, hat meist noch keine Endung,
      aber sie ist die einzige Stelle, an der die IDE sie sieht. } 
    for i := 0 to buffers.Count - 1 do
    begin
      if Result >= aMax then Break;
      LookIn(buffers[i]);
    end;
  finally
    lines.Free;
    unresolved.Free;
    buffers.Free;
    files.Free;
  end;
end;

finalization
  FreeAndNil(_Api);
end.
