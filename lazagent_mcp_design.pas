{ SPDX-License-Identifier: Apache-2.0 }
{lazagent_mcp – lazagent_mcp_design
  Entry-level package unit: logs lm.register when loading the package.
  No RegisterPackage here: this takes over lazagent mcp.pas. Both together
  would make the registration twice (option page double).}
unit lazagent_mcp_design;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, lm.register, LazarusPackageIntf;

procedure Register;

implementation

procedure Register;
begin
  RegisterUnit('lm.register', @lm.register.Register);
end;

end.
