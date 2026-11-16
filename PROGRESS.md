# PROGRESS — Stand von lazagent_mcp

## Was steht

Ein eigenständiges DesignTime-Paket `/home/muckl/lazagent_mcp` (Paket-ID
`lazagent_mcp`, Einheiten `lm.*`), das im laufenden Lazarus-4.8.0-IDE-Prozess
einen MCP-Dienst (Streamable HTTP, `POST /mcp`, Port 4571) betreibt. 66
Werkzeuge: Platte und Programme, IDE-Projekt/Editoren/Bau, Debugger
(Haltepunkte, Schritt-Kommandos, Callstack, lokale Werte, Ausdrueke,
Zustands-Ereignisse, Anhaengen), Fenster der IDE, CodeTools (Fundstellen, Hover,
Umbenennen), Bauweisen, Compilerschalter, IDE-Kommandos aus einer Allowlist. Kein UI ausser der Optionen-Seite
(`Werkzeuge ▸ Einstellungen ▸ Umgebung ▸ lazagent_mcp`), kein LLM-Client.

27 Einheiten, davon 11 aus dem Kern von `/home/muckl/lazarus_agent` uebernommen
und umbenannt (`la.*` → `lm.*`), 9 neu fuer IDE und MCP, 5 Anmeldung/Optionen.

## Geprueft (automatisch, ohne IDE)

| Pruefung | Befehl | Ergebnis |
|---|---|---|
| IDE-API-Kette dicht | `./compile_mcp.sh` | **OK: alle Einheiten kompilieren**, 0 Warnungen (`build/compile_mcp.log`) — enthält `lm.ideapi`, `lm.tools.ide/code/proj`, `lm.codetools`, `lm.mcp.*`, `lm.controller`, `lm.options`, `lm.register`, `lazagent_mcp` |
| Protokoll und Rahmen | `./run_tests.sh` | **67 Tests, 0 Fehler, 0 Fehlermeldungen** (`build/run_tests.run.log`) |
| HTTP wirklich | `./run_e2e.sh` | **OK** (`build/e2e.out`): `initialize` mit Session, `tools/list` 6 Werkzeuge, `tools/call read_file` → `1\|muckl-System-Product-Name`, fremder Origin **403**, `GET /mcp` **405**, `DELETE` **204**; mit Token: ohne **401**, falsch **403**, richtig **200** |

Die Tests decken ab: `initialize` (Version, Session, `capabilities`,
`serverInfo`), Notifications → 202 ohne Körper, Batching → klare Absage,
kaputtes JSON → -32700, leere Anfrage → -32600, Anfrage ohne Session → -32602,
`ping`, unbekannte Methode → -32601, `DELETE`-Session, Absender-/Host-/Origin-
Regeln, Token-Regeln, Werkzeug-Schemata (`required`, Typen, `items`,
`listChanged: false`), Verstecken von Werkzeugen, Zeichenbudget
(`MCP_MAX_RESULT_CHARS = 40000`), `tools/call` mit `content[]` +
`structuredContent`, Werkzeugfehler als `isError`, fehlende Pflichtparameter,
unbekanntes Werkzeug, und dass eine Hauptthread-Uebergabe in einem fremden
Draht verweigert wird, nach der Frist aufgit und die zurueckgenommene Aktion
nicht mehr laeuft.

## Befunde aus der Arbeit (Korrekturen, die die Tests erzwungen haben)

* `tools/call` antwortete ohne JSON-RPC-Huelle (nur das nackte Ergebnis). Korrigiert
  in `src/mcp/lm.mcp.protocol.pas`: `ToolResultObject(...)` + `ResultText(idd, …)`.
* `HostIsLocal` verwarf `[::1]:4571` (Schnitt an einem Doppelpunkt). Korrigiert
  (Klammer-Zweig).
* `RunOnMainThreadTimeout` ignorierte seine eigene Frist
  (`src/ide/lm.maintread.pas:385` verglich mit `_HandoffTimeoutMs` statt
  `aTimeoutMs`) — ohne die Korrektur hätte die 55-s-Grenze des MCP-Dienstes nur
  auf dem Papier gestanden.
* Die vorgebauten Einheiten von FPC 3.2.2 sind **älter** als die Quelle unter
  `/usr/share/fpcsrc`: `TFPHTTPServer` hat dort kein `Address`-Feld, die Antwort
  heisst `Code` (nicht `ResponseNo`), `TRequest` hat kein `Document`. Darum ist
  das Binden auf 127.0.0.1 nicht möglich (siehe `LIMITATIONS.md` Punkt 1) und
  die Absenderpruefung noetig.
* Die IDE-Anmeldungsseite: `TIDEOptionsFrame` gibt es in 4.8.0 nicht, die Basis
  heisst `TAbstractIDEOptionsEditor` (`components/ideintf/ideopteditorintf.pas:70`),
  Anmeldung mit `RegisterIDEOptionsEditor(GroupEnvironment, TLMOptionsFrame, 2140)`.
  `TApplication.AddIdleHandler` existiert nicht — Auto-Start passiert direkt in
  `TLMController.Create`, weil ein lauschender Port nichts von der IDE braucht.
* Kopflos (ohne IDE) schreibt `CodeToolBoss.RenameIdentifier` + `ApplyChanges`
  `true`, aber nicht auf die Platte. Der Fehlerpfad stimmt dagegen
  (`ErrorMessage = 'expected FooBar, but ZzzRenamed found'`). Darum prüft
  `rename_symbol` nach und sagt in `method`, welcher Weg gewirkt hat.

## Noch nicht bewiesen (dafür ist die IDE noetig)

1. Dass das Paket in der IDE anläuft: `lazbuild --add-package` + `--build-ide=`
   und dann der IDE-Start. Compiliert ist alles, **gebunden** und gestartet noch nicht.
2. Dass die IDE-Werkzeuge in der echten IDE antworten (`project_info`,
   `editor_*`, `build_project`/`build_status`/`build_messages`, `find_usages`,
   `hover_info`, `rename_symbol` auf dem Erfolgspfad, `ide_command`).
3. Dass die Optionen-Seite in `Werkzeuge ▸ Einstellungen ▸ Umgebung` erscheint, ihre
   Knöpfe (Starten/Stoppen/Protokoll) wirken und Read-only die schreibenden
   Werkzeuge bremst.
4. Dass der Server bei IDE-Ende sauber hochfährt und ein Neustart ohne
   IDE-Neustart klappt.

Das sind genau die Punkte, die `./install_ide.sh` und danach `./smoke_mcp.sh`
plus ein pi-Verbindungstest zeigen. Der Bau des IDE-Binaries dauert einige
Minuten und veraendert das IDE-Profil (Backup nach `~/.lazarus.bak`) — darum
passiert er nur nach ausdruecklicher Freigabe.

## Offene Punkte bewusst ausser Reichweite

`LIMITATIONS.md` hält sie fest: keine Bindung auf 127.0.0.1 (Absenderpruefung
stattdessen), kein `code_outline` (Unit `simpleparser` fehlt auf diesem System),
Formular-Designer nicht formbar, keine `fpcunit`-Läufe aus der IDE, keine
modalen IDE-Dialoge von aussen beantwortbar, Debugger nur auf Kommando-Stufe,
und die Platten-Werkzeuge ohne Wurzel-Liste.

## Ergaenzung: Beweis in der echten IDE (Wegwerf-Profil, ~/.lazarus unberuehrt)

Gebaut nach `/tmp/lazsrc_mcp` (Quellenkopie) mit Profil `/tmp/lazp_mcp`, Binary
`/tmp/lazsrc_mcp/lazarus`; `--build-ide=` rc 0, 24 eigene Einheiten ohne Warnung.
Die IDE startet, der Dienst horcht von selbst auf 4571 (`GET` → 405, Listener
`0.0.0.0:4571`), `smoke_mcp.sh` ist voll gruen (initialize/Session, **44** Werkzeuge,
`project_info` mit `ide_version 4.8.0.0 (LCL)`, fremder Origin 403, DELETE 204).
`tests/ide_drive.sh` zeigt zusätzlich: `open_project`, `project_info`,
`editor_list/read`, `open_file`, `write_file`, `editor_edit` (Aenderung auf der
Platte), `editor_revert`, `build_modes`, `project_options`, `build_status`,
`save_all` arbeiten; SIGTERM faehrt alles sauber hoch (Port wieder frei).
Bildschirm: `/tmp/pi-shot-1794604803.png` — IDE mit Projekt, kein modalem Dialog.

Alle damals offenen Defekte sind inzwischen **gefixt und in der IDE bewiesen**
(naechster Abschnitt): verbuggte Dateiliste (`aList.Add(u.Text)` statt
`aList.Assign(u)`) plus Vorpruefung `CheckFileList`, `ide_command` ueber die
Zahl-Kennung statt des uebersetzten Namens, `save_all` antwortet `ok`,
`server.log` liegt jetzt im Profil (und faellt auf den Temp-Ordner zurueck, wenn
das Profil nicht beschreibbar ist), und die Werkzeugzahl ist **42** — das
Nachzaehlen im laufenden IDE-Betrieb bestaetigt 42, die fruehere 44 war ein
 Zaehlfehler.

## Beweis-Runde im laufenden IDE-Betrieb (2026-11-14)

Wegwerf-IDE: Quellen `/tmp/lazsrc_mcp`, Profil `/tmp/lazp_mcp`, Binary
`/tmp/lazsrc_mcp/lazarus`, Beispielprojekt `/tmp/lmct_proj` (project1.lpr,
umain.pas, ucall.pas). Treiber war `curl` gegen `POST /mcp` mit der
Session-Kennung aus dem Antwortkopf. Immer **eine** IDE, Nebenfenster wurden
geschlossen.

### protokollierte Werkzeugpruefung (live, mit Antwortauszuegen)

| Werkzeug | Beweis |
|---|---|
| `initialize` / `tools/list` | `serverInfo lazagent_mcp`, Protokoll `2025-06-18`, **42** Werkzeuge, jedes mit `inputSchema`-Objekt |
| `project_info` | `ide_version 4.8.0.0 (LCL)`, Einheiten mit `is_main`, `search_paths` nach dem Bau mit `lib` |
| `build_project` | Erstbau 38 s (`job_id`, `elapsed_ms 38437`, `success true`, `error_count 0`), inkrementell 150-250 ms; Ausgabeverzeichnis `lib/{project1.compiled,project1.o,umain.o,umain.ppu}` wirklich neu; mit `unit_output_dir` umgestellt → `lib2` gefuellt |
| `build_status` | `last_job` + `ide_building`; bei offener IDE-Rueckfrage `modal_dialog` + `modal_note` |
| `build_messages` | Fehler als `{"severity":"error","file":"…/project1.lpr","line":9,"column":11,"message":"Identifier not found \"Quadruple\""}` |
| `build_file` | `{"call":"DoBuildFile","modal_result":1,"meaning":"mrOk: …"}` |
| `run_program` | `exit=0 --output-- 301` nach `editor_write` + Bau — das Programm hat wirklich gerechnet |
| `run_without_debugger` | `DoRunFile` → `mrCancel`, Fallback `ecRunWithoutDebugging` ausgefuehrt (Programmstart beobachtet) |
| `ide_command` | `ecRunWithoutDebugging` → `enabled true, executed true`; `ecSave`/`ecSaveAll` → `enabled false` mit Klartext, nichts ausgefuehrt; verbotener Name → Ablehnung mit der Allowlist im Text |
| `editor_list/read/edit/write/close/revert` | `modified`-Wechsel verfolgt, `edit applied (unsaved)`, `written and saved: …`, `DoCloseEditorFile`/`DoRevertEditorFile` mit `modal_result 1` |
| `save_all` | `ok` |
| `open_file`, `open_identifier`, `find_definition` | Reiter entstanden; `open_identifier` → `mrOk`; `find_definition` mit Text-Fallback samt CodeTools-Grund |
| `project_add_file` / `project_remove_file` | `uextra.pas` in `project_info` drin und wieder draussen |
| `open_project` / `close_project` | nach `close_project` ist `project_info` leer, nach `open_project` wieder da, Bau laeuft danach |
| `build_modes` | `list` (eine Bauweise, Optionen zusammengefasst), `set mode:"Default"` → `{"active_build_mode":"Default"}` |
| `project_options` | `get` (Compilerschalter), `set unit_output_dir` → `changed:["unit_output_dir"]` + Nachbau im neuen Ordner |
| `find_usages` | Deklaration in `umain.pas` → `count 2` (CodeTools) **plus** `text_match_count 1-2` (project1.lpr, ucall.pas) mit `note` |
| `hover_info` | `var aValue: Integer` auf der Deklaration; ueber Unit-Grenze `declarations[]` mit `verified: false` |
| `rename_symbol` | `renamed_count 2`, `method text_positions`, `editors_reloaded 1`, `complete false` + `remaining[]` (die anderen Dateien), nach `edit_file`-Nachbau wieder gruen |
| `debug_state`, `debug_breakpoint` | `debugger state: none`; Haltepunkt ueber `ecToggleBreakPoint`; `list` nennt `source` (`.lps`) und `note` |
| Read-only | mit `read_only: true`: `write_file`, `edit_file`, `run_program`, `editor_write`, `build_project`, `ide_command`, `project_options set` abgelehnt; `read_file`, `project_options get`, `build_modes list`, `debug_breakpoint list`, `find_usages` arbeiten |

