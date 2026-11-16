# Grenzen — was geprüft nicht geht und wie man drumherum arbeitet

Jeder Punkt ist auf diesem Rechner geprüft (Lazarus 4.8.0, FPC 3.2.2,
Linux x86_64), nicht geraten. Die Prüfschritte stehen jeweils dabei.

## 1. Der Server horcht nicht nur auf 127.0.0.1 — er **weist** fremde Absender ab

Das installierte `fphttpserver`-ppu von FPC 3.2.2 hat kein `Address`-Feld an
`TFPCustomHTTPServer`: `Error: identifier idents no member "Address"`. (Die
Quelle unter `/usr/share/fpcsrc/3.2.2/packages/fcl-web/src/server/http/fphttpserver.pp:188`
hat es schon — sie ist nur neuer als das ppu, das hier baut.) Ein Binden auf
`127.0.0.1` ist darum nicht möglich.

Ersatz: der Dienst prüft **je Anfrage** die Absenderadresse
(`ARequest.RemoteAddr`) und antwortet mit **403**, wenn sie nicht loopback ist
(`127.0.0.0/8`, `::1`, `::ffff:127.0.0.1`). Zusätzlich prüft er `Host` und
`Origin` (DNS-Rebinding-Schutz) und optional ein Bearer-Token.

Arbeit drumherum: Wer von einem andern Rechner aus arbeiten will, schaltet
`allow_non_loopback` an **und** setzt ein Token, oder legt einen Tunnel
(`ssh -L 4571:127.0.0.1:4571`). Ohne Token ist der Schalter offen — die
Optionen-Seite sagt das deutlich.

## 2. `code_outline` ist Mustertext, aber die Klassenstruktur steht drin

