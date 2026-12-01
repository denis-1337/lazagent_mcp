# lazagent_mcp — die laufende Lazarus-IDE als MCP-Dienst

[![build](https://github.com/denis-1337/lazagent_mcp/actions/workflows/build.yml/badge.svg)](https://github.com/denis-1337/lazagent_mcp/actions/workflows/build.yml)
[![release](https://img.shields.io/github/v/release/denis-1337/lazagent_mcp?label=release)](https://github.com/denis-1337/lazagent_mcp/releases)
[![license](https://img.shields.io/badge/license-Apache--2.0-blue)](LICENSE)

[**English**](README.md) · [**Deutsch**](README.de.md)

> Deutsch. Verbindlich ist `README.md` (Englisch); diese Datei ist die
> Companion-Fassung und kann hinter Details zurückstehen. Die Fachdokumente
> (`TOOLS.md`, `IDE_INTEGRATION.md`, `LIMITATIONS.md`, `CHANGELOG.md`,
> `PROGRESS.md`, `TODO.md`) sind englisch; `TOOLS.de.md` gibt die Gruppen der
> Werkzeuge auf Deutsch.

Ein Designzeit-Paket für die Lazarus-IDE. Es startet einen MCP-Server
(Streamable HTTP) im Prozess der IDE auf `http://127.0.0.1:4571/mcp`, und ein
Agent — pi, Codex, Claude, jeder MCP-Client — steuert damit die IDE, die gerade
läuft: er baut, liest die echten Melders, arbeitet in offenen Editoren, fragt
CodeTools nach Definitionen und Verwendungen, setzt Haltepunkte und schrittet,
ändert den Formular-Designer und antwortet mit dem, was tatsächlich passiert ist.

Das Programm schreibst weiter du. Die IDE hört auf, der Ort zu sein, an dem ein
Mensch klicken, übersetzen und Fehlerlisten ablesen muss.

## Was ein Agent bekommt

* **Den echten Bauvorgang**: `build_project`, `build_status`, `build_messages` —
  Stärke, Datei, Zeile, Spalte, und die CodeTools-Melder separat.
* **Den vollständigen Debugger**: Haltepunkte, Start, Pause, Single Step,
  Aufrufstapel, Register (auch hexadezimal), lokale Variablen mit Typ,
  Ausdrücke auswerten, Wert setzen, Threads, an laufende Prozessen anhängen,
  eine Konsole, die er lesen und beschreiben kann.
* **Die CodeTools statt Regex**: `find_definition`, `find_usages`, `hover_info`,
  `rename_symbol` — dieselbe Engine wie in der IDE, und die Antwort nennt den
  Weg, den sie genommen hat.
* **Den Formular-Designer**: Steuerung anlegen, Eigenschaft setzen und
  zurücklesen, auswählen, löschen, rückgängig, wiederherstellen — am lebenden
  Formular, nicht am `.lfm`-Text.
* **Die Editoren, wie sie stehen**: Dateien öffnen, Text lesen und ersetzen,
  zu einer Zeile springen, Puffer auflisten und schließen, einen ungepeicherten
  Puffer zurückholen.
* **Projekt und Optionen**: Projekt aus einer Vorlage anlegen, Build-Modi,
  Compiler-Optionen, Unit-Ausgabe, Startparameter ändern.
* **Programme auch außerhalb der IDE**: `run_program` mit Frist und langlebige
  Prozessesitzungen (`process_start`, `process_send`, `process_read`), ein
  REPL-artiges Programm behält seinen Zustand zwischen den Aufrufen.
* **Die IDE selbst**: Fenster auflisten, Dialog schließen, Formular-Designer
  zeigen, IDE-Befehl ausführen, IDE-Protokoll lesen — und jede Antwort sagt, was
  sie getan hat, damit ein Umweg sichtbar bleibt.

## Mit und ohne

| | Agent nur auf Text | Agent mit lazagent_mcp |
|---|---|---|
| „läuft das durch?" | liest Quelltext, vermutet, bittet dich ums Übersetzen | baut und liest die Melders: Datei, Zeile, Spalte, Stärke |
| Absturz in Zeile 40 | Write-Anweisungen einbauen, neu starten, hoffen | Haltepunkt auf Zeile 40, dort stehen, Lokales und Stapel lesen, Wert setzen, weiter |
| Umbenennen im Projekt | Suchen und Ersetzen, versteckte Aufrufstellen fehlen | CodeTools-Umbenennung und `find_usages`, inklusive genutztem Weg |
| ein Knopf auf dem Formular | `.lfm`-Text schreiben und auf das Layout hoffen | `designer_add_control`, `designer_set_property`, undo/redo, danach bauen |
| was die IDE zeigt | fragt dich | `ide_windows`, `build_messages`, `editor_list`, `ide_log` |
| bei der Arbeit zusehen | hinterher der Diff | die IDE auf dem Schirm: Editoren, Melder, Designer, Debugger — und du kannst jederzeit übernehmen |
| ein Programm, auf Eingabe wartet | eine Pipe, die jemand betreuen muss | Prozessesitzungen mit Frist; die Antwort sagt, wenn die Frist der Grund war |

Das Paket schreibt das Programm nicht für den Agenten und kennt kein Modell: es
ist die Werkbank, nicht der Handwerker.

## Schnellstart

```bash
./install_ide.sh      # baut das Paket in einen schreibbaren Lazarus-Baum, verlinkt den neuen IDE-Binary
./smoke_mcp.sh        # gegen den laufenden IDE-Dienst: tools/list, Origin-Schutz, Sitzung
```

Danach der Client auf `http://127.0.0.1:4571/mcp` richten. Die Einstellungen
liegen in der IDE unter *Extras ▸ Optionen ▸ Umgebung ▸ lazagent_mcp*.

## Wie es gebaut ist

**Kein Lazarus-Fork.** Keine Zeile Lazarus-Quelltext wird geändert; die
Installation baut das Paket mit `lazbuild` in die IDE, wie jedes andere
IDE-Paket auch. Nur zwei Units importieren IDE-interne Einheiten:
`src/ide/lm.projops.pas` und `src/ide/lm.dbg.pas`. Beide sind über
`-dLM_HAS_IDEPROJECT` geschützt, und `compile_mcp.sh` beweist beide Bauarten
(mit und ohne diese Units). Alles andere nutzt die stabilen Paketschnittstellen
(`IDEIntf`, `CodeTools`, `ProjectIntf`, `LazIDEIntf`). Die Suchpfade im `.lpk`
verwenden Makros, damit das Paket auf jeder Installation baut.

| | |
|---|---|
| Version | 0.14.0 |
| Paket | `lazagent_mcp` (Designzeit), 27 Units `lm.*` |
| Werkzeuge | 86 (Liste in `TOOLS.md`) |
| Transport | Streamable HTTP, ein Endpunkt `POST /mcp`, JSON-RPC 2.0 |
| Protokollversionen | ausgehandelt: `2025-11-25`, `2025-06-18` (eigene Vorlage), `2025-03-26`, `2024-11-05` |
| Geprüft mit | Lazarus 4.8.0, FPC 3.2.2, Linux x86_64 (Qt6 und gtk2 gemessen) |
| Bewiesen durch | 94 Unit-Tests, 91 Prüfungen gegen eine laufende IDE, ein End-to-End-Lauf über HTTP |
| Lizenz | Apache-2.0, siehe `LICENSE` und `NOTICE` |

## Voraussetzungen

* Lazarus **4.8.0** und FPC **3.2.2** mit den vorgebauten Units dieser
  Installation. `lazenv.sh` findet Verzeichnis, Zieltripel und Widgetset der
  Maschine — die Skripte gehen also nicht mehr von `/usr/share/lazarus/4.8.0`
  oder gtk2 aus.
* Für `install_ide.sh`: ein schreibbarer Lazarus-Quellbaum (`--build-ide=` baut
  den IDE-Binary neu). Die Distributionsbäume sind es nicht — dann
  `LAZARUS_DIR` auf eine Kopie setzen.
* `fphttpserver`/`httpdefs` aus `fcl-web`, bei FPC 3.2.2 dabei.

## Bauen und prüfen (ohne IDE)

```bash
./check_sources.sh   # fünf Regeln gegen die Fehler, die es hier schon gab
./compile_mcp.sh     # jede Unit gegen die vorgebauten IDE-.ppu, beide Beweise
./run_tests.sh       # 94 fpcunit-Tests
./run_e2e.sh         # derselbe Dienst auf Port 4599, ohne IDE: HTTP und Protokoll
./run_live_check.sh  # 91 Prüfungen gegen eine laufende IDE
LM_SCRATCH_IDE=1 ./run_live_check.sh   # mit eigener IDE: eigenes Profil, eigener Port
```

## In die IDE einbauen

`install_ide.sh` braucht einen schreibbaren Quellbaum und einen langen Atem.
Danach startet der IDE-Prozess den Dienst beim Hochfahren, `uninstall_ide.sh`
räumt ihn wieder aus. `IDE_INTEGRATION.md` (englisch) beschreibt die
Angriffsflächen und was bei einem headless Start zu beachten ist:
Version-Attribut im Profil, Debugger-Backend, FPC-Quellen für die CodeTools und
die Lazarus-Direktorie des gestarteten Binary.

## Stand 0.14.0 (2026-12-01)

* **Lizenz:** Apache-2.0 (`LICENSE`, `NOTICE`).
* **Build auf jeder Maschine:** `lazenv.sh` (Lazarus-Verzeichnis, Target,
  Widgetset), Suchpfade im `.lpk` mit Makros.
* **Neu:** `widgetset` am `project_create`-Werkzeug und `README.de.md`
  (diese Datei).
* **Debugger und CodeTools:** der Lazarus-eigene Debugger ist das Ziel (91
  Prüfungen ohne Auslassung), der GNU-Debugger bleibt über `LM_DEBUG_BACKEND=gdb`
  erreichbar. Die CodeTools brauchen `FPCSourceDirectory`; ohne sie scheitert
  auch das Umbenennen im Formular-Designer.
* **Terminalfrage gemessen:** ohne Terminal-Programm laufen alle 91 Prüfungen
  durch (`LM_NO_TERMINAL_SHIM=1`); ein installiertes `konsole` findet Lazarus
  nicht automatisch.
* **CI:** `.github/workflows/build.yml` mit zwei Jobs auf `ubuntu-latest`, beide
  im Arch-Image von `docker/Dockerfile`: Quellprüfung, Unit-Bau, 94 Tests und
  HTTP im einen Job; Paketbau, IDE-Einbau und 91 Prüfungen im zweiten. Am
  2026-12-01 auf GitHub gelaufen (Run 46669621622): beide Jobs grün, 3½ Minuten.
  Die Prüfzeilen stehen im Protokoll des `ide`-Jobs, die IDE-Protokolle als
  Artifacts `logs-unit` und `logs-ide`.
* **Offene Punkte:** `TODO.md` ab Punkt 33.
