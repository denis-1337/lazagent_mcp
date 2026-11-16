{ lazagent_mcp – lm.tools.run
  run_program: Befehl als Argument-Array (KEIN Shell-String => kein
  Shell-Injection). Timeout + Terminate; stdout+stderr zusammen
  (poStderrToOutPut); Ausgabe Head+Tail wie pi output-accumulator (MIT).
  Ebene 2, headless testbar. }
unit lm.tools.run;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpjson, process, syncobjs,
  lm.tools, lm.jsonrpc, lm.textcut, lm.procutil;


const
  MAX_OUT_CHARS = 16000;
  { Nachfrist fuer die Ausgabe, nachdem der Prozess beendet ist. }
  READ_GRACE_MS = 2000;
  { Laufzeit, die run_program annimmt. }
  MIN_TIMEOUT_SEC = 1;
  MAX_TIMEOUT_SEC = 600;

type
  TRunProgramTool = class(TLMTool)
  public
    constructor Create;
    function Execute(aArgs: TJSONObject; out aErr: string): string; override;
  end;

procedure RegisterRunTools(reg: TLMToolRegistry);

function AccumulateOutput(const aText: string; aMax: Integer): string;

{ Laufzeit auf den annehmbaren Bereich. Ein Modell, das 1800 Sekunden
  verlangt, bekommt 600 – aber muss erfahren, dass es gekuerzt wurde,
  sonst haelt es den Abbruch fuer einen Haenger des Programms. }
function ClampTimeoutSec(aRequested: Integer): Integer;

{ Kopf + Hinweis + Schwanz, insgesamt unter aMax. aTotalBytes ist die echte
  Menge inklusive der vom Reader verworfenen Mitte. }
function FormatRunOutput(const aHead, aTail: string;
  aTotalBytes, aMax: Integer): string;

implementation

procedure RegisterRunTools(reg: TLMToolRegistry);
begin
  reg.Add(TRunProgramTool.Create);
end;

function AccumulateOutput(const aText: string; aMax: Integer): string;
begin
  Result := SafeCutText(aText, aMax);
end;

function ClampTimeoutSec(aRequested: Integer): Integer;
begin
  Result := aRequested;
  if Result < MIN_TIMEOUT_SEC then Result := MIN_TIMEOUT_SEC;
  if Result > MAX_TIMEOUT_SEC then Result := MAX_TIMEOUT_SEC;
end;

function FormatRunOutput(const aHead, aTail: string;
  aTotalBytes, aMax: Integer): string;
var
  note, h, t: string;
  room, half: Integer;
begin
  if (aTail = '') or (aTotalBytes <= aMax) then
    Exit(SafeCutText(aHead, aMax));   { alles gelesen, nichts verworfen }
  note := '--output truncated: ' + IntToStr(aTotalBytes) + ' chars produced, ' +
    IntToStr(aTotalBytes - Length(aHead) - Length(aTail)) + LongNoteTail;
  room := aMax - Length(note) - 2;
  if room < 8 then
    { Der Hinweis allein fuellt aMax: ohne ihn bleibt mindestens der Kopf. }
    Exit(KeepHeadText(aHead, aMax));
  half := room div 2;
  h := KeepHeadText(aHead, half);
  t := KeepTailText(aTail, room - Length(h));
  Result := h + LineEnding + note + LineEnding + t;
end;

{ Reader-Thread: blockierendes Read, bis Pipe EOF (0) oder Fehler.
  Main-Thread ueberwacht Deadline und terminated ggf. den Prozess,
  woraufhin der Reader EOF sieht. }
