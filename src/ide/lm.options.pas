{ lm.options – eine Seite unter Werkzeuge > Optionen > Umgebung.

  Felder: Server ein, Auto-Start, Port, Token, Read-only, ferne Absender
  erlauben; dazu Status, Start/Stop und der letzte Inhalt des Protokolls.

  Die Seite liest und schreibt die eigne Einstellungsdatei (lm.config), nicht
  die IDE-Optionen: die IDE kennt unsere Felder nicht, und ein zweiter Ort fuer
  dieselbe Einstellung waer eine Falle. }

unit lm.options;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Controls, StdCtrls, ExtCtrls, Graphics,
  IDEOptionsIntf, IDEOptEditorIntf,
  lm.config;

const
  { Die Nummer der Seite in der Gruppe "Umgebung". Frei gewaehlt; lazagent
    benutzt 2026 ff., diese Nummer liegt bewusst daneben. }
  LAZAGENT_MCP_OPTIONS_ID = 2140;

type
  TLMOptionsFrame = class(TAbstractIDEOptionsEditor)
  private
    FEnabled: TCheckBox;
    FAutoStart: TCheckBox;
    FPort: TEdit;
    FToken: TEdit;
    FGenToken: TButton;
    FReadOnly: TCheckBox;
    FNonLoopback: TCheckBox;
    FLogLevel: TComboBox;
    FStatus: TLabel;
    FStartBtn: TButton;
    FStopBtn: TButton;
    FLog: TMemo;
    FRefreshLog: TButton;
    FOldEnabled: Boolean;
    FOldPort: Integer;
    FNotice: TLabel;
    procedure BuildUI;
    procedure OnGenToken(Sender: TObject);
    procedure OnStart(Sender: TObject);
    procedure OnStop(Sender: TObject);
    procedure OnRefreshLog(Sender: TObject);
    procedure RefreshStatus;
    function NewLbl(const aText: string; aY: Integer): TLabel;
    function NewCheck(const aName, aText: string; aY: Integer): TCheckBox;
    function RandomToken: string;
  public
    constructor Create(AOwner: TComponent); override;
    function GetTitle: String; override;
    procedure Setup(ADialog: TAbstractOptionsEditorDialog); override;
    procedure ReadSettings(AOptions: TAbstractIDEOptions); override;
    procedure WriteSettings(AOptions: TAbstractIDEOptions); override;
    class function SupportedOptionsClass: TAbstractIDEOptionsClass; override;
  end;

implementation

{$R *.lfm}

uses
  Math, fpjson, jsonparser, lazutf8,
  lm.log, lm.controller;

{ ---------------- Aufbau ---------------- }

constructor TLMOptionsFrame.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  BuildUI;
end;

function TLMOptionsFrame.NewLbl(const aText: string; aY: Integer): TLabel;
begin
  Result := TLabel.Create(Self);
  Result.Parent := Self;
  Result.Left := 8;
  Result.Top := aY;
  Result.Caption := aText;
end;

function TLMOptionsFrame.NewCheck(const aName, aText: string;
  aY: Integer): TCheckBox;
begin
  Result := TCheckBox.Create(Self);
  Result.Parent := Self;
  Result.Name := aName;
  Result.Left := 12;
  Result.Top := aY;
  Result.Width := 560;
  Result.Caption := aText;
end;

procedure TLMOptionsFrame.BuildUI;
var
  y: Integer;
  p: Integer;
