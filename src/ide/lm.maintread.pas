{ lazagent_mcp – lm.maintread
  Fuehrt Code im IDE-Main-Thread aus (noetig, weil der Agent in einem
  Worker-Thread laeuft, die IDE aber single-threaded ist).

  Abschluss (Befunde MR-01, RG-01 und ID-01 in findings_qwen_flash_unsloth_q6,
  2026-11-06): `Synchronize` gibt erst zurueck, wenn der Hauptthread die
  Uebergabe abgearbeitet hat. Beim Schliessen der IDE laeuft die Unit-Schlange,
  ihre Nachrichten-Schleife ist aber fertig – eine Uebergabe, die dann in der
  Warteschlange liegt, holt nie mehr jemand ab. Der Worker haengt in
  `Synchronize`, der Hauptthread haengt im Zerstörer des Panels beim Warten auf
  genau diesen Worker: dauerhafter Stillstand, von aussen nur mit Abschiessen
  aufzuloesen, und die Sitzungsdatei behaelt den halbierten Lauf. Darum gibt es
  den Aus-Schalter (`RefuseMainThreadHandoffs`) und die Wartung mit Frist
  (`WaitForWorkerWithDeadline`), die die Warteschlange nebenbei abarbeitet.

  Nicht abbrechbar war die Ubergabe selbst (Befunde MR-02 und MR-03 desselben
  Dokuments, 2026-11-06): `Synchronize` legt das Verfahren in die Warteschlange
  und der Aufrufer bleibt darin stehen, ohne Frist und ohne Blick auf den
  Abbruch des Laufs. Hat die IDE gerade einen modalen Dialog oder einen langen
  Bau, haengt der Worker ohne jeden Grund; eine IDE ohne Panel (anderes Layout,
  zerschossene Paketdatei) haelt die Freigabe-Frage desselben Befunds wegen bis
  zu zehn Minuten. Die Warteschleife war geheilt, die Ubergabe nicht.

  Darum liegt die Ubergabe jetzt in der **Warteschlange** (`TThread.Queue`) und
  der Wartende fragt ein Ereignis mit Frist ab. Eigentuemer der Ubergabe ist
  der Wartende; gibt er sie auf (`FAbandoned` unter der Sperre, bevor die
  IDE-Seite sie uebernommen hat), fuehrt die IDE-Seite sie nicht mehr aus und
  gibt sie selbst frei – ein zweiter Lauf an dem Objekt ist damit ausgeschlossen,
  und die Warteschlange behaelt nur ihren eigenen Eintrag. Ubergibt sich die
  IDE-Seite zuerst (`FStarted`), bricht niemand mehr ab: eine halb ausgefuehrte
  IDE-Aktion waer schlimmer als eine lange.

  Abbruch: die Marke ist ein Zeiger auf das Cancel-Feld des laufenden Laufs
  (`SetMainThreadHandoffCancel`) – genau die Art, wie der Kern seine Abbruch-Marke
  an den Provider weiterreicht (`src/core/lm.agentloop.pas`: `FProvider.CancelFlag
  := @aCancel.Cancelled`). Ohne Marke gilt nur die Frist
  (`MAINTHREAD_HANDOFF_TIMEOUT_MS`); in beiden Faellen geht eine Protokollzeile
  verloren? nein: sie geht ins Protokoll, damit ein kaputtes Stillhalten
  sichtbar bleibt (dieselbe Regel wie beim Zaehler der Log-Einheit).

  Hauptthread-Kennung (MR-03): die `initialization`-Phase erraet sie (die IDE
  laedt das Paket im Hauptthread), **bestaetigt** sie aber erst
  `ConfirmMainThread`, das beim ersten Aufbau des Panels aufgerufen wird. Ein
  Aufruf dieser Bestaetigung aus einem anderen Thread als dem erfassten schreibt
  eine Protokollzeile und laesst die erfasste Kennung stehen – ein falscher
  Wert entscheidet sonst ueber Leben und Tod eines Threads. }
unit lm.maintread;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, SyncObjs;

type
  TMainCall = procedure of object;

  { Wird geworfen, wenn die IDE-Seite die uebergebene Aktion nicht durchstehen
    konnte. Vor der Umstellung auf die Warteschlange warf `Synchronize` den
    Fehler der Aktion dem Wartenden zurueck; das bleibt so erhalten, damit ein
    IDE-Werkzeug nicht mit einem halben Erfolg zurückkehrt. }
  EMainThreadCall = class(Exception);

{ True, wenn der Aufrufer gerade im IDE-Hauptthread laeuft. }
function IsInMainThread: Boolean;

