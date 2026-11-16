# Changelog — lazagent_mcp

Die Nummern folgen dem Paket in `lazagent_mcp.lpk`. Jeder Stand ist auf diesem
Rechner geprueft (Lazarus 4.8.0, FPC 3.2.2, Linux x86_64); Messungen und
Beweisschritte stehen in `PROGRESS.md`, geprüfte Grenzen in `LIMITATIONS.md`.

## 0.11 — 2026-11-16

### Praxis mit einem eigenen Projekt: Auswertungen, Rahmen, Zustands texte
- Uebungsauftrag: "kleines Programm bauen und die Funktionalitaet in der Praxis
    testen". Ergebnis ist ein GUI-Projekt aus fuenf Dateien
    (`/home/muckl/mcp_praxis/lmbudget`: `lmbudget.lpr`, `lmbudget.lpi`,
    `ubudget.pas`, `umain.pas`, `umain.lfm`), gebaut ueber `build_project`
    (0 Fehler, anfaenglich zwei `DecimalSeparator`-Warnungen, ueber `edit_file`
    behoben), gehalten bei `ubudget.pas:57` durch einen Klick auf den Knopf
    `Auswerten` (`xdotool` fensterbezogen), gelesen ueber `debugger_frames`,
    `debugger_locals`, `debugger_registers`, `debugger_evaluate`,
    `debugger_values`.
- `debugger_evaluate` nimmt jetzt auch `expressions` (Liste). Die Ausdruecke
    werden einzeln abgefragt und mit 1,2 s Abstand gestellt
    (`DbgEvaluateSpread`, `TEvalSpreadThread`), weil der eingebaute Debugger nur
    eine Auswertung auf einmal beantwortet ( LIMITATIONS Punkt 34, gemessen: vier
    Fragen in einem Zug — drei Antworten verloren).
- Die Antworten bei `debugger_values` tragen den Ausdruck (`asked`) und die
    Startnummer des Programms (`run`); der Ring-puffer ist auf sechs Felder
    umgestellt, der Text bleibt zuletzt, damit ein Text mit `|` ganz bleibt. Das
    Merkblatt (`run`, `skipped_empty_answers`) steht oben an der Antwort und
    nicht mehr als letzte Zeile im `values[]`-Ring — die IDE-Pruefung zahlte die
    Merkblaetter sonst als Antworten und verlor damit drei Pruefungen.
- Ein einzelner Zugrifffehler in `debug_breakpoint` unmittelbar nach der
    IDE-Pruefung ist in `TODO.md` Punkt 23 aufgeschrieben; drei Nachbauten
    brachte ihn nicht hervor.
- `debugger_locals` nennt den Typ (`type`) und markiert Zeilen, die der Debugger
    selbst ablehnt (`reported_by_debugger: error`); die Antwort warnt, dass
    Werte, die das Programm noch nicht geschrieben hat, Rohe Speicherinhalte sind.
- `debugger_state` unterscheidet ein laufendes Programm von einem Halt: der Text
    "the program stands still …" hing bisher auch an `running`.
- `debug_run` sagt eine unmoegliche Aktion **sofort** ab, statt sie einzureihen
    und die Absage spaeter im Notizfeld zu verstecken (`CommandRefusal`,
    `src/ide/lm.ideapi.pas:1740`; gemessen nach einem IDE-Neustart, als der
    Debugger-Knopf erst nach einem Bau freigeht).
- Neue Schutzregel im Quellen-Pruefer: Regel 6 in `check_sources.sh` meldet den
    Vergleich eines Funktionsergebnisses mit dem leeren Text in einer Bedingung,
    wenn die Funktion einen `out`-Parameter hat ( LIMITATIONS Punkt 35).
- Aufgeschrieben, was in der Praxis offen bleibt: `TODO.md` Punkte 17 bis 22
    (leere Antwortzeile bei der Serienauswertung, Haltepunkt auf Code-Zeile,
    unbelegte Lokalwerte, Reihenfolge der Ausdrucks-Antworten, Debugger-Knopf nach
    Neustart, fremder Klient mit toter Sitzung).

## 0.10 — 2026-11-16

### Antwortschluessel und der Sockel, der nicht vererbt wird
- `debugger_locals` antwortet unter `locals`, `debugger_values` unter `values`
    (vorher beide unter `answers`); die Werkzeugtexte nennen die Schluessel nicht,
    `TOOLS.md` jetzt schon.
- `MarkListeningSocketCloseOnExec` in `src/core/lm.procutil.pas` setzt das
    `FD_CLOEXEC`-Brill auf genau den lauschenden MCP-Descriptor (Inode aus
    `/proc/net/tcp[6]`, Deskriptor aus `/proc/self/fd`), aufgerufen in
    `TMCPServer.Start`. Ein unter dem Debugger gestartetes Programm haelt den
    Hafen nicht mehr (`LIMITATIONS.md` Punkt 22 auf 'Behoben').
