{ SPDX-License-Identifier: Apache-2.0 }
{The form used by the designer live check: empty, so the check can add a button,
  read/set its properties, delete it and exercise undo steps.}
unit lmformunit;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Forms, Controls, Graphics, Dialogs;

type
  TForm1 = class(TForm)
  private
  public
  end;

var
  Form1: TForm1;

implementation

{$R *.lfm}

end.
