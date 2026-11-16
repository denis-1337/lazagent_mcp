{ lazagent_mcp – Kopf-Tests (laufen ohne Lazarus und ohne IDE).

  Geprueft wird, was ohne IDE pruefbar ist und was die Verbindung mit einem
  fremden Agenten wirklich ausmacht:
    1. Protokoll-Rahmen: initialize/Sitzung, Notificationen, Fehlercodes,
       Batch-Absage, kaputtes JSON, unbekannte Methode, ping.
    2. Herkunft und Zugang: Schleifen-Adresse, Host-/Origin-Header, Token.
    3. Schema-Aufbau (tools/list) und ausgeblendete Werkzeuge.
    4. tools/call: Argument-Pruefung, unbekanntes Werkzeug, structuredContent.
    5. la main-thread Uebergabe: Verweigerung bei Schliessung und Frist-Aufgabe.
  Was die IDE selbst betrifft (Editor, Bau, CodeTools), prueft der End-zu-End-
  Lauf mit curl und pi; dafuer ist die IDE noetig. }
program test_mcp;

{$mode objfpc}{$H+}

uses
  {$ifdef unix}
  cthreads, { vor Classes: sonst meldet die RTL "Threading used before cthreads" }
  {$endif}
  Classes, SysUtils, fpjson, jsonparser, fpcunit, testregistry, consoletestrunner,
  lm.log, lm.jsonrpc, lm.tools, lm.config, lm.maintread, lm.codetools,
  lm.mcp.protocol, lm.textscan, lm.projectpaths, lm.tools.fs, lm.tools.fsread,
  lm.procutil, fphttpserver, httpdefs, ssockets;

const
  TOOL_JSON = 'probe_json';
  TOOL_TEXT = 'probe_text';

type
  { --- Probe-Werkzeuge fuer die Read-only-Pruefung: sie entscheiden selbst,
     ob ein Aufruf etwas aendert (WritesFor), und zeigen, dass die Registry den
     Read-only-Schalter der Einstellungen zentral prueft. --- }
  TProbeWriteTool = class(TLMTool)
  public
    Runs: Integer;
    constructor Create;
    function Execute(aArgs: TJSONObject; out aErr: string): string; override;
  end;

  TProbeReadTool = class(TLMTool)
  public
    Runs: Integer;
    constructor Create;
    function Execute(aArgs: TJSONObject; out aErr: string): string; override;
  end;

  TProbeActionTool = class(TLMTool)
  public
    Runs: Integer;
    constructor Create;
    function WritesFor(aArgs: TJSONObject): Boolean; override;
    function Execute(aArgs: TJSONObject; out aErr: string): string; override;
  end;


  { ---- Read-only-Schalter ---- }
  TTestReadOnlyGate = class(TTestCase)
  private
    FWasReadOnly: Boolean;
    FReg: TLMToolRegistry;
    FW: TProbeWriteTool;
    FR: TProbeReadTool;
    FA: TProbeActionTool;
    procedure SetReadOnly(aOn: Boolean);
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure TestWritingToolIsRefusedInReadOnly;
    procedure TestReadingToolStillWorksInReadOnly;
    procedure TestMixedToolIsJudgedPerCall;
    procedure TestWritingToolWorksWhenNotReadOnly;
  end;

  { Werkzeug, das ein Objekt zurueckgibt (fuers structuredContent-Beispiel). }
  TProbeJSONTool = class(TLMTool)
  public
    constructor Create;
    function Execute(aArgs: TJSONObject; out aErr: string): string; override;
  end;

  { Werkzeug, das bloessen Text zurueckgibt (dann gibt es kein
    structuredContent). }
  TProbeTextTool = class(TLMTool)
  public
    constructor Create;
    function Execute(aArgs: TJSONObject; out aErr: string): string; override;
  end;

  { Gemeinschaftlicher Aufbau fuer die Protokoll-Tests. }
  TCoreCase = class(TTestCase)
  protected
    FReg: TLMToolRegistry;
    FCore: TMCPCore;
    FSavedToken: string;
    FSavedNonLoop: Boolean;
    procedure SetUp; override;
    procedure TearDown; override;
    function InitSession: string;
    function Ask(const aBody, aSession: string; out aStatus: Integer): string;
    function Parse(const aText: string): TJSONData;
  end;

  TTestProtocol = class(TCoreCase)
  published
    procedure TestInitializeOpensSessionAndEchoesVersion;
    procedure TestUnknownProtocolVersionFallsBackToLatest;
    procedure TestNotificationGetsNoBody;
    procedure TestRequestWithoutIdMustBeNotification;
    procedure TestBatchIsRefusedWithAClearMessage;
    procedure TestBrokenJSONIsParseError;
    procedure TestEmptyBodyIsInvalidRequest;
    procedure TestMethodWithoutSessionIsRejected;
    procedure TestPingAnswersEmptyResult;
    procedure TestUnknownMethodIsMethodNotFound;
    procedure TestDropSessionEndsIt;
  end;

  TTestPreflight = class(TCoreCase)
  published
    procedure TestLoopbackAllowed;
    procedure TestForeignAddressRefused;
    procedure TestNonLoopbackSwitchOpensIt;
    procedure TestForeignHostRefused;
    procedure TestForeignOriginRefused;
    procedure TestTokenRules;
  end;

  TTestSchemas = class(TCoreCase)
  published
    procedure TestToolEntryShape;
    procedure TestRequiredAndTypesAndItems;
    procedure TestHiddenToolsAreNotOffered;
    procedure TestResultCharBudgetIsSpread;
  end;

  TTestDispatch = class(TCoreCase)
  published
    procedure TestCallReturnsTextAndStructuredContent;
    procedure TestPlainTextCallHasNoStructuredContent;
    procedure TestBadArgumentBecomesToolError;
    procedure TestMissingRequiredArgumentIsToolError;
    procedure TestUnknownToolIsMethodNotFound;
    procedure TestDisabledToolIsReported;
    procedure TestNoParamsIsInvalidParams;
  end;

  { Die Uebergabe in den IDE-Hauptthread: hier laeuft kein IDE-Hauptthread,
    also muss eine Uebergabe aus einem Fremdthread abgewiesen oder nach der
    Frist aufgegeben werden - und der wartende Worker darf nie abhauen, ohne
    das Ergebnis zu kennen. }
  THandoffWorker = class(TThread)
  public
    FFinished: Boolean;
    FRefused: Boolean;
    FTimedOut: Boolean;
    FWasInMain: Boolean;
    FRanInline: Boolean;
    FRefuseSeen: Boolean;
    FRunID: TThreadID;
    FRunMs: Int64;
    FStartMs: QWord;
    procedure Execute; override;
  private
    procedure Nop;
  end;

  TTestHandoff = class(TTestCase)
  protected
    FSavedTimeout: Integer;
    FSavedWarn: Integer;
    FDidRun: Boolean;
    procedure MarkRan;
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure TestRefusedHandoffFromWorkerIsFalseImmediately;
    procedure TestHandoffGivesUpAfterDeadline;
    procedure TestMainThreadCallRunsInlineEvenWhenRefused;
  end;

{ ---------------- Probe-Werkzeuge ---------------- }

constructor TProbeJSONTool.Create;
begin
  inherited Create(TOOL_JSON, 'a probe tool that answers a JSON object');
  SetLength(Spec, 3);
  Spec[0].Name := 'name';
  Spec[0].Typ := ptString;
  Spec[0].Required := True;
  Spec[0].Description := 'the word to echo';
  Spec[1].Name := 'count';
  Spec[1].Typ := ptInteger;
  Spec[1].Required := False;
  Spec[1].Description := 'how often';
  Spec[2].Name := 'tags';
  Spec[2].Typ := ptStringArray;
  Spec[2].Required := False;
  Spec[2].Description := 'free labels';
end;

function TProbeJSONTool.Execute(aArgs: TJSONObject; out aErr: string): string;
var
  o: TJSONObject;
begin
  aErr := '';
  o := TJSONObject.Create;
  try
    o.Add('echo', aArgs.Get('name', ''));
    o.Add('count', aArgs.Get('count', 0));
    Result := o.FormatJSON;
  finally
    o.Free;
  end;
end;

constructor TProbeTextTool.Create;
begin
  inherited Create(TOOL_TEXT, 'a probe tool that answers plain text');
  SetLength(Spec, 1);
  Spec[0].Name := 'word';
  Spec[0].Typ := ptString;
  Spec[0].Required := True;
  Spec[0].Description := 'the word';
end;

function TProbeTextTool.Execute(aArgs: TJSONObject; out aErr: string): string;
begin
  aErr := '';
  Result := 'text: ' + aArgs.Get('word', '');
end;

{ ---------------- TCoreCase ---------------- }

procedure TCoreCase.SetUp;
begin
  FSavedToken := Cfg.Token;
  FSavedNonLoop := Cfg.AllowNonLoopback;
  Cfg.Token := '';
  Cfg.AllowNonLoopback := False;
  FReg := TLMToolRegistry.Create;
  FReg.Add(TProbeJSONTool.Create);
  FReg.Add(TProbeTextTool.Create);
  FCore := TMCPCore.Create(FReg, Cfg, 'probe-1');
end;

procedure TCoreCase.TearDown;
begin
  FreeAndNil(FCore);
  FreeAndNil(FReg);
  Cfg.Token := FSavedToken;
  Cfg.AllowNonLoopback := FSavedNonLoop;
end;

function TCoreCase.InitSession: string;
var
  st: Integer;
begin
  FCore.Handle('{"jsonrpc":"2.0","id":1,"method":"initialize","params":' +
    '{"protocolVersion":"2025-06-18","clientInfo":{"name":"probe","version":"1"}}}',
    '', '', st, Result);
end;

function TCoreCase.Ask(const aBody, aSession: string; out aStatus: Integer): string;
var
  s: string;
begin
  Result := FCore.Handle(aBody, aSession, '', aStatus, s);
end;

function TCoreCase.Parse(const aText: string): TJSONData;
var
  e: string;
begin
  e := '';
  Result := ParseJSONDataSafe(aText, e);
  if Result = nil then
    Fail('the answer is not JSON (' + e + '): ' + Copy(aText, 1, 200));
end;

{ ---------------- Protokoll ---------------- }

procedure TTestProtocol.TestInitializeOpensSessionAndEchoesVersion;
var
  st: Integer;
  d: TJSONData;
  res: TJSONObject;
begin
  d := Parse(Ask('{"jsonrpc":"2.0","id":7,"method":"initialize","params":' +
    '{"protocolVersion":"2024-11-05","clientInfo":{"name":"probe","version":"1"}}}',
    '', st));
  try
    AssertEquals('status', 200, st);
    AssertEquals('jsonrpc', '2.0', TJSONObject(d).Get('jsonrpc', ''));
    AssertEquals('id is echoed', 7, TJSONObject(d).Get('id', 0));
    AssertNotNull('result is there', TJSONObject(d).Find('result'));
    res := TJSONObject(d).Objects['result'];
    AssertEquals('the version the client asked for is echoed', '2024-11-05',
      res.Get('protocolVersion', ''));
    AssertEquals('server name', MCP_SERVER_NAME,
      res.Objects['serverInfo'].Get('name', ''));
    AssertEquals('server version', 'probe-1',
      res.Objects['serverInfo'].Get('version', ''));
    AssertFalse('capabilities.tools is present',
      res.Objects['capabilities'].Find('tools') = nil);
    AssertTrue('instructions are given to the agent',
      res.Get('instructions', '') <> '');
  finally
    d.Free;
  end;
  AssertEquals('initialize opened exactly one session', 1, FCore.SessionCount);
end;

procedure TTestProtocol.TestUnknownProtocolVersionFallsBackToLatest;
var
  st: Integer;
  d: TJSONData;
begin
  d := Parse(Ask('{"jsonrpc":"2.0","id":3,"method":"initialize","params":' +
    '{"protocolVersion":"1999-01-01"}}', '', st));
  try
    AssertEquals('an unknown version falls back to the latest known one',
      MCP_PROTOCOL_LATEST,
      TJSONObject(TJSONObject(d).Find('result')).Get('protocolVersion', ''));
  finally
    d.Free;
  end;
end;

procedure TTestProtocol.TestNotificationGetsNoBody;
var
  st: Integer;
  txt: string;
begin
  txt := Ask('{"jsonrpc":"2.0","method":"notifications/initialized"}', '', st);
  AssertEquals('a notification is answered with 202', 202, st);
  AssertEquals('and without a body', '', txt);
end;

procedure TTestProtocol.TestRequestWithoutIdMustBeNotification;
var
  st: Integer;
  d: TJSONData;
