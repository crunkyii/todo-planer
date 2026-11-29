// Prüfungen der Release-Werkzeuge (tool/release/sign.dart), ohne Schlüssel und ohne Dateien.
import 'package:flutter_test/flutter_test.dart';
import 'package:todo_liste/services/update_manifest.dart';
import 'package:todo_liste/services/updater.dart';

import '../tool/release/sign.dart' as sign;

void main() {
  group('Ablageort des Signier-Schlüssels', () {
    test('eigener Ort: getrimmt, absolut und außerhalb des Arbeitsordners', () {
      final f = sign.keyFile(
        env: {'TODO_PLANER_SIGNING_KEY': r'  D:\keys\update.key '},
        windows: true,
        workDir: r'C:\src\todo-planer',
      );
      expect(f.path, r'D:\keys\update.key');
      for (final bad in ['keys/update.key', '~/.todo-planer/update.key', r'"C:\keys\update.key"']) {
        expect(
          () => sign.keyFile(env: {'TODO_PLANER_SIGNING_KEY': bad}, windows: true, workDir: r'C:\src\x'),
          throwsStateError,
          reason: bad,
        );
      }
      expect(
        () => sign.keyFile(
          env: {'TODO_PLANER_SIGNING_KEY': r'c:/SRC/todo-planer/keys/update.key'},
          windows: true,
          workDir: r'C:\src\todo-planer',
        ),
        throwsStateError,
      );
      expect(
        () => sign.keyFile(env: {'TODO_PLANER_SIGNING_KEY': '/repo/k.key'}, windows: false, workDir: '/repo'),
        throwsStateError,
      );
    });

    test('Benutzerordner nach Plattform, leer gilt wie fehlend', () {
      expect(
        sign.keyFile(env: {'USERPROFILE': r'C:\Users\Max', 'HOME': '/x'}, windows: true).path,
        r'C:\Users\Max\.todo-planer\update-signing.key',
      );
      // Unter Linux/WSL zählt nur HOME, auch wenn USERPROFILE durchgereicht ist.
      expect(
        sign.keyFile(env: {'USERPROFILE': r'C:\Users\Max', 'HOME': '/home/max'}, windows: false).path,
        '/home/max/.todo-planer/update-signing.key',
      );
      expect(() => sign.keyFile(env: {'USERPROFILE': '', 'HOME': '/x'}, windows: true), throwsStateError);
      expect(() => sign.keyFile(env: {'TODO_PLANER_SIGNING_KEY': ' ', 'HOME': ''}, windows: false), throwsStateError);
    });
  });

  group('Release-Dateien', () {
    test('Version ohne Bau-Nummer', () {
      sign.checkReleaseVersion('1.8.0');
      expect(() => sign.checkReleaseVersion('1.8.0+12'), throwsArgumentError);
      expect(() => sign.checkReleaseVersion('1.8'), throwsArgumentError);
    });

    test('Dateiname muss zur Version passen', () {
      sign.checkReleaseName('build/dist/todo-planer-1.8.0-setup.exe', '1.8.0', android: false);
      sign.checkReleaseName('build/dist/todo-planer-1.8.0.apk', '1.8.0', android: true);
      expect(
        () => sign.checkReleaseName('build/dist/todo-planer-1.7.0-setup.exe', '1.8.0', android: false),
        throwsArgumentError,
      );
      expect(() => sign.checkReleaseName('build/dist/a%41 b.exe', '1.8.0', android: false), throwsArgumentError);
      expect(() => sign.checkReleaseName('build/dist/todo-planer-1.8.0.apk', '1.8.0', android: false), throwsArgumentError);
    });

    test('Größe: leer oder über der Grenze der App wird abgelehnt', () {
      expect(Updater.maxInstallerBytes, maxUpdateBytes);
      sign.checkUpdateSize('x', 1);
      sign.checkUpdateSize('x', maxUpdateBytes);
      expect(() => sign.checkUpdateSize('x', 0), throwsStateError);
      expect(() => sign.checkUpdateSize('x', maxUpdateBytes + 1), throwsStateError);
    });
  });
}
