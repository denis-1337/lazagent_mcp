# Werkzeuge von lazagent_mcp — deutscher Überblick

Deutsch. Verbindlich ist `TOOLS.md` (englisch): dort stehen Parameter, Pflichtfelder
und die genauen Rückgaben. Diese Datei ordnet die **86 Werkzeuge** in Gruppen und
sagt, wofür sie da sind. Die Gruppennamen sind dieselben wie in `TOOLS.md`.

Vorab die vier Regeln, die für alle Aufrufe gelten:

* Jede Antwort ist Text; liefert ein Werkzeug ein JSON-Objekt, ist es zusätzlich
  als `structuredContent` in der Antwort enthalten.
* Ein Werkzeug-Fehler kommt als MCP-Ergebnis mit `isError: true` und einem lesbaren
  Satz — **nie** als JSON-RPC-Fehler.
* `path` (lesen) und `write path` (schreiben) unterscheiden sich in der Prüfung:
  ein Schreibpfad legt fehlende Ordner an, ein Lesepfad meldet einen Fehler.
  Führende `~` bedeutet das Home-Verzeichnis.
* Ist **Schreibgeschützt** in den Optionen angekreuzt, verweigert die zentrale
  Stelle `TLMToolRegistry.ExecuteTool` (`src/core/lm.tools.pas`) jedes schreibende
  Werkzeug — nicht die Werkzeuge selbst. Ein Werkzeug meldet darüber mit
  `Writing`, ob es Dateien, Projekt, Bau oder Befehle ändert.

## Dateien und Programme auf der Platte (11)

`read_file` `write_file` `edit_file` `list_dir` `search_files` `delete_file`
`move_file` `copy_file` `create_directory` `project_create` `run_program`

Arbeit im Dateisystem ohne die IDE: lesen, schreiben, gezielt ersetzen (mit
Kontext, nicht zeilenweise), suchen, verschieben, Ordner anlegen. `project_create`
baut ein Projekt aus einer Vorlage (Konsole, Bibliothek, GUI; `widgetset` ist
setzbar), `run_program` startet ein Programm bis zu einer Frist und liefert
Rückgabewert und Ausgabe.

## Prozessesitzungen (5)

`process_start` `process_send` `process_read` `process_stop` `process_list`

Ein Programm bleibt zwischen den Aufrufen am Leben: starten, Eingabe senden,
Ausgabe nachlesen, stoppen, alle Sitzungen auflisten. Jede Antwort sagt, wenn
eine Frist der Grund für eine unvollständige Ausgabe war.

## IDE: Projekt, Editoren, Bau (22)

`project_info` `editor_list` `editor_read` `editor_write` `editor_edit`
`open_file` `editor_close` `editor_revert` `open_identifier` `find_definition`
`save_all` `save_file` `save_project_as` `open_project` `close_project`
`project_add_file` `project_remove_file` `add_search_path` `clear_build_messages`
`build_project` `build_status` `build_messages`

Die IDE-Arbeit, für die man sonst klickt: Projekt öffnen und schließen, Dateien
hinzufügen, in Editoren lesen und schreiben (auch ungepeicherte Puffer), speichern,
bauen und die Melder lesen — Stärke, Datei, Zeile, Spalte, und die CodeTools-Melder
stehen getrennt da.

## Debugger (27)

`debugger_state` `debug_state` `debug_breakpoint` `debug_run` `debug_run_to_cursor`
`debug_step_to_cursor` `debug_pause` `debug_step_over` `debug_step_into`
`debug_step_out` `debug_stop` `debug_detach` `debug_attach`
`debug_exception_breakpoints` `debug_breakpoint_log` `debugger_processes`
`debugger_frames` `debugger_select_frame` `debugger_locals` `debugger_evaluate`
`debugger_values` `debugger_set` `debugger_threads` `debugger_registers`
`debugger_console` `debug_console_input` `debugger_events`

Haltepunkt setzen, laufen, anhalten, schrittweise vorwärts, Stapel lesen, Frames
auswählen, lokale Variablen (mit Typ, wenn der Debugger ihn kennt), Ausdrücke
auswerten, Werte ändern, Threads und Register (auch hexadezimal), an einen
laufenden Prozess anhängen, eine Konsole lesen und beschreiben, und die
Zustandsmeldungen nachlesen. Welcher Debugger in der IDE eingestellt ist, zählt:
der Lazarus-eigene (`fpdebug`) beantwortet jede dieser Prüfungen, der GNU-Debugger
hält sich an zwei Stellen zurück (`TOOLS.md`, `LIMITATIONS.md` 0.14.0).

## Designer und fpcunit (10)

`ide_show_form` `designer_list_controls` `designer_add_control`
`designer_delete_control` `designer_select_control` `designer_set_property`
`designer_get_property` `designer_undo` `designer_redo` `run_fpcunit_project`

Formular-Designer am lebenden Objekt: Steuerelemente anlegen, auswählen,
eigenschaften setzen und zurücklesen, rückgängig und wiederherstellen — und ein
`fpcunit`-Testprojekt ausführen, mit grün/rot pro Test.

## IDE-Fenster (2)

`ide_windows` `ide_close_window`

Was auf dem Schirm steht und welche Maske eine Antwort erwartet — die einzigen
Werkzeuge, die modale IDE-Dialoge auflösen.

## CodeTools (4)

`code_outline` `find_usages` `hover_info` `rename_symbol`

Namen, Bedeutung und Fundstellen aus der Analyse-Engine der IDE, nicht aus einer
Textsuche. `rename_symbol` berichtet, welchen Weg es genommen hat.

## Projekt-, Bau- und Editorbefehle (5)

`build_modes` `project_options` `build_file` `run_without_debugger` `ide_command`

Build-Modi und Compiler-Optionen ändern, eine einzelne Datei bauen, ein Programm
ohne Debugger starten, und beliebige IDE-Befehle der Kommandoliste ausführen.

## Und sonst

Beispiele und typische Abläufe stehen in `TOOLS.md` (Abschnitt *Examples*), die
Grenzen im Betrieb in `LIMITATIONS.md` — auf Deutsch zusammengefasst in
`README.de.md`.
