import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter_test/flutter_test.dart';
import 'package:todo_liste/data/db_location.dart';
import 'package:todo_liste/data/local_db.dart';
import 'package:todo_liste/data/store.dart';
import 'package:todo_liste/util/dates.dart';

/// Ablageort der lokalen Datenbank, Übernahme vom alten Ort und Schutz vor einer zu neuen Datei
/// (Befunde DAT08-1, CONF-2, DAT09-1, DAT10-1).
void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  group('Ablageort', () {
    test('Windows: bei den App-Daten des Geräts, nicht in Dokumente', () {
      const env = {'LOCALAPPDATA': r'C:\Users\Max\AppData\Local', 'USERPROFILE': r'C:\Users\Max'};
      expect(dbPlace(os: 'windows', env: env, debug: false), (
        dir: r'C:\Users\Max\AppData\Local\at.todoliste\todo_liste',
        name: 'todo_liste',
      ));
    });

    test('Linux: XDG_DATA_HOME, sonst ~/.local/share', () {
      expect(dbPlace(os: 'linux', env: const {'XDG_DATA_HOME': '/daten', 'HOME': '/home/max'}, debug: false), (
        dir: '/daten/at.todoliste.todo_liste',
        name: 'todo_liste',
      ));
      expect(
        dbPlace(os: 'linux', env: const {'HOME': '/home/max'}, debug: false).dir,
        '/home/max/.local/share/at.todoliste.todo_liste',
      );
    });

    test('Debug-Build: eigener Ordner und eigener Dateiname – nie die echten Daten', () {
      expect(dbPlace(os: 'windows', env: const {'LOCALAPPDATA': r'C:\L'}, debug: true), (
        dir: r'C:\L\at.todoliste\todo_liste_debug',
        name: 'todo_liste_debug',
      ));
      expect(dbPlace(os: 'linux', env: const {'HOME': '/h'}, debug: true), (
        dir: '/h/.local/share/at.todoliste.todo_liste.debug',
        name: 'todo_liste_debug',
      ));
      // Auch ohne Ordner (Android, fehlende Variable) bleibt der Name getrennt.
      expect(dbPlace(os: 'android', env: const {}, debug: true), (dir: null, name: 'todo_liste_debug'));
      expect(dbPlace(os: 'windows', env: const {}, debug: true).name, 'todo_liste_debug');
      // Die Tests selbst laufen als Debug-Build.
      expect(kDebugMode, isTrue);
    });

    test('Android: wie bisher (Vorgabe von drift_flutter, privater Ordner der App)', () {
      expect(dbPlace(os: 'android', env: const {}, debug: false), (dir: null, name: 'todo_liste'));
    });

    test('Windows: der frühere Ort (Dokumente) wird gefunden', () {
      final dir = windowsDocumentsDir();
      expect(dir, isNotNull);
      expect(Directory(dir!).existsSync(), isTrue);
    }, skip: !Platform.isWindows);
  });

  group('Übernahme vom alten Ort', () {
    late Directory tmp, from, to;
    setUp(() {
      tmp = Directory.systemTemp.createTempSync('db_location_test');
      from = Directory('${tmp.path}${Platform.pathSeparator}Dokumente')..createSync();
      to = Directory('${tmp.path}${Platform.pathSeparator}AppData${Platform.pathSeparator}todo_liste');
    });
    tearDown(() => tmp.deleteSync(recursive: true));

    File file(Directory d, String name) => File('${d.path}${Platform.pathSeparator}$name');

    /// Eine echte Datei mit einer Aufgabe, wie sie die App bisher in Dokumente angelegt hat.
    Future<void> oldDatabase() async {
      final db = LocalDb(NativeDatabase(file(from, 'todo_liste.sqlite')));
      final s = Store(db);
      await s.load();
      s.ensureDefaultCategories([(name: 'Aufgabe', color: '#34C38F', offset: 0)]);
      s.addTask(title: 'Von früher', categoryId: s.categories.single.id, dueDate: today(), dueTime: null, subs: []);
      await s.flush();
      await s.refreshPending();
      await db.close();
    }

    test('Erster Start: kopiert die Datei, die alte bleibt unverändert liegen', () async {
      await oldDatabase();
      final before = file(from, 'todo_liste.sqlite').readAsBytesSync();

      expect(await adoptOldDatabase(from: from, to: to, name: 'todo_liste'), isTrue);

      expect(file(from, 'todo_liste.sqlite').readAsBytesSync(), before, reason: 'kopiert, nicht verschoben');
      expect(file(to, 'todo_liste.sqlite.copy').existsSync(), isFalse);
      final db = LocalDb(NativeDatabase(file(to, 'todo_liste.sqlite')));
      final s = Store(db);
      await s.load();
      expect(s.tasks.single.title, 'Von früher');
      s.addTask(title: 'Neu', categoryId: s.categories.single.id, dueDate: today(), dueTime: null, subs: []);
      await s.flush();
      await s.refreshPending();
      await db.close();
      expect(file(from, 'todo_liste.sqlite').readAsBytesSync(), before, reason: 'die alte Datei wird nie geändert');

      // Zweiter Start: Es gibt die neue Datei schon – nichts wird überschrieben.
      expect(await adoptOldDatabase(from: from, to: to, name: 'todo_liste'), isFalse);
      final again = Store(LocalDb(NativeDatabase(file(to, 'todo_liste.sqlite'))));
      await again.load();
      expect(again.tasks.map((t) => t.title).toSet(), {'Von früher', 'Neu'});
      await again.db.close();
    });

    test('Abgebrochene Kopie: beim nächsten Start neu, Reste werden ersetzt', () async {
      await oldDatabase();
      to.createSync(recursive: true);
      file(to, 'todo_liste.sqlite.copy').writeAsStringSync('halb');
      file(to, 'todo_liste.sqlite-journal').writeAsStringSync('alt');

      expect(await adoptOldDatabase(from: from, to: to, name: 'todo_liste'), isTrue);
      expect(file(to, 'todo_liste.sqlite-journal').existsSync(), isFalse);
      expect(file(to, 'todo_liste.sqlite').readAsBytesSync(), file(from, 'todo_liste.sqlite').readAsBytesSync());
    });

    test('Keine alte Datei: nichts zu tun, die App legt eine neue an', () async {
      expect(await adoptOldDatabase(from: from, to: to, name: 'todo_liste'), isFalse);
      expect(file(to, 'todo_liste.sqlite').existsSync(), isFalse);
    });

    test('Debug-Name: die echte Datei wird nicht übernommen', () async {
      await oldDatabase();
      expect(await adoptOldDatabase(from: from, to: to, name: 'todo_liste_debug'), isFalse);
    });
  });

  test('Datei von einer neueren App-Version: nicht öffnen und nichts daran ändern', () async {
    final tmp = Directory.systemTemp.createTempSync('db_location_test');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final f = File('${tmp.path}${Platform.pathSeparator}todo_liste.sqlite');
    final newer = LocalDb(NativeDatabase(f));
    final ns = Store(newer);
    await ns.load();
    await ns.refreshPending();
    await newer.customStatement('PRAGMA user_version = 99');
    await newer.close();

    for (var i = 0; i < 2; i++) {
      final db = LocalDb(NativeDatabase(f));
      await expectLater(Store(db).load(), throwsA(isA<DatabaseTooNew>()), reason: 'auch beim zweiten Mal');
      await db.close();
    }
  });
}
