{ SPDX-License-Identifier: Apache-2.0 }
unit lm.mcp.server;

{The server: a simple HTTP server in the IDE process, an endpoint /mcp.

  Made with fphttpserver (TFPHTTPServer, Threaded = True), just like the
  the IDE itself runs its TestInsight server
  (components/fpcunit/ide/testinsightserver.pas): start via a worker thread,
  the active sets :=true; Stop via OnRequest := nil, Active := False, one
  "Fake" connection that releases the blocking accept, then WaitFor.

  The bound version of fphttpserver/FPC 3.2.2 has no `Address` property
  (the source under /usr/share/fpcsrc is newer than the installed .ppu):
  A bind on 127.0.0.1 cannot be made here. The server is listening
  all interfaces, and the protection is in the request path (foreign)
  Senders are discarded with 403, see lm.mcp.protocol.Preflight.

  No SSE: GET /mcp delivers 405, which the client accepts.}

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fphttpserver, httpdefs, fphttp, ssockets, SyncObjs,
  lm.tools, lm.mcp.protocol, lm.config, lm.maintread;

const
  MCP_ENDPOINT = '/mcp';
  {The deadline for a handoff in the IDE main thread during a
    Requests. pi waits 60 s for an answer; 55 s leave room for the
    answer itself.}
  MCP_REQUEST_HANDOFF_MS = 55000;

type
  {The acceptance worker: sets Active and blocks in the Accept.}
  TLMAcceptThread = class(TThread)
  private
    FSrv: TFPHTTPServer;
  public
    StartErr: string;
    constructor Create(aSrv: TFPHTTPServer);
    procedure Execute; override;
  end;

  TMCPServer = class
  private
    FHTTP: TFPHTTPServer;
    FCore: TMCPCore;
    FReg: TLMToolRegistry;
    FOwnRegistry: Boolean;
    FThread: TLMAcceptThread;
    FLock: TCriticalSection;
    FCfg: TLMConfig;
    FRunning: Boolean;
    FRequestCount: Int64;
    FLastError: string;
    FServerVersion: string;
    FSavedHandoffMs: Integer;
    FSavedWarnMs: Integer;
    procedure DoRequest(Sender: TObject; var ARequest: TFPHTTPConnectionRequest;
      var AResponse: TFPHTTPConnectionResponse);
    procedure SendPlain(aRes: TFPHTTPConnectionResponse; aCode: Integer;
      const aText: string);
    procedure SendJSON(aRes: TFPHTTPConnectionResponse; aCode: Integer;
      const aText, aSession: string);
    procedure SendEmpty(aRes: TFPHTTPConnectionResponse; aCode: Integer;
      const aSession: string);
    function HeaderValue(aReq: TFPHTTPConnectionRequest;
      const aName: string): string;
  public
    constructor Create(aReg: TLMToolRegistry; aCfg: TLMConfig;
      const aServerVersion: string);
    destructor Destroy; override;
    function Start(out aErr: string): Boolean;
    procedure Stop;
    function GetPort: Integer;
    function GetRequestCount: Int64;
    property Running: Boolean read FRunning;
    property Port: Integer read GetPort;
    property Core: TMCPCore read FCore;
    property RequestCount: Int64 read GetRequestCount;
    property LastError: string read FLastError;
  end;

implementation

uses
  lm.log, lm.procutil;

{TLMAcceptThread}

constructor TLMAcceptThread.Create(aSrv: TFPHTTPServer);
begin
  FSrv := aSrv;
  FreeOnTerminate := False;
  inherited Create(False);
end;

procedure TLMAcceptThread.Execute;
begin
  try
    FSrv.Active := True;
  except
    on E: Exception do
      StartErr := E.ClassName + ': ' + E.Message;
  end;
end;

{TMCPServer}

constructor TMCPServer.Create(aReg: TLMToolRegistry; aCfg: TLMConfig;
  const aServerVersion: string);
begin
  inherited Create;
  FLock := TCriticalSection.Create;
  FReg := aReg;
  FOwnRegistry := False;
  FCfg := aCfg;
  FServerVersion := aServerVersion;
  FSavedHandoffMs := MainThreadHandoffTimeoutMs;
  FSavedWarnMs := MainThreadHandoffWarnMs;
  FCore := TMCPCore.Create(FReg, FCfg, FServerVersion);
  FHTTP := TFPHTTPServer.Create(nil);
  FHTTP.Threaded := True;
  FHTTP.QueueSize := 8;
  FHTTP.ServerBanner := 'lazagent_mcp';