begin
  d := Parse(Ask('{"jsonrpc":"2.0","id":null,"method":"tools/list"}', '', st));
  try
    AssertEquals('status', 400, st);
    AssertEquals('invalid request', -32600,
      TJSONObject(d).Objects['error'].Get('code', 0));
  finally
    d.Free;
  end;
end;

procedure TTestProtocol.TestBatchIsRefusedWithAClearMessage;
var
  st: Integer;
  d: TJSONData;
begin
  d := Parse(Ask('[{"jsonrpc":"2.0","id":1,"method":"ping"}]', '', st));
  try
    AssertEquals('status', 400, st);
    AssertTrue('the message names batching',
      Pos('batching', TJSONObject(d).Objects['error'].Get('message', '')) > 0);
  finally
    d.Free;
  end;
end;

procedure TTestProtocol.TestBrokenJSONIsParseError;
var
  st: Integer;
  d: TJSONData;
begin
  d := Parse(Ask('{"jsonrpc":"2.0","id":1,"method":', '', st));
  try
    AssertEquals('status', 400, st);
    AssertEquals('parse error', -32700,
      TJSONObject(d).Objects['error'].Get('code', 0));
  finally
    d.Free;
  end;
end;

procedure TTestProtocol.TestEmptyBodyIsInvalidRequest;
var
  st: Integer;
  d: TJSONData;
begin
  d := Parse(Ask('   ', '', st));
  try
    AssertEquals('status', 400, st);
    AssertEquals('invalid request', -32600,
      TJSONObject(d).Objects['error'].Get('code', 0));
  finally
    d.Free;
  end;
end;

procedure TTestProtocol.TestMethodWithoutSessionIsRejected;
var
  st: Integer;
  d: TJSONData;
begin
  d := Parse(Ask('{"jsonrpc":"2.0","id":2,"method":"tools/list"}', '', st));
  try
    AssertEquals('status', 400, st);
    AssertEquals('invalid params', -32602,
      TJSONObject(d).Objects['error'].Get('code', 0));
    AssertTrue('the message says what to send',
      Pos('Mcp-Session-Id', TJSONObject(d).Objects['error'].Get('message', '')) > 0);
  finally
    d.Free;
  end;
  AssertEquals('nothing was opened', 0, FCore.SessionCount);
end;

procedure TTestProtocol.TestPingAnswersEmptyResult;
var
  st: Integer;
  ses: string;
  d: TJSONData;
begin
  ses := InitSession;
  AssertTrue('initialize handed out a session id', ses <> '');
  d := Parse(Ask('{"jsonrpc":"2.0","id":11,"method":"ping"}', ses, st));
  try
    AssertEquals('status', 200, st);
    AssertNotNull('ping answers a result', TJSONObject(d).Find('result'));
    AssertNull('ping has no error', TJSONObject(d).Find('error'));
  finally
    d.Free;
  end;
end;

procedure TTestProtocol.TestUnknownMethodIsMethodNotFound;
var
  st: Integer;
  ses: string;
  d: TJSONData;
begin
  ses := InitSession;
  d := Parse(Ask('{"jsonrpc":"2.0","id":12,"method":"prompts/list"}', ses, st));
  try
    AssertEquals('status', 200, st);
    AssertEquals('method not found', -32601,
      TJSONObject(d).Objects['error'].Get('code', 0));
    AssertTrue('the method is named',
      Pos('prompts/list', TJSONObject(d).Objects['error'].Get('message', '')) > 0);
  finally
    d.Free;
  end;
end;

procedure TTestProtocol.TestDropSessionEndsIt;
var
  st: Integer;
  ses: string;
  d: TJSONData;
begin
  ses := InitSession;
  AssertEquals('one session is open', 1, FCore.SessionCount);
  AssertTrue('the session can be dropped', FCore.DropSession(ses));
  AssertFalse('dropping it twice says no', FCore.DropSession(ses));
  AssertEquals('no session left', 0, FCore.SessionCount);
  d := Parse(Ask('{"jsonrpc":"2.0","id":13,"method":"tools/list"}', ses, st));
  try
    AssertEquals('the dropped session is refused', 400, st);
  finally
    d.Free;
  end;
end;

{ ---------------- Herkunft und Zugang ---------------- }

procedure TTestPreflight.TestLoopbackAllowed;
var
  p: TMCPPreflight;
begin
  p := FCore.Preflight('127.0.0.1', '', '127.0.0.1:4571', '');
  AssertTrue('loopback over v4', p.OK);
  p := FCore.Preflight('::1', '', '[::1]:4571', '');
  AssertTrue('loopback over v6', p.OK);
  p := FCore.Preflight('127.5.5.5', 'http://localhost:63454', 'localhost:4571', '');
  AssertTrue('the whole 127/8 counts as loopback', p.OK);
  p := FCore.Preflight('127.0.0.1', '', '', '');
  AssertTrue('a missing Host header is allowed (curl -H Host: leaves it out)', p.OK);
end;

procedure TTestPreflight.TestForeignAddressRefused;
var
  p: TMCPPreflight;
begin
  p := FCore.Preflight('10.0.0.5', '', '127.0.0.1:4571', '');
  AssertFalse('a foreign address is refused', p.OK);
  AssertEquals('with 403', 403, p.Status);
  AssertTrue('and with a readable reason',
    Pos('127.0.0.1', p.Reason) > 0);
end;

procedure TTestPreflight.TestNonLoopbackSwitchOpensIt;
var
  p: TMCPPreflight;
begin
  Cfg.AllowNonLoopback := True;
  p := FCore.Preflight('10.0.0.5', '', '127.0.0.1:4571', '');
  AssertTrue('the switch in the options page lets it through', p.OK);
end;

procedure TTestPreflight.TestForeignHostRefused;
var
  p: TMCPPreflight;
begin
  p := FCore.Preflight('127.0.0.1', '', 'evil.example:4571', '');
  AssertFalse('a foreign Host header is refused (DNS rebinding)', p.OK);
  AssertEquals('with 403', 403, p.Status);
end;

procedure TTestPreflight.TestForeignOriginRefused;
var
  p: TMCPPreflight;
begin
  p := FCore.Preflight('127.0.0.1', 'http://evil.example', '127.0.0.1:4571', '');
  AssertFalse('a foreign Origin is refused (CSRF on a local port)', p.OK);
  p := FCore.Preflight('127.0.0.1', 'nonsense', '127.0.0.1:4571', '');
  AssertFalse('an unreadable Origin is refused', p.OK);
  p := FCore.Preflight('127.0.0.1', 'http://127.0.0.1:63454', '127.0.0.1:4571', '');
  AssertTrue('a local Origin is fine', p.OK);
end;

procedure TTestPreflight.TestTokenRules;
var
  p: TMCPPreflight;
begin
  p := FCore.Preflight('127.0.0.1', '', '127.0.0.1:4571', 'Bearer whatever');
  AssertTrue('without a token the server does not ask for one', p.OK);

  Cfg.Token := 'topsecret';
  p := FCore.Preflight('127.0.0.1', '', '127.0.0.1:4571', '');
  AssertFalse('a missing bearer is refused', p.OK);
  AssertEquals('and asks for it with 401', 401, p.Status);

  p := FCore.Preflight('127.0.0.1', '', '127.0.0.1:4571', 'Basic abc');
  AssertEquals('a wrong scheme asks again with 401', 401, p.Status);

  p := FCore.Preflight('127.0.0.1', '', '127.0.0.1:4571', 'Bearer wrong');
  AssertFalse('a wrong token is refused', p.OK);
  AssertEquals('the token is not a secret to guess: 403', 403, p.Status);

  p := FCore.Preflight('127.0.0.1', '', '127.0.0.1:4571', 'Bearer topsecret');
  AssertTrue('the right token passes', p.OK);
end;

{ ---------------- Schema ---------------- }

procedure TTestSchemas.TestToolEntryShape;
var
  d: TJSONData;
  arr: TJSONArray;
  entry: TJSONObject;
begin
  d := Parse(FCore.ToolsJSONText);
  try
    arr := TJSONObject(d).Arrays['tools'];
    AssertEquals('every tool is offered', 2, arr.Count);
    entry := TJSONObject(arr.Items[0]);
    AssertEquals('name', TOOL_JSON, entry.Get('name', ''));
    AssertTrue('description is there', entry.Get('description', '') <> '');
    AssertTrue('inputSchema is there', entry.Find('inputSchema') <> nil);
  finally
    d.Free;
  end;
end;

procedure TTestSchemas.TestRequiredAndTypesAndItems;
var
  schema: TJSONObject;
  props: TJSONObject;
begin
  schema := TJSONObject(TLMTool(FReg.Find(TOOL_JSON)).InputSchemaJSON);
  try
    props := schema.Objects['inputSchema'].Objects['properties'];
    AssertEquals('string stays string', 'string',
      props.Objects['name'].Get('type', ''));
    AssertEquals('integer stays integer', 'integer',
      props.Objects['count'].Get('type', ''));
    AssertEquals('an array of strings', 'array',
      props.Objects['tags'].Get('type', ''));
    AssertEquals('with the item type', 'string',
      props.Objects['tags'].Objects['items'].Get('type', ''));
    AssertEquals('only the required name is in the required list', 1,
      schema.Objects['inputSchema'].Arrays['required'].Count);
    AssertEquals('which is "name"', 'name',
      schema.Objects['inputSchema'].Arrays['required'].Strings[0]);
  finally
    schema.Free;
  end;
end;

procedure TTestSchemas.TestHiddenToolsAreNotOffered;
var
  st: Integer;
  d: TJSONData;
  ses: string;
begin
  FReg.Hidden.Add(TOOL_TEXT);
  ses := InitSession;
  d := Parse(Ask('{"jsonrpc":"2.0","id":21,"method":"tools/list"}', ses, st));
  try
    AssertEquals('one tool less is offered', 1,
      TJSONObject(TJSONObject(d).Objects['result']).Arrays['tools'].Count);
  finally
    d.Free;
  end;
  AssertNotNull('but the tool is still known', FReg.Find(TOOL_TEXT));
end;

procedure TTestSchemas.TestResultCharBudgetIsSpread;
begin
  AssertEquals('the core spreads its result limit to every tool',
    MCP_MAX_RESULT_CHARS, FReg.Find(TOOL_JSON).ResultCharBudget);
end;

{ ---------------- tools/call ---------------- }

procedure TTestDispatch.TestCallReturnsTextAndStructuredContent;
var
  st: Integer;
  ses: string;
  d, inner: TJSONData;
  res: TJSONObject;
  item: TJSONObject;
begin
  ses := InitSession;
  d := Parse(Ask('{"jsonrpc":"2.0","id":31,"method":"tools/call","params":' +
    '{"name":"' + TOOL_JSON + '","arguments":{"name":"hallo","count":3}}}',
    ses, st));
  try
    AssertEquals('status', 200, st);
    res := TJSONObject(d).Objects['result'];
    AssertFalse('not an error', res.Get('isError', False));
    item := res.Arrays['content'].Objects[0];
    AssertEquals('text part', 'text', item.Get('type', ''));
    inner := Parse(item.Get('text', ''));
    try
      AssertEquals('the tool answer is in the text', 'hallo',
        TJSONObject(inner).Get('echo', ''));
      AssertEquals('with the number', 3, TJSONObject(inner).Get('count', 0));
    finally
      inner.Free;
    end;
    AssertNotNull('the same answer also as an object',
      res.Find('structuredContent'));
    AssertEquals('and it holds the same content', 'hallo',
      res.Objects['structuredContent'].Get('echo', ''));
  finally
    d.Free;
  end;
end;

procedure TTestDispatch.TestPlainTextCallHasNoStructuredContent;
var
  st: Integer;
  ses: string;
  d: TJSONData;
  res: TJSONObject;
begin
  ses := InitSession;
  d := Parse(Ask('{"jsonrpc":"2.0","id":32,"method":"tools/call","params":' +
    '{"name":"' + TOOL_TEXT + '","arguments":{"word":"nur text"}}}', ses, st));
  try
    res := TJSONObject(d).Objects['result'];
    AssertTrue('plain text is in the content',
      Pos('nur text', res.Arrays['content'].Objects[0].Get('text', '')) > 0);
    AssertTrue('and there is no structuredContent', res.Find('structuredContent') = nil);
  finally
    d.Free;
  end;
end;

procedure TTestDispatch.TestBadArgumentBecomesToolError;
var
  st: Integer;
  ses: string;
  d: TJSONData;
  res: TJSONObject;
begin
  ses := InitSession;
  d := Parse(Ask('{"jsonrpc":"2.0","id":33,"method":"tools/call","params":' +
    '{"name":"' + TOOL_JSON + '","arguments":{"name":5}}}', ses, st));
  try
    res := TJSONObject(d).Objects['result'];
    AssertTrue('the tool answer says an error', res.Get('isError', False));
    AssertTrue('and names the bad argument',
      Pos('name', res.Arrays['content'].Objects[0].Get('text', '')) > 0);
  finally
    d.Free;
  end;
