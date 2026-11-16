{ lazagent_mcp – lm.mcp.protocol (Ebene 3)
  Der Kern des MCP-Servers: JSON-RPC-2.0-Rahmen, die Methoden initialize,
  ping, tools/list, tools/call, die Notifications, plus die Pruefungen, die vor
  der Antwort laufen (Herkunft, Token, Sitzung).

  Der Kern kennt kein HTTP und keinen IDE-Zugriff: der Server uebergibt einen
  Text und bekommt Antwort-Text plus Statuszahl zurueck. Dadurch sind die
  Regeln des Protokolls ohne IDE und ohne Netz testbar (tests/t_mcp_protocol).

  Was der Kern erfuellen muss, ist gegen den Client pi geprueft
  (ref/pi/packages/mcp/src/client.ts, protocol/types.ts,
  transports/streamable-http.ts):
   - initialize-Antwort: protocolVersion (String), capabilities (Objekt),
     serverInfo.name + serverInfo.version (Strings) - fehlen sie, bricht pi mit
     "Invalid MCP initialize result" (client.ts:66-81).
   - protocolVersion muss eine der vier bekannten sein (client.ts:233,
     protocol/types.ts:4-9): 2025-11-25, 2025-06-18, 2025-03-26, 2024-11-05.
   - tools/list-Eintraege brauchen name (String) und inputSchema (Objekt).
   - Notifications: 202 ohne Body (streamable-http.ts:233-241).
   - Mcp-Session-Id aus der Antwort uebernehmen, MCP-Protocol-Version kommt bei
     Folgerequests (streamable-http.ts:306-314). }
unit lm.mcp.protocol;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, SyncObjs, fpjson, jsonparser,
  lm.jsonrpc, lm.tools, lm.config;

const
  { Die vier Versionen, die der Client akzeptiert (pi: protocol/types.ts:4-9). }
  MCP_PROTOCOL_LATEST = '2025-06-18';
  MCP_PROTOCOL_KNOWN: array[0..3] of string =
    ('2025-11-25', '2025-06-18', '2025-03-26', '2024-11-05');

  MCP_SERVER_NAME = 'lazagent_mcp';

type
  { Die Pruef-Ergebnisse einer Anfrage, bevor der Kern etwas antwortet. }
  TMCPPreflight = record
    OK: Boolean;
    Status: Integer;      { HTTP-Status, den der Server senden soll }
    Reason: string;       { fuer die Antwort an den Nutzer lesbar }
  end;

  { Der Kern: Sitzungs-Verwaltung + JSON-RPC-Abwicklung. }
  TMCPCore = class
  private
    FReg: TLMToolRegistry;
    FCfg: TLMConfig;
    FSessions: TStringList;      { Sitzung-Nummern }
    FProtocols: TStringList;     { die protokollversion je Sitzung }
    FLck: TCriticalSection;
    FServerVersion: string;
    function NewSessionID: string;
    function SessionIndex(const aID: string): Integer;
    function ProtocolOf(const aID: string): string;
    function WantStructured: Boolean;
  public
    constructor Create(aReg: TLMToolRegistry; aCfg: TLMConfig;
      const aServerVersion: string);
    destructor Destroy; override;
    { Herkunft und Zugang einer Anfrage pruefen. aOrigin/aHost koennen leer
      sein (ein Befehlszeilen-Werkzeug sendet keinen Origin-Header). }
    function Preflight(const aRemoteAddr, aOrigin, aHost, aAuth: string): TMCPPreflight;
    { Eine Anfrage (Text des Body) abwickeln. Gibt den Antwort-Text zurueck;
      '' bedeutet: kein Body, nur der Status. aStatus ist der HTTP-Status,
      aSession die Nummer, die der Server mitschickt (leer = keine). }
    function Handle(const aBody: string; const aSession: string;
      const aProtoHeader: string; out aStatus: Integer;
      out aSessionOut: string): string;
    function SessionCount: Integer;
    function DropSession(const aID: string): Boolean;
    procedure DropAllSessions;
    { Hilfer nach aussen: die Werkzeug-Beschreibungen (fuer Tests und die
      Startseite). }
    function ToolsJSONText: string;
  end;

{ Hilfsmittel nach aussen (Tests). }
function IsKnownProtocolVersion(const aV: string): Boolean;
function QuoteJSONStr(const aText: string): string;

implementation

uses
  lm.log;

