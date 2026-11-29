import 'dart:async';
import 'dart:io';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../data/sql/sql_backend.dart' show SqlConnectError;
import '../data/sql/sql_drivers.dart';
import '../l10n/gen/app_localizations.dart';

/// Übersetzt technische Fehler in verständliche Meldungen (Deutsch/Englisch).
String friendlyErrorMessage(AppLocalizations l, Object error) {
  if (error is SqlConnectError || isSqlServerError(error)) return _sqlMessage(l, error);
  if (isNetworkError(error)) return l.errNetwork;
  // Mit Status: Der Server hat geantwortet, aber mit einem Fehler ab 500 (pausiert, überlastet).
  if (error is AuthRetryableFetchException) return l.errServerUnavailable;

  if (error is AuthException) {
    switch (error.code) {
      case 'invalid_credentials':
        return l.errWrongLogin;
      case 'email_not_confirmed':
        return l.errEmailNotConfirmed;
      case 'user_already_exists':
      case 'email_exists':
        return l.errAccountExists;
      case 'weak_password':
        return l.errWeakPassword;
      // 'validation_failed' und 'email_address_invalid' absichtlich nicht auf „ungültige E-Mail“
      // abbilden: Das Format prüft die App schon selbst. Kommt so ein Code vom Server, steckt etwas
      // anderes dahinter (Adresse abgelehnt, Passwort zu lang …) – dann die Meldung des Servers zeigen.
      case 'over_email_send_rate_limit':
      case 'over_request_rate_limit':
        return l.errRateLimit;
      case 'signup_disabled':
        return l.errSignupDisabled;
      case 'session_expired':
      case 'refresh_token_not_found':
        return l.errSessionExpired;
    }
    if (error.statusCode == '400' && error.message.toLowerCase().contains('invalid login')) {
      return l.errWrongLogin;
    }
    return l.errAuthGeneric(error.message);
  }

  if (error is PostgrestException) {
    if (error.code == '42501') return l.errNoPermission;
    if (error.code == '42P01' || error.code == 'PGRST205') return l.errTableMissing;
    return l.errDbGeneric(error.message);
  }

  return l.errUnexpected;
}

/// Eigene SQL-Datenbank: Fehler beim Verbinden oder vom Server. Die Meldung des Servers selbst
/// wird nie gezeigt – sie kann Namen und Werte enthalten; das Passwort steckt in keiner.
String _sqlMessage(AppLocalizations l, Object error) {
  final e = error is SqlConnectError ? error.cause : error;
  if (isSqlCertificateError(e) || e is TlsException || _mentionsTls(e)) return l.errSqlTls;
  if (sqlErrorCode(e) case final code?) {
    return switch (code) {
      // falsches Passwort / unbekannter Benutzer
      '28P01' || '28000' || '1045' || '18456' => l.errSqlLogin,
      // Datenbank gibt es nicht
      '3D000' || '1049' || '4060' => l.errSqlNoDatabase,
      // keine Rechte (Tabellen anlegen, lesen, schreiben)
      '42501' || '1044' || '1142' || '229' || '262' || '1031' => l.errSqlRights,
      _ => l.errSqlServer(code),
    };
  }
  // Server nicht erreichbar, Zeitüberschreitung, sonstiger Fehler beim Verbinden.
  return l.errSqlConnect;
}

/// Manche Treiber melden fehlendes TLS nur als Text („does not support SSL“).
bool _mentionsTls(Object e) {
  final t = e.toString().toLowerCase();
  return t.contains('ssl') || t.contains('tls') || t.contains('certificate');
}

/// Kurze Zeile fürs Log: nur Art, Code und Status – nie die Meldung selbst,
/// denn die kann persönliche Daten enthalten (z. B. die E-Mail-Adresse).
String errorLogLine(Object error) => switch (error) {
  AuthException e => '${e.runtimeType} code=${e.code} status=${e.statusCode}',
  PostgrestException e => '${e.runtimeType} code=${e.code}',
  SqlConnectError e => 'SqlConnectError cause=${e.cause.runtimeType} code=${sqlErrorCode(e.cause)}',
  _ when isSqlServerError(error) => '${error.runtimeType} code=${sqlErrorCode(error)}',
  _ => '${error.runtimeType}',
};

bool isNetworkError(Object error) {
  if (error is SocketException ||
      error is TimeoutException ||
      error is HandshakeException) {
    return true;
  }
  // gotrue wirft sie ohne Status, wenn keine Antwort kam, und mit Status bei Server-Fehlern ab 500.
  if (error is AuthRetryableFetchException) return error.statusCode == null;
  // http.ClientException ("Failed host lookup", "Connection refused" …)
  final text = error.toString().toLowerCase();
  return text.contains('clientexception') ||
      text.contains('failed host lookup') ||
      text.contains('socketexception') ||
      text.contains('connection refused') ||
      text.contains('network is unreachable');
}
