{ SPDX-License-Identifier: Apache-2.0 }
{lazagent_mcp – lm.roots
  Shares for files: a root is a pair of path and access
  (reading or writing) and know where it comes from (config),
  Reading list, project, session. The set is a stable object that
  is filled: the file tools hold the pointer on it, so that
  a modified release applies immediately and not a copy lives on.
  normalization when added: ExpandFileName, no terminating disconnector,
  Duplicates away, only existing folders, and a subfolder of a
  Existing root with the same access does not help. Symlink solution
  is NOT the task of this unit: it remains the one position CanonicalizePath
  in lm.policy, so new roots apply as before. There is a root
  in another, decides the longest hit - the more specific
  folder wins, otherwise a vendor folder would be in the project over the
  Project folders can still be written.
  Reading a Lazarus project file (`.lpi`, `.lps`) has been available since round 246.
  lm.projectsession, lm.projectpaths and lm.projectscan are:
  quantity remains here, the reading is another order.
  Level 0, headless-testable.}
unit lm.roots;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes;

type
  {Access that a root allows. The weaker is consciously in front:
    A comparison is made with the weaker access.}
  TLMRootAccess = (raReadOnly, raReadWrite);
  {the origin of a release; it must be possible to name the message.
    rsProject is the folder of the open project, rsProjectPaths are the
    Search paths entered in the project - two groups, because the project folder
    Writable, but the search paths are only readable by default.}
  TLMRootSource = (rsConfig, rsConfigRead, rsProject, rsProjectPaths, rsSession);

  PTLMRoot = ^TLMRoot;
  TLMRoot = record
    Path: string;            {normalized, without graduation separator}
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

{Path for finishing the root collection: extended, without conclusion-
  separator. Symlinks remain as they are (which makes lm.policy).}
function NormalizeRootPath(const aPath: string): string;

{True, if aPath is exactly the root aRoot or lies below it.}
function PathUnderRoot(const aPath, aRoot: string): Boolean;

{Is one folder in another? Compared to the disconnector,
  /project and /project2 do not pass as the same. The folder itself applies
  as within. Empty on one side means no.}
function IsUnderDir(const aParent, aDir: string): Boolean;

{Does one folder include another – or is it the same? This is the
  sharp fall under the folders beyond the project folder: measured at 865
  Real project files call 11 of them 13 different folders outside their
  Project folders, and 17 of the 24 mentions are above the project folder
  (Log build/probe r227 above.log). Whoever shares such a folder shares the
  Neighborhood of the project with, not just an additional source.}
function PathEnclosesDir(const aCandidate, aDir: string): Boolean;

type
  {The releases. An object lives the entire session; Groups are in it.
    The object itself remains the same.}
  TLMRootSet = class
  private
    FItems: TList;             {Pointers on TLMRoot Records}
    function GetItem(AIndex: Integer): TLMRoot;
    function IndexOfPath(const aNormPath: string): Integer;
  public
    constructor Create;
    destructor Destroy; override;
    function Count: Integer;
    function IsEmpty: Boolean;
    function RootAt(AIndex: Integer): TLMRoot;
    {Add a root. False and aWhy, if the path is empty, it
      does not give the folder, it is already with the same access in it or
      it lies under an existing root with the same access. Standing
      the same path already with another access in it, applies the
      weaker access and aWhy explains that.}
    function Add(const aPath: string; aAccess: TLMRootAccess;
      aSource: TLMRootSource; out aWhy: string): Boolean;
    {Make a group of origin flat and refuel it. aNotes collects
      the rejected entries with reason; The object remains the same.}
    procedure ReplaceSource(aSource: TLMRootSource; aAccess: TLMRootAccess;
      aPaths: TStrings; out aNotes: string);
    procedure RemoveSource(aSource: TLMRootSource);
    {The longest hit decides; aQuery has to be solved.}
    function Match(const aQueryPath: string; out aRoot: TLMRoot): Boolean;
    function HasWritableRoot: Boolean;
    {paths of an access type, sorted and connected to ';' - the
      System-Prompt calls both sets separate.}
    function PathsOf(aAccess: TLMRootAccess): string;
    {'read-only, read-list' for dialogue and panel.}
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
  {Findings RO-01 (findings qwen flash unsloth q6, 2026-11-06): the old version
    appended PathDelim to the root and compared Length(aRoot) + 1 characters.
    For the root '/', this became '//' - no path starts with '//', so every
    path outside the root itself was rejected. IncludeTrailingPathDelimiter
    handles '/' as a separator, so the longer path is compared.}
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
  {Copy instead of Pos: Pos with a ShortString anchor is on under FPC 3.2.2
     Places go by, the round 217 has caught the text of origin.}
  Result := Copy(d, 1, Length(p) + 1) = IncludeTrailingPathDelimiter(p);
end;

{IsUnderDir compares the same path with: same folder closes
  itself, and an entry that names the project folder itself is the
  The biggest case of “over.”}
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
    aWhy := 'empty path';
    Exit;
  end;
  if not DirectoryExists(norm) then
  begin
    aWhy := 'not a directory or not present: ' + norm;
    Exit;
  end;
  idx := IndexOfPath(norm);
  if idx >= 0 then
  begin
    r := PTLMRoot(FItems[idx]);
    if r^.Access = aAccess then
    begin
      aWhy := 'already granted: ' + norm + ' (' + RootAccessName(aAccess) +
              ', ' + RootSourceName(r^.Source) + ')';
      Exit;
    end;
    {same folder with different access: the weaker applies, otherwise
      an accidental line turns a read release free again}
    aWhy := 'already present as ' + RootAccessName(r^.Access) +
            '; the weaker access applies';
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
      aWhy := 'subdirectory of an existing root with the same access (' +
              other^.Path + '); this adds nothing';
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
      {Add can deliver True and still have an explanation: same
        The folder is already with other access, then remains the
        weaker. Without a note, the decision would be invisible - to
        Example if a session folder simultaneously has a read share
        The config is.}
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
    {The longest path wins: the more specific folder decides}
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
