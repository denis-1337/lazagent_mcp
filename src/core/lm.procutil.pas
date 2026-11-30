{ SPDX-License-Identifier: Apache-2.0 }
{lazagent_mcp – lm.procutil
  Report the exit status of a process so that a model does not
  Misunderstood. fcl-process: ExitCode is 0 if a program is
  Signal ends (crash, kill) – “exit=0” reads for the model as
  Success. The signal number is only in the raw state of waitpid.
  Level 0, headless-testable.}
unit lm.procutil;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, process;

const
  {No fetched waitpid status: neither exit number nor signal.}
  RAW_STATUS_UNKNOWN = Low(Integer);

  {The four meanings of a fetched waitpid status. `END KIND UNKNOWN'
    This means: the end is not fetched, the number at the point is not
    Statement. `END KIND STOPPED` and `END KIND CONTINUED` report a child who:
    * *not ended**: the waitpid status of a stopped child wears in
    lower byte $7F, that of a continued $13 (the signal number is in the
    upper byte. Both do not fall under "end of a signal".}
  END_KIND_UNKNOWN = 0;
  END_KIND_EXIT = 1;
  END_KIND_SIGNAL = 2;
  END_KIND_STOPPED = 3;
  END_KIND_CONTINUED = 4;

  {The two lower bytes by which the two non-end forms can be recognized
    and the area in which a signal number is located on Linux.}
  STOP_STATUS_MARKER = $7F;
  CONTINUED_STATUS_MARKER = $13;
  LOWEST_REAL_SIGNAL = 1;
  HIGHEST_REAL_SIGNAL = 64;

{Signal names that really occur in programs (crash, kill).}
function SignalName(aSignal: Integer): string;

{What the fetched waitpid status means: one of the four END KIND values above.
  The probe of this round (build/probe r317 stop.log) shows that the two
  non-end forms of fcl-process **not** can be supplied: one with
  SIGSTOP stuffed child (state T in /proc) remains after fcl-process
  `Running=1` with the placeholder as raw status. The forms come from the
  Waipid call itself (WUNTRACED) and thus from every point that
  status is collected directly.}
function EndKindOf(aRawStatus: Integer): Integer;

{waitpid status (Unix): the signal number **which has reported an end**; 0 at
  regular exit, in the case of an unclaimed status and in the two forms, which are not
  End report (stopped $7F, continued $13). A negative value is the
  Signal number that reports fcl-process after its own `terminate`. Before the correction
  the mask also ran through the non-end forms: the status 127 of a
  stopped child became signal number 127, for which there is no name
  (`units/core.lm.procutil.md`, Finding PU-07).}
function SignalOfStatus(aRawStatus: Integer): Integer;

{The exit line for the model: 'exit=3' or
  'exit=-1 (killed by signal 11 SIGSEGV)'.}
function ExitLine(aExitCode, aRawStatus: Integer): string;

{Own home directory, if not detectable. FPC 3.2.2 does not have
  GetHomeDir in SysUtils; HOME (Unix) or USERPROFILE (Windows) is the
  A way that a shell also takes.}
function UserHomeDir: string;

{Lead a leading '~' / '~/' into a real path. A model
  writes '~/script.sh' because that is the usual notation; fcl-process
  and exec know no tilde and report 'Executable not found: '~/...'
  without indication. 'User' is not touched.}
function ExpandUserHome(const aPath: string): string;

{Search command with path part relative to the specified cwd.
  fcl-process searches for a program in the caller's folder, not in the cwd of the
  Process: './prog' with cwd=<folder> finds nothing else. Naked names
  stay with the PATH search - a shell guides a program from the
  Current folders also only with './' off.}
function ResolveCommand(const aCmd, aCwd: string): string;

{Exit code and raw status of a completed process, safely read.
  Not to fetch the raw status on a platform without this word,
  if fcl-process throws, and as long as the process is not yet picked up.
  In all three cases, the built-in unknown value is
  `RAW STATUS UNKNOWN` from above, **not** the -1: fcl-process itself reports
  -1, as long as the end is not picked up, and this is a placeholder, no
  signal number. Measurement in round 313 with build/probe r313 raw status
  '/bin/sh -c kill -SEGV': before picking up -1, after picking up 139
  (=11 with the core bit 128), the exit code remains 0. Taken over as
  a signal number became the false fact 'killed by signal 1'
  (SIGHUP) for a process that ended with the segmentation error.
  If you read the unknown value, you can ask: a session brings the end
  at the closest glance (src/core/lm.term.pas:555-563). For the case
  without picked up end, both are considered as no statement: the raw status on
  Unknown and the exit code to -1, not to the 0 of fcl-process.}
procedure ProcessStatus(aProc: TProcess; out aExitCode, aRawStatus: Integer);

const
  {Deadline waiting for a job to be picked up at the end of a process
    may be: It is not a deterrent: it runs only as long as the end
    not to fetch, and usually ends after the first look, because
    a finished child is an orphaned child, and waitpid arrives immediately
    back. Measured in build/probe r313 end pickup at 120
    abstaining meetings. The old source (no deadline, no protection)
    Names **in 17 out of 120 cases an invented SIGHUP * *
    (`exit=-1 (killed by signal 1)`) instead of the segmentation error - but
    only under load, twenty-four load processes on eight cores
    (build/probe_r313_endabholung_vorrunde_last.log: 103 correct, 17
    invented. Unencumbered, the race does not occur (same source),
    120 of 120 correct, build/probe r313 end pickup preliminary unloaded.log.
    With the deadline call even under load all 120 their end
    (build/probe r313 end pickup after last.log). In the intermediate stage
    - only the protection, no deadline - the notification was a gap instead
    a lie: `exit=-1` without any signal in 18 out of 120 cases
    (build/probe r313 end pickup previously.log). The race is therefore a
    It is a burden; the time limit takes it, not the burden.}
  END_STATUS_LIMIT_MS = 5000;

{Gets the end of a process within a deadline and reads only then
  status. An end is only a fact when it is picked up:
  fcl-process picks it up when looking at `Running` (a waitpid without waiting),
  and only after that is the raw status the number of the end. Prior notification
  fcl-process made the placeholder -1, and the path through `SignalOfStatus`
  from this an asserted SIGHUP (measurement in build/probe r313 raw status: before)
  the pick-up −1, after pick-up 139).

  The return value indicates whether the end is picked up within the deadline; up to
  at the end of the period, the unknown value applies, and thus also the
  Exit code as no statement (ProcessStatus). An ongoing process
  is not explained for the end: the period runs out without a fact
  to deliver.}
function WaitEndStatus(aProc: TProcess; aLimitMs: Integer;
  out aExitCode, aRawStatus: Integer): Boolean;

{--- Process trees -------------------------------------------------------
  TProcess.Terminate meets only the direct child. Start the child but
  his own program - 'sh -c "sleep 40" is the everyday case -, lives the
  Grandson continues, and the grandson keeps the output line open: a reader remains
  In the book until the grandson is ready by himself. Measured in round 238
  (build/probe r238 term.log): 39983 ms for 'sh -c "echo $$; sleep 40" against
  51 ms for 'sleep 40' without intermediate shell. The number of grandchildren does not matter,
  The full life is maintained.}

const
  {The grace period between the clean and the hard signal.}
  PROC_STOP_GRACE_MS = 300;
  PROC_SIGTERM = 15;
  PROC_SIGKILL = 9;
  {Maximum number of processes that a tree delivers at most: a process,
    He who incessantly fathers children must not make the search endless.
    Lower than ten levels, Lazagent does nothing.}
  PROC_TREE_MAX_PIDS = 64;
  PROC_TREE_MAX_DEPTH = 10;

{The direct living children of aPid in aOut (numbers as text). One
  process, which has already ended but has not yet been picked up (state "Z"), is
  no more children: he holds nothing open, and a signal hits nothing. Without
  /proc remains aOut empty.}
procedure AddDirectChildPids(aPid: Integer; aOut: TStrings);

{The number of living processes in the tree that adheres to aPid - aPid
  itself, a process that is only waiting for its collection,
  not. A tree without aPid counts 0.}
function CountProcessTree(aPid: Integer): Integer;

{aSignal to every living process of the tree, the deepest first. There are
  number of processes that the signal number has reached.}
function SignalProcessTree(aPid, aSignal: Integer): Integer;

{Finishes the tree under aPid: SIGTERM, grace period PROC STOP GRACE MS, then
  SIGKILL for everything still alive. Returns the number of processes that
  still living after the hard signal (0 = the tree is gone). Without /proc
  Do nothing; then -1.}
function StopProcessTree(aPid: Integer): Integer;

{Sets the FD CLOEXEC glass to the exact file descriptor of this process that
  The listening TCP socket from aPort. A program that includes the IDE under the
  Debugger starts, otherwise inherits this base: the MCP port remains occupied, also
  if the IDE is to be restarted (LIMITATIONS point 22). One
  blanket round about all file descriptors also caught the pipes of the
  Debuggers, therefore the search over the inode from /proc/net/tcp and the own
  File descriptors. Without /proc nothing happens; aNote always says what happens
  is, and the number of marked bases is the result.}
function MarkListeningSocketCloseOnExec(aPort: Integer;
  out aNote: string): Boolean;

implementation

{$IFDEF UNIX}
{
  fpOpen/fpRead/fpClose/fpKill: read /proc and send a signal to a process
  by the process number. The pattern also takes lm.policy.pas
  (line 12-14): the unit remains buildable even without this unit.}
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
  {'~user/...' is the tilde of another user - who were to be dissolved
    One rate, no resolution.}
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
  {Naked names remain in the PATH search - a shell leads
    Program from the current folder also only with './'.}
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
    {a negative number reports fcl-process after its own `terminate`: the number
      of the transmitted signal, the child is finished}
    Exit(END_KIND_SIGNAL);
  {The two marks sit in the full lower byte: one ended by a signal
    Child has namlch the signal in the lower byte **and* the core bit $80 in it, a
    So lower byte to $FF is an end. Measured in
    build/probe r317 stop after.log, Part 4: the status word of a person with SIGSTOP
    stopped child is 4991 = 19*256 + $7F (lower byte $7F, oher byte 19),
    One that ended with SIGKILL is 9.}
  if (aRawStatus and $FF) = STOP_STATUS_MARKER then Exit(END_KIND_STOPPED);
  if (aRawStatus and $FF) = CONTINUED_STATUS_MARKER then Exit(END_KIND_CONTINUED);
  if (aRawStatus and $7F) <> 0 then Exit(END_KIND_SIGNAL);
  Exit(END_KIND_EXIT);
end;

function SignalOfStatus(aRawStatus: Integer): Integer;
var
  kind: Integer;
begin
  {fcl-process reports two forms. The waitpid status: lower byte 0 =>
     regular exit code, otherwise the signal number (the core dump bit $80)
     Does not count to the number. And after TProcess.Terminate: the negative
     signal number. Both are an end. The two forms of the stopped and the
     Continued child report **no** end and therefore do not wear
     Signal number in this function - its signal number is in the upper byte
     and is read by `ExitLine` from the status itself.}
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
      {A child who was stopped did not end. The number in the upper
        Byte is the signal that stopped it. Measured before: the status
        127 reported 'killed by signal 127', as well as the status word 4991, which
        the kernel for a child stopped with SIGSTOP (measured in
        build/probe r317 stop before.log Part 4: waitpid with WUNTRACED gives 4991,
        the child is in T; the same word reported 'killed by signal 127'.}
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
    {no fetched ending: no number at the point is a statement}
    Exit('exit=-1');
  sig := SignalOfStatus(aRawStatus);
  if (kind = END_KIND_SIGNAL) and ((sig < LOWEST_REAL_SIGNAL) or (sig > HIGHEST_REAL_SIGNAL)) then
    {the number is outside the range in which a signal may lie:
      No reason to claim a signal ended the child}
    Exit('exit=-1 (ended by an unrecognised status ' + IntToStr(aRawStatus) + ')');
  if sig = 0 then
    Exit('exit=' + IntToStr(aExitCode));
  {A truncated program had no exit code; ExitCode is 0 here,
    and 'exit=0' reads like success for the model.}
  nm := SignalName(sig);
  if nm <> '' then nm := ' ' + nm;
  Result := 'exit=-1 (killed by signal ' + IntToStr(sig) + nm + ')';
end;

procedure ProcessStatus(aProc: TProcess; out aExitCode, aRawStatus: Integer);
var
  ec, raw: Integer;
begin
  {Round 316: both outputs are created in intermediate values and
    Set at the end all at once. If a caller calls the output figures directly
    to the fields of an object that reads another thread, was the stand
    in between: first the number (0, as long as fcl-process does not end
    Then the raw status. The reader saw a pair of a number
    without a fetched end and reported `exit=0`. Measured in
    build/probe r316 before.log: 5897105 such messages in 400 sessions that
    end with 5.}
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
  {Round 316, second step: on Unix, the number ** is taken from the raw status * *
    read, not from a second query of fcl-process. The probe
    of this round (build/probe r316 verlauf.log) shows the two stages of one
    Child ending with 5: when running (exit code 0, raw status -1), after
    the collection (exit code 5, raw status 1280). Read the unity of both
    Numbers one after the other and at this moment fetches another thread with
    The end of his "running" view comes from the number before the
    pick up and the raw status from the stand afterwards - a pair of two worlds,
    that remained as `exit=0` final at the meeting
    (build/probe r316 after.log: 1 of 400 sessions with this last
    Notification. A single grip on the raw status and the number from it
    Can't have this crack.}
  try
    raw := aProc.ExitStatus;
  except
    raw := RAW_STATUS_UNKNOWN;
  end;
  {The placeholder of fcl-process for the not yet picked up end is
    no signal number: the negative number is defined by `SignalOfStatus` as
    The signal sent to us reads and turns from an open end
    claimed SIGHUP. A message really ended by SIGHUP comes into
    positive form (waitpid status 1), our own signals are reported
    fcl-process as negative number of the transmitted signal - measured in
    build/probe r313 terminate with Terminate(0), Terminate(15) and
    Terminates(1), which yielded all -15.}
  if raw = -1 then
    raw := RAW_STATUS_UNKNOWN;
  {If the end is not picked up, the exit code is not a statement:
    fcl-process delivers 0 as long as the child is running or the end is not
    "Exit=0" reads like success for the model. Measured
    in build/probe r313 raw status (exit code 0 before and after collection, which
    Raw status -1 before and 139 after pickup) and in the suite
    `TestProcessStatusBeforeCollectIsNoSignal`, which precedes the correction
    'exit=0' reported.}
  if raw = RAW_STATUS_UNKNOWN then
    ec := -1
  else if raw < 0 then
    {a negative number reports fcl-process after its own `terminate`: this is
      the number of the transmitted signal, not an exit code}
    ec := -1
  else if (raw and $7F) <> 0 then
    {the child is terminated by a signal (lower byte the number that
      Core-Bit $80 does not count to number: there is no exit code}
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
    {`Running` is the look that picks up: fcl-process calls for waitingpid
      without waiting. If the process is not yet picked up, the
      Raw status of the placeholder, and it is seen again.}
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
{Read a /proc file. Your size is not in the directory entry,
  So it is read to the end, not to Groesse.}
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

{Parent number and condition from /proc/<pid>/stat. The name of the process is
  in brackets and can contain brackets, therefore behind the last one.
  Behind it comes first the state ('R', 'S', 'D', 'Z', ...), then the
  Parental number. A process in state 'Z' is finished and just waiting for
  his father: he holds no line open and no signal hits him,
  That is why it is considered gone. False without the file, without a number or
  Process number that does not (anymore) exist.}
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
  {No /proc: the children can not be found. The caller is on
    The direct child back.}
end;
{$ENDIF}

{For now: the father before his children. Who signals goes backwards
  Over the list - otherwise reapen father sooner than you find the children.}
{$IFDEF UNIX}
{The number returned from the collected pointer: over the unrepresented number,
  so that the compiler does not warn (4082) about converting pointers into
  Reports signed figures - the comparison and area problems
  This conversion is the reason why the helpers get the numbers so.}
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
        if known then Continue;   {A cycle is trapped here}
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
      {SIGKILL is not processed at the same moment: the kernel gives
        the process only at the next termination point. Without this
        The value reported a process that is already dead.}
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
  {The FD_CLOEXEC flag: bit 0 of a file descriptor's flags
    (FD_CLOEXEC = 1). The FPC 3.2.2 RTL does not define this name, so use our
    own constant - set with fpFcntl(fd, F_SETFD, ...).}
  FD_CLOEXEC_FLAG = 1;

  {All entries when searching /proc/self/fd. This in newer RTLs
    existing faAnyAll does not know the RTL of FPC 3.2.2, and faDirectory alone
    does not see the symlinks on sockets: measured faDirectory delivers a
    Descriptor, faDirectory or faSysFile four and $FF four.}
  FD_LIST_ALL_ATTRS = $FF;

{The inodes of listening sockets from aPort: /proc/net/tcp and /proc/net/tcp6
  carry per line `sl local_address rem_address st tx_queue:rx_queue
  tr:tm->when retrnsmt uid timeout inode`; The inode is in the tenth field.
  (tx queue:rx queue and tr:tm->when are each a field), the listening line wears
  `st = 0A`, and the port is hexadecimal behind the colon. Measured at
  the run IDE: Port 4571 -> `00000000:11DB ... 0A ... 1269366` and
  `/proc/<pid>/fd/16 -> socket:[1269366]`.}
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
        {a reading error on /proc does not destroy anything here: it only becomes
          nothing found};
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

{On each file descriptor of this process pointing to one of the inodes,
  set the FD CLOEXEC glasses. And then, the searcher’s own way.
  But his link does not point to a socket.}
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
