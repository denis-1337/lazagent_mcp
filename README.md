# lazagent_mcp — die laufende Lazarus-IDE als MCP-Dienst

Ein **DesignTime-Paket** für den Lazarus-IDE-Prozess. Es startet im IDE-Prozess
einen MCP-Server (Streamable HTTP) auf `http://127.0.0.1:4571/mcp`. Fremde
Agenten — pi, Codex, Claude, jedes andere MCP-Programm — steuern damit eine
echt laufende IDE: bauen, Meldungen lesen, Editoren lesen und schreiben,
CodeTools-Befunde (Fundstellen, Umbenennen, Hover), Projekt- und
Compilerschalter, ein volles Debugger-Stueck (Haltepunkte, Schritt-Kommandos,
Callstack, lokale Werte, Ausdrueke, Zustands-Ereignisse, Anhaengen) und die
Fenster der IDE.

Kein Panel, kein LLM-Client, kein eigenes Agenten-Loop. Das Paket kennt kein
Modell und redet mit keinem; es ist die Werkbank, nicht der Handwerker.

**Kein Lazarus-Fork.** Es wird kein einziger Lazarus-Quelltext geaendert; die
Installation baut das Paket per `lazbuild` in die IDE hinein, so wie es jedes
andere IDE-Paket auch tut. Nur zwei Einheiten greifen auf
IDE-interne Einheiten zurueck: `src/ide/lm.projops.pas` (`Project`,
`ProjectDefs` aus `ide/packages/ideproject`) und `src/ide/lm.dbg.pas`
(`BaseDebugManager`, `Debugger`, `IDEDebuggerBase` aus
`ide/packages/idedebugger`). Beide sind durch `-dLM_HAS_IDEPROJECT`
geschuetzt; `compile_mcp.sh` beweist beide Bauweisen (mit und ohne diese
Einheiten). Alles andere laeuft ueber die stabilen
Paket-Schnittstellen (`IDEIntf`, `CodeTools`, `ProjectIntf`, `LazIDEIntf`). Suchpfade
im `.lpk` stehen mit Makros (`$(LazarusDir)/ide/packages/…/lib/$(TargetCPU)-$(TargetOS)/$(LCLWidgetType)`),
damit es auf jeder Installation kompiliert. Das Paket kennt kein
Modell und redet mit keinem; es ist die Werkbank, nicht der Handwerker.

| | |
|---|---|
| Paket | `lazagent_mcp` (DesignTime), Einheiten `lm.*` |
| Werkzeuge | 64 (siehe `TOOLS.md`) |
| Transport | Streamable HTTP, ein Endpunkt `POST /mcp`, JSON-RPC 2.0 |
| Protokollversionen | verhandelt: `2025-11-25`, `2025-06-18` (eigene Vorlage), `2025-03-26`, `2024-11-05` |
| Geprüft mit | Lazarus 4.8.0, FPC 3.2.2, Linux x86_64 |
| Konfiguration | `Werkzeuge ▸ Einstellungen ▸ Umgebung ▸ lazagent_mcp` (Strg+Umsch+O) |

## Voraussetzungen

* Lazarus **4.8.0** und FPC **3.2.2** (die vorgebauten Einheiten unter
  `/usr/share/lazarus/4.8.0/components/*/units/x86_64-linux` müssen da sein —
  ohne sie gibt es keinen Compilier-Nachweis).
* Für `install_ide.sh`: die Lazarus-Quelle am Platz **und beschreibbar**
   (`--build-ide=` baut das IDE-Binary neu, das dauert rund zwei Minuten). Das
   Distributions-Paket unter `/usr/share/lazarus/4.8.0` ist es nicht — dann
   `LAZARUS_DIR` auf eine Quelle-Kopie setzen, z. B.
   `cp -a /usr/share/lazarus/4.8.0 /tmp/lazsrc && LAZARUS_DIR=/tmp/lazsrc
   ./install_ide.sh`.
* `fphttpserver`/`httpdefs` aus `fcl-web` sind bei FPC 3.2.2 dabei.

