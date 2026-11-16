#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""lazagent_mcp — Pruefung gegen eine laufende IDE (Debugger und Gliederung).

Was `run_tests.sh` und `run_e2e.sh` nicht koennen: die Werkzeuge pruefen, die
eine echte IDE brauchen. Dieser Lauf oeffnet ein kleines Programm, baut es,
haelt es auf einer Zeile an und sieht sich an, was der Debugger der IDE ueber
MCP zurueckgibt. Danach ist die IDE im Zustand 'kein Projekt' und das
Hilfsprojekt ist von der Platte weg.

Aufruf:   ./run_live_check.sh            (gegen http://127.0.0.1:4571/mcp)
          LM_PORT=4571 ./run_live_check.sh
          LM_URL=http://127.0.0.1:4571/mcp ./run_live_check.sh
Rueckgabe: 0 wenn alle Pruefungen stimmen, 1 wenn eine fehlt, 2 wenn die IDE
nicht zu sprechen ist.
"""
import io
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
# Ein eigener Ordner pro Lauf: die IDE merkt sich die Zeitstempel der Dateien,
# die sie je gesehen hat. Findet sie dieselben Pfade mit neuem Inhalt, fragt sie
# 'Dateien auf dem Datentraeger geaendert' und der Bau haelt an dieser Frage
# fest, die kein agentischer Lauf beantworten kann. Der Ordner wird am Lauf-Ende
# wieder geloescht; LM_WORK_DIR stellt ihn frei.
BASE = os.environ.get('LM_WORK_DIR') or '/tmp/lm_live_check'
WORK = os.path.join(BASE, 'lauf-%d' % int(time.time()))
NAME = 'lmcheck'

LPR = """program %s;

{$mode objfpc}{$H+}

uses
  SysUtils;

function AddUp(a, b: Integer; const tag: string): Integer;
var
  sum: Integer;
  twice: Integer;
begin
  sum := a + b;
  twice := sum * 2;
  WriteLn('tag=', tag, ' sum=', sum, ' twice=', twice);
  Result := sum;
end;

var
  i: Integer;
  total: Integer;
  label1: string;
begin
  { Ein Programm, das vor dem Debugger fertig ist, gefaehrlich: der Debugger
     der IDE wartet dann auf ein Ereignis von einem Prozess, den es nicht mehr
     gibt, und der Hauptfaden der IDE haelt. Eine Sekunde Anlauf ist kein
     Selbstzweck, sondern der Grund, warum dieser Lauf nicht die IDE zerstoert. }
  Sleep(1200);
  total := 0;
  for i := 1 to 3 do
  begin
    label1 := ParamStr(1);
    total := total + AddUp(i, 10, label1);
  end;
  WriteLn('total=', total);
end.
"""

LPI = """<?xml version="1.0" encoding="UTF-8"?>
<CONFIG>
  <ProjectOptions>
    <Version Value="12"/>
    <PathDelim Value="/"/>
    <General>
      <Flags>
        <MainUnitHasCreateFormStatements Value="False"/>
        <MainUnitHasTitleStatement Value="False"/>
        <MainUnitHasScaledStatement Value="False"/>
      </Flags>
      <SessionStorage Value="InProjectDir"/>
      <Title Value="%s"/>
      <UseAppBundle Value="False"/>
      <ResourceType Value="res"/>
    </General>
    <BuildModes>
      <Item Name="Default" Default="True"/>
    </BuildModes>
    <PublishOptions>
      <Version Value="2"/>
    </PublishOptions>
    <RunParams>
      <FormatVersion Value="2"/>
      <Params Count="1">
        <Param No="1" Value="hello"/>
      </Params>
    </RunParams>
    <RequiredPackages Value="0"/>
    <Units>
      <Unit>
        <Filename Value="%s"/>
        <IsPartOfProject Value="True"/>
      </Unit>
    </Units>
  </ProjectOptions>
  <CompilerOptions>
    <Version Value="11"/>
    <Target>
      <Filename Value="%s"/>
    </Target>
    <SearchPaths>
      <UnitOutputDirectory Value="lib"/>
    </SearchPaths>
    <Parsing>
      <SyntaxOptions>
        <SyntaxMode Value="ObjFPC"/>
      </SyntaxOptions>
    </Parsing>
    <Linking>
      <Options>
        <Win32>
          <GraphicApplication Value="False"/>
        </Win32>
      </Options>
      <Debugging>
        <DebugInfoType Value="dsDwarf3"/>
        <UseLineInfoUnit Value="False"/>
      </Debugging>
    </Linking>
    <Other>
      <CustomOptions Value="-gl"/>
    </Other>
  </CompilerOptions>
</CONFIG>
"""


class Mcp:
    """Ein nackter MCP-Client: Sitzel holen, initialisieren, Werkzeuge rufen."""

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
        # Streamable HTTP kann auch als event-stream antworten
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
        # Eine Antwort darf nicht ueber die Frist des Laufs hinaus warten.
        if self.timeout > left_sec():
            self.timeout = left_sec()
        try:
            d = self._post({'jsonrpc': '2.0', 'id': self.n,
                            'method': 'tools/call',
                            'params': {'name': tool,
                                       'arguments': args or {}}})
        except (TimeoutError, OSError) as e:
            # Eine einzelne langsame Antwort darf den Lauf nicht zerstoeren:
            # abgebrochene Verbindungen kommen vor, wenn die IDE gerade baut.
            return None, 'antwort von %s fehlgeschlagen: %s' % (tool, e)
        finally:
            self.timeout = 40
        if d is None:
            return None, 'leere Antwort'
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
    """Eine textliche Absage der IDE ist kein Erfolg, auch wenn der Rahmen
    Fehler-frei aussieht: Werkzeuge ohne strukturierten Inhalt antworten als
    nackter Text, und der beginnt bei einer Absage mit 'refused'."""
    return isinstance(o, str) and o.lstrip().startswith('refused')


START = time.time()
# Keine Pruefung wartet ins Unendliche: die Frist kommt von aussen
# (LM_LIMIT_SEC, Standard 600 s) und sitzt zusaetzlich in jedem Warteluft.
LIMIT_SEC = float(os.environ.get('LM_LIMIT_SEC', '600'))


def left_sec():
    """Sekunden bis zur Frist dieses Laufs, niemals negativ."""
    return max(1.0, LIMIT_SEC - (time.time() - START))


def out_of_time():
    """True, sobald die Frist um ist - dann bricht jede Warteluft ab."""
    return (time.time() - START) > LIMIT_SEC


def accepted(o, err, want=None):
    if err:
        return False
    if refused(o):
        return False
    if want is not None:
        return want(o)
    return True


def clear_questions(m):
    """Eine Frage der IDE haelt alles auf, auch den Bau. Die Fenster-Werkzeuge
    zeigen sie als 'a question that waits for an answer' und schliessen sie;
    nach jedem Schluss muss neu geschaut werden, weil sich die Nummern der
    Fenster verschieben."""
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
        c, _ = m.call('ide_close_window', {'index': w['index'], 'confirm': True})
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
            print('%s  FEHLT %s  (%s)' % (stamp(), what, detail), flush=True)

    # eigene Altlaeufe wegraeumen (nur die, die dieses Skript hier angelegt hat)
    if not os.environ.get('LM_WORK_DIR'):
        for old in sorted(os.listdir(BASE)) if os.path.isdir(BASE) else []:
            if old.startswith('lauf-'):
                shutil.rmtree(os.path.join(BASE, old), ignore_errors=True)
    os.makedirs(WORK, exist_ok=True)
    with open(os.path.join(WORK, NAME + '.lpr'), 'w') as f:
        f.write(LPR % NAME)
    with open(os.path.join(WORK, NAME + '.lpi'), 'w') as f:
        f.write(LPI % (NAME, os.path.join(WORK, NAME + '.lpr'), NAME))
    lpi = os.path.join(WORK, NAME + '.lpi')
    lpr = os.path.join(WORK, NAME + '.lpr')
    # die Zeile, auf der das Programm stehen soll: die Zeile mit 'sum := a + b;'
    with open(lpr) as f:
        lines = f.read().splitlines()
    stopline = next(i + 1 for i, l in enumerate(lines) if 'sum := a + b' in l)

    m = Mcp(URL)
    try:
        m.start()
    except (urllib.error.URLError, OSError) as e:
        print('die IDE antwortet nicht auf %s: %s' % (URL, e))
        print('IDE starten und das Skript erneut laufen lassen')
        return 2

    # Die IDE kann aus der letzten Sitzung ein Projekt mit seinen Editoren
    # geoffnet haben. Dann melden ihre Editoren frisch geschriebene Dateien als
    # 'auf dem Datentraeger geaendert', und der Bau haelt an einer Frage fest,
    # die niemand beantworten kann. Also zuerst das Wegraeumen.
    o, err = m.call('close_project', {'discard_unsaved': True})
    check('ein Projekt aus der letzten Sitzung ist aus dem Weg',
          accepted(o, err) or 'no project' in str(o), str(o)[:160])

    print(stamp(), '== Projekt offnen und bauen (%s)' % URL)
    o, err = m.call('open_project',
                    {'filename': lpi, 'discard_unsaved': True})
    check('open_project oeffnet das Hilfsprojekt', accepted(o, err), (err or o or ''))
    o, err = m.call('project_info')
    check('project_info nennt das Hilfsprojekt',
          isinstance(o, dict) and o.get('name') == NAME,
          json.dumps(o)[:120] if o else (err or ''))
    # Der Bau laeuft in der IDE im Hintergrund: kurz warten, dann nachsehen.
    # Ein einzelner HTTP-Aufruf darf nicht Minuten horchen, sonst bricht die
    # Verbindung ab und der Lauf sieht aus wie ein Fehler im Werkzeug.
    o, err = m.call('build_project', {'build_all': True, 'wait_ms': 3000})
    built = o if isinstance(o, dict) else {}
    # Nach der Frist ist der Bau nicht etwa kaputt, aber der Lauf macht hier
    # keinen Sinn mehr: die Antworten der IDE koennen beim Bauen lange brauchen.
    end = time.time() + min(240.0, left_sec())
    while not (built.get('finished') and not built.get('running')):
        if time.time() > end:
            check('build_project kommt in vier Minuten zum Ende', False,
                  json.dumps(built)[:200])
            m.call('close_project')
            return 1
        o2, err2 = m.call('build_status')
        if isinstance(o2, dict):
            built = o2
            if built.get('modal_dialog'):
                got = clear_questions(m)
                print(stamp(), '  Frage der IDE beim Bau zugaengtlich '
                               'geschlossen:', got, flush=True)
        time.sleep(2)
    check('build_project baut ohne Fehler',
          bool(built.get('success')) and built.get('error_count') == 0,
          json.dumps(built)[:200])
    if not built.get('success'):
        o2, _ = m.call('build_messages', {'all': True})
        print('  Meldungen: %s' % json.dumps(o2)[:400])
        m.call('close_project')
        return 1

    print(stamp(), '== Debugger: anhalten, ansehen, weiter')
    o, err = m.call('debug_breakpoint',
                    {'action': 'set', 'filename': lpr, 'line': stopline})
    bpnote = (o if isinstance(o, str) else '') or ''
    check('debug_breakpoint setzt eine Zeile (%d)' % stopline, accepted(o, err),
          (err or o or ''))
    if bpnote:
        print(stamp(), '  Hinweis zum Haltepunkt: %s' % bpnote.replace('\n', ' '))
    o, err = m.call('debug_run')
    check('debug_run startet', accepted(o, err), (err or o or ''))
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
    check('debugger_state meldet einen Halt', state == 'paused',
          'letzter Zustand: %s (gesehen: %s)' % (state, ' '.join(seen[:12])))
    if state != 'paused':
        o, err = m.call('debugger_state')
        print('  Zustand im Detail: %s' % json.dumps(o)[:400])
        w, werr = m.call('ide_windows')
        if isinstance(w, dict):
            print('  Fenster der IDE: %s' % json.dumps(
                [(x.get('index'), x.get('title'))
                 for x in w.get('windows', [])])[:400])
            for x in w.get('windows', []):
                if 'beendet' in (x.get('title') or '').lower():
                    c, cerr = m.call('ide_close_window',
                                     {'index': x.get('index'), 'confirm': True})
                    print('  Fenster %s geschlossen: %s'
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
    print(stamp(), '  Rahmen nach %d Versuch(en): %s'
          % (versuch + 1, (str(names)[:80] if names else str(sagtext)[:80])))
    check('debugger_frames zeigt AddUp im obersten Rahmen',
          any('AddUp' in n for n in names),
          str(names)[:200] if names else str(sagtext)[:200])

    o, err = m.call('debugger_registers')
    regs = o.get('registers', []) if isinstance(o, dict) else []
    rnames = [str(r.get('name', '')).lower() for r in regs if isinstance(r, dict)]
    withvalue = [r for r in regs if isinstance(r, dict)
                 and str(r.get('value', '')).strip() != '']
    check('debugger_registers meldt echte Registerwerte',
          any(n in rnames for n in ('rsp', 'rip', 'rbp', 'esp', 'eip', 'ebp'))
          and len(withvalue) > 0,
          json.dumps(withvalue[:3])[:200] if withvalue else str(o)[:200])

    o, err = m.call('debugger_registers', {'stack_frame': 1})
    regs1 = o.get('registers', []) if isinstance(o, dict) else []
    w1 = [r for r in regs1 if isinstance(r, dict)
          and str(r.get('value', '')).strip() != '']
    note1 = str(o.get('note', '')) if isinstance(o, dict) else str(o)
    check('debugger_registers fuer Rahmen 1: Werte oder eine Begruendung',
          len(w1) > 0 or 'register' in note1.lower(),
          json.dumps(w1[:2])[:160] if w1 else note1[:160])
    print(stamp(), '  Rahmen 1 sagt:',
          json.dumps(w1[:2])[:150] if w1 else note1[:150], flush=True)

    o, err = m.call('debugger_registers', {'format': 'hex'})
    rh = [r for r in (o.get('registers', []) if isinstance(o, dict) else [])
          if isinstance(r, dict) and str(r.get('value', '')).strip() != '']
    check('debugger_registers im Hexformat: Wert, Formate und eigene Zahlenart',
          len(rh) > 0 and any('formats' in r for r in rh)
          and any('other_forms' in r for r in rh),
          json.dumps(rh[:2])[:200] if rh else str(o)[:160])
    print(stamp(), '  Hex sagt:', json.dumps(rh[:1])[:150], flush=True)

    o, err = m.call('debugger_locals')
    locals_ = o.get('answers', o.get('locals', o)) if isinstance(o, dict) else o
    vals = {}
    if isinstance(locals_, list):
        for it in locals_:
            if isinstance(it, dict) and 'name' in it and 'value' in it:
                vals[it['name']] = it['value']
    check('debugger_locals nennt sum mit einem Wert',
          'sum' in vals, json.dumps(locals_)[:200])

    o, err = m.call('debugger_evaluate', {'expression': 'a+b'})
    check('debugger_evaluate nimmt einen Ausdruck an', accepted(o, err),
          (err or o or ''))
    got = ''
    for _ in range(20):
        if out_of_time():
            break
        o, err = m.call('debugger_values')
        if isinstance(o, dict) and o.get('answers'):
            last = o['answers'][-1]
            if last.get('ok'):
                got = last.get('text', '')
                break
        time.sleep(0.5)
    check('debugger_values bringt 11 zurueck (a=1, b=10)', got == '11',
          'bekommen: %r' % got)

    o, err = m.call('debugger_set', {'expression': 'sum', 'value': '42'})
    check('debugger_set setzt sum auf 42', accepted(o, err), (err or o or ''))
    got2 = ''
    for _ in range(20):
        if out_of_time():
            break
        m.call('debugger_evaluate', {'expression': 'sum'})
        time.sleep(0.5)
        o, err = m.call('debugger_values')
        if isinstance(o, dict) and o.get('answers'):
            last = o['answers'][-1]
            if last.get('ok'):
                got2 = last.get('text', '')
                break
    check('debugger_evaluate bestaetigt die 42', got2 == '42',
          'bekommen: %r' % got2)

    o, err = m.call('debugger_threads')
    th = o.get('threads', []) if isinstance(o, dict) else []
    check('debugger_threads zeigt mindestens einen Thread', len(th) >= 1,
          json.dumps(o)[:160])

    o, err = m.call('debugger_events')
    ev = o.get('events', []) if isinstance(o, dict) else []
    check('debugger_events erzaehlt die Zustandswechsel', len(ev) >= 2,
          json.dumps(o)[:200])

    o, err = m.call('debug_run')
    check('debug_run laeuft weiter', accepted(o, err), (err or o or ''))
    time.sleep(1.5)
    o, err = m.call('debug_stop')
    check('debug_stop beendet die Sitzung', accepted(o, err), (err or o or ''))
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
    check('debugger_console meldt Text oder sagt, warum nicht',
          (str(ct).strip() != '') or ('console' in cn.lower()),
          json.dumps({'text': str(ct)[:60], 'note': cn[:90]})[:200])
    print(stamp(), '  Konsole sagt:',
          (str(ct)[:70] if str(ct).strip() else cn[:90]), flush=True)

    o, err = m.call('debugger_processes')
    procs = o.get('processes', []) if isinstance(o, dict) else []
    note = str(o.get('note', '')) if isinstance(o, dict) else ''
    check('debugger_processes nennt Programme auch ohne Sitzung (aus /proc)',
          len(procs) > 0 and 'operating system' in note,
          '%d Programme, Notiz: %s' % (len(procs), (note or str(o))[:120]))

    check('debugger_state ist wieder leer', st in ('none', 'stopped', 'idle'),
          'Zustand: %s' % st)

    print(stamp(), '== Gliederung und Fenster')
    o, err = m.call('code_outline', {'filename': lpr, 'max_items': 60})
    kinds = {}
    if isinstance(o, dict):
        for it in o.get('outline', []):
            kinds[it.get('kind', '?')] = kinds.get(it.get('kind', '?'), 0) + 1
    check('code_outline findet die Routine AddUp',
          accepted(o, err, lambda x: kinds.get('routine', 0) >= 1), json.dumps(kinds))
    check('code_outline findet den Kopf des Programms',
          kinds.get('unit', 0) >= 1, json.dumps(kinds))
    klasse = os.path.join(WORK, 'mitklasse.pas')
    with io.open(klasse, 'w', encoding='utf-8') as f:
        f.write('unit mitklasse;\n'
                '{$mode objfpc}{$H+}\n'
                'interface\n'
                'type\n'
                '  TProbe = class(TObject)\n'
                '  private\n'
                '    FBase: Integer;\n'
                '  public\n'
                '    constructor Create(aStart: Integer);\n'
                '    function Add(a: Integer): Integer;\n'
                '    property Base: Integer read FBase;\n'
                '  end;\n'
                'implementation\n'
                'constructor TProbe.Create(aStart: Integer);\n'
                'begin\n'
                '  FBase := aStart;\n'
                'end;\n'
                'function TProbe.Add(a: Integer): Integer;\n'
                'begin\n'
                '  Result := FBase + a;\n'
                'end;\n'
                'end.\n')
    o, err = m.call('code_outline', {'filename': klasse, 'max_items': 60})
    mem = [it for it in (o.get('outline', []) if isinstance(o, dict) else [])
           if it.get('kind') == 'member']
    details = {(it.get('name'), it.get('detail')) for it in mem}
    check('code_outline nennt die members einer Klasse mit Sichtbarkeit',
          accepted(o, err, lambda x: len(mem) >= 4
          and ('FBase', 'private field') in details
          and ('Add', 'public function') in details
          and ('Base', 'public property') in details), json.dumps(sorted(details))[:200])
    check('ein member nennt seine Klasse als Bereich',
          all(it.get('scope') == 'TProbe' for it in mem),
          json.dumps([it.get('scope') for it in mem])[:160])
    o, err = m.call('ide_windows')
    check('ide_windows nennt die Fenster der IDE',
          accepted(o, err, lambda x: isinstance(x, dict) and x.get('window_count', 0) > 0),
          json.dumps(o)[:160] if o else (err or ''))

    print(stamp(), '== aufraeumen')
    o, err = m.call('close_project')
    check('close_project schliesst das Hilfsprojekt', accepted(o, err),
          (err or o or ''))
    shutil.rmtree(WORK, ignore_errors=True)
    left = subprocess.run(['pgrep', '-a', NAME], capture_output=True,
                          text=True).stdout.strip()
    check('kein Programm des Hilflaufs laeuft noch', left == '', left)

    check('die Frist des Laufs reichte aus', not out_of_time(),
          'lauf dauerte %d s von %d s' % (time.time() - START, LIMIT_SEC))

    print('')
    if fails:
        print('FEHLER: %d Pruefungen nicht erfuellt: %s'
              % (len(fails), '; '.join(fails)))
        return 1
    print('OK: die Pruefungen gegen die laufende IDE sind erfuellt')
    return 0


if __name__ == '__main__':
    sys.exit(main())
