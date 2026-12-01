import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:todo_liste/data/settings_store.dart';

void main() {
  Future<SettingsStore> fresh([Map<String, Object> prefs = const {}]) async {
    SharedPreferences.resetStatic();
    SharedPreferences.setMockInitialValues(prefs);
    return SettingsStore(await SharedPreferences.getInstance());
  }

  /// Wie ein Neustart: dieselben gespeicherten Werte, aber neu gelesen.
  Future<SettingsStore> restart() async {
    SharedPreferences.resetStatic();
    return SettingsStore(await SharedPreferences.getInstance());
  }

  group('Speichern und neu laden', () {
    test('settings.v1: alle Benutzer-Einstellungen samt dirty und updatedAt', () async {
      final s = await fresh();
      s.update((s) {
        s.lang = 'fr';
        s.theme = 'wald';
        s.mode = AppMode.dark;
        s.raster = 30;
        s.dayStart = 7;
        s.dayEnd = 20;
        s.remind = false;
      });
      s.markLangUnsent();
      await Future<void>.delayed(Duration.zero);
      final r = await restart();
      expect(r.toRow(), s.toRow());
      expect((r.dirty, r.langUnsent), (true, true));
      expect(r.updatedAt, s.updatedAt);

      r.markSettingsClean(r.updatedAt);
      await Future<void>.delayed(Duration.zero);
      final again = await restart();
      expect((again.dirty, again.langUnsent), (false, false));
    });

    test('sync.v1: Modus, Zugang, Besitzer, Zeiger und unsent', () async {
      final s = await fresh();
      await s.setCloud(const CloudConfig('https://abc.supabase.co', 'key-1'));
      await s.adoptOwner('abc.supabase.co|u1');
      await s.setCursor('tasks', '2026-01-01T10:00:00.000Z');
      await s.addUnsent('remind_min');
      final r = await restart();
      expect(r.syncMode, SyncMode.cloud);
      expect((r.cloud?.url, r.cloud?.key, r.cloud?.host), ('https://abc.supabase.co', 'key-1', 'abc.supabase.co'));
      expect(r.owner, 'abc.supabase.co|u1');
      expect(r.pullCursor, {'tasks': '2026-01-01T10:00:00.000Z'});
      expect(r.unsent, {'remind_min'});
    });

    test('setCloud: Zeiger leer; unsent bleibt beim selben Server, fällt bei einem anderen weg', () async {
      final s = await fresh();
      await s.setCloud(const CloudConfig('https://abc.supabase.co', 'k'));
      await s.setCursor('tasks', 'x');
      await s.addUnsent('remind_min');
      await s.setCloud(const CloudConfig('https://abc.supabase.co/', 'k2'));
      expect(s.pullCursor, isEmpty);
      expect(s.unsent, {'remind_min'});
      await s.setCloud(const CloudConfig('https://xyz.supabase.co', 'k'));
      expect(s.unsent, isEmpty);
      expect((await restart()).unsent, isEmpty);
    });

    test('markSettingsClean: nur, wenn sich seit dem Hochladen nichts geändert hat', () async {
      final s = await fresh();
      s.update((s) => s.theme = 'wald');
      final pushed = s.updatedAt;
      s.update((s) => s.theme = 'ozean');
      s.markSettingsClean(pushed);
      expect(s.dirty, isTrue);
      s.markSettingsClean(s.updatedAt);
      expect(s.dirty, isFalse);
    });
  });

  group('mergeRemote', () {
    Future<SettingsStore> changed() async {
      final s = await fresh();
      s.update((s) => s.theme = 'wald');
      return s;
    }

    Map<String, Object?> row(DateTime at) => {'theme': 'ozean', 'raster': 30, 'updated_at': at.toIso8601String()};

    test('Server älter: nichts übernehmen, dirty bleibt', () async {
      final s = await changed();
      expect(s.mergeRemote(row(s.updatedAt.subtract(const Duration(seconds: 1)))), isFalse);
      expect((s.theme, s.dirty), ('wald', true));
    });

    test('Server gleich alt: nichts übernehmen, dirty bleibt', () async {
      final s = await changed();
      expect(s.mergeRemote(row(s.updatedAt)), isFalse);
      expect((s.theme, s.dirty), ('wald', true));
    });

    test('Server neuer bei lokalem dirty: übernommen, dirty weg, übersteht den Neustart', () async {
      final s = await changed();
      final at = s.updatedAt.add(const Duration(seconds: 1));
      expect(s.mergeRemote(row(at)), isTrue);
      expect((s.theme, s.raster, s.dirty, s.updatedAt), ('ozean', 30, false, at));
      await Future<void>.delayed(Duration.zero);
      final r = await restart();
      expect((r.theme, r.dirty, r.updatedAt), ('ozean', false, at));
    });
  });

  group('Sprache aus dem Installer', () {
    late Directory dir;
    setUp(() async => dir = await Directory.systemTemp.createTemp('settings-test-'));
    tearDown(() => dir.delete(recursive: true));

    File file([List<int>? bytes]) {
      final f = File('${dir.path}${Platform.pathSeparator}install-language.txt');
      if (bytes != null) f.writeAsBytesSync(bytes);
      return f;
    }

    test('Datei fehlt → null', () => expect(SettingsStore.langFromFile(file()), isNull));

    test('gültiger Code mit Zeilenumbruch und BOM', () {
      expect(SettingsStore.langFromFile(file('it\r\n'.codeUnits)), 'it');
      expect(SettingsStore.langFromFile(file([0xEF, 0xBB, 0xBF, ...'fr'.codeUnits])), 'fr');
    });

    test('unbekannter Code, Name statt Code, leere Datei → null', () {
      expect(SettingsStore.langFromFile(file('pt'.codeUnits)), isNull);
      expect(SettingsStore.langFromFile(file('German'.codeUnits)), isNull);
      expect(SettingsStore.langFromFile(file(const [])), isNull);
    });

    test('kein gültiges UTF-8 → null statt Fehler', () {
      expect(SettingsStore.langFromFile(file(const [0xC3, 0x28])), isNull);
    });

    test('Ordner statt Datei → null', () {
      expect(SettingsStore.langFromFile(File(dir.path)), isNull);
    });
  });
}
