// Signiert den Windows-Installer und die Android-APK für das Auto-Update und schreibt `latest.json`.
//
//   dart run tool/release/sign.dart keygen [--neu]
//       Erzeugt einmalig das Schlüsselpaar. Der private Schlüssel landet außerhalb des Repos
//       (siehe [keyFile]), der öffentliche wird ausgegeben und gehört in `lib/services/update_manifest.dart`.
//       Ist dort schon ein Schlüssel eingetragen, nur mit `--neu` – ein neuer Schlüssel sperrt alle
//       installierten Apps vom Update aus.
//
//   dart run tool/release/sign.dart sign <installer.exe> <version> [<app.apk>]
//       Schreibt `latest.json` neben den Installer. Mit APK bekommt die Datei zusätzlich den Eintrag
//       `android`; ohne ihn finden Android-Apps in diesem Release kein Update.
//
// Der private Schlüssel darf nie ins Repo, in ein Log oder in eine Ausgabe.
import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:todo_liste/services/update_manifest.dart';

import 'entry.dart';

final _ed = Ed25519();

/// Ablageort des privaten Schlüssels: `TODO_PLANER_SIGNING_KEY` oder `~/.todo-planer/update-signing.key`.
/// Ein eigener Ort muss ein absoluter Pfad außerhalb des Arbeitsordners (des Repos) sein.
File keyFile({Map<String, String>? env, bool? windows, String? workDir}) {
  env ??= Platform.environment;
  windows ??= Platform.isWindows;
  final sep = windows ? r'\' : '/';
  final custom = env['TODO_PLANER_SIGNING_KEY']?.trim();
  if (custom != null && custom.isNotEmpty) {
    final file = File(custom);
    if (!_isAbsolute(custom, windows: windows)) {
      throw StateError('TODO_PLANER_SIGNING_KEY muss ein absoluter Pfad sein (ohne ~ und Anführungszeichen): $custom');
    }
    final dir = workDir ?? Directory.current.path;
    if (_isInside(custom, dir, windows: windows)) {
      throw StateError('TODO_PLANER_SIGNING_KEY liegt im Arbeitsordner $dir – der Schlüssel gehört nicht ins Repo.');
    }
    return file;
  }
  // Leer gilt wie nicht gesetzt; unter Linux/WSL zählt nur HOME, auch wenn USERPROFILE durchgereicht ist.
  final home = (windows ? env['USERPROFILE'] : env['HOME'])?.trim();
  if (home == null || home.isEmpty) {
    throw StateError('Kein Benutzerordner gefunden – TODO_PLANER_SIGNING_KEY setzen.');
  }
  return File('$home$sep.todo-planer${sep}update-signing.key');
}

bool _isAbsolute(String path, {required bool windows}) =>
    windows ? RegExp(r'^([A-Za-z]:[\\/]|\\\\)').hasMatch(path) : path.startsWith('/');

/// Liegt [path] in [dir] (oder ist es)? Unter Windows ohne Rücksicht auf Groß/Klein und `/` statt `\`.
bool _isInside(String path, String dir, {required bool windows}) {
  final sep = windows ? r'\' : '/';
  String norm(String p) {
    var n = windows ? p.replaceAll('/', sep).toLowerCase() : p;
    while (n.length > 1 && n.endsWith(sep)) {
      n = n.substring(0, n.length - 1);
    }
    return n;
  }

  final p = norm(path), d = norm(dir);
  return p == d || p.startsWith('$d$sep');
}

Future<void> _keygen({required bool replace}) async {
  final file = keyFile();
  if (file.existsSync()) {
    stderr.writeln('Es gibt schon einen Schlüssel: ${file.path}\nNicht überschrieben.');
    exitCode = 1;
    return;
  }
  if (updatePublicKey.isNotEmpty && !replace) {
    stderr.writeln(
      'In der App ist schon ein Schlüssel eingetragen (updatePublicKey). Die vorhandene Schlüsseldatei vom '
      'alten Rechner nach ${file.path} kopieren.\nEin neuer Schlüssel sperrt alle installierten Apps vom Update '
      'aus – nur wenn der alte verloren ist: „keygen --neu“ (siehe docs/update.md).',
    );
    exitCode = 1;
    return;
  }
  final pair = await _ed.newKeyPair();
  file.parent.createSync(recursive: true);
  // Unter Linux/macOS wäre die Datei sonst für alle lesbar: erst leer anlegen, nur für den Besitzer
  // freigeben, dann den Schlüssel schreiben. Unter Windows schützt das Benutzerprofil.
  file.createSync();
  if (!Platform.isWindows) {
    final chmod = Process.runSync('chmod', ['600', file.path]);
    if (chmod.exitCode != 0) {
      file.deleteSync();
      throw StateError('Dateirechte für ${file.path} ließen sich nicht setzen: ${chmod.stderr}');
    }
  }
  file.writeAsStringSync(base64Encode(await pair.extractPrivateKeyBytes()), flush: true);
  stdout.writeln('Privater Schlüssel gespeichert: ${file.path}');
  stdout.writeln(
    'Öffentlicher Schlüssel (für updatePublicKey): ${base64Encode((await pair.extractPublicKey()).bytes)}',
  );
}

Future<SimpleKeyPair> _loadKey() => loadSigningKey(keyFile());

/// Liest den privaten Schlüssel aus [file]. Ist die Datei beschädigt, nennt der Fehler nur den Pfad:
/// `FormatException` und Co. hängen sonst den gelesenen Inhalt an – also fast den Schlüssel selbst.
Future<SimpleKeyPair> loadSigningKey(File file) async {
  if (!file.existsSync()) {
    throw StateError(
      'Kein Schlüssel unter ${file.path}. Die Schlüsseldatei vom bisherigen Release-Rechner hierher kopieren '
      '(oder TODO_PLANER_SIGNING_KEY setzen) – kein neues „keygen“, das sperrt alle Apps vom Update aus.',
    );
  }
  try {
    final pair = await _ed.newKeyPairFromSeed(base64Decode(file.readAsStringSync().trim()));
    await pair.extractPublicKey();
    return pair;
  } catch (_) {
    throw StateError('Schlüsseldatei unlesbar: ${file.path}');
  }
}

