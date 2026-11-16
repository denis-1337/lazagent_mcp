{ lazagent_mcp – lm.procutil
  Den Exit-Status eines Prozesses so melden, dass ein Modell ihn nicht
  missversteht. fcl-process: ExitCode ist 0, wenn ein Programm durch ein
  Signal endet (Absturz, kill) – „exit=0“ liest sich fuer das Modell wie
  Erfolg. Die Signalnummer steckt nur im Roh-Status von waitpid.
  Ebene 0, headless testbar. }
unit lm.procutil;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, process;

const
  { Kein geholter waitpid-Status: weder Exit-Zahl noch Signal. }
  RAW_STATUS_UNKNOWN = Low(Integer);

  { Die vier Bedeutungen eines geholten waitpid-Status.  `END_KIND_UNKNOWN`
    heisst: das Ende ist nicht geholt, die Zahl an der Stelle ist keine
    Aussage.  `END_KIND_STOPPED` und `END_KIND_CONTINUED` melden ein Kind, das
    **nicht geendet** hat: der waitpid-Status eines gestoppten Kindes traegt im
    unteren Byte $7F, den eines fortgesetzten $13 (die Signalnummer steht im
    oberen Byte).  Beides faellt nicht unter "von einem Signal beendet". }
  END_KIND_UNKNOWN = 0;
  END_KIND_EXIT = 1;
  END_KIND_SIGNAL = 2;
  END_KIND_STOPPED = 3;
  END_KIND_CONTINUED = 4;

  { Die zwei unteren Bytes, an denen die beiden Nicht-Ende-Formen zu erkennen
    sind, und der Bereich, in dem auf Linux eine Signalnummer liegt. }
  STOP_STATUS_MARKER = $7F;
  CONTINUED_STATUS_MARKER = $13;
  LOWEST_REAL_SIGNAL = 1;
  HIGHEST_REAL_SIGNAL = 64;

{ Signalnamen, die bei Programmen wirklich vorkommen (Absturz, kill). }
function SignalName(aSignal: Integer): string;

{ Was der geholte waitpid-Status bedeutet: einer der vier END_KIND-Werte oben.
  Die Sonde dieser Runde (build/probe_r317_stop.log) zeigt, dass die zwei
  Nicht-Ende-Formen von fcl-process **nicht** geliefert werden: ein mit
  SIGSTOP gestopftes Kind (Zustand T in /proc) bleibt nach fcl-process
  `Running=1` mit dem Platzhalter als Roh-Status.  Die Formen kommen aus dem
  waitpid-Aufruf selbst (WUNTRACED) und damit aus jeder Stelle, die einen
  Status direkt einsammelt. }
function EndKindOf(aRawStatus: Integer): Integer;

{ waitpid-Status (Unix): die Signalnummer, **die ein Ende gemeldet hat**; 0 bei
  regulaerem Exit, bei einem ungeholten Status und bei den zwei Formen, die kein
  Ende melden (gestoppt $7F, fortgesetzt $13).  Ein negativer Wert ist die
  Signalnummer, die fcl-process nach eignem `Terminate` meldet.  Vor der Korrektur
  lief die Maske auch durch die Nicht-Ende-Formen: der Status 127 eines
  gestoppten Kindes wurde zur Signalnummer 127, fuer die es keinen Namen gibt
  (`units/core.lm.procutil.md`, Befund PU-07). }
function SignalOfStatus(aRawStatus: Integer): Integer;

{ Die exit-Zeile fuer das Modell: 'exit=3' oder
  'exit=-1 (killed by signal 11 SIGSEGV)'. }
function ExitLine(aExitCode, aRawStatus: Integer): string;

{ Eigenes Home-Verzeichnis, '' wenn nicht feststellbar. FPC 3.2.2 hat kein
  GetHomeDir in SysUtils; HOME (Unix) bzw. USERPROFILE (Windows) ist der
  Weg, den auch eine Shell nimmt. }
function UserHomeDir: string;

{ Fuehrt ein fuehrendes '~' / '~/' in einen echten Pfad ueber. Ein Modell
  schreibt '~/skript.sh', weil das die uebliche Notation ist; fcl-process
  und exec kennen keine Tilde und melden 'Executable not found: "~/...'
  ohne Hinweis. '~user' wird nicht angefasst. }
function ExpandUserHome(const aPath: string): string;

{ Kommando mit Pfadteil relativ zum angegebenen cwd suchen.
  fcl-process sucht ein Programm im Ordner des Aufrufers, nicht im cwd des
  Prozesses: './prog' mit cwd=<ordner> findet sonst nichts. Nackte Namen
  bleiben bei der PATH-Suche - eine Shell fuehrt ein Programm aus dem
  aktuellen Ordner auch nur mit './' aus. }
function ResolveCommand(const aCmd, aCwd: string): string;