begin
  y := 10;
  FEnabled := NewCheck('lmcpEnabled',
    'MCP-Server im IDE-Prozess laufen lassen', y);
  Inc(y, 24);
  FAutoStart := NewCheck('lmcpAutoStart',
    'beim Start der IDE anlaufen', y);
  Inc(y, 24);
  FReadOnly := NewCheck('lmcpReadOnly',
    'Read-only: kein Werkzeug darf schreiben (Editor, Dateien, Optionen)', y);
  Inc(y, 30);

  NewLbl('Port (nur 127.0.0.1 wird bedient, andere Absender bekommen 403)', y);
  Inc(y, 18);
  FPort := TEdit.Create(Self);
  FPort.Parent := Self;
  FPort.Name := 'lmcpPort';
  FPort.Left := 12;
  FPort.Top := y;
  FPort.Width := 90;
  FPort.Text := IntToStr(MCP_DEFAULT_PORT);
  Inc(y, 32);

  NewLbl('Token (leer = keine Prüfung; sonst "Authorization: Bearer <token>")', y);
  Inc(y, 18);
  FToken := TEdit.Create(Self);
  FToken.Parent := Self;
  FToken.Name := 'lmcpToken';
  FToken.Left := 12;
  FToken.Top := y;
  FToken.Width := 420;
  FGenToken := TButton.Create(Self);
  FGenToken.Parent := Self;
  FGenToken.Name := 'lmcpGenToken';
  FGenToken.Left := 444;
  FGenToken.Top := y - 1;
  FGenToken.Width := 120;
  FGenToken.Caption := 'neues Token';
  FGenToken.OnClick := @OnGenToken;
  Inc(y, 32);

  FNonLoopback := NewCheck('lmcpNonLoopback',
    'Achtung: auch Absender ausserhalb von 127.0.0.1 zulassen ' +
    '(der Server bindet nicht an 127.0.0.1; ohne Token ist das offen)', y);
  Inc(y, 30);

  NewLbl('Log-Stufe (server.log neben den Einstellungen; debug zeigt auch, was '
    + 'die IDE mit ihren Code-Puffern macht)', y);
  Inc(y, 18);
  FLogLevel := TComboBox.Create(Self);
  FLogLevel.Parent := Self;
  FLogLevel.Name := 'lmcpLogLevel';
  FLogLevel.Left := 12;
  FLogLevel.Top := y;
  FLogLevel.Width := 120;
  FLogLevel.Style := csDropDownList;
  FLogLevel.Items.CommaText := 'debug,info,warn,error';
  Inc(y, 32);

  FStatus := NewLbl('Status: -', y);
  FStatus.Font.Style := [fsBold];
  Inc(y, 20);
  FStartBtn := TButton.Create(Self);
  FStartBtn.Parent := Self;
  FStartBtn.Name := 'lmcpStart';
  FStartBtn.Left := 12;
  FStartBtn.Top := y;
  FStartBtn.Width := 140;
  FStartBtn.Caption := 'Server starten';
  FStartBtn.OnClick := @OnStart;
  FStopBtn := TButton.Create(Self);
  FStopBtn.Parent := Self;
  FStopBtn.Name := 'lmcpStop';
  FStopBtn.Left := 160;
  FStopBtn.Top := y;
  FStopBtn.Width := 140;
  FStopBtn.Caption := 'Server stoppen';
  FStopBtn.OnClick := @OnStop;
  FRefreshLog := TButton.Create(Self);
  FRefreshLog.Parent := Self;
  FRefreshLog.Name := 'lmcpRefreshLog';
  FRefreshLog.Left := 308;
  FRefreshLog.Top := y;
  FRefreshLog.Width := 140;
  FRefreshLog.Caption := 'Protokoll holen';
  FRefreshLog.OnClick := @OnRefreshLog;
  Inc(y, 30);

  FNotice := NewLbl('Nach OK wirkt die Einstellung: ein geaenderter Port ' +
    'startet den Server neu.', y);
  Inc(y, 22);

  p := 120;
  FLog := TMemo.Create(Self);
  FLog.Parent := Self;
  FLog.Name := 'lmcpLog';
  FLog.Left := 12;
  FLog.Top := y;
  FLog.Width := 552;
  FLog.Height := Height - y - p;
  FLog.Anchors := [akLeft, akTop, akRight, akBottom];
  FLog.ReadOnly := True;
  FLog.ScrollBars := ssVertical;
  FLog.Lines.Text := '(noch kein Protokoll)';
end;

function TLMOptionsFrame.RandomToken: string;
var
  i: Integer;
  const
    ALPHA = 'abcdefghijkmnopqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789';
begin
  Randomize;
  Result := '';
  for i := 1 to 40 do
    Result += ALPHA[1 + Random(Length(ALPHA))];
end;

{ ---------------- die Pflichtstuecke des IDE-Dialogs ---------------- }

function TLMOptionsFrame.GetTitle: String;
begin
  Result := 'lazagent_mcp';
end;

procedure TLMOptionsFrame.Setup(ADialog: TAbstractOptionsEditorDialog);
begin
  { Der Dialog braucht nichts von uns; die Seite arbeitet mit der eignen Datei. }
end;

class function TLMOptionsFrame.SupportedOptionsClass: TAbstractIDEOptionsClass;
begin
  { TEnvironmentOptions liegt in einer IDE-internen Unit; ueber die
    registrierte Gruppe holen (Muster wie bei lazagent). }
  Result := IDEEditorGroups.GetByIndex(GroupEnvironment)^.GroupClass;
end;

procedure TLMOptionsFrame.RefreshStatus;
var
  c: TLMController;
begin
  c := MCPController;
  if c = nil then
    FStatus.Caption := 'Status: der Server-Laufapparat ist nicht aufgebaut'
  else
    FStatus.Caption := 'Status: ' + c.StatusText;
end;

procedure TLMOptionsFrame.ReadSettings(AOptions: TAbstractIDEOptions);
var
  e: string;
  i: Integer;
