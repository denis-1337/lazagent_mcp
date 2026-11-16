{ lazagent_mcp – lm.config (Ebene 4)
  Die Einstellungen des MCP-Servers: an, Port, Token, Auto-Start, nur-lesen.
  Ablage: <Config-Ordner der IDE>/lazagent_mcp/config.json.

  Die IDE selber legt ihre Optionen in einer XML-Ablage der Sitzung ab; ein
  `GetXMLConfig` ist in Lazarus 4.8.0 **nicht** als oeffentliche Funktion
  erreichbar (geprueft: kein Treffer im ganzen Lazarus-Baum). Dieselbe Wirkung
  hier: eine eigene Datei im Config-Ordner der IDE, gelesen und geschrieben mit
  `GetAppConfigDirUTF8(False)` (~/.lazarus bzw. %LOCALAPPDATA%\lazarus) –
  dasselbe Muster, das lazagent benutzt. Der Vorteil: die Datei ist von aussen
  lesbar (Test, Fehlersuche), und ein Paket, das beim IDE-Start laeuft, braucht
  dafuer keine IDE-interne Ablage. }
unit lm.config;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Types, fpjson, jsonparser, LazFileUtils, lm.log;

const
  { Der Standard-Hafen des Servers. Frei gewaehlt (4571): nicht 4500-4599 im
    Sinne eines Dienstes, und nicht der Hafen des TestInsight-Servers. }
  MCP_DEFAULT_PORT = 4571;
  { Die Zeichen-Grenze fuer ein Werkzeug-Ergebnis. Der Schnitt durch ein
    JSON-Ergebnis waer schlimmer als eine kurze Antwort. }
  MCP_MAX_RESULT_CHARS = 40000;
  MCP_MIN_PORT = 1024;
  MCP_MAX_PORT = 65535;

type
  TLMConfig = class
  public
    Enabled: Boolean;        { der Server darf laufen }
    Port: Integer;
    Token: string;           { '' = keine Anmeldung noetig }
    AutoStart: Boolean;      { beim IDE-Start an }
    ReadOnly: Boolean;       { schreibende Werkzeuge verweigern }
    AllowNonLoopback: Boolean; { Anfragen von ausserhalb 127.0.0.1/::1 zu }
  { Wie viel die Log-Datei mitschreibt: 'quiet', 'error', 'warn', 'info',
    'debug'. Der Default ist 'info'. Der Wort 'quiet' fehlt bewusst: lm.log
    kennt nur die vier Stufen (TLogLevel = (llDebug, llInfo, llWarn, llError))
    und filtert mit `if aLevel < GLevel then Exit` — die stufe 'error' ist
    bereits das stillste, was die Einheit kann. Warum das einstellbar sein muss: der
    Befund von 2026-11-14 in der laufenden IDE war eine IDE-Rueckfrage, die
    einen Bau festhielt; welche code-Puffer wir nach einem Platten-Schreiben
    tatsaechlich nachziehen, steht aber nur auf der Stufe DEBUG im Log. }
  LogLevel: string;
    { Pfad der Datei; der Ordner wird angelegt, wenn er fehlt. }
    function ConfigFileName: string;
    { Liest die Datei. False und der Grund in aErr, wenn sie nicht zu lesen ist
      (existiert nicht ist kein Fehler: dann gelten die Defaults). }
    function Load(out aErr: string): Boolean;
    function Save(out aErr: string): Boolean;
    function ToJSON: TJSONObject;
    procedure FromJSON(aObj: TJSONObject);
    { Prueft die Werte und richtet sie ein. Gibt die Korrekturen als Text
      zurueck ('' = nichts zu korrigieren). }
    function Normalize: string;
    constructor Create;
  end;

{ Die eine Instanz der Einstellungen (wird bei der Initialisierung der
  Paket-Einheit erzeugt und in der Finalization freigegeben). }
function Cfg: TLMConfig;

