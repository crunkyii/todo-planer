import 'package:mssql/mssql.dart' as ms;
import 'package:mysql_client_plus/exception.dart' as my_err;
import 'package:mysql_client_plus/mysql_client_plus.dart' as my;
import 'package:postgres/postgres.dart' as pg;

import 'sql_backend.dart';
import 'sql_config.dart';

/// Wie lange der Aufbau der Verbindung höchstens dauern darf.
const sqlConnectTimeout = Duration(seconds: 12);

/// Öffnet eine echte Verbindung mit dem passenden Treiber (reines Dart, alle Plattformen).
///
/// TLS ist standardmäßig an und prüft das Zertifikat. Ohne TLS ([SqlConfig.tls] aus) gehen
/// Daten und Passwort unverschlüsselt über das Netz – die Einrichtung warnt davor.
Future<SqlExecutor> openSqlConnection(SqlConfig c) => switch (c.kind) {
  SqlKind.postgres => _PgExecutor.open(c),
  SqlKind.mysql => _MyExecutor.open(c),
  SqlKind.mssql => _MsExecutor.open(c),
};

/// Hat der Server selbst einen Fehler gemeldet (statt Netz/Anmeldung)?
bool isSqlServerError(Object e) =>
    e is pg.ServerException || e is my_err.MySQLServerException || (e is ms.MssqlException && e.errorCode > 0);

/// Fehler-Code des Servers (für verständliche Meldungen), sonst `null`.
String? sqlErrorCode(Object e) => switch (e) {
  final pg.ServerException x => x.code,
  final my_err.MySQLServerException x => '${x.errorCode}',
  final ms.MssqlException x when x.errorCode > 0 => '${x.errorCode}',
  _ => null,
};

/// Liegt der Fehler an einer einzelnen Zeile (ungültiger Wert, verletzte Regel)? PostgreSQL
/// meldet SQLSTATE (Klassen 22 und 23), MySQL/MariaDB und SQL Server eigene Nummern.
bool isSqlRowError(Object e) => switch (e) {
  final pg.ServerException x => x.code != null && (x.code!.startsWith('22') || x.code!.startsWith('23')),
  // doppelter Schlüssel, NULL, Fremdschlüssel, CHECK, Wert zu groß/lang/falsch, Datum
  final my_err.MySQLServerException x => const {
    1048,
    1062,
    1216,
    1217,
    1264,
    1292,
    1366,
    1406,
    1451,
    1452,
    3819,
    4025,
  }.contains(x.errorCode),
  // doppelter Schlüssel, Regel verletzt, NULL, Text zu lang, Umwandlung, Überlauf
  final ms.MssqlException x => const {241, 245, 515, 547, 2601, 2627, 2628, 8114, 8115, 8152}.contains(x.errorCode),
  _ => false,
};

/// Ein Fehler beim Prüfen des Zertifikats bzw. beim TLS-Aufbau?
bool isSqlCertificateError(Object e) => e is pg.BadCertificateException;

// ---------- PostgreSQL ----------

class _PgExecutor implements SqlExecutor {
  _PgExecutor(this._session, [this._conn]);

  final pg.Session _session;
  final pg.Connection? _conn;

  static Future<SqlExecutor> open(SqlConfig c) async {
    final conn = await pg.Connection.open(
      pg.Endpoint(host: c.host, port: c.port, database: c.database, username: c.user, password: c.password),
      settings: pg.ConnectionSettings(
        sslMode: c.tls ? pg.SslMode.verifyFull : pg.SslMode.disable,
        connectTimeout: sqlConnectTimeout,
        applicationName: 'ToDo Planer',
      ),
    );
    return _PgExecutor(conn, conn);
  }

  @override
  Future<List<Map<String, Object?>>> query(String sql, [List<Object?> params = const []]) async {
    final r = await _session.execute(pg.Sql.named(sql), parameters: {for (final (i, v) in params.indexed) 'p$i': v});
    return [for (final row in r) row.toColumnMap()];
  }

  @override
  Future<T> transaction<T>(Future<T> Function(SqlExecutor tx) fn) {
    final conn = _conn;
    if (conn == null) return fn(this);
    return conn.runTx((s) => fn(_PgExecutor(s)));
  }

  @override
  Future<void> close() async => _conn?.close();
}

// ---------- MySQL / MariaDB ----------

class _MyExecutor implements SqlExecutor {
  _MyExecutor(this._conn);

  final my.MySQLConnection _conn;

  static Future<SqlExecutor> open(SqlConfig c) async {
    final conn = await my.MySQLConnection.createConnection(
      host: c.host,
      port: c.port,
      userName: c.user,
      password: c.password,
      databaseName: c.database,
      secure: c.tls,
      // Ohne eigene Prüfung nähme der Treiber jedes Zertifikat an. `false` = ungültige
      // Zertifikate ablehnen (gültige prüft das System wie bei jedem TLS).
      onBadCertificate: (_) => false,
    ).timeout(sqlConnectTimeout);
    await conn.connect(timeoutMs: sqlConnectTimeout.inMilliseconds);
    return _MyExecutor(conn);
  }

  @override
  Future<List<Map<String, Object?>>> query(String sql, [List<Object?> params = const []]) async {
    // Echte Prepared Statements: Die Werte gehen getrennt vom SQL-Text an den Server.
    final stmt = await _conn.prepare(sql);
    try {
      final r = await stmt.execute(params);
      return [for (final row in r.rows) row.assoc()];
    } finally {
      await stmt.deallocate();
    }
  }

  @override
  Future<T> transaction<T>(Future<T> Function(SqlExecutor tx) fn) => _conn.transactional((_) => fn(this));

  @override
  Future<void> close() => _conn.close();
}

// ---------- SQL Server ----------

class _MsExecutor implements SqlExecutor {
  _MsExecutor(this._conn);

  final ms.MssqlConnection _conn;

  static Future<SqlExecutor> open(SqlConfig c) async => _MsExecutor(
    await ms.MssqlConnection.connect(
      host: c.host,
      port: c.port,
      user: c.user,
      password: c.password,
      database: c.database,
      applicationName: 'ToDo Planer',
      encrypt: c.tls,
      // Zertifikat immer prüfen – auch selbst signierte werden abgelehnt.
      trustServerCertificate: false,
      timeout: sqlConnectTimeout,
    ),
  );

  @override
  Future<List<Map<String, Object?>>> query(String sql, [List<Object?> params = const []]) async {
    final r = await _conn.query(sql, {for (final (i, v) in params.indexed) 'p$i': v});
    return [
      for (final row in r.rows) {for (final (i, name) in row.columnNames.indexed) name: row.valueAt(i)},
    ];
  }

  @override
  Future<T> transaction<T>(Future<T> Function(SqlExecutor tx) fn) => _conn.transaction((_) => fn(this));

  @override
  Future<void> close() => _conn.close();
}