{ False heisst: die Uebergabe wurde nicht ausgefuehrt – die IDE schliesst
  (Befund MR-01), der Lauf ist abgebrochen oder die Frist ist um (Befund
  MR-02). Ein Aufrufer aus dem Hauptthread faehrt immer direkt fort; ein
  Fremdthread faehrt nur fort, wenn die Uebergabe wirklich im Hauptthread lief. }
function RunOnMainThread(aProc: TMainCall): Boolean;

{ Wie RunOnMainThread, aber mit eigener Frist fuer genau diese Uebergabe.
  Der MCP-Server braucht das: sein Client (pi) wartet 60 s pro Anfrage
  (ref/pi/packages/coding-agent/src/extensions/mcp/runtime.ts
  DEFAULT_TIMEOUT_SECONDS = 60), die globale Frist von zwei Minuten waer zu lang.
  aTimeoutMs <= 0 nimmt die globale Frist. }
function RunOnMainThreadTimeout(aProc: TMainCall; aTimeoutMs: Integer): Boolean;

{ Die Frist, die ein IDE-Werkzeug auf seine Uebergabe wartet (unter der Grenze,
  die ein MCP-Empfaenger pro Anfrage setzt), und die ehrliche Erklaerung fuer
  eine abgewiesene Uebergabe: was der Anrufer tun kann, und die klare Ansage,
  dass nichts geschehen ist. }
function ToolHandoffBudgetMs: Integer;
function HandoffRefusalNote: string;

{ Ab jetzt verwirft `RunOnMainThread` jede Uebergabe aus einem Fremdthread.
  Vor dem Zerstoerer des Panels aufrufen, damit kein Worker auf eine
  Warteschlange wartet, die niemand mehr abarbeitet (Befunde MR-01, RG-01).
  Rueckgaengig mit `AllowMainThreadHandoffs`. }
procedure RefuseMainThreadHandoffs;
procedure AllowMainThreadHandoffs;
function MainThreadHandoffsRefused: Boolean;

{ Abbruch-Marke eines Laufs (Befund MR-02): Zeiger auf das Cancel-Feld des
  Kerns, nil = keine Marke. Wird vom Worker gesetzt, der den Lauf traegt, und
  am Ende seines Laufs zurueckgenommen. }
procedure SetMainThreadHandoffCancel(aFlag: PBoolean);
function MainThreadHandoffCancelFlag: PBoolean;

{ Die Frist, die eine Ubergabe wartet (Millisekunden), und die Schwelle fuer
  die erste Protokollzeile. Pruef-Naht: ein Pruefprogramm stellt sie fuer einen
  Durchlauf billiger, ohne die Frist im Quelltext zu veraendern. }
function MainThreadHandoffTimeoutMs: Integer;
function MainThreadHandoffWarnMs: Integer;
procedure SetMainThreadHandoffLimitsForTesting(aTimeoutMs, aWarnMs: Integer);

{ Kennung des erfassten Hauptthread und ob sie bestaetigt ist. }
function MainThreadId: TThreadID;
function MainThreadConfirmed: Boolean;

{ Bestaetigt den aufrufenden Thread als IDE-Hauptthread. Beim ersten Aufbau des
  Panels aufrufen (Befund MR-03): die `initialization`-Kennung ist eine
  Erfindung, die nur haelt, bis die IDE selbst spricht. Ein Aufruf aus einem
  anderen Thread als dem erfassten schreibt genau eine Protokollzeile und
  aendert nichts. }
procedure ConfirmMainThread;

{ Wartet hochstens aTimeoutMs auf den Abschluss von aWorker und arbeitet dabei
  die Warteschlange ab (CheckSynchronize) – was vor dem Aus-Schalter schon
  eingereiht wurde, kommt so noch weg. True = der Worker ist fertig; False =
  die Frist ist um, der Worker laeuft noch (dann nicht freigeben!). }
function WaitForWorkerWithDeadline(aWorker: TThread; aTimeoutMs: Integer): Boolean;

implementation

uses
  lm.log;

const
  { Frist fuer eine Ubergabe (Befund MR-02). Lang genug fuer einen echten
    IDE-Bau; danach ist ein Abbruch ehrlicher als ein Stillstand, den der
    Nutzer nur mit Abschiessen loest. }
  MAINTHREAD_HANDOFF_TIMEOUT_MS = 120000;
  { Eine Protokollzeile, sobald eine Ubergabe so lange liegt: ohne sie sieht
    der Nutzer bloss, dass nichts passiert. }
  MAINTHREAD_HANDOFF_WARN_MS = 5000;

