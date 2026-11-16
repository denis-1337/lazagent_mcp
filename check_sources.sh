#!/bin/sh
# Stille Fehler, die der Compiler durchlaesst. Laeuft vor dem Compilieren
# (compile_mcp.sh) und vor den Tests (run_tests.sh), denn beide haben schon
# lebende IDEs gestoert, ohne dass ein Build davon erfuhr.
#   1) Exit(Result) in einer Funktion, die Result nie setzt: die Antwort ist
#      still False. Am 2026-11-14 im MCP-Server als LEORE Antwort von
#      find_usages/hover_info aufgefallen — ohne Fehler, ohne Protokolleintrag.
#   2) Spec[i] geschrieben ueber das Ende von SetLength(Spec, n) hinaus:
#      schreibt in fremden Speicher. Am 2026-11-14 der Zugangspunkt fuer den
#      Access Violation der IDE beim Paket-Entladen (lm.tools.fs.pas:194).
#   3) Ein Objekt, das erst im try-Zweig erzeugt wird, im finally aber immer
#      freigeholt wird: bei einem fruehen Exit ist der Zeiger unverwertet.
#   4) Eine Variable, die im finally freigeholt wird, wird nach dem finally
#      noch gelesen: dasselbe Access-Verwertungs-Loch, eine Zeile spaeter.
#      Am 2026-11-14 in project_info: 'if unres.Count > 0' stand nach
#      'unres.Free'. Die IDE antwortete 'tool project_info failed:
#      main-thread action failed: EAccessViolation: Access violation'.
# Aufruf: check_sources.sh [quellbaum]   (Standard: src)
DIR="${1:-src}"
if [ ! -d "$DIR" ]; then
  echo "check_sources.sh: kein Quellbaum $DIR" >&2
  exit 2
fi
python3 - "$DIR" <<'PY' || exit 1
import re, sys, pathlib

def strip_comments(t):
    # Kommentare stoeren den Vergleich nicht — die Pruefworter nennen genau die
    # Muster, nach denen sie suchen. Neuenzeilen bleiben erhalten, damit die
    # Zeilennummern in der Meldung stimmen.
    out, i, n = [], 0, len(t)
    while i < n:
        two = t[i:i+2]
        if (t[i] == '{') or (two == '(*'):
            close = '}' if t[i] == '{' else '*)'
            j = t.find(close, i + len(close))
            seg = t[i:(n if j < 0 else j + len(close))]
            i = n if j < 0 else j + len(close)
            out.append('\n' * seg.count('\n'))
        elif two == '//':
            j = t.find('\n', i)
            i = n if j < 0 else j
            out.append(' ')
        else:
            out.append(t[i]); i += 1
    return ''.join(out)

def try_finally_blocks(t):
    # try/finally-Paare mit Zaehler: ein (.*?)-Muster nimmt das erstbeste 'end'
    # und verpaart verschachtelte try-Blocke falsch — das meldet dann Unfug.
    tok = re.compile(r'\b(begin|try|finally|except|end|case|record|asm)\b')
    stack, out = [], []
    for m in tok.finditer(t):
        w = m.group(1)
        if w in ('begin', 'try', 'case', 'record', 'asm'):
            stack.append((w, m.start()))
        elif w in ('finally', 'except'):
            for k in range(len(stack) - 1, -1, -1):
                if stack[k][0] == 'try':
                    out.append([stack[k][1], m.start(), None])
                    stack[k] = ('closed', stack[k][1])
                    break
        elif w == 'end':
            if stack:
                kind, pos = stack.pop()
                for r in out:
                    if r[0] == pos and r[2] is None:
                        r[2] = m.start()
                        break
    return [(a, b, c) for (a, b, c) in out if c is not None]

