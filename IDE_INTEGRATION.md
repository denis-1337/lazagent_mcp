# IDE integration: what the original sources allow

Investigated on 2026-11-15 in the official source trees (GitLab, anonymous clone):

* Lazarus 4.8 (tag `lazarus_4_8`, 18,978 files) → `/home/muckl/src/lazarus_4_8`
  URL: `https://gitlab.com/freepascal.org/lazarus/lazarus.git`
  (`gitlab.freepascal.org` does not resolve on this machine; `gitlab.com/freepascalorg/lazarus`
  wants credentials — the `freepascal.org/…` paths are the anonymously accessible ones.)
* FPC 3.2.2 (tag `release_3_2_2`) → `/home/muckl/src/fpc_3_2_2`
  URL: `https://gitlab.com/freepascal.org/fpc/source.git`
  `rtl/objpas/objpas.pp` is present there — it is missing in the installed
  `fpc-src` 3.2.2 (`/usr/share/fpcsrc/3.2.2/rtl/objpas/` has only 20 entries,
  no `objpas.pp`), and that is what makes CodeTools blind (LIMITATIONS item 13).

The installed tree `/usr/share/lazarus/4.8.0` (and the copy `/tmp/lazsrc_mcp`)
does **not** contain the units in which the project and saving machinery lives.
That is why the previous tools had to rely on the narrow package interface. In
the original sources they are there:

| Unit | What lives there |
|---|---|
| `ide/packages/ideproject/project.pp` | `TUnitInfo` (:274, `SetFilename` :2132), `TProject` (`SetProjectInfoFile` :4650, `IsVirtual` :4470, `WriteProject` :3714) |
| `ide/packages/ideproject/projectdefs.pas` | `TProjectManager` (inside `ideproject.lpk`) |
| `ide/sourcefilemanager.pas` | `DoSaveProject`/`SaveProject` (:4280 ff.), `SaveProjectInfo` (:8005 ff.), `FinalizeSavingProject` (:8139), `CreateProjectForProgram` (:4200), `InitProjectForProgram` (:4239) |
| `components/codetools/codecache.pas` | `TCodeBuffer.Filename` **writable** (:105), `IsVirtual` read-only (:109), `TCodeCache.SaveBufferAs(OldBuffer, AFilename, out NewBuffer)` (:190 / :766) |
| `components/ideintf/lazideintf.pas` | package interface: `DoSaveEditorFile` (:339, :341), `DoSaveAll` (:343), `DoSaveProject` (:374), `DoCloseEditorFile` (:346), `DoRevertEditorFile` (:358), `DoOpenProjectFile` (:376), `TSaveFlag` (:125-133) |

## The pitfalls that actually exist in the IDE code

1. **`DoSaveAll([])` on a never-saved project opens a question.**
   `SaveProject` (sourcefilemanager.pas:4291): if `Project1.IsVirtual` and
   `sfDoNotSaveVirtualFiles` is not set, it calls `SaveProjectInfo`, and that
   silently adds `sfSaveAs` for virtual projects (:8016-8018) →
   `ShowSaveProjectAsDialog`. For every virtual unit it also sets
   `SaveFileFlags := [sfSaveAs, sfProjectSaving]` (:4310) — another question,
   per file. Exactly the case that `write_file` used to trigger with
   `DoSaveAll([])`.
2. **`TUnitInfo.SetFilename` raises when the unit has an editor**
   (project.pp:2132: `if fSource<>nil then LazTracer.RaiseGDBException(
   'TUnitInfo.SetFilename Source<>nil')`). For loaded units the name comes from
   the CodeTools buffer, not from the project unit.
3. **`TProject.IsVirtual`** (project.pp:4470) is true when the main unit is
   virtual **or** `ProjectInfoFile` is empty/relative. Units have relative names
   in a never-saved project — `TUnitInfo.IsVirtual` checks
   `not FilenameIsAbsolute(fFileName)` (project.pp, directly after `SetFilename`),
   so the relative name alone is why everything stays "virtual".
4. **The way out at CodeTools level** is `TCodeCache.SaveBufferAs`: it creates
   a new buffer with the target name, writes the file, adds it to the file list
   and marks the old one as deleted (:766-812). Together with
   `TUnitInfo.Source := NewBuffer` (as the IDE code itself does in
   `InitProjectForProgram`, sourcefilemanager.pas:4243) and
   `TProject.SetProjectInfoFile` (sets directory, session file,
   `Modified := true`, no question), this gives a **non-modal** way out of the
   never-saved state.
5. **Non-modal saving of a single file** is already possible via the package
   interface: `DoSaveEditorFile(AEditor, [])` or `DoSaveEditorFile(Filename, [])`
   — that avoids the global `DoSaveAll`.

## Why an IDE-internal integration

As a package you can only reach `TProject`/`TUnitInfo`/`SaveBufferAs` if you can
see the IDE-internal units. In the original tree they are packaged:
`ide/packages/ideproject/ideproject.lpk` contains `project.pp`/`projectdefs.pas`,
next to it are `ideutilspkg.lpk`, `ideconfig.lpk`, `idedebugger.lpk`,
`idepackager.lpk`. A package that depends on these and is built along with the
IDE via `lazbuild --build-ide=` sees the same units — that removes guessing about
paths and disk, and the tools work on exactly the objects the user works with.

## Target picture "no pitfalls"

1. **The IDE buffer is the truth.** The unit is addressed (name or path, both
   allowed, resolution names `resolved`), reading/work happens in the buffer; disk
   only matters when explicitly saved.
2. **No silent saving anywhere.** `DoSaveAll` is removed from the write path; a
   change remains unsaved in the editor (dirty marker and undo stay correct), and
   the answer says so.
3. **Saving is a separate, non-modal step:** `save_file`, `save_all` (with
   pre-check: virtual project → refuse and name `save_project_as`),
   `save_project_as(dir, name)` via `SetProjectInfoFile` + `SaveBufferAs` +
   `WriteProject`.
4. **Make CodeTools see:** set `FPCSourceDirectory` to your FPC source tree
   (on the machine where this was measured: `/home/muckl/src/fpc_3_2_2`) so
   units like `ObjPas`/`System` resolve and
   `find_definition`/`rename_symbol` work semantically.
5. **Proof on a self-built, never-saved project** — search, read, change, rename,
   without saving once.
