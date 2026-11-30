{ SPDX-License-Identifier: Apache-2.0 }
{lazagent_mcp – lm.tools.run
  run_program: command as an argument array (NO shell string => no
  shell injection). Timeout + terminate; stdout+stderr combined
  (poStderrToOutPut); output head+tail as pi output accumulator (MIT).
  Level 2, headless-testable.}
unit lm.tools.run;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpjson, process, pipes, syncobjs,
  lm.tools, lm.jsonrpc, lm.textcut, lm.procutil;


const
  MAX_OUT_CHARS = 16000;
  {Delay time for the output after the process is finished.}
  READ_GRACE_MS = 2000;
  {Duration that run program accepts.}
  MIN_TIMEOUT_SEC = 1;
  MAX_TIMEOUT_SEC = 600;

type
  TRunProgramTool = class(TLMTool)
  public
    constructor Create;
    function Execute(aArgs: TJSONObject; out aErr: string): string; override;
  end;

  {Builds an fpcunit test program and starts it with XML output. None
    Shell call: fpc and the test program are arguments for run program.}
  TRunFpcUnitTool = class(TLMTool)
  public
    constructor Create;
    function Execute(aArgs: TJSONObject; out aErr: string): string; override;
  end;

  {Persistent interactive process: the caller starts one process, writes
    stdin, reads stdout/stderr in chunks and stops it when done. No shell is
    involved for the command itself; stdin is sent byte-for-byte.}
  TProcessStartTool = class(TLMTool)
  public
    constructor Create;
    function Execute(aArgs: TJSONObject; out aErr: string): string; override;
  end;

  TProcessSendTool = class(TLMTool)
  public
    constructor Create;
    function Execute(aArgs: TJSONObject; out aErr: string): string; override;
  end;

  TProcessReadTool = class(TLMTool)
  public
    constructor Create;
    function Execute(aArgs: TJSONObject; out aErr: string): string; override;
  end;

  TProcessStopTool = class(TLMTool)
  public
    constructor Create;
    function Execute(aArgs: TJSONObject; out aErr: string): string; override;
  end;

  TProcessListTool = class(TLMTool)
  public
    constructor Create;
    function Execute(aArgs: TJSONObject; out aErr: string): string; override;
  end;

procedure RegisterRunTools(reg: TLMToolRegistry);

{Read the summary from the XML that consoletestrunner writes.
  aTest filters a single test name; aPassed/aFailed/aErrored/aIgnored
  They are just the right tests. False if there is no report.}
function ParseFpcUnitReport(const aXml: string; const aTest: string;
  out aRun, aPassed, aFailed, aErrored, aIgnored: Integer): Boolean;

function AccumulateOutput(const aText: string; aMax: Integer): string;

{Duration to the acceptable range. A model that takes 1800 seconds
  asks, gets 600 – but must learn that it was cut off,
  otherwise it considers the cut-off a hang of the program.}
function ClampTimeoutSec(aRequested: Integer): Integer;

{Head + note + tail, total under aMax. aTotalBytes is the real
  Then there is the resurrection of the resurrection.}
function FormatRunOutput(const aHead, aTail: string;
  aTotalBytes, aMax: Integer): string;

implementation

{$IFDEF UNIX}
uses
  baseunix;
{$ENDIF}

procedure RegisterRunTools(reg: TLMToolRegistry);
begin
  reg.Add(TRunProgramTool.Create);
  reg.Add(TRunFpcUnitTool.Create);
  reg.Add(TProcessStartTool.Create);
  reg.Add(TProcessSendTool.Create);
  reg.Add(TProcessReadTool.Create);
  reg.Add(TProcessStopTool.Create);
  reg.Add(TProcessListTool.Create);
end;

const
  STDIN_WRITE_TIMEOUT_MS = 5000;
  STDIN_POLL_MS = 10;

{Write stdin with a hard deadline. Without this deadline, a program
  that his input does not read (or no longer runs), for always in
  a writing process on a full pipe. On UNIX, the writer
  non-blocking; a full pipe writing process delivers 0 and we wait
  by the deadline. On platforms without this path, the process will not
  started instead of risking an unlimited writing process.}
function WriteInputWithDeadline(aProc: TProcess; const aText: string;
  aTimeoutMs: Integer; out aErr: string): Boolean;
var
  stream: TOutputPipeStream;
  data: PAnsiChar;
  remaining, n: Integer;
  deadline: QWord;
{$IFDEF UNIX}
  flags: cInt;
{$ENDIF}
begin
  Result := False;
  aErr := '';
  if aText = '' then
    Exit(True);
  stream := aProc.Input;
  if stream = nil then
  begin
    aErr := 'stdin pipe is not open';
    Exit;
  end;
{$IFDEF UNIX}
  flags := fpFcntl(stream.Handle, 3);       {F_GETFL}
  if (flags < 0) or (fpFcntl(stream.Handle, 4, flags or O_NONBLOCK) <> 0) then
  begin
    aErr := 'stdin pipe could not be made non-blocking; refusing an ' +
      'unbounded write';
    Exit;
  end;
{$ELSE}
  aErr := 'stdin is not supported safely on this platform';
  Exit;
{$ENDIF}
  data := PAnsiChar(aText);
  remaining := Length(aText);
  deadline := GetTickCount64 + QWord(aTimeoutMs);
  while remaining > 0 do
  begin
    n := stream.Write(data^, remaining);
    if n > 0 then
    begin
      Inc(data, n);
      Dec(remaining, n);
    end
    else if GetTickCount64 >= deadline then
    begin
      aErr := 'stdin write timed out after ' + IntToStr(aTimeoutMs) +
        ' ms; the process was stopped before it could read the input';
      Exit;
    end
    else
      Sleep(STDIN_POLL_MS);
  end;
  Result := True;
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
    Exit(SafeCutText(aHead, aMax));   {everything read, nothing discarded}
  note := '--output truncated: ' + IntToStr(aTotalBytes) + ' chars produced, ' +
    IntToStr(aTotalBytes - Length(aHead) - Length(aTail)) + LongNoteTail;
  room := aMax - Length(note) - 2;
  if room < 8 then
    {The note alone fills aMax: without it, at least the head remains.}
    Exit(KeepHeadText(aHead, aMax));
  half := room div 2;
  h := KeepHeadText(aHead, half);
  t := KeepTailText(aTail, room - Length(h));
  Result := h + LineEnding + note + LineEnding + t;
end;