- Neuer fpcunit-Fall `TTestListeningSocket.TestListeningSocketIsMarkedOnceAndCounted`
    an einem echten fphttpserver-Sockel; dabei gefunden: `TFPHTTPServer.Active :=
    True` wird auf dem Hauptthread nicht fertig, und der Annahme-Thread steckt nach
    `Active := False` im `accept`, bis eine echte Verbindung ihn weckt.
- Zahl der Werkzeuge berichtigt: es sind 64, nicht 66. Die Zahl kommt aus dem
    IDE-Log (`lm.controller: 64 tools are registered`); ein `grep -c` auf das Wort
    name in der tools/list-Antwort zaehlt auch Schema-Felder.
- Neue Punkte in `LIMITATIONS.md`: 33 (ein Haltepunkt auf einer Zeile ohne Code
    haltet nie, und die IDE sagt nichts davon).

## 0.9 — 2026-11-16

### Das Profil uebernimmt das gebaute Binaer, und die Pruefung merkt es
- `install_ide.sh` kopiert das frisch gebaute IDE-Binary ins Profil
  (`~/.lazarus/bin/lazarus`), sonst laeuft beim naechsten Start ein altes Stueck
  ohne das neue Paket (`LIMITATIONS.md`, Punkt 31).
- `run_live_check.sh` vergleicht vor jedem Lauf die Version der laufen IDE mit
  der aus `src/ide/lm.controller.pas` und meldet die Abweichung;
  `LM_STRICT_VERSION=1` bricht mit rc 3 ab.
- Eigener Xvfb: ohne `DISPLAY` faehrt in `LM_SCRATCH_IDE`-Laufen ein eigener
  Display hoch (Punkt 32), gemessen 31 Pruefpunkte mit rc 0.
- Ein neuer fpcunit-Fall haelt das Lager und die Pruefung zusammen:
  `TestShippedExampleHoldsWhatTheIdeCheckNeeds` prueft an `examples/live_project`
  die Haltepunktzeile ausserhalb von Kommentaren, die Routine AddUp, den
  Programmkopf und die members von `notinproject.pas` (73 Faelle).

### Die Pruefung nimmt ein Projekt aus dem Lager
- `examples/live_project` (`lmcheck.lpr`, `lmcheck.lpi`, `notinproject.pas`,
  `examples/README.md`) ist jetzt die Vorlage, die `tests/live_ide_check.py`
  kopiert, statt das Projekt im Skript zu dichten. Dieselben Dateien lassen sich
  von Hand in der IDE oeffnen; die Beispiele erklaeren ihre eigenen Einzelheiten
  (DWARF-Zeile, Konsolenmerkmal, der Anlauf von 1,2 Sekunden).
- Die Klassenpruefung von `code_outline` liegt jetzt auf `notinproject.pas`, die
  absichtlich nicht zum Projekt gehoert.
- Pruefungen der IDE-Pruefung: 31 Punkte, sowohl gegen eine von Hand gestartete
  IDE als auch mit `LM_SCRATCH_IDE=1` auf eigener Ablage und eigenem Hafen
  (gemessen rc 0, 'Hilfs-IDE antwortet nach 2s auf Hafen 4599').
- Fallstrick beim Uebernehmen einer Vorlage: die Pruefung suchte die Haltepunkt-
  zeile mit dem Merker `sum := a + b` und fand zuerst den Satz in der
  Kopfbesprechung - ein Haltepunkt in einem Kommentar zundet nie, das Programm
  lief durch (`letzter Zustand: idle`). Die Pruefung nimmt jetzt die letzte
  Zeile mit dem Merker, und die Besprechung im Beispiel nennt den Merker nicht
  mehr wortlich.

## 0.8 — 2026-11-16

### Gliederung einer Quelle inkl. Klassen-Memberschaft
- `code_outline` nennt jetzt Felder, Properties, Konstanten und Methoden einer
  Klasse mit ihrer Sichtbarkeit (`private`, `protected`, `public`, `published`,
  `strict private/protected`, `default`) und der Klasse als Bereich.
- Gemessen an `ide/debugmanager.pas`: `members 189` (private 83, public 79,
  protected 24, default 3; field 26, procedure 104, function 43, const 9,
  destructor 2, property 3, constructor 2). An `src/ide/lm.dbg.pas`: `members 2`.
