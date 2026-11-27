// Gemeinsam für tool/release/sign.dart und tool/probe/serve.dart: ein Eintrag in `latest.json`.
import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:todo_liste/services/update_manifest.dart';

/// Adresse und Signatur der Datei [name] mit Inhalt [bytes] im Release [version] – so, wie sie
/// in `latest.json` stehen.
Future<Map<String, String>> signedEntry(
  String name,
  List<int> bytes,
  String version,
  SimpleKeyPair pair, {
  bool android = false,
}) async {
  final hash = await Sha256().hash(bytes);
  final signature = await Ed25519().sign(signedMessage(version, hash.bytes, android: android), keyPair: pair);
  return {'url': '${releaseDownloadBase}v$version/$name', 'signature': base64Encode(signature.bytes)};
}
