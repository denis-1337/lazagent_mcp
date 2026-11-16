{ lazagent_mcp – lm.log
  Logging-Fassade: Level-Filter, Ring-Buffer (für Panel-Debug-Tab), rotierende
  Log-Datei. Ebene 0 (pure RTL), headless testbar.

  Thread-Grenze (Befund LG-01 in findings_qwen_flash_unsloth_q6, 2026-11-06):
  Der Kern läuft mehrdrähtig — der Agent-Worker und die Terminal-Helfer
  schreiben, das IDE-Panel liest den Puffer im Hauptthread (Timer alle 80 ms).
  Der ganze Zustand (Level, Dateiname, Ring-Array, Kopf, Zähler) hing
  ungeschützt global herum: die String-Zuweisung ins Ring-Slot ist keine
  atomare Referenzumbuchung, `GRingCount` konnte über `GRingCap` steigen (der
  Leser läuft dann über ein Array-Ende), und `LogInit` legte das Array während
  eines laufenden Lesers um. Darum sitzt jetzt **eine** Sperre (`GLogCS`) um
  jedem Zugriff auf diesen Zustand; die Sperre wird in der
  `initialization`-Phase erzeugt und erst in der `finalization`-Phase
  freigegeben — lm.log hat keine Abhängigkeiten, wird also vor jeder anderen
  Unit initialisiert und nach jeder anderen finalisiert (der Controller, der
  beim Entladen noch loggt, findet die Sperre garantiert vor).

  Fehlerpfad (Befund LG-02): dasselbe Dokument zählte sechs Befunde in dieser
  Unit, zwei davon hoch. Der Datei-Zweig lief mit `$I+` und ohne try/except,
  ein Log-Fehler warf `EInOutError` bis in den Aufrufer zurück und überdeckte
  den eigentlichen Fehler — in Error-Handling-Pfaden und in `finally`-Blöcken
  der klassische Sekundärfehler. Jetzt: die Direktive `$I-` um den Datei-Zweig, `IOResult`
  als Frage, eine zusätzliche `try/except`-Weiche gegen alles, was die RTL
  trotzdem wirft, und ein Zähler (`LogIOErrorCount`), damit ein kaputtes Log
  sichtbar bleibt, statt zu verschwinden. Die Zeile landet in jedem Fall im
  Ring-Buffer, weil der **vor** dem Datei-Zweig geschrieben wird.

  Messungen der Runde 332 (Sonde `build/probe_r332_log.pas`; Protokolle
  `build/probe_r332_log_vor.log` vor der Korrektur, `build/probe_r332_log_nach.log`
  nachher, `build/probe_r332_log_alt.log` an der uebernommenen Fassung — die liegt
  unter `build/r332_alt/lm.log.pas` und wird mit `-dR332_ALT -Fubuild/r332_alt`
  gebaut, weil der Stand vor Runde 256 den Zaehler `LogIOErrorCount` nicht kennt):
  * LG-01, heutige Fassung: vier Schreiber je 2500 Zeilen, ein Leser 300 mal —
    17937 Zeilen gelesen, keine gerissene oder fremde Zeile, keine Ausnahme in
    Leser und Schreibern (131 ms). Dieselbe Sonde an der Fassung vor Runde 256,
    dort mit vier Schreibern je 400 Zeilen: 19940 Zeilen gelesen, **zwei Zeilen
    gerissen oder fremd**, **zwei Ausnahmen in den Schreibern** (9 ms). Die Last
    musste dort kleiner werden: mit der vollen Last blieb der Lauf stehen.
  * LG-02, heutige Fassung: Log-Datei in einem Verzeichnis ohne Schreibrecht,
    keine Ausnahme im Aufrufer, Zaehler fehlgeschlagener Schreibversuche 2. An der
    uebernommenen Fassung: `EInOutError: Access denied` bis in den Aufrufer, und
    der Zaehler fehlt dort ganz.
  * LG-03: drei Runden ueber der Ein-Megabyte-Grenze — vorher **eine** Generation
    und `.1` ohne eine einzige Zeile der zweiten Runde, nachher **drei**
    Generationen (`.1` traegt R2 und R3, `.2` traegt R1 und R2, `.3` traegt R1).
  * LG-04: zwei Zeilen im ersten Log, dann `LogInit` mit andrer Datei bei gleicher
    Kapazitaet — vorher **2 Zeilen** im Puffer, nachher **0**; `LogInit` mit
    demselben Namen behaelt die Zeilen weiter (1 Zeile).
  * LG-05: eine Datei ohne jede Berechtigung, eine Zeile geloggt — an der
    uebernommenen Fassung **Rotation unterblieben** (kein `.1` da) und `EInOutError`
    im Aufrufer; an der heutigen Fassung rotiert es, keine Ausnahme, Zaehler 0. Die
    Beschreibung des Befunds (FileOpen und FileSeek, stiller Ausfall) trifft die
    heutige Fassung nicht mehr: die Groessenpruefung oeffnet die Datei nicht.
  * LG-06: zwolf Zeilen aus vier Drahten — vorher nannte **keine** den Draht,
    nachher **alle zwolf**.
  * Kosten: 200 000 Zeilen in den Ring ohne Datei 358 ms nachher gegen 369 ms
    vorher und 325 ms an der alten Fassung; die Draht-Kennung kostet messbar
    nichts, je Zeile bleibt 1 us. }