type
  { Eine Ubergabe. Sie lebt in der Liste `_Live`; ihr Eigentuemmer ist, wer sie
    unter der Sperre `_LiveLck` aus der Liste **herausnimmt**: die IDE-Seite
    (dann fuehrt sie sie aus, und der Wartende gibt sie nach dem Signal frei)
    oder der Wartende (dann war sie nicht uebernommen, und er gibt sie sofort
    frei). }
  THandoff = class
  private
    FDone: TEvent;
    FProc: TMainCall;
    FError: string;
    FStarted: Boolean;
  public
    constructor Create(aProc: TMainCall);
    destructor Destroy; override;
  end;

  { Der staendige Traeger des Warteschlangen-Eintrags: **diese** Methode wird
    eingereiht, nie die Methode einer Ubergabe. Darum kann kein Eintrag je in
    ein freigegebenes Objekt greifen, gleichgueltig wie lange der Wartende
    schon aufgegeben hat oder ob sein Thread schon zu Ende ist. }
  THandoffQueue = class
    procedure Drain;
  end;

var
  _MainThreadID: TThreadID = 0;
  _MainConfirmed: Boolean = False;
  _IdWarningShown: Boolean = False;
  _RefuseHandoffs: Boolean = False;
  _CancelFlag: PBoolean = nil;
  _HandoffTimeoutMs: Integer = MAINTHREAD_HANDOFF_TIMEOUT_MS;
  _HandoffWarnMs: Integer = MAINTHREAD_HANDOFF_WARN_MS;
  _Queue: THandoffQueue = nil;
  _Live: TList = nil;
  _LiveLck: TCriticalSection = nil;

constructor THandoff.Create(aProc: TMainCall);
begin
  inherited Create;
  FDone := TEvent.Create(nil, True, False, '');
  FProc := aProc;
end;

destructor THandoff.Destroy;
begin
  FreeAndNil(FDone);
  inherited Destroy;
end;

{ Laeuft in der Warteschlange des Hauptthread: holt sich die naechste Ubergabe
  aus der Liste und arbeitet sie ab. }
procedure THandoffQueue.Drain;
var
  h: THandoff;
  proc: TMainCall;
begin
  { Die Einheit wird entladen (IDE-Ende): dann sind Sperre und Liste schon weg,
    und ein eingereihter Eintrag findet nichts mehr vor. Ohne diese Weiche
    greift der Drain auf freigegebenen Speicher. }
  if (_LiveLck = nil) or (_Live = nil) then Exit;
  repeat
    h := nil;
    _LiveLck.Enter;
    try
      if (_Live <> nil) and (_Live.Count > 0) then
      begin
        h := THandoff(_Live.Items[0]);
        _Live.Delete(0);
        h.FStarted := True;      { von hier an ist die IDE-Seite die Eigentuemerin }
      end;
    finally
      _LiveLck.Leave;
    end;
    if h = nil then Exit;        { nichts mehr eingereiht }
    proc := h.FProc;
    try
      if proc <> nil then proc();
    except
      on E: Exception do
        { die IDE-Seite faengt, was die Aktion wirft: sonst endet sie in der
          Nachrichten-Schleife der IDE, und der Wartende ruehmt einen Erfolg }
        h.FError := E.ClassName + ': ' + E.Message;
    end;
    { letzte Beruehrung mit diesem Objekt: danach gibt der Wartende frei }
    h.FDone.SetEvent;
  until False;
end;
function IsInMainThread: Boolean;
begin
  Result := TThread.CurrentThread.ThreadID = _MainThreadID;
end;

{ Die Frist, die ein IDE-Werkzeug auf seine Uebergabe wartet. Sie liegt unter
  der Grenze, die ein MCP-Empfaenger fuer eine Anfrage setzt (pi zum Beispiel
  60 s), damit der Anrufer unsere Erklaerung zu lesen bekommt und nicht seinen
  eigenen Client-Abbruch. }
function ToolHandoffBudgetMs: Integer;
begin
  Result := 45000;
end;

{ Die ehrliche Erklaerung fuer eine abgewiesene Uebergabe: was der Anrufer tun
  kann, und die klare Ansage, dass nichts geschehen ist. }
