#!/bin/bash
# lazagent_mcp — uninstall: restore the profile backup made by install_ide.sh,
# or remove the package from the profile and rebuild the IDE without it.
# The config (~/.config/lazarus/lazagent_mcp/config.json) is preserved.
set -eu
cd "$(dirname "$0")"
. ./lazenv.sh
WS="${LM_WIDGETSET:-$(lm_widgetset)}"
PCP="${LAZARUS_CONFIG_DIR:-$HOME/.lazarus}"
LDIR=()
if [ -n "${LAZARUS_DIR:-}" ]; then LDIR=(--lazarusdir="$LAZARUS_DIR"); fi
ASSUME_YES=0
for a in "$@"; do [ "$a" = "--yes" ] && ASSUME_YES=1; done

echo "== lazagent_mcp uninstall =="
if [ -d "$PCP.bak" ]; then
  echo "Backup found: $PCP.bak"
  ans="n"
  if [ "$ASSUME_YES" = 1 ]; then ans="y"; else
    read -p "Restore the profile from backup? [y/N] " ans || ans="n"
  fi
  if [ "${ans:-}" = "y" ]; then
    mv "$PCP" "$PCP.removed-$(date +%s)"
    mv "$PCP.bak" "$PCP"
    echo "Restored. lazagent_mcp is removed."
    exit 0
  fi
fi
echo "Alternative: remove the package from the profile and rebuild the IDE..."
# lazbuild 4.8.0 has **no** --remove-package (measured: `Error: (lazbuild)
# Invalid option at position 3: "remove-package"`). The profile lists the
# package in two places: packagefiles.xml (UserPkgLinks) and the derived
# staticpackages.inc. Both are edited here; the file is backed up first.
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
print('packagefiles.xml: UserPkgLinks entries after removing %s: %d'
      % (pkg, len(keep)))
PY
fi
if [ -f "$PCP/staticpackages.inc" ]; then
  cp "$PCP/staticpackages.inc" "$PCP/staticpackages.inc.uninstallbak"
  sed -i "/^[[:space:]]*${PKG},\?$/d" "$PCP/staticpackages.inc"
fi
# A third place lazbuild **forces**: miscellaneousoptions.xml lists the package
# under StaticAutoInstallPackages ("it was queued for installation"), and
# without this correction the rebuild fails with
# `Error: (lazbuild) Cannot load package`. Entries are renumbered.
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
    print('miscellaneousoptions.xml: StaticAutoInstallPackages without %s: %s'
          % (pkg, keep))
PY
fi
lazbuild --pcp="$PCP" "${LDIR[@]}" --ws="$WS" --build-ide=
echo "Done. Delete settings and log if desired:"
echo "  $PCP/lazagent_mcp/"
