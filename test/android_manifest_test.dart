// Prüft Eigenschaften des Android-Manifests, die sonst nur beim Lesen auffallen (es gibt keine
// Kotlin-Tests): wer von außen erreichbar ist, welche Berechtigungen die App will, was der
// Installer lesen darf – und dass die Widgets einen Zeit- oder Zeitzonenwechsel mitbekommen.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

final _manifest = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();

/// Alle Komponenten (`<activity …>`, `<receiver …>` …) mit ihrem ganzen Block.
Map<String, String> _components() {
  final out = <String, String>{};
  final start = RegExp(r'<(activity|receiver|service|provider)\b([^>]*?)(/?)>', dotAll: true);
  for (final m in start.allMatches(_manifest)) {
    final name = RegExp(r'android:name="([^"]+)"').firstMatch(m.group(2)!)!.group(1)!;
    if (m.group(3) == '/') {
      out[name] = m.group(0)!;
    } else {
      final end = _manifest.indexOf('</${m.group(1)}>', m.end);
      out[name] = _manifest.substring(m.start, end);
    }
  }
  return out;
}

void main() {
  test('nur die Start-Activity ist für andere Apps erreichbar', () {
    final exported = [
      for (final e in _components().entries)
        if (e.value.contains('android:exported="true"')) e.key,
    ];
    expect(exported, ['at.todoliste.todo_liste.MainActivity']);
  });

  test('Berechtigungen sind genau die bekannten', () {
    final perms = RegExp(r'<uses-permission android:name="([^"]+)"')
        .allMatches(_manifest)
        .map((m) => m.group(1))
        .toSet();
    expect(perms, {
      'android.permission.INTERNET',
      'android.permission.POST_NOTIFICATIONS',
      'android.permission.RECEIVE_BOOT_COMPLETED',
      'android.permission.SCHEDULE_EXACT_ALARM',
      'android.permission.REQUEST_INSTALL_PACKAGES',
    });
  });

  test('der Installer darf nur den Update-Ordner im Cache lesen', () {
    final paths = File('android/app/src/main/res/xml/update_paths.xml').readAsStringSync();
    final entries = RegExp(r'<(\w+-path)\b[^>]*>').allMatches(paths).map((m) => m.group(0)).toList();
    expect(entries, ['<cache-path name="updates" path="updates/" />']);
  });

  test('Widgets zeichnen nach verstellter Uhrzeit oder Zeitzone neu', () {
    final refresh = _components()['.widgets.WidgetRefreshReceiver']!;
    expect(refresh, contains('android.intent.action.TIME_SET'));
    expect(refresh, contains('android.intent.action.TIMEZONE_CHANGED'));
  });
}