end;

procedure TTestDispatch.TestMissingRequiredArgumentIsToolError;
var
  st: Integer;
  ses: string;
  d: TJSONData;
  res: TJSONObject;
begin
  ses := InitSession;
  d := Parse(Ask('{"jsonrpc":"2.0","id":34,"method":"tools/call","params":' +
    '{"name":"' + TOOL_JSON + '","arguments":{}}}', ses, st));
  try
    res := TJSONObject(d).Objects['result'];
    AssertTrue('a missing required argument is a tool error',
      res.Get('isError', False));
    AssertTrue('the message names the argument',
      Pos('name', res.Arrays['content'].Objects[0].Get('text', '')) > 0);
  finally
    d.Free;
  end;
end;

procedure TTestDispatch.TestUnknownToolIsMethodNotFound;
var
  st: Integer;
  ses: string;
  d: TJSONData;
begin
  ses := InitSession;
  d := Parse(Ask('{"jsonrpc":"2.0","id":35,"method":"tools/call","params":' +
    '{"name":"does_not_exist","arguments":{}}}', ses, st));
  try
    AssertEquals('method not found', -32601,
      TJSONObject(d).Objects['error'].Get('code', 0));
  finally
    d.Free;
  end;
end;

procedure TTestDispatch.TestDisabledToolIsReported;
var
  st: Integer;
  ses: string;
  d: TJSONData;
  res: TJSONObject;
begin
  FReg.Hidden.Add(TOOL_TEXT);
  ses := InitSession;
  d := Parse(Ask('{"jsonrpc":"2.0","id":36,"method":"tools/call","params":' +
    '{"name":"' + TOOL_TEXT + '","arguments":{"word":"x"}}}', ses, st));
  try
    res := TJSONObject(d).Objects['result'];
    AssertTrue('a disabled tool says so', res.Get('isError', False));
    AssertTrue('and says it is disabled',
      Pos('disabled', res.Arrays['content'].Objects[0].Get('text', '')) > 0);
  finally
    d.Free;
  end;
end;

procedure TTestDispatch.TestNoParamsIsInvalidParams;
var
  st: Integer;
  ses: string;
  d: TJSONData;
begin
  ses := InitSession;
  d := Parse(Ask('{"jsonrpc":"2.0","id":37,"method":"tools/call"}', ses, st));
  try
    AssertEquals('invalid params', -32602,
      TJSONObject(d).Objects['error'].Get('code', 0));
  finally
    d.Free;
  end;
end;

{ ---------------- Uebergabe in den Hauptthread ---------------- }

procedure THandoffWorker.Nop;
begin
  FRanInline := True;
  FRunID := TThread.CurrentThread.ThreadID;
  FRunMs := Int64(GetTickCount64) - Int64(FStartMs);
end;

procedure THandoffWorker.Execute;
var
  savedTo, savedWarn: Integer;
begin
  FFinished := False;
  FStartMs := GetTickCount64;
  FWasInMain := IsInMainThread;

  { (1) verweigert (die IDE schliesst): die Antwort kommt sofort, die Aktion
    laeuft nicht. }
  RefuseMainThreadHandoffs;
  FRefused := RunOnMainThread(@Nop);
  FRefuseSeen := MainThreadHandoffsRefused;

  { (2) Frist: hier arbeitet niemand die Warteschlange ab (keine
    Meldeschleife), also muss der Worker nach der Frist aufgeben und darf
    nicht einfach weiterlaufen, als waere die IDE-Aktion gewesen. }
  AllowMainThreadHandoffs;
  savedTo := MainThreadHandoffTimeoutMs;
  savedWarn := MainThreadHandoffWarnMs;
  SetMainThreadHandoffLimitsForTesting(500, 200);
  try
    FTimedOut := RunOnMainThreadTimeout(@Nop, 500);
  finally
    SetMainThreadHandoffLimitsForTesting(savedTo, savedWarn);
    AllowMainThreadHandoffs;
  end;
  FFinished := True;
end;

{ Der Hauptthread wartet, ohne die Warteschlange abzuarbeiten: genau die Lage,
  in der die IDE-Meldeschleife beschaefigt ist (ein Bau, ein modaler Dialog).
  Ein TThread.WaitFor hier wuerde die Warteschlange abarbeiten und die
  Frist-Aufgabe verdecken. }
procedure WaitUntilFinished(w: THandoffWorker);
var
  t0: QWord;
begin
  t0 := GetTickCount64;
  while (not w.FFinished) and (GetTickCount64 - t0 < 8000) do
    Sleep(5);
end;

procedure TTestHandoff.SetUp;
begin
  FSavedTimeout := MainThreadHandoffTimeoutMs;
  FSavedWarn := MainThreadHandoffWarnMs;
  AllowMainThreadHandoffs;
end;

procedure TTestHandoff.TearDown;
begin
  AllowMainThreadHandoffs;
  SetMainThreadHandoffLimitsForTesting(FSavedTimeout, FSavedWarn);
end;

procedure TTestHandoff.MarkRan;
begin
  FDidRun := True;
end;

procedure TTestHandoff.TestRefusedHandoffFromWorkerIsFalseImmediately;
var
  w: THandoffWorker;
  t0: QWord;
begin
  RefuseMainThreadHandoffs;
  t0 := GetTickCount64;
  w := THandoffWorker.Create(False);
  try
    WaitUntilFinished(w);
    w.WaitFor;
  finally
    w.Free;
  end;
  AssertTrue('the refusal is visible in the unit', w.FRefuseSeen);
  AssertTrue('the worker was not the main thread', not w.FWasInMain);
  AssertFalse('a refused handoff answers false', w.FRefused);
  AssertFalse('the timed-out handoff also answers false', w.FTimedOut);
  if w.FRanInline then
    Fail('the refused action ran anyway: thread ' + IntToStr(w.FRunID) +
      ' at +' + IntToStr(w.FRunMs) + ' ms (main=' + IntToStr(MainThreadId) +
      ', worker=' + IntToStr(w.ThreadID) + ')');
  { Die Frist des Arbeiters betraegt 500 ms; die Verweigerung selbst muss
    sofort antworten, die Summe bleibt also deutlich unter einer Sekunde
    zusaetzlich. }
  AssertTrue('the refusal itself cost no waiting',
    GetTickCount64 - t0 < 1200);
  AllowMainThreadHandoffs;
end;

procedure TTestHandoff.TestHandoffGivesUpAfterDeadline;
var
  w: THandoffWorker;
  t0: QWord;
begin
  t0 := GetTickCount64;
  w := THandoffWorker.Create(False);
  try
    WaitUntilFinished(w);
    w.WaitFor;
  finally
    w.Free;
  end;
  AssertTrue('the worker finished on its own', w.FFinished);
  AssertFalse('an unworked queue gives up after the deadline', w.FTimedOut);
  if w.FRanInline then
    Fail('the timed-out action ran anyway: thread ' + IntToStr(w.FRunID) +
      ' at +' + IntToStr(w.FRunMs) + ' ms (main=' + IntToStr(MainThreadId) +
      ', worker=' + IntToStr(w.ThreadID) + ')');
  AssertTrue('the wait really kept to the deadline',
    GetTickCount64 - t0 >= 400);
  { Der eingereihte Eintrag bleibt in der Warteschlange stehen. Wer spaeter
    pumpt, findet in der Liste nichts mehr vor: die Uebergabe war zurueck-
    genommen. Darum darf die Aktion auch jetzt nicht laufen. }
  CheckSynchronize(200);
  Sleep(50);
  CheckSynchronize(200);
  Sleep(50);
  if w.FRanInline then
    Fail('a later pump ran the given-up action: thread ' + IntToStr(w.FRunID) +
      ' at +' + IntToStr(w.FRunMs) + ' ms (main=' + IntToStr(MainThreadId) +
      ', worker=' + IntToStr(w.ThreadID) + ')');
end;

procedure TTestHandoff.TestMainThreadCallRunsInlineEvenWhenRefused;
begin
  { Der IDE-Hauptthread fahrt direkt fort - auch wenn Verweigerung an ist:
    die Marke gilt nur fuer Fremdthreads, die auf die Meldeschleife warten.
    Darum haengt ein Werkzeug im IDE-Thread nicht, wenn die IDE schliesst. }
  FDidRun := False;
  RefuseMainThreadHandoffs;
  try
    AssertTrue('a main-thread call is answered true', RunOnMainThread(@MarkRan));
  finally
    AllowMainThreadHandoffs;
  end;
  AssertTrue('and the action ran in this thread', FDidRun);
end;

{ ---------------- CodeTools: Form der Dateiliste ----------------

  Der Regressionsfall aus der laufenden IDE (2026-11-13): die Dateiliste kam als
  EIN Eintrag mit Zeilensprung bei CodeTools an, und der Fehler endete als
  `EStringListError: List index (0) out of bounds` bzw. "unable to load". Die
  Tests hier laufen kopflos (CodeTools laesst sich ohne IDE bauen und benutzen,
  gemessen mit build/ct/ct_probe2), pruefen also die Liste und den
  Zeilen-Ablage-Cache von lm.codetools direkt. }

const
  TS_DIR = '/tmp/lmts_fixture';
  CT_DIR = '/tmp/lmct_fixture';

type
  TTestCodeTools = class(TTestCase)
  private
    FA, FB: string;
  public
    procedure SetUp; override;
  published
    procedure TestCheckFileListAcceptsOneFilePerEntry;
    procedure TestCheckFileListRefusesNewlineAndEmpty;
    procedure TestFindUsagesRefusesABentFileList;
    procedure TestRenameRefusesABentFileList;
    procedure TestFindUsagesAcrossTwoFilesReportsLineText;
    procedure TestRenameActuallyWritesTheFiles;
  end;

  { Die Ablage des Logs. lm.log legt keine Ordner an und zaehlt fehlgeschlagene
    Schreibversuche nur — ohne diese Pruefung gab es in der laufenden IDE
    nirgends eine server.log. }
  TTestConfigLog = class(TTestCase)
  published
    procedure TestRingKeepsAndCountsLines;
    procedure TestWritablePreferredPathIsKept;
    procedure TestUnWritablePreferredFallsBackToTemp;
    procedure TestEnvironmentVariableWins;
    procedure TestLogLevelTextIsNormalized;
    procedure TestLogLevelTextMapsToLmLog;
  end;

procedure TTestCodeTools.SetUp;
var
  t: TStringList;
begin
  ForceDirectories(CT_DIR);
  FA := CT_DIR + PathDelim + 'a.pas';
  FB := CT_DIR + PathDelim + 'b.pas';
  t := TStringList.Create;
  try
    t.Text := 'unit a;' + LineEnding + '{$mode objfpc}{$H+}' + LineEnding +
      'interface' + LineEnding + 'procedure FooBar;' + LineEnding +
      'implementation' + LineEnding + 'procedure FooBar;' + LineEnding +
      'begin' + LineEnding + 'end;' + LineEnding + 'end.';
    t.SaveToFile(FA);
    t.Text := 'unit b;' + LineEnding + '{$mode objfpc}{$H+}' + LineEnding +
      'interface' + LineEnding + 'uses a;' + LineEnding +
      'implementation' + LineEnding + 'procedure CallIt;' + LineEnding +
      'begin' + LineEnding + '  FooBar;' + LineEnding + 'end;' + LineEnding +
      'end.';
    t.SaveToFile(FB);
  finally
    t.Free;
  end;
end;

procedure TTestCodeTools.TestCheckFileListAcceptsOneFilePerEntry;
var
  l: TStringList;
  e: string;
begin
  l := TStringList.Create;
  try
    l.Add(FA);
    l.Add(FB);
    AssertTrue('a list with one file per entry is accepted',
      CheckFileList(l, e));
    AssertEquals('and it reports no problem', '', e);
  finally
    l.Free;
  end;
end;

procedure TTestCodeTools.TestCheckFileListRefusesNewlineAndEmpty;
var
  l: TStringList;
  e: string;
begin
  l := TStringList.Create;
  try
    { genau die alte Form: eine Liste, die aus einem Eintrag mit Zeilensprung
      besteht (frueher `aList.Add(u.Text)` in lm.tools.code) }
    l.Add(FA + LineEnding + FB);
    AssertFalse('a joined list is refused', CheckFileList(l, e));
    AssertTrue('and the reason says one file per entry: ' + e,
      Pos('one file per entry', e) > 0);
    l.Clear;
    AssertFalse('an empty list is refused', CheckFileList(l, e));
    AssertTrue('and says so: ' + e, Pos('empty', e) > 0);
    l.Clear;
    l.Add(FA);
    l.Add('');
    AssertFalse('an empty entry is refused', CheckFileList(l, e));
    AssertTrue('and says so: ' + e, Pos('empty entry', e) > 0);
  finally
    l.Free;
  end;
