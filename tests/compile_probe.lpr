{ lazagent_mcp — Compilier-Sonde.
  Benutzt jede IDE-abhaengige Unit des Pakets. Sie kompiliert durch die
  vorgebauten .ppu-Pfade von Lazarus 4.8.0 durchzulaufen, ohne die IDE zu
  starten, ist der Nachweis, dass die IDE-API-Kette dicht ist (Signaturen,
  Field-Namen, Export des Pakets). Ausfuehren kann man dieses Programm nicht:
  ohne laufende IDE ist `LazarusIDE` nil. }
program compile_probe;
{$mode objfpc}{$H+}
uses
  Classes, SysUtils,
  lm.log, lm.jsonrpc, lm.tools, lm.textcut, lm.textscan, lm.roots, lm.procutil,
  lm.tools.fs, lm.tools.fsread, lm.tools.run,
  lm.maintread, lm.ideapi, lm.codetools, lm.config,
  lm.tools.ide, lm.tools.code, lm.tools.proj,
  lm.mcp.protocol, lm.mcp.server,
  lm.controller, lm.options, lm.register, lazagent_mcp;

var reg: TLMToolRegistry;
begin
  reg := TLMToolRegistry.Create;
  RegisterFileTools(reg);
  RegisterRunTools(reg);
  RegisterIdeTools(reg);
  RegisterCodeTools(reg);
  RegisterProjTools(reg);
  { Die IDE-Anmeldungseinheiten kommen in den uses, aber nicht zum Aufruf:
    ohne laufende IDE gibt es keine IDECommandList und keinen Optionen-Baum.
    Ihr Nachweis ist, dass sie kompilieren. }
  if Cfg = nil then WriteLn('probe: no config object');
  WriteLn('probe ok: ', reg.Count, ' tools');
  reg.Free;
end.