const
  { Die Fehlerzahlen von JSON-RPC 2.0. }
  ERR_PARSE = -32700;
  ERR_INVALID_REQUEST = -32600;
  ERR_METHOD_NOT_FOUND = -32601;
  ERR_INVALID_PARAMS = -32602;
  ERR_INTERNAL = -32603;

function QuoteJSONStr(const aText: string): string;
var
  o: TJSONString;
begin
  o := TJSONString.Create(aText);
  try
    Result := o.AsJSON;
  finally
    o.Free;
  end;
end;

function IsKnownProtocolVersion(const aV: string): Boolean;
var
  i: Integer;
begin
  for i := Low(MCP_PROTOCOL_KNOWN) to High(MCP_PROTOCOL_KNOWN) do
    if MCP_PROTOCOL_KNOWN[i] = aV then Exit(True);
  Result := False;
end;

var
  _SeedDone: Boolean = False;
  _Seq: LongWord = 0;

function NewHexID: string;
var
  i: Integer;
  r: LongWord;
begin
  if not _SeedDone then
  begin
    _SeedDone := True;
    Randomize;
  end;
  Inc(_Seq);
  Result := '';
  for i := 1 to 4 do
  begin
    r := LongWord(Random($7FFFFFFF)) xor LongWord(GetTickCount64 shr 16) xor
      (_Seq * 2654435761);
    Result += IntToHex(r, 8);
  end;
end;

constructor TMCPCore.Create(aReg: TLMToolRegistry; aCfg: TLMConfig;
  const aServerVersion: string);
begin
  inherited Create;
  FReg := aReg;
  FCfg := aCfg;
  FServerVersion := aServerVersion;
  FSessions := TStringList.Create;
  FProtocols := TStringList.Create;
  FLck := TCriticalSection.Create;
  { Die Ergebnis-Grenze des Kerns: ein Werkzeug, das eine Liste baut, hoert vor
    der Grenze auf, statt dass der Schnitt durch die Liste faellt. }
  if FReg <> nil then FReg.SetResultCharBudget(MCP_MAX_RESULT_CHARS);
end;

destructor TMCPCore.Destroy;
begin
  FSessions.Free;
  FProtocols.Free;
  FLck.Free;
  inherited Destroy;
end;

function TMCPCore.SessionCount: Integer;
begin
  FLck.Enter;
  try
    Result := FSessions.Count;
  finally
    FLck.Leave;
  end;
end;

function TMCPCore.NewSessionID: string;
var
  id: string;
begin
  repeat
    id := NewHexID;
  until SessionIndex(id) < 0;
  FLck.Enter;
  try
    FSessions.Add(id);
    FProtocols.Add(MCP_PROTOCOL_LATEST);
  finally
    FLck.Leave;
  end;
  Result := id;
end;

function TMCPCore.SessionIndex(const aID: string): Integer;
begin
  if aID = '' then Exit(-1);
  FLck.Enter;
  try
    Result := FSessions.IndexOf(aID);
  finally
    FLck.Leave;
  end;
end;

function TMCPCore.ProtocolOf(const aID: string): string;
var
  i: Integer;
begin
  i := SessionIndex(aID);
  if i < 0 then Exit(MCP_PROTOCOL_LATEST);
  FLck.Enter;
  try
    Result := FProtocols[i];
  finally
    FLck.Leave;
  end;
end;

function TMCPCore.DropSession(const aID: string): Boolean;
var
  i: Integer;
begin
  Result := False;
  if Trim(aID) = '' then Exit;
  FLck.Enter;
  try
    i := FSessions.IndexOf(aID);
    if i >= 0 then
    begin
      FSessions.Delete(i);
      if FProtocols.Count > i then FProtocols.Delete(i);
      Result := True;
    end;
  finally
    FLck.Leave;
  end;
end;

procedure TMCPCore.DropAllSessions;
begin
  FLck.Enter;
  try
    FSessions.Clear;
    FProtocols.Clear;
  finally
    FLck.Leave;
  end;
end;

{ --------- Herkunft und Zugang --------- }

function LoopbackAddr(const aAddr: string): Boolean;
var
  s: string;
begin
  s := Trim(aAddr);
  Result := (s = '127.0.0.1') or (s = '::1') or (s = '::ffff:127.0.0.1') or
            (Copy(s, 1, 4) = '127.');
end;

function HostIsLocal(const aHost: string): Boolean;
var
  s: string;
  p, q: Integer;
