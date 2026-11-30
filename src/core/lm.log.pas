{ SPDX-License-Identifier: Apache-2.0 }
{lazagent_mcp – lm.log
  Logging facade: level filter, ring buffer (for the panel debug tab), rotating
  log file. Level 0 (pure RTL), headless testable.

  Thread boundary (finding LG-01 in findings_qwen_flash_unsloth_q6, 2026-11-06):
  The core runs multi-wire — the agent worker and the terminal helpers
  write, the IDE panel reads the buffer in the main thread (timer every 80 ms).
  The whole state (level, filename, ring array, head, counter) hung
  unprotected global around: the string assignment to the ring slot is not
  atomic reference transfer, `GRingCount` could rise above `GRingCap` (the )
  Reader then runs over an array end, and `LogInit` put the array during
  A running reader. So now **a** lock (‘GLogCS’) is sitting around
  any access to this state; The lock is in the
  `initialization` phase and only in the `finalization` phase
  released — lm.log has no dependencies, so it is released before any other
  unit initialized and finalized after each other (the controller that
  When unloading is still logged, the lock is guaranteed.

  Error path (finding LG-02): same document counted six findings in this
  Unit, two of them high. The file branch ran with `$I+` and without try/except,
  a log error threw `EInOutError` back into the caller and covered
  the actual error – in error handling paths and in `finally` blocks
  The classic secondary error. Now: the directive `$I-` around the file branch, `IOResult`
  as a question, an additional 'try/except' soft against anything the RTL
  throws, and a counter ('LogIOErrorCount'), so that a broken log
  It remains visible instead of disappearing. The line lands in any case in
  Ring buffer because it is written before the file branch.

  Measurements of round 332 (probe `build/probe_r332_log.pas`); protocols
  `build/probe_r332_log_before.log` before the correction, `build/probe_r332_log_after.log`
  afterwards, `build/probe_r332_log_alt.log` on the adopted version — which is
  under `build/r332 alt/lm.log.pas` and with `-dR332 ALT -Fubuild/r332 alt `
  built because the stand before round 256 does not know the number `LogIOErrorCount`:
  * LG-01, today's version: four writers, 2,500 lines each, one reader 300 times —
    17,937 lines read, no torn or foreign line, no exception in
    Readers and writers (131 ms). The same probe on the holder before round 256,
    there with four writers, 400 lines each: 19940 lines read, **two lines
    Cracked or foreign**, **two exceptions in the scribes** (9 ms). The burden
    There had to be smaller: with the full load the run stopped.
  * LG-02, today's version: log file in a directory without writing right,
    no exception in the caller, number of failed write attempts 2. At
    `EInOutError: Access denied' up to the caller, and
    The numerator is completely missing there.
  * LG-03: three rounds over the one-megabyte limit — before **a** generation
    and `.1` without a single line of the second round, afterwards **three * *
    Generations (“.1” carries R2 and R3, “.2” carries R1 and R2, “.3” carries R1).
  * LG-04: two lines in the first log, then `LogInit` with another file at the same time
    Capacitance — before **2 lines** in the buffer, after **0**; "LogInit" with
    The same name continues the lines (1 line).
  * LG-05: a file without any permission, one line logged — at which
    adopted version **rotation omitted** (no `.1` there) and `EInOutError`
    in the caller; On today's version it rotates, no exception, Zaehler 0. The
    Description of the result (FileOpen and FileSeek, silent failure)
    today's version no longer: the large-scale evaluation does not open the file.
  * LG-06: twelfth rows of four wires — previously **no** named the wire,
    Afterwards, all twelve.
  * Cost: 200,000 lines in the ring without file 358 ms afterwards against 369 ms
    before and 325 ms on the old version; The wire identifier costs measurable
    nothing, per line remains 1 us.}
unit lm.log;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, SyncObjs;

type
  TLogLevel = (llDebug, llInfo, llWarn, llError);

const
  LogLevelNames: array[TLogLevel] of string = ('DEBUG', 'INFO', 'WARN', 'ERROR');

{Initialize logging. aLogFile='' -> only ring buffers.
  aRingCapacity = number of retained lines (default 500).}
procedure LogInit(const aLogFile: string; aLevel: TLogLevel;
  aRingCapacity: Integer = 500);

procedure LogLn(aLevel: TLogLevel; const aMsg: string);

{Ring buffer content, oldest line first.}
function LogBufferAsString: string;

{The number of lines the ring is holding. The options page reports them,
  so that a click on "Get protocol" leaves a readable number and
  Not just a memo whose contents cannot be counted.}
function LogBufferLineCount: Integer;

{Empty the buffer. LogInit with the same capacity holds the old lines
  (wanted so that a reload of the settings does not delete the log);
  But tests need a clean cut.}
procedure LogClearBuffer;

{Set the stage without reopening the file: saves the options page
  the settings in the middle of the session, and without this path the stage would remain
  until the next IDE-Start the old one.}
procedure LogSetLevel(aLevel: TLogLevel);

function LogFileForTesting: string;

{Number of failed file write attempts since last
  initialization. A log error is counted, not thrown (LG-02); which:
  Number is proof that it does not disappear without comment.}
function LogIOErrorCount: Integer;

implementation

const
  LOG_MAX_BYTES = 1048576; // 1 MB, then -> .1

  {Finding LG-03 (static analysis, low severity): **how many** generations
    are preserved. Previously, ".1" was the only generation, and an existing
    ".1" was overwritten. The boundary counts the generations behind the
    running file.}
  LOG_MAX_GENERATIONS = 3;

var
  GLogCS: TCriticalSection;
  GLevel: TLogLevel = llInfo;
  GLogFileName: string = '';
  GRing: array of string;
  GRingCap, GRingCount, GRingHead: Integer;
  GIOErrors: Integer;
  GSlots: Integer;          {distributed wire numbers, only within the lock}

threadvar
  GOwnSlot: Integer;        {the proper number of this wire, 0 = not yet}

{The caller holds the block.
   It rotates according to the file size, but without opening the file:
  `FileOpen` + `FileSeek` blocked on a pipeline (and on any file),
  whose opening is hanging), and it is per line a request system call more than
  Needy. `FindFirst` sees the size in the directory entry.

  The generations are passed through: the most important ones fall away, .2 becomes .3,
  `.1` becomes `.2`, the running file becomes `.1` (boundary `LOG MAX GENERATIONS`),
  Finding LG-03. Previously, .1 was the only generation and an existing .1 was
  measured in `build/probe_r332_log_before.log` (three rounds)
  over the border: one generation, and the one taken without a single line
  of the second round) and after the correction in `build/probe r332 log after. log `
  (three generations, each with the rounds that stood in it). What the same finding
  called second — parallel writing threads losing lines to a shared inode —
  completes the lock: rotation and suspension are within the same lock.}
procedure RotateIfNeeded;
var
  i: Integer;
  rec: TSearchRec;
begin
  if GLogFileName = '' then Exit;
  if FindFirst(GLogFileName, faAnyFile, rec) <> 0 then Exit;
  try
    if rec.Size <= LOG_MAX_BYTES then Exit;
    {Turn from back to front, otherwise a new name will hide an old}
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

{The caller holds the block and makes exceptions.
  With `$I-` the RTL does not throw in I/O errors, but puts the number in
  IOResult. The test of existence and opening is a consequence in which the
  File in between may disappear (TOCTOU, second part of LG-02): missing
  the hanging, is rebuilt. A mistake in attaching **and** in the new
  Creating is a real mistake, no exception.}
function AppendToFile(const s: string): Boolean;
var
  f: TextFile;
begin
  Result := False;
  {$I-}
  IOResult;            {an error from another I/O path does not count with}
  AssignFile(f, GLogFileName);
  if FileExists(GLogFileName) then
    Append(f)
  else
    Rewrite(f);
  if IOResult <> 0 then
    Rewrite(f);        {TOCTOU: the file disappeared between test and opening}
  if IOResult = 0 then
  begin
    WriteLn(f, s);
    if IOResult = 0 then Result := True;
    CloseFile(f);
  end;
  IOResult;                       {follow what the path left behind}
  {$I+}
end;

procedure LogInit(const aLogFile: string; aLevel: TLogLevel;
  aRingCapacity: Integer);
begin
  GLogCS.Enter;
  try
    {Finding LG-04: the buffer kept lines from another file. One witness
      One of the other's logs is not a relief, but a
      Confusion - the buffer is emptied when the **file** changes.
      The same name with new level or new capacity holds the old
      Lines (wanted: a reload of the settings does not delete the log).}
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

{The wire identifier (find LG-06): a wire generated by TThread shows
  his thread number, each other wire takes a small
  Number from the number. The wire variable sees only this wire that
  Numeration is within the lock. Measured: twelve lines of four wires,
  before no one called the wire, afterwards all twelve
  (`build/probe_r332_log_vor.log`, `build/probe_r332_log_nach.log`).}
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
    {Finding LG-06: a line did not name her wire. Write two letters
      and without the identifier can not be reconstructed which
      Follow together. A wire created by TThread calls its
      own number; each other wire (the main wire, a wire from a
      foreign library) gets a small number in the first logging
      a wire variable. The unit remains pure RTL: the RTL of this
      FPC configuration (3.2.2) does not provide a wire number for all types
      The demolition was called `Can't find unit units used by lm.log`.
      Time remains local time without zone indication - conscious limit in which
      Fundstueck note for LG-06: lm.session, lm.agent and the
      The scoreboard counts consistently with local time, and the line length remains
      for the readers in the panel.}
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
      {The logger is not an error thrower: what the RTL throws here anyway,
        Ends in this number, not in the caller (LG-02).}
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
  {Before LogInit there is no ring. Without this limit, a modulo by 0
    (run-time error) would happen if the panel changes the buffer before the
    first LogInit.}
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
