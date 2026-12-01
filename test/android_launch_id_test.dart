// Sicherheitsnetz: Kann flutter die gebaute APK nicht lesen (aapt scheitert), leitet es App-ID und
// Start-Activity aus dem Quelltext ab (flutter_tools: AndroidApk.fromAndroidProject). Dieser Test
// rechnet genauso und stellt sicher, dass dabei nie die ID der echten App herauskommt.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Rückfall von flutter ohne lesbare APK startet die Test-Kopie, nie die echte App', () {
    final gradle = File('android/app/build.gradle.kts').readAsStringSync();
    final manifest = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();

    // Gleiches Muster wie flutter_tools (project.dart, _androidNamespacePattern): gierig, also der
    // letzte `namespace = "…"`-Treffer nach `android {`.
    final namespace = RegExp('android {[\\S\\s]+namespace\\s*=?\\s*[\'"](.+)[\'"]').firstMatch(gradle)?.group(1);
    expect(namespace, 'at.todoliste.todo_liste.debug');
    expect(manifest, isNot(contains('package=')), reason: 'package= hätte Vorrang vor dem Namespace');

    // Die Start-Activity (MAIN + LAUNCHER) muss voll ausgeschrieben sein, sonst zeigt
    // `<id>/.MainActivity` auf eine Klasse im Paket der Test-ID, die es nicht gibt.
    final launcher = RegExp(
      r'<activity\s[^>]*android:name="([^"]+)"[^>]*>(?:(?!</activity>)[\s\S])*android\.intent\.category\.LAUNCHER',
    ).firstMatch(manifest)?.group(1);
    expect(launcher, 'at.todoliste.todo_liste.MainActivity');
    expect(File('android/app/src/main/kotlin/at/todoliste/todo_liste/MainActivity.kt').existsSync(), isTrue);

    // Und die Debug-Version hat wirklich diese ID.
    expect(gradle, contains('applicationIdSuffix = ".debug"'));
  });
}