begin
  s := LowerCase(Trim(aHost));
  if s = '' then Exit(True);
  if s[1] = '[' then
  begin
    { eine IPv6-Adresse in Klammern, zum Beispiel [::1]:4571 }
    q := Pos(']', s);
    if q > 2 then s := Copy(s, 2, q - 2);
    Result := (s = '::1') or (s = '::ffff:127.0.0.1') or
              (Copy(s, 1, 4) = '127.');
    Exit;
  end;
  p := Pos(':', s);
  if (p > 1) and (Pos(':', Copy(s, 1, p - 1)) = 0) then
    s := Copy(s, 1, p - 1);
  if s = '' then Exit(True);
  Result := (s = 'localhost') or (s = '127.0.0.1') or (s = '::1') or
            (s = '::ffff:127.0.0.1') or (Copy(s, 1, 4) = '127.');
end;

function TMCPCore.Preflight(const aRemoteAddr, aOrigin, aHost,
  aAuth: string): TMCPPreflight;
var
  origin: string;
  p, q: Integer;
  want: string;
begin
  Result.OK := False;
  Result.Status := 403;
  Result.Reason := '';

  { (a) nur Schleifen-Adressen. fphttpserver kann nicht an 127.0.0.1 gebunden
    werden (die Klasse hat kein Host-Mitglied), also wird jede Anfrage von
    ausserhalb abgewiesen. }
  if not LoopbackAddr(aRemoteAddr) then
  begin
    if (FCfg <> nil) and FCfg.AllowNonLoopback then
      Result.Reason := ''
    else
    begin
      Result.Reason := 'refused: the server only answers requests from '
        + '127.0.0.1/::1 (this request came from ' + aRemoteAddr + ')';
      Exit;
    end;
  end;

  { (b) Host- und Origin-Header: ein fremde Seite im Browser darf den Hafen
    nicht erreichen koennen (DNS rebinding und CSRF auf einen Lokal-Hafen). }
  if not HostIsLocal(aHost) then
  begin
    Result.Reason := 'refused: the Host header "' + aHost + '" is not a local '
      + 'address';
    Exit;
  end;
  origin := Trim(aOrigin);
  if origin <> '' then
  begin
    { Der Origin muss auf dieselbe lokale Adresse zeigen. }
    p := Pos('://', origin);
    if p > 0 then
    begin
      q := p + 3;
      while (q <= Length(origin)) and (origin[q] <> '/') do Inc(q);
      if not HostIsLocal(Copy(origin, p + 3, q - p - 3)) then
      begin
        Result.Reason := 'refused: the Origin "' + origin + '" is not a local '
          + 'address';
        Exit;
      end;
    end
    else
    begin
      Result.Reason := 'refused: the Origin "' + origin + '" cannot be read';
      Exit;
    end;
  end;

  { (c) das optionale Zugangswort. }
  if (FCfg <> nil) and (FCfg.Token <> '') then
  begin
    want := Trim(aAuth);
    if (want = '') then
    begin
      Result.Status := 401;
      Result.Reason := 'the server needs a bearer token '
        + '(Authorization: Bearer <token>)';
      Exit;
    end;
    if not SameText(Copy(want, 1, 7), 'bearer ') then
    begin
      Result.Status := 401;
      Result.Reason := 'the Authorization header must be: Bearer <token>';
      Exit;
    end;
    if Trim(Copy(want, 8, MaxInt)) <> FCfg.Token then
    begin
      Result.Status := 403;
      Result.Reason := 'the bearer token is not the token of the server';
      Exit;
    end;
  end;

  Result.OK := True;
  Result.Status := 200;
end;

{ --------- die Antworten --------- }

function ErrorText(aID: TJSONData; aCode: Integer; const aMsg: string): string;
var
  o: TJSONObject;
  e: TJSONObject;
begin
  o := TJSONObject.Create;
  e := TJSONObject.Create;
  try
    e.Add('code', aCode);
    e.Add('message', aMsg);
    o.Add('jsonrpc', '2.0');
    if (aID <> nil) and (aID.JSONType <> jtNull) then
      o.Add('id', aID.Clone)
    else
      o.Add('id', TJSONNull.Create);
    o.Add('error', e);
    Result := o.FormatJSON;
  finally
    o.Free;
  end;
end;

function ResultText(aID: TJSONData; aResult: TJSONObject): string;
var
  o: TJSONObject;
begin
  o := TJSONObject.Create;
  try
    o.Add('jsonrpc', '2.0');
    if aID <> nil then
      o.Add('id', aID.Clone)
    else
      o.Add('id', TJSONNull.Create);
    if aResult = nil then
      o.Add('result', TJSONObject.Create)
    else
      o.Add('result', aResult);
    Result := o.FormatJSON;
  finally
    o.Free;
  end;
