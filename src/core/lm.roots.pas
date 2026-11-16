{ lazagent_mcp – lm.roots
  Freigaben fuer Dateien: eine Wurzel ist ein Paar aus Pfad und Zugriff
  (lesend oder lesend-schreibend) und weis, woher sie kommt (Config,
  Lese-Liste, Projekt, Sitzung). Die Menge ist ein stabiles Objekt, das in
  sich gefuellt wird: die Datei-Werkzeuge halten den Zeiger darauf, damit
  eine geaenderte Freigabe sofort gilt und nicht eine Kopie weiterlebt.
  Normierung beim Hinzufuegen: ExpandFileName, kein Abschluss-Trenner,
  Duplikate weg, nur vorhandene Ordner, und ein Unterordner einer
  bestehenden Wurzel mit demselben Zugriff bringt nichts. Symlink-Aufloesung
  ist NICHT Aufgabe dieses Units: sie bleibt die eine Stelle CanonicalizePath
  in lm.policy, damit gelten auch neue Wurzeln wie bisher. Liegt eine Wurzel
  in einer anderen, entscheidet der laengste Treffer - der spezifischere
  Ordner gewinnt, sonst waere ein vendor-Ordner im Projekt ueber den
  Projektordner trotzdem schreibbar.
  Das Lesen einer Lazarus-Projektdatei (`.lpi`, `.lps`) ist seit Runde 246 in
  lm.projectsession, lm.projectpaths und lm.projectscan stehen: die Wurzel-
  menge bleibt hier, das Lesen ist ein anderer Auftrag.
  Ebene 0, headless testbar. }
unit lm.roots;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes;

type
  { Zugriff, den eine Wurzel zulaesst. Der schwachere steht bewusst vorne:
    so trifft ein Vergleich auf den schwacheren Zugriff. }
  TLMRootAccess = (raReadOnly, raReadWrite);
  { Herkunft einer Freigabe; die Meldung muss sie nennen koennen.
    rsProject ist der Ordner des offenen Projekts, rsProjectPaths sind die
    im Projekt eingetragenen Suchpfade - zwei Gruppen, weil der Projektordner
    schreibbar sein darf, die Suchpfade aber standardmaessig nur lesbar sind. }
  TLMRootSource = (rsConfig, rsConfigRead, rsProject, rsProjectPaths, rsSession);

  PTLMRoot = ^TLMRoot;
  TLMRoot = record
    Path: string;            { normalisiert, ohne Abschluss-Trenner }
    Access: TLMRootAccess;
    Source: TLMRootSource;
  end;

const
  ROOT_SOURCE_NAMES: array[TLMRootSource] of string =
    ('config', 'read-list', 'project', 'project-paths', 'session');
  ROOT_ACCESS_NAMES: array[TLMRootAccess] of string =
    ('read-only', 'read-write');

function RootSourceName(aSource: TLMRootSource): string;
function RootAccessName(aAccess: TLMRootAccess): string;

{ Pfad fuer die Wurzelsammlung fertig machen: erweitert, ohne Abschluss-
  trenner. Symlinks bleiben, wie sie sind (das macht lm.policy). }
function NormalizeRootPath(const aPath: string): string;

{ True, wenn aPath genau die Wurzel aRoot ist oder unter ihr liegt. }
function PathUnderRoot(const aPath, aRoot: string): Boolean;

{ Liegt ein Ordner in einem anderen? Verglichen wird mit Trenner, damit
  /projekt und /projekt2 nicht als dasselbe durchgehen. Der Ordner selbst gilt
  als innerhalb. Leer auf einer Seite heisst: nein. } 
function IsUnderDir(const aParent, aDir: string): Boolean;