- Zwei Fallen behoben: `TakeName` verschluckte das Trennzeichen hinter einem Namen
  (`A, B: Integer;` ergab nur `A`), und eine ueberlaufene Parameterliste zaehlte
  ihr zweites Blatt als Feld — `NameListAdd` schneidet jetzt selbst, `ParenDelta`
  merkt offene Klammern ueber Zeilen.
- Tests: 72 fpcunit-Faelle (zwei neue fuer Memberschaft, zwei neue Behauptungen
  gegen ueberlaufene Listen), IDE-Pruefung 31 Punkte mit zwei neuen Pruefungen an
  einer Werfeinheit mit Klasse.

## 0.7 — 2026-11-16

### Rahmen direkt nach dem Halt
- `debugger_frames` fordert Callstack und Rahmen jetzt selbst beim Debugger an
  (`TCallStackSupplier.RequestCount/RequestAtLeastCount/RequestEntries/
  RequestCurrent`, `TCallStackBase.CountLimited/LowestUnknown/HighestUnknown/
  SetHasAtLeastCountInfo`, `PrepareRange`); vorher konnte der erste Blick leer
  ausgehen. Gemessen: 'Rahmen nach 1 Versuch(en)' mit `AddUp` oben
  (`LIMITATIONS.md` Punkt 21).

### Die Pruefung stellt ihre eigene IDE her
- `LM_SCRATCH_IDE=1 ./run_live_check.sh` startet eine IDE in einer eigenen Ablage
  auf einem eigenen Hafen, prueft gegen sie und faehrt sie wieder herunter
  (gemessen: rc 0, 29 Pruefungen, Hafen nach 2 s erreichbar).
- Noetig dafuer: `LastCalledByLazarusFullPath` in der uebernommenen
  `environmentoptions.xml` auf das gestartete Programm setzen, sonst fragt die IDE
  nach ihrer Ablage (`LIMITATIONS.md` Punkt 29), und ein Blick auf die
  Fenstertitel, damit eine Frage nicht bis zur Frist wartet.
- Hafen-Belegung wird vor dem Start geprueft (Punkt 30).

## 0.6 — 2026-11-16

### Rahmen anfordern statt abwarten
- `debugger_frames` fragt den Stapel jetzt selbst beim Debugger ab
  (`st.PrepareRange(0, 24)`), wenn die Liste der IDE leer ist, und sagt offen,
  dass ein zweiter Blick reicht — statt nur auf die IDE zu verweisen.