{ Exit-Code und Roh-Status eines beendeten Prozesses, sicher gelesen.
  Nicht zu holen ist der Roh-Status auf einer Plattform ohne dieses Wort,
  wenn fcl-process wirft, und solange der Prozess noch nicht abgeholt ist.
  In allen drei Faellen steht der eingebaute Unbekannt-Wert
  `RAW_STATUS_UNKNOWN` von oben, **nicht** die -1: fcl-process selbst meldet
  -1, solange das Ende nicht abgeholt ist, und das ist ein Platzhalter, keine
  Signalnummer. Messung in Runde 313 mit build/probe_r313_rohstatus an
  '/bin/sh -c kill -SEGV': vor dem Abholen -1, nach dem Abholen 139
  (= 11 mit dem Core-Bit 128), der Exit-Code bleibt dabei 0. Uebernommen wie
  eine Signalnummer wurde daraus die falsche Tatsache 'killed by signal 1'
  (SIGHUP) fuer einen Prozess, der mit dem Segmentierungsfehler endete.
  Wer den Unbekannt-Wert liest, kann nachfragen: eine Sitzung holt das Ende
  beim naechsten Blick nach (src/core/lm.term.pas:555-563).  Fuer den Fall
  ohne abgeholtes Ende gilt beides als keine Aussage: der Roh-Status auf
  Unbekannt und der Exit-Code auf -1, nicht auf die 0 von fcl-process. }
procedure ProcessStatus(aProc: TProcess; out aExitCode, aRawStatus: Integer);

const
  { Frist, die eine Stelle auf das abgeholte Ende eines Prozesses warten
    darf.  Sie ist keine Verzoenerung: sie laeuft nur, solange das Ende
    nicht zu holen ist, und endet normalerweise nach dem ersten Blick, denn
    ein beendetes Kind ist ein verwaistes Kind, und waitpid kommt sofort
    zurueck.  Gemessen in build/probe_r313_endabholung an 120
    abstuerzenden Sitzungen.  Die alte Quelle (keine Frist, kein Schutz)
    nennt **in 17 von 120 Faellen ein erdachtes SIGHUP**
    (`exit=-1 (killed by signal 1)`) statt des Segmentierungsfehlers - aber
    nur unter Last, vierundzwanzig Lastprozesse auf acht Kernen
    (build/probe_r313_endabholung_vorrunde_last.log: 103 richtig, 17
    erfunden).  Unbelastet tritt der Wettlauf nicht auf (dieselbe Quelle,
    120 von 120 richtig, build/probe_r313_endabholung_vorrunde_unbelastet.log).
    Mit der Frist nennen auch unter Last alle 120 ihr Ende
    (build/probe_r313_endabholung_nachher_last.log).  In der Zwischenstufe
    - nur der Schutz, noch keine Frist - war die Meldung eine Luecke statt
    einer Luege: `exit=-1` ohne jedes Signal in 18 von 120 Faellen
    (build/probe_r313_endabholung_vorher.log).  Der Wettlauf ist also eine
    Lastfolge; die Frist nimmt ihn, nicht die Last. }
  END_STATUS_LIMIT_MS = 5000;

{ Holt das Ende eines Prozesses innerhalb einer Frist ein und liest erst dann
  den Status.  Ein Ende ist erst dann eine Tatsache, wenn es abgeholt ist:
  fcl-process holt es beim Blick auf `Running` ab (ein waitpid ohne Warten),
  und erst danach ist der Roh-Status die Zahl des Endes.  Vorher meldet
  fcl-process den Platzhalter -1, und der Weg durch `SignalOfStatus` machte
  daraus ein behauptetes SIGHUP (Messung in build/probe_r313_rohstatus: vor
  dem Abholen -1, nach dem Abholen 139).

  Der Rueckgabewert sagt, ob das Ende innerhalb der Frist abgeholt ist; bis
  zum Ablauf der Frist gilt der Unbekannt-Wert, und damit gilt auch der
  Exit-Code als keine Aussage (ProcessStatus).  Ein noch laufender Prozess
  wird nicht fuer beendet erklaert: die Frist laeuft aus, ohne eine Tatsache
  zu liefern.  }
function WaitEndStatus(aProc: TProcess; aLimitMs: Integer;
  out aExitCode, aRawStatus: Integer): Boolean;

{ --- Prozessbaeume -------------------------------------------------------
  TProcess.Terminate trifft nur das direkte Kind. Startet das Kind aber ein
  eigenes Programm - 'sh -c "sleep 40"' ist der alltaegliche Fall -, lebt der
  Enkel weiter, und der Enkel haelt die Ausgabeleitung offen: ein Leser bleibt
  im Read stecken, bis der Enkel von selbst fertig wird. Gemessen in Runde 238
  (build/probe_r238_term.log): 39983 ms fuer 'sh -c "echo $$; sleep 40"' gegen
  51 ms fuer 'sleep 40' ohne Zwischen-Shell. Die Zahl der Enkel ist dabei egal,
  gewartet wird die volle Lebenszeit. }

