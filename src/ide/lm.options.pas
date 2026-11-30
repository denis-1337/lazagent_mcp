{ SPDX-License-Identifier: Apache-2.0 }
{lm.options – a page under Tools > Options > Environment.

  Fields: Server on, Auto-Start, Port, Token, Read-only, remote sender
  status, start/stop and the last content of the protocol.

  The page reads and writes its own settings file (lm.config), not
  the IDE options: the IDE does not know our fields, and a second place for
  The same attitude would be a trap.}

unit lm.options;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Controls, StdCtrls, ExtCtrls, Graphics,
  IDEOptionsIntf, IDEOptEditorIntf,
  lm.config;

const
  {The number of the page in the Environment group. freely chosen; Lazagent
    uses 2026 ff., this number is deliberately wrong.}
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

{---------------- Structure ----------------}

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
    'Run the MCP server inside the IDE process', y);
  Inc(y, 24);
  FAutoStart := NewCheck('lmcpAutoStart',
    'start automatically with the IDE', y);
  Inc(y, 24);
  FReadOnly := NewCheck('lmcpReadOnly',
    'Read-only: no tool may write (editor, files, options)', y);
  Inc(y, 30);

  NewLbl('Port (only 127.0.0.1 is served; other senders get 403)', y);
  Inc(y, 18);
  FPort := TEdit.Create(Self);
  FPort.Parent := Self;
  FPort.Name := 'lmcpPort';
  FPort.Left := 12;
  FPort.Top := y;
  FPort.Width := 90;
  FPort.Text := IntToStr(MCP_DEFAULT_PORT);
  Inc(y, 32);

  NewLbl('Token (empty = no check; otherwise "Authorization: Bearer <token>")', y);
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
  FGenToken.Caption := 'new token';
  FGenToken.OnClick := @OnGenToken;
  Inc(y, 32);

  FNonLoopback := NewCheck('lmcpNonLoopback',
    'Warning: also allow senders outside 127.0.0.1 ' +
    '(the server does not bind to 127.0.0.1; without a token this is open)', y);
  Inc(y, 30);

  NewLbl('Log level (server.log next to the settings; debug also shows what '
    + 'the IDE does with its code buffers)', y);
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
  FStartBtn.Caption := 'Start server';
  FStartBtn.OnClick := @OnStart;
  FStopBtn := TButton.Create(Self);
  FStopBtn.Parent := Self;
  FStopBtn.Name := 'lmcpStop';
  FStopBtn.Left := 160;
  FStopBtn.Top := y;
  FStopBtn.Width := 140;
  FStopBtn.Caption := 'Stop server';
  FStopBtn.OnClick := @OnStop;
  FRefreshLog := TButton.Create(Self);
  FRefreshLog.Parent := Self;
  FRefreshLog.Name := 'lmcpRefreshLog';
  FRefreshLog.Left := 308;
  FRefreshLog.Top := y;
  FRefreshLog.Width := 140;
  FRefreshLog.Caption := 'Fetch log';
  FRefreshLog.OnClick := @OnRefreshLog;
  Inc(y, 30);

  FNotice := NewLbl('After OK the setting takes effect: a changed port ' +
    'restarts the server.', y);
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
  FLog.Lines.Text := '(no log yet)';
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

{------------------------------------------------------------------}

function TLMOptionsFrame.GetTitle: String;
begin
  Result := 'lazagent_mcp';
end;

procedure TLMOptionsFrame.Setup(ADialog: TAbstractOptionsEditorDialog);
begin
  {Dialogue needs nothing from us; The page works with its own file.}
end;

class function TLMOptionsFrame.SupportedOptionsClass: TAbstractIDEOptionsClass;
begin
  {TEnvironmentOptions is located in an IDE-internal unit;
    Get a registered group (pattern as with lazagent).}
  Result := IDEEditorGroups.GetByIndex(GroupEnvironment)^.GroupClass;
end;

procedure TLMOptionsFrame.RefreshStatus;
var
  c: TLMController;
begin
  c := MCPController;
  if c = nil then
    FStatus.Caption := 'Status: the server runtime is not built'
  else
    FStatus.Caption := 'Status: ' + c.StatusText;
end;

procedure TLMOptionsFrame.ReadSettings(AOptions: TAbstractIDEOptions);
var
  e: string;
  i: Integer;
begin
  if not Cfg.Load(e) then
    FNotice.Caption := 'The settings file could not be read (' +
      e + '); the defaults apply.';
  FEnabled.Checked := Cfg.Enabled;
  FAutoStart.Checked := Cfg.AutoStart;
  FReadOnly.Checked := Cfg.ReadOnly;
  FNonLoopback.Checked := Cfg.AllowNonLoopback;
  i := FLogLevel.Items.IndexOf(LowerCase(Cfg.LogLevel));
  if i < 0 then i := 1;   {'info' — same default as TLMConfig.Normalize}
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
  {The port field is a free field, not a number field: the unit spins is
    not part of the IDE base, and a separate field would have another
    package dependency in the IDE build.}
  n := StrToInt64Def(Trim(FPort.Text), -1);
  portok := (n >= MCP_MIN_PORT) and (n <= MCP_MAX_PORT);
  if not portok then
    FNotice.Caption := 'The port is not a number in the range ' +
      IntToStr(MCP_MIN_PORT) + '-' + IntToStr(MCP_MAX_PORT) +
      '; the old port ' + IntToStr(Cfg.Port) + ' remains.';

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
    {No device: just save so that the next IDE start has the values.}
    if not Cfg.Save(e) then
      FNotice.Caption := 'The settings could not be written: ' + e;
    Exit;
  end;
  c.ApplyConfig(FOldEnabled, FOldPort, e);
  if e <> '' then
    FNotice.Caption := e
  else if portok then
    FNotice.Caption := 'Saved: ' + Cfg.ConfigFileName;
  RefreshStatus;
end;

{--------------------------------------------------}

procedure TLMOptionsFrame.OnGenToken(Sender: TObject);
begin
  FToken.Text := RandomToken;
  FNotice.Caption := 'The new token takes effect only after OK - copy it first.';
end;

procedure TLMOptionsFrame.OnStart(Sender: TObject);
var
  c: TLMController;
  e: string;
begin
  c := MCPController;
  if c = nil then
  begin
    FNotice.Caption := 'The server runtime is not built.';
    Exit;
  end;
  if c.StartServer(e) then
    FNotice.Caption := 'The server is listening.'
  else
    FNotice.Caption := 'Start failed: ' + e;
  RefreshStatus;
end;

procedure TLMOptionsFrame.OnStop(Sender: TObject);
var
  c: TLMController;
begin
  c := MCPController;
  if c = nil then
  begin
    FNotice.Caption := 'The server runtime is not built.';
    Exit;
  end;
  c.StopServer;
  FNotice.Caption := 'The server is stopped.';
  RefreshStatus;
end;

procedure TLMOptionsFrame.OnRefreshLog(Sender: TObject);
begin
  FLog.Lines.Text := LogBufferAsString;
  {The number in the leaflet is the proof of the click: without it is not
    distinguish between "button does not work" and "buffer is thin".}
  FNotice.Caption := Format(
    'Log: %d lines from memory, %d failed write attempts, file: %s',
    [LogBufferLineCount, LogIOErrorCount, LogFileForTesting]);
end;

end.
