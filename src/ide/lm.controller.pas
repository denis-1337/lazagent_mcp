{ SPDX-License-Identifier: Apache-2.0 }
{lm.controller – the device behind the package: tool registry, server,
  settings application, auto-start.

  The singleton must not be rebuilt after unloading the unit
  (Model RG-02 from lazagent la.register.pas): the brand  ShuttingDown is
  Before sharing, any access thereafter gives nil. Otherwise builds an IDE call
  When logging out of the packets, open a server with a thread that no one else
  beendet.}

unit lm.controller;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, SyncObjs, Forms,
  lm.tools, lm.config, lm.mcp.server, lm.maintread;

const
  {same number as in CHANGELOG.md and in the package; install ide.sh writes them
    after installation back in lazagent mcp.lpk, because the IDE
    Install rewrites and the version line disappears}
  MCP_SERVER_VERSION = '0.14.0';

type
  TLMController = class
  private
    FReg: TLMToolRegistry;
    FServer: TMCPServer;
    FLck: TCriticalSection;
    FAutoStartErr: string;
    function AutoStartOnce: string;
    procedure WireFileToolHooks;
  public
    constructor Create;
    destructor Destroy; override;
    {Build registry with all tools (groups A-D).}
    function BuildRegistry: TLMToolRegistry;
    function StartServer(out aErr: string): Boolean;
    procedure StopServer;
    function RestartServer(out aErr: string): Boolean;
    {Save settings and restart the server when port or
    switches have changed.}
    procedure ApplyConfig(aWasEnabled: Boolean; aWasPort: Integer;
      out aErr: string);
    function StatusText: string;
    {Listen when the "auto-start" setting is on; Answer = "" or
      The reason it doesn't listen.}
    function AutoStart(out aErr: string): Boolean;
    function AutoStartError: string;
    property Registry: TLMToolRegistry read FReg;
    property Server: TMCPServer read FServer;
  end;

{The singleton; nil when the unit is discharged.}
function MCPController: TLMController;

{Shut down: set marker, stop server, release device.
  Repeated calls are inconceivable.}
procedure ShutdownMCPController;

implementation

uses
  lm.log, lm.ideapi, lm.tools.fs, lm.tools.run, lm.tools.ide,
  lm.tools.code, lm.tools.proj;

var
  _Controller: TLMController = nil;
  _ShuttingDown: Boolean = False;
  _CfgInitErr: string;

{-------------------------------------------------------------
  write file and edit file ask the IDE if they want the file through their
  editor-buffer writes (undero-stack and "changed" marking vote),
  and report back the code buffer after writing their own plate.
  Both hooks run in the request thread, the IDE work belongs in the
  IDE main thread: the transfer does the handoff.}

type
  TLMIDESync = class
  private
    FFile: string;
    FText: string;
    FResult: Boolean;
    FLck: TCriticalSection;
  public
    constructor Create;
    destructor Destroy; override;
    procedure RunWrite;
  end;

constructor TLMIDESync.Create;
begin
  inherited Create;
  FLck := TCriticalSection.Create;
end;

destructor TLMIDESync.Destroy;
begin
  FreeAndNil(FLck);
  inherited Destroy;
end;

procedure TLMIDESync.RunWrite;
begin
  FResult := IdeApi.WriteFileThroughEditor(FFile, FText);
end;

var
  _Sync: TLMIDESync = nil;

function IDEExternalWrite(const aFileName: string;
  const aNewText: string): Boolean;
begin
  Result := False;
  if _Sync = nil then Exit;
  _Sync.FLck.Enter;
  try
    _Sync.FFile := aFileName;
    _Sync.FText := aNewText;
    if not RunOnMainThreadTimeout(@_Sync.RunWrite, ToolHandoffBudgetMs) then
      LogLn(llWarn, 'lm.controller: the editor write for "' + aFileName +
        '" was refused (the IDE did not answer in time or is closing)')
    else
      Result := _Sync.FResult;
  finally
    _Sync.FLck.Leave;
  end;
end;

{---------------- TLMController ----------------}

constructor TLMController.Create;
begin
  inherited Create;
  FLck := TCriticalSection.Create;
  FAutoStartErr := '';
  if _Sync = nil then _Sync := TLMIDESync.Create;
  {Log: a file next to the config plus the ring buffer that the
    Options page shows. Without this call, there would be no log file and the
    Page half would remain empty (lm.log has no buffer without LogInit).}
  {The log path is checked, not guessed: lm.log does not create folders and
    counts failed write attempts only (‘LogIOErrorCount’). Findings in
    the running IDE (2026-11-14): there was no server.log anywhere, and the
    The IDE action at build project could not be investigated.}
  LogInit(WritableLogFileName(IncludeTrailingPathDelimiter(
    ExtractFileDir(Cfg.ConfigFileName)) + 'server.log'), CfgLogLevel, 400);
  {The first line indicates the location — the file identifies itself.}
  LogLn(llInfo, 'lazagent_mcp: the log file is ' + LogFileForTesting);
  FReg := BuildRegistry;
  WireFileToolHooks;
  FServer := TMCPServer.Create(FReg, Cfg, MCP_SERVER_VERSION);
  {No idle handler, no waiting on "IDE finished": the stopping on one
    Port does not need anything from the IDE, and a request comes early if
    An agent knows the address. What the IDE needs (handoffs in their
    Main thread), turns on itself as soon as its message loop is running.}
  if Cfg.Enabled and Cfg.AutoStart then
    FAutoStartErr := AutoStartOnce;
end;

destructor TLMController.Destroy;
begin
  StopServer;
  FreeAndNil(FServer);
  {The registry does not carry the server with it: it remains after the
    Get server stop so that a restart uses the same tools.}
  FreeAndNil(FReg);
  FreeAndNil(FLck);
  inherited Destroy;
end;

function TLMController.BuildRegistry: TLMToolRegistry;
begin
  Result := TLMToolRegistry.Create;
  RegisterFileTools(Result);
  RegisterRunTools(Result);
  RegisterIdeTools(Result);
  RegisterCodeTools(Result);
  RegisterProjTools(Result);
  LogLn(llInfo, 'lm.controller: ' + IntToStr(Result.Count) +
    ' tools are registered');
end;

{The catch after your own plate writing process remains lm.tools.ide: the
  Unit sets it when the unit is loaded (initialization) and takes it when
  Unloading again. Two installations (here and there) would result,
  that the meters in lm.tools.ide remained unmoved and the exact cause
  (buffer available? own unstored changes?) would be nowhere.}
procedure TLMController.WireFileToolHooks;
begin
  SetExternalWriter(@IDEExternalWrite);
end;

function TLMController.StartServer(out aErr: string): Boolean;
begin
  Result := False;
  if FServer = nil then
  begin
    aErr := 'the server object does not exist';
    Exit;
  end;
  FLck.Enter;
  try
    Result := FServer.Start(aErr);
  finally
    FLck.Leave;
  end;
end;

procedure TLMController.StopServer;
begin
  if FServer = nil then Exit;
  FLck.Enter;
  try
    FServer.Stop;
  finally
    FLck.Leave;
  end;
end;

function TLMController.RestartServer(out aErr: string): Boolean;
begin
  StopServer;
  Result := StartServer(aErr);
end;

procedure TLMController.ApplyConfig(aWasEnabled: Boolean; aWasPort: Integer;
  out aErr: string);
var
  e: string;
begin
  aErr := '';
  if not Cfg.Save(e) then
  begin
    aErr := 'the settings could not be written: ' + e;
    Exit;
  end;
  if FServer = nil then Exit;
  if not Cfg.Enabled then
  begin
    if FServer.Running then
    begin
      StopServer;
      LogLn(llInfo, 'lm.controller: the server is off (the option is off)');
    end;
    Exit;
  end;
  if (Cfg.Port <> aWasPort) or (not aWasEnabled) then
  begin
    if not RestartServer(e) then
      aErr := 'the server did not start: ' + e
    else
      LogLn(llInfo, 'lm.controller: the server listens again on port ' +
        IntToStr(Cfg.Port));
  end;
  {Read-only and tokens work without restart: they are used for every request
    Read before every writing tool.}
  {The log stage also works without a restart. Without this appeal, they would remain
    until the next IDE start the old, and the troubleshooting in an ongoing
    IDE (finding 2026-11-14: an IDE back question held a construction)
    with IDE restart possible.}
  LogSetLevel(CfgLogLevel);
end;

function TLMController.AutoStartOnce: string;
var
  e: string;
begin
  Result := '';
  if not Cfg.Enabled then Exit('switched off in the settings');
  if not Cfg.AutoStart then Exit('auto-start is switched off');
  if FServer.Running then Exit;
  if StartServer(e) then
    LogLn(llInfo, 'lm.controller: the server started automatically')
  else
    Result := e;
end;

function TLMController.AutoStart(out aErr: string): Boolean;
begin
  aErr := AutoStartOnce;
  Result := (aErr = '') and (FServer <> nil) and FServer.Running;
end;

function TLMController.AutoStartError: string;
begin
  Result := FAutoStartErr;
end;

function TLMController.StatusText: string;
begin
  if FServer = nil then Exit('no server object');
  if FServer.Running then
    Result := 'listening on 127.0.0.1:' + IntToStr(Cfg.Port) + ', ' +
      IntToStr(FServer.RequestCount) + ' requests'
  else
    Result := 'not listening';
  if Cfg.ReadOnly then Result := Result + ', read-only';
end;

procedure ShutdownMCPController;
begin
  _ShuttingDown := True;
  FreeAndNil(_Controller);
end;

function MCPController: TLMController;
begin
  if _ShuttingDown then Exit(nil);
  if _Controller = nil then
  begin
    if Cfg = nil then Exit(nil);
    _Controller := TLMController.Create;
  end;
  Result := _Controller;
end;

initialization
  {Read the settings file early: the options page and the auto-start
    Let us see the same stand. A read error does not stop the package -
    The defaults apply then, and the options page gives the reason.}
  Cfg.Load(_CfgInitErr);

finalization
  {The mark BEFORE the release: what then calls the singleton gets nil
    and no newly built combination of server and thread.}
  ShutdownMCPController;
  FreeAndNil(_Sync);

end.