const
  { Die Nachfrist zwischen dem sauberen und dem harten Signal. }
  PROC_STOP_GRACE_MS = 300;
  PROC_SIGTERM = 15;
  PROC_SIGKILL = 9;
  { Hochstzahl der Prozesse, die ein Baum hochstens liefert: ein Prozess,
    der unaufhoerlich Kinder zeugt, darf die Suche nicht endlos machen.
    Tiefer als zehn Ebenen legt lazagent nichts an. }
  PROC_TREE_MAX_PIDS = 64;
  PROC_TREE_MAX_DEPTH = 10;

{ Die direkten lebenden Kinder von aPid in aOut (Nummern als Text). Ein
  Prozess, der schon beendet aber noch nicht abgeholt ist (Zustand 'Z'), ist
  kein Kind mehr: er haelt nichts offen, und ein Signal trifft nichts. Ohne
  /proc bleibt aOut leer. }
procedure AddDirectChildPids(aPid: Integer; aOut: TStrings);

{ Die Zahl der lebenden Prozesse in dem Baum, der an aPid haengt - aPid
  selbst mitgezaehlt, ein Prozess, der nur noch auf seine Abholung wartet,
  nicht. Ein Baum ohne aPid zaehlt 0. }
function CountProcessTree(aPid: Integer): Integer;

{ aSignal an jeden lebenden Prozess des Baums, die tiefsten zuerst. Gibt die
  Zahl der Prozesse zurueck, die die Signalnummer erreicht hat. }
function SignalProcessTree(aPid, aSignal: Integer): Integer;

{ Beendet den Baum unter aPid: SIGTERM, Nachfrist PROC_STOP_GRACE_MS, dann
  SIGKILL fuer alles, was noch lebt. Gibt die Zahl der Prozesse zurueck, die
  nach dem harten Signal noch leben (0 = der Baum ist weg). Ohne /proc ist
  nichts zu machen; dann -1. }
function StopProcessTree(aPid: Integer): Integer;

{ Setzt das FD_CLOEXEC-Brill auf genau den Dateideskriptor dieses Prozesses, der
  den lauschenden TCP-Sockel von aPort haelt. Ein Programm, das die IDE unter dem
  Debugger startet, erbt diesen Sockel sonst: der MCP-Hafen bleibt besetzt, auch
  wenn die IDE laengst neu gestartet werden soll (LIMITATIONS Punkt 22). Eine
  pauschale Runde ueber alle Dateideskriptoren erwischt auch die Pipes des
  Debuggers, deshalb die Suche ueber die Inode aus /proc/net/tcp und die eigenen
  Dateideskriptoren. Ohne /proc tut sich nichts; aNote sagt immer, was passiert
  ist, und die Zahl der markierten Sockel ist das Ergebnis. }
function MarkListeningSocketCloseOnExec(aPort: Integer;
  out aNote: string): Boolean;

implementation

{$IFDEF UNIX}
{
  fpOpen/fpRead/fpClose/fpKill: /proc lesen und ein Signal an einen Prozess
  der Prozessnummer nach schicken. Das Muster nimmt auch lm.policy.pas
  (Zeile 12-14) vor: die Unit bleibt auch ohne diese Unit baubar. }
uses
  baseunix;
{$ENDIF}

function UserHomeDir: string;
var
  h: string;
begin
  h := GetEnvironmentVariable('HOME');
  {$IFDEF WINDOWS}
  if h = '' then h := GetEnvironmentVariable('USERPROFILE');
  {$ENDIF}
  Result := ExcludeTrailingPathDelimiter(h);
end;

function ExpandUserHome(const aPath: string): string;
var
  home: string;
begin
  Result := aPath;
  if (Length(aPath) = 0) or (aPath[1] <> '~') then Exit;
  { '~user/...' ist die Tilde eines anderen Nutzers - die aufzuloesen waere
    eine Raten, kein Auflösen. }
  if (Length(aPath) > 1) and (aPath[2] <> PathDelim) and (aPath[2] <> '/') then Exit;
  home := UserHomeDir();
  if home = '' then Exit;
  if Length(aPath) = 1 then
    Exit(home);
  Result := home + Copy(aPath, 2, Length(aPath));
end;

function ResolveCommand(const aCmd, aCwd: string): string;
begin
  Result := ExpandUserHome(aCmd);
  if (aCwd = '') or (Result = '') then Exit;
  { Nackte Namen bleiben bei der PATH-Suche - eine Shell fuehrt ein
    Programm aus dem aktuellen Ordner auch nur mit './' aus. }
  if (Pos(PathDelim, Result) = 0) and (Pos('/', Result) = 0) then Exit;
  if (Result[1] = '/') or (ExtractFileDrive(Result) <> '') then Exit;
  Result := IncludeTrailingPathDelimiter(aCwd) + Result;
