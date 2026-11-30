{ SPDX-License-Identifier: Apache-2.0 }
{lazagent_mcp — header tests (run without Lazarus and without the IDE).

  The tests cover what can be checked without an IDE and what really matters in
  the connection to foreign agents:
    1. protocol envelope: initialize/session, notifications, error codes,
       batch refusal, broken JSON, unknown method, ping.
    2. origin and access: listening address, Host/Origin headers, token.
    3. schema construction (tools/list) and hidden tools.
    4. tools/call: argument validation, unknown tool, structuredContent.
    5. main-thread handoff: refusal on shutdown and deadline abandonment.
  What the IDE itself does (editor, build, CodeTools) is checked by the end-to-end
  run with curl and pi; that needs the IDE.}
program test_mcp;

{$mode objfpc}{$H+}

uses
  {$ifdef unix}
  cthreads, {before Classes: otherwise the RTL reports "Threading used before cthreads"}
  baseunix,
  {$endif}
  Classes, SysUtils, Process, fpjson, jsonparser, fpcunit, testregistry, consoletestrunner,
  lm.log, lm.jsonrpc, lm.tools, lm.config, lm.maintread, lm.codetools,
  lm.mcp.protocol, lm.textscan, lm.projectpaths, lm.tools.fs, lm.tools.fsread,
  lm.procutil, lm.tools.run, fphttpserver, httpdefs, ssockets;

const
  TOOL_JSON = 'probe_json';
  TOOL_TEXT = 'probe_text';

type
  {--- probe tools for the read-only check: they decide themselves
     whether a call changes something (WritesFor), and show that the registry
     enforces the read-only switch centrally. ---}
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


  {---- Read-only switch ----}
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

  {tool that returns an object (for the structuredContent example).}
  TProbeJSONTool = class(TLMTool)
  public
    constructor Create;
    function Execute(aArgs: TJSONObject; out aErr: string): string; override;
  end;

  {tool that returns plain text (then there is no structuredContent).}
  TProbeTextTool = class(TLMTool)
  public
    constructor Create;
    function Execute(aArgs: TJSONObject; out aErr: string): string; override;
  end;

  {shared setup for the protocol tests.}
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

  {Handoff into the IDE main thread: there is no IDE main thread here,
    so a handoff from a foreign thread must be refused or abandoned after the
    deadline - and the waiting worker must never leave without knowing the result.}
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

  {A handoff whose action the main thread has already taken over and
    that runs longer than the tool deadline. The waiter must give up after
    the deadline; the IDE side frees the handoff object after the action ends.}
  TStartedTimeoutWorker = class(TThread)
  public
    FResult: Boolean;
    FDidRun: Boolean;
    FElapsed: Int64;
    procedure Execute; override;
  private
    procedure SlowAction;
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
    procedure TestHandoffGivesUpAfterStartedDeadline;
    procedure TestMainThreadCallRunsInlineEvenWhenRefused;
  end;

{---------------- Probe tools ----------------}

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

{---------------- TCoreCase ----------------}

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

{---------------- Protocol ----------------}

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

{---------------- origin and access ----------------}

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

{---------------- Schema ----------------}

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

{---------------- tools/call ----------------}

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
    '{"name":"' + TOOL_JSON + '","arguments":{"name":"hello","count":3}}}',
    ses, st));
  try
    AssertEquals('status', 200, st);
    res := TJSONObject(d).Objects['result'];
    AssertFalse('not an error', res.Get('isError', False));
    item := res.Arrays['content'].Objects[0];
    AssertEquals('text part', 'text', item.Get('type', ''));
    inner := Parse(item.Get('text', ''));
    try
      AssertEquals('the tool answer is in the text', 'hello',
        TJSONObject(inner).Get('echo', ''));
      AssertEquals('with the number', 3, TJSONObject(inner).Get('count', 0));
    finally
      inner.Free;
    end;
    AssertNotNull('the same answer also as an object',
      res.Find('structuredContent'));
    AssertEquals('and it holds the same content', 'hello',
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
    '{"name":"' + TOOL_TEXT + '","arguments":{"word":"plain text"}}}', ses, st));
  try
    res := TJSONObject(d).Objects['result'];
    AssertTrue('plain text is in the content',
      Pos('plain text', res.Arrays['content'].Objects[0].Get('text', '')) > 0);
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

{---------------- Handoff into the main thread ----------------}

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

  {(1) refused (the IDE shuts down): the answer comes immediately, the action
    does not run.}
  RefuseMainThreadHandoffs;
  FRefused := RunOnMainThread(@Nop);
  FRefuseSeen := MainThreadHandoffsRefused;

  {(2) deadline: nobody drains the queue here (no message loop), so the worker
    must give up after the deadline and must not keep running as if the IDE action had run.}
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

{The main thread waits without draining the queue: exactly the situation
  in which the IDE message loop is busy (a build, a modal dialog).
  TThread.WaitFor here would drain the queue and run the action.}
procedure WaitUntilFinished(w: THandoffWorker);
var
  t0: QWord;
begin
  t0 := GetTickCount64;
  while (not w.FFinished) and (GetTickCount64 - t0 < 8000) do
    Sleep(5);
end;

procedure TStartedTimeoutWorker.SlowAction;
begin
  FDidRun := True;
  {Clearly above the waiter's 150 ms deadline (800 ms), but short enough
    for the 180-s test run.}
  Sleep(800);
end;

procedure TStartedTimeoutWorker.Execute;
var
  t0: QWord;
begin
  t0 := GetTickCount64;
  FResult := RunOnMainThreadTimeout(@SlowAction, 150);
  FElapsed := Int64(GetTickCount64 - t0);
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
  {The worker's deadline is 500 ms; refusal itself must answer immediately,
    so the total stays well below one second.}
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
  {The queued entry remains in the queue. A later pump finds nothing
    in the list: the handoff was taken back. Therefore the action must not
    run now either.}
  CheckSynchronize(200);
  Sleep(50);
  CheckSynchronize(200);
  Sleep(50);
  if w.FRanInline then
    Fail('a later pump ran the given-up action: thread ' + IntToStr(w.FRunID) +
      ' at +' + IntToStr(w.FRunMs) + ' ms (main=' + IntToStr(MainThreadId) +
      ', worker=' + IntToStr(w.ThreadID) + ')');
end;

procedure TTestHandoff.TestHandoffGivesUpAfterStartedDeadline;
var
  w: TStartedTimeoutWorker;
