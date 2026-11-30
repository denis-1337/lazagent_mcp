{ SPDX-License-Identifier: Apache-2.0 }
{lazagent_mcp – lm.tools.fs
  Filesystem tools: read_file, write_file, edit_file (old/new, unambiguous),
  list dir, search files. Paths are tested against Config-FSRoots
  (Policy), here additionally: path normalization + size limits.
  based on pi tools (read/edit/write, MIT) — own Pascal implementation.
  Level 2 (without IDE), headless testable.}
unit lm.tools.fs;

{$mode objfpc}{$H+}

interface

uses
  lm.textcut, Classes, SysUtils, Math, strutils, masks, regexpr, fpjson,
  lazfileutils, lm.tools, lm.jsonrpc, lm.procutil;

type
  {Write transfer: the IDE sets this function as soon as it receives the package
    Laedt. write file and edit file ask before writing your own
    an. If the IDE for the file has an open editor, write it through
    the editor buffer and stores itself; Then the IDE sees the change.
    not as a stranger on the plate and does not ask for "Reload file?".
    True = the IDE has taken the text into its open editor and
    NOTHING saved: the editor is changed, the disk file remains
    As it is, and in the editor it can be backwards.
    False = the tool itself writes on the plate as before.}
  TLMFSExternalWriter = function (const aFileName: string;
    const aNewText: string): Boolean;

  {After a separate plate writing process, the tool reports here.
    The IDE then keeps its code buffer fresh for the file; Otherwise it is
    the file is changed as foreign on the disk, and it asks before the
    Build modally whether to reload.}
  TLMFSAfterDiskWrite = procedure (const aFileName: string);

  {Before each reading and writing, the tool asks the IDE for the status
    their buffer. True means: the IDE carries different text than the record.
      aWhy - what the IDE wears (English, for the answer to the model)
      aBufferText - the text that the IDE wears
      aBufferOnly - there is no disk file; The source lives only in the editor
                    (a never saved project, a never saved project)
                    unit, a file removed after opening
    False = IDE and disk agree, or the IDE does not know the file.
    Without this question, write file wrote the unstored work of the
    User in his editor, and edit file searched oldText in the disk version
    a file whose editor contains different text.}
  TLMFSBufferConflict = function (const aFileName: string; out aWhy: string;
    out aBufferText: string; out aBufferOnly: Boolean): Boolean;

  {Second question for the IDE: the text it wears for a file - also
    If he has nothing ahead of the record. read file with view="buffer" and
    edit file with base="buffer" want the editor text, regardless of whether it is saved
    is; The question of conflict alone delivers him only when he is off the plate
    differs. True = the IDE knows the file (editor or CodeTools buffer) and
    aText carries their text.}
  TLMFSBufferText = function (const aFileName: string; out aText: string): Boolean;

procedure SetExternalWriter(aWriter: TLMFSExternalWriter);
function ExternalWriter: TLMFSExternalWriter;

procedure SetAfterDiskWriteHook(aHook: TLMFSAfterDiskWrite);
function AfterDiskWriteHook: TLMFSAfterDiskWrite;

procedure SetBufferConflictQuery(aQuery: TLMFSBufferConflict);
function BufferConflictQuery: TLMFSBufferConflict;

procedure SetBufferTextQuery(aQuery: TLMFSBufferText);
function BufferTextQuery: TLMFSBufferText;

type

  TWriteFileTool = class(TLMTool)
  public
    constructor Create;
    function Execute(aArgs: TJSONObject; out aErr: string): string; override;
  end;

  TEditFileTool = class(TLMTool)
  public
    constructor Create;
    function Execute(aArgs: TJSONObject; out aErr: string): string; override;
  end;

  TDeleteFileTool = class(TLMTool)
  public
    constructor Create;
    function Execute(aArgs: TJSONObject; out aErr: string): string; override;
  end;

  TMoveFileTool = class(TLMTool)
  public
    constructor Create;
    function Execute(aArgs: TJSONObject; out aErr: string): string; override;
  end;

  TCopyFileTool = class(TLMTool)
  public
    constructor Create;
    function Execute(aArgs: TJSONObject; out aErr: string): string; override;
  end;

  TCreateDirectoryTool = class(TLMTool)
  public
    constructor Create;
    function Execute(aArgs: TJSONObject; out aErr: string): string; override;
  end;

  {Creates an on-going FPC/Lazarus project from a small template:
    console, gui (form with .lfm) or library. Writes only files, opens
    No project and does not need an IDE concept.}
  TProjectCreateTool = class(TLMTool)
  public
    constructor Create;
    function Execute(aArgs: TJSONObject; out aErr: string): string; override;
  end;

{Register all file tools (read_file, write_file, edit_file, list_dir,
  search_files, delete_file, move_file, copy_file, create_directory,
  project_create).}
procedure RegisterFileTools(reg: TLMToolRegistry);
implementation

uses
  lm.tools.fsread;

{Looks a file after Binary: one NUL byte in the first 512 bytes.
  read file and edit file reject such files, and search files
  jump over it - otherwise the search provides lines full of control characters,
  which the model cannot read and which can pay its context budget.
  If the file cannot be opened, it is not considered a binary:
  the calling site reports the open error.}

{Lazarus creates copies by itself: the backup folder next to the source,
  .bak remains and the editor state .lps. The same line there is a second
  time. Copy hits remain valid - sometimes the copy is the only occurrence -,
  but they come last: otherwise copied hits flood the hundred places and the
  The real file falls below the cut. Measured by a real session:
  230 hits in 149 files, of which 77 are real; In Go order there were only 40
  real, because 60 places of copies were occupied.}

{A file with a hundred hits may not alone the hundred places
  flood: what lies behind it is only reported as a number.}

{The same number in the correct number/multiplicity so that the note does not
  grammatical between two languages.}

{The drawing budget is reached before all references are available. The notification shall:
  Gives both numbers so that the model knows that it can search more closely instead of
  To believe it had seen everything.}