end;

function SignalName(aSignal: Integer): string;
begin
  case aSignal of
    2: Result := 'SIGINT';
    4: Result := 'SIGILL';
    6: Result := 'SIGABRT';
    8: Result := 'SIGFPE';
    9: Result := 'SIGKILL';
    11: Result := 'SIGSEGV';
    13: Result := 'SIGPIPE';
    15: Result := 'SIGTERM';
    18: Result := 'SIGCONT';
    19: Result := 'SIGSTOP';
    20: Result := 'SIGTSTP';
  else
    Result := '';
  end;
end;

function EndKindOf(aRawStatus: Integer): Integer;
begin
  if aRawStatus = RAW_STATUS_UNKNOWN then Exit(END_KIND_UNKNOWN);
  if aRawStatus < 0 then
    { eine negative Zahl meldet fcl-process nach eignem `Terminate`: die Nummer
      des gesandten Signals, das Kind ist beendet }
    Exit(END_KIND_SIGNAL);
  { Die zwei Marken sitzen im vollen unteren Byte: ein durch ein Signal beendetes
    Kind hat namlch das Signal im unteren Byte **und** das Core-Bit $80 darin, ein
    unteres Byte bis $FF ist also ein Ende.  Gemessen in
    build/probe_r317_stop_nach.log, Teil 4: das Statuswort eines mit SIGSTOP
    angehaltenen Kindes ist 4991 = 19*256 + $7F (unteres Byte $7F, oheres Byte 19),
    das eines mit SIGKILL beendeten ist 9. }
  if (aRawStatus and $FF) = STOP_STATUS_MARKER then Exit(END_KIND_STOPPED);
  if (aRawStatus and $FF) = CONTINUED_STATUS_MARKER then Exit(END_KIND_CONTINUED);
  if (aRawStatus and $7F) <> 0 then Exit(END_KIND_SIGNAL);
  Exit(END_KIND_EXIT);
end;

function SignalOfStatus(aRawStatus: Integer): Integer;
var
  kind: Integer;
begin
  { fcl-process meldet zwei Formen. Der waitpid-Status: unteres Byte 0 =>
     regulaerer Exit-Code, sonst die Signalnummer (das Core-Dump-Bit $80
     zaehlt nicht zur Nummer). Und nach TProcess.Terminate: die negative
     Signalnummer. Beides ist ein Ende.  Die zwei Formen des gestoppten und des
     fortgesetzten Kindes melden **kein** Ende und tragen deshalb keine
     Signalnummer in dieser Funktion - ihre Signalnummer steht im oberen Byte
     und wird von `ExitLine` aus dem Status selbst gelesen. }
  kind := EndKindOf(aRawStatus);
  if (kind = END_KIND_UNKNOWN) or (kind = END_KIND_EXIT) then Exit(0);
  if kind <> END_KIND_SIGNAL then Exit(0);
  if aRawStatus < 0 then Exit(-aRawStatus);
  Result := aRawStatus and $7F;
end;

function ExitLine(aExitCode, aRawStatus: Integer): string;
var
  kind, sig: Integer;
  nm: string;
begin
  kind := EndKindOf(aRawStatus);
  if kind = END_KIND_STOPPED then
    begin
      { Ein Kind, das gestoppt wurde, hat nicht geendet. Die Nummer im oberen
        Byte ist das Signal, das es angehalten hat.  Gemessen vorher: der Status
        127 meldete 'killed by signal 127', ebenso das Statuswort 4991, das
        der Kernel fuer ein mit SIGSTOP angehaltenes Kind liefert (gemessen in
        build/probe_r317_stop_vor.log Teil 4: waitpid mit WUNTRACED gibt 4991,
        das Kind steht in T; dasselbe Wort meldete 'killed by signal 127'). }
      sig := (aRawStatus shr 8) and $FF;
      nm := SignalName(sig);
      if nm <> '' then nm := ' ' + nm;
      if (sig < LOWEST_REAL_SIGNAL) or (sig > HIGHEST_REAL_SIGNAL) then
        Exit('exit=-1 (stopped; the child did not end)');
      Exit('exit=-1 (stopped by signal ' + IntToStr(sig) + nm +
        '; the child did not end)');
    end;
  if kind = END_KIND_CONTINUED then
    Exit('exit=-1 (continued; the child did not end)');
  if kind = END_KIND_UNKNOWN then
    { kein geholtes Ende: keine Zahl an der Stelle ist eine Aussage }
    Exit('exit=-1');
  sig := SignalOfStatus(aRawStatus);
  if (kind = END_KIND_SIGNAL) and ((sig < LOWEST_REAL_SIGNAL) or (sig > HIGHEST_REAL_SIGNAL)) then
    { die Nummer liegt ausserhalb des Bereichs, in dem ein Signal liegen kann:
      kein Grund zu behaupten, ein Signal habe das Kind beendet }
    Exit('exit=-1 (ended by an unrecognised status ' + IntToStr(aRawStatus) + ')');
  if sig = 0 then
    Exit('exit=' + IntToStr(aExitCode));
  { Ein abgestuerztes Programm hatte keinen Exit-Code; ExitCode ist hier 0,
    und 'exit=0' liest sich fuer das Modell wie Erfolg. }
  nm := SignalName(sig);
  if nm <> '' then nm := ' ' + nm;
  Result := 'exit=-1 (killed by signal ' + IntToStr(sig) + nm + ')';