## Bauen und Prüfen (ohne IDE)

```bash
./compile_mcp.sh     # jede Einheit gegen die vorgebauten IDE-.ppu — Compilier-Nachweis, ohne Bindung
./check_sources.sh   # fuenf Regeln gegen die Fehler, die hier schon einmal im Programm steckten
./run_tests.sh       # 74 fpcunit-Tests: Protokoll, Herkunft/Zugang, Schemata, Werkzeug-Aufruf, Handoff-Verweigerung, Read-only-Schalter, Textumschaltung, Ring-Puffer, Mustertext-Gliederung, Sockel-Brill
./run_e2e.sh         # derselbe Server auf Port 4599, ohne IDE: curl-Kette gegen HTTP und Protokoll
./run_live_check.sh  # 31 Pruefungen gegen eine laufen IDE: Projekt oeffnen, bauen, Haltepunkt, Anhalten, Rahmen, Register (auch im Hexformat), lokale Groessen, Ausdruck, Setzen, Threads, Programmliste, Konsole, Weiter, Stop, Gliederung, Fenster
LM_SCRATCH_IDE=1 ./run_live_check.sh  # dasselbe mit eigener IDE: eigene Ablage
                                     # (/tmp/lm_pcp_check), eigener Hafen (4599),
                                     # am Laufende wieder beendet
env -u DISPLAY LM_SCRATCH_IDE=1 ./run_live_check.sh  # ganz ohne Desktop: eigener
                                     # Xvfb-Display, eigene IDE, eigener Hafen
```

Nichts davon wartet ins Unendliche: `compile_mcp.sh` und `run_tests.sh` bauen
und laufen mit `TIMEOUT_BUILD`/`TIMEOUT_RUN` (Standard 900, 240 und 180 s),
`run_e2e.sh` hoert beim curl auf (`-m 20`) und holt seine Sonde spaetstens nach
zehn Sekunden per SIGKILL, und `run_live_check.sh` laeuft mit `LM_LIVE_TIMEOUT`
(Frist des Skripts, 900 s) und `LM_LIMIT_SEC` (Frist im Programm selbst, 600 s)
— jede Warteluft dort bricht an dieser Frist ab. Ein haengender Lauf hoert mit
rc 124 auf, statt als offener Zustand zurueckzubleiben.

`run_e2e.sh` startet `tests/e2e_server.lpr` — denselben Server aus
`lm.mcp.server`, nur mit den Platten-Werkzeugen — und spielt dagegen die
curl-Kette aus `smoke_mcp.sh` durch (Session, Werkzeuge, ein echter
`read_file`, fremder Origin, GET, DELETE) und danach die Token-Regeln
(401 / 403 / 200). Das ist der Reichweitentest fur alles, was ohne IDE prufbar
ist.

Der Compilier-Nachweis (`build/compile_mcp.log`) ist der Beweis, dass die
IDE-API-Kette dicht ist: Signaturen, Feldnamen, Paketexport. Ausführen kann man
dieses Programm nicht — ohne laufende IDE ist `LazarusIDE` nil.

## Installation in die IDE

```bash
./install_ide.sh            # fragt nach; Profil-Backup nach ~/.lazarus.bak
# oder autonom:
./install_ide.sh --yes
# mit Distributions-Lazarus (Quelle nicht beschreibbar):
LAZARUS_DIR=/tmp/lazsrc ./install_ide.sh --yes
```

Danach Lazarus mit dem neu gebauten Binary starten — `lazbuild` legt es **neben
die Quelle** (gemessen: `/tmp/lazsrc_mcp/lazarus`; ein `~/.lazarus/bin/lazarus`
entsteht dabei nicht). Das Installations-Skript gibt den gefundenen Pfad aus.
Der Desktop-Starter zeigt meist noch auf das System-Lazarus ohne Paket.

