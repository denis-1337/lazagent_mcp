# IDE-Integration: was die Original-Quellen erlauben

Nachgeschlagen am 2026-11-15 in den offiziellen Quellbäumen (GitLab, anonym geklont):

* Lazarus 4.8 (Tag `lazarus_4_8`, 18978 Dateien) → `/home/muckl/src/lazarus_4_8`
  URL: `https://gitlab.com/freepascal.org/lazarus/lazarus.git`
  (`gitlab.freepascal.org` löst auf diesem Rechner nicht auf; `gitlab.com/freepascalorg/lazarus`
  will Credentials — die `freepascal.org/…`-Pfade sind die anonym gangbaren.)
* FPC 3.2.2 (Tag `release_3_2_2`) → `/home/muckl/src/fpc_3_2_2`
  URL: `https://gitlab.com/freepascal.org/fpc/source.git`
  `rtl/objpas/objpas.pp` ist dort vorhanden — das fehlt im installierten
  `fpc-src` 3.2.2 (`/usr/share/fpcsrc/3.2.2/rtl/objpas/` hat nur 20 Einträge,
  kein `objpas.pp`), und genau das macht CodeTools blind (LIMITATIONS Punkt 13).

Der installierte Baum `/usr/share/lazarus/4.8.0` (und die Kopie
`/tmp/lazsrc_mcp`) enthält **nicht** die Einheiten, in denen die Projekt- und
Speicher-Maschine wohnt. Deshalb waren die bisherigen Werkzeuge auf die
schmale Paket-Schnittstelle angewiesen. In den Original-Quellen sind sie da:

| Einheit | Was dort liegt |
|---|---|
| `ide/packages/ideproject/project.pp` | `TUnitInfo` (:274, `SetFilename` :2132), `TProject` (`SetProjectInfoFile` :4650, `IsVirtual` :4470, `WriteProject` :3714) |
| `ide/packages/ideproject/projectdefs.pas` | `TProjectManager` (in `ideproject.lpk` drin) |
| `ide/sourcefilemanager.pas` | `DoSaveProject`/`SaveProject` (:4280 ff.), `SaveProjectInfo` (:8005 ff.), `FinalizeSavingProject` (:8139), `CreateProjectForProgram` (:4200), `InitProjectForProgram` (:4239) |
| `components/codetools/codecache.pas` | `TCodeBuffer.Filename` **beschreibbar** (:105), `IsVirtual` nur lesbar (:109), `TCodeCache.SaveBufferAs(OldBuffer, AFilename, out NewBuffer)` (:190 / :766) |
| `components/ideintf/lazideintf.pas` | Paket-Schnittstelle: `DoSaveEditorFile` (:339, :341), `DoSaveAll` (:343), `DoSaveProject` (:374), `DoCloseEditorFile` (:346), `DoRevertEditorFile` (:358), `DoOpenProjectFile` (:376), `TSaveFlag` (:125-133) |

## Die Fallstricke, die im IDE-Code wirklich stehen

1. **`DoSaveAll([])` auf einem nie gespeicherten Projekt öffnet eine Rückfrage.**
   `SaveProject` (sourcefilemanager.pas:4291): ist `Project1.IsVirtual` und
   `sfDoNotSaveVirtualFiles` nicht gesetzt, ruft es `SaveProjectInfo`, und das
   ergänzt für virtuelle Projekte still `sfSaveAs` (:8016-8018) →
   `ShowSaveProjectAsDialog`. Für jede virtuelle Einheit werden außerdem
   `SaveFileFlags := [sfSaveAs, sfProjectSaving]` gesetzt (:4310) — wieder eine
   Rückfrage, pro Datei. Genau der Fall, den `write_file` bisher mit
   `DoSaveAll([])` ausgelöst hat.
