{ lm.register – die Anmeldung des Pakets bei der IDE.

  Was passiert: der Laufapparat (Registry + Server) wird aufgebaut, die eine
  Optionen-Seite wird unter "Umgebung" angemeldet, und der Auto-Start sitzt als
  Idle-Handler am Apparat des Pakets (die IDE ist beim Paket-Laden noch nicht
  fertig, deshalb nicht hier).

  Entladung (Befund RG-02 aus lazagent): die Marke fuer die Handoffs und die
  Marke am Singleton VOR jede Freigabe. Sonst baut die IDE beim Abmelden der
  Pakete (Layout speichern, Paket-Entladung) den Apparat neu auf, und der
  Annahme-Thread des Servers ueberlebt die Unit. }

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
  { Wohin die Datei gehoert, weiss nur die IDE: ihr Profil achtet --pcp. Beim
  Laden der Unit (`initialization`) ist `LazarusIDE` noch nil, also wird der
  Ordner erst hier genannt und die Datei erneut gelesen — sonst laegt
  config.json im Home-Ordner und die server.log fehlt im IDE-Profil. }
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

  { Der Auto-Start ist schon im Apparat gelaufen; hier kommt nur der Grund
    unters Protokoll, wenn etwas im Weg war. }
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
  { Reihenfolge ist Absicht: erst die Handoffs verweigern ( laufende
    Request-Threads geben ihre wartenden IDE-Aufrufe auf), dann den Server
    anhalten und freigeben. }
  RefuseMainThreadHandoffs;
  ShutdownMCPController;

end.
