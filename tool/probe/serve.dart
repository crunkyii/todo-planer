// Gegenstück zur Probe-App (tool/probe/update_probe.dart): spielt am PC die Release-Seite.
//
//   dart run tool/probe/serve.dart keygen
//       Legt einen Wegwerf-Schlüssel in build/probe/ an und gibt den öffentlichen Teil aus
//       (für `--dart-define=PROBE_KEY=…`). Hat nichts mit dem echten Signier-Schlüssel zu tun.
//       Gibt es schon einen, bleibt er (sonst passten gebaute Probe-APKs nicht mehr); `keygen --neu`
//       ersetzt ihn.
//
//   dart run tool/probe/serve.dart serve <neue.apk> <version> [kaputt]
//       Signiert die APK mit dem Wegwerf-Schlüssel und bietet `latest.json` und die APK auf
//       127.0.0.1:8765 an. Mit „kaputt“ kommt eine veränderte APK – die App darf den Installer
//       dann nicht öffnen. Nur eine Debug-APK wird angeboten (siehe [isDebugApk]).
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:todo_liste/services/update_manifest.dart';

import '../release/entry.dart';

final _ed = Ed25519();
final _keyFile = File('build/probe/probe.key');

/// Ist [apk] eine Debug-Version? Nur sie hat die App-ID der Test-Kopie. Ohne `--debug` entstünde
/// eine Release-APK mit der ID der echten App – als Update angeboten, ersetzte sie am Handy die
/// echte App. Erkennbar ist eine Debug-APK am Dart-Kernel für den JIT-Modus, den nur sie enthält
/// (Dateinamen stehen im Inhaltsverzeichnis der ZIP-Datei unkomprimiert).
bool isDebugApk(List<int> apk) => _contains(apk, ascii.encode('assets/flutter_assets/kernel_blob.bin'));

bool _contains(List<int> data, List<int> part) {
  outer:
  for (var i = 0; i + part.length <= data.length; i++) {
    if (data[i] != part[0]) continue;
    for (var j = 1; j < part.length; j++) {
      if (data[i + j] != part[j]) continue outer;
    }
    return true;
  }
  return false;
}

Future<String> _publicKey(SimpleKeyPair pair) async => base64Encode((await pair.extractPublicKey()).bytes);

Future<void> _keygen({required bool replace}) async {
  if (_keyFile.existsSync() && !replace) {
    final pair = await _ed.newKeyPairFromSeed(base64Decode(_keyFile.readAsStringSync().trim()));
    stderr.writeln('Es gibt schon einen Wegwerf-Schlüssel (${_keyFile.path}) – behalten. Neu: „keygen --neu“,');
    stderr.writeln('dann passen schon gebaute Probe-APKs nicht mehr.');
    stdout.writeln(await _publicKey(pair));
    return;
  }
  final pair = await _ed.newKeyPair();
  _keyFile.parent.createSync(recursive: true);
  _keyFile.writeAsStringSync(base64Encode(await pair.extractPrivateKeyBytes()));
  if (replace) stderr.writeln('Neuer Wegwerf-Schlüssel – die Probe-APKs mit diesem PROBE_KEY neu bauen.');
  stdout.writeln(await _publicKey(pair));
}

Future<void> _serve(String apkPath, String version, {required bool broken}) async {
  if (!_keyFile.existsSync()) {
    stderr.writeln('Kein Wegwerf-Schlüssel unter ${_keyFile.path} – zuerst „keygen“ ausführen und die Probe-APKs bauen.');
    exitCode = 66;
    return;
  }
  if (!File(apkPath).existsSync()) throw ArgumentError('Datei fehlt: $apkPath');
  if (parseVersion(version) == null) throw ArgumentError('Ungültige Version: $version');
  final pair = await _ed.newKeyPairFromSeed(base64Decode(_keyFile.readAsStringSync().trim()));
  final apk = File(apkPath).readAsBytesSync();
  if (apk.isEmpty) {
    stderr.writeln('APK ist leer: $apkPath');
    exitCode = 65;
    return;
  }
  if (!isDebugApk(apk)) {
    stderr.writeln('$apkPath ist keine Debug-APK (mit --debug bauen) – sie ersetzte am Handy die echte App.');
    exitCode = 65;
    return;
  }
  final apkName = 'todo-planer-$version.apk';
  // Ein einziges verändertes Byte reicht, damit die Signatur nicht mehr passt.
  final served = broken ? (Uint8List.fromList(apk)..[0] ^= 1) : apk;
  // Oben muss ein Windows-Eintrag stehen, sonst ist die Datei ungültig – hier nur ein Platzhalter.
  final manifest = jsonEncode({
    'version': version,
    ...await signedEntry('todo-planer-$version-setup.exe', const [0], version, pair),
    'android': await signedEntry(apkName, apk, version, pair, android: true),
  });
  UpdateManifest.parse(manifest);
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 8765);
  stdout.writeln('Bereit auf 127.0.0.1:8765 – Version $version${broken ? ' (veränderte APK)' : ''}. Ende mit Strg+C.');
  // Mit PROBE_KEY der Probe-APKs vergleichen: Passt er nicht, endet auch der Gut-Fall in „failed“.
  stdout.writeln('Signiert mit Wegwerf-Schlüssel ${await _publicKey(pair)}');
  await for (final request in server) {
    // Bricht das Handy einen Download ab, betrifft das nur diese Anfrage, nicht den Server.
    try {
      final name = request.uri.pathSegments.lastOrNull;
      stdout.writeln('${request.method} ${request.uri.path}');
      if (name == 'latest.json') {
        request.response.write(manifest);
      } else if (name == apkName) {
        request.response.contentLength = served.length;
        request.response.add(served);
      } else {
        request.response.statusCode = HttpStatus.notFound;
      }
      await request.response.close();
    } on Object catch (e) {
      stderr.writeln('Anfrage abgebrochen: $e');
    }
  }
}

Future<void> main(List<String> args) async {
  // Bekannte Bedienfehler als kurze Meldung statt Stacktrace; alles andere bleibt laut.
  try {
    await _run(args);
  } on StateError catch (e) {
    _fail(e.message);
  } on ArgumentError catch (e) {
    _fail('${e.message}');
  } on SocketException catch (e) {
    _fail('Port 8765 nicht nutzbar: ${e.osError?.message ?? e.message}');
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
    case ['serve', final apk, final version]:
      await _serve(apk, version, broken: false);
    case ['serve', final apk, final version, 'kaputt']:
      await _serve(apk, version, broken: true);
    default:
      stderr.writeln('Aufruf: serve.dart keygen [--neu] | serve <neue.apk> <version> [kaputt]');
      exitCode = 64;
  }
}
