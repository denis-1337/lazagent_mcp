{ lazagent_mcp – lm.tools.fsread
  Die lesenden Datesystem-Werkzeuge: read_file, list_dir, search_files. Sie
  lesen, zaehlen und suchen, sie aendern nichts. Die Freigabe der Ordner
  sitzt nicht in dieser Einheit, sondern im Agent-Hang
  (src/core/lm.agentloop.pas:846); ein Werkzeug, das direkt aufgerufen wird,
  prueft sie selbst nicht. Eine zu grosse Ausgabe schneiden MAX_READ_BYTES
  und MAX_READ_LINES ab, und was nach Binary aussieht, lasst die Suche weg - sonst liefert sie Zeilen voller Steuerzeichen, die das
  Modell nicht lesen kann und die sein Kontextbudget bezahlen darf.
  Die Helfer dieser drei Werkzeuge stehen hier. Oeffentlich ist davon nur
  PathArg: die schreibende Haelfte in lm.tools.fs braucht denselben
  Pfad-Argument-Text und denselben Fehlertext.
  Ebene 2 (ohne IDE), headless testbar. }
unit lm.tools.fsread;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Math, strutils, masks, regexpr, fpjson, lazfileutils,
  baseunix, lm.tools, lm.jsonrpc, lm.procutil, lm.textcut;

const
  MAX_READ_BYTES = 200000;   { harte Obergrenze pro read }
  MAX_READ_LINES = 2000;

{ Das Pfad-Argument eines Werkzeugs: aus der Argumentmenge holen, die
  HOME-Kuerzung ausziehen, und ein leerer Pfad ist kein Pfad. Der Fehlertext
  traegt den Werkzeugnamen, damit das Modell sieht, welches Werkzeug gemeint
  ist. }
function PathArg(aArgs: TJSONObject; const aTool: string;
  out aErr: string): string;

type
  TReadFileTool = class(TLMTool)
  public
    constructor Create;
    function Execute(aArgs: TJSONObject; out aErr: string): string; override;
  end;

  TListDirTool = class(TLMTool)
  public
    constructor Create;
    function Execute(aArgs: TJSONObject; out aErr: string): string; override;
  end;

  TSearchFilesTool = class(TLMTool)
  public
    constructor Create;
    function Execute(aArgs: TJSONObject; out aErr: string): string; override;
  end;

implementation

{ Die Frage nach dem IDE-Puffer steht in lm.tools.fs (dasselbige Ebene, und
  write_file/edit_file fragen sie schon). Ein Zirkel ist das nicht: beide
  Einheiten binden einander erst hier, im Implementierungsteil. }
uses
  lm.tools.fs;

const
  MAX_HITS_PER_FILE = 5;
  { Die Zahl der Fundzeilen, die eine Suche zeigt: eine Grenze fuer das
    Ergebnis, keine Aussage ueber den Baum.  Was darunter faellt, meldet die
    Suche seit Runde 296 mit SearchStopNote (Sonde build/probe_r296_vorher.log
    Abschnitt A: 30 Dateien mit je 7 Fundzeilen, gezeigt 100 aus 20 Dateien,
    10 Dateien blieben ungeoeffnet, gemeldet nur "(stopped at 100 matches)"). }
  MAX_SHOWN_HITS = 100;
  { Platz, den sich die Fundstellen-Liste fuer ihre eigenen Fusszeilen
    zurueckhaelt: Abbruchmeldung, Kopie-Meldung, Gezaehlte-Dateien-Zeile. Die
    Liste endet vor der Zeichen-Grenze, damit diese Zeilen nicht in einem
    Schnitt des Agent-Hangs landen. }
  SEARCH_NOTES_RESERVE = 320;
  { Die Zahl der Dateien, die eine Suche oeffnet und liest.  Gemessen am echten
    Baum `/home/muckl/.hermes/hermes-agent/node_modules` mit 91 400 Dateien und
    einer Fundstelle nirgends: **25 074 ms und 20 300 kB mehr** groester Speicher,
    und die Meldung war dieselbe Zwei-Wort-Auskunft `no matches` wie bei einer
    einzigen Datei (build/probe_r306_vorher.log Fall D).  Mit einem Muster, das
    frueh fundig wird, schneidet die Suche bei 4775 geoeffneten Dateien ab und
    kostet 1299 ms (Fall E) - die Grenze der gezeigten Funde deckelt die Arbeit
    also **nur, wenn Funde kommen**.  }
  MAX_SEARCH_OPENS_DEFAULT = 4000;
  MIN_SEARCH_OPENS = 1;
  MAX_SEARCH_OPENS_LIMIT = 20000;
  { Die Zeit, die der Rundgang insgesamt brauchen darf.  Gemessen am ganzen
    Hausordner `/home/muckl` (1 655 798 Dateien, 1 875 544 Eintraege weil die
    Verweis-Ordner mitgangen werden) **234 462 ms** fuer eine Suche, die nichts
    findet - ohne eine Datei zu oeffnen (build/probe_r306_walk_vorher.log Fall I);
    der Ordner `/home/muckl/.cache` mit 170 687 Eintraegen kostet dafuer schon
    2465 ms (Fall H).  }
  SEARCH_TIME_MS_DEFAULT = 10000;
  MIN_SEARCH_TIME_MS = 200;
  MAX_SEARCH_TIME_MS = 60000;

