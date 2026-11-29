// Anbindung an den Windows-Launcher Flick: Links (`todoplaner://…`), die Liste „heutige
// Aufgaben“ als Ordner, die Shortcuts zum Kopieren und Flick als Plugin aus dem Marktplatz.
import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/foundation.dart' show FlutterError, TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart' show Scrollable, Size, Transform;
import 'package:todo_liste/data/models.dart';
import 'package:todo_liste/l10n/gen/app_localizations.dart';
import 'package:todo_liste/screens/calendar_tab.dart';
import 'package:todo_liste/screens/flick_guide_page.dart';
import 'package:todo_liste/screens/settings_tab.dart';
import 'package:todo_liste/screens/sheets/task_sheet.dart';
import 'package:todo_liste/screens/stats_tab.dart';
import 'package:todo_liste/screens/tasks_tab.dart';
import 'package:todo_liste/screens/ui_state.dart';
import 'package:todo_liste/screens/week_tab.dart';
import 'package:todo_liste/services/flick_export.dart';
import 'package:todo_liste/services/launch_commands.dart';
import 'package:todo_liste/services/marketplace.dart';
import 'package:todo_liste/util/dates.dart';
import 'package:todo_liste/widgets/ui.dart';

import 'harness.dart';

/// Was Flick anzeigt: der Name ohne die unsichtbaren Sortierzeichen.
String _visible(String name) => name.replaceAll(RegExp('[​-‍⁠-⁤]'), '');

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  setUpAll(initializeDateFormatting);

  group('parseLaunchCommand', () {
    test('Formular „Neue Aufgabe“', () {
      expect(parseLaunchCommand(['todoplaner://add']), const NewTask());
      expect(parseLaunchCommand(['TODOPLANER://Add/']), const NewTask());
      expect(parseLaunchCommand(['todoplaner:add']), const NewTask());
      expect(parseLaunchCommand(['todoplaner://add?title=Mathe%20lernen']), const NewTask(title: 'Mathe lernen'));
      expect(parseLaunchCommand(['todoplaner://add?title=%C3%9Cbung+%26+Test']), const NewTask(title: 'Übung & Test'));
      expect(parseLaunchCommand(['todoplaner://add?title=%20%20']), const NewTask());
      // Zeilenumbrüche und mehrfacher Leerraum werden zu einem Leerzeichen (einzeiliges Feld).
      expect(parseLaunchCommand(['todoplaner://add?title=a%0Ab%0D%0A%09c%20%20d']), const NewTask(title: 'a b c d'));
      // Kaputte Kodierung: trotzdem das leere Formular.
      expect(parseLaunchCommand(['todoplaner://add?title=%E0%A4%A']), const NewTask());
      final long = parseLaunchCommand(['todoplaner://add?title=${'a' * 500}'])! as NewTask;
      expect(long.title, hasLength(maxLaunchTitle));
      // Ein Emoji genau an der Grenze wird nicht halbiert.
      final emoji =
          parseLaunchCommand(['todoplaner://add?title=${'a' * (maxLaunchTitle - 1)}%F0%9F%98%80'])! as NewTask;
      expect(emoji.title, 'a' * (maxLaunchTitle - 1));
    });

    // FLOW-6: Steuer- und Richtungszeichen aus einem fremden Link kommen nicht in den Titel.
    test('Titel ohne Steuer- und Richtungszeichen', () {
      expect(parseLaunchCommand(['todoplaner://add?title=Ma%00the']), const NewTask(title: 'Mathe'));
      expect(parseLaunchCommand(['todoplaner://add?title=a%09%0A%0Db']), const NewTask(title: 'a b'));
      expect(parseLaunchCommand(['todoplaner://add?title=a%20%07%20b%7F%C2%9F']), const NewTask(title: 'a b'));
      expect(
        parseLaunchCommand(['todoplaner://add?title=%E2%80%AEtxt.exe%E2%81%A6x%E2%81%A9']),
        const NewTask(title: 'txt.exex'),
      );
      expect(parseLaunchCommand(['todoplaner://add?title=%00%01%E2%80%AA']), const NewTask());
    });

    test('Tabs auf Deutsch und Englisch', () {
      const cases = {
        'aufgaben': AppTab.tasks,
        'Kalender': AppTab.calendar,
        'Wochenplan': AppTab.week,
        'woche': AppTab.week,
        'Statistik': AppTab.stats,
        'Optionen': AppTab.settings,
        'einstellungen': AppTab.settings,
        'settings': AppTab.settings,
        'options': AppTab.settings,
        'tasks': AppTab.tasks,
        'calendar': AppTab.calendar,
        'week': AppTab.week,
        'stats': AppTab.stats,
        'statistics': AppTab.stats,
      };
      cases.forEach((name, tab) {
        expect(parseLaunchCommand(['todoplaner://tab/$name']), OpenTab(tab), reason: name);
        expect(parseLaunchCommand(['todoplaner://$name']), OpenTab(tab), reason: name);
      });
      // Flick hängt bei „Aufgaben“ die gewählte Zeile an (auch die unsichtbare Nummer).
      expect(
        parseLaunchCommand(['todoplaner://tab/aufgaben?zeile=%E2%80%8B%E2%80%8CMathe%20lernen']),
        const OpenTab(AppTab.tasks, row: '​‌Mathe lernen'),
      );
      expect(parseLaunchCommand(['todoplaner://tab/aufgaben?zeile=']), const OpenTab(AppTab.tasks));
      expect(
        parseLaunchCommand(['todoplaner://aufgaben?zeile=Mathe']),
        const OpenTab(AppTab.tasks, row: 'Mathe'),
        reason: 'Kurzform wie die lange',
      );
      expect(parseLaunchCommand(['todoplaner://tab/kalender?zeile=x']), const OpenTab(AppTab.calendar));
      expect(parseLaunchCommand(['todoplaner://tab/aufgaben?zeile=%E0%A4%A']), const OpenTab(AppTab.tasks));
      // Ohne „//“ und mit Leerraum rundherum (so kommt es manchmal aus der Kommandozeile).
      expect(parseLaunchCommand(['todoplaner:tab/kalender']), const OpenTab(AppTab.calendar));
      expect(parseLaunchCommand(['  todoplaner://tab/woche \n']), const OpenTab(AppTab.week));
    });

    test('Unbekanntes startet die App normal', () {
      expect(parseLaunchCommand([]), isNull);
      expect(parseLaunchCommand(['--verbose', 'https://example.com/add']), isNull);
      expect(parseLaunchCommand(['todoplaner://']), isNull);
      expect(parseLaunchCommand(['todoplaner://tab']), isNull);
      expect(parseLaunchCommand(['todoplaner://tab/garten']), isNull);
      expect(parseLaunchCommand(['todoplaner://delete-all']), isNull);
      // Ein Link, den Uri.tryParse ablehnt, zählt nicht als „erster Link“.
      expect(parseLaunchCommand(['todoplaner://[kaputt', 'todoplaner://add']), const NewTask());
      // Der erste Link zählt.
      expect(
        parseLaunchCommand(['x', 'todoplaner://tab/kalender', 'todoplaner://add']),
        const OpenTab(AppTab.calendar),
      );
    });

    test('Kaputt kodierter Pfad wirft nicht, sondern wird übersprungen', () {
      // `pathSegments` dekodiert erst beim Lesen; %FF ist kein gültiges UTF-8 (Befund AUTH-4).
      expect(parseLaunchCommand(['todoplaner://tab/%FF']), isNull);
      expect(parseLaunchCommand(['todoplaner:%FF']), isNull);
      expect(parseLaunchCommand(['todoplaner://tab/%FF', 'todoplaner://add']), const NewTask());
    });

    test('LaunchCommands hebt einen Aufruf auf, bis jemand zuhört', () async {
      final launch = LaunchCommands(['todoplaner://tab/statistik']);
      final got = <LaunchCommand>[];
      launch.deliver(const NewTask());
      launch.onCommand = got.add;
      expect(got, isEmpty, reason: 'nicht im selben Aufruf (initState)');
      await Future<void>.value();
      expect(got, [const NewTask()]);
      launch.deliver(const OpenTab(AppTab.week));
      expect(got, [const NewTask(), const OpenTab(AppTab.week)]);
      launch.onCommand = null;
      launch.deliver(const OpenTab(AppTab.tasks));
      launch.onCommand = got.add;
      await Future<void>.value();
      expect(got.last, const OpenTab(AppTab.tasks));
      // Gleich wieder abgemeldet: der Aufruf bleibt für den nächsten.
      launch.deliver(const OpenTab(AppTab.week));
      launch.onCommand = null;
      launch.deliver(const NewTask());
      final later = <LaunchCommand>[];
      launch.onCommand = got.add;
      launch.onCommand = later.add;
      await Future<void>.value();
      expect(later, [const NewTask()]);
    });

    test('Wirft der Zuhörer bei einem Aufruf des Runners, antwortet der Kanal trotzdem ohne Fehler', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final launch = LaunchCommands()..attach();
      launch.onCommand = (_) => throw StateError('kaputt');
      const codec = StandardMethodCodec();
      final reply = await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
        'todo_liste/launch',
        codec.encodeMethodCall(const MethodCall('open', ['todoplaner://add'])),
        (_) {},
      );
      // Befund SVC26-1: vorher wurde daraus still eine Fehlerantwort, die der Runner verwirft.
      expect(() => codec.decodeEnvelope(reply!), returnsNormally);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('todo_liste/launch'),
        null,
      );
    });

    test('Start-Argument wartet auf den ersten Zuhörer und kommt genau einmal', () async {
      final launch = LaunchCommands(['--x', 'todoplaner://tab/statistik']);
      final got = <LaunchCommand>[];
      launch.onCommand = got.add;
      await Future<void>.value(); // zugestellt wird erst nach initState (Microtask)
      expect(got, [const OpenTab(AppTab.stats)]);
      launch.onCommand = null;
      launch.onCommand = got.add; // z. B. die Shell wird neu gebaut
      await Future<void>.value();
      expect(got, [const OpenTab(AppTab.stats)], reason: 'nicht noch einmal');
      final none = <LaunchCommand>[];
      LaunchCommands(['--verbose']).onCommand = none.add;
      await Future<void>.value();
      expect(none, isEmpty);
    });

    testWidgets('Kanal vom Windows-Runner: nur „open“ mit einer Liste wird zugestellt', (tester) async {
      const channel = MethodChannel('todo_liste/launch');
      final messenger = tester.binding.defaultBinaryMessenger;
      Future<void> send(String method, Object? args) => messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(MethodCall(method, args)),
        (_) {},
      );
      final launch = LaunchCommands();
      final got = <LaunchCommand>[];
      launch.onCommand = got.add;
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      try {
        launch.attach();
        await send('open', [r'C:\App\todo_liste.exe', 'todoplaner://tab/kalender']);
        await send('open', 'todoplaner://add');
        await send('anders', ['todoplaner://add']);
        await send('open', ['todoplaner://garten']);
        await send('open', ['todoplaner://add?title=Hallo']);
        expect(got, [const OpenTab(AppTab.calendar), const NewTask(title: 'Hallo')]);
      } finally {
        debugDefaultTargetPlatformOverride = null;
        messenger.setMockMethodCallHandler(channel, null);
      }
    });

    test('jeder Tab-Name des Flick-Shortcuts „todo“ öffnet einen eigenen Tab', () {
      final tabs = [
        for (final n in FlickNames.tabs) (parseLaunchCommand(['$launchScheme://tab/$n']) as OpenTab?)?.tab,
      ];
      expect(tabs, [AppTab.tasks, AppTab.calendar, AppTab.week, AppTab.stats, AppTab.settings]);
    });
  });

  group('flickFolderName', () {
    test('Keine sichtbare Nummer, verbotene Zeichen ersetzt', () {
      expect(_visible(flickFolderName(3, 'Mathe')), 'Mathe');
      expect(flickFolderName(3, 'Mathe').length, 'Mathe'.length + 2, reason: 'zwei unsichtbare Sortierzeichen');
      final n = flickFolderName(1, 'a:b/c\\d*e?f"g<h>i|j\tk\nl');
      expect(_visible(n), 'a∶b∕c∖d∗e？f”g‹h›iǀj k l');
      expect(RegExp(r'[<>:"/\\|?*\x00-\x1F]').hasMatch(n), isFalse);
    });

    test('Zeichen mit Bedeutung im Link werden ersetzt – auch ein roh eingesetzter Name kommt ganz an', () {
      final n = flickFolderName(1, 'Mathe & Physik: 50% + C#');
      expect(_visible(n), 'Mathe ＆ Physik∶ 50％ ＋ C＃');
      // Falls Flick `{name}` nicht kodiert:
      final cmd = parseLaunchCommand(['$launchScheme://tab/aufgaben?zeile=$n']);
      expect(cmd, isA<OpenTab>().having((c) => c.row, 'row', n));
    });

    test('Kein Punkt oder Leerzeichen am Ende, nicht zu lang, kein halbes Emoji', () {
      expect(_visible(flickFolderName(2, 'Referat...  ')), 'Referat');
      final long = flickFolderName(4, '😀' * 100);
      expect(long.length, lessThanOrEqualTo(FlickExport.maxName));
      expect(long.endsWith('…'), isTrue);
      final units = long.codeUnits;
      expect((units[units.length - 2] & 0xFC00) == 0xD800, isFalse, reason: 'halbes Emoji vor „…“');
    });

    test('Die unsichtbare Nummer hält die Reihenfolge – auch bei gleichen Texten und Großbuchstaben', () {
      final names = [for (var i = 0; i < FlickExport.maxEntries; i++) flickFolderName(i, i.isEven ? 'b' : 'A')];
      expect(names.toSet(), hasLength(FlickExport.maxEntries), reason: 'eindeutig');
      // So sortiert Flick: nach Kleinbuchstaben, Zeichen für Zeichen (Codepunkte).
      expect([...names]..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase())), names);
    });
  });

  group('flickTodayEntries', () {
    test('Heute und überfällig, in der Reihenfolge der App; der Rest nicht', () async {
      useFixedClock();
      final app = await makeServices();
      final l = l10n('de');
      app.store.ensureDefaultCategories([(name: 'Aufgabe', color: '#34C38F', offset: 0)]);
      final cat = app.store.categories.first.id;
      final t0 = today();
      void add(String title, int inDays, {int? time}) =>
          app.store.addTask(title: title, categoryId: cat, dueDate: addDays(t0, inDays), dueTime: time, subs: const []);
      add('Max Mustermann anrufen', 0, time: 14 * 60);
      add('Vokabeln', 0);
      add('Altlast', -2);
      add('Morgen', 1);
      add('Erledigt', 0);
      app.store.toggleTask(app.store.tasks.firstWhere((t) => t.title == 'Erledigt'));

      final rows = flickTodayEntries(app.store, l);
      expect(rows.map(_visible), [
        'Heute, Mittwoch, 18. November · 3 offen',
        '⚠ Altlast (überfällig)',
        // Ohne Uhrzeit zählt der Beginn des Tages – wie in der App.
        'Vokabeln',
        '14∶00 Max Mustermann anrufen',
      ]);
      // Flick sortiert nach Namen: Die Reihenfolge muss dabei bleiben.
      expect([...rows]..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase())), rows);

      // Enter auf einer Zeile: die Aufgabe dahinter – auch wenn sich die Nummer inzwischen verschoben hat.
      expect(flickTaskForRow(app.store, l, rows[2])?.title, 'Vokabeln');
      expect(flickTaskForRow(app.store, l, flickFolderName(7, '⚠ Altlast (überfällig)'))?.title, 'Altlast');
      expect(flickTaskForRow(app.store, l, rows[0]), isNull, reason: 'Kopfzeile');
      expect(flickTaskForRow(app.store, l, flickFolderName(1, 'Gibt es nicht')), isNull);
      await app.store.refreshPending();
      await app.store.db.close();
    });

    test('Enter auf der Liste von gestern: Aufgabe wird gefunden, obwohl sie jetzt überfällig ist', () async {
      useFixedClock();
      final app = await makeServices();
      final l = l10n('de');
      app.store.ensureDefaultCategories([(name: 'Aufgabe', color: '#34C38F', offset: 0)]);
      final cat = app.store.categories.first.id;
      void add(String title, {int? time}) =>
          app.store.addTask(title: title, categoryId: cat, dueDate: today(), dueTime: time, subs: const []);
      add('Vokabeln');
      add('Max Mustermann anrufen', time: 14 * 60);
      final yesterday = flickTodayEntries(app.store, l);

      // Die App war zu, Flick zeigt noch die Ordner von gestern.
      useFixedClock(addDays(fixedNow, 1));
      expect(flickTodayEntries(app.store, l).map(_visible), contains('⚠ Vokabeln (überfällig)'));
      expect(flickTaskForRow(app.store, l, yesterday[1])?.title, 'Vokabeln');
      expect(flickTaskForRow(app.store, l, yesterday[2])?.title, 'Max Mustermann anrufen');
      await app.store.refreshPending();
      await app.store.db.close();
    });

    test('Mit Vorlauf: erst alle überfälligen, dann die heutigen – wie in der App', () async {
      useFixedClock();
      final app = await makeServices();
      final l = l10n('de');
      app.store.ensureDefaultCategories([(name: 'Test', color: '#34C38F', offset: 2)]);
      final cat = app.store.categories.first.id;
      // Fällig morgen, Erledigen-Tag gestern: „Heute“. Fällig heute 08:00 (vorbei): „Überfällig“.
      app.store.addTask(title: 'Test morgen', categoryId: cat, dueDate: addDays(today(), 1), dueTime: null, subs: const []);
      app.store.addTask(title: 'Termin', categoryId: cat, dueDate: today(), dueTime: 8 * 60, subs: const []);
      expect(flickTodayEntries(app.store, l).skip(1).map(_visible), ['⚠ 08∶00 Termin (überfällig)', 'Test morgen']);
      await app.store.refreshPending();
      await app.store.db.close();
    });

    test('Nichts fällig; „In Aufgaben zeigen: Nie“ bleibt draußen', () async {
      useFixedClock();
      final app = await makeServices(lang: 'en');
      final l = l10n('en');
      app.store.ensureDefaultCategories([(name: 'Task', color: '#34C38F', offset: 0)]);
      final c = app.store.categories.first;
      app.store.updateCategory(c, name: c.name, color: c.color, offset: c.offset, listFrom: ListFrom.never);
      app.store.addTask(title: 'Hidden', categoryId: c.id, dueDate: today(), dueTime: null, subs: const []);
      expect(flickTodayEntries(app.store, l).map(_visible), [
        'Today, Wednesday, November 18 · nothing open',
        'Nothing due',
      ]);
      final rows = flickTodayEntries(app.store, l);
      expect(flickTaskForRow(app.store, l, rows[1]), isNull, reason: '„Nichts fällig“ hat keine Aufgabe');
      await app.store.refreshPending();
      await app.store.db.close();
    });

    test('Höchstens ${FlickExport.maxEntries} Zeilen, Kopfzeile zählt alle, gleiche Titel getrennt', () async {
      useFixedClock();
      final app = await makeServices();
      final l = l10n('de');
      app.store.ensureDefaultCategories([(name: 'Aufgabe', color: '#34C38F', offset: 0)]);
      final cat = app.store.categories.first.id;
      for (var i = 0; i < 55; i++) {
        final at = 12 * 60 + i;
        app.store.addTask(title: 'Lesen', categoryId: cat, dueDate: today(), dueTime: at, subs: const []);
      }
      final rows = flickTodayEntries(app.store, l);
      expect(rows, hasLength(FlickExport.maxEntries));
      expect(_visible(rows.first), 'Heute, Mittwoch, 18. November · 55 offen');
      expect(_visible(rows.last), '12∶48 Lesen', reason: 'die 49. Aufgabe; der Rest fehlt');
      final picked = {for (final r in rows.skip(1)) flickTaskForRow(app.store, l, r)?.id};
      expect(picked, hasLength(FlickExport.maxEntries - 1), reason: 'jede Zeile ihre eigene Aufgabe');
      expect(picked, isNot(contains(null)));
      await app.store.refreshPending();
      await app.store.db.close();
    });
  });

  group('FlickExport aus', () {
    test('ohne Ordner: push, iconDir und writeIcons tun nichts', () async {
      final f = FlickExport.off();
      expect((f.dir, f.iconDir, f.hasFiles), (null, null, false));
      await f.push(['00 · A']);
      await f.writeIcons(_NoAssets());
      await f.removeAll();
    });

    test('Standard-Ordner unter %LOCALAPPDATA%', () {
      final base = Platform.environment['LOCALAPPDATA'];
      final want = base == null || base.isEmpty ? null : '$base\\ToDo Planer\\Flick\\Heute';
      expect(FlickExport.defaultDir(), want);
    }, skip: !Platform.isWindows);
  });

  group('FlickExport', () {
    late Directory tmp;
    setUp(() => tmp = Directory.systemTemp.createTempSync('flick_test_'));
    tearDown(() => tmp.deleteSync(recursive: true));

    List<String> folders(Directory d) => d.existsSync()
        ? ([for (final e in d.listSync().whereType<Directory>()) e.path.split(Platform.pathSeparator).last]..sort())
        : [];

    test('legt Ordner an, gleicht ab und räumt beim Ausschalten auf', () async {
      final dir = Directory('${tmp.path}${Platform.pathSeparator}Heute');
      final f = FlickExport(dir: dir.path);
      await f.push(['00 · Kopf', '01 · A', '02 · B']);
      expect(folders(dir), ['00 · Kopf', '01 · A', '02 · B']);

      // Etwas, das nicht von der App ist, bleibt liegen.
      final foreign = Directory('${dir.path}${Platform.pathSeparator}Eigenes')..createSync();
      File('${foreign.path}${Platform.pathSeparator}notiz.txt').writeAsStringSync('x');

      await f.push(['00 · Kopf', '01 · B']);
      expect(folders(dir), ['00 · Kopf', '01 · B', 'Eigenes']);

      await f.push(null);
      expect(folders(dir), ['Eigenes'], reason: 'nur leere Ordner werden gelöscht');
      foreign.deleteSync(recursive: true);

      await f.push(['00 · X']);
      await f.push(null);
      expect(dir.existsSync(), isFalse, reason: 'leerer Ordner verschwindet ganz');
    });

    test('Nach einem Fehler schreibt der nächste Stand neu – auch das Ausschalten', () async {
      final sep = Platform.pathSeparator;
      final dir = Directory('${tmp.path}${sep}Heute');
      final f = FlickExport(dir: dir.path);
      await f.push(['00 · Kopf', '01 · A']);
      // Ordner kurz nicht beschreibbar: an seiner Stelle liegt eine Datei.
      dir.deleteSync(recursive: true);
      final blocker = File(dir.path)..writeAsStringSync('x');
      await f.push(['00 · Kopf', '01 · B']);
      blocker.deleteSync();
      Directory('${dir.path}${sep}01 · B').createSync(recursive: true);
      await f.push(null);
      expect(dir.existsSync(), isFalse, reason: 'Ausschalten nach einem Fehler räumt trotzdem auf');

      // Derselbe Stand nach einem Fehler wird noch einmal geschrieben.
      File(dir.path).writeAsStringSync('x');
      await f.push(['00 · Kopf']);
      File(dir.path).deleteSync();
      await f.push(['00 · Kopf']);
      expect(folders(dir), ['00 · Kopf']);
    });

    test('Ein alter Ordner war gerade offen: der nächste gleiche Stand löscht ihn noch einmal', () async {
      final sep = Platform.pathSeparator;
      final dir = Directory('${tmp.path}${sep}Heute');
      var locked = true;
      final f = FlickExport(
        dir: dir.path,
        deleteDir: (d) => locked && d.path.endsWith('01 · A') ? throw FileSystemException('offen', d.path) : d.delete(),
      );
      await f.push(['00 · Kopf', '01 · A']);
      await f.push(['00 · Kopf']);
      expect(folders(dir), ['00 · Kopf', '01 · A'], reason: 'gesperrt');
      locked = false;
      await f.push(['00 · Kopf']);
      expect(folders(dir), ['00 · Kopf']);
    });

    test('Ausschalten nach dem Start räumt die Liste vom letzten Mal auf, Fremdes bleibt', () async {
      final sep = Platform.pathSeparator;
      final dir = Directory('${tmp.path}${sep}Heute')..createSync();
      Directory('${dir.path}${sep}01 · Alt').createSync();
      Directory('${dir.path}${sep}Eigenes').createSync();
      File('${dir.path}${sep}Eigenes${sep}notiz.txt').writeAsStringSync('x');
      final f = FlickExport(dir: dir.path);
      await f.push(null);
      expect(folders(dir), ['Eigenes'], reason: 'leere Zeilen-Ordner weg, nicht leere bleiben');
      File('${dir.path}${sep}Eigenes${sep}notiz.txt').deleteSync();
      Directory('${dir.path}${sep}02 · Neu').createSync();
      await f.push(null);
      expect(folders(dir), hasLength(2), reason: 'derselbe Stand schreibt kein zweites Mal');
    });

    test('Gleicher Stand schreibt nichts; schnelle Aufrufe laufen nacheinander', () async {
      final dir = Directory('${tmp.path}${Platform.pathSeparator}Heute');
      final f = FlickExport(dir: dir.path);
      await f.push(['00 · A']);
      dir.deleteSync(recursive: true);
      await f.push(['00 · A']);
      expect(dir.existsSync(), isFalse, reason: 'unverändert: kein Schreiben');

      final runs = [f.push(['00 · A', '01 · B']), f.push(['00 · C']), f.push(['00 · C', '01 · D'])];
      await Future.wait(runs);
      expect(folders(dir), ['00 · C', '01 · D'], reason: 'der letzte Stand gewinnt');
    });

    test('Fehler beim Schreiben: kein Absturz, der gleiche Stand wird später noch einmal versucht', () async {
      final dir = File('${tmp.path}${Platform.pathSeparator}Heute')..writeAsStringSync('im Weg');
      final f = FlickExport(dir: dir.path);
      await f.push(['00 · A']); // eine Datei statt des Ordners: create schlägt fehl
      dir.deleteSync();
      await f.push(['00 · A']);
      expect(folders(Directory(dir.path)), ['00 · A']);
    });

    test('Ausschalten ohne Ordner legt nichts an', () async {
      final dir = Directory('${tmp.path}${Platform.pathSeparator}Heute');
      await FlickExport(dir: dir.path).push(null);
      expect(dir.existsSync(), isFalse);
    });

    test('Plugin entfernt: Liste, Symbole und der leere Ordner „Flick“ verschwinden, Fremdes bleibt', () async {
      final sep = Platform.pathSeparator;
      final flickDir = Directory('${tmp.path}${sep}Flick');
      final dir = Directory('${flickDir.path}${sep}Heute');
      final f = FlickExport(dir: dir.path);
      await f.push(['00 · Kopf', '01 · A']);
      final icons = Directory(f.iconDir!)..createSync(recursive: true);
      for (final i in FlickIcon.values) {
        File('${icons.path}$sep${i.file}').writeAsBytesSync([0]);
      }
      expect(f.hasFiles, isTrue);
      await f.removeAll();
      expect(flickDir.existsSync(), isFalse, reason: 'alles war von der App');
      expect(f.hasFiles, isFalse);

      // Eigene Dateien in den Ordnern bleiben – und damit auch die Ordner.
      await f.push(['00 · Kopf']);
      icons.createSync(recursive: true);
      File('${icons.path}${sep}eigenes.ico').writeAsBytesSync([0]);
      await f.removeAll();
      expect(dir.existsSync(), isFalse);
      expect(File('${icons.path}${sep}eigenes.ico').existsSync(), isTrue);
      expect(FlickExport.off().hasFiles, isFalse);
    });

    test('writeIcons: überschreibt Symbole mit genau dem Asset, ausgeschaltet und ohne Schreibrecht nichts', () async {
      final sep = Platform.pathSeparator;
      final f = FlickExport(dir: '${tmp.path}${sep}Flick${sep}Heute');
      final icons = Directory(f.iconDir!)..createSync(recursive: true);
      File('${icons.path}$sep${FlickIcon.values.first.file}').writeAsBytesSync(List.filled(5000, 9));
      final bundle = _Bundle();
      await f.writeIcons(bundle);
      for (final i in FlickIcon.values) {
        expect(File('${icons.path}$sep${i.file}').readAsBytesSync(), _Bundle.bytes(i.asset), reason: i.file);
      }

      // Ausgeschaltet: kein Asset wird gelesen.
      final off = _Bundle();
      await FlickExport.off().writeIcons(off);
      expect(off.loads, isEmpty);

      // Der Symbol-Ordner ist eine Datei: kein Fehler nach außen.
      final g = FlickExport(dir: '${tmp.path}${sep}Blockiert${sep}Heute');
      File(g.iconDir!).createSync(recursive: true);
      await expectLater(g.writeIcons(_Bundle()), completes);
    });

    test('Ein Name lässt sich nicht anlegen: die übrigen kommen trotzdem, später erneut versucht (SVC14-2)', () async {
      final sep = Platform.pathSeparator;
      final dir = Directory('${tmp.path}${sep}Heute')..createSync();
      final blocker = File('${dir.path}${sep}01 · A')..writeAsStringSync('fremd');
      final f = FlickExport(dir: dir.path);
      await f.push(['00 · Kopf', '01 · A', '02 · B']);
      expect(folders(dir), ['00 · Kopf', '02 · B']);
      blocker.deleteSync();
      await f.push(['00 · Kopf', '01 · A', '02 · B']);
      expect(folders(dir), ['00 · Kopf', '01 · A', '02 · B'], reason: 'derselbe Stand wird noch einmal versucht');
    });

    test('Fehlendes Symbol: die anderen werden trotzdem abgelegt, kein Fehler (SVC11-1)', () async {
      final f = FlickExport(dir: '${tmp.path}${Platform.pathSeparator}Flick${Platform.pathSeparator}Heute');
      final broken = FlickIcon.values.first;
      await f.writeIcons(_MissingAsset(broken.asset));
      for (final i in FlickIcon.values) {
        expect(File('${f.iconDir}${Platform.pathSeparator}${i.file}').existsSync(), i != broken, reason: i.file);
      }
    });

    test('Symbole: nur die Bytes des Assets, auch wenn es eine Sicht in einen größeren Puffer ist', () async {
      final f = FlickExport(dir: '${tmp.path}${Platform.pathSeparator}Heute');
      await f.writeIcons(_SliceBundle());
      for (final i in FlickIcon.values) {
        expect(File('${f.iconDir}${Platform.pathSeparator}${i.file}').readAsBytesSync(), [1, 2, 3], reason: i.file);
      }
    });

    test('Symbol-Ordner: Trenner am Ende stört nicht, ohne Elternordner ein klarer Fehler', () {
      expect(flickIconDir(r'C:\Flick\Heute\'), 'C:/Flick/Icons');
      expect(flickIconDir('/tmp/Flick/Heute/'), '/tmp/Flick/Icons');
      expect(FlickExport(dir: r'C:\Flick\Heute\').dir, r'C:\Flick\Heute');
      expect(() => flickIconDir('Heute'), throwsArgumentError);
      expect(() => FlickExport(dir: 'Heute'), throwsArgumentError);
    });

    test('Shortcuts für Flick: Pfad mit / und Platzhalter, die Flick verlangt', () {
      final toml = flickShortcuts(l10n('de'), r'C:\Users\Max Mustermann\AppData\Local\ToDo Planer\Flick\Heute');
      const icons = 'C:/Users/Max Mustermann/AppData/Local/ToDo Planer/Flick/Icons';
      expect(
        toml,
        contains(
          'name = "addAufgabe"\nabout = "Neue Aufgabe im ToDo Planer"\n'
          'icon = "$icons/aufgabe_hinzufuegen.ico"\nopen = "todoplaner://add"',
        ),
      );
      expect(toml, contains('icon = "$icons/aufgaben_anzeigen.ico"\npick = '));
      expect(toml, contains('icon = "$icons/todo_planer_oeffnen.ico"\nchoices = '));
      expect(toml, contains('pick = "C:/Users/Max Mustermann/AppData/Local/ToDo Planer/Flick/Heute"'));
      expect(toml, contains('open = "todoplaner://tab/aufgaben?zeile={name}"'));
      expect(toml, contains('open = "todoplaner://tab/{name}"'));
      // Jeder Link darin versteht die App.
      for (final m in RegExp(r'open = "([^"]+)"').allMatches(toml)) {
        final link = m.group(1)!.replaceAll('{name}', 'Kalender').replaceAll('{arg}', 'x');
        expect(parseLaunchCommand([link]), isNotNull, reason: link);
      }
    });
  });

  test('Vorlage tool/flick/todo-planer.toml passt zu dem, was die App kopiert', () {
    List<String> lines(String s) => [
      for (final line in s.split('\n'))
        if (line.trim().isNotEmpty && !line.startsWith('#')) line.trimRight(),
    ];
    final file = File('tool/flick/todo-planer.toml').readAsStringSync().replaceAll('\r\n', '\n');
    final app = flickShortcuts(l10n('de'), r'C:\Users\DEIN-NAME\AppData\Local\ToDo Planer\Flick\Heute');
    expect(lines(file), lines(app));
  });

  group('App', () {
    testWidgets('Links wechseln den Tab und öffnen das Formular mit Titel', (tester) async {
      useFixedClock();
      final app = await makeServices();
      seedDemo(app.store, l10n('de'));
      await pumpApp(tester, app);

      for (final (cmd, page) in [
        (const OpenTab(AppTab.calendar), CalendarTab),
        (const OpenTab(AppTab.week), WeekTab),
        (const OpenTab(AppTab.stats), StatsTab),
        (const OpenTab(AppTab.settings), SettingsTab),
      ]) {
        app.launch.deliver(cmd);
        await tester.pumpAndSettle();
        expect(find.byType(page), findsOneWidget, reason: '$cmd');
      }

      app.launch.deliver(const NewTask(title: 'Referat'));
      await tester.pumpAndSettle();
      expect(find.byType(TaskSheet), findsOneWidget);
      expect(find.text('Referat'), findsOneWidget);
      // Ein zweiter Aufruf öffnet kein zweites Formular darüber.
      app.launch.deliver(const NewTask());
      await tester.pumpAndSettle();
      expect(find.byType(TaskSheet), findsOneWidget);
      expect(app.store.tasks.where((t) => t.title == 'Referat'), isEmpty, reason: 'gespeichert wird erst per Knopf');
      await finishApp(tester, app);
    });

    testWidgets('Enter auf einer Flick-Zeile: Aufgaben-Tab, Karte im Bild, wird größer und leuchtet', (tester) async {
      useFixedClock();
      final app = await makeServices();
      final l = l10n('de');
      seedDemo(app.store, l);
      await pumpApp(tester, app);
      app.launch.deliver(const OpenTab(AppTab.calendar));
      await tester.pumpAndSettle();

      final rows = flickTodayEntries(app.store, l);
      final task = flickTaskForRow(app.store, l, rows.last)!;
      app.launch.deliver(OpenTab(AppTab.tasks, row: rows.last));
      // Bild für Bild: Tab-Wechsel, Hinscrollen, dann zweimal größer werden.
      double scaleOf(Finder f) => tester
          .widgetList<Transform>(find.ancestor(of: f, matching: find.byType(Transform)))
          .fold(1.0, (m, w) => m * w.transform.getMaxScaleOnAxis());
      var biggest = 1.0;
      for (var i = 0; i < 160; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        final f = find.descendant(of: find.byType(TasksTab), matching: find.text(task.title));
        if (f.evaluate().isNotEmpty) biggest = biggest < scaleOf(f.first) ? scaleOf(f.first) : biggest;
      }
      expect(find.byType(TasksTab), findsOneWidget);
      final title = find.descendant(of: find.byType(TasksTab), matching: find.text(task.title)).first;
      expect(tester.getRect(title).bottom, lessThanOrEqualTo(915), reason: 'Karte ist im Bild');
      expect(biggest, greaterThan(1.04), reason: 'Karte wurde größer');
      await tester.pumpAndSettle();
      final after = tester
          .widgetList<Transform>(find.ancestor(of: find.text(task.title).first, matching: find.byType(Transform)))
          .map((w) => w.transform.getMaxScaleOnAxis());
      expect(after.every((s) => s <= 1.0001), isTrue, reason: 'danach wieder normal groß');
      await finishApp(tester, app);
    });

    testWidgets('Start über eine Flick-Zeile: Aufgabe wird gefunden, kein Fehler in initState', (tester) async {
      useFixedClock();
      final app = await makeServices();
      final l = l10n('de');
      seedDemo(app.store, l);
      final rows = flickTodayEntries(app.store, l);
      final task = flickTaskForRow(app.store, l, rows.last)!;
      app.launch.deliver(OpenTab(AppTab.tasks, row: rows.last));
      await pumpApp(tester, app);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(TasksTab), findsOneWidget);
      expect(find.descendant(of: find.byType(TasksTab), matching: find.text(task.title)), findsWidgets);
      await finishApp(tester, app);
    });

    testWidgets('Ein Aufruf beim Start wartet, bis die App da ist', (tester) async {
      useFixedClock();
      final app = await makeServices(syncMode: null);
      app.launch.deliver(const OpenTab(AppTab.calendar));
      await pumpApp(tester, app);
      final l = l10n('de');
      await tester.tap(find.text(l.setupLocalTitle));
      await tester.pumpAndSettle();
      expect(find.byType(CalendarTab), findsOneWidget);
      await finishApp(tester, app);
    });

    testWidgets('Optionen: Schalter und Shortcuts kopieren', (tester) async {
      useFixedClock();
      final tmp = Directory.systemTemp.createTempSync('flick_app_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final dir = '${tmp.path}${Platform.pathSeparator}Heute';
      final app = await makeServices(
        flick: FlickExport(dir: dir),
        device: {
          'ext': {flickPluginId: true},
        },
      );
      final l = l10n('de');
      seedDemo(app.store, l);
      await pumpApp(tester, app, size: const Size(412, 2000));
      app.launch.deliver(const OpenTab(AppTab.settings));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text(l.flickCopy),
        300,
        scrollable: find.descendant(of: find.byType(SettingsTab), matching: find.byType(Scrollable)).first,
      );
      await tester.tap(find.byWidgetPredicate((w) => w is AppSwitch && w.label == l.flickToday));
      await tester.pumpAndSettle();
      expect(app.settings.flick, isTrue);
      // Bleibt gespeichert (nur an diesem Gerät).
      expect(app.settings.toRow().containsKey('flick'), isFalse, reason: 'wird nicht synchronisiert');
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String?;
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
      // Die Symbole werden echt geschrieben – dafür muss die Zeit hier echt laufen.
      await tester.runAsync(() async {
        await tester.tap(find.text(l.flickCopy));
        for (var i = 0; i < 100 && copied == null; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
      });
      await tester.pumpAndSettle();
      expect(find.text(l.flickGuideIntro), findsOneWidget);
      expect(copied, contains('pick = "${dir.replaceAll(r'\', '/')}"'));
      for (final i in FlickIcon.values) {
        final f = File('${tmp.path}${Platform.pathSeparator}Icons${Platform.pathSeparator}${i.file}');
        expect(f.lengthSync(), greaterThan(1000), reason: i.file);
        expect(copied, contains('icon = "${f.path.replaceAll(r'\', '/')}"'));
      }
      // Danach geht die Anleitung auf – mit Schritten, Schalter und Beispielen.
      expect(find.byType(FlickGuidePage), findsOneWidget);
      expect(find.text(l.flickStep2), findsOneWidget);
      expect(find.text('addAufgabe'), findsOneWidget);
      expect(find.text('aufgabe …'), findsNothing);
      await tester.tap(find.byWidgetPredicate((w) => w is AppSwitch && w.label == l.flickToday).last);
      await tester.pumpAndSettle();
      expect(app.settings.flick, isFalse, reason: 'Schalter in der Anleitung ist derselbe');
      copied = null;
      await tester.runAsync(() async {
        await tester.tap(find.text(l.flickCopyAgain));
        for (var i = 0; i < 100 && copied == null; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
      });
      await tester.pumpAndSettle();
      expect(copied, contains('addAufgabe'));
      expect(find.text(l.flickCopied), findsOneWidget, reason: 'Knopf zeigt „kopiert“');
      await tester.tap(find.bySemanticsLabel(l.back).last);
      await tester.pumpAndSettle();
      expect(find.byType(FlickGuidePage), findsNothing);
      await finishApp(tester, app);
    });
  });
  group('Flick als Plugin', () {
    late Directory tmp;
    late String dir;
    setUp(() {
      tmp = Directory.systemTemp.createTempSync('flick_plugin_');
      dir = '${tmp.path}${Platform.pathSeparator}Flick${Platform.pathSeparator}Heute';
    });
    tearDown(() => tmp.deleteSync(recursive: true));

    Finder flickSection(AppLocalizations l) => find.text(l.flickCopy);

    Future<void> openSettings(WidgetTester tester) async {
      await tester.tap(find.bySemanticsLabel(l10n('de').settings).first);
      await tester.pumpAndSettle();
    }

    testWidgets('ohne Plugin: kein Abschnitt in den Optionen und kein Export', (tester) async {
      useFixedClock();
      final app = await makeServices(
        flick: FlickExport(dir: dir),
        device: {'flick': true, 'ext': {}},
      );
      final l = l10n('de');
      seedDemo(app.store, l);
      await pumpApp(tester, app, size: const Size(412, 3000));
      await openSettings(tester);
      expect(app.flickActive, isFalse);
      expect(flickSection(l), findsNothing);
      expect(find.text(l.flickHeading.toUpperCase()), findsNothing);
      // Auch ein alter Schalter „an“ schreibt ohne Plugin nichts.
      expect(app.flickEntries(l), isNull);
      expect(Directory(dir).existsSync(), isFalse);
      await finishApp(tester, app);
    });

    testWidgets('mit Plugin: Abschnitt wie bisher; aus bzw. entfernt ist er weg, Dateien werden gelöscht', (
      tester,
    ) async {
      useFixedClock();
      final app = await makeServices(
        flick: FlickExport(dir: dir),
        device: {
          'ext': {flickPluginId: true},
        },
      );
      final l = l10n('de');
      final plugin = app.catalog.byId(flickPluginId)!;
      seedDemo(app.store, l);
      await pumpApp(tester, app, size: const Size(412, 3000));
      await openSettings(tester);
      expect(app.flickActive, isTrue);
      expect(flickSection(l), findsOneWidget);
      expect(app.flickEntries(l), isNull, reason: '„Heutige Aufgaben für Flick“ ist noch aus');

      // Aus: Abschnitt weg, kein Export.
      app.setExtensionOn(plugin, false);
      await tester.pumpAndSettle();
      expect(flickSection(l), findsNothing);
      app.settings.updateDevice((s) => s.flick = true);
      expect(app.flickEntries(l), isNull);
      app.setExtensionOn(plugin, true);
      await tester.pumpAndSettle();
      expect(flickSection(l), findsOneWidget);
      expect(app.flickEntries(l), isNotEmpty);

      // Entfernen löscht, was der Export geschrieben hat, und setzt den Schalter zurück.
      await tester.runAsync(() async {
        await app.flick.push(app.flickEntries(l));
        expect(Directory(dir).listSync(), isNotEmpty, reason: 'heutige Aufgaben als Ordner');
        await app.removeExtension(plugin);
      });
      await tester.pumpAndSettle();
      expect(Directory(dir).parent.existsSync(), isFalse);
      expect(app.settings.isInstalled(flickPluginId), isFalse);
      expect(app.settings.flick, isFalse);
      expect(flickSection(l), findsNothing);
      await finishApp(tester, app);
    });

    testWidgets('Bestandsnutzer bekommen das Plugin beim Update automatisch', (tester) async {
      // Schalter war an.
      var app = await makeServices(
        flick: FlickExport(dir: dir),
        device: {'flick': true},
      );
      expect(app.settings.isOn(flickPluginId), isTrue);
      expect(app.flickActive, isTrue);
      app.dispose();

      // Schalter aus, aber schon Dateien geschrieben (z. B. Symbole kopiert).
      Directory(FlickExport(dir: dir).iconDir!).createSync(recursive: true);
      app = await makeServices(
        flick: FlickExport(dir: dir),
        device: {'flick': false},
      );
      expect(app.settings.isOn(flickPluginId), isTrue);
      app.dispose();

      // Einmal entschieden, bleibt es dabei: Entfernt wird nicht wieder installiert.
      app = await makeServices(
        flick: FlickExport(dir: dir),
        device: {'flick': true, 'ext': {}},
      );
      expect(app.settings.isInstalled(flickPluginId), isFalse);
      app.dispose();

      // Neu: nichts installiert – und das ist gespeichert.
      tmp.deleteSync(recursive: true);
      tmp.createSync();
      app = await makeServices(flick: FlickExport(dir: dir));
      expect(app.settings.extensions, isEmpty);
      expect(app.settings.extensionsKnown, isTrue);
      app.dispose();
      app = await makeServices(flick: FlickExport(dir: dir), keepPrefs: true);
      expect(app.settings.extensionsKnown, isTrue, reason: 'nach dem Neustart');
      app.dispose();

      // Nicht Windows (kein Ordner): kein Plugin, auch mit altem Schalter.
      app = await makeServices(device: {'flick': true});
      expect(app.settings.isInstalled(flickPluginId), isFalse);
      app.dispose();
    });
  });
}

/// Asset-Bündel für [FlickExport.writeIcons]: liefert je Asset andere, kurze Bytes und merkt sich die Aufrufe.
class _Bundle extends AssetBundle {
  final loads = <String>[];
  static List<int> bytes(String key) => [
    for (var i = 0; i < 4 + key.length; i++) (key.codeUnitAt(i % key.length) + i) & 0xff,
  ];

  @override
  Future<ByteData> load(String key) async {
    loads.add(key);
    return ByteData.sublistView(Uint8List.fromList(bytes(key)));
  }

  @override
  Future<T> loadStructuredData<T>(String key, Future<T> Function(String value) parser) async =>
      parser(await loadString(key));
}

/// Asset-Quelle, der [missing] fehlt (wie `rootBundle` bei einer nicht eingetragenen Datei).
class _MissingAsset extends CachingAssetBundle {
  _MissingAsset(this.missing);
  final String missing;

  @override
  Future<ByteData> load(String key) async =>
      key == missing ? throw FlutterError('Unable to load asset: "$key".') : ByteData(4);
}

/// Liefert jedes Asset als Sicht mitten in einen größeren Puffer (Bytes 1, 2, 3 zwischen Nullen).
class _SliceBundle extends AssetBundle {
  @override
  Future<ByteData> load(String key) async => ByteData.sublistView(Uint8List.fromList([0, 0, 1, 2, 3, 0, 0]), 2, 5);

  @override
  Future<T> loadStructuredData<T>(String key, Future<T> Function(String value) parser) => throw UnimplementedError();
}

/// Ein Bündel ohne Inhalt: jeder Zugriff wäre ein Fehler.
class _NoAssets extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) => throw StateError('nichts laden: $key');
}