type
  TOutputReader = class(TThread)
  private
    FLock: TCriticalSection;
    { Die Ausgabe wird NIE ganz gesammelt. Ein Programm, das 200 MB
      ausspuckt (build-Log, cat auf eine große Datei, Endlosschleife),
      kostete sonst 200 RAM im Panel: die Kuerzung passierte erst nach dem
      Lesen. Gelesen wird weiter, behalten nur Kopf und Schwanz. }
    FAll: string;    { volle Ausgabe, solange sie unter MAX_OUT_CHARS bleibt }
    FHead: string;   { die ersten MAX_OUT_CHARS }
    FTail: string;   { die letzten MAX_OUT_CHARS, rollierend }
    FTotal: Int64;   { alle gelesenen Bytes, auch die verworfenen }
  public
    Proc: TProcess;
    { True nur, wenn der Hauptthread den Prozess an diesen Thread abgibt,
      weil die Pipe noch offen ist. Dann darf der Hauptthread ihn nicht
      freigeben, waehrend hier noch ein Read laeuft. }
    OwnsProc: Boolean;
    constructor Create(aProc: TProcess);
    destructor Destroy; override;
    procedure Execute; override;
    procedure AppendText(const aText: string);
    { Kopf bzw. Schwanz, auch wenn der Read noch laeuft. }
    function HeadSnapshot: string;
    function TailSnapshot: string;
    { Echte Menge gelesener Bytes, inklusive der verworfenen Mitte. }
    function TotalBytes: Int64;
  end;

constructor TOutputReader.Create(aProc: TProcess);
begin
  inherited Create(True);
  FreeOnTerminate := False;
  Proc := aProc;
  OwnsProc := False;
  FLock := TCriticalSection.Create;
end;

destructor TOutputReader.Destroy;
begin
  FLock.Free;
  inherited Destroy;
end;

procedure TOutputReader.AppendText(const aText: string);
var
  rest: string;
  take: Integer;
begin
  FLock.Enter;
  try
    Inc(FTotal, Length(aText));
    if FTotal <= MAX_OUT_CHARS then
    begin
      { Noch passt die ganze Ausgabe: sie bleibt vollstaendig. }
      FAll := FAll + aText;
      Exit;
    end;
    { Darueber: was schon komplett da war, wird zum Kopf; dann Kopf fuellen,
      Schwanz rollieren, Mitte verwerfen. }
    if FAll <> '' then
    begin
      FHead := FAll;
      FAll := '';
    end;
    if Length(FHead) < MAX_OUT_CHARS then
    begin
      take := MAX_OUT_CHARS - Length(FHead);
      if take > Length(aText) then take := Length(aText);
      FHead := FHead + Copy(aText, 1, take);
      rest := Copy(aText, take + 1, Length(aText) - take);
    end
    else
      rest := aText;
    if rest <> '' then
      FTail := KeepTailText(FTail + rest, MAX_OUT_CHARS);
  finally
    FLock.Leave;
  end;
end;

function TOutputReader.HeadSnapshot: string;
begin
  FLock.Enter;
  try
    if FTotal <= MAX_OUT_CHARS then Result := FAll else Result := FHead;
  finally
    FLock.Leave;
  end;
end;

function TOutputReader.TailSnapshot: string;
begin
  FLock.Enter;
  try
    if FTotal <= MAX_OUT_CHARS then Result := '' else Result := FTail;
  finally
    FLock.Leave;
  end;
end;

function TOutputReader.TotalBytes: Int64;
begin
  FLock.Enter;
  try
    Result := FTotal;
  finally
    FLock.Leave;
  end;
end;

{ Pipe-Lesungen sind Stuecke, keine Zeilen: ein Read endet mitten in einer
  Zeile (Compiler-Fehlermeldungen werden in mehreren kleinen Writes
  ausgegeben). Darf keine Zeilenvorschuebe einfuegen, sonst zerstoert die
  Ausgabe die Meldung ('Error: I' / 'dentifier not found'). }
procedure TOutputReader.Execute;
var
  chunk: array[0..4095] of char;
  n: LongInt;
  s: string;
begin
  while not Terminated do
  begin
    n := 0;
    try
      n := Proc.Output.Read(chunk, SizeOf(chunk));
    except
      n := 0;
    end;
    if n <= 0 then Break;
    SetLength(s, n);
    Move(chunk, s[1], n);
    AppendText(s);
  end;
  if OwnsProc then
    FreeAndNil(Proc);
end;

