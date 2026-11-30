{ SPDX-License-Identifier: Apache-2.0 }
{lmform — form project for the designer live check: main program with TForm1.}
program lmform;

{$mode objfpc}{$H+}

uses
  Forms, Interfaces, lmformunit;


begin
  Application.Initialize;
  Application.CreateForm(TForm1, Form1);
  Application.Run;
end.