`code_outline` liefert Kopf, Abschnitte, uses-Namen, Typen, Routinen, globale
Groessen **und die members einer Klasse** mit Zeilennummern. Gemessen an einer
grossen IDE-Einheit (`ide/debugmanager.pas`, `max_items 3000`): `{"counts":
{"routines": 163, "members": 189, "types": 20, "uses_names": 83, "globals": 1,
"sections": 3, "other": 1}, "truncated": false}` — die members nach Sichtbarkeit
`private 83, public 79, protected 24, default 3` und nach Art `field 26,
procedure 104, function 43, const 9, destructor 2, property 3, constructor 2`,
z. B. `{'kind': 'member', 'name': 'FEventDialog', 'line': 87, 'scope':
'TDebugEventLogManager', 'detail': 'private field'}`. An der eigenen Einheit
`src/ide/lm.dbg.pas`: `members 2` (`Res` in `TEvalSink`, `StateChanged` in
`TDbgWatcher`). Die Pruefung gegen die laufen IDE haelt das mit einer
Werfeinheit fest ('code_outline nennt die members einer Klasse mit
Sichtbarkeit', 'ein member nennt seine Klasse als Bereich').

Was der Mustertext **nicht** kann: eine Vorwaertserklaerung (`TFwd = class;`)
oder ein Metatyptyp (`TMeta = class of TObject;`) oeffnet keinen
memberschaftsbereich — beide werden als Typ genannt, aber ihre spaettere
Definition zahlt nicht auf sie ein; ein Methodenrumpf **in** der Klasse
(`procedure TFoo.Bar; begin … end;` auf einer Zeile) wird als member genannt,
seine lokalen Groessen aber nicht als Felder; und `default` in der letzten Spalte
bedeutet 'die Klasse hat vor diesem Mitglied keine Sichtbarkeitszeile', nicht
'das Mitglied ist privat' (Pascal-Regeln werden nicht angewandt). Units werden
nicht geloest, Direktiven nicht ausgewertet. `CodeToolBoss.Explore(...)`
kompiliert und liefert `true`, aber die Knotentypen sind nicht erreichbar — die
Gliederungs-API der CodeTools haengt an `simpleparser` (`TSimpleParser`,
`TCodeTreeNode`), die auf diesem System weder als Quelle noch als ppu existiert
(`Fatal: Can't find unit simpleparser`). Fuer eine gesicherte Deklaration bleibt
`find_definition` der Weg, und die Antwort von `code_outline` sagt das ausdruecklich.

Sechs Fallen, die der Scanner genommen hat (alle in den Tests):
Zeichenketten-Inhalt faellt weg (sonst zaehlt ein `in 'lm.other.pas'` als
uses-Name); eine uses-Klausel mit mehreren Namen auf einer Zeile; ein globaler
`var`/`const`-Block ohne Namen auf der Anfangszeile; eine Routinen**erklaerung**
im interface, die keinen Koerper oeffnet (sonst halte man die lokalen Groessen der
folgenden Routinen fuer globale); `TakeName` verschluckt das Trennzeichen hinter
einem Namen, weshalb `A, B: Integer;` nur `A` lieferte, bis `NameListAdd` einen
eigenen Schnitt bekam; und eine ueberlaufene Parameterliste
(`procedure Res(Sender: TObject; ASuccess: Boolean; ResultText: String;` /
`ResultDBGType: TDBGType);`) zaehlte ihr zweites Blatt als Feld, bis
`ParenDelta` die offene Klammer ueber Zeilen hinweg merkt.

Arbeit drumherum fuer den Rest: `read_file` mit `offset`, `search_files`
(regulaer nach `procedure|function|class|interface|implementation`) oder
`ecViewUnitInfo` durch `ide_command` — der oeffnet ein IDE-Fenster, das sich mit
`ide_windows` und `ide_close_window` wieder schliessen laesst (Punkt 7).


## 3. Umbenennen: CodeTools schreibt auch in der IDE nicht — der Textweg ist der Weg

Geprüft im laufenden IDE-Betrieb (Wegwerf-IDE über ein eigenes Profil).
`CodeToolBoss.RenameIdentifier` und `ApplyChanges` melden Erfolg, **aber die
Dateien auf der Platte bleiben unverändert** — headless ebenso wie in der IDE.
Das Protokoll sagt es: `codetools rename left /tmp/.../umain.pas unchanged;
renaming at the found positions instead`. `rename_symbol` benennt deshalb an den
von CodeTools gemeldeten Stellen textlich um und meldet
`"method":"text_positions"`.

Dabei war ein echter Fehler in unserer Wortgrenz-Prüfung: `WordAt` prüfte das
Zeichen an `aPos + 1` für das Wortende — das ist der zweite Buchstaben des Wortes
selbst, also fand `RenameInText` **überall** nichts (Antwort war trotzdem
"erfolgreich"). Ersetzt durch `WordBoundary(aText, aPos, aWord)` in
`src/core/lm.textscan.pas`; der Prüfbefehl `TestRenameActuallyWritesTheFiles`
liest die Datei nach dem Umbauen und verlangt den neuen Namen.

Was der Textweg kosten kann: die Undo-Kette der IDE kennt die Änderung nicht und
das "geaendert"-Zeichen stimmt nicht mehr. Deshalb gilt: war der IDE-Puffer vor
dem Aufruf sauber, wird er nach dem Schreiben neu geladen (`editors_reloaded` in
der Antwort); hielt der Puffer eigene ungespeicherte Aenderungen, bleibt er
stehen und die Antwort nennt `stale_editors` mit `stale_note`. Cross-Unit-Umbauten
bleiben lückenhaft, solange CodeTools die Units nicht auflösen kann (Punkt 13):
die Antwort sagt mit `complete: false`, `remaining[]` und `missed_note` genau,
welche Stellen den alten Namen noch tragen — stiller Teilumbau ist damit nicht
möglich.

## 4. Debugger: gesteuert bis auf drei Löcher, und der Start braucht DWARF

Der Debugger wird über seine IDE-eigenen Stellen gesteuert: `DebugBossManager`
(global, Einheit `DbgIntfDebuggerBase`) als `TBaseDebugManager`
(`ide/packages/idedebugger/basedebugmanager.pas`). Das bringt Haltepunkte,
Callstack, Threads, lokale Werte, Ausdrücke, Zustands-Ereignisse und
Schritt-Kommandos — Messungen dazu in `PROGRESS.md`.

Was die erste Fassung nicht konnte, ist Geschichte und steht hier, weil die
Ursachen beim nächsten Mal wichtig sind: `debug_run` öffnete ein Fenster
`Running your application with debugger`, **kein Programm-Prozess** entstand,
und die Anfrage lief über 120 s durch. Zwei Ursachen, beide behoben:

1. **Start synchron in den Hauptthread gegeben** — der Start braucht den freien
   Hauptthread, weil die IDE in ihm die Ereignisse des Debuggers abholt. Heute
   übergibt `TLMIdeApi.StartCommandDeferred` (`src/ide/lm.ideapi.pas`) den
   Befehl aus einem `TDeferredCmdThread` und die Antwort kommt sofort
   (`last_action_note` nennt den erledigten Befehl).
2. **Debug-Info-Format passte nicht zum Debugger** — `TMainIDE.DoInitProjectRun`
   (`ide/main.pp:7360`) fragt, ob auf DWARF umgestellt werden soll, wenn
   `dcrDwarfOnly` gilt und `DebugInfoType` nicht `dsDwarf2`/`dsDwarf2Set`/
   `dsDwarf3` ist, und `DoRunProjectWithDebug` (`ide/main.pp:7723`) bricht bei
   allem anderen still ab (`if (DoInitProjectRun <> mrOK) or (ToolStatus <>
   itDebugger)`). Das Fragefenster war der Grund, warum nichts lief. Heute prüft
   `DbgBlockingQuestion` (`src/ide/lm.dbg.pas`) genau diese Bedingungen und
   `debug_run` antwortet mit dem Weg (`project_options` →
   `{"debug_info_type": "dwarf3"}`). Gemessen: keine Fenster mehr, und nach dem
   Umstellen hält ein Haltepunkt das Programm zuverlässig an.

Die drei Löcher, die bleiben, stehen in den Punkten 18 (Register), 19 (Konsole)
und 20 (Prozessliste zum Anhängen).

## 5. Formular-Designer: nicht von aussen formbar

`formediting.pas` und `customformeditor.pas` gehören zu keiner installierbaren
Paket-Schnittstelle; erreichbar ist aus `lazideintf` nur
`LazarusIDE.DoOpenComponent(UnitFilename, …)` (`components/ideintf/lazideintf.pas:359`).
Ein Formular lässt sich also **öffnen**, aber kein Control setzen, verschieben
oder löschen.

Arbeit drumherum: die `.lfm` als Textdatei mit `write_file`/`edit_file`
bearbeiten, dann `editor_revert` oder `open_file` — die IDE liest das Formular
neu. Undo in der IDE bleibt dabei auf der Strecke.

## 6. `fpcunit`-Tests laufen nicht aus der IDE heraus

Es gibt in den IDE-Paketen keine aufrufbare Test-Lauframme (kein
Runner-Einstieg über `fpcunitideintf`/`fpcunit`). Ein Agent kann also keinen
Testlauf der IDE anstossen.

Arbeit drumherum: den Testkopf selbst bauen und starten —
`run_program` mit `fpc … tests/test_mcp.lpr` und danach die Ausgabe lesen; oder
`lazbuild` auf ein Testprojekt. Genau so macht es dieses Paket selbst
(`run_tests.sh`).

## 7. Modale IDE-Dialoge kann niemand wegdrücken — und unsere eigenen Schreib-Werkzeuge haben einen davon ausgelöst

`idedialogs.pas` hat keine Warteschlange und keinen Weg, eine offene Rückfrage
von aussen zu beantworten. Ein Werkzeug, das einen modalen Dialog auslöst,
blockiert den IDE-Hauptthread — und damit **alle** Handoffs.

Der wichtigste Fall ist im Betrieb aufgetreten und war hausgemacht: die IDE
fragt `Dateien auf dem Datenträger wurden geändert:` (`ide/diskdiffsdialog.pas:206
`ShowDiskDiffsDialog`, aufgerufen aus `ide/main.pp:8891`), wenn ein geöffneter
Editor einen anderen Puffer hält als die Platte. Genau das erzeugen
`write_file`, `edit_file` und `rename_symbol`. Die Folge war ein Bau, der
scheinbar nie fertig wurde (`build_project` meldete 82 s `running`, kein fpc-Kind,
leeres Ausgabeverzeichnis) — erst das Wegdrücken des Dialogs liess den Bau
fertig werden. Gegenmassnahme: nach dem Schreiben wird der IDE-Puffer neu geladen
(`TLMIdeApi.RefreshCodeBufferFromDisk` / `ForceRefreshCodeBufferFromDisk` in
`src/ide/lm.ideapi.pas`, Hook `SetAfterDiskWriteHook` in `src/ide/lm.tools.fs.pas`,
IDE-Seite `IdeAfterDiskWrite` in `src/ide/lm.tools.ide.pas`). Puffer mit eigenen
ungenutzten Aenderungen bleiben absichtlich stehen; die Antwort nennt dann
`stale_editors`. Zusätzlich melden `build_project` und `build_status` eine offene
Rückfrage als `modal_dialog` (Fenstertitel) mit `modal_note`, statt nur
"läuft noch" zu sagen.

Weitere Fälle: `editor_close` an einer ungespeicherten Datei, `ecViewUnitInfo`,
`ecClean…`. Die Editoren-Werkzeuge antworten trotzdem sauber: sie melden den
Modalergebnis-Wert (`modal_result`, `meaning`) und sagen, dass die IDE nachgefragt
hat.

Arbeit drumherum: erst `save_all` oder `editor_revert`, dann schliessen; vor einem
Bau `editor_list` schauen (Spalte `modified`). Hängt die IDE in einem Dialog, ist
der Titel in `build_status` zu sehen. Seit dieser Runde nehmen zwei Werkzeuge die
Fenster selbst in die Hand: `ide_windows` zählt sie inklusive `kind` (eine Frage,
die auf eine Antwort wartet) und `ide_close_window` beantwortet oder schliesst
eine Nummer davon (nachgemessen: `window_count` fiel von 11 auf 10, das
Assembler-Fenster war weg; das Hauptfenster der IDE bleibt unangetastet). Ein
X11-Wegwerkzeug ist damit nicht mehr nötig.
## 8. Zeitgrenzen: 55 s pro Anfrage — aber ein übernommener Aufruf wird nie aufgegeben

Ein IDE-Aufruf wird in den IDE-Hauptthread hinübergericht. Diese Übergabe gibt
nach einer Frist auf, **solange die IDE die Übergabe noch nicht angenommen hat**.
Für den MCP-Dienst gilt `MCP_REQUEST_HANDOFF_MS = 55000`
(`src/mcp/lm.mcp.server.pas`), damit die Antwort vor der CLIENT-Frist liegt: pi
wartet standardmäsig 60 s pro MCP-Aufruf.

Hat die IDE die Übergabe einmal übernommen, wartet der Dienst weiter, bis die
IDE-Aktion fertig ist (`src/ide/lm.maintread.pas`: `giveUp` nur bei Abbruch-Flag
oder Frist **und** `TakeBack(h)`; Kommentar: uebernommen, aber nicht fertig —
ein Abbruch waere ein halbes Ergebnis). Messung: `debug_run` lief nach 120 s immer
noch ohne Antwort durch, `build_project` nach 82 s — in beiden Fällen hielt ein
modales Fenster der IDE fest (Punkt 7). Warnung im Log nach 5 s:
`main-thread action has been running for 5000 ms (a modal IDE dialog or a long
build holds the main thread)`.

Ein Bau blockiert den IDE-Hauptthread, aber die IDE pumppt während des Baus
ihre Meldeschleife (`components/buildintf/ideexterntoolintf.pas:949`
`TExternalToolGroup.WaitForExit` → `components/ideintf/exttoolside.pas:108`
`Application.ProcessMessages`). Andere Werkzeuge sind während eines Baus
erreichbar; der Bau selbst antwortet nach `wait_ms` mit `"status":"running"`.
Gemessene Bauzeiten an der Beispiel-`project1`: Erstbau 38 s, inkrementell 150-250 ms.

## 9. Transport und Protokoll: bewusst schmal

* ein Endpunkt `POST /mcp`; **keine** SSE-Linie, kein GET-Stream, keine
  `listChanged`-, `logging/*`- oder Elicitation-Nachrichten. GET gibt 405.
* **eine** Anfrage pro Körper: Batching wird mit einer klaren Meldung
  abgelehnt (MCP 2025-06-18 hat es entfernt).
* Anmeldungen ohne `id` beantworten 202 mit leerem Körper.
* verhandelte Protokollversionen: `2025-11-25`, `2025-06-18`, `2025-03-26`,
  `2024-11-05`. Unbekannte Versionen fallen auf die eigene Vorlage zurück.
* keine Ressourcen, keine Prompts, kein OAuth — nur Werkzeuge.
* keine TLS-Verbindung (nur HTTP auf loopback, Absenderprüfung laut Punkt 1).

## 10. Nebenläufigkeit

`TFPHTTPServer.Threaded := True`, `QueueSize := 8`. Mehrere Clients können
gleichzeitig fragen; was die IDE angeht, ordnet die Hauptthread-Übergabe von
selbst. Ein zweiter `build_project` während eines laufenden Baus startet nichts
Neues, sondern meldet den laufenden Auftrag (`"note"` in der Antwort).

## 11. Die Platten-Werkzeuge kennen keine Wurzel-Liste

`read_file`, `write_file`, `edit_file`, `list_dir`, `search_files` und
`run_program` arbeiten auf Pfaden, wie sie der Aufrufer nennt — eine
Wurzelliste (in lazagent das Stueck `la.policy`) ist nicht uebersetzt. Der Dienst
kann also jede Datei lesen und schreiben, die der IDE-Benutzer lesen und
schreiben kann, und jedes Programm starten.

Das haelt die Kontrolle an zwei Stellen zusammen: die **Absenderpruefung**
(127.0.0.1, sonst 403) und der **Read-only**-Schalter, der jedes schreibende
Werkzeug ablehnt. Wer Agenten ohne Vertrauen ranlaesst, setzt zusaetzlich ein
**Token** und – falls er die IDE nicht braucht – laesst den Dienst gleich ganz
aus. Wer eine echte Wurzelliste will, haelt sie am besten aussen (Container,
eigner Benutzer) oder ergaenzt sie in `ValidateToolArgs`
(`src/core/lm.jsonrpc.pas`, Typen `ptPath` und `ptWritePath`).

## 12. Was beim Paket-Entladen passiert

Beim Entladen des Pakets (IDE-Ende) verweigert `lm.register` im `finalization`-
Zweig erst jede neue Hauptthread-Übergabe und fährt dann den Server hoch.
Wartende Anfrage-Drahte geben sich nach der Frist geschlagen; eine Übergabe, die
schon übernommen wurde, wird **nicht** zurückgenommen (ein halbes Ergebnis wäre
schlimmer als ein Fehler). Einoptionsversuch gegen eine entladene Unit meldet
`the IDE did not build the server` statt abzustürzen.

## 13. CodeTools lösen Einheiten nicht auf, wenn die FPC-Quellen fehlen

Auf diesem Rechner ist `fpc-src 3.2.2` nur teilweise brauchbar:
`/usr/share/fpcsrc/3.2.2/rtl/` enthält zu `objpas` ein **Verzeichnis**, aber keine
`objpas.pas`, und `system.pas` nur unter `rtl/os2` und `rtl/emx`. Die IDE hat
`<FPCSourceDirectory Value="/usr/share/fpcsrc/$(FPCVER)/">` stehen
(`/tmp/lazp_mcp/environmentoptions.xml:17`). Die Folge: jede Suche über
Unit-Grenzen hinweg bricht mit der IDE-Meldung ab — gemessen
`Unit nicht gefunden: ObjPas` (Text aus
`components/codetools/codetoolsstrconsts.pas:125`
`ctsUnitNotFound = 'unit not found: %s'`, vorgebracht in
`components/codetools/finddeclarationtool.pas:8427`, deutsch in
`components/codetools/languages/codetoolsstrconsts.de.po:934`). Konkret:
`find_usages` fand von der Deklaration in `umain.pas` aus die Aufrufe in
`project1.lpr` und `ucall.pas` nicht, `hover_info` und `find_definition` darüber
schlugen fehl.

Gegenmassnahme in den drei CodeTools-Werkzeugen: sie brechen nicht ab, sondern
liefern die gesicherten Funde plus eine Durchsuchung der Projektdateien und
sagen, was davon unbestätigt ist — `text_match_count`/`text_matches[]`/`note`
(`find_usages`), `declarations[]`/`verified: false`/`note` (`hover_info`),
Grund plus gemusterte Zeilen (`find_definition`). Der Kern der Prüfung bleibt
CodeTools; die Ergänzung ist als solche gekennzeichnet.

Arbeit drumherum: vollständige FPC-Quellen installieren (Paket `fpc-src` vollständig
bzw. passend zur FPC-Version) — dann lösen die CodeTools wieder auf und die
gemusterten Zusätze bleiben leer.

**Nachtrag 2026-11-16: die Quelle ist nachgeruestet.** Vollstaendige FPC-3.2.2-
Quellen liegen jetzt in `/home/muckl/src/fpc_3_2_2` (GitLab
`https://gitlab.com/freepascal.org/fpc/source.git`, Tag `release_3_2_2`; darin
`rtl/objpas/objpas.pp`, das das installierte `fpc-src` nicht hat), und
`~/.lazarus/environmentoptions.xml` zeigt mit `<FPCSourceDirectory
Value="/home/muckl/src/fpc_3_2_2">` darauf. Gemessen danach:
`find_definition` auf `TStringList` antwortet
`defined at /home/muckl/src/fpc_3_2_2/rtl/objpas/classes/classesh.inc:816:3`,
und `find_usages` auf `Form1` (unit1.pas:19:3) bringt `count: 2` aus CodeTools
(`project1.lpr:25`, `unit1.pas:19`) statt frueher `count: 0` plus zwei
Wortfunden. Bedingung: der Klon muss an dieser Stelle bleiben — das Paket
`fpc-src` der Distribution liefert `objpas.pp` nicht.

## 14. `DoRunFile` und `DoBuildFile` brechen in dieser Umgebung still ab

`TMainIDE.DoRunFile` (`ide/main.pp:8329`) läuft an `exit(mrCancel)` bei
`if (not GlobalMacroList.SubstituteStr(RunCommand)) then exit(mrCancel)`
(`ide/main.pp:8405`), weil das Laufkommando der Einzel-Datei
`IDEDirDefaultRunCommand = '$MakeExe($(EdFile))'`
(`ide/buildfiledlg.pas:106`) hier nicht zu ersetzen ist. `DoBuildFile`
(`ide/main.pp:8227`) beginnt mit `DoSaveProject([])` und landet damit bei der
Rückfrage aus Punkt 7. Messung: beides `modal_result: 2` ohne Rückmeldung, vorher
war dasselbe Verhalten als "hängt" fehlgedeutet.

`run_without_debugger` fällt deshalb auf das IDE-Kommando `ecRunWithoutDebugging`
zurück und meldet das offen (`fallback_command`, `fallback_executed`); bewiesen:
das Programm lief wirklich (die Build-Ziel-Datei wurde neu gestartet).

Arbeit drumherum: Programm-Ausgabe braucht `run_program` (gemessen
`exit=0 --output-- 301`) — die IDE-Ausgabe der Startknöpfe sieht kein Werkzeug.

## 15. Eine Quelle ohne Plattendatei kann nur im IDE-Puffer gesucht, aber nicht
auf der Platte umbenannt werden

Gemessen 2026-11-14 mit dem aktiven Projekt des Nutzers: `project_info` nannte
`project_file: ""` und Einheiten `unit1.pas` / `project1.lpr` — ein **nie
gespeichertes Projekt**. Die IDE hat dafuer keinen Projektordner
(`TLazProject.GetProjectFile` / `ProjectInfoFile` sind leer), und der
Arbeitsordner des IDE-Prozesses ist ein ganz anderer (`readlink
/proc/<ide>/cwd` → `/home/muckl`, die Dateien lagen in `/home/muckl/tmp`). Die
IDE selbst macht es genauso: `ide/findrenameidentifier.pas:176` ueberspringt
relative Suchmasken, wenn `ActiveProject.IsVirtual` ist, und setzt sonst
`ActiveProject.Directory` davor.

Seit dieser Änderung loesen die Such-Werkzeuge solche Namen selbst auf — in
dieser Reihenfolge: Projektordner, Ordner einer offenen Datei mit demselben
Tragenamen, Ordner der schon gefundenen Projektquellen, Ordner der Dateien aus
der IDE-Sitzungsliste (`IDEEnvironmentOptions.GetRecentFiles(irhOpenFiles, …)`,
die volle Pfade fuehrt, waehrend die Editoren selbst nach dem Wiederherstellen
nur den relativen Namen tragen), zuletzt der Arbeitsordner der IDE — und
geprueft wird jeder Kandidat mit `FileExists`. Gelesen wird der IDE-Puffer statt
der Platte, sobald der Puffer ungespeicherte Aenderungen traegt oder die
Plattendatei fehlt.

Nachgewiesen im laufenden IDE-Betrieb (dieselbe wiederhergestellte Sitzung, IDE
cwd `/home/muckl`, Dateien in `/home/muckl/tmp`): `find_usages` mit dem
relativen Namen `unit1.pas` (Zeile 19, Spalte 3) findet
`/home/muckl/tmp/project1.lpr:25` (`Application.CreateForm(TForm1, Form1);`)
— die Antwort damals war `count: 1`, `text_match_count: 0`, diese Stelle fehlte
still. Mit dem vollen Pfad loest sogar CodeTools selbst beide Fundstellen
(`count: 2`, unit1.pas:19 und project1.lpr:25). Ein Editor mit ungespeicherten
Aenderungen wird am Puffer gelesen: in
`/home/muckl/tmp/lm_live/buffer_probe.pas` (Zeile 4, Spalte 11) meldet die Suche
die Zeile 12, die es auf der Platte nicht gibt (Datei: 9 Zeilen), mit
`text_matches_from_unsaved_buffers: 1`. Eine Quelle ohne Plattendatei
(`never_saved.pas`, nach dem Oeffnen geloescht) erscheint in
`unsaved_buffer_files[]` und wird trotzdem gefunden (`count: 2`).

Was dabei nicht auf der Platte ankommt: **Umbenennen** einer Quelle, die keine
Plattendatei hat. CodeTools aendert nur seinen eigenen Puffer; in eine Datei, die
es nicht gibt, kann kein Werkzeug schreiben, und nachpruefen liesse sich an der
Platte nichts. `rename_symbol` sagt das offen (`unsaved_buffer_files[]`,
`data_note`, `files_written: []` mit Grund), statt eine Umbenennung zu melden, die
nirgends steht.

Nachtrag desselben Tages: `rename_symbol` bekommt — wie `find_usages` — auch die
Puffer-Namen in die CodeTools-Liste. Ohne sie meldete es bei einer Quelle ohne
Plattendatei grundlos `no reference to <name> found`. Live gemessen an
demselben Wegwerfobjekt (`never_saved.pas`, nach dem Oeffnen von der Platte
geloescht): `renamed_count: 2`, `method: codetools`, `files_written: []`,
`note: "no file had to be written: CodeTools kept the changes in the IDE editors
(unsaved)"`, `unsaved_buffer_files: ["/home/muckl/tmp/lm_live/never_saved.pas"]`,
`complete: true` — und `editor_read` zeigt den neuen Namen tatsaechlich im Puffer.
Der Hinweistext sagt jetzt, dass die Aenderung nur im IDE-Puffer lebt und fort ist,
wenn der Editor ohne Speichern geschlossen wird; das `unsaved_note` ueber die
Ordner der Sitzungsliste erscheint erst, wenn wirklich etwas auf die Platte
geschrieben wurde.

Arbeit drumherum: Projekt speichern (`Datei ▸ Speichern unter`) und dann
umbenennen, oder die Stelle direkt im Editor aendern (`editor_edit`, danach
`editor_read` als Nachweis). Und weil die Einheiten-Aufloesung ohne vollstaendige
FPC-Quellen weiterhin fehlt (Punkt 13), bleibt die Wort-Suche der eigentliche
Nachweis — jetzt aber ueber alle Traeger, auch die ungespeicherten.

Zweiter Nachtrag desselben Tages: die **Platten-Werkzeuge** waren die letzte
Stelle, die von demselben Irrtum ausging — sie fragten nur die Platte. Ein
`write_file` auf einer Datei, deren Editor eigene ungespeicherte Aenderungen
haelt, haette diese Arbeit ersatzlos ersetzt
(`TLMIdeApi.WriteFileThroughEditor` setzt den Editor-Text und speichert, ohne zu
fragen), und `edit_file` suchte `oldText` in einer Plattenfassung, die niemand
mehr sieht. Deshalb fragen `read_file`, `write_file` und `edit_file` jetzt die
IDE (`TLMFSBufferConflict` und `TLMFSBufferText` in `src/core/lm.tools.fs.pas`,
beantwortet von `IdeBufferConflict`/`IdeBufferText` in
`src/ide/lm.tools.ide.pas`): `write_file` antwortet `refused:` und will
`force=true` (oder erst `save_all` / `editor_revert`), `edit_file` will `base`
(`buffer` oder `disk`), `read_file` zeigt den Unterschied an und liest mit
`view="buffer"` die Editorfassung. Eine Quelle **ohne Plattendatei** ist damit
lesbar und — ueber ihren Editor — auch bearbeitbar; nur umbenennen auf der
Platte bleibt unmoglich.

Live nachgewiesen (Wegwerfobjekte unter `/home/muckl/tmp/lm_live/`): Editor
geaendert und nicht gespeichert → `write_file` ohne `force`
`refused: … the unsaved work in the editor would be gone …`, mit `force=true`
`overwrote …` und der Editor danach nicht mehr geaendert; `read_file` mit
`view="buffer"` zeigt die Editorzeilen, das normale `read_file` die Plattenzeilen
plus den Hinweis; ein `edit_file {"base":"buffer"}` auf einem **gespeicherten**
Editor bearbeitet dessen Text (vorher war hier Schluss: `the IDE holds no editor
text for …`); eine nach dem Oeffnen geloeschte Datei liest `read_file` aus dem
Puffer (`(from the IDE, not from the disk: it has no file on disk: the open IDE
editor is its only carrier)`) und `edit_file` bearbeitet sie, sagt aber
`base="disk" is not possible here`. `open_file` probiert ohne den
Projekt-Eintrag weiter, wenn ihn ein nie gespeichertes Projekt ablehnt — vorher
blieb es bei `could not open` fuer eine Datei, die es gibt — und meldet
nachgemessen, unter welchem Namen die IDE den Editor fuehrt.

## 16. Mehrdeutige Tragenamen: die Aufloesung kennt eine Regel, keine Absicht

Zwei `unit1.pas` an verschiedenen Orten — beim nie gespeicherten Projekt leicht
da, weil ein relativer Name im Arbeitsverzeichnis der IDE genausogut etwas
findet wie im Projektordner (gemessen: `/home/muckl/unit1.pas` und
`/home/muckl/tmp/unit1.pas`). Eine Reihenfolge von Ankern waehlt hier eine von
beiden, und welches die gemeinte war, weiss allein der Aufrufer. Still die
erstbeste zu nehmen war der gefaehrlichste Rest des alten Fehlers: suchen in der
falschen Datei, umbenennen in der falschen Datei.

Deshalb: die Kandidatenliste liegt jetzt offen. `find_usages` und
`rename_symbol` melden `ambiguous_files[]` mit `name`, `used` und
`also_exists[]` samt `ambiguity_note`; `rename_symbol` mit einem relativen,
mehrdeutigen Namen **lehnt ab** statt zu schreiben —
`rename_symbol refused: this name exists at more than one place, and a rename
cannot guess which one is meant. Pass unit_file with the full path of the file
you mean; the places this project resolves it to are: …`. `project_info` loest
dieselben Namen und nennt `resolved`, `in_ide_buffer_only` und
`units_not_found`. Das Arbeitsverzeichnis der IDE ist aus der ersten und zweiten
Aufloesungsstufe genommen (es war der Grundanker des alten Fehlers) und kommt
zuletzt, nur fuer Namen, die sonst nirgends sind.

Was offen bleibt: eine Regel, die aus zwei gleichnamigen Dateien die *richtige*
waehlt, gibt es nicht — der volle Pfad ist die Antwort, und die Antwort nennt
sie als solchen. Kopfzeile der Dateien vergleichen hilft meist.
## 17. Oeffnen einer Datei traegt sie von selbst ins Projekt ein

`open_file` oeffnet nicht nur: die IDE nimmt eine Pascal-Datei, die sie nicht
kennt, als Projekteinheit in das aktive Projekt auf — gemessen 2026-11-16 mit
`/tmp/lm_fremd.pas`, das nach dem Oeffnen in `project_info` zwischen den Einheiten
stand, obwohl der Aufruf `ofAddToProject` gerade **nicht** gesetzt hatte (der
erste Versuch ohne den Schalter war erfolgreich). Das Werkzeug raets nicht,
sondern misst: es zaehlt die Projektdateien vor und nach dem Oeffnen und haengt
an die Antwort

`opened: <datei> (the IDE lists this file as a project file now - it did that
itself while opening it; project_remove_file takes it out again)`

wer die Datei nur ansehen wollte, nimmt sie mit `project_remove_file` wieder
heraus. Ein Abschaltpunkt in der IDE dafuer ist nicht bekannt; die
`TOpenFlag`-Liste in `components/ideintf/lazideintf.pas:83` kennt keinen
"Gehoert-nicht-zum-Projekt"-Schalter.

## 18. Roh-Register holt sich das Paket jetzt selbst beim Debugger

`debugger_registers` antwortet im angehaltenen Zustand mit echten Werten. In der
IDE-Pruefung steht seit 2026-11-16 die Zeile `debugger_registers meldt echte
Registerwerte`, und im Json stehen die Namen `rip`, `rsp`, `rbp` mit Zahlen. Die
Liste, die die IDE nur fuer ihr CPU-Fenster fuellt, reicht dafuer nicht; gefragt
wird der Lieferant des laufenden Debuggers, den die IDE beim Start anhaengt
(`ide/debugmanager.pas:3674 FRegisters.Supplier := FDebugger.Registers;`):

    regs := rl[tid, frm];            { TRegistersList: Entries[Faden, Rahmen] }
    m.Registers.Supplier.RequestData(regs);
    if regs.DataValidity = ddsValid then ...   { regs.Entries[i]: TRegisterValue }

Der eingebaute Dwarf-Debugger fuellt das aus dem Faden
(`TFPRegisters.RequestData`, `components/lazdebuggers/lazdebuggerfp/fpdebugdebugger.pas:2461`):
Rahmen 0 aus `thr.RegisterValueList` (ueber seinen Debug-Thread), andere Rahmen
aus `thr.CallStackEntryList[rahmen].RegisterValueList`. Das Zaehlstueck
`TDebuggerDataState` mit `ddsValid` liegt in der Unit `LazDebuggerIntf`, nicht in
`LazDebuggerIntfBaseTypes` — ohne diesen uses-Zweig compiliert die Stelle nicht.

Was bleibt: Register gibt es nur, waehrend das Programm haelt. Das Werkzeug fragt
pro Faden (ohne `thread_id` hoechstens vier) und einen Rahmen (ohne `stack_frame`
den aeussersten); gemessen nennt Rahmen 1 eigene Werte (`rax` dort `0`, waehrend
er im aeussersten `4725792` hat). Anzeigformate bietet der Debugger kaum an: pro
Register steht `formats: "default"`. Wer `format` verlangt, bekommt deshalb
zusaetzlich `other_forms` — Hex und Binary, die das Paket aus der Zahl des
Debuggers gerechnet hat (`"other_forms": "hex $00481C20, bin 10010000001110000100000"`),
und die Antwort sagt das in ihrer Notiz dazu. Flag-Bits und die Thekendaten der
CPU-Fenster sind damit nicht gemeint. Findet
der Lieferant nichts, nennt die Antwort den Grund (Zustand, Zahl der Fragen, ob
der Lieferant erreichbar ist). Fuer alles, was der Debugger nicht melden will,
bleiben `debugger_evaluate` und `run_program` ausserhalb des Debuggers.

## 19. Die Konsole des Programms bleibt beim internen Debugger leer

`debugger_console` und `debug_console_input` haben nichts zu lesen und nichts zu
tippen, solange der eingebaute Dwarf-Debugger (FpDebug) laeuft. Das ist keine
Luecke im Paket, sondern die Lage der IDE: ein Pseudo-Terminal bekommt das
Programm nur von einem Debugger, das eines erzeugt, und
`function TDebuggerIntf.GetPseudoTerminal: TPseudoTerminal;` gibt schlicht `nil`
zurueck (`components/debuggerintf/dbgintfdebuggerbase.pp:5704`). Im ganzen Quelltext
erzeugt nur der GDB-/MI-Debugger so ein Terminal
(`components/lazdebuggergdbmi/gdbmidebugger.pp:8636
FPseudoTerminal := TPseudoTerminal.Create;`). Die Bruecke der IDE dazu ist in
dieser Version leer: `procedure TDebugManager.InitPseudoTerminal;` in
`ide/debugmanager.pas:2011` besteht nur aus `if not HasConsoleSupport then exit;`
und einem auskommentierten Rumpf, und `TDebugManager.GetPseudoTerminal` gibt nur
weiter, was der Debugger hat (`FDebugger.PseudoTerminal`).

Gemessen: `debugger_console` → `{"text": "", "note": "the debugger behind this
IDE sets the program no console to read: …"}`, `debug_console_input` →
`this program has no console the debugger feeds - only a console program run
under the debugger can be given input (state: idle)`. Die IDE-Pruefung haelt
beides als Punkt fest ('debugger_console meldt Text oder sagt, warum nicht'),
damit eine neue IDE-Version mit Konsole nicht unbemerkt bleibt.

Was ein Lauf stattdessen tun kann: das Programm ausserhalb des Debuggers mit
`run_program` (Parameter, Arbeitsverzeichnis, Eingabe ueber die Shell) oder
`run_without_debugger` laufen lassen und die Ausgabe dort lesen; unter dem
Debugger bleibt nur der Weg ueber Dateien, die das Programm selbst schreibt.
Der Text, den die IDE ueber das Debug-Fenster zeigt, liegt in den privaten
Dialogen des Debug-Fensters (`FDialogs`) und ist von aussen nicht erreichbar
(Punkt 18).


## 20. `debug_attach` nimmt ein Programm, aber der Debugger meldet nichts zurück

Die Auswahl fehlt nicht mehr: `debugger_processes` hilft jetzt aus, wenn der
Debugger selbst keine Programme nennt — das Paket liest die Liste aus `/proc` und
sagt deutlich, woher sie kommt (`note`: `these programs come from the operating
system (/proc), not from the debugger: it names programs only once a session is
up. Take one of these pids and call debug_attach with it.`). Gemessen mit 300
Einträgen, jede mit `pid`, `program`, `command` und `source`. Der Debugger selbst
füllt seine Liste weiterhin nicht (`TDebugManager.FillProcessList` in
`ide/debugmanager.pas` verlangt `MainIDE.ToolStatus in [itDebugger, itNone]` und
einen Debugger, der füllt; FpDebug füllt nicht).

Anhängen selbst ist die offene Stelle. Das Werkzeug lässt die Anfrage nur, wenn
die IDE `attach` in `allowed_commands` nennt — gemessen im Zustand `idle`
(`['run', 'step_over', 'step_into', 'run_to_cursor', 'attach']`); in einem
anderen Zustand sagt das Paket ab und nennt den Zustand
(`this debugger cannot take over a running program in its current state (state:
none)`). Im erlaubten Zustand sagte der Versuch an ein totes `sleep 420`:
`the debugger was told to take over process 306053 …`, und weiter passierte nichts
— der Zustand blieb `idle`, das Programm lief weiter, es kam weder eine Absage noch
ein Fehlerfenster. Der eingebaute Dwarf-Debugger meldet eine UEbernahme einfach
nicht. Ein agentischer Lauf muss also selbst nachsehen: `debugger_state` und
`debugger_threads` zeigen, ob das Programm jetzt beim Debugger steht. Dass ein
Programm ohne Debug-Informationen trotzdem übergabefähig wirkt, ist damit nicht
geklärt.


## 21. Rahmen direkt nach dem Halt: das Paket fordert sie selbst an

Frueher galt: der erste Blick auf `debugger_frames` nach `debug_run` kann leer
bleiben (Raten: erst `debugger_threads` ansehen, dann erneut fragen). Der Grund
ist die Bauweise der IDE — ihr Callstack-Vorrat wird nur gefüllt, wenn ein IDE-
Fenster ihn braucht.

Das Paket fragt jetzt selbst an, wenn die Liste der IDE leer ist:
`TCallStackSupplier` (components/debuggerintf/dbgintfdebuggerbase.pp:949) hat
genau die vier Anfragen, die ein Callstack braucht — `RequestCount(ACallstack)`,
`RequestAtLeastCount(ACallstack; ACount)`, `RequestEntries(ACallstack)` und
`RequestCurrent(ACallstack)` — und `TCallStackBase` die dazugehörigen
Zustandsfelder: `CountLimited(ALimit)`, `LowestUnknown`, `HighestUnknown`,
`SetHasAtLeastCountInfo(ANum)` und das oeffentliche `PrepareRange(AIndex,
ACount)`. Eingebaut ist das in `DbgFramesArray` (src/ide/lm.dbg.pas): Faden der
IDE, Rahmen -1 (der aeusserste, das ist der Haltpunkt) oder eine Zahl aus
`debugger_frames`, dann Vorratsliste der IDE, sonst `m.CallStack.Supplier` mit
den vier Anfragen und `PrepareRange`, dann dieselbe Liste.

Gemessen nach dem Neubau (dbg36: install rc 0, Paketversionszeile wieder da, Port
nach 15 s): die IDE-Pruefung meldet 'Rahmen nach 1 Versuch(en):
["AddUp(1, 10, '\"\"]", '$main', 'FPC_SysEntry+12', …]' und
'debugger_frames zeigt AddUp im obersten Rahmen' — ein Versuch, kein zweiter
Blick; rc 0, 29 Pruefungen (/tmp/lm_live21.log, 12:11:43).

Was bleibt: der zweite Faden eines Programms ist nicht gemessen (die
`thread_id`-Frage ist gebaut, aber das Werfprogramm hat nur einen Faden), und
das Zustandsfeld `FrameDataState` wird nicht zurueckgegeben — wenn der Debugger
nichts weiss, sagt die Antwort eine Zeile mit `note` und einem Hinweis auf
`debugger_threads` und einen zweiten Versuch.


## 22. Ein vom Debugger gestartetes Programm erbt den MCP-Port

Gemessen mit `ss -ltnp`:

```
LISTEN 0 8 0.0.0.0:4571 0.0.0.0:* users:(("project1",pid=272961,fd=16),("lazarus",pid=272896,fd=16))
```

Das Programm, das die IDE unter dem Debugger startet, bekam den Socket der
MCP-Stelle mit (fd 16) und hielt ihn, solange es lebte. Überlebte das Programm
die IDE, stand der nächste IDE-Start auf einem belegten Port.

**Behoben.** `MarkListeningSocketCloseOnExec(FCfg.Port, cloNote)` in
`src/core/lm.procutil.pas` setzt das `FD_CLOEXEC`-Brill auf genau den Descriptor,
der diese Portstelle haelt - direkt nachdem `TFPHTTPServer` in `TMCPServer.Start`
(`src/mcp/lm.mcp.server.pas`) lauscht. Der Descriptor wird ueber die Inode
gefunden: `/proc/net/tcp` und `/proc/net/tcp6` nennen pro Zeile den Zustand
(`0A` = listen), den Hafen als vier Hexziffern und die Inode im zehnten Feld; die
eigenen Deskriptoren in `/proc/self/fd` zeigen als `socket:[<inode>]`. Ein
Ueberall-Durchsuchen von `/proc/self/fd` ware moeglich, aber gefaehrlich: die
Rohre, die der Debugger in das Programm hineinreichen, gingen damit beim `exec`
zu. Der Feldzehner ist keine Vermutung, sondern nachgeprueft
(`awk 'NR==2{for(i=1;i<=12;i++) printf "%d:%s ", i, $i}' /proc/net/tcp`).

Gemessen in der laufenden IDE (`~/.lazarus/lazagent_mcp/server.log`, nicht im
IDE-stderr-Protokoll):

```
lm.mcp.server: listening socket will not survive an exec: 1 listening socket(s)
for port 4571: 1 file descriptor(s) hold this listening socket, 1 marked
```

und am angehaltenen Programm: `ls -l /proc/<pid>/fd | grep -c socket` ergibt 0,
`ss -ltnp` nennt fuer 4571 nur noch `users:(("lazarus",pid=…,fd=16))`. Der
fpcunit-Fall `TTestListeningSocket.TestListeningSocketIsMarkedOnceAndCounted`
haelt das fest (am echten fphttpserver-Sockel: einmal markiert, ein zweiter
Aufruf markiert nichts Neues).

## 23. Haltepunkt-Kommandos (Loggen, Weiterlaufen) sind nicht eingebaut

Die IDE kennt sie — `TIDEBreakPoint.RunCmds`
(`ide/packages/idedebugger/idedebuggerbase.pas`) trägt Kommandos pro Haltepunkt,
und ein loggender Haltepunkt wäre für autonome Läufe praktisch (Beobachtung ohne
Anhalten). Aber die Ausgabe dieser Kommandos geht in dasselbe Debug-Ausgabefenster,
das kein Werkzeug lesen kann (Punkt 19). Eingebaut würde ein Werkzeug Meldungen
versprechen, die niemand zurückholt — deshalb nicht gesetzt. Nachholbar, sobald
ein Weg zu dem Text da ist.

Auch Exception-Haltepunkte ('bei einer unbehandelten Ausnahme anhalten') fehlen:
ein öffentlicher Angriffspunkt dafür ist in den IDE-Quellen nicht zu finden
(`grep` nach `BreakOnException`/`ExceptionBreakpoint` in `ide/*.pas`,
`ide/*.pp` liefert nichts).

## 24. Ein handgeschriebenes `.lpi` muss die Elemente der IDE benutzen

Autonome Läufe bauen ihr Projekt gern selbst. Zwei Elementnamen sind dabei
stillen Fehler: Debug-Info gehört in `<Linking><Debugging><DebugInfoType
Value="dsDwarf3"/>`, eigene Optionen in `<Other><CustomOptions Value="…"/>`.
Geschrieben als `<Linking><Debug_Info>` und `<OtherOptions><CustomOptions>`
liest die IDE kommentarlos nicht — das Projekt meldet `debug_info_type:
"auto"`, und jeder `debug_run` antwortet mit der DWARF-Verweigerung (Punkt 4).
Geprüft wird das mit `project_options {"action": "get"}`, nicht am Ausbleiben
eines Fehlers. Die IDE baute beim Speichern ihre eigene Form: `<PathDelim>` und
`<RequiredPackages>` fehlen hinterher, Unitpfade stehen wieder relativ da.
Am billigsten ist ein Griffs in den Lagerordner: `examples/live_project` (`lmcheck.lpr`, `lmcheck.lpi`, `notinproject.pas`) ist ein Projekt in der Form, die die Pruefung `run_live_check.sh` benutzt, und es laesst sich von Hand oeffnen. Kopieren und anpassen ist weniger fehleranfaellig als dichten - die IDE schreibt beim Speichern ohnehin ihre eigene Form hin.


## 25. `debugger_state` direkt nach `debug_run` darf `stopped` melden

Der Start wird übergeben und nicht abgewartet. Der erste Blick milliseconds
später sieht den Zustand, der **vor** dem Lauf galt: gemessen zuerst
`stopped`, dann `running`, dann `paused`. Ein Warteluft, der `stopped` für das
Ende einer Sitzung hält, bricht zu früh ab und hält das Werkzeug für kaputt —
obwohl Debugger, Haltepunkt und Programm in Ordnung waren (genau so entstand
der Eindruck, die IDE fahre sich beim `debug_run` fest). Regel: erst `running`
sehen, `stopped`/`none` erst danach als Ende werten, und zwischen zwei Blicken
schlafen. Die IDE-Prüfung (`./run_live_check.sh`) macht das so und hält in
fünf Sekunden durch.

## 26. Ein Programm, das von selbst endet, hinterlässt ein Fenster

Endet das laufende Programm ohne Haltepunkt, bleibt in der IDE ein Fenster
'Ausführung beendet' zurück (gemessen als eigener Fenster-Eintrag:
`0x04e013f3 0 lazarus.Lazarus … Ausführung beendet`). Kein Werkzeug fragt es
ab, aber `ide_windows` zeigt es und `ide_close_window` räumt es weg. Ein
autonomer Lauf, der den Debugger ohne Haltepunkt startet, sollte danach auf
das Fenster sehen — sonst steht es beim nächsten Schritt im Weg.

## 27. Ein Projektordner mit alten Zeitstempeln bringt die IDE zum Fragen

`build_project` blieb 603 Sekunden stehen (`elapsed_ms: 603785`), weil die IDE
unterwegs die Frage 'Dateien auf dem Datenträger wurden geändert:' stellte —
dieselben Dateipfade, die sie schon einmal gesehen hatte, waren frisch
geschrieben. `build_status` meldet das auch: `modal_dialog` mit dem Titel und
`modal_note` dazu. Gelöst wurde das Fenster mit `ide_windows` (der Eintrag haengt
`kind: 'a question that waits for an answer'` an) und `ide_close_window`; danach
lief der Bau durch, aber die vier Minuten waren weg.

Ein Skript, das immer wieder dasselbe Hilfsprojekt an denselben Pfaden anlegt,
faellt standing in diese Frage. Die IDE-Pruefung (`tests/live_ide_check.py`)
bekommt deshalb pro Lauf einen eigenen Ordner — `/tmp/lm_live_check/lauf-<zeit>`
— und raeumt alte Laeufe selbst weg. Danach blieb der Bau bei etwa einer Sekunde
und die Frage tauchte gar nicht mehr auf. Wer bei einem echten Projekt arbeitet,
waehlt den anderen Weg: `editor_list` ansehen, den Editor mit `editor_revert`
neu von der Platte laden oder schliessen, und eine schon offene Frage mit
`ide_windows`/`ide_close_window` beantworten, bevor gebaut wird.

## 28. Die IDE schreibt das Paket um — die Versionszeile verschwindet dabei

Wer `lazagent_mcp.lpk` mit einer Versionszeile pflegt, erlebt das gleiche wie die
Entwicklung dieser Runde: der Commit, der `0.3` gesetzt hatte, enthielt am Ende
weder `<Version Value="0.3"/>` noch `<APIVersion Value=""/>` — die IDE hatte die
Datei beim Einbau des Pakets neu geschrieben und die leeren Felder weggelassen.
Ein `.lpk`, das von der IDE angefasst wurde, ist deshalb kein verlässlicher Ort
fur die Versionsnummer.

Dagegen: `install_ide.sh` traegt die Version (`PKG_VERSION`) nach dem Einbau
wieder in die Datei ein, und die maschinenlesbare Antwort kommt aus dem Paket
selbst — `MCP_SERVER_VERSION` in `src/ide/lm.controller.pas` geht in
`serverInfo.version` beim `initialize` ein. Fuer einen agentischen Lauf gilt:
Version an `initialize` oder an `CHANGELOG.md` ablesen, nicht am `.lpk`.
## 29. Eine IDE in einer fremden Ablage fragt nach ihrem eigenen Programm

`LM_SCRATCH_IDE=1 ./run_live_check.sh` laesst fuer die Pruefung eine eigene IDE in
einer leeren Ablage auf einem eigenen Hafen hoch. Nimmt man dabei die
Einstellungsdateien einer anderen Ablage hin (ohne sie kaeme die
Ersteinrichtung), fragt die IDE: 'Incorrect configuration directory found'
(deutsch 'Fehlerhaftes Konfigurationsverzeichnis gefunden'). Der Grund steht in
`ide/main.pp:1307-1345`: die Ablage merkt sich in
`environmentoptions.xml` unter `LastCalledByLazarusFullPath`, mit welchem
Programm sie zuletzt benutzt wurde, und vergleicht das mit dem laufenden
Programm und mit `PCP/bin/<name>`. Passt keins von beiden, gibt es die Frage —
und die beantwortet in einem agentischen Lauf niemand.

Gemessen: die Ablage `/tmp/lm_pcp_man2` mit den Dateien aus `~/.lazarus`
(`LastCalledByLazarusFullPath Value="/usr/share/lazarus/4.8.0/lazarus"`) und
gestartetem `~/.lazarus/bin/lazarus` — ein Fenster mit genau diesem Titel, kein
MCP-Dienst auf dem Hafen, die Pruefung endete nach 120 s mit rc 2. Dieselbe
Konstellation laeuft in `~/.lazarus` selbst durch, weil dort `PCP/bin/lazarus`
dem laufenden Programm entspricht und die Pruefung deshalb greift.

Die Pruefung schreibt den Wert deshalb um (`sed` auf
`LastCalledByLazarusFullPath`, `run_live_check.sh`). Wer eine IDE manuell in
einer fremden Ablage starten will, hat dasselbe eine Zeile lang.

## 30. Zwei IDEs auf einem Hafen sind nicht zu unterscheiden

Der Prueflauf prueft vor dem Start, ob der Hafen schon belegt ist, und laesst
dann ab ('Hafen 4599 ist schon belegt - die Pruefung weiss nicht, wer dort
antwortet'). Welcher Prozess einen Hafen haelt, steht in `ss -ltnp`; die IDE
selbst nennt ihren Hafen nirgends in einer Antwort, und `project_info` sagt nichts
darueber.
## 31. Das Profil haelt ein aelteres IDE-Binaer, und die Pruefung merkt es

`install_ide.sh` baut das IDE-Binary dorthin, wo die Lazarus-Quellen liegen.
Startet man danach `~/.lazarus/bin/lazarus`, laeuft unter Umstaenden ein Stueck
von gestern: gemessen meldete die laufen IDE auf `initialize`
`"version":"0.8"`, waehrend das Lager `MCP_SERVER_VERSION = '0.9'` hatte und das
frisch gebaute Binary im Quellordner lag. Haltepunkte, Werkzeuge und Antworten
stammen dann aus dem alten Binary, und die Pruefung laeuft trotzdem gruen durch —
sie misst nur etwas anderes als den aktuellen Quelltext.

Beide Seiten sind jetzt geschlossen: `install_ide.sh` uebernimmt das gebaute
Binary ins Profil (`IDE-Binaer uebernommen: /home/muckl/.lazarus/bin/lazarus
(Quelle: /home/muckl/src/lazarus_4_8/lazarus)`), und `run_live_check.sh` fragt
vor jedem Lauf die Version der laufen IDE ab und vergleicht sie mit der aus
`src/ide/lm.controller.pas`:

    ACHTUNG: die laufende IDE meldet Version 0.8, das Lager hat 0.9 - das
    IDE-Binaer ist aelter als der Quelltext (install_ide.sh uebernimmt es ins
    Profil). Neu installieren oder mit LM_STRICT_VERSION=1 abbrechen.

Mit `LM_STRICT_VERSION=1` bricht die Pruefung in solch einem Fall mit rc 3 ab
(gemessen); ohne die Variable laeuft sie weiter und sagt es deutlich.

## 32. Die Pruefung braucht ein Display; ohne Desktop hilft ein eigener Xvfb

Ohne `DISPLAY` kommt keine IDE hoch, auch nicht die Hilfs-IDE der Pruefung.
Fehlt das Display des Benutzers und ist `Xvfb` installiert, geht in
`LM_SCRATCH_IDE`-Laufen ein eigener hoch (Display 99 oder der naechste freie),
und die Pruefung laeuft darauf: gemessen `env -u DISPLAY
LM_SCRATCH_IDE=1 LM_LIVE_TIMEOUT=300 ./run_live_check.sh` → 'eigener Display :99
(Xvfb, pid 320493)', 'Hilfs-IDE in /tmp/lm_pcp_check auf Hafen 4599 (Protokolle:
/tmp/lm_scratch_ide, Display :99)', 31 Pruefpunkte, rc 0. Ohne Xvfb auf dem
Rechner bricht sie mit rc 2 und einem deutlichen Hinweis ab.

Fallstrick beim Einrichten: die spaetere Zeile `trap stop_scratch_ide EXIT INT
TERM` ueberschreibt ein vorher gesetztes `trap 'stop_scratch_ide; stop_xvfb' …`
— der Xvfb blieb am Leben (pid 320493 lief nach dem Lauf weiter). Beide Fallen
muessen in derselben trap-Zeile stehen.


## 33. Ein Haltepunkt auf einer Zeile ohne Code haltet nie, und niemand sagt es

Gemessen: Haltepunkt auf Zeile 13 von `examples/live_project/lmcheck.lpr` - das
ist die Zeile `program lmcheck;`. `debug_breakpoint` antwortet wahrheitsgemaess
'breakpoint at …:13 now stands; debugger_state shows when the program stops on
it', `debug_run` meldet, die Aktion sei gelaufen, und danach steht der Zustand
`idle` mit dem Hinweis 'nothing stands still right now'. Kein Fehler, kein
Fenster, keine Warnung: die IDE nimmt einen Haltepunkt auf einer Zeile, die keinen
Code fuehrt, einfach hin und haelt dort nie.

Was dagegen hilft: die Zeile nicht raten, sondern aus `code_outline` oder
`read_file` nehmen (im Beispiel Zeile 24, `sum := a + b;`) und nach `debug_run`
auf `running` oder `paused` im Zustand schauen. Das Erklaerungsstueck gehoert in
die Antwort von `debugger_state`, und ein `stopped`/`none` gleich nach dem Start
ist ohnehin legitim (Punkt 25). Die IDE-Pruefung sucht ihre Haltzeile selbst und
nimmt die **letzte** Zeile mit dem Merker, nicht die erste.

## 34. Der eingebaute Debugger beantwortet immer nur eine Auswertung auf einmal

Vier Ausdruecke in einem Aufruf (`debugger_evaluate {"expressions": ["sum","i","v",
"code"]}`) waren 2026-11-16 um 18:35 sofort alle vier angenommen ("4 question(s)
are asked, 0 refused"), aber im Antwortenring standen drei Mal `"ok": "no"` mit
leerem Text und nur bei `code` ein Wert. Dieselben Ausdruecke einzeln und mit
1,3 s Abstand (18:36) brachten vier richtige Antworten: `sum` Double `0`, `i`
LongInt `0`, `v` Double `120`, `aList.Count` `Member not found: Count`. Der
eingebaute FpDebug-Debugger_traegt eine Auswertung nach der anderen ab; unmittelbar
hintereinander gestellte Fragen verlieren ihre Antworten.

Was das Paket dagegen tut: `DbgEvaluateSpread` in `src/ide/lm.dbg.pas` fragt die
Ausdruecke einzeln ab und haelt `EVAL_SPREAD_MS = 1200` dazwischen (eigener Thread
`TEvalSpreadThread`, jede Frage in den Hauptthread der IDE eingereiht). Der
Werkzeugtext sagt, dass die Antworten kurz darauf bei `debugger_values` stehen, und
jede Antwort tragt den Ausdruck, den sie beantwortet (`"asked": "sum"`), damit ein
Agent sie zuordnen kann. Ein Agent kann die Serienauswertung nicht durch einen
einzelnen Aufruf beschleunigen: wer alle Werte will, fragt und schaut dann erneut.

## 35. Ein Funktionsergebnis in der Bedingung mit dem leeren Text vergleichen kann in den falschen Zweig fuehren

Gemessen 2026-11-16 mit demselben Aufruf im selben Programm: um 19:00:53 stand im
Protokoll `lm.dbg: the spread question "v" came back with no reason: ` — die
Absage ohne Grund, obwohl keine der drei Absage-Stellen von `DbgEvaluateStart`
protokolliert hatte (ihre Texte sind im Binaer mit `strings` nachgewiesen). Um
19:11:55, nachdem die Frage erst in eine lokale Variable geschrieben und dann
geprueft war, zeigte dieselbe Protokollstelle `brachte die Antwort [asked; the
debugger answers in its own time, …] und den Grund []`. Die betroffene Zeile war
`if DbgEvaluateStart(FCurrent, refused) = '' then` — Vergleich des Ergebnisses
einer Funktion mit `out`-Parameter direkt mit `''` in der Bedingung.

Vier Nachbauten zeigen es nicht: freie Funktion mit `out`-Parameter im
Hauptprogramm, Methodenform mit Feld-Variablen, Thread-Methode, eigene Unit mit
Interface-Deklaration und Aufruf aus einer Thread-Methode; jeweils mit `-O-`,
`-O1`, `-O2` und `-OoREGVAR` gebaut (Unterlagen /tmp/lm_repro/m.pas,
/tmp/lm_repro/v.pas, /tmp/lm_repro2/u.pas). Der Ausloeser ist also unbekannt, und
im Lager steht die Regel dagegen: Regel 6 in `check_sources.sh` meldet jede Stelle,
an der das Ergebnis einer Funktion mit `out`-Parameter in einer `if`/`while`/
`until`-Bedingung mit dem leeren Text verglichen wird (mit einem Wegwerf-Aufbau
bewiesen: `src/ide/lm_ruleproof_tmp.pas:14` wurde gemeldet, nach dem Loeschen war
der Lauf wieder rc 0).
