{ SPDX-License-Identifier: Apache-2.0 }
{A small fpcunit project for run_fpcunit_project: one green and one red suite.
  The runner outputs the results as XML.}
program fpcunit_example;

{$mode objfpc}{$H+}

uses
  Classes, SysUtils, fpcunit, testregistry, consoletestrunner;

type
  TGreenSuite = class(TTestCase)
  published
    procedure TestGreen;
  end;
  TRedSuite = class(TTestCase)
  published
    procedure TestRed;
  end;

procedure TGreenSuite.TestGreen;
begin
  AssertEquals('green', 2 + 2, 4);
end;

procedure TRedSuite.TestRed;
begin
  AssertEquals('red on purpose', 2 + 2, 5);
end;

var
  Runner: TTestRunner;
begin
  Runner := TTestRunner.Create(nil);
  try
    RegisterTest(TGreenSuite);
    RegisterTest(TRedSuite);
    Runner.Run;
  finally
    Runner.Free;
  end;
end.
