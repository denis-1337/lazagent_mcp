{ lazagent_mcp – lm.jsonrpc
  JSON-Helfer + minimale Schema-Validierung für Tool-Argumente.
  Schemen: Teilmenge von JSON-Schema (type object, properties:
  string|integer|number|boolean|string[], required).
  Ebene 0 (fpjson), headless testbar. }
unit lm.jsonrpc;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpjson, jsonparser;

type
  { Die beiden Pfad-Typen am Ende sind die Ansage an die Freigabe-Pruefung
    (Befund PO-07 in findings_qwen_flash_unsloth_q6): ein Argument mit einem
    dieser Typen ist ein Pfad, und der Loop prueft **jedes** solche Argument
    gegen die freigegebenen Wurzeln — nicht nur das erste, das nach `path`,
    `cwd` oder `filename` heisst. `ptWritePath` verlangt einen Ordner mit
    Schreibrechten, `ptPath` den Zugriff, den das Werkzeug selbst hat.
    Am Ende der Aufzaehlung, weil ein neuer Wert in der Mitte die Zahl der
    Typen in jeder Tabellenzeile verschieben wuerde. } 
  TLMParamType = (ptString, ptInteger, ptNumber, ptBoolean, ptStringArray,
    ptObject, ptPath, ptWritePath);

  TLMParamSpec = record
    Name: string;
    Typ: TLMParamType;
    Required: Boolean;
    Description: string;
  end;

  TLMParamSpecArray = array of TLMParamSpec;