end;

procedure ProcessStatus(aProc: TProcess; out aExitCode, aRawStatus: Integer);
var
  ec, raw: Integer;
begin
  { Runde 316: beide Ausgabegroessen entstehen in Zwischenwerten und werden
    am Ende auf einmal gesetzt.  Ruft ein Aufrufer die Ausgabegroessen direkt
    an die Felder eines Objekts, das ein anderer Faden liest, war der Stand
    dazwischen lesbar: zuerst die Zahl (0, solange fcl-process das Ende nicht
    geholt hat), dann der Roh-Status.  Der Leser sah ein Paar aus einer Zahl
    ohne geholtes Ende und meldete `exit=0`.  Gemessen in
    build/probe_r316_vor.log: 5897105 solche Meldungen in 400 Sitzungen, die
    mit 5 enden. }
  ec := -1;
  raw := RAW_STATUS_UNKNOWN;
  if aProc = nil then
  begin
    aExitCode := ec;
    aRawStatus := raw;
    Exit;
  end;
  try
    ec := aProc.ExitCode;
  except
    ec := -1;
  end;
  {$IFDEF UNIX}
  { Runde 316, zweiter Schritt: auf Unix wird die Zahl **aus dem Roh-Status**
    gelesen, nicht aus einer zweiten Abfrage von fcl-process.  Die Sonde
    dieser Runde (build/probe_r316_verlauf.log) zeigt die zwei Staende eines
    Kindes, das mit 5 endet: beim Laufen (Exit-Code 0, Roh-Status -1), nach
    dem Abholen (Exit-Code 5, Roh-Status 1280).  Liest die Einheit beide
    Zahlen nacheinander und holt in diesem Augenblick ein anderer Faden mit
    seinem `Running`-Blick das Ende ab, kommt die Zahl vom Stand vor dem
    Abholen und der Roh-Status vom Stand danach - ein Paar aus zwei Welten,
    das als `exit=0` endgueltig an der Sitzung stehen blieb
    (build/probe_r316_nach.log: 1 von 400 Sitzungen mit dieser letzten
    Meldung).  Ein einzelner Gegriff auf den Roh-Status und die Zahl daraus
    kann diesen Riss nicht haben. }
  try
    raw := aProc.ExitStatus;
  except
    raw := RAW_STATUS_UNKNOWN;
  end;
  { Der Platzhalter von fcl-process fuer das noch nicht abgeholte Ende ist
    keine Signalnummer: die negative Zahl wird von `SignalOfStatus` als von
    uns gesendetes Signal gelesen und macht aus einem offenen Ende ein
    behauptetes SIGHUP. Eine wirklich durch SIGHUP beendete Meldung kommt in
    der positiven Form (waitpid-Status 1), unsere eignen Signale meldet
    fcl-process als negative Nummer des gesendeten Signals - gemessen in
    build/probe_r313_terminate mit Terminate(0), Terminate(15) und
    Terminate(1), die alle -15 ergaben. }
  if raw = -1 then
    raw := RAW_STATUS_UNKNOWN;
  { Gehoert das Ende nicht abgeholt, ist auch der Exit-Code keine Aussage:
    fcl-process liefert 0, solange das Kind laeuft oder das Ende nicht
    geholt ist, und 'exit=0' liest sich fuer das Modell wie Erfolg.  Gemessen
    in build/probe_r313_rohstatus (Exit-Code 0 vor und nach dem Abholen, der
    Roh-Status -1 vor und 139 nach dem Abholen) und in der Suite
    `TestProcessStatusBeforeCollectIsNoSignal`, die vor der Korrektur
    'exit=0' meldete. }
  if raw = RAW_STATUS_UNKNOWN then
    ec := -1
  else if raw < 0 then
    { eine negative Zahl meldet fcl-process nach eignem `Terminate`: das ist
      die Nummer des gesandten Signals, kein Exit-Code }
    ec := -1
  else if (raw and $7F) <> 0 then
    { das Kind ist durch ein Signal beendet (unteres Byte die Nummer, das
      Core-Bit $80 zaehlt nicht zur Nummer): es gibt keinen Exit-Code }
    ec := -1
  else
    ec := raw shr 8;
  {$ENDIF}
  aExitCode := ec;
  aRawStatus := raw;