end;

function TMCPCore.ToolsJSONText: string;
var
  o: TJSONObject;
begin
  o := TJSONObject.Create;
  try
    if FReg = nil then
      o.Add('tools', TJSONArray.Create)
    else
      o.Add('tools', FReg.MCPToolsJSON);
    Result := o.FormatJSON;
  finally
    o.Free;
  end;
end;

function TMCPCore.WantStructured: Boolean;
begin
  Result := True;
end;

{ --------- initialize --------- }

function InitializeResult(aCore: TMCPCore; aParams: TJSONObject): string;
var
  res, si, caps, tools: TJSONObject;
  v: string;
begin
  v := '';
  if aParams <> nil then v := aParams.Get('protocolVersion', '');
  if not IsKnownProtocolVersion(v) then v := MCP_PROTOCOL_LATEST;
  res := TJSONObject.Create;
  res.Add('protocolVersion', v);
  caps := TJSONObject.Create;
  tools := TJSONObject.Create;
  tools.Add('listChanged', False);
  caps.Add('tools', tools);
  res.Add('capabilities', caps);
  si := TJSONObject.Create;
  si.Add('name', MCP_SERVER_NAME);
  si.Add('title', 'Lazarus IDE over MCP');
  si.Add('version', aCore.FServerVersion);
  res.Add('serverInfo', si);
  res.Add('instructions',
    'This server drives the running Lazarus IDE. The IDE answers on its main '
    + 'thread only, so a call can take a moment; a build answers with '
    + '"status":"running" and is polled with build_status/build_messages. '
    + 'File tools work on disk, editor tools work through the IDE editor '
    + '(undo and the modified flag stay correct).');
  Result := res.FormatJSON;
  res.Free;
end;

{ --------- tools/call --------- }

{ Der Inhalt eines `tools/call`-Ergebnisses (ohne JSON-RPC-Huelle):
  content[], optional isError, optional structuredContent. Die Huelle baut
  ResultText - ein Werkzeug-Ergebnis ist eine Antwort, keine Fehlermeldung. }
function ToolResultObject(aCore: TMCPCore; const aName, aText: string;
  aIsError: Boolean): TJSONObject;
var
  item, sc: TJSONObject;
  arr: TJSONArray;
  data: TJSONData;
  perr: string;
begin
  Result := TJSONObject.Create;
  arr := TJSONArray.Create;
  item := TJSONObject.Create;
  item.Add('type', 'text');
  item.Add('text', aText);
  arr.Add(item);
  Result.Add('content', arr);
  if aIsError then Result.Add('isError', True);
  { structuredContent: wenn das Werkzeug ein Objekt zurueckgibt, bekommt der
    Client es zusaetzlich als Objekt (pi rendert es als JSON-Text). }
  if (not aIsError) and aCore.WantStructured and (aText <> '') then
  begin
    perr := '';
    data := ParseJSONDataSafe(aText, perr);
    if data <> nil then
    begin
      if data.JSONType = jtObject then
      begin
        sc := TJSONObject(data);
        Result.Add('structuredContent', sc.Clone);
      end;
      data.Free;
    end;
  end;
end;

{ --------- der Kern: eine Anfrage abwickeln --------- }

function TMCPCore.Handle(const aBody: string; const aSession: string;
  const aProtoHeader: string; out aStatus: Integer;
  out aSessionOut: string): string;
var
  data: TJSONData;
  obj: TJSONObject;
  perr, method: string;
  idd: TJSONData;
  params: TJSONObject;
  inner: TJSONObject;
  i: Integer;
  toolname: string;
  targs: TJSONObject;
  tool: TLMTool;
  aerr, txt: string;
  ses: string;
  protoHdr: string;