### Defekte, die diese Runde gefunden und gefixt hat

1. **Der Bau wurde nie fertig.** Ursache: die IDE hielt ein modales Fenster
   `Dateien auf dem Datenträger wurden geändert:` offen — ausgelöst durch unsere
   eigenen Platten-Schreibwerkzeuge. Gegenmassnahme: IDE-Puffer nach dem
   Schreiben neu laden (`RevertBuffer`, `RefreshCodeBufferFromDisk`,
   `ForceRefreshCodeBufferFromDisk` in `src/ide/lm.ideapi.pas`; IDE-Seite
   `IdeAfterDiskWrite` in `src/ide/lm.tools.ide.pas`, nur noch von dieser einen
   Einheit installiert), Antwortfelder `editors_reloaded` / `stale_editors` /
   `stale_note`, und `build_project`/`build_status` melden `modal_dialog`.
2. **Read-only war luckenhaft.** `write_file`/`edit_file`/`run_program` schrieben
   trotz `read_only: true`, weil die Pruefung nur in vier IDE-Werkzeugen stand.
   Jetzt prueft `TLMToolRegistry.ExecuteTool` zentral anhand von `Writing` /
   `WritesFor` (`src/core/lm.tools.pas`), mit vier neuen Tests
   (`TTestReadOnlyGate`).
3. **Umbenennen meldete Erfolg, ohne zu schreiben.** `WordAt` prüfte die falsche
   Position fuer das Wortende; `RenameInText` fand nichts, und der CodeTools-Pfad
   wurde als "schon geschrieben" gedeutet. Neu: `WordBoundary` in
   `src/core/lm.textscan.pas`, ehrliche Pruefung gegen den Plattenstand
   (`method`, `complete`, `remaining`, `missed_note`), Tests
   `TestRenameActuallyWritesTheFiles`.
4. **`build_project`-Antwort hatte zweimal `status`** — fpjson warf
   `Duplicate object member: "status"`. Das Job-Feld heisst jetzt `build_result`.
5. **`debug_breakpoint action:list`** las die gespeicherte `.lps` und schwieg
   dazu. Jetzt nennt die Antwort `source` und `note`, und die Werkzeugbeschreibung
   sagt, dass `set` ein Umschalter ist.
6. **`FindDefinition` ohne Grund.** Die Meldung nannte nur "no declaration found";
   jetzt haengt der CodeTools-Grund an (`… - CodeTools says: Unit nicht gefunden:
   ObjPas`) und die Durchsuchung liefert die Deklarationszeilen.
7. Kleinigkeiten: `log_level` als Einstellung (vorher gab es keinen Weg, die
   Debug-Stufe zu erreichen, und damit war der Pufferstreit nicht sichtbar),
   `WritableLogFileName` (Profil nicht beschreibbar → Temp-Ordner),
   `SetConfigBaseDir` ueber `lm.register` (vorher war `LazarusIDE` beim Laden der
   Einheit noch `nil`, die Einstellung lag im Home-Ordner).

### Stand der automatischen Pruefung

`./compile_mcp.sh` → OK, 0 Warnungen. `./run_tests.sh` → **53 Tests, 0 Fehler,
0 Fehlermeldungen** (neu: `TTestTextScan`, `TTestCodeTools`, `TTestConfigLog`
inkl. `TestRingKeepsAndCountsLines`, `TTestReadOnlyGate`). `./run_e2e.sh` →
gruen (HTTP ohne IDE).

### Beweis-Runde in der GUI (2026-11-14, 05:00-05:20)

Gelauscht hat die IDE aus dem Wegwerf-Bau `/tmp/lazsrc_mcp/lazarus`
mit Profil `/tmp/lazp_inst` und dem Versuchsprojekt `/tmp/lmct_proj`.

1. **Optionen-Seite ist da**: `Werkzeuge ▸ Einstellungen` (Strg+Umsch+O) →
   `Umgebung ▸ lazagent_mcp`. Sichtbar: Ankreuzen fuer Serverbetrieb, Auto-Start
   und Read-only, Port (4571), Token plus "neues Token", der Schalter fuer
   Absender ausserhalb von 127.0.0.1, die Protokoll-Stufe (`info`), dazu
   "Server starten", "Server stoppen", "Protokoll holen" und das Protokoll-Memo.
2. **Neustart des Servers ohne IDE-Neustart** ist geprueft: "Server stoppen" →
   `ss -ltnp` zeigt keinen Hoerer auf 4571, `curl` liefert `Verbindung abgelehnt`,
   im Protokoll `mcp: the server stopped`, die Statuszeile "Status: not
   listening", das Merkblatt "Der Server steht."; "Server starten" →
   `lazagent_mcp listening on 127.0.0.1:4571 (42 tools)`, neue Session-Kennung,
   `tools/list` erneut 42 Werkzeuge. Zweimal wiederholt, weil ein Klick daneben
   dieselbe Zeile liefern kann wie ein Treffer.
3. **"Protokoll holen" wirkt**: das Merkblatt sagt danach
   `Protokoll: 6 Zeilen aus dem Speicher, 0 fehlgeschlagene Schreibversuche,
   Datei: /tmp/lazp_inst/lazagent_mcp/server.log`. Die Zahl ist neu
   (`LogBufferLineCount` in `src/core/lm.log.pas`), weil ein Memo mit einer
   sichtbaren Zeile nicht von sechs Zeilen zu unterscheiden war. Der Ring selbst
   war schon immer in Ordnung — der neue Test `TestRingKeepsAndCountsLines`
   belegt Fuellen, Ueberlaufen-Lassen und Leeren.
4. **"Übernehmen" schreibt die Einstellungsdatei**: `/tmp/lazp_inst/lazagent_mcp/
   config.json` mit `enabled`, `port`, `token`, **`autostart`** (ein Wort, nicht
   `auto_start`), `read_only`, `allow_non_loopback`, `log_level`.

### Installation und Deinstallation (Wegwerf-Profile, nie `~/.lazarus`)

* `LAZARUS_CONFIG_DIR=/tmp/lazp_inst LAZARUS_DIR=/tmp/lazsrc_mcp
   ./install_ide.sh --yes` → rc 0, Profil-Backup `/tmp/lazp_inst.bak`, das Paket
   im Profil eingetragen, IDE neu gebaut (136620520 Bytes), und die so gestartete
   IDE beantwortete `smoke_mcp.sh` komplett (`tools/list ok 42 werkzeuge`).
* **`lazbuild` 4.8.0 hat kein `--remove-package`** — der alte Rueckweg endete
   wirkungslos mit `Error: (lazbuild) Invalid option at position 3:
   "remove-package"`. Das Profil haelt das Paket an drei Stellen, und alle drei
   muss `uninstall_ide.sh` jetzt sauber zurueckbauen (mit `.uninstallbak` als
   Sicherung): `packagefiles.xml` (`UserPkgLinks`), `staticpackages.inc` und
   `miscellaneousoptions.xml` (`StaticAutoInstallPackages` — fehlt der Eintrag
   dort, bricht der Neubaue mit `Error: (lazbuild) Kann Package nicht laden …
   Es war zur Installation vorgemerkt`).
* Beide Zweige sind geprueft: mit Backup stellt das Skript das Profil wieder her
   (Paket danach nicht mehr vorhanden), ohne Backup entfernt es die drei
   Eintraege und baut neu — das IDE-Praefix wird von 136621080 auf **133222688
   Bytes** kleiner, das Profil nennt `lazagent_mcp` nirgends mehr, und die
   gestartete IDE hoert **nicht** auf 4571 (`curl code=000`). Die Einstellungs-
   und Protokollmappe laesst das Skript absichtlich liegen und nennt den Pfad.

### Rauch-Folge erweitert (2026-11-14, 12:45-12:50)

`smoke_mcp.sh` ruft jetzt zusaetzlich **list_dir**, **search_files**,
**clear_build_messages** und **debug_state** auf — jedes nur, wenn es die
Gegenstelle gibt (der Headless-Dienst aus `run_e2e.sh` kennt nur sechs
Platten-Werkzeuge, die IDE antwortet mit 42). Vorher war die Frage, ob ein
Werkzeug da ist, mit `grep '"name":"list_dir"'` gestellt — fpjson schreibt aber
`"name" : "list_dir"` mit Leerzeichen, darum heissen vier Zeilen
`uebersprungen (nicht vorhanden)`, obwohl die IDE 42 Werkzeuge nannte. Jetzt
entscheidet ein Python-Auswerter ueber `result.tools[].name`. Ergebnis gegen die
laufende IDE: alle vier **ok**, `smoke_mcp.sh` rc 0. Damit sind alle Platten- und
Lese-Werkzeuge mindestens einmal live durch den HTTP-Rahmen gegangen; nur die
Schritt-Werkzeuge des Debuggers (`debug_step_into/-over/-out/-pause`) bleiben
unbelegt, weil in dieser Umgebung keine Debug-Sitzung zustande kommt
(LIMITATIONS Punkt 4).

Ausserdem ist der Zyklus **installieren → deinstallieren → wieder installieren**
am Wegwerf-Profil `/tmp/lazp_mcp` durchgespielt: nach der Deinstallation fehlte
das Paket überall und die IDE hoerte nicht auf 4571, nach `install_ide.sh --yes`
(12:46, 0 Fehler) war das Binary wieder 136621080 Bytes und `tools/list` lieferte
42 Werkzeuge.

### Ungespeicherte Daten: blinde Fundstellen gefixt (2026-11-14, 13:20-14:20)

**Befund (live, in der IDE des Nutzers).** Das aktive Projekt war ein **nie
gespeichertes** Projekt: `project_info` antwortete `project_file: ""` mit den
Einheiten `project1.lpr` und `unit1.pas` (relative Namen, kein Projektordner),
der Arbeitsordner des IDE-Prozesses war `/home/muckl`, die Dateien lagen in
`/home/muckl/tmp`. `find_usages` auf `Form1` in `unit1.pas:19` antwortete
`count: 1`, `text_match_count: 0` — die Fundstelle
`/home/muckl/tmp/project1.lpr:25` (`Application.CreateForm(TForm1, Form1);`)
fehlte still. Ursache: ohne Projektordner gingen die relativen Einheiten-Namen
ungeroestet in die Dateiliste, `ReadTextLines` fand sie nicht und schwieg, und
`PositionArgs` liess nur Plattendateien zu (`file not found: unit1.pas`).

**Fix (fuenf Einheiten, keine neue IDE-Annahme erfunden).**

* `src/core/lm.projectpaths.pas`: `PathIsAbsolute`, `SameUnitBaseName` und
  `SourceFileCandidates(aName, aProjectDir, aKnownNames, aExtraDirs, aCwd, aOut)`
  — Kandidaten in dieser Reihenfolge: der absolute Name selbst, der Projektordner,
  der Ordner einer offenen IDE-Datei mit demselben Tragenamen, die Ordner der schon
  aufgeloessten Dateien, zuletzt der Arbeitsordner der IDE. Nichts wird geraten;
  ob es die Datei gibt, prueft der Aufrufer.