function HandoffRefusalNote: string;
begin
  if _RefuseHandoffs or (_Queue = nil) or (_Live = nil) then
    Exit('cancelled: the IDE is closing or this package was unloaded - the '
      + 'action did not run and nothing changed');
  if (_CancelFlag <> nil) and _CancelFlag^ then
    Exit('cancelled: the run was aborted before the action could start - '
      + 'nothing changed');
  Exit('the IDE did not reach this request within '
    + IntToStr(ToolHandoffBudgetMs div 1000)
    + ' s: a window or a long action holds its main thread. Nothing ran and '
    + 'nothing changed. Look at what the IDE is showing (editor_list, '
    + 'debugger_state, build_status) or ask the user to close the window, '
    + 'then call again.');
end;

procedure RefuseMainThreadHandoffs;
begin
  _RefuseHandoffs := True;
end;

procedure AllowMainThreadHandoffs;
begin
  _RefuseHandoffs := False;
end;

function MainThreadHandoffsRefused: Boolean;
begin
  Result := _RefuseHandoffs;
end;

procedure SetMainThreadHandoffCancel(aFlag: PBoolean);
begin
  _CancelFlag := aFlag;
end;

function MainThreadHandoffCancelFlag: PBoolean;
begin
  Result := _CancelFlag;
end;

function MainThreadHandoffTimeoutMs: Integer;
begin
  Result := _HandoffTimeoutMs;
end;

function MainThreadHandoffWarnMs: Integer;
begin
  Result := _HandoffWarnMs;
end;

procedure SetMainThreadHandoffLimitsForTesting(aTimeoutMs, aWarnMs: Integer);
begin
  if aTimeoutMs < 0 then aTimeoutMs := 0;
  if aWarnMs < 0 then aWarnMs := 0;
  _HandoffTimeoutMs := aTimeoutMs;
  _HandoffWarnMs := aWarnMs;
end;

function MainThreadId: TThreadID;
begin
  Result := _MainThreadID;
end;

function MainThreadConfirmed: Boolean;
begin
  Result := _MainConfirmed;
end;

procedure ConfirmMainThread;
var
  cur: TThreadID;
begin
  cur := TThread.CurrentThread.ThreadID;
  if _MainConfirmed and (cur <> _MainThreadID) then
  begin
    if not _IdWarningShown then
    begin
      _IdWarningShown := True;
      LogLn(llWarn, 'lm.maintread: main-thread confirmation came from thread ' +
        IntToStr(cur) + ', the recorded id ' + IntToStr(_MainThreadID) +
        ' is kept (an invented id decides whether a worker waits forever)');
    end;
    Exit;
  end;
  if (not _MainConfirmed) and (_MainThreadID <> 0) and (_MainThreadID <> cur) then
    LogLn(llWarn, 'lm.maintread: the main-thread id taken at package load (' +
      IntToStr(_MainThreadID) + ') is not this thread (' + IntToStr(cur) +
      '); the panel confirms its own thread as the main thread');
  _MainThreadID := cur;
  _MainConfirmed := True;
end;

function RunOnMainThreadTimeout(aProc: TMainCall; aTimeoutMs: Integer): Boolean;

  { Die Ubergabe aus der Liste zuruecknehmen, solange sie nicht uebernommen
    ist. Unter der Sperre gilt: entweder ist `FStarted` gesetzt, oder die Liste
    haelt die Ubergabe — beides zusammen nicht. Also kann die IDE-Seite danach
    nicht mehr zugreifen. }
  function TakeBack(aHandoff: THandoff): Boolean;
  var
    i: Integer;
  begin
    Result := False;
    _LiveLck.Enter;
    try
      if not aHandoff.FStarted then
      begin
        i := _Live.IndexOf(aHandoff);
        if i >= 0 then _Live.Delete(i);
        Result := True;
      end;
    finally
      _LiveLck.Leave;
    end;
  end;

var
  h: THandoff;
  err: string;
  giveUp: Boolean;
  waited: Int64;
  warned: Boolean;
