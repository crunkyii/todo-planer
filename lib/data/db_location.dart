import 'dart:ffi';
import 'dart:io';

import 'package:flutter/foundation.dart';

/// Wo die lokale Datenbank liegt (Befunde DAT08-1, CONF-2).
///
/// Unter Windows und Linux lag sie früher im Dokumente-Ordner (Vorgabe von `drift_flutter`). Der
/// wird oft von OneDrive & Co. abgeglichen – die Daten landeten so auch im lokalen Modus in einer
/// Cloud, und Sync-Programme sperren die offene Datei. Jetzt liegt sie bei den App-Daten des
/// Geräts, die nicht abgeglichen werden:
/// - Windows: `%LOCALAPPDATA%\at.todoliste\todo_liste\todo_liste.sqlite`
/// - Linux: `$XDG_DATA_HOME` (sonst `~/.local/share`)`/at.todoliste.todo_liste/todo_liste.sqlite`
/// - Android: wie bisher im privaten Ordner der App ([dir] `null` = Vorgabe von `drift_flutter`).
///
/// Debug-Builds (`flutter run`, Tests auf dem Gerät) haben eigene Namen (`todo_liste_debug`,
/// `….debug`) und fassen die echten Daten nie an – auch nicht zum Übernehmen.
typedef DbPlace = ({String? dir, String name});

const _company = 'at.todoliste';
const _app = 'todo_liste';

/// Ordner und Dateiname (ohne `.sqlite`) für [os] (`Platform.operatingSystem`) mit den
/// Umgebungsvariablen [env]. Fehlt die nötige Variable, gilt die Vorgabe von `drift_flutter`.
DbPlace dbPlace({required String os, required Map<String, String> env, required bool debug}) {
  final name = debug ? '${_app}_debug' : _app;
  String? v(String key) => (env[key]?.isEmpty ?? true) ? null : env[key];
  final home = v('HOME');
  final base = switch (os) {
    'windows' => v('LOCALAPPDATA'),
    'linux' => v('XDG_DATA_HOME') ?? (home == null ? null : '$home/.local/share'),
    _ => null,
  };
  final dir = base == null
      ? null
      : os == 'windows'
      ? '$base\\$_company\\$name'
      : '$base/$_company.$_app${debug ? '.debug' : ''}';
  return (dir: dir, name: name);
}

/// Der Ort für diese App: Ordner anlegen und – nur im echten Build – die Datenbank vom früheren
/// Ort übernehmen ([adoptOldDatabase]). Gibt den Pfad der Datei zurück.
Future<String> prepareDbFile(DbPlace place) async {
  final dir = Directory(place.dir!);
  await dir.create(recursive: true);
  if (!kDebugMode) {
    final old = await _oldDocumentsDir();
    if (old != null) await adoptOldDatabase(from: Directory(old), to: dir, name: place.name);
  }
  return '${dir.path}${Platform.pathSeparator}${place.name}.sqlite';
}

/// Übernimmt die Datenbank [name] aus [from] nach [to], falls es dort noch keine gibt. Kopiert
/// nur – die alte Datei bleibt liegen (Sicherung, und eine ältere App-Version findet sie noch).
/// Erst unter einem vorläufigen Namen kopiert, dann umbenannt: Bricht das Kopieren ab, gilt beim
/// nächsten Start nichts als übernommen, und es wird neu kopiert.
Future<bool> adoptOldDatabase({required Directory from, required Directory to, required String name}) async {
  final sep = Platform.pathSeparator;
  final target = File('${to.path}$sep$name.sqlite');
  if (await target.exists()) return false;
  final old = File('${from.path}$sep$name.sqlite');
  if (!await old.exists()) return false;
  await to.create(recursive: true);
  // Das Rücksetz-Protokoll einer unterbrochenen Änderung gehört zur Datei – mitnehmen, alte
  // Reste eines abgebrochenen Versuchs entfernen.
  for (final suffix in const ['-journal', '-wal']) {
    final src = File('${old.path}$suffix'), dst = File('${target.path}$suffix');
    if (await src.exists()) {
      await src.copy(dst.path);
    } else if (await dst.exists()) {
      await dst.delete();
    }
  }
  final tmp = File('${target.path}.copy');
  await old.copy(tmp.path);
  await tmp.rename(target.path);
  return true;
}

/// Der Dokumente-Ordner, wie ihn `drift_flutter` (über `path_provider`) bisher benutzt hat.
Future<String?> _oldDocumentsDir() async {
  try {
    if (Platform.isWindows) return windowsDocumentsDir();
    if (Platform.isLinux) {
      final r = await Process.run('xdg-user-dir', const ['DOCUMENTS']);
      final path = (r.stdout as String).split('\n').first.trim();
      return r.exitCode == 0 && path.isNotEmpty ? path : null;
    }
  } on Object catch (e) {
    debugPrint('Früherer Ort der Datenbank nicht lesbar: ${e.runtimeType}');
  }
  return null;
}

/// `SHGetKnownFolderPath(FOLDERID_Documents)` – wie `path_provider` unter Windows, ohne Paket.
String? windowsDocumentsDir() {
  final shell = DynamicLibrary.open('shell32.dll'), ole = DynamicLibrary.open('ole32.dll');
  final known = shell
      .lookupFunction<
        Int32 Function(Pointer<Uint8>, Uint32, IntPtr, Pointer<Pointer<Uint16>>),
        int Function(Pointer<Uint8>, int, int, Pointer<Pointer<Uint16>>)
      >('SHGetKnownFolderPath');
  final alloc = ole.lookupFunction<Pointer<Void> Function(IntPtr), Pointer<Void> Function(int)>('CoTaskMemAlloc');
  final free = ole.lookupFunction<Void Function(Pointer<Void>), void Function(Pointer<Void>)>('CoTaskMemFree');
  final id = alloc(16).cast<Uint8>();
  final out = alloc(sizeOf<IntPtr>()).cast<Pointer<Uint16>>();
  if (id == nullptr || out == nullptr) return null;
  try {
    // FOLDERID_Documents {FDD39AD0-238F-46AF-ADB4-6C85480369C7}, wie es im Speicher liegt.
    id.asTypedList(16).setAll(0, const [
      0xD0,
      0x9A,
      0xD3,
      0xFD,
      0x8F,
      0x23,
      0xAF,
      0x46,
      0xAD,
      0xB4,
      0x6C,
      0x85,
      0x48,
      0x03,
      0x69,
      0xC7,
    ]);
    out.value = nullptr;
    final ok = known(id, 0, 0, out) == 0;
    final text = out.value;
    try {
      if (!ok || text == nullptr) return null;
      final units = <int>[];
      for (var i = 0; text[i] != 0; i++) {
        units.add(text[i]);
      }
      return String.fromCharCodes(units);
    } finally {
      // Auch bei einem Fehler freigeben (so verlangt es die Windows-Doku).
      free(text.cast());
    }
  } finally {
    free(id.cast());
    free(out.cast());
  }
}
