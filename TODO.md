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

7. **Der MCP-Port bleibt beim Kind.** Das unter dem Debugger gestartete Programm
   erbt den Listening-Socket (Punkt 22, gemessen: `users:(("project1",pid=…,
   fd=16),("lazarus",pid=…,fd=16))`). Der Descriptor gehoert `TFPHTTPServer` und
   ist privat (`FServer : TInetServer;`,
   `packages/fcl-web/src/base/fphttpserver.pp:121`). Weg: eigene
   `TFPHTTPServer`-Teilklasse, die den Listen-Socket erzeugt und `FD_CLOEXEC`
   setzt, oder ein eigener Accept-Kreis ueber `TInetServer` aus fcl-web.
   Ein pauschales `FD_CLOEXEC` ueber `/proc/self/fd` verbietet sich, weil damit
   auch die Debugger-Rohre ins Kind beim `exec` zugingen.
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
12. **Die IDE-Pruefung auf eigener Umgebung ist ausbaufaehig.** Sie kann eine
    eigene IDE hochfahren und wieder beenden: `LM_SCRATCH_IDE=1 ./run_live_check.sh`
    (Ablage `LM_SCRATCH_PCP`, Default `/tmp/lm_pcp_check`; Hafen `LM_PORT`, Default
    4599; Protokolle unter `/tmp/lm_scratch_ide`; gemessen rc 0, 29 Pruefungen,
    'Hilfs-IDE antwortet nach 2s auf Hafen 4599'). Nodig dafuer war der
    `LastCalledByLazarusFullPath`-Umzug (Punkt 29) und die Rueckfrage-Erkennung
    ueber die Fenstertitel. Offen: ein Display wird vorausgesetzt (`DISPLAY`,
    Default `:0`) — ohne X ist nichts geprueft; ein `Xvfb`-Zweig und das
    Mitzaehlen der IDE-Fenster (eine Pruefung, die keine Fenster zuruecklaesst)
    fehlen.

13. **Antworttexte gemischt zweisprachig.** Werkzeugtexte sind Englisch (Agenten
    lesen sie), die Dokumentation Deutsch. Fuer eine veroeffentlichte Fassung
    sollte eine Sprache konsequent sein.

## Doku und Verpackung

14. **Version und Verpackung**: `lazagent_mcp.lpk` traegt `0.5` seit dieser
    Runde (IDE-Pruefung, `discard_unsaved`, die Haltepunkt-Ansage, Fristen in den
    Skripten); beim naechsten Stand anheben und `CHANGELOG.md` weiterschreiben.
15. **Beispiel-Projekt ist da, pflegebeduerftig.** `examples/live_project`
    (`lmcheck.lpr`, `lmcheck.lpi`, `notinproject.pas`, dazu `examples/README.md`)
    ist die Vorlage, die `tests/live_ide_check.py` jetzt kopiert statt sie zu
    dichten — dieselben Dateien sind damit von Hand in der IDE zu oeffnen. Offen:
    es gibt keine Pruefung, dass die Vorlage noch zu dem passt, was die Pruefung
    erwartet (Merker-Zeile, lokale Namen, DWARF-Zeile). Ein fpcunit-Fall, der die
    Vorlage durch `PascalOutline` jagt und die Schluesselwoerter vergleicht, waere
    der billige Weg.

16. **Die Schluessel der Antworten sind uneinheitlich.** `debugger_locals` und
    `debugger_values` antworten `{"answers": […]}`, `debugger_frames`
    `{"frames": […]}`, `debugger_events` `{"events": […]}`. Agenten muessen den
    Schluessel raten — die IDE-Pruefung musste zweimal auf `answers` umgestellt
    werden, weil sie `values` und `locals` vermutet hatte. Ein gleichmaeutiger
    Schluessel (oder eine Zeile im Werkzeugtext, die ihn nennt) macht
    nachgebaute Pruefungen billiger.
