# Werkzeuge von lazagent_mcp

64 Werkzeuge. Die Zahl nennt der IDE-Log ('lm.controller: 64 tools are
registered'); ein blosses `grep -c` auf das Wort name in der tools/list-Antwort
zaehlt auch Schema-Felder und ergibt 66 - nicht benutzen. Alle Antworten sind Text; gibt ein Werkzeug ein JSON-Objekt
zurück, liegt es zusätzlich als `structuredContent` in der Antwort. Ein Fehler
des Werkzeugs kommt als MCP-Ergebnis mit `isError: true` und einem lesbaren
Satz in `content[0].text` — nie als JSON-RPC-Fehler.

Pflicht-Parameter sind markiert. `Pfad` und `Schreibpfad` unterscheiden sich in
der Pruefung: ein Schreibpfad fuehrt fehlende Verzeichnisse an, ein Lesepfad
wirft, wenn es das Verzeichnis nicht gibt. `~` am Anfang eines Pfades steht fuer
das Home-Verzeichnis.

Ist in den Optionen **Read-only** angekreuzt, werfen alle schreibenden Werkzeuge
`refused: the server runs in read-only mode (Tools > Options > Environment >
lazagent_mcp)`. Geprueft wird das **zentral** in `TLMToolRegistry.ExecuteTool`
(`src/core/lm.tools.pas`), nicht in den einzelnen Werkzeugen: ein Werkzeug
meldet mit `Writing`, ob es für Dateien, Projekt, Bau oder die
Ablaufsteuerung aendert (Default: ja), und nur lesende setzen `Writing := False`
in ihrem Erbauer. Werkzeuge, deren Wirkung von der Aktion abhaengt
(`build_modes`, `project_options`, `debug_breakpoint`), entscheiden pro Aufruf
mit `WritesFor`. Messung 2026-11-14: vorher hatten nur vier IDE-Werkzeuge eine
eigene Pruefung, und `write_file` schrieb trotz Read-only.

---

## Dateien und Programm auf der Platte

| Werkzeug | Parameter | was es tut |
|---|---|---|
| `read_file` | `path` (Pfad, **pflicht**), `offset` (Zahl), `limit` (Zahl), `view` (Text) | Textdatei lesen, Zeilen mit `ZEILE|` vorangestellt; `offset`/`limit` spaeten grosse Dateien; `view="buffer"` liest den Text, den die IDE fuer die Datei traegt (danach benennt die Antwort die Quelle) |
| `write_file` | `path` (Schreibpfad, **pflicht**), `content` (Text, **pflicht**), `force` (Schalter) | Datei ganz neu schreiben. Geht die Datei offen im IDE-Editor, schreibt die IDE (Undo und "geaendert"-Merkung bleiben richtig). Haelt der Editor eigene ungespeicherte Arbeit oder fehlt die Plattendatei ganz, kommt zuerst `refused:` - mit `force=true` wird geschrieben | 
| `edit_file` | `path` (Schreibpfad, **pflicht**), `oldText` (Text, **pflicht**), `newText` (Text, **pflicht**), `base` (Text) | Genau-Ersetzung; `oldText` muss genau einmal vorkommen, sonst Fehler mit Fundstellen. Weicht der IDE-Text von der Platte ab, will `base` wissen: `buffer` (Editorfassung) oder `disk` (Plattenfassung); ohne Angabe fragt die Antwort nach, statt zu raten |
| `list_dir` | `path` (Pfad, **pflicht**) | Verzeichnisinhalt, Verzeichnisse enden mit `/` |
| `search_files` | `path` (Pfad, **pflicht**), `pattern` (Text, **pflicht**), `fileGlob` (Text), `maxOpens` (Zahl), `timeBudgetMs` (Zahl) | reguläres Suchen ueber Dateien, rekursiv; Zeit- und Oeffnungsbudget |
| `run_program` | `command` (Text, **pflicht**), `args` (Textliste), `cwd` (Schreibpfad), `timeoutSec` (Zahl) | Programm mit Argumentliste starten (keine Shell); stoppt die ganze Prozessgruppe bei Ablauf |

## IDE: Projekt, Editoren, Bau

| Werkzeug | Parameter | was es tut |
|---|---|---|
| `project_info` | — | aktives Projekt: Name, Datei, Einheiten (mit Haupt-unit-Kennung, `resolved` = die Datei, die dieser Name hier wirklich meint, `in_ide_buffer_only` = Quelle nur im IDE-Text, `exists` auf dem aufgeloesten Pfad), Suchpfade, Executable; bei einem nie gespeicherten Projekt erklaert `data_note` die Lage, unloesbare Eintraege stehen in `units_not_found` |
| `editor_list` | — | alle offenen Editor-Reiter: Index, Dateiname, geaendert |
| `editor_read` | `filename` (Pfad), `index` (Zahl) | Text **im Editor** (inkl. ungespeicherter Aenderungen) |
| `editor_write` | `filename` (Schreibpfad, **pflicht**), `text` (Text, **pflicht**), `save` (Schalter) | Editor ganz ersetzen, Undo bleibt erhalten; `save: true` schreibt auch auf die Platte |
| `editor_edit` | `filename` (Schreibpfad, **pflicht**), `old_text` (Text, **pflicht**), `new_text` (Text, **pflicht**), `replace_all` (Schalter), `save` (Schalter) | Ersetzung im offenen Editor |
| `open_file` | `filename` (Pfad, **pflicht**), `line` (Zahl) | Datei im Editor oeffnen (und bei Bedarf zum Projekt fuegen). Ein nie gespeichertes Projekt lehnt den Projekt-Eintrag ab - das Werkzeug versucht es ohne und meldet beides. Nachher wird nachgemessen: die Antwort nennt den Namen, unter dem die IDE den Editor fuehrt (`opened: … (asked as: …)`) |
| `editor_close` | `file` (Text, **pflicht**) | Editor schliessen. Antwort `{"call":"DoCloseEditorFile","modal_result":1,"meaning":"mrOk: the IDE carried out the call"}`; `modal_result: 2` heisst `mrCancel` — fast immer fragt die IDE modal rueck, was ein Agent nicht beantworten kann |
| `editor_revert` | `file` (Text, **pflicht**), `confirm` (Schalter, **pflicht**) | ungespeicherte Aenderungen wegwerfen und von der Platte neu laden |
| `open_identifier` | `file` (Text, **pflicht**), `identifier` (Text, **pflicht**) | Datei oeffnen und zu einem Bezeichner springen (`DoOpenFileAndJumpToIdentifier`) |
| `find_definition` | `filename` (Pfad, **pflicht**), `line` (Zahl, **pflicht**), `column` (Zahl, **pflicht**), `identifier` (Text) | Fundstelle der **Deklaration** ueber die IDE-CodeTools. Findet CodeTools die Unit nicht (fehlende FPC-Quellen), kommt eine Textsuche ueber die Projektdateien: die Antwort nennt dann den Grund von CodeTools und die Zeilen, die den Bezeichnermuster nach enthalten — unbestaetigt |
| `save_all` | — | alle geaenderten Editoren auf die Platte (lehnt ein nie gespeichertes Projekt ab)
| `save_file` | `filename` (Pfad, **pflicht**) | genau diese eine Datei speichern, kein anderer Editor wird angefasst
| `save_project_as` | `dir` (Pfad, **pflicht**), `base` (Text, **pflicht**), `confirm` (Schalter, **pflicht**) | macht aus einem nie gespeicherten Projekt ein echtes Projekt unter `dir/base.lpi` — ohne jeden Dialog |
| `open_project` | `filename` (Pfad, **pflicht**), `discard_unsaved` (Schalter) | `.lpi` oeffnen (ersetzt das aktuelle Projekt). Hat das offene Projekt selbst keine Datei auf der Platte (der Standardfall nach einem IDE-Start ohne Projekt), verweigert der Aufruf: sonst wuerde die IDE nach einem Ziel fragen. Mit `discard_unsaved: true` gibt das Paket dieses leere Projekt auf — kein Dialog, und der Lauf oeffnet sein eigenes Projekt |
| `close_project` | `discard_unsaved` (Schalter) | aktuelles Projekt schliessen (speichert vorher). Ein Projekt ohne Datei auf der Platte wird verweigert, weil die IDE sonst einen Speicherdialog zeigt; `discard_unsaved: true` schliesst es antwortend ('project closed'), denn es gibt nichts zu speichern |
| `project_add_file` | `filename` (Pfad, **pflicht**), `add_to_uses` (Schalter) | bestehende Datei zum Projekt fuegen |
| `project_remove_file` | `filename` (Pfad, **pflicht**) | Datei aus dem Projekt nehmen (loescht sie nicht von der Platte) |
| `add_search_path` | `path` (Pfad, **pflicht**) | Unit-Suchpfad zu den Compilerschaltern fuegen und merken |
| `clear_build_messages` | — | Meldungsfenster der IDE leeren |
| `build_project` | `build_all` (Schalter), `wait_ms` (Zahl) | Bau in der IDE (Vollbau mit `build_all`), wartet hochstens `wait_ms` (Vorgabe 20 000, hochstens 55 000). Antwort: `job_id`, `elapsed_ms`, `running`, `finished`, `success`, `error_count`, `warning_count`, `status` (`running`/`finished`) und `build_result` (`ok`/`build failed`). Steht die IDE wegen einer modalen Rueckfrage still, nennt die Antwort `modal_dialog` (Fenstertitel) und `modal_note` |
| `build_status` | — | `last_job` (letzter eigener Bau: lief/fertig/erfolg/Fehler-/Warnungszaehler, `elapsed_ms`, `build_result`) und `ide_building` (baut die IDE gerade, auch von Hand ausgelöst); bei einer modalen Rueckfrage der IDE zusaetzlich `modal_dialog` und `modal_note` |
| `build_messages` | `action` (Text), `all` (Schalter) | Meldungsfenster der IDE: `messages[]` mit `view`, `file`, `line`, `column`, `message`, dazu `error_count`, `warning_count`; `action: clear` leert |

## Debugger

Der Debugger wird von der IDE selbst gesteuert — die Werkzeuge rufen dieselben
Stellen auf, die auch die IDE-Fenster benutzen (`DebugBossManager`,
`TBaseDebugManager`). Deshalb gilt: was die IDE anzeigt, zeigen die Werkzeuge;
was die IDE nicht holt, holen sie auch nicht.

Zwei Dinge sind bei der Startphase wichtig und in den Antworten nachgemessen:

* **Startuebergabe.** `debug_run` uebergibt den Start in den IDE-Hauptthread und
  kommt sofort zurueck — synchron wuerde es sich festfahren (der Start braucht
  den freien Hauptthread). `debugger_state` sagt, was daraus wurde
  (`running`, `paused`), und `last_action_note` nennt den erledigten Befehl.
* **Debug-Info-Format.** Der interne Dwarf-Debugger dieser IDE kann nur DWARF
  lesen. Steht das Projekt auf etwas anderem (die Projektvorlage liefert `auto`),
  bricht die IDE den Start still ab und legt ein Fragefenster hin. `debug_run`
  prueft das vorher und antwortet mit dem Weg: `project_options` mit
  `{"action": "set", "options": {"debug_info_type": "dwarf3"}, "confirm": true}`
  (oder `dwarf2_set`), dann erneut starten.

| Werkzeug | Parameter | was es tut |
|---|---|---|
| `debugger_state` | — | `state` (`none`, `starting`, `running`, `paused`, `stopped`, …), `allowed_commands[]` (was der Debugger gerade annimmt), `debugger_backend`, `execution_point_file`/`execution_point_line` (wo das Programm steht), `last_action_note` und ein `note`, der erklaert, warum es z. B. keinen Callstack gibt |
| `debug_state` | — | derselbe Zustand als kurzer Text |
| `debug_breakpoint` | `action` (Text, **pflicht**), `filename` (Pfad), `line` (Zahl), `condition` (Text) | `set`, `list`, `remove`, `enable`, `disable`, `condition` — alles auf der **lebenden** Haltepunktliste der IDE (`source: "the live breakpoint list of the running IDE"`), nicht auf der gespeicherten Session. Antwort nennt die Zeile und wann sie greift: `enabled: false` (die IDE merkt sich Haltepunkte so), und beim Setzen waehrend des Laufs: der naechste Lauf, der die Zeile trifft, haelt. Eine Datei, die das offene Projekt gar nicht baut, wird **gesagt** statt still hingenommen: `breakpoint at … set, but: the open project does not build this file at all, so the debugger will not stop in it. What the project carries: project1.lpr, unit1.pas.` — das ist der haeufigste Grund fuer einen Lauf, der nie haelt |
| `debug_run` | — | Start mit Debugger (UEbergabe an den Hauptthread, s. oben); prueft vorher das Debug-Info-Format |
| `debug_run_to_cursor` | `filename` (Text, **pflicht**), `line` (Zahl, **pflicht**) | laeuft bis zu der Zeile, die in der IDE unter dem Cursor steht; die Werkzeuge setzen den Cursor zuerst (in der offenen Datei) und machen die Datei zur angesprochenen — sonst gilt ein alter Cursor aus einer frueheren Betrachtung |
| `debug_step_to_cursor` | `filename` (Text, **pflicht**), `line` (Zahl, **pflicht**) | schrittweises Laufen bis zu dieser Zeile, dasselbe Cursor-Verhalten |
| `debug_pause` | — | laufendes Programm anhalten |
| `debug_step_over` / `debug_step_into` / `debug_step_out` | — | eine Zeile ueberschreiten / in die aufgerufene Funktion / aus der aktuellen heraus |
| `debug_stop` | — | Programm beenden (der Debugger laesst es nicht weiterlaufen) |
| `debug_detach` | — | der Debugger laesst das Programm los, das Programm laeuft weiter; ein danach noch laufendes Programm muss per Pid beendet werden |
| `debug_attach` | `pid` (Text, **pflicht**) | Debugger haengt sich an eine laufende Pid; die IDE laesst das nur in einem bereiten Zustand zu. Der Debugger meldet die UEbernahme nicht zurueck — pruefen mit `debugger_state` und `debugger_threads`, siehe `LIMITATIONS.md` Punkt 20 |
| `debugger_processes` | `max_items` (Zahl) | Programme, an die der Debugger sich haengen koennte; nennt der Debugger keine, hilft die Liste aus `/proc`, und die Antwort sagt, woher sie kommt |
| `debugger_frames` | — | Callstack des angehaltenen Programms: `frames[]` mit `index`, `is_current`, `function` (inklusive Argumentwerte, z. B. `AddUp(1, 10, '')`), `file`, `line`, dazu `frame_count`. Direkt nach einem Halt kann die IDE ihren Callstack noch holen — dann sagt die Antwort das und ein zweiter Blick bringt ihn |
| `debugger_select_frame` | `index` (Zahl, **pflicht**) | Rahmen waehlen, ueber den Ausdrueke und lokale Variable danach reden; nachgemessen: `is_current` wandert |
| `debugger_locals` | `thread_id` (Zahl), `stack_frame` (Zahl) | was die IDE fuer diesen Rahmen an Werten hat: `locals[]` mit `name`/`value` (eigene Variable **und** die Argumente des Rahmens, z. B. `a=1`, `b=10`, `sum=11`), dazu `type` (der Typ, den der Debugger kennt), `reported_by_debugger: error` bei einer Zeile, die der Debugger selbst ablehnt, `thread_id`, `stack_frame` und ein `note`. Warnung in der Antwort: Werte, die das Programm noch nicht geschrieben hat, sind Rohe Speicherinhalte (am Funktionsanfang gemessen: `sum 2.39014344996191E-315`). Leere Liste erklaert, warum (kein Rahmen, IDE hat noch nicht gefragt) |
| `debugger_evaluate` | `expression` (Text) **oder** `expressions` (Liste von Texten) | Ausdrucke im Kontext des angehaltenen Programms fragen (z. B. `sum`, `Application.Title`, `a+b`). Zweistufig: die IDE antwortet im eigenen Tempo, die Werte stehen kurz darauf bei `debugger_values`. Mehrere Ausdruecke werden einzeln abgefragt (der Debugger beantwortet immer nur eine auf einmal, LIMITATIONS Punkt 34), also 1,2 s je Ausdruck einplanen. Ein leerer `expression`/`expressions`-Wert wird mit `say what to work out: …` abgewiesen |
| `debugger_values` | — | die Antworten des Debuggers: `values[]` mit `at`, `ok` (`yes`/`no`), `asked` (der Ausdruck, den die Antwort beantwortet), `run` (Nummer des Programmstarts — ein zweiter `debug_run` erhoehlt sie), `type` (`LongInt`, `ANSISTRING`, `TForm1`, …) und `text`; die Fehlermeldung des Debuggers steht unveraendert in `text` (z. B. `Identifier not found: "ParamCount" at start of expression`). Wenn der Debugger leere Meldungen geschickt hat, nennt die Antwort oben auch `skipped_empty_answers` |
| `debugger_set` | `expression` (Text, **pflicht**), `value` (Text, **pflicht**) | Wert im angehaltenen Programm aendern (nachgemessen: `sum` auf `42` setzen, danach liefert `debugger_evaluate` `42`) |
| `debugger_threads` | — | `threads[]` mit `thread_id`, `os_thread_id`, `number`, `name`, `state` (`running`, `paused`, `suspended`, `unknown`), `top_function`/`top_file`/`top_line`, `current` |
| `debugger_registers` | `thread_id`, `stack_frame`, `format` | Registerwerte des haltenden Programms, geholt beim Debugger der IDE; ohne die Angaben jeder Faden (hochstens vier) und der aeusserste Rahmen. `format` (default, hex, binary, octal, decimal, raw) bietet der Debugger kaum an — dazu kommen `other_forms` mit Hex und Binary, vom Paket gerechnet — siehe `LIMITATIONS.md` Punkt 18 |
| `debugger_events` | — | die Zustandsuebergaenge seit IDE-Start als Zeilen (`05:26:19 running -> paused`), weil die Werkzeuge sich bei IDE-Start beim Debugger anmelden. Ein Lauf laesst sich so nachvollziehen, ohne ihn zu blockieren |
| `debugger_console` | `max_chars` (Zahl) | Text aus der Konsole, die der Debugger dem Programm gegeben hat. Ohne Konsole erklaert die Antwort den Grund (der interne Dwarf-Debugger dieser IDE bringt keine mit) und nennt `run_program` als Weg |
| `debug_console_input` | `text` (Text, **pflicht**) | Text in die Programm-Konsole tippen; ohne Konsole wird nicht getippt, sondern erklaert |

## Fenster der IDE

Eine Frage, die die IDE auf den Schirm legt und die niemand beantwortet, haelt
die IDE fest — davon hat schon manche Werkzeugantwort berichtet. Diese beiden
Werkzeuge machen die Fenster sichtbar und beseitigbar.

| Werkzeug | Parameter | was es tut |
|---|---|---|
| `ide_windows` | — | `window_count` und `windows[]` mit `index`, `title`, `class`, `visible` und `kind` (`the main window of the IDE`, `a question that waits for an answer`, `a window of the IDE`); der `note` zaehlt die wartenden |
| `ide_close_window` | `index` (Zahl, **pflicht**), `confirm` (Schalter, **pflicht**), `answer` (Text) | nimmt das Fenster mit diesem index vom Schirm: eine wartende Frage wird mit `answer` beantwortet (Vorgabe `cancel`, auch `ok`, `yes`, `no`), ein gewoehnliches Fenster wird geschlossen. Das Hauptfenster der IDE bleibt unangetastet — damit gingen die IDE und der Dienst mit. Nachgemessen: ein Assembler-Fenster (index 6) verschwindet, `window_count` faellt von 11 auf 10 |

## CodeTools (Fundstellen, Hover, Umbenennen)

Diese vier arbeiten auf Quelltext-Dateien, nicht auf IDE-Editoren. Die
Absuchmenge ist das aktuelle Projekt plus die offenen Editoren; sie laeuft in
der IDE, weil die IDE-Seite der CodeTools (Puffer, Projektgraph) dort haengt.

| Werkzeug | Parameter | was es tut |
|---|---|---|
| `code_outline` | `filename` (Text, **pflicht**), `max_items` (Zahl) | Gliederung einer Datei: Kopf, Abschnitte, uses-Namen, Typen, Routinen, globale Groessen und die members einer Klasse — je Eintrag `kind`, `name`, `line`, `scope` (bei members der Klassenname), `detail` (bei members die Sichtbarkeit: `private field`, `public function`, `strict private field`, `property`, `default` weil keine Sichtbarkeitszeile vorausging); Mustertext statt CodeTools-Gliederung, die Antwort sagt das, `counts` zaehlt `members` mit |
| `find_usages` | `unit_file` (Text, **pflicht**), `line` (Zahl, **pflicht**), `column` (Zahl, **pflicht**), `include_implementations` (Schalter) | jede Fundstelle des Bezeichners: `identifier`, `count`, `usages[]` mit `file`, `line`, `column`, `text` (`FindReferencesInFiles`). CodeTools findet in einer IDE ohne vollstaendige FPC-Quellen die Units nicht — dann kommen zusaetzlich `text_match_count` und `text_matches[]` (Wort-fuer-Wort-Funde aus einer bloßen Durchsuchung der Projektdateien) und ein `note`, der beides einordnet. Ohne den Bezeichner auf der genannten Position kommt `no identifier at <datei>:<zeile>:<spalte>`. **Ungespeicherte Daten sind mitgedacht**: `files_searched` (readbar durchsuchte Traeger), `unsaved_buffer_files[]` (durchsucht im IDE-Puffer, weil keine Plattendatei da ist), `text_matches_from_unsaved_buffers`, `unreadable_project_files[]` (Projekt-Eintrag, der weder auf der Platte noch im Editor zu finden ist — er wurde **nicht** durchsucht) und `data_note`, der das erklaert |
| `hover_info` | `unit_file` (Text, **pflicht**), `line` (Zahl, **pflicht**), `column` (Zahl, **pflicht**) | was die IDE als Hint zeigt (`FindSmartHint`), z. B. `var aValue: Integer`; die Spalte muss auf den Bezeichner zeigen. Reicht CodeTools nicht, antwortet das Werkzeug `{"declarations":["datei:zeile: text", …],"verified":false,"note":…}` — Deklarationsmuster nach, unbestaetigt. Die Position darf auch eine Quelle nennen, die nur im IDE-Puffer liegt (nie gespeichert, keine Plattendatei) |
| `rename_symbol` | `unit_file` (Text, **pflicht**), `line` (Zahl, **pflicht**), `column` (Zahl, **pflicht**), `old_name` (Text, **pflicht**), `new_name` (Text, **pflicht**), `confirm` (Schalter, **pflicht**) | Umbenennen ueber die CodeTools. Antwort: `renamed_count`, `method` (`codetools` nur wenn die Dateien auf der Platte wirklich den neuen Namen tragen, sonst `text_positions`), `files_written[]`, `editors_reloaded` und — falls die IDE Puffer mit eigenen ungespeicherten Aenderungen haelt — `stale_editors[]` mit `stale_note`. Vorher unbeschreibte IDE-Puffer werden nach dem Schreiben neu geladen, damit die IDE nicht beim naechsten Bau rueckfragt. `complete: false` plus `remaining[]` und `missed_note` meldet jede Stelle, an der der alte Name stehen geblieben ist — ein stiller Teilumbruch ist damit ausgeschlossen. Quellen ohne Plattendatei koennen **nicht** auf der Platte umbenannt werden: sie stehen in `unsaved_buffer_files[]` mit `data_note` (Projekt speichern oder `editor_edit` benutzen), und `complete`/`remaining` zaehlen sie ehrlich. Ohne `confirm: true` tut sie nichts; Read-only lehnt ab |

Zeile und Spalte sind 1-basiert; die Spalte zeigt auf den Bezeichner.

## Projekt-, Bau- und Editorkommandos

| Werkzeug | Parameter | was es tut |
|---|---|---|
| `build_modes` | `action` (Text), `mode` (Text), `confirm` (Schalter) | Bauweisen des Projekts aufzaehlen (`list`) oder die aktive setzen (`set` + `mode`) |
| `project_options` | `action` (Text), `options` (Objekt), `confirm` (Schalter) | Compilerschalter der aktiven Bauweise lesen (`get`) oder setzen (`set`). Erlaubt: `target_filename`, `custom_options`, `unit_output_dir`, `unit_search_paths`, `include_paths`, `src_paths`, `compiler_path`, `target_cpu`, `target_os`, `optimization_level`, `generate_debug_info`, `range_checks`, `io_checks`, `overflow_checks`, `stack_checks`. Die Aenderung wirkt in der IDE-Sitzung; die `.lpi` wird nicht geschrieben |
| `build_file` | `file` (Text) | einzelne Datei bauen (`Build ▸ Build File`); leeres `file` = die aktive Datei |
| `run_without_debugger` | `file` (Text) | gebautes Programm ohne Debugger laufen lassen (`DoRunFile`). In der Messung bricht `DoRunFile` mit `mrCancel` ab (die IDE kann das Laufkommando `$MakeExe($(EdFile))` nicht ersetzen), deshalb faellt das Werkzeug auf das IDE-Kommando `ecRunWithoutDebugging` zurueck und meldet das offen: `modal_result`, `fallback_command`, `fallback_executed`, `note`. Das Startknopf-Kommando laufen laesst das Bauziel des **offenen Projekts**, nicht die genannte Datei, und seine Ausgabe sieht niemand — fuer Programm Ausgabe bitte `run_program` benutzen |
| `ide_command` | `name` (Text, **pflicht**) | ein IDE-Kommando aus der **erlaubten Liste** ausloesen. Antwort: `name`, `command` (Kategorie-Name der IDE), `found_by` (`command_id`), `enabled`, `executed`; ist das Kommando ausgegraut, kommt `note: "the IDE has the command disabled right now (it is greyed out)"` und es wird **nichts** ausgefuehrt |

Erlaubte Kommandonamen (`ide_command`): `ecBuild`, `ecCleanUpAndBuild`,
`ecRun`, `ecRunWithDebugging`,
`ecRunWithoutDebugging`, `ecPause`, `ecStepInto`, `ecStepOver`, `ecStepOut`,
`ecStepToCursor`, `ecRunToCursor`, `ecStopProgram`, `ecToggleBreakPoint`,
`ecToggleBreakPointEnabled`, `ecSave`, `ecSaveAll`, `ecSaveProject`,
`ecFindDeclaration`, `ecFindIdentifierRefs`, `ecFindBlockStart`,
`ecFindBlockOtherEnd`, `ecGotoLineNumber`, `ecViewUnitInfo`,
`ecViewUnitDependencies`, `ecViewJumpHistory`, `ecNextEditor`. Zerstoerisches
(`ecCleanDirectory`) und reiner Editor-Kram (Formatieren, Einruecken) sind
nicht drin; die Liste steht in `src/ide/lm.tools.proj.pas` bei
`ALLOWED_COMMANDS`. `ecBuildFile` und `ecRunFile` sind bewusst nicht drin: sie
haben in der Tastenbelegung keine Kennung, ihr Name ist nur im IDE-Quelltext.
Die Liste steht als Paar (Name, Zahl-Kennung) im Quelltext, gesucht wird ueber
`IDECommandList.FindIDECommand(<Kennung>)` — `FindCommandByName` findet nur den
uebersetzten Namen der IDE ("Alles speichern") und haette je nach
IDE-Sprache andere Treffer.

---

## Beispiele

Bau anstossen und nachfragen:

```json
{"method":"tools/call","params":{"name":"build_project","arguments":{"build_all":false,"wait_ms":15000}}}
{"method":"tools/call","params":{"name":"build_status","arguments":{}}}
{"method":"tools/call","params":{"name":"build_messages","arguments":{"all":true}}}
```

Fundstelle und Umbenennen:

```json
{"method":"tools/call","params":{"name":"find_usages","arguments":{"unit_file":"/tmp/ctfix/a.pas","line":5,"column":10}}}
{"method":"tools/call","params":{"name":"rename_symbol","arguments":{"unit_file":"/tmp/ctfix/a.pas","line":5,"column":10,"old_name":"FooBar","new_name":"FooBaz","confirm":true}}}
```

Editorpfad statt Platte: erst `editor_edit` (oder `edit_file`/`write_file`, die
bei einer offenen Datei ueber den Editor gehen), dann `save_file` fuer genau die
Datei, die gebaut werden soll — so bleibt die Undo-Kette in der IDE heil, und das
"geaendert"-Zeichen stimmt.

---

## Was im laufenden IDE-Betrieb zu beachten ist

Alle Messungen dazu stehen in `LIMITATIONS.md`; die wichtigsten Punkte:

- Sitzungskennung im **Antwortkopf** (`Mcp-Session-Id`); ohne sie im Request
  antwortet der Server mit einem JSON-RPC-Fehler.
- Die IDE fragt modal rueck, wenn eine offene Datei auf der Platte geändert
  wurde. Genau das tun unsere eigenen Schreib-Werkzeuge — deshalb laden sie die
  IDE-Puffer nach dem Schreiben neu (`edit_file`, `write_file`, `rename_symbol`).
  Haelt die IDE eigene ungespeicherte Aenderungen, bleibt der Puffer stehen und
  `stale_editors` bzw. der Log sagt es.
- Ein **nie gespeichertes Projekt** (`project_info` antwortet `project_file: ""`) und
  offene Editoren ohne Plattendatei: ihre Einheiten tragen nur den relativen
  Namen, den die IDE kennt (`unit1.pas`), und der Arbeitsordner des IDE-Prozesses
  ist nicht ihr Ordner (gemessen 2026-11-14: IDE-cwd `/home/muckl`, Dateien in
  `/home/muckl/tmp`). Die Such-Werkzeuge loesen solche Namen in dieser
  Reihenfolge auf: Projektordner, Ordner einer offenen Datei mit demselben
  Tragenamen, Ordner der schon gefundenen Projektquellen, Ordner der Dateien aus
  der IDE-Sitzungsliste (volle Pfade, die die IDE sich gemerkt hat),
  Arbeitsverzeichnis der IDE — und nur was existiert, zaehlt. Funde aus dem
  letzten Schritt nennt die Antwort `found_via_ide_open_files_history[]`.
  Durchsucht wird der IDE-Puffer, nicht die Platte, wenn der Puffer
  ungespeicherte Aenderungen traegt oder die Plattendatei fehlt
  (`text_matches_from_unsaved_buffers`, `unsaved_buffer_files[]`); unloesbare
  Eintraege stehen in `unreadable_project_files[]`, statt still nichts zu
  finden. Umbenennen endet vor Quellen ohne Plattendatei
  (`unsaved_buffer_files[]`) — erst speichern (`Datei ▸ Speichern unter`),
  dann umbenennen.
- Die Platten-Werkzeuge fragen die IDE, was sie fuer dieselbe Datei traegt, ehe
  sie lesen oder schreiben (`TLMFSBufferConflict` und `TLMFSBufferText` in
  `src/core/lm.tools.fs.pas`, beantwortet von `IdeBufferConflict`/
  `IdeBufferText` in `src/ide/lm.tools.ide.pas`). Ohne diese Fragen ueberschriebe
  `write_file` die ungespeicherte Arbeit im Editor des Nutzers, und `edit_file`
  suchte `oldText` in einer Plattenfassung, die niemand mehr sieht. Deshalb:
  `write_file` mit `refused:` und dem Hinweis auf `force=true`, `save_all` oder
  `editor_revert`; `edit_file` will `base`, wenn die beiden Fassungen sich
  unterscheiden; `read_file` merkt den Unterschied an und kann mit
  `view="buffer"` die Editorfassung zeigen. Eine Quelle ohne Plattendatei ist
  damit lesbar und per Editor auch bearbeitbar - umbenennen auf der Platte bleibt
  unmoglich, bis das Projekt gespeichert ist.
- **Es wird nichts gespeichert, was der Nutzer nicht selbst anstoesst.** Die
  IDE-Pfade, die frueher still `DoSaveAll([]`) ausloesten (Schreib-Hook,
  `EditorSave`, `save_all`), gibt es nicht mehr: ein Wechseln geht in den
  offenen Editor und laesst ihn dreckig, `save_file` ist der einzige Zwang auf
  die Platte. Die Antwort nennt die Stelle, an der die Aenderung jetzt steht
  (Editorfassung, Plattenfassung, oder beides).
- Eine modale Rueckfrage laesst einen Bau oder Lauf stillstehen; `build_project`
  und `build_status` melden sie als `modal_dialog`. Ein Agent kann das Dialogfeld
  nicht beantworten. Wo eine Rueckfrage feststeht, lehnt das Werkzeug vorher ab:
  `save_file`, `save_all`, `open_project`, `close_project`, `project_add_file`,
  `project_remove_file`, `add_search_path` und `build_project` sagen bei einem
  nie gespeicherten Projekt `refused:` und verweisen auf `save_project_as`
  (`src/ide/lm.ideapi.pas`, `VirtualProjectWorkNote`/`UnsavableWorkNote`).
- Ein uebernommenes Werkzeug wird zu Ende gefuehrt, auch wenn die Antwort schon
  laeuft (`src/ide/lm.maintread.pas`): ein halbes Ergebnis ist schlimmer als
  eine spaete Antwort.
