{ lazagent_mcp — End-zu-End-Sonde fuer HTTP-Rahmen und Protokoll, OHNE IDE.
  Startet denselben Server (lm.mcp.server + lm.mcp.protocol) mit den
  Platten-Werkzeugen, horcht auf Port 4599 und bleibt laufen, bis /tmp/e2e_stop
  auftaucht (oder 40 s um sind). Die curl-Kette in run_e2e.sh prueft damit:
  Session, Notifications, Herkunft/Zugang, Werkzeuge zaehlen und aufrufen.
  Die IDE-Werkzeuge fehlen hier absichtlich — ohne IDE ist `LazarusIDE` nil. }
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