begin
  {The main thread takes the handoff during CheckSynchronize and runs the
    800 ms action. The worker must still return False after 150 ms;
    the action did run, though.}
  w := TStartedTimeoutWorker.Create(False);
  try
    Sleep(50);
    CheckSynchronize(2000);
    w.WaitFor;
  finally
    w.Free;
  end;
  AssertTrue('the slow action ran on the main thread', w.FDidRun);
  AssertFalse('a started handoff gives up after the deadline', w.FResult);
  AssertTrue('the waiter kept the 150-ms deadline instead of the 800-ms action: '
    + IntToStr(w.FElapsed), w.FElapsed < 700);
  AssertTrue('the refusal says the action had already started: '
    + HandoffRefusalNote,
    Pos('already started this action', HandoffRefusalNote) > 0);
end;

procedure TTestHandoff.TestMainThreadCallRunsInlineEvenWhenRefused;
begin
  {The IDE main thread continues directly - even when refusal is enabled:
    the flag applies only to foreign threads waiting for the message loop.
    Therefore a tool in the IDE thread does not hang when the IDE shuts down.}
  FDidRun := False;
  RefuseMainThreadHandoffs;
  try
    AssertTrue('a main-thread call is answered true', RunOnMainThread(@MarkRan));
  finally
    AllowMainThreadHandoffs;
  end;
  AssertTrue('and the action ran in this thread', FDidRun);
end;

{---------------- CodeTools: form of the file list ----------------
  The regression case from the running IDE (2026-11-13): the file list arrived

  as ONE entry with a line break in CodeTools, and the error ended as
  `EStringListError: List index (0) out of bounds` or "unable to load". The tests
  here run headless (CodeTools can be built and used without the IDE, measured
  with build/ct/ct_probe2), so they check the list and the line-storage cache of
  lm.codetools directly.}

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

  {Log storage. lm.log creates no directories and only counts failed
    write attempts - without this check there was no server.log anywhere in the running IDE.}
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
    {exactly the old shape: a list made of one entry with a line break
      consists (previously `aList.Add(u.Text)` in lm.tools.code)}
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
    {The position is the declaration on line 4, column 11 (line 5 is the
      word implementation - one column off makes CodeTools refuse with an empty error message; that was a false finding in this suite).}
    n := CTFindUsages(FA, 4, 11, l, o, e);
    if n < 2 then
      Fail('find_usages found ' + IntToStr(n) + ' usages in the fixture '
        + 'files (error: ' + e + ') - it must find at least the interface '
        + 'declaration and the implementation in a.pas');
    {The cross-connection to b.pas (uses a; and the call there) does NOT
      resolve headlessly in CodeTools - without the IDE side of CodeTools the unit graph is missing.
      That is exactly why the IDE side is tested for it (LIMITATIONS.md).}
    AssertTrue('the interface declaration is among them', n >= 2);
    {The text after the position comes from the line cache
      (SourceLineOf) - that is where the `List index (0) out of bounds` sat.}
    for i := 0 to o.Count - 1 do
    begin
      line := o[i];
      {The first ': ' separates the 'path:line:column' position from the source text -
        in the colons of the path there is no space behind it.}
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

{The case that was broken both headlessly and in the running IDE:
  `RenameIdentifier` + `ApplyChanges` report success but write nothing
  to disk, and the verification treated 'nothing to rename' as 'already
  written'. The answer said renamed=2 / method=codetools, and the file
  was unchanged. A test must not trust the message - it must check the file.}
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
    {The proof is on disk, not in the message.}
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
  {The ring is the content the options page shows under "Fetch log".
    LogInit with the same file must not clear it, otherwise it would show only the start line.}
  LogInit('', llDebug, 10);
  LogClearBuffer;
  AssertTrue('empty buffer counts zero', LogBufferLineCount = 0);
  LogLn(llInfo, 'line-one');
  LogLn(llWarn, 'line-two');
  LogLn(llError, 'line-three');
  AssertTrue('three lines in buffer', LogBufferLineCount = 3);
  s := LogBufferAsString;
  AssertTrue('oldest line first', Pos('line-one', s) > 0);
  AssertTrue('newest line first', Pos('line-three', s) > 0);
  LogLn(llInfo, 'line-four');
  LogLn(llInfo, 'line-five');
  LogLn(llInfo, 'line-six');
  LogLn(llInfo, 'line-seven');
  LogLn(llInfo, 'line-eight');
  LogLn(llInfo, 'line-nine');
  LogLn(llInfo, 'line-ten');
  LogLn(llInfo, 'line-eleven');
  AssertTrue('ring does not overflow its capacity',
    LogBufferLineCount = 10);
  AssertTrue('oldest line fell out of the ring',
    Pos('line-one', LogBufferAsString) = 0);
  LogClearBuffer;
  AssertTrue('clearing works', LogBufferLineCount = 0);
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
  got, base, blocker: string;
  sl: TStringList;
begin
  { A folder that does not exist is not a reliable "unwritable" path: as root
    every folder can be created (measured in the CI container, where the test
    failed for exactly that reason). A regular file in the way blocks directory
    creation for every user, root included. }
  base := IncludeTrailingPathDelimiter(GetTempDir(False)) + 'lmwritabletest';
  ForceDirectories(base);
  blocker := base + 'blocked';
  if not FileExists(blocker) then
  begin
    sl := TStringList.Create;
    try
      sl.Text := 'not a directory';
      sl.SaveToFile(blocker);
    finally
      sl.Free;
    end;
  end;
  got := PickLogFileName(blocker + '/x/server.log', '');
  AssertTrue('some log path is found: ' + got, got <> '');
  AssertTrue('the fallback sits in the temp folder: ' + got,
    Pos(IncludeTrailingPathDelimiter(GetTempDir(False)), got) = 1);
  AssertTrue('the fallback keeps the package name: ' + got,
    Pos('lazagent_mcp', got) > 0);
end;


{---------------- lm.textscan: word scan when CodeTools cannot resolve units ----------------}