function FileLooksBinary(const aPath: string): Boolean;
var
  probe: file;
  pb: array[0..511] of Byte;
  pn, k: Integer;
begin
  Result := False;
  AssignFile(probe, aPath);
  {$I-}
  Reset(probe, 1);
  if IOResult <> 0 then Exit;
  BlockRead(probe, pb, SizeOf(pb), pn);
  IOResult;
  {$I+}
  CloseFile(probe);
  for k := 0 to pn - 1 do
    if pb[k] = 0 then Exit(True);
end;

function EndsWithLC(const aText, aSuffix: string): Boolean;
begin
  Result := (Length(aText) >= Length(aSuffix)) and
    (CompareText(Copy(aText, Length(aText) - Length(aSuffix) + 1,
      Length(aSuffix)), aSuffix) = 0);
end;


function IsLazarusCopy(const aPath: string): Boolean;
var
  n: string;
begin
  n := LowerCase(aPath);
  Result := (Pos('/backup/', n) > 0) or EndsWithLC(n, '.bak') or
    EndsWithLC(n, '.lps');
end;

function SkippedNote(aCount: Integer): string;
begin
  if aCount = 1 then
    Result := '(1 file skipped: binary or unreadable)'
  else
    Result := '(' + IntToStr(aCount) + ' files skipped: binary or unreadable)';
end;

{ Dieselbe Zahl mit dem Wort fuer eine oder mehrere Dateien. }
function FilesNote(aCount: Integer): string;
begin
  if aCount = 1 then
    Result := '1 file'
  else
    Result := IntToStr(aCount) + ' files';
end;


function LimitNote(aBudget, aHits: Integer): string;
begin
  Result := '(stopped after ' + IntToStr(aHits) + ' matches: the result hit the '
    + 'character limit of ' + IntToStr(aBudget) + ' for one tool result; '
    + 'narrow the path or the fileGlob to see more)';
end;

{ Was eine Suche, die frueher endet, dem Modell schuldet: die Zahl der gezeigten
  Fundzeilen, die Zahl der Fundstellen, die sie in den geoeffneten Dateien
  gesehen hat, und die Zahl der Dateien, die sie nicht mehr geoeffnet hat.  Vor
  dieser Meldung stand bei einer begrenzten Suche nur "(stopped at 100 matches)":
  eine Zahl, die das Modell als "die Datei hat hundert Funde" lesen konnte, obgleich
  die Suche 210 Fundstellen gesehen hatte und zehn Dateien gar nicht geoeffnet
  hatte (build/probe_r296_vorher.log Abschnitt A).  Eine Werkzeug-Meldung muss die
  Zahl nennen, die das Modell nach ihr verwendet. }
function SearchStopNote(aShown, aFound, aSearched, aNotSearched: Integer): string;
begin
  Result := '(stopped: ' + IntToStr(aShown) + ' match lines shown, '
    + IntToStr(aFound) + ' found in ' + FilesNote(aSearched) + ' searched';
  if aNotSearched > 0 then
    Result := Result + ', ' + FilesNote(aNotSearched) + ' not opened';
  Result := Result + ': narrow the path or the fileGlob)';
end;

{ Ein Eintrag, der ein Verweis auf einen andern Ordner ist.  Der Rundgang von
  FindFirst meldet ihn als Ordner (Attrib 48, wie ein echter Ordner), erst
  fpLstat zeigt den Verweis (Sonde build/probe_r306_attr.pas).  Ohne diese
  Pruefung wird ein Ordner, der auf sich selbst zurickzeigt, bis zur laengsten
  Pfadlaenge des Betriebes betreten: die Antwort zeigte
  `/tmp/laz_r306_ring/ring/ring/ring/…/unter/datei.txt` und zahlte 41 Dateien in
  einem Baum mit **zwei** Dateien (build/probe_r306_ring_vorher.log).  Am Ordner
  `.cache` war der Unterschied in der Zahl der gangenen Eintraege 110 781 echte
  Dateien gegen 170 687 gangene (build/probe_r306_vorher.log,
  build/probe_r306_walk_vorher.log Fall H).  }
function IsSymlinkEntry(const aPath: string): Boolean;
var
  st: Stat;
begin
  Result := (fpLstat(aPath, st) = 0) and fpS_ISLNK(st.st_mode);
end;

{ Was eine Suche, die an ihrer Arbeit steht, dem Modell schuldet: welche Grenze
  zuerst kam, was sie gekostet hat und wie viele Dateien sie deshalb nicht
  angefasst hat.  Die Grenze der gezeigten Funde meldet SearchStopNote; diese
  Meldung gehoert daneben, weil sie von der **Arbeit** redet, nicht vom
  Ergebnis.  }
function SearchWorkNote(aOpens, aNotOpened, aLinkDirs: Integer;
  aSpentMs: QWord; aOpensUp, aTimeUp: Boolean; aTimeBudget: Integer): string;
