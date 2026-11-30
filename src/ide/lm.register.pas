{ SPDX-License-Identifier: Apache-2.0 }
{lm.register – the registration of the package with the IDE.

  What happens: the running apparatus (registry + server) is set up, which has a
  Options page is logged in under "Environment" and the Auto-Start is seated as
  Idle handler on the device of the package (the IDE is not yet at the parcel store)
  Finished, so not here.

  Discharge (finding RG-02 from lazagent): the brand for the handoffs and the
  Mark on Singleton BEFORE any release. Otherwise, the IDE builds when logging out of the
  packets (store layout, packet discharge) the apparatus, and the
  Server acceptance thread survives the unit.}

unit lm.register;

{$mode objfpc}{$H+}

interface

procedure Register;

implementation

uses
  Classes, SysUtils,
  IDEOptionsIntf, IDEOptEditorIntf, LazIDEIntf,
  lm.options, lm.controller, lm.config, lm.maintread, lm.log;

var
  _RegErr: string;

procedure Register;
var
  c: TLMController;
  e: string;
begin
  {Where the file belongs, only the IDE knows: your profile respects --pcp. Introduction
  Loading the unit (initialization) is `LazarusIDE` still nil, so the
  Folder first named here and re-read the file – otherwise it will last
  config.json in the home folder and the server.log is missing in the IDE profile.}
  if (LazarusIDE <> nil) and (LazarusIDE.GetPrimaryConfigPath <> '') then
  begin
    SetConfigBaseDir(LazarusIDE.GetPrimaryConfigPath);
    Cfg.Load(e);
  end;

  c := MCPController;
  if c = nil then
  begin
    LogLn(llWarn, 'lm.register: the IDE registers this package after the unit ' +
      'was unloaded; nothing is registered a second time');
    Exit;
  end;

  RegisterIDEOptionsEditor(GroupEnvironment, TLMOptionsFrame,
    LAZAGENT_MCP_OPTIONS_ID);

  {The car start has already run in the apparatus; Here's just the reason
    Under the protocol if something was in the way.}
  if (c.AutoStartError <> '') then
    LogLn(llError, 'lm.register: the server did not start automatically: ' +
      c.AutoStartError)
  else
    c.AutoStart(_RegErr);

  if Cfg.Enabled then
    LogLn(llInfo, 'lm.register: lazagent_mcp ' + MCP_SERVER_VERSION +
      ' is loaded; server ' + c.StatusText +
      (', settings: ' + Cfg.ConfigFileName))
  else
    LogLn(llInfo, 'lm.register: lazagent_mcp ' + MCP_SERVER_VERSION +
      ' is loaded but switched off (Tools > Options > Environment > ' +
      'lazagent_mcp)');
end;

finalization
  {Order is intention: first refuse the handoffs (continuous)
    Request threads give up their waiting IDE calls, then the server
    Stop and release.}
  RefuseMainThreadHandoffs;
  ShutdownMCPController;

end.
