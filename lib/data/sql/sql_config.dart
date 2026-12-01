/// Welche eigene SQL-Datenbank (siehe `docs/eigene-datenbank.md`).
enum SqlKind {
  postgres(5432, 'PostgreSQL'),
  mysql(3306, 'MySQL · MariaDB'),
  mssql(1433, 'SQL Server');

  const SqlKind(this.defaultPort, this.label);

  /// Standard-Port des Servers.
  final int defaultPort;

  /// Name, wie er in der Einrichtung steht (Produktnamen, nicht übersetzt).
  final String label;
}

/// Zugang zu einer eigenen SQL-Datenbank. Die Datenbank gehört einer Person: Angemeldet wird
/// mit dem Datenbank-Benutzer, ein Konto in der App gibt es dafür nicht.
///
/// Das Passwort liegt wie der Supabase-Key in den Einstellungen am Gerät – unverschlüsselt.
class SqlConfig {
  const SqlConfig({
    required this.kind,
    required this.host,
    required this.port,
    required this.database,
    required this.user,
    required this.password,
    this.tls = true,
  });

  final SqlKind kind;
  final String host;
  final int port;
  final String database;
  final String user;
  final String password;

  /// Verschlüsselt und mit Prüfung des Zertifikats verbinden (Standard).
  final bool tls;

  /// Nach dem Abmelden ist das Passwort weg – dann muss es neu eingegeben werden.
  bool get hasPassword => password.isNotEmpty;

  /// Zu wem die lokalen Daten gehören (wie „host|userId“ bei Supabase).
  String get owner => 'sql:${kind.name}://$host:$port/$database|$user';

  /// Kurz für die Optionen, z. B. „PostgreSQL · db.example.com/todo“.
  String get label => '${kind.label} · $host/$database';

  SqlConfig withoutPassword() =>
      SqlConfig(kind: kind, host: host, port: port, database: database, user: user, password: '', tls: tls);

  Map<String, Object?> toJson() => {
    'kind': kind.name,
    'host': host,
    'port': port,
    'database': database,
    'user': user,
    'password': password,
    'tls': tls,
  };

  static SqlConfig? fromJson(Object? json) {
    if (json is! Map) return null;
    final kind = SqlKind.values.asNameMap()[json['kind']];
    final host = json['host'], port = json['port'], db = json['database'], user = json['user'];
    if (kind == null || host is! String || port is! int || db is! String || user is! String) return null;
    return SqlConfig(
      kind: kind,
      host: host,
      port: port,
      database: db,
      user: user,
      password: json['password'] is String ? json['password'] as String : '',
      tls: json['tls'] != false,
    );
  }

  /// Nie das Passwort ausgeben (Logs, Fehlermeldungen).
  @override
  String toString() => 'SqlConfig(${kind.name}, $host:$port/$database, tls: $tls)';
}

/// Prüft die Eingaben der Einrichtung. `null` = in Ordnung.
enum SqlSetupError { host, port, database, user, password }

SqlSetupError? validateSqlSetup({
  required String host,
  required String port,
  required String database,
  required String user,
  required String password,
}) {
  // Rechnername oder IP-Adresse – ohne Schema, Pfad oder Leerzeichen.
  if (!RegExp(r'^[A-Za-z0-9._\-:\[\]]+$').hasMatch(host.trim()) || host.contains('://')) {
    return SqlSetupError.host;
  }
  final p = int.tryParse(port.trim());
  if (p == null || p < 1 || p > 65535) return SqlSetupError.port;
  if (database.trim().isEmpty) return SqlSetupError.database;
  if (user.trim().isEmpty) return SqlSetupError.user;
  if (password.isEmpty) return SqlSetupError.password;
  return null;
}
