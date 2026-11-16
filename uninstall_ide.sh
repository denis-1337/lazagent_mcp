#!/bin/bash
# lazagent_mcp — Deinstallation: stellt das Profil-Backup von install_ide.sh
# wieder her, oder entfernt das Paket aus dem Profil und baut die IDE ohne es
# neu. Die Config (~/.config/lazarus/lazagent_mcp/config.json) bleibt erhalten.
set -eu
PCP="${LAZARUS_CONFIG_DIR:-$HOME/.lazarus}"
LDIR=()
if [ -n "${LAZARUS_DIR:-}" ]; then LDIR=(--lazarusdir="$LAZARUS_DIR"); fi
ASSUME_YES=0
for a in "$@"; do [ "$a" = "--yes" ] && ASSUME_YES=1; done

echo "== lazagent_mcp Deinstallation =="
if [ -d "$PCP.bak" ]; then
  echo "Backup gefunden: $PCP.bak"
  ans="n"
  if [ "$ASSUME_YES" = 1 ]; then ans="j"; else
    read -p "Profil aus Backup wiederherstellen? [j/N] " ans || ans="n"
  fi
  if [ "${ans:-}" = "j" ]; then
    mv "$PCP" "$PCP.removed-$(date +%s)"
    mv "$PCP.bak" "$PCP"
    echo "Wiederhergestellt. lazagent_mcp ist damit raus."
    exit 0
  fi
fi
echo "Alternativ: Paket aus dem Profil entfernen und IDE neu bauen..."
# lazbuild 4.8.0 hat **kein** --remove-package (gemessen: `Error: (lazbuild)
# Invalid option at position 3: "remove-package"`). Das Profil fuehrt das Paket
# an zwei Stellen: packagefiles.xml (UserPkgLinks) und das daraus gebaute
# staticpackages.inc. Beide werden hier bearbeitet, die Datei vorher gesichert.
PKG=lazagent_mcp
if [ -f "$PCP/packagefiles.xml" ]; then
  cp "$PCP/packagefiles.xml" "$PCP/packagefiles.xml.uninstallbak"
  python3 - "$PCP/packagefiles.xml" "$PKG" <<'PY'
import re, sys
pf, pkg = sys.argv[1], sys.argv[2]
s = open(pf, encoding='utf-8').read()
m = re.search(r'<UserPkgLinks([^>]*)>(.*?)</UserPkgLinks>', s, re.S)
if m:
    head, body = m.group(1), m.group(2)
    items = re.findall(r'<Item\d+>.*?</Item\d+>', body, re.S)
    keep = [i for i in items if pkg not in i]
    head = re.sub(r'Count="\d+"', 'Count="%d"' % len(keep), head)
    s = (s[:m.start()] + '<UserPkgLinks%s>\n%s</UserPkgLinks>'
         % (head, '\n'.join(keep)) + s[m.end():])
open(pf, 'w', encoding='utf-8').write(s)
print('packagefiles.xml: UserPkgLinks-Eintraege nach Entfernen von %s: %d'
      % (pkg, len(keep)))
PY
fi
if [ -f "$PCP/staticpackages.inc" ]; then
  cp "$PCP/staticpackages.inc" "$PCP/staticpackages.inc.uninstallbak"
  sed -i "/^[[:space:]]*${PKG},\?$/d" "$PCP/staticpackages.inc"
fi
# Dritte Stelle, die lazbuild **zwingt**: miscellaneousoptions.xml fuehrt das
# Paket unter StaticAutoInstallPackages ("Es war zur Installation vorgemerkt"),
# und ohne diese Korrektur bricht der Neubaue ab mit
# `Error: (lazbuild) Kann Package nicht laden`. Eintraege werden neu nummeriert.
if [ -f "$PCP/miscellaneousoptions.xml" ]; then
  cp "$PCP/miscellaneousoptions.xml" "$PCP/miscellaneousoptions.xml.uninstallbak"
  python3 - "$PCP/miscellaneousoptions.xml" "$PKG" <<'PY'
import re, sys
pf, pkg = sys.argv[1], sys.argv[2]
s = open(pf, encoding='utf-8').read()
m = re.search(r'<StaticAutoInstallPackages([^>]*)>(.*?)</StaticAutoInstallPackages>',
              s, re.S)
if m:
    head, body = m.group(1), m.group(2)
    items = re.findall(r'<Item\d+\s+Value="([^"]*)"\s*/>', body)
    keep = [v for v in items if v != pkg]
    new = ''.join('        <Item%d Value="%s"/>\n' % (i + 1, v)
                  for i, v in enumerate(keep))
    head = re.sub(r'Count="\d+"', 'Count="%d"' % len(keep), head)
    s = (s[:m.start()] + '<StaticAutoInstallPackages%s>\n%s    '
         '</StaticAutoInstallPackages>' % (head, new) + s[m.end():])
    open(pf, 'w', encoding='utf-8').write(s)
    print('miscellaneousoptions.xml: StaticAutoInstallPackages ohne %s: %s'
          % (pkg, keep))
PY
fi
lazbuild --pcp="$PCP" "${LDIR[@]}" --build-ide=
echo "Fertig. Einstellungen und Protokoll loeschen, wenn gewuenscht:"
echo "  $PCP/lazagent_mcp/"
