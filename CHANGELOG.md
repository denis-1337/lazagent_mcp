# Changelog — lazagent_mcp

Die Nummern folgen dem Paket in `lazagent_mcp.lpk`. Jeder Stand ist auf diesem
Rechner geprueft (Lazarus 4.8.0, FPC 3.2.2, Linux x86_64); Messungen und
Beweisschritte stehen in `PROGRESS.md`, geprüfte Grenzen in `LIMITATIONS.md`.

## 0.2 — 2026-11-16

### Debugger ueber MCP

* Neue Einheit `src/ide/lm.dbg.pas`: redet mit `DebugBossManager` /
  `TBaseDebugManager` der IDE (Ersatzzweig, wenn die IDE-internen Einheiten
  fehlen).
* Neue und geaenderte Werkzeuge: `debugger_state` (inklusive
  `allowed_commands`, `execution_point_file`/`-line`, `last_action_note`),
  `debugger_frames`, `debugger_select_frame`, `debugger_locals`,
  `debugger_evaluate`, `debugger_values`, `debugger_set`, `debugger_threads`,
  `debugger_registers`, `debugger_events`, `debugger_console`,
  `debug_console_input`, `debug_breakpoint` (set/list/remove/enable/disable/
  condition auf der **lebenden** Liste), `debug_run`, `debug_run_to_cursor`,
  `debug_step_to_cursor`, `debug_pause`, `debug_step_over`, `debug_step_into`,
  `debug_step_out`, `debug_stop`, `debug_detach`, `debug_attach`,
  `debugger_processes`.
* Der Start uebergibt die IDE-Aktion jetzt aus einem `TDeferredCmdThread`
  (`TLMIdeApi.StartCommandDeferred`) — synchron fuhr sich die IDE fest.
* Neue Pruefung vor dem Start: `DbgBlockingQuestion` erkennt das Debug-Info-Format,
  das der Debugger der IDE verlangt, und nennt den Weg
  (`project_options` → `{"debug_info_type": "dwarf3"}`). Ohne sie bricht die IDE
  den Start still ab und legt ein Fragefenster hin (`ide/main.pp:7360`,
  `ide/main.pp:7723`).
* `project_options` kann Debug-Info jetzt lesen und setzen: `debug_info_type`
  (`auto`, `stabs`, `dwarf2`, `dwarf2_set`, `dwarf3`) und `external_debug_info`.
* Laeuft bis zur richtigen Zeile: `TLMIdeApi.EditorPlaceCaret` setzt den Caret in
  der offenen Datei und macht sie zur angesprochenen — die IDE laeuft bis zu
  ihrer Caret-Zeile, und ein Werkzeuganruf brachte den Caret bisher nicht hin.

### Gliederung einer Quelle

* `code_outline`: Kopf, Abschnitte, uses-Namen, Typen, Routinen und globale
  Groessen einer Datei mit Zeilennummern — durch die IDE gelesen, ein
  ungepeicherter Editor zaehlt als der Stand, auf dem gearbeitet wird.
* Die Gliederung selbst liegt in der Kern-Einheit: `PascalOutline` in
  `src/core/lm.textscan.pas`, damit sie ohne IDE pruefbar ist. Drei neue
  Faelle in `tests/test_mcp.lpr` (insgesamt 70) halten Kommentare,
  Zeichenketten, mehrzeilige uses-Klauseln, globale `var`/`const`-Bloecke und
  die Unterscheidung von Erklaerung und Koerper fest.
* Begrenzung ausgedrueckt, nicht versteckt: keine Memberschaft einer Klasse,
  keine Aufloesung von Units; der Antworttext nennt das und verweist auf
  `find_definition`.

### Fenster der IDE

* `ide_windows` zeigt, was die IDE auf dem Schirm hat, inklusive der Fragen, die
  auf eine Antwort warten; `ide_close_window` beantwortet oder schliesst eine
  Nummer (mit `confirm`, das Hauptfenster bleibt unangetastet). Damit ist der
  alte Arbeitsaround "Dialog von Hand wegdruecken" agentenseitig erledigt.

### Arbeiten ohne Fallstricke bei ungespeicherten Dateien

* Kein implizites Speichern mehr: die Editoren-Werkzeuge benutzen
  `LazarusIDE.DoSaveEditorFile` statt `DoSaveAll`; geschrieben wird, wenn der
  Aufrufer `save_file`/`save_all` sagt.
* `save_project_as` macht ein nie gespeichertes Projekt echt, ohne Rueckfrage
  (Einheiten auf Platte, `CodeToolBoss.LoadFile` + `ui.Source`, `WriteProject`).
* Neue Ablehnungsmuster statt Dialogen: `VirtualProjectWorkNote` /
  `UnsavableWorkNote` in `save_all`, `close_project`, `open_project`,
  `add_search_path`, `project_add_file`, `build_project`.
* Mehrdeutige Tragenamen bei `find_usages`/`rename_symbol`: die Antwort nennt
  `ambiguous_files[]` und verlangt `unit_file` mit vollem Pfad, statt zu raten.
* Puffer-Sicht in den Platten-Werkzeugen: `read_file view="buffer"`,
  `edit_file base=buffer|disk`, `write_file force=true`, `stale_editors[]`.

### Bau und Nachweis

* `check_sources.sh` (laeuft vor `compile_mcp.sh` und `run_tests.sh`) prueft
  fuünf wiederkehrende Fehlermuster (u. a. `Exit(Result)` ohne Zuweisung,
  `Spec[i]` ueber das Ende hinaus, Freigabe vor Benutzung).
* `compile_mcp.sh` beweist beide Bauweisen: mit und ohne die IDE-internen
  Einheiten (`-dLM_HAS_IDEPROJECT`).
* Suchpfade im `.lpk` als Makros (`$(LazarusDir)/ide/packages/…`) — dasselbe
  Paket baut auf einer anderen Installation ohne Handarbeit.
* Tests: 67 fpcunit-Faelle, alle gruen.

## 0.1 — 2026-11-13/14

* Erster Stand des Pakets: MCP-Dienst (Streamable HTTP, `POST /mcp`, Port 4571)
  im IDE-Prozess, 44 Werkzeuge — Platte und Programme, IDE-Projekt/Editoren/Bau,
  Debugger-Kommandos, CodeTools (Fundstellen, Hover, Umbenennen), Bauweisen,
  Compilerschalter, IDE-Kommandos aus einer Allowlist; Optionen-Seite
  (`Werkzeuge ▸ Einstellungen ▸ Umgebung ▸ lazagent_mcp`).
* Kern-Einheiten aus `/home/muckl/lazarus_agent` uebernommen (`la.*` → `lm.*`).
* Beweis der Installation in ein echtes IDE-Profil (`install_ide.sh`,
  `uninstall_ide.sh`), Rueckweg dokumentiert.
