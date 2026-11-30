{ SPDX-License-Identifier: Apache-2.0 }
{lazagent_mcp – lm.tools
  Tool registry: base class + registration + JSON-schema generation +
  Execution facade with argument validation (error as string feedback)
  to the model — pi pattern. Taken from la.tools (lazagent), but without the
  Panel image and diff attachment: MCP does not know both. New:
  `MCPToolsJSON` delivers the `tools/list` array (name + inputSchema) because MCP
  sees no OpenAI case object with 'type' and 'function'.
  Level 2 (without IDE), headless testable.}
unit lm.tools;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpjson, lm.jsonrpc, lm.config;

{Upper bound for reported changes: at most this many characters per page.
  The tool reports nothing beyond that.}
const
  EDIT_REPORT_MAX = 200000;
  {Clear announcement if the settings are on Read-only. Same message
    in every writing tool - checked is centrally in
    TLMToolRegistry.ExecuteTool.}
  READ_ONLY_REFUSAL = 'refused: the server runs in read-only mode '
    + '(Tools > Options > Environment > lazagent_mcp)';

type
  TLMTool = class
  public
    Name: string;
    Description: string;
    Spec: TLMParamSpecArray;
    {The limit that the server imposes on a tool result
      (mcp max result chars) reported before implementation. 0 = none
      Limit. A list building tool (search files) depends on this
      and finishes his list before the border instead of the cut in the middle
      through the list.}
    ResultCharBudget: Integer;
    {A tool that changes a file or editor content reports
      Here is the file, the text before and the text after. MCP only uses that.
      For the feedback ("N lines changed"), a consumer is not there.}
    EditPath: string;
    EditTextBefore: string;
    EditTextAfter: string;
    {True (the default role) means: the tool can files, the project,
      change the construction or the IDE sequence control. The read-only switch of the
      Settings are checked centrally in ExecuteTool — not in every
      tool individually: a single point of point cannot be seen,
      And a new tool has been added with True from the outset.
      to. Tools that only read, put writing := False in their
      builders; tools whose effect depends on the action (build modes),
      project options, debug breakpoint report it with WritesFor after the
      argument check.}
    Writing: Boolean;
    constructor Create(const aName, aDesc: string);
    {False only if the call does not change anything (action="list"/"get").}
    function WritesFor(aArgs: TJSONObject): Boolean; virtual;
    procedure NoteEdit(const aPath, aBefore, aAfter: string);
    {Result string returns as tool result; aErr set => IsError.}
    function Execute(aArgs: TJSONObject; out aErr: string): string; virtual; abstract;
    {Single entry for tools/list: name, description, inputSchema.
      pi checks exactly these two fields (isTool in
      ref/pi/packages/mcp/src/protocol/types.ts).}
    function InputSchemaJSON: TJSONObject;
  end;

  TLMToolRegistry = class
  private
    FTools: TList; {TLMTool, owns}
    FHidden: TStringList; {Names that are not offered to the model}
    FResultCharBudget: Integer;
  public
    constructor Create;
    destructor Destroy; override;
    procedure Add(aTool: TLMTool);
    {Tells all tools the character limit that a tool result
      Not allowed to cross over. 0 = no limit.}
    procedure SetResultCharBudget(aChars: Integer);
    function Find(const aName: string): TLMTool;
    function Count: Integer;
    function ToolNames: TStringList;
    {Tools that exist but are not offered to the model.
      Find and ExecuteTool they know further: a call from an obsolete
      Prompt version gets the clear message, not 'unknown tool'.}
    property Hidden: TStringList read FHidden;
    {The `tools` array for the answer to `tools/list`. Hidden
      tools are missing.}
    function MCPToolsJSON: TJSONArray;
    {Performs incl. validation. nil return for unknown tool.}
    function ExecuteTool(const aName: string; aArgs: TJSONObject;
      out aErr: string): string;
  end;

implementation

{TLMTool}

function TLMTool.WritesFor(aArgs: TJSONObject): Boolean;
begin
  Result := Writing;
end;

constructor TLMTool.Create(const aName, aDesc: string);
begin
  inherited Create;
  Name := aName;
  Description := aDesc;
  ResultCharBudget := 0;
  EditPath := '';
  EditTextBefore := '';
  EditTextAfter := '';
  {Default role: the tool can change - who only reads, puts in his
    Builder Writing := False. So a newly added tool is not
    Accidentally slipped through read only.}
  Writing := True;
