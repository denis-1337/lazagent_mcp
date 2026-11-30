{ SPDX-License-Identifier: Apache-2.0 }
{lazagent_mcp — end-to-end probe for the HTTP envelope and protocol, WITHOUT IDE.
  Starts the same server (lm.mcp.server + lm.mcp.protocol) with the disk tools,
  listens on port 4599 and stays running until /tmp/e2e_stop appears (or 40 s
  pass). The curl chain in run_e2e.sh checks session, notifications,
  origin/access, tool counts and calls. IDE tools are deliberately missing here:
  without the IDE, LazarusIDE is nil.}
program e2e_server;
{$mode objfpc}{$H+}
uses
  cthreads, Classes, SysUtils, lm.log, lm.jsonrpc, lm.tools,
  lm.tools.fs, lm.tools.run, lm.config, lm.mcp.server;

var
  srv: TMCPServer;
  reg: TLMToolRegistry;
  err: string;
  t0: QWord;
begin
  LogInit('/tmp/e2e_server.log', llInfo, 200);
  Cfg.Enabled := True;
  Cfg.AutoStart := False;
  Cfg.ReadOnly := False;
  Cfg.Port := 4599;
  Cfg.Token := GetEnvironmentVariable('E2E_TOKEN');
  reg := TLMToolRegistry.Create;
  RegisterFileTools(reg);
  RegisterRunTools(reg);
  WriteLn('tools=', reg.Count);
  srv := TMCPServer.Create(reg, Cfg, 'e2e-1');
  if not srv.Start(err) then
  begin
    WriteLn('start failed: ', err);
    Halt(1);
  end;
  WriteLn('listening on 127.0.0.1:', Cfg.Port);
  Flush(Output);
  t0 := GetTickCount64;
  while (not FileExists('/tmp/e2e_stop')) and (GetTickCount64 - t0 < 40000) do
    Sleep(200);
  WriteLn('requests=', srv.RequestCount, ' sessions=', srv.Core.SessionCount,
    ' last_error=', srv.LastError);
  srv.Stop;
  WriteLn('stopped');
  srv.Free;
  reg.Free;
end.