begin
  if not Cfg.Load(e) then
    FNotice.Caption := 'Die Einstellungsdatei konnte nicht gelesen werden (' +
      e + '); die Defaulte gelten.';
  FEnabled.Checked := Cfg.Enabled;
  FAutoStart.Checked := Cfg.AutoStart;
  FReadOnly.Checked := Cfg.ReadOnly;
  FNonLoopback.Checked := Cfg.AllowNonLoopback;
  i := FLogLevel.Items.IndexOf(LowerCase(Cfg.LogLevel));
  if i < 0 then i := 1;   { 'info' — derselbe Default wie TLMConfig.Normalize }
  FLogLevel.ItemIndex := i;
  FPort.Text := IntToStr(EnsureRange(Cfg.Port, MCP_MIN_PORT, MCP_MAX_PORT));
  FToken.Text := Cfg.Token;
  FOldEnabled := Cfg.Enabled;
  FOldPort := Cfg.Port;
  RefreshStatus;
  FLog.Lines.Text := LogBufferAsString;
end;

procedure TLMOptionsFrame.WriteSettings(AOptions: TAbstractIDEOptions);
var
  c: TLMController;
  e: string;
  pe, pp: Boolean;
  n: Int64;
  portok: Boolean;
  i: Integer;
begin
  { Das Port-Feld ist ein freies Feld, kein Zahlenfeld: die Einheit Spins ist
    nicht Teil der IDE-Basis, und ein eigenes Feld haette eine weitere
    Paket-Abhaengigkeit im IDE-Bau bedeutet. }
  n := StrToInt64Def(Trim(FPort.Text), -1);
  portok := (n >= MCP_MIN_PORT) and (n <= MCP_MAX_PORT);
  if not portok then
    FNotice.Caption := 'Das Port ist keine Zahl im Bereich ' +
      IntToStr(MCP_MIN_PORT) + '-' + IntToStr(MCP_MAX_PORT) +
      '; das alte Port ' + IntToStr(Cfg.Port) + ' bleibt.';

  pe := FEnabled.Checked;
  pp := FAutoStart.Checked;
  Cfg.Enabled := pe;
  Cfg.AutoStart := pp;
  Cfg.ReadOnly := FReadOnly.Checked;
  Cfg.AllowNonLoopback := FNonLoopback.Checked;
  if FLogLevel.ItemIndex >= 0 then
    Cfg.LogLevel := LowerCase(FLogLevel.Items[FLogLevel.ItemIndex]);
  if portok then Cfg.Port := n;
  Cfg.Token := Trim(FToken.Text);
  c := MCPController;
  if c = nil then
  begin
    { Kein Apparat: nur speichern, damit der naechste IDE-Start die Werte hat. }
    if not Cfg.Save(e) then
      FNotice.Caption := 'Die Einstellungen konnten nicht geschrieben werden: ' + e;
    Exit;
  end;
  c.ApplyConfig(FOldEnabled, FOldPort, e);
  if e <> '' then
    FNotice.Caption := e
  else if portok then
    FNotice.Caption := 'Gespeichert: ' + Cfg.ConfigFileName;
  RefreshStatus;
end;

{ ---------------- die Knöpfe ---------------- }

procedure TLMOptionsFrame.OnGenToken(Sender: TObject);
begin
  FToken.Text := RandomToken;
  FNotice.Caption := 'Das neue Token gilt erst nach OK - vorher kopieren.';
end;

procedure TLMOptionsFrame.OnStart(Sender: TObject);
var
  c: TLMController;
  e: string;
begin
  c := MCPController;
  if c = nil then
  begin
    FNotice.Caption := 'Der Server-Laufapparat ist nicht aufgebaut.';
    Exit;
  end;
  if c.StartServer(e) then
    FNotice.Caption := 'Der Server lauscht.'
  else
    FNotice.Caption := 'Start fehlgeschlagen: ' + e;
  RefreshStatus;
end;

procedure TLMOptionsFrame.OnStop(Sender: TObject);
var
  c: TLMController;
begin
  c := MCPController;
  if c = nil then
  begin
    FNotice.Caption := 'Der Server-Laufapparat ist nicht aufgebaut.';
    Exit;
  end;
  c.StopServer;
  FNotice.Caption := 'Der Server steht.';
  RefreshStatus;
end;

procedure TLMOptionsFrame.OnRefreshLog(Sender: TObject);
begin
  FLog.Lines.Text := LogBufferAsString;
  { Die Zahl im Merkblatt ist der Nachweis fuer den Klick: ohne sie ist nicht
    zu unterscheiden zwischen "Knopf wirkt nicht" und "Puffer ist duenn". }
  FNotice.Caption := Format(
    'Protokoll: %d Zeilen aus dem Speicher, %d fehlgeschlagene Schreibversuche, Datei: %s',
    [LogBufferLineCount, LogIOErrorCount, LogFileForTesting]);
end;

end.
