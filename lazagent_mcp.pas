{ SPDX-License-Identifier: Apache-2.0 }
{This file was automatically created by Lazarus. Do not edit!
  This source is only used to compile and install the package.
 }

unit lazagent_mcp;

{$warn 5023 off : no warning about unused units}
interface

uses
  lazagent_mcp_design, lm.log, lm.jsonrpc, lm.textcut, lm.textscan, lm.tools,
  lm.roots, lm.procutil, lm.projectsession, lm.projectmacros, lm.projectpaths,
  lm.tools.fsread, lm.tools.fs, lm.tools.run, lm.maintread, lm.config,
  lm.ideapi, lm.codetools, lm.dbg, lm.projops, lm.tools.ide, lm.tools.code,
  lm.tools.proj, lm.mcp.protocol, lm.mcp.server, lm.controller, lm.options,
  lm.register, LazarusPackageIntf;

implementation

procedure Register;
begin
  RegisterUnit('lazagent_mcp_design', @lazagent_mcp_design.Register);
end;

initialization
  RegisterPackage('lazagent_mcp', @Register);
end.