constructor TRunProgramTool.Create;
begin
  inherited Create('run_program',
    'Run a program with an argument list (no shell involved). ' +
    'Returns exit code and combined stdout/stderr. Timeout default 60s.');
  SetLength(Spec, 4);
  Spec[0].Name := 'command'; Spec[0].Typ := ptString; Spec[0].Required := True;
  Spec[0].Description := 'executable path or name';
  Spec[1].Name := 'args'; Spec[1].Typ := ptStringArray; Spec[1].Required := False;
  Spec[1].Description := 'argument list';
  Spec[2].Name := 'cwd'; Spec[2].Typ := ptWritePath; Spec[2].Required := False;
  Spec[2].Description := 'working directory; a command with a path is resolved ' +
    'relative to it';
  Spec[3].Name := 'timeoutSec'; Spec[3].Typ := ptInteger; Spec[3].Required := False;
  Spec[3].Description := 'time limit in seconds (default 60, allowed 1..600); '
    + 'at the limit the program and everything it started is stopped';
end;

function TRunProgramTool.Execute(aArgs: TJSONObject; out aErr: string): string;
var
  cmd, cwd: string;
  argsArr: TStringList;
  timeoutSec, requested, ec, raw, i: Integer;
  proc: TProcess;
  data: TJSONData;
  reader: TOutputReader;
  start: QWord;
  timedOut, pipeOpen: Boolean;
  item: TJSONData;
  head, tail, partial: string;
  total: Int64;
  nachfrist: QWord;
  notiz: string;
  baumVorher, baumNachher: Integer;
  baumText: string;