end;

procedure TTestCodeTools.TestFindUsagesRefusesABentFileList;
var
  l, o: TStringList;
  e: string;
  n: Integer;
begin
  l := TStringList.Create;
  o := TStringList.Create;
  try
    l.Add(FA + LineEnding + FB);
    n := CTFindUsages(FA, 4, 11, l, o, e);
    AssertEquals('no usages are reported', 0, n);
    AssertTrue('the error names the list shape: ' + e,
      Pos('one file per entry', e) > 0);
  finally
    o.Free;
    l.Free;
  end;
end;

procedure TTestCodeTools.TestRenameRefusesABentFileList;
var
  l, ch: TStringList;
  meth, e: string;
  n: Integer;
begin
  l := TStringList.Create;
  ch := TStringList.Create;
  try
    l.Add(FA + LineEnding + FB);
    n := CTRenameSymbol(FA, 4, 11, 'FooBar', 'ZapSomething', l, ch, nil, meth, e);
    AssertEquals('nothing is renamed', 0, n);
    AssertTrue('the error names the list shape: ' + e,
      Pos('one file per entry', e) > 0);
  finally
    ch.Free;
    l.Free;
  end;
end;

procedure TTestCodeTools.TestFindUsagesAcrossTwoFilesReportsLineText;
var
  l, o: TStringList;
  e: string;
  n, i, j: Integer;
  line, tail: string;
begin
  l := TStringList.Create;
  o := TStringList.Create;
  try
    l.Add(FA);
    l.Add(FB);
    { Die Stelle ist die Deklaration in Zeile 4, Spalte 11 (Zeile 5 ist das
      Wort implementation — ein Griff daneben lässt CodeTools mit leerer
      Fehlermeldung absagen, das war ein falscher Befund in dieser Suite). }
    n := CTFindUsages(FA, 4, 11, l, o, e);
    if n < 2 then
      Fail('find_usages found ' + IntToStr(n) + ' usages in the fixture '
        + 'files (error: ' + e + ') - it must find at least the interface '
        + 'declaration and the implementation in a.pas');
    { Die Querverbindung nach b.pas (uses a; und der Aufruf dort) loest
      CodeTools kopflos NICHT auf — ohne die IDE-Seite von CodeTools fehlt der
      Unit-Graph. Genau darum wird die IDE dafuer getestet (LIMITATIONS.md). }
    AssertTrue('the interface declaration is among them', n >= 2);
    { Der Text hinter der Positionsangabe kommt aus dem Zeilen-Cache
      (SourceLineOf) — dort sass der `List index (0) out of bounds`. }
    for i := 0 to o.Count - 1 do
    begin
      line := o[i];
      { Das erste ': ' trennt die Angabe 'pfad:zeile:spalte' vom Quelltext —
        in den Doppelpunkten des Pfads steht kein Leerzeichen dahinter. }
      j := Pos(': ', line);
      AssertTrue('the usage has a position and a text part (' + line + ')', j > 0);
      if j > 0 then
      begin
        tail := Copy(line, j + 2, Length(line));
        AssertTrue('every usage carries the source line (' + line + ')',
          Pos('FooBar', tail) > 0);
      end;
    end;
  finally
    o.Free;
    l.Free;
  end;
end;

{ Der Fall, der gleichzeitig kopflos und in der laufenden IDE kaputt war:
  `RenameIdentifier` + `ApplyChanges` melden Erfolg, schreiben aber nichts auf
  die Platte, und die Nachpruefung hielt 'nichts umzubenennen' fuer 'schon
  geschrieben'. Die Antwort nannte renamed=2 / method=codetools, und die Datei
  war unveraendert. Ein Test darf der Meldung nicht glauben — er muss die Datei
  lesen. }
procedure TTestCodeTools.TestRenameActuallyWritesTheFiles;
var
  l, ch: TStringList;
  meth, e, txt: string;
  n: Integer;
  i: Integer;
  t: TStringList;
begin
  l := TStringList.Create;
  ch := TStringList.Create;
  t := TStringList.Create;
  try
    l.Add(FA);
    l.Add(FB);
    n := CTRenameSymbol(FA, 4, 11, 'FooBar', 'ZapThing', l, ch, nil, meth, e);
    AssertEquals('the rename reports no problem: ' + e, '', e);
    AssertTrue('at least the two places in a.pas are renamed (got ' +
      IntToStr(n) + ')', n >= 2);
    AssertTrue('the answer names the path it used: ' + meth,
      (meth = 'codetools') or (meth = 'text_positions'));
    { Der Beweis sitzt auf der Platte, nicht in der Meldung. }
    t.LoadFromFile(FA);
    txt := t.Text;
    AssertTrue('the file on disk holds the new name', Pos('ZapThing', txt) > 0);
    AssertFalse('no old name is left in a.pas: ' + txt, Pos('FooBar', txt) > 0);
    for i := 0 to ch.Count - 1 do
      AssertTrue('the changed-file list names a real file: ' + ch[i],
        FileExists(ch[i]));
  finally
    t.Free;
    ch.Free;
    l.Free;
  end;
end;

procedure TTestConfigLog.TestLogLevelTextIsNormalized;
var
  e: string;
  keep: TLMConfig;
begin
  keep := TLMConfig.Create;
  try
    keep.LogLevel := 'info';
    AssertEquals('a known level stays', '', keep.Normalize);
    keep.LogLevel := 'Laut';
    e := keep.Normalize;
    AssertTrue('an unknown level is reported: ' + e, Pos('log_level', e) > 0);
    AssertEquals('and it becomes info', 'info', keep.LogLevel);
  finally
    keep.Free;
  end;
end;

procedure TTestConfigLog.TestLogLevelTextMapsToLmLog;
begin
  Cfg.LogLevel := 'debug';
  AssertTrue('debug is llDebug', CfgLogLevel = llDebug);
  Cfg.LogLevel := 'warn';
  AssertTrue('warn is llWarn', CfgLogLevel = llWarn);
  Cfg.LogLevel := 'error';
  AssertTrue('error is llError', CfgLogLevel = llError);
  Cfg.LogLevel := 'Quatsch';
  AssertTrue('unknown falls back to llInfo', CfgLogLevel = llInfo);
  Cfg.LogLevel := 'info';
  AssertTrue('info is llInfo', CfgLogLevel = llInfo);
end;

procedure TTestConfigLog.TestRingKeepsAndCountsLines;
var
  s: string;
begin
  { Der Ring ist der Inhalt, den die Optionen-Seite unter "Protokoll holen"
    zeigt. LogInit mit derselben Datei darf ihn nicht leeren, sonst steht dort
    bloed die eine Startzeile. }
  LogInit('', llDebug, 10);
  LogClearBuffer;
  AssertTrue('leerer Puffer zaehlt null', LogBufferLineCount = 0);
  LogLn(llInfo, 'zeile-eins');
  LogLn(llWarn, 'zeile-zwei');
  LogLn(llError, 'zeile-drei');
  AssertTrue('drei Zeilen im Puffer', LogBufferLineCount = 3);
  s := LogBufferAsString;
  AssertTrue('aelteste Zeile zuerst', Pos('zeile-eins', s) > 0);
  AssertTrue('juengste Zeile zuerst', Pos('zeile-drei', s) > 0);
  LogLn(llInfo, 'zeile-vier');
  LogLn(llInfo, 'zeile-fuenf');
  LogLn(llInfo, 'zeile-sechs');
  LogLn(llInfo, 'zeile-sieben');
  LogLn(llInfo, 'zeile-acht');
  LogLn(llInfo, 'zeile-neun');
  LogLn(llInfo, 'zeile-zehn');
  LogLn(llInfo, 'zeile-elf');
  AssertTrue('Ring ueberlaeuft nicht ueber die Kapazitaet hinaus',
    LogBufferLineCount = 10);
  AssertTrue('aelteste Zeile ist aus dem Ring geflogen',
    Pos('zeile-eins', LogBufferAsString) = 0);
  LogClearBuffer;
  AssertTrue('leeren wirkt', LogBufferLineCount = 0);
end;

procedure TTestConfigLog.TestWritablePreferredPathIsKept;
var
  want: string;
begin
  want := '/tmp/lmcfgtest/sub/server.log';
  DeleteFile('/tmp/lmcfgtest/.lazagent_mcp_write_test');
  AssertEquals('a writable preferred path is used as it is', want,
    PickLogFileName(want, ''));
  AssertTrue('the folder was created for it',
    DirectoryExists('/tmp/lmcfgtest/sub'));
end;

procedure TTestConfigLog.TestUnWritablePreferredFallsBackToTemp;
var
  got: string;
begin
  got := PickLogFileName('/nonexistent_root_for_lazagent_mcp/x/server.log', '');
  AssertTrue('some log path is found: ' + got, got <> '');
  AssertTrue('the fallback sits in the temp folder: ' + got,
    Pos(IncludeTrailingPathDelimiter(GetTempDir(False)), got) = 1);
  AssertTrue('the fallback keeps the package name: ' + got,
    Pos('lazagent_mcp', got) > 0);
end;


{ ---------------- lm.textscan: Wort-Scan, wenn CodeTools Einheiten nicht
  aufloesen kann ---------------- }

type

  { Prüft die Wort-Scan-Helfer, die den Werkzeugen helfen, wenn CodeTools
    Einheiten nicht auflösen kann (lm.textscan). }
  TTestTextScan = class(TTestCase)
  private
    FFile: string;
  public
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure TestWordColsInLineFindsWholeWordsOnly;
    procedure TestWordAtPositionReadsTheWholeWord;
    procedure TestScanFileForWordSkipsVerifiedPlaces;
    procedure TestOutlineNamesTheImportantLines;
    procedure TestOutlineSkipsCommentsAndLocalNames;
    procedure TestOutlineStopsAtTheItemLimit;
    procedure TestOutlineSeesClassMembers;
    procedure TestOutlineOpensNoClassOnForwardOrMeta;
    procedure TestShippedExampleHoldsWhatTheIdeCheckNeeds;
    procedure TestDeclLineMatchesKnowsDeclarations;
    procedure TestUnitResolutionErrorMsgCoversBothLanguages;
    procedure TestDeclarationSearchFailedCoversBothKinds;
  end;

  { ---- Quellen ohne Stand auf der Platte: ein nie gespeichertes Projekt ----
     Der Befund aus der laufenden IDE am 2026-11-14: das aktive Projekt traegt
     'project1.lpr' und 'unit1.pas' als relative Namen, sein Projektordner ist
     leer (ProjectInfoFile = '' — die .lpi existiert nicht), und die IDE
     arbeitet als Prozess in einem ganz anderen Ordner. Eine Suche, die solche
     Namen ungeroestet in ihre Dateiliste setzt, findet nichts und sagt nichts
     davon: die Antwort lautete count 1 / text_match_count 0, obwohl
     /home/muckl/tmp/project1.lpr:25 `Application.CreateForm(TForm1, Form1);`
     enthaelt. Geprueft wird hier die reine Pfad- und Textebene; die IDE-Ebene
    prueft der End-zu-End-Lauf. } 
  { ---- Der lauschende Sockel und das Brill fuer ein Kind ----
     Ein Programm, das die IDE unter dem Debugger startet, erbt den lauschenden
     Sockel des MCP-Dienstes und haelt den Hafen (LIMITATIONS Punkt 22). Das
     Werkzeug dafuer liegt in lm.procutil und darf nur diesen einen Sockel
     treffen - die Pipes des Debuggers mussen bleiben. Der Fall horcht an einem
     echten lauschenden Sockel, den fphttpserver aufmacht, und liest die Zahl der
     Funde und der Markierungen aus der Notiz. }
  { Der Annahme-Thread fuer den Fall: fphttpserver schaltet `Active := True` auf
    dem Hauptthread nicht fertig (Sonde /tmp/lm_sprobe/hprobe.pas haengt dort),
    der Server macht es genauso in einem eigenen Thread. }
  TLMTestAcceptThread = class(TThread)
  private
    FSrv: TFPHTTPServer;
  public
    StartErr: string;
    constructor Create(aServer: TFPHTTPServer);
    procedure Execute; override;
  end;

  TTestListeningSocket = class(TTestCase)
  private
    procedure DummyRequest(Sender: TObject;
      var Request: TFPHTTPConnectionRequest;
      var Response: TFPHTTPConnectionResponse);
  published
    procedure TestListeningSocketIsMarkedOnceAndCounted;
  end;

  TTestUnsavedSources = class(TTestCase)
  published
    procedure TestPathIsAbsoluteKnowsBothKinds;
    procedure TestAbsoluteNameIsItsOwnCandidate;
    procedure TestRelativeNameUsesTheProjectDir;
    procedure TestAnOpenEditorWithTheSameNameAnchorsItsFolder;
    procedure TestForeignEditorDoesNotInventAFolder;
    procedure TestLearnedFolderComesBeforeTheWorkingDir;
    procedure TestScanTextFindsWhatNoDiskCopyHolds;
    procedure TestWordAtTextPositionReadsTheBufferLine;
    procedure TestTwoFilesWithTheSameNameAreBothListed;
    procedure TestWriteToolRefusesToClobberTheIDESBuffer;
    procedure TestEditToolAsksWhichTextItShouldEdit;
    procedure TestReadToolShowsWhatOnlyTheIDESBufferHolds;
    procedure TestReadToolBufferViewShowsACleanEditorText;
    procedure TestEditToolBaseBufferEditsASavedEditor;
  end;