end;
procedure TLMTool.NoteEdit(const aPath, aBefore, aAfter: string);
begin
  if (Length(aBefore) > EDIT_REPORT_MAX) or (Length(aAfter) > EDIT_REPORT_MAX) then
    begin
      {Too big to report: better no diff than half content.}
      EditPath := '';
      EditTextBefore := '';
      EditTextAfter := '';
      Exit;
    end;
  EditPath := aPath;
  EditTextBefore := aBefore;
  EditTextAfter := aAfter;
end;

function TLMTool.InputSchemaJSON: TJSONObject;
var
  o: TJSONObject;
begin
  o := TJSONObject.Create;
  o.Add('name', Name);
  o.Add('description', Description);
  o.Add('inputSchema', ParamsToSchemaJSON(Spec));
  Result := o;
end;

{TLMToolRegistry}

constructor TLMToolRegistry.Create;
begin
  inherited Create;
  FTools := TList.Create;
  FResultCharBudget := 0;
  FHidden := TStringList.Create;
  FHidden.CaseSensitive := False;
end;

destructor TLMToolRegistry.Destroy;
var
  i: Integer;
begin
  for i := 0 to FTools.Count - 1 do TObject(FTools[i]).Free;
  FTools.Free;
  FHidden.Free;
  inherited Destroy;
end;

procedure TLMToolRegistry.Add(aTool: TLMTool);
begin
  if aTool = nil then
    raise Exception.Create('cannot add a tool without an instance');
  if Trim(aTool.Name) = '' then
    {A tool without a name would show up in tools/list as "name": ""; a
      client that offers such a list can no longer call the tool.}
    raise Exception.Create('tool without a name');
  if Find(aTool.Name) <> nil then
    raise Exception.Create('duplicate tool: ' + aTool.Name);
  aTool.ResultCharBudget := FResultCharBudget;
  FTools.Add(aTool);
end;

procedure TLMToolRegistry.SetResultCharBudget(aChars: Integer);
var
  i: Integer;
begin
  FResultCharBudget := aChars;
  for i := 0 to FTools.Count - 1 do
    TLMTool(FTools[i]).ResultCharBudget := aChars;
end;

function TLMToolRegistry.Find(const aName: string): TLMTool;
var
  nm: string;
  i: Integer;
begin
  {Models and proxies send names with spaces or a line break at the edge
    ('read_file ').}
  nm := Trim(aName);
  Result := nil;
  if nm = '' then Exit;
  for i := 0 to FTools.Count - 1 do
    if SameText(TLMTool(FTools[i]).Name, nm) then
      Exit(TLMTool(FTools[i]));
end;

function TLMToolRegistry.Count: Integer;
begin
  Result := FTools.Count;
end;

function TLMToolRegistry.ToolNames: TStringList;
var
  i: Integer;
begin
  Result := TStringList.Create;
  for i := 0 to FTools.Count - 1 do
    Result.Add(TLMTool(FTools[i]).Name);
end;

function TLMToolRegistry.MCPToolsJSON: TJSONArray;
var
  i: Integer;
  t: TLMTool;
begin
  Result := TJSONArray.Create;
  for i := 0 to FTools.Count - 1 do
  begin
    t := TLMTool(FTools[i]);
    if FHidden.IndexOf(t.Name) >= 0 then Continue;
    Result.Add(t.InputSchemaJSON);
  end;
end;

function TLMToolRegistry.ExecuteTool(const aName: string; aArgs: TJSONObject;
  out aErr: string): string;
var
  t: TLMTool;
  verr: string;
begin
  aErr := '';
  t := Find(aName);
  if t = nil then
  begin
    aErr := 'unknown tool: ' + aName;
    Exit('');
  end;
  if Hidden.IndexOf(t.Name) >= 0 then
  begin
    aErr := 'tool is disabled: ' + t.Name;
    Exit('');
  end;
  if not ValidateToolArgs(aArgs, t.Spec, verr) then
  begin
    aErr := 'invalid arguments: ' + verr;
    Exit('');
  end;
  {The read-only switch works here and not in the individual tools.
    Finding 2026-11-14: with read only=true wrote write_file anyway —
    The test was only available in a few IDE tools.}
  if Cfg.ReadOnly and t.WritesFor(aArgs) then
  begin
    aErr := READ_ONLY_REFUSAL;
    Exit('');
  end;
  {Tool exceptions (broken file, missing rights, IDE internals) may
    do not leave the request frame: they become a tool error and
    Go back to the model as feedback.}
  t.EditPath := '';
  t.EditTextBefore := '';
  t.EditTextAfter := '';
  try
    Result := t.Execute(aArgs, aErr);
  except
    on E: Exception do
      begin
        aErr := 'tool ' + aName + ' failed: ' + E.Message;
        Result := '';
      end;
  end;
end;

end.