begin
  aErr := '';
  cmd := aArgs.Get('command', '');
  cwd := ExpandUserHome(aArgs.Get('cwd', ''));
  requested := aArgs.Get('timeoutSec', 60);
  timeoutSec := ClampTimeoutSec(requested);

  argsArr := TStringList.Create;
  proc := TProcess.Create(nil);
  try
    data := aArgs.Find('args');
    if (data <> nil) and (data.JSONType = jtArray) then
      for i := 0 to TJSONArray(data).Count - 1 do
      begin
        { Ein Modell kann null oder eine Zahl als Argument schicken. Der
          fpjson-Zugriff darauf wirft eine Exception; die Meldung des
          Registry-Fangs ('Cannot convert data from Null value') hilft dem
          Modell nicht. Hier wird umgewandelt oder klar zurueckgemeldet. }
        item := TJSONArray(data).Items[i];
        if item = nil then
        begin
          aErr := 'args[' + IntToStr(i) + '] is empty';
          Exit('');
        end;
        if item.JSONType = jtString then
          argsArr.Add(item.AsString)
        else if item.JSONType in [jtNumber, jtBoolean] then
          argsArr.Add(item.AsJSON)
        else
        begin
          aErr := 'args[' + IntToStr(i) + '] must be a text value ' +
            '(objects and arrays are not arguments)';
          Exit('');
        end;
      end;
    proc.Executable := ResolveCommand(cmd, cwd);
    for i := 0 to argsArr.Count - 1 do
      proc.Parameters.Add(argsArr[i]);
    if cwd <> '' then
    begin
      { Ein nicht existierendes cwd gab bisher nur 'exit=127' ohne Hinweis;
        das Modell konnte den Fehler nicht einordnen. }
      if not DirectoryExists(cwd) then
      begin
        aErr := 'working directory not found: ' + cwd;
        Exit('');
      end;
      proc.CurrentDirectory := cwd;
    end;
    proc.Options := [poUsePipes, poStderrToOutPut];
    try
      proc.Execute;
    except
      on E: Exception do
      begin
        aErr := 'exec failed: ' + E.Message;
        Exit('');
      end;
    end;
    { Die Standardeingabe wird sofort geschlossen. Ein Programm, das liest
      (cat, read, ein Interpreter ohne Argumente), bekommt sonst kein EOF
      und wartet bis zum Timeout. }
    proc.CloseInput;
    timedOut := False;
    pipeOpen := False;
    baumVorher := -1;
    baumNachher := -1;
    baumText := '';
    reader := TOutputReader.Create(proc);
    reader.Start;
    start := GetTickCount64;
    while proc.Running and
          (GetTickCount64 - start < QWord(timeoutSec) * 1000) do
      Sleep(50);
    if proc.Running then
    begin
      { Der ganze Baum, nicht nur das direkte Kind: startet das Kind ein
        eigenes Programm (ein Skript, das im Hintergrund einen Dienst
        startet), lebt dieses weiter, haelt die Ausgabeleitung offen, und der
        Reader sieht kein EOF - das Werkzeug wartet (die Luecke aus
        docs/PLAN.md:158, gemessen in build/probe_r238_term.log). Ohne /proc
        bleibt der alte Weg allein. }
      { Die Zahl des Abbruchs wird festgehalten und genannt: StopProcessTree
        liefert die Zahl der Prozesse, die nach SIGTERM, Nachfrist und SIGKILL
        noch leben, und CountProcessTree die Zahl der Prozesse, die bei der
        Frist im Baum stehen. Beides zusammen ist die einzige Zahl, die das
        Modell ueber sein Hintergrund-Kind erfährt. Gemessen in
        build/probe_r320_baum_vor.log (zwolf Laeufe je Fall, Frist 1s, ohne zu
        lesen): die Baumgroesse bei der Frist ist im einfachen Fall
        `sh -c "sleep 6"` **2**, mit Hintergrund-Kind
        `sh -c "sleep 4 & echo started; sleep 4"` **3**, mit dem freigetragenen
        Kind `sh -c "(sleep 6 &) ; echo started; sleep 6"` **2** - das
        freigetragene Kind steht nicht im Baum - und ueber zwei Generationen
        `sh -c "sh -c 'sleep 5 & sleep 5'; sleep 6"` **4**; StopProcessTree
        liefert in allen **48** Faellen **0** und die Nachschau nach 100 ms
        ebenfalls 0 (ein eigner Prozess entkommt SIGKILL nicht), der Abbruch
        selbst kostet hoechstens **45 ms**.  Die erste Fassung dieser Sonde mass
        3, 4, 3 und 5, weil sie den ganzen Aufruf `/bin/sh -c "..."` als Skript
        hinter `-c` gab und damit eine doppelte Shell hatte
        (build/probe_r320_baum_vor_doppelte_shell.log).  Das ist die Antwort auf die Frage, was "kein
        Kind" von "ein Kind entkommen" unterscheidbar macht: die Zahl der
        Ueberlebenden unterscheidet es nicht (immer null), denn ein
        freigetragenes Kind (Fall C, unter die eins) steht gar nicht im Baum -
        dort melden **2** gestoppte Prozesse und **0** ueberlebende, und
        doch bleibt die Ausgabeleitung offen.  Unterscheidbar wird es erst aus
        der Zahl des Abbruchs **und** der Warnung ueber die offene Pipe
        (Befund RU-01, unten).  Ohne /proc zaehlt CountProcessTree null, das waere
        eine Behauptung statt einer Messung; gemeldet wird die Zahl darum nur
        nach der Frage nach /proc.  }
      baumVorher := -1;
      if FileExists('/proc/self/stat') then
        baumVorher := CountProcessTree(proc.ProcessID);
      baumNachher := StopProcessTree(proc.ProcessID);
      if baumNachher < 0 then
        proc.Terminate(0);
      timedOut := True;
    end;
    { Die Frage nach dem Ende steht absichtlich hinter der Begrenzung: ein
      noch laufender Prozess hat in fcl-process die Zahl -1 im Roh-Status, und
      die ist kein Signal (gemessen in build/probe_r314_exitstatus_holt).
      Ueber 120 Zeitueberschreitungen dieser Stelle (build/probe_r314_runsh,
      unbelastet und unter Last) ist daraus nie eine erdachte Signalnummer
      geworden; einmal stand exit=143 da, die Zahl, die eine Shell beim Warten
      auf ein empfangenes Signal selbst melden kann (128+15). }
    ProcessStatus(proc, ec, raw);   { ec + Roh-Status: der Roh-Status
                                       enthaelt die Signalnummer }
    { Der Reader sieht EOF, sobald niemand mehr in die Pipe schreibt. Haelt
      ein Enkelkind die Pipe offen - ein Skript, das im Hintergrund einen
      Dienst startet -, kommt nie EOF: reader.WaitFor wuerde das Werkzeug
      unbegrenzt blockieren, auch nach dem Timeout. Deshalb Nachfrist und,
      wenn die Pipe noch offen ist, Abgabe von Prozess und Pipe an den
      Thread. Der bis dahin gelesene Teil ist das Ergebnis. }
    { Die Nachfrist wird nach der echten Zeit gezaehlt, nicht nach Schlaf-
      Schritten: `Sleep(20)` braucht real laenger (Scheduler, Last), und ein
      Zaehler, der je Schritt zwanzig dazuzahlt, weiss davon nichts (Befund
      RU-03 in findings_qwen_flash_unsloth_q6/units/core.lm.tools.run.md).
      Gemessen an dieser Stelle: die Zahl-Schleife brauchte 2049 ms ohne Last
      und 2131 ms unter sechzehn nur rechnenden Prozessen auf einem
      Acht-Kern-Rechner; die Uhr-Schleife haelt dieselbe Grenze ein
      (build/probe_r326_nachfrist_vor_0.log und
      build/probe_r326_nachfrist_vor_16.log, je sechs Laeufe).
      lm.procutil rechnet seine Nachfrist langst nach der Uhr
      (src/core/lm.procutil.pas:604 und :616). }
    nachfrist := GetTickCount64;
    while (not reader.Finished) and
          (GetTickCount64 - nachfrist < READ_GRACE_MS) do
      Sleep(20);
    if reader.Finished then
    begin
      head := reader.HeadSnapshot;
      tail := reader.TailSnapshot;
      total := reader.TotalBytes;
      reader.Free;
    end
    else
    begin
      head := reader.HeadSnapshot;
      tail := reader.TailSnapshot;
      total := reader.TotalBytes;
      reader.OwnsProc := True;
      reader.FreeOnTerminate := True;
      reader := nil;
      proc := nil;
      pipeOpen := True;
    end;
    if timedOut then
    begin
      { Der Teil-Output vor dem Abbruch ist genau das, was das Modell sehen
        muss (z.B. halbfertiger Build-Log) - ihn nicht verwerfen. }
      aErr := 'timeout after ' + IntToStr(timeoutSec) + 's (terminated)';
      if requested <> timeoutSec then
        aErr := aErr + ': requested ' + IntToStr(requested) + 's became ' +
          IntToStr(timeoutSec) + 's (limit ' + IntToStr(MIN_TIMEOUT_SEC) +
          '..' + IntToStr(MAX_TIMEOUT_SEC) + 's)';
      partial := Trim(FormatRunOutput(head, tail, total, MAX_OUT_CHARS));
      if partial <> '' then
        aErr := aErr + LineEnding + '--output before timeout--' + LineEnding + partial;
      { Die Zahl des Kindes auf der Seite, die die Schleife liefert.  Gemessen in
        build/probe_r321_exit_vor.log (36 Zeitueberschreitungen, Frist 1s, je
        zwoelf): die eignen Ausgaben des Werkzeugs nennen die exit-Zeile in allen
        36, die gelieferten Seiten in **0 von 36**, und alle 36 gelieferten Seiten
        begannen mit 'timeout after'.  Ohne diese Zeile sind drei verschiedne
        Ausgaenge ununterscheidbar: ein Kind, das auf SIGTERM mit seiner eignen
        Zahl endet ('exit=3'), ein Kind, das SIGTERM ignoriert und erst dem
        SIGKILL des Abbruchs erliegt ('exit=-1 (killed by signal 9 SIGKILL)'), und
        ein Kind nach der Vorgabe von SIGTERM ('exit=-1 (killed by signal 15
        SIGTERM)').  Die Zeile steht vor der Notiz, damit der Verweis der Notiz auf
        die exit-Zeile auch auf der gelieferten Seite eine Zeile ueber der Notiz
        findet. }
      aErr := aErr + LineEnding + '--child exit-- ' + ExitLine(ec, raw);
    end;
    Result := ExitLine(ec, raw) + LineEnding +
      '--output--' + LineEnding + FormatRunOutput(head, tail, total, MAX_OUT_CHARS);
    if timedOut then
      begin
        { Der Punkt aus Runde 314 und was die Zustellungs-Messung dazu sagt.
          Ueber 120 Zeitueberschreitungen dieser Stelle nannte **kein einziges**
          Ergebnis die eigne Tat des Werkzeugs
          (build/probe_r318_formen_vor.log), und von den Seiten, die die Schleife
          dem Modell tatsaechlich liefert, nennen **0 von 120** die eigne Tat und
          **0** beginnen ueberhaupt mit `exit=`
          (build/probe_r318_zustellung_vor_korrigierter_korrektur.log): die
          Schleife nimmt die Fehlerseite, sobald sie gefuellt ist
          (`if outErr <> '' then res.Content := outErr else res.Content := summary`
          in src/core/lm.agentloop.pas:874-880).  Die eigne Tat wird darum auf
          **beiden** Seiten genannt - in der Ausgabe fuer die Aufrufer, die den
          Rueckgabewert nehmen, und auf der Fehlerseite, die die Schleife liefert.
          Die Zahl an der exit-Zeile bleibt unveraendert. }
        { Die Zahl des Abbruchs haengt an der Notiz, nicht an der exit-Zeile: die
          exit-Zeile bleibt die Zahl des Kindes (Form-Pruefung
          CheckTimeoutDeedShape in tests/test_maintread.lpr verbietet einen
          Eingabewert in ExitLine). }
        if baumVorher >= 0 then
          baumText := ' (tree stop: ' + IntToStr(baumVorher) +
            ' processes stood in the tree, ' + IntToStr(baumNachher) +
            ' still alive)'
        else
          baumText := '';
        notiz := LineEnding + '--note-- ' +
          'the run tool ended this child after its own ' + IntToStr(timeoutSec) +
          's deadline: the exit line above describes the child, not the tool' +
          baumText;
        Result := Result + notiz;
        aErr := aErr + notiz;
      end;
    if pipeOpen then
      begin
        { Befund RU-01 der Findings-Sammlung
          (/home/muckl/findings_qwen_flash_unsloth_q6/units/core.lm.tools.run.md):
          die Warnung ueber die geliehene Pipe haelt nur an der Ausgabe, die
          Schleife liefert bei gefuellter Fehlerseite aber nur diese
          (`if outErr <> '' then res.Content := outErr else res.Content := summary`
          in src/core/lm.agentloop.pas:874-880).  Vor der Korrektur gemessen
          (build/probe_r319_rohr_vor.log), 12 Laeufe je Fall:

            Fall A  Frist 1s, `sleep 4 & echo started; sleep 4`: 12
                    Zeitueberschreitungen, Rohr-Warnung **0** mal in der eignen
                    Ausgabe — der Baum-Abbruch ueber /proc
                    (StopProcessTree in src/core/lm.procutil.pas:175, :591-618:
                    SIGTERM, Nachfrist, SIGKILL) erwischt das Kind, die Pipe schliesst,
                    `pipeOpen` wird nie erreicht
            Fall B  Frist 10s, `sleep 4 & echo started`: **0**
                    Zeitueberschreitungen, Rohr-Warnung 12 mal in der eignen
                    Ausgabe und **12** mal auf der gelieferten Seite — auf dem
                    ruhigen Pfad ist die Fehlerseite leer, die Warnung erreicht
                    das Modell
            Fall C  Frist 1s, `(sleep 6 &) ; echo started; sleep 6`: das
                    Hintergrund-Kind wird freigetragen (sein Vater endet, es
                    kommt unter die eins) und entkommt dem Baum-Abbruch: 12
                    Zeitueberschreitungen, Rohr-Warnung **12** mal in der eignen
                    Ausgabe und **0** mal auf der gelieferten Seite

          Der Befund ist damit in seiner Wirkung bestaetigt, in seiner Begruendung
          aber berichtigt: auf dem gewoehnlichen Zeitueberschreitungspfad tritt
          die offene Pipe nicht auf (Fall A), auf dem ruhigen Pfad ist sie die
          Regel (Fall B), und auf dem Zeitueberschreitungspfad geht sie erst
          verloren, wenn ein freigetragenes Kind die Pipe gegen den Baum-Abbruch
          haelt (Fall C).
          Die Warnung wird nicht verschoben, sie kommt zusaetzlich auf die
          Fehlerseite — und nur, wenn diese schon gefuellt ist: auf dem ruhigen
          Pfad fuehrte ein Haengen an der Fehlerseite dazu, dass die Schleife die
          Fehlerseite liefert und das Ergebnis als Fehler gilt. }
        notiz := LineEnding + '--note-- ' +
          'output pipe still open after ' + IntToStr(READ_GRACE_MS div 1000) +
          's: a background process may still be writing';
        Result := Result + notiz;
        if aErr <> '' then
          aErr := aErr + notiz;
      end;
  finally
    proc.Free;
    argsArr.Free;
  end;
end;

end.