{ Der Log-Stufen-Text aus der Einstellung als lm.log-Stufe. Unbekannt und leer
  bedeuten llInfo — derselbe Default, den `TLMConfig.Normalize` einträgt. }
function CfgLogLevel: TLogLevel;

{ Ein Ladeauftrag fuer den Server nach dem Sparen der Einstellungen. }
type
  TLMConfigChangedEvent = procedure of object;
procedure SetOnConfigChanged(aProc: TLMConfigChangedEvent);
procedure NotifyConfigChanged;

{ Der Ordner fuer config.json (IDE-Profil). Vor dem ersten Laden nennen. }
procedure SetConfigBaseDir(const aDir: string);

{ Der beschreibbare Pfad der Log-Datei (aPreferred, sonst Temp-Ordner, sonst
  ''). lm.log legt keine Ordner an. }
function WritableLogFileName(const aPreferred: string): string;
{ Dieselbe Wahl mit der Aufhebung durch aOverride — die reine, ohne Umgebung
  testbare Haelfte. }
function PickLogFileName(const aPreferred, aOverride: string): string;

implementation

var
  _Cfg: TLMConfig = nil;
  _OnChanged: TLMConfigChangedEvent = nil;
  _ResolvedName: string = '';
  _BaseDir: string = '';   { vom IDE-Teil genannt: das IDE-Profil (achtet --pcp) }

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

{ Der Ordner, in dem lazagent_mcp seine Datei ablegt. Die IDE weiss, wo ihr
  Profil liegt (sie achtet --pcp); lm.config kennt die IDE nicht und kann sie
  nicht fragen — der IDE-Teil (lm.controller) sagt den Ordner hier durch. }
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
    d := _BaseDir;   { wird von lm.controller gesetzt: das IDE-Profil, achtet --pcp }
  if d = '' then
    d := GetAppConfigDirUTF8(False);   // Lazarus-ConfigDir: ~/.lazarus
  if (d = '') or not DirectoryExists(d) then
    d := GetEnvironmentVariable('HOME');
  if (d = '') or not DirectoryExists(d) then
    { Letzte Zuflucht Temp-Ordner: ohne eine beschreibbare Ablage gibt es
      nirgends eine server.log, und eine haengende IDE-Aktion ist dann nicht
      zu untersuchen (befund in der laufenden IDE, 2026-11-14). }
    d := GetTempDir(False);
  Result := IncludeTrailingPathDelimiter(d) + 'lazagent_mcp' + PathDelim + 'config.json';
  _ResolvedName := Result;
end;

{ Prueft, ob in den Ordner von aFile geschrieben werden kann, ohne die Datei
  selbst anzufassen: Ordner anlegen, eine Testdatei anlegen und loeschen. }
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

{ Der beschreibbare Pfad der Log-Datei. lm.log legt keine Ordner an und
  zaehlt fehlgeschlagene Schreibversuche nur (`LogIOErrorCount`) — die Zeilen
  waren dann weg, ohne dass jemand es merkte. Reihenfolge: ausdrueckliche
  Umgebung `LAZAGENT_MCP_LOG`, dann der Vorzugspfad, dann der Temp-Ordner.
  Gibt es nichts Beschreibbares, folgt '' — lm.log fuellt dann immerhin den
  Ring-Puffer fuer die Optionen-Seite. }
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
  { Die Umgebung `LAZAGENT_MCP_LOG` zwingt den Pfad auf — ein Knopf fuer die
    Fehlersuche (dieselbe Umgebung wird im End-zu-End-Lauf gegen die IDE
    gesetzt). Die reine Auswahl steckt in PickLogFileName, damit sie ohne
    Umgebung testbar ist: dieses FPC (3.2.2) kann Umgebungsvariablen nicht
    setzen (weder `SetEnvironmentVariable` in System/SysUtils noch die Einheiten
    `envvar`/`fpenvvar` vorhanden — mit Compilier-Proben geprueft). }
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
    { Keine Datei: die Defaults gelten, das ist der Normalfall beim ersten Start. }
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