{Reader thread: blocking read until pipe EOF (0) or error.
  Main-Thread monitors deadline and terminates the process if necessary,
  Whereupon the reader sees EOF.}
type
  TOutputReader = class(TThread)
  private
    FLock: TCriticalSection;
    {The output is NEVER completely collected. A program that has 200 MB
      spits out (build log, cat on a large file, endless loop),
      otherwise cost 200 RAM in the panel: the cut-off happened only after the
      Reading. Read on, keep only head and tail.}
    FAll: string;    {Full output as long as it remains below MAX OUT CHARS}
    FHead: string;   {The first MAX OUT CHARS}
    FTail: string;   {the last MAX OUT CHARS, rolling}
    FTotal: Int64;   {All of them are denied, and they are denied.}
  public
    Proc: TProcess;
    {True only if the main thread outputs the process to this thread,
      Because the pipe is still open. The main thread must not
      And then there is another read.}
    OwnsProc: Boolean;
    constructor Create(aProc: TProcess);
    destructor Destroy; override;
    procedure Execute; override;
    procedure AppendText(const aText: string);
    {Head or tail, even if the read is still running.}
    function HeadSnapshot: string;
    function TailSnapshot: string;
    {Real amount of read bytes, including the rejected middle.}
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
      {Still fits the whole edition: it remains complete.}
      FAll := FAll + aText;
      Exit;
    end;
    {Darueber: what was already completely there becomes the head; then head fueling,
      rotate the tail, discard the middle.}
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

{Pipe readings are pieces, not lines: a read ends in the middle of a
  Line (compiler error messages are sent in several small writes)
  issued. May not insert any line advances, otherwise the
  Output the message ('Error: I' / 'dentifier not found').}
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
  SetLength(Spec, 5);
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
  Spec[4].Name := 'stdin'; Spec[4].Typ := ptString; Spec[4].Required := False;
  Spec[4].Description := 'text written to the program''s standard input before '
    + 'the input is closed; useful for filters and non-interactive prompts';
end;

function TRunProgramTool.Execute(aArgs: TJSONObject; out aErr: string): string;
var
  cmd, cwd, stdinText: string;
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
  treeVorher, treeNachher: Integer;
  treeText: string;
