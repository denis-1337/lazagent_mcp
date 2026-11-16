{ lazagent_mcp – lm.tools.fs
  Datesystem-Tools: read_file, write_file, edit_file (old/new, eindeutig),
  list_dir, search_files. Pfade werden gegen Config-FSRoots geprüft
  (Policy), hier zusätzlich: Pfadnormalisierung + Größenlimits.
  based on pi tools (read/edit/write, MIT) — eigene Pascal-Implementierung.
  Ebene 2 (ohne IDE), headless testbar. }
unit lm.tools.fs;

{$mode objfpc}{$H+}

interface

uses
  lm.textcut, Classes, SysUtils, Math, strutils, masks, regexpr, fpjson,
  lazfileutils, lm.tools, lm.jsonrpc, lm.procutil;

type
  { Schreib-Uebernahme: die IDE setzt diese Funktion, sobald sie das Paket
    laedt. write_file und edit_file fragen sie vor ihrem eigenen Schreiben
    an. Hat die IDE fuer die Datei einen offenen Editor, schreibt sie durch
    den Editor-Puffer und speichert selbst; dann sieht die IDE die Aenderung
    nicht als fremd auf der Platte und fragt nicht nach "Datei neu laden?".
    True = die IDE hat den Text in ihren offenen Editor genommen und dabei
    NICHTS gespeichert: der Editor steht auf geaendert, die Plattendatei bleibt
    wie sie ist, und im Editor laesst es sich rueckgaengig machen.
    False = das Werkzeug schreibt wie bisher selbst auf die Platte. }
  TLMFSExternalWriter = function (const aFileName: string;
    const aNewText: string): Boolean;

  { Nach einem eigenen Platten-Schreibvorgang meldet sich das Werkzeug hier.
    Die IDE haelt dann ihren Code-Puffer fuer die Datei frisch; sonst gilt ihr
    die Datei als fremd auf der Platte geaendert, und sie fragt vor dem
    naechsten Bauen modal nach, ob neu geladen werden soll. }
  TLMFSAfterDiskWrite = procedure (const aFileName: string);

  { Vor jedem Lesen und Schreiben fragt das Werkzeug die IDE nach dem Stand
    ihres Puffers. True heisst: die IDE traegt anderen Text als die Platte.
      aWhy        - was die IDE traegt (englisch, fuer die Antwort an das Modell)
      aBufferText - der Text, den die IDE traegt
      aBufferOnly - es gibt keine Plattendatei; die Quelle lebt nur im Editor
                    (ein nie gespeichertes Projekt, eine nie gespeicherte
                    Einheit, eine nach dem Oeffnen geloeschte Datei)
    False = IDE und Platte sind einig, oder die IDE kennt die Datei nicht.
    Ohne diese Frage ueberschriebe write_file die ungespeicherte Arbeit des
    Nutzers in seinem Editor, und edit_file suchte oldText in der Plattenfassung
    einer Datei, deren Editor laengst anderen Text haelt. }
  TLMFSBufferConflict = function (const aFileName: string; out aWhy: string;
    out aBufferText: string; out aBufferOnly: Boolean): Boolean;

  { Zweite Frage an die IDE: den Text, den sie fuer eine Datei traegt - auch
    dann, wenn er der Platte nichts voraus hat. read_file mit view="buffer" und
    edit_file mit base="buffer" wollen den Editor-Text, egal ob er gespeichert
    ist; die Konfliktfrage allein liefert ihn nur, wenn er von der Platte
    abweicht. True = die IDE kennt die Datei (Editor oder CodeTools-Puffer) und
    aText traegt ihren Text. }
  TLMFSBufferText = function (const aFileName: string; out aText: string): Boolean;

procedure SetExternalWriter(aWriter: TLMFSExternalWriter);
function ExternalWriter: TLMFSExternalWriter;

procedure SetAfterDiskWriteHook(aHook: TLMFSAfterDiskWrite);
function AfterDiskWriteHook: TLMFSAfterDiskWrite;

procedure SetBufferConflictQuery(aQuery: TLMFSBufferConflict);
function BufferConflictQuery: TLMFSBufferConflict;

procedure SetBufferTextQuery(aQuery: TLMFSBufferText);
function BufferTextQuery: TLMFSBufferText;

type

  TWriteFileTool = class(TLMTool)
  public
    constructor Create;
    function Execute(aArgs: TJSONObject; out aErr: string): string; override;
  end;

  TEditFileTool = class(TLMTool)
  public
    constructor Create;
    function Execute(aArgs: TJSONObject; out aErr: string): string; override;
  end;



