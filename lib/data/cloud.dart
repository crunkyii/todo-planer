import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:supabase_flutter/supabase_flutter.dart';

import 'settings_store.dart';

/// Was an den Eingaben der Einrichtung nicht passt (siehe [validateSetup]).
enum SetupError { url, secretKey, keyFormat }

/// Prüft die Eingaben der Einrichtung wie im Prototyp (`submitSetup`). Erwartet schon
/// bereinigte Werte (ohne Leerzeichen und `/` am Ende – das macht der Aufrufer). Reihenfolge:
/// erst die URL, dann der Key – ein geheimer Key vor dessen Format. `null` = alles in Ordnung.
SetupError? validateSetup(String url, String key) {
  if (!RegExp(r'^https://[a-z0-9-]+\.supabase\.(co|in)$', caseSensitive: false).hasMatch(url)) {
    return SetupError.url;
  }
  if (key.startsWith('sb_secret_') || key.contains('service_role')) return SetupError.secretKey;
  if (RegExp(r'^sb_publishable_[A-Za-z0-9_-]{10,}$').hasMatch(key)) return null;
  // Alte JWT-Keys: drei Teile, die Rolle steckt Base64-kodiert im Mittelteil. Erlaubnisliste:
  // nur `anon` gilt, `service_role` ist der geheime Key, alles andere ist kein gültiger Key.
  if (!RegExp(r'^eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}$').hasMatch(key)) {
    return SetupError.keyFormat;
  }
  return switch (_jwtRole(key)) {
    'anon' => null,
    'service_role' => SetupError.secretKey,
    _ => SetupError.keyFormat,
  };
}

/// Rolle aus dem JSON des Mittelteils, nur auf oberster Ebene (`app_metadata.role` zählt nicht).
String? _jwtRole(String jwt) {
  final parts = jwt.split('.');
  if (parts.length != 3) return null;
  try {
    final payload = jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))));
    return payload is Map && payload['role'] is String ? payload['role'] as String : null;
  } on FormatException {
    return null;
  }
}

/// Normalisiert die eingegebene URL (Leerzeichen und `/` am Ende weg, klein geschrieben).
/// Eine gültige URL besteht nur aus Schema und Host; klein geschrieben bildet das Paket daraus
/// die richtige Realtime-Adresse (`http` → `ws`), und dieselbe Datenbank gilt nie als „andere“.
String normalizeUrl(String url) => url.trim().replaceAll(RegExp(r'/+$'), '').toLowerCase();

/// Verbindungstest: fragt die Tabelle `categories` ab. Ohne Anmeldung liefert RLS eine leere
/// Liste – ein Fehler heißt: falsche URL/Key oder SQL nicht ausgeführt. Geprüft ist damit nur
/// diese eine Tabelle, nicht die übrigen, die Trigger oder der Stand des Schemas (das meldet
/// erst der Abgleich, siehe `SchemaOutdated`).
/// [timeout] ist nur für Tests kürzer.
Future<bool> testConnection(String url, String key, {Duration timeout = const Duration(seconds: 12)}) async =>
    await findConnectionProblem(url, key, timeout: timeout) == null;

/// Wie [testConnection], gibt aber den Grund zurück (`null` = erreichbar und eingerichtet).
/// Wirft nie; das Aufräumen des Test-Clients hat eine eigene Zeitgrenze.
Future<Object?> findConnectionProblem(String url, String key, {Duration timeout = const Duration(seconds: 12)}) async {
  SupabaseClient? client;
  try {
    client = SupabaseClient(url, key, authOptions: const AuthClientOptions(autoRefreshToken: false));
    await client.from('categories').select('id').limit(1).timeout(timeout);
    return null;
  } on Object catch (e) {
    return e;
  } finally {
    try {
      await client?.dispose().timeout(const Duration(seconds: 3));
    } on Object {
      // Aufräumen gescheitert: am Ergebnis ändert das nichts.
    }
  }
}

/// Startet Supabase mit den gespeicherten Zugangsdaten (oder wechselt die Datenbank).
class Cloud {
  CloudConfig? _active;

  bool get ready => _active != null;

  /// Warum [url] und [key] keine erreichbare, eingerichtete Datenbank sind – `null` = sie sind es
  /// (siehe [findConnectionProblem]).
  Future<Object?> connectionProblem(String url, String key) => findConnectionProblem(url, key);

  SupabaseClient get client => Supabase.instance.client;

  Future<void> init(CloudConfig c) async {
    if (_active?.url == c.url && _active?.key == c.key) return;
    // Während des Wechsels gilt die Wolke als nicht bereit: Sonst lieferten [session] und [user]
    // noch den abgebauten alten Client oder schon eine Sitzung der neuen Datenbank, bevor deren
    // Besitzer geprüft ist.
    final previous = _active;
    _active = null;
    if (previous != null) {
      // Die Sitzung der alten Datenbank nicht am Gerät (und am Server gültig) liegen lassen.
      await _forgetSession();
      await Supabase.instance.dispose();
    }
    // Angemeldet wird nur mit E-Mail und Passwort. Sonst nähme das Paket jeden Link, der die App
    // öffnet (`todoplaner://…#access_token=…`), als Anmelde-Rückruf – ein fremder Link könnte
    // die App so ohne Passwort in ein anderes Konto umschalten.
    await Supabase.initialize(
      url: c.url,
      publishableKey: c.key,
      authOptions: const FlutterAuthClientOptions(detectSessionInUri: false),
    );
    _active = c;
  }

  /// Meldet vor dem Wechsel ab (nur diese Sitzung, andere Geräte bleiben angemeldet). Ohne Netz bleibt das Token am Server gültig, die lokale Sitzung
  /// entfernt das Paket trotzdem (vor der Anfrage an den Server).
  Future<void> _forgetSession() async {
    if (client.auth.currentSession == null) return;
    try {
      await client.auth.signOut().timeout(_authTimeout);
    } on Object catch (e) {
      debugPrint('Abmelden vor dem Datenbank-Wechsel fehlgeschlagen: ${e.runtimeType}');
    }
  }

  Session? get session => ready ? client.auth.currentSession : null;
  User? get user => session?.user;

  Stream<AuthState> get authChanges => ready ? client.auth.onAuthStateChange : const Stream.empty();

  Future<void> signIn(String email, String password) =>
      client.auth.signInWithPassword(email: email, password: password).timeout(_authTimeout);

  /// Antwortet der Server nicht, zeigt die Anmeldung nach dieser Zeit einen Netzwerkfehler.
  static const _authTimeout = Duration(seconds: 30);

  /// `true` = sofort angemeldet, `false` = E-Mail muss erst bestätigt werden.
  Future<bool> signUp(String email, String password) async {
    final r = await client.auth.signUp(email: email, password: password).timeout(_authTimeout);
    return r.session != null;
  }

  /// Ohne Netz meldet das Paket einen Fehler, obwohl die Sitzung am Gerät schon weg ist –
  /// dann gilt das Abmelden als erledigt. Weitergegeben wird nur, was die Sitzung stehen lässt.
  Future<void> signOut() async {
    if (!ready) return;
    try {
      await client.auth.signOut();
    } on Object {
      if (session != null) rethrow;
    }
  }
}