type

  {Tests the word-scan helpers that help the tools when CodeTools
    cannot resolve units (lm.textscan).}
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
    procedure TestOutlineUsesLaterFullDefinitionForForward;
    procedure TestOutlineMethodBodyKeepsLocalsOutOfGlobals;
    procedure TestOutlineDefaultVisibilityStaysDefault;
    procedure TestOutlineOpensNoClassOnForwardOrMeta;
    procedure TestShippedExampleHoldsWhatTheIdeCheckNeeds;
    procedure TestDeclLineMatchesKnowsDeclarations;
    procedure TestUnitResolutionErrorMsgCoversEnglishMessages;
    procedure TestDeclarationSearchFailedCoversBothKinds;
  end;

  {---- fpcunit: XML evaluation and the example run ----}
  TTestFpcUnit = class(TTestCase)
  published
    procedure TestXmlReportCountsAndFilters;
    procedure TestExampleProjectBuildsAndReports;
  end;

  {---- file tools: copy, move, delete, directory ----}
  TTestFileTools = class(TTestCase)
  private
    FDir: string;
    function SlText(const aFile: string): string;
  public
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure TestCopyWritesBytesAndRefusesClobber;
    procedure TestMoveCreatesParentsAndRemovesSource;
    procedure TestDeleteRefusesDirectory;
    procedure TestCreateDirectoryMakesParents;
    procedure TestFifoIsRefused;
  end;

  {---- project scaffolder: console, gui, library ----}
  TTestProjectScaffold = class(TTestCase)
  private
    function MakeProject(const aDir, aName, aKind: string;
      aOverwrite: Boolean; const aWidget: string = ''): string;
    function Build(const aDir, aLpi: string): string;
    procedure DeleteTree(const aDir: string);
  published
    procedure TestConsoleTemplateWritesAndBuilds;
    procedure TestGuiTemplateWritesAndBuilds;
    procedure TestLibraryTemplateWritesAndBuilds;
    procedure TestRefusesExistingProjectWithoutOverwrite;
    procedure TestWidgetsetIsPinnedInTheProject;
    procedure TestUnknownWidgetsetIsRefused;
  end;

  {---- persistent processes and stdin in run_program ----}
  TTestProcessSessions = class(TTestCase)
  published
    procedure TestRunProgramFeedsStdin;
    procedure TestPersistentCatRoundTripListAndStop;
    procedure TestProcessSendTimesOutOnUnreadStdin;
  end;

  {---- sources without state on disk: a never-saved project ----
     Finding from the running IDE on 2026-11-14: the active project carries
     'project1.lpr' and 'unit1.pas' as relative names, its project directory is
     empty (ProjectInfoFile = '' - the .lpi does not exist), and the IDE
     runs as a process in a completely different directory. A search that puts such
     names unresolved into its file list finds nothing and says nothing about it:
     the answer was count 1 / text_match_count 0, although
     the file it contains does not exist. The pure path and text level is checked here;
     /home/muckl/tmp/project1.lpr:25 `Application.CreateForm(TForm1, Form1);`
     the IDE level is checked by the end-to-end run.}
  {---- listening socket and the goggles for a child ----
     A program the IDE starts under the debugger inherits the listening
     socket of the MCP service and holds the port (LIMITATIONS item 22). The
     tool for it lives in lm.procutil and may only touch that one socket -
     the debugger pipes must remain. The case listens on a real listening socket
     opened by fphttpserver and reads the number of finds and markers from the note.}
  {The acceptance thread for the case: fphttpserver does not finish `Active := True`
    on the main thread (probe /tmp/lm_sprobe/hprobe.pas hangs there),
    the server does the same in its own thread.}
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

{The overview: what an agent needs to skim a unit without reading it.}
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

{An entry 'kind|name|...': the prefix must match, otherwise the name
  holds the same text in detail.}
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

{The whole entry for kind+name, as it appears in the list ('' when it
  does not exist): for checks that inspect the range or kind of the entry.}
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

{The fifth field ('detail') of the entry for kind+name, '' when it does not exist.}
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

{A specific field of the entry for art+name (0 = art, 3 = range, 4 = detail).}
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
    + '{procedure NotHere;}' + LineEnding
    + '(*function NeitherHere;*)' + LineEnding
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

{The IDE check copies `examples/live_project` and relies on its
  details: the breakpoint line with the marker, the routine AddUp, the class
  with its sections. If the fixture loses these pieces, the IDE check fails
  without anyone knowing why. So what can be checked without an IDE is checked here.}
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
      {the IDE check lives in the build folder next to the fixture: one step back}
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
  txt, proj, sLine, scope, detail: string;
  lines, items: TStringList;
  cut: Boolean;
  i, marker: Integer;
