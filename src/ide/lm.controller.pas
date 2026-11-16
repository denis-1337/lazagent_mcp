{ lm.controller – der Apparat hinter dem Paket: Werkzeug-Registry, Server,
  Einstellungs-Anwendung, Auto-Start.

  Der Singleton darf nach der Entladung der Unit nicht wieder erstehen
  (Muster RG-02 aus lazagent la.register.pas): die Marke _ShuttingDown steht
  vor der Freigabe, jeder Zugriff danach gibt nil. Sonst baut ein IDE-Aufruf
  beim Abmelden der Pakete einen Server mit Thread auf, den niemand mehr
  beendet. }

unit lm.controller;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, SyncObjs, Forms,
  lm.tools, lm.config, lm.mcp.server, lm.maintread;

const
  { dieselbe Nummer wie in CHANGELOG.md und im Paket; install_ide.sh schreibt sie
    nach dem Einbau zurueck in lazagent_mcp.lpk, weil die IDE das Paket beim
    Installieren umschreibt und die Versionszeile dabei verschwindet }
  MCP_SERVER_VERSION = '0.10';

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
    { Registry mit allen Werkzeugen bauen (Gruppen A-D). }
    function BuildRegistry: TLMToolRegistry;
    function StartServer(out aErr: string): Boolean;
    procedure StopServer;
    function RestartServer(out aErr: string): Boolean;
    { Einstellungen speichern und den Server neu starten, wenn Port oder
    Einschalter sich geaendert haben. }
    procedure ApplyConfig(aWasEnabled: Boolean; aWasPort: Integer;
      out aErr: string);
    function StatusText: string;
    { Lauscht, wenn die Einstellung "auto-start" an ist; Antwort = '' oder
      der Grund, warum es nicht lauscht. }
    function AutoStart(out aErr: string): Boolean;
    function AutoStartError: string;
    property Registry: TLMToolRegistry read FReg;
    property Server: TMCPServer read FServer;
  end;

{ Der Singleton; nil, wenn die Unit entladen ist. }
function MCPController: TLMController;

{ Fahrt herunter: Marke setzen, Server anhalten, Apparat freigeben.
  Mehrmaliger Aufruf ist ungefaehrlich. }
procedure ShutdownMCPController;

implementation

uses
  lm.log, lm.ideapi, lm.tools.fs, lm.tools.run, lm.tools.ide,
  lm.tools.code, lm.tools.proj;

var
  _Controller: TLMController = nil;
  _ShuttingDown: Boolean = False;
  _CfgInitErr: string;

{ --------------- die Uebernahme der IDE-Schreibwege ---------------
  write_file und edit_file fragen die IDE, ob sie die Datei durch ihren
  Editor-Puffer schreibt (Undo-Stapel und "geaendert"-Markierung stimmen),
  und melden nach einem eignen Platten-Schreiben den Code-Puffer zurueck.
  Beide Hooks laufen im Request-Thread, die IDE-Arbeit gehoert in den
  IDE-Hauptthread: der Uebertrag tut den Handoff. }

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
    if not RunOnMainThread(@_Sync.RunWrite) then
      LogLn(llWarn, 'lm.controller: the editor write for "' + aFileName +
        '" was refused (the IDE did not answer in time or is closing)')
    else
      Result := _Sync.FResult;
  finally
    _Sync.FLck.Leave;
  end;
end;

{ ---------------- TLMController ---------------- }

constructor TLMController.Create;
begin
  inherited Create;
  FLck := TCriticalSection.Create;
  FAutoStartErr := '';
  if _Sync = nil then _Sync := TLMIDESync.Create;
  { Log: eine Datei neben der Config plus der Ring-Puffer, den die
    Optionen-Seite zeigt. Ohne diesen Aufruf entstünde keine Log-Datei und die
    Seiten-Haelfte bliebe leer (lm.log hat ohne LogInit keinen Puffer). } 
  { Der Log-Pfad wird geprueft, nicht geraten: lm.log legt keine Ordner an und
    zaehlt fehlgeschlagene Schreibversuche nur (`LogIOErrorCount`). Befund in
    der laufenden IDE (2026-11-14): es gab nirgends eine server.log, und die
    haengende IDE-Aktion bei build_project war damit nicht zu untersuchen. }
  LogInit(WritableLogFileName(IncludeTrailingPathDelimiter(
    ExtractFileDir(Cfg.ConfigFileName)) + 'server.log'), CfgLogLevel, 400);
  { Die erste Zeile nennt den Ort — die Datei weist sich damit selbst aus. }
  LogLn(llInfo, 'lazagent_mcp: the log file is ' + LogFileForTesting);
  FReg := BuildRegistry;
  WireFileToolHooks;
  FServer := TMCPServer.Create(FReg, Cfg, MCP_SERVER_VERSION);
  { Kein Idle-Handler, kein Warteln auf "IDE fertig": das Abhoeren auf einem
    Port braucht nichts von der IDE, und ein Request kommt fruehestens, wenn
    ein Agent die Adresse kennt. Was die IDE braucht (Handoffs in ihren
    Hauptthread), stellt sich von selbst her, sobald ihre Meldeschleife laeuft. }
  if Cfg.Enabled and Cfg.AutoStart then
    FAutoStartErr := AutoStartOnce;
end;

destructor TLMController.Destroy;
begin
  StopServer;
  FreeAndNil(FServer);
  { Die Registry fuehrt der Server nicht mit sich: sie bleibt auch nach dem
    Serverstopp erhalten, damit ein Neustart dieselben Werkzeuge nutzt. }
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

{ Der Haken nach einem eigenen Platten-Schreibvorgang bleibt lm.tools.ide: die
  Einheit setzt ihn beim Laden der Einheit (initialization) und nimmt ihn beim
  Entladen wieder ab. Zwei Installationen (hier und dort) hätten zur Folge,
  dass die Zähler in lm.tools.ide unbewegt blieben und die genaue Ursache
  (Puffer vorhanden? eigene ungespeicherte Änderungen?) nirgends stünde. }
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
  { Read-only und Token wirken ohne Neustart: sie werden bei jedem Request
    und vor jedem schreibenden Werkzeug gelesen. }
  { Die Log-Stufe wirkt ebenfalls ohne Neustart. Ohne diesen Aufruf bliebe sie
    bis zum naechsten IDE-Start die alte, und die Fehlersuche in einer laufenden
    IDE (Befund 2026-11-14: eine IDE-Rueckfrage hielt einen Bau fest) ware nur
    mit IDE-Neustart moeglich. }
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
  { Die Einstellungsdatei frueh lesen: die Optionen-Seite und der Auto-Start
    sollen denselben Stand sehen. Ein Lesefehler stoppt das Paket nicht -
    die Defaulte gelten dann, und die Optionen-Seite nennt den Grund. }
  Cfg.Load(_CfgInitErr);

finalization
  { Die Marke VOR der Freigabe: was danach den Singleton aufruft, bekommt nil
    und kein neu aufgebautes Gespann aus Server und Thread. }
  ShutdownMCPController;
  FreeAndNil(_Sync);

end.