bad = []
root = pathlib.Path(sys.argv[1])
for p in sorted(root.rglob('*.pas')):
    t = strip_comments(p.read_text(encoding='utf-8', errors='replace'))
    for m in re.finditer(r'\bExit\(\s*Result\s*\)', t):
        line = t[:m.start()].count('\n') + 1
        bad.append('%s:%d: Exit(Result) — Result wird hier nie gesetzt, die '
                   'Antwort ist still False' % (p, line))
    marks = [(m.start(), int(m.group(1))) for m in
             re.finditer(r'SetLength\(Spec,\s*(\d+)\)', t)]
    for k, (pos, n) in enumerate(marks):
        end = marks[k+1][0] if k+1 < len(marks) else len(t)
        for i in sorted({int(x) for x in re.findall(r'\bSpec\[(\d+)\]', t[pos:end])}):
            if i >= n:
                bad.append('%s: Spec[%d] geschrieben, aber SetLength(Spec, %d)'
                           % (p, i, n))
    # 3) Ein Objekt, das erst im try-Zweig erzeugt wird, im finally aber immer
    #    freigeholt wird: wird der try-Zweig vorher verlassen, ist der Zeiger
    #    unverwertet und .Free laeuft in einen Access Violation der IDE — nicht
    #    in eine Fehlermeldung. (2026-11-14: rename_symbol mit einem mehrdeutigen
    #    Namen, der Ablehnungs-Zweig verliess den try vor
    #    ctfiles := TStringList.Create; dasselbe Muster in CTRenameSymbol mit held.)
    for (try_pos, fin_pos, end_pos) in try_finally_blocks(t):
        body = t[try_pos:fin_pos]
        fin = t[fin_pos:end_pos]
        before = t[:try_pos]
        for fm in re.finditer(r'\b([A-Za-z_][A-Za-z_0-9]*)\.Free\b', fin):
            name = fm.group(1)
            if re.search(r'\b%s\s*:=\s*nil\b' % re.escape(name), before):
                continue
            if (re.search(r'\b%s\s*:=\s*[A-Za-z_][A-Za-z_0-9]*\.Create' % re.escape(name), body)
                    and not re.search(r'\b%s\s*:=\s*[A-Za-z_][A-Za-z_0-9]*\.Create' % re.escape(name), before)):
                line = t[:try_pos].count('\n') + 1
                bad.append('%s:%d: %s wird erst im try erzeugt, aber im finally immer '
                           'freigegeben — bei einem fruehen Exit ist der Zeiger '
                           'unverwertet' % (str(p), line, name))
    # 4) Nach dem finally noch einmal auf die Freigegebene zugreifen.
    #    Fenster: vom Ende des finally bis zum naechsten 'end' ( lieber zu
    #    frueh aufhoeren als etwas melden, das die naechste Funktion ist).
    toks = [m for m in re.finditer(r'\bend\b', t)]
    for (try_pos, fin_pos, end_pos) in try_finally_blocks(t):
        fin = t[fin_pos:end_pos]
        freed = [m.group(1) for m in re.finditer(r'\b([A-Za-z_][A-Za-z_0-9]*)\.Free\b', fin)]
        if not freed:
            continue
        stop = len(t)
        for m in toks:
            if m.start() > end_pos:
                stop = m.start()
                break
        window = t[end_pos:stop]
        for name in freed:
            u = re.search(r'\b%s\s*[.\[(]' % re.escape(name), window)
            if u:
                line = t[:end_pos + u.start()].count('\n') + 1
                bad.append('%s:%d: %s wird im finally freigegeben und danach noch '
                           'benutzt — Zugriff auf Freigegebenes' % (str(p), line, name))
# 5) ein Objekt, das ein IDE-Aufruf freigibt, danach noch lesen.
#    DoCloseEditorFile gibt den Editor frei; sein Name muss vorher gelesen sein.
for p2 in sorted(root.rglob('*.pas')):
    t2 = strip_comments(p2.read_text(encoding='utf-8', errors='replace'))
    for m in re.finditer(r'\bDoCloseEditorFile\(\s*([A-Za-z_][A-Za-z_0-9]*)\s*[,)]', t2):
        var = m.group(1)
        stop = t2.find('\nend;', m.end())
        win = t2[m.end():stop if stop > 0 else m.end() + 600]
        u = re.search(r'\b%s\s*[\[(.]' % re.escape(var), win)
        if u:
            line = t2[:m.end() + u.start()].count('\n') + 1
            bad.append('%s:%d: %s wird nach DoCloseEditorFile noch benutzt - die '
                       'IDE hat es da schon freigegeben' % (p2, line, var))
# 6) ein Funktionsergebnis in der Bedingung mit dem leeren Text vergleichen, wenn
#    die Funktion einen out-Parameter hat. Gemessen 2026-11-16 im IDE-Binaer:
#    "if DbgEvaluateStart(FCurrent, refused) = '' then" lief in den Absage-Zweig,
#    obwohl der Aufruf "asked; ..." zurueckgab (Protokoll 19:00:53 gegen 19:11:55).
#    Vier Nachbauten (Programmfunktion, Methode mit out-Parameter, Thread-Methode,
#    eigene Unit mit Interface-Deklaration; je -O-, -O1, -O2, -OoREGVAR) zeigen es
#    nicht, der Ausloeser ist unbekannt - die Regel bleibt als Schutz.
for p3 in sorted(root.rglob("*.pas")):
    t3 = p3.read_text(encoding="utf-8", errors="replace")
    names = set()
    for m in re.finditer(r"function\s+([A-Za-z_][A-Za-z_0-9]*)\s*\([^)]*\bout\b[^)]*\)\s*:\s*(?:string|ansistring)",
                         t3, re.I):
        names.add(m.group(1))
    for name in sorted(names):
        for m in re.finditer(r"\b(?:if|while|until)\b[^\n]*\b" + re.escape(name)
                             + r"\s*\([^\n]*\)\s*(?:=|<>)\s*\x27\x27", t3):
            line = t3[:m.start()].count("\n") + 1
            bad.append("%s:%d: %s hat einen out-Parameter; sein Ergebnis nicht in "
                       "der Bedingung mit dem leeren Text vergleichen - erst in "
                       "eine lokale Variable, dann pruefen" % (p3, line, name))
for b in bad:
    print("FEHLER (stille Quelle):", b)
sys.exit(1 if bad else 0)
PY