begin
  aStatus := 200;
  aSessionOut := '';
  ses := Trim(aSession);

  if Trim(aBody) = '' then
  begin
    aStatus := 400;
    Exit(ErrorText(nil, ERR_INVALID_REQUEST, 'the request body is empty'));
  end;

  perr := '';
  data := ParseJSONDataSafe(aBody, perr);
  if data = nil then
  begin
    aStatus := 400;
    if perr = '' then perr := 'not valid JSON';
    Exit(ErrorText(nil, ERR_PARSE, 'could not read the request as JSON: ' + perr));
  end;
  try
    if data.JSONType <> jtObject then
    begin
      aStatus := 400;
      if data.JSONType = jtArray then
        Exit(ErrorText(nil, ERR_INVALID_REQUEST,
          'several requests at once are not supported - MCP 2025-06-18 dropped '
          + 'batching; send one request per POST'))
      else
        Exit(ErrorText(nil, ERR_INVALID_REQUEST, 'the request must be a JSON object'));
    end;
    obj := TJSONObject(data);

    idd := obj.Find('id');
    method := Trim(obj.Get('method', ''));
    if method = '' then
    begin
      aStatus := 400;
      Exit(ErrorText(idd, ERR_INVALID_REQUEST, 'the request has no "method"'));
    end;

    params := nil;
    if (obj.Find('params') <> nil) and (obj.Find('params').JSONType = jtObject) then
      params := TJSONObject(obj.Find('params'));

    { Eine Notification (ohne id) wird mit 202 und ohne Body beantwortet. }
    if (idd = nil) or (idd.JSONType = jtNull) then
    begin
      if Copy(method, 1, 14) <> 'notifications/' then
      begin
        aStatus := 400;
        Exit(ErrorText(nil, ERR_INVALID_REQUEST,
          'a request without "id" must be a notifications/* method'));
      end;
      aStatus := 202;
      Exit('');
    end;

    if method = 'initialize' then
    begin
      { Die Sitzung entsteht hier; der Client schickt ihre Nummer bei allen
        Folgerequests im Header Mcp-Session-Id. }
      aSessionOut := NewSessionID;
      protoHdr := '';
      if params <> nil then protoHdr := Trim(params.Get('protocolVersion', ''));
      if IsKnownProtocolVersion(protoHdr) then
      begin
        FLck.Enter;
        try
          i := FSessions.IndexOf(aSessionOut);
          if (i >= 0) and (FProtocols.Count > i) then
            FProtocols[i] := protoHdr;
        finally
          FLck.Leave;
        end;
      end;
      inner := TJSONObject(GetJSON(InitializeResult(Self, params)));
      Exit(ResultText(idd, TJSONObject(inner)));
    end;

    { Jede andere Methode braucht eine gültige Sitzung. }
    if SessionIndex(ses) < 0 then
    begin
      aStatus := 400;
      Exit(ErrorText(idd, ERR_INVALID_PARAMS,
        'unknown or missing session: send the Mcp-Session-Id header that '
        + 'initialize answered'));
    end;
    aSessionOut := ses;

    if method = 'ping' then
    begin
      Exit(ResultText(idd, TJSONObject.Create));
    end;

    if method = 'tools/list' then
    begin
      inner := TJSONObject.Create;
      if FReg = nil then
        inner.Add('tools', TJSONArray.Create)
      else
        inner.Add('tools', FReg.MCPToolsJSON);
      Exit(ResultText(idd, inner));
    end;

    if method = 'tools/call' then
    begin
      if params = nil then
      begin
        aStatus := 400;
        Exit(ErrorText(idd, ERR_INVALID_PARAMS,
          'tools/call needs "params" with the tool name and its arguments'));
      end;
      toolname := Trim(params.Get('name', ''));
      if toolname = '' then
      begin
        aStatus := 400;
        Exit(ErrorText(idd, ERR_INVALID_PARAMS, 'tools/call needs "name"'));
      end;
      tool := FReg.Find(toolname);
      if tool = nil then
        Exit(ErrorText(idd, ERR_METHOD_NOT_FOUND, 'unknown tool: ' + toolname));
      targs := nil;
      if (params.Find('arguments') <> nil) and
         (params.Find('arguments').JSONType = jtObject) then
        targs := TJSONObject(params.Find('arguments'));
      aerr := '';
      txt := '';
      try
        txt := FReg.ExecuteTool(toolname, targs, aerr);
      except
        on E: Exception do
        begin
          aerr := E.Message;
          txt := '';
        end;
      end;
      if aerr <> '' then
        Exit(ResultText(idd, ToolResultObject(Self, toolname, aerr, True)));
      Exit(ResultText(idd, ToolResultObject(Self, toolname, txt, False)));
    end;

    if (Copy(method, 1, 14) = 'notifications/') or
       (method = 'logging/setLevel') or (method = 'set_log_level') then
    begin
      aStatus := 202;
      Exit('');
    end;

    Exit(ErrorText(idd, ERR_METHOD_NOT_FOUND,
      'the server has no method "' + method + '"'));
  finally
    data.Free;
  end;
end;

end.