unit lm.log;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, SyncObjs;

type
  TLogLevel = (llDebug, llInfo, llWarn, llError);

const
  LogLevelNames: array[TLogLevel] of string = ('DEBUG', 'INFO', 'WARN', 'ERROR');

{ Initialisiert Logging. aLogFile='' -> nur Ring-Buffer.
  aRingCapacity = Anzahl gehaltener Zeilen (Default 500). }
procedure LogInit(const aLogFile: string; aLevel: TLogLevel;
  aRingCapacity: Integer = 500);

procedure LogLn(aLevel: TLogLevel; const aMsg: string);

{ Ring-Buffer-Inhalt, älteste Zeile zuerst. }
function LogBufferAsString: string;

{ Zahl der Zeilen, die der Ring gerade haelt. Die Optionen-Seite meldet sie,
  damit ein Klick auf "Protokoll holen" eine ablesbare Zahl hinterlaesst und
  nicht nur ein Memo, dessen Inhalt man nicht zaehlen kann. }
function LogBufferLineCount: Integer;

{ Puffer leeren. LogInit mit derselben Kapazitaert behaelt die alten Zeilen
  (gewollt, damit ein Neuladen der Einstellungen den Log nicht loescht);
  Tests brauchen aber einen sauberen Schnitt. }
procedure LogClearBuffer;

{ Die Stufe stellen, ohne die Datei neu zu oeffnen: die Optionen-Seite speichert
  die Einstellungen mitten in der Sitzung, und ohne diesen Weg bliebe die Stufe
  bis zum naechsten IDE-Start die alte. }
procedure LogSetLevel(aLevel: TLogLevel);

function LogFileForTesting: string;

{ Zahl der fehlgeschlagenen Datei-Schreibversuche seit der letzten
  Initialisierung. Ein Log-Fehler wird gezaehlt, nicht geworfen (LG-02); die
  Zahl ist der Nachweis dafuer, dass er nicht kommentarlos verschwindet. }
function LogIOErrorCount: Integer;

implementation

const
  LOG_MAX_BYTES = 1048576; // 1 MB, dann -> .1

  { Befund LG-03 (statische Analyse, Schweregrad niedrig): **wie viele** Generationen
    erhalten bleiben. Vorher war `.1` die einzige Generation, eine vorhandene `.1`
    wurde ueberschrieben - von einer Woche Protokoll blieb genau ein Abschnitt.
    Die Grenze zaehlt die Generationen hinter der laufenden Datei. }
  LOG_MAX_GENERATIONS = 3;

var
  GLogCS: TCriticalSection;
  GLevel: TLogLevel = llInfo;
  GLogFileName: string = '';
  GRing: array of string;
  GRingCap, GRingCount, GRingHead: Integer;
  GIOErrors: Integer;
  GSlots: Integer;          { verteilte Draht-Nummern, nur innerhalb der Sperre }

threadvar
  GOwnSlot: Integer;        { die eigne Nummer dieses Drahtes, 0 = noch keine }

{ Der Aufrufer haelt die Sperre.
   Gedreht wird nach der Datei-Groesse, aber ohne die Datei zu oeffnen:
  `FileOpen` + `FileSeek` blockiert auf einer Rohrleitung (und auf jeder Datei,
  deren Oeffnen haengt), und es ist pro Zeile ein Anfragesystemaufruf mehr als
  noetig. `FindFirst` sieht die Groesse im Verzeichniseintrag.

  Die Generationen werden durchgereicht: dieaelteste faellt weg, `.2` wird zu `.3`,
  `.1` wird zu `.2`, die laufende Datei zu `.1` (Grenze `LOG_MAX_GENERATIONS`,
  Befund LG-03). Vorher war `.1` die einzige Generation und eine vorhandene `.1`
  wurde ueberschrieben; gemessen in `build/probe_r332_log_vor.log` (drei Runden
  ueber der Grenze: eine Generation, und die uebernommene ohne eine einzige Zeile
  der zweiten Runde) und nach der Korrektur in `build/probe_r332_log_nach.log`
  (drei Generationen, jede mit den Runden, die in ihr standen). Was derselbe Befund an zweiter Stelle nannte -
  parallel schreibende Draehte verlieren Zeilen an einen ormai benannten Inode -
  erledigt die Sperre: Rotation und Anhaengen liegen innerhalb derselben Sperre. }