{ Alle Datei-Werkzeuge registrieren (read_file, write_file, edit_file,
  list_dir, search_files). }
procedure RegisterFileTools(reg: TLMToolRegistry);
implementation

uses
  lm.tools.fsread;

{ Sieht eine Datei nach Binary: ein NUL-Byte in den ersten 512 Bytes.
  read_file und edit_file lehnen solche Dateien ab, und search_files
  ueberspringt sie - sonst liefert die Suche Zeilen voller Steuerzeichen,
  die das Modell nicht lesen kann und die sein Kontextbudget bezahlen darf.
  Laesst sich die Datei nicht oeffnen, gilt sie nicht als Binary: die
  aufrufende Stelle meldet den Oeffnungsfehler. }

{ Lazarus legt von selbst Kopien an: der backup-Ordner neben der Quelle, dazu
  .bak-Reste und der Editor-Zustand .lps. Dieselbe Zeile steht dort ein zweites
  Mal. Mitzuchen bleibt richtig - manchmal ist die Kopie das einzige Vorkommen -,
  aber sie kommen zuletzt: sonst fuellen Kopien die hundert Plaetze und die
  echte Datei faellt ganz unter den Schnitt. An einer echten Sitzung gemessen:
  230 Treffer in 149 Dateien, davon 77 echte; in Geh-Reihenfolge waren nur 40
  echte zu sehen, weil 60 Plaetze von Kopien besetzt waren. }

{ Eine Datei mit hundert Treffern darf die hundert Plaetze nicht allein
  fuellen: was darueber liegt, meldet sie nur noch als Zahl. }

{ Dieselbe Zahl in der richtigen Einzahl/Mehrzahl, damit der Hinweis nicht
  grammatikalisch zwischen zwei Sprachen haengt. }

{ Das Zeichenbudget ist erreicht, bevor alle Fundstellen dastehen. Die Meldung
  nennt beide Zahlen, damit das Modell weiss, dass es enger suchen kann, statt
  zu glauben, es haette alles gesehen. }


{ Regex-Helfer (regexpr-Unit ist FPC-Builtin). Compile-Fehler einer vom
  LLM gelieferten Regex wird als 'kein Treffer' behandelt; die Aufrufstelle
  prueft die Regex einmal vorab und meldet sie als Fehler. }

{ Datei-Inhalt byte-genau lesen und schreiben. edit_file und write_file
  arbeiten auf den rohen Bytes: Zeilenenden und das fehlende Newline am
  Dateiende bleiben erhalten, eine Datei wird nicht umgeschrieben. }
function ReadFileBytes(const aPath: string; out aText: string): Boolean;
var
  s: TFileStream;
begin
  Result := False;
  aText := '';
  try
    s := TFileStream.Create(aPath, fmOpenRead or fmShareDenyNone);
    try
      SetLength(aText, s.Size);
      if s.Size > 0 then
        s.ReadBuffer(aText[1], s.Size);
      Result := True;
    finally s.Free; end;
  except
    aText := '';
    Result := False;
  end;
end;

{ Der Inhalt einer Datei fuer die Aenderungs-Meldung. Eine unlesbare, binare
  oder zu grosse Datei meldet nichts: die Oberflaeche zeigt dann keinen Diff,
  statt halbe Inhalte zu zeigen. }
function EditReportText(const aPath: string; out aText: string): Boolean;
var
  s: TFileStream;
  n: Int64;
