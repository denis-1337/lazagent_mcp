{ SPDX-License-Identifier: Apache-2.0 }
{lazagent_mcp – lm.jsonrpc
  JSON helpers + minimal schema validation for tool arguments.
  Schemes: subset of JSON scheme (type object, properties):
  string|integer|number|boolean|string[], required).
  Level 0 (fpjson), headless-testable.}
unit lm.jsonrpc;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpjson, jsonparser;

type
  {The two path types at the end are the announcement to the release verification
    (Find PO-07 in findings qwen flash unsloth q6): an argument with a
    of these guys is a path, and the loop checks **any** such argument
    against the released roots — not just the first one after `path`,
    "cwd" or "filename". `ptWritePath` requires a folder with
    Writing rights, `ptPath` the access that the tool itself has.
    The final count uses the number of types that would shift in each table row.}
  TLMParamType = (ptString, ptInteger, ptNumber, ptBoolean, ptStringArray,
    ptObject, ptPath, ptWritePath);

  TLMParamSpec = record
    Name: string;
    Typ: TLMParamType;
    Required: Boolean;
    Description: string;
  end;

  TLMParamSpecArray = array of TLMParamSpec;

{Validates aArgs against aSpec. Result=true if ok.
  Otherwise false + aError with human readable list (goes as tool error)
  back to the model — pi pattern “error as feedback”}
function ValidateToolArgs(aArgs: TJSONObject; const aSpec: TLMParamSpecArray;
  out aError: string): Boolean;

{Serializes Spec as an OpenAI function parameter scheme.}
function ParamsToSchemaJSON(const aSpec: TLMParamSpecArray): TJSONObject;

{Converts \u-Escapes into raw UTF-8 bytes.
  fpjson returns from \uXXXX no UTF-8 sequences if the program
  without UTF-8 code page (DefaultSystemCodePage=0):
  Single bytes of it, umlauts are broken. Likewise, the parser changes raw
  UTF-8 with the default setting UseUTF8=true. Therefore, everything before
  Bring parses to crude UTF-8 bytes and parse with UseUTF8=false.}
function JsonUnescapeUnicode(const aText: string): string;

{A NUL byte in a JSON text is unrepresentable: the parser reports
  'string exceeds end of line', fpjson cuts the string still-
  In silence. For a model, both are useless.}
function HasNulByte(const aText: string): Boolean;

{bequemes Parsen}
function ParseJSONDataSafe(const aText: string; out aErr: string): TJSONData;

{A zero in the text is in fpjson a TJSONNull instance, **not** nil: the
  nil soft does not attack, and a blander cast on TJSONObject attacks the
  Fields to which this object does not have (counter, list size, list of names) -
  Access Violation or a silent error in the heap. The question of type
  So this is the one point for all the places that have a
  read foreign responses (provider, model list, tool protocol; findings PR-01,
  AN-01 and AN-02 of the static analysis of 2026-11-06. nil, a zero value
  and another type (string, number, array) ends the same: nil back.}
function JSONObjectOf(aData: TJSONData): TJSONObject;

implementation

{Codepoint as UTF-8 sequence.}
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
  if Pos('\u', aText) = 0 then Exit; {Normal case: nothing to do}
  Result := '';
  i := 1;
  n := Length(aText);
  while i <= n do
  begin
    if (aText[i] = '\') and (i < n) then
    begin
      {Escaper Backslash: pass on both signs, otherwise the
        'u...' behind a '\...' wrongly solved.}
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
            AppendUtf8(Result, $FFFD) {single surrogate: replacement character}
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
    {To the outside, paths remain strings of character: the scheme that the providers
    This declaration must not change.}
    ptPath, ptWritePath: Result := 'string';
  else
    Result := 'string';
  end;
end;

function HasNulByte(const aText: string): Boolean;
var
  i: Integer;
begin
  {Pos(#0, aText) does not work: Pos works with C strings and looks in #0
    the end of the sample.}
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

  {Finding JR-01: the scheme promises the model for the elements the type
    `string`, has been tested so far only the Huelle. The probe read before the
    Correction of almost everything by validity: a number and a
    logical value, a void value, an object in the list and a field
    in the field were accepted (build/probe_r324_elemente_vor.log). Afterwards
    The test reports the last three (build/probe r324 elements after.log).
    The two consumers in the workshop end their list even today
    (src/core/lm.tools.run.pas:285-294 and src/core/lm.term.pas:1327-1333),
    `/bin/echo` with `["hi",5,true]` delivers `hi 5 true` with
    "["x",null]" comes "args[1] must be a text value". Numbers and logical
    Values remain expressly allowed - consumers convert them into text,
    and `TestRunArgsNumberBecomesText` in `tests/test run.lpr` holds exactly that.
    A blank space value, object or field in the field is now reported,
    before a tool is running, and the message indicates the place in the list.}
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
            {fpjson tacitly converts a number outside of Int32 into
              a wrong value (AsInteger runs over). A tool like
              timeoutSec would thus get a negative value.}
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
