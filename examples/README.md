# Werfstueck fuer die Pruefung und zum Selbstausprobieren

`live_project` ist ein winziges Konsolenprogramm (`lmcheck.lpr`) mit einem dazu
passenden Projekt (`lmcheck.lpi`). Es hat genau eine Funktion mit lokalen
Groessen, damit sich der Debugger zeigen laesst:

```pascal
function AddUp(a, b: Integer; const tag: string): Integer;
var
  sum, twice: Integer;
begin
  sum := a + b;              { hier steht der Haltepunkt der Pruefung }
  twice := sum * 2;
  …
```

Die Pruefung `tests/live_ide_check.py` (aufgerufen von `run_live_check.sh`)
kopiert diesen Ordner in ein Werfverzeichnis — `/tmp/lm_live_check/lauf-<zeit>`
oder was `LM_WORK_DIR` vorgibt — und arbeitet daran alles durch, was ein
agentischer Lauf braucht: Projekt oeffnen, bauen, Haltepunkt setzen, anhalten,
Rahmen und lokale Groessen ansehen, einen Ausdruck auswerten und einen Wert
setzen, Threads und Zustandswechsel abfragen, weiterlaufen, an eine Cursorstelle
laufen, stoppen. Ausserdem haelt sie an diesem Ordner die Gliederungspruefung:
`code_outline` auf `lmcheck.lpr` und auf `notinproject.pas` (eine Klasse mit
`private`/`public`-Abschnitten, die **nicht** zum Projekt gehoert).

Von Hand in der IDE geoffnet taugt derselbe Ordner zum Ausprobieren der
Werkzeuge: Haltepunkt auf die Zeile mit der Summenbildung, `debug_run`, dann
`debugger_frames`, `debugger_locals`, `debugger_evaluate`, `debugger_set`,
`debug_run_to_cursor`.

## Warum das Projekt so geschrieben ist, wie es geschrieben ist

- `<DebugInfoType Value="dsDwarf3"/>` im Projekt: der eingebaute Dwarf-Debugger
  der IDE liest nichts anderes, und ohne diese Zeile verweigert jedes
  `debug_run` mit einer Begruendung (`LIMITATIONS.md`, Punkt 4).
- Konsolenprogramm (`<ConsoleApplication Value="True"/>`): die IDE setzt dem
  Programm nur dann eine Konsole, die man ueber `debugger_console` lesen koennte
  — beim eingebauten Debugger passiert das allerdings gar nicht (Punkt 19).
- Der `Sleep(1200)` am Anfang des Hauptblocks ist Absicht: ein Programm, das vor
  dem Debugger fertig ist, nimmt die Sitzung mit, und die Pruefung sieht dann
  nur noch `stopped`.
- Der Parameter `hello` in den Laufparametern zeigt, dass `ParamStr(1)` aus dem
  Projekt kommt und nicht vom Agenten gesetzt werden muss.

Ein handgeschriebenes Projekt braucht ausserdem die Elementnamen der IDE:
`<Linking><Debugging><DebugInfoType …>` innerhalb der Compileroptionen und
`<Other><CustomOptions …>` — andere Formen (`<Debug_Info>`, `<OtherOptions>`)
liest die IDE stillschweigend nicht (Punkt 24). Am billigsten ist es, dieses
Beispiel zu kopieren und anzupassen: die IDE schreibt beim Speichern ihre eigene
Form hin, und die Pruefung sieht dann ihr eigenes Format statt einer Vermutung.
