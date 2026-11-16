{ lazagent_mcp – lazagent_mcp_design
  Package-Einstiegsunit: meldet lm.register beim Laden des Pakets an.
  Kein RegisterPackage hier: das uebernimmt lazagent_mcp.pas. Beides zusammen
  wuerde die Anmeldung zweimal machen (Optionsseite doppelt). }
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