{Regex helper (regexpr unit is FPC-Builtin). Compile error of one of the
  LLM delivered regex is treated as 'no hit'; the call point;
  check the regex once in advance and report it as an error.}

{Read and write file content byte-accurately. edit file and write file
  work on the raw bytes: line endings and the missing newline on
  File ends remain, a file is not rewritten.}
function ReadFileBytes(const aPath: string; out aText: string): Boolean;
var
  s: TFileStream;
begin
  Result := False;
  aText := '';
  try
    s := TFileStream.Create(aPath, fmOpenRead or fmShareDenyNone);
    try
      SetLength(aText, s.Size);
      if s.Size > 0 then
        s.ReadBuffer(aText[1], s.Size);
      Result := True;
    finally s.Free; end;
  except
    aText := '';
    Result := False;
  end;
end;

{The contents of a file for the change message. An unreadable, binary
  or too large a file does not report anything: the surface shows no diff,
  Instead of showing half content.}
function EditReportText(const aPath: string; out aText: string): Boolean;
var
  s: TFileStream;
  n: Int64;
begin
  Result := False;
  aText := '';
  try
    s := TFileStream.Create(aPath, fmOpenRead or fmShareDenyNone);
    try
      n := s.Size;
      if (n >= 0) and (n <= EDIT_REPORT_MAX) then
        begin
          SetLength(aText, n);
          if n > 0 then
            s.ReadBuffer(aText[1], n);
          if Pos(#0, aText) = 0 then
            Result := True
          else
            aText := '';
        end;
    finally
      s.Free;
    end;
  except
    aText := '';
    Result := False;
  end;
end;

function WriteFileBytes(const aPath, aText: string): Boolean;
var
  s: TFileStream;
begin
  Result := False;
  try
    s := TFileStream.Create(aPath, fmCreate);
    try
      if aText <> '' then
        s.WriteBuffer(aText[1], Length(aText));
      Result := True;
    finally s.Free; end;
  except
    Result := False;
  end;
end;

{The path argument, as the model meant. The argument test
  the registry checks type and presence, not the content: path:''
  through. With an empty path, read file reports 'file not found:' (without path), and
  write file throws 'Cannot create empty directory' - both help the model
  No more.}


procedure RegisterFileTools(reg: TLMToolRegistry);
begin
  reg.Add(TReadFileTool.Create);
  reg.Add(TWriteFileTool.Create);
  reg.Add(TEditFileTool.Create);
  reg.Add(TListDirTool.Create);
  reg.Add(TSearchFilesTool.Create);
  reg.Add(TDeleteFileTool.Create);
  reg.Add(TMoveFileTool.Create);
  reg.Add(TCopyFileTool.Create);
  reg.Add(TCreateDirectoryTool.Create);
  reg.Add(TProjectCreateTool.Create);
end;

var
  FExternalWriter: TLMFSExternalWriter = nil;
  FAfterDiskWrite: TLMFSAfterDiskWrite = nil;
  FBufferConflict: TLMFSBufferConflict = nil;
  FBufferText: TLMFSBufferText = nil;

procedure SetExternalWriter(aWriter: TLMFSExternalWriter);
begin
  FExternalWriter := aWriter;
end;

function ExternalWriter: TLMFSExternalWriter;
begin
  Result := FExternalWriter;
end;

procedure SetAfterDiskWriteHook(aHook: TLMFSAfterDiskWrite);
begin
  FAfterDiskWrite := aHook;
end;

function AfterDiskWriteHook: TLMFSAfterDiskWrite;
begin
  Result := FAfterDiskWrite;
end;

procedure SetBufferConflictQuery(aQuery: TLMFSBufferConflict);
begin
  FBufferConflict := aQuery;
end;

function BufferConflictQuery: TLMFSBufferConflict;
begin
  Result := FBufferConflict;
end;

procedure SetBufferTextQuery(aQuery: TLMFSBufferText);
begin
  FBufferText := aQuery;
end;

function BufferTextQuery: TLMFSBufferText;
begin
  Result := FBufferText;
end;

{A plate writing process of the tool is completed. The IDE leads the
  code buffer that it has for the file.}
procedure NoteDiskWrite(const aFileName: string);
var
  h: TLMFSAfterDiskWrite;
begin
  h := FAfterDiskWrite;
  if h <> nil then
    h(aFileName);
end;

{---- write_file --------------------------------------------------------}

constructor TWriteFileTool.Create;
begin
  inherited Create('write_file',
    'Create or overwrite a text file with the given content.');
  SetLength(Spec, 3);
  Spec[0].Name := 'path'; Spec[0].Typ := ptWritePath; Spec[0].Required := True;
  Spec[0].Description := 'file path; missing parent directories are created';
  Spec[1].Name := 'content'; Spec[1].Typ := ptString; Spec[1].Required := True;
  Spec[1].Description := 'complete new content, it replaces the whole file';
  Spec[2].Name := 'force'; Spec[2].Typ := ptBoolean; Spec[2].Required := False;
  Spec[2].Description := 'required true when the IDE editor for this file holds '
    + 'its own unsaved changes (or the file has no copy on disk at all): those '
    + 'changes would be replaced and saved';
end;

function TWriteFileTool.Execute(aArgs: TJSONObject; out aErr: string): string;
var
  path, content, alt, why, btxt, regErr: string;
  existed, altOK, bonly, conflict, throughEditor: Boolean;
  w: TLMFSExternalWriter;
  q: TLMFSBufferConflict;
begin
  aErr := '';
  path := PathArg(aArgs, 'write_file', aErr);
  if path = '' then Exit('');
  content := aArgs.Get('content', '');
  {What the IDE wears for the file goes before the plate: without this question
    wrote the tool over the unstored work that the user
    just in its editor, and a never saved project got a
    Disk file that contradicts its editor word.}
  conflict := False;
  why := ''; btxt := ''; bonly := False;
  q := BufferConflictQuery;
  if q <> nil then conflict := q(path, why, btxt, bonly);
  if conflict and not aArgs.Get('force', False) then
  begin
    aErr := 'refused: ' + path + ' - ' + why + '. write_file replaces that text '
      + 'with the content you send, and the IDE saves it: the unsaved work in '
      + 'the editor would be gone. Pass force=true to go ahead, or settle the '
      + 'editor first (save_all, or editor_revert to throw its changes away).';
    Exit('');
  end;
  existed := FileExists(path);
  if existed and not DiskFileIsRegular(path, regErr) then
  begin
    aErr := regErr;
    Exit('');
  end;
  {The old content comes into the change message (diff for the
    surface), if it is suitable for this.}
  alt := '';
  altOK := True;
  if existed then
    altOK := EditReportText(path, alt);
  ForceDirectories(ExtractFileDir(path));
  {Write bytes directly: TStringList.Text would end lines on the
    Normalize platform format and change the trailing Newline ->
    whole file 'modified' instead of exactly as sent by the agent.}
  w := ExternalWriter;
  throughEditor := (w <> nil) and w(path, content);
  if throughEditor then
  begin
    {the IDE has put the text in its open editor without saving}
  end
  else if not WriteFileBytes(path, content) then
  begin
    aErr := 'write failed: cannot write ' + path;
    Exit('');
  end
  else
    {own plate writing: the IDE should reload its buffer}
    NoteDiskWrite(path);
  if altOK and (Length(content) <= EDIT_REPORT_MAX) and (Pos(#0, content) = 0) then
    NoteEdit(path, alt, content);
  if existed then
    Result := 'overwrote ' + path
  else
    Result := 'created ' + path;
  if bonly then
    Result := Result + ' (the source has no file on disk: the text now stands '
      + 'in the IDE editor, which counts it as a change. Nothing was written to '
      + 'the disk and nothing was saved.)'
  else if throughEditor then
    Result := Result + ' (the change is in the open IDE editor and counts as '
      + 'unsaved there: the file on the disk is still the old one, so a build '
      + 'sees the old text until save_file is called. Ctrl+Z in the IDE takes '
      + 'it back.)';
end;

{---- edit_file ---------------------------------------------------------}

constructor TEditFileTool.Create;
begin
  inherited Create('edit_file',
    'Replace exact text in a file. oldText must occur exactly once. ' +
    'Keep oldText minimal but unique.');
  SetLength(Spec, 4);
  Spec[0].Name := 'path'; Spec[0].Typ := ptWritePath; Spec[0].Required := True;
  Spec[0].Description := 'file path';
  Spec[1].Name := 'oldText'; Spec[1].Typ := ptString; Spec[1].Required := True;
  Spec[1].Description := 'exact text to replace (must be unique)';
  Spec[2].Name := 'newText'; Spec[2].Typ := ptString; Spec[2].Required := True;
  Spec[2].Description := 'text that replaces oldText';
  Spec[3].Name := 'base'; Spec[3].Typ := ptString; Spec[3].Required := False;
  Spec[3].Description := '''disk'' (default) or ''buffer'': which text to search '
    + 'when the IDE editor holds unsaved changes for this file; ''buffer'' edits '
    + 'what the editor shows, ''disk'' edits the file on the disk';
end;

function TEditFileTool.Execute(aArgs: TJSONObject; out aErr: string): string;
var
  path, oldT, newT, content, before, why, btxt, base, regErr: string;
  count, p: Integer;
  hadCRLF: Boolean;
  bonly, conflict, throughEditor: Boolean;
  usedBuffer: Boolean;
  w: TLMFSExternalWriter;
  q: TLMFSBufferConflict;
  bt: TLMFSBufferText;
  t2: string;
begin
  aErr := '';
  path := PathArg(aArgs, 'edit_file', aErr);
  if path = '' then Exit('');
  oldT := aArgs.Get('oldText', '');
  newT := aArgs.Get('newText', '');
  base := LowerCase(aArgs.Get('base', ''));
  if oldT = '' then
  begin
    aErr := 'oldText must not be empty';
    Exit('');
  end;
  {A source without a disk file exists only in the IDE editor. It is not
    'not found', but there - the editor is your carrier, and edit file works
    on his text.}
  conflict := False;
  why := ''; btxt := ''; bonly := False; usedBuffer := False;
  q := BufferConflictQuery;
  if q <> nil then conflict := q(path, why, btxt, bonly);
  if base = 'buffer' then
  begin
    {A saved editor holds the same text as the disk:
      Conflict issue is then silent, but base="buffer" still wants its
      Version. So ask directly for the text.}
    bt := BufferTextQuery;
    if (bt <> nil) and bt(path, t2) and (t2 <> '') then
    begin
      btxt := t2;
      if why = '' then why := 'the IDE editor holds this text';
    end;
  end;
  if (not FileExists(path)) and not conflict then
  begin
    aErr := 'file not found: ' + path;
    Exit('');
  end;
  if bonly then
  begin
    usedBuffer := True;
    content := btxt;
  end
  else if not FileExists(path) then
  begin
    aErr := 'file not found: ' + path;
    Exit('');
  end
  else if conflict and (base = '') then
  begin
    {Here the caller decides, not the tool: plate and IDE carry
      different text, and each edit writes one of the two versions
      fixed. Without the statement that is meant, any election would be a loss.}
    aErr := 'refused: ' + path + ' - ' + why + '. Say which text to edit: '
      + 'base="buffer" edits what the IDE editor shows (its unsaved changes stay '
      + 'and are saved), base="disk" edits the file on the disk and writes it '
      + 'through the IDE editor, which replaces those unsaved changes.';
    Exit('');
  end
  else if base = 'buffer' then
  begin
    if btxt = '' then
    begin
      aErr := 'the IDE holds no editor text for ' + path + ' - pass base="disk" '
        + 'to edit the file on the disk';
      Exit('');
    end;
    content := btxt;
    usedBuffer := True;
  end
  else if not DiskFileIsRegular(path, regErr) then
  begin
    aErr := regErr;
    Exit('');
  end
  else if not ReadFileBytes(path, content) then
  begin
    aErr := 'read failed: cannot open ' + path;
    Exit('');
  end;
  before := content;   {Raw text before line end normalization}
  {edit file works on the raw bytes. About TStringList would be the whole
    File rewritten: CRLF became LF, and a file without a newline at the end
    I got one. A small edit then showed a diff over all the lines.}
  if Pos(#0, content) > 0 then
  begin
    aErr := 'file appears to be binary (NUL byte found): ' + path;
    Exit('');
  end;
  hadCRLF := Pos(#13#10, content) > 0;
  if hadCRLF then
    content := StringReplace(content, #13#10, #10, [rfReplaceAll]);
  count := 0;
  p := 1;
  while True do
  begin
    p := PosEx(oldT, content, p);
    if p = 0 then Break;
    Inc(count);
    Inc(p, Length(oldT));
  end;
  if count = 0 then
  begin
    if usedBuffer then
      aErr := 'oldText not found in the IDE editor text for ' + path + ' (' + why
        + '): pass base="disk" to search the file on the disk instead'
    else if conflict and FileExists(path) then
      aErr := 'oldText not found in ' + path + ' - the IDE editor holds other '
        + 'text (' + why + '), so this searched the disk copy: pass base="buffer" '
        + 'to edit what the editor shows'
    else
      aErr := 'oldText not found in ' + path;
    Exit('');
  end;
  if count > 1 then
  begin
    aErr := 'oldText occurs ' + IntToStr(count) +
      ' times; make it unique';
    Exit('');
  end;
  content := StringReplace(content, oldT, newT, []);
  if hadCRLF then
    content := StringReplace(content, #10, #13#10, [rfReplaceAll]);
  if FileExists(path) and not DiskFileIsRegular(path, regErr) then
  begin
    aErr := regErr;
    Exit('');
  end;
  w := ExternalWriter;
  throughEditor := (w <> nil) and w(path, content);
  if throughEditor then
  begin
    {the IDE has put the text in its open editor without saving}
  end
  else if not WriteFileBytes(path, content) then
  begin
    aErr := 'write failed: cannot write ' + path;
    Exit('');
  end
  else
    NoteDiskWrite(path);
  if (Length(before) <= EDIT_REPORT_MAX) and (Length(content) <= EDIT_REPORT_MAX) then
    NoteEdit(path, before, content);
  Result := 'edited ' + path;
  if bonly then
  begin
    Result := Result + ' (the source has no file on disk: the edit was applied '
      + 'to the IDE editor text, which counts it as a change. Nothing was '
      + 'written to the disk and nothing was saved.)';
    if base = 'disk' then
      Result := Result + ' - base="disk" is not possible here, there is no '
        + 'file on the disk to edit';
  end
  else if usedBuffer then
    Result := Result + ' (applied to the IDE editor text, not to the disk copy: '
      + why + ')'
  else if throughEditor then
    Result := Result + ' (the change is in the open IDE editor and counts as '
      + 'unsaved there: the file on the disk is still the old one, so a build '
      + 'sees the old text until save_file is called. Ctrl+Z in the IDE takes '
      + 'it back.)';
end;



{---- delete_file -------------------------------------------------------}

{Copies a file byte-accurately. The file on the target is first opened,
  if the source is legible; Therefore, a termination leaves no half
  Copy if the source was not open. A Mistake in Writing
  is reported, but the target may have already partly arisen.}
function CopyFileBytes(const aSource, aDestination: string): Boolean;
var
  src, dst: TFileStream;
  buf: array[0..65535] of Byte;
  n, total: Int64;
begin
  Result := False;
  src := nil;
  dst := nil;
  try
    try
      src := TFileStream.Create(aSource, fmOpenRead or fmShareDenyNone);
      dst := TFileStream.Create(aDestination, fmCreate);
      total := src.Size;
      while total > 0 do
      begin
        n := total;
        if n > SizeOf(buf) then n := SizeOf(buf);
        src.ReadBuffer(buf, n);
        dst.WriteBuffer(buf, n);
        Dec(total, n);
      end;
      Result := True;
    except
      Result := False;
    end;
  finally
    if dst <> nil then dst.Free;
    if src <> nil then src.Free;
  end;
end;

constructor TDeleteFileTool.Create;
begin
  inherited Create('delete_file',
    'Delete one file from the disk. Refuses when the IDE editor holds unsaved '
    + 'changes unless force=true is passed.');
  Writing := True;
  SetLength(Spec, 2);
  Spec[0].Name := 'path'; Spec[0].Typ := ptWritePath; Spec[0].Required := True;
  Spec[0].Description := 'file to delete';
  Spec[1].Name := 'force'; Spec[1].Typ := ptBoolean; Spec[1].Required := False;
  Spec[1].Description := 'true deletes even when the IDE editor holds unsaved '
    + 'changes for this file';
end;

function TDeleteFileTool.Execute(aArgs: TJSONObject; out aErr: string): string;
var
  path, why, btxt: string;
  conflict, bonly: Boolean;
  q: TLMFSBufferConflict;
begin
  aErr := '';
  path := PathArg(aArgs, 'delete_file', aErr);
  if path = '' then Exit('');
  if DirectoryExists(path) then
  begin
    aErr := 'delete_file removes files, not directories: ' + path;
    Exit('');
  end;
  if not FileExists(path) then
  begin
    aErr := 'file not found: ' + path;
    Exit('');
  end;
  conflict := False;
  why := ''; btxt := ''; bonly := False;
  q := BufferConflictQuery;
  if q <> nil then conflict := q(path, why, btxt, bonly);
  if conflict and not aArgs.Get('force', False) then
  begin
    aErr := 'refused: ' + path + ' - ' + why + '. delete_file would remove the '
      + 'file whose open IDE editor holds unsaved work. Pass force=true to delete '
      + 'the disk copy anyway, or settle the editor first.';
    Exit('');
  end;
  if not DeleteFile(path) then
  begin
    aErr := 'delete failed: cannot remove ' + path;
    Exit('');
  end;
  Result := 'deleted ' + path;
  if conflict then
    Result := Result + ' (the IDE editor had unsaved text for this file; '
      + 'its buffer is now stale)';
end;

{---- move_file ---------------------------------------------------------}

constructor TMoveFileTool.Create;
begin
  inherited Create('move_file',
    'Move or rename one file. Missing parent directories of the destination '
    + 'are created; an existing destination is only replaced with overwrite=true.');
  Writing := True;
  SetLength(Spec, 4);
  Spec[0].Name := 'path'; Spec[0].Typ := ptPath; Spec[0].Required := True;
  Spec[0].Description := 'source file';
  Spec[1].Name := 'destination'; Spec[1].Typ := ptWritePath;
  Spec[1].Required := True;
  Spec[1].Description := 'target file; parent directories are created';
  Spec[2].Name := 'overwrite'; Spec[2].Typ := ptBoolean;
  Spec[2].Required := False;
  Spec[2].Description := 'replace an existing destination (default false)';
  Spec[3].Name := 'force'; Spec[3].Typ := ptBoolean; Spec[3].Required := False;
  Spec[3].Description := 'move even when the IDE editor holds unsaved changes '
    + 'for the source';
end;

function TMoveFileTool.Execute(aArgs: TJSONObject; out aErr: string): string;
var
  src, dst, why, btxt: string;
  conflict, bonly, moved: Boolean;
  q: TLMFSBufferConflict;
begin
  aErr := '';
  src := PathArg(aArgs, 'move_file', aErr);
  if src = '' then Exit('');
  dst := ExpandUserHome(aArgs.Get('destination', ''));
  if Trim(dst) = '' then
  begin
    aErr := 'move_file: destination is required';
    Exit('');
  end;
  if not FileExists(src) then
  begin
    aErr := 'file not found: ' + src;
    Exit('');
  end;
  if not DiskFileIsRegular(src, aErr) then Exit('');
  if DirectoryExists(dst) then
  begin
    aErr := 'destination is a directory: ' + dst;
    Exit('');
  end;
  if SameText(ExpandFileName(src), ExpandFileName(dst)) then
  begin
    aErr := 'source and destination are the same file: ' + src;
    Exit('');
  end;
  conflict := False;
  why := ''; btxt := ''; bonly := False;
  q := BufferConflictQuery;
  if q <> nil then conflict := q(src, why, btxt, bonly);
  if conflict and not aArgs.Get('force', False) then
  begin
    aErr := 'refused: ' + src + ' - ' + why + '. move_file would move the file '
      + 'whose open IDE editor holds unsaved work. Pass force=true to move the '
      + 'disk copy anyway, or settle the editor first.';
    Exit('');
  end;
  if FileExists(dst) then
  begin
    if not DiskFileIsRegular(dst, aErr) then Exit('');
    if not aArgs.Get('overwrite', False) then
    begin
      aErr := 'destination already exists: ' + dst +
        ' (pass overwrite=true to replace it)';
      Exit('');
    end;
  end;
  if not ForceDirectories(ExtractFileDir(dst)) then
  begin
    aErr := 'cannot create the destination folder: ' + ExtractFileDir(dst);
    Exit('');
  end;
  moved := RenameFile(src, dst);
  if not moved then
  begin
    {Other drives make RenameFile fail; Then copy and first
      Delete if the copy is complete.}
    if CopyFileBytes(src, dst) and DeleteFile(src) then
      moved := True;
  end;
  if not moved then
  begin
    if FileExists(dst) and (not aArgs.Get('overwrite', False)) then
      aErr := 'move failed: destination already exists: ' + dst
    else
      aErr := 'move failed: cannot move ' + src + ' to ' + dst;
    Exit('');
  end;
  NoteDiskWrite(dst);
  Result := 'moved ' + src + ' to ' + dst;
  if conflict then
    Result := Result + ' (the source editor had unsaved text; its buffer is now '
      + 'stale)';
end;

{---- copy_file ---------------------------------------------------------}

constructor TCopyFileTool.Create;
begin
  inherited Create('copy_file',
    'Copy one file byte-for-byte. Missing parent directories of the '
    + 'destination are created; an existing destination is only replaced with '
    + 'overwrite=true.');
  Writing := True;
  SetLength(Spec, 3);
  Spec[0].Name := 'path'; Spec[0].Typ := ptPath; Spec[0].Required := True;
  Spec[0].Description := 'source file';
  Spec[1].Name := 'destination'; Spec[1].Typ := ptWritePath;
  Spec[1].Required := True;
  Spec[1].Description := 'target file; parent directories are created';
  Spec[2].Name := 'overwrite'; Spec[2].Typ := ptBoolean;
  Spec[2].Required := False;
  Spec[2].Description := 'replace an existing destination (default false)';
end;

function TCopyFileTool.Execute(aArgs: TJSONObject; out aErr: string): string;
var
  src, dst: string;
begin
  aErr := '';
  src := PathArg(aArgs, 'copy_file', aErr);
  if src = '' then Exit('');
  dst := ExpandUserHome(aArgs.Get('destination', ''));
  if Trim(dst) = '' then
  begin
    aErr := 'copy_file: destination is required';
    Exit('');
  end;
  if not FileExists(src) then
  begin
    aErr := 'file not found: ' + src;
    Exit('');
  end;
  if not DiskFileIsRegular(src, aErr) then Exit('');
  if DirectoryExists(dst) then
  begin
    aErr := 'destination is a directory: ' + dst;
    Exit('');
  end;
  if SameText(ExpandFileName(src), ExpandFileName(dst)) then
  begin
    aErr := 'source and destination are the same file: ' + src;
    Exit('');
  end;
  if FileExists(dst) then
  begin
    if not DiskFileIsRegular(dst, aErr) then Exit('');
    if not aArgs.Get('overwrite', False) then
    begin
      aErr := 'destination already exists: ' + dst +
        ' (pass overwrite=true to replace it)';
      Exit('');
    end;
  end;
  if not ForceDirectories(ExtractFileDir(dst)) then
  begin
    aErr := 'cannot create the destination folder: ' + ExtractFileDir(dst);
    Exit('');
  end;
  if not CopyFileBytes(src, dst) then
  begin
    aErr := 'copy failed: cannot copy ' + src + ' to ' + dst;
    Exit('');
  end;
  NoteDiskWrite(dst);
  Result := 'copied ' + src + ' to ' + dst;
end;

{---- create_directory --------------------------------------------------}

constructor TCreateDirectoryTool.Create;
begin
  inherited Create('create_directory',
    'Create a directory. Parent directories are created by default; an '
    + 'existing directory is reported without changing anything.');
  Writing := True;
  SetLength(Spec, 2);
  Spec[0].Name := 'path'; Spec[0].Typ := ptWritePath; Spec[0].Required := True;
  Spec[0].Description := 'directory to create';
  Spec[1].Name := 'recursive'; Spec[1].Typ := ptBoolean;
  Spec[1].Required := False;
  Spec[1].Description := 'create missing parents (default true); false creates '
    + 'only the last level';
end;

function TCreateDirectoryTool.Execute(aArgs: TJSONObject; out aErr: string): string;
var
  path: string;
  recursive, made: Boolean;
begin
  aErr := '';
  path := PathArg(aArgs, 'create_directory', aErr);
  if path = '' then Exit('');
  if FileExists(path) then
  begin
    aErr := 'path exists as a file, not a directory: ' + path;
    Exit('');
  end;
  if DirectoryExists(path) then
    Exit('directory already exists: ' + path);
  recursive := aArgs.Get('recursive', True);
  if recursive then
    made := ForceDirectories(path)
  else
    made := CreateDir(path);
  if not made then
  begin
    if recursive then
      aErr := 'cannot create directory: ' + path
    else
      aErr := 'cannot create directory (the parent may not exist): ' + path;
    Exit('');
  end;
  Result := 'created directory ' + path;
end;


{---- project_create -----------------------------------------------------}

{Project names are Pascal identifiers: first character a letter, then letters,
  digits and underscore. A path or space would not be a name but another
  target; the tool only accepts names.}
function ScaffoldNameValid(const aName: string; out aErr: string): Boolean;
var
  i: Integer;
  c: char;
begin
  Result := False;
  aErr := '';
  if aName = '' then
  begin
    aErr := 'project_create: name is required';
    Exit;
  end;
  c := aName[1];
  if not (c in ['A'..'Z', 'a'..'z']) then
  begin
    aErr := 'project_create: name must start with a letter';
    Exit;
  end;
  for i := 1 to Length(aName) do
    if not (aName[i] in ['A'..'Z', 'a'..'z', '0'..'9', '_']) then
    begin
      aErr := 'project_create: name must be a Pascal identifier '
        + '(letters, digits, underscore; no spaces or slashes): ' + aName;
      Exit;
    end;
  Result := True;
end;

function ScaffoldWidgetValid(const aWidget: string; out aErr: string): Boolean;
const
  Known: array[0..9] of string = ('gtk2', 'gtk3', 'qt5', 'qt6', 'qt2', 'cocoa',
    'win32', 'win64', 'carbon', 'fpgui');
var
  i: Integer;
  list: string;
begin
  { Only widgetsets that can produce a window are accepted: a scaffolded gui
    project must build, and "nogui" or a misspelling builds a binary that
    shows nothing or fails late in the linker. }
  Result := False;
  aErr := '';
  list := '';
  for i := 0 to High(Known) do
  begin
    if SameText(Known[i], aWidget) then Exit(True);
    if list = '' then list := Known[i] else list := list + ', ' + Known[i];
  end;
  aErr := 'project_create: widgetset must be one of ' + list + ' (or empty = '
    + 'the widgetset of the building IDE), not ' + aWidget;
end;

function ScaffoldLpi(const aName, aKind, aUnit, aWidget: string): string;
var
  packages, units, buildmodes, macros: string;
begin
  if aKind = 'gui' then
    packages :=
      '    <RequiredPackages Count="1">' + LineEnding +
      '      <Item1>' + LineEnding +
      '        <PackageName Value="LCL"/>' + LineEnding +
      '      </Item1>' + LineEnding +
      '    </RequiredPackages>' + LineEnding
  else
    packages := '';
  if aKind = 'gui' then
    units :=
      '    <Units Count="2">' + LineEnding +
      '      <Unit0>' + LineEnding +
      '        <Filename Value="' + aName + '.lpr"/>' + LineEnding +
      '        <IsPartOfProject Value="True"/>' + LineEnding +
      '        <IsMainUnit Value="True"/>' + LineEnding +
      '      </Unit0>' + LineEnding +
      '      <Unit1>' + LineEnding +
      '        <Filename Value="' + aUnit + '.pas"/>' + LineEnding +
      '        <IsPartOfProject Value="True"/>' + LineEnding +
      '        <ComponentName Value="Form1"/>' + LineEnding +
      '        <HasResources Value="True"/>' + LineEnding +
      '        <ResourceBaseClass Value="Form"/>' + LineEnding +
      '        <UnitName Value="' + aUnit + '"/>' + LineEnding +
      '      </Unit1>' + LineEnding +
      '    </Units>' + LineEnding
  else
    units :=
      '    <Units>' + LineEnding +
      '      <Unit>' + LineEnding +
      '        <Filename Value="' + aName + '.lpr"/>' + LineEnding +
      '        <IsPartOfProject Value="True"/>' + LineEnding +
      '      </Unit>' + LineEnding +
      '    </Units>' + LineEnding;
  { The widgetset is a project macro, not a compiler option. It names the
    widgetset the project is meant for, and the IDE shows it under
    Project Options > Config and Target. Command line lazbuild 4.8 does not use
    it - there the widgetset comes from --ws and its default is gtk2, so on an
    installation that prebuilds qt5/qt6 only (Arch and friends) a plain
    `lazbuild proj.lpi` fails to link on -lgtk-x11-2.0. Documented in
    LIMITATIONS.md; the tests pass --ws for the same reason. }
  buildmodes :=
    '    <BuildModes>' + LineEnding +
    '      <Item Name="Default" Default="True"/>' + LineEnding +
    '    </BuildModes>' + LineEnding;
  if (aKind = 'gui') and (aWidget <> '') then
  begin
    macros :=
      '        <MacroValues Count="1">' + LineEnding +
      '          <Macro1 Name="LCLWidgetType" Value="' + aWidget + '"/>' + LineEnding +
      '        </MacroValues>' + LineEnding;
    buildmodes :=
      '    <BuildModes>' + LineEnding +
      '      <Item Name="Default" Default="True">' + LineEnding +
      macros +
      '      </Item>' + LineEnding +
      '    </BuildModes>' + LineEnding;
  end;
  Result :=
    '<?xml version="1.0" encoding="UTF-8"?>' + LineEnding +
    '<CONFIG>' + LineEnding +
    '  <ProjectOptions>' + LineEnding +
    '    <Version Value="12"/>' + LineEnding +
    '    <General>' + LineEnding +
    '      <Flags>' + LineEnding +
    '        <MainUnitHasCreateFormStatements Value="False"/>' + LineEnding +
    '        <MainUnitHasTitleStatement Value="False"/>' + LineEnding +
    '        <MainUnitHasScaledStatement Value="False"/>' + LineEnding +
    '      </Flags>' + LineEnding +
    '      <SessionStorage Value="InProjectDir"/>' + LineEnding +
    '      <Title Value="' + aName + '"/>' + LineEnding +
    '      <UseAppBundle Value="False"/>' + LineEnding +
    '      <ResourceType Value="res"/>' + LineEnding +
    '    </General>' + LineEnding +
    buildmodes +
    '    <PublishOptions>' + LineEnding +
    '      <Version Value="2"/>' + LineEnding +
    '    </PublishOptions>' + LineEnding +
    '    <RunParams>' + LineEnding +
    '      <FormatVersion Value="2"/>' + LineEnding +
    '    </RunParams>' + LineEnding +
    packages + units +
    '  </ProjectOptions>' + LineEnding +
    '  <CompilerOptions>' + LineEnding +
    '    <Version Value="11"/>' + LineEnding +
    '    <Target>' + LineEnding +
    '      <Filename Value="' + aName + '"/>' + LineEnding +
    '    </Target>' + LineEnding +
    '    <SearchPaths>' + LineEnding +
    '      <UnitOutputDirectory Value="lib"/>' + LineEnding +
    '    </SearchPaths>' + LineEnding +
    '    <Linking>' + LineEnding +
    '      <Debugging>' + LineEnding +
    '        <DebugInfoType Value="dsDwarf3"/>' + LineEnding +
    '        <UseLineInfoUnit Value="False"/>' + LineEnding +
    '      </Debugging>' + LineEnding +
    '    </Linking>' + LineEnding +
    '    <Other>' + LineEnding +
    '      <CustomOptions Value="-gl"/>' + LineEnding +
    '    </Other>' + LineEnding +
    '  </CompilerOptions>' + LineEnding +
    '</CONFIG>' + LineEnding;
end;

function ScaffoldLpr(const aName, aKind, aUnit: string): string;
begin
  if aKind = 'gui' then
    Result :=
      'program ' + aName + ';' + LineEnding +
      '{$mode objfpc}{$H+}' + LineEnding +
      LineEnding +
      'uses' + LineEnding +
      '  Forms, Interfaces, ' + aUnit + ';' + LineEnding +
      LineEnding +
      'begin' + LineEnding +
      '  Application.Initialize;' + LineEnding +
      '  Application.CreateForm(TForm1, Form1);' + LineEnding +
      '  Application.Run;' + LineEnding +
      'end.' + LineEnding
  else if aKind = 'library' then
    Result :=
      'library ' + aName + ';' + LineEnding +
      '{$mode objfpc}{$H+}' + LineEnding +
      LineEnding +
      'uses' + LineEnding +
      '  SysUtils;' + LineEnding +
      LineEnding +
      'function ' + aName + 'Add(a, b: Integer): Integer; cdecl;' + LineEnding +
      'begin' + LineEnding +
      '  Result := a + b;' + LineEnding +
      'end;' + LineEnding +
      LineEnding +
      'exports ' + aName + 'Add;' + LineEnding +
      LineEnding +
      'begin' + LineEnding +
      'end.' + LineEnding
  else
    Result :=
      'program ' + aName + ';' + LineEnding +
      '{$mode objfpc}{$H+}' + LineEnding +
      LineEnding +
      'uses' + LineEnding +
      '  SysUtils;' + LineEnding +
      LineEnding +
      'begin' + LineEnding +
      '  WriteLn(''hello from a scaffolded project'');' + LineEnding +
      'end.' + LineEnding;
end;

function ScaffoldUnit(const aUnit: string): string;
begin
  Result :=
    'unit ' + aUnit + ';' + LineEnding +
    '{$mode objfpc}{$H+}' + LineEnding +
    LineEnding +
    'interface' + LineEnding +
    LineEnding +
    'uses' + LineEnding +
    '  Classes, SysUtils, Forms, Controls, Graphics, Dialogs;' + LineEnding +
    LineEnding +
    'type' + LineEnding +
    '  TForm1 = class(TForm)' + LineEnding +
    '  private' + LineEnding +
    '  public' + LineEnding +
    '  end;' + LineEnding +
    LineEnding +
    'var' + LineEnding +
    '  Form1: TForm1;' + LineEnding +
    LineEnding +
    'implementation' + LineEnding +
    LineEnding +
    '{$R *.lfm}' + LineEnding +
    LineEnding +
    'end.' + LineEnding;
end;

function ScaffoldForm(const aName: string): string;
begin
  Result :=
    'object Form1: TForm1' + LineEnding +
    '  Left = 200' + LineEnding +
    '  Top = 100' + LineEnding +
    '  Width = 400' + LineEnding +
    '  Height = 300' + LineEnding +
    '  Caption = ''' + aName + '''' + LineEnding +
    'end' + LineEnding;
end;

function SaveScaffoldFile(const aPath, aText: string): Boolean;
var
  sl: TStringList;
begin
  Result := False;
  sl := TStringList.Create;
  try
    sl.Text := aText;
    sl.SaveToFile(aPath);
    Result := True;
  except
    Result := False;
  end;
  sl.Free;
end;

constructor TProjectCreateTool.Create;
begin
  inherited Create('project_create',
    'Create a ready-to-build FPC/Lazarus project in an empty folder: console, '
    + 'gui (with a form and .lfm) or library. It writes .lpi/.lpr and the '
    + 'needed source files only; it does not open the project.');
  Writing := True;
  SetLength(Spec, 5);
  Spec[0].Name := 'directory'; Spec[0].Typ := ptWritePath;
  Spec[0].Required := True;
  Spec[0].Description := 'folder for the new project; created when missing';
  Spec[1].Name := 'name'; Spec[1].Typ := ptString; Spec[1].Required := True;
  Spec[1].Description := 'Pascal project name (letters, digits, underscore)';
  Spec[2].Name := 'kind'; Spec[2].Typ := ptString; Spec[2].Required := False;
  Spec[2].Description := 'console (default), gui or library';
  Spec[3].Name := 'overwrite'; Spec[3].Typ := ptBoolean;
  Spec[3].Required := False;
  Spec[3].Description := 'replace existing template files (default false)';
  Spec[4].Name := 'widgetset'; Spec[4].Typ := ptString;
  Spec[4].Required := False;
  Spec[4].Description := 'gui only: LCL widgetset for the project (gtk2, gtk3, '
    + 'qt5, qt6, qt2, cocoa, win32, win64, carbon, fpgui); empty = widgetset of '
    + 'the IDE that builds it. Note: command line lazbuild needs --ws=<name>, '
    + 'it does not read this value.';
end;

function TProjectCreateTool.Execute(aArgs: TJSONObject; out aErr: string): string;
var
  dir, projectName, kind, unitBase, widget: string;
  i, n: Integer;
  names: array[0..3] of string;
  texts: array[0..3] of string;
  files: TJSONArray;
  o: TJSONObject;
begin
  aErr := '';
  dir := ExpandUserHome(aArgs.Get('directory', ''));
  if Trim(dir) = '' then
  begin
    aErr := 'project_create: directory is required';
    Exit('');
  end;
  projectName := Trim(aArgs.Get('name', ''));
  if not ScaffoldNameValid(projectName, aErr) then Exit('');
  kind := LowerCase(Trim(aArgs.Get('kind', 'console')));
  if kind = '' then kind := 'console';
  if (kind <> 'console') and (kind <> 'gui') and (kind <> 'library') then
  begin
    aErr := 'project_create: kind must be console, gui or library, not ' + kind;
    Exit('');
  end;
  if kind = 'gui' then
  begin
    unitBase := LowerCase(projectName) + 'unit';
    n := 4;
    names[0] := projectName + '.lpi';
    names[1] := projectName + '.lpr';
    names[2] := unitBase + '.pas';
    names[3] := unitBase + '.lfm';
    widget := LowerCase(Trim(aArgs.Get('widgetset', '')));
    if widget <> '' then
      if not ScaffoldWidgetValid(widget, aErr) then Exit('');
    texts[0] := ScaffoldLpi(projectName, kind, unitBase, widget);
    texts[1] := ScaffoldLpr(projectName, kind, unitBase);
    texts[2] := ScaffoldUnit(unitBase);
    texts[3] := ScaffoldForm(projectName);
  end
  else
  begin
    unitBase := '';
    n := 2;
    names[0] := projectName + '.lpi';
    names[1] := projectName + '.lpr';
    texts[0] := ScaffoldLpi(projectName, kind, unitBase, '');
    texts[1] := ScaffoldLpr(projectName, kind, unitBase);
  end;
  for i := 0 to n - 1 do
    names[i] := ExpandFileName(IncludeTrailingPathDelimiter(dir) + names[i]);
  for i := 0 to n - 1 do
    if FileExists(names[i]) then
    begin
      if not DiskFileIsRegular(names[i], aErr) then Exit('');
      if not aArgs.Get('overwrite', False) then
      begin
        aErr := 'project_create: file already exists: ' + names[i]
          + ' (pass overwrite=true to replace the template files)';
        Exit('');
      end;
    end;
  if not ForceDirectories(dir) then
  begin
    aErr := 'project_create: cannot create directory: ' + dir;
    Exit('');
  end;
  for i := 0 to n - 1 do
    if not SaveScaffoldFile(names[i], texts[i]) then
    begin
      aErr := 'project_create: cannot write ' + names[i];
      Exit('');
    end;
  files := TJSONArray.Create;
  o := TJSONObject.Create;
  try
    for i := 0 to n - 1 do
      files.Add(names[i]);
    o.Add('directory', ExpandFileName(dir));
    o.Add('name', projectName);
    o.Add('kind', kind);
    o.Add('project_file', names[0]);
    if (kind = 'gui') and (widget <> '') then
      o.Add('widgetset', widget);
    o.Add('files', files);
    o.Add('count', files.Count);
    Result := o.FormatJSON;
  finally
    o.Free;
  end;
end;

end.