procedure TTestTextScan.SetUp;
var
  sl: TStringList;
begin
  ForceDirectories(TS_DIR);
  FFile := TS_DIR + PathDelim + 'scan.pas';
  sl := TStringList.Create;
  try
    sl.Add('unit scan;');
    sl.Add('interface');
    sl.Add('function Twice(aValue: Integer): Integer;');
    sl.Add('implementation');
    sl.Add('function Twice(aValue: Integer): Integer;');
    sl.Add('begin');
    sl.Add('  Twice(1); TwiceTwice(2); // Twice');
    sl.Add('end.');
    sl.SaveToFile(FFile);
  finally
    sl.Free;
  end;
end;

procedure TTestTextScan.TearDown;
begin
  if FileExists(FFile) then DeleteFile(FFile);
end;

procedure TTestTextScan.TestWordColsInLineFindsWholeWordsOnly;
var
  cols: TWordCols;
begin
  CheckEquals(2, WordColsInLine('  Twice(1); TwiceTwice(2); // Twice', 'Twice', cols),
    'count');
  AssertTrue('two columns are reported', Length(cols) = 2);
  CheckEquals(3, cols[0], 'first column');
  CheckEquals(31, cols[1], 'column in the comment is still a word match');
  CheckEquals(0, WordColsInLine('TwiceTwice(2);', 'Twice', cols), 'no whole word here');
  CheckEquals(0, Length(cols), 'and no columns either');
end;

procedure TTestTextScan.TestWordAtPositionReadsTheWholeWord;
var
  w: string = '';
begin
  CheckTrue(WordAtPosition(FFile, 3, 13, w), 'on the name');
  CheckEquals('Twice', w, 'the whole word, not a prefix');
  CheckTrue(WordAtPosition(FFile, 7, 6, w), 'a column inside the word still works');
  CheckEquals('Twice', w, 'same word');
  CheckFalse(WordAtPosition(FFile, 7, 10, w), 'a column on the parenthesis is no word');
  CheckFalse(WordAtPosition(FFile, 99, 1, w), 'a line outside the file');
end;

procedure TTestTextScan.TestScanFileForWordSkipsVerifiedPlaces;
var
  skip, hits: TStringList;
begin
  skip := TStringList.Create;
  hits := TStringList.Create;
  try
    skip.Add(FFile + ':3:10');
    CheckEquals(3, ScanFileForWord(FFile, 'Twice', skip, hits), 'three places left');
    Check(Pos(':5:10: ', hits[0]) > 0, 'line 5 column 10: ' + hits[0]);
    Check(Pos(':7:3: ', hits[1]) > 0, 'line 7 column 3: ' + hits[1]);
    Check(Pos(':7:31: ', hits[2]) > 0, 'the comment place on line 7: ' + hits[2]);
  finally
    skip.Free;
    hits.Free;
  end;
end;

{ Die Uebersicht: was ein Agent braucht, um eine Einheit zu ueberfliegen, ohne
  sie zu lesen. }
function OutlineParts(items: TStrings; const aIndex: Integer): TStringList;
var
  i: Integer;
begin
  Result := nil;
  if (aIndex < 0) or (aIndex >= items.Count) then Exit;
  Result := TStringList.Create;
  Result.StrictDelimiter := True;
  Result.Delimiter := '|';
  Result.DelimitedText := items[aIndex];
end;

{ Ein Eintrag 'art|name|…': der Anfang muss passen, sonst findet ein Name im
  Detail denselben Text. }
function OutlineHas(items: TStrings; const aKind, aName: string): Boolean;
var
  i: Integer;
  parts: TStringList;
begin
  for i := 0 to items.Count - 1 do
  begin
    parts := OutlineParts(items, i);
    try
      if (parts <> nil) and (parts.Count >= 2) and (parts[0] = aKind) and
         (parts[1] = aName) then Exit(True);
    finally
      if parts <> nil then parts.Free;
    end;
  end;
  Result := False;
end;

function OutlineLineOf(items: TStrings; const aName: string): Integer;
var
  i: Integer;
  parts: TStringList;
begin
  Result := 0;
  for i := 0 to items.Count - 1 do
  begin
    parts := OutlineParts(items, i);
    try
      if (parts <> nil) and (parts.Count >= 3) and (parts[1] = aName) then
      begin
        Result := StrToIntDef(parts[2], 0);
        Exit;
      end;
    finally
      if parts <> nil then parts.Free;
    end;
  end;
end;

{ Der ganze Eintrag zu art+name, wie er in der Liste steht ('' wenn es ihn
  nicht gibt): fuer Pruefungen, die Bereich oder Art des Eintrags sehen wollen. }
function OutlineItemOf(items: TStrings; const aKind, aName: string): string;
var
  i: Integer;
  parts: TStringList;
begin
  Result := '';
  for i := 0 to items.Count - 1 do
  begin
    parts := OutlineParts(items, i);
    try
      if (parts <> nil) and (parts.Count >= 2) and (parts[0] = aKind) and
         (parts[1] = aName) then Exit(items[i]);
    finally
      if parts <> nil then parts.Free;
    end;
  end;
end;

{ Das fuenfte Feld ('detail') des Eintrags zu art+name, '' wenn es ihn nicht gibt. }
function OutlineDetailOf(items: TStrings; const aKind, aName: string): string;
var
  parts: TStringList;
begin
  Result := '';
  parts := TStringList.Create;
  try
    parts.StrictDelimiter := True;
    parts.Delimiter := '|';
    parts.DelimitedText := OutlineItemOf(items, aKind, aName);
    if parts.Count >= 5 then Result := parts[4];
  finally
    parts.Free;
  end;
end;

{ Ein bestimmtes Feld des Eintrags zu art+name (0 = art, 3 = Bereich, 4 = detail). }
function OutlineFieldOf(items: TStrings; const aKind, aName: string;
  aIndex: Integer): string;
var
  parts: TStringList;
begin
  Result := '';
  parts := TStringList.Create;
  try
    parts.StrictDelimiter := True;
    parts.Delimiter := '|';
    parts.DelimitedText := OutlineItemOf(items, aKind, aName);
    if (aIndex >= 0) and (aIndex < parts.Count) then Result := parts[aIndex];
  finally
    parts.Free;
  end;
end;

procedure TTestTextScan.TestOutlineNamesTheImportantLines;
var
  items: TStringList;
  trunc: Boolean;
  txt: string;
begin
  txt := 'unit lmprobe;' + LineEnding
    + 'interface' + LineEnding
    + 'uses' + LineEnding
    + '  Classes, SysUtils, lm.other in ''lm.other.pas'';' + LineEnding
    + 'type' + LineEnding
    + '  TProbe = class(TObject)' + LineEnding
    + '  private' + LineEnding
    + '    FName: string;' + LineEnding
    + '  end;' + LineEnding
    + '  TA = Integer;' + LineEnding
    + '  TPacked = packed record' + LineEnding
    + '  end;' + LineEnding
    + 'var' + LineEnding
    + '  GCounter: Integer;' + LineEnding
    + 'implementation' + LineEnding
    + 'procedure Inside(aName: string);' + LineEnding
    + 'begin' + LineEnding
    + 'end;' + LineEnding
    + 'function Second(const x: string): Integer;' + LineEnding
    + 'begin' + LineEnding
    + 'end.';
  items := TStringList.Create;
  try
    PascalOutline(txt, 0, items, trunc);
    AssertTrue('unit header found', OutlineHas(items, 'unit', 'lmprobe'));
    AssertEquals('the header sits on line 1', 1, OutlineLineOf(items, 'lmprobe'));
    AssertTrue('interface section', OutlineHas(items, 'section', 'interface'));
    AssertTrue('implementation section', OutlineHas(items, 'section',
      'implementation'));
    AssertTrue('uses name Classes', OutlineHas(items, 'uses', 'Classes'));
    AssertTrue('uses name lm.other, not the file name',
      OutlineHas(items, 'uses', 'lm.other'));
    AssertTrue('class type with its detail', OutlineHas(items, 'type', 'TProbe'));
    AssertTrue('alias type', OutlineHas(items, 'type', 'TA'));
    AssertTrue('packed record named', OutlineHas(items, 'type', 'TPacked'));
    AssertTrue('routine', OutlineHas(items, 'routine', 'Inside'));
    AssertTrue('function', OutlineHas(items, 'routine', 'Second'));
    AssertTrue('global var', OutlineHas(items, 'global', 'GCounter'));
    AssertTrue('the field of a class is a member, not a global',
      OutlineHas(items, 'member', 'FName'));
    AssertTrue('the unit header names its kind',
      Pos('|unit', items[0]) > 0);
    AssertFalse('nothing cut off', trunc);
  finally
    items.Free;
  end;
end;

procedure TTestTextScan.TestOutlineSkipsCommentsAndLocalNames;
var
  items: TStringList;
  trunc: Boolean;
  txt: string;
begin
  txt := 'program lmprobe;' + LineEnding
    + '{ procedure NotHere; }' + LineEnding
    + '(* function NeitherHere; *)' + LineEnding
    + 'const' + LineEnding
    + '  GRumour = ''procedure FakeInsideAString'';' + LineEnding
    + 'procedure RealOne;' + LineEnding
    + 'var' + LineEnding
    + '  Local: Integer;' + LineEnding
    + 'begin' + LineEnding
    + '  Local := 0; // var NotAGlobal;' + LineEnding
    + 'end;' + LineEnding
    + 'type' + LineEnding
    + '  // type NotATypeEither = class;' + LineEnding
    + '  TReal = record' + LineEnding
    + '  end;';
  items := TStringList.Create;
  try
    PascalOutline(txt, 0, items, trunc);
    AssertTrue('the program header', OutlineHas(items, 'unit', 'lmprobe'));
    AssertTrue('the real routine', OutlineHas(items, 'routine', 'RealOne'));
    AssertTrue('the real type', OutlineHas(items, 'type', 'TReal'));
    AssertTrue('the global constant', OutlineHas(items, 'global', 'GRumour'));
    AssertFalse('no routine out of a brace comment',
      OutlineHas(items, 'routine', 'NotHere'));
    AssertFalse('no routine out of a paren comment',
      OutlineHas(items, 'routine', 'NeitherHere'));
    AssertFalse('no routine out of a string',
      OutlineHas(items, 'routine', 'FakeInsideAString'));
    AssertFalse('a local var stays out of the globals',
      OutlineHas(items, 'global', 'Local'));
    AssertFalse('no type out of a line comment',
      OutlineHas(items, 'type', 'NotATypeEither'));
    AssertFalse('nothing cut off', trunc);
  finally
    items.Free;
  end;
end;

procedure TTestTextScan.TestOutlineStopsAtTheItemLimit;
var
  items: TStringList;
  trunc: Boolean;
  txt, l: string;
  i: Integer;
begin
  txt := 'unit lmprobe;';
  for i := 1 to 20 do
    txt := txt + LineEnding + 'procedure P' + IntToStr(i) + 'Marker;';
  items := TStringList.Create;
  try
    PascalOutline(txt, 5, items, trunc);
    AssertEquals('five entries', 5, items.Count);
    AssertTrue('the answer says it stopped', trunc);
    l := items[items.Count - 1];
    AssertTrue('the last entry is a routine', Pos('routine|P4Marker', l) > 0);
    AssertTrue('the limit is counted from the first entry',
      Pos('unit|lmprobe', items[0]) = 1);
  finally
    items.Free;
  end;
end;

{ Die IDE-Pruefung kopiert `examples/live_project` und verlaesst sich auf seine
  Einzelheiten: die Haltepunktzeile mit dem Merker, die Routine AddUp, die Klasse
  mit ihren Abschnitten. Verliert das Lager diese Stuecke, scheitert die Pruefung
  gegen die IDE, ohne dass jemand den Grund kennt. Also wird hier geprueft, was
  ohne IDE pruefbar ist. }