* `src/ide/lm.ideapi.pas`: `CollectSearchFilesEx(aList, aBufferOnly, aUnresolved,
  aFromHistory)` (drei Durchgaenge — erst die direkten Anker, dann die gelernten
  Ordner, zuletzt die Ordner der von der IDE gemerkten offenen Dateien:
  `TLMIdeApi.RecentOpenFileNames` ueber `IDEEnvironmentOptions.GetRecentFiles
  (irhOpenFiles, …)`; noetig, weil die wiederhergestellten Editoren eines nie
  gespeicherten Projekts selbst nur `unit1.pas` tragen),
  `TLMIdeApi.WorkingDir`, `EditorIndexOfSourceName` (nur zum Suchen und Melden,
  nicht als Pfad eines Schreibers) und `SourceTextForScan(aFile, out aText,
  aOrigin)` mit `aOrigin` = `editor buffer` | `codetools buffer` | `disk` — ein
  IDE-Puffer mit eigenen Aenderungen oder ohne Plattendatei wird im Puffer gelesen,
  nicht auf der Platte. `CollectSearchFiles` bleibt als Huelle (Bestandsaufrufer
  laufen weiter), `CollectDeclarationLines` nutzt die neuen Wege.
* `src/core/lm.textscan.pas`: `ScanTextForWord`, `WordAtTextPosition` und der
  gemeinsame Durchsucher `ScanLinesForWord`; `ScanFileForWord` und `WordAtPosition`
  sind jetzt die Huellen ueber der Platte.
* `src/ide/lm.codetools.pas`: `SourceLineOf(aCode, aFile, aLine, aCache)` holt den
  Zeilentext aus dem CodeTools-Puffer (`aCode.Source`), nur ohne Puffer von der
  Platte; die Ablage ist jetzt pro Datei indeksiert (`procedure FreeLineCache`).
  Nebenbei ein alter Fehler gefixt: die Ein-Slot-Ablage wurde je Datei nur einmal
  gefuellt, bei Fundstellen in mehreren Dateien konnte eine fremde Zeile im `text`
  stehen. `CTRenameSymbol` bekam `aBufferOnly` — ohne Plattendatei wird im Puffer
  nachgesehen (`CodeToolBoss.FindFile`), **nicht** geschrieben, und die Antwort
  nennt den Grund.
* `src/ide/lm.tools.code.pas`: Positionen duerfen jetzt auch eine Quelle nennen,
  die nur die IDE haelt (`IdeHoldsSource`; sonst sagt die Antwort
  `file not found: <x> - no such file on disk, and the IDE holds no open editor or
  CodeTools buffer under this name either`). `find_usages` meldet `files_searched`,
  `unsaved_buffer_files[]`, `text_matches_from_unsaved_buffers`,
  `unreadable_project_files[]` und `data_note`; `rename_symbol` meldet
  `unsaved_buffer_files[]` + `data_note` und zaehlt Puffer-Stellen ehrlich in
  `remaining`. Die Dateiliste fuer CodeTools bekommt zusaetzlich die Puffer-Namen:
  ohne sie war sie bei einem nie gespeicherten Projekt leer und CodeTools brach
  mit `the file list is empty` ab — genau dem Fall, um den es geht.

**Beleg.** `./run_tests.sh` → **61 Tests, 0 Fehler, 0 Fehlermeldungen** (neue
Suite `TTestUnsavedSources`: Pfadkandidaten — eigener Name, Projektordner, Anker
ueber einen offenen Editor, fremde Editoren erfinden keinen Ordner, der gelernte
Ordner vor dem Arbeitsordner — und Text-Suche/Position im Puffer; die
Platten-Suche bleibt auf derselben Quelle blind, der Test haelt genau diesen
Unterschied fest). `./compile_mcp.sh` → **OK: alle Einheiten kompilieren**
(`build/compile_mcp.log`, enthaelt `lm.ideapi`, `lm.tools.code`, `lm.codetools`).
Doku: `TOOLS.md` (drei Werkzeug-Zeilen und der Abschnitt ueber den laufenden
IDE-Betrieb), `LIMITATIONS.md` Punkt 15 (was mit einer Quelle ohne Plattendatei
nicht geht: umbenennen nicht, nur im Editor aendern oder erst speichern).

**Live belegt (2026-11-14, 14:05-14:12, IDE des Nutzers).** Der Nutzer hatte
ausdruecklich gewaehlt: "Deine echte IDE neu bauen". Neu gebaut mit
`LAZARUS_CONFIG_DIR=/home/muckl/.lazarus LAZARUS_DIR=/tmp/lazsrc_mcp
./install_ide.sh --yes` (Log `/home/muckl/lm_install2.log`, Binary
`/tmp/lazsrc_mcp/lazarus`, in `~/.lazarus/bin/lazarus` kopiert; das alte liegt als
`~/.lazarus/bin/lazarus.pre-fix-1253` bereit, Profil-Backup
`~/.lazarus.bak`). Die wiederhergestellte Sitzung trug dasselbe ungespeicherte
Projekt (`project_file: ""`, Editor `unit1.pas` relativ). Aufgerufen wurde mit
`/home/muckl/lmcall.sh <werkzeug> '<argumente-json>'` (eigene Session, weil pi
nach dem IDE-Neustart eine abgelaufene `Mcp-Session-Id` mitschleppte —
Antwort: `unknown or missing session`).

* `find_usages {"unit_file":"unit1.pas","line":19,"column":3}` (relativer Name,
  vorher `file not found`): `text_matches` finden `unit1.pas:19` **und**
  `/home/muckl/tmp/project1.lpr:25` (`Application.CreateForm(TForm1, Form1);`),
  dazu `found_via_ide_open_files_history: ["unit1.pas","project1.lpr"]` und
  `data_note`. Vorher: `count: 1`, `text_match_count: 0`.
* derselbe Suchlauf mit vollem Pfad: CodeTools selbst loest jetzt beide auf —
  `count: 2`, Fundstellen unit1.pas:19 und project1.lpr:25.
* Puffer gegen Platte: nach `editor_edit` (ungenutzt gespeichert) an
  `/home/muckl/tmp/lm_live/buffer_probe.pas` meldet `find_usages` (Zeile 4,
  Spalte 11) die Zeile 12 mit `MarkerProc;` — auf der Platte existiert diese
  Zeile nicht (Datei hat 9 Zeilen); Antwort traegt
  `text_matches_from_unsaved_buffers: 1`.
* Quelle ohne Plattendatei: `never_saved.pas` nach dem Oeffnen von der Platte
  geloescht — `find_usages` findet `count: 2` im IDE-Puffer und meldet die Datei
  in `unsaved_buffer_files[]`.
* `hover_info` (relativer Name) antwortet `var Form1: TForm1 = class(TForm)`,
  `find_definition` (relativ) liefert den Muster-Fund
  `/home/muckl/tmp/unit1.pas:11` statt `file not found`.
* `./smoke_mcp.sh` gegen den neugebauten Dienst: **OK** (42 Werkzeuge,
  Ursprung-403, GET 405, DELETE 204).

**Zwei Nachfaelle, erst live aufgefallen (14:10-14:20).** (1) `rename_symbol`
meldete bei einer Quelle ohne Plattendatei `no reference to GhostMarker found at
/home/muckl/tmp/lm_live/never_saved.pas:4:11` — die CodeTools-Liste kannte nur
die Plattendateien, der Puffername fehlte. Seid umbauen gilt: `ctfiles := files`
plus Puffer-Namen (bei beiden Werkzeugen), und ohne Plattendatei wird im Puffer
geaendert, nicht geschrieben. Live: `renamed_count: 2`, `method: codetools`,
`files_written: []`, `unsaved_buffer_files: [".../never_saved.pas"]`,
`complete: true`; `editor_read` zeigt den neuen Namen im Puffer. (2) Das
`unsaved_note` ("the rename was written to those disk files") erschien auch, wenn
nichts geschrieben wurde — es haengt jetzt an `changed.Count > 0`.
Nach beiden Anderungen: `./compile_mcp.sh` OK, `./run_tests.sh` 61 Tests 0 Fehler,
IDE neu gebaut (`/home/muckl/lm_install4.log`, Binary 14:16, nach
`~/.lazarus/bin/lazarus` kopiert) und die Suche gegen dieselbe wiederhergestellte
Sitzung erneut bestaetigt (`unit1.pas` relativ → Fundstelle project1.lpr:25,
`found_via_ide_open_files_history`). Wegwerfobjekte unter `/home/muckl/tmp/lm_live`
sind wieder geloescht; am Projekt des Nutzers wurde nichts umbenannt.

### Stille Quellen gefixt: Mehrdeutigkeit, ueberschriebene IDE-Arbeit, zwei Zugriffsfehler (2026-11-14, 14:30-17:40)

**Auftrag.** Der Nutzer fragte "also keine bugs mehr?" und sagte dann: "du fixt
bitte alle bugs die du kennst. teste es. mach autonom. die ide darfst du neu
compilieren wie du willst." Abgearbeitet sind die bekannten Fehler an der
Datei-Aufloesung und an den Platten-Werkzeugen; was Werkzeuge braucht, die es
nicht gibt (Punkt 2, 4, 5, 6, 14 in LIMITATIONS.md), steht dort weiter.

**1) Mehrdeutigkeit statt erster Fund.** `SourceFileCandidates` entschied still:
der erste existierende Kandidat gewann. Neu `ExistingSourceFiles(...)` in
`src/core/lm.projectpaths.pas` (alle Kandidaten, Reihenfolge behalten, reine
Funktion) und in `CollectSearchFilesEx` (`src/ide/lm.ideapi.pas`) die
`ambiguous_files[]`-Meldung mit `name`, `used`, `also_exists[]`; der
Arbeitsordner der IDE ist aus der ersten und zweiten Aufloesungsstufe genommen
(er war der Grundanker des alten Fehlers) und wird erst fuer Namen benutzt, die
sonst nirgends sind, mit drittem Durchgang ueber die IDE-Sitzungsliste.
`rename_symbol` mit einem relativen, mehrdeutigen Namen **lehnt ab** (Live:
`rename_symbol refused: this name exists at more than one place, and a rename
cannot guess which one is meant. … /home/muckl/tmp/unit1.pas |
/home/muckl/unit1.pas`). Der Hinweistext bei einer *gelungenen* Umbenennung sagt
ausdruecklich, dass die Liste die Projekt-Namen beschreibt und nicht behauptet,
das umbenannte Ziel waere mehrdeutig gewesen.

**2) Die Platten-Werkzeuge fragten nur die Platte.** `write_file`
(`TLMIdeApi.WriteFileThroughEditor` setzt Editor-Text und speichert) haette die
ungespeicherte Arbeit des Nutzers ersatzlos ersetzt; `edit_file` suchte `oldText`
in der Plattenfassung. Neu zwei Haken in `src/core/lm.tools.fs.pas` —
`TLMFSBufferConflict` (Abweichung, Puffer-Text, `bufferOnly`) und
`TLMFSBufferText` (Text der IDE, auch ohne Abweichung) — beantwortet von
`IdeBufferConflict`/`IdeBufferText` in `src/ide/lm.tools.ide.pas`
(`TBufferStateJob` mit `WantText`, ueber `RunOnMainThread`). Antworten jetzt:
`write_file` → `refused: … force=true … save_all … editor_revert …`;
`edit_file` → will `base` (`buffer`/`disk`), sagt `base="disk" is not possible
here` wenn es keine Plattendatei gibt; `read_file` → Hinweis auf die Abweichung
und `view="buffer"` fuer die Editorfassung. Die Suche (`find_usages`) liest
ebenbei auch einen **gespeicherten** Editor aus dem Puffer, wenn der Aufrufer
`view`/`base` will — vorher endete das bei `the IDE holds no editor text for …`.