begin
  Result := '';
  if aTimeUp then
    Result := '(search cut: the time limit of ' + IntToStr(aTimeBudget) +
      ' ms came first after ' + IntToStr(Int64(aSpentMs)) + ' ms, ' +
      FilesNote(aOpens) + ' opened, ' + FilesNote(aNotOpened) +
      ' not opened and the rest of the tree was not walked at all: narrow the ' +
      'path or raise timeBudgetMs)';
  if aOpensUp then
  begin
    if Result <> '' then
      Result := Result + LineEnding;
    Result := Result + '(search cut: ' + FilesNote(aOpens) +
      ' opened is the limit, ' + FilesNote(aNotOpened) +
      ' were not opened in ' + IntToStr(Int64(aSpentMs)) +
      ' ms: narrow the path or raise maxOpens)';
  end;
  if aLinkDirs > 0 then
  begin
    if Result <> '' then
      Result := Result + LineEnding;
    Result := Result + '(symlinked folders not entered: ' +
      IntToStr(aLinkDirs) + ' - this search does not follow them)';
  end;
end;

function RegExprMatch(re: TRegExpr; const aText: string): Boolean;
begin
  try
    Result := re.Exec(aText);
  except
    on ERegExpr do Result := False;
  end;
end;

function PathArg(aArgs: TJSONObject; const aTool: string;
  out aErr: string): string;
begin
  Result := ExpandUserHome(aArgs.Get('path', ''));
  if Trim(Result) = '' then
  begin
    aErr := aTool + ': path fehlt (ein leerer Pfad ist kein Pfad)';
    Result := '';
  end;
end;


{ ---- read_file --------------------------------------------------------- }

