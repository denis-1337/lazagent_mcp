# TODO — was an lazagent_mcp offen ist

Jeder Punkt nennt, warum er offen ist und wo der Angriffspunkt liegt. Punkte,
die nur "geht nicht" waeren, stehen in `LIMITATIONS.md`; hier steht, was gebaut
werden koennte.

## Debugger

1. **Roh-Register zeigen.** Die IDE fuellt ihre Registerliste nur fuer ihr
   eigenes CPU-Fenster (`TIdeRegistersMonitor.RequestData(ARegisters:
   TCurrentIDERegisters)` ist geschuetzt). Weg: eine eigene
   `IDbgRegistersListIntf` beim Lieferanten `TRegisterSupplier
   (components/debuggerintf/dbgintfdebuggerbase.pp:797)` anmelden — rund zwanzig
   Methoden inklusive Anfrage-Signalisierung. Siehe `LIMITATIONS.md` Punkt 18.
2. **Callstack eines Halts zuverlaessig liefern.** Gleich nach `debug_run` kann
   `debugger_frames` leer sein (Punkt 21). Ansatze: (a) beim
   Zustands-Abo (`TDbgWatcher.StateChanged` in `src/ide/lm.dbg.pas`) den
   Callstack-Abruf der IDE anstossen, sobald `dsPause` erreicht ist; (b)
   zweistufig wie bei `debugger_evaluate` — Anfrage annehmen, Rahmen bei
   `debugger_frames` nachreichen. Auf dem Hauptthread schlafen geht nicht: der
   Debugger-Thread braucht ihn.
3. **Konsolen-Text des Programms.** Die IDE richtet eine Programm-Konsole nur
   fuer Debugger ein, die sie unterstuetzen (`ide/debugmanager.pas:
   InitPseudoTerminal`, `if not HasConsoleSupport then exit;`). Fuer den
   internen Dwarf-Debugger fehlt die Speisung; der Text liegt in den privaten
   Debug-Fenstern (`FDialogs`). Nachholbar, wenn ein Weg zu diesem Text (oder zu
   einem eigenen Pseudo_terminal-fuer-FpDebug) gefunden wird — Punkt 19.
4. **Prozessliste zum Anhaengen.** `debugger_processes` bleibt leer, weil FpDebug
   seine Liste nicht liefert (`TDebugManager.FillProcessList` in
   `ide/debugmanager.pas`); `debug_attach` funktioniert nur mit einer Pid von
   aussen — Punkt 20. Idee: die Liste selbst aus `/proc` bauen und die Antwort
   als "vom Paket, nicht vom Debugger" kennzeichnen.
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

14. **Version und Verpackung**: `lazagent_mcp.lpk` traegt `0.3` seit dieser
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
