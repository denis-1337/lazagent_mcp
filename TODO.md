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