procedure RotateIfNeeded;
var
  i: Integer;
  rec: TSearchRec;
begin
  if GLogFileName = '' then Exit;
  if FindFirst(GLogFileName, faAnyFile, rec) <> 0 then Exit;
  try
    if rec.Size <= LOG_MAX_BYTES then Exit;
    { von hinten nach vorne umbiegen, sonst verdeckt ein neuer Name einen alten }
    DeleteFile(GLogFileName + '.' + IntToStr(LOG_MAX_GENERATIONS));
    for i := LOG_MAX_GENERATIONS - 1 downto 1 do
      if FileExists(GLogFileName + '.' + IntToStr(i)) then
        RenameFile(GLogFileName + '.' + IntToStr(i),
                   GLogFileName + '.' + IntToStr(i + 1));
    RenameFile(GLogFileName, GLogFileName + '.1');
  finally
    FindClose(rec);
  end;
end;

{ Der Aufrufer haelt die Sperre und faengt Ausnahmen.
  Mit `$I-` wirft die RTL bei I/O-Fehlern nicht, sondern legt die Nummer in
  IOResult. Der Test auf Existenz und das Oeffnen sind eine Folge, bei der die
  Datei dazwischen verschwinden kann (TOCTOU, zweiter Teil von LG-02): fehlt
  das Anhaengen, wird neu angelegt. Ein Fehler im Anhaengen **und** im Neu-
  anlegen ist ein echter Fehler, keine Ausnahme. }
function AppendToFile(const s: string): Boolean;
var
  f: TextFile;
begin
  Result := False;
  {$I-}
  IOResult;            { ein Fehler aus einem anderen I/O-Pfad zaehlt nicht mit }
  AssignFile(f, GLogFileName);
  if FileExists(GLogFileName) then
    Append(f)
  else
    Rewrite(f);
  if IOResult <> 0 then
    Rewrite(f);        { TOCTOU: die Datei verschwand zwischen Test und Oeffnen }
  if IOResult = 0 then
  begin
    WriteLn(f, s);
    if IOResult = 0 then Result := True;
    CloseFile(f);
  end;
  IOResult;                       { nachziehen, was der Pfad hinterliess }
  {$I+}
end;

procedure LogInit(const aLogFile: string; aLevel: TLogLevel;
  aRingCapacity: Integer);
begin
  GLogCS.Enter;
  try
    { Befund LG-04: der Puffer hielt Zeilen aus einer andren Datei. Ein Zeuge
      aus dem einen Log im andren ist keine Erleichterung, sondern eine
      Verwechslung - der Puffer wird geleert, wenn die **Datei** wechselt.
      Derselbe Name mit neuer Stufe oder neuer Kapazitaet behaelt die alten
      Zeilen (gewollt: ein Neuladen der Einstellungen loescht das Log nicht). }
    if (GLogFileName <> aLogFile) and (GRingCap > 0) then
    begin
      GRingCount := 0;
      GRingHead := 0;
    end;
    GLogFileName := aLogFile;
    GLevel := aLevel;
    if aRingCapacity < 1 then aRingCapacity := 1;
    if aRingCapacity <> GRingCap then
    begin
      GRingCap := aRingCapacity;
      SetLength(GRing, GRingCap);
      GRingCount := 0;
      GRingHead := 0;
    end;
    GIOErrors := 0;
  finally
    GLogCS.Leave;
  end;
end;

function LogBufferLineCount: Integer;
begin
  GLogCS.Enter;
  try
    Result := GRingCount;
  finally
    GLogCS.Leave;
  end;
end;

procedure LogClearBuffer;
begin
  GLogCS.Enter;
  try
    GRingCount := 0;
    GRingHead := 0;
  finally
    GLogCS.Leave;
  end;
end;

procedure LogSetLevel(aLevel: TLogLevel);
begin
  GLogCS.Enter;
  try
    GLevel := aLevel;
  finally
    GLogCS.Leave;
  end;