**3) Zwei Zugriffsfehler, die die IDE statt einer Antwort hatten.** (a)
`rename_symbol` mit mehrdeutigem Namen verliess seinen `try` vor
`ctfiles := TStringList.Create;` — das `finally` gab einen unverwerteten Zeiger
frei (Access Violation, vorher schon in `CTRenamingSymbol` mit `held`). (b)
`project_info` las `unres.Count` **nach** `unres.Free` im `finally` — live:
`tool project_info failed: main-thread action failed: EAccessViolation: Access
violation`. Beide behoben; der statische Pruefer (`check_sources.sh`, vor
`compile_mcp.sh` und `run_tests.sh`) hat dafuer zwei Regeln: Objekt nur im `try`
erzeugt, immer im `finally` frei (Regel 3) und **nach** dem `finally` noch
benutzt (Regel 4). Regel 4 ist bewiesen, indem der Fehler in einer
Quelle-Kopie wieder eingebaut wurde: `FEHLER (stille Quelle):
…/lm.tools.ide.pas:191: unres wird im finally freigegeben und danach noch
benutzt — Zugriff auf Freigegebenes`, Rueckgabe 1; am echten Quellbaum bleibt
sie still.

**4) `project_info` loest dieselben Namen.** `resolved`, `exists` auf dem
aufgeloesten Pfad, `in_ide_buffer_only`, `units_not_found` und `data_note` fuer
das nie gespeicherte Projekt. Live vorher/nachher: Einheiten `unit1.pas` /
`project1.lpr` mit `exists: false` → jetzt `resolved:
"/home/muckl/tmp/unit1.pas"` / `"/home/muckl/tmp/project1.lpr"`, `exists: true`.

**5) `open_file` hielt eine Datei fuer nicht oeffnbar, die es gibt.** Mit einem
nie gespeicherten Projekt schlug `DoOpenEditorFile(…, [ofAddToProject, …])` fehl
(`could not open /home/muckl/tmp/lm_live/guard.pas`, waehrend ein schon offener
Editor `opened:` meldete). Es probiert jetzt ohne `ofAddToProject` weiter und
meldet nachgemessen denEditor-Namen der IDE (`opened: … (asked as: …)`);
`ModalResultName` nennt die IDE-Antwort in der Fehlermeldung. Compile-Fehler auf
dem Weg: die Flag-Menge ist `TOpenFlags`, nicht `TEditorFileOptions`
(`lm.ideapi.pas(670,10) Error: Identifier not found "TEditorFileOptions"`).

**Nachweis.** Kopflos: `./check_sources.sh` still, `./run_tests.sh` → **67
Tests, 0 Fehler, 0 Fehlermeldungen** (neu: Mehrdeutigkeits-Faelle der
Kandidatenliste, `write_file`-Ablehnung, `edit_file`-Rueckfrage und
`base="buffer"` an einem gespeicherten Editor, `read_file view="buffer"`),
`./compile_mcp.sh` OK, `./smoke_mcp.sh` OK. Live (IDE aus `/tmp/lazsrc_mcp`
neu gebaut, `install_ide.sh --yes`, Log `lm_install13.log`/`lm_install14.log`/
`lm_install15.log`, Binary nach `~/.lazarus/bin/lazarus`): die obigen
Antworten samt `ambiguous_files`, `found_via_ide_open_files_history`,
`text_matches_from_unsaved_buffers: 2`, `unsaved_buffer_files[
"/home/muckl/tmp/lm_live/ghost_clean.pas"]`; am Projekt des Nutzers wurde nichts
geaendert (`Form1` in `unit1.pas` 2× und `project1.lpr` 1×, kein
`Hauptformular`).

