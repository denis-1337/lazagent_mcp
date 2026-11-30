{ SPDX-License-Identifier: Apache-2.0 }
{lazagent_mcp — compile probe.
  Uses every IDE-dependent unit of the package. Compiling through the pre-built
  .ppu path of Lazarus 4.8.0 without starting the IDE proves that the IDE-API
  chain is tight (signatures, field names, package exports). The program cannot
  be run: without a running IDE, LazarusIDE is nil.}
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
  {The IDE registration units come in the uses, but not to the call:
    Without a running IDE, there is no IDECommandList and no options tree.
    Their proof is that they compile.}
  if Cfg = nil then WriteLn('probe: no config object');
  WriteLn('probe ok: ', reg.Count, ' tools');
  reg.Free;
end.