end;

function WaitEndStatus(aProc: TProcess; aLimitMs: Integer;
  out aExitCode, aRawStatus: Integer): Boolean;
var
  t0: Int64;
  waited: QWord;
begin
  t0 := Int64(GetTickCount64);
  ProcessStatus(aProc, aExitCode, aRawStatus);
  Result := aRawStatus <> RAW_STATUS_UNKNOWN;
  waited := 0;
  while (not Result) and (aProc <> nil) and (Int64(waited) < Int64(aLimitMs)) do
  begin
    { `Running` ist der Blick, der abholt: fcl-process ruft dabei waitpid
      ohne Warten auf.  Ist der Prozess noch nicht abgeholt, bleibt der
      Roh-Status der Platzhalter, und es wird erneut gesehen. }
    if not aProc.Running then
    begin
      ProcessStatus(aProc, aExitCode, aRawStatus);
      Result := aRawStatus <> RAW_STATUS_UNKNOWN;
    end;
    if Result then Exit;
    Sleep(20);
    waited := GetTickCount64 - t0;
  end;
end;

{$IFDEF UNIX}
{ Eine /proc-Datei lesen. Ihre Groesse steht nicht im Verzeichniseintrag,
  also wird bis zum Ende gelesen, nicht nach Groesse. }
function ReadProcEntry(const aName: string): string;
var
  fh: PtrInt;
  n: LongInt;
  buf: array[0..4095] of Char;
begin
  Result := '';
  fh := fpOpen(PChar(aName), O_RDONLY, 0);
  if fh < 0 then Exit;
  try
    n := fpRead(fh, buf, SizeOf(buf) - 1);
    if n > 0 then
      begin
        buf[n] := #0;
        Result := StrPas(buf);
      end;
  finally
    fpClose(fh);
  end;
end;

{ Elternnummer und Zustand aus /proc/<pid>/stat. Der Name des Prozesses steht
  in Klammern und kann Klammern enthalten, deshalb hinter der letzten.
  Dahinter kommt erst der Zustand ('R', 'S', 'D', 'Z', ...), dann die
  Elternnummer. Ein Prozess im Zustand 'Z' ist beendet und wartet nur auf
  seinen Vater: er haelt keine Leitung offen und kein Signal trifft ihn,
  deshalb gilt er als weg. False ohne die Datei, ohne Zahl oder bei einer
  Prozessnummer, die es nicht (mehr) gibt. }
function ProcParentAndState(aPid: Integer; out aPpid: Integer;
  out aState: Char): Boolean;
var
  s, rest: string;
  k, sp: Integer;
begin
  Result := False;
  aPpid := -1;
  aState := #0;
  if aPid <= 0 then Exit;
  s := ReadProcEntry('/proc/' + IntToStr(aPid) + '/stat');
  if s = '' then Exit;
  k := LastDelimiter(')', s);
  if k = 0 then Exit;
  rest := Trim(Copy(s, k + 2, MaxInt));
  if rest = '' then Exit;
  aState := rest[1];
  rest := Trim(Copy(rest, 2, MaxInt));
  sp := Pos(' ', rest);
  if sp = 0 then sp := Length(rest) + 1;
  aPpid := StrToIntDef(Copy(rest, 1, sp - 1), -1);
  Result := aPpid >= 0;
end;
{$ENDIF}

procedure AddDirectChildPids(aPid: Integer; aOut: TStrings);
{$IFDEF UNIX}
var
  sr: TSearchRec;
  p, ppid: Integer;
  st: Char;
begin
  if FindFirst('/proc/*', faDirectory, sr) <> 0 then Exit;
  try
    repeat
      if (sr.Attr and faDirectory) = 0 then Continue;
      p := StrToIntDef(sr.Name, -1);
      if (p <= 0) or (p = aPid) then Continue;
      if not ProcParentAndState(p, ppid, st) then Continue;
      if st = 'Z' then Continue;
      if ppid = aPid then aOut.Add(IntToStr(p));
    until FindNext(sr) <> 0;
  finally
    FindClose(sr);
  end;
end;
{$ELSE}
begin
  { Kein /proc: die Kinder sind nicht zu finden. Der Aufrufer faellt auf
    das direkte Kind zurueck. }
end;
{$ENDIF}

