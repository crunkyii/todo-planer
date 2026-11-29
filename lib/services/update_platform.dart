import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'update_manifest.dart';

/// Der letzte Schritt eines Updates – das Einzige, worin sich Windows und Android unterscheiden.
/// Prüfen, Laden und die Signaturprüfung macht für beide der `Updater`.
abstract class UpdatePlatform {
  /// Die Datei für dieses Gerät; `null`, wenn das Release keine dafür hat.
  UpdateFile? fileOf(UpdateManifest manifest);

  /// Was für diese Datei unterschrieben sein muss (siehe [signedMessage]).
  List<int> message(String version, List<int> sha256);

  /// Unter diesem Namen wird der Download gespeichert.
  String fileName(String version);

  /// Ordner für den Download.
  Future<Directory> downloadDir();

  /// Muss der Nutzer die Installation im Fenster des Systems bestätigen?
  bool get asksUser;

  /// Vor dem Download: Darf die App überhaupt installieren? `false` = der Nutzer hat abgelehnt.
  Future<bool> prepare();

  /// Startet die geprüfte Datei. `false` = der Nutzer hat abgebrochen, die App läuft weiter.
  Future<bool> launch(File file);
}

/// Windows: Der Installer läuft ohne Fragen und ersetzt die App.
class WindowsUpdate implements UpdatePlatform {
  const WindowsUpdate({this._tempDir, this._launch});

  static const _tempPrefix = 'todo-planer-update-';

  final Future<Directory> Function()? _tempDir;
  final Future<void> Function(String installer)? _launch;

  /// Nur die mit dem Installer installierte App aktualisiert sich selbst – daneben liegt dann
  /// `unins000.exe`. Entpackte ZIPs und Entwickler-Builds bleiben unberührt.
  static bool get installed => Platform.isWindows && installedAt(Platform.resolvedExecutable);

  /// Liegt neben [exePath] der Uninstaller des Installers?
  @visibleForTesting
  static bool installedAt(String exePath) =>
      File('${File(exePath).parent.path}${Platform.pathSeparator}unins000.exe').existsSync();

  /// Ablage der Downloads: `%LOCALAPPDATA%\ToDo Planer\updates`. Der Ordner gehört sicher nur dem
  /// Benutzer – `%TEMP%` kann auf einen gemeinsam beschreibbaren Ordner zeigen (z. B. `C:\Temp`), dort
  /// könnte ein anderer Benutzer den geprüften Installer vor dem Start austauschen.
  /// Ohne `LOCALAPPDATA` bleibt nur der Temp-Ordner.
  static Directory updatesRoot([Map<String, String>? env]) {
    final base = (env ?? Platform.environment)['LOCALAPPDATA'];
    if (base == null || base.isEmpty) return Directory.systemTemp;
    final sep = Platform.pathSeparator;
    return Directory('$base${sep}ToDo Planer${sep}updates');
  }

  /// Neuer, leerer Ordner für einen Download unter [updatesRoot].
  static Future<Directory> newDownloadDir([Map<String, String>? env]) async {
    final root = await updatesRoot(env).create(recursive: true);
    return root.createTemp(_tempPrefix);
  }

  /// Räumt die Installer früherer Updates weg (sie liegen nach dem Neustart noch da) – auch die
  /// älterer Versionen im Temp-Ordner. Je Ordner einzeln: Der gerade benutzte Installer läuft beim
  /// ersten Start oft noch – er darf das Aufräumen der übrigen nicht verhindern. Der Start der App
  /// hängt nicht daran ([env] und [temp] für Tests).
  static void removeOldDownloads({Map<String, String>? env, Directory? temp}) {
    for (final root in {updatesRoot(env).path, (temp ?? Directory.systemTemp).path}) {
      final List<FileSystemEntity> entries;
      try {
        entries = Directory(root).listSync();
      } on Object catch (e) {
        // Nie angelegt oder nicht lesbar – dann eben beim nächsten Start.
        debugPrint('Alte Updates nicht aufgeräumt: ${e.runtimeType}');
        continue;
      }
      for (final e in entries) {
        if (e is! Directory || !e.path.split(Platform.pathSeparator).last.startsWith(_tempPrefix)) continue;
        try {
          e.deleteSync(recursive: true);
        } on Object catch (err) {
          // Gesperrt oder schon weg – dann eben beim nächsten Start.
          debugPrint('Altes Update nicht gelöscht: ${err.runtimeType}');
        }
      }
    }
  }