begin
  aErr := '';
  cmd := aArgs.Get('command', '');
  cwd := ExpandUserHome(aArgs.Get('cwd', ''));
  requested := aArgs.Get('timeoutSec', 60);
  timeoutSec := ClampTimeoutSec(requested);
  stdinText := aArgs.Get('stdin', '');

  argsArr := TStringList.Create;
  proc := TProcess.Create(nil);
  try
    data := aArgs.Find('args');
    if (data <> nil) and (data.JSONType = jtArray) then
      for i := 0 to TJSONArray(data).Count - 1 do
      begin
        {A model can send zero or a number as an argument. The
          fpjson access to it throws an exception; the notification of the
          Registry error ('Cannot convert data from Null value') does not help the
          model. Here is converted or clearly reported back.}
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
      {A non-existent cwd so far only gave 'exit=127' without indication;
        The model could not classify the error.}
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
    {Stdin is written byte-accurately and then closed. One programme,
      that reads (cat, read, an interpreter without arguments), gets otherwise
      No EOF and wait until timeout. The border protects the server
      an input that is larger than the tool argument budget. The
      The writing process itself has a deadline: a full pipe and a child who
      does not read, must not hold the tool call endlessly.}
    if Length(stdinText) > 65536 then
    begin
      aErr := 'stdin is too large (limit 65536 bytes)';
      proc.Terminate(0);
    end
    else
    begin
      if stdinText <> '' then
      begin
        if not WriteInputWithDeadline(proc, stdinText, STDIN_WRITE_TIMEOUT_MS,
             notiz) then
        begin
          aErr := notiz;
          StopProcessTree(proc.ProcessID);
          proc.Terminate(0);
          Exit('');
        end;
      end;
    end;
    proc.CloseInput;
    timedOut := False;
    pipeOpen := False;
    treeVorher := -1;
    treeNachher := -1;
    treeText := '';
    reader := TOutputReader.Create(proc);
    reader.Start;
    start := GetTickCount64;
    while proc.Running and
          (GetTickCount64 - start < QWord(timeoutSec) * 1000) do
      Sleep(50);
    if proc.Running then
    begin
      {The whole tree, not just the direct child: starts the child
        own program (a script that provides a service in the background)
        starts), this lives on, keeps the output line open, and the
        Reader does not see EOF - the tool is waiting (the gap out)
        measured in a probe run under build/probe (r238, term.log; probe logs are
        not kept in the repository). Without /proc
        The old way remains alone.}
      {The number of cancellations is recorded and named: StopProcessTree
        provides the number of processes following SIGTERM, grace period and SIGKILL
        still living, and CountProcessTree the number of processes involved in the
        The deadline is in the tree. Both together are the only number that
        Model learns about his background child. Measured in
        build/probe r320 tree before.log (twelfth run per case, deadline 1s, without
        read: the tree size at the deadline is in the simple case
        `sh -c "sleep 6"` **2**, with background child
        `sh -c "sleep 4 & echo started; sleep 4"` **3**, with the cancelled
        Kind `sh -c "(sleep 6 &) ; echo started; sleep 6"` **2** - the
        Child is not in the tree - and over two generations
        `sh -c "sh -c 'sleep 5 & sleep 5'; sleep 6"` **4**; StopProcessTree
        delivers in all **48** cases **0** and the check after 100 ms
        also 0 (an own process does not escape SIGKILL), the termination
        It costs at most **45 ms**. The first version of this probe mass
        3, 4, 3 and 5 because they call the whole `/bin/sh -c "..." as a script
        behind `-c` and thus had a double shell
        (build/probe r320 tree before double shell.log). That's the answer to the question, "no."
        Child" makes distinguishable from "a child escape": the number of
        Survivors do not distinguish it (always zero), because a
        a child (case C, under the one) is not in the tree -
        there report **2** stopped processes and **0** survivors, and
        The output line remains open. It only becomes distinguishable from
        the number of interruptions **and* the warning about the open pipe
        (Finding RU-01, below). Without /proc, CountProcessTree counts zero, that would be
        a statement instead of a measurement; The number is therefore only reported
        After the question about /proc.}
      treeVorher := -1;
      if FileExists('/proc/self/stat') then
        treeVorher := CountProcessTree(proc.ProcessID);
      treeNachher := StopProcessTree(proc.ProcessID);
      if treeNachher < 0 then
        proc.Terminate(0);
      timedOut := True;
    end;
    {The question of the end is intentionally behind the limitation: a
      in fcl-process the number −1 in the raw state, and
      Which is not a signal (measured in build/probe r314 gets exit status).
      Over 120 time-outs of this location (build/probe r314 runsh),
      unloaded and under load) is never a conceived signal number
      become; once stood exit=143, the number that a shell while waiting
      can report on a received signal itself (128+15).}
    ProcessStatus(proc, ec, raw);   {ec + raw status: the raw status
                                       contains the signal number}
    {The reader sees EOF as soon as no one writes into the pipe anymore. Haelt
      a grandchild opens the pipe - a script that in the background
      Service starts -, never comes EOF: reader.WaitFor would the tool
      Unlimited block, even after the timeout. Hence the deadline and,
      if the pipe is still open, delivery of process and pipe to the
      Thread. The part read so far is the result.}
    {The grace period is counted according to the real time, not according to sleep.
      Steps: `Sleep(20)` needs real length (scheduler, load), and a
      Number who pays twenty per step knows nothing about it (finding)
      RU-03 in findings_qwen_flash_unsloth_q6/units/core.lm.tools.run.md).
      Measured at this point: the number loop needed 2049 ms without load
      and 2131 ms under sixteen only calculating processes on a
      Eight-core computer; the clock loop holds the same limit
      (build/probe r326 after-term before 0.log) and
      build/probe_r326_nachfrist_vor_16.log, six runs each).
      lm.procutil counts its grace period longest after the clock
      (src/core/lm.procutil.pas:604 and :616).}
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
      {Partial output before termination is exactly what the model will see
        must (e.g. half-finished build log) - not discard it.}
      aErr := 'timeout after ' + IntToStr(timeoutSec) + 's (terminated)';
      if requested <> timeoutSec then
        aErr := aErr + ': requested ' + IntToStr(requested) + 's became ' +
          IntToStr(timeoutSec) + 's (limit ' + IntToStr(MIN_TIMEOUT_SEC) +
          '..' + IntToStr(MAX_TIMEOUT_SEC) + 's)';
      partial := Trim(FormatRunOutput(head, tail, total, MAX_OUT_CHARS));
      if partial <> '' then
        aErr := aErr + LineEnding + '--output before timeout--' + LineEnding + partial;
      {The number of the child on the side that supplies the loop. Measured in
        build/probe_r321_exit_vor.log (36 timeouts, deadline 1s, each
        two: the proper outputs of the tool call the exit line in all
        36, the delivered pages in **0 of 36**, and all 36 delivered pages
        We started with Timeout After. Without this line, three are different.
        Expenditure indistinguishable: a child on SIGTERM with his own
        Number ends ('exit=3'), a child who ignores SIGTERM and only the
        SIGKILL succumbs to termination ('exit=-1 (killed by signal 9 SIGKILL)'), and
        a child as defined by SIGTERM ('exit=-1' (killed by signal 15)
        ‘SIGTERM’. The line is in front of the note so that the reference of the note to
        the exit line also on the delivered page a line above the note
        finds.}
      aErr := aErr + LineEnding + '--child exit-- ' + ExitLine(ec, raw);
    end;
    Result := ExitLine(ec, raw) + LineEnding +
      '--output--' + LineEnding + FormatRunOutput(head, tail, total, MAX_OUT_CHARS);
    if timedOut then
      begin
        {The point from round 314 and what the delivery measurement says about it.
          Over 120 time-crossings of this place called ** not a single * *
          Result of the tool's own act
          (build/probe r318 formen before.log), and from the sides that loop the
          actually delivers the model, call **0 of 120** the own deed and
          * *0** start with `exit' =
          (build/probe r318 delivery pre corrected correction.log): the
          Loop takes the error page as soon as it is filled
          (`if outErr <> '' then res.Content := outErr else res.Content := summary`
          in src/core/lm.agentloop.pas:874-880). Then, their own deeds are done.
          * *both** pages - in the edition for the callers who
          take the return value, and on the error side, which supplies the loop.
          The number on the exit line remains unchanged.}
        {The number of cancellations depends on the note, not on the exit line: the
          exit line remains the number of the child (form verification)
          CheckTimeoutDeedShape in tests/test maintread.lpr prohibits
          input value in ExitLine).}
        if treeVorher >= 0 then
          treeText := ' (tree stop: ' + IntToStr(treeVorher) +
            ' processes stood in the tree, ' + IntToStr(treeNachher) +
            ' still alive)'
        else
          treeText := '';
        notiz := LineEnding + '--note-- ' +
          'the run tool ended this child after its own ' + IntToStr(timeoutSec) +
          's deadline: the exit line above describes the child, not the tool' +
          treeText;
        Result := Result + notiz;
        aErr := aErr + notiz;
      end;
    if pipeOpen then
      begin
        {Findings collection findings RU-01
          (/home/muckl/findings_qwen_flash_unsloth_q6/units/core.lm.tools.run.md):
          the warning about the borrowed pipe holds only at the output, which
          Loop delivers with filled error side but only this
          (`if outErr <> '' then res.Content := outErr else res.Content := summary`
          in src/core/lm.agentloop.pas:874-880). Measured before correction
          (build/probe_r319_rohr_vor.log), 12 runs per case:

            Case A deadline 1s, `sleep 4 & echo started; sleep 4`: 12
                    Timeouts, pipe warning **0** times in your own
                    Issue — the tree demolition over /proc
                    (StopProcessTree in src/core/lm.procutil.pas:175, :591-618:
                    SIGTERM, grace period, SIGKILL) caught the child closing the pipe,
                    PipeOpen is never achieved
            Case B deadline 10s, `sleep 4 & echo started`: **0**
                    Timeouts, pipe warning 12 times in the own
                    Issue and **12* times on the delivered page — on the
                    quiet path, the error side is empty, the warning reaches
                    the model:
            Case C deadline 1s, `(sleep 6 &) ; echo started; sleep 6`: the
                    Background child is released (his father ends, it
                    comes under the one) and escapes the tree-breaking: 12
                    Timeouts, pipe warning **12** times in your own
                    Output and **0** times on the delivered page

          The result is thus confirmed in its effect, in its welcome.
          But corrected: on the usual time-crossing path
          the open pipe not on (case A), on the quiet path it is the
          Rule (case B), and on the time-crossing path it only
          lost when a cancelled child breaks the pipe against the tree
          holds (Case C).
          The warning is not postponed, it comes in addition to the
          Error side - and only if it is already filled: on the quiet
          Path led a hanging on the error side to make the loop
          Error page and the result is considered an error.}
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