end;

destructor TMCPServer.Destroy;
begin
  Stop;
  FreeAndNil(FCore);
  if FOwnRegistry and (FReg <> nil) then
    FreeAndNil(FReg);
  FreeAndNil(FHTTP);
  FreeAndNil(FLock);
  inherited Destroy;
end;

function TMCPServer.GetPort: Integer;
begin
  if FHTTP = nil then Exit(0);
  Result := FHTTP.Port;
end;

function TMCPServer.GetRequestCount: Int64;
begin
  FLock.Enter;
  try
    Result := FRequestCount;
  finally
    FLock.Leave;
  end;
end;

function TMCPServer.HeaderValue(aReq: TFPHTTPConnectionRequest;
  const aName: string): string;
begin
  {The headers that httpdefs knows (host, authorization, content type ...),
    lie in their own characteristics; the rest - Origin, Mcp-Session-Id,
    MCP-Protocol version - in CustomHeaders as name=value lines.}
  Result := Trim(aReq.CustomHeaders.Values[aName]);
end;

procedure TMCPServer.SendPlain(aRes: TFPHTTPConnectionResponse; aCode: Integer;
  const aText: string);
begin
  aRes.Code := aCode;
  aRes.ContentType := 'text/plain; charset=utf-8';
  aRes.ContentStream := TStringStream.Create(aText);
  aRes.FreeContentStream := True;
end;

procedure TMCPServer.SendJSON(aRes: TFPHTTPConnectionResponse; aCode: Integer;
  const aText, aSession: string);
begin
  aRes.Code := aCode;
  aRes.ContentType := 'application/json';
  if aSession <> '' then
    aRes.CustomHeaders.Values['Mcp-Session-Id'] := aSession;
  if aText = '' then
    aRes.ContentStream := nil
  else
  begin
    aRes.ContentStream := TStringStream.Create(aText);
    aRes.FreeContentStream := True;
  end;
end;

procedure TMCPServer.SendEmpty(aRes: TFPHTTPConnectionResponse; aCode: Integer;
  const aSession: string);
begin
  aRes.Code := aCode;
  if aSession <> '' then
    aRes.CustomHeaders.Values['Mcp-Session-Id'] := aSession;
  aRes.ContentStream := nil;
end;

procedure TMCPServer.DoRequest(Sender: TObject;
  var ARequest: TFPHTTPConnectionRequest;
  var AResponse: TFPHTTPConnectionResponse);
var
  pf: TMCPPreflight;
  body, ses, proto, outSes, txt: string;
  status: Integer;
  path: string;
begin
  try
    FLock.Enter;
    Inc(FRequestCount);
    FLock.Leave;

    path := ARequest.PathInfo;
    while (Length(path) > 1) and (path[1] = '/') do Delete(path, 1, 1);
    if path = '' then path := '/'
    else path := '/' + path;

    {Test before each work: sender, host/origin, token.}
    pf := FCore.Preflight(ARequest.RemoteAddr,
      HeaderValue(ARequest, 'Origin'), ARequest.Host, ARequest.Authorization);
    if not pf.OK then
    begin
      LogLn(llWarn, 'mcp: ' + IntToStr(pf.Status) + ' ' + pf.Reason);
      SendPlain(AResponse, pf.Status, pf.Reason);
      Exit;
    end;

    if path <> MCP_ENDPOINT then
    begin
      SendPlain(AResponse, 404, 'this server answers on /mcp only');
      Exit;
    end;

    if SameText(ARequest.Method, 'GET') then
    begin
      {No SSE electricity. The client (pi) manages with 405.}
      SendPlain(AResponse, 405, 'use POST /mcp; this server sends no event stream');
      Exit;
    end;
    if SameText(ARequest.Method, 'OPTIONS') then
    begin
      SendEmpty(AResponse, 204, '');
      Exit;
    end;

    ses := HeaderValue(ARequest, 'Mcp-Session-Id');
    proto := HeaderValue(ARequest, 'MCP-Protocol-Version');

    if SameText(ARequest.Method, 'DELETE') then
    begin
      if FCore.DropSession(ses) then
        SendEmpty(AResponse, 204, '')
      else
        SendPlain(AResponse, 404, 'no such session');
      Exit;
    end;

    if not SameText(ARequest.Method, 'POST') then
    begin
      SendPlain(AResponse, 405, 'use POST /mcp');
      Exit;
    end;

    body := ARequest.GetHTTPVariable(hvContent);
    txt := FCore.Handle(body, ses, proto, status, outSes);
    if status = 202 then
      SendEmpty(AResponse, 202, outSes)
    else
      SendJSON(AResponse, status, txt, outSes);
  except
    on E: Exception do
    begin
      FLastError := E.ClassName + ': ' + E.Message;
      LogLn(llError, 'mcp: request failed: ' + FLastError);
      try
        SendPlain(AResponse, 500, 'the server could not handle this request');
      except
        {nothing more: the connection still ends}
      end;
    end;
  end;
