{ SPDX-License-Identifier: Apache-2.0 }
{
  lazagent_mcp - IDE adapter (level 3)

  Includes ALL Lazarus IDE calls. No other unit from level 4/5 shall:
  Use IDEIntf/BuildIntf units directly. Facilitate adjustments for:
  Lazarus version change and allows headless testing of the tool level.

  Main-thread access only (IDE is single-threaded).

  License: Apache-2.0 (see LICENSE and NOTICE)
}
unit lm.ideapi;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, StrUtils, Controls, Forms, fpjson,
  LCLType, LCLVersion, LazIDEIntf, ProjectIntf, CompOptsIntf, MacroIntf,
  SrcEditorIntf, IDEMsgIntf,
  IDEExternToolIntf, IDECommands, LazDebuggerIntfBaseTypes,
  LazLoggerBase, LazFileUtils,
  CodeToolManager, CodeCache,
  lm.roots, lm.projectpaths;


type
  {Duenner Adapter about the IDE; All methods are safe against
    "IDE not yet ready" (LazarusIDE = nil).}
  TLMIdeApi = class
  private
    FOpenAddedToProject: Boolean;
    function GetOpenAddedToProject: Boolean; inline;
    procedure CollectMessages(AMessages: TJSONArray;
      out AErrorCount, AWarnCount: Integer;
      AMinUrgency: TMessageLineUrgency);
  public
    function Available: Boolean;
    {A project does not have to be stored, but one must be open,
      otherwise name, units and search paths are empty - and the answer may then
      Do not sound like a never saved project.}
    function HasActiveProject: Boolean;
    function IdeVersion: string;
    function ActiveProjectName: string;
    function ActiveProjectFile: string;
    function ActiveProjectUnitCount: Integer;
    function ActiveProjectUnitName(AIndex: Integer): string;
    function ActiveProjectUnitIsMain(AIndex: Integer): Boolean;
    {True if the file is led in the project as part of the project.}
    function ActiveProjectUnitIsPart(AIndex: Integer): Boolean;
    {The search path string as the project file holds it (';' separate);
      Without a project. Decomposed into lm.projectpaths.SplitProjectPathList.}
    {Folder of the open project (the .lpi folder); '' without project.}
    function ActiveProjectFolder: string;
    {The search paths entered in the project (-Fu, -Fi, source text paths),
      Macro and relative to the project folder. aPaths only gets
      existing folders; aSkipped any entry that does not exist as
      'raw -> dissolved'. Return = number of folders in aPaths.
      Folders of dependent packages do not appear here: they are only read
      the project itself.}
    function ProjectSearchPaths(aPaths: TStrings; aSkipped: TStrings): Integer;
    {The name of the construction mode that the IDE is currently discontinuing ('' if no
      Project is open or the IDE does not name. The IDE holds the
      privately employed manner; Her macro machine knows her as
      $(BuildMode) (registered in ide/buildmanager.pas:463 and :560).}
    function ActiveBuildModeName: string;
    {The folder that the IDE uses as its MAIN SLAGE: it comes from its
      --pcp switch, not from the environment. The terminal CLI can never
      know; the IDE can submit it to the core. Empty if the IDE is not
      is ready.}
    function PrimaryConfigDir: string;
    {The working directory of the IDE process. The Last Assumption for One
      relative worms: measured on 2026-11-14 the IDE as
      /home/muckl/.lazarus/bin/lazarus with cwd /home/muckl, while a
      a never-saved project carries its sources relative to the directory in
      which should have been stored (/home/muckl/tmp).}
    function WorkingDir: string;
    {The open files remembered by the IDE (its session list) —
      always absolute paths, even if the project was never stored and the
      Editors themselves have only relative names. You can get away from it.
      Only the folder; It is checked as with any candidate with FileExists.}
    function RecentOpenFileNames(aList: TStrings): Integer;
    {True, if the last OpenFile call turns the file as a unit into active
      Project has entered - the answer of the tool calls this.}
    property OpenedFileWasAddedToProject: Boolean read GetOpenAddedToProject;
    {Editor}
    function EditorCount: Integer;
    function EditorFileName(AIndex: Integer): string;
    function EditorCaretLine(AIndex: Integer): Integer;

  {Set the cursor in an open file on a line and the file to
    the IDE runs to where its own
    Cursor stands, and a tool call does not bring the focus by itself.}
  function EditorPlaceCaret(const AFileName: string; ALine: Integer): string; {-1}
    function EditorText(AIndex: Integer): string;
    function EditorSetText(AIndex: Integer; const AText: string): string;
    function EditorEditText(AIndex: Integer; const AOld, ANew: string;
      AReplaceAll: Boolean): string; {'' ok}
    function EditorModified(AIndex: Integer): Boolean;
    function EditorSave(AIndex: Integer): string;
    {Saves exactly this one file. DoSaveAll always throws out all editors
      on the plate and thus surprises half-finished work of the user.}
    function EditorCloseAt(AIndex: Integer): string;
    {Close the editor at this point without question and without
      store. Only in case his text is just on the plate
      Otherwise, work would be gone.}
    function EditorSaveOne(const AFileName: string): string;
    {True if the active project does not have a file on the disk (never)
      stored. Then each save in the IDE opens a back question.}
    function ProjectIsVirtual: Boolean;
    {Reason why a tool may not do something if the open project does not
      disk file has: each IDE's own memory street then opens a
      Memory-sub-dialogue. ''That means it can be done.}
    function VirtualProjectWorkNote: string;
    {A breakpoint in a file that does not build the open project fires
      never - the debugger of the IDE will not find the origin code otherwise. This sees
      like a defect of the tool, but is the most questionable kind, like a
      An agentic run can fail. '' means: the file belongs to the
      Project; otherwise the hint of what the IDE knows instead.}
    function BreakpointFileNote(const AFileName: string): string;
    {Same, but with the editors who are currently doing their own work.}
    function UnsavableWorkNote: string;
    function EditorIndexOfFile(const AFileName: string): Integer; {-1}
    {index of the open editor that holds the same file as a name, such as
      the IDE or the user calls it: first the whole name, then - if the
      The name is not called a folder - the womb alone. Never
      stored project carries 'unit1.pas' relative, the editor of the same
      file means the same; An absolutely worn name finds the relatively
      The editor file is worn anyway. -1 without hits. Only for reading
      (Search, message) - for writing belongs the exact EditorIndexOfFile.}
    function EditorIndexOfSourceName(const AFileName: string): Integer;
    {How many open editors have the same tragedy, and which ones:
      Most means that a naked name is not a decision.}
    function EditorBaseNameCandidates(const AFileName: string;
      aOut: TStrings): Integer;
    {The editor that carries the same file, even if the IDE carries it under a
      bare name (never-saved project). Resolution uses ExistingSourceFiles; two
      matching carrier names in different directories do not match here.}
    function EditorIndexOfSameFile(const AFileName: string): Integer; {-1}
    {Writes AText into the file if an editor is open:
      Text comes to the editor buffer, the CodeTools buffer is updated
      This file is saved via the IDE. Return True =
      done. False = no open editor (or IDE could not)
      save) -> the caller himself writes to the disk. Without this
      Way the IDE sees a foreign write operation on an open file
      and asks modal if to reload.}
    function WriteFileThroughEditor(const AFileName: string;
      const AText: string): Boolean;
    {Number of open editors whose CodeTools buffers have the file on the
      Plate looks as foreignly modified – this is exactly what the IDE sees in the
      Look, and that gives rise to the question.}
    function OpenEditorsChangedOnDiskCount: Integer;
    {The code buffer that the IDE knows for a file (even without open)
      editor), or nil.}
    function CodeBufferForFile(const AFileName: string): TCodeBuffer;
    function CodeBufferExistsForFile(const AFileName: string): Boolean;
    {True, if the IDE makes its buffer version for the file obsolete on the
      Plate sees - that's exactly what leads her to the back question.}
    function CodeBufferOnDiskIsStale(const AFileName: string): Boolean;
    {Does the buffer have its own unstored changes? They stand still.}
    function CodeBufferIsModified(const AFileName: string): Boolean;
    {Get the plate holder into the buffer of the IDE. A buffer with its own
      Unstored changes remain unaffected.}
    function RefreshCodeBufferFromDisk(const AFileName: string): Boolean;
    function ForceRefreshCodeBufferFromDisk(const AFileName: string): Boolean;
    {The text that the IDE holds in its buffer for the file (empty if
      She does not know a buffer.}
    function CodeBufferText(const AFileName: string): string;
    {Number of project sources whose buffer the IDE as on the plate
      Looks changed - exactly the list from which your back question
      "Files on the data carrier have been modified" is made.}
    function ProjectSourcesChangedOnDiskCount: Integer;
    {Like ProjectSourcesChangedOnDiskCount, but before with the devaluation of the
      File state caches that DoCheckFilesOnDisk makes before your back question.}
    function ProjectSourcesChangedOnDiskCountFresh: Integer;
    function OpenFile(const AFileName: string; ALine: Integer): string;
    function SaveAll: string;
    function TargetExecutable: string;
    {Semantic declaration search via CodeTools (CodeToolBoss).
      ALine/ACol = Cursor position of the identifier; AIdentifier only for
      the error message. Delivers 'path:line' or '' + error in AErr.}
    function FindDefinition(const AFileName: string; ALine, ACol: Integer;
      const AIdentifier: string; out AErr, AFile: string; out ALineOut,
      AColOut: Integer): Boolean;
    function AddFileToProject(const AFileName: string;
      AAddToUses: Boolean): string;
    function RemoveFileFromProject(const AFileName: string): string;
    {Do a search path to the compiler options of the open project and
      Save project file. AWritten is the form that is actually in the
      File stands: a relative path to the project file folder if both
      have the same root ('vendor/src', '../components'), otherwise the
      absolute path. '' if nothing has been entered (defective or already
      present).}
    function AddSearchPath(const APath: string; out AWritten: string): string;
    {ADiscardUnsaved: a project without disk file - usually the empty
      Standard project that creates the IDE without a project - silently give up, instead
      Cancellation. The IDE does not ask, see CloseProject in
      ide/sourcefilemanager.pas.}
    function OpenProject(const AFileName: string;
      ADiscardUnsaved: Boolean): string;
    function CloseProject(ADiscardUnsaved: Boolean): string;
    {Build}
    function IsBuildRunning: Boolean;
    {Title of the modal dialog box that the IDE currently has open ('' = none).
      A modal field holds the main thread: a build in this state looks
      from the outside like a slope, and an agent cannot answer the question
      answer. Finding 2026-11-14: "Files on the data carrier were
      "modified:" blocked DoBuildProject 82 seconds after own
      Plate writing programs that had obsolete IDE buffers. Only in
      call the main thread (screen).}
    function ModalDialogCaption: string;
    function BuildProject(ABuildAll: Boolean; out AErrors: TJSONArray;
      out AErrorCount, AWarnCount: Integer): string;
    function ClearBuildMessages: string;
    {Only read the existing Messages views (no build).
      aAll=True -> also Info/Hint lines; otherwise from Warning onwards.}
    function ReadBuildMessages(out AMessages: TJSONArray;
      out AErrorCount, AWarnCount: Integer; aAll: Boolean = False): string;
    {Debugger}
    function DbgStateName: string;
    procedure RememberNote(const aNote: string);
    function DeferredNote: string;
    {Run an IDE command from the command list (ecRun, ecPause, ...).
      For actions that turn a waiting loop, not directly in
      Call the main thread - then the action waits for a step that is only
      after their return; PostOnMainThread (lm.maintread)
      they are one.}
    function RunIdeCommand(aCmdID: Word; const aWhat: string): string;
    {Sends an IDE command to its own thread and returns immediately.
      For actions that turn a waiting loop (run with debugger): synchronous
      in the main thread, the action waits for a step that is only
      It is their turn to return.}
    function StartCommandDeferred(aCmdID: Word; const aWhat: string): string;
    {Convenient entry for the tools: the program under the debugger
      Start without waiting for the end.}
    function DebugStartDeferred: string;

    function DbgRun: string;
    function DbgPause: string;
    function DbgStepOver: string;
    function DbgStepInto: string;
    function DbgStepOut: string;
    function DbgStop: string;
    function DbgSetBreakpoint(const AFileName: string; ALine: Integer): string;
    function DbgBreakpointList: TJSONArray;
    function DbgSessionFileName: string;
  end;

function IdeApi: TLMIdeApi;

{The files in which a look beyond the individual file searches: the
  Files of the active project and the open editors. One file per
  entry — CodeTools reports otherwise
  "FindReferencesInFiles unable to load"}
procedure CollectSearchFiles(aList: TStrings);

{Like CollectSearchFiles, but with the honest message, what the IDE is not on
  The plate is found. Needed since the findings of 2026-11-14: a never
  saved project (ProjectInfoFile = '', therefore ActiveProjectFolder = '')
  carries its sources relatively - 'unit1.pas' - and the old solutions have
  such names are listed unroasted; The search found nothing and
  silent about it (find usages reported text match count 0, while project1.lpr:25
  the identifier is stored).
  aList the files you can actually read (geloest, existing);
  aBufferOnly the names for which the IDE only has an editor buffer – a
               Source who was never on the plate; It is searchable in the text, but
               Not over the plate;
  aUnresolved the names for which there is neither one nor the other - the
               Search has not seen them, and that must be in the answer;
  aFromHistory (may be nil) the files found under aList, which only
               the folders of the open files noted by the IDE can be found
               became — an indication that the project itself does not know a folder;
  aAmbiguous (may be nil) gets an object with
               name, used and also exists[]: the same worm exists on
               several places, the first one is used, and the caller must
               can say - otherwise he searches or names silently in the wrong
               file.
  Resolving a relative name: Project folder, then the folder of a
  open file with the same worm (the IDE knows where it lies), then the
  folders in which other sources of the project have already been found, then the
  Folder of the open files noted by the IDE, then the working directory
  the IDE — in that order, and only what exists counts.}
procedure CollectSearchFilesEx(aList, aBufferOnly, aUnresolved,
  aFromHistory: TStrings; aAmbiguous: TJSONArray);

{The text that the IDE sees for a source, and where it comes from: its own
  editor buffer if one is open and carries unstored changes, or
  if the disk file is missing; Otherwise, the CodeTools buffer when modified
  is; otherwise the disk file. aOrigin = 'editor buffer' | 'codetools buffer' |
  'disk'. False if none of the three sources is readable.}
function SourceTextForScan(const aFile: string; out aText, aOrigin: string): Boolean;

{Finds declaration lines of aIdent in the project files and open
  Editors — text-only (lm.textscan), without CodeTools. Fuellt aOut with
  'file:line:text', at most aMax Stueck, and counts the hits.}
function CollectDeclarationLines(const aIdent: string; aMax: Integer;
  aOut: TStringList): Integer;

implementation

uses
  SyncObjs, lm.textscan, ideoptionsintf, lm.maintread;

var
  _Api: TLMIdeApi = nil;

function IdeApi: TLMIdeApi;
begin
  if _Api = nil then
    _Api := TLMIdeApi.Create;
  Result := _Api;
end;

{TLMIdeApi}

function TLMIdeApi.Available: Boolean;
begin
  Result := (LazarusIDE <> nil) and LazarusIDE.IDEStarted;
end;

function TLMIdeApi.IdeVersion: string;
begin
  Result := lcl_version + ' (LCL)';
end;

function TLMIdeApi.HasActiveProject: Boolean;
begin
  Result := (LazarusIDE <> nil) and (LazarusIDE.ActiveProject <> nil);
end;

function TLMIdeApi.ActiveProjectName: string;
begin
  Result := '';
  if (LazarusIDE <> nil) and (LazarusIDE.ActiveProject <> nil) then
    Result := LazarusIDE.ActiveProject.Title;
end;

function TLMIdeApi.ActiveProjectFile: string;
begin
  Result := '';
  if (LazarusIDE <> nil) and (LazarusIDE.ActiveProject <> nil) then
    Result := LazarusIDE.ActiveProject.ProjectInfoFile;
end;

function TLMIdeApi.ActiveProjectUnitCount: Integer;
begin
  Result := 0;
  if (LazarusIDE <> nil) and (LazarusIDE.ActiveProject <> nil) then
    Result := LazarusIDE.ActiveProject.FileCount;
end;

function TLMIdeApi.ActiveProjectUnitName(AIndex: Integer): string;
begin
  Result := '';
  if (LazarusIDE = nil) or (LazarusIDE.ActiveProject = nil) then Exit;
  if (AIndex < 0) or (AIndex >= LazarusIDE.ActiveProject.FileCount) then Exit;
  Result := LazarusIDE.ActiveProject.Files[AIndex].FileName;
end;

function TLMIdeApi.ActiveProjectUnitIsMain(AIndex: Integer): Boolean;
begin
  Result := False;
  if (LazarusIDE = nil) or (LazarusIDE.ActiveProject = nil) then Exit;
  if (AIndex < 0) or (AIndex >= LazarusIDE.ActiveProject.FileCount) then Exit;
  Result := LazarusIDE.ActiveProject.Files[AIndex] =
            LazarusIDE.ActiveProject.MainFile;
end;

function TLMIdeApi.ActiveProjectUnitIsPart(AIndex: Integer): Boolean;
begin
  Result := False;
  if (LazarusIDE = nil) or (LazarusIDE.ActiveProject = nil) then Exit;
  if (AIndex < 0) or (AIndex >= LazarusIDE.ActiveProject.FileCount) then Exit;
  Result := LazarusIDE.ActiveProject.Files[AIndex].IsPartOfProject;
end;

function TLMIdeApi.EditorCount: Integer;
begin
  Result := 0;
  if SourceEditorManagerIntf <> nil then
    Result := SourceEditorManagerIntf.SourceEditorCount;
end;

function TLMIdeApi.EditorFileName(AIndex: Integer): string;
begin
  Result := '';
  if (SourceEditorManagerIntf = nil) or (AIndex < 0) or
     (AIndex >= SourceEditorManagerIntf.SourceEditorCount) then Exit;
  Result := SourceEditorManagerIntf.SourceEditors[AIndex].Filename;
end;

{row of the cursor in the editor field (1-based); -1 for an ineffective index.}
function TLMIdeApi.EditorCaretLine(AIndex: Integer): Integer;
begin
  Result := -1;
  if (SourceEditorManagerIntf = nil) or (AIndex < 0) or
     (AIndex >= SourceEditorManagerIntf.SourceEditorCount) then Exit;
  Result := SourceEditorManagerIntf.SourceEditors[AIndex].CursorTextXY.Y;
end;

function TLMIdeApi.EditorPlaceCaret(const AFileName: string;
  ALine: Integer): string;
var
  idx: Integer;
  se: TSourceEditorInterface;
begin
  Result := '';
  if Available then
  begin
    if SourceEditorManagerIntf = nil then
      Exit('the IDE has no editors open right now');
    idx := EditorIndexOfFile(AFileName);
    if idx < 0 then
      Exit('no open editor holds ' + AFileName);
    se := SourceEditorManagerIntf.SourceEditors[idx];
    if se = nil then
      Exit('the IDE lists no editor for ' + AFileName);
    if ALine < 1 then
      Exit('line ' + IntToStr(ALine) + ' is not a line of this file');
    if ALine > se.LineCount then
      Exit('the file ' + ExtractFileName(AFileName) + ' has '
        + IntToStr(se.LineCount) + ' lines, so line ' + IntToStr(ALine)
        + ' is not among them');
    se.CursorTextXY := Point(1, ALine);
    {Re-measured: the IDE runs up to the cursor line of the editor, which is currently
      without this step, the old cursor line applies and
      the program stops elsewhere.}
    SourceEditorManagerIntf.ActiveEditor := se;
  end;
end;

function TLMIdeApi.EditorText(AIndex: Integer): string;
begin
  Result := '';
  if (SourceEditorManagerIntf = nil) or (AIndex < 0) or
     (AIndex >= SourceEditorManagerIntf.SourceEditorCount) then Exit;
  Result := SourceEditorManagerIntf.SourceEditors[AIndex].SourceText;
end;

{Line/column (1-based, byte) -> character offset in the text.}
function OffsetOfXY(const aText: string; aLine, aCol: Integer): Integer;
var
  i, line, col: Integer;
begin
  if aLine < 1 then aLine := 1;
  if aCol < 1 then aCol := 1;
  Result := 0; line := 1;
  i := 1;
  while (i <= Length(aText)) and (line < aLine) do
  begin
    if aText[i] = #10 then Inc(line);
    Inc(i);
  end;
  Result := i - 1;
  col := 1;
  while (i <= Length(aText)) and (col < aCol) and (aText[i] <> #10) do
  begin
    Inc(i); Inc(col);
  end;
  Result := i - 1;
end;

{Offset -> Calculate row/column and set Caret.}
procedure SetXYAtOffset(ed: TSourceEditorInterface; const aText: string;
  aOffset: Integer);
var
  i, line, col: Integer;
  pt: TPoint;
begin
  if aOffset < 0 then aOffset := 0;
  if aOffset > Length(aText) then aOffset := Length(aText);
  line := 1; col := 1;
  for i := 1 to aOffset do
  begin
    if aText[i] = #10 then begin Inc(line); col := 1; end
    else Inc(col);
  end;
  pt.X := col; pt.Y := line;
  ed.CursorTextXY := pt;
end;

function TLMIdeApi.EditorSetText(AIndex: Integer; const AText: string): string;
var
  ed: TSourceEditorInterface;
  pt: TPoint;
  keepOff: Integer;
begin
  Result := '';
  if (SourceEditorManagerIntf = nil) or (AIndex < 0) or
     (AIndex >= SourceEditorManagerIntf.SourceEditorCount) then
    Exit('editor index out of range');
  ed := SourceEditorManagerIntf.SourceEditors[AIndex];
  {Keep Caret position: SourceText assignment sets it to 1:1.}
  pt := ed.CursorTextXY;
  keepOff := OffsetOfXY(ed.SourceText, pt.Y, pt.X);
  ed.BeginUpdate;
  try
    ed.SourceText := AText;
  finally
    ed.EndUpdate;
  end;
  ed.Modified := True;
  if keepOff > Length(AText) then keepOff := Length(AText);
  if keepOff < 0 then keepOff := 0;
  SetXYAtOffset(ed, AText, keepOff);
end;

function TLMIdeApi.EditorEditText(AIndex: Integer; const AOld, ANew: string;
  AReplaceAll: Boolean): string;
var
  ed: TSourceEditorInterface;
  txt, res: string;
  cnt, first, p: Integer;
begin
  Result := '';
  if (SourceEditorManagerIntf = nil) or (AIndex < 0) or
     (AIndex >= SourceEditorManagerIntf.SourceEditorCount) then
    Exit('editor index out of range');
  if AOld = '' then Exit('old_text must not be empty');
  ed := SourceEditorManagerIntf.SourceEditors[AIndex];
  txt := ed.SourceText;
  {Number of occurrences (not overlapping)}
  cnt := 0; first := -1; p := 1;
  while True do
  begin
    p := PosEx(AOld, txt, p);
    if p = 0 then Break;
    Inc(cnt);
    if first < 0 then first := p;
    p := p + Length(AOld);
  end;
  if cnt = 0 then Exit('old_text not found in editor');
  if (cnt > 1) and not AReplaceAll then
    Exit('old_text matches ' + IntToStr(cnt) + ' times; make it unique or set replace_all=true');
  res := StringReplace(txt, AOld, ANew, [rfReplaceAll]);
  {Keep Caret in the edit position (otherwise, SourceText assignment sets it to 1:1).}
  ed.BeginUpdate;
  try
    ed.SourceText := res;
  finally
    ed.EndUpdate;
  end;
  ed.Modified := True;
  if first > Length(res) then first := Length(res);
  SetXYAtOffset(ed, res, first - 1);
  {Convention like all adapter methods: empty = success, non-empty = error.}
  Result := '';
end;

function TLMIdeApi.EditorModified(AIndex: Integer): Boolean;
begin
  Result := False;
  if (SourceEditorManagerIntf = nil) or (AIndex < 0) or
     (AIndex >= SourceEditorManagerIntf.SourceEditorCount) then Exit;
  Result := SourceEditorManagerIntf.SourceEditors[AIndex].Modified;
end;

{A save that forces the IDE to a back question before it starts:
  in a project without a project file, each storage street opens the
  Save-under-dialogue for the project (measured on the window "project")
  project1 save (*.lpi)"), and a source that the IDE only under
  Knowing names without folders gets their own dialogue. An agent cannot
  Answer dialogues, so it is rejected beforehand and called the way out.}

function VirtualSaveRefusal(const ed: TSourceEditorInterface): string;
begin
  Result := '';
  if (ed = nil) or (LazarusIDE = nil) or (LazarusIDE.ActiveProject = nil) then Exit;
  if LazarusIDE.ActiveProject.IsVirtual then
    Exit('refused: this project has no file on the disk yet, so the IDE would ask where to put it - a dialog no agent can answer. save_project_as gives it a folder without any dialog, or use File > Save As in the IDE.')
  else if not FilenameIsAbsolute(ed.FileName) then
    Exit('refused: the IDE knows this source only under the name "' + ed.FileName
      + '" without a folder, so saving it would open the Save As dialog. Give the project a folder first (save_project_as) and this save works.');
end;

function TLMIdeApi.EditorSave(AIndex: Integer): string;
var
  ed: TSourceEditorInterface;
  why: string;
begin
  Result := '';
  if (SourceEditorManagerIntf = nil) or (AIndex < 0) or
     (AIndex >= SourceEditorManagerIntf.SourceEditorCount) then
    Exit('editor index out of range');
  ed := SourceEditorManagerIntf.SourceEditors[AIndex];
  if not ed.Modified then Exit;
  why := VirtualSaveRefusal(ed);
  if why <> '' then Exit(why);
  {DoSaveEditorFile is the way that just put this one file on the disk
    writes. DoSaveAll ([ ] always) would be added to every other half-finished
    Work of the user on the plate - exactly the surprise that the
    You should not put tools.}
  if ed.GetProjectFile <> nil then
    ed.UpdateProjectFile;
  if LazarusIDE.DoSaveEditorFile(ed, []) <> mrOK then
    Result := 'the IDE could not save ' + ed.FileName;
end;

function TLMIdeApi.EditorCloseAt(AIndex: Integer): string;
var
  ed: TSourceEditorInterface;
  nm: string;
begin
  Result := '';
  if LazarusIDE = nil then
    Exit('the IDE is not ready: this IDE does not manage editors');
  if (AIndex < 0) or (AIndex >= EditorCount) then
    Exit('no editor at this place: ' + IntToStr(AIndex));
  ed := SourceEditorManagerIntf.SourceEditors[AIndex];
  {The name must be read BEFORE closing: the IDE gives the editor
    free, and the access afterwards has already surfaced as an access error
    here.}
  nm := ed.FileName;
  {cfQuiet: no back question and no saving. The caller shall ensure that:
    The text of the editor has just been written on the record.}
  if LazarusIDE.DoCloseEditorFile(ed, [cfQuiet]) <> mrOK then
    Exit('the IDE would not close the editor of ' + nm);
  Result := 'closed the editor of ' + nm;
end;

function TLMIdeApi.EditorSaveOne(const AFileName: string): string;
var
  idx: Integer;
  ed: TSourceEditorInterface;
  why: string;
begin
  Result := '';
  if not Available then Exit('IDE not available');
  idx := EditorIndexOfSameFile(AFileName);
  if idx < 0 then Exit('no editor open for ' + AFileName);
  ed := SourceEditorManagerIntf.SourceEditors[idx];
  if not ed.Modified then Exit;
  why := VirtualSaveRefusal(ed);
  if why <> '' then Exit(why);
  if ed.GetProjectFile <> nil then
    ed.UpdateProjectFile;
  if LazarusIDE.DoSaveEditorFile(ed, []) <> mrOK then
    Result := 'the IDE could not save ' + ed.FileName;
end;

function TLMIdeApi.ProjectIsVirtual: Boolean;
begin
  Result := False;
  if not Available then Exit;
  if LazarusIDE.ActiveProject = nil then Exit;
  Result := LazarusIDE.ActiveProject.IsVirtual;
end;

function TLMIdeApi.VirtualProjectWorkNote: string;
begin
  Result := '';
  if not ProjectIsVirtual then Exit;
  Result := 'refused: the project open in the IDE has no file on the disk '
    + '(project_info shows project_file ""), so the IDE would ask where to put it '
    + '- a dialog no agent can answer. save_project_as gives it a folder without '
    + 'any dialog; File > Save As in the IDE does the same by hand.';
end;

function TLMIdeApi.UnsavableWorkNote: string;
var
  i: Integer;
  ed: TSourceEditorInterface;
  names: TStringList;
  base: string;
begin
  Result := '';
  base := VirtualProjectWorkNote;
  if base = '' then Exit;
  if SourceEditorManagerIntf = nil then begin Result := base; Exit; end;
  names := TStringList.Create;
  try
    for i := 0 to SourceEditorManagerIntf.SourceEditorCount - 1 do
    begin
      ed := SourceEditorManagerIntf.SourceEditors[i];
      if (ed <> nil) and ed.Modified then names.Add(ed.FileName);
    end;
    if names.Count = 0 then begin Result := base; Exit; end;
    Result := 'refused: the project open in the IDE has no file on the disk, and '
      + names.CommaText + ' (' + IntToStr(names.Count) + ' total)'
      + ' IDE editor(s) hold work of their own. The IDE would ask where to put the '
      + 'project before it could write them, and no agent can answer that dialog. '
      + 'save_project_as gives the project a folder without any dialog, or '
      + 'editor_revert throws that editors work away.';
  finally
    names.Free;
  end;
end;

function TLMIdeApi.EditorBaseNameCandidates(const AFileName: string;
  aOut: TStrings): Integer;
var
  i: Integer;
  f: string;
begin
  if aOut <> nil then aOut.Clear;
  Result := 0;
  if SourceEditorManagerIntf = nil then Exit;
  if (ExtractFilePath(Trim(AFileName)) <> '') or (AFileName = '') then Exit;
  for i := 0 to SourceEditorManagerIntf.SourceEditorCount - 1 do
  begin
    f := SourceEditorManagerIntf.SourceEditors[i].Filename;
    if SameUnitBaseName(f, AFileName) then
    begin
      Inc(Result);
      if aOut <> nil then aOut.Add(f);
    end;
  end;
end;

function TLMIdeApi.EditorIndexOfSourceName(const AFileName: string): Integer;
var
  i, hits: Integer;
  f: string;
begin
  Result := EditorIndexOfFile(AFileName);
  if Result >= 0 then Exit;
  Result := -1;
  if SourceEditorManagerIntf = nil then Exit;
  {Only a name without folder may be hit over the worm, and only
    if it is exactly an open editor: two equally worn files in
    Different folders are not a decision, but a guess.}
  if (ExtractFilePath(Trim(AFileName)) = '') and (AFileName <> '') then
  begin
    hits := 0;
    Result := -1;
    for i := 0 to SourceEditorManagerIntf.SourceEditorCount - 1 do
    begin
      f := SourceEditorManagerIntf.SourceEditors[i].Filename;
      if SameUnitBaseName(f, AFileName) then
      begin
        Inc(hits);
        Result := i;
      end;
    end;
    if hits > 1 then Result := -1;
  end;
end;

function TLMIdeApi.EditorIndexOfSameFile(const AFileName: string): Integer;
var
  i, hits: Integer;
  ed: TSourceEditorInterface;
  known, cand: TStringList;
  en: string;
begin
  Result := EditorIndexOfFile(AFileName);
  if Result >= 0 then Exit;
  if (SourceEditorManagerIntf = nil) or (AFileName = '') then Exit(-1);
  known := TStringList.Create;
  cand := TStringList.Create;
  try
    CollectSearchFiles(known);
    for i := 0 to SourceEditorManagerIntf.SourceEditorCount - 1 do
    begin
      ed := SourceEditorManagerIntf.SourceEditors[i];
      if ed = nil then Continue;
      en := ed.FileName;
      if (en = '') or SameText(en, AFileName) then Continue;
      if not SameUnitBaseName(en, AFileName) then Continue;
      {The same worm is far from the same file: the
        Editor name must resolve to exactly the file that is meant.
        More than a candidate is not a hit here, but a council.}
      cand.Clear;
      hits := ExistingSourceFiles(en, ActiveProjectFolder, known, nil,
        WorkingDir, cand);
      if (hits = 1) and SameFileName(cand[0], AFileName) then Exit(i);
    end;
    Result := -1;
  finally
    known.Free;
    cand.Free;
  end;
end;

function TLMIdeApi.WriteFileThroughEditor(const AFileName: string;
  const AText: string): Boolean;
var
  idx: Integer;
  ed: TSourceEditorInterface;
begin
  Result := False;
  if SourceEditorManagerIntf = nil then Exit;
  {A never-saved project carries its sources under bare names -
    The editor for /home/muckl/tmp/unit1.pas is called 'unit1.pas'. Without
    the tool would fall back onto the plate and
    overwrote the disk file, while the editor of the user another
    text version held.}
  idx := EditorIndexOfSameFile(AFileName);
  if idx < 0 then Exit;
  if EditorSetText(idx, AText) <> '' then Exit;
  ed := SourceEditorManagerIntf.SourceEditors[idx];
  if ed = nil then Exit;
  {Editor -> CodeTools buffer so that the same buffer sees the new text
    looks at the IDE when checking "changed on the plate?"}
  ed.UpdateCodeBuffer;
  {Nothing is stored. The change is in the editor, is there as
    Then he changes it, and then he changes it, as if it were.
    The user himself wrote. Saving is your own step
    (save_file, save_all).}
  Result := True;
end;

function TLMIdeApi.OpenEditorsChangedOnDiskCount: Integer;
var
  i, n: Integer;
  ed: TSourceEditorInterface;
  buf: TCodeBuffer;
  fn: string;
begin
  Result := 0;
  if SourceEditorManagerIntf = nil then Exit;
  n := 0;
  for i := 0 to SourceEditorManagerIntf.SourceEditorCount - 1 do
    begin
      ed := SourceEditorManagerIntf.SourceEditors[i];
      if ed = nil then Continue;
      fn := ed.Filename;
      if fn = '' then Continue;
      buf := CodeToolBoss.FindFile(CleanAndExpandFilename(fn));
      if buf = nil then buf := CodeToolBoss.FindFile(ExpandFileName(fn));
      if buf = nil then Continue;
      if buf.FileOnDiskHasChanged then Inc(n);
    end;
  Result := n;
end;

function TLMIdeApi.CodeBufferForFile(const AFileName: string): TCodeBuffer;
var
  fn: string;
begin
  Result := nil;
  if AFileName = '' then Exit;
  fn := CleanAndExpandFilename(AFileName);
  Result := CodeToolBoss.FindFile(fn);
  if Result = nil then
    Result := CodeToolBoss.FindFile(ExpandFileName(AFileName));
end;

function TLMIdeApi.CodeBufferExistsForFile(const AFileName: string): Boolean;
begin
  Result := CodeBufferForFile(AFileName) <> nil;
end;

function TLMIdeApi.CodeBufferText(const AFileName: string): string;
var
  buf: TCodeBuffer;
begin
  Result := '';
  buf := CodeBufferForFile(AFileName);
  if buf = nil then Exit;
  Result := buf.Source;
end;

function TLMIdeApi.CodeBufferOnDiskIsStale(const AFileName: string): Boolean;
var
  buf: TCodeBuffer;
begin
  buf := CodeBufferForFile(AFileName);
  Result := (buf <> nil) and buf.FileOnDiskHasChanged;
end;

function TLMIdeApi.CodeBufferIsModified(const AFileName: string): Boolean;
var
  buf: TCodeBuffer;
begin
  buf := CodeBufferForFile(AFileName);
  Result := (buf <> nil) and buf.Modified;
end;

function RevertBuffer(buf: TCodeBuffer; const AFileName: string): Boolean;
begin
  {The IDE holds file age in its own cache. Without its devaluation -
    This is exactly what DoCheckFilesOnDisk does before its back question - remain the buffer
    an old date, and the file still stood as modified.}
  InvalidateFileStateCache(CleanAndExpandFilename(AFileName));
  InvalidateFileStateCache(ExpandFileName(AFileName));
  Result := buf.Revert;
end;

function TLMIdeApi.RefreshCodeBufferFromDisk(const AFileName: string): Boolean;
var
  buf: TCodeBuffer;
begin
  Result := False;
  buf := CodeBufferForFile(AFileName);
  if buf = nil then Exit;
  if buf.IsVirtual then Exit;
  {own unstored changes of the user remain}
  if buf.Modified then Exit;
  {The IDE holds file age in its own cache. Without its devaluation -
    This is exactly what DoCheckFilesOnDisk does before its back question - remains the buffer
    an old date, and the file still stood as modified.}
  Result := RevertBuffer(buf, AFileName);
end;

function TLMIdeApi.ForceRefreshCodeBufferFromDisk(const AFileName: string): Boolean;
var
  buf: TCodeBuffer;
begin
  {For file extensions that we wrote ourselves on behalf of the agent
    and in which the buffer was previously clean. CodeTools' ApplyChanges
    sets IDE buffer to "modified", although it does not put anything on the disk
    writes — without this follow-up, a dirty IDE buffer is against
    our new file content, and the IDE asks before the next build modal
    after (finding 2026-11-14: "files on the data carrier have been changed:"),
    40 s construction time, after which a construction error because the IDE selection the old content
    kept).}
  Result := False;
  buf := CodeBufferForFile(AFileName);
  if buf = nil then Exit;
  if buf.IsVirtual then Exit;
  Result := RevertBuffer(buf, AFileName);
end;

function TLMIdeApi.EditorIndexOfFile(const AFileName: string): Integer;
var
  i: Integer;
  f: string;
begin
  Result := -1;
  if SourceEditorManagerIntf = nil then Exit;
  for i := 0 to SourceEditorManagerIntf.SourceEditorCount - 1 do
  begin
    f := SourceEditorManagerIntf.SourceEditors[i].Filename;
    if SameFileName(f, AFileName) or SameFileName(ExpandFileName(f), ExpandFileName(AFileName)) then
      Exit(i);
  end;
end;

function ModalResultName(mr: TModalResult): string;
begin
  case mr of
    mrNone: Result := 'mrNone';
    mrOK: Result := 'mrOK';
    mrCancel: Result := 'mrCancel';
    mrAbort: Result := 'mrAbort';
    mrRetry: Result := 'mrRetry';
    mrIgnore: Result := 'mrIgnore';
    mrYes: Result := 'mrYes';
    mrNo: Result := 'mrNo';
    mrAll: Result := 'mrAll';
    mrNoToAll: Result := 'mrNoToAll';
    mrYesToAll: Result := 'mrYesToAll';
  else
    Result := 'mr' + IntToStr(Integer(mr));
  end;
end;

function TLMIdeApi.GetOpenAddedToProject: Boolean;
begin
  Result := FOpenAddedToProject;
end;

function TLMIdeApi.OpenFile(const AFileName: string; ALine: Integer): string;
var
  mr: TModalResult;
  flags: TOpenFlags;
  plain, withProject: string;

  function TryOpen(aFlags: TOpenFlags): TModalResult;
  begin
    if ALine > 0 then
      Result := LazarusIDE.DoOpenFileAndJumpToPos(AFileName, Point(1, ALine), -1, -1,
        -1, aFlags)
    else
      Result := LazarusIDE.DoOpenEditorFile(AFileName, -1, -1, aFlags);
  end;

begin
  Result := '';
  FOpenAddedToProject := False;
  if not Available then Exit('IDE not available');
  if EditorIndexOfFile(AFileName) >= 0 then Exit('');
  {ofRegularFile is the decisive switch here: without it, the IDE looks,
    What is a Pascal file and asks for a program modal
    ("Program determined", with matching .lpi next to it "Project settings file"
    found'. This question holds the main thread: the tool comes
    never back and the panel run stops (docs/TODO.md point 26).
    ofQuiet does not suppress this interview; It affects the loading of
    source text buffers and that a missing file is reported instead
    to be asked.}
  {Only without ofAddToProject: a call that only wants to read a file may
    Project not change by a unit entry. -live shown: opened
    files ended up as project units.}
  flags := [ofQuiet, ofRegularFile, ofAddToRecent, ofOnlyIfExists];
  plain := ModalResultName(TryOpen(flags));
  if EditorIndexOfFile(AFileName) < 0 then
  begin
    {A second attempt with project entry: a never saved
      Project, and it is also the way if the file belongs to the project.
      What this path has changed on the project, says the answer.}
    flags := flags + [ofAddToProject];
    withProject := ModalResultName(TryOpen(flags));
    if EditorIndexOfFile(AFileName) >= 0 then FOpenAddedToProject := True
    else withProject := plain + ' / ' + withProject;
  end;
  if EditorIndexOfFile(AFileName) >= 0 then Exit('');
  Result := 'could not open ' + AFileName + ' (the IDE answered "' + plain +
    '" without a project entry';
  if withProject <> '' then
    Result := Result + ', "' + withProject + '" with one';
  Result := Result + ')';
end;

function TLMIdeApi.FindDefinition(const AFileName: string; ALine, ACol: Integer;
  const AIdentifier: string; out AErr, AFile: string; out ALineOut,
  AColOut: Integer): Boolean;
var
  Code, NewCode: TCodeBuffer;
  NX, NY, NTop, NBTop, NBBottom: Integer;
  fn: string;
  found: Boolean;
  d: Integer;
begin
  Result := False;
  AErr := ''; AFile := ''; ALineOut := 0; AColOut := 0;
  if not Available then begin AErr := 'IDE not available'; Exit; end;
  fn := ExpandFileName(AFileName);
  try
    Code := CodeToolBoss.FindFile(fn);
    if Code = nil then
      Code := CodeToolBoss.LoadFile(fn, True, False);
    if Code = nil then begin
      AErr := 'file not in CodeTools cache: ' + AFileName;
      Exit;
    end;
    if not CodeToolBoss.FindDeclaration(Code, ACol, ALine, NewCode,
        NX, NY, NTop, NBTop, NBBottom) then begin
      {Tolerance: CodeTools counts columns 0-based, users/LLMs mostly
        1-based; additionally a position inside the token may be beside it.}
      found := False;
      for d := -1 to 2 do
        if CodeToolBoss.FindDeclaration(Code, ACol + d, ALine, NewCode,
            NX, NY, NTop, NBTop, NBBottom) then begin found := True; Break; end;
      if not found then begin
        AErr := 'no declaration found for identifier at ' + AFileName +
          ':' + IntToStr(ALine) + ':' + IntToStr(ACol) +
          ' (' + AIdentifier + '); put the position ON the identifier usage';
        {The reason for CodeTools: FindDeclaration swallows the message
          about an unread unit (ECodeToolUnitNotFound) and says
          Only 'not found'. Without the addition, it is not clear whether the
          was wrongly selected or the IDE does not know the RTL units
          — measured on 2026-11-14 with Thrice in ucall.pas.}
        if CodeToolBoss.ErrorMessage <> '' then
          AErr := AErr + ' - CodeTools says: ' + CodeToolBoss.ErrorMessage;
        Exit;
      end;
    end;
    AFile := NewCode.Filename;
    ALineOut := NY;
    AColOut := NX;
    Result := True;
  except
    on E: Exception do
      AErr := 'CodeTools error: ' + E.Message;
  end;
end;

function TLMIdeApi.SaveAll: string;
begin
  Result := '';
  if not Available then Exit('IDE not available');
  {Pre-examination: a never saved project is virtual, and saving in
    the IDE opens a back question (save-as) that a tool does not
    can answer. Better refuse and show the way.}
  if ProjectIsVirtual then
    Exit('refused: the active project has no project file on the disk, so the IDE would ask where to save it and no agent can answer that dialog. Save the project in the IDE (File > Save As) first, then save_all works.');
end;

{Build: Lazarus build is synchronous; After that, the messages are in
  Messages window (Views). We collect everything from mluWarning upwards.}

procedure TLMIdeApi.CollectMessages(AMessages: TJSONArray;
  out AErrorCount, AWarnCount: Integer; AMinUrgency: TMessageLineUrgency);
var
  views: Integer;
  view: TExtToolView;
  ml: TMessageLine;
  i, n: Integer;
  o: TJSONObject;
begin
  AErrorCount := 0;
  AWarnCount := 0;
  if IDEMessagesWindow = nil then Exit;
  for views := 0 to IDEMessagesWindow.ViewCount - 1 do
  begin
    view := IDEMessagesWindow.Views[views];
    if view = nil then Continue;
    n := view.Lines.Count;
    for i := 0 to n - 1 do
    begin
      ml := view.Lines[i];
      if ml = nil then Continue;
      if ml.Urgency < AMinUrgency then Continue;
      o := TJSONObject.Create;
      if ml.Urgency >= mluError then
      begin
        o.Add('severity', 'error');
        Inc(AErrorCount);
      end
      else
      begin
        o.Add('severity', 'warning');
        Inc(AWarnCount);
      end;
      if view.Caption <> '' then o.Add('view', view.Caption);
      if ml.Filename <> '' then o.Add('file', ml.Filename);
      if ml.Line > 0 then o.Add('line', ml.Line);
      if ml.Column > 0 then o.Add('column', ml.Column);
      o.Add('message', ml.Msg);
      AMessages.Add(o);
    end;
  end;
end;

function TLMIdeApi.ReadBuildMessages(out AMessages: TJSONArray;
  out AErrorCount, AWarnCount: Integer; aAll: Boolean): string;
begin
  AMessages := TJSONArray.Create;
  if not Available then
  begin
    FreeAndNil(AMessages);
    Result := 'IDE not available';
    AErrorCount := 0; AWarnCount := 0;
    Exit;
  end;
  if aAll then
    CollectMessages(AMessages, AErrorCount, AWarnCount, mluHint)
  else
    CollectMessages(AMessages, AErrorCount, AWarnCount, mluWarning);
  Result := '';
end;

function TLMIdeApi.IsBuildRunning: Boolean;
var
  i: Integer;
  st: TExternalToolStage;
begin
  Result := False;
  if ExternalToolList = nil then Exit;
  for i := 0 to ExternalToolList.Count - 1 do
  begin
    st := ExternalToolList.Items[i].Stage;
    case st of
      etsInitializing, etsWaitingForStart, etsStarting, etsRunning,
      etsWaitingForStop:
        Exit(True);
    end;
  end;
end;

function TLMIdeApi.ModalDialogCaption: string;
var
  i: Integer;
  f: TCustomForm;
  main: TCustomForm;
begin
  Result := '';
  {Only the main thread is allowed to read screen; All callers of this function
    sit in the main thread (handoff).}
  if Application.ModalLevel <= 0 then Exit;
  f := Screen.ActiveForm;
  if (f <> nil) and (f <> Application.MainForm) and f.Visible then
    Exit(f.Caption);
  {No active field (some dialogues do not set it): the top own
    Take a field that is visible and not the main window.}
  main := Application.MainForm;
  for i := Screen.CustomFormCount - 1 downto 0 do
  begin
    f := Screen.CustomForms[i];
    if (f = nil) or (f = main) then Continue;
    if f.Visible and (f.ParentWindow = 0) then
      Exit(f.Caption);
  end;
  {A modal field without tangible title: after all, report the number, so
    The reason does not arrive as Haengen.}
  Result := '(modal dialog, ' + IntToStr(Application.ModalLevel) + ' level(s))';
end;

function TLMIdeApi.TargetExecutable: string;
var
  proj: TLazProject;
  t: string;
begin
  Result := '';
  if not Available then Exit;
  proj := LazarusIDE.ActiveProject;
  if proj = nil then Exit;
  t := proj.LazCompilerOptions.TargetFilename;
  if t = '' then Exit;
  if (Length(t) >= 1) and (t[1] = PathDelim) then
    Result := t
  else
    Result := ExpandFileName(IncludeTrailingPathDelimiter(
      ExtractFilePath(proj.ProjectInfoFile)) + t);
end;

{Project paths can be stored relative to the .lpi OR absolutely.}
function ResolveInProjectDir(const projDir, f: string): string;
begin
  if (Length(f) >= 1) and (f[1] = PathDelim) then
    Result := ExpandFileName(f)
  else if ExtractFileDrive(f) <> '' then
    Result := ExpandFileName(f)
  else
    Result := ExpandFileName(projDir + f);
end;

function TLMIdeApi.BreakpointFileNote(const AFileName: string): string;
var
  proj: TLazProject;
  projDir, want, alt, f, full, names: string;
  i, shown: Integer;
begin
  Result := '';
  if (LazarusIDE = nil) or (LazarusIDE.ActiveProject = nil) then
    Exit('no project is open in this IDE: the debugger stops only in code that '
      + 'a project builds, so a breakpoint here can never fire.');
  proj := LazarusIDE.ActiveProject;
  want := ExpandFileName(AFileName);
  projDir := IncludeTrailingPathDelimiter(ExtractFilePath(proj.ProjectInfoFile));
  alt := '';
  names := '';
  shown := 0;
  for i := 0 to proj.FileCount - 1 do
  begin
    f := proj.Files[i].Filename;
    full := ResolveInProjectDir(projDir, f);
    if CompareText(full, want) = 0 then Exit('');
    if CompareText(ExtractFileName(full), ExtractFileName(want)) = 0 then
      alt := full;
    if shown < 6 then
    begin
      if names <> '' then names := names + ', ';
      names := names + f;
      Inc(shown);
    end;
  end;
  if alt <> '' then
    Exit('the breakpoint stands at the path as given, but the open project '
      + 'carries this file as ' + alt + ': the debugger matches the file the '
      + 'project builds. If the program does not stop there, set the breakpoint '
      + 'again with that name.');
  Result := 'the open project does not build this file at all, so the debugger '
    + 'will not stop in it. What the project carries: ' + names + '.';
end;

function TLMIdeApi.ActiveProjectFolder: string;
var
  pf: string;
begin
  Result := '';
  if (LazarusIDE = nil) or (LazarusIDE.ActiveProject = nil) then Exit;
  pf := LazarusIDE.ActiveProject.ProjectInfoFile;
  if pf = '' then Exit;
  Result := ExcludeTrailingPathDelimiter(ExtractFilePath(pf));
end;

function TLMIdeApi.ProjectSourcesChangedOnDiskCount: Integer;
var
  proj: TLazProject;
  projDir, fn: string;
  i, n: Integer;
  buf: TCodeBuffer;
begin
  Result := 0;
  if (LazarusIDE = nil) or (LazarusIDE.ActiveProject = nil) then Exit;
  proj := LazarusIDE.ActiveProject;
  projDir := IncludeTrailingPathDelimiter(ActiveProjectFolder);
  n := 0;
  for i := 0 to proj.FileCount - 1 do
    begin
      fn := proj.Files[i].Filename;
      if fn = '' then Continue;
      buf := CodeBufferForFile(ResolveInProjectDir(projDir, fn));
      if buf = nil then Continue;
      if buf.FileOnDiskHasChanged then Inc(n);
    end;
  Result := n;
end;

function TLMIdeApi.ProjectSourcesChangedOnDiskCountFresh: Integer;
begin
  InvalidateFileStateCache('');
  Result := ProjectSourcesChangedOnDiskCount;
end;

{Points 20f and 58: what the project itself in terms of search paths, as
  Real folders. The macro machine of the IDE (IDEMacros from BuildIntf) knows
  $(ProjPath), $(ProjOutDir) and $(LazarusDir) and makes the entry against
  the project folder absolutely; without them (terminal CLI, headless test)
  Core the same project file itself (ExpandProjectPathMacros in
  src/core/lm.projectpaths.pas) — both paths listen to each other in self-test
  phase 66, marker mp same view. An entry that does not have a folder here
  is jumped over and called in aSkipped ('raw value -> solved').
  The worms are not the same: the project file writes their include-
  Directory in the tag `IncludeFiles`, in the memory of the IDE is called the same
  List `IncludePath` (measurement on real projects: 902 from 1633)
  Field lines are `IncludeFiles`, `IncludePath` not a single one; Phase 66
  deliberately put the macro only in this day.}
function TLMIdeApi.ActiveBuildModeName: string;
var
  s: string;
begin
  Result := '';
  if (LazarusIDE = nil) or (LazarusIDE.ActiveProject = nil) then Exit;
  if IDEMacros = nil then Exit;
  {Check that the macro has really been solved: the machine delivers
    True, even if there was no macro in the text.}
  s := '$(BuildMode)';
  if not IDEMacros.SubstituteMacros(s) then Exit;
  s := Trim(s);
  if (s <> '') and (Pos('$(', s) = 0) then Result := s;
end;

function TLMIdeApi.WorkingDir: string;
begin
  {The core of the process in which this code runs: the IDE itself. One
    your own CLI could have another folder, so the path is here and
    Not with the callers.}
  Result := GetCurrentDir;
end;

function TLMIdeApi.RecentOpenFileNames(aList: TStrings): Integer;
begin
  aList.Clear;
  Result := 0;
  if IDEEnvironmentOptions = nil then Exit;
  try
    {The same list that the IDE reads as 'OpenFiles' at launch and at
      closing writes; It carries every file that has ever been opened with
      Full path.}
    IDEEnvironmentOptions.GetRecentFiles(irhOpenFiles, aList);
    Result := aList.Count;
  except
    aList.Clear;
  end;
end;

function TLMIdeApi.PrimaryConfigDir: string;
begin
  Result := '';
  if LazarusIDE = nil then Exit;
  {The IDE has already selected its storage folder from --pcp; This call is
    exactly the one she uses herself for her session files.}
  try
    Result := Trim(ExcludeTrailingPathDelimiter(LazarusIDE.GetPrimaryConfigPath));
  except
    Result := '';
  end;
end;

function TLMIdeApi.ProjectSearchPaths(aPaths: TStrings; aSkipped: TStrings): Integer;
var
  raws: TStringList;
  baseDir, raw, resolved: string;
  i: Integer;
  ok: Boolean;
  co: TLazCompilerOptions;
begin
  Result := 0;
  if (LazarusIDE = nil) or (LazarusIDE.ActiveProject = nil) then Exit;
  if aPaths = nil then Exit;
  baseDir := ActiveProjectFolder;
  co := LazarusIDE.ActiveProject.LazCompilerOptions;
  raws := TStringList.Create;
  try
    {Only the entries of the project itself: unit search paths (-Fu),
      Include paths (-Fi) and source text paths. The folders of the
      Packages remain outside.}
    SplitProjectPathList(co.OtherUnitFiles, raws);
    SplitProjectPathList(co.IncludePath, raws);
    SplitProjectPathList(co.SrcPath, raws);
    for i := 0 to raws.Count - 1 do
    begin
      raw := raws[i];
      resolved := raw;
      ok := True;
      if IDEMacros <> nil then
        ok := IDEMacros.CreateAbsoluteSearchPath(resolved, baseDir)
      else if baseDir <> '' then
        resolved := ResolveInProjectDir(IncludeTrailingPathDelimiter(baseDir), raw);
      if ok and DirectoryExists(resolved) then
      begin
        if aPaths.IndexOf(resolved) < 0 then
        begin
          aPaths.Add(resolved);
          Inc(Result);
        end;
      end
      else if aSkipped <> nil then
        aSkipped.Add(raw + ' -> ' + resolved);
    end;
  finally
    raws.Free;
  end;
end;

function TLMIdeApi.AddFileToProject(const AFileName: string;
  AAddToUses: Boolean): string;
var
  proj: TLazProject;
  pf: TLazProjectFile;
  projDir: string;
  i: Integer;
begin
  Result := VirtualProjectWorkNote;
  if Result <> '' then Exit;
  Result := '';
  if not Available then Exit('IDE not available');
  proj := LazarusIDE.ActiveProject;
  if proj = nil then Exit('no project open');
  if not FileExists(AFileName) then Exit('file does not exist: ' + AFileName);
  {Project paths can be relative to the .lpi -> both relative to the
    Normalize project directory before comparing.}
  projDir := IncludeTrailingPathDelimiter(ExtractFilePath(proj.ProjectInfoFile));
  for i := 0 to proj.FileCount - 1 do
    if CompareText(ResolveInProjectDir(projDir, proj.Files[i].Filename),
                   ExpandFileName(AFileName)) = 0 then
    begin
      if not AAddToUses then
        Exit('already in project: ' + AFileName);
      {already in it, but use clause: remove and with
        AddToProjectUsesClause=true re-create.

        Sequence and nil softs are findings IA-04 of the static analysis of
        2026-11-06. `CreateProjectFile` is installed in the IDE section
        make abstract (components/buildintf/projectintf.pas:575) and deliver
        according to class documentary nil, if no project file description to end
        fits (.inc, .json, .md, .sh - the tool description only names
        "e.g. a new .pas unit". Before that, it said ‘RemoveUnit’ and after that,
        Access to the result: an access violation in the IDE main thread, i.e.
        in the process of the user, and the unit was already out of the project
        out. Therefore: first create and test the new object, then the old
        Remove. The nil return is not at the source on this computer
        readable (lazproject.pas is not installed, checked with dpkg -L)
        lazarus project; It costs nothing and carries the message.

        Second part of the same finding: if the memory fails, the
        Project status already changed in memory. The notification shall not:
        say "failed", but must name what applies: changed in the project,
        save failed.}
      pf := proj.CreateProjectFile(AFileName);
      if pf = nil then
        Exit('no project file type for this file: ' + AFileName +
             ' (extension "' + ExtractFileExt(AFileName) + '")');
      pf.IsPartOfProject := True;
      proj.RemoveUnit(i, False);
      proj.AddFile(pf, True);
      {Uses clause changes the .lpr in the EDITOR; it must be on disk,
        before the next build compiles them.}
      LazarusIDE.DoSaveAll([]);
      if LazarusIDE.DoSaveProject([sfProjectSaving, sfQuietUnitCheck]) <> mrOK then
        Exit('uses clause updated in the open project, but saving the project file '
             + 'failed - save the project by hand before building: ' + AFileName);
      Exit('in project, uses clause updated: ' + AFileName);
    end;
  pf := proj.CreateProjectFile(AFileName);
  if pf = nil then
    Exit('no project file type for this file: ' + AFileName +
         ' (extension "' + ExtractFileExt(AFileName) + '")');
  pf.IsPartOfProject := True;
  proj.AddFile(pf, AAddToUses);
  if AAddToUses then LazarusIDE.DoSaveAll([]);
  if LazarusIDE.DoSaveProject([sfProjectSaving, sfQuietUnitCheck]) <> mrOK then
    Result := 'added, but saving the project failed';
end;

function TLMIdeApi.RemoveFileFromProject(const AFileName: string): string;
var
  proj: TLazProject;
  projDir: string;
  i: Integer;
begin
  Result := VirtualProjectWorkNote;
  if Result <> '' then Exit;
  Result := '';
  if not Available then Exit('IDE not available');
  proj := LazarusIDE.ActiveProject;
  if proj = nil then Exit('no project open');
  projDir := IncludeTrailingPathDelimiter(ExtractFilePath(proj.ProjectInfoFile));
  for i := 0 to proj.FileCount - 1 do
    if CompareText(ResolveInProjectDir(projDir, proj.Files[i].Filename),
                   ExpandFileName(AFileName)) = 0 then
    begin
      proj.RemoveUnit(i, True);
      LazarusIDE.DoSaveProject([sfProjectSaving, sfQuietUnitCheck]);
      Exit('');
    end;
  Result := 'not in project: ' + AFileName;
end;

{What form a search path entry has on this computer. Two mechanisms,
  both separately: the macro machine of the IDE (MacroIntf; she knows
  $(ProjOutDir), $(ProjectDir) and $(LazarusDir) just like the construction of the IDE
  she sees) and the core helper ResolveProjectPathEntry (he knows the
  Rueckstrich as a disconnector, as a Windows project writes, and the
  Drive letters. Neither of them can do both: at the fixture
  '..\..\onkel72 65' (Phase 65) gives the machine a path with back strokes
  And at $(ProjOutDir) (Phase 66), the core gives the macro
  unloose if he does not know the text of the project file. In aForms
  There are the folders, both without a closing separator.}
procedure IdePathForms(const aEntry, aBaseDir: string; aForms: TStrings);
var
  q, why: string;
  okm: Boolean;
begin
  if aForms = nil then Exit;
  aForms.Clear;
  q := aEntry;
  okm := False;
  if IDEMacros <> nil then
    okm := IDEMacros.CreateAbsoluteSearchPath(q, aBaseDir);
  if okm and (Trim(q) <> '') then
    aForms.Add(ExcludeTrailingPathDelimiter(ExpandFileName(q)));
  q := aEntry;
  if not ResolveProjectPathEntry(aEntry, aBaseDir, q, why) then
    q := aEntry;
  if Trim(q) <> '' then
    aForms.Add(ExcludeTrailingPathDelimiter(ExpandFileName(q)));
end;

function TLMIdeApi.AddSearchPath(const APath: string; out AWritten: string): string;
var
  proj: TLazProject;
  sp, pf, ep: TStringList;
  i, j, k: Integer;
  p, base, w, rel: string;
begin
  Result := VirtualProjectWorkNote;
  if Result <> '' then
  begin
    AWritten := '';
    Exit;
  end;
  Result := '';
  AWritten := '';
  if not Available then Exit('IDE not available');
  proj := LazarusIDE.ActiveProject;
  if proj = nil then Exit('no project open');
  sp := TStringList.Create;
  {The duplicate point resolves how the core reads. Two things went before
    oblique: the project file is separated with ';' (PathSep ':' leaves a
    Multiple entry as a piece stand, an existing path was not
    detected), and an entry in the spelling of the project file,
    '../../onkel72' with backslash — is not a folder name on Linux that
    ExpandFileName understands: the curtain fell from the working directory drueber
    (measured: '/home/muckl/lazarus agent/build/..\..\onkel72'), so the
    Never compare the longest existing folder and set it a second time
    of which: is now solved with the same core helper as when reading and
    Release (ResolveProjectPathEntry in src/core/lm.projectpaths.pas): Backslash as
    separator, relative to the folder of the project file, drive letter remains a
    running state. The check covers all three search path carriers of the project file
    (Unit inputs, Include paths, source text paths — the Include carrier is called
    in the memory `IncludePath`, in the project file it is as a tag
    `IncludeFiles`: Phase 66 showed that an entry, which is only in the
    Include part, the check was missing and the folder appeared a second time
    under it came. The existing entries remain
    Untouched — written
    only the new one, and the spelling of the file is not rebuilt.}
  base := ExtractFilePath(ActiveProjectFile);
  if base = '' then base := ExtractFilePath(ExpandFileName(proj.ProjectInfoFile));
  pf := TStringList.Create;
  ep := TStringList.Create;
  try
  IdePathForms(APath, base, pf);
  {The most solvable path involved: the shape of the machine if it has a
    Make it the folder, otherwise the core.}
  p := APath;
  if pf.Count > 0 then p := pf[0];
  if (pf.Count > 1) and not DirectoryExists(pf[0]) then p := pf[1];
  SplitProjectPathList(proj.LazCompilerOptions.OtherUnitFiles, sp);
  SplitProjectPathList(proj.LazCompilerOptions.IncludePath, sp);
  SplitProjectPathList(proj.LazCompilerOptions.SrcPath, sp);
  for i := 0 to sp.Count - 1 do
  begin
    {Any existing entry with both detached forms against both forms
      of the new: without this, an entry such as "$(ProjOutDir)" counts as something
      other than the folder used by the IDE and an entry
      '..\..\onkel72' (Windows spelling) as something other than the folder,
      which the core understands as — add search path set the same folder
      A second time under the list.}
    IdePathForms(sp[i], base, ep);
    for j := 0 to ep.Count - 1 do
      for k := 0 to pf.Count - 1 do
        if CompareText(ep[j], pf[k]) = 0 then
        begin
          {Both sides are compared without a final separator, otherwise
            '/path/bau' and '/path/bau/' would look like two different folders.
            The note names the folder so it is clear which one is meant — the
            project file knows it in its own spelling.}
          Exit('already in search paths: ' + ep[j]);
        end;
  end;
  {The new entry comes into the spelling of the project folder. A project
    is used between two computers (measured real case in
    /home/muckl/PDC/PDC_src: OtherUnitFiles
    "Z:\source\PDC\PDC_src\;Z:\source\PDC\lazarus_komponenten\..." in
    tests/dtus_calc_test/Project1.lpi; other projects in the same tree
    write the same level as '..\..\..\lazarus components\...':
    absolute path of
    This calculator is worth nothing on the other, a relative applies to
    both. The opposite direction (relatively -> solved) lies in the core
    (ResolveProjectPathEntry in src/core/lm.projectpaths.pas)
    tests/test roots.lpr tested, and the double comparison above loest both
    Pages on — so a relative entry is found again. There are no
    common root (two drives), remains only the absolute path.}
  if RelativeSearchPathEntry(p, base, rel) then w := rel else w := p;
  AWritten := w;
  proj.AddSrcPath(w);
  LazarusIDE.DoSaveProject([sfProjectSaving, sfQuietUnitCheck]);
  finally
    sp.Free;
    pf.Free;
    ep.Free;
  end;
end;

function TLMIdeApi.OpenProject(const AFileName: string;
  ADiscardUnsaved: Boolean): string;
var
  note: string;
begin
  Result := '';
  if not Available then Exit('IDE not available');
  if not FileExists(AFileName) then Exit('file does not exist: ' + AFileName);
  note := VirtualProjectWorkNote;
  if note <> '' then
  begin
    if not ADiscardUnsaved then Exit(note);
    {The project that stands in the way here does not have a file on the disk, so
      There is nothing to store and the IDE does not ask:
      CloseEditorFile opens when project closes without cfSaveFirst
      (ide/sourcefilemanager.pas:4422) and discards the buffer, Project1 is
      released. What gets lost is just the empty standard project.}
    if LazarusIDE.DoCloseProject <> mrOK then
      Exit('the unsaved project stayed open, so nothing was changed: ' + note);
  end;
  if LazarusIDE.DoOpenProjectFile(AFileName,
       [ofQuiet, ofAddToRecent, ofOnlyIfExists]) <> mrOK then
    Result := 'could not open project: ' + AFileName;
end;

function TLMIdeApi.CloseProject(ADiscardUnsaved: Boolean): string;
var
  note: string;
begin
  Result := '';
  if not Available then Exit('IDE not available');
  if LazarusIDE.ActiveProject = nil then Exit('no project open');
  note := VirtualProjectWorkNote;
  if (note <> '') and not ADiscardUnsaved then Exit(note);
  if LazarusIDE.DoCloseProject <> mrOK then
    Result := 'close cancelled (unsaved changes?)';
end;

function TLMIdeApi.BuildProject(ABuildAll: Boolean; out AErrors: TJSONArray;
  out AErrorCount, AWarnCount: Integer): string;
var
  mr: TModalResult;
  reason: TCompileReason;
  o: TJSONObject;
begin
  AErrors := TJSONArray.Create;
  AErrorCount := 0;
  AWarnCount := 0;
  Result := '';
  if not Available then
  begin
    FreeAndNil(AErrors);
    Exit('IDE not available');
  end;
  if LazarusIDE.ActiveProject = nil then
  begin
    FreeAndNil(AErrors);
    Exit('no project open');
  end;
  Result := UnsavableWorkNote;
  if Result <> '' then
  begin
    FreeAndNil(AErrors);
    Exit;
  end;
  if IsBuildRunning then
  begin
    FreeAndNil(AErrors);
    Exit('a build is already running; wait and use build_messages to read its output');
  end;
  if ABuildAll then reason := crBuild else reason := crCompile;
  {DoBuildProject completes construction in the IDE main thread and reports
    its result only then - the call thus blocks until the construction ends.}
  mr := LazarusIDE.DoBuildProject(reason, []);
  {Build result: return only warnings+errors (scarcity).}
  CollectMessages(AErrors, AErrorCount, AWarnCount, mluWarning);
  if mr <> mrOK then
  begin
    if AErrorCount = 0 then
    begin
      o := TJSONObject.Create;
      o.Add('severity', 'error');
      o.Add('message', 'build failed (modal result ' + IntToStr(Integer(mr)) + ')');
      AErrors.Add(o);
      AErrorCount := 1;
    end;
    Result := 'build failed';
  end;
end;

function TLMIdeApi.ClearBuildMessages: string;
begin
  Result := '';
  if IDEMessagesWindow = nil then Exit('no messages window');
  IDEMessagesWindow.Clear;
end;

{Debugger}

{Debugger access only via the public package API:
  DebugManager itself is IDE-internal and is not used by the lazarus-Binary
  exported. Packages control the debugger via the IDE commands
  (ecPause, ecStepOver, ...), whose enabled state is also the
  debugger phase approximately.}

function RunCmd(aCmdID: word; const aWhat: string): string;
var
  c: TIDECommand;
begin
  if IDECommandList = nil then Exit('IDE command list not ready');
  c := IDECommandList.FindIDECommand(aCmdID);
  if c = nil then Exit(aWhat + ': unknown command');
  c.DoOnUpdate;
  if not c.Enabled then Exit(aWhat + ': not available in current IDE state');
  if not c.Execute(nil) then Exit(aWhat + ': execution refused');
  Result := '';
end;

function CmdEnabled(aCmdID: word): Boolean;
var
  c: TIDECommand;
begin
  Result := False;
  if IDECommandList = nil then Exit;
  c := IDECommandList.FindIDECommand(aCmdID);
  if c = nil then Exit;
  c.DoOnUpdate;
  Result := c.Enabled;
end;

{Whether the IDE accepts a button in its current state, and if not, what
  The agent remains to do. Without this question, a booept start answers
  'started' and the rejection only appears later in debugger state.}
function CommandRefusal(aCmdID: word; const aWhat: string): string;
var
  c: TIDECommand;
begin
  Result := '';
  if IDECommandList = nil then Exit;
  c := IDECommandList.FindIDECommand(aCmdID);
  if c = nil then
  begin
    Result := aWhat + ': the IDE has no such command';
    Exit;
  end;
  c.DoOnUpdate;
  if not c.Enabled then
    Result := aWhat + ': the IDE will not take this step in its current state '
      + '(its own view of the debugger: ' + IdeApi.DbgStateName + '). Common '
      + 'reasons: the project has not been built yet, the IDE is busy with a '
      + 'question or a dialog, or another tool has the IDE at work. ide_windows '
      + 'names a question that waits, build_project builds what is missing, and '
      + 'debugger_state shows the state of a running session.';
end;

function TLMIdeApi.DbgStateName: string;
begin
  if (LazarusIDE = nil) then Exit('none');
  if LazarusIDE.ToolStatus = itBuilder then Exit('building');
  {Order important: without debugger session ecStepOver/ecPause
    partly enabled (start commands) -> check ToolStatus first.}
  if LazarusIDE.ToolStatus <> itDebugger then Exit('none');
  if CmdEnabled(ecPause) then Exit('running');
  if CmdEnabled(ecStepOver) then Exit('paused');
  Result := 'debugging';
end;

var
  _NoteLck: TCriticalSection = nil;
  _Note: string = '';

procedure TLMIdeApi.RememberNote(const aNote: string);
begin
  if _NoteLck = nil then _NoteLck := TCriticalSection.Create;
  _NoteLck.Enter;
  try
    _Note := aNote;
  finally
    _NoteLck.Leave;
  end;
end;

function TLMIdeApi.DeferredNote: string;
begin
  Result := '';
  if _NoteLck = nil then Exit;
  _NoteLck.Enter;
  try
    Result := _Note;
  finally
    _NoteLck.Leave;
  end;
end;

{A separate thread requesting the IDE action in the main thread and on it
  Result waits - only so that the requester does not wait for their result.
  Why not the queue of the main thread (lm.maintread) directly: from there
  from where the tools work (namely in the main thread), becomes a
  work immediately performed, the queue does not know
  Postponement. And a synchronous call here would be the old pitfall: the action
  waiting for the program to come up, but this step is only after
  It is their turn to return - the IDE is then with their
  Progress window there, without a program ever starting.}
type
  TDeferredCmdThread = class(TThread)
  private
    FCmdID: Word;
    FWhat: string;
    procedure RunInMain;
  public
    constructor Create(aCmdID: Word; const aWhat: string);
    procedure Execute; override;
  end;

constructor TDeferredCmdThread.Create(aCmdID: Word; const aWhat: string);
begin
  inherited Create(True);          {Late only after start}
  FreeOnTerminate := True;
  FCmdID := aCmdID;
  FWhat := aWhat;
end;

procedure TDeferredCmdThread.RunInMain;
var
  e: string;
begin
  e := IdeApi.RunIdeCommand(FCmdID, FWhat);
  if e = '' then
    IdeApi.RememberNote('the posted action "' + FWhat + '" ran; what the IDE '
      + 'did shows in debugger_state, editor_list or build_status')
  else
    IdeApi.RememberNote('the posted action "' + FWhat + '" said: ' + e);
end;

procedure TDeferredCmdThread.Execute;
begin
  {aTimeoutMs = 0 takes the global deadline; an interruption of the session produces no half answer, but a notice that
    debugger_state shows}
  if not RunOnMainThreadTimeout(@RunInMain, 0) then
    IdeApi.RememberNote('the posted action "' + FWhat + '" never reached the '
      + 'IDE main thread (the IDE is closing, this package was unloaded or the '
      + 'wait ran out) - nothing changed');
end;

function TLMIdeApi.StartCommandDeferred(aCmdID: Word; const aWhat: string): string;
var
  t: TDeferredCmdThread;
begin
  t := TDeferredCmdThread.Create(aCmdID, aWhat);
  t.Start;
  Result := '';
end;

function TLMIdeApi.RunIdeCommand(aCmdID: Word; const aWhat: string): string;
begin
  Result := RunCmd(aCmdID, aWhat);
end;

function TLMIdeApi.DebugStartDeferred: string;
begin
  {First the question of whether the IDE accepts the start: otherwise it says 'started' and
    The rejection of the IDE state can only be read later in debugger state.}
  Result := CommandRefusal(ecRunWithDebugging, 'run with debugging');
  if Result <> '' then Exit;
  Result := StartCommandDeferred(ecRunWithDebugging, 'run with debugging');
end;

function TLMIdeApi.DbgRun: string;
begin
  {ecRunWithDebugging = Start + Run to Stop/Exit.}
  Result := RunCmd(ecRunWithDebugging, 'run');
end;

function TLMIdeApi.DbgPause: string;
begin
  Result := RunCmd(ecPause, 'pause');
end;

function TLMIdeApi.DbgStepOver: string;
begin
  Result := RunCmd(ecStepOver, 'step over');
end;

function TLMIdeApi.DbgStepInto: string;
begin
  Result := RunCmd(ecStepInto, 'step into');
end;

function TLMIdeApi.DbgStepOut: string;
begin
  Result := RunCmd(ecStepOut, 'step out');
end;

function TLMIdeApi.DbgStop: string;
begin
  Result := RunCmd(ecStopProgram, 'stop');
end;

{Breakpoint: publicly only as a toggle on the caret in the editor.}
function TLMIdeApi.DbgSetBreakpoint(const AFileName: string; ALine: Integer): string;
var
  idx: Integer;
  se: TSourceEditorInterface;
  e: string;
begin
  if ALine < 1 then Exit('line must be >= 1');
  idx := EditorIndexOfFile(AFileName);
  if idx < 0 then
  begin
    e := OpenFile(AFileName, ALine);
    if e <> '' then Exit(e);
    idx := EditorIndexOfFile(AFileName);
    if idx < 0 then Exit('could not open ' + AFileName);
  end;
  se := SourceEditorManagerIntf.SourceEditors[idx];
  if se = nil then Exit('editor lost');
  se.CursorTextXY := Point(1, ALine);
  Result := RunCmd(ecToggleBreakPoint, 'toggle breakpoint');
  if Result = '' then
    Result := 'breakpoint toggled at ' + AFileName + ':' + IntToStr(ALine) +
      ' (toggle semantics: an existing breakpoint on that line is removed)';
end;

{Breakpoints are in the Project Session File (.lps); The IDE keeps them live,
  There is no public package API. Best effort: .lps
  Parse, if any.}
function TLMIdeApi.DbgSessionFileName: string;
begin
  {The IDE holds stopping points internally; A geo-opened package API is missing
    (the debugmanager unit hangs on another packet string). Therefore
    the saved project session is read - and its name is given.}
  Result := '';
  if (LazarusIDE = nil) or (LazarusIDE.ActiveProject = nil) then Exit;
  Result := LazarusIDE.ActiveProject.ProjectSessionFile;
end;

function TLMIdeApi.DbgBreakpointList: TJSONArray;
var
  pr: TLazProject;
  lps: string;
  sl: TStringList;
  i: Integer;
  inBP: Boolean;
  o: TJSONObject;
  fn, ln: string;
  en: string;
begin
  Result := TJSONArray.Create;
  if (LazarusIDE = nil) or (LazarusIDE.ActiveProject = nil) then Exit;
  pr := LazarusIDE.ActiveProject;
  lps := pr.ProjectSessionFile;
  if (lps = '') or not FileExists(lps) then Exit;
  sl := TStringList.Create;
  try
    try
      sl.LoadFromFile(lps);
    except
      Exit;
    end;
    inBP := False;
    o := nil;
    for i := 0 to sl.Count - 1 do
    begin
      if Pos('<BreakpointList>', sl[i]) > 0 then inBP := True;
      if not inBP then Continue;
      if Pos('<Breakpoint ', sl[i]) > 0 then
      begin
        if o <> nil then Result.Add(o);
        o := TJSONObject.Create;
      end;
      if o = nil then Continue;
      if (Pos('Enabled=', sl[i]) > 0) and (o.Find('enabled') = nil) then
      begin
        en := 'True';
        if Pos('Enabled="False"', sl[i]) > 0 then en := 'False';
        o.Add('enabled', en = 'True');
      end;
      if (Pos('Source="', sl[i]) > 0) and (o.Find('file') = nil) then
      begin
        fn := sl[i];
        fn := Copy(fn, Pos('Source="', fn) + 8, Length(fn));
        fn := Copy(fn, 1, Pos('"', fn) - 1);
        o.Add('file', fn);
      end;
      if (Pos('LineNo="', sl[i]) > 0) and (o.Find('line') = nil) then
      begin
        ln := sl[i];
        ln := Copy(ln, Pos('LineNo="', ln) + 8, Length(ln));
        ln := Copy(ln, 1, Pos('"', ln) - 1);
        o.Add('line', StrToIntDef(ln, 0));
      end;
      if Pos('</Breakpoint>', sl[i]) > 0 then
      begin
        if o <> nil then Result.Add(o);
        o := nil;
      end;
      if Pos('</BreakpointList>', sl[i]) > 0 then Break;
    end;
    if o <> nil then Result.Add(o);
  finally
    sl.Free;
  end;
end;

{--- Search over the project files, without CodeTools ---------------
  Needy, because CodeTools does not dissolve units of the RTL in this environment:
  the installed fpc-src 3.2.2 has rtl/objpas as a folder, but no
  objpas.pas; The IDE then reports 'unit not found: ObjPas'
  (components/codetools/finddeclarationtool.pas:8434)
  components/codetools/codetoolsstrconsts.pas:125).}

procedure CollectSearchFiles(aList: TStrings);
var
  junk: TStringList;
begin
  junk := TStringList.Create;
  try
    CollectSearchFilesEx(aList, junk, junk, junk, nil);
  finally
    junk.Free;
  end;
end;

procedure CollectSearchFilesEx(aList, aBufferOnly, aUnresolved,
  aFromHistory: TStrings; aAmbiguous: TJSONArray);
var
  api: TLMIdeApi;
  i, k: Integer;
  nm, cwd: string;
  wanted, learned, anchors, hist, resolved, resolvedFull, histNames, existing, ambNames: TStringList;
  o: TJSONObject;
  ja: TJSONArray;

  function AddUnique(l: TStrings; const s: string): Boolean;
  begin
    Result := (s <> '') and (l.IndexOf(s) < 0);
    if Result then l.Add(s);
  end;

  function ResolveWith(const aName: string; aAnchorNames: TStrings;
    aWithCwd: Boolean; out aFull: string): Boolean;
  var
    m: Integer;
  begin
    aFull := '';
    {The working directory of the IDE is an anchor only if the caller
      it expressly allows: the IDE runs as a process somewhere, and a
      Random hits there are not the project source.}
    ExistingSourceFiles(aName, api.ActiveProjectFolder, aAnchorNames, learned,
      cwd, existing, aWithCwd);
    if existing.Count = 0 then Exit(False);
    aFull := existing[0];
    {More than one place with the same worm: the first is the rule, no
      Decision. What else means the same must be in the answer—the
      User otherwise searches and names in possibly the wrong file.}
    if (aAmbiguous <> nil) and (existing.Count > 1) and (ambNames.IndexOf(aName) < 0) then
    begin
      ambNames.Add(aName);
      o := TJSONObject.Create;
      o.Add('name', aName);
      o.Add('used', aFull);
      ja := TJSONArray.Create;
      for m := 1 to existing.Count - 1 do ja.Add(existing[m]);
      o.Add('also_exists', ja);
      aAmbiguous.Add(o);
    end;
    Exit(True);
  end;

  {A passage over all still open names. aMark (may be nil) haelt
    which of them were only found with the folders of this anchor list.}
  procedure RunPass(aAnchorNames: TStrings; aMark: TStrings;
    aWithCwd: Boolean);
  var
    j: Integer;
    one, f: string;
  begin
    for j := 0 to wanted.Count - 1 do
    begin
      one := wanted[j];
      if resolved.IndexOf(one) >= 0 then Continue;
      if not ResolveWith(one, aAnchorNames, aWithCwd, f) then Continue;
      AddUnique(aList, f);
      resolved.Add(one);
      resolvedFull.Add(f);
      if aMark <> nil then aMark.Add(one);
      AddUnique(learned, ExcludeTrailingPathDelimiter(ExtractFilePath(f)));
    end;
  end;

begin
  api := IdeApi;
  wanted := TStringList.Create;
  learned := TStringList.Create;
  anchors := TStringList.Create;
  hist := TStringList.Create;
  resolved := TStringList.Create;
  resolvedFull := TStringList.Create;
  histNames := TStringList.Create;
  existing := TStringList.Create;
  ambNames := TStringList.Create;
  try
    {The first thing to look for is the open editors — their folder is the one that the
      IDE certainly knows — then the project sources.}
    for i := 0 to api.EditorCount - 1 do
      AddUnique(wanted, api.EditorFileName(i));
    for i := 0 to api.ActiveProjectUnitCount - 1 do
      if api.ActiveProjectUnitIsPart(i) then
        AddUnique(wanted, api.ActiveProjectUnitName(i));
    cwd := api.WorkingDir;
    {First pass: what has a direct anchor (own folder, project-)
      folder or an open file with the same token. Borrowing a Fund
      its folder the next name of the same project. The
      The working directory of the IDE is not yet included here: it is the
      the weakest anchor there is — the IDE runs as a process somewhere, and
      A chance hit there is not the project source. Measured: the IDE
      works in /home/muckl, the project sources are in /home/muckl/tmp.}
    RunPass(wanted, nil, False);
    {Second pass: the rest with the folders that the first found
      has — the same project source is usually in the same folder.}
    RunPass(wanted, nil, False);
    {Third pass: a never-saved project has no own folders, and its editors can
      only carry the relative name themselves (restored from the IDE session).
      Then the IDE lends its folders from its own list of open files that
      contains full paths —
      Each candidate is checked with FileExists.}
    for i := 0 to wanted.Count - 1 do
      if resolved.IndexOf(wanted[i]) < 0 then Break;
    if wanted.Count > resolved.Count then
    begin
      api.RecentOpenFileNames(hist);
      anchors.Assign(wanted);
      for i := 0 to hist.Count - 1 do
        AddUnique(anchors, hist[i]);
      RunPass(anchors, histNames, False);
      {Last anchor: the working directory of the IDE. Only for names that are otherwise
        Nowhere to be found.}
      if wanted.Count > resolved.Count then
        RunPass(anchors, nil, True);
      {And finally, the question that no rule answers: a name that
        exists in several places, is ambiguous. This is only now being reported,
        with all places together, A passage for itself always sees only
        one.}
      if aAmbiguous <> nil then
      begin
        for i := 0 to resolved.Count - 1 do
        begin
          nm := resolved[i];
          if ambNames.IndexOf(nm) >= 0 then Continue;
          ExistingSourceFiles(nm, api.ActiveProjectFolder, anchors, learned,
            cwd, existing, True);
          if existing.Count < 2 then Continue;
          ambNames.Add(nm);
          o := TJSONObject.Create;
          o.Add('name', nm);
          o.Add('used', resolvedFull[i]);
          ja := TJSONArray.Create;
          for k := 0 to existing.Count - 1 do
            if not SameText(existing[k], o.Get('used', '')) then ja.Add(existing[k]);
          o.Add('also_exists', ja);
          aAmbiguous.Add(o);
        end;
      end;
    end;
    {What remains: a source that exists only in the editor buffer, or
      One that did not see the search. Both must be reported by the caller.}
    for i := 0 to wanted.Count - 1 do
    begin
      nm := wanted[i];
      if resolved.IndexOf(nm) >= 0 then Continue;
      if (api.EditorIndexOfSourceName(nm) >= 0) or (api.CodeBufferForFile(nm) <> nil) then
        AddUnique(aBufferOnly, nm)
      else
        AddUnique(aUnresolved, nm);
    end;
    if aFromHistory <> nil then
      for i := 0 to histNames.Count - 1 do
        AddUnique(aFromHistory, histNames[i]);
  finally
    ambNames.Free;
    existing.Free;
    resolvedFull.Free;
    histNames.Free;
    resolved.Free;
    hist.Free;
    anchors.Free;
    learned.Free;
    wanted.Free;
  end;
end;

function SourceTextForScan(const aFile: string; out aText, aOrigin: string): Boolean;
var
  idx: Integer;
  lines: TStringList;
  err: string;
begin
  aText := ''; aOrigin := '';
  Result := False;
  if aFile = '' then Exit;
  {The editor buffer counts if it carries unstored changes or
    Disk file is missing – otherwise it says more on the disk than the user sees.
    An empty buffer is not a reading error: a just created, still empty
    Source has nothing to search.}
  idx := IdeApi.EditorIndexOfSourceName(aFile);
  if (idx >= 0) and (IdeApi.EditorModified(idx) or not FileExistsUTF8(aFile)) then
  begin
    aText := IdeApi.EditorText(idx);
    aOrigin := 'editor buffer';
    Exit(True);
  end;
  if IdeApi.CodeBufferIsModified(aFile) then
  begin
    aText := IdeApi.CodeBufferText(aFile);
    aOrigin := 'codetools buffer';
    Exit(True);
  end;
  lines := TStringList.Create;
  try
    if ReadTextLines(aFile, lines, err) then
    begin
      aText := lines.Text;
      aOrigin := 'disk';
      Result := True;
    end;
  finally
    lines.Free;
  end;
end;

function CollectDeclarationLines(const aIdent: string; aMax: Integer;
  aOut: TStringList): Integer;
const
  SRC_EXT: array[0..5] of string =
    ('.pas', '.pp', '.inc', '.lpr', '.dpr', '.p');
var
  files, buffers, unresolved, lines: TStringList;
  i, j, k: Integer;
  f, ext, txt, origin: string;

  procedure LookIn(const aName: string);
  var
    s: string;
    n: Integer;
  begin
    if Result >= aMax then Exit;
    if not SourceTextForScan(aName, txt, origin) then Exit;
    s := txt;
    lines.Text := s;
    for n := 0 to lines.Count - 1 do
      if DeclLineMatches(lines[n], aIdent) then
      begin
        aOut.Add(aName + ':' + IntToStr(n + 1) + ': ' + TrimRight(lines[n]));
        Inc(Result);
        if Result >= aMax then Exit;
      end;
  end;

begin
  Result := 0;
  if (aIdent = '') or (aOut = nil) or (aMax <= 0) then Exit;
  files := TStringList.Create;
  buffers := TStringList.Create;
  unresolved := TStringList.Create;
  lines := TStringList.Create;
  try
    CollectSearchFilesEx(files, buffers, unresolved, nil, nil);
    for i := 0 to files.Count - 1 do
    begin
      if Result >= aMax then Break;
      f := files[i];
      ext := LowerCase(ExtractFileExt(f));
      k := -1;
      for j := 0 to High(SRC_EXT) do
        if SRC_EXT[j] = ext then begin k := j; Break; end;
      if k < 0 then Continue;
      LookIn(f);
    end;
    {A source that is only in the editor buffer usually has no ending,
      But it is the only place where the IDE sees it.}
    for i := 0 to buffers.Count - 1 do
    begin
      if Result >= aMax then Break;
      LookIn(buffers[i]);
    end;
  finally
    lines.Free;
    unresolved.Free;
    buffers.Free;
    files.Free;
  end;
end;

finalization
  FreeAndNil(_Api);
end.
