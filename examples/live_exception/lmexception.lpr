{ SPDX-License-Identifier: Apache-2.0 }
{lmexception — a program that throws an exception immediately. The live check
  sets the exception breakpoint for raise and verifies that the debugger pauses;
  without that breakpoint it runs through and ends with the exception.}
program lmexception;

{$mode objfpc}{$H+}

uses
  SysUtils;

begin
  Sleep(800);
  raise Exception.Create('lmexception boom');
end.
