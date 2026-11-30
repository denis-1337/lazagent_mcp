{ SPDX-License-Identifier: Apache-2.0 }
unit lm.projops;
{$mode objfpc}{$H+}
{
   Level 3 - can only be built in the IDE.

   This unit approaches the project objects of the IDE (unit `Project`,
   ProjectDefs from ide/packages/ideproject. These are not promised.
   Packet interfaces, therefore this part is associated with LM HAS IDEPROJECT
   protected: the .lpk sets the switch and searches for the finished .ppu of the
   installation of macros; without a switch, the unit continues to build and says
   Rejection instead of missing. Thus, the package remains buildable on each installation.

   Why it needs it: a never saved project does not have a project file,
   and his units run under naked names (unit1.pas). Each IDE’s own
   "Store" road then opens a storage-sub-dialogue - measured on
   Window "Save project1" with the ending .lpi, which is a
   DoSaveEditorFile has opened in such a project. An agent can
   Dialogue does not answer, so the call stops and the IDE waits.
   The path here leads past the dialogue: first the text of the units
   the plate, then carry the same units on a real path, then
   write the project file.}

interface

uses
  Classes;

{Makes the active (never saved) project a real project under
  aDir/aBaseName.lpi. aWritten gets the files that were created.
  The return value is '' upon success, otherwise a reason why nothing changes
  was or at which point had to be aborted.}
function LMProjectSaveAs(const aDir, aBaseName: string;
  aWritten: TStrings; out aNote: string): string;

implementation

uses
  SysUtils, LazFileUtils, lm.ideapi
  {$IFDEF LM_HAS_IDEPROJECT}
  , System.UITypes, LCLType, LazIDEIntf, LazLoggerBase, IDEIntf, CodeCache,
    CodeToolManager, Project, ProjectDefs
  {$ENDIF}
  ;

{$IFDEF LM_HAS_IDEPROJECT}
function WriteTextFile(const aPath, aText: string): Boolean;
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
    finally
      s.Free;
    end;
  except
    Result := False;
  end;
end;

function LMProjectSaveAs(const aDir, aBaseName: string;
  aWritten: TStrings; out aNote: string): string;
var
  prj: TProject;
  ui: TUnitInfo;
  cb, nb, res: TCodeBuffer;
  oldnames: TStringList;
  i: Integer;
  dir, lpi, tgt, nm: string;
  j: Integer;
  mr: TModalResult;
begin
  Result := '';
  aNote := '';
  if aWritten = nil then
    Exit('internal error: the caller must hand over a list for the written files');
  aWritten.Clear;
  if (LazarusIDE = nil) or (LazarusIDE.ActiveProject = nil) then
    Exit('refused: the IDE has no active project that could get a file');
  if not (LazarusIDE.ActiveProject is TProject) then
    Exit('refused: the active project is not of the IDE project type; nothing was changed');
  if (aDir = '') or (aBaseName = '') then
    Exit('refused: both parts are needed - dir is the target folder, base is the '
      + 'project file name without .lpi');
  dir := IncludeTrailingPathDelimiter(CleanAndExpandFilename(aDir));
  if not DirectoryExists(dir) then
    if not ForceDirectories(dir) then
      Exit('refused: the folder could not be created: ' + dir);
  lpi := dir + aBaseName + '.lpi';
  if FileExists(lpi) then
    Exit('refused: ' + lpi + ' already exists - choose another base, nothing was changed');

  prj := TProject(LazarusIDE.ActiveProject);
  oldnames := TStringList.Create;

  {Step 1: what the IDE has only in mind, comes first on the plate and
    Then get a real path. Rename the virtual buffer
    you like, but that has already bleeded here with an access error: the
    CodeTools inventory does not find a naked name again
    (TCodeCache.OnBufferSetFileName runs through Find(nil), and right there
    Assertio TNameToItemTree.Find(Nil) 10028. So you load the
    just written file as a real buffer and holds the building block
    Unit on that.}
  for i := 0 to prj.UnitCount - 1 do
  begin
    ui := prj.Units[i];
    if (ui = nil) or (not ui.IsPartOfProject) then Continue;
    if not ui.IsVirtual then Continue;
    cb := ui.Source;
    if cb = nil then
      Exit('refused: the unit ' + ui.Filename + ' carries no text in the IDE; '
        + 'nothing was changed beyond the files already written');
    tgt := dir + ExtractFileName(ui.Filename);
    if not WriteTextFile(tgt, cb.Source) then
      Exit('refused: the text of ' + ui.Filename + ' could not be written to '
        + tgt + '; the rest was left as it was');
    aWritten.Add(tgt);
    oldnames.Add(cb.Filename);
    nb := CodeToolBoss.LoadFile(tgt, False, False);
    if nb = nil then
      Exit('refused: the IDE could not take ' + tgt + ' into its source list; '
        + 'the files are written, but the project is still without a file');
    ui.Source := nb;
    DebugLn(['lm.projops: unit ', ui.Filename, ' written to ', tgt,
      ' and attached to the real buffer']);
    {The building blocks of a form reside in the resource buffer of the same
      Unity; without it, the project does not build a form. The resource buffer
      is not avoided - a form without its .lfm source is not
      completely, so it stays where it is, and the file on it is now
      beside it.}
    res := prj.GetResourceFile(ui, 1);
    if (res <> nil) and (res.Source <> '') then
    begin
      nm := ChangeFileExt(tgt, '.lfm');
      if WriteTextFile(nm, res.Source) then
        aWritten.Add(nm);
    end;
  end;

  {Step 2: The project file. The method itself is not in TProject
    publicly; the parent property (TLazProject.ProjectInfoFile),
    components/buildintf/projectintf.pas:608) brings virtual into it anyway.}
  prj.ProjectInfoFile := lpi;
  mr := prj.WriteProject([pwfIgnoreModified], '', nil);
  DebugLn(['lm.projops: WriteProject response ', IntToStr(Ord(mr))]);
  if mr <> mrOK then
  begin
    Result := 'the unit files were written, but the IDE would not write ' + lpi +
      ' (it answered with code ' + IntToStr(Ord(mr)) + ') - the project is still '
      + 'half virtual, finish it in the IDE with File > Save As';
    oldnames.Free;
    Exit;
  end;

  {Without this step, the actual trap remains: the editor shows
    continue the old virtual file, the project now uses the
    Plate. Who then writes in this editor, writes past the project.
    So close the old editor - his text is just on the
    Plate, nothing is lost - and reopen the real file.}
  for i := 0 to oldnames.Count - 1 do
  begin
    {After the name you can not close here: the IDE compares the
     The name that she herself leads, and it was naked so far. So the place
     Look up the editor and close it.}
    j := IdeApi.EditorIndexOfFile(oldnames[i]);
    if j >= 0 then
    begin
      nm := IdeApi.EditorCloseAt(j);
      if nm <> '' then
      begin
        aNote += ' ' + nm + ' The project now works with ' + dir + ', so close '
          + 'that editor in the IDE before you use the old name again.';
        Continue;
      end;
    end;
    nm := IdeApi.OpenFile(dir + ExtractFileName(oldnames[i]), 0);
    if nm <> '' then
      aNote += ' ' + nm;
  end;
  aNote := 'project file is now ' + lpi + '. Every unit of this project has a '
    + 'real path, so reading, searching, editing and renaming no longer depends '
    + 'on guessing which folder a bare name means.' + aNote;
  oldnames.Free;
end;
{$ELSE}
{Without the IDE-internal project objects, every means is missing, a project without
  Give disk file a folder without adding the save-sub-dialog
  open. Then the rejection is more honest than a half attempt.}
function LMProjectSaveAs(const aDir, aBaseName: string;
  aWritten: TStrings; out aNote: string): string;
begin
  aNote := '';
  if aWritten <> nil then
    aWritten.Clear;
  Result := 'refused: this lazagent_mcp was built without the IDE''s own project '
    + 'units (the switch LM_HAS_IDEPROJECT is off), so it cannot give a project '
    + 'that has no file on the disk a folder without the save-as dialog. A normal '
    + 'Lazarus installation ships those units - the search paths in '
    + 'lazagent_mcp.lpk take them from $(LazarusDir)/ide/packages/ideproject - '
    + 'or use File > Save As in the IDE.';
end;
{$ENDIF}

end.