/// Adresse und Signatur von [file] im Release [version] – so, wie sie in `latest.json` stehen.
Future<Map<String, String>> _entry(File file, String version, SimpleKeyPair pair, {bool android = false}) =>
    signedEntry(file.uri.pathSegments.last, file.readAsBytesSync(), version, pair, android: android);

/// Prüft [entry] gegen [file], wie es die App nach dem Download macht: Größe und Signatur mit dem
/// eingebauten Schlüssel. Die Adresse in [entry] prüft nur `UpdateManifest.parse` (eigene Release-Seite).
Future<void> _verify(UpdateFile? entry, File file, String version, {bool android = false}) async {
  checkUpdateSize(file.path, file.lengthSync());
  final hash = await Sha256().hash(file.readAsBytesSync());
  final ok =
      entry != null &&
      await _ed.verify(
        signedMessage(version, hash.bytes, android: android),
        signature: Signature(
          entry.signature,
          publicKey: SimplePublicKey(base64Decode(updatePublicKey), type: KeyPairType.ed25519),
        ),
      );
  if (!ok) throw StateError('Die Signatur für ${file.path} würde in der App durchfallen.');
}

/// Eine leere oder zu große Datei würde die App beim Download ablehnen.
void checkUpdateSize(String path, int bytes) {
  if (bytes == 0) throw StateError('Datei ist leer: $path');
  if (bytes > maxUpdateBytes) {
    throw StateError('Datei ist größer als ${maxUpdateBytes ~/ (1024 * 1024)} MB – die App nähme sie nicht an: $path');
  }
}

/// Version ohne Bau-Nummer: Der Tag des Releases heißt `v1.2.3`, nicht `v1.2.3+4`.
void checkReleaseVersion(String version) {
  if (parseVersion(version) == null || version.contains('+')) {
    throw ArgumentError('Ungültige Version (erwartet x.y.z ohne +Bau-Nummer): $version');
  }
}

/// Die Datei muss so heißen, wie Skript, Installer und App sie erwarten – dann passt auch die
/// Adresse in `latest.json` (keine Sonderzeichen, die GitHub beim Hochladen ändern würde).
void checkReleaseName(String path, String version, {required bool android}) {
  final expected = android ? 'todo-planer-$version.apk' : 'todo-planer-$version-setup.exe';
  final name = File(path).uri.pathSegments.last;
  if (name != expected) throw ArgumentError('Erwartet „$expected“ für Version $version: $path');
}

File _existing(String path, String version, {required bool android}) {
  checkReleaseName(path, version, android: android);
  final file = File(path);
  if (!file.existsSync()) throw ArgumentError('Datei fehlt: $path');
  return file;
}

Future<void> _sign(String installerPath, String version, String? apkPath) async {
  checkReleaseVersion(version);
  final installer = _existing(installerPath, version, android: false);
  final apk = apkPath == null ? null : _existing(apkPath, version, android: true);
  final pair = await _loadKey();
  // Mit einem anderen Schlüssel als dem in der App würde jede installierte App das Update ablehnen.
  final public = base64Encode((await pair.extractPublicKey()).bytes);
  if (public != updatePublicKey) {
    throw StateError('Der Schlüssel passt nicht zu updatePublicKey in lib/services/update_manifest.dart.');
  }
  // Version, url und signature oben gehören zum Windows-Installer – so lesen es auch ältere Apps.
  final manifest = {
    'version': version,
    ...await _entry(installer, version, pair),
    'android': ?(apk == null ? null : await _entry(apk, version, pair, android: true)),
  };
  final out = File('${installer.parent.path}${Platform.pathSeparator}latest.json');
  final body = '${const JsonEncoder.withIndent('  ').convert(manifest)}\n';
  // So liest und prüft sie auch die App – was hier nicht durchgeht, käme dort nie an. Version und
  // Dateinamen sind oben schon an das Release gebunden (checkReleaseVersion, checkReleaseName).
  final parsed = UpdateManifest.parse(body);
  await _verify(parsed.windows, installer, version);
  if (apk != null) await _verify(parsed.android, apk, version, android: true);
  out.writeAsStringSync(body);
  stdout.writeln('Geschrieben: ${out.path}${apk == null ? ' (ohne Android)' : ''}');
}

Future<void> main(List<String> args) async {
  // Die eigenen Meldungen (fehlender Schlüssel, falsche Datei, …) ohne Stacktrace ausgeben. Andere
  // Ausnahmen bleiben laut; ihre Texte nicht ausgeben, sie können Teile des Schlüssels enthalten.
  try {
    await _run(args);
  } on StateError catch (e) {
    _fail(e.message);
  } on ArgumentError catch (e) {
    _fail('${e.message}');
  }
}

void _fail(String message) {
  stderr.writeln(message);
  exitCode = 1;
}

Future<void> _run(List<String> args) async {
  switch (args) {
    case ['keygen']:
      await _keygen(replace: false);
    case ['keygen', '--neu']:
      await _keygen(replace: true);
    case ['sign', final installer, final version]:
      await _sign(installer, version, null);
    case ['sign', final installer, final version, final apk]:
      await _sign(installer, version, apk);
    default:
      stderr.writeln('Aufruf: sign.dart keygen [--neu] | sign <installer.exe> <version> [<app.apk>]');
      exitCode = 64;
  }
}
