{ SPDX-License-Identifier: Apache-2.0 }
{ lmconsole — tiny console program for the PTY live test: it writes a banner,
  waits for an input line and answers with it. Without a connected pseudo
  terminal it stays stuck at ReadLn. }
program lmconsole;

{$mode objfpc}{$H+}

uses
  SysUtils;

var
  s: string;
begin
  Sleep(500);
  WriteLn('lmconsole ready');
  Flush(Output);
  ReadLn(s);
  WriteLn('read: ', s);
  Flush(Output);
  Sleep(400);
end.
