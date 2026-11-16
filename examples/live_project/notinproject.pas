{ notinproject — eine Klasse mit Abschnitten, die absichtlich NICHT zum Projekt
  gehoert (sie steht nur neben lmcheck.lpi im Ordner). Die Pruefung legt
  `code_outline` auf diese Datei: sie muss die members mit ihrer Sichtbarkeit
  nennen und die Klasse als Bereich tragen, ohne dass die IDE die Datei kennt.}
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