{ Schliesst ein Ordner einen anderen ein - oder ist er derselbe? Das ist der
  scharfe Fall unter den Ordnern jenseits des Projektordners: gemessen an 865
  echten Projektdateien nennen 11 davon 13 verschiedene Ordner ausserhalb ihres
  Projektordners, und 17 der 24 Nennungen liegen ueber dem Projektordner
  (Log build/probe_r227_above.log). Wer so einen Ordner teilt, teilt die
  Nachbarschaft des Projekts mit, nicht nur eine zusaetzliche Quelle. } 
function PathEnclosesDir(const aCandidate, aDir: string): Boolean;

type
  { Die Freigaben. Ein Objekt lebt die ganze Sitzung; Gruppen werden darin
    ausgetauscht, das Objekt selbst bleibt dasselbe. }
  TLMRootSet = class
  private
    FItems: TList;             { Zeiger auf TLMRoot-Rekorde }
    function GetItem(AIndex: Integer): TLMRoot;
    function IndexOfPath(const aNormPath: string): Integer;
  public
    constructor Create;
    destructor Destroy; override;
    function Count: Integer;
    function IsEmpty: Boolean;
    function RootAt(AIndex: Integer): TLMRoot;
    { Fuegt eine Wurzel hinzu. False und aWhy, wenn der Pfad leer ist, es
      den Ordner nicht gibt, er schon mit demselben Zugriff drin steht oder
      er unter einer bestehenden Wurzel mit demselben Zugriff liegt. Steht
      derselbe Pfad schon mit einem anderen Zugriff drin, gilt der
      schwachere Zugriff und aWhy erklaert das. }
    function Add(const aPath: string; aAccess: TLMRootAccess;
      aSource: TLMRootSource; out aWhy: string): Boolean;
    { Macht eine Herkunftsgruppe platt und fuellt sie neu. aNotes sammelt
      die abgelehnten Eintraege mit Grund; das Objekt bleibt dasselbe. }
    procedure ReplaceSource(aSource: TLMRootSource; aAccess: TLMRootAccess;
      aPaths: TStrings; out aNotes: string);
    procedure RemoveSource(aSource: TLMRootSource);
    { Laengster Treffer entscheidet; aQuery muss schon aufgeloest sein. }
    function Match(const aQueryPath: string; out aRoot: TLMRoot): Boolean;
    function HasWritableRoot: Boolean;
    { Pfade einer Zugriffsart, sortiert und mit '; ' verbunden - der
      System-Prompt nennt beide Mengen getrennt. }
    function PathsOf(aAccess: TLMRootAccess): string;
    { 'pfad (read-only, read-list)' fuer Dialog und Panel. }
    function Describe(aRoot: TLMRoot): string;
    function DescribeAll: string;
  end;

implementation

function RootSourceName(aSource: TLMRootSource): string;
begin
  Result := ROOT_SOURCE_NAMES[aSource];
end;

function RootAccessName(aAccess: TLMRootAccess): string;
begin
  Result := ROOT_ACCESS_NAMES[aAccess];
end;

function NormalizeRootPath(const aPath: string): string;
var
  p: string;
begin
  p := Trim(aPath);
  if p = '' then Exit('');
  Result := ExpandFileName(p);
  while (Length(Result) > 1) and
        ((Result[Length(Result)] = PathDelim) or (Result[Length(Result)] = '/')) do
    Delete(Result, Length(Result), 1);
end;

function PathUnderRoot(const aPath, aRoot: string): Boolean;
var
  r: string;
begin
  if (aRoot = '') or (aPath = '') then Exit(False);
  if aPath = aRoot then Exit(True);
  { Befund RO-01 (findings_qwen_flash_unsloth_q6, 2026-11-06): die alte Fassung
    haengte PathDelim an die Wurzel und verglich Length(aRoot) + 1 Zeichen. Fuer
    die Wurzel '/' wurde daraus '//' - kein Pfad begann mit '//', also lag
    jeder Pfad ausserhalb der Wurzel '/' selbst. IncludeTrailingPathDelimiter
    laesst '/' beim einen Trenner, verglichen wird die laengere Spur. }
  r := IncludeTrailingPathDelimiter(aRoot);
  Result := Copy(aPath, 1, Length(r)) = r;
