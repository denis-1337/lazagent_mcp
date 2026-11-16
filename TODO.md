# TODO — was an lazagent_mcp offen ist

Jeder Punkt nennt, warum er offen ist und wo der Angriffspunkt liegt. Punkte,
die nur "geht nicht" waeren, stehen in `LIMITATIONS.md`; hier steht, was gebaut
werden koennte.

## Debugger

1. **Register: Flag-Bits und rohe Bytes.** `debugger_registers` holt Werte beim
   Lieferanten des laufenden Debuggers, nach Faden und Rahmen getrennt, und legt
   zu einem verlangten `format` Hex und Binary aus eigener Rechnung bei
   (`"other_forms": "hex $00481C20, bin 10010000001110000100000"`), weil der
   Debugger pro Register nur `formats: "default"` anbietet. Was fehlt: die
   Flag-Bits und rohe Bytes der CPU-Fenster
   (`TRegisterDisplayValue.AddFormats`, `ValueObjFormat[rdhfHexadecimal]`) —
   Punkt 18.

2. **Rahmen-Anzeige nach einem Halt beschleunigen.** Der Stapel wird jetzt selbst
    beim Debugger angefragt (`st.PrepareRange(0, 24)` in `DbgFrameArray`,
    src/ide/lm.dbg.pas) und die Antwort sagt, dass ein zweiter Blick reicht
    (Punkt 21, gemessen: Regelfall nach einem Versuch). Offen ist, die Rahmen
    schon beim Uebergang in `dsPause` vorzubereiten: im Zustands-Abo
    (`TDbgWatcher.StateChanged` in `src/ide/lm.dbg.pas`) den Abruf anstossen —
    der Laeuft in einem fremden Thread, deshalb ist Vorsicht noetig (die IDE
    assertet an mehreren Stellen den Hauptthread,
    fpdebugdebugger.pas:820). Auf dem Hauptthread schlafen geht nicht.

3. **Programm-Konsole nur mit einem Debugger, der sie baut.** Der eingebaute
   Dwarf-Debugger erzeugt kein Pseudo-Terminal
   (`TDebuggerIntf.GetPseudoTerminal` gibt `nil` zurueck,
   `components/debuggerintf/dbgintfdebuggerbase.pp:5704`; im ganzen Quelltext baut
   nur `gdbmidebugger.pp:8636` eines), und die IDE-Bruecke `InitPseudoTerminal`
   ist in 4.8 ein leerer Rumpf (`ide/debugmanager.pas:2011`). Nachholbar waere,
   dem Programm selbst ein Pseudo-Terminal zu geben (eigener Start mit `forkpty`
   und Weitergabe an den Debugger) — Punkt 19.

4. **Angehaengte Programme: der Debugger sagt nichts zurueck.** Die Liste fehlt
   nicht mehr — `debugger_processes` liesft sie aus `/proc`, deutlich als
   Paket-Herkunft markiert. Aber eine UEbernahme meldet der eingebaute Debugger
   nirgends: weder Absage noch Erfolg (gemessen an einem toten `sleep`, Punkt 20).
   Angreifbar ueber das Zustands-Abo (`TDbgWatcher.StateChanged`) — wenn nach
   `debug_attach` kein `dsPause` kommt, war die UEbernahme nichts.

5. **Haltepunkt-Kommandos (Loggen, Weiterlaufen).** `TIDEBreakPoint.RunCmds`
   exists, aber die Ausgabe geht in dasselbe unlesbare Debug-Fenster — ohne
   lesbare Ausgabe bringt es nichts (Punkt 23). Erst nach Punkt 3 bauen.
6. **Exception-Haltepunkte.** Kein Angriffspunkt in den IDE-Quellen gefunden
   (`grep` nach `BreakOnException`/`ExceptionBreakpoint` in `ide/*.pas`,
   `ide/*.pp`) — Punkt 23. Wer auf unbehandelte Ausnahmen reagieren will, laeuft
   das Programm aussen und liest den Exit-Code.

## IDE-Steuerung

7. **Der MCP-Port ueberlebt kein `exec` mehr (erledigt).**
    `MarkListeningSocketCloseOnExec` in `src/core/lm.procutil.pas` setzt das
    Brill auf genau den lauschenden Descriptor (Inode aus `/proc/net/tcp`,
    Deskriptor aus `/proc/self/fd`), aufgerufen in `TMCPServer.Start`. Gemessen:
    das angehaltene Programm haelt 0 Sockel, der Log sagt 'listening socket will
    not survive an exec: …1 marked', und der fpcunit-Fall `TTestListeningSocket`
    haelt das fest. Punkt 22 in `LIMITATIONS.md` ist auf 'Behoben' gezogen.

