#!/bin/sh
# Silent bugs the compiler lets through. Runs before compilation (compile_mcp.sh)
# and before tests (run_tests.sh), because both have previously disturbed live
# IDEs without any build reporting it.
#   1) Exit(Result) in a function that never sets Result: the answer is silently
#      False. Found on 2026-11-14 in the MCP server as an empty answer from
#      find_usages/hover_info - no error, no protocol entry.
#   2) Spec[i] written past the end of SetLength(Spec, n): writes into foreign
#      memory. On 2026-11-14 this was the access point for the IDE's access
#      violation while the package was unloaded (lm.tools.fs.pas:194).
#   3) An object created only in the try branch but always freed in finally:
#      on an early exit the pointer is uninitialised.
#   4) A variable freed in finally is still read after finally: the same
#      access-violation hole, one line later. On 2026-11-14 in project_info:
#      'if unres.Count > 0' stood after 'unres.Free'. The IDE answered 'tool
#      project_info failed: main-thread action failed: EAccessViolation: Access
#      violation'.
# Usage: check_sources.sh [source-tree]   (default: src)
DIR="${1:-src}"
if [ ! -d "$DIR" ]; then
  echo "check_sources.sh: no source tree $DIR" >&2
  exit 2
fi
python3 - "$DIR" <<'PY' || exit 1
import re, sys, pathlib

def strip_comments(t):
    # Comments do not disturb the comparison — the check words name exactly the
    # patterns they search for. Newlines are preserved so line numbers in the
    # message are correct.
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
    # try/finally pairs with a counter: a (.*?)-pattern takes the first 'end'
    # and pairs nested try blocks incorrectly — that reports nonsense.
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
        bad.append('%s:%d: Exit(Result) - Result is never set here, so the '
                   'answer is silently False' % (p, line))
    marks = [(m.start(), int(m.group(1))) for m in
             re.finditer(r'SetLength\(Spec,\s*(\d+)\)', t)]
    for k, (pos, n) in enumerate(marks):
        end = marks[k+1][0] if k+1 < len(marks) else len(t)
        for i in sorted({int(x) for x in re.findall(r'\bSpec\[(\d+)\]', t[pos:end])}):
            if i >= n:
                bad.append('%s: Spec[%d] written, but SetLength(Spec, %d)'
                           % (p, i, n))
    # 3) An object created only in the try branch but always freed in finally:
    #    if the try branch is left early, the pointer is uninitialised and .Free
    #    runs into an IDE access violation - not into an error message.
    #    (2026-11-14: rename_symbol with an ambiguous name; the rejection branch
    #    left the try before ctfiles := TStringList.Create; the same pattern in
    #    CTRenameSymbol with held.)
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
                bad.append('%s:%d: %s is created only in try but always freed in '
                           'finally - on an early exit the pointer is '
                           'uninitialised' % (str(p), line, name))
    # 4) Access the freed object again after finally.
    #    Window: from the end of finally to the next 'end' (stop earlier rather
    #    than report something that is the next function).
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
                bad.append('%s:%d: %s is freed in finally and used afterwards - '
                           'access to freed memory' % (str(p), line, name))
# 5) an object freed by an IDE call is still read afterwards.
#    DoCloseEditorFile frees the editor; its name must be read beforehand.
for p2 in sorted(root.rglob('*.pas')):
    t2 = strip_comments(p2.read_text(encoding='utf-8', errors='replace'))
    for m in re.finditer(r'\bDoCloseEditorFile\(\s*([A-Za-z_][A-Za-z_0-9]*)\s*[,)]', t2):
        var = m.group(1)
        stop = t2.find('\nend;', m.end())
        win = t2[m.end():stop if stop > 0 else m.end() + 600]
        u = re.search(r'\b%s\s*[\[(.]' % re.escape(var), win)
        if u:
            line = t2[:m.end() + u.start()].count('\n') + 1
            bad.append('%s:%d: %s is used after DoCloseEditorFile - the IDE '
                       'already freed it there' % (p2, line, var))
# 6) compare a function result in a condition with the empty string when the
#    function has an out parameter. Measured on 2026-11-16 in the IDE binary:
#    "if DbgEvaluateStart(FCurrent, refused) = '' then" went into the rejection
#    branch although the call returned "asked; ..." (protocol 19:00:53 vs
#    19:11:55). Four reconstructions (program function, method with out
#    parameter, thread method, own unit with interface declaration; each with
#    -O-, -O1, -O2, -OoREGVAR) do not show it; the trigger is unknown - the
#    rule remains as protection.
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
            bad.append("%s:%d: %s has an out parameter; do not compare its "
                       "result in the condition with the empty text - assign it "
                       "to a local variable first, then check" % (p3, line, name))
for b in bad:
    print("FAIL (silent source):", b)
sys.exit(1 if bad else 0)
PY