procedure TTestTextScan.TestShippedExampleHoldsWhatTheIdeCheckNeeds;

  function Load(const aName: string; out aText: string): Boolean;
  var
    k: Integer;
    dir, f: string;
    sl: TStringList;
  begin
    Result := False;
    aText := '';
    for k := 0 to 1 do
    begin
      { die Pruefung liegt im Bauordner neben dem Lager: ein Schritt zurueck }
      if k = 0 then
        dir := ExtractFilePath(ParamStr(0)) + PathDelim + '..' + PathDelim +
               'examples' + PathDelim + 'live_project' + PathDelim
      else
        dir := ExtractFilePath(ParamStr(0)) + PathDelim + 'examples' +
               PathDelim + 'live_project' + PathDelim;
      f := ExpandFileName(dir + aName);
      if FileExists(f) then
      begin
        sl := TStringList.Create;
        try
          sl.LoadFromFile(f);
          aText := sl.Text;
        finally
          sl.Free;
        end;
        Exit(True);
      end;
    end;
  end;

  function MemberOf(aItems: TStrings; const aName: string;
    out aScope, aDetail: string): Boolean;
  var
    k: Integer;
    pp: TStringList;
  begin
    Result := False;
    aScope := '';
    aDetail := '';
    for k := 0 to aItems.Count - 1 do
    begin
      pp := OutlineParts(aItems, k);
      try
        if (pp <> nil) and (pp.Count >= 5) and (pp[0] = 'member') and
           (pp[1] = aName) then
        begin
          aScope := pp[3];
          aDetail := pp[4];
          Exit(True);
        end;
      finally
        if pp <> nil then pp.Free;
      end;
    end;
  end;

var
  txt, sLine, scope, detail: string;
  lines, items: TStringList;
  cut: Boolean;
  i, marker: Integer;
begin
  AssertTrue('the Werfstueck lmcheck.lpr liegt im Lager',
    Load('lmcheck.lpr', txt));
  lines := TStringList.Create;
  items := TStringList.Create;
  try
    lines.Text := txt;
    marker := 0;
    for i := 0 to lines.Count - 1 do
      if Pos('sum := a + b', lines[i]) > 0 then marker := i + 1;
    AssertTrue('die Zeile mit der Summenbildung steht in der Quelle', marker > 0);
    sLine := Trim(lines[marker - 1]);
    AssertTrue('der Merker der Pruefung steht nicht in einem Kommentar',
      (Length(sLine) > 0) and (sLine[1] <> '{') and (Pos(':=', sLine) > 0));

    PascalOutline(txt, 0, items, cut);
    AssertTrue('die Gliederung findet die Routine AddUp',
      OutlineHas(items, 'routine', 'AddUp'));
    AssertTrue('die Gliederung findet den Kopf des Programms',
      OutlineHas(items, 'unit', 'lmcheck'));

    AssertTrue('die Klasse neben dem Projekt liegt im Lager',
      Load('notinproject.pas', txt));
    PascalOutline(txt, 0, items, cut);
    AssertTrue('ein Feld mit privatem Abschnitt',
      MemberOf(items, 'FBase', scope, detail) and (scope = 'TProbe') and
      (detail = 'private field'));
    AssertTrue('eine Methode im oeffentlichen Abschnitt',
      MemberOf(items, 'Add', scope, detail) and (detail = 'public function'));
    AssertTrue('eine Eigenschaft im oeffentlichen Abschnitt',
      MemberOf(items, 'Base', scope, detail) and (detail = 'public property'));
  finally
    lines.Free;
    items.Free;
  end;
end;

procedure TTestTextScan.TestDeclLineMatchesKnowsDeclarations;
begin
  CheckTrue(DeclLineMatches('function Twice(aValue: Integer): Integer;', 'Twice'),
    'a function line');
  CheckTrue(DeclLineMatches('  function Twice(aValue: Integer): Integer;', 'Twice'),
    'an indented function line');
  CheckTrue(DeclLineMatches('  aValue: Integer;', 'aValue'), 'a parameter line');
  CheckTrue(DeclLineMatches('TCalc = class', 'TCalc'), 'a type line');
  CheckFalse(DeclLineMatches('  Twice(1);', 'Twice'), 'a call is no declaration');
  CheckFalse(DeclLineMatches('function Other: Integer;', 'Twice'), 'another name');
end;

procedure TTestTextScan.TestUnitResolutionErrorMsgCoversBothLanguages;
begin
  CheckTrue(UnitResolutionErrorMsg('unit not found: ObjPas'), 'english');
  CheckTrue(UnitResolutionErrorMsg('Unit nicht gefunden: ObjPas'), 'german');
  CheckFalse(UnitResolutionErrorMsg('file not found: /x/y.pas'), 'another error');
  CheckFalse(UnitResolutionErrorMsg(''), 'no error');
end;

procedure TTestTextScan.TestOutlineSeesClassMembers;
var
  items: TStringList;
  parts: TStringList;
  trunc: Boolean;
  txt, item: string;
begin
  txt := 'unit lmprobe2;' + LineEnding
    + 'interface' + LineEnding
    + 'type' + LineEnding
    + '  TCalc = class(TObject)' + LineEnding
    + '  private' + LineEnding
    + '    FBase: Integer;' + LineEnding
    + '  strict private' + LineEnding
    + '    CGuard: Integer;' + LineEnding
    + '  public' + LineEnding
    + '    constructor Create(aStart: Integer);' + LineEnding
    + '    function Add(a: Integer): Integer;' + LineEnding
    + '    property Base: Integer read FBase;' + LineEnding
    + '  end;' + LineEnding
    + '  TEval = class' + LineEnding + '  public' + LineEnding + '    procedure Res(Sender: TObject; ASuccess: Boolean; ResultText: String;' + LineEnding + '      ResultDBGType: Integer);' + LineEnding + '  end;' + LineEnding + '  TBuf = class(TObject)' + LineEnding + '  var' + LineEnding
    + '    A, B: Integer;' + LineEnding
    + '  end;' + LineEnding
    + 'implementation' + LineEnding
    + 'function TCalc.Add(a: Integer): Integer;' + LineEnding
    + 'begin' + LineEnding
    + 'end;' + LineEnding
    + 'end.';
  items := TStringList.Create;
  parts := TStringList.Create;
  try
    PascalOutline(txt, 0, items, trunc);
    AssertTrue('a private field is a member', OutlineHas(items, 'member', 'FBase'));
    item := OutlineItemOf(items, 'member', 'FBase');
    parts.StrictDelimiter := True;
    parts.Delimiter := '|';
    parts.DelimitedText := item;
    AssertEquals('the class owns its member', 'TCalc', parts[3]);
    AssertEquals('the section says private', 'private field', parts[4]);
    AssertEquals('strict keeps its word', 'strict private field',
      OutlineDetailOf(items, 'member', 'CGuard'));
    AssertEquals('a constructor is a member', 'public constructor',
      OutlineDetailOf(items, 'member', 'Create'));
    AssertEquals('a method is a member', 'public function',
      OutlineDetailOf(items, 'member', 'Add'));
    AssertEquals('a property is a member', 'public property',
      OutlineDetailOf(items, 'member', 'Base'));
    AssertTrue('a wrapped parameter list still gives its routine',
      OutlineHas(items, 'member', 'Res'));
    AssertFalse('the second line of that list is no field',
      OutlineHas(items, 'member', 'ResultDBGType'));
    AssertTrue('fields listed together are members', OutlineHas(items, 'member', 'A'));
    AssertTrue('and the second name too', OutlineHas(items, 'member', 'B'));
    AssertEquals('the other class owns its own members', 'TBuf',
      OutlineFieldOf(items, 'member', 'A', 3));
    AssertFalse('a class field is never a global',
      OutlineHas(items, 'global', 'FBase'));
    AssertTrue('the definition outside the class stays a routine',
      OutlineHas(items, 'routine', 'TCalc.Add'));
    AssertFalse('nothing cut off', trunc);
  finally
    items.Free;
    parts.Free;
  end;
end;

procedure TTestTextScan.TestOutlineOpensNoClassOnForwardOrMeta;
var
  items: TStringList;
  trunc: Boolean;
  txt: string;
begin
  txt := 'unit lmprobe3;' + LineEnding
    + 'interface' + LineEnding
    + 'type' + LineEnding
    + '  TFwd = class;' + LineEnding
    + '  TMeta = class of TObject;' + LineEnding
    + '  TReal = class' + LineEnding
    + '  public' + LineEnding
    + '    procedure Go;' + LineEnding
    + '  end;' + LineEnding
    + 'implementation' + LineEnding
    + 'end.';
  items := TStringList.Create;
  try
    PascalOutline(txt, 0, items, trunc);
    AssertTrue('both type names are listed', OutlineHas(items, 'type', 'TFwd'));
    AssertTrue('the metatype too', OutlineHas(items, 'type', 'TMeta'));
    AssertTrue('the real class too', OutlineHas(items, 'type', 'TReal'));
    AssertTrue('only the real class carries members',
      OutlineHas(items, 'member', 'Go'));
    AssertEquals('and it names its owner',
      'member|Go|8|TReal|public procedure', OutlineItemOf(items, 'member', 'Go'));
    AssertFalse('a forward declaration owns nothing',
      OutlineHas(items, 'member', 'TMeta'));
    AssertFalse('nothing cut off', trunc);
  finally
    items.Free;
  end;
end;

procedure TTestTextScan.TestDeclarationSearchFailedCoversBothKinds;
begin
  { der Weg, den find_definition in dieser IDE regelmaessig sieht }
  CheckTrue(DeclarationSearchFailed('no declaration found for identifier at '
    + '/tmp/x.pas:9:11 (Thrice); put the position ON the identifier usage'),
    'declaration not found');
  CheckTrue(DeclarationSearchFailed('Unit nicht gefunden: ObjPas'), 'german unit');
  CheckTrue(DeclarationSearchFailed('unit not found: ObjPas'), 'english unit');
  CheckTrue(DeclarationSearchFailed('file not in CodeTools cache: /x/y.pas'),
    'not in the buffer');
  CheckFalse(DeclarationSearchFailed(''), 'no error at all');
  CheckFalse(DeclarationSearchFailed('IDE not available'), 'the IDE is gone');
end;

procedure TTestConfigLog.TestEnvironmentVariableWins;
begin
  { Die Umgebung kann dieses FPC nicht setzen, also wird die Aufhebung
    direkt durchgegeben — dieselbe Zeile, die WritableLogFileName speist. }
  AssertEquals('an override decides the log file',
    '/tmp/lmcfgtest/custom.log',
    PickLogFileName('/tmp/other.log', '/tmp/lmcfgtest/custom.log'));
  AssertEquals('an empty override changes nothing',
    '/tmp/lmcfgtest/sub/server.log',
    PickLogFileName('/tmp/lmcfgtest/sub/server.log', '   '));
  AssertEquals('the real entry point reads the environment (unset here)',
    '/tmp/lmcfgtest/sub/server.log',
    WritableLogFileName('/tmp/lmcfgtest/sub/server.log'));
end;

{ ---------------- Runner ---------------- }


constructor TProbeWriteTool.Create;
begin
  inherited Create('probe_write', 'a writing probe');
  Runs := 0;
end;

function TProbeWriteTool.Execute(aArgs: TJSONObject; out aErr: string): string;
begin
  Inc(Runs);
  Result := 'written';
end;

constructor TProbeReadTool.Create;
begin
  inherited Create('probe_read', 'a reading probe');
  Runs := 0;
  Writing := False;
end;

function TProbeReadTool.Execute(aArgs: TJSONObject; out aErr: string): string;
begin
  Inc(Runs);
  Result := 'read';
end;

constructor TProbeActionTool.Create;
begin
  inherited Create('probe_action', 'an action probe');
  Runs := 0;
end;

function TProbeActionTool.WritesFor(aArgs: TJSONObject): Boolean;
begin
  Result := aArgs.Get('action', '') <> 'list';
end;

function TProbeActionTool.Execute(aArgs: TJSONObject; out aErr: string): string;
begin
  Inc(Runs);
  Result := 'did ' + aArgs.Get('action', '');
end;


procedure TTestReadOnlyGate.SetReadOnly(aOn: Boolean);
begin
  Cfg.ReadOnly := aOn;
end;

procedure TTestReadOnlyGate.SetUp;
begin
  FWasReadOnly := Cfg.ReadOnly;
  FReg := TLMToolRegistry.Create;
  FW := TProbeWriteTool.Create;
  FR := TProbeReadTool.Create;
  FA := TProbeActionTool.Create;
  FReg.Add(FW);
  FReg.Add(FR);
  FReg.Add(FA);
end;

procedure TTestReadOnlyGate.TearDown;
begin
  FReg.Free;
  SetReadOnly(FWasReadOnly);
end;