8. **Gliederung: Vorwaertserklaerungen und inline-Rumpfe.** Memberschaft einer
   Klasse ist drin (Punkt 2, mit Sichtbarkeit und Klassenname als Bereich). Offen
   bleiben drei Ecken: eine Klasse, die erst spaeter vollstaendig definiert wird
   (`TFwd = class;` und die Definition weiter unten), zahlt ihre members nicht auf
   die Vorwaertserklaerung ein; ein Methodenrumpf innerhalb der Klasse
   (`procedure TFoo.Bar; begin … end;`) wird nicht nach lokalen Groessen und
   verschachtelten Typen durchsucht; und `default` sagt nur, dass keine
   Sichtbarkeitszeile vorausging. Weg: die Klassen-`owners` beim Treffen einer
   spaeteren vollen Definition umhaengen, oder — falls die CodeTools-Gliederung je
   erreichbar wird — `CodeToolBoss.Explore` mit `simpleparser`; beides ist nicht
   angebaut.

9. **Formular-Designer** (Punkt 5): erreichbar ist aus `lazideintf` nur
   `LazarusIDE.DoOpenComponent`. Controls setzen/loeschen waere nur ueber die
   Formular-Editor-Pakete (`formediting.pas`, `customformeditor.pas`) moeglich,
   die keine installierbare Schnittstelle haben. Bisheriger Weg: `.lfm` als Text
   schreiben und die IDE neu lesen lassen.
10. **`fpcunit`-Testlaeufe aus der IDE** (Punkt 6): keine aufrufbare Lauframme in
    den IDE-Paketen. Der gangbare Weg bleibt ein Testprogramm bauen und mit
    `run_program` starten — das laesst sich als Werkzeug
    (`run_fpcunit_project`) bauen, das genau diese Folge automatisiert.

## Werkzeugqualitaet

11. **Grossen Projekten fehlen Wurzel-Listen und ein Tokenbudget** (Punkt 11):
    `find_usages`/`read_file` antworten heute mit Stueckelchen und Zaehlern, aber
    ohne die Wurzel, von der aus sie suchen, und ohne "brich bei N Zeichen pro
    Werkzeug und sag, was fehlt" — beides ist nachrustbar.
12. **Die IDE-Pruefung auf eigener Umgebung laeuft ohne Desktop.** Sie startet
    eine eigene IDE in eigener Ablage und auf eigenem Hafen
    (`LM_SCRATCH_IDE=1 ./run_live_check.sh`), und ohne `DISPLAY` holt sie sich
    einen eigenen Xvfb (Punkt 32 in `LIMITATIONS.md`). Gemessen: 31 Pruefpunkte,
    rc 0, mit und ohne Display; die IDE des Benutzers bleibt unberuehrt. Offen:
    ein `Xvfb` ohne Fenstermanager liefert keine zuverlaessigen Fenstertitel, die
    Frage-Erkennung der Pruefung sieht dort also nichts — ein Zweig mit
    `openbox`/`metacity` (oder `wmctrl`-Freigabe) waere der naechste Schritt,
    damit eine fragende IDE auch auf eigenem Display erwischt wird.

13. **Antworttexte gemischt zweisprachig.** Werkzeugtexte sind Englisch (Agenten
    lesen sie), die Dokumentation Deutsch. Fuer eine veroeffentlichte Fassung
    sollte eine Sprache konsequent sein.

## Doku und Verpackung

14. **Version und Verpackung**: Zahlentraeger sind `MCP_SERVER_VERSION`
    (`src/ide/lm.controller.pas`, maschinenlesbar in `initialize`), `PKG_VERSION`
    (`install_ide.sh`, schreibt die Versionszeile ins `.lpk` zurueck, weil die IDE
    sie beim Einbau loescht) und `CHANGELOG.md`. Staende bis v0.9 im Lager,
    v0.10 (Antwortschluessel, Sockel-Brill) folgt in dieser Runde.
15. **Das Werfstueck im Lager ist geprueft, aber nicht vollständig.** Der
    fpcunit-Fall `TestShippedExampleHoldsWhatTheIdeCheckNeeds` in
    `tests/test_mcp.lpr` haelt `examples/live_project` zusammen: Merker-Zeile
    ausserhalb von Kommentaren, Routine `AddUp`, Programmkopf, members von
    `notinproject.pas` samt Sichtbarkeit (73 Faelle). Offen: der Fall prueft
    nicht, ob die DWARF-Zeile im Projekt und die Konsolenzeile noch dastehen —
    ein zweiter Blick in die `.lpi` (Textsuche nach `<DebugInfoType Value=
    "dsDwarf3"/>`) waertlos, aber billig, und die IDE-Pruefung allein faengt so
    etwas erstspaet.