**Wegwerfobjekte.** Die Mehrdeutigkeit wurde mit Dateien im IDE-Arbeitsverzeichnis
nachgewiesen (`/home/muckl/project1.lpr`, `/home/muckl/unit1.pas`) und die
Puffer-Probe unter `/home/muckl/tmp/lm_live/` (`guard.pas`, `clean_edit.pas`,
`ghost_clean.pas`, `rn_demo.pas`, `plain.txt`); aufraeumen laeuft ueber
`editor_close` vor dem Loeschen, sonst fragt die IDE beim Schliessen modal nach
(Punkt 7). Der Helfer `/home/muckl/lmcall.sh` (MCP-Aufruf ueber HTTP mit Session
— pi's eigener MCP-Client war nach jedem IDE-Neustart mit veralteter Session) und
die Logs `lm_install*.log`, `lm_ide_run*.log`, `lm_envoptions.pre-kill.xml`
bleiben im Home-Ordner liegen.

### Echte IDE-Integration aus den Original-Quellen: arbeiten ohne Speicher-Fallstricke (2026-11-15, 22:00 - 2026-11-16, 01:30)

**Auftrag.** "versuche mit dem original sourcecode (gitlab) eine komplette
integration in die ide hinzubekommen ohne probleme mit nicht gespeicherten
dateien - es muss einfach sein damit zu arbeiten ohne fallstricke. immer
speichern nach jeder änderung ist kacke."

**Quelle und Bau.** Lazarus-Tag `lazarus_4_8` nach `/home/muckl/src/lazarus_4_8`
klont (anonymous HTTPS geht nur auf den `freepascal.org`-Gruppenpfaden;
`gitlab.freepascal.org` loest hier nicht auf), komplette FPC-Quellen
`release_3_2_2` nach `/home/muckl/src/fpc_3_2_2`. IDE aus dem Originalbaum gebaut
(`make bigide`), das eigene Paket bekommt Suchpfade auf die **gebauten** Einheiten
(`/home/muckl/src/lazarus_4_8/ide/packages/{ideproject,ideutils,ideconfig,
idedeb...ger,idepackager}/lib/x86_64-linux/gtk2` und
`units/x86_64-linux/gtk2`) — mit `$(LazarusIDE)`/`$(LCLWidgetType)`-Makros oder
nur `<PackageName Value="IdePackager"/>` im .lpk heisst es
`Can't find unit Project` / `Can't find unit InputHistory`. Damit ist der Zugriff
auf `TProject`, `TUnitInfo` und `WriteProject` moeglich, den die Basis-Klassen
aus `components/buildintf` nicht hergeben.

**Nichts wird mehr implizit gespeichert.** `DoSaveAll([])` ist aus dem
Schreib-Hook, `EditorSave` und `save_all` verschwunden; ein Wechseln geht in den
offenen Editor (Undo bleibt, "geaendert"-Zeichen stimmt), `save_file` ist der
einzige Zwang auf die Platte und traf live genau eine Datei (zwei dreckige
Editoren: `saved: /home/muckl/tmp/unit1.pas`, der andere blieb
`modified true`, seine Plattendatei unveraendert).

**Neue Werkzeuge.** `save_file` (eine Datei) und `save_project_as(dir, base,
confirm)`: schreibt jede virtuelle Einheit, haengt sie mit
`nb := CodeToolBoss.LoadFile(tgt, False, False); ui.Source := nb;` an die
Projekteinheit, schreibt das .lfm und macht mit `prj.ProjectInfoFile := lpi` und
`prj.WriteProject([pwfIgnoreModified], '', nil)` ein echtes Projekt daraus -
**ohne** Dialog. Live: aus dem nie gespeicherten project1 wurde
`project_file: /home/muckl/tmp/project1.lpi`, Einheiten absolut, `build_project`
danach `success true`.

**Warum nicht anders.** Den CodeTools-Puffer umbenennen (`cb.Filename := tgt`)
blutet mit Zugriffsfehler: `TCodeCache.OnBufferSetFileName`
(`components/codetools/codecache.pas:891`) loescht ueber
`FItems.Find(FindFile(OldFilename))` und fuer einen nackten Namen ist das `Find(nil)`
(`EAssertionFailed: TNameToItemTree.Find(Nil) (10028)`). `TUnitInfo.SetFilename`
ist protected und wirft `LazTracer.RaiseGDBException('TUnitInfo.SetFilename
Source<>nil')`, solange eine Quelle haengt.

**Stattdessen: ablehnen, nie nachfragen lassen.** `VirtualProjectWorkNote` und
`UnsavableWorkNote` in `src/ide/lm.ideapi.pas` lassen `save_file`, `save_all`,
`open_project`, `close_project`, `project_add_file`, `project_remove_file`,
`add_search_path` und `build_project` bei einem Projekt ohne Projektdatei ehrlich
ablehnen (build nennt die dreckigen Editoren namentlich). Live: kein einziges
Dialogfenster (`wmctrl -l | grep -c speichern` = 0), vorher stand dort
"Projekt project1 speichern (*.lpi)". `editor_close` fragt nicht mehr die IDE,
sondern will `discard_changes=true`.

**Vier weitere Fehler, die der laufende Betrieb zeigte.** (a)
`TBufferStateJob` suchte den Editor mit dem exakten Namen und sah den nackten
Namen nie - Hinweis auf die Editorfassung fehlte; jetzt `EditorIndexOfSameFile`.
(b) `EditorCloseAt` las `ed.FileName` nach `DoCloseEditorFile` ->
Zugriffsfehler in `save_project_as`; davor gelesen, und `check_sources.sh` hat
dafuer jetzt Regel 5 (meldet die Kopie absichtlich kaputt:
`/tmp/chk_bug2/ide/lm.ideapi.pas:542: ed wird nach DoCloseEditorFile noch
benutzt`). (c) Ein nackter Name traf den ersten Editor mit demselben Tragenamen;
`EditorBaseNameCandidates` zaehlt, und mehrere Treffer sind kein Treffer
(`hits > 1 then Result := -1`). (d) `open_file` hat die Datei ins Projekt
eingetragen, ohne es zu sagen (LIMITATIONS Punkt 17) - jetzt wird die
Projektliste vor/nach verglichen und die Antwort nennt es.

**CodeTools sehend gemacht.** `FPCSourceDirectory` auf
`/home/muckl/src/fpc_3_2_2` gestellt: `find_definition` auf `TStringList` liefert
`defined at /home/muckl/src/fpc_3_2_2/rtl/objpas/classes/classesh.inc:816:3`,
`find_usages` auf `Form1` liefert `count: 2` von CodeTools (vorher `count: 0`
plus zwei Wortfunden, weil `unit not found: ObjPas`).

**Beleg.** `./check_sources.sh` still, `./compile_mcp.sh` OK,
`./run_tests.sh` → **67 Tests, 0 Fehler, 0 Fehlermeldungen**, `./smoke_mcp.sh`
OK, und die Live-Folge oben. Die IDE des Nutzers laeuft jetzt mit dem aus den
Originalquellen gebauten Programm (`~/.lazarus/bin/lazarus`, Vorversionen als
`lazarus.pre-fix-1253`, `lazarus.pre-official`, `lazarus.old` daneben).

### Weiter offen

1. **Installation ins echte Profil `~/.lazarus`** — erledigt am 2026-11-14
   gegen 13:45/14:05: der Nutzer waehlte auf die Nachfrage, wie der Fix zu
   pruefen sei, "Deine echte IDE neu bauen". Das Paket sitzt in
   `~/.lazarus/packagefiles.xml`, das neugebaute IDE-Binary liegt in
   `~/.lazarus/bin/lazarus` (das alte als `lazarus.pre-fix-1253` behalten,
   Profil-Backup `~/.lazarus.bak`), der Dienst laeuft auf 127.0.0.1:4571.
   Vorgefuehrt wie beschrieben: `LAZARUS_CONFIG_DIR=$HOME/.lazarus
   LAZARUS_DIR=/tmp/lazsrc_mcp ./install_ide.sh --yes` (Quelle-Kopie, weil
   `/usr/share/lazarus/4.8.0` nicht beschreibbar ist). Achtung: das Skript legt
   das Binary neben der Quelle ab — der Startpfad des Nutzers
   (`~/.lazarus/bin/lazarus`) bleibt unveraendert, er muss kopiert werden.
   Rueckweg `./uninstall_ide.sh`.

## Gliederung aus Mustertext: `code_outline` (2026-11-16)

Ein Werkzeug weniger auf der Liste der Luecken: `code_outline` gliedert eine
Quelldatei — Kopf, Abschnitte, uses-Namen, Typen, Routinen, globale Groessen, mit
Zeilennummern. Die Gliederung sitzt in der Kern-Einheit (`PascalOutline` in
`src/core/lm.textscan.pas`) und ist damit ohne IDE pruefbar; das Werkzeug in
`src/ide/lm.tools.code.pas` holt den Text durch die IDE (`SourceTextForScan`),
sieht also einen ungepeicherten Editor so, wie er auf dem Schirm steht, und sagt
mit `origin`, woher der Text kam.

Gemessen an einer eigenen Einheit (`/home/muckl/lazagent_mcp/src/core/lm.textscan.pas`):
`{"counts": {"routines": 27, "types": 1, "uses_names": 2, "globals": 1,
"sections": 2, "other": 1}, "truncated": false}` mit `unit lm.textscan | 19
header unit`, `section interface | 23`, `type TWordCols | 32 interface array`,
`section implementation | 102`, `global DECL_KEYWORDS | 106 implementation const`
und 27 Routinen samt ihrem Abschnitt. Am Konsolen-Projekt
`/home/muckl/tmp/lmcon/lmcon.lpr` (ein Programm ohne Abschnitte) steht bei allen
Eintraegen `scope: "file"` und beim Kopf `detail: "program"` — die Abschnitte
einer Datei sind also nicht erfunden.

Vier Fallen, jede mit einem Fall in `tests/test_mcp.lpr` festgehalten (Tests
jetzt 70, alle gruen):

1. **Erklaerung vor `implementation` gesetzt, nicht in den interface-Teil** —
   der Compiler las die Folge als Koerper: `lm.textscan.pas(584,1) Fatal: Syntax
   error, "BEGIN" expected but "END" found`.
2. **Zeichenketten-Inhalt muss weg** — sonst zaehlt `in '"'"'lm.other.pas'"'"'`
   aus einer uses-Klausel als Name (`uses name lm.other, not the file name`).
3. **Eine uses-Klausel mit mehreren Namen auf einer Zeile** — vorher wurde beim
   ersten Namen bis zum Semikolon abgeschnitten und die restlichen Namen
   verschwanden; jetzt werden die Namen vor dem Semikolon gesammelt, eine
   klausel ueber mehrere Zeilen bleibt in Ordnung.
4. **Eine Erklaerung im interface oeffnet keinen Koerper** — sonst bleibt
   `inRoutine` ab der ersten Deklaration an, und lokale Groessen der spaeteren
   Routinen gelten als global (`global var`-Faelle schlugen fehl). Dazu kommt
   ein globaler `var`/`const`-Block, dessen Namen erst in den Zeilen danach
   stehen.

Grenze, die der Antworttext selbst nennt: keine Memberschaft einer Klasse, keine
Aufloesung von Units — fuer eine gesicherte Deklaration bleibt `find_definition`
der Weg (Punkt 2 in `LIMITATIONS.md`).

## Debugger-Runde im laufenden IDE-Betrieb (2026-11-16)

Der Debugger ist nicht mehr nur Kommando-Stufe. Neue Einheit
`src/ide/lm.dbg.pas` (mit ehrlichem Ersatzzweig, wenn die IDE-internen Einheiten
fehlen) redet mit `DebugBossManager`/`TBaseDebugManager`; neue Werkzeuge in
`src/ide/lm.tools.ide.pas`. Zusammen mit `debugger_state` und
`debugger_frames` sind es jetzt 21 Debugger-Werkzeuge und 65 Werkzeuge insgesamt:

`debug_state`, `debugger_state`, `debug_breakpoint`, `debug_run`,
`debug_run_to_cursor`, `debug_step_to_cursor`, `debug_pause`,
`debug_step_over`, `debug_step_into`, `debug_step_out`, `debug_stop`,
`debug_detach`, `debug_attach`, `debugger_processes`, `debugger_frames`,
`debugger_select_frame`, `debugger_locals`, `debugger_evaluate`,
`debugger_values`, `debugger_set`, `debugger_threads`, `debugger_registers`,
`debugger_events`, `debugger_console`, `debug_console_input` — und fuer die
Fenster der IDE `ide_windows`, `ide_close_window`.

### Bewiesen (Wegwerf-Projekt `/home/muckl/tmp/lmcon`, Haltepunkt Zeile 14)

* `debug_run` → `debugger_state`: `{"state": "paused", "allowed_commands":
  ["run","stop","step_over","step_into","step_out","step_to_cursor",
  "run_to_cursor","detach","evaluate","modify","step_over_instruction",
  "step_into_instruction","send_console_input"], "debugger_backend":
  "FpDebug internal Dwarf-debugger", "execution_point_file": "lmcon.lpr",
  "execution_point_line": 16}`. Das Programm ist ein echter Prozess
  (`pgrep -a lmcon` → `274267 /home/muckl/tmp/lmcon/lmcon`). Kein einziges
  IDE-Fenster blieb zurueck (`wmctrl -l | grep -ci "running your"` → 0).
* `debugger_frames` → `{"index": 0, "is_current": true, "function":
  "AddUp(1, 10, '')", "file": "lmcon.lpr", "line": 14}` … `frame_count: 5`.
* `debugger_locals` → die Werte des Rahmens: `a=1`, `b=10`, `tag=`, `sum=11`,
  `twice=0`, dazu `$result`/`ADDUP`/`RESULT` (uninitialisierte 32766) und ein
  `note`. Der Weg dafuer fuehrt ueber `m.Locals.CurrentLocalsList` vor
  `m.Locals.LocalsList` — die Liste fuellt die IDE beim Halt selbst.
* `debugger_set {"expression":"sum","value":"42"}` und kurz darauf
  `debugger_evaluate {"expression":"sum"}` → `{"ok":"yes","type":"LongInt",
  "text":"42"}`; `a+b` → `11`. Auch die Fehlermeldung des Debuggers kommt
  unveraendert durch (`Identifier not found: "ParamCount" at start of
  expression`).
* `debugger_threads` → zwei Threads mit `thread_id`, `os_thread_id`, `number`,
  `name`, `state`, `top_function`, `current`.
* `debugger_select_frame {"index":1}` → `is_current` wandert wirklich (nachgelesen).
* `debug_run_to_cursor`/`debug_step_to_cursor` auf Zeile 16 → Halt auf Zeile 16,
  im zweiten Durchlauf `AddUp(2, 10, '')` mit `sum=12`. Noetig dafuer war
  `TLMIdeApi.EditorPlaceCaret` (`src/ide/lm.ideapi.pas`): die IDE laeuft bis zur
  Caret-Zeile des Editors, den sie anspaeht, und `OpenFile` springt nicht, wenn
  die Datei schon offen war — gemessen hielt sie vorher an der alten Caret-Zeile.
* `debugger_events` → die Spur des ganzen Laufs seit IDE-Start
  (`none -> idle -> stopped -> starting -> running -> paused -> …`), weil
  `DbgWatchNow` in `RegisterIdeTools` das Zustands-Abo gleich bei IDE-Start
  anmeldet.
* `ide_windows` → `window_count: 11` mit Klassen wie `TMainIDEBar`,
  `TBreakPointsDlg`, `TPseudoConsoleDlg "Console In/Output"`;
  `ide_close_window {"index":6,"confirm":true}` → das Assembler-Fenster ist weg,
  `window_count: 10`. Ohne `confirm` und am Hauptfenster lehnt das Werkzeug ab
  (beides gemessen).

### Was der Runde vorausging (die zwei Ursachen des festgefahrenen Starts)

Der alte Befund aus Punkt 4 — Fragefenster `Running your application with
debugger`, kein Prozess, Anfrage laeuft durch — hatte zwei Ursachen, beide
behoben und gemessen: synchroner Start im Hauptthread (heute
`StartCommandDeferred`/`DebugStartDeferred` aus einem `TDeferredCmdThread`) und
das Debug-Info-Format (die IDE bricht den Start still ab, wenn ihr
Dwarf-Debugger `dsDwarf2/dsDwarf2Set/dsDwarf3` verlangt — `ide/main.pp:7360`
und `ide/main.pp:7723`). Die Pruefung heisst `DbgBlockingQuestion` und nennt den
Weg (`project_options` mit `debug_info_type`, seit dieser Runde auch als
Schluessel lesbar und setzbar: `debug_info_type`, `external_debug_info`).

### Gebliebene Luecken (begruendet, nicht versprochen)

Roh-Register (Punkt 18), Konsole des Programms (Punkt 19 — die IDE richtet sie
nur fuer einen Debugger ein, der sie unterstuetzt, `ide/debugmanager.pas:
InitPseudoTerminal`), Prozessliste zum Anhaengen (Punkt 20), Callstack eines
Halts erst eine Spur spaeter (Punkt 21), und der geerbte MCP-Port des
gestarteten Programms (Punkt 22).


## Die IDE-Pruefung laeuft durch (2026-11-16)

`tests/live_ide_check.py` und `run_live_check.sh` sind jetzt der End-zu-End-Beweis
der IDE-Steuerung: ein Hilfsprojekt unter `/tmp`, oeffnen, bauen, Haltepunkt,
anhalten, ansehen, setzen, weiter, stoppen — 23 Pruefungen, alle erfuellt, der
ganze Lauf in fuenf Sekunden gegen eine warme IDE (gemessen 09:58:14 bis 09:58:19,
`OK: die Pruefungen gegen die laufende IDE sind erfuellt`).

Was die Runde gebracht hat, gemessen:

* `open_project` und `close_project` nehmen `discard_unsaved`. Ohne das war ein
  autonomer Lauf nach einem IDE-Start ohne Projekt ausgesperrt: die IDE haelt
  dann ihr eigenes Standardprojekt (`name: "project1"`, `project_file: ""`,
  `project1.lpr` mit `exists: false`), und beide Werkzeuge verweigerten es, weil
  die IDE sonst einen Speicherdialog zeigt. Gemessen: `close_project
  {"discard_unsaved":true}` → 'project closed', danach oeffnet `open_project`
  sein eigenes Projekt, `project_info` meldet 'no project is open in this IDE'.
* `debug_breakpoint` sagt, wenn eine Datei zum offenen Projekt gehoert oder
  nicht. `TLMIdeApi.BreakpointFileNote` (in `src/ide/lm.ideapi.pas`) vergleicht
  den genannten Pfad mit den Projektdateien und antwortet sichtbar, wenn der
  Haltepunkt nie halten kann: 'the open project does not build this file at all,
  so the debugger will not stop in it. What the project carries: project1.lpr,
  unit1.pas.' — das ist die haeufigste stille Sackgasse agentischer Laeufe.
* Die Pruefung selbst war zweimal schuld, nicht die IDE: (1) ihr Warteluft las
  `debugger_state` milliseconds nach `debug_run` und hielt das dort stehende
  `stopped` fuer das Ende — gemessene Folge ist `running` → `paused`; (2) sie
  las Ausdrueke unter dem falschen Schluessel, die Antworten heissen
  `{"answers": […]}` (`debugger_values`, `debugger_locals`), nicht `values`/
  `locals`. Seit dem Wechsel haelt die Pruefung in fuenf Sekunden durch.
* Antworten, wie sie wirklich aussehen: `debugger_evaluate` → `{"started":
  "asked; the debugger answers in its own time …"}`, eine Sekunde spaeter
  `debugger_values` → `{"answers": [{"at": "09:48:39", "ok": "yes", "type": "",
  "text": "3"}]}`; `debugger_set` → `{"done": "the debugger was told to set
  sum := 42; …"}`; nach `debug_stop` ist `debugger_state` `stopped` mit
  `allowed_commands: ["run", "step_over", …]`.
* Kein Lauf wartet ohne Frist (auf Zuruf): `run_live_check.sh` mit
  `LM_LIVE_TIMEOUT` (900 s) und im Programm `LM_LIMIT_SEC` (600 s) — jede
  Warteluft bricht dort ab und jede HTTP-Anfrage kappt sich auf die
  Restzeit (`left_sec()`); `smoke_mcp.sh` curlt mit `-m 20`, `run_e2e.sh` holt
  seine Sonde mit `stop_pid` spaetstens nach zehn Sekunden per SIGKILL. Beweis:
  `LM_LIMIT_SEC=3 ./run_live_check.sh` endet nach 4 s mit rc 1 und der Zeile
  'die Frist des Laufs reichte aus (lauf dauerte 3 s von 3 s)'; gegen einen
  toten Port endet der Lauf nach 1 s mit rc 2 und einer klaren Meldung.
* Zwei Fallen sind dokumentiert (LIMITATIONS 24-26): die Elementnamen eines
  handgeschriebenen `.lpi` (`<Linking><Debugging><DebugInfoType>` und
  `<Other><CustomOptions>`; falsch geschrieben bedeutet still `auto` und damit
  eine DWARF-Verweigerung bei jedem Start), `stopped` direkt nach dem Start
  (Punkt 25), und das Fenster 'Ausfuehrung beendet', das ein von selbst endendes
  Programm hinterlaesst — sichtbar mit `ide_windows`, wegzuraeumen mit
  `ide_close_window`.

## Register im Halt: der Weg zum Lieferanten des Debuggers (2026-11-16)

Punkt 18 von `LIMITATIONS.md` hielt Roh-Register fuer eine Luecke, weil die IDE
ihre Registerliste nur fuer ihr eigenes CPU-Fenster fuellt. Sie ist geschlossen.

Der Lieferant, den die IDE beim Start an ihren Monitor haengt
(`ide/debugmanager.pas:3674 FRegisters.Supplier := FDebugger.Registers;`), kann
die Werte selbst. Die Liste der IDE dient weiter als erster Zugang; wenn sie
leer bleibt, wird gefragt:

    regs := rl[tid, frm];            { TRegistersList: Entries[Faden, Rahmen] }
    m.Registers.Supplier.RequestData(regs);
    if regs.DataValidity = ddsValid then ...   { regs.Entries[i]: TRegisterValue }

Der eingebaute Dwarf-Debugger fuellt das aus dem Faden
(`TFPRegisters.RequestData`, `fpdebugdebugger.pas:2461`): Rahmen 0 ueber
`thr.RegisterValueList` in seinem eigenen Debug-Thread, hohere Rahmen aus
`thr.CallStackEntryList[rahmen].RegisterValueList`. Das Werkzeug kann beides
waehlen: `thread_id` (ohne Angabe bis zu vier Faden) und `stack_frame` (ohne
Angabe der aeusserste).

Messung gegen die laufen IDE (Installation dbg28, Port nach 13 s): die
IDE-Pruefung meldet `ok   debugger_registers meldt echte Registerwerte` und geht
danach in etwa fuenf Sekunden durch (rc 0).

Drei Fallen auf dem Weg: Das Zaehlstueck `TDebuggerDataState` mit `ddsValid`
liegt in der Unit `LazDebuggerIntf`, nicht in `LazDebuggerIntfBaseTypes` — ohne
den uses-Zweig `lm.dbg.pas(820,31) Error: Identifier not found "ddsValid"`. Der
erste Durchgang ueber die IDE-Liste darf wertlose Eintraege mitzaehlen, sonst
verhindert eine Liste ohne jeden Wert den zweiten Weg (`if not rv.HasValue then
Continue;`). Und das edit-Werkzeug lehnt einen Aufruf mit mehreren Aenderungen
komplett ab, wenn auch nur ein Anker nicht passt — nichts davon wird angewandt;
danach gingen drei Ersetzungen in einem python-Schritt.

## Rahmenweise Register und der eigene Ordner pro Lauf (2026-11-16)

Die Registerfrage hat zwei Ebenen, und die zweite war eine ueberraschung: Der
erste Durchgang durch die Liste der IDE (`rl.EntriesByIdx`) liefert die Werte, die
ein frueherer Lauf dort hinterlassen hat — auch dann, wenn `stack_frame` auf 1
gestellt war. Der gewuenschte Rahmen waet nie gefragt worden. Der Durchgang haengt
deshalb an der Bedingung `if aFrame < 0 then`; wer einen Rahmen nennt, bekommt
ihn vom Lieferanten. Gemessen nach dem Neubauen (dbg30, `install rc=0`, Port nach
11 s): Rahmen 0 `{"name": "rax", "value": "4725792", "thread_id": 304263,
"stack_frame": 0}` und Rahmen 1 `{"name": "rax", "value": "0", "thread_id":
304263, "stack_frame": 1}` — verschiedene Werte, also echte Rahmenarbeit.

Daneben steckte in der IDE-Pruefung ein Selbstfall: Sie schrieb ihr Hilfsprojekt
immer an denselben Pfad, und die IDE fragte beim Bauen
'Dateien auf dem Datenträger wurden geändert:' — `build_status` sagte das mit
`modal_dialog` auch, der Bau stand 603 s (`elapsed_ms: 603785`). Geschlossen wurde
das Fenster ueber `ide_windows` (`kind: 'a question that waits for an answer'`) und
`ide_close_window`, der Bau lief danach durch. Weg der Pruefung: ein Ordner pro
Lauf (`/tmp/lm_live_check/lauf-<zeit>`, LM_WORK_DIR stellt ihn frei), alte Laeufe
wegraeumen, und vor dem Oeffnen die letzte Sitzung mit `close_project` und
`discard_unsaved` schliessen. Danach blieb der Bau bei etwa einer Sekunde.

Letzte Messung der Runde: 26 Pruefungen gegen die laufen IDE, alle `ok`,
10:53:13 bis 10:53:19, rc 0. Die Punkte heissen jetzt auch 'ein Projekt aus der
letzten Sitzung ist aus dem Weg' und 'debugger_registers fuer Rahmen 1: Werte oder
eine Begruendung'.

## Formate, Programme und die offene Konsole (2026-11-16)

`debugger_registers` bekam `format`. Der Enum der IDE heisst
`TRegisterDisplayFormat = (rdDefault, rdHex, rdBinary, rdOctal, rdDecimal, rdRaw)`
(`components/debuggerintf/dbgintfdebuggerbase.pp:685`), aber der eingebaute
Dwarf-Debugger bietet pro Register nur `default`: gemessen
`{"name": "rax", "formats": "default", "other_forms": "hex $00481C20, bin 10010000001110000100000",
"value": "4725792", "thread_id": 305656, "stack_frame": 0}`. Hex, Oktal, Dezimalk
und Binary rechnet das Paket jetzt selbst (`DbgNumberFromText`, `DbgToBin`), weil
`ValueObjFormat[fmt]` laut Quelle ('Only use for setting data') nur zum Schreiben
da ist und `IntToBin` es in SysUtils nicht gibt
(`lm.dbg.pas(172,45) Error: Identifier not found "IntToBin"`).

Die leere Prozessliste ist eine Aushilfe, keine Luecke mehr: `debugger_processes`
liest `/proc` (300 Eintraege gemessen, Felder `pid`, `program`, `command`) und
Kennzeichnet die Herkunft doppelt — im Feld `source`
('the operating system (/proc), not the debugger') und in einer `note`. Der erste
Versuch hatte den Hinweis in `aErr` gestellt und die Antwort kam als
`isError: true` ohne Liste: In `TLMTool.Body(aArgs; out aErr)` bedeutet ein
nicht-leerer zweiter Parameter eine Fehler-Antwort, kein Notizfeld. Neu deshalb
`DbgProcessArray(out aErr, aNote: string)` und `if note <> '' then o.Add('note', note);`
(dabei fiel ein nicht initialisiertes `note` auf, jetzt `note := '';` im Kopf des
Werkzeugrumpfs).

Anhaengen ist jetzt beim Namen genannt, was der Debugger zuruecklaesst: Im bereiten
Zustand `idle` (erlaubte Kommandos `['run', 'step_over', 'step_into', 'run_to_cursor',
'attach']`) nahm die IDE die UEbernahme eines `sleep 420` an, der Zustand blieb `idle`,
der Prozess lief weiter, es kam weder Absage noch Fehlerfenster; waehrend einer
laufenden Sitzung war die Antwort leer. `DbgAttach` sagt deshalb ausdruecklich, dass
der Debugger nichts meldet, und der attach-Zweig wandelt eine leere Antwort in einen
Satz um. Im Zustand `none` verweigert weiterhin das Paket
('this debugger cannot take over a running program in its current state (state: none)').

Die Konsole ist keine Paketluecke: `function TDebuggerIntf.GetPseudoTerminal` gibt
`nil` (`components/debuggerintf/dbgintfdebuggerbase.pp:5704`), ein Pseudo-Terminal
erzeugt im ganzen Quelltext nur der GDB-/MI-Debugger
(`components/lazdebuggergdbmi/gdbmidebugger.pp:8636`), und
`TDebugManager.InitPseudoTerminal` (`ide/debugmanager.pas:2011`) hat in 4.8 einen
auskommentierten Rumpf. `HasConsoleSupport` ist einkompiliert
(`{$IFDEF linux} {$DEFINE DBG_ENABLE_TERMINAL} {$ENDIF}` in
`ide/packages/idedebugger/debugger.pp:38`) — es liegt am Debugger, nicht am Bau. Ein
fruherer Eintrag in dieser Datei behauptete, die Konsole habe Text geliefert; die
Quellen und die neue Messung (`debugger_console` → leer plus Begruendung) widerlegen
das. Die IDE-Pruefung haelt den Zustand als Punkt fest, damit eine kuenftige IDE mit
Konsole nicht unbemerkt bleibt.

Versteckter Fallstrick an der Verpackung: Die IDE schreibt `lazagent_mcp.lpk` beim
Einbau um, und die Versionszeile faellt dabei weg — der Commit, der `0.3` gesetzt
hatte, enthielt am Ende weder `<Version Value="0.3"/>` noch `<APIVersion Value=""/>`.
Dagegen traegt `install_ide.sh` die Version jetzt nach (`PKG_VERSION`, gemessen:
'Paketversion in lazagent_mcp.lpk nachgetragen: 0.5'), und die maschinenlesbare
Antwort kommt aus dem Paket: `MCP_SERVER_VERSION` in `src/ide/lm.controller.pas`
geht in `serverInfo.version` ein, gemessen `"version" : "0.5"` beim `initialize`.

Stand am Ende der Runde: 29 Pruefungen gegen die laufen IDE, alle `ok`, rc 0
(`/tmp/lm_live20.log`), `Tests 70 0 0`, beide Compilienachweise OK,
`git describe --tags` nach diesem Commit auf `v0.5`.

## Rahmen anfordern statt warten (2026-11-16)

Der Callstack eines frischen Halts war bisher Glueck: die IDE holt Rahmen nur
fuer ihre eigenen Fenster, und `debugger_frames` konnte im ersten Blick leer
antworten (LIMITATIONS Punkt 21). Das Paket fordert die Rahmen jetzt selbst an.

Weg: in `DbgFrameArray` (src/ide/lm.dbg.pas) wird ein Stapel mit `Count <= 0`
per `st.PrepareRange(0, 24)` beim Debugger angefordert — derselbe Ausloeser, den
die IDE intern benutzt (`components/lazdebuggers/lazdebuggerfp/fpdebugdebugger.pas:813`
`UpdateCallstack_DecRef;  // This trigger PrepareRange`, die auskommentierte IDE-Zeile
`// FCallstack.PrepareRange(0, Min(CList.Count, 10));` ebd.:796). Oeffentlich sind
`PrepareRange`, `Count`, `CurrentIndex` und `Entries[]` an `TCallStackBase`
(`components/debuggerintf/dbgintfdebuggerbase.pp:902-921`). Bleibt der Stapel leer,
heisst die Antwort jetzt: 'the frames were asked of the debugger just now; they
arrive in its own time, so call debugger_frames once more. debugger_state already
names the line the program stands on ('execution_point_line').'

Absichtlich nicht gebaut: das Anstossen im Zustands-Abo (`TDbgWatcher.StateChanged`).
Das Laeuft in einem fremden Thread, und die IDE assertet an mehreren Stellen den
Hauptthread (`fpdebugdebugger.pas:820 assert(system.ThreadID = classes.MainThreadID…)`);
ein Fehlgriff dort faehrt die IDE fest, und der Preis waehrend der Entwicklung war
bereits hoch genug.

Messung nach dem Neubau (dbg35, install rc 0, 0 Errors/Fatals, Port nach 11 s):
die IDE-Pruefung meldet 'Rahmen nach 1 Versuch(en): ["AddUp(1, 10, '')", "$main",
"FPC_SysEntry+12", "SI_PRC_$$__FPC_PROC_START+72", …]' und laeuft voll durch —
`timeout 400 ./run_live_check.sh` → rc 0, 29 Pruefpunkte ('OK: die Pruefungen gegen
die laufende IDE sind erfuellt'), dazu 'Konsole sagt: the debugger behind this IDE
sets the program no console to read: …'.

Fallstricke dieser Runde: ein python-Patch setzte `elif` in Pascal
(`lm.dbg.pas(488,5) Fatal: Syntax error, ";" expected but "identifier ELIF" found`)
— Pascal schreibt `else if`; und ein ausgegliederter print in der Pruefung kam vor
seiner Variable zu stehen (`UnboundLocalError: cannot access local variable 'names'`),
wodurch die IDE-Pruefung mit rc 1 abbrach, obwohl die IDE einwandfrei geantwortet
hatte. Beide Male war die Meldung des Prueflaufs genauer als jede Vermutung ueber
die IDE.

## Die Pruefung stellt ihre eigene IDE her (2026-11-16)

Bisher verlangte `run_live_check.sh` eine von Hand gestartete IDE auf 4571. Jetzt
kann sie sich ihre Umgebung selbst bauen: `LM_SCRATCH_IDE=1 ./run_live_check.sh`
startet eine IDE in einer eigenen Ablage (`LM_SCRATCH_PCP`, Default
`/tmp/lm_pcp_check`) auf einem eigenen Hafen (`LM_PORT`, Default 4599), laesst den
Prueflauf gegen sie laufen und beendet sie am Ende wieder (SIGTERM, maximal zehn
Sekunden, dann SIGKILL).

Weg dafuer: die Einstellungsdateien der echten Ablage werden kopiert (nur
`*.xml`/`*.cfg` in der ersten Ebene, keine Bauordner), der MCP-Dienst der neuen
IDE wird durch `<Ablage>/lazagent_mcp/config.json` mit `port` und `autostart`
gesetzt (`TLMConfig.FromJSON` in `src/ide/lm.config.pas` liest `enabled`, `port`,
`token`, `autostart`, `read_only`, `allow_non_loopback`, `log_level`), und die
Logdatei der Hilfs-IDE kommt ueber `LAZAGENT_MCP_LOG` nach `/tmp/lm_scratch_ide`.

Zwei Fallstricke, beide gemessen und beide behoben:

1. Die IDE vergleicht in `ide/main.pp:1307-1345` das laufende Programm mit dem in
   `environmentoptions.xml` gemerkten `LastCalledByLazarusFullPath` und mit
   `<Ablage>/bin/<name>`. Passt keins, erscheint die Frage 'Incorrect
   configuration directory found' (deutsch 'Fehlerhaftes Konfigurationsverzeichnis
   gefunden'), und die IDE bringt keinen Dienst hervor: `/tmp/lm_pcp_man2` mit
   den kopierten Dateien (`LastCalledByLazarusFullPath Value="/usr/share/lazarus/4.8.0/lazarus"`)
   und gestartem `~/.lazarus/bin/lazarus` zeigte genau dieses Fenster, `ss -ltn`
   keinen Hafen, die Pruefung endete nach 120 s mit rc 2. In `~/.lazarus` selbst
   greift die Pruefung nicht, weil dort `<Ablage>/bin/lazarus` dem laufenden
   Programm entspricht. Die Pruefung schreibt den Wert jetzt mit `sed` auf das
   Programm, das sie startet.
2. Ohne diese Korrektur wartet die Pruefung stumm bis zur Frist. Sie schaut
   deshalb alle zwei Sekunden auf die Fenstertitel (`wmctrl -l`) und bricht mit
   der Liste der Fenster ab, wenn einer nach Konfiguration, Assistent, Verzeichnis
   oder Frage klingt. Ausserdem prueft sie vor dem Start, ob der Hafen schon
   belegt ist ('Hafen 4599 ist schon belegt - die Pruefung weiss nicht, wer dort
   antwortet'), weil die IDE ihren Hafen in keiner Antwort nennt.

Messung nach den Korrekturen: `LM_SCRATCH_IDE=1 LM_LIVE_TIMEOUT=600
./run_live_check.sh` → 'Hilfs-IDE in /tmp/lm_pcp_check auf Hafen 4599',
'Hilfs-IDE antwortet nach 2s auf Hafen 4599', 29 `ok`-Zeilen, 'OK: die Pruefungen
gegen die laufende IDE sind erfuellt', rc 0; die Hilfs-IDE war am Ende weg, die
IDE des Benutzers (pid 309986, Hafen 4571) unberuehrt.

Merksatz fuer die naechste Runde: `pgrep -a "bin/lazarus"` findet nichts, weil
`pgrep` gegen den Prozessnamen prueft — `pgrep -x lazarus` ist der Weg, und
`ss -ltnp` nennt den Hafenhalter.

## Rahmen beim Anhalten: der Callstack wird selbst angefordert (2026-11-16)

Die Rahmen waren die letzte Debuggerstelle, die von der Launen der IDE abhing:
ihre Vorratsliste fuellt sich nur, wenn ein IDE-Fenster sie braucht, und die
Pruefung musste einen zweiten Blick riskieren. `DbgFramesArray`
(src/ide/lm.dbg.pas) stellt jetzt die vier Anfragen, die ein Callstack kennt —
`RequestCount`, `RequestAtLeastCount`, `RequestEntries`, `RequestCurrent` an
`m.CallStack.Supplier` — und setzt danach mit `cs.PrepareRange(0, n)` den
gewuenschten Bereich, wobei `n` aus `CountLimited(0)`, `HighestUnknown` und
`LowestUnknown` von `TCallStackBase` folgt (Compilierfehler unterwegs: die
Konstante `DefaultStackDepth` in `baseDebugManager` ist nicht exportiert,
im Paket steht `DEFAULT_STACK_DEPTH = 64`).

Gemessen nach dbg36 (install rc 0, Versionszeile des Pakets wieder eingetragen,
Port nach 15 s): 'Rahmen nach 1 Versuch(en): ["AddUp(1, 10, ...)", '$main',
'FPC_SysEntry+12', 'SI_PRC_$$__FPC_PROC_START+72', …]', 'debugger_frames zeigt
AddUp im obersten Rahmen', 'debugger_registers fuer Rahmen 1: Werte oder eine
Begruendung' mit `{"name": "rax", "value": "0", "thread_id": 312273,
"stack_frame": 1}`; `./run_live_check.sh` rc 0 mit 29 `ok`-Zeilen
(/tmp/lm_live21.log). Nicht gemessen: ein Programm mit zwei Faden (die
`thread_id`-Frage ist gebaut, das Werfprogramm hat einen Faden) und das
Zustaendigkeitsfeld `FrameDataState`, das die Antwort nicht nennt.

## Gliederung mit Klassen-Memberschaft (2026-11-16)

`code_outline` nennt jetzt auch die members einer Klasse: Felder, Konstanten,
Properties und Methoden mit Sichtbarkeit (`private`, `protected`, `public`,
`published`, `strict private/protected`) und der Klasse als Bereich. Gebaut ist
das im Mustertext (`PascalOutline` in `src/core/lm.textscan.pas`), nicht ueber die
CodeTools — deren Gliederungs-API haengt an `simpleparser`, die auf diesem Rechner
weder als Quelle noch als ppu liegt, und `grep -rln "TCodeClassDeclaration = class" .`
im ganzen Lazarus-Baum findet nichts.

Mechanismus: ein Klassenstapel `owners[0..7]` mit `depth`, dazu `vis` (aktuelle
Sichtbarkeitszeile) und `outer` (der Bereich vor der Klasse). Eine `type`-Zeile,
deren zweites Wort `class` ist,oeffnet den Bereich — aber nur, wenn die Zeile mit
`class` endet oder danach etwas anderes als `;` oder `of` kommt: eine
Vorwaertserklaerung (`TFwd = class;`) und ein Metatyptyp (`= class of TObject;`)
oeffnen nichts. Im Bereich werden `public/private/protected/published`, `strict`,
`property`, `procedure|function|constructor|destructor`, `const` und Feldzeilen
abgearbeitet; ein `end` ohne Einrueckung schliesst den Bereich und stellt `scope`
wieder her. `type` faellt im Klassenblock bewusst durch, damit verschachtelte
Typen den Klassennamen tragen.

Messung an einer grossen IDE-Einheit (`ide/debugmanager.pas`, `max_items 3000`):
`counts {"routines": 163, "members": 189, "types": 20, "uses_names": 83, "globals": 1,
"sections": 3, "other": 1}`, `truncated false`; Sichtbarkeiten `private 83,
public 79, protected 24, default 3`; Arten `field 26, procedure 104, function 43,
const 9, destructor 2, property 3, constructor 2`; Beispiel `member|FEventDialog|87|
TDebugEventLogManager|private field`. An der eigenen Einheit `src/ide/lm.dbg.pas`:
`members 2` (`Res` in `TEvalSink`, `StateChanged` in `TDbgWatcher`).

Drei Fallen, die der Weg gestellt hat (alle jetzt in den Tests):

1. `TakeName` loescht mit `Delete(aCode, 1, e)` auch das Trennzeichen hinter dem
   Namen. `A, B: Integer;` lieferte deshalb nur `A` — das Komma war nie zu sehen.
   Eingekreist mit einer freistehenden Sonde (`/tmp/lm_tnb.pas`, TakeName mit
   Ausdruck des Rests), nicht am grossen Ganzen. `NameListAdd` schneidet die Namen
   jetzt selbst (`Delete(work, 1, e - 1)`) und verbraucht Kommas ausdruecklich;
   Klammerlisten `(a, b): Typ` werden vor dem Schnitt herausgenommen.
2. Eine uebergelaufene Parameterliste (`procedure Res(Sender: TObject; ASuccess:
   Boolean; ResultText: String;` / `ResultDBGType: TDBGType);`) zaehlte ihr zweites
   Blatt als `public field`. Gegenmittel: `ParenDelta` zaehlt Klammern ausserhalb
   von Zeichenketten ueber Zeilen hinweg, und Feldzeilen gibt es nur, wenn die
   Zeile ausserhalb einer offenen Klammer beginnt (`before = 0`). Nach dem Einbau:
   `members 2` statt 3.
3. Der erste Klassen-Oeffner verlangte Rest-Text nach `class` und liess deshalb
   `TReal = class` (Zeile endet mit `class`) geschlossen — jedes members fehlte.

Die Pruefungen: `Tests 72 0 0` (zwei neue Faelle fuer Memberschaft, zwei neue
Behauptungen gegen ueberlaufene Listen; der aeltere Gliederungs-Fall brauchte eine
abgeschlossene Klasse in seinem Werftext, sonst lasen die Folgen als memberschaft).
Die IDE-Pruefung haelt es jetzt mit einer Werfeinheit: 'code_outline nennt die
members einer Klasse mit Sichtbarkeit' und 'ein member nennt seine Klasse als
Bereich' — 31 Punkte, rc 0. Fallstrick am Pruefskript selbst: `io.open` ohne
`import io` (rc 1, `NameError: name 'io' is not defined`).

## Die Pruefung nimmt ein Projekt aus dem Lager (2026-11-16)

`tests/live_ide_check.py` hatte ihr Werfstueck im Skript zusammengebaut:
Programmtext und Projekttext als Zeichenketten. Damit die Dateien auch in der
Doku und von Hand zu sehen sind, liegen sie jetzt im Lager:
`examples/live_project` mit `lmcheck.lpr`, `lmcheck.lpi`, `notinproject.pas` und
`examples/README.md`. Die Pruefung kopiert den Ordner in ihr Werfverzeichnis
(`shutil.copytree`) und arbeitet daran weiter. Auch die Klassenpruefung von
`code_outline` liegt nicht mehr auf einem dichteten Text, sondern auf
`notinproject.pas`, die absichtlich nicht zum Projekt gehoert.

Drei Fallen beim Umzug, alle gemessen:

1. `os.makedirs(WORK, exist_ok=True)` vor `shutil.copytree(EXAMPLE_DIR, WORK)`
   gibt `FileExistsError: [Errno 17] File exists: '/tmp/lm_live_check/lauf-…'` —
   `copytree` will das Ziel selbst anlegen. Richtig ist `makedirs(BASE, …)` und
   dann `copytree`.
2. Die Pruefung suchte ihre Haltepunktzeile mit dem Merker `sum := a + b` und
   fand zuerst den Satz in der Kopfbesprechung der Beispieldatei. Ein Haltepunkt
   in einem Kommentar zundet nie: `debugger_state meldet einen Halt` scheiterte
   mit 'letzter Zustand: idle (gesehen: running running idle idle …)'. Die
   Pruefung nimmt jetzt die letzte Zeile mit dem Merker, und die Besprechung im
   Beispiel schreibt den Merker nicht mehr wortlich.
3. Ein python-Kommentar in Pascal-Klammern (`{ … }`) in der Pruefung gibt
   `SyntaxError: invalid syntax. Perhaps you forgot a comma?` — und ein
   Zeilenbereich, der per `endswith("'end.\\n')")` gefunden wird, erwischt nur
   die richtige Zeile, wenn die Klammer selbst richtig herum steht.

Messung nach dem Umzug: `LM_LIVE_TIMEOUT=300 ./run_live_check.sh` → rc 0,
31 `ok`-Zeilen, 'OK: die Pruefungen gegen die laufende IDE sind erfuellt'
(/tmp/lm_live32.log). Derselbe Lauf mit eigener Umgebung:
`LM_SCRATCH_IDE=1 LM_LIVE_TIMEOUT=300 ./run_live_check.sh` → rc 0, 31 `ok`-
Zeilen, 'Hilfs-IDE in /tmp/lm_pcp_check auf Hafen 4599', 'Hilfs-IDE antwortet
nach 2s auf Hafen 4599'; die Hilfs-IDE war am Ende weg, die IDE des Benutzers
(pid 316085, Hafen 4571) unberuehrt (/tmp/lm_live33.log).

Aufraeumen zahlt sich aus: 77 Wegwerfdateien aus frueheren Sonden aus `/tmp`
entfernt (Compilate `ctmin*`, `ctpos*`, `ctrn*`, `dbg_*`, `envprobe*`,
`core_smoke*`, `h*.txt`, `f*.txt`, alte `lm_*.log`); behalten sind `lmcall.sh`,
`lmc.py`, `lmtools.sh`, `lm_disk_backup` und die Pruefumgebungen `lm_pcp_check`,
`lm_scratch_ide`. `/tmp` von 275 auf 198 Eintraege.

## Das Profil uebernimmt das Binaer, die Pruefung hat Display und Lager im Blick (2026-11-16)

Drei Luecken, die bei der vorherigen Runde entstanden sind oder ihr auffielen:

1. **Die IDE lief mit einem alten Binaer.** `install_ide.sh` baut ins
   Quellverzeichnis; gestartet wurde aber `~/.lazarus/bin/lazarus`. Gemessen:
   `initialize` meldete `"version":"0.8"`, das Lager hatte `0.9`, und die
   IDE-Pruefung wurde trotzdem gruen — sie mass den alten Stand. Jetzt uebernimmt
   `install_ide.sh` das gebaute Binary ins Profil (Nachweis im Install-Log:
   'IDE-Binaer uebernommen: /home/muckl/.lazarus/bin/lazarus (Quelle:
   /home/muckl/src/lazarus_4_8/lazarus)'), und `run_live_check.sh` vergleicht vor
   jedem Lauf die Version der laufen IDE mit `MCP_SERVER_VERSION` aus
   `src/ide/lm.controller.pas`. Mit `LM_STRICT_VERSION=1` bricht die Pruefung bei
   Abweichung mit rc 3 ab (gemessen), sonst meldet sie die Zeile und laeuft
   weiter. Nach der Installation meldete die IDE `"version":"0.9"`.
2. **Ohne Desktop ging nichts.** In `LM_SCRATCH_IDE`-Laufen faehrt jetzt ein
   eigener Xvfb hoch, wenn `DISPLAY` fehlt: `env -u DISPLAY LM_SCRATCH_IDE=1
   LM_LIVE_TIMEOUT=300 ./run_live_check.sh` → 'eigener Display :99 (Xvfb, pid
   320493)', 31 Pruefpunkte, rc 0. Fallstrick: die spaetere Zeile
   `trap stop_scratch_ide EXIT INT TERM` ueberschrieb das vorher gesetzte
   `trap 'stop_scratch_ide; stop_xvfb' …`, der Xvfb blieb am Leben; beide Fallen
   stehen jetzt in derselben trap.
3. **Das Werfstueck im Lager und die Pruefung konnten auseinanderlaufen.** Der
   neue fpcunit-Fall `TestShippedExampleHoldsWhatTheIdeCheckNeeds` prueft am
   Lager selbst: die Haltepunktzeile mit dem Merker `sum := a + b` steht nicht in
   einem Kommentar, `PascalOutline` findet die Routine `AddUp` und den
   Programmkopf, und an `notinproject.pas` haengen `FBase` als `private field`,
   `Add` als `public function` und `Base` als `public property` mit der Klasse als
   Bereich. Der Fall findet die Dateien ueber `ExtractFilePath(ParamStr(0))` —
   `GetAppDir` ist in dieser Zusammenstellung nicht sichtbar
   (`test_mcp.lpr(1627,16) Error: Identifier not found "GetAppDir"`).

Stand der Pruefungen: `Tests 73 0 0`, `check_sources.sh` rc 0, beide
Compilienachweise OK, IDE-Pruefung rc 0 mit 31 Punkten (von Hand gestartete IDE
pid 320055 auf 4571, eigene Hilfs-IDE auf 4599, eigener Xvfb auf :99),
`run_e2e.sh` rc 0.

## Antwortschluessel einheitlich, der Sockel ueberlebt kein exec (2026-11-16)

Zwei Dinge, die agentische Laeufe stoeren, beide geschlossen und gemessen:

1. **Verschluesselte Antworten.** `debugger_locals` und `debugger_values`
   antworteten beide unter `answers`, obwohl die anderen Debugger-Werkzeuge den
   Sachnamen tragen. Jetzt: `locals` und `values`; die Umbenennungszeile in
   `TDbgInfoTool.Body` (`src/ide/lm.tools.ide.pas`) ist weg. Die IDE-Pruefung hat
   dafuer `value_list(o)`: sie nimmt `values` und faellt auf `answers` zurueck,
   damit ein aelteres IDE-Binaer nicht scheitert. Gemessen: `ok
   debugger_locals nennt sum mit einem Wert`, `ok debugger_values bringt 11
   zurueck (a=1, b=10)`.
2. **Der MCP-Socket ging ins Kind mit.** Ein Programm unter dem Debugger hielt
   den lauschenden Descriptor und damit den Hafen 4571. `MarkListeningSocket-
   CloseOnExec` in `src/core/lm.procutil.pas` sucht den Descriptor ueber die Inode
   aus `/proc/net/tcp` und `/proc/net/tcp6` (Zustand `0A`, Hafen als vier
   Hexziffern, Inode im zehnten Feld) und die eigenen Eintraege in
   `/proc/self/fd` (`socket:[<inode>]`) und setzt `FD_CLOEXEC_FLAG` (die RTL der
   FPC 3.2.2 kennt den Namen `FD_CLOEXEC` nicht; eigener Wert 1). Aufgerufen in
   `TMCPServer.Start` direkt nach dem Lauschen.

Nachweis in der IDE: `~/.lazarus/lazagent_mcp/server.log` (nicht das
stderr-Protokoll der IDE!) schreibt 'lm.mcp.server: listening socket will not
survive an exec: 1 listening socket(s) for port 4571: 1 file descriptor(s) hold
this listening socket, 1 marked', das angehaltene Programm haelt
`ls -l /proc/<pid>/fd | grep -c socket` = 0 Sockel, und `ss -ltnp` nennt fuer 4571
nur `lazarus`. Der fpcunit-Fall `TTestListeningSocket` baut dafuer einen echten
fphttpserver-Sockel; dabei zwei Fallen: `TFPHTTPServer.Active := True` wird auf
dem Hauptthread nie fertig (Sonde `/tmp/lm_sprobe/hprobe.pas`) und der
Annahme-Thread bleibt nach `Active := False` im `accept` stecken — geloest wie im
Server: eigener Annahme-Thread plus `TInetSocket.Create('127.0.0.1', port, 10,
nil).Free` als Weckverbindung. Pascal-Fallstritt: ein Parameter namens `aS` wird
als resertes Wort `as` gelesen.

Dabei fiel auch eine Zahl auf, die seit Runden in der Doku stand: es sind **64**
Werkzeuge, nicht 66. Die richtige Quelle ist der IDE-Log ('lm.controller: 64 tools
are registered'); das fruehere Anhand der tools/list-Antwort gezaehlte
`grep -c '"name"'` zaehlt auch Schema-Felder. TOOLS.md und README sind berichtigt.

Stand der Pruefungen: `Tests 74 0 0`, `check_sources.sh` rc 0, beide
Compilienachweise OK, IDE-Pruefung rc 0 mit 31 Punkten gegen die frisch
installierte 0.10-IDE (dbg42), Haltepunkt auf Zeile 24 von
`examples/live_project/lmcheck.lpr` → `paused`, Rahmen nach einem Versuch.
Neuer Fallstritt in `LIMITATIONS.md` Punkt 33: ein Haltepunkt auf Zeile 13
(`program lmcheck;`) wird von der IDE hingenommen, haelt aber nie — die Antwort
bleibt fehlerfrei und der Zustand `idle`.

## Die Uebungspraxis: ein eigenes GUI-Projekt durch alle Werkzeuge (2026-11-16)

Auftrag: "bau mal ein kleines programm mit der ide und teste die funktionalität in
der praxis aus". Gebaut wurde ein echtes GUI-Projekt mit fuenf Dateien in
`/home/muckl/mcp_praxis/lmbudget` (`lmbudget.lpr`, handgeschriebene `lmbudget.lpi`
mit `dsDwarf3`, `ubudget.pas` mit `CostList`/`TotalSum`/`Average`/`Remaining`,
`umain.pas` und `umain.lfm` mit `TFrmBudget`, Knopf `Auswerten`, Felder fuer
Einnahme und Posten). Die `.lpi` wurde anstandslos uebernommen: `open_project`
meldete "opened project", `project_info` stellte `lmbudget.lpr` als Haupteinheit
vor.

Bauen und Aendern ueber die Werkzeuge: erster Build 1352 ms mit zwei Warnungen
(`DecimalSeparator` ist veraltet), behoben mit `edit_file` (Grund `disk`, weil
keine Editoren offen waren), danach 0 Fehler und 0 Warnungen. `project_options`
setzte `optimization_level` auf 0 und `range_checks` an und sagte ehrlich, dass
die `.lpi` dadurch nicht geschrieben wird.

Debugger-Praxis: Haltepunkt `ubudget.pas:57`, `debug_run`, Fenster "Budget ueben"
gefunden, Knopf mit `xdotool mousemove --window <id> 86 110 click 1` gedrueckt,
`debugger_state` wechselte von `running` auf `paused`. Der Stapel zeigte
`TotalSum` ← `TFrmBudget.ButtonEvaluateClick (umain.pas:59)` ← `TCONTROL.CLICK`,
nach einem `debug_step_over` stieg `sum` von 0 auf 120, `registers` und `threads`
antworteten nach Faden und Rahmen.

Drei praktische Funde sind behoben, zwei sind als Punkte 17 bis 22 in `TODO.md`
und als LIMITATIONS 34/35 aufgeschrieben: der Debugger beantwortet nur eine
Auswertung auf einmal (Serienauswertung jetzt mit 1,2 s Abstand), eine Absage von
`debug_run` kam zu spaet (jetzt sofort, `CommandRefusal`), und der Zustand
nannte ein laufendes Programm einen Halt. Das Werfstueck 0.11 haelt diese Korrekturen.