Rückweg: `./uninstall_ide.sh`. Mit Profil-Backup (`<Profil>.bak`) stellt es das
Backup wieder her. Ohne Backup entfernt es das Paket aus allen drei Stellen, die
es im Profil halten — `packagefiles.xml`, `staticpackages.inc` und
`miscellaneousoptions.xml` (`StaticAutoInstallPackages`; fehlt dort der Eintrag,
bricht der Neubaue mit `Kann Package nicht laden … Es war zur Installation
vorgemerkt`) — und baut neu; die bearbeiteten Dateien bleiben als
`*.uninstallbak` liegen. `lazbuild` 4.8.0 kennt **kein** `--remove-package`, der alte Weg lief deshalb ins Leere. Die Einstellungs- und Protokollmappe
`<Profil>/lazagent_mcp/` bleibt erhalten und wird vom Skript genannt.

Ist das Paket drin, hört der IDE-Prozess beim Start auf Port 4571 — es sei denn,
die Einstellung schaltet ihn ab.

## Einstellen

`Werkzeuge ▸ Einstellungen ▸ Umgebung ▸ lazagent_mcp`

* **MCP-Server im IDE-Prozess laufen lassen**
* **beim Start der IDE anlaufen**
* **Read-only: kein Werkzeug darf schreiben (Editor, Dateien, Optionen)**
* **Port** (nur 127.0.0.1 wird bedient, andere Absender bekommen 403)
* **Token** (leer = keine Prüfung; sonst `Authorization: Bearer <token>`), dazu
  der Knopf **neues Token** — das neue Token steht vor OK in der Feldzeile, nach
  OK ist es weg
* **auch Absender ausserhalb von 127.0.0.1 zulassen** (Warnung: der Server
  bindet nicht an 127.0.0.1, ohne Token ist das offen)
* **Protokoll-Stufe** (Auswahl `debug`, `info`, `warn`, `error`; Vorgabe `info`) —
  ohne `debug` sind die Meldungen ueber IDE-Puffer und Handoffs nicht zu sehen
* Statuszeile, **Server starten** / **Server stoppen** (Neustart ohne
  IDE-Neustart), **Protokoll holen** und der Log darunter

Die Einstellungen liegen in `<IDE-Profil>/lazagent_mcp/config.json`
(Standard `~/.lazarus/lazagent_mcp/config.json`; das Profil nennt die Einheit
`lm.register` beim Laden, weil `LazarusIDE` in der Anmeldephase noch `nil` ist),
das Protokoll daneben in `server.log`. Ist das Profil nicht beschreibbar, legt
der Dienst das Protokoll nach `<Temp>/lazagent_mcp/server.log` und schreibt die
gewaehlte Datei als erste Zeile ins Protokoll (`the log file is …`). Die
Umgebungsvariable `LAZAGENT_MCP_LOG` gewinnt gegen beides.

Schlüssel (so schreibt sie die Optionen-Seite): `enabled`, `port`, `token`,
`autostart`, `read_only`, `allow_non_loopback`, `log_level`. Ein geänderter Port startet den Server neu,
Read-only, Token und Protokoll-Stufe wirken ohne Neustart. Read-only prueft die
Werkzeug-Ausfuehrung **zentral** (`TLMToolRegistry.ExecuteTool` in
`src/core/lm.tools.pas`): jedes Werkzeug meldet, ob es aendern kann
(`Writing`, Default ja; lesende setzen `Writing := False`), und
aktionsgesteuerte Werkzeuge (`build_modes`, `project_options`,
`debug_breakpoint`) entscheiden pro Aufruf (`WritesFor`).

## Der Dienst

```
POST /mcp                 eine Anfrage pro Körper (MCP 2025-06-18 hat Batching entfernt)
Mcp-Session-Id: …         von initialize; ohne die Kennung antwortet der Dienst mit -32602
MCP-Protocol-Version: …   nach initialize in jeder Anfrage
DELETE /mcp               Session beenden (204)
GET  /mcp                 405 — dieser Dienst schickt keine Ereignislinie
```

Schutz gegen DNS-Rebinding und fremde Absender, in dieser Reihenfolge:

1. **Absender-Adresse**: nur `127.0.0.0/8`, `::1`, `::ffff:127.0.0.1`. Sonst 403
   (ausser `allow_non_loopback`).
