{ lmcheck — winziges Werfstueck, mit dem sich die IDE ueber MCP steuern laesst.

  Die Pruefung `tests/live_ide_check.py` kopiert diesen Ordner in ein
  Werfverzeichnis (`/tmp/lm_live_check/lauf-<zeit>` oder `LM_WORK_DIR`) und
  arbeitet daran Projekt oeffnen, bauen, Haltepunkt, Anhalten, Rahmen, lokale
  Groessen, Ausdrucke setzen, Weiterlaufen und Stoppen durch. Sie koennen den
  Ordner aber auch von Hand in der IDE oeffnen und die Werkzeuge selbst
  ausprobieren; die Pruefung haelt den Haltepunkt auf die Zeile, in der die
  Summe aus den beiden Zahlen gebildet wird.

  Der Anlauf von 1,2 Sekunden am Anfang ist kein Selbstzweck: ein Programm, das
  vor dem Debugger fertig ist, nimmt die Sitzung einfach mit.}
program lmcheck;

{$mode objfpc}{$H+}

uses
  SysUtils;

function AddUp(a, b: Integer; const tag: string): Integer;
var
  sum, twice: Integer;
begin
  sum := a + b;
  twice := sum * 2;
  if tag <> '' then
    WriteLn(tag, ': ', sum, ' / ', twice)
  else
    WriteLn(sum, ' / ', twice);
  Result := sum;
end;

var
  i: Integer;
  s: string;
begin
  Sleep(1200);
  for i := 1 to 5 do
  begin
    s := ParamStr(1);
    if AddUp(i, 10, s) > 12 then
      Break;
  end;
end.