- Die IDE-Pruefung zaehlt die Versuche und meldet sie ('Rahmen nach 1
  Versuch(en): …'); sie wiederholt bis dreimal.
- `LIMITATIONS.md` Punkt 21 neu gefasst, `TODO.md` Punkt 2 verkleinert.

## 0.5 — 2026-11-16

Register mit Format, Programmliste aus `/proc`, und die Wahrheit ueber
Anhaengen und Konsole.

* `debugger_registers` versteht `format` (default, hex, binary, octal, decimal,
  raw). Der eingebaute Debugger bietet pro Register nur sein Standardtextbild,
  dazu liefert das Paket `other_forms` mit Hex und Binary aus der Zahl des
  Debuggers gerechnet (`"hex $00481C20, bin 10010000001110000100000"`).
* `debugger_processes` bleibt nicht mehr leer: wenn der Debugger keine Programme
  nennt, liefert das Paket die Liste aus `/proc` (gemessen 300 Eintraege) und sagt
  in der Notiz deutlich, woher sie kommt. `max_items` zaehlt mit.
* `debug_attach` sagt jetzt offen, dass der Debugger eine UEbernahme nicht
  meldet, und verlangt nach einer leeren Antwort eine Pruefung ueber
  `debugger_state`/`debugger_threads`. Gemessen: im bereiten Zustand nimmt die IDE
  den Versuch an, weiter passiert nichts — ein Programm ohne Debug-Informationen
  wird stillschweigend ignoriert.
* Die Konsole ist endgueltig erklaert: der eingebaute Dwarf-Debugger erzeugt kein
  Pseudo-Terminal (`TDebuggerIntf.GetPseudoTerminal` gibt `nil`), in der ganzen
  IDE-Quelle baut nur der GDB-/MI-Debugger eines. Die IDE-Pruefung haelt fest,
  dass die Antwort den Grund nennt.
* IDE-Pruefung wuchs auf 29 Punkte (Register im Hexformat, Programmliste,
  Konsole) und laeuft in fuenf Sekunden; `LIMITATIONS.md` Punkt 18, 19 und 20 sind
  gegen die Quellen nachgeprueft und neu gefasst.
* Verpackungsfalle gefunden: Die IDE schreibt `lazagent_mcp.lpk` beim Einbau um,
  die Versionszeile verschwindet dabei (der Commit mit `0.3` endete ohne
  `<Version>`). `install_ide.sh` traegt `PKG_VERSION` nach dem Einbau wieder ein,
  und `MCP_SERVER_VERSION` in `src/ide/lm.controller.pas` ist die Quelle fuer
  `serverInfo.version` — gemessen `"version" : "0.5"` beim `initialize`.

## 0.4 — 2026-11-16

### Roh-Register aus dem laufenden Debugger

* `debugger_registers` fragt nicht mehr nur die Liste, die die IDE nur fuer ihr
  CPU-Fenster fuellt, sondern den Lieferanten des laufenden Debuggers
  (`TRegisterSupplier.RequestData`, `m.Registers.Supplier`). Im Halt kommen echte
  Werte: `rip`, `rsp`, `rbp` mit Zahlen.
* Neue Angaben `thread_id` und `stack_frame`. Ohne sie fragt das Paket bis zu vier
  Faden und den aeussersten Rahmen. Findet es nichts, nennt die Antwort den Grund:
  Zustand, Zahl der Fragen, ob der Lieferant erreichbar ist.
* Die IDE-Pruefung haelt fest, was sie sieht: `debugger_registers meldt echte
  Registerwerte` und ein Punkt fuer Rahmen 1 — der beantwortet jetzt seine eigenen
  Werte, im Unterschied zum aeussersten Rahmen. Ohne Rahmenangabe sammelt das
  Werkzeug, was die IDE-Liste schon hat.
* Neu in der IDE-Pruefung: sie Raeumt vor dem Oeffnen die letzte Sitzung weg
  (`close_project` mit `discard_unsaved`) und bekommt pro Lauf einen eigenen
  Projektordner. Sonst fragt die IDE 'Dateien auf dem Datentr(a)eger geaendert'
  und der Bau haelt an dieser Frage — gemessen mit 603 s Stillstand. Danach:
  26 Pruefungen in etwa vier Sekunden, rc 0. Grenzen: `LIMITATIONS.md` 27.
* Weg und Grenzen stehen in `LIMITATIONS.md` Punkt 18.

## 0.3 — 2026-11-16

### Die laufende IDE ist geprueft, nicht nur gemessen

* Neues `tests/live_ide_check.py` mit `run_live_check.sh`: 23 Pruefungen gegen
  eine laufen IDE — Projekt oeffnen, bauen, Haltepunkt setzen, anhalten, Rahmen,
  lokale Werte, Ausdruck auswerten, Wert setzen und bestaetigen, Threads,
  Zustands-Ereignisse, weiterlaufen, `debug_stop`, `code_outline`, `ide_windows`,
  aufrumen (Hilfsprojekt weg, kein Kindprozess). Gemessen: 'OK: die Pruefungen
  gegen die laufende IDE sind erfuellt', fuenf Sekunden gegen eine warme IDE.
* `open_project` und `close_project` nehmen `discard_unsaved`: nach einem
  IDE-Start ohne Projekt haelt die IDE ein Standardprojekt ohne Datei auf der
  Platte, und bisher war der Weg zu einem eigenen Projekt durch die Verweigerung
  zu (Speicherdialog, den kein Agent beantworten kann). Ohne Projekt meldet
  `project_info` jetzt eindeutig 'no project is open in this IDE'.
* `debug_breakpoint` sagt, wenn die genannte Datei von dem offenen Projekt gar
  nicht gebaut wird — ein Haltepunkt, der nie halten kann, war die stillste
  Sackgasse fuer autonome Laeufe (neu: `BreakpointFileNote` in
  `src/ide/lm.ideapi.pas`).
* Fristen ueberall: `run_live_check.sh` mit `LM_LIVE_TIMEOUT` (900 s) und
  `LM_LIMIT_SEC` (600 s, jede Warteluft und jede HTTP-Anfrage kappt sich auf die
  Restzeit), curl-Aufrufe mit `-m 20` (`smoke_mcp.sh`, `lmcall`-Muster),
  `run_e2e.sh` hoert auf seine Sonde und holt sie spaetstens nach zehn Sekunden
  per SIGKILL (`stop_pid`). Beweise: `LM_LIMIT_SEC=3` -> rc 1 nach 4 s, toter
  Port -> rc 2 nach 1 s.
* Dokumentierte Fallen neu (LIMITATIONS 24-26): Elementnamen eines
  handgeschriebenen `.lpi` (`DebugInfoType` in `<Linking><Debugging>`,
  `CustomOptions` in `<Other>`), `stopped` direkt nach `debug_run` (erst
  `running` sehen), und das Fenster 'Ausfuehrung beendet' nach einem Programm,
  das von selbst endet.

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