begin
  Result := False;
  aText := '';
  try
    s := TFileStream.Create(aPath, fmOpenRead or fmShareDenyNone);
    try
      n := s.Size;
      if (n >= 0) and (n <= EDIT_REPORT_MAX) then
        begin
          SetLength(aText, n);
          if n > 0 then
            s.ReadBuffer(aText[1], n);
          if Pos(#0, aText) = 0 then
            Result := True
          else
            aText := '';
        end;
    finally
      s.Free;
    end;
  except
    aText := '';
    Result := False;
  end;
end;

function WriteFileBytes(const aPath, aText: string): Boolean;
var
  s: TFileStream;
begin
  Result := False;
  try
    s := TFileStream.Create(aPath, fmCreate);
    try
      if aText <> '' then
        s.WriteBuffer(aText[1], Length(aText));
      Result := True;
    finally s.Free; end;
  except
    Result := False;
  end;
end;

{ Das Pfad-Argument, so wie das Modell es gemeint hat. Die Argument-Pruefung
  der Registry prueft Typ und Vorhandensein, nicht den Inhalt: path:'' kommt
  durch. Mit leerem Pfad meldet read_file 'file not found: ' (ohne Pfad), und
  write_file wirft 'Cannot create empty directory' - beides hilft dem Modell
  nicht weiter. }


procedure RegisterFileTools(reg: TLMToolRegistry);
begin
  reg.Add(TReadFileTool.Create);
  reg.Add(TWriteFileTool.Create);
  reg.Add(TEditFileTool.Create);
  reg.Add(TListDirTool.Create);
  reg.Add(TSearchFilesTool.Create);
end;

var
  FExternalWriter: TLMFSExternalWriter = nil;
  FAfterDiskWrite: TLMFSAfterDiskWrite = nil;
  FBufferConflict: TLMFSBufferConflict = nil;
  FBufferText: TLMFSBufferText = nil;

procedure SetExternalWriter(aWriter: TLMFSExternalWriter);
begin
  FExternalWriter := aWriter;
end;

function ExternalWriter: TLMFSExternalWriter;
begin
  Result := FExternalWriter;
end;

procedure SetAfterDiskWriteHook(aHook: TLMFSAfterDiskWrite);
begin
  FAfterDiskWrite := aHook;
end;

function AfterDiskWriteHook: TLMFSAfterDiskWrite;
begin
  Result := FAfterDiskWrite;
end;

procedure SetBufferConflictQuery(aQuery: TLMFSBufferConflict);
begin
  FBufferConflict := aQuery;
end;

function BufferConflictQuery: TLMFSBufferConflict;
begin
  Result := FBufferConflict;
end;

procedure SetBufferTextQuery(aQuery: TLMFSBufferText);
begin
  FBufferText := aQuery;
end;

function BufferTextQuery: TLMFSBufferText;
begin
  Result := FBufferText;
end;

{ Ein Platten-Schreibvorgang des Werkzeugs ist fertig. Die IDE fuehrt hier den
  Code-Puffer nach, den sie fuer die Datei liegen hat. }
procedure NoteDiskWrite(const aFileName: string);
var
  h: TLMFSAfterDiskWrite;
begin
  h := FAfterDiskWrite;
  if h <> nil then
    h(aFileName);
end;

{ ---- write_file -------------------------------------------------------- }

constructor TWriteFileTool.Create;
begin
  inherited Create('write_file',
    'Create or overwrite a text file with the given content.');
  SetLength(Spec, 3);
  Spec[0].Name := 'path'; Spec[0].Typ := ptWritePath; Spec[0].Required := True;
  Spec[0].Description := 'file path; missing parent directories are created';
  Spec[1].Name := 'content'; Spec[1].Typ := ptString; Spec[1].Required := True;
  Spec[1].Description := 'complete new content, it replaces the whole file';
  Spec[2].Name := 'force'; Spec[2].Typ := ptBoolean; Spec[2].Required := False;
  Spec[2].Description := 'required true when the IDE editor for this file holds '
    + 'its own unsaved changes (or the file has no copy on disk at all): those '
    + 'changes would be replaced and saved';
end;

function TWriteFileTool.Execute(aArgs: TJSONObject; out aErr: string): string;
var
  path, content, alt, why, btxt: string;
  existed, altOK, bonly, conflict, throughEditor: Boolean;
  w: TLMFSExternalWriter;
  q: TLMFSBufferConflict;
begin
  aErr := '';
  path := PathArg(aArgs, 'write_file', aErr);
  if path = '' then Exit('');
  content := aArgs.Get('content', '');
  { Was die IDE fuer die Datei traegt, geht der Platte vor: ohne diese Frage
    schriebe das Werkzeug ueber die ungespeicherte Arbeit hinweg, die der Nutzer
    gerade in seinem Editor hat, und ein nie gespeichertes Projekt bekaeme eine
    Plattendatei, die seinem Editor-Wort widerspricht. }
  conflict := False;
  why := ''; btxt := ''; bonly := False;
  q := BufferConflictQuery;
  if q <> nil then conflict := q(path, why, btxt, bonly);
  if conflict and not aArgs.Get('force', False) then
  begin
    aErr := 'refused: ' + path + ' - ' + why + '. write_file replaces that text '
      + 'with the content you send, and the IDE saves it: the unsaved work in '
      + 'the editor would be gone. Pass force=true to go ahead, or settle the '
      + 'editor first (save_all, or editor_revert to throw its changes away).';
    Exit('');
  end;
  existed := FileExists(path);
  { Der alte Inhalt kommt in die Aenderungs-Meldung (Diff fuer die
    Oberflaeche), wenn er sich dafuer eignet. }
  alt := '';
  altOK := True;
  if existed then
    altOK := EditReportText(path, alt);
  ForceDirectories(ExtractFileDir(path));
  { Bytes direkt schreiben: TStringList.Text wuerde Zeilenenden auf das
    Plattform-Format normalisieren und das trailing Newline aendern ->
    ganze Datei 'geaendert' statt exakt wie vom Agenten gesendet. }
  w := ExternalWriter;
  throughEditor := (w <> nil) and w(path, content);
  if throughEditor then
  begin
    { die IDE hat den Text in ihren offenen Editor genommen, ohne zu speichern }
  end
  else if not WriteFileBytes(path, content) then
  begin
    aErr := 'write failed: cannot write ' + path;
    Exit('');
  end
  else
    { eigenes Platten-Schreiben: die IDE soll ihren Puffer nachladen }
    NoteDiskWrite(path);
  if altOK and (Length(content) <= EDIT_REPORT_MAX) and (Pos(#0, content) = 0) then
    NoteEdit(path, alt, content);
  if existed then
    Result := 'overwrote ' + path
  else
    Result := 'created ' + path;
  if bonly then
    Result := Result + ' (the source has no file on disk: the text now stands '
      + 'in the IDE editor, which counts it as a change. Nothing was written to '
      + 'the disk and nothing was saved.)'
  else if throughEditor then
    Result := Result + ' (the change is in the open IDE editor and counts as '
      + 'unsaved there: the file on the disk is still the old one, so a build '
      + 'sees the old text until save_file is called. Ctrl+Z in the IDE takes '
      + 'it back.)';
end;

{ ---- edit_file --------------------------------------------------------- }

constructor TEditFileTool.Create;
begin
  inherited Create('edit_file',
    'Replace exact text in a file. oldText must occur exactly once. ' +
    'Keep oldText minimal but unique.');
  SetLength(Spec, 4);
  Spec[0].Name := 'path'; Spec[0].Typ := ptWritePath; Spec[0].Required := True;
  Spec[0].Description := 'file path';
  Spec[1].Name := 'oldText'; Spec[1].Typ := ptString; Spec[1].Required := True;
  Spec[1].Description := 'exact text to replace (must be unique)';
  Spec[2].Name := 'newText'; Spec[2].Typ := ptString; Spec[2].Required := True;
  Spec[2].Description := 'text that replaces oldText';
  Spec[3].Name := 'base'; Spec[3].Typ := ptString; Spec[3].Required := False;
  Spec[3].Description := '''disk'' (default) or ''buffer'': which text to search '
    + 'when the IDE editor holds unsaved changes for this file; ''buffer'' edits '
    + 'what the editor shows, ''disk'' edits the file on the disk';
end;

function TEditFileTool.Execute(aArgs: TJSONObject; out aErr: string): string;
var
  path, oldT, newT, content, vor, why, btxt, base: string;
  count, p: Integer;
  hadCRLF: Boolean;
  bonly, conflict, throughEditor: Boolean;
  usedBuffer: Boolean;
  w: TLMFSExternalWriter;
  q: TLMFSBufferConflict;
  bt: TLMFSBufferText;
  t2: string;
begin
  aErr := '';
  path := PathArg(aArgs, 'edit_file', aErr);
  if path = '' then Exit('');
  oldT := aArgs.Get('oldText', '');
  newT := aArgs.Get('newText', '');
  base := LowerCase(aArgs.Get('base', ''));
  if oldT = '' then
  begin
    aErr := 'oldText must not be empty';
    Exit('');
  end;
  { Eine Quelle ohne Plattendatei existiert nur im IDE-Editor. Sie ist nicht
    'not found', sondern da - der Editor ist ihr Traeger, und edit_file arbeitet
    auf seinem Text. } 
  conflict := False;
  why := ''; btxt := ''; bonly := False; usedBuffer := False;
  q := BufferConflictQuery;
  if q <> nil then conflict := q(path, why, btxt, bonly);
  if base = 'buffer' then
  begin
    { Ein gespeicherter Editor haelt denselben Text wie die Platte: die
      Konfliktfrage schweigt dann, aber base="buffer" will trotzdem seine
      Fassung. Also direkt nach dem Text fragen. }
    bt := BufferTextQuery;
    if (bt <> nil) and bt(path, t2) and (t2 <> '') then
    begin
      btxt := t2;
      if why = '' then why := 'the IDE editor holds this text';
    end;
  end;
  if (not FileExists(path)) and not conflict then
  begin
    aErr := 'file not found: ' + path;
    Exit('');
  end;
  if bonly then
  begin
    usedBuffer := True;
    content := btxt;
  end
  else if not FileExists(path) then
  begin
    aErr := 'file not found: ' + path;
    Exit('');
  end
  else if conflict and (base = '') then
  begin
    { Hier entscheidet der Aufrufer, nicht das Werkzeug: Platte und IDE tragen
      verschiedenen Text, und jede Bearbeitung schreibt eine der beiden Fassungen
      fest. Ohne die Aussage, welche gemeint ist, waere jede Wahl ein Verlust. } 
    aErr := 'refused: ' + path + ' - ' + why + '. Say which text to edit: '
      + 'base="buffer" edits what the IDE editor shows (its unsaved changes stay '
      + 'and are saved), base="disk" edits the file on the disk and writes it '
      + 'through the IDE editor, which replaces those unsaved changes.';
    Exit('');
  end
  else if base = 'buffer' then
  begin
    if btxt = '' then
    begin
      aErr := 'the IDE holds no editor text for ' + path + ' - pass base="disk" '
        + 'to edit the file on the disk';
      Exit('');
    end;
    content := btxt;
    usedBuffer := True;
  end
  else if not ReadFileBytes(path, content) then
  begin
    aErr := 'read failed: cannot open ' + path;
    Exit('');
  end;
  vor := content;   { Rohtext vor der Zeilenenden-Normalisierung }
  { edit_file arbeitet auf den rohen Bytes. Ueber TStringList wuerde die ganze
    Datei umgeschrieben: CRLF wurde zu LF, und eine Datei ohne Newline am Ende
    bekam eines. Ein kleiner Edit zeigte dann einen Diff ueber alle Zeilen. }
  if Pos(#0, content) > 0 then
  begin
    aErr := 'file appears to be binary (NUL byte found): ' + path;
    Exit('');
  end;
  hadCRLF := Pos(#13#10, content) > 0;
  if hadCRLF then
    content := StringReplace(content, #13#10, #10, [rfReplaceAll]);
  count := 0;
  p := 1;
  while True do
  begin
    p := PosEx(oldT, content, p);
    if p = 0 then Break;
    Inc(count);
    Inc(p, Length(oldT));
  end;
  if count = 0 then
  begin
    if usedBuffer then
      aErr := 'oldText not found in the IDE editor text for ' + path + ' (' + why
        + '): pass base="disk" to search the file on the disk instead'
    else if conflict and FileExists(path) then
      aErr := 'oldText not found in ' + path + ' - the IDE editor holds other '
        + 'text (' + why + '), so this searched the disk copy: pass base="buffer" '
        + 'to edit what the editor shows'
    else
      aErr := 'oldText not found in ' + path;
    Exit('');
  end;
  if count > 1 then
  begin
    aErr := 'oldText occurs ' + IntToStr(count) +
      ' times; make it unique';
    Exit('');
  end;
  content := StringReplace(content, oldT, newT, []);
  if hadCRLF then
    content := StringReplace(content, #10, #13#10, [rfReplaceAll]);
  w := ExternalWriter;
  throughEditor := (w <> nil) and w(path, content);
  if throughEditor then
  begin
    { die IDE hat den Text in ihren offenen Editor genommen, ohne zu speichern }
  end
  else if not WriteFileBytes(path, content) then
  begin
    aErr := 'write failed: cannot write ' + path;
    Exit('');
  end
  else
    NoteDiskWrite(path);
  if (Length(vor) <= EDIT_REPORT_MAX) and (Length(content) <= EDIT_REPORT_MAX) then
    NoteEdit(path, vor, content);
  Result := 'edited ' + path;
  if bonly then
  begin
    Result := Result + ' (the source has no file on disk: the edit was applied '
      + 'to the IDE editor text, which counts it as a change. Nothing was '
      + 'written to the disk and nothing was saved.)';
    if base = 'disk' then
      Result := Result + ' - base="disk" is not possible here, there is no '
        + 'file on the disk to edit';
  end
  else if usedBuffer then
    Result := Result + ' (applied to the IDE editor text, not to the disk copy: '
      + why + ')'
  else if throughEditor then
    Result := Result + ' (the change is in the open IDE editor and counts as '
      + 'unsaved there: the file on the disk is still the old one, so a build '
      + 'sees the old text until save_file is called. Ctrl+Z in the IDE takes '
      + 'it back.)';
end;


end.