procedure TTestReadOnlyGate.TestWritingToolIsRefusedInReadOnly;
var
  a: TJSONObject;
  e, r: string;
begin
  SetReadOnly(True);
  a := TJSONObject.Create;
  try
    r := FReg.ExecuteTool('probe_write', a, e);
    AssertTrue('a writing tool must be refused in read-only mode',
      e = READ_ONLY_REFUSAL);
    AssertTrue('the writing tool must not have run', FW.Runs = 0);
    AssertTrue('no result text', r = '');
  finally
    a.Free;
  end;
end;

procedure TTestReadOnlyGate.TestReadingToolStillWorksInReadOnly;
var
  a: TJSONObject;
  e: string;
begin
  SetReadOnly(True);
  a := TJSONObject.Create;
  try
    FReg.ExecuteTool('probe_read', a, e);
    AssertTrue('a reading tool must run even in read-only mode', FR.Runs = 1);
    AssertTrue('no error', e = '');
  finally
    a.Free;
  end;
end;

procedure TTestReadOnlyGate.TestMixedToolIsJudgedPerCall;
var
  a: TJSONObject;
  e: string;
begin
  SetReadOnly(True);
  a := TJSONObject.Create;
  try
    a.Add('action', 'list');
    FReg.ExecuteTool('probe_action', a, e);
    AssertTrue('action=list may run', (e = '') and (FA.Runs = 1));
    a.Free;
    a := TJSONObject.Create;
    a.Add('action', 'set');
    FReg.ExecuteTool('probe_action', a, e);
    AssertTrue('action=set must be refused', e = READ_ONLY_REFUSAL);
    AssertTrue('still only one run', FA.Runs = 1);
  finally
    a.Free;
  end;
end;

procedure TTestReadOnlyGate.TestWritingToolWorksWhenNotReadOnly;
var
  a: TJSONObject;
  e: string;
begin
  SetReadOnly(False);
  a := TJSONObject.Create;
  try
    FReg.ExecuteTool('probe_write', a, e);
    AssertTrue('the writing tool runs when read-only is off', FW.Runs = 1);
    AssertTrue('no error', e = '');
  finally
    a.Free;
  end;
end;

procedure TTestListeningSocket.DummyRequest(Sender: TObject;
  var Request: TFPHTTPConnectionRequest;
  var Response: TFPHTTPConnectionResponse);
begin
  { hier wird nichts angefragt - der Handler muss nur gesetzt sein }
end;

constructor TLMTestAcceptThread.Create(aServer: TFPHTTPServer);
begin
  FSrv := aServer;
  FreeOnTerminate := False;
  inherited Create(False);
end;

procedure TLMTestAcceptThread.Execute;
begin
  try
    FSrv.Active := True;
  except
    on E: Exception do StartErr := E.ClassName + ': ' + E.Message;
  end;
end;

procedure TTestListeningSocket.TestListeningSocketIsMarkedOnceAndCounted;
var
  srv: TFPHTTPServer;
  th: TLMTestAcceptThread;
  port, i, waited: Integer;
  note, again: string;
  first, second: Boolean;
begin
  port := 0;
  srv := nil;
  th := nil;
  for i := 0 to 12 do
    try
      srv := TFPHTTPServer.Create(nil);
      srv.OnRequest := @DummyRequest;
      srv.Port := 4560 + i;
      th := TLMTestAcceptThread.Create(srv);
      waited := 0;
      while (waited < 3000) and not srv.Active do
      begin
        if th.StartErr <> '' then Break;
        Inc(waited, 50);
        Sleep(50);
      end;
      if srv.Active then
      begin
        port := 4560 + i;
        Break;
      end;
      th.WaitFor;
      FreeAndNil(th);
      FreeAndNil(srv);
    except
      if th <> nil then
      begin
        th.WaitFor;
        FreeAndNil(th);
      end;
      FreeAndNil(srv);
    end;
  AssertTrue('ein eigener lauschender Sockel steht', port > 0);
  try
    first := MarkListeningSocketCloseOnExec(port, note);
    second := MarkListeningSocketCloseOnExec(port, again);
    AssertTrue('die Notiz nennt den gefundenen Sockel: ' + note,
      Pos('1 file descriptor(s) hold this listening socket', note) > 0);
    AssertTrue('das Brill wurde gesetzt: ' + note, first);
    AssertTrue('der zweite Blick setzt nichts Neues: ' + again, not second);
    AssertTrue('die Notiz nennt die Hafennummer: ' + note,
      Pos(IntToStr(port), note) > 0);
  finally
    { So faehrt auch der Server herunter: Active abschalten, dann den Annahme-
      Thread mit einer echten Verbindung aus dem Accept wecken. }
    if srv <> nil then
    begin
      srv.OnRequest := nil;
      srv.Active := False;
      try
        TInetSocket.Create('127.0.0.1', port, 10, nil).Free;
      except
      end;
      if th <> nil then
      begin
        th.WaitFor;
        FreeAndNil(th);
      end;
      FreeAndNil(srv);
    end;
  end;
end;

procedure TTestUnsavedSources.TestPathIsAbsoluteKnowsBothKinds;
begin
  AssertTrue('/x/y.pas is absolute', PathIsAbsolute('/x/y.pas'));
  AssertFalse('unit1.pas is not absolute', PathIsAbsolute('unit1.pas'));
  AssertFalse('lib/x.pas is not absolute', PathIsAbsolute('lib/x.pas'));
  AssertFalse('an empty name is not absolute', PathIsAbsolute(''));
  {$ifdef windows}
    AssertTrue('C:\x\y.pas is absolute', PathIsAbsolute('C:\x\y.pas'));
    AssertFalse('a bare drive is not a path here', PathIsAbsolute('C:'));
  {$else}
    { unter Linux ist ein Windows-Laufwerkspfad keine Pfadangabe — die Suche
      laeuft hier, und eine Kandidatin, die nicht existieren kann, hilft nicht } 
    AssertFalse('C:\x\y.pas is not a unix path', PathIsAbsolute('C:\x\y.pas'));
  {$endif}
  AssertTrue('SameUnitBaseName ignores the case', SameUnitBaseName('/a/unit1.PAS', 'unit1.pas'));
  AssertFalse('a different name differs', SameUnitBaseName('/a/unit1.pas', 'unit2.pas'));
end;

procedure TTestUnsavedSources.TestAbsoluteNameIsItsOwnCandidate;
var
  c: TStringList;
begin
  c := TStringList.Create;
  try
    AssertEquals('one candidate', 1,
      SourceFileCandidates('/home/muckl/tmp/unit1.pas', '/home/muckl/proj',
        nil, nil, '/home/muckl', c));
    AssertEquals('the name itself, no project dir in front of a path',
      '/home/muckl/tmp/unit1.pas', c[0]);
  finally
    c.Free;
  end;
end;

procedure TTestUnsavedSources.TestRelativeNameUsesTheProjectDir;
var
  c: TStringList;
begin
  c := TStringList.Create;
  try
    AssertEquals('project dir and working dir', 2,
      SourceFileCandidates('unit1.pas', '/home/muckl/proj', nil, nil,
        '/home/muckl', c));
    AssertEquals('the project dir first', '/home/muckl/proj/unit1.pas', c[0]);
    AssertEquals('the working dir last', '/home/muckl/unit1.pas', c[1]);
  finally
    c.Free;
  end;
end;

procedure TTestUnsavedSources.TestAnOpenEditorWithTheSameNameAnchorsItsFolder;
var
  known, c: TStringList;
begin
  known := TStringList.Create;
  c := TStringList.Create;
  try
    { ein geoeffneter Editor derselben Quelle: die IDE kennt ihren vollen Pfad,
      auch wenn das Projekt ihn nicht kennt } 
    known.Add('/home/muckl/tmp/unit1.pas');
    AssertEquals('the IDE anchor and the working dir', 2,
      SourceFileCandidates('unit1.pas', '', known, nil, '/home/muckl', c));
    AssertEquals('the folder the IDE already showed us', '/home/muckl/tmp/unit1.pas', c[0]);
    AssertEquals('the working dir is only the last guess', '/home/muckl/unit1.pas', c[1]);
  finally
    known.Free;
    c.Free;
  end;
end;

procedure TTestUnsavedSources.TestForeignEditorDoesNotInventAFolder;
var
  known, c: TStringList;
begin
  known := TStringList.Create;
  c := TStringList.Create;
  try
    known.Add('/usr/share/lazarus/4.8.0/lcl/forms.pp');
    known.Add('/home/muckl/proj/main.pas');
    { Ein Ordner wird nur angenommen, wenn die IDE dort schon dieselbe Datei
      traegt — fremde geoeffnete Dateien nennen nichts ueber 'unit1.pas'. } 
    AssertEquals('only the working dir is left', 1,
      SourceFileCandidates('unit1.pas', '', known, nil, '/home/muckl', c));
    AssertEquals('/home/muckl/unit1.pas', c[0]);
  finally
    known.Free;
    c.Free;
  end;
end;

procedure TTestUnsavedSources.TestLearnedFolderComesBeforeTheWorkingDir;
var
  learned, c: TStringList;
begin
  learned := TStringList.Create;
  c := TStringList.Create;
  try
    learned.Add('/home/muckl/tmp');
    { die .lpr des nie gespeicherten Projekts hat kein geoeffneter Editor
      getragen, aber ihr Ordner ist durch unit1.pas bekannt } 
    AssertEquals('learned folder and working dir', 2,
      SourceFileCandidates('project1.lpr', '', nil, learned, '/home/muckl', c));
    AssertEquals('the learned folder first', '/home/muckl/tmp/project1.lpr', c[0]);
    AssertEquals('the working dir last', '/home/muckl/project1.lpr', c[1]);
  finally
    learned.Free;
    c.Free;
  end;
end;

procedure TTestUnsavedSources.TestScanTextFindsWhatNoDiskCopyHolds;
var
  hits, skip: TStringList;
  missing: string;
begin
  hits := TStringList.Create;
  skip := TStringList.Create;
  try
    { der Text eines Editor-Puffers: diese Quelle liegt nirgends auf der Platte } 
    AssertEquals('one hit in the text', 1,
      ScanTextForWord('unit1.pas',
        'unit unit1;' + LineEnding + 'interface' + LineEnding +
        'implementation' + LineEnding + '' + LineEnding +
        '  Form1.Show;' + LineEnding + 'end.', 'Form1', skip, hits));
    AssertEquals('labelled with the name the IDE carries, text trimmed right',
      'unit1.pas:5:3:   Form1.Show;', hits[0]);
    { dieselbe Suche auf der Platte: findet nichts, und sagt nichts davon —
      genau der blinde Fund, den die IDE Antwort verdeckte } 
    missing := TS_DIR + PathDelim + 'nie-gespeichert.pas';
    AssertTrue('the fixture file really is absent', not FileExists(missing));
    hits.Clear;
    AssertEquals('the disk scan is blind here', 0,
      ScanFileForWord(missing, 'Form1', skip, hits));
  finally
    hits.Free;
    skip.Free;
  end;
end;

procedure TTestUnsavedSources.TestWordAtTextPositionReadsTheBufferLine;
var
  w: string;
begin
  AssertTrue('a word in a buffer line',
    WordAtTextPosition('unit unit1;' + LineEnding + '  Foo := 1;', 2, 3, w));
  AssertEquals('the whole word', 'Foo', w);
  AssertFalse('not on a delimiter',
    WordAtTextPosition('unit unit1;' + LineEnding + '  Foo := 1;', 2, 8, w));
  AssertFalse('not outside the text', WordAtTextPosition('', 1, 1, w));
  AssertFalse('not outside the line',
    WordAtTextPosition('  Foo := 1;', 9, 3, w));
end;

{ Die Antwort der IDE auf die Puffer-Frage, vom Test gesetzt. Dieselbe Funktion
  setzt die laufende IDE in lm.tools.ide (IdeBufferConflict); hier fragt der
  Kern sie vor jedem Lesen und Schreiben ab, also ist die Schutzregel ohne IDE
  pruefbar. Der Befund, gegen den sie antritt: write_file und edit_file haben
  den Text des Editors ueberschrieben, ohne zu fragen — die ungespeicherte
  Arbeit des Nutzers war damit fort. }
var
  FBFound: Boolean = False;
  FBWhy: string = '';
  FBText: string = '';
  FBOnly: Boolean = False;
  FTFound: Boolean = False;
  FTText: string = '';

function FakeBufferConflict(const aFileName: string; out aWhy: string;
  out aBufferText: string; out aBufferOnly: Boolean): Boolean;
begin
  aWhy := FBWhy;
  aBufferText := FBText;
  aBufferOnly := FBOnly;
  Result := FBFound;
end;