begin
  if aTimeoutMs <= 0 then aTimeoutMs := _HandoffTimeoutMs;
  Result := False;
  if aProc = nil then Exit;
  if TThread.CurrentThread.ThreadID = _MainThreadID then
  begin
    aProc();
    Result := True;
    Exit;
  end;
  if _RefuseHandoffs then Exit;                    { IDE schliesst: verwerfen }
  if (_Queue = nil) or (_Live = nil) then Exit;    { die Einheit wird entladen }
  h := THandoff.Create(aProc);
  _LiveLck.Enter;
  try
    _Live.Add(h);
  finally
    _LiveLck.Leave;
  end;
  { Die Warteschlange nimmt den Eintrag nur bei knappem Speicher nicht an. Ohne
    Ruecknahme bliebe die Ubergabe in der Liste liegen, und eine spaetere Runde
    der Warteschlange fuehrte sie aus – fuer einen langst beendeten Lauf. } 
  try
    TThread.Queue(nil, @_Queue.Drain);
  except
    on E: Exception do
    begin
      TakeBack(h);
      FreeAndNil(h);
      LogLn(llWarn, 'main-thread handoff could not be queued: ' + E.ClassName +
        ' - the action will not run');
      Exit(False);
    end;
  end;
  waited := 0;
  warned := False;
  while True do
  begin
    if h.FDone.WaitFor(50) = wrSignaled then
    begin
      { die Ubergabe wird **vor** dem Wurf freigegeben: ein Fehler der
        IDE-Aktion darf kein Stueck Ubergabe zuruecklassen (mit heaptrc
        gemessen: ohne diese Folge bleiben Objekt, Ereignis und Kennung stehen) } 
      err := h.FError;
      FreeAndNil(h);
      if err <> '' then
        raise EMainThreadCall.Create('main-thread action failed: ' + err);
      Result := True;
      Exit;
    end;
    Inc(waited, 50);
    giveUp := ((_CancelFlag <> nil) and _CancelFlag^) or
              (waited >= aTimeoutMs);
    if giveUp and TakeBack(h) then
    begin
      { nicht uebernommen: der Wartende besitzt sie wieder und laesst sie los.
        Der eingereihte Eintrag findet in der Liste nichts mehr vor — die Aktion
        laeuft nie, und es bleibt nichts stehen: kein Leck, kein Zugriff auf ein
        freigegebenes Objekt, auch dann nicht wenn dieser Thread gleich endet. }
      if (_CancelFlag <> nil) and _CancelFlag^ then
        LogLn(llWarn, 'main-thread handoff abandoned on the abort of the run '
          + 'before it ran; the queue finds nothing, the action will not run')
      else
        LogLn(llWarn, 'main-thread handoff given up after ' + IntToStr(waited) +
          ' ms; the queue finds nothing, the action will not run');
      FreeAndNil(h);
      Exit(False);
    end;
    { uebernommen, aber nicht fertig: die IDE-Aktion laeuft, ein Abbruch waere
      ein halbes Ergebnis — also weiter warten, aber sichtbar }
    if (not warned) and (waited >= _HandoffWarnMs) then
    begin
      warned := True;
      if h.FStarted then
        LogLn(llWarn, 'main-thread action has been running for ' +
          IntToStr(waited) + ' ms (a modal IDE dialog or a long build holds '
          + 'the main thread)')
      else
        LogLn(llWarn, 'main-thread handoff has waited ' + IntToStr(waited) +
          ' ms without being taken (a modal IDE dialog or a long build blocks '
          + 'the main thread); it will be given up after '
          + IntToStr(aTimeoutMs) + ' ms');
    end;
  end;
end;

function RunOnMainThread(aProc: TMainCall): Boolean;
begin
  Result := RunOnMainThreadTimeout(aProc, 0);
end;

function WaitForWorkerWithDeadline(aWorker: TThread; aTimeoutMs: Integer): Boolean;
var
  start: QWord;
begin
  if aWorker = nil then Exit(True);
  if aTimeoutMs < 0 then aTimeoutMs := 0;
  start := GetTickCount64;
  while not aWorker.Finished do
  begin
    { CheckSynchronize holt die eingereihten Uebergaben in den aufrufenden
      Thread – ohne dieses Pumpen wartet der Worker auf eine Schleife, die es
      nicht mehr gibt. }
    CheckSynchronize(20);
    if aWorker.Finished then Break;
    if Int64(GetTickCount64 - start) >= Int64(aTimeoutMs) then Exit(False);
    Sleep(5);
  end;
  Result := True;
end;

initialization
  { Die Unit wird vom IDE-Package geladen, waehrend der IDE-Main-Thread
    laeuft -> ThreadID hier zuerkennen ist die Vorhand; sicher ist sie erst
    nach `ConfirmMainThread` (Befund MR-03). }
  _MainThreadID := TThread.CurrentThread.ThreadID;
  _Queue := THandoffQueue.Create;
  _Live := TList.Create;
  _LiveLck := TCriticalSection.Create;

finalization
  { Die IDE entlaedt das Paket: offene Ubergaben sind dann wertlos. Der
    Traeger der Warteschlange und die Liste bleiben bis zuletzt stehen, die
    Sperre zuerst – ein Worker, der gerade noch eine Ubergabe zuruecknimmt,
    findet die Sperre garantiert vor. }
  FreeAndNil(_LiveLck);
  FreeAndNil(_Live);
  FreeAndNil(_Queue);

end.