2. **Host und Origin**: Host muss lokal sein; ein gesetzter `Origin` muss ein
   lokales Schema/Host haben. Sonst 403.
3. **Token**: wenn gesetzt, fehlt aber kein `Authorization: Bearer …` → 401;
   falsches Token → 403.

Meldungen ohne `id` (Notifications) beantworten mit **202 und leerem Körper**.
Ein Werkzeug, das einen Fehler meldet, antwortet als MCP-Ergebnis mit
`isError: true` — nicht als JSON-RPC-Fehler; das ist die Regel des Protokolls.
Gibt ein Werkzeug ein JSON-Objekt zurück, kommt es zusätzlich als
`structuredContent` an.

### von der Hand prüfen

```bash
curl -s -X POST http://127.0.0.1:4571/mcp \
  -H 'Content-Type: application/json' \
  -H 'Origin: http://localhost:4571' \
  -d '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","clientInfo":{"name":"curl","version":"1"}}}'
# Antwort kopiert dazu den Header Mcp-Session-Id
```

Der Rest ist in `smoke_mcp.sh` durchgespielt: initialize, Werkzeuge zählen,
`project_info` gegen die echte IDE, fremder Origin muss 403 bekommen, GET muss
405 bekommen, DELETE muss 204 geben.

```bash
./smoke_mcp.sh                                  # Port 4571, ohne Token
PORT=4600 TOKEN=abc ./smoke_mcp.sh              # andrer Port, mit Token
TOOL=build_messages MIN_TOOLS=40 ./smoke_mcp.sh # anderes Werkzeug, strengere Zahl
```

Die Kette prüft: `initialize` (Session im Header), `tools/list`
(`MIN_TOOLS`, Standard 20 — die IDE bietet 42), ein Werkzeugaufruf (`TOOL`,
`ARGS`), fremder `Origin` muss 403, `GET /mcp` muss 405, `DELETE` muss 204.

### was im laufenden Betrieb auffaellt

* Die Session-Kennung steht im **Antwortkopf** (`Mcp-Session-Id`); `curl` braucht
  dafuer `-D`. Ohne Kennung im Request antwortet der Dienst mit `-32602`.
* Die IDE fragt modal nach, wenn eine offene Datei auf der Platte geaendert wurde
  (`Dateien auf dem Datenträger wurden geändert:`). Dagegen laden die
  Schreib-Werkzeuge den IDE-Puffer neu; bleibt eine Datei trotzdem stehen, heisst
  sie in der Antwort `stale_editors`. Vor einem Bau lohnt `editor_list`
  (Spalte `modified`) und `save_all`.
* Steht die IDE in einer modalen Rueckfrage, melden `build_project` und
  `build_status` `modal_dialog` (Fenstertitel) und `modal_note` statt nur
  "läuft noch".
* Ein aufgerufenes Werkzeug wird zu Ende gefuehrt: hat die IDE die Uebergabe
  einmal uebernommen, wartet der Dienst, bis die Aktion fertig ist
  (`src/ide/lm.maintread.pas`). Eine Warnung im Protokoll kommt nach 5 s
  (`main-thread action has been running for 5000 ms …`).

### mit pi verbinden

```bash
pi mcp add lazarus-ide --url http://127.0.0.1:4571/mcp
pi mcp list
```

64 Werkzeuge direkt in den Kopf zu legen kostet viel Platz. Die brauchbare
Einstellung in `~/.pi/agent/mcp.json`:

```json
{
  "mcpServers": {
    "lazarus-ide": {
      "url": "http://127.0.0.1:4571/mcp",
      "timeout": 120,
      "exposure": "deferred",
      "description": "Steuert die laufende Lazarus-IDE: bauen, Meldungen, Editoren, CodeTools-Fundstellen, Umbenennen, Project-Optionen, Debug-Kommandos.",
      "headers": { "Authorization": "Bearer ${LAZAGENT_MCP_TOKEN}" }
    }
  }
}
```

