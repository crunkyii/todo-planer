import 'dart:convert';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:todo_liste/data/local_db.dart';
import 'package:todo_liste/data/models.dart';
import 'package:todo_liste/data/store.dart';
import 'package:todo_liste/services/export.dart';
import 'package:todo_liste/util/dates.dart';
import 'package:todo_liste/util/fmt.dart';

import 'harness.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late Store store;
  final l = l10n('de');
  final f = Fmt(l);

  setUpAll(() async {
    await initializeDateFormatting();
    clock = () => DateTime(2026, 11, 18, 10, 30);
  });
  tearDownAll(() => clock = DateTime.now);

  setUp(() async {
    store = Store(LocalDb(NativeDatabase.memory()));
    await store.load();
    store.ensureDefaultCategories([(name: 'Termin', color: '#3D9BE9', offset: 0)]);
    final cat = store.categories.first.id;
    store.addTask(
      title: "Max Mustermann's Geburtstag",
      categoryId: cat,
      dueDate: DateTime(2026, 12, 3),
      dueTime: 8 * 60,
      subs: [(title: 'Geschenk', done: true), (title: 'Karte', done: false)],
      notes: 'Lieblingsfarbe: grün',
    );
    final done = store.addTask(title: 'Einkaufen; Milch', categoryId: cat, dueDate: today(), dueTime: null, subs: []);
    store.toggleTask(done);
    store.addTask(title: '=SUMME(A1)', categoryId: cat, dueDate: today(), dueTime: null, subs: []);
    store.addHabit(name: 'Trinken', color: '#34C38F');
    store.toggleHabitDay(store.habits.first.id, '2026-11-17');
    store.toggleHabitDay(store.habits.first.id, '2026-11-18');
  });

  tearDown(() async {
    await store.refreshPending();
    await store.db.close();
  });

  test('Hinweis, wenn der Server ältere erledigte Aufgaben nicht geliefert hat', () {
    expect(buildExport(store, l, f, older: const []).note, isNull);
    expect(buildExport(store, l, f, older: const [], olderMissing: 2).note, l.exportOlderMissing(2));
  });

  test('Wochenplan: erst jede Woche, dann einmalige nach Woche, Tage ab Wochenbeginn (SVC04-1)', () {
    final ws = weekStartOf(today());
    store.addBlocks(
      name: 'Später',
      color: '#000000',
      days: [0],
      start: 600,
      end: 660,
      repeat: false,
      weekStart: addDays(ws, 14),
    );
    store.addBlocks(name: 'Bald', color: '#000000', days: [2], start: 600, end: 660, repeat: false, weekStart: ws);
    store.addBlocks(name: 'Mo', color: '#000000', days: [0], start: 480, end: 540, repeat: true, weekStart: ws);
    store.addBlocks(name: 'So', color: '#000000', days: [6], start: 480, end: 540, repeat: true, weekStart: ws);
    List<String> names() => buildExport(store, l, f).tables[2].rows.map((r) => r[3]).toList();
    expect(names(), ['Mo', 'So', 'Bald', 'Später']);
    weekFirstDay = 6;
    addTearDown(() => weekFirstDay = 0);
    expect(names().take(2), ['So', 'Mo'], reason: 'Wochenbeginn Sonntag');
  });

  test('Daten: offene Aufgaben zuerst, Gewohnheiten mit Tagen', () {
    final data = buildExport(store, l, f);
    expect(data.stamp, 'Stand: 18.11.2026');
    expect(data.tables.map((t) => t.title), [l.navTasks, l.habits, l.weeklyPlan, l.categories]);
    final tasks = data.tables.first;
    expect(tasks.rows.last.first, 'Einkaufen; Milch'); // erledigt steht hinten
    final birthday = tasks.rows.firstWhere((r) => r.first.contains('Geburtstag'));
    expect(birthday, [
      "Max Mustermann's Geburtstag",
      'Termin',
      '03.12.2026',
      '08:00',
      'Nein',
      'Ja',
      '[x] Geschenk, [ ] Karte',
      'Lieblingsfarbe: grün',
    ]);
    expect(data.tables[1].rows.single, ['Trinken', '2', '18.11.2026']);
    for (final t in data.tables) {
      for (final r in t.rows) {
        expect(r, hasLength(t.head.length), reason: t.title);
      }
    }
  });

  test('Text: Überschriften und Angaben', () {
    final txt = exportTxt(buildExport(store, l, f));
    expect(txt, startsWith('ToDo Planer\r\nStand: 18.11.2026\r\n'));
    expect(txt, contains('AUFGABEN (3)'));
    expect(txt, contains("- Max Mustermann's Geburtstag\r\n  Kategorie: Termin | Abgabe: 03.12.2026 | Uhrzeit: 08:00"));
    expect(txt, contains('GEWOHNHEITEN (1)'));
  });

  test('Tabelle: Strichpunkte in Anführungszeichen, Formeln entschärft', () {
    final csv = exportCsv(buildExport(store, l, f));
    expect(csv, contains('Titel;Kategorie;Abgabe;Uhrzeit;Erledigt;Jährlich;Unteraufgaben;Notiz\r\n'));
    expect(csv, contains('"Einkaufen; Milch";Termin;18.11.2026;;Ja;Nein;;\r\n'));
    expect(csv, contains("'=SUMME(A1);Termin"));
    expect(csv, isNot(contains('\n=SUMME')));
  });

  test('Tabelle: Formel mit Leerraum davor wird auch entschärft (SVC07-2)', () {
    String csvOf(String v) => exportCsv(ExportData(title: '', stamp: '', tables: const [], note: v));
    expect(csvOf(' =HYPERLINK(1)'), startsWith("' =HYPERLINK(1)"));
    expect(csvOf('\n+1'), startsWith('"\''));
    expect(csvOf('Notiz = Text'), startsWith('Notiz = Text'));
  });

  test('Dateien: PDF, Text und Tabelle mit richtigem Anfang und Namen', () async {
    final data = buildExport(store, l, f);
    final pdf = await exportBytes(data, ExportFormat.pdf);
    expect(ascii.decode(pdf.sublist(0, 5)), '%PDF-');
    expect(pdf.length, greaterThan(1000));
    final csv = await exportBytes(data, ExportFormat.csv);
    expect(csv.sublist(0, 3), [0xEF, 0xBB, 0xBF]);
    expect(utf8.decode(csv.sublist(3)), contains('\r\nTitel;Kategorie;'));
    final en = await exportBytes(data, ExportFormat.csv, commaCsv: true);
    expect(en.sublist(0, 3), [0xEF, 0xBB, 0xBF]);
    expect(utf8.decode(en.sublist(3)), contains('\r\nTitel,Kategorie,'), reason: 'Englisch: Komma');
    final txt = await exportBytes(data, ExportFormat.txt);
    expect(txt.sublist(0, 3), isNot([0xEF, 0xBB, 0xBF]), reason: 'Text ohne BOM');
    expect(utf8.decode(txt), contains('Jährlich: Ja'));
    expect(utf8.decode(txt), contains('Lieblingsfarbe: grün\r\n'));
    expect(utf8.decode(txt).replaceAll('\r\n', ''), isNot(contains('\n')), reason: 'nur \\r\\n');
    expect(txt, containsAllInOrder(utf8.encode('grün')));
    expect(exportFileName(ExportFormat.pdf), 'todo-liste-2026-11-18.pdf');
  });

  test('Text: mehrzeilige Notiz bleibt eingerückt, keine Zeile sieht wie ein Eintrag aus (SVC06-1)', () {
    const data = ExportData(
      title: 'T',
      stamp: 'S',
      tables: [
        ExportTable(
          'A',
          ['Name', 'Notiz'],
          [
            ['Eins\r\nweiter', 'Zeile 1\n- keine Aufgabe\r\nZeile 3'],
          ],
        ),
      ],
    );
    final txt = exportTxt(data);
    expect(txt, contains('- Eins\r\n  weiter\r\n'));
    expect(txt, contains('  Notiz: Zeile 1\r\n    - keine Aufgabe\r\n    Zeile 3\r\n'));
    expect(txt, isNot(contains('\r\r')));
    expect(txt.split('\r\n').where((z) => z.startsWith('- ')), hasLength(1));
  });

  test('Wochenplan: erst jede Woche nach Tag und Beginn, dann einmalige Blöcke mit ihrer Woche', () async {
    final week = DateTime(2026, 11, 16);
    void add(String name, List<int> days, int start, int end, {required bool repeat}) => store.addBlocks(
      name: name,
      color: '#3D9BE9',
      days: days,
      start: start,
      end: end,
      repeat: repeat,
      weekStart: week,
    );
    add('Sport', [2, 0], 18 * 60, 19 * 60, repeat: true);
    add('Kurs', [0], 8 * 60, 9 * 60 + 30, repeat: false);
    final data = buildExport(store, l, f);
    final plan = data.tables[2];
    expect(plan.title, l.weeklyPlan);
    expect(plan.rows, [
      ['Montag', '18:00', '19:00', 'Sport', 'Ja'],
      ['Mittwoch', '18:00', '19:00', 'Sport', 'Ja'],
      ['Montag', '08:00', '09:30', 'Kurs', 'Nur Woche ab 16.11.2026'],
    ]);
    final txt = exportTxt(data);
    expect(txt, contains('WOCHENPLAN (3)'));
    const kurs = 'Tag: Montag | Von: 08:00 | Bis: 09:30 | Jede Woche: Nur Woche ab 16.11.2026';
    expect(txt, contains('- Kurs\r\n  $kurs\r\n'));
    final pdf = await exportBytes(data, ExportFormat.pdf);
    expect(ascii.decode(pdf.sublist(0, 5)), '%PDF-');
  });

  test('Englisch: Datum, Uhrzeit und Komma-Tabelle', () async {
    final le = l10n('en');
    final data = buildExport(store, le, Fmt(le));
    final birthday = data.tables.first.rows.firstWhere((r) => r.first.contains('Geburtstag'));
    expect(birthday.sublist(2, 4), ['12/3/2026', '08:00']);
    final csv = utf8.decode((await exportBytes(data, ExportFormat.csv, commaCsv: true)).sublist(3));
    expect(csv, contains('${[le.colTitle, le.colCategory, le.colDue].join(',')},'));
    expect(csv, contains('"Einkaufen; Milch",Termin,11/18/2026,,'));
  });

  test('Tabelle: Anführungszeichen, - und @ am Anfang, Komma auf Englisch', () {
    const data = ExportData(
      title: 'T',
      stamp: 'S',
      tables: [
        ExportTable(
          'A',
          ['x', 'y'],
          [
            ['sagt "hallo"', '-5'],
            ['@home', 'a,b'],
          ],
        ),
      ],
    );
    expect(exportCsv(data), 'A\r\nx;y\r\n"sagt ""hallo""";\'-5\r\n\'@home;"a,b"\r\n');
    expect(exportCsv(data, sep: ','), contains('\'@home,"a,b"'));
  });

  test('Tabelle: + Tab und CR am Anfang entschärft, Zeilenumbrüche in Anführungszeichen', () {
    const data = ExportData(
      title: 'T',
      stamp: 'S',
      tables: [
        ExportTable(
          'A',
          ['x'],
          [
            ['+1'],
            ['\tx'],
            ['\rx'],
            ['a\nb'],
            ['a\r\nb'],
            ['Zeile\n=SUMME(A1)'],
          ],
        ),
      ],
    );
    expect(
      exportCsv(data),
      'A\r\nx\r\n\'+1\r\n\'\tx\r\n"\'\rx"\r\n"a\nb"\r\n"a\r\nb"\r\n"Zeile\n=SUMME(A1)"\r\n',
    );
  });

  test('PDF: 400 Aufgaben, sehr lange Titel und 60 Unteraufgaben ergeben ein endliches Dokument', () async {
    final cat = store.categories.first.id;
    for (var i = 0; i < 400; i++) {
      store.addTask(title: 'Aufgabe $i ${'lang ' * 30}', categoryId: cat, dueDate: today(), dueTime: null, subs: []);
    }
    store.addTask(
      title: 'Packliste',
      categoryId: cat,
      dueDate: today(),
      dueTime: null,
      subs: [for (var i = 0; i < 60; i++) (title: 'Unteraufgabe Nummer $i mit Text', done: false)],
    );
    final pdf = await exportBytes(buildExport(store, l, f), ExportFormat.pdf);
    expect(ascii.decode(pdf.sublist(0, 5)), '%PDF-');
  });

  test('PDF: Notiz mit 200 kurzen Zeilen und sehr lange Kategorie ergeben ein Dokument', () async {
    store.addCategory(name: 'Kategorie ${'sehr lang ' * 30}', color: '#3D9BE9', offset: 0);
    final cat = store.categories.last.id;
    store.addTask(
      title: 'Notizen',
      categoryId: cat,
      dueDate: today(),
      dueTime: null,
      subs: const [],
      notes: [for (var i = 0; i < 200; i++) 'Zeile $i'].join('\n'),
    );
    final pdf = await exportBytes(buildExport(store, l, f), ExportFormat.pdf);
    expect(ascii.decode(pdf.sublist(0, 5)), '%PDF-');
  });

  test('PDF-Zeilen: langer Text geht in Fortsetzungszeilen weiter, nichts wird gekürzt', () {
    final notes = [for (var i = 0; i < 200; i++) 'Zeile $i'].join('\n');
    final long = 'Wort ' * 500;
    final category = 'Kategorie ${'x' * 60}';
    final rows = pdfRows(['Titel', category, notes, long], (i) => i != 1);
    expect(rows.length, greaterThan(1));
    expect(rows.first.first, 'Titel');
    expect(rows.skip(1).map((r) => r.first), everyElement(''), reason: 'der Name steht nur einmal');
    for (final r in rows) {
      for (final c in r) {
        expect(c.length, lessThanOrEqualTo(pdfCellMax + pdfCellLines));
        expect('\n'.allMatches(c).length, lessThan(pdfCellLines));
      }
      expect(r[1].split('\n').map((x) => x.length), everyElement(lessThanOrEqualTo(pdfNarrowWidth)));
    }
    String joined(int i) => [for (final r in rows) r[i]].where((c) => c.isNotEmpty).join('\n');
    expect(joined(2), notes);
    expect(joined(3).replaceAll('\n', ' ').trim(), long.trim());
    expect(joined(1).replaceAll('\n', ''), category.replaceAll(' ', ''));
  });

  test('PDF-Schrift: Umlaute bleiben, Emojis und Sonderzeichen werden ersetzt', () {
    expect(pdfSafe('Jänner „Größe“ – 5 € 🎂'), 'Jänner "Größe" - 5 EUR ?');
  });

  test('PDF-Schrift: ein „?“ je sichtbarem Zeichen, unsichtbare weg, zerlegte Umlaute zusammengesetzt', () {
    expect(pdfSafe('👍🏽 ❤\uFE0F 👨\u200D👩\u200D👧'), '? ? ?');
    expect(pdfSafe('Ar\u200Bbeit\uFEFF'), 'Arbeit');
    expect(pdfSafe('Ja\u0308nner Gro\u0308ße'), 'Jänner Größe');
  });

  test('PDF-Schrift: weitere typografische Zeichen werden ersetzt', () {
    expect(pdfSafe('5\u202Fkm\u2009–\u00A010\u2212x'), '5 km -\u00A010-x');
    expect(pdfSafe('A→B ✓ ‹x›'), 'A->B x <x>');
    expect(pdfSafe('a\u2028b\u2029c'), 'a\nb\nc');
  });

  test('Ältere erledigte: offline steht ein Hinweis im Export, nachgeladen stehen sie drin', () async {
    final at = nowUtc().subtract(const Duration(days: 10));
    final old = Task(
      id: newId(),
      title: 'Lange her',
      categoryId: store.categories.first.id,
      dueDate: DateTime(2026, 11, 2),
      dueTime: null,
      done: true,
      doneAt: at,
      createdAt: at,
      updatedAt: at,
    );
    await store.applyRemote(tasksTable, [old.toJson()]); // liegt nur online: am Gerät bleibt der Zähler
    final offline = buildExport(store, l, f);
    expect(offline.note, l.exportOlderMissing(1));
    expect(exportTxt(offline), startsWith('ToDo Planer\r\nStand: 18.11.2026\r\n${offline.note}\r\n'));
    expect(exportCsv(offline), startsWith('${offline.note}\r\n\r\nAufgaben\r\n'));
    expect(exportTxt(offline), isNot(contains('Lange her')));
    expect(ascii.decode((await exportBytes(offline, ExportFormat.pdf)).sublist(0, 5)), '%PDF-');

    // Wie vom Server geholt: nur für den Export, nicht für die Aufgabenliste.
    final online = buildExport(store, l, f, older: store.readOlder([old.toJson()], const []));
    expect(online.note, isNull);
    expect(store.tasksWithOlder.map((t) => t.title), isNot(contains('Lange her')));
    expect(online.tables.first.rows.map((r) => r.first), contains('Lange her'));
    expect(exportTxt(online), contains('AUFGABEN (4)'));
  });
}