end;

function TMCPServer.Start(out aErr: string): Boolean;
var
  waited: Integer;
  cloNote: string;
begin
  Result := False;
  aErr := '';
  if FRunning then Exit(True);
  if FCfg.Port < MCP_MIN_PORT then
  begin
    aErr := 'the port ' + IntToStr(FCfg.Port) + ' is out of range (' +
      IntToStr(MCP_MIN_PORT) + '-' + IntToStr(MCP_MAX_PORT) + ')';
    Exit;
  end;
  if FReg = nil then
  begin
    aErr := 'the server has no tools registered';
    Exit;
  end;

  {The deadline for handoffs is set once, not per request: several
    Otherwise, request threads would bend each other's deadlines.}
  FSavedHandoffMs := MainThreadHandoffTimeoutMs;
  FSavedWarnMs := MainThreadHandoffWarnMs;
  SetMainThreadHandoffLimitsForTesting(MCP_REQUEST_HANDOFF_MS, FSavedWarnMs);

  FHTTP.OnRequest := @DoRequest;
  FHTTP.Port := FCfg.Port;
  FThread := TLMAcceptThread.Create(FHTTP);
  waited := 0;
  while (waited < 4000) and not FHTTP.Active do
  begin
    if FThread.StartErr <> '' then Break;
    Inc(waited, 50);
    Sleep(50);
  end;
  if FThread.StartErr <> '' then
  begin
    aErr := 'the server cannot listen on port ' + IntToStr(FCfg.Port) + ': ' +
      FThread.StartErr;
    FHTTP.OnRequest := nil;
    FreeAndNil(FThread);
    Exit;
  end;
  if not FHTTP.Active then
  begin
    aErr := 'the server did not start listening within 4 s on port ' +
      IntToStr(FCfg.Port);
    FHTTP.OnRequest := nil;
    FHTTP.Active := False;
    FreeAndNil(FThread);
    Exit;
  end;
  {The listening socket must not be inherited to a program that has the IDE
    starts under the debugger: the child then holds the port, the IDE leaves
    Do not restart, and a probe hits the void (LIMITATIONS point)
    22). Only this one socket gets the Brill - the pipes of the debugger
    Stay as they are.}
  if MarkListeningSocketCloseOnExec(FCfg.Port, cloNote) then
    LogLn(llInfo, 'lm.mcp.server: listening socket will not survive an exec: ' +
      cloNote)
  else
    LogLn(llWarn, 'lm.mcp.server: listening socket NOT marked close-on-exec: ' +
      cloNote);
  FRunning := True;
  LogLn(llInfo, 'lazagent_mcp listening on 127.0.0.1:' + IntToStr(FCfg.Port) +
    ' (' + IntToStr(FReg.Count) + ' tools)');
  Result := True;
end;

procedure TMCPServer.Stop;
begin
  if FHTTP = nil then Exit;
  if FHTTP.Active then
  begin
    FHTTP.OnRequest := nil;
    FRunning := False;
    FHTTP.Active := False;
    {The acceptance thread is in the accept; A real connection awakens him.}
    try
      TInetSocket.Create('127.0.0.1', FHTTP.Port, 10, nil).Free;
    except
      on E: Exception do
        LogLn(llWarn, 'mcp: the wake-up connection failed: ' + E.Message);
    end;
    if FThread <> nil then
    begin
      FThread.WaitFor;
      FreeAndNil(FThread);
    end;
    LogLn(llInfo, 'mcp: the server stopped');
  end
  else
  begin
    FRunning := False;
    FHTTP.OnRequest := nil;
    if FThread <> nil then
    begin
      FThread.WaitFor;
      FreeAndNil(FThread);
    end;
  end;
  FCore.DropAllSessions;
  {The standard deadline: other IDE employees should not be at
    Request period of 55 seconds.}
  SetMainThreadHandoffLimitsForTesting(FSavedHandoffMs, FSavedWarnMs);
end;

end.