end;

function IsUnderDir(const aParent, aDir: string): Boolean;
var p, d: string;
begin
  Result := False;
  p := ExcludeTrailingPathDelimiter(aParent);
  d := ExcludeTrailingPathDelimiter(aDir);
  if (p = '') or (d = '') then Exit;
  if d = p then Exit(True);
  { Copy statt Pos: Pos mit einem ShortString-Anker ist unter FPC 3.2.2 an
     Stellen daneben gangen, die Runde 217 hat das beim Herkunftstext erwischt. } 
  Result := Copy(d, 1, Length(p) + 1) = IncludeTrailingPathDelimiter(p);
end;

{ IsUnderDir vergleicht den gleichen Pfad mit: derselbe Ordner schliesst sich
  selbst ein, und ein Eintrag, der den Projektordner selbst nennt, ist der
  denkbar groesste Fall von "darueber". } 
function PathEnclosesDir(const aCandidate, aDir: string): Boolean;
begin
  Result := IsUnderDir(aCandidate, aDir);
end;

constructor TLMRootSet.Create;
begin
  inherited Create;
  FItems := TList.Create;
end;

destructor TLMRootSet.Destroy;
var
  i: Integer;
  r: PTLMRoot;
begin
  for i := 0 to FItems.Count - 1 do
  begin
    r := PTLMRoot(FItems[i]);
    Dispose(r);
  end;
  FItems.Free;
  inherited Destroy;
end;

function TLMRootSet.GetItem(AIndex: Integer): TLMRoot;
begin
  Result := PTLMRoot(FItems[AIndex])^;
end;

function TLMRootSet.Count: Integer;
begin
  Result := FItems.Count;
end;

function TLMRootSet.IsEmpty: Boolean;
begin
  Result := FItems.Count = 0;
end;

function TLMRootSet.RootAt(AIndex: Integer): TLMRoot;
begin
  Result := GetItem(AIndex);
end;

function TLMRootSet.IndexOfPath(const aNormPath: string): Integer;
var
  i: Integer;
begin
  Result := -1;
  for i := 0 to FItems.Count - 1 do
    if GetItem(i).Path = aNormPath then Exit(i);
end;

function TLMRootSet.Add(const aPath: string; aAccess: TLMRootAccess;
  aSource: TLMRootSource; out aWhy: string): Boolean;
var
  norm: string;
  idx, i: Integer;
  r, other: PTLMRoot;
begin
  Result := False;
  aWhy := '';
  norm := NormalizeRootPath(aPath);
  if norm = '' then
  begin
    aWhy := 'leerer Pfad';
    Exit;
  end;
  if not DirectoryExists(norm) then
  begin
    aWhy := 'kein Ordner oder nicht vorhanden: ' + norm;
    Exit;
  end;
  idx := IndexOfPath(norm);
  if idx >= 0 then
  begin
    r := PTLMRoot(FItems[idx]);
    if r^.Access = aAccess then
    begin
      aWhy := 'schon freigegeben: ' + norm + ' (' + RootAccessName(aAccess) +
              ', ' + RootSourceName(r^.Source) + ')';
      Exit;
    end;
    { derselbe Ordner mit verschiedenem Zugriff: der schwachere gilt, sonst
      dreht eine versehentliche Zeile eine Lese-Freigabe wieder frei }
    aWhy := 'steht schon als ' + RootAccessName(r^.Access) +
            '; es gilt der schwachere Zugriff';
    other := PTLMRoot(FItems[idx]);
    other^.Access := raReadOnly;
    Result := True;
    Exit;
  end;
  for i := 0 to FItems.Count - 1 do
  begin
    other := PTLMRoot(FItems[i]);
    if (other^.Access = aAccess) and PathUnderRoot(norm, other^.Path) then
    begin
      aWhy := 'Unterordner einer bestehenden Wurzel mit demselben Zugriff (' +
              other^.Path + '), das bringt nichts';
      Exit;
    end;
  end;
  New(r);
  r^.Path := norm;
  r^.Access := aAccess;
  r^.Source := aSource;
  FItems.Add(r);
  Result := True;