{ Validiert aArgs gegen aSpec. Result=true wenn ok.
  Sonst false + aError mit menschenlesbarer Liste (geht als Tool-Fehler
  zurück ans Modell — pi-Muster „Fehler als Feedback"). }
function ValidateToolArgs(aArgs: TJSONObject; const aSpec: TLMParamSpecArray;
  out aError: string): Boolean;

{ Serialisiert Spec als OpenAI-Function-Parameter-Schema. }
function ParamsToSchemaJSON(const aSpec: TLMParamSpecArray): TJSONObject;

{ Wandelt \u-Escapes in rohe UTF-8-Bytes um.
  fpjson gibt aus \uXXXX keine UTF-8-Folgen zurueck, wenn das Programm
  ohne UTF-8-Codepage laeuft (DefaultSystemCodePage=0): es werden
  Einzelbyte daraus, Umlaute sind kaputt. Ebenso wandelt der Parser rohes
  UTF-8 mit der Default-Einstellung UseUTF8=true um. Deshalb alles vor dem
  Parsen auf rohe UTF-8-Bytes bringen und mit UseUTF8=false parsen. }
function JsonUnescapeUnicode(const aText: string): string;

{ Ein NUL-Byte in einem JSON-Text ist nicht darstellbar: der Parser meldet
  'string exceeds end of line', fpjson schneidet die Zeichenkette still-
  schweigend ab. Fuer ein Modell ist beides unbrauchbar. }
function HasNulByte(const aText: string): Boolean;

{ bequemes Parsen }
function ParseJSONDataSafe(const aText: string; out aErr: string): TJSONData;

{ Ein `null` im Text ist in fpjson eine TJSONNull-Instanz, **nicht** nil: die
  nil-Weiche greift nicht, und ein blander Cast auf TJSONObject greift auf die
  Felder zu, die dieses Objekt nicht hat (Zahler, Listengroesse, Namensliste) -
  Access Violation oder ein stiller Fehlgriff im Heap. Die Frage nach dem Typ
  entscheidet, darum ist das hier die eine Weiche fuer alle Stellen, die eine
  fremde Antwort lesen (Provider, Modelliste, Werkzeug-Proto; Befunde PR-01,
  AN-01 und AN-02 der statischen Analyse vom 2026-11-06). nil, ein null-Wert
  und ein anderer Typ (String, Zahl, Array) enden gleich: nil zurueck. }
function JSONObjectOf(aData: TJSONData): TJSONObject;

implementation

{ Codepoint als UTF-8-Folge an haengen. }
procedure AppendUtf8(var dst: string; cp: LongWord);
begin
  if cp < $80 then
    dst := dst + Chr(cp)
  else if cp < $800 then
    dst := dst + Chr($C0 or (cp shr 6)) + Chr($80 or (cp and $3F))
  else if cp < $10000 then
    dst := dst + Chr($E0 or (cp shr 12)) +
      Chr($80 or ((cp shr 6) and $3F)) + Chr($80 or (cp and $3F))
  else
    dst := dst + Chr($F0 or (cp shr 18)) +
      Chr($80 or ((cp shr 12) and $3F)) +
      Chr($80 or ((cp shr 6) and $3F)) + Chr($80 or (cp and $3F));
end;

function Hex4(const aText: string; at: Integer): LongWord;
var
  k: Integer;
  c: Char;
  v: LongWord;
begin
  v := 0;
  for k := 0 to 3 do
  begin
    c := aText[at + k];
    if (c >= '0') and (c <= '9') then v := v * 16 + (Ord(c) - Ord('0'))
    else if (c >= 'a') and (c <= 'f') then v := v * 16 + (Ord(c) - Ord('a') + 10)
    else if (c >= 'A') and (c <= 'F') then v := v * 16 + (Ord(c) - Ord('A') + 10)
    else Exit($FFFFFFFF);
  end;
  Result := v;
end;

function JsonUnescapeUnicode(const aText: string): string;
var
  i, n: Integer;
  cp, lo: LongWord;
begin
  Result := aText;
  if Pos('\u', aText) = 0 then Exit; { Normalfall: nichts zu tun }
  Result := '';
  i := 1;
  n := Length(aText);
  while i <= n do
  begin
    if (aText[i] = '\') and (i < n) then
    begin
      { Escaper Backslash: beide Zeichen weitergeben, sonst wird das
        '\u...' hinter einem '\\...' falsch aufgeloeset. }
      if aText[i + 1] = '\' then
      begin
        Result := Result + '\\';
        Inc(i, 2);
        Continue;
      end;
      if (aText[i + 1] = 'u') and (i + 5 <= n) then
      begin
        cp := Hex4(aText, i + 2);
        if cp <> $FFFFFFFF then
        begin
          Inc(i, 6);
          if (cp >= $D800) and (cp <= $DBFF) and (i + 5 <= n) and
             (aText[i] = '\') and (aText[i + 1] = 'u') then
          begin
            lo := Hex4(aText, i + 2);
            if (lo >= $DC00) and (lo <= $DFFF) then
            begin
              cp := $10000 + ((cp - $D800) shl 10) + (lo - $DC00);
              Inc(i, 6);
            end;
          end;
          if (cp >= $D800) and (cp <= $DFFF) then
            AppendUtf8(Result, $FFFD) { einzelnes Surrogat: Ersatzzeichen }
          else
            AppendUtf8(Result, cp);
          Continue;
        end;
      end;
    end;
    Result := Result + aText[i];
    Inc(i);
  end;
end;

function ParamTypeName(t: TLMParamType): string;
begin
  case t of
    ptString: Result := 'string';
    ptInteger: Result := 'integer';
    ptNumber: Result := 'number';
    ptBoolean: Result := 'boolean';
    ptStringArray: Result := 'array';
    ptObject: Result := 'object';
    { Nach aussen bleiben Pfade Zeichenketten: das Schema, das die Provider
    sehen, darf sich durch diese Deklaration nicht veraendern. } 
    ptPath, ptWritePath: Result := 'string';
  else
    Result := 'string';
  end;
end;

function HasNulByte(const aText: string): Boolean;
var
  i: Integer;
begin
  { Pos(#0, aText) geht nicht: Pos arbeitet mit C-Strings und sieht in #0
    das Ende des Musters. }
  for i := 1 to Length(aText) do
    if aText[i] = #0 then Exit(True);
  Result := False;
end;

function ParseJSONDataSafe(const aText: string; out aErr: string): TJSONData;
var
  un: string;
begin
  Result := nil;
  aErr := '';
  un := JsonUnescapeUnicode(aText);
  if HasNulByte(un) then
  begin
    aErr := 'invalid JSON: text contains a NUL byte (U+0000); ' +
      'tool arguments cannot hold NUL bytes';
    Exit;
  end;
  try
    Result := GetJSON(un, False);
  except
    on E: Exception do
      aErr := 'invalid JSON: ' + E.Message;
  end;
end;

function JSONObjectOf(aData: TJSONData): TJSONObject;
begin
  if (aData <> nil) and (aData.JSONType = jtObject) then
    Result := TJSONObject(aData)
  else
    Result := nil;
end;

function ValidateToolArgs(aArgs: TJSONObject; const aSpec: TLMParamSpecArray;
  out aError: string): Boolean;
var
  i: Integer;
  spec: TLMParamSpec;
  v: TJSONData;
  errs: TStringList;

  function Need(const msg: string): Boolean;
  begin
    errs.Add(spec.Name + ': ' + msg);
    Result := False;
  end;

  { Befund JR-01: das Schema verspricht dem Modell fuer die Elemente den Typ
    `string`, geprueft wurde bisher nur die Huelle.  Die Sonde lies vor der
    Korrektur fast alles durch die Gueltigkeitspruefung: eine Zahl und ein
    logischer Wert, ein Leerraum-Wert, ein Objekt in der Liste und ein Feld
    im Feld galten als zulaessig (build/probe_r324_elemente_vor.log).  Nachher
    meldet die Pruefung die letzten drei (build/probe_r324_elemente_nach.log).
    Die beiden Verbraucher in der Werkstatt enden ihre Liste bis heute selbst
    (src/core/lm.tools.run.pas:285-294 und src/core/lm.term.pas:1327-1333,
    gemessen ebenda: `/bin/echo` mit `["hi",5,true]` liefert `hi 5 true`, mit
    `["x",null]` kommt `args[1] must be a text value`).  Zahlen und logische
    Werte bleiben ausdruecklich erlaubt - die Verbraucher wandeln sie in Text,
    und `TestRunArgsNumberBecomesText` in `tests/test_run.lpr` haelt genau das.
    Ein Leerraum-Wert, ein Objekt oder ein Feld im Feld wird jetzt gemeldet,
    ehe ein Werkzeug laeuft, und die Meldung nennt den Platz in der Liste.  }
  procedure CheckStringItems(aArr: TJSONArray);
  var
    k: Integer;
    e: TJSONData;
  begin
    for k := 0 to aArr.Count - 1 do
    begin
      e := aArr.Items[k];
      if (e = nil) or not (e.JSONType in [jtString, jtNumber, jtBoolean]) then
        errs.Add(spec.Name + '[' + IntToStr(k) + '] must be a text value ' +
          '(objects and arrays are not arguments)');
    end;
  end;

begin
  Result := True;
  errs := TStringList.Create;
  try
    if aArgs = nil then
    begin
      aError := 'arguments: missing (expected JSON object)';
      Exit(False);
    end;
    for i := 0 to High(aSpec) do
    begin
      spec := aSpec[i];
      v := aArgs.Find(spec.Name);
      if v = nil then
      begin
        if spec.Required then
          Need('missing required parameter');
        Continue;
      end;
      case spec.Typ of
        ptString, ptPath, ptWritePath:
          if v.JSONType <> jtString then Need('must be a string');
        ptInteger:
          if v.JSONType <> jtNumber then
            Need('must be an integer')
          else if Frac(v.AsFloat) <> 0 then
            Need('must be an integer, got fraction')
          else if (v.AsFloat < -2147483648.0) or (v.AsFloat > 2147483647.0) then
            { fpjson wandelt eine Zahl außerhalb von Int32 stillschweigend in
              einen falschen Wert um (AsInteger ueberläuft). Ein Werkzeug wie
              timeoutSec bekäme damit einen negativen Wert. }
            Need('must be an integer in the range -2147483648..2147483647');
        ptNumber:
          if v.JSONType <> jtNumber then Need('must be a number');
        ptBoolean:
          if v.JSONType <> jtBoolean then Need('must be a boolean');
        ptStringArray:
          if v.JSONType <> jtArray then Need('must be an array of strings')
          else CheckStringItems(TJSONArray(v));
        ptObject:
          if v.JSONType <> jtObject then Need('must be a JSON object');
      end;
    end;
    Result := errs.Count = 0;
    if not Result then
      aError := errs.Text;
  finally
    errs.Free;
  end;
end;

function ParamsToSchemaJSON(const aSpec: TLMParamSpecArray): TJSONObject;
var
  i: Integer;
  props, item: TJSONData;
  required: TJSONArray;
begin
  Result := TJSONObject.Create;
  Result.Add('type', 'object');
  props := TJSONObject.Create;
  Result.Add('properties', props);
  required := TJSONArray.Create;
  for i := 0 to High(aSpec) do
  begin
    item := TJSONObject.Create;
    TJSONObject(item).Add('type', ParamTypeName(aSpec[i].Typ));
    if aSpec[i].Description <> '' then
      TJSONObject(item).Add('description', aSpec[i].Description);
    if (aSpec[i].Typ = ptStringArray) or (aSpec[i].Typ = ptObject) then
      TJSONObject(item).Add('items', TJSONObject.Create(['type', 'string']));
    TJSONObject(props).Add(aSpec[i].Name, item);
    if aSpec[i].Required then
      required.Add(aSpec[i].Name);
  end;
  if required.Count > 0 then
    Result.Add('required', required)
  else
    required.Free;
end;

end.