constructor TReadFileTool.Create;
begin
  inherited Create('read_file',
    'Read a text file. Returns content with LINE_NUM| prefix. ' +
    'Use offset/limit for large files; reading also stops at the character ' +
    'limit for one tool result and names the line to continue with.');
  Writing := False;  { liest nur - bei read_only in den Einstellungen erlaubt }
  SetLength(Spec, 4);
  Spec[0].Name := 'path'; Spec[0].Typ := ptPath; Spec[0].Required := True;
  Spec[0].Description := 'file path';
  Spec[1].Name := 'offset'; Spec[1].Typ := ptInteger; Spec[1].Required := False;
  Spec[1].Description := 'first line (1-based, default 1)';
  Spec[2].Name := 'limit'; Spec[2].Typ := ptInteger; Spec[2].Required := False;
  Spec[2].Description := 'max lines (default 2000)';
  Spec[3].Name := 'view'; Spec[3].Typ := ptString; Spec[3].Required := False;
  Spec[3].Description := '''disk'' (default) or ''buffer'': ''buffer'' reads the text '
    + 'the IDE editor holds — required for a source with no file on disk (a '
    + 'never-saved project), and honest for a file whose editor has unsaved '
    + 'changes';
end;

{ Zeilen eines Textes, den der Aufrufer schon hat — derselbe Zeilenaufbau mit
  'zeile|' wie die Platten-Lesung, dasselbe Zeichen- und Zeilenlimit. Fuer den
  IDE-Puffer einer Quelle ohne Plattendatei (es gibt keine Datei zu oeffnen) und
  fuer den Editor, der eigene ungespeicherte Aenderungen haelt. }
function ReadEditTextAsLines(const aText: string; aOffset, aLimit, aBudget: Integer;
  out aMore: Integer): string;
var
  lines: TStringList;
  i, lineNo: Integer;
  line: string;
begin
  Result := '';
  aMore := 0;
  lines := TStringList.Create;
  try
    lines.Text := aText;
    lineNo := 0;
    for i := 0 to lines.Count - 1 do
    begin
      lineNo := i + 1;
      if lineNo < aOffset then Continue;
      if lineNo >= aOffset + aLimit then begin Inc(aMore); Continue; end;
      line := lines[i];
      Result := Result + IntToStr(lineNo) + '|' + line + LineEnding;
      if (aBudget > 0) and (Length(Result) > aBudget) then
      begin
        Result := SafeCutText(Result, aBudget);
        aMore := -1;
        Break;
      end;
    end;
    if aMore > 0 then
      Result := Result + '... (' + IntToStr(aMore) + ' more lines, continue with offset='
        + IntToStr(aOffset + aLimit) + ')'
    else if aMore = -1 then
      Result := Result + '... (stopped early: the result hit the character limit, '
        + 'continue with offset=' + IntToStr(lineNo + 1) + ')';
    if Result = '' then
      if lines.Count = 0 then
        Result := '(the editor text is empty: it has no lines)'
      else if aOffset > lines.Count then
        Result := '(nothing to read: the editor text has ' + IntToStr(lines.Count) +
          ' lines and offset ' + IntToStr(aOffset) + ' is past the end)'
      else
        Result := '(no lines in this range: offset ' + IntToStr(aOffset) +
          ', limit ' + IntToStr(aLimit) + ')';
  finally
    lines.Free;
  end;
end;


function TReadFileTool.Execute(aArgs: TJSONObject; out aErr: string): string;
var
  path, why, btxt, view: string;
  offset, limit, lineNo: Integer;
  line: string;
  f: Text;
  more: Integer;
  budget: Integer;
  bonly, conflict: Boolean;
  q: TLMFSBufferConflict;
  bt: TLMFSBufferText;
  t2: string;
const
  MAX_LINE_CHARS = 4000;
  { Platz, den sich read_file fuer seine eigene Abbruchmeldung zurueckhaelt:
    endet die Datei an der Zeichen-Grenze eines Werkzeug-Ergebnisses, muss die
    Fortsetzungszeile stehen bleiben, statt in einem Schnitt des Agent-Hangs zu
    landen. }
  READ_NOTE_RESERVE = 320;
begin
  aErr := '';
  budget := ResultCharBudget;
  path := PathArg(aArgs, 'read_file', aErr);
  if path = '' then Exit('');
  offset := aArgs.Get('offset', 1);
  limit := aArgs.Get('limit', MAX_READ_LINES);
  if offset < 1 then offset := 1;
  if (limit < 1) or (limit > MAX_READ_LINES) then limit := MAX_READ_LINES;
  { Was die IDE fuer die Datei traegt: eine Quelle ohne Plattendatei hat nichts
    auf der Platte zu oeffnen, ihr Traeger ist der Editor. Und ein Editor mit
    eigenen ungespeicherten Aenderungen zeigt etwas anderes als die Platte - beides
    sagt das Werkzeug, statt zwei Wahrheiten zu verwischen. }
  conflict := False;
  why := ''; btxt := ''; bonly := False;
  q := BufferConflictQuery;
  if q <> nil then conflict := q(path, why, btxt, bonly);
  view := LowerCase(aArgs.Get('view', ''));
  if (view = 'buffer') or bonly then
  begin
    if btxt = '' then
    begin
      { view="buffer" will den Editor-Text, auch wenn er der Platte nichts
        voraus hat: die Konfliktfrage schweigt, wenn Editor und Platte einig
        sind. Also direkt nach dem Text fragen. }
      bt := BufferTextQuery;
      if bt <> nil then bt(path, t2);
      if t2 <> '' then
      begin
        btxt := t2;
        if why = '' then
          why := 'the caller asked for the editor text, and the editor holds it';
      end;
    end;
    if btxt = '' then
    begin
      if bonly then
        aErr := 'no file on disk and no editor text in the IDE for ' + path
      else
        aErr := 'the IDE holds no editor text for ' + path;
      Exit('');
    end;
    Result := ReadEditTextAsLines(btxt, offset, limit, budget, more);
    if bonly then
      Result := Result + LineEnding
        + '(from the IDE, not from the disk: ' + why + ')'
    else
      Result := Result + LineEnding + '(from the IDE editor, not from the disk: '
        + why + ')';
    Exit;
  end;
  if not FileExists(path) then
  begin
    aErr := 'file not found: ' + path;
    Exit('');
  end;
  { Binär-Check: dieselbe Regel wie ueberall in dieser Unit (NUL in den
    ersten 512 Bytes). Fuer eine nicht oeffnetbare Datei sagt spaeter der
    uebliche Oeffnungsfehler Bescheid. }
  if FileLooksBinary(path) then
  begin
    aErr := 'file appears to be binary (NUL byte found): ' + path;
    Exit('');
  end;
  { Streaming: liest nur den benoetigten Bereich, zaehlt Rest zeilenweise }
  AssignFile(f, path);
  {$I-}
  Reset(f);
  if IOResult <> 0 then
  begin
    aErr := 'read failed: cannot open ' + path;
    Exit('');
  end;
  try
    Result := '';
    lineNo := 0;
    more := 0;
    while not Eof(f) do
    begin
      ReadLn(f, line);
      Inc(lineNo);
      if lineNo < offset then Continue;
      if lineNo < offset + limit then
      begin
        if Length(line) > MAX_LINE_CHARS then
          { dasselbe wie bei der Fundzeile unten: die Schnittstelle endet auf
            dem Anfang einer UTF-8-Folge, nicht mitten in ihr (Sonde
            build/probe_r295a.log Abschnitt 1, Byte um die Grenze
            `61 61 61 61 61 C3 2E 2E 2E`) }
          line := KeepHeadText(line, MAX_LINE_CHARS) + '... (line truncated)';
        { Die Grenze fuer ein einzelnes Werkzeug-Ergebnis (max_tool_result_chars)
          wird vor der Ausfuehrung mitgeteilt: eine weitere Zeile passt nicht
          mehr hinein, also endet das Lesen hier, statt dass der Agent-Hang die
          Datei mitten durchschneidet. }
        if (budget > 0) and
           (Length(Result) + Length(line) + Length(IntToStr(lineNo)) + 3 +
            READ_NOTE_RESERVE > budget) then
        begin
          more := -2;
          Break;
        end;
        Result := Result + IntToStr(lineNo) + '|' + line + LineEnding;
        if Length(Result) > MAX_READ_BYTES then
        begin
          { Zeichenlimit: Rest der Datei nicht mehr lesen }
          more := -1;
          Break;
        end;
      end
      else
        Inc(more);
    end;
    { Inhalt erst kuerzen, dann den Hinweis anhaengen: sonst verschwindet
      der Fortsetzungshinweis hinter der Kuerzung und das Modell weiss nicht,
      dass es mit offset= weiterlesen muss. }
    if more > 0 then
      Result := SafeCutText(Result, MAX_READ_BYTES - 512) + '... (' + IntToStr(more) +
        ' more lines, continue with offset=' + IntToStr(offset + limit) + ')'
    else if more = -1 then
      Result := SafeCutText(Result, MAX_READ_BYTES - 512) +
        '... (output limit reached, continue with offset=' + IntToStr(lineNo + 1) + ')'
    else if more = -2 then
      { Die Datei war laenger als ein Werkzeug-Ergebnis tragen kann. Nicht der
        Hang schneidet, sondern das Lesen endet selbst - und nennt die Zeile,
        mit der das Modell weiterliest. }
      if Result = '' then
        Result := '(this line does not fit the character limit of ' + IntToStr(budget) +
          ' for one tool result; read a smaller range with offset and limit)'
      else
        Result := Result + '... (stopped at line ' + IntToStr(lineNo - 1) + ': the result '
          + 'hit the character limit of ' + IntToStr(budget) + ' for one tool result, '
          + 'continue with offset=' + IntToStr(lineNo) + ')';
    { Steht der Stand jenseits des Datei-Endes, gab es bisher null Zeichen und
      keinen Grund (Sonde build/probe_r295a.log Abschnitt 5), und ein Modell
      kann dann nur raten, ob die Datei leer ist, der Bereich falsch war oder
      das Werkzeug geschwiegen hat. }
    if (Result = '') and (more = 0) then
    begin
      if lineNo = 0 then
        Result := '(the file is empty: it has no lines)'
      else if offset > lineNo then
        Result := '(nothing to read: the file has ' + IntToStr(lineNo) +
          ' lines and offset ' + IntToStr(offset) + ' is past the end; '
          + 'read with a smaller offset)'
      else
        Result := '(no lines in this range: offset ' + IntToStr(offset) +
          ', limit ' + IntToStr(limit) + ')';
    end;
    { Die Platte ist gelesen, aber die IDE haelt anderen Text dazu: das muss hier
      stehen, sonst liest ein Agent eine Fassung, die in der IDE langst nicht mehr
      gilt. } 
    if conflict then
      Result := Result + LineEnding + '(note: the IDE editor for this file holds '
        + 'different, unsaved text (' + why + ') — read it with view="buffer")';
  finally
    CloseFile(f);
  end;
end;


{ ---- list_dir ---------------------------------------------------------- }

constructor TListDirTool.Create;
begin
  inherited Create('list_dir',
    'List a directory: one entry per line, dirs end with "/"');
  Writing := False;  { liest nur - bei read_only in den Einstellungen erlaubt }
  SetLength(Spec, 1);
  Spec[0].Name := 'path'; Spec[0].Typ := ptPath; Spec[0].Required := True;
  Spec[0].Description := 'directory to list';
end;

const
  LIST_NOTE_RESERVE = 320;  { Platz fuer die Meldung ueber den Schnitt }

function TListDirTool.Execute(aArgs: TJSONObject; out aErr: string): string;
var
  path: string;
  sr: TSearchRec;
  sl: TStringList;
  cap, used, shown, total, i: Integer;
begin
  aErr := '';
  path := PathArg(aArgs, 'list_dir', aErr);
  if path = '' then Exit('');
  if not DirectoryExists(path) then
  begin
    aErr := 'directory not found: ' + path;
    Exit('');
  end;
  sl := TStringList.Create;
  try
    if FindFirst(IncludeTrailingPathDelimiter(path) + '*', faAnyFile, sr) = 0 then
    repeat
      if (sr.Name = '.') or (sr.Name = '..') then Continue;
      if (sr.Attr and faDirectory) <> 0 then
        sl.Add(sr.Name + '/')
      else
        sl.Add(sr.Name);
    until FindNext(sr) <> 0;
    FindClose(sr);
    sl.Sort;
    { Ein Ordner mit tausend Eintraegen war bisher so lang, wie er lang war:
      die dem Werkzeug mitgeteilte Grenze (max_tool_result_chars) kannte diese
      Einheit nicht, und der Haeng schnitt stumm mitten in der Liste ab (Sonde
      build/probe_r295a.log Abschnitt 3: 3000 Eintraege = 42000 Byte bei
      mitgeteilten 600, ohne Meldung; nachher 416 Byte mit Meldung
      build/probe_r295a_nachher_final.log). }
    cap := MAX_READ_BYTES;
    if (ResultCharBudget > 0) and (ResultCharBudget < cap) then cap := ResultCharBudget;
    total := sl.Count;
    used := 0;
    shown := 0;
    while (shown < total) and
          (used + Length(sl[shown]) + 1 + LIST_NOTE_RESERVE <= cap) do
    begin
      Inc(used, Length(sl[shown]) + 1);
      Inc(shown);
    end;
    if shown < total then
    begin
      { vom Ende her loeschen: was bleiben soll, rueckt dabei nicht }
      for i := total - 1 downto shown do
        sl.Delete(i);
      Result := sl.Text + '(showed ' + IntToStr(shown) + ' of ' + IntToStr(total) +
        ' entries: the result hit the character limit of ' + IntToStr(cap) +
        ' for one tool result, ' + IntToStr(total - shown) +
        ' entries are not listed; narrow the path)';
    end
    else
      Result := sl.Text;
  finally
    sl.Free;
  end;
end;


{ ---- search_files ------------------------------------------------------ }

constructor TSearchFilesTool.Create;
begin
  inherited Create('search_files',
    'Search a regex in files under a directory (recursive). ' +
    'Returns file:line:match, max 100 shown hits and max 5 per file; ' +
    'binary files are skipped; Lazarus backup copies (backup folders, .bak, ' +
    '.lps) are searched last; a search that stops early (100 shown hits or the ' +
    'character limit for one tool result) reports the places it found and the ' +
    'files it did not open; it opens at most maxOpens files (default 4000) and ' +
    'walks at most timeBudgetMs milliseconds (default 10000), reports which of ' +
    'those limits cut it, and does not follow symlinked folders.');
  Writing := False;  { liest nur - bei read_only in den Einstellungen erlaubt }
  SetLength(Spec, 5);
  Spec[0].Name := 'path'; Spec[0].Typ := ptPath; Spec[0].Required := True;
  Spec[0].Description := 'directory to search';
  Spec[1].Name := 'pattern'; Spec[1].Typ := ptString; Spec[1].Required := True;
  Spec[1].Description := 'regex (case-insensitive)';
  Spec[2].Name := 'fileGlob'; Spec[2].Typ := ptString; Spec[2].Required := False;
  Spec[2].Description := 'file name filter, e.g. *.pas';
  Spec[3].Name := 'maxOpens'; Spec[3].Typ := ptInteger; Spec[3].Required := False;
  Spec[3].Description := 'how many files to open and read at most (1..20000, ' +
    'default 4000); the rest is counted and reported';
  Spec[4].Name := 'timeBudgetMs'; Spec[4].Typ := ptInteger;
  Spec[4].Required := False;
  Spec[4].Description := 'how long the walk may take in milliseconds ' +
    '(200..60000, default 10000); when it cuts, the answer says so';
end;


function TSearchFilesTool.Execute(aArgs: TJSONObject; out aErr: string): string;
var
  dir, pattern, glob: string;
  sl: TStringList;
  hits, skipped, searched, missed: Integer;
  found, notSearched, filesBeforeCopies: Integer;
  maxOpens, timeBudget: Integer;
  startedAt: QWord;
  opensUp, timeUp: Boolean;
  linkDirs: Integer;
  budget, used: Integer;
  OverLimit, CopiesSearched: Boolean;
  SawCopies: Boolean;
  re: TRegExpr;

  { Die Suche steht still, wenn die Zahl der gezeigten Funde oder das
    Zeichenbudget erreicht ist. Der Rundgang laeuft danach weiter, damit die
    Meldung am Ende die Dateien zaehlen kann, die nicht geoeffnet wurden. }
  function StoppedNow: Boolean;
  begin
    Result := (hits >= MAX_SHOWN_HITS) or OverLimit;
  end;

  { Eine Zeile darf nur ins Ergebnis, wenn sie samt der eigenen Fusszeilen noch
    ins Zeichenbudget passt. Ohne Grenze (0) passt alles wie bisher. }
  function Take(const aLine: string): Boolean;
  begin
    if (budget > 0) and
       (used + Length(aLine) + 1 + SEARCH_NOTES_RESERVE > budget) then
      Exit(False);
    Inc(used, Length(aLine) + 1);
    sl.Add(aLine);
    Result := True;
  end;

  { Erste Runde: alles ausser den Lazarus-Kopien. Zweite Runde: nur die
    Kopien, und nur solange noch Plaetze frei sind. }
  procedure Walk(const aDir: string; aCopiesNow: Boolean);
  var
    sr: TSearchRec;
    f, line: string;
    ls: TStringList;
    i, inFile, shown: Integer;
  begin
    { Eine abgelaufene Zeitgrenze beendet den Rundgang sofort: sie ist die
      einzige Grenze, die auch den Gang ueber die Ordner allein deckelt (gemessen
      234 462 ms am Hausordner ohne eine einzige Oeffnung). }
    if timeUp then Exit;
    { Kein vorzeitiger Ausstieg: der Rundgang zaehlt die Dateien, die nach dem
      Schnitt nicht mehr geoeffnet werden. Gelesen wird nur bis zum Schnitt. }
    if FindFirst(IncludeTrailingPathDelimiter(aDir) + '*', faAnyFile, sr) <> 0 then Exit;
    try
      repeat
        if (sr.Name = '.') or (sr.Name = '..') then Continue;
        if QWord(GetTickCount64 - startedAt) > QWord(timeBudget) then
        begin
          timeUp := True;
          Break;
        end;
        f := IncludeTrailingPathDelimiter(aDir) + sr.Name;
        if (sr.Attr and faDirectory) <> 0 then
        begin
          { Ein Verweis-Ordner wird nicht betreten: FindFirst meldet ihn als
            Ordner, und ein Kreis laeuft bis zur Betriebsgrenze des Pfades.
            Gezaehlt wird er nur in der ersten Runde, die zweite Runde sieht
            denselben Eintrag erneut. }
          if IsSymlinkEntry(f) then
          begin
            if not aCopiesNow then Inc(linkDirs);
            Continue;
          end;
          if aCopiesNow then
            Walk(f, True)
          else if CompareText(sr.Name, 'backup') = 0 then
            SawCopies := True
          else
            Walk(f, False);
        end
        else if (glob <> '') and not MatchesMask(sr.Name, glob) then
        begin
          { Die Datei nimmt das Muster nie an. Gezaehlt wird sie nur in der
            ersten Runde: die zweite Runde sieht dieselbe Datei ein zweites Mal. }
          if not aCopiesNow then Inc(missed);
        end
        else if (glob = '') or MatchesMask(sr.Name, glob) then
        begin
          { Kopie in der ersten Runde, echte Datei in der zweiten: hier nichts
            tun, die andere Runde holt sie. }
          if aCopiesNow <> IsLazarusCopy(f) then
          begin
            if not aCopiesNow then SawCopies := True;
            Continue;
          end;
          { Eine Binary-Datei trifft vielleicht, aber ihre Zeile ist
            Steuerzeichen-Muell: ueberspringen und als Zahl nachrichtlich
            nennen (dieselbe Regel wie read_file und edit_file). }
          if StoppedNow then
          begin
            { Die Datei kaeme vielleicht noch in Frage, aber die Suche hat
              ihren Schnitt schon hinter sich: gezaehlt, nicht geoeffnet.  Vor
              der Pruefung auf Steuerzeichen, damit das Nachzaehlen keine
              Datei offnet: am grossen Baum gemessen 15 ms vorher und 141 ms
              beim Oeffnen jeder Datei (build/probe_r296_vorher_timing.log und
              build/probe_r296_nachher.log Abschnitt E, 9416 Dateien in
              /usr/share/lazarus/4.8.0/components). }
            Inc(notSearched);
            Continue;
          end;
          { Die Zahl der Oeffnungen: eine Grenze der **Arbeit**, nicht des
            Ergebnisses. Der Rundgang zaehlt weiter, damit die Meldung sagen
            kann, wie viele Dateien deshalb nicht geoeffnet wurden. }
          if searched + skipped >= maxOpens then
          begin
            opensUp := True;
            Inc(notSearched);
            Continue;
          end;
          if FileLooksBinary(f) then
          begin
            Inc(skipped);
            Continue;
          end;
          ls := TStringList.Create;
          try
            try
              ls.LoadFromFile(f);
            except
              Inc(skipped); { unlesbar: auch ueberspringen und zaehlen }
              Continue;
            end;
            Inc(searched);
            inFile := 0;
            shown := 0;
            for i := 0 to ls.Count - 1 do
            begin
              line := ls[i];
              if RegExprMatch(re, line) then
              begin
                Inc(inFile);
                Inc(found);
                if (shown < MAX_HITS_PER_FILE) and (hits < MAX_SHOWN_HITS) then
                begin
                  if Take(f + ':' + IntToStr(i + 1) + ':' +
                       Trim(KeepHeadText(line, 200))) then
                  begin
                    Inc(shown);
                    Inc(hits);
                  end
                  else
                  begin
                    { Die Grenze ist erreicht: eine weitere Fundstelle passt nicht
                      mehr, also hoeren beide Runden ganz auf. }
                    OverLimit := True;
                    Break;
                  end;
                end;
              end;
            end;
            { Was nicht gezeigt wird, bleibt nachrichtlich sichtbar: das
              Modell weiss so, dass es enger suchen oder die Datei lesen soll. }
            if (inFile > shown) and not OverLimit then
              if not Take(f + ': ' + IntToStr(inFile) + ' matches in this file, ' +
                  IntToStr(shown) + ' shown') then
                OverLimit := True;
          finally
            ls.Free;
          end;
        end;
      until (FindNext(sr) <> 0);
    finally
      FindClose(sr);
    end;
  end;

begin
  aErr := '';
  dir := PathArg(aArgs, 'search_files', aErr);
  if dir = '' then Exit('');
  pattern := aArgs.Get('pattern', '');
  glob := aArgs.Get('fileGlob', '');
  { Die beiden Grenzen der Arbeit: eingebaut als Vorgaben, nach aussen klemmbar.
    Ohne sie konnte eine Suche am ganzen Baum 25 Sekunden und 20 MB brauchen und
    am Hausordner 234 Sekunden (build/probe_r306_vorher.log Fall D,
    build/probe_r306_walk_vorher.log Fall I).  }
  maxOpens := aArgs.Get('maxOpens', MAX_SEARCH_OPENS_DEFAULT);
  if maxOpens < MIN_SEARCH_OPENS then maxOpens := MIN_SEARCH_OPENS;
  if maxOpens > MAX_SEARCH_OPENS_LIMIT then maxOpens := MAX_SEARCH_OPENS_LIMIT;
  timeBudget := aArgs.Get('timeBudgetMs', SEARCH_TIME_MS_DEFAULT);
  if timeBudget < MIN_SEARCH_TIME_MS then timeBudget := MIN_SEARCH_TIME_MS;
  if timeBudget > MAX_SEARCH_TIME_MS then timeBudget := MAX_SEARCH_TIME_MS;
  if Trim(pattern) = '' then
  begin
    aErr := 'search_files: pattern fehlt';
    Exit('');
  end;
  if not DirectoryExists(dir) then
  begin
    aErr := 'directory not found: ' + dir;
    Exit('');
  end;
  { Regex einmal kompilieren: ungueltige Muster sauber als Fehler melden
    statt als ERegExpr aus dem Tool herauszuwerfen. }
  re := TRegExpr.Create(pattern);
  try
    re.ModifierI := True;
    try
      re.Compile;
    except
      on E: ERegExpr do
      begin
        aErr := 'invalid regex: ' + E.Message;
        Exit('');
      end;
    end;
    sl := TStringList.Create;
    hits := 0;
    skipped := 0;
    searched := 0;
    missed := 0;
    found := 0;
    notSearched := 0;
      linkDirs := 0;
      opensUp := False;
      timeUp := False;
      startedAt := GetTickCount64;
      used := 0;
    budget := ResultCharBudget;
    try
      SawCopies := False;
      OverLimit := False;
      CopiesSearched := False;
      Walk(dir, False);
      { Die zweite Runde holt die Kopien nur, wenn fuer die erste noch Plaetze
        frei waren. War das Zeichenbudget oder die Zahl der gezeigten Funde
        vorher zuende, sind die Kopien nie geoeffnet worden - gemeldet wird das
        nach der Zahl der geoeffneten Dateien, nicht nach der Vermutung. }
      filesBeforeCopies := searched;
      if not timeUp then Walk(dir, True);
      CopiesSearched := searched > filesBeforeCopies;
      if (hits = 0) and not OverLimit then
      begin
        { "no matches" allein ist zu wenig: am grossen echten Baum gemessen
          (19 693 Dateien, 22 Sekunden fuer eine Suche ohne Fundstelle, 0,2
          Sekunden mit einem DateiMuster) steht dieselbe Zwei-Wort-Meldung da
          wie bei der Suche in einer einzigen Datei. Die Zahl der gesuchten Dateien und der wegen des fileGlob nicht
          gesuchten sagt dem Modell, ob es weiter suchen oder enger suchen soll. }
        Result := 'no matches';
        if searched > 0 then
          Result := Result + ': ' + FilesNote(searched) + ' searched';
        if (glob <> '') and (missed > 0) then
        begin
          if searched > 0 then
            Result := Result + ', '
          else
            Result := Result + ': ';
          Result := Result + FilesNote(missed) + ' did not match the fileGlob';
        end;
        if skipped > 0 then
          Result := Result + ' ' + SkippedNote(skipped);
      end
      else
      begin
        Result := sl.Text;
        if OverLimit then
        begin
          Result := Result + LineEnding + LimitNote(budget, hits);
          Result := Result + LineEnding +
            SearchStopNote(hits, found, searched, notSearched);
          { Die Kopie-Meldung erzaehlt, was mit den Kopien geschehen ist: die
            zweite Runde lief schon, oder das Zeichenbudget kam ihr zuvor. }
          if CopiesSearched then
            Result := Result + LineEnding +
              '(copies in backup folders and .bak/.lps files searched last)'
          else if SawCopies then
            Result := Result + LineEnding +
              '(backup folders, .bak and .lps files were not searched: the '
              + 'character limit came first)';
        end
        else
        begin
          if hits >= MAX_SHOWN_HITS then
          begin
            Result := Result + LineEnding +
              SearchStopNote(hits, found, searched, notSearched);
            { Die Meldung ueber die Kopien muss zum Stand passen: hat die Grenze
              der gezeigten Funde die zweite Runde aufgehalten, waren die Kopien
              nie an der Reihe, und "searched last" duerfte nicht dastehen. }
            if CopiesSearched then
              Result := Result + LineEnding +
                '(copies in backup folders and .bak/.lps files searched last)'
            else if SawCopies then
              Result := Result + LineEnding +
                '(backup folders, .bak and .lps files were not searched: the '
                + 'limit of 100 shown hits came first)';
          end;
        end;
        if skipped > 0 then
          Result := Result + LineEnding + SkippedNote(skipped);
      end;
      { Was an der Arbeit genagt hat, steht am Ende: welche Grenze zuerst kam,
        was sie gekostet hat, und was der Rundgang deshalb nicht angefasst hat. }
      if opensUp or timeUp or (linkDirs > 0) then
        Result := Result + LineEnding +
          SearchWorkNote(searched, notSearched, linkDirs,
            GetTickCount64 - startedAt, opensUp, timeUp, timeBudget);
    finally
      sl.Free;
    end;
  finally
    re.Free;
  end;
end;

end.
