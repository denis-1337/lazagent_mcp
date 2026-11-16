#!/bin/bash
# lazagent_mcp — Installation ins IDE-Profil des Nutzers (Linux).
# DesignTime-Pakete werden in das IDE-Binary hineingebaut: lazbuild haengt das
# Paket an das Profil und baut das IDE-Binary neu. Das System-Lazarus unter
# /usr/share/lazarus bleibt unveraendert; das neue Binary liegt im Profil.
set -eu
cd "$(dirname "$0")"

PCP="${LAZARUS_CONFIG_DIR:-$HOME/.lazarus}"
# Lazarus-Quellen: das System-Lazarus unter /usr/share/lazarus ist
# unbeschreibbar. Wer ein eigenes Quellenverzeichnis hat (oder eine Kopie wie
# beim Testlauf), setzt hier LAZARUS_DIR. Ohne es baut lazbuild das IDE-Binary
# des Lazarus, zu dem es selbst gehoert.
LDIR=()
if [ -n "${LAZARUS_DIR:-}" ]; then LDIR=(--lazarusdir="$LAZARUS_DIR"); fi
PKG="$PWD/lazagent_mcp.lpk"

echo "== lazagent_mcp Installation =="
echo "Profil (PCP): $PCP"
echo "Paket:        $PKG"
[ ${#LDIR[@]} -gt 0 ] && echo "Lazarus-Quellen: $LAZARUS_DIR"
echo "Achtung: das IDE-Binary wird neu gebaut (einige Minuten)."
if [ "${1:-}" != "--yes" ]; then
  read -p "Fortfahren? [j/N] " ans
  [ "${ans:-}" = "j" ] || { echo abgebrochen; exit 1; }
fi

if [ -d "$PCP" ]; then
  cp -a "$PCP" "$PCP.bak" 2>/dev/null || true
  echo "Profil-Backup: $PCP.bak"
fi

# Kompilate aus den Quellverzeichnissen nehmen (lazbuild meckert sonst)
find src lib \( -name "*.ppu" -o -name "*.o" -o -name "*.compiled" \) -delete 2>/dev/null || true

TIMEOUT_BUILD="${TIMEOUT_BUILD:-1500}"
# Kein Bau laeuft ins Unendliche: ein fragendes Werkzeug oder ein haengender
# Compiler wurde sonst zum offenen Zustand.
timeout "$TIMEOUT_BUILD" lazbuild --pcp="$PCP" "${LDIR[@]}" --add-package "$PKG" || {
  rc=$?; echo "ABGEBROCHEN: Paket-Anhang nach ${TIMEOUT_BUILD}s (rc=$rc)" >&2; exit $rc; }
timeout "$TIMEOUT_BUILD" lazbuild --pcp="$PCP" "${LDIR[@]}" --build-ide= || {
  rc=$?; echo "ABGEBROCHEN: IDE-Bau nach ${TIMEOUT_BUILD}s (rc=$rc)" >&2; exit $rc; }

echo
echo "== Fertig =="
# lazbuild legt das neu gebaute IDE-Binary dorthin, wo die Lazarus-Quellen
# liegen — nicht ins Profil. Nachmessen statt raten:
BIN=""
for c in "${LAZARUS_DIR:-/nonexistent}/lazarus" "$PCP/bin/lazarus"          "$(dirname "$(readlink -f "$(command -v lazbuild)")")/../../lazarus"; do
  if [ -x "$c" ]; then BIN="$c"; break; fi
done
if [ -n "$BIN" ]; then
  echo "Gebautes IDE-Binary:          $BIN"
  # Das Profil kennt nur sein eigenes Binaer unter $PCP/bin. Bleibt dort ein
  # aelteres Stueck liegen, laeuft die IDE ohne das gerade gebaute Paket - und
  # meldet zum Beispiel eine alte Version. Uebernehmen statt hoffen.
  if [ "$BIN" != "$PCP/bin/lazarus" ] && [ -f "$PCP/bin/lazarus" ] &&
     ! cmp -s "$BIN" "$PCP/bin/lazarus"; then
    cp -f "$BIN" "$PCP/bin/lazarus" &&
      echo "IDE-Binaer uebernommen:       $PCP/bin/lazarus (Quelle: $BIN)"
  fi
  echo "Starte Lazarus ab jetzt mit:  $PCP/bin/lazarus --pcp=$PCP"
else
  echo "Starte Lazarus ab jetzt mit:  $PCP/bin/lazarus"
fi
# Die IDE schreibt lazagent_mcp.lpk beim Einbau um, und die Versionszeile faellt
# dabei weg. Nachhalten statt nachtrauern:
PKG_VERSION="0.10"
LPK="lazagent_mcp.lpk"
if [ -f "$LPK" ] && grep -q '<Author Value=' "$LPK"; then
  # Genau eine Versionszeile halten. Die IDE wirft sie beim Einbau raus, und ein
  # blindes Nachtragen bei jeder Runde stapelt eine Serie ueinander (gemessen:
  # 0.10 ueber 0.9, 0.8 und 0.7 im selben lpk). Erst weg, dann genau eine hin.
  sed -i "/^    <Version Value=\"0\./d" "$LPK"
  sed -i "/<Author Value=/a\\    <Version Value=\"$PKG_VERSION\"/>" "$LPK"
  echo "Paketversion in $LPK gesetzt: $PKG_VERSION ($(grep -cE '^    <Version Value=\"0\.' "$LPK") Zeile auf Paketebene)"
fi
echo "Einstellungen:                 $PCP/lazagent_mcp/config.json"
echo "Rückweg:                       ./uninstall_ide.sh (Profil-Backup $PCP.bak)"
echo "(Der Desktop-Starter zeigt oft noch auf das System-Lazarus ohne Paket.)"
echo "Der MCP-Dienst laeuft dann auf http://127.0.0.1:4571/mcp"
echo "Einstellungen: Extras -> Optionen -> Umgebung -> lazagent_mcp"
echo "Pruefen:       ./smoke_mcp.sh   (gegen den laufenden IDE-Dienst)"