{ Vorwarts: der Vater vor seinen Kindern. Wer signalisiert, geht rueckwaerts
  ueber die Liste - sonst reapen Vater frueher, als man die Kinder findet. }
{$IFDEF UNIX}
{ Die Nummer zurueck aus dem gesammelten Zeiger: ueber die vorzeichlose Zahl,
  damit der Compiler keine Warnung (4082) ueber die Umwandlung von Zeigern in
  vorzeichenbehaftete Zahlen meldet - die Vergleichs- und Bereichsprobleme
  dieser Umwandlung sind der Grund, warum die Helfer die Zahlen so holen. }
function PidOfItem(aItem: Pointer): Integer;
begin
  Result := Integer(PtrUInt(aItem));
end;

procedure CollectTreeFrom(aPid, aDepth: Integer; aPids: TList);
var
  kids: TStringList;
  i, j, child, ppid: Integer;
  st: Char;
  known: Boolean;
begin
  if aPids.Count >= PROC_TREE_MAX_PIDS then Exit;
  if not ProcParentAndState(aPid, ppid, st) or (st = 'Z') then Exit;
  aPids.Add(Pointer(PtrUInt(aPid)));
  if aDepth >= PROC_TREE_MAX_DEPTH then Exit;
  kids := TStringList.Create;
  try
    AddDirectChildPids(aPid, kids);
    for i := 0 to kids.Count - 1 do
      begin
        child := StrToIntDef(kids[i], -1);
        if child <= 0 then Continue;
        known := False;
        for j := 0 to aPids.Count - 1 do
          if PidOfItem(aPids.Items[j]) = child then
            begin
              known := True;
              Break;
            end;
        if known then Continue;   { ein Zyklus ist hier gefangen }
        CollectTreeFrom(child, aDepth + 1, aPids);
      end;
  finally
    kids.Free;
  end;
end;
{$ENDIF}

function CountProcessTree(aPid: Integer): Integer;
var
  pids: TList;
begin
  Result := 0;
  {$IFDEF UNIX}
  pids := TList.Create;
  try
    CollectTreeFrom(aPid, 0, pids);
    Result := pids.Count;
  finally
    pids.Free;
  end;
  {$ENDIF}
end;

function SignalProcessTree(aPid, aSignal: Integer): Integer;
var
  pids: TList;
  i: Integer;
begin
  Result := 0;
  {$IFDEF UNIX}
  pids := TList.Create;
  try
    CollectTreeFrom(aPid, 0, pids);
    for i := pids.Count - 1 downto 0 do
      if fpKill(PidOfItem(pids.Items[i]), aSignal) >= 0 then
        Inc(Result);
  finally
    pids.Free;
  end;
  {$ENDIF}
end;

function StopProcessTree(aPid: Integer): Integer;
var
  t0: QWord;
  living: Integer;
begin
  Result := -1;
  {$IFDEF UNIX}
  SignalProcessTree(aPid, PROC_SIGTERM);
  t0 := GetTickCount64;
  repeat
    living := CountProcessTree(aPid);
    if living <= 0 then Break;
    Sleep(20);
  until GetTickCount64 - t0 >= PROC_STOP_GRACE_MS;
  if living > 0 then
    begin
      SignalProcessTree(aPid, PROC_SIGKILL);
      { SIGKILL ist nicht im selben Augenblick abgearbeitet: der Kernel gibt
        den Prozess erst beim naechsten Terminierungspunkt auf. Ohne dieses
        Nachsehen meldete der Wert einen Prozess, der schon tot ist. }
      t0 := GetTickCount64;
      repeat
        living := CountProcessTree(aPid);
        if living <= 0 then Break;
        Sleep(20);
      until GetTickCount64 - t0 >= PROC_STOP_GRACE_MS;
    end;
  Result := living;
  {$ENDIF}
end;

const
  { Das FD_CLOEXEC-Brill: in <fcntl.h> bit 0 der Schalter eines Dateideskriptors
    (FD_CLOEXEC = 1). Die RTL der FPC 3.2.2 nennt diesen Namen nicht, deshalb die
    eigene Konstante - gesetzt mit fpFcntl(fd, F_SETFD, …). }
  FD_CLOEXEC_FLAG = 1;

  { Alle Eintraege beim Durchsuchen von /proc/self/fd. Das in neueren RTLs
    vorhandene faAnyAll kennt die RTL der FPC 3.2.2 nicht, und faDirectory allein
    sieht die Symlinks auf Sockets nicht: gemessen liefert faDirectory einen
    Deskriptor, faDirectory or faSysFile vier und $FF vier. }
  FD_LIST_ALL_ATTRS = $FF;

{ Die Inodes der lauschenden Sockets von aPort: /proc/net/tcp und /proc/net/tcp6
  tragen pro Zeile `sl local_address rem_address st tx_queue:rx_queue
  tr:tm->when retrnsmt uid timeout inode`; die Inode steht im zehnten Feld
  (tx_queue:rx_queue und tr:tm->when sind je ein Feld), die lauschende Zeile traegt
  `st = 0A`, und der Hafen steht hexadecimal hinter dem Doppelpunkt. Gemessen an
  der laufen IDE: Hafen 4571 -> `00000000:11DB … 0A … 1269366` und dazu
  `/proc/<pid>/fd/16 -> socket:[1269366]`. }
