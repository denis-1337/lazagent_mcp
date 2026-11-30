{ SPDX-License-Identifier: Apache-2.0 }
{lazagent_mcp – lm.config (Level 4)
  The settings of the MCP server: on, port, token, auto-start, read only.
  File: <Config folder of the IDE>/lazagent mcp/config.json.

  The IDE itself places its options in an XML file of the session; one
  `GetXMLConfig` is in Lazarus 4.8.0 **not** as a public function
  reachable (checked: no hit in the whole Lazarus tree). Same effect
  here: a separate file in the config folder of the IDE, read and written with
  `GetAppConfigDirUTF8(False)` (~/.lazarus or %LOCALAPPDATA%\lazarus) –
  The same pattern that Lazagent uses. The advantage: the file is external
  readable (test, troubleshooting), and needs a package that is running at IDE start
  No IDE-internal storage.}
unit lm.config;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Types, fpjson, jsonparser, LazFileUtils, lm.log;

const
  {The standard port of the server. Voted free (4571): not 4500-4599 in
    Sense of a service, and not the port of the TestInsight server.}
  MCP_DEFAULT_PORT = 4571;
  {The character limit for a tool result. The cut through an
    JSON’s result was worse than a short answer.}
  MCP_MAX_RESULT_CHARS = 40000;
  MCP_MIN_PORT = 1024;
  MCP_MAX_PORT = 65535;

type
  TLMConfig = class
  public
    Enabled: Boolean;        {The server may run}
    Port: Integer;
    Token: string;           {'' = no login required}
    AutoStart: Boolean;      {at the IDE start}
    ReadOnly: Boolean;       {writing tools refuse}
    AllowNonLoopback: Boolean; {Requests from outside 127.0.0.1/::1 to}
  {How much the log file writes: 'quiet', 'error', 'warn', 'info',
    'Debug'. The default is 'info'. The word 'quiet' is deliberately missing: lm.log
    knows only the four levels (TLogLevel = (llDebug, llInfo, llWarn, llError))
    and filters with `if aLevel < GLevel then Exit` — the level 'error' is
    It is already the quietest thing that unity can do. Why this must be adjustable: the
    Finding 2026-11-14 in the ongoing IDE was an IDE back question that
    detained a building; which code buffer we write after a plate
    Actually follow, but is only at the level DEBUG in the log.}
  LogLevel: string;
    {path of the file; The folder is created if it is missing.}
    function ConfigFileName: string;
    {Read the file. False and the reason in aErr if it is not read
      (if there is no error: then the defaults apply).}
    function Load(out aErr: string): Boolean;
    function Save(out aErr: string): Boolean;
    function ToJSON: TJSONObject;
    procedure FromJSON(aObj: TJSONObject);
    {Test the values and set them up. Gives the corrections as text
      back ('' = nothing to correct).}
    function Normalize: string;
    constructor Create;
  end;