* `timeout`: pi wartet standardmäsig **60 s** auf einen MCP-Aufruf. Ein Bau, der
  noch läuft, antwortet nach `wait_ms` (Vorgabe 20 s, hochstens 55 s) mit
  `"status":"running"` — damit ist die Frist knapp. Mit `timeout: 120` ist sie
  es nicht.
* `exposure: "deferred"` hält die Werkzeuge zurück, bis `tool_search` sie holt.
  `codemode` gibt sie einem Skript. Einzelne mit `toolExposure` direkt holen,
  z. B. `"mcp__lazarus-ide__build_messages": "direct"`.
* `headers` nur setzen, wenn in den Optionen ein Token steht. Die
  Herkunftsprüfung lässt pi ohnehin durch (der Client schickt keinen
  Browser-Origin).

## Bau abfragen, nicht blockieren

`build_project` wirft den Bau in der IDE an und wartet `wait_ms` (Vorgabe
20 000 ms, hochstens 55 000 ms). Reicht das nicht, lautet die Antwort
`{"status":"running", …}`; weiter fragen: `build_status` (läuft noch einer, wie
der letzte endete) und `build_messages` (Fehler und Warnungen aus dem
Meldungsfenster der IDE). Der IDE-Bau blockiert den IDE-Hauptthread, aber die
IDE pumppt während des Baus ihre Meldeschleife — andere Werkzeuge sind während
eines Baus erreichbar.

## Grenzen

`LIMITATIONS.md` hält, was geprüft nicht geht und wie man drumherum arbeitet:
fehlende Bindung auf 127.0.0.1, `code_outline` nur als Mustertext (Mitglieder einer Klasse mit
 Sichtbarkeit, aber ohne Aufloesung der Einheiten), Umbenennen ohne IDE-Seite der CodeTools, Formular-Designer, `fpcunit`-Läufe aus der IDE, modale IDE-Dialoge
(heute mit `ide_windows`/`ide_close_window` behandelbar), und die drei Löcher im
Debugger: Roh-Register, Konsole des Programms, Prozessliste zum Anhaengen
(Punkte 19-20); die Roh-Register holt sich das Paket inzwischen selbst beim
 Debugger (Punkt 18), die Programmliste kommt aus `/proc`, und der MCP-Socket
 ueberlebt kein `exec` mehr (Punkt 22). Dazu das Debug-Info-Format, das der
 Start verlangt (Punkt 4). Fuer autonome Laeufe
zu merken: ein handgeschriebenes `.lpi` muss die Elementnamen der IDE benutzen
(Punkt 24), `debugger_state` direkt nach dem Start darf `stopped` melden
(Punkt 25), und ein Programm, das von selbst endet, hinterlaesst ein Fenster
(Punkt 26).

## Dateien

```
lazagent_mcp.lpk            Paket (DesignTime), 27 Einheiten
lazagent_mcp.pas            Paket-Anmeldung (RegisterPackage)
lazagent_mcp_design.pas     IDE-Anmeldung (RegisterUnit für lm.register)
src/core/   lm.log, lm.jsonrpc, lm.tools, lm.textcut, lm.textscan, lm.roots,
            lm.procutil, lm.projectmacros, lm.projectpaths, lm.projectsession,
            lm.tools.fs, lm.tools.fsread, lm.tools.run
src/ide/    lm.maintread, lm.ideapi, lm.codetools, lm.config, lm.controller,
            lm.dbg, lm.options (+ .lfm), lm.register, lm.tools.ide,
            lm.tools.code, lm.tools.proj, lm.projops
src/mcp/    lm.mcp.protocol, lm.mcp.server
tests/      compile_probe.lpr (Compilier-Nachweis), test_mcp.lpr (fpcunit),
            live_ide_check.py (Pruefung gegen eine laufen IDE)
examples/   live_project/ (Werfstueck lmcheck, notinproject.pas, lmcheck.lpi)
            und README.md - von der Pruefung kopiert, von Hand zu oeffnen
compile_mcp.sh  check_sources.sh  run_tests.sh  run_e2e.sh  run_live_check.sh
install_ide.sh  uninstall_ide.sh  smoke_mcp.sh
```
