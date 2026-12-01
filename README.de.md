# lazagent_mcp — die laufende Lazarus-IDE als MCP-Dienst

*(Zusatz in Deutsch. Verbindlich ist das englische [README](README.md) mit
[TOOLS.md](TOOLS.md), [LIMITATIONS.md](LIMITATIONS.md) und
[CHANGELOG.md](CHANGELOG.md); diese Datei ist nur die Übersicht.)*

Ein **Design-Time-Paket** für den Lazarus-IDE-Prozess. Es startet im
IDE-Prozess einen MCP-Server (Streamable HTTP) auf
`http://127.0.0.1:4571/mcp`. Externe Agenten — pi, Codex, Claude, jeder andere
MCP-Client — fahren damit eine echte, laufende IDE: bauen, Meldungen lesen,
Editoren lesen und schreiben, CodeTools (Verweise, Umbenennen, Hover), Projekt-
und Compilervarianten, der ganze Debugger (Haltepunkte, Schritte, Stack, lokale
Werte, Ausdrücke, attach), Dateiarbeiten, persistente Prozess-Sitzungen mit
stdin, neue Projekte anlegen, IDE-Fenster und der Formular-Designer.

Kein Panel, kein LLM-Client, keine eigene Agent-Schleife. Das Paket kennt kein
Modell und spricht keins an.

**Kein Lazarus-Fork.** Es wird keine Zeile Lazarus-Quelltext verändert; die
Installation baut das Paket mit `lazbuild` in die IDE, wie jedes andere
IDE-Paket auch. Nur zwei Einheiten importieren IDE-interne Units
(`src/ide/lm.projops.pas`, `src/ide/lm.dbg.pas`), beide durch
`-dLM_HAS_IDEPROJECT` abgesichert; `compile_mcp.sh` beweist beide Bauarten.

| | |
|---|---|
| Paket | `lazagent_mcp` (Design-Time), Einheiten `lm.*` |
| Werkzeuge | 86 (Liste in `TOOLS.md`) |
| Transport | Streamable HTTP, ein Endpunkt `POST /mcp`, JSON-RPC 2.0 |
| Protokollversionen | ausgehandelt: `2025-11-25`, `2025-06-18`, `2025-03-26`, `2024-11-05` |
| Gemessen mit | Lazarus 4.8.0, FPC 3.2.2, Linux x86_64 |
| Einstellen | Extras ▸ Optionen ▸ Umgebung ▸ lazagent_mcp (Ctrl+Shift+O) |
| Lizenz | Apache-2.0 (`LICENSE`, `NOTICE`) |

## Bau und Beweis ohne IDE

```bash
./lazenv.sh          # findet Lazarus-Verzeichnis, Ziel-Triple und Widgetset
./check_sources.sh   # fünf Regeln gegen die Fehler, die es hier schon gab
./compile_mcp.sh     # jede Einheit gegen die fertigen IDE-.ppu-Dateien
./run_tests.sh       # 94 fpcunit-Tests
./run_e2e.sh         # HTTP und Protokoll ohne IDE (Port 4599)
```

Alles ohne Warten ins Unendliche: jeder Schritt hat eine Frist und meldet, was
er erreicht hat.

## In die IDE einbauen

```bash
./install_ide.sh             # baut das Paket in die IDE, Profil ~/.lazarus
./run_live_check.sh          # Prüfung gegen eine laufende IDE
LM_SCRATCH_IDE=1 ./run_live_check.sh   # mit eigener IDE, eigenem Profil, Port 4599
```

Der Quellbaum der IDE muss dafür lesbar und schreibbar sein; ist das
Distributionspaket (`/usr/lib/lazarus`) es nicht, hilft eine Kopie:
`cp -a /usr/lib/lazarus /tmp/lazsrc && LAZARUS_DIR=/tmp/lazsrc ./install_ide.sh`.

## Stand 0.14.0 (2026-11-30)

* **Apache-2.0** statt „modified LGPL-2": Volltext in `LICENSE`,
  Drittmaterial in `NOTICE`, in jeder Datei `{ SPDX-License-Identifier:
  Apache-2.0 }`. Das Paket enthält keinen Quelltext von FPC oder Lazarus, es
  wird nur dagegen gebaut — und die GPL-Lizenzen von FPC und Lazarus tragen die
  Linking Exception, die ein separat lizenziertes Paket genau deshalb erlaubt.
* **`lazenv.sh` (neu):** kein Skript geht mehr von `/usr/share/lazarus/4.8.0`
  oder gtk2 aus. Auf dieser Maschine (CachyOS, Qt6-IDE) waren die alten Pfade
  der Grund für `Can't find unit LazFileUtils`.
* **`project_create` kennt `widgetset`** (geprüft gegen gtk2, gtk3, qt5, qt6,
  qt2, cocoa, win32, win64, carbon, fpgui) und schreibt es in die
  Baueinstellung der `.lpi`. Achtung: `lazbuild` liest diesen Wert nicht, es
  braucht `--ws=<name>` — die Skripte geben das selbst mit.
* **CI:** `.github/workflows/build.yml` plus `docker/Dockerfile` (Arch, weil
  apt kein Lazarus 4.8 kennt). Im Container grün: Quell-Regeln, Einheiten-Bau,
  94 Tests, HTTP-End-zu-End. Der IDE-Job läuft headless (Xvfb, openbox) und
  erreicht dort ebenso **91 von 91 Prüfungen** wie auf dem Desktop — gemessen
  2026-12-01.
* **Debugger:** genutzt und gemessen wird der Debugger, der mit Lazarus kommt
  (im IDE-Menü *Lazarus Debugger*, Klasse `TFpDebugDebugger`). Hinter dem GNU
  debugger bleiben drei Dinge anders: Vorabwerte ohne Typ, leere
  `debugger_console`, und `debug_stop` läuft in seine Frist — beschrieben in
  `LIMITATIONS.md` unter 0.14.0, nicht repariert.
* **CodeTools brauchen die FPC-Quellen** (Extras → Optionen → Umgebung →
  Dateien). Ohne sie sagt `find_definition` "no declaration found", und der
  Designer lehnt ein gewünschtes Steuer-Name ab (`Include-Datei nicht gefunden
  "lcl_defines.inc"`). Mit dem Ordner im Profil läuft die ganze
  Designer-Kette durch.

Erst Linux; Windows folgt.
