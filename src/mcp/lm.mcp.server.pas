unit lm.mcp.server;

{ Der Server: ein einfacher HTTP-Server im IDE-Prozess, ein Endpoint /mcp.

  Gemacht mit fphttpserver (TFPHTTPServer, Threaded = True), genau so wie die
  IDE selbst ihren TestInsight-Server betreibt
  (components/fpcunit/ide/testinsightserver.pas: Start über einen Worker-Thread,
  der Active := True setzt; Stop über OnRequest := nil, Active := False, eine
  "Fake"-Verbindung, die den blockierenden Accept freigibt, dann WaitFor).

  Die gebundene Version von fphttpserver/FPC 3.2.2 hat keine `Address`-Eigenschaft
  (die Quelle unter /usr/share/fpcsrc ist neuer als die installierte .ppu):
  einen Bind auf 127.0.0.1 kann man hier nicht machen. Der Server lauscht auf
  allen Interfaces, und die Absicherung liegt im Request-Pfad (fremde
  Absender werden mit 403 verworfen, siehe lm.mcp.protocol.Preflight).

  Kein SSE: GET /mcp liefert 405, das akzeptiert der Client. }

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fphttpserver, httpdefs, fphttp, ssockets, SyncObjs,
  lm.tools, lm.mcp.protocol, lm.config, lm.maintread;

const
  MCP_ENDPOINT = '/mcp';
  { Die Frist fuer einen Handoff in den IDE-Hauptthread waehrend eines
    Requests. pi wartet 60 s auf eine Antwort; 55 s lassen Raum fuer die
    Antwort selbst. }
  MCP_REQUEST_HANDOFF_MS = 55000;

type
  { Der Annahme-Worker: setzt Active und blockiert im Accept. }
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

{ TLMAcceptThread }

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

{ TMCPServer }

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
  { Die Header, die httpdefs kennt (Host, Authorization, Content-Type ...),
    liegen in eigenen Eigenschaften; der Rest - Origin, Mcp-Session-Id,
    MCP-Protocol-Version - in CustomHeaders als Name=Wert-Zeilen. }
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

    { Pruefung vor jeder Arbeit: Absender, Host/Origin, Token. }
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
      { Kein SSE-Strom. Der Client (pi) kommt mit 405 klar. }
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
        { nichts weiter: die Verbindung geht trotzdem zu Ende }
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

  { Die Frist fuer Handoffs wird einmal gesetzt, nicht pro Request: mehrere
    Request-Threads wuerden sich sonst gegenseitig die Frist verbiegen. }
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
  { Der lauschende Socket darf nicht an ein Programm vererbt werden, das die IDE
    unter dem Debugger startet: das Kind haelt dann den Hafen, die IDE laesst
    sich nicht neu hochfahren, und eine Sonde trifft ins Leere (LIMITATIONS Punkt
    22). Nur dieser eine Socket bekommt das Brill - die Pipes des Debuggers
    bleiben, wie sie sind. }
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
    { Der Annahme-Thread steckt im Accept; eine echte Verbindung weckt ihn. }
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
  { Die Standard-Frist zurueck: andere IDE-Arbeitnehmer sollen nicht an einer
    Request-Frist von 55 s haengen. }
  SetMainThreadHandoffLimitsForTesting(FSavedHandoffMs, FSavedWarnMs);
end;

end.