begin
  AssertTrue('the lmcheck.lpr sample is in the repository',
    Load('lmcheck.lpr', txt));
  AssertTrue('the project file lmcheck.lpi is in the repository',
    Load('lmcheck.lpi', proj));
  {The IDE check needs DWARF3 for the outline and -gl for
    console output. Both were previously only in the file; a fixture change could lose them
    without a headless test noticing.}
  AssertTrue('the project requires DWARF3 debug information',
    Pos('<DebugInfoType Value="dsDwarf3"/>', proj) > 0);
  AssertTrue('the project requires -gl for console output',
    Pos('<CustomOptions Value="-gl"/>', proj) > 0);
  lines := TStringList.Create;
  items := TStringList.Create;
  try
    lines.Text := txt;
    marker := 0;
    for i := 0 to lines.Count - 1 do
      if Pos('sum := a + b', lines[i]) > 0 then marker := i + 1;
    AssertTrue('the line with the sum is in the source', marker > 0);
    sLine := Trim(lines[marker - 1]);
    AssertTrue('the check marker is not inside a comment',
      (Length(sLine) > 0) and (sLine[1] <> '{') and (Pos(':=', sLine) > 0));

    PascalOutline(txt, 0, items, cut);
    AssertTrue('the outline finds the AddUp routine',
      OutlineHas(items, 'routine', 'AddUp'));
    AssertTrue('the outline finds the program header',
      OutlineHas(items, 'unit', 'lmcheck'));

    AssertTrue('the class next to the project is in the repository',
      Load('notinproject.pas', txt));
    PascalOutline(txt, 0, items, cut);
    AssertTrue('a field in a private section',
      MemberOf(items, 'FBase', scope, detail) and (scope = 'TProbe') and
      (detail = 'private field'));
    AssertTrue('a method in the public section',
      MemberOf(items, 'Add', scope, detail) and (detail = 'public function'));
    AssertTrue('a property in the public section',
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

procedure TTestTextScan.TestUnitResolutionErrorMsgCoversEnglishMessages;
begin
  CheckTrue(UnitResolutionErrorMsg('unit not found: ObjPas'), 'english');
  CheckTrue(UnitResolutionErrorMsg('Unit not found: ObjPas'), 'english');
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

procedure TTestTextScan.TestOutlineUsesLaterFullDefinitionForForward;
var
  items: TStringList;
  trunc: Boolean;
  txt: string;
begin
  txt := 'unit lmprobe4;' + LineEnding
    + 'interface' + LineEnding
    + 'type' + LineEnding
    + '  TFwd = class;' + LineEnding
    + '  TFwd = class' + LineEnding
    + '  public' + LineEnding
    + '    procedure Go;' + LineEnding
    + '  end;' + LineEnding
    + 'implementation' + LineEnding
    + 'end.';
  items := TStringList.Create;
  try
    PascalOutline(txt, 0, items, trunc);
    AssertTrue('the forward name is listed',
      OutlineHas(items, 'type', 'TFwd'));
    AssertTrue('the later definition owns the member',
      OutlineHas(items, 'member', 'Go'));
    AssertEquals('and names the forward class as owner',
      'member|Go|7|TFwd|public procedure',
      OutlineItemOf(items, 'member', 'Go'));
    AssertFalse('nothing cut off', trunc);
  finally
    items.Free;
  end;
end;

procedure TTestTextScan.TestOutlineMethodBodyKeepsLocalsOutOfGlobals;
var
  items: TStringList;
  trunc: Boolean;
  txt: string;
begin
  txt := 'unit lmprobe5;' + LineEnding
    + 'interface' + LineEnding
    + 'implementation' + LineEnding
    + 'procedure TCalc.Add(a: Integer): Integer;' + LineEnding
    + 'var' + LineEnding
    + '  Local: Integer;' + LineEnding
    + 'type' + LineEnding
    + '  TNested = record' + LineEnding
    + '    Value: Integer;' + LineEnding
    + '  end;' + LineEnding
    + 'begin' + LineEnding
    + '  Local := a;' + LineEnding
    + 'end;' + LineEnding
    + 'var' + LineEnding
    + '  Global: Integer;' + LineEnding
    + 'end.';
  items := TStringList.Create;
  try
    PascalOutline(txt, 0, items, trunc);
    AssertTrue('the method itself is a routine',
      OutlineHas(items, 'routine', 'TCalc.Add'));
    AssertFalse('a local var is no global',
      OutlineHas(items, 'global', 'Local'));
    AssertTrue('the nested type is counted',
      OutlineHas(items, 'type', 'TNested'));
    AssertTrue('the later global is counted',
      OutlineHas(items, 'global', 'Global'));
    AssertFalse('nothing cut off', trunc);
  finally
    items.Free;
  end;
end;

procedure TTestTextScan.TestOutlineDefaultVisibilityStaysDefault;
var
  items: TStringList;
  trunc: Boolean;
  txt: string;
begin
  txt := 'unit lmprobe6;' + LineEnding
    + 'interface' + LineEnding
    + 'type' + LineEnding
    + '  TPlain = class' + LineEnding
    + '    procedure Go;' + LineEnding
    + '  end;' + LineEnding
    + 'implementation' + LineEnding
    + 'end.';
  items := TStringList.Create;
  try
    PascalOutline(txt, 0, items, trunc);
    AssertEquals('no visibility line means default',
      'member|Go|5|TPlain|default procedure',
      OutlineItemOf(items, 'member', 'Go'));
    AssertFalse('nothing cut off', trunc);
  finally
    items.Free;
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
  { the path find_definition regularly sees in this IDE}
  CheckTrue(DeclarationSearchFailed('no declaration found for identifier at '
    + '/tmp/x.pas:9:11 (Thrice); put the position ON the identifier usage'),
    'declaration not found');
  CheckTrue(DeclarationSearchFailed('Unit not found: ObjPas'), 'english unit');
  CheckTrue(DeclarationSearchFailed('unit not found: ObjPas'), 'english unit');
  CheckTrue(DeclarationSearchFailed('file not in CodeTools cache: /x/y.pas'),
    'not in the buffer');
  CheckFalse(DeclarationSearchFailed(''), 'no error at all');
  CheckFalse(DeclarationSearchFailed('IDE not available'), 'the IDE is gone');
end;

procedure TTestConfigLog.TestEnvironmentVariableWins;
begin
  {The environment cannot set this FPC, so the cancellation is
    passed through directly - the same line that feeds WritableLogFileName.}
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

{---------------- Runner ----------------}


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
  {nothing is requested here - the handler only needs to be set}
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
  AssertTrue('a listening socket of our own exists', port > 0);
  try
    first := MarkListeningSocketCloseOnExec(port, note);
    second := MarkListeningSocketCloseOnExec(port, again);
    AssertTrue('the note names the found socket: ' + note,
      Pos('1 file descriptor(s) hold this listening socket', note) > 0);
    AssertTrue('the close-on-exec flag was set: ' + note, first);
    AssertTrue('the second look sets nothing new: ' + again, not second);
    AssertTrue('the note names the port number: ' + note,
      Pos(IntToStr(port), note) > 0);
  finally
    {This is also how the server shuts down: disable Active, then wake the acceptance
      thread with a real connection from accept.}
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
    {on Linux a Windows drive path is not a path - the search
      runs here, and a candidate that cannot exist does not help}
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
    {an open editor for the same source: the IDE knows its full path,
      even if the project does not know it}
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
    {A directory is accepted only if the IDE already has the same file there
      carries it — foreign opened files say nothing about 'unit1.pas'.}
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
    {the .lpr of the never-saved project is not carried by an open editor,
      but its directory is known through unit1.pas}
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
    {the text of an editor buffer: this source is nowhere on disk}
    AssertEquals('one hit in the text', 1,
      ScanTextForWord('unit1.pas',
        'unit unit1;' + LineEnding + 'interface' + LineEnding +
        'implementation' + LineEnding + '' + LineEnding +
        '  Form1.Show;' + LineEnding + 'end.', 'Form1', skip, hits));
    AssertEquals('labelled with the name the IDE carries, text trimmed right',
      'unit1.pas:5:3:   Form1.Show;', hits[0]);
    {the same search on disk: finds nothing and says nothing about it -
      exactly the blind find that the IDE answer covered}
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

{The IDE's answer to the buffer question, set by the test. The same function
  sets the running IDE in lm.tools.ide (IdeBufferConflict); here the
  core asks it before every read and write, so the protection rule is testable without the IDE.
  The finding it acts against: write_file and edit_file overwrote
  the editor text without asking - the unsaved
  The user’s work was gone.}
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

{The second IDE question: the text the IDE carries, even if it does not
  report a conflict. The finding it acts against: read_file with
  view="buffer" answered "the IDE holds no editor text for ..." although a
  an open saved editor was wrong there - the conflict question stays silent, and
  the buffer question was not connected.}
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
    dirs.Add(TS_DIR + PathDelim + 'two_c'); {the directory does not exist}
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
  {Case 1: the source exists only in the editor. A 'file not found' would be
    a lie - it is there, just not on disk.}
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
    {Case 2: disk file and modified editor. The disk is read, but
      the answer must say that the IDE carries different text.}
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
  {No conflict: editor and disk agree. view="buffer" still wants to see the
    editor text - only the buffer question can provide it.}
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
  {The same case for edit_file: a saved editor carries the same text
    like disk, the conflict question stays silent, and base="buffer" must still
    work on the editor text.}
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

procedure TTestFpcUnit.TestXmlReportCountsAndFilters;
var
  testsRun, passed, failed, errored, ignored: Integer;
  xml: string;
begin
  xml := '<?xml version="1.0"?>' + LineEnding
    + '<TestResults><TestListing><TestSuite Name="">' + LineEnding
    + '<TestSuite Name="TGreenSuite">'
    + '<Test Name="TestGreen" Result="OK"/></TestSuite>' + LineEnding
    + '<TestSuite Name="TRedSuite">'
    + '<Test Name="TestRed" Result="Failed"/></TestSuite>' + LineEnding
    + '</TestSuite></TestListing>'
    + '<NumberOfRunTests>2</NumberOfRunTests>'
    + '<NumberOfErrors>0</NumberOfErrors>'
    + '<NumberOfFailures>1</NumberOfFailures>'
    + '</TestResults>';
  AssertTrue('the report is recognised',
    ParseFpcUnitReport(xml, '', testsRun, passed, failed, errored, ignored));
  AssertEquals('two tests ran', 2, testsRun);
  AssertEquals('one passed', 1, passed);
  AssertEquals('one failed', 1, failed);
  AssertEquals('no errors', 0, errored);
  AssertEquals('no ignored tests', 0, ignored);
  AssertTrue('the same report can name one test',
    ParseFpcUnitReport(xml, 'TestRed', testsRun, passed, failed, errored, ignored));
  AssertEquals('the filter runs one test', 1, testsRun);
  AssertEquals('the filter carries its result', 1, failed);
  AssertEquals('and counts no pass', 0, passed);
end;

procedure TTestFpcUnit.TestExampleProjectBuildsAndReports;
var
  t: TRunFpcUnitTool;
  a: TJSONObject;
  d: TJSONData;
  e, r: string;
begin
  t := TRunFpcUnitTool.Create;
  a := TJSONObject.Create;
  try
    a.Add('project', 'examples/fpcunit_project/fpcunit_example.lpr');
    a.Add('build', True);
    a.Add('timeoutSec', 120);
    r := t.Execute(a, e);
    AssertEquals('the example builds and runs', '', e);
    AssertTrue('a JSON answer is returned', r <> '');
    d := GetJSON(r);
    try
      AssertTrue('the report says built: ' + r,
        TJSONObject(d).Get('built', False));
      AssertEquals('one green test passed',
        1, TJSONObject(d).Get('passed', -1));
      AssertEquals('one red test failed',
        1, TJSONObject(d).Get('failed', -1));
      AssertEquals('the run counted two tests',
        2, TJSONObject(d).Get('run', -1));
    finally
      d.Free;
    end;
  finally
    a.Free;
    t.Free;
  end;
end;


procedure TTestFileTools.SetUp;
begin
  FDir := TS_DIR + PathDelim + 'fileops';
  ForceDirectories(FDir);
  DeleteFile(FDir + PathDelim + 'source.txt');
  DeleteFile(FDir + PathDelim + 'copy.txt');
  DeleteFile(FDir + PathDelim + 'dest.txt');
  DeleteFile(FDir + PathDelim + 'move.txt');
  DeleteFile(FDir + PathDelim + 'gone.txt');
  RemoveDir(FDir + PathDelim + 'source.txt');
end;

procedure TTestFileTools.TearDown;
begin
  DeleteFile(FDir + PathDelim + 'source.txt');
  DeleteFile(FDir + PathDelim + 'copy.txt');
  DeleteFile(FDir + PathDelim + 'dest.txt');
  DeleteFile(FDir + PathDelim + 'move.txt');
  DeleteFile(FDir + PathDelim + 'gone.txt');
  DeleteFile(FDir + PathDelim + 'conflict.txt');
  RemoveDir(FDir + PathDelim + 'source.txt');
  DeleteFile(FDir + PathDelim + 'make' + PathDelim + 'a' + PathDelim + 'b'
    + PathDelim + 'keep.txt');
  DeleteFile(FDir + PathDelim + 'sub' + PathDelim + 'moved.txt');
  RemoveDir(FDir + PathDelim + 'sub');
  RemoveDir(FDir + PathDelim + 'make' + PathDelim + 'a' + PathDelim + 'b');
  RemoveDir(FDir + PathDelim + 'make' + PathDelim + 'a');
  RemoveDir(FDir + PathDelim + 'make');
  RemoveDir(FDir + PathDelim + 'delete_dir');
end;

function TTestFileTools.SlText(const aFile: string): string;
var
  sl: TStringList;
begin
  Result := '';
  sl := TStringList.Create;
  try
    sl.LoadFromFile(aFile);
    Result := sl.Text;
  finally
    sl.Free;
  end;
end;

procedure TTestFileTools.TestCopyWritesBytesAndRefusesClobber;
var
  t: TCopyFileTool;
  a: TJSONObject;
  e, r: string;
begin
  {create source and an existing destination with different text}
  with TStringList.Create do
    try
      Add('alpha'); SaveToFile(FDir + PathDelim + 'source.txt');
      Clear; Add('beta'); SaveToFile(FDir + PathDelim + 'dest.txt');
    finally
      Free;
    end;
  t := TCopyFileTool.Create;
  a := TJSONObject.Create;
  try
    a.Add('path', FDir + PathDelim + 'source.txt');
    a.Add('destination', FDir + PathDelim + 'copy.txt');
    e := '';
    r := t.Execute(a, e);
    AssertEquals('copy answers without an error: ' + r, '', e);
    AssertEquals('the copied bytes are the source text',
      'alpha' + LineEnding, SlText(FDir + PathDelim + 'copy.txt'));
    a.Clear;
    a.Add('path', FDir + PathDelim + 'source.txt');
    a.Add('destination', FDir + PathDelim + 'dest.txt');
    e := '';
    r := t.Execute(a, e);
    AssertTrue('an existing destination is refused: ' + e,
      Pos('destination already exists', e) > 0);
    AssertEquals('the destination kept its text',
      'beta' + LineEnding, SlText(FDir + PathDelim + 'dest.txt'));
    a.Add('overwrite', True);
    e := '';
    r := t.Execute(a, e);
    AssertEquals('overwrite succeeds: ' + r, '', e);
    AssertEquals('overwrite replaces the destination',
      'alpha' + LineEnding, SlText(FDir + PathDelim + 'dest.txt'));
  finally
    a.Free;
    t.Free;
  end;
end;

procedure TTestFileTools.TestMoveCreatesParentsAndRemovesSource;
var
  t: TMoveFileTool;
  a: TJSONObject;
  e, r: string;
begin
  with TStringList.Create do
    try
      Add('move me'); SaveToFile(FDir + PathDelim + 'source.txt');
    finally
      Free;
    end;
  t := TMoveFileTool.Create;
  a := TJSONObject.Create;
  try
    a.Add('path', FDir + PathDelim + 'source.txt');
    a.Add('destination', FDir + PathDelim + 'sub' + PathDelim + 'moved.txt');
    e := '';
    r := t.Execute(a, e);
    AssertEquals('move succeeds: ' + r, '', e);
    AssertFalse('the source is gone', FileExists(FDir + PathDelim + 'source.txt'));
    AssertEquals('the destination has the source text',
      'move me' + LineEnding, SlText(FDir + PathDelim + 'sub' + PathDelim + 'moved.txt'));
    DeleteFile(FDir + PathDelim + 'sub' + PathDelim + 'moved.txt');
    RemoveDir(FDir + PathDelim + 'sub');
  finally
    a.Free;
    t.Free;
  end;
end;

procedure TTestFileTools.TestDeleteRefusesDirectory;
var
  t: TDeleteFileTool;
  a: TJSONObject;
  e, r: string;
begin
  with TStringList.Create do
    try
      Add('delete me'); SaveToFile(FDir + PathDelim + 'gone.txt');
    finally
      Free;
    end;
  t := TDeleteFileTool.Create;
  a := TJSONObject.Create;
  try
    a.Add('path', FDir + PathDelim + 'gone.txt');
    e := '';
    r := t.Execute(a, e);
    AssertEquals('delete succeeds: ' + r, '', e);
    AssertFalse('the file is gone', FileExists(FDir + PathDelim + 'gone.txt'));
    ForceDirectories(FDir + PathDelim + 'delete_dir');
    a.Clear;
    a.Add('path', FDir + PathDelim + 'delete_dir');
    e := '';
    r := t.Execute(a, e);
    AssertTrue('a directory is refused: ' + e, Pos('not directories', e) > 0);
  finally
    a.Free;
    t.Free;
    RemoveDir(FDir + PathDelim + 'delete_dir');
  end;
end;

procedure TTestFileTools.TestCreateDirectoryMakesParents;
var
  t: TCreateDirectoryTool;
  a: TJSONObject;
  e, r: string;
begin
  t := TCreateDirectoryTool.Create;
  a := TJSONObject.Create;
  try
    a.Add('path', FDir + PathDelim + 'make' + PathDelim + 'a' + PathDelim + 'b');
    e := '';
    r := t.Execute(a, e);
    AssertEquals('create_directory succeeds: ' + r, '', e);
    AssertTrue('the nested directory exists',
      DirectoryExists(FDir + PathDelim + 'make' + PathDelim + 'a' + PathDelim + 'b'));
    with TStringList.Create do
      try
        Add('plain file'); SaveToFile(FDir + PathDelim + 'conflict.txt');
      finally
        Free;
      end;
    a.Clear;
    a.Add('path', FDir + PathDelim + 'conflict.txt');
    e := '';
    r := t.Execute(a, e);
    AssertTrue('a file path is refused: ' + e, Pos('exists as a file', e) > 0);
  finally
    a.Free;
    t.Free;
  end;
end;

procedure TTestFileTools.TestFifoIsRefused;
var
  rt: TReadFileTool;
  wt: TWriteFileTool;
  a: TJSONObject;
  e, r, f: string;
begin
{$ifdef unix}
  f := FDir + PathDelim + 'fifo.txt';
  fpUnlink(f);
  if fpMkfifo(f, 511) <> 0 then
  begin
    Fail('mkfifo(' + f + ') failed');

  end;
  rt := TReadFileTool.Create;
  wt := TWriteFileTool.Create;
  a := TJSONObject.Create;
  try
    a.Add('path', f);
    e := '';
    r := rt.Execute(a, e);
    AssertTrue('read_file refuses a FIFO: ' + e + ' / ' + r,
      Pos('not a regular file', e) > 0);
    a.Clear;
    a.Add('path', f);
    a.Add('content', 'do not write');
    e := '';
    r := wt.Execute(a, e);
    AssertTrue('write_file refuses a FIFO: ' + e + ' / ' + r,
      Pos('not a regular file', e) > 0);
  finally
    a.Free;
    wt.Free;
    rt.Free;
    fpUnlink(f);
  end;
{$endif}
end;

procedure TTestProjectScaffold.DeleteTree(const aDir: string);
var
  p: TProcess;
begin
  if aDir = '' then Exit;
  p := TProcess.Create(nil);
  try
    p.Executable := 'rm';
    p.Parameters.Add('-rf');
    p.Parameters.Add(aDir);
    p.Options := [];
    try
      p.Execute;
      while p.Running do Sleep(10);
    except
      {nothing to remove}
    end;
  finally
    p.Free;
  end;
end;

{ The widgetset of the installation that runs these tests. run_tests.sh exports
  it from lazenv.sh (the installed IDE is gtk2 on Debian, qt6 on Arch); without
  the variable the template keeps the plain Lazarus default. }
function TestWidgetsetName: string;
begin
  Result := LowerCase(Trim(GetEnvironmentVariable('LM_WIDGETSET')));
end;

{ A fresh profile does not know the Lazarus directory, and lazbuild then stops
  with `Error: (lazbuild) Invalid Lazarus directory "": directory lcl not
  found` (measured in the CI container). The runner says where Lazarus lives. }
function TestLazarusDir: string;
begin
  Result := Trim(GetEnvironmentVariable('LM_LAZARUS_DIR'));
end;

function TTestProjectScaffold.MakeProject(const aDir, aName, aKind: string;
  aOverwrite: Boolean; const aWidget: string): string;
var
  t: TProjectCreateTool;
  a: TJSONObject;
  e: string;
begin
  Result := '';
  t := TProjectCreateTool.Create;
  a := TJSONObject.Create;
  try
    a.Add('directory', aDir);
    a.Add('name', aName);
    a.Add('kind', aKind);
    if aOverwrite then a.Add('overwrite', True);
    if aWidget <> '' then a.Add('widgetset', aWidget);
    e := '';
    Result := t.Execute(a, e);
    AssertEquals('project_create (' + aKind + ') succeeds: ' + Result, '', e);
  finally
    a.Free;
    t.Free;
  end;
end;

function TTestProjectScaffold.Build(const aDir, aLpi: string): string;
var
  t: TRunProgramTool;
  a: TJSONObject;
  args: TJSONArray;
  e: string;
begin
  Result := '';
  t := TRunProgramTool.Create;
  a := TJSONObject.Create;
  try
    args := TJSONArray.Create;
    args.Add(aLpi);
    { CLI lazbuild picks the widgetset from --ws only (its default is gtk2), not
      from the project macro: on an installation that prebuilds qt5/qt6 only, a
      gtk2 link fails on -lgtk-x11-2.0. Building inside the IDE has no such
      problem, the IDE uses its own widgetset. See LIMITATIONS.md. }
    if TestWidgetsetName <> '' then
      args.Add('--ws=' + TestWidgetsetName);
    if TestLazarusDir <> '' then
      args.Add('--lazarusdir=' + TestLazarusDir);
    a.Add('command', 'lazbuild');
    a.Add('args', args);
    a.Add('cwd', aDir);
    a.Add('timeoutSec', 60);
    e := '';
    Result := t.Execute(a, e);
    if e <> '' then
      Result := e + LineEnding + Result;
  finally
    a.Free;
    t.Free;
  end;
end;

procedure TTestProjectScaffold.TestConsoleTemplateWritesAndBuilds;
var
  d, r: string;
begin
  d := TS_DIR + PathDelim + 'scaffold_console';
  DeleteTree(d);
  ForceDirectories(d);
  r := MakeProject(d, 'consoleproj', 'console', True);
  AssertTrue('console files are named: ' + r, Pos('consoleproj.lpi', r) > 0);
  AssertTrue('console program exists',
    FileExists(d + PathDelim + 'consoleproj.lpr'));
  r := Build(d, d + PathDelim + 'consoleproj.lpi');
  AssertTrue('console project builds: ' + r, Pos('exit=0', r) > 0);
  DeleteTree(d);
end;

procedure TTestProjectScaffold.TestGuiTemplateWritesAndBuilds;
var
  d, r: string;
begin
  d := TS_DIR + PathDelim + 'scaffold_gui';
  DeleteTree(d);
  ForceDirectories(d);
  { The widgetset is pinned on purpose: a bare gui project follows the default
    of the building lazarus, and that default is gtk2 even on installations
    that ship prebuilt units for qt5/qt6 only — the link then fails on
    -lgtk-x11-2.0 although everything is installed. LM_WIDGETSET is exported by
    run_tests.sh from the discovered installation (see lazenv.sh). }
  r := MakeProject(d, 'guiproj', 'gui', True, TestWidgetsetName);
  AssertTrue('gui files are named: ' + r, Pos('guiproj.lpi', r) > 0);
  AssertTrue('gui unit exists',
    FileExists(d + PathDelim + 'guiprojunit.pas'));
  AssertTrue('gui form exists',
    FileExists(d + PathDelim + 'guiprojunit.lfm'));
  r := Build(d, d + PathDelim + 'guiproj.lpi');
  AssertTrue('gui project builds: ' + r, Pos('exit=0', r) > 0);
  DeleteTree(d);
end;

procedure TTestProjectScaffold.TestWidgetsetIsPinnedInTheProject;
var
  d, r, txt: string;
  sl: TStringList;
begin
  { The pin is the point: without <MacroValues> the project follows the default
    widgetset of the building lazarus — which is gtk2 even on installations
    that prebuild qt5/qt6 only. }
  d := TS_DIR + PathDelim + 'scaffold_widget';
  DeleteTree(d);
  ForceDirectories(d);
  r := MakeProject(d, 'widproj', 'gui', True, 'qt6');
  AssertTrue('the answer names the widgetset: ' + r, Pos('"qt6"', r) > 0);
  sl := TStringList.Create;
  try
    sl.LoadFromFile(d + PathDelim + 'widproj.lpi');
    txt := sl.Text;
  finally
    sl.Free;
  end;
  AssertTrue('the .lpi pins LCLWidgetType: ' + txt,
    Pos('<Macro1 Name="LCLWidgetType" Value="qt6"/>', txt) > 0);
  DeleteTree(d);
end;

procedure TTestProjectScaffold.TestUnknownWidgetsetIsRefused;
var
  d, r, e: string;
  t: TProjectCreateTool;
  a: TJSONObject;
begin
  d := TS_DIR + PathDelim + 'scaffold_widget_bad';
  DeleteTree(d);
  ForceDirectories(d);
  t := TProjectCreateTool.Create;
  a := TJSONObject.Create;
  try
    a.Add('directory', d);
    a.Add('name', 'badproj');
    a.Add('kind', 'gui');
    a.Add('widgetset', 'windows');
    e := '';
    r := t.Execute(a, e);
    AssertTrue('a made-up widgetset is refused: ' + r + e,
      Pos('widgetset must be one of', e) > 0);
    AssertEquals('nothing was written', False,
      FileExists(d + PathDelim + 'badproj.lpi'));
  finally
    a.Free;
    t.Free;
  end;
  DeleteTree(d);
end;

procedure TTestProjectScaffold.TestLibraryTemplateWritesAndBuilds;
var
  d, r: string;
begin
  d := TS_DIR + PathDelim + 'scaffold_library';
  DeleteTree(d);
  ForceDirectories(d);
  r := MakeProject(d, 'libproj', 'library', True);
  AssertTrue('library files are named: ' + r, Pos('libproj.lpi', r) > 0);
  AssertTrue('library program exists',
    FileExists(d + PathDelim + 'libproj.lpr'));
  r := Build(d, d + PathDelim + 'libproj.lpi');
  AssertTrue('library project builds: ' + r, Pos('exit=0', r) > 0);
  DeleteTree(d);
end;

procedure TTestProjectScaffold.TestRefusesExistingProjectWithoutOverwrite;
var
  d, r, e: string;
  t: TProjectCreateTool;
  a: TJSONObject;
begin
  d := TS_DIR + PathDelim + 'scaffold_console';
  DeleteTree(d);
  ForceDirectories(d);
  r := MakeProject(d, 'keepme', 'console', True);
  AssertTrue('first scaffold succeeds: ' + r, Pos('keepme.lpi', r) > 0);
  t := TProjectCreateTool.Create;
  a := TJSONObject.Create;
  try
    a.Add('directory', d);
    a.Add('name', 'keepme');
    a.Add('kind', 'console');
    e := '';
    r := t.Execute(a, e);
    AssertTrue('second scaffold is refused: ' + r + e,
      Pos('file already exists', e) > 0);
  finally
    a.Free;
    t.Free;
  end;
  DeleteTree(d);
end;


procedure TTestProcessSessions.TestRunProgramFeedsStdin;
var
  t: TRunProgramTool;
  a: TJSONObject;
  d: TJSONData;
  e, r: string;
begin
  t := TRunProgramTool.Create;
  a := TJSONObject.Create;
  try
    a.Add('command', 'cat');
    a.Add('stdin', 'hello stdin' + LineEnding);
    a.Add('timeoutSec', 10);
    e := '';
    r := t.Execute(a, e);
    AssertEquals('run_program with stdin succeeds: ' + r, '', e);
    AssertTrue('the program read the stdin text: ' + r, Pos('hello stdin', r) > 0);
    AssertTrue('the program exits cleanly: ' + r, Pos('exit=0', r) > 0);
  finally
    a.Free;
    t.Free;
  end;
end;

procedure TTestProcessSessions.TestPersistentCatRoundTripListAndStop;
var
  start, send, read, list, stop: TLMTool;
  a: TJSONObject;
  d: TJSONData;
  e, r, sid: string;
  stopped: Boolean;
begin
  start := TProcessStartTool.Create;
  send := TProcessSendTool.Create;
  read := TProcessReadTool.Create;
  list := TProcessListTool.Create;
  stop := TProcessStopTool.Create;
  sid := '';
  try
    a := TJSONObject.Create;
    try
      a.Add('command', 'cat');
      e := '';
      r := start.Execute(a, e);
      AssertEquals('process_start succeeds: ' + r, '', e);
      d := GetJSON(r);
      try
        sid := TJSONObject(d).Get('session', '');
        AssertTrue('the answer names a session: ' + r, sid <> '');
        AssertEquals('the process is running',
          'running', TJSONObject(d).Get('state', ''));
      finally
        d.Free;
      end;
      a.Clear;
      a.Add('session', sid);
      a.Add('input', 'round trip' + LineEnding);
      a.Add('eof', True);
      e := '';
      r := send.Execute(a, e);
      AssertEquals('process_send succeeds: ' + r, '', e);
      a.Clear;
      a.Add('session', sid);
      a.Add('waitSec', 2);
      e := '';
      r := read.Execute(a, e);
      AssertEquals('process_read succeeds: ' + r, '', e);
      d := GetJSON(r);
      try
        AssertTrue('the output carries the sent text: ' + r,
          Pos('round trip', TJSONObject(d).Get('output', '')) > 0);
      finally
        d.Free;
      end;
      a.Clear;
      e := '';
      r := list.Execute(a, e);
      AssertEquals('process_list succeeds: ' + r, '', e);
      d := GetJSON(r);
      try
        AssertTrue('the started session is listed: ' + r,
          TJSONObject(d).Get('count', 0) >= 1);
      finally
        d.Free;
      end;
      a.Clear;
      a.Add('session', sid);
      e := '';
      r := stop.Execute(a, e);
      AssertEquals('process_stop succeeds: ' + r, '', e);
      d := GetJSON(r);
      try
        stopped := TJSONObject(d).Get('stopped', False);
        AssertTrue('the answer says stopped: ' + r, stopped);
      finally
        d.Free;
      end;
      sid := '';
      a.Clear;
      e := '';
      r := list.Execute(a, e);
      AssertEquals('process_list after stop succeeds: ' + r, '', e);
      d := GetJSON(r);
      try
        AssertEquals('the stopped session is gone', 0,
          TJSONObject(d).Get('count', -1));
      finally
        d.Free;
      end;
    finally
      a.Free;
    end;
  finally
    if sid <> '' then
    begin
      {If the test stopped before the explicit stop, do not leave cat alive.}
      a := TJSONObject.Create;
      try
        a.Add('session', sid);
        stop.Execute(a, e);
      finally
        a.Free;
      end;
    end;
    stop.Free;
    list.Free;
    read.Free;
    send.Free;
    start.Free;
  end;
end;

procedure TTestProcessSessions.TestProcessSendTimesOutOnUnreadStdin;
var
  start, send, stop: TLMTool;
  a: TJSONObject;
  args: TJSONArray;
  d: TJSONData;
  e, r, sid, big: string;
  t0: QWord;
begin
  start := TProcessStartTool.Create;
  send := TProcessSendTool.Create;
  stop := TProcessStopTool.Create;
  sid := '';
  big := StringOfChar('x', 65536);
  a := TJSONObject.Create;
  try
    a.Add('command', 'sleep');
    args := TJSONArray.Create;
    args.Add('20');
    a.Add('args', args);
    e := '';
    r := start.Execute(a, e);
    AssertEquals('the sleep session starts: ' + r, '', e);
    d := GetJSON(r);
    try
      sid := TJSONObject(d).Get('session', '');
      AssertTrue('the answer names a session: ' + r, sid <> '');
    finally
      d.Free;
    end;
    {sleep does not read stdin; the second 65536-byte input fills the pipe
      and must end with a refusal after 5 s instead of waiting forever.}
    a.Clear;
    a.Add('session', sid);
    a.Add('input', big);
    e := '';
    r := send.Execute(a, e);
    AssertEquals('the first stdin chunk is accepted: ' + r, '', e);
    t0 := GetTickCount64;
    a.Clear;
    a.Add('session', sid);
    a.Add('input', big);
    e := '';
    r := send.Execute(a, e);
    AssertTrue('the blocked stdin write is refused: ' + e + ' / ' + r,
      Pos('stdin write timed out', e) > 0);
    AssertTrue('the deadline was used instead of waiting forever: '
      + IntToStr(GetTickCount64 - t0),
      GetTickCount64 - t0 < 7000);
    a.Clear;
    a.Add('session', sid);
    e := '';
    r := stop.Execute(a, e);
    AssertEquals('the killed session can be removed: ' + r, '', e);
  finally
    a.Free;
    stop.Free;
    send.Free;
    start.Free;
  end;
end;

var
  Runner: TTestRunner;
begin
  {FPC 3.2.2 drains the queue of main-thread handoffs only in the
    main thread (CheckSynchronize, and TThread.WaitFor pumps it there
    incidentally). A test that simulates a busy IDE message loop must neither pump nor
    wait for the worker before the deadline expires: it peeks at the worker's done marker.}
  Runner := TTestRunner.Create(nil);
  try
    RegisterTest(TTestProtocol);
    RegisterTest(TTestPreflight);
    RegisterTest(TTestSchemas);
    RegisterTest(TTestDispatch);
    RegisterTest(TTestHandoff);
    RegisterTest(TTestCodeTools);
    RegisterTest(TTestTextScan);
    RegisterTest(TTestFpcUnit);
    RegisterTest(TTestFileTools);
    RegisterTest(TTestProcessSessions);
    RegisterTest(TTestProjectScaffold);
    RegisterTest(TTestConfigLog);
  RegisterTest(TTestReadOnlyGate);
    RegisterTest(TTestUnsavedSources);
    RegisterTest(TTestListeningSocket);
    Runner.Run;
  finally
    Runner.Free;
  end;
end.