function ListeningInodesOfPort(aPort: Integer; aInodes: TStrings): Integer;
var
  names: array[0..1] of string;
  n, i, p, c: Integer;
  lines, fields: TStringList;
  portHex, line, addr, inode: string;
begin
  Result := 0;
  names[0] := '/proc/net/tcp';
  names[1] := '/proc/net/tcp6';
  portHex := IntToHex(aPort, 4);
  for n := 0 to 1 do
  begin
    if not FileExists(names[n]) then Continue;
    lines := TStringList.Create;
    fields := TStringList.Create;
    try
      try
        lines.LoadFromFile(names[n]);
      except
        { ein Lesefehler auf /proc zerstoert hier nichts: es wird nur nichts
          gefunden };
        Continue;
      end;
      for i := 1 to lines.Count do
      begin
        line := Trim(lines[i - 1]);
        if line = '' then Continue;
        fields.Clear;
        ExtractStrings([' '], [' ', #9], PChar(line), fields);
        if fields.Count < 10 then Continue;
        if not SameText(fields[3], '0A') then Continue;
        addr := fields[1];
        c := Pos(':', addr);
        if c <= 0 then Continue;
        if not SameText(Copy(addr, c + 1, MaxInt), portHex) then Continue;
        inode := fields[9];
        if (inode <> '') and (aInodes.IndexOf(inode) < 0) then
        begin
          aInodes.Add(inode);
          Inc(Result);
        end;
      end;
    finally
      fields.Free;
      lines.Free;
    end;
  end;
end;

{ Auf jeden Dateideskriptor dieses Prozesses, der auf eine der Inodes zeigt,
  das FD_CLOEXEC-Brill setzen. Der eigene Handle des Durchsuchens laeuft mit,
  sein Link zeigt aber nicht auf einen Socket. }
function MarkCloseOnExecForInodes(aInodes: TStrings; out aNote: string): Integer;
var
  sr: TSearchRec;
  fd, got, flags, seen, marked, j: Integer;
  buf: array[0..1023] of Char;
  target, inode: string;
begin
  Result := 0;
  seen := 0;
  marked := 0;
  if FindFirst('/proc/self/fd/*', FD_LIST_ALL_ATTRS, sr) <> 0 then
  begin
    aNote := 'this process cannot read its own /proc/self/fd - nothing was marked';
    Exit;
  end;
  try
    repeat
      fd := StrToIntDef(sr.Name, -1);
      if fd < 0 then Continue;
      got := fpReadLink(PChar('/proc/self/fd/' + sr.Name), PChar(@buf),
        SizeOf(buf) - 1);
      if got <= 0 then Continue;
      SetLength(target, got);
      for j := 1 to got do
        target[j] := buf[j - 1];
      if (Length(target) > 9) and (Copy(target, 1, 8) = 'socket:[') and
         (target[Length(target)] = ']') then
      begin
        inode := Copy(target, 9, Length(target) - 9);
        if aInodes.IndexOf(inode) >= 0 then
        begin
          Inc(seen);
          flags := fpFcntl(fd, F_GETFD);
          if flags < 0 then Continue;
          if (flags and FD_CLOEXEC_FLAG) <> 0 then Continue;
          if fpFcntl(fd, F_SETFD, flags or FD_CLOEXEC_FLAG) = 0 then Inc(marked);
        end;
      end;
    until FindNext(sr) <> 0;
  finally
    FindClose(sr);
  end;
  aNote := IntToStr(seen) + ' file descriptor(s) hold this listening socket, ' +
    IntToStr(marked) + ' marked close-on-exec';
  Result := marked;
end;

function MarkListeningSocketCloseOnExec(aPort: Integer;
  out aNote: string): Boolean;
var
  {$IFDEF UNIX}
  inodes: TStringList;
  found, marked: Integer;
  {$ENDIF}
begin
  Result := False;
  {$IFDEF UNIX}
  inodes := TStringList.Create;
  try
    found := ListeningInodesOfPort(aPort, inodes);
    if found = 0 then
    begin
      aNote := 'no listening socket for port ' + IntToStr(aPort) +
        ' in /proc/net/tcp - nothing was marked';
      Result := False;
      Exit;
    end;
    marked := MarkCloseOnExecForInodes(inodes, aNote);
    aNote := IntToStr(found) + ' listening socket(s) for port ' + IntToStr(aPort) +
      ': ' + aNote;
    Result := marked > 0;
  finally
    inodes.Free;
  end;
  {$ELSE}
  aNote := 'this platform has no /proc, so the listening socket cannot be marked';
  {$ENDIF}
end;

end.