2. **`TUnitInfo.SetFilename` wirft, wenn die Einheit einen Editor hat**
   (project.pp:2132: `if fSource<>nil then LazTracer.RaiseGDBException(
   'TUnitInfo.SetFilename Source<>nil')`). Der Name kommt bei geladenen Einheiten
   aus dem CodeTools-Puffer, nicht aus der Projekt-Einheit.
3. **`TProject.IsVirtual`** (project.pp:4470) ist wahr, wenn die Haupteinheit
   virtual ist **oder** `ProjectInfoFile` leer/relativ ist. Einheiten heißen bei
   einem nie gespeicherten Projekt relativ — `TUnitInfo.IsVirtual` prüft
   `not FilenameIsAbsolute(fFileName)` (project.pp, direkt nach `SetFilename`),
   also ist schon der relative Name der Grund, warum alles "virtual" bleibt.
4. **Der Ausweg auf CodeTools-Ebene** ist `TCodeCache.SaveBufferAs`: sie erzeugt
   einen neuen Puffer mit dem Zielnamen, schreibt die Datei, hängt ihn in die
   Dateiliste und markiert den alten als gelöscht (:766-812). Zusammen mit
   `TUnitInfo.Source := NewBuffer` (so macht es der IDE-Code selbst in
   `InitProjectForProgram`, sourcefilemanager.pas:4243) und
   `TProject.SetProjectInfoFile` (setzt Verzeichnis, Session-Datei,
   `Modified := true`, keine Rückfrage) ergibt das einen **nicht-modalen** Weg
   aus dem nie gespeicherten Zustand.
5. **Nicht-modal Speichern einer einzelnen Datei** ist über die
   Paket-Schnittstelle schon möglich: `DoSaveEditorFile(AEditor, [])` bzw.
   `DoSaveEditorFile(Filename, [])` — das spart sich das globale `DoSaveAll`.

## Warum eine IDE-interne Integration

Als Paket kommt man an `TProject`/`TUnitInfo`/`SaveBufferAs` nur heran, wenn man
die IDE-internen Einheiten sieht. Im Originalbaum sind sie verpackt:
`ide/packages/ideproject/ideproject.lpk` enthält `project.pp`/`projectdefs.pas`,
daneben liegen `ideutilspkg.lpk`, `ideconfig.lpk`, `idedebugger.lpk`,
`idepackager.lpk`. Ein Paket, das von diesen abhängt und beim IDE-Bau mit
`lazbuild --build-ide=` mitgebaut wird, sieht dieselben Einheiten — damit
entfällt das Raten über Pfad und Platte, und die Werkzeuge arbeiten auf genau
den Objekten, mit denen auch der Nutzer arbeitet.

## Zielbild "keine Fallstricke"

1. **Der IDE-Puffer ist die Wahrheit.** Adressiert wird die Einheit (Name oder
   Pfad, beides erlaubt, Auflösung nennt `resolved`), gelesen/gearbeitet wird im
   Puffer; die Platte kommt nur ins Spiel, wenn explizit gespeichert wird.
2. **Nirgends ein stiller Speicher.** `DoSaveAll` fliegt aus dem Schreibpfad
   raus; eine Änderung bleibt unsaved im Editor (dirty-Merkung und Undo bleiben
   richtig), und die Antwort sagt das.
3. **Speichern ist ein eigener, nicht-modaler Schritt:** `save_file`,
   `save_all` (mit Vorprüfung: virtuelles Projekt → ablehnen und `save_project_as`
   nennen), `save_project_as(dir, name)` über `SetProjectInfoFile` +
   `SaveBufferAs` + `WriteProject`.
4. **CodeTools sehend machen:** `FPCSourceDirectory` auf
   `/home/muckl/src/fpc_3_2_2` stellen, damit Einheiten wie `ObjPas`/`System`
   auflösbar sind und `find_definition`/`rename_symbol` semantisch arbeiten.
5. **Nachweis auf einem selbst gebauten, nie gespeicherten Projekt** — suchen,
   lesen, ändern, umbenennen, ohne ein einziges Mal zu speichern.