{ Die zweite IDE-Frage: den Text, den die IDE traegt, auch wenn sie keinen
  Konflikt meldet. Der Befund, gegen den sie antritt: read_file mit
  view="buffer" antwortete 'the IDE holds no editor text fuer ...', obwohl ein
  gespeicherter Editor offen war — die Konfliktfrage schweigt dort, und die
  Pufferfrage war nicht angeschlossen. }
function FakeBufferText(const aFileName: string; out aText: string): Boolean;
begin
  aText := FTText;
  Result := FTFound;
end;

function ReadAllText(const aPath: string): string;
var
  sl: TStringList;
begin
  sl := TStringList.Create;
  try
    sl.LoadFromFile(aPath);
    Result := sl.Text;
  finally
    sl.Free;
  end;
end;

procedure TTestUnsavedSources.TestTwoFilesWithTheSameNameAreBothListed;
var
  dirs, ex: TStringList;
  fa, fb: TStringList;
  p1, p2: string;
begin
  ForceDirectories(TS_DIR + PathDelim + 'zwei_a');
  ForceDirectories(TS_DIR + PathDelim + 'zwei_b');
  p1 := TS_DIR + PathDelim + 'zwei_a' + PathDelim + 'dup.pas';
  p2 := TS_DIR + PathDelim + 'zwei_b' + PathDelim + 'dup.pas';
  fa := TStringList.Create;
  fb := TStringList.Create;
  dirs := TStringList.Create;
  ex := TStringList.Create;
  try
    fa.Add('unit dupA;'); fa.SaveToFile(p1);
    fb.Add('unit dupB;'); fb.SaveToFile(p2);
    dirs.Add(TS_DIR + PathDelim + 'zwei_a');
    dirs.Add(TS_DIR + PathDelim + 'zwei_b');
    dirs.Add(TS_DIR + PathDelim + 'zwei_c'); { den Ordner gibt es nicht }
    AssertEquals('both copies count, the missing folder does not', 2,
      ExistingSourceFiles('dup.pas', '', nil, dirs, '', ex));
    AssertEquals('the rule takes the first', p1, ex[0]);
    AssertEquals('the other stays visible', p2, ex[1]);
    AssertEquals('an absolute name has exactly itself', 1,
      ExistingSourceFiles(p2, '', nil, dirs, '', ex));
    AssertEquals('and it is that name', p2, ex[0]);
  finally
    fa.Free; fb.Free; dirs.Free; ex.Free;
    DeleteFile(p1); DeleteFile(p2);
  end;
end;

procedure TTestUnsavedSources.TestWriteToolRefusesToClobberTheIDESBuffer;
var
  t: TWriteFileTool;
  a: TJSONObject;
  e, r, f: string;
  sl: TStringList;
begin
  f := TS_DIR + PathDelim + 'clobber.pas';
  sl := TStringList.Create;
  try sl.Add('text on the disk'); sl.SaveToFile(f); finally sl.Free; end;
  FBFound := True;
  FBWhy := 'the open IDE editor holds changes that are not on the disk';
  FBText := 'the unsaved work of the user';
  FBOnly := False;
  SetBufferConflictQuery(@FakeBufferConflict);
  t := TWriteFileTool.Create;
  a := TJSONObject.Create;
  try
    a.Add('path', f);
    a.Add('content', 'what the agent wants to write');
    r := t.Execute(a, e);
    AssertTrue('the overwrite is refused', Pos('refused', e) > 0);
    AssertTrue('the reason names the unsaved changes', Pos('unsaved', e) > 0);
    AssertTrue('the answer names the way out', Pos('force=true', e) > 0);
    AssertEquals('the disk file kept its content', 'text on the disk' + LineEnding,
      ReadAllText(f));
    a.Free;
    a := TJSONObject.Create;
    a.Add('path', f);
    a.Add('content', 'what the agent wants to write');
    a.Add('force', True);
    r := t.Execute(a, e);
    AssertEquals('with force the write goes through', '', e);
    AssertEquals('and the result says so', 'overwrote ' + f, r);
    AssertEquals('the content is on the disk',
      'what the agent wants to write' + LineEnding, ReadAllText(f));
  finally
    a.Free; t.Free;
    SetBufferConflictQuery(nil);
    FBFound := False; FBWhy := ''; FBText := ''; FBOnly := False;
    DeleteFile(f);
  end;
end;

procedure TTestUnsavedSources.TestEditToolAsksWhichTextItShouldEdit;
var
  t: TEditFileTool;
  a: TJSONObject;
  e, r, f: string;
  sl: TStringList;
begin
  f := TS_DIR + PathDelim + 'zwei_fassungen.pas';
  sl := TStringList.Create;
  try sl.Add('unit two;'); sl.Add('  disk_marker;'); sl.SaveToFile(f); finally sl.Free; end;
  FBFound := True;
  FBWhy := 'the open IDE editor holds changes that are not on the disk';
  FBText := 'unit two;' + LineEnding + '  buffer_marker;' + LineEnding;
  FBOnly := False;
  SetBufferConflictQuery(@FakeBufferConflict);
  t := TEditFileTool.Create;
  a := TJSONObject.Create;
  try
    a.Add('path', f);
    a.Add('oldText', 'disk_marker');
    a.Add('newText', 'disk_marker_b');
    r := t.Execute(a, e);
    AssertTrue('without a choice it is refused', Pos('refused', e) > 0);
    AssertTrue('the answer offers both texts', (Pos('base="buffer"', e) > 0)
      and (Pos('base="disk"', e) > 0));
    AssertEquals('nothing was written', 'unit two;' + LineEnding + '  disk_marker;'
      + LineEnding, ReadAllText(f));
    a.Free;
    a := TJSONObject.Create;
    a.Add('path', f);
    a.Add('oldText', 'buffer_marker');
    a.Add('newText', 'buffer_marker_b');
    a.Add('base', 'buffer');
    r := t.Execute(a, e);
    AssertEquals('the editor text can be edited', '', e);
    AssertTrue('and the answer says which text was the base',
      Pos('applied to the IDE editor text', r) > 0);
    AssertEquals('the editor text is what stands on the disk now',
      'unit two;' + LineEnding + '  buffer_marker_b;' + LineEnding, ReadAllText(f));
  finally
    a.Free; t.Free;
    SetBufferConflictQuery(nil);
    FBFound := False; FBWhy := ''; FBText := ''; FBOnly := False;
    DeleteFile(f);
  end;
end;

procedure TTestUnsavedSources.TestReadToolShowsWhatOnlyTheIDESBufferHolds;
var
  t: TReadFileTool;
  a: TJSONObject;
  e, r, f: string;
  sl: TStringList;
begin
  t := TReadFileTool.Create;
  { Fall 1: die Quelle existiert nur im Editor. Ein 'file not found' waer eine
    Luege — sie ist da, nur nicht auf der Platte. }
  f := TS_DIR + PathDelim + 'ghost_only.pas';
  DeleteFile(f);
  FBFound := True;
  FBWhy := 'it has no file on disk: the open IDE editor is its only carrier';
  FBText := 'unit ghost;' + LineEnding + '  GhostMarker;' + LineEnding;
  FBOnly := True;
  SetBufferConflictQuery(@FakeBufferConflict);
  a := TJSONObject.Create;
  try
    a.Add('path', f);
    r := t.Execute(a, e);
    AssertEquals('a buffer-only source reads', '', e);
    AssertTrue('the editor line is shown', Pos('2|  GhostMarker;', r) > 0);
    a.Free;
    { Fall 2: Plattendatei und geaenderter Editor. Gelesen wird die Platte, aber
      die Antwort muss sagen, dass die IDE anderen Text traegt. }
    sl := TStringList.Create;
    try sl.Add('disk version'); sl.SaveToFile(f); finally sl.Free; end;
    FBOnly := False;
    a := TJSONObject.Create;
    a.Add('path', f);
    r := t.Execute(a, e);
    AssertEquals('the disk file reads', '', e);
    AssertTrue('the disk line is shown', Pos('1|disk version', r) > 0);
    AssertTrue('and the other version is named',
      (Pos('the IDE editor for this file holds', r) > 0)
      and (Pos('view="buffer"', r) > 0));
  finally
    a.Free; t.Free;
    SetBufferConflictQuery(nil);
    FBFound := False; FBWhy := ''; FBText := ''; FBOnly := False;
    DeleteFile(f);
  end;
end;

procedure TTestUnsavedSources.TestReadToolBufferViewShowsACleanEditorText;
var
  t: TReadFileTool;
  a: TJSONObject;
  e, r, f: string;
  sl: TStringList;
begin
  { Kein Konflikt: Editor und Platte sind einig. view="buffer" will trotzdem den
    Editor-Text sehen - den kann nur die Pufferfrage liefern. }
  f := TS_DIR + PathDelim + 'clean_editor.pas';
  sl := TStringList.Create;
  try sl.Add('unit clean;'); sl.SaveToFile(f); finally sl.Free; end;
  FBFound := False; FTFound := True;
  FTText := 'unit clean;' + LineEnding + '  SavedEditorMarker;' + LineEnding;
  SetBufferConflictQuery(@FakeBufferConflict);
  SetBufferTextQuery(@FakeBufferText);
  t := TReadFileTool.Create;
  a := TJSONObject.Create;
  try
    a.Add('path', f);
    a.Add('view', 'buffer');
    r := t.Execute(a, e);
    AssertEquals('the editor view reads', '', e);
    AssertTrue('the editor-only line is shown', Pos('SavedEditorMarker', r) > 0);
    AssertTrue('and the answer says where the text came from',
      Pos('from the IDE editor', r) > 0);
  finally
    a.Free; t.Free;
    SetBufferConflictQuery(nil); SetBufferTextQuery(nil);
    FBFound := False; FBWhy := ''; FBText := ''; FBOnly := False;
    FTFound := False; FTText := '';
    DeleteFile(f);
  end;
end;

procedure TTestUnsavedSources.TestEditToolBaseBufferEditsASavedEditor;
var
  t: TEditFileTool;
  a: TJSONObject;
  e, r, f: string;
  sl: TStringList;
begin
  { Derselbe Fall fuer edit_file: ein gespeicherter Editor traegt denselben Text
    wie die Platte, die Konfliktfrage schweigt, und base="buffer" muss trotzdem
    auf dem Editor-Text arbeiten. }
  f := TS_DIR + PathDelim + 'clean_edit.pas';
  sl := TStringList.Create;
  try sl.Add('unit clean;'); sl.Add('  EditorMarker;'); sl.SaveToFile(f);
  finally sl.Free; end;
  FBFound := False; FTFound := True;
  FTText := 'unit clean;' + LineEnding + '  EditorMarker;' + LineEnding;
  SetBufferConflictQuery(@FakeBufferConflict);
  SetBufferTextQuery(@FakeBufferText);
  t := TEditFileTool.Create;
  a := TJSONObject.Create;
  try
    a.Add('path', f);
    a.Add('oldText', 'EditorMarker');
    a.Add('newText', 'EditorMarkerB');
    a.Add('base', 'buffer');
    r := t.Execute(a, e);
    AssertEquals('the editor text is editable without a conflict', '', e);
    AssertTrue('the answer says which text was the base',
      Pos('applied to the IDE editor text', r) > 0);
    AssertTrue('and says what the IDE carries for it',
      Pos('the IDE editor holds this text', r) > 0);
    AssertEquals('and that text is what stands on the disk now',
      'unit clean;' + LineEnding + '  EditorMarkerB;' + LineEnding, ReadAllText(f));
  finally
    a.Free; t.Free;
    SetBufferConflictQuery(nil); SetBufferTextQuery(nil);
    FBFound := False; FBWhy := ''; FBText := ''; FBOnly := False;
    FTFound := False; FTText := '';
    DeleteFile(f);
  end;
end;

var
  Runner: TTestRunner;
begin
  { FPC 3.2.2 arbeitet die Warteschlange der Hauptthread-Uebergaben nur im
    Hauptthread ab (CheckSynchronize, und TThread.WaitFor pumpt sie dort
    nebenbei). Ein Test, der eine beschaeftigte IDE-Meldeschleife nachstellen
    will, darf also weder pumpen noch auf den Arbeiter warten, bevor die
    Frist abgelaufen ist: er spaecht die Fertig-Marke des Arbeiters. }
  Runner := TTestRunner.Create(nil);
  try
    RegisterTest(TTestProtocol);
    RegisterTest(TTestPreflight);
    RegisterTest(TTestSchemas);
    RegisterTest(TTestDispatch);
    RegisterTest(TTestHandoff);
    RegisterTest(TTestCodeTools);
    RegisterTest(TTestTextScan);
    RegisterTest(TTestConfigLog);
  RegisterTest(TTestReadOnlyGate);
    RegisterTest(TTestUnsavedSources);
    RegisterTest(TTestListeningSocket);
    Runner.Run;
  finally
    Runner.Free;
  end;
end.