end;

{ Die Draht-Kennung (Befund LG-06): ein Draht, den `TThread` erzeugt hat, zeigt
  seine Thread-Nummer, jeder andre Draht nimmt beim ersten Loggen eine kleine
  Nummer aus der Zaehlung. Die Draht-Variable sieht nur dieser Draht, die
  Zaehlung liegt innerhalb der Sperre. Gemessen: zwolf Zeilen aus vier Drahten,
  vorher nannte keine den Draht, nachher alle zwolf
  (`build/probe_r332_log_vor.log`, `build/probe_r332_log_nach.log`). }
function ThreadMark: string;
var
  t: TThread;
begin
  t := TThread.CurrentThread;
  if t <> nil then Exit('T' + IntToStr(t.ThreadID));
  if GOwnSlot = 0 then
  begin
    Inc(GSlots);
    GOwnSlot := GSlots;
  end;
  Result := 'T' + IntToStr(GOwnSlot);
end;

procedure LogLn(aLevel: TLogLevel; const aMsg: string);
var
  s: string;
  ok: Boolean;
begin
  GLogCS.Enter;
  try
    if aLevel < GLevel then Exit;
    { Befund LG-06: eine Zeile nannte ihren Draht nicht. Zwei Draehte schreiben
      durcheinander, und ohne die Kennung ist nicht zu rekonstruieren, welche
      Folge zusammengehoert. Ein Draht, den `TThread` erzeugt hat, nennt seine
      eigne Nummer; jeder andre Draht (der Hauptdraht, ein Draht aus einer
      fremden Bibliothek) bekommt beim ersten Loggen eine kleine Nummer in
      einer Draht-Variable. Die Unit bleibt reine RTL: das RTL dieser
      FPC-Ausfuehrung (3.2.2) stellt keine Draht-Nummer fuer alle Draehte
      bereit, der Bauabbruch hieß `Can't find unit Units used by lm.log`.
      Die Zeit bleibt Ortszeit ohne Zonen-Angabe - bewusste Grenze, in der
      Fundstueck-Notiz zu LG-06 begruendet: lm.session, lm.agent und die
      Anzeigetafel rechnen durchweg mit Ortszeit, und die Zeilenlaenge bleibt
      fuer die Leser im Panel gleich. }
    s := FormatDateTime('yyyy-mm-dd hh:nn:ss.zzz', Now) + ' [' +
         LogLevelNames[aLevel] + '] [' + ThreadMark + '] ' + aMsg;
    if GRingCap > 0 then
    begin
      GRing[GRingHead] := s;
      GRingHead := (GRingHead + 1) mod GRingCap;
      if GRingCount < GRingCap then Inc(GRingCount);
    end;
    if GLogFileName = '' then Exit;
    RotateIfNeeded;
    ok := False;
    try
      ok := AppendToFile(s);
    except
      { Der Logger ist kein Fehlerwerfer: was die RTL hier trotzdem wirft,
        endet in diesem Zaehler, nicht im Aufrufer (LG-02). }
      ok := False;
    end;
    if not ok then Inc(GIOErrors);
  finally
    GLogCS.Leave;
  end;
end;

function LogBufferAsString: string;
var
  i, idx: Integer;
  sl: TStringList;
begin
  { Vor LogInit gibt es keinen Ring. Ohne diese Grenze steht hier ein
    Modulo durch 0 (Run-Time-Fehler), wenn das Panel den Puffer vor dem
    ersten LogInit anzeigt. }
  if GRingCap <= 0 then Exit('');
  GLogCS.Enter;
  try
    if GRingCap <= 0 then Exit('');
    sl := TStringList.Create;
    try
      idx := (GRingHead - GRingCount + GRingCap) mod GRingCap;
      for i := 0 to GRingCount - 1 do
      begin
        sl.Add(GRing[idx]);
        idx := (idx + 1) mod GRingCap;
      end;
      Result := sl.Text;
    finally
      sl.Free;
    end;
  finally
    GLogCS.Leave;
  end;
end;

function LogFileForTesting: string;
begin
  GLogCS.Enter;
  try
    Result := GLogFileName;
  finally
    GLogCS.Leave;
  end;
end;

function LogIOErrorCount: Integer;
begin
  GLogCS.Enter;
  try
    Result := GIOErrors;
  finally
    GLogCS.Leave;
  end;
end;

initialization
  GLogCS := TCriticalSection.Create;

finalization
  FreeAndNil(GLogCS);

end.