end;

procedure TLMRootSet.RemoveSource(aSource: TLMRootSource);
var
  i: Integer;
  r: PTLMRoot;
begin
  for i := FItems.Count - 1 downto 0 do
  begin
    r := PTLMRoot(FItems[i]);
    if r^.Source = aSource then
    begin
      Dispose(r);
      FItems.Delete(i);
    end;
  end;
end;

procedure TLMRootSet.ReplaceSource(aSource: TLMRootSource;
  aAccess: TLMRootAccess; aPaths: TStrings; out aNotes: string);
var
  i: Integer;
  why, item: string;
begin
  aNotes := '';
  RemoveSource(aSource);
  if aPaths = nil then Exit;
  for i := 0 to aPaths.Count - 1 do
  begin
    item := aPaths[i];
    if Trim(item) = '' then Continue;
    if Add(item, aAccess, aSource, why) then
    begin
      { Add kann True liefern und trotzdem eine Erklarung haben: derselbe
        Ordner steht schon mit anderem Zugriff drin, dann bleibt der
        schwachere. Ohne Notiz ware die Entscheidung unsichtbar - zum
        Beispiel wenn ein Sitzungsordner gleichzeitig eine Lese-Freigabe
        der Config ist. }
      if why = '' then Continue;
    end;
    if aNotes <> '' then aNotes := aNotes + '; ';
    aNotes := aNotes + item + ': ' + why;
  end;
end;

function TLMRootSet.Match(const aQueryPath: string; out aRoot: TLMRoot): Boolean;
var
  i, best: Integer;
  r: PTLMRoot;
begin
  Result := False;
  aRoot.Path := '';
  aRoot.Access := raReadOnly;
  aRoot.Source := rsConfig;
  best := -1;
  for i := 0 to FItems.Count - 1 do
  begin
    r := PTLMRoot(FItems[i]);
    if not PathUnderRoot(aQueryPath, r^.Path) then Continue;
    { laengster Pfad gewinnt: der spezifischere Ordner entscheidet }
    if (best < 0) or (Length(r^.Path) > Length(GetItem(best).Path)) then
      best := i;
  end;
  if best < 0 then Exit;
  aRoot := GetItem(best);
  Result := True;
end;

function TLMRootSet.HasWritableRoot: Boolean;
var
  i: Integer;
begin
  Result := False;
  for i := 0 to FItems.Count - 1 do
    if GetItem(i).Access = raReadWrite then Exit(True);
end;

function TLMRootSet.PathsOf(aAccess: TLMRootAccess): string;
var
  i: Integer;
  names: TStringList;
begin
  names := TStringList.Create;
  try
    for i := 0 to FItems.Count - 1 do
      if GetItem(i).Access = aAccess then names.Add(GetItem(i).Path);
    names.Sort;
    Result := '';
    for i := 0 to names.Count - 1 do
    begin
      if Result <> '' then Result := Result + '; ';
      Result := Result + names[i];
    end;
  finally
    names.Free;
  end;
end;

function TLMRootSet.Describe(aRoot: TLMRoot): string;
begin
  Result := aRoot.Path + ' (' + RootAccessName(aRoot.Access) + ', ' +
            RootSourceName(aRoot.Source) + ')';
end;

function TLMRootSet.DescribeAll: string;
var
  i: Integer;
begin
  Result := '';
  for i := 0 to FItems.Count - 1 do
  begin
    if Result <> '' then Result := Result + '; ';
    Result := Result + Describe(GetItem(i));
  end;
end;

end.