  @override
  UpdateFile? fileOf(UpdateManifest manifest) => manifest.windows;

  @override
  List<int> message(String version, List<int> sha256) => signedMessage(version, sha256);

  @override
  String fileName(String version) => 'todo-planer-$version-setup.exe';

  @override
  Future<Directory> downloadDir() => _tempDir?.call() ?? newDownloadDir();

  @override
  bool get asksUser => false;

  @override
  Future<bool> prepare() async => true;

  @override
  Future<bool> launch(File file) async {
    await (_launch ?? _runInstaller)(file.path);
    return true;
  }

  /// Startet den Installer ohne Fragen (nur ein Fortschrittsfenster) und beendet die App,
  /// damit ihre Dateien ersetzt werden können (offene Änderungen schreibt vorher
  /// `Updater.beforeLaunch` weg). Der Installer startet danach die neue Version.
  static Future<void> _runInstaller(String installer) async {
    await Process.start(installer, const ['/SILENT', '/NOCANCEL', '/NORESTART'], mode: ProcessStartMode.detached);
    exit(0);
  }
}

/// Android: Die App übergibt die geprüfte APK an den Installer des Systems; dort tippt der Nutzer
/// auf „Aktualisieren“. Die Gegenseite ist `AppUpdate.kt`.
class AndroidUpdate implements UpdatePlatform {
  const AndroidUpdate([this._channel = const MethodChannel('todo_liste/update')]);

  final MethodChannel _channel;

  /// Ist das die veröffentlichte App (richtige App-ID, mit dem Release-Schlüssel signiert)?
  Future<bool> isReleaseApp() async {
    final info = await _channel.invokeMapMethod<String, Object?>('info');
    return info?['package'] == releaseAppId && info?['cert'] == releaseCertSha256;
  }

  /// Räumt die APKs früherer Updates aus dem Cache der App.
  Future<void> removeOldDownloads() async {
    final dir = await downloadDir();
    await for (final e in dir.list()) {
      await e.delete(recursive: true);
    }
  }

  @override
  UpdateFile? fileOf(UpdateManifest manifest) => manifest.android;

  @override
  List<int> message(String version, List<int> sha256) => signedMessage(version, sha256, android: true);

  @override
  String fileName(String version) => 'todo-planer-$version.apk';

  /// Ein Ordner im Cache der App – nur ihn gibt der FileProvider an den Installer weiter.
  @override
  Future<Directory> downloadDir() async =>
      Directory((await _channel.invokeMethod<String>('dir'))!).create(recursive: true);

  @override
  bool get asksUser => true;

  /// Fehlt die Erlaubnis „Unbekannte Apps installieren“, öffnet Android die Seite dafür und die App
  /// wartet, bis der Nutzer zurückkommt.
  @override
  Future<bool> prepare() async =>
      await _channel.invokeMethod<bool>('canInstall') == true ||
      await _channel.invokeMethod<bool>('requestPermission') == true;

  /// Öffnet den Installer. Bestätigt der Nutzer, ersetzt Android die App und beendet sie dabei –
  /// eine Antwort kommt also nur, wenn er abgebrochen hat oder ein Installer „OK“ meldet, ohne die
  /// App zu ersetzen (beides `false`: das Update bleibt bereit), oder wenn Android die APK nicht
  /// installieren konnte (Fehler).
  @override
  Future<bool> launch(File file) async {
    await _untilVisible();
    return await _channel.invokeMethod<bool>('install', file.path) == true;
  }

  /// Wartet, bis die App im Vordergrund ist. Der Download kann dauern; wechselt der Nutzer derweil in
  /// eine andere App, sperrt Android ab Version 10 den Start des Installers aus dem Hintergrund still
  /// und meldet „abgebrochen“ – die geprüfte APK wäre umsonst geladen.
  static Future<void> _untilVisible() async {
    final state = WidgetsBinding.instance.lifecycleState;
    if (state == null || state == AppLifecycleState.resumed) return;
    final watch = _Resumed();
    WidgetsBinding.instance.addObserver(watch);
    try {
      await watch.visible.future;
    } finally {
      WidgetsBinding.instance.removeObserver(watch);
    }
  }
}

class _Resumed with WidgetsBindingObserver {
  final visible = Completer<void>();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !visible.isCompleted) visible.complete();
  }
}
