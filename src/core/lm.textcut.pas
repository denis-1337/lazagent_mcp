{ lazagent_mcp – lm.textcut
  Text-Schnitt-Helfer (Kopf/Schwanz/Kopf+Schwanz), UTF-8-ganz, mit Hinweis.
  Übernommen aus la.compaction (lazagent) – dort ohne die Token-Schätzung,
  die den Chat-Kern braucht. Ebene 0 (SysUtils), headless testbar. }
unit lm.textcut;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils;

const
  { Der Text, den eine Kürzung in ein Werkzeug-Ergebnis schreibt. }
  LongNoteTail = ' chars omitted (tool result truncated; narrow your query ' +
    'or use offset/limit) ...';
  ShortNoteTail = ' chars omitted ...';

{ Kürzt Text auf aMax Zeichen an Zeilengrenzen und UTF-8-Sicherheitsgrenzen.
  Kopf und Schwanz bleiben erhalten; Mitte wird mit Hinweis ersetzt. }
function SafeCutText(const aText: string; aMax: Integer): string;

{ Kopf-Schnitt: nur der Anfang bleibt, UTF-8-sicher, mit Hinweis am Ende. }
function CutHeadText(const aText: string; aMax: Integer;
  const aNote: string): string;

{ Kopf ohne Hinweis: nur der Anfang bleibt, UTF-8-ganz. }
function KeepHeadText(const aText: string; aMax: Integer): string;

{ Schwanz ohne Hinweis: nur das Ende bleibt, UTF-8-ganz. }
function KeepTailText(const aText: string; aMax: Integer): string;

{ Mehrzeiliger Text -> eine Zeile (Zeilenumbrüche -> Leerzeichen). }
function OneLineText(const aText: string): string;

implementation

const
  LongNoteChars = 85;   { '... ' + LongNoteTail }
  ShortNoteChars = 22;  { '... ' + ShortNoteTail }
  { Ab hier passt der kurze Hinweis noch zusammen mit je einem Zeichen
    Kopf und Schwanz. }
  MinCutRoom = 32;

{ Ein harter Schnitt darf kein halbes Mehrbyte-Zeichen am Ende stehen lassen. }
procedure DropIncompleteTail(var aText: string);
var
  i, n, need: Integer;
begin
  n := Length(aText);
  if n = 0 then Exit;
  i := n;
  while (i > 1) and ((Ord(aText[i]) and $C0) = $80) do Dec(i);
  if Ord(aText[i]) < $80 then Exit;          { einfaches ASCII-Zeichen }
  if (Ord(aText[i]) and $E0) = $C0 then need := 2
  else if (Ord(aText[i]) and $F0) = $E0 then need := 3
  else need := 4;
  if n - i + 1 < need then Delete(aText, i, n - i + 1);
end;

{ Ein Schnitt am Anfang kann mitten in einer UTF-8-Folge landen. }
procedure DropIncompleteHead(var aText: string);
var
  i, n: Integer;
begin
  n := Length(aText);
  if n = 0 then Exit;
  i := 1;
  while (i <= n) and ((Ord(aText[i]) and $C0) = $80) do Inc(i);
  if i > 1 then Delete(aText, 1, i - 1);
end;

function CutHeadText(const aText: string; aMax: Integer;
  const aNote: string): string;
var n, keep: Integer;
begin
  n := Length(aText);
  if (aMax <= 0) or (n <= aMax) then Exit(aText);
  keep := aMax - Length(aNote) - 2;
  if keep < 1 then
    begin
      { Der Hinweis ist länger als der ganze erlaubte Raum. }
      Result := Copy(aText, 1, aMax);
      DropIncompleteTail(Result);
      Exit;
    end;
  while (keep > 1) and ((Ord(aText[keep + 1]) and $C0) = $80) do Dec(keep);
  Result := Copy(aText, 1, keep) + LineEnding + aNote;
end;

function KeepHeadText(const aText: string; aMax: Integer): string;
begin
  if aMax <= 0 then Exit('');
  if Length(aText) <= aMax then Exit(aText);
  Result := Copy(aText, 1, aMax);
  DropIncompleteTail(Result);
end;

function KeepTailText(const aText: string; aMax: Integer): string;
begin
  if aMax <= 0 then Exit('');
  if Length(aText) <= aMax then Exit(aText);
  Result := Copy(aText, Length(aText) - aMax + 1, aMax);
  DropIncompleteHead(Result);
end;

function OneLineText(const aText: string): string;
var
  i, w, total: Integer;
  c: Char;
begin
  total := Length(aText);
  SetLength(Result, total);
  w := 0;
  for i := 1 to total do
  begin
    c := aText[i];
    if (c = #10) or (c = #13) then
      begin
        if (w = 0) or (Result[w] <> ' ') then
          begin
            Inc(w);
            Result[w] := ' ';
          end;
      end
    else
      begin
        Inc(w);
        Result[w] := c;
      end;
  end;
  SetLength(Result, w);
end;

function SafeCutText(const aText: string; aMax: Integer): string;
var
  n, keep, headEnd, tailStart, i, budget, noteFixed: Integer;
  note: string;

  function LineStartBefore(aPos: Integer): Integer;
  var p: Integer;
  begin
    p := aPos;
    while (p > 1) and (aText[p - 1] <> #10) do Dec(p);
    Result := p;
  end;

  function Utf8Safe(aPos: Integer): Integer;
  var p: Integer;
  begin
    p := aPos;
    while (p > 1) and ((Ord(aText[p]) and $C0) = $80) do Dec(p);
    Result := p;
  end;

begin
  n := Length(aText);
  if (aMax <= 0) or (n <= aMax) then Exit(aText);
  if aMax < MinCutRoom then
    begin
      Result := Copy(aText, 1, aMax);
      DropIncompleteTail(Result);
      Exit;
    end;
  noteFixed := LongNoteChars;
  if aMax - noteFixed - 14 < 16 then noteFixed := ShortNoteChars;
  budget := aMax - noteFixed - 14;
  if budget < 4 then budget := 4;
  keep := budget div 2;
  if keep < 1 then keep := 1;
  headEnd := LineStartBefore(keep);
  if headEnd <= 1 then headEnd := keep;
  if headEnd < 1 then headEnd := 1;
  headEnd := Utf8Safe(headEnd);
  tailStart := n - keep + 1;
  if tailStart < 1 then tailStart := 1;
  i := tailStart;
  while (i > 1) and (aText[i - 1] <> #10) do Dec(i);
  if (i > headEnd) and (n - i + 1 <= keep) then tailStart := i;
  tailStart := Utf8Safe(tailStart);
  if tailStart <= headEnd then tailStart := headEnd + 1;
  if noteFixed = LongNoteChars then
    note := LongNoteTail
  else
    note := ShortNoteTail;
  Result := Copy(aText, 1, headEnd - 1) + LineEnding +
    '... ' + IntToStr(tailStart - headEnd) + note +
    LineEnding + Copy(aText, tailStart, n - tailStart + 1);
end;

end.