16. **Antwortschluessel sind jetzt einheitlich (erledigt).** `debugger_locals`
    antwortet `locals[]`, `debugger_values` antwortet `values[]`; das
    frueher `answers` genannte Feld gibt es in den beiden Werkzeugen nicht mehr,
    die IDE-Pruefung liest `values`/`locals` und faellt auf `answers` zurueck,
    damit ein aelteres IDE-Binaer nicht im Regen steht. Offen bleibt nur noch,
    die Schluessel auch in den **Werkzeugtexten** zu nennen, damit ein Agent sie
    nicht aus `TOOLS.md` holen muss.

## Befunde aus der Uebungspraxis am 2026-11-16 (Projekt lmbudget)

Diese Punkte sind bei der Praxis-Uebung aufgefallen ("kleines Programm bauen und
die Funktionalitaet in der Praxis testen"): GUI-Projekt
/home/muckl/mcp_praxis/lmbudget, gebaut und gehalten bei ubudget.pas:57, gemessen
zwischen 17:55 und 19:05 mit dem Paket 0.11.

17. **Leere Antwortzeile bei der Serienauswertung (offener Fehler).**
    `debugger_evaluate {"expressions": […]}` fragt die Ausdroecke einzeln mit
    Pause ab (`TEvalSpreadThread`, src/ide/lm.dbg.pas), damit der eingebaute
    Debugger sie der Reihe nach beantwortet. Seitdem erscheint pro Ausdruck
    **zusaetzlich** eine Zeile `"ok": "no"` mit leerem Text, direkt vor der
    echten Antwort: gemessen 19:00:53 `v` zuerst `no`/leer, dann `yes`/120;
    19:00:54 `sum` ebenso. Die leeren Meldungen des Debuggers faengt die
    Vorpruefung in `TEvalSink.Res` ab (`FGhostAnswers`, Anstieg in
    `skipped_empty_answers`) — der Zaehler blieb aber 0, die Zeile kommt also von
    anderswo. Der Schreiber ist `TEvalSpreadThread.AskOne`: sie laeuft in den
    Zweig fuer eine Absage, obwohl `DbgEvaluateStart` ablehnende Gruende setzt.
    Die drei Zweig-Protokolle von `DbgEvaluateStart` (kein Manager, Zustand
    erlaubt keine Auswertung, `m.Evaluate` sagt nein) sind im Binaer enthalten
    (`strings` nachgewiesen), aber **keines** erschien im Protokoll. Stand:
    AskOne protokolliert jetzt bei jeder Frage Ausdruck, Rueckgabe und Grund
    (`lm.dbg: die Auswertung <x> brachte die Antwort […] und den Grund […]`) —
    der naechste Lauf zeigt, ob die Funktion wirklich leer zurueckkommt oder die
    Bedingung im Code das Problem ist. Verdaechtig: die Kette
    `if DbgEvaluateStart(FCurrent, refused) = '' then` (Ergebnis eines
    Funktionsaufrufs mit `out`-Parameter direkt mit '' vergleichen); dieselbe
    Kette steht auch in src/ide/lm.ideapi.pas:792 (`if EditorSetText(…) <> ''`)
    und an vier weiteren Stellen (grep: `if Funktion(…) = ''`). Angriffspunkt:
    Rueckgabe erst in eine lokale Variable, dann pruefen, und eine
    `check_sources.sh`-Regel gegen Vergleiche eines Funktionsaufrufs mit '' in
    der Bedingung.

18. **Haltepunkt auf einer Zeile ohne Code erklaert sich nicht.** Ein Haltepunkt
    auf der Programmdeklaration (lmcheck.lpr Zeile 13) wird als gesetzt
    bestaetigt, das Programm laeuft frei durch, `debugger_state` sagt `idle`
    oder `running`, und nichts weist darauf hin, dass die Zeile keinen Code
    traegt. LIMITATIONS Punkt 33 beschreibt es. Angriffspunkt:
    `debug_breakpoint` (src/ide/lm.tools.code.pas / lm.ideapi.pas) kennt den
    Text der Datei schon (`SourceTextForScan`) und die Gliederung
    (`PascalOutline`, src/core/lm.textscan.pas) — eine Warnung 'diese Zeile
    haelt keinen Code, der Haltepunkt kann nicht erreicht werden' ist billig und
    ohne Debugger moeglich.

19. **Unbelegte lokale Werte sehen aus wie Messwerte.** Am Funktionsanfang
    (Haltepunkt auf der `begin`-Zeile) lieferte `debugger_locals`
    `sum 2.39014344996191E-315`, `i 29632`, `v …E-315` — Rohe Speicherinhalte,
    nachdem der Typ mitgegeben wird (`"type": "Double"`), aber ohne Markierung.
    Die IDE zeigt an derselben Stelle einen Platzhalter im Lokal-Fenster (Screenshot
    2026-11-16 18:07); der Text ist in den IDE-Quellen, in den .po-Dateien und im
    Binaer nicht zu finden (`grep`/`strings` ohne Treffer), also ueber die
    Anzeige-Kodierung des Lokal-Fensters suchen, nicht ueber die meldung.
    Angriffspunkt: `TLocalsValue`/`TWatchResultData`
    (ide/packages/idedebugger/idedebuggerbase.pas:244,
    idedebuggerwatchresult.pas) — vermutlich entscheidet `ValueKind`
    (`TWatchResultDataKind`) ueber 'noch keinen Wert'; die eigene Antwort koennte
    `"reported_by_debugger"` auch fuer 'kein Wert' setzen statt den Rohspeicher
    als Zahl zu zeigen.

20. **Ausdrucks-Antworten sind ueber die Reihenfolge zugeordnet.** Der Debugger
    schickt seine Antwort ohne die Frage, deshalb wird die aelteste offene Frage
    aus `EvalAsked` abgeholt (`TEvalSink.Res`). Haelt der Debugger die Reihenfolge
    nicht, gehort ein Wert zum falschen Ausdruck. Angriffspunkt: die
    Rueckrufs-Signatur `procedure Res(Sender: TObject; ASuccess: Boolean;
    ResultText: String; ResultDBGType: TDBGType)` — der `Sender` konnte das Objekt
    sein, das den Ausdruck kennt; nachsehen, welche Klasse der Debugger dort
    schickt (in `TWatchResultData`-Naehe, ide/packages/idedebugger/).

21. **Nach einem IDE-Neustart ist der Debugger-Knopf zu, bis gebaut wurde.**
    `debug_run` wurde abgewiesen, weil `ecRunWithDebugging` in der frischen
    Sitzung nicht freigeschaltet war; die Antwort nennt jetzt den Grund und
    `build_project` als Ausweg (`CommandRefusal`, src/ide/lm.ideapi.pas:1740).
    Eine bequemere Form: `debug_run` koennte das Bauen selbst einreihen und in
    der Antwort sagen, dass es erst gebaut hat — Entscheidung offen, weil ein
    ungewollter Bau Zeit kostet und Grenzen ueberschreiten kann.

22. **Ein fremder MCP-Klient haelt an einer toten Sitzung fest.** Nach einem
    IDE-Neustart antwortete der in pi eingebaute Klient jeden Aufruf mit
    `MCP HTTP request failed with status 400: {"error":{"code":-32602,"message":
    "unknown or missing session: send the Mcp-Session-Id header that initialize
    answered"}}`. Das ist richtig so (der Server erfindet keine Sitzung), aber ein
    Klient ohne erneuten Handshake bleibt stumm. Angriffspunkt: nichts am Server
    zu aendern — der Befund gehoert in die Doku (IDE_INTEGRATION.md) als Hinweis,
    dass ein Klient nach einem IDE-Neustart `initialize` erneut senden muss.

23. **Ein Zugrifffehler in `debug_breakpoint`, einmal, nicht wieder bekomen.**
    Gleich nach der IDE-Pruefung (die ihr Hilflaufprojekt schliesst) meldete
    `debug_breakpoint {"action":"set", …}`:
    `tool debug_breakpoint failed: main-thread action failed: EAccessViolat…`
    (der Rest der Meldung ist nicht aufgeschrieben). Beim direkten Nachschlag
    kurz darauf antwortete dasselbe Werkzeug sauber: "breakpoint at
    /home/muckl/mcp_praxis/lmbudget/ubudget.pas:57 set, but: no project is open
    in this IDE …". Drei Nachbauten brachten den Fehler nicht: Projekt oeffnen,
    Haltepunkt setzen, schliessen, dreimal setzen (zwei Durchlaeufe); Projekt
    oeffnen, Haltepunkt setzen, Projektmapde loeschen, danach setzen; Projekt
    schliessen, `build_project` (antwortet ehrlich `build_result: "no project
    open"`), danach setzen. Stand: der Hauptthread-Helfer meldet solche
    Fehlermeldungen (`src/ide/lm.maintread.pas:413`
    `raise EMainThreadCall.Create('main-thread action failed: ' + err)`), das
    Paketprotokoll unter `~/.lazarus/lazagent_mcp/server.log` traegt die Zeile.
    Naechster Schritt, falls es wieder auftritt: die Stelle in
    `debug_breakpoint` (src/ide/lm.tools.code.pas) nach dem Schliessen eines
    Projekts prüfen — verdaechtig ist der Blick auf die Projektdateien, nachdem
    die IDE ihr Projekt freigegeben hat.