{The one instance of settings (will be at the initialization of the
  Packet unit generated and released in finalization.}
function Cfg: TLMConfig;

{The log level text from the setting as lm.log level. Unknown and empty
  mean llInfo — the same default entered by TLMConfig.Normalize.}
function CfgLogLevel: TLogLevel;

{A charge order for the server after saving the settings.}
type
  TLMConfigChangedEvent = procedure of object;
procedure SetOnConfigChanged(aProc: TLMConfigChangedEvent);
procedure NotifyConfigChanged;

{The folder for config.json (IDE profile). Call before the first store.}
procedure SetConfigBaseDir(const aDir: string);

{The writable path of the log file (aPreferred, otherwise Temp folder, otherwise)
  ''. lm.log does not create folders.}
function WritableLogFileName(const aPreferred: string): string;
{Same choice with repeal by aOverride — the pure, without environment
  testable half.}
function PickLogFileName(const aPreferred, aOverride: string): string;

implementation

var
  _Cfg: TLMConfig = nil;
  _OnChanged: TLMConfigChangedEvent = nil;
  _ResolvedName: string = '';
  _BaseDir: string = '';   {from the IDE part: the IDE profile (respects --pcp)}

function Cfg: TLMConfig;
begin
  if _Cfg = nil then _Cfg := TLMConfig.Create;
  Result := _Cfg;
end;

function CfgLogLevel: TLogLevel;
begin
  case Cfg.LogLevel of
    'error': Result := llError;
    'warn': Result := llWarn;
    'debug': Result := llDebug;
  else
    Result := llInfo;
  end;
end;

procedure SetOnConfigChanged(aProc: TLMConfigChangedEvent);
begin
  _OnChanged := aProc;
end;

procedure NotifyConfigChanged;
begin
  if _OnChanged <> nil then _OnChanged();
end;

{The folder where lazagent mcp places its file. The IDE knows where you are
  profile (it respects --pcp); lm.config does not know the IDE and can
  Do not ask — the IDE part (lm.controller) says the folder through here.}
procedure SetConfigBaseDir(const aDir: string);
begin
  _BaseDir := aDir;
  _ResolvedName := '';
end;

constructor TLMConfig.Create;
begin
  inherited Create;
  Enabled := True;
  Port := MCP_DEFAULT_PORT;
  Token := '';
  AutoStart := True;
  ReadOnly := False;
  AllowNonLoopback := False;
  LogLevel := 'info';
end;

function TLMConfig.ConfigFileName: string;
var
  d: string;
begin
  if _ResolvedName <> '' then Exit(_ResolvedName);
  d := GetEnvironmentVariable('LAZARUS_CONFIG_DIR');
  if d = '' then
    d := _BaseDir;   {is set by lm.controller: the IDE profile, pay attention to --pcp}
  if d = '' then
    d := GetAppConfigDirUTF8(False);   // Lazarus-ConfigDir: ~/.lazarus
  if (d = '') or not DirectoryExists(d) then
    d := GetEnvironmentVariable('HOME');
  if (d = '') or not DirectoryExists(d) then
    {Last refuge tem folder: without a describable shelf there is
      nowhere a server.log, and a hanging IDE action is then not
      to investigate (finding in the ongoing IDE, 2026-11-14).}
    d := GetTempDir(False);
  Result := IncludeTrailingPathDelimiter(d) + 'lazagent_mcp' + PathDelim + 'config.json';
  _ResolvedName := Result;
end;

{Check if it can be written to the aFile folder without the file
  Touch yourself: Create folders, create a test file and delete it.}
function DirIsWritable(const aFile: string): Boolean;
var
  dir, t: String;
  h: THandle;
begin
  Result := False;
  dir := ExtractFileDir(aFile);
  if dir = '' then Exit;
  if (not DirectoryExists(dir)) and (not ForceDirectories(dir)) then Exit;
  t := dir + PathDelim + '.lazagent_mcp_write_test';
  DeleteFile(t);
  h := FileCreate(t);
  if h = feInvalidHandle then Exit;
  FileClose(h);
  DeleteFile(t);
  Result := True;
end;

{The writable path of the log file. lm.log does not create folders and
  counts failed write attempts only (‘LogIOErrorCount’) — the lines
  They were gone without anyone noticing. Order: express
  Environment `LAZAGENT MCP LOG`, then the preferred path, then the tem folder.
  If there is nothing describable, follow '' - lm.log fuellt then at least the
  Ring buffer for the options page.}
function PickLogFileName(const aPreferred, aOverride: string): string;
var
  alt: String;
begin
  Result := Trim(aOverride);
  if Result <> '' then Exit;
  if (aPreferred <> '') and DirIsWritable(aPreferred) then Exit(aPreferred);
  alt := IncludeTrailingPathDelimiter(GetTempDir(False)) + 'lazagent_mcp' +
    PathDelim + 'server.log';
  if DirIsWritable(alt) then Exit(alt);
  Result := '';
end;

function WritableLogFileName(const aPreferred: string): string;
begin
  {The environment `LAZAGENT MCP LOG` forces the path open - a button for the
    Troubleshooting (same environment will run in end-to-end against the IDE)
    set. The pure selection is in PickLogFileName so that you can
    environment is testable: this FPC (3.2.2) cannot control environment variables
    (neither SetEnvironmentVariable in System/SysUtils nor the units)
    `envvar`/`fpenvvar` present — checked with compiler samples.}
  Result := PickLogFileName(aPreferred, GetEnvironmentVariable('LAZAGENT_MCP_LOG'));
end;

function ReadWholeFile(const aPath: string; out aText: string): Boolean;
var
  s: TFileStream;
begin
  Result := False;
  aText := '';
  if not FileExistsUTF8(aPath) then Exit;
  try
    s := TFileStream.Create(aPath, fmOpenRead or fmShareDenyNone);
    try
      SetLength(aText, s.Size);
      if s.Size > 0 then s.ReadBuffer(aText[1], s.Size);
      Result := True;
    finally s.Free; end;
  except
    aText := '';
    Result := False;
  end;
end;

function WriteWholeFile(const aPath, aText: string): Boolean;
var
  s: TFileStream;
begin
  Result := False;
  try
    ForceDirectories(ExtractFileDir(aPath));
    s := TFileStream.Create(aPath, fmCreate);
    try
      if aText <> '' then s.WriteBuffer(aText[1], Length(aText));
      Result := True;
    finally s.Free; end;
  except
    Result := False;
  end;
end;

function BoolOf(aObj: TJSONObject; const aName: string; aDefault: Boolean): Boolean;
var
  d: TJSONData;
begin
  d := aObj.Find(aName);
  if d = nil then Exit(aDefault);
  case d.JSONType of
    jtBoolean: Result := aObj.Get(aName, aDefault);
    jtString: Result := SameText(aObj.Get(aName, ''), 'true') or (aObj.Get(aName, '') = '1');
    jtNumber: Result := aObj.Get(aName, 0) <> 0;
  else
    Result := aDefault;
  end;
end;

function TLMConfig.ToJSON: TJSONObject;
begin
  Result := TJSONObject.Create;
  Result.Add('enabled', Enabled);
  Result.Add('port', Port);
  Result.Add('token', Token);
  Result.Add('autostart', AutoStart);
  Result.Add('read_only', ReadOnly);
  Result.Add('allow_non_loopback', AllowNonLoopback);
  Result.Add('log_level', LogLevel);
end;

procedure TLMConfig.FromJSON(aObj: TJSONObject);
begin
  if aObj = nil then Exit;
  Enabled := BoolOf(aObj, 'enabled', Enabled);
  Port := aObj.Get('port', Port);
  Token := aObj.Get('token', Token);
  AutoStart := BoolOf(aObj, 'autostart', AutoStart);
  ReadOnly := BoolOf(aObj, 'read_only', ReadOnly);
  AllowNonLoopback := BoolOf(aObj, 'allow_non_loopback', AllowNonLoopback);
  LogLevel := LowerCase(Trim(aObj.Get('log_level', LogLevel)));
end;

function TLMConfig.Normalize: string;
var
  s: TStringList;
begin
  s := TStringList.Create;
  try
    if Port < MCP_MIN_PORT then
    begin
      s.Add('port ' + IntToStr(Port) + ' is below ' + IntToStr(MCP_MIN_PORT) +
        ', using ' + IntToStr(MCP_DEFAULT_PORT));
      Port := MCP_DEFAULT_PORT;
    end
    else if Port > MCP_MAX_PORT then
    begin
      s.Add('port ' + IntToStr(Port) + ' is above ' + IntToStr(MCP_MAX_PORT) +
        ', using ' + IntToStr(MCP_DEFAULT_PORT));
      Port := MCP_DEFAULT_PORT;
    end;
    Token := Trim(Token);
    if (LogLevel <> 'error') and (LogLevel <> 'warn')
      and (LogLevel <> 'info') and (LogLevel <> 'debug') then
    begin
      s.Add('log_level "' + LogLevel + '" is unknown, using "info" ' +
        '(error, warn, info, debug are the choices)');
      LogLevel := 'info';
    end;
    Result := s.Text;
  finally
    s.Free;
  end;
end;

function TLMConfig.Load(out aErr: string): Boolean;
var
  txt: String;
  data: TJSONData;
  obj: TJSONObject;
  fixes: string;
begin
  aErr := '';
  txt := '';
  if not ReadWholeFile(ConfigFileName, txt) then
  begin
    if FileExistsUTF8(ConfigFileName) then
      aErr := 'cannot read ' + ConfigFileName;
    {No file: the defaults apply, this is the normal case at the first start.}
    Exit(True);
  end;
  data := nil;
  try
    try
      data := GetJSON(txt);
    except
      on E: Exception do
      begin
        aErr := 'the config file is not valid JSON (' + E.Message + ')';
        Exit(False);
      end;
    end;
    if data.JSONType <> jtObject then
    begin
      aErr := 'the config file must hold a JSON object';
      Exit(False);
    end;
    obj := TJSONObject(data);
    FromJSON(obj);
    fixes := Normalize;
    if fixes <> '' then
      aErr := 'corrected while loading: ' + Trim(fixes);
    Result := True;
  finally
    data.Free;
  end;
end;

function TLMConfig.Save(out aErr: string): Boolean;
var
  o: TJSONObject;
begin
  aErr := '';
  o := ToJSON;
  try
    if not WriteWholeFile(ConfigFileName, o.FormatJSON) then
    begin
      aErr := 'cannot write ' + ConfigFileName;
      Exit(False);
    end;
    Result := True;
  finally
    o.Free;
  end;
end;

finalization
  FreeAndNil(_Cfg);
  _OnChanged := nil;

end.
