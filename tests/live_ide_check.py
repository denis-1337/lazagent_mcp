#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""lazagent_mcp — check against a running IDE (debugger and outline).

What `run_tests.sh` and `run_e2e.sh` cannot do: check the tools that need a
real IDE. This run opens a small program, builds it, stops it on a line and
looks at what the IDE's debugger returns over MCP. Afterwards the IDE is in
the state 'no project' and the helper project is gone from disk.

Usage:    ./run_live_check.sh            (against http://127.0.0.1:4571/mcp)
          LM_PORT=4571 ./run_live_check.sh
          LM_URL=http://127.0.0.1:4571/mcp ./run_live_check.sh
Returns:  0 if all checks pass, 1 if one is missing, 2 if the IDE cannot be
          reached.
"""
import json
import os
import shutil
import subprocess
import sys
import time
import urllib.error
import urllib.request

URL = os.environ.get('LM_URL') or ('http://127.0.0.1:%s/mcp'
                                   % os.environ.get('LM_PORT', '4571'))
# A separate folder per run: the IDE remembers the timestamps of files it has
# seen. If it finds the same paths with new content, it asks 'files changed on
# disk' and the build stops at that question, which no agent run can answer.
# The folder is deleted at the end of the run; LM_WORK_DIR overrides it.
BASE = os.environ.get('LM_WORK_DIR') or '/tmp/lm_live_check'
WORK = os.path.join(BASE, 'run-%d' % int(time.time()))
NAME = 'lmcheck'

# The throw project lives in the repository: examples/live_project
# (lmcheck.lpr + lmcheck.lpi). It is copied rather than built here so the same
# files can be opened from the docs and by hand, and the IDE sees its own
# project format.
EXAMPLE_DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)),
                           os.pardir, 'examples', 'live_project')
FORM_EXAMPLE_DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)),
                                os.pardir, 'examples', 'live_form')
CONSOLE_EXAMPLE_DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)),
                                   os.pardir, 'examples', 'live_console')
FPCUNIT_EXAMPLE = os.path.join(os.path.dirname(os.path.abspath(__file__)),
                              os.pardir, 'examples', 'fpcunit_project',
                              'fpcunit_example.lpr')
EXCEPTION_EXAMPLE_DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)),
                                     os.pardir, 'examples', 'live_exception')


class Mcp:
    """A bare MCP client: get a session, initialise, call tools."""

    def __init__(self, url, timeout=40):
        self.url = url
        self.sid = None
        self.n = 0
        self.timeout = timeout

    def _post(self, payload, want_session=False):
        data = json.dumps(payload).encode()
        req = urllib.request.Request(self.url, data=data, method='POST')
        req.add_header('Content-Type', 'application/json')
        req.add_header('Accept', 'application/json, text/event-stream')
        if self.sid:
            req.add_header('Mcp-Session-Id', self.sid)
        with urllib.request.urlopen(req, timeout=self.timeout) as r:
            if want_session:
                s = r.headers.get('Mcp-Session-Id')
                if s:
                    self.sid = s
            raw = r.read().decode()
        # Streamable HTTP may also answer as an event stream
        if raw.startswith('event:') or 'data: ' in raw[:200]:
            for line in raw.splitlines():
                if line.startswith('data: '):
                    raw = line[6:]
                    break
        return json.loads(raw) if raw.strip() else None

    def start(self):
        self.n += 1
        self._post({'jsonrpc': '2.0', 'id': self.n, 'method': 'initialize',
                    'params': {'protocolVersion': '2024-11-05',
                               'clientInfo': {'name': 'lm-live-check',
                                              'version': '1'}}},
                   want_session=True)
        self._post({'jsonrpc': '2.0',
                    'method': 'notifications/initialized'})

    def call(self, tool, args=None, timeout=None):
        self.n += 1
        if timeout:
            self.timeout = timeout
        # A response must not wait beyond the run's deadline.
        if self.timeout > left_sec():
            self.timeout = left_sec()
        try:
            d = self._post({'jsonrpc': '2.0', 'id': self.n,
                            'method': 'tools/call',
                            'params': {'name': tool,
                                       'arguments': args or {}}})
        except (TimeoutError, OSError) as e:
            # One slow response must not destroy the run: broken connections
            # happen while the IDE is building.
            return None, 'answer from %s failed: %s' % (tool, e)
        finally:
            self.timeout = 40
        if d is None:
            return None, 'empty answer'
        if 'error' in d:
            return None, json.dumps(d['error'])
        r = d.get('result', {})
        if r.get('isError'):
            txt = ''
            for c in r.get('content', []):
                txt += c.get('text', '')
            return None, txt
        if 'structuredContent' in r:
            return r['structuredContent'], None
        txt = ''
        for c in r.get('content', []):
            txt += c.get('text', '')
        try:
            return json.loads(txt), None
        except ValueError:
            return txt, None


def refused(o):
    """A textual refusal from the IDE is not a success even if the envelope
    looks error-free: tools without structured content answer as bare text,
    and that starts with 'refused' for a refusal."""
    return isinstance(o, str) and o.lstrip().startswith('refused')


START = time.time()
# No check waits forever: the deadline comes from outside
# (LM_LIMIT_SEC, default 600 s) and additionally sits in every wait loop.
LIMIT_SEC = float(os.environ.get('LM_LIMIT_SEC', '600'))


def left_sec():
    """Seconds until this run's deadline, never negative."""
    return max(1.0, LIMIT_SEC - (time.time() - START))


def out_of_time():
    """True once the deadline has passed - then every wait loop stops."""
    return (time.time() - START) > LIMIT_SEC


def accepted(o, err, want=None):
    if err:
        return False
    if refused(o):
        return False
    if want is not None:
        return want(o)
    return True


def value_list(o):
    """The values of an expression: the key is 'values'. An older IDE binary
    answered with 'answers' - the fallback keeps the check from failing,
    and the script's version guard reports the case."""
    if not isinstance(o, dict):
        return []
    for key in ('values', 'answers'):
        v = o.get(key)
        if isinstance(v, list) and v:
            # Only real answers: the note sheet (run, note) holds no 'at'.
            rows = [x for x in v if isinstance(x, dict) and 'at' in x]
            if rows:
                return rows
    return []


def clear_questions(m, answer='cancel'):
    """A question from the IDE stops everything, including the build. The window
    tools show it as 'a question that waits for an answer' and close it; after
    every close the windows must be inspected again because window numbers
    move."""
    closed = []
    for _ in range(4):
        o, _ = m.call('ide_windows')
        if not isinstance(o, dict):
            break
        q = [w for w in o.get('windows', [])
             if 'question' in str(w.get('kind', ''))]
        if not q:
            break
        w = q[0]
        c, _ = m.call('ide_close_window', {'index': w['index'], 'confirm': True,
                                            'answer': answer})
        closed.append('%s -> %s' % (w.get('title'), str(c)[:60]))
    return closed


def main():
    fails = []

    def stamp():
        return time.strftime('%H:%M:%S')

    def check(what, ok, detail=''):
        if ok:
            print('%s  ok   %s' % (stamp(), what), flush=True)
        else:
            fails.append(what)
            print('%s  MISSING %s  (%s)' % (stamp(), what, detail), flush=True)

    def open_and_build(project, label):
        """Open and build a new project with the same deadline as above."""
        o, err = m.call('close_project', {'discard_unsaved': True})
        o, err = m.call('open_project',
                        {'filename': project, 'discard_unsaved': True})
        check('open_project opens ' + label, accepted(o, err),
              (err or str(o))[:160])
        if not accepted(o, err):
            return False
        o, err = m.call('build_project', {'build_all': True, 'wait_ms': 3000})
        built = o if isinstance(o, dict) else {}
        end = time.time() + min(240.0, left_sec())
        while not (built.get('finished') and not built.get('running')):
            if time.time() > end:
                check('build_project builds ' + label, False, json.dumps(built)[:200])
                return False
            o2, _ = m.call('build_status')
            if isinstance(o2, dict):
                built = o2
                if built.get('modal_dialog'):
                    clear_questions(m)
            time.sleep(2)
        check('build_project builds ' + label,
              bool(built.get('success')) and built.get('error_count') == 0,
              json.dumps(built)[:200])
        return bool(built.get('success'))

    # clean up own old runs (only those this script created here)
    if not os.environ.get('LM_WORK_DIR'):
        for old in sorted(os.listdir(BASE)) if os.path.isdir(BASE) else []:
            if old.startswith('run-'):
                shutil.rmtree(os.path.join(BASE, old), ignore_errors=True)
    os.makedirs(BASE, exist_ok=True)
    shutil.copytree(EXAMPLE_DIR, WORK)
    form_work = os.path.join(WORK, 'form')
    console_work = os.path.join(WORK, 'console')
    shutil.copytree(FORM_EXAMPLE_DIR, form_work)
    shutil.copytree(CONSOLE_EXAMPLE_DIR, console_work)
    exception_work = os.path.join(WORK, 'exception')
    shutil.copytree(EXCEPTION_EXAMPLE_DIR, exception_work)
    lpi = os.path.join(WORK, NAME + '.lpi')
    lpr = os.path.join(WORK, NAME + '.lpr')
    # the line where the program should stop: the line with 'sum := a + b;'
    with open(lpr) as f:
        lines = f.read().splitlines()
    # the last marker line: in the example file the sentence also appears
    # in the header comment, and a breakpoint in a comment never fires
    stopline = max(i + 1 for i, l in enumerate(lines) if 'sum := a + b' in l)

    m = Mcp(URL)
    try:
        m.start()
    except (urllib.error.URLError, OSError) as e:
        print('the IDE does not answer on %s: %s' % (URL, e))
        print('start the IDE and run the script again')
        return 2

    # The IDE may have a project with its editors open from the last session.
    # Then its editors report freshly written files as 'changed on disk', and
    # the build stops at a question nobody can answer. So clean up first.
    o, err = m.call('close_project', {'discard_unsaved': True})
    check('a project from the last session is out of the way',
          accepted(o, err) or 'no project' in str(o), str(o)[:160])

    print(stamp(), '== open project and build (%s)' % URL)
    o, err = m.call('open_project',
                    {'filename': lpi, 'discard_unsaved': True})
    check('open_project opens the helper project', accepted(o, err), (err or o or ''))
    o, err = m.call('project_info')
    check('project_info names the helper project',
          isinstance(o, dict) and o.get('name') == NAME,
          json.dumps(o)[:120] if o else (err or ''))
    # The build runs in the IDE's background: wait briefly, then look again.
    # One HTTP call must not wait for minutes, otherwise the connection breaks
    # and the run looks like a tool error.
    o, err = m.call('build_project', {'build_all': True, 'wait_ms': 3000})
    built = o if isinstance(o, dict) else {}
    # After the deadline the build is not broken, but the run no longer makes
    # sense here: the IDE's answers can take long during a build.
    end = time.time() + min(240.0, left_sec())
    while not (built.get('finished') and not built.get('running')):
        if time.time() > end:
            check('build_project finishes within four minutes', False,
                  json.dumps(built)[:200])
            m.call('close_project')
            return 1
        o2, err2 = m.call('build_status')
        if isinstance(o2, dict):
            built = o2
            if built.get('modal_dialog'):
                got = clear_questions(m)
                print(stamp(), '  IDE question during build accessibly '
                               'closed:', got, flush=True)
        time.sleep(2)
    check('build_project builds without errors',
          bool(built.get('success')) and built.get('error_count') == 0,
          json.dumps(built)[:200])
    if not built.get('success'):
        o2, _ = m.call('build_messages', {'all': True})
        print('  messages: %s' % json.dumps(o2)[:400])
        m.call('close_project')
        return 1

    print(stamp(), '== file tools, processes and scaffolder')
    ops = os.path.join(WORK, 'ops')
    deep = os.path.join(ops, 'deep')
    src = os.path.join(ops, 'source.txt')
    copy = os.path.join(ops, 'copy.txt')
    moved = os.path.join(deep, 'moved.txt')
    o, err = m.call('create_directory', {'path': deep})
    check('create_directory creates nested folders',
          accepted(o, err) and os.path.isdir(deep),
          (err or str(o))[:200])
    o, err = m.call('write_file',
                    {'path': src, 'content': 'ops text\n'})
    check('write_file creates the source', accepted(o, err),
          (err or str(o))[:200])
    o, err = m.call('copy_file',
                    {'path': src, 'destination': copy, 'overwrite': True})
    check('copy_file copies the content',
          accepted(o, err) and os.path.isfile(copy)
          and open(copy, encoding='utf-8').read() == 'ops text\n',
          (err or str(o))[:200])
    o, err = m.call('move_file',
                    {'path': copy, 'destination': moved, 'overwrite': True})
    o, err = m.call('delete_file', {'path': moved})
    check('move_file and delete_file work and leave nothing',
          not os.path.exists(copy) and not os.path.exists(moved),
          (err or str(o))[:200])
    fifo = os.path.join(ops, 'fifo.txt')
    try:
        os.remove(fifo)
    except OSError:
        pass
    os.mkfifo(fifo)
    o, err = m.call('open_file', {'filename': fifo})
    check('open_file refuses FIFO files',
          'not a regular file' in (err or str(o)),
          (err or str(o))[:240])
    os.unlink(fifo)
    started = time.time()
    o, err = m.call('run_program',
                    {'command': 'sleep', 'args': ['10'], 'timeoutSec': 1},
                    timeout=15)
    elapsed = time.time() - started
    check('run_program aborts an endlessly waiting program with a deadline',
          'timeout after 1s' in (err or str(o)) and elapsed < 5.0,
          '%.1fs / %s' % (elapsed, (err or str(o))[:200]))
    gen = os.path.join(WORK, 'scaffold_gen')
    o, err = m.call('project_create',
                    {'directory': gen, 'name': 'lmgen', 'kind': 'console'})
    check('project_create writes a console project',
          accepted(o, err) and os.path.isfile(os.path.join(gen, 'lmgen.lpi'))
          and os.path.isfile(os.path.join(gen, 'lmgen.lpr')),
          (err or str(o))[:200])
    o, err = m.call('run_program',
                    {'command': 'cat', 'stdin': 'stdin works\n',
                     'timeoutSec': 5}, timeout=20)
    check('run_program feeds stdin to the program',
          accepted(o, err) and 'stdin works' in str(o),
          (err or str(o))[:200])
    ps, perr = m.call('process_start', {'command': 'cat'})
    sid = ps.get('session') if isinstance(ps, dict) else None
    check('process_start names a session',
          accepted(ps, perr) and bool(sid), (perr or str(ps))[:200])
    if sid:
        m.call('process_send', {'session': sid, 'input': 'live process\n',
                                'eof': True})
        po, perr = m.call('process_read', {'session': sid, 'waitSec': 2,
                                           'maxChars': 4000})
        check('process_send and process_read talk to each other',
              accepted(po, perr) and 'live process' in str(po),
              (perr or str(po))[:200])
        m.call('process_stop', {'session': sid})
        pl, perr = m.call('process_list')
        check('process_stop takes the session out of the list',
              accepted(pl, perr) and isinstance(pl, dict)
              and pl.get('count') == 0, (perr or str(pl))[:200])
    else:
        check('process_send and process_read talk to each other', False,
              'no session started')

    print(stamp(), '== attach status')
    sleeper = subprocess.Popen(['sleep', '30'])
    try:
        o, err = m.call('debug_attach', {'pid': str(sleeper.pid)})
        check('debug_attach accepts a running pid',
              accepted(o, err), (err or str(o))[:200])
        st = {}
        for _ in range(16):
            if out_of_time():
                break
            st, _ = m.call('debugger_state')
            at = st.get('attach') if isinstance(st, dict) else None
            if isinstance(at, dict) and at.get('status') != 'pending':
                break
            time.sleep(0.4)
        at = st.get('attach') if isinstance(st, dict) else None
        check('debugger_state carries attach with pid and outcome',
              isinstance(at, dict) and at.get('pid') == str(sleeper.pid)
              and at.get('status') in ('pending', 'accepted', 'failed'),
              json.dumps(st)[:300] if isinstance(st, dict) else str(st)[:200])
        check('debug_attach does not stay pending forever',
              isinstance(at, dict) and at.get('status') in ('accepted', 'failed'),
              json.dumps(at)[:220] if isinstance(at, dict) else str(at)[:200])
        print(stamp(), '  attach says:', json.dumps(at)[:220], flush=True)
    finally:
        sleeper.terminate()
        try:
            sleeper.wait(timeout=3)
        except subprocess.TimeoutExpired:
            sleeper.kill()
    m.call('debug_stop')
    for _ in range(10):
        o, _ = m.call('debugger_state')
        if isinstance(o, dict) and o.get('state') in ('none', 'stopped', 'idle'):
            break
        time.sleep(0.3)

    print(stamp(), '== debugger: stop, inspect, continue')
    o, err = m.call('debug_breakpoint',
                    {'action': 'set', 'filename': lpr, 'line': stopline})
    bpnote = (o if isinstance(o, str) else '') or ''
    check('debug_breakpoint sets a line (%d)' % stopline, accepted(o, err),
          (err or o or ''))
    if bpnote:
        print(stamp(), '  breakpoint note: %s' % bpnote.replace('\n', ' '))
    o, err = m.call('debug_run')
    check('debug_run starts', accepted(o, err), (err or o or ''))
    state = None
    seen = []
    for _ in range(40):
        if out_of_time():
            break
        time.sleep(0.5)
        o, err = m.call('debugger_state')
        if isinstance(o, dict):
            state = o.get('state')
            seen.append(state)
            if state == 'paused':
                break
            if state in ('stopped', 'none') and 'running' in seen:
                break
    check('debugger_state reports a stop', state == 'paused',
          'last state: %s (seen: %s)' % (state, ' '.join(seen[:12])))
    if state != 'paused':
        o, err = m.call('debugger_state')
        print('  state in detail: %s' % json.dumps(o)[:400])
        w, werr = m.call('ide_windows')
        if isinstance(w, dict):
            print('  IDE windows: %s' % json.dumps(
                [(x.get('index'), x.get('title'))
                 for x in w.get('windows', [])])[:400])
            for x in w.get('windows', []):
                if 'finished' in (x.get('title') or '').lower():
                    c, cerr = m.call('ide_close_window',
                                     {'index': x.get('index'), 'confirm': True})
                    print('  window %s closed: %s'
                          % (x.get('index'), json.dumps(c)[:120]))
        m.call('debug_stop')
        m.call('close_project')
        shutil.rmtree(WORK, ignore_errors=True)
        return 1

    frames, sagtext = [], ''
    for versuch in range(3):
        o, err = m.call('debugger_frames')
        frames = o.get('frames', []) if isinstance(o, dict) else []
        sagtext = err or (o.get('note', '') if isinstance(o, dict) else str(o))
        if any('AddUp' in f.get('function', '') for f in frames):
            break
        time.sleep(0.4)
    names = [f.get('function', '') for f in frames]
    print(stamp(), '  frames after %d attempt(s): %s'
          % (versuch + 1, (str(names)[:80] if names else str(sagtext)[:80])))
    check('debugger_frames shows AddUp in the outermost frame',
          any('AddUp' in n for n in names),
          str(names)[:200] if names else str(sagtext)[:200])

    o, err = m.call('debugger_registers')
    regs = o.get('registers', []) if isinstance(o, dict) else []
    rnames = [str(r.get('name', '')).lower() for r in regs if isinstance(r, dict)]
    withvalue = [r for r in regs if isinstance(r, dict)
                 and str(r.get('value', '')).strip() != '']
    check('debugger_registers reports real register values',
          any(n in rnames for n in ('rsp', 'rip', 'rbp', 'esp', 'eip', 'ebp'))
          and len(withvalue) > 0,
          json.dumps(withvalue[:3])[:200] if withvalue else str(o)[:200])

    o, err = m.call('debugger_registers', {'stack_frame': 1})
    regs1 = o.get('registers', []) if isinstance(o, dict) else []
    w1 = [r for r in regs1 if isinstance(r, dict)
          and str(r.get('value', '')).strip() != '']
    note1 = str(o.get('note', '')) if isinstance(o, dict) else str(o)
    check('debugger_registers for frame 1: values or a reason',
          len(w1) > 0 or 'register' in note1.lower(),
          json.dumps(w1[:2])[:160] if w1 else note1[:160])
    print(stamp(), '  frame 1 says:',
          json.dumps(w1[:2])[:150] if w1 else note1[:150], flush=True)

    o, err = m.call('debugger_registers', {'format': 'hex'})
    rh = [r for r in (o.get('registers', []) if isinstance(o, dict) else [])
          if isinstance(r, dict) and str(r.get('value', '')).strip() != '']
    check('debugger_registers in hex: value, formats and own number kind',
          len(rh) > 0 and any('formats' in r for r in rh)
          and any('other_forms' in r for r in rh),
          json.dumps(rh[:2])[:200] if rh else str(o)[:160])
    print(stamp(), '  hex says:', json.dumps(rh[:1])[:150], flush=True)
    ef = [r for r in rh if str(r.get('name', '')).lower()
          in ('eflags', 'rflags', 'flags')]
    check('debugger_registers names flags and flag bits',
          bool(ef) and any('flags' in r and 'bits' in r for r in ef),
          json.dumps(ef[:2])[:220])
    raw = [r for r in rh if str(r.get('name', '')).lower()
           in ('eax', 'rax', 'rsp', 'rip', 'rbp')]
    check('debugger_registers names raw bytes or the reason',
          bool(raw) and any(('raw_bytes' in r or 'raw_note' in r)
                            and 'size_bytes' in r for r in raw),
          json.dumps(raw[:3])[:260])

    o, err = m.call('debugger_locals')
    locals_ = o.get('locals', o.get('answers', o)) if isinstance(o, dict) else o
    vals = {}
    if isinstance(locals_, list):
        for it in locals_:
            if isinstance(it, dict) and 'name' in it and 'value' in it:
                vals[it['name']] = it['value']
    check('debugger_locals names sum with a value',
          'sum' in vals, json.dumps(locals_)[:200])
    check('debugger_locals names the type known to the debugger',
          isinstance(locals_, list) and any('type' in it for it in locals_
                                            if isinstance(it, dict)),
          json.dumps(locals_[:3])[:200] if isinstance(locals_, list) else str(o)[:160])
    check('debugger_locals names value_kind per value',
          isinstance(locals_, list) and any('value_kind' in it for it in locals_
                                            if isinstance(it, dict)),
          json.dumps(locals_[:4])[:240] if isinstance(locals_, list) else str(o)[:200])

    o, err = m.call('debugger_evaluate', {})
    check('an empty debugger_evaluate is refused with advice',
          (not accepted(o, err)) and 'say what to work out' in (err or str(o)),
          (err or o or '')[:160])

    o, err = m.call('debugger_evaluate', {'expression': 'a+b'})
    check('debugger_evaluate accepts an expression', accepted(o, err),
          (err or o or ''))
    got = ''
    last_row = {}
    for _ in range(20):
        if out_of_time():
            break
        o, err = m.call('debugger_values')
        got_list = value_list(o)
        if got_list:
            last = got_list[-1]
            if last.get('ok'):
                got = last.get('text', '')
                last_row = last
                break
        time.sleep(0.5)
    check('debugger_values returns 11 (a=1, b=10)', got == '11',
          'got: %r' % got)
    check('the answer names the expression it answers',
          last_row.get('asked') == 'a+b' and ('run' in o or 'run' in last_row),
          json.dumps(last_row)[:200])
    check('the answer names the program start it answered',
          isinstance(o.get('run'), int) or isinstance(last_row.get('run'), int),
          json.dumps(o)[:220] if isinstance(o, dict) else str(o)[:160])

    # Series evaluation (TODO 17): exactly one answer per expression, no empty
    # 'no' line before it. The built-in debugger answers only one question at
    # a time, so the tool asks them one by one with 1.2 s spacing.
    o, err = m.call('debugger_evaluate', {'expressions': ['a', 'b']})
    check('debugger_evaluate accepts a series', accepted(o, err),
          str(err or o or '')[:160])
    series = {}
    ghosts = []
    for _ in range(24):
        if out_of_time():
            break
        o, err = m.call('debugger_values')
        for row in value_list(o):
            asked = row.get('asked')
            if asked not in ('a', 'b'):
                continue
            text = str(row.get('text', '')).strip()
            if row.get('ok') == 'no' and text == '':
                ghosts.append(row)
            elif row.get('ok') == 'yes' and text != '':
                series[asked] = text
        if 'a' in series and 'b' in series:
            break
        time.sleep(0.5)
    check('the series returns a=1 and b=10',
          series.get('a') == '1' and series.get('b') == '10',
          json.dumps(series)[:160])
    check('the series leaves no empty no line', not ghosts,
          json.dumps(ghosts[:2])[:220])

    o, err = m.call('debugger_set', {'expression': 'sum', 'value': '42'})
    check('debugger_set sets sum to 42', accepted(o, err), (err or o or ''))
    got2 = ''
    for _ in range(20):
        if out_of_time():
            break
        m.call('debugger_evaluate', {'expression': 'sum'})
        time.sleep(0.5)
        o, err = m.call('debugger_values')
        got_list = value_list(o)
        if got_list:
            last = got_list[-1]
            if last.get('ok'):
                got2 = last.get('text', '')
                break
    check('debugger_evaluate confirms 42', got2 == '42',
          'got: %r' % got2)

    o, err = m.call('debugger_threads')
    th = o.get('threads', []) if isinstance(o, dict) else []
    check('debugger_threads shows at least one thread', len(th) >= 1,
          json.dumps(o)[:160])

    o, err = m.call('debugger_events')
    ev = o.get('events', []) if isinstance(o, dict) else []
    check('debugger_events reports state changes', len(ev) >= 2,
          json.dumps(o)[:200])

    o, err = m.call('debug_breakpoint',
                    {'action': 'actions', 'filename': lpr, 'line': stopline,
                     'actions': 'log_message',
                     'log_message': 'LM checkpoint'})
    check('debug_breakpoint sets a log action', accepted(o, err),
          (err or str(o))[:240])
    o, err = m.call('debug_run')
    check('debug_run continues', accepted(o, err), (err or o or ''))
    for _ in range(24):
        if out_of_time():
            break
        time.sleep(0.4)
        o, err = m.call('debugger_state')
        if isinstance(o, dict) and o.get('state') in ('paused', 'stopped', 'none'):
            break
    o, err = m.call('debug_breakpoint_log')
    lines = o.get('lines', []) if isinstance(o, dict) else []
    check('debug_breakpoint_log shows the log-text action',
          any('LM checkpoint' in str(x.get('line', '')) for x in lines
              if isinstance(x, dict)),
          (json.dumps(lines[-3:])[:300] if lines else str(o)[:240])
          + ' error: ' + (err or '')[:160])
    o, err = m.call('debug_stop')
    check('debug_stop ends the session', accepted(o, err), (err or o or ''))
    st = None
    for _ in range(10):
        if out_of_time():
            break
        o, err = m.call('debugger_state')
        st = o.get('state') if isinstance(o, dict) else None
        if st in ('none', 'stopped', 'idle'):
            break
        time.sleep(0.5)
    o, err = m.call('debugger_console')
    ct = o.get('text', '') if isinstance(o, dict) else ''
    cn = str(o.get('note', '')) if isinstance(o, dict) else str(o)
    check('debugger_console reports text or says why not',
          (str(ct).strip() != '') or ('console' in cn.lower()),
          json.dumps({'text': str(ct)[:60], 'note': cn[:90]})[:200])
    print(stamp(), '  console says:',
          (str(ct)[:70] if str(ct).strip() else cn[:90]), flush=True)

    o, err = m.call('debugger_processes')
    procs = o.get('processes', []) if isinstance(o, dict) else []
    note = str(o.get('note', '')) if isinstance(o, dict) else ''
    check('debugger_processes names programs even without a session (from /proc)',
          len(procs) > 0 and 'operating system' in note,
          '%d programs, note: %s' % (len(procs), (note or str(o))[:120]))

    check('debugger_state is empty again', st in ('none', 'stopped', 'idle'),
          'state: %s' % st)

    print(stamp(), '== outline and windows')
    o, err = m.call('code_outline', {'filename': lpr, 'max_items': 60})
    kinds = {}
    if isinstance(o, dict):
        for it in o.get('outline', []):
            kinds[it.get('kind', '?')] = kinds.get(it.get('kind', '?'), 0) + 1
    check('code_outline finds routine AddUp',
          accepted(o, err, lambda x: kinds.get('routine', 0) >= 1), json.dumps(kinds))
    check('code_outline finds the program head',
          kinds.get('unit', 0) >= 1, json.dumps(kinds))
    # notinproject.pas is in the example and does not belong to the project
    klasse = os.path.join(WORK, 'notinproject.pas')
    o, err = m.call('code_outline', {'filename': klasse, 'max_items': 60})
    mem = [it for it in (o.get('outline', []) if isinstance(o, dict) else [])
           if it.get('kind') == 'member']
    details = {(it.get('name'), it.get('detail')) for it in mem}
    check('code_outline names class members with visibility',
          accepted(o, err, lambda x: len(mem) >= 4
          and ('FBase', 'private field') in details
          and ('Add', 'public function') in details
          and ('Base', 'public property') in details), json.dumps(sorted(details))[:200])
    check('a member names its class as scope',
          all(it.get('scope') == 'TProbe' for it in mem),
          json.dumps([it.get('scope') for it in mem])[:160])
    o, err = m.call('ide_windows')
    check('ide_windows names IDE windows',
          accepted(o, err, lambda x: isinstance(x, dict) and x.get('window_count', 0) > 0),
          json.dumps(o)[:160] if o else (err or ''))

    print(stamp(), '== fpcunit tool')
    o, err = m.call('run_fpcunit_project',
                    {'project': FPCUNIT_EXAMPLE, 'suite': 'TRedSuite',
                     'test': 'TestRed', 'timeoutSec': 120})
    if isinstance(o, str):
        try:
            o = json.loads(o)
        except ValueError:
            pass
    check('run_fpcunit_project finds the red test',
          isinstance(o, dict) and o.get('built') and o.get('run') == 1
          and o.get('failed') == 1,
          json.dumps(o)[:240] if isinstance(o, dict) else str(o)[:240])
    o2, err2 = m.call('run_fpcunit_project',
                      {'project': FPCUNIT_EXAMPLE, 'suite': 'TGreenSuite',
                       'test': 'TestGreen', 'timeoutSec': 120})
    if isinstance(o2, str):
        try:
            o2 = json.loads(o2)
        except ValueError:
            pass
    check('run_fpcunit_project finds the green test',
          isinstance(o2, dict) and o2.get('built') and o2.get('run') == 1
          and o2.get('passed') == 1,
          json.dumps(o2)[:240] if isinstance(o2, dict) else str(o2)[:240])

    print(stamp(), '== exception breakpoints')
    exc_lpi = os.path.join(exception_work, 'lmexception.lpi')
    if open_and_build(exc_lpi, 'the exception project'):
        o, err = m.call('debug_exception_breakpoints',
                        {'action': 'set', 'names': 'raise'})
        rows = o.get('exception_breakpoints', []) if isinstance(o, dict) else []
        check('debug_exception_breakpoints enables raise',
              accepted(o, err) and any(
                  x.get('name') == 'raise' and x.get('enabled')
                  for x in rows if isinstance(x, dict)),
              (json.dumps(o)[:260] if isinstance(o, dict) else str(o)[:240])
              + ' error: ' + (err or '')[:160])
        o, err = m.call('debug_run')
        check('debug_run starts the exception project', accepted(o, err),
              (err or str(o))[:160])
        exc_state = None
        for _ in range(45):
            if out_of_time():
                break
            o, err = m.call('debugger_state')
            if isinstance(o, dict):
                exc_state = o.get('state')
                if exc_state == 'paused':
                    break
            got = clear_questions(m, 'ok')
            if got:
                print(stamp(), '  exception question answered (Break):', got, flush=True)
                o, err = m.call('debugger_state')
                if isinstance(o, dict):
                    exc_state = o.get('state')
                    if exc_state == 'paused':
                        break
            time.sleep(0.4)
        check('exception breakpoint stops the throwing program',
              exc_state == 'paused', 'last state: %s' % exc_state)
        m.call('debug_stop')
        for _ in range(30):
            o, _ = m.call('debugger_state')
            if isinstance(o, dict) and o.get('state') == 'none':
                break
            time.sleep(0.3)
        o, err = m.call('debug_exception_breakpoints', {'action': 'clear'})
        check('debug_exception_breakpoints disables all',
              accepted(o, err), (err or str(o))[:200])
        o, err = m.call('debug_run')
        check('debug_run starts without exception breakpoint', accepted(o, err),
              (err or str(o))[:160])
        quiet = None
        for _ in range(60):
            if out_of_time():
                break
            o, err = m.call('debugger_state')
            if isinstance(o, dict):
                quiet = o.get('state')
                if quiet in ('none', 'stopped', 'idle'):
                    break
            clear_questions(m)
            time.sleep(0.4)
        check('without exception breakpoint the program runs through',
              quiet in ('none', 'stopped', 'idle'),
              'last state: %s' % quiet)
        m.call('debug_stop')
        for _ in range(20):
            o, _ = m.call('debugger_state')
            if isinstance(o, dict) and o.get('state') == 'none':
                break
            time.sleep(0.3)
        m.call('close_project', {'discard_unsaved': True})

    print(stamp(), '== console PT')
    console_lpi = os.path.join(console_work, 'lmconsole.lpi')
    if open_and_build(console_lpi, 'the console project'):
        console_exe = os.path.join(console_work, 'lmconsole')
        have_exe = os.path.exists(console_exe)
        if have_exe:
            os.remove(console_exe)
        o, err = m.call('debug_run', {'build_if_needed': True})
        check('debug_run with build_if_needed rebuilds the target',
              accepted(o, err) and os.path.exists(console_exe),
              (err or str(o))[:260])
        print(stamp(), '  debug_run says:', json.dumps(o)[:900]
              if isinstance(o, (dict, list)) else (err or str(o))[:900], flush=True)
        check('debug_run starts the console program', accepted(o, err),
              (err or str(o))[:160])
        text = ''
        note = ''
        for _ in range(40):
            if out_of_time():
                break
            o, err = m.call('debugger_console', {'max_chars': 4000})
            if isinstance(o, dict):
                text = str(o.get('text', ''))
                note = str(o.get('note', ''))
            if 'lmconsole ready' in text:
                break
            time.sleep(0.5)
        check('debugger_console reads the program banner',
              'lmconsole ready' in text,
              json.dumps({'text': text[:80], 'note': note[:100]})[:240])
        if 'lmconsole ready' not in text:
            st, _ = m.call('debugger_state')
            print(stamp(), '  state of the console session:', json.dumps(st),
                  flush=True)
            fr, _ = m.call('debugger_frames')
            print(stamp(), '  frames of the console session:', json.dumps(fr)[:500],
                  flush=True)
            ps, _ = m.call('debugger_processes')
            matches = [p for p in ps.get('processes', [])
                       if 'lmconsole' in p.get('command', '')]
            print(stamp(), '  processes of the console session:',
                  json.dumps(matches)[:500], flush=True)
            for p in matches:
                for fd in (0, 1, 2):
                    try:
                        print(stamp(), '  fd %d:' % fd,
                              os.readlink('/proc/%s/fd/%d' % (p['pid'], fd)),
                              flush=True)
                    except OSError as e:
                        print(stamp(), '  fd %d:' % fd, e, flush=True)
            ev, _ = m.call('debugger_evaluate', {'expression': 's'})
            print(stamp(), '  s says:', json.dumps(ev)[:500], flush=True)
        if 'lmconsole ready' in text:
            o, err = m.call('debug_console_input', {'text': 'grue' + chr(10)})
            check('debug_console_input writes to the console', accepted(o, err),
                  (err or str(o))[:160])
            for _ in range(40):
                if out_of_time():
                    break
                o, err = m.call('debugger_console', {'max_chars': 4000})
                if isinstance(o, dict):
                    text = str(o.get('text', ''))
                    note = str(o.get('note', ''))
                if 'read: grue' in text:
                    break
                time.sleep(0.5)
            check('debugger_console reads the program answer',
                  'read: grue' in text,
                  json.dumps({'text': text[:120], 'note': note[:100]})[:260])
        o, err = m.call('debug_stop')
        check('debug_stop ends the console program', accepted(o, err),
              (err or str(o))[:160])
        for _ in range(20):
            o, err = m.call('debugger_state')
            if isinstance(o, dict) and o.get('state') in ('none', 'stopped', 'idle'):
                break
            time.sleep(0.4)
        m.call('close_project', {'discard_unsaved': True})

    print(stamp(), '== designer')
    form_lpi = os.path.join(form_work, 'lmform.lpi')
    if open_and_build(form_lpi, 'the form project'):
        o, err = m.call('open_file',
                        {'filename': os.path.join(form_work, 'lmformunit.pas')})
        check('open_file opens the form unit', accepted(o, err),
              (err or str(o))[:160])
        o, err = m.call('ide_show_form')
        check('ide_show_form shows the form designer', accepted(o, err),
              (err or str(o))[:160])
        o, err = m.call('designer_list_controls')
        root = o.get('root') if isinstance(o, dict) else None
        # The form designer is loaded only after the source window; a second
        # look after a short time is not giving up, it is the end of the
        # asynchronous switch.
        for _ in range(20):
            if root == 'Form1':
                break
            time.sleep(0.3)
            o, err = m.call('designer_list_controls')
            root = o.get('root') if isinstance(o, dict) else None
        check('designer_list_controls names the form',
              accepted(o, err) and root == 'Form1',
              (json.dumps(o)[:200] if isinstance(o, dict) else str(o)[:200])
              + (' error: ' + (err or ''))[:120])
        o, err = m.call('designer_add_control',
                        {'class': 'TButton', 'name': 'LMButton',
                         'left': 30, 'top': 40, 'width': 90, 'height': 30})
        add = o if isinstance(o, dict) else {}
        check('designer_add_control adds a TButton',
              accepted(o, err) and add.get('added')
              and add.get('name') == 'LMButton',
              json.dumps(o)[:220] if isinstance(o, dict) else str(o)[:220])
        o, err = m.call('designer_set_property',
                        {'component': 'LMButton', 'property': 'Caption',
                         'value': 'Hello'})
        check('designer_set_property sets Caption', accepted(o, err),
              (err or str(o))[:200])
        o, err = m.call('designer_get_property',
                        {'component': 'LMButton', 'property': 'Caption'})
        check('designer_get_property reads Caption back',
              accepted(o, err) and str(o.get('value')).strip() == 'Hello',
              json.dumps(o)[:200] if isinstance(o, dict) else str(o)[:200])
        o, err = m.call('designer_set_property',
                        {'component': 'LMButton', 'property': 'Caption',
                         'value': 'Second'})
        check('designer_set_property sets Caption again', accepted(o, err),
              (err or str(o))[:200])
        o, err = m.call('designer_undo')
        check('designer_undo reverts the last property step',
              accepted(o, err), (err or str(o))[:200])
        o, err = m.call('designer_get_property',
                        {'component': 'LMButton', 'property': 'Caption'})
        check('designer_undo no longer shows Second',
              accepted(o, err) and str(o.get('value')).strip() != 'Second',
              json.dumps(o)[:200] if isinstance(o, dict) else str(o)[:200])
        o, err = m.call('designer_redo')
        check('designer_redo restores the step', accepted(o, err),
              (err or str(o))[:200])
        o, err = m.call('designer_select_control', {'name': 'LMButton'})
        check('designer_select_control selects the button', accepted(o, err),
              (err or str(o))[:200])
        o, err = m.call('designer_delete_control', {'name': 'LMButton'})
        check('designer_delete_control deletes the button', accepted(o, err),
              (err or str(o))[:200])
        o, err = m.call('designer_list_controls')
        names = [c.get('name') for c in (o.get('controls', [])
                                        if isinstance(o, dict) else [])]
        check('designer_list_controls does not contain the deleted button',
              accepted(o, err) and 'LMButton' not in names,
              json.dumps(names)[:200] + (' error: ' + (err or ''))[:120])
        m.call('close_project', {'discard_unsaved': True})

    print(stamp(), '== cleanup')
    o, err = m.call('close_project')
    check('close_project closes the helper project', accepted(o, err),
          (err or o or ''))
    guard_text = []
    for tool, args in (('debugger_frames', {}),
                       ('debugger_registers', {}),
                       ('debugger_locals', {}),
                       ('debug_breakpoint', {'action': 'list'})):
        g, ge = m.call(tool, args)
        guard_text.append(json.dumps({'tool': tool, 'o': g, 'err': ge}))
    check('tools after project end deliver refusals instead of AV',
          not any('accessviolation' in t.lower() or 'access violation' in t.lower()
                  or 'eaccess' in t.lower() for t in guard_text),
          '; '.join(guard_text)[:400])
    shutil.rmtree(WORK, ignore_errors=True)
    left = subprocess.run(['pgrep', '-a', NAME], capture_output=True,
                          text=True).stdout.strip()
    check('no helper program still runs', left == '', left)

    check('the run deadline was sufficient', not out_of_time(),
          'run lasted %d s of %d s' % (time.time() - START, LIMIT_SEC))

    print('')
    if fails:
        print('FAIL: %d checks not fulfilled: %s'
              % (len(fails), '; '.join(fails)))
        return 1
    print('OK: checks against the running IDE are fulfilled')
    return 0


if __name__ == '__main__':
    sys.exit(main())
