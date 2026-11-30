{ SPDX-License-Identifier: Apache-2.0 }
{notinproject — a class with sections that are intentionally NOT part of the project
  (the file only sits next to lmcheck.lpi). The check runs `code_outline` on
  this file: it must name the members with their visibility and carry the class
  as a region even though the IDE does not know the file.}
unit notinproject;

{$mode objfpc}{$H+}

interface

type
  TProbe = class(TObject)
  private
    FBase: Integer;
  public
    constructor Create(aStart: Integer);
    function Add(a: Integer): Integer;
    property Base: Integer read FBase;
  end;

implementation

constructor TProbe.Create(aStart: Integer);
begin
  FBase := aStart;
end;

function TProbe.Add(a: Integer): Integer;
begin
  Result := FBase + a;
end;

end.
