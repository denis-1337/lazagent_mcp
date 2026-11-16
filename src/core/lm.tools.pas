{ lazagent_mcp – lm.tools
  Werkzeug-Registry: Basisklasse + Registrierung + JSON-Schema-Erzeugung +
  Ausführungs-Fassade mit Argument-Validierung (Fehler als String-Feedback
  ans Modell — pi-Muster). Übernommen aus la.tools (lazagent), aber ohne den
  Bild- und Diff-Anhang des Panels: MCP kennt beides nicht. Neu:
  `MCPToolsJSON` liefert das `tools/list`-Array (name + inputSchema), weil MCP
  kein OpenAI-Hüllenobjekt mit 'type' und 'function' sieht.
  Ebene 2 (ohne IDE), headless testbar. }
unit lm.tools;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpjson, lm.jsonrpc, lm.config;

{ Obergrenze fuer gemeldete Aenderungen: pro Seite hochstens so viele Zeichen.
  Darueber meldet das Werkzeug nichts. }
const
  EDIT_REPORT_MAX = 200000;
  { Klare Ansage, wenn die Einstellungen auf Read-only stehen. Dieselbe Meldung
    in jedem schreibenden Werkzeug — geprueft wird dafuer zentral in
    TLMToolRegistry.ExecuteTool. }
  READ_ONLY_REFUSAL = 'refused: the server runs in read-only mode '
    + '(Tools > Options > Environment > lazagent_mcp)';

type
  TLMTool = class
  public
    Name: string;
    Description: string;
    Spec: TLMParamSpecArray;
    { Die Grenze, die der Server einem Werkzeug-Ergebnis zumutet
      (mcp_max_result_chars), mitgeteilt vor der Ausfuehrung. 0 = keine
      Grenze. Ein Liste bauendes Werkzeug (search_files) richtet sich danach
      und beendet seine Liste vor der Grenze, statt dass der Schnitt mitten
      durch die Liste faellt. }
    ResultCharBudget: Integer;
    { Ein Werkzeug, das eine Datei oder einen Editor-Inhalt aendert, meldet
      hier die Datei, den Text vorher und den Text danach. MCP nutzt das nur
      fuer die Rückmeldung ("N lines changed"), ein Verbraucher ist nicht da. }
    EditPath: string;
    EditTextBefore: string;
    EditTextAfter: string;
    { True (die Default-Rolle) heisst: das Werkzeug kann Dateien, das Projekt,
      den Bau oder die IDE-Ablaufsteuerung aendern. Der Read-only-Schalter der
      Einstellungen wird zentral in ExecuteTool geprueft — nicht in jedem
      Werkzeug einzeln: ein einziger Pruefpunkt kann nicht uebersehen werden,
      und ein neu hinzugetragenes Werkzeug ist mit True von vornherein
      zu. Werkzeuge, die nur lesen, setzen Writing := False in ihrem
      Erbauer; Werkzeuge, deren Wirkung von der Aktion haengt (build_modes,
      project_options, debug_breakpoint) melden es mit WritesFor nach der
      Argumentpruefung. }
    Writing: Boolean;
    constructor Create(const aName, aDesc: string);
    { False nur, wenn der Aufruf nichts aendert (action="list"/"get"). }
    function WritesFor(aArgs: TJSONObject): Boolean; virtual;
    procedure NoteEdit(const aPath, aBefore, aAfter: string);
    { Ergebnis-String geht als tool-result zurück; aErr gesetzt => IsError. }
    function Execute(aArgs: TJSONObject; out aErr: string): string; virtual; abstract;
    { Einzeleintrag fuer tools/list: name, description, inputSchema.
      pi prueft genau diese beiden Felder (isTool in
      ref/pi/packages/mcp/src/protocol/types.ts). }
    function InputSchemaJSON: TJSONObject;
  end;

  TLMToolRegistry = class
  private
    FTools: TList; { TLMTool, besitzt }
    FHidden: TStringList; { Namen, die dem Modell nicht angeboten werden }
    FResultCharBudget: Integer;
  public
    constructor Create;
    destructor Destroy; override;
    procedure Add(aTool: TLMTool);
    { Teilt allen Werkzeugen die Zeichen-Grenze mit, die ein Werkzeug-Ergebnis
      nicht ueberschreiten darf. 0 = keine Grenze. }
    procedure SetResultCharBudget(aChars: Integer);
    function Find(const aName: string): TLMTool;
    function Count: Integer;
    function ToolNames: TStringList;
    { Werkzeuge, die es gibt, die dem Modell aber nicht angeboten werden.
      Find und ExecuteTool kennen sie weiter: ein Aufruf aus einer veralteten
      Prompt-Version bekommt die klare Meldung, nicht 'unknown tool'. }
    property Hidden: TStringList read FHidden;
    { Das `tools`-Array fuer die Antwort auf `tools/list`. Ausgeblendete
      Werkzeuge fehlen. }
    function MCPToolsJSON: TJSONArray;
    { Führt aus inkl. Validierung. nil-Rückgabe bei unbekanntem Tool. }
    function ExecuteTool(const aName: string; aArgs: TJSONObject;
      out aErr: string): string;
  end;

implementation

{ TLMTool }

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
  { Default-Rolle: das Werkzeug kann aendern - wer nur liest, setzt in seinem
    Erbauer Writing := False. So ist ein neu hinzugetragenes Werkzeug nicht
    versehentlich bei read_only durchgeschluepft. }
  Writing := True;
end;
procedure TLMTool.NoteEdit(const aPath, aBefore, aAfter: string);
begin
  if (Length(aBefore) > EDIT_REPORT_MAX) or (Length(aAfter) > EDIT_REPORT_MAX) then
    begin
      { Zu gross zum Melden: lieber kein Diff als halbe Inhalte. }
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

{ TLMToolRegistry }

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
    { Ein Werkzeug ohne Namen steht im tools/list als "name": "" da. Clienten
      lehnen so eine Liste ab, dann ist GAR kein Werkzeugaufruf mehr moeglich. }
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
  { Modelle und Proxies senden Namen schon mal mit Leerzeichen oder
    Zeilenumbruch am Rand ('read_file '). }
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
  { Der Read-only-Schalter wirkt hier und nicht in den einzelnen Werkzeugen.
    Befund 2026-11-14: mit read_only=true schrieb write_file munter weiter —
    die Prüfung stand nur in wenigen IDE-Werkzeugen. }
  if Cfg.ReadOnly and t.WritesFor(aArgs) then
  begin
    aErr := READ_ONLY_REFUSAL;
    Exit('');
  end;
  { Werkzeug-Ausnahmen (kaputte Datei, fehlende Rechte, IDE-Interna) duerfen
    den Request-Rahmen nicht verlassen: sie werden zum Werkzeug-Fehler und
    gehen als Feedback zurueck ans Modell. }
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
