{ SPDX-License-Identifier: Apache-2.0 }
{lazagent_mcp – lm.maintread
  Runs code in the IDE main thread (necessary because the agent is in a
  Worker thread is running, but the IDE is single-threaded.

  Completion (findings MR-01, RG-01 and ID-01 in findings qwen flash unsloth q6),
  2026-11-06: `Synchronize' returns only when the main thread
  handover has been processed. When the IDE is closed, the unit queue runs,
  But their message loop is ready – a handover, which is then
  Waiting, no one ever picks up again. The worker is in
  `Synchronize`, the main thread hangs in the destroyer of the panel while waiting for
  exactly this worker: permanent standstill, from the outside only with shooting
  and the session file holds the halved run. That is why there are
  the RefuseMainThreadHandoffs and the maintenance with deadline
  (‘WaitForWorkerWithDeadline’), which handles the queue on the side.

  The transfer itself was not cancelable (findings MR-02 and MR-03 of the same)
  Document, 2026-11-06: `Synchronize' puts the procedure in the queue
  And the caller stands therein without a time limit and without sight.
  Termination of the barrel. Does the IDE just have a modal dialogue or a long
  construction, the worker hangs without any reason; an IDE without a panel (different layout),
  exploded package file) holds the release question of the same result until
  10 minutes. The waiting loop was healed, the handover was not.

  Therefore, the handover is now in the **Queue** (‘TThread.Queue`) and
  The waiter asks for an event with a deadline. The owner of the handover is
  He gives them up (‘fabandoned’ under the lock before the
  the IDE page has acquired it, the IDE page no longer executes it and
  releases it itself – a second run on the object is thus excluded,
  and the queue only has its own entry. Surrender the
  IDE page first (‘FStarted’), no one cancels: a half-executed
  IDE action was worse than a long one.

  Abort: the mark is a pointer to the cancel field of the running run
  (‘SetMainThreadHandoffCancel’) – exactly the way the core makes its abort mark
  an den Provider weiterreicht (`src/core/lm.agentloop.pas`: `FProvider.CancelFlag
  := @aCancel.Cancelled`. Without a trademark, only the time limit applies
  (“MAINTHREAD HANDOFF TIMEOUT MS”); in both cases a protocol line
  Lost? no: she goes into the protocol, so that a broken stillness
  remains visible (same rule as the log unit counter).

  Main thread identifier (MR-03): the initialization phase catches it (the IDE)
  loads the package in the main thread, **but only confirms it
  `ConfirmMainThread`, which is called at the first setup of the panel. One
  Calling this confirmation from a different thread than the recorded writes
  a log line and leaves the detected identifier - a false
  Value otherwise determines the life and death of a thread.}
unit lm.maintread;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, SyncObjs;

type
  TMainCall = procedure of object;

  {Is thrown if the IDE page does not pass the above-level action
    could. Before switching to the queue, "Synchronize" threw the
    error of the action back to the waiting person; This is so preserved that a
    IDE tool does not return with half a success.}
  EMainThreadCall = class(Exception);

{True if the caller is currently running in the IDE main thread.}
function IsInMainThread: Boolean;

{False means: the handover was not carried out – the IDE closes
  (finding MR-01), the run is aborted or the deadline is over (finding
  MR-02. A caller from the main thread always continues directly; one
  Third-party thread only continues if the handover actually ran in the main thread.}
function RunOnMainThread(aProc: TMainCall): Boolean;

{Like RunOnMainThread, but with its own deadline for exactly this handover.
  The MCP server needs this: its client (pi) waits 60 s per request
  (ref/pi/packages/coding-agent/src/extensions/mcp/runtime.ts
  DEFAULT TIMEOUT SECONDS = 60), the global deadline of two minutes was too long.
  aTimeoutMs <= 0 takes the global deadline.}
function RunOnMainThreadTimeout(aProc: TMainCall; aTimeoutMs: Integer): Boolean;

{The period that an IDE tool waits for its delivery (below the limit),
  which sets one MCP-receiver per request), and the honest explanation for
  And then, what do you do and what do you do?
  that nothing happened.}
function ToolHandoffBudgetMs: Integer;
function HandoffRefusalNote: string;

{From now on, RunOnMainThread discards any handover from a foreign thread.
  Call before the destroyer of the panel so that no worker can
  Waiting queue that no one processes anymore (findings MR-01, RG-01).
  Backward with AllowMainThreadHandoffs.}
procedure RefuseMainThreadHandoffs;
procedure AllowMainThreadHandoffs;
function MainThreadHandoffsRefused: Boolean;

{Abort flag of a handoff (finding MR-02): pointer to the cancel field of the
  core; nil = no flag. The worker executing the run sets it, and it is
  taken back at the end of that run.}
procedure SetMainThreadHandoffCancel(aFlag: PBoolean);
function MainThreadHandoffCancelFlag: PBoolean;

{The time period waiting for a handover (milliseconds), and the threshold for
  the first line of the protocol. Test seam: a test program sets them for a
  Run cheaper without changing the deadline in the source code.}
function MainThreadHandoffTimeoutMs: Integer;
function MainThreadHandoffWarnMs: Integer;
procedure SetMainThreadHandoffLimitsForTesting(aTimeoutMs, aWarnMs: Integer);

{Identifier of the captured main thread and whether it is confirmed.}
function MainThreadId: TThreadID;
function MainThreadConfirmed: Boolean;

{Confirms the calling thread as the IDE main thread. In the first construction of the
  Call panels (finding MR-03): the initialization identifier is a
  Invention that only holds until the IDE itself speaks. A call from one
  other thread than the recorded one writes exactly one log line and
  changes nothing.}
procedure ConfirmMainThread;

{Wait aTimeoutMs for the completion of aWorker and work on it
  the queue (CheckSynchronize) – what already before the off switch
  And then it comes out like that. True = the worker is finished; False =
  The deadline is over, the worker still runs (then not release!).}
function WaitForWorkerWithDeadline(aWorker: TThread; aTimeoutMs: Integer): Boolean;

implementation

uses
  lm.log;

const
  {Deadline for delivery (finding MR-02). Long enough for a real one
    IDE construction; Afterwards, a breakdown is more honest than a standstill, which
    Users only with shooting loest.}
  MAINTHREAD_HANDOFF_TIMEOUT_MS = 120000;
  {A line of protocol as soon as a handover is so long: without it sees
    The user just says nothing happens.}
  MAINTHREAD_HANDOFF_WARN_MS = 5000;

type
  {A handover. She lives in the list ` Live`; her owner is who she is
    under the lock ` LiveLck` from the list **excludes**: the IDE page
    (then she executes it, and the waiter releases it after the signal)
    or the waiter (then she was not taken over, and he gives her immediately)
    frei).}
  THandoff = class
  private
    FDone: TEvent;
    FProc: TMainCall;
    FError: string;
    FStarted: Boolean;
    FFinished: Boolean;
    FAbandoned: Boolean;
  public
    constructor Create(aProc: TMainCall);
    destructor Destroy; override;
  end;

  {The constant carrier of the queue entry: **this** method is
    Never the method of delivery. Therefore, no entry in
    grab a released object, no matter how long the waiting person
    has already given up or if his thread is already over.}
  THandoffQueue = class
    procedure Drain;
  end;

var
  _MainThreadID: TThreadID = 0;
  _MainConfirmed: Boolean = False;
  _IdWarningShown: Boolean = False;
  _RefuseHandoffs: Boolean = False;
  _CancelFlag: PBoolean = nil;
  _StartedActionTimeout: Boolean = False;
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

{Runs in the main-thread queue: takes the next handoff from the
  list and executes it.}
procedure THandoffQueue.Drain;
var
  h: THandoff;
  proc: TMainCall;
  abandoned: Boolean;
begin
  {The unit is unloaded (IDE end): then lock and list are already gone,
    and there is no more classified entry. Without this switch
    The drain picks up on released memory.}
  if (_LiveLck = nil) or (_Live = nil) then Exit;
  repeat
    h := nil;
    _LiveLck.Enter;
    try
      if (_Live <> nil) and (_Live.Count > 0) then
      begin
        h := THandoff(_Live.Items[0]);
        _Live.Delete(0);
        h.FStarted := True;      {From here, the IDE page is the owner}
      end;
    finally
      _LiveLck.Leave;
    end;
    if h = nil then Exit;        {No longer included}
    proc := h.FProc;
    try
      if proc <> nil then proc();
    except
      on E: Exception do
        {the IDE page grinds what the action throws: otherwise it ends in the
          News loop of the IDE, and the waiting one boasts a success}
        h.FError := E.ClassName + ': ' + E.Message;
    end;
    {Taking over the conclusion under the lock: either still waiting
      someone (signal FDone, the object remains with the waiting person), or the
      Waiting has given up after FStarted (FAbandoned); Then there are the
      IDE page the object itself free, because no waiter has access anymore.}
    abandoned := False;
    _LiveLck.Enter;
    try
      h.FFinished := True;
      if h.FAbandoned then
        abandoned := True
      else
        h.FDone.SetEvent;
    finally
      _LiveLck.Leave;
    end;
    if abandoned then h.Free;
  until False;
end;
function IsInMainThread: Boolean;
begin
  Result := TThread.CurrentThread.ThreadID = _MainThreadID;
end;

{The period that an IDE tool is waiting for its delivery. It is below
  the boundary that an MCP responder sets for a request (pi for example)
  60 s) so that the caller gets to read our explanation and not his
  own client abort.}
function ToolHandoffBudgetMs: Integer;
begin
  Result := 45000;
end;

{The honest explanation for a rejected delivery: what the callers do
  can, and the clear announcement that nothing has happened.}
function HandoffRefusalNote: string;
begin
  if _StartedActionTimeout then
    Exit('the IDE had already started this action and it is still running '
      + 'after ' + IntToStr(ToolHandoffBudgetMs div 1000) + ' s. This call '
      + 'stopped waiting and cannot report the result: the action may still '
      + 'finish and change the IDE. Check editor_list, build_status or '
      + 'debugger_state, or close the window that holds the IDE, then call '
      + 'again.');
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

  {Take the handover from the list, as long as they are not taken over
    is. Under the lock applies: either `FStarted` is set, or the list
    Hold the handover — neither together. So the IDE page can be
    No more access.}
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

  {After FStarted, the waiter can no longer take back the handover:
    The IDE page runs it and is self-owner. He can, however,
    Transfer ownership for the conclusion to the IDE page (FAbandoned):
    Drain then releases the object itself. As long as the action is not
    is completed; FFinished usually signals delivery.}
  function AbandonStarted(aHandoff: THandoff): Boolean;
  begin
    Result := False;
    _LiveLck.Enter;
    try
      if aHandoff.FStarted and not aHandoff.FFinished then
      begin
        aHandoff.FAbandoned := True;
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
  _StartedActionTimeout := False;
  Result := False;
  if aProc = nil then Exit;
  if TThread.CurrentThread.ThreadID = _MainThreadID then
  begin
    aProc();
    Result := True;
    Exit;
  end;
  if _RefuseHandoffs then Exit;                    {IDE concludes: discard}
  if (_Queue = nil) or (_Live = nil) then Exit;    {the unit is unloaded}
  h := THandoff.Create(aProc);
  _LiveLck.Enter;
  try
    _Live.Add(h);
  finally
    _LiveLck.Leave;
  end;
  {The queue does not accept the entry only when memory is scarce. Without
    Returning would leave the handover in the list, and a later round
    The queue led them out - for a long run.}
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
      {the handover is released **before** the throw: an error of the
        IDE action must not leave a piece of handover (with heaptrc)
        measured: without this sequence, object, event and identifier remain standing}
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
      {He does not take it over: the waiter possesses it again and lets it go.
        The entered entry no longer appears in the list — the action
        never runs, and nothing stops: no leak, no access to a
        shared object, even if this thread ends the same.}
      if (_CancelFlag <> nil) and _CancelFlag^ then
        LogLn(llWarn, 'main-thread handoff abandoned on the abort of the run '
          + 'before it ran; the queue finds nothing, the action will not run')
      else
        LogLn(llWarn, 'main-thread handoff given up after ' + IntToStr(waited) +
          ' ms; the queue finds nothing, the action will not run');
      FreeAndNil(h);
      Exit(False);
    end;
    {Already taken over and not finished even after the tool period: the
      Callers get an honest rejection instead of waiting indefinitely; which:
      IDE action is allowed to end and releases the object itself.}
    if giveUp and AbandonStarted(h) then
    begin
      _StartedActionTimeout := True;
      LogLn(llWarn, 'main-thread action has been running for ' +
        IntToStr(waited) + ' ms; the call stops waiting after the tool '
        + 'deadline, the IDE action may still finish');
      Exit(False);
    end;
    {Taken over, but not finished: the IDE action is running, a cancellation would be
      half a result — so keep waiting, but visible}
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
    {CheckSynchronize gets the rowed handovers in the calling
      Thread – without this pumping, the worker waits for a loop that
      There is no more.}
    CheckSynchronize(20);
    if aWorker.Finished then Break;
    if Int64(GetTickCount64 - start) >= Int64(aTimeoutMs) then Exit(False);
    Sleep(5);
  end;
  Result := True;
end;

initialization
  {The unit is loaded by the IDE package while the IDE main thread is
    running. The ThreadID read here is the expected main-thread ID; it is
    verified against ConfirmMainThread (finding MR-03).}
  _MainThreadID := TThread.CurrentThread.ThreadID;
  _Queue := THandoffQueue.Create;
  _Live := TList.Create;
  _LiveLck := TCriticalSection.Create;

finalization
  {The IDE unloads the package: open transfers are then worthless. The
    carriers of the queue and the list remain until the last
    Lock first – a worker who just takes back a handover,
    The lock is guaranteed.}
  FreeAndNil(_LiveLck);
  FreeAndNil(_Live);
  FreeAndNil(_Queue);

end.