function ReadAllTextFile(const aPath: string): string;
var
  f: TFileStream;
  b: string;
begin
  Result := '';
  if not FileExists(aPath) then Exit;
  f := TFileStream.Create(aPath, fmOpenRead or fmShareDenyNone);
  try
    SetLength(b, f.Size);
    if Length(b) > 0 then
      f.Read(PChar(b)^, Length(b));
    Result := b;
  finally
    f.Free;
  end;
end;

function ExitCodeFromRun(const aText: string): Integer;
var
  p, q: Integer;
begin
  Result := 1;
  p := Pos('exit=', aText);
  if p = 0 then Exit;
  p := p + Length('exit=');
  q := p;
  while (q <= Length(aText)) and (aText[q] <> #10) and (aText[q] <> #13)
    and (aText[q] <> ' ') do Inc(q);
  Result := StrToIntDef(Copy(aText, p, q - p), 1);
end;

constructor TRunFpcUnitTool.Create;
begin
  inherited Create('run_fpcunit_project',
    'Build an fpcunit test program with fpc and run it with XML output. ' +
    'Returns {built, exit_code, run, passed, failed, errored, ignored, ' +
    'output_slice}. suite/test filter the report; suite is passed to the ' +
    'fpcunit runner, test filters the XML testcase names. No shell is used.');
  SetLength(Spec, 5);
  Spec[0].Name := 'project'; Spec[0].Typ := ptPath; Spec[0].Required := True;
  Spec[0].Description := 'the .lpr test program (or a .pas program source)';
  Spec[1].Name := 'suite'; Spec[1].Typ := ptString; Spec[1].Required := False;
  Spec[1].Description := 'optional fpcunit suite class name; passed as --suite=';
  Spec[2].Name := 'test'; Spec[2].Typ := ptString; Spec[2].Required := False;
  Spec[2].Description := 'optional single test method; filters the XML report';
  Spec[3].Name := 'build'; Spec[3].Typ := ptBoolean; Spec[3].Required := False;
  Spec[3].Description := 'build with fpc before the run (default true)';
  Spec[4].Name := 'timeoutSec'; Spec[4].Typ := ptInteger; Spec[4].Required := False;
  Spec[4].Description := 'time limit in seconds (default 120, allowed 1..600)';
end;

function ParseFpcUnitReport(const aXml: string; const aTest: string;
  out aRun, aPassed, aFailed, aErrored, aIgnored: Integer): Boolean;
var
  p, q, e: Integer;
  nm, res: string;

  function AttrValue(const aText: string; const aAttr: string; aFrom: Integer;
    out aValue: string): Integer;
  var
    k, v: Integer;
  begin
    Result := 0;
    aValue := '';
    k := Pos(aAttr + '="', Copy(aText, aFrom, MaxInt));
    if k = 0 then Exit;
    Inc(k, aFrom - 1);
    v := k + Length(aAttr) + 2;
    e := Pos('"', Copy(aText, v, MaxInt));
    if e = 0 then Exit;
    aValue := Copy(aText, v, (k + Length(aAttr) + 2 + e - 1) - v);
    Result := k + Length(aAttr) + 2 + e - 1;
  end;

begin
  aRun := 0; aPassed := 0; aFailed := 0; aErrored := 0; aIgnored := 0;
  if Pos('<TestResults>', aXml) = 0 then Exit(False);
  p := 1;
  while True do
  begin
    q := Pos('<Test Name="', Copy(aXml, p, MaxInt));
    if q = 0 then Break;
    p := p + q - 1 + Length('<Test Name="');
    e := Pos('"', Copy(aXml, p, MaxInt));
    if e = 0 then Break;
    nm := Copy(aXml, p, e - 1);
    p := p + e - 1;
    AttrValue(aXml, 'Result', p, res);
    {Find the end of the found test mark so that the next test
      really is the next one.}
    if (aTest = '') or SameText(nm, aTest) then
    begin
      Inc(aRun);
      if res = 'OK' then Inc(aPassed)
      else if res = 'Failed' then Inc(aFailed)
      else if res = 'Error' then Inc(aErrored)
      else if res = 'Ignored' then Inc(aIgnored);
    end;
    p := p + Length(nm);
  end;
  if (aTest = '') and (aRun = 0) then
  begin
    {Fallback for empty/older reports: the number in the document.}
    Result := Pos('<NumberOfRunTests>', aXml) > 0;
  end
  else
    Result := aRun > 0;
end;

function StrField(const aXml, aTag: string): Integer;
var
  p, q: Integer;
  s: string;
begin
  Result := 0;
  p := Pos('<' + aTag + '>', aXml);
  if p = 0 then Exit;
  p := p + Length(aTag) + 2;
  q := Pos('</' + aTag + '>', Copy(aXml, p, MaxInt));
  if q = 0 then Exit;
  s := Copy(aXml, p, q - 1);
  TryStrToInt(s, Result);
end;

function TRunFpcUnitTool.Execute(aArgs: TJSONObject; out aErr: string): string;
var
  project, suite, testName, exe, xmlFile, buildOut, runOut, xml, slice: string;
  cwd, tool: string;
  buildWanted: Boolean;
  timeoutSec, requested, rc, run, passed, failed, errored, ignored: Integer;
  runner: TRunProgramTool;
  a, bargs, failObj, child: TJSONObject;
  b: TJSONArray;
  e, note: string;
begin
  aErr := '';
  project := ExpandFileName(ExpandUserHome(aArgs.Get('project', '')));
  suite := aArgs.Get('suite', '');
  testName := aArgs.Get('test', '');
  buildWanted := aArgs.Get('build', True);
  requested := aArgs.Get('timeoutSec', 120);
  timeoutSec := ClampTimeoutSec(requested);
  if project = '' then
  begin
    aErr := 'project is required (the .lpr test program)';
    Exit('');
  end;
  if not FileExists(project) then
  begin
    aErr := 'project not found: ' + project;
    Exit('');
  end;
  cwd := ExtractFileDir(project);
  exe := IncludeTrailingPathDelimiter(GetTempDir) + 'lm_fpcunit_' +
    ExtractFileName(ChangeFileExt(project, ''));
  xmlFile := exe + '.xml';
  DeleteFile(xmlFile);
  tool := 'fpc';
  if not buildWanted then
    ; // the test run still needs the executable
  runner := TRunProgramTool.Create;
  try
    if buildWanted then
    begin
      bargs := TJSONObject.Create;
      try
        bargs.Add('command', tool);
        b := TJSONArray.Create;
        b.Add('-B');
        b.Add('-Fu' + cwd);
        b.Add('-o' + exe);
        b.Add(project);
        bargs.Add('args', b);
        bargs.Add('cwd', cwd);
        bargs.Add('timeoutSec', timeoutSec);
        buildOut := runner.Execute(bargs, e);
      finally
        bargs.Free;
      end;
      if e <> '' then
      begin
        {fpc is missing or the call fails: no XML report, but a
          An honest expansion question.}
        failObj := TJSONObject.Create;
        failObj.Add('built', False);
        failObj.Add('run', 0); failObj.Add('passed', 0); failObj.Add('failed', 0);
        failObj.Add('errored', 0); failObj.Add('ignored', 0);
        failObj.Add('output_slice', buildOut + LineEnding + e);
        Result := failObj.AsJSON;
        failObj.Free;
        Exit;
      end;
      if Pos('exit=0', buildOut) = 0 then
      begin
        failObj := TJSONObject.Create;
        failObj.Add('built', False);
        failObj.Add('run', 0); failObj.Add('passed', 0); failObj.Add('failed', 0);
        failObj.Add('errored', 0); failObj.Add('ignored', 0);
        failObj.Add('output_slice', buildOut);
        Result := failObj.AsJSON;
        failObj.Free;
        Exit;
      end;
    end
    else if not FileExists(exe) then
    begin
      aErr := 'the test program has not been built yet: ' + exe;
      Exit('');
    end;
    a := TJSONObject.Create;
    try
      a.Add('command', exe);
      b := TJSONArray.Create;
      b.Add('--all');
      b.Add('--format=xml');
      b.Add('--file=' + xmlFile);
      if suite <> '' then b.Add('--suite=' + suite);
      a.Add('args', b);
      a.Add('cwd', cwd);
      a.Add('timeoutSec', timeoutSec);
      runOut := runner.Execute(a, e);
    finally
      a.Free;
    end;
    rc := ExitCodeFromRun(runOut);
    xml := ReadAllTextFile(xmlFile);
    if xml = '' then
    begin
      {If the runner does not write the file, the output is the only
        honest source; no invented report.}
      aErr := 'the fpcunit runner left no XML report';
      Exit('');
    end;
    if not ParseFpcUnitReport(xml, testName, run, passed, failed, errored,
      ignored) then
    begin
      aErr := 'the fpcunit report is not an XML test report';
      Exit('');
    end;
    slice := KeepTailText(runOut, 2000);
    child := TJSONObject.Create;
    child.Add('built', True);
    child.Add('exit_code', rc);
    child.Add('run', run);
    child.Add('passed', passed);
    child.Add('failed', failed);
    child.Add('errored', errored);
    child.Add('ignored', ignored);
    child.Add('project', project);
    child.Add('suite', suite);
    child.Add('test', testName);
    child.Add('output_slice', slice);
    Result := child.AsJSON;
    child.Free;
  finally
    runner.Free;
  end;
end;


{---- Persistent process sessions -----------------------------------------}

const
  PROCESS_MAX_SESSIONS = 32;
  PROCESS_OUT_MAX_CHARS = 60000;
  PROCESS_READ_MAX_MS = 5000;
  PROCESS_READ_MIN_CHARS = 100;
  PROCESS_READ_DEFAULT_CHARS = 12000;
  PROCESS_IDLE_SLEEP_MS = 50;

type
  TProcessSession = class;
  TProcessSessionReader = class(TThread)
  private
    FSession: TProcessSession;
    FProc: TProcess;
  public
    constructor Create(aSession: TProcessSession; aProc: TProcess);
    procedure Execute; override;
  end;

  TProcessSession = class
  private
    FSessionID, FCommand, FCwd: string;
    FLock: TCriticalSection;
    FProc: TProcess;
    FReader: TProcessSessionReader;
    FOutput: string;
    FTruncated: Boolean;
    FState: string;
    FExitCode, FRawStatus: Integer;
    FStopping: Boolean;
    FStartTick, FLastUse: QWord;
  public
    constructor Create(const aSessionID, aCommand, aCwd: string;
      aProc: TProcess);
    destructor Destroy; override;
    procedure StartReader;
    procedure AppendOutput(const aText: string);
    procedure ReaderDone(aExitCode, aRawStatus: Integer);
    procedure WaitForOutput(aWaitMs: Integer);
    procedure Stop;
    function SendText(const aText: string; aEof: Boolean; out aErr: string): Boolean;
    function SessionID: string;
    function CommandLine: string;
    function Cwd: string;
    function Pid: Integer;
    function StateName: string;
    function ExitCode: Integer;
    function RawStatus: Integer;
    function TakeOutput(aMaxChars: Integer; out aText: string;
      out aTruncated: Boolean): Boolean;
    function HasOutput: Boolean;
    function IsRunning: Boolean;
    procedure Touch;
  end;

var
  FProcessSessions: TList = nil;
  FProcessLock: TCriticalSection = nil;
  FProcessSeq: Integer = 0;

{A session object with the fields that the agent uses for the next step
  needs. aWithOutput takes the previously undelivered output buffer; the
  Callers may not subsequently deliver the buffer.}
function SessionToObject(aSession: TProcessSession; aWithOutput: Boolean;
  const aNote: string): TJSONObject;
var
  txt: string;
  trunc: Boolean;
begin
  Result := TJSONObject.Create;
  Result.Add('session', aSession.SessionID);
  Result.Add('command', aSession.CommandLine);
  Result.Add('cwd', aSession.Cwd);
  Result.Add('pid', aSession.Pid);
  Result.Add('state', aSession.StateName);
  if aSession.StateName <> 'running' then
  begin
    Result.Add('exit_code', aSession.ExitCode);
    Result.Add('raw_status', aSession.RawStatus);
  end;
  if aWithOutput then
  begin
    txt := '';
    trunc := False;
    aSession.TakeOutput(PROCESS_OUT_MAX_CHARS, txt, trunc);
    Result.Add('output', txt);
    Result.Add('output_truncated', trunc);
  end;
  if aNote <> '' then
    Result.Add('note', aNote);
end;

constructor TProcessSessionReader.Create(aSession: TProcessSession;
  aProc: TProcess);
begin
  inherited Create(True);
  FreeOnTerminate := False;
  FSession := aSession;
  FProc := aProc;
end;

procedure TProcessSessionReader.Execute;
var
  chunk: array[0..4095] of char;
  n: LongInt;
  s: string;
  ec, raw: Integer;
begin
  while not Terminated do
  begin
    n := 0;
    try
      n := FProc.Output.Read(chunk, SizeOf(chunk));
    except
      n := 0;
    end;
    if n <= 0 then Break;
    SetLength(s, n);
    Move(chunk, s[1], n);
    FSession.AppendOutput(s);
  end;
  ProcessStatus(FProc, ec, raw);
  FSession.ReaderDone(ec, raw);
end;

constructor TProcessSession.Create(const aSessionID, aCommand, aCwd: string;
  aProc: TProcess);
begin
  inherited Create;
  FSessionID := aSessionID;
  FCommand := aCommand;
  FCwd := aCwd;
  FProc := aProc;
  FLock := TCriticalSection.Create;
  FOutput := '';
  FTruncated := False;
  FState := 'running';
  FExitCode := -1;
  FRawStatus := RAW_STATUS_UNKNOWN;
  FStopping := False;
  FStartTick := GetTickCount64;
  FLastUse := FStartTick;
end;

destructor TProcessSession.Destroy;
begin
  Stop;
  if FReader <> nil then
    FReader.Free;
  if FProc <> nil then
    FProc.Free;
  FLock.Free;
  inherited Destroy;
end;

procedure TProcessSession.StartReader;
begin
  FReader := TProcessSessionReader.Create(Self, FProc);
  FReader.Start;
end;

procedure TProcessSession.AppendOutput(const aText: string);
begin
  if aText = '' then Exit;
  FLock.Enter;
  try
    FOutput := FOutput + aText;
    if Length(FOutput) > PROCESS_OUT_MAX_CHARS then
    begin
      FOutput := KeepTailText(FOutput, PROCESS_OUT_MAX_CHARS);
      FTruncated := True;
    end;
    FLastUse := GetTickCount64;
  finally
    FLock.Leave;
  end;
end;

procedure TProcessSession.ReaderDone(aExitCode, aRawStatus: Integer);
begin
  FLock.Enter;
  try
    FExitCode := aExitCode;
    FRawStatus := aRawStatus;
    if FStopping then
      FState := 'stopped'
    else
      FState := 'exited';
    FLastUse := GetTickCount64;
  finally
    FLock.Leave;
  end;
end;

procedure TProcessSession.WaitForOutput(aWaitMs: Integer);
var
  deadline: QWord;
begin
  deadline := GetTickCount64 + QWord(aWaitMs);
  while GetTickCount64 < deadline do
  begin
    FLock.Enter;
    try
      if (FOutput <> '') or (FState <> 'running') then Exit;
    finally
      FLock.Leave;
    end;
    Sleep(PROCESS_IDLE_SLEEP_MS);
  end;
end;

procedure TProcessSession.Stop;
var
  deadline: QWord;
begin
  FLock.Enter;
  try
    FStopping := True;
  finally
    FLock.Leave;
  end;
  if FProc <> nil then
  begin
    if FProc.Running then
    begin
      if StopProcessTree(FProc.ProcessID) < 0 then
        FProc.Terminate(0);
    end;
  end;
  if FReader <> nil then
  begin
    deadline := GetTickCount64 + 3000;
    while (not FReader.Finished) and (GetTickCount64 < deadline) do
      Sleep(10);
    if not FReader.Finished then
    begin
      {Terminates sets only the brand; A blocking read only awakens the
        End of the pipe. After the kill, wait for the end so that the
        Destructor does not release the reader during a read.}
      FReader.Terminate;
      deadline := GetTickCount64 + 2000;
      while (not FReader.Finished) and (GetTickCount64 < deadline) do
        Sleep(10);
    end;
  end;
  FLock.Enter;
  try
    if FState = 'running' then
      FState := 'stopped';
  finally
    FLock.Leave;
  end;
  if FProc <> nil then
    FProc.CloseInput;
end;

function TProcessSession.SendText(const aText: string; aEof: Boolean;
  out aErr: string): Boolean;
var
  sendErr: string;
begin
  Result := False;
  aErr := '';
  {The state lock is held only for the short question, not while
    of writing: a full pipe writing process read and
    process stop do not wait for always on the same lock. The
    Process lock of tools further prevents simultaneous stop
    the same session.}
  FLock.Enter;
  try
    if FState <> 'running' then
    begin
      aErr := 'process is not running (state: ' + FState + ')';
      Exit;
    end;
    FLastUse := GetTickCount64;
  finally
    FLock.Leave;
  end;
  if not WriteInputWithDeadline(FProc, aText, STDIN_WRITE_TIMEOUT_MS, sendErr) then
  begin
    {A full pipe without a reading child is a hanging process; which:
      Session ends instead of blocking the lock or tools.}
    if FProc <> nil then
    begin
      if StopProcessTree(FProc.ProcessID) < 0 then
        FProc.Terminate(0);
    end;
    aErr := sendErr;
    Exit;
  end;
  if aEof then
    FProc.CloseInput;
  FLock.Enter;
  try
    FLastUse := GetTickCount64;
  finally
    FLock.Leave;
  end;
  Result := True;
end;

function TProcessSession.SessionID: string;
begin
  Result := FSessionID;
end;
function TProcessSession.CommandLine: string;
begin
  Result := FCommand;
end;
function TProcessSession.Cwd: string;
begin
  Result := FCwd;
end;
function TProcessSession.Pid: Integer;
begin
  if FProc = nil then Result := -1 else Result := FProc.ProcessID;
end;
function TProcessSession.StateName: string;
begin
  FLock.Enter;
  try
    Result := FState;
  finally
    FLock.Leave;
  end;
end;
function TProcessSession.ExitCode: Integer;
begin
  FLock.Enter;
  try
    Result := FExitCode;
  finally
    FLock.Leave;
  end;
end;
function TProcessSession.RawStatus: Integer;
begin
  FLock.Enter;
  try
    Result := FRawStatus;
  finally
    FLock.Leave;
  end;
end;
function TProcessSession.HasOutput: Boolean;
begin
  FLock.Enter;
  try
    Result := FOutput <> '';
  finally
    FLock.Leave;
  end;
end;
function TProcessSession.IsRunning: Boolean;
begin
  Result := StateName = 'running';
end;
function TProcessSession.TakeOutput(aMaxChars: Integer; out aText: string;
  out aTruncated: Boolean): Boolean;
var
  s: string;
begin
  FLock.Enter;
  try
    s := FOutput;
    FOutput := '';
    aTruncated := FTruncated;
    FTruncated := False;
  finally
    FLock.Leave;
  end;
  Result := s <> '';
  if Length(s) > aMaxChars then
  begin
    s := SafeCutText(s, aMaxChars);
    aTruncated := True;
  end;
  aText := s;
end;
procedure TProcessSession.Touch;
begin
  FLock.Enter;
  try
    FLastUse := GetTickCount64;
  finally
    FLock.Leave;
  end;
end;

{The global list is always kept under FProcessLock. The Reader Threads
  take only the lock of your own session; A stop cannot be made with a
  interleave with an append to the same session.}
function FindSession(const aID: string): TProcessSession;
var
  i: Integer;
begin
  Result := nil;
  for i := 0 to FProcessSessions.Count - 1 do
    if TProcessSession(FProcessSessions[i]).SessionID = aID then
      Exit(TProcessSession(FProcessSessions[i]));
end;

procedure RemoveSession(aSession: TProcessSession);
var
  i: Integer;
begin
  for i := 0 to FProcessSessions.Count - 1 do
    if TProcessSession(FProcessSessions[i]) = aSession then
    begin
      FProcessSessions.Delete(i);
      Exit;
    end;
end;

function ParseArgsArray(aArgs: TJSONObject; aList: TStringList;
  out aErr: string): Boolean;
var
  data: TJSONData;
  item: TJSONData;
  i: Integer;
begin
  Result := False;
  aErr := '';
  data := aArgs.Find('args');
  if (data <> nil) and (data.JSONType = jtArray) then
    for i := 0 to TJSONArray(data).Count - 1 do
    begin
      item := TJSONArray(data).Items[i];
      if item = nil then
      begin
        aErr := 'args[' + IntToStr(i) + '] is empty';
        Exit;
      end;
      if item.JSONType = jtString then
        aList.Add(item.AsString)
      else if item.JSONType in [jtNumber, jtBoolean] then
        aList.Add(item.AsJSON)
      else
      begin
        aErr := 'args[' + IntToStr(i) + '] must be a text value ' +
          '(objects and arrays are not arguments)';
        Exit;
      end;
    end;
  Result := True;
end;

{---- process_start ------------------------------------------------------}

constructor TProcessStartTool.Create;
begin
  inherited Create('process_start',
    'Start a persistent process. It returns a session id; process_send writes '
    + 'its stdin, process_read drains stdout/stderr, process_stop ends it. '
    + 'No shell is involved. The process is kept until it exits or is stopped.');
  Writing := True;
  SetLength(Spec, 4);
  Spec[0].Name := 'command'; Spec[0].Typ := ptString; Spec[0].Required := True;
  Spec[0].Description := 'executable path or name';
  Spec[1].Name := 'args'; Spec[1].Typ := ptStringArray; Spec[1].Required := False;
  Spec[1].Description := 'argument list';
  Spec[2].Name := 'cwd'; Spec[2].Typ := ptWritePath; Spec[2].Required := False;
  Spec[2].Description := 'working directory';
  Spec[3].Name := 'stdin'; Spec[3].Typ := ptString; Spec[3].Required := False;
  Spec[3].Description := 'optional initial stdin text; more can be sent with '
    + 'process_send';
end;

function TProcessStartTool.Execute(aArgs: TJSONObject; out aErr: string): string;
var
  cmd, cwd, initial, note: string;
  argsArr: TStringList;
  proc: TProcess;
  session: TProcessSession;
  id: string;
  i: Integer;
begin
  aErr := '';
  cmd := Trim(aArgs.Get('command', ''));
  if cmd = '' then
  begin
    aErr := 'process_start: command is required';
    Exit('');
  end;
  cwd := ExpandUserHome(aArgs.Get('cwd', ''));
  initial := aArgs.Get('stdin', '');
  argsArr := TStringList.Create;
  proc := TProcess.Create(nil);
  session := nil;
  try
    if not ParseArgsArray(aArgs, argsArr, aErr) then Exit('');
    proc.Executable := ResolveCommand(cmd, cwd);
    for i := 0 to argsArr.Count - 1 do
      proc.Parameters.Add(argsArr[i]);
    if cwd <> '' then
    begin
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
    if Length(initial) > 65536 then
    begin
      aErr := 'initial stdin is too large (limit 65536 bytes)';
      proc.Terminate(0);
      Exit('');
    end;
    FProcessLock.Enter;
    try
      if FProcessSessions.Count >= PROCESS_MAX_SESSIONS then
      begin
        aErr := 'too many persistent processes (limit ' +
          IntToStr(PROCESS_MAX_SESSIONS) + '); stop one with process_stop';
        proc.Terminate(0);
        Exit('');
      end;
      Inc(FProcessSeq);
      id := 'p' + IntToStr(FProcessSeq);
      session := TProcessSession.Create(id, cmd, cwd, proc);
      proc := nil;
      session.StartReader;
      FProcessSessions.Add(session);
    finally
      FProcessLock.Leave;
    end;
  finally
    if proc <> nil then proc.Free;
    argsArr.Free;
  end;
  if session <> nil then
  begin
    session.Touch;
    note := '';
    if initial <> '' then
      if not session.SendText(initial, False, note) then
        note := 'initial stdin failed: ' + note
      else
        note := '';
    if note = '' then
      note := 'use process_read to collect output, process_send to write ' +
        'stdin, process_stop to end it';
    Result := SessionToObject(session, False, note).FormatJSON;
  end;
end;

{---- process_send -------------------------------------------------------}

constructor TProcessSendTool.Create;
begin
  inherited Create('process_send',
    'Write text to a persistent process''s stdin. Set eof=true to close stdin '
    + 'after writing; the process then sees EOF.');
  Writing := True;
  SetLength(Spec, 3);
  Spec[0].Name := 'session'; Spec[0].Typ := ptString; Spec[0].Required := True;
  Spec[0].Description := 'session id from process_start';
  Spec[1].Name := 'input'; Spec[1].Typ := ptString; Spec[1].Required := False;
  Spec[1].Description := 'text written byte-for-byte (add your own newline)';
  Spec[2].Name := 'eof'; Spec[2].Typ := ptBoolean; Spec[2].Required := False;
  Spec[2].Description := 'close stdin after writing (default false)';
end;

function TProcessSendTool.Execute(aArgs: TJSONObject; out aErr: string): string;
var
  sid, input: string;
  eof: Boolean;
  session: TProcessSession;
  o: TJSONObject;
  sendErr: string;
begin
  aErr := '';
  sid := aArgs.Get('session', '');
  input := aArgs.Get('input', '');
  eof := aArgs.Get('eof', False);
  if sid = '' then
  begin
    aErr := 'process_send: session is required';
    Exit('');
  end;
  if Length(input) > 65536 then
  begin
    aErr := 'input is too large (limit 65536 bytes)';
    Exit('');
  end;
  FProcessLock.Enter;
  try
    session := FindSession(sid);
    if session = nil then
    begin
      aErr := 'unknown process session: ' + sid;
      Exit('');
    end;
    if not session.SendText(input, eof, sendErr) then
    begin
      aErr := sendErr;
      Exit('');
    end;
    o := SessionToObject(session, False, '');
    try
      o.Add('written_bytes', Length(input));
      o.Add('eof', eof);
      Result := o.FormatJSON;
    finally
      o.Free;
    end;
  finally
    FProcessLock.Leave;
  end;
end;

{---- process_read -------------------------------------------------------}

constructor TProcessReadTool.Create;
begin
  inherited Create('process_read',
    'Read what a persistent process has written since the last read. '
    + 'waitSec waits a short time for fresh output; maxChars caps this answer. '
    + 'The session stays alive and can be read again.');
  Writing := False;
  SetLength(Spec, 3);
  Spec[0].Name := 'session'; Spec[0].Typ := ptString; Spec[0].Required := True;
  Spec[0].Description := 'session id from process_start';
  Spec[1].Name := 'waitSec'; Spec[1].Typ := ptInteger; Spec[1].Required := False;
  Spec[1].Description := 'seconds to wait for output (default 0, max 5)';
  Spec[2].Name := 'maxChars'; Spec[2].Typ := ptInteger; Spec[2].Required := False;
  Spec[2].Description := 'maximum characters to return (default 12000)';
end;

function TProcessReadTool.Execute(aArgs: TJSONObject; out aErr: string): string;
var
  sid: string;
  waitSec, waitMs, maxChars: Integer;
  session: TProcessSession;
  o: TJSONObject;
begin
  aErr := '';
  sid := aArgs.Get('session', '');
  if sid = '' then
  begin
    aErr := 'process_read: session is required';
    Exit('');
  end;
  waitSec := aArgs.Get('waitSec', 0);
  if waitSec < 0 then waitSec := 0;
  if waitSec > PROCESS_READ_MAX_MS div 1000 then
    waitSec := PROCESS_READ_MAX_MS div 1000;
  waitMs := waitSec * 1000;
  maxChars := aArgs.Get('maxChars', PROCESS_READ_DEFAULT_CHARS);
  if maxChars < PROCESS_READ_MIN_CHARS then maxChars := PROCESS_READ_MIN_CHARS;
  if maxChars > PROCESS_OUT_MAX_CHARS then maxChars := PROCESS_OUT_MAX_CHARS;
  FProcessLock.Enter;
  try
    session := FindSession(sid);
    if session = nil then
    begin
      aErr := 'unknown process session: ' + sid;
      Exit('');
    end;
    session.Touch;
    if (session.StateName = 'running') and (waitMs > 0) then
      session.WaitForOutput(waitMs);
    o := SessionToObject(session, True, '');
    try
      if o.Get('output', '') = '' then
      begin
        if session.StateName = 'running' then
          o.Add('note', 'nothing arrived on the process output since the last read')
        else
          o.Add('note', 'the process has exited; no output since the last read');
      end;
      Result := o.FormatJSON;
    finally
      o.Free;
    end;
  finally
    FProcessLock.Leave;
  end;
end;

{---- process_stop -------------------------------------------------------}

constructor TProcessStopTool.Create;
begin
  inherited Create('process_stop',
    'Stop a persistent process, return its final output and close the session. '
    + 'The process tree is terminated, not left in the background.');
  Writing := True;
  SetLength(Spec, 1);
  Spec[0].Name := 'session'; Spec[0].Typ := ptString; Spec[0].Required := True;
  Spec[0].Description := 'session id from process_start';
end;

function TProcessStopTool.Execute(aArgs: TJSONObject; out aErr: string): string;
var
  sid: string;
  session: TProcessSession;
  o: TJSONObject;
begin
  aErr := '';
  sid := aArgs.Get('session', '');
  if sid = '' then
  begin
    aErr := 'process_stop: session is required';
    Exit('');
  end;
  FProcessLock.Enter;
  try
    session := FindSession(sid);
    if session = nil then
    begin
      aErr := 'unknown process session: ' + sid;
      Exit('');
    end;
    session.Stop;
    o := SessionToObject(session, True, '');
    try
      o.Add('stopped', True);
      Result := o.FormatJSON;
    finally
      o.Free;
    end;
    RemoveSession(session);
    session.Free;
  finally
    FProcessLock.Leave;
  end;
end;

{---- process_list -------------------------------------------------------}

constructor TProcessListTool.Create;
begin
  inherited Create('process_list',
    'List the persistent process sessions and their state, command, pid and '
    + 'exit code.');
  Writing := False;
  SetLength(Spec, 0);
end;

function TProcessListTool.Execute(aArgs: TJSONObject; out aErr: string): string;
var
  i: Integer;
  o: TJSONObject;
  arr: TJSONArray;
begin
  aErr := '';
  FProcessLock.Enter;
  try
    o := TJSONObject.Create;
    arr := TJSONArray.Create;
    try
      for i := 0 to FProcessSessions.Count - 1 do
        arr.Add(SessionToObject(TProcessSession(FProcessSessions[i]), False, ''));
      o.Add('sessions', arr);
      o.Add('count', arr.Count);
      Result := o.FormatJSON;
    finally
      o.Free;
    end;
  finally
    FProcessLock.Leave;
  end;
end;

initialization
  FProcessLock := TCriticalSection.Create;
  FProcessSessions := TList.Create;

finalization
  if FProcessLock <> nil then
  begin
    FProcessLock.Enter;
    try
      if FProcessSessions <> nil then
      begin
        while FProcessSessions.Count > 0 do
          TProcessSession(FProcessSessions[0]).Free;
      end;
    finally
      FProcessLock.Leave;
    end;
  end;
  FreeAndNil(FProcessSessions);
  FreeAndNil(FProcessLock);

end.
