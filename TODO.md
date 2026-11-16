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
8. **Gliederung bis auf die Memberschaft einer Klasse.** `code_outline` steht
   (Mustertext in `src/core/lm.textscan.pas`, Punkt 2), aber Felder, Properties
   und Sichtbarkeitsabschnitte einer Klasse fehlen. Die Gliederungs-API der
   CodeTools haengt an `simpleparser`, die hier nicht existiert; erreichbar
   waeren `CodeToolBoss.Explore` (liefert `true`, Knoten aber untypisiert) oder
   die deklarativen Listen der CodeTools (`CodeToolFunctionDeclarations`,
   `CodeToolUnitDeclarations`) — beides ist nicht angebaut.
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
12. **Die IDE-Pruefung braucht eine von Hand gestartete IDE.** Erfuellt ist, was
    hier stand: `tests/live_ide_check.py` mit `run_live_check.sh` deckt die
    Debugger-Folge (Haltepunkt, `debug_run`, Rahmen, lokale Werte, Ausdrueke,
    Setzen, Threads, Ereignisse, `debug_stop`) samt Projekt, Gliederung und
    Fenstern ab — 23 Pruefungen, gemessen 'OK: die Pruefungen gegen die laufende
    IDE sind erfuellt'. Offen bleibt die Umgebung: der Lauf verlangt eine IDE auf
    Port 4571 (sonst rc 2 mit Hinweis) und faehrt sie nicht selbst hoch. Weg: ein
    eigener `--pcp`-Ordner plus `LM_PORT`, starten, pruefen, aufrumen — eventuell
    ohne Bildschirm (`Xvfb`). Dabei nicht den Port der echten IDE besetzen und
    kein Kind zurcklassen, das den MCP-Port geerbt hat (Punkt 7).
13. **Antworttexte gemischt zweisprachig.** Werkzeugtexte sind Englisch (Agenten
    lesen sie), die Dokumentation Deutsch. Fuer eine veroeffentlichte Fassung
    sollte eine Sprache konsequent sein.

## Doku und Verpackung

14. **Version und Verpackung**: `lazagent_mcp.lpk` traegt `0.5` seit dieser
    Runde (IDE-Pruefung, `discard_unsaved`, die Haltepunkt-Ansage, Fristen in den
    Skripten); beim naechsten Stand anheben und `CHANGELOG.md` weiterschreiben.
15. **Beispiel-Projekt fuer die Dokumentation**: die Messungen dieser Runde
    stammen aus einem Hilflauf unter `/tmp` (`tests/live_ide_check.py` schreibt
    sein Projekt selbst und loescht es wieder). Ein kleines `examples/`-Projekt
    im Paket, an dem die Debugger-Werkzeuge vorgefuehrt werden, macht die Doku
    nachbaubar und ist auch die Unterlage fuer Punkt 12.
16. **Die Schluessel der Antworten sind uneinheitlich.** `debugger_locals` und
    `debugger_values` antworten `{"answers": […]}`, `debugger_frames`
    `{"frames": […]}`, `debugger_events` `{"events": […]}`. Agenten muessen den
    Schluessel raten — die IDE-Pruefung musste zweimal auf `answers` umgestellt
    werden, weil sie `values` und `locals` vermutet hatte. Ein gleichmaeutiger
    Schluessel (oder eine Zeile im Werkzeugtext, die ihn nennt) macht
    nachgebaute Pruefungen billiger.
