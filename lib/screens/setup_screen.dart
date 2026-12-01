import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_services.dart';
import '../data/cloud.dart';
import '../data/settings_store.dart';
import '../data/sql/sql_config.dart';
import '../services/error_messages.dart';
import '../theme/tokens.dart';
import '../widgets/app_icon.dart';
import '../widgets/pressable.dart';
import '../widgets/snack.dart';
import '../widgets/ui.dart';
import 'auth_layout.dart';
import 'language_page.dart';

/// Ersteinrichtung: Willkommen (Konto erstellen, anmelden oder ohne Konto; Sprache) und
/// „Datenbank verbinden“ – Supabase oder eine eigene SQL-Datenbank.
class SetupScreen extends StatefulWidget {
  const SetupScreen({super.key, this.startAtDb = false});

  /// `true` = aus Anmeldung/Optionen geöffnet („Andere Datenbank verbinden“).
  final bool startAtDb;

  @override
  State<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends State<SetupScreen> {
  late bool _db = widget.startAtDb;

  /// Nach dem Verbinden „Konto erstellen“ (`true`) oder „Anmelden“ zeigen.
  bool _register = true;

  /// Über „Ich habe schon ein Konto“ gekommen: kurze Seite ohne die Einrichtungsschritte.
  bool get _existing => !widget.startAtDb && !_register;
  final _url = TextEditingController();
  final _key = TextEditingController();
  String? _error;
  bool _connecting = false;

  /// `true` = eigene SQL-Datenbank statt Supabase.
  bool _sql = false;
  SqlKind _kind = SqlKind.postgres;
  final _host = TextEditingController();
  final _port = TextEditingController(text: '${SqlKind.postgres.defaultPort}');
  final _database = TextEditingController();
  final _user = TextEditingController();
  final _password = TextEditingController();
  bool _tls = true;
  bool _testing = false;

  /// „Verbindung klappt“ nach dem Test.
  String? _info;

  @override
  void initState() {
    super.initState();
    final s = context.app.settings;
    final c = s.cloud;
    if (c != null && widget.startAtDb) _url.text = c.url;
    // Zugangsdaten der eigenen Datenbank stehen wieder da – nur das Passwort nicht.
    final q = s.sql;
    if (q != null && widget.startAtDb) {
      _sql = s.syncMode == SyncMode.sql;
      _kind = q.kind;
      _host.text = q.host;
      _port.text = '${q.port}';
      _database.text = q.database;
      _user.text = q.user;
      _tls = q.tls;
    }
  }

  @override
  void dispose() {
    for (final c in [_url, _key, _host, _port, _database, _user, _password]) {
      c.dispose();
    }
    super.dispose();
  }

  /// Weiter zu „Datenbank verbinden“ – ohne eigene Datenbank gibt es kein Konto. [register]
  /// merkt sich, ob danach „Konto erstellen“ oder „Anmelden“ kommt.
  void _toDb({required bool register}) => setState(() {
    _register = register;
    _db = true;
  });

  void _back() {
    // Nach dem Abmelden von der eigenen SQL-Datenbank gibt es nichts, wohin man zurück könnte:
    // dann zum Willkommen (z. B. „Nur auf diesem Gerät“).
    if (widget.startAtDb && context.app.setupOpen) {
      context.app.closeSetup();
    } else {
      setState(() {
        _db = false;
        _error = null;
      });
    }
  }

  Future<void> _copySql() async {
    final app = context.app;
    final msg = context.l.sqlCopied;
    final sql = await rootBundle.loadString('supabase/schema.sql');
    await Clipboard.setData(ClipboardData(text: sql));
    app.snack.show(msg, icon: Ic.copy);
  }

  Future<void> _submit() async {
    if (_connecting) return; // Enter im Feld, während der Verbindungstest schon läuft
    final l = context.l;
    final app = context.app;
    final url = normalizeUrl(_url.text);
    final key = _key.text.trim();
    final err = validateSetup(url, key);
    setState(
      () => _error = switch (err) {
        SetupError.url => l.errUrl,
        SetupError.secretKey => l.errSecretKey,
        SetupError.keyFormat => l.errKeyFormat,
        null => null,
      },
    );
    if (err != null) return;
    setState(() => _connecting = true);
    final problem = await app.cloud.connectionProblem(url, key);
    if (!mounted) return;
    if (problem != null) {
      debugPrint('Verbindungstest fehlgeschlagen: ${errorLogLine(problem)}');
      setState(() {
        _connecting = false;
        _error = connectionProblemMessage(l, problem);
      });
      return;
    }
    final c = CloudConfig(url, key);
    try {
      await app.connectCloud(c, register: _register);
    } on Object catch (e) {
      // Ohne das bliebe der Knopf für immer auf „Verbinde …“ stehen.
      debugPrint('Verbinden fehlgeschlagen: ${errorLogLine(e)}');
      if (mounted) {
        setState(() {
          _connecting = false;
          _error = l.errNoConnection;
        });
      }
      return;
    }
    app.snack.show(l.connectedTo(c.host), icon: Ic.cloudok);
  }

  // ---------- Eigene SQL-Datenbank ----------

  void _setSql(bool on) => setState(() {
    _sql = on;
    _error = null;
    _info = null;
  });

  void _setKind(SqlKind k) => setState(() {
    // Stand noch der Standard-Port (oder nichts), kommt der des neuen Systems.
    final p = _port.text.trim();
    if (p.isEmpty || p == '${_kind.defaultPort}') _port.text = '${k.defaultPort}';
    _kind = k;
    _info = null;
  });

  /// Zugang aus dem Formular – oder `null` mit Fehlertext in [_error].
  SqlConfig? _sqlConfig() {
    final l = context.l;
    final err = validateSqlSetup(
      host: _host.text,
      port: _port.text,
      database: _database.text,
      user: _user.text,
      password: _password.text,
    );
    setState(() {
      _info = null;
      _error = switch (err) {
        SqlSetupError.host => l.errSqlHost,
        SqlSetupError.port => l.errSqlPort,
        SqlSetupError.database => l.errSqlDatabaseName,
        SqlSetupError.user => l.errSqlUser,
        SqlSetupError.password => l.errSqlPassword,
        null => null,
      };
    });
    if (err != null) return null;
    return SqlConfig(
      kind: _kind,
      host: _host.text.trim(),
      port: int.parse(_port.text.trim()),
      database: _database.text.trim(),
      user: _user.text.trim(),
      password: _password.text,
      tls: _tls,
    );
  }

  /// Fehler beim Verbinden: verständlich anzeigen, ins Log nur Art und Code (nie das Passwort).
  void _sqlFailed(Object e) {
    debugPrint('Eigene Datenbank: ${errorLogLine(e)}');
    if (!mounted) return;
    setState(() {
      _testing = false;
      _connecting = false;
      _error = friendlyErrorMessage(context.l, e);
    });
  }

  /// „Verbindung testen“: verbinden und die Tabellen anlegen.
  Future<void> _testSql() async {
    if (_testing || _connecting) return;
    final c = _sqlConfig();
    if (c == null) return;
    final l = context.l;
    setState(() => _testing = true);
    try {
      await context.app.testSql(c);
    } on Object catch (e) {
      _sqlFailed(e);
      return;
    }
    if (!mounted) return;
    setState(() {
      _testing = false;
      _info = l.sqlTestOk;
    });
  }

  /// „Verbinden“: erst testen (legt die Tabellen an), dann übernehmen.
  Future<void> _submitSql() async {
    if (_testing || _connecting) return;
    final c = _sqlConfig();
    if (c == null) return;
    final l = context.l;
    final app = context.app;
    setState(() => _connecting = true);
    try {
      await app.testSql(c);
      if (!await app.connectSql(c)) {
        // Nicht hochgeladene Änderungen behalten: Es bleibt bei der bisherigen Datenbank.
        if (mounted) setState(() => _connecting = false);
        return;
      }
    } on Object catch (e) {
      _sqlFailed(e);
      return;
    }
    app.snack.show(l.connectedTo(c.host), icon: Ic.cloudok);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l;
    final app = context.app;
    return Stack(
      children: [
        _db ? _dbStep(context) : _welcome(context),
        SnackHost(controller: app.snack, undoLabel: l.undo, bottom: 24),
      ],
    );
  }

  Widget _welcome(BuildContext context) {
    final l = context.l;
    final tok = context.tok;
    final app = context.app;
    return AuthLayout(
      children: [
        LogoTitle(l.welcome),
        Transform.translate(
          offset: const Offset(0, -20),
          child: Text(
            l.setupLead,
            textAlign: TextAlign.center,
            style: TextStyle(color: tok.sub, fontSize: Fs.body, height: 22 / Fs.body),
          ),
        ),
        const SizedBox(height: 4),
        _Choice(icon: Ic.sync, title: l.createAccount, text: l.setupCloudText, onTap: () => _toDb(register: true)),
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: AppButton(label: l.haveAccount, kind: BtnKind.text, big: true, onTap: () => _toDb(register: false)),
        ),
        _Choice(icon: Ic.phone, title: l.setupLocalTitle, text: l.setupLocalText, onTap: app.chooseLocal),
        const SizedBox(height: 12),
        Center(child: LangButton(settings: app.settings)),
      ],
    );
  }

  Widget _dbStep(BuildContext context) {
    final l = context.l;
    final tok = context.tok;
    final stepStyle = TextStyle(fontSize: Fs.step, height: 21 / Fs.step, color: tok.text);
    Widget step(int n, String text, [Widget? action]) => Semantics(
      container: true,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Transform.translate(
              offset: const Offset(0, -2),
              child: Container(
                width: 26,
                height: 26,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: tok.pc, shape: BoxShape.circle),
                child: Text(
                  '$n',
                  style: TextStyle(fontSize: Fs.sub, fontWeight: FontWeight.w500, color: tok.onPc),
                ),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  RichB(text, style: stepStyle),
                  if (action != null) Padding(padding: const EdgeInsets.only(top: 6), child: action),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    final openSupabase = AppButton(
      label: l.openSupabase,
      icon: Ic.ext,
      kind: BtnKind.tonal,
      height: 34,
      fontSize: Fs.sub,
      padding: 14,
      onTap: () => launchUrl(Uri.parse('https://supabase.com/dashboard'), mode: LaunchMode.externalApplication),
    );
    return AuthLayout(
      topPadding: 8,
      top: TopBar(title: l.connectDb, onBack: _back, backLabel: l.back),
      children: [
        _chips(l.dbWhere, [
          AppChip(label: l.dbSupabase, selected: !_sql, onTap: () => _setSql(false)),
          AppChip(label: l.dbOwnSql, selected: _sql, onTap: () => _setSql(true)),
        ]),
        if (_sql) ..._sqlForm(context, stepStyle) else ..._supabaseForm(context, stepStyle, step, openSupabase),
      ],
    );
  }

  /// Auswahl als Chips unter einer Beschriftung.
  static Widget _chips(String label, List<AppChip> chips) => LabeledField(
    label: label,
    child: Wrap(
      spacing: 8,
      runSpacing: 8,
      // Nur so breit wie der Text – sonst füllte jeder Chip eine ganze Zeile.
      children: [for (final c in chips) IntrinsicWidth(child: c)],
    ),
  );

  List<Widget> _sqlForm(BuildContext context, TextStyle stepStyle) {
    final l = context.l;
    final tok = context.tok;
    return [
      RichB(l.sqlLead, style: stepStyle),
      const SizedBox(height: 14),
      _chips(l.sqlKind, [
        for (final k in SqlKind.values) AppChip(label: k.label, selected: _kind == k, onTap: () => _setKind(k)),
      ]),
      AppField(
        label: l.sqlHost,
        controller: _host,
        hint: l.sqlHostHint,
        keyboardType: TextInputType.url,
        textInputAction: TextInputAction.next,
      ),
      AppField(
        label: l.sqlPort,
        controller: _port,
        keyboardType: TextInputType.number,
        maxLength: 5,
        textInputAction: TextInputAction.next,
      ),
      AppField(
        label: l.sqlDatabase,
        controller: _database,
        hint: l.sqlDatabaseHint,
        textInputAction: TextInputAction.next,
      ),
      AppField(
        label: l.sqlUser,
        controller: _user,
        autofillHints: const [AutofillHints.username],
        keyboardType: TextInputType.visiblePassword, // keine Wortvorschläge
        textInputAction: TextInputAction.next,
      ),
      AppField(
        label: l.sqlPassword,
        controller: _password,
        obscure: true,
        autofillHints: const [AutofillHints.password],
        textInputAction: TextInputAction.done,
        onSubmitted: (_) => _submitSql(),
      ),
      Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l.sqlTls,
                    style: TextStyle(fontSize: Fs.base, fontWeight: FontWeight.w500, color: tok.text),
                  ),
                  Text(
                    l.sqlTlsSub,
                    style: TextStyle(fontSize: Fs.meta, color: tok.sub),
                  ),
                ],
              ),
            ),
            AppSwitch(value: _tls, label: l.sqlTls, onChanged: (v) => setState(() => _tls = v)),
          ],
        ),
      ),
      // Sichtbare Warnung, solange TLS aus ist.
      if (!_tls) ErrorBox(l.sqlTlsOffWarning),
      if (_error != null) ErrorBox(_error!),
      if (_info != null)
        Semantics(
          liveRegion: true,
          child: Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: Row(
              children: [
                AppIcon(Ic.cloudok, size: 22, color: tok.p),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    _info!,
                    style: TextStyle(fontSize: Fs.base, color: tok.text),
                  ),
                ),
              ],
            ),
          ),
        ),
      Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: RichB(
          l.sqlPasswordNote,
          style: TextStyle(fontSize: Fs.meta, height: 18 / Fs.meta, color: tok.sub),
        ),
      ),
      AppButton(
        label: _testing ? l.sqlTesting : l.sqlTest,
        kind: BtnKind.tonal,
        big: true,
        loading: _testing,
        onTap: _testSql,
      ),
      const SizedBox(height: 10),
      AppButton(label: _connecting ? l.connecting : l.connect, big: true, loading: _connecting, onTap: _submitSql),
    ];
  }

  List<Widget> _supabaseForm(
    BuildContext context,
    TextStyle stepStyle,
    Widget Function(int n, String text, [Widget? action]) step,
    Widget openSupabase,
  ) {
    final l = context.l;
    final tok = context.tok;
    return [
      // Wer schon ein Konto hat, hat die Datenbank längst eingerichtet: nur erklären, warum
      // die Verbindung vor der Anmeldung kommt, statt die Einrichtung noch einmal zu zeigen.
      if (_existing) ...[
        RichB(l.connectExistingLead, style: stepStyle),
        Padding(
          padding: const EdgeInsets.only(top: 10, bottom: 18),
          child: Align(alignment: AlignmentDirectional.centerStart, child: openSupabase),
        ),
      ] else ...[
        step(1, l.setupStep1, openSupabase),
        step(
          2,
          l.setupStep2,
          AppButton(
            label: l.copySql,
            icon: Ic.copy,
            kind: BtnKind.tonal,
            height: 34,
            fontSize: Fs.sub,
            padding: 14,
            onTap: _copySql,
          ),
        ),
        step(3, l.setupStep3),
        step(4, l.setupStep4),
        const SizedBox(height: 4),
      ],
      AppField(
        label: l.projectUrl,
        controller: _url,
        hint: l.projectUrlHint,
        keyboardType: TextInputType.url,
        textInputAction: TextInputAction.next,
      ),
      AppField(
        label: l.publishableKey,
        controller: _key,
        hint: l.publishableKeyHint,
        keyboardType: TextInputType.visiblePassword, // Schlüssel: keine Wortvorschläge
        textInputAction: TextInputAction.done,
        onSubmitted: (_) => _submit(),
      ),
      if (_error != null) ErrorBox(_error!),
      Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: RichB(
          l.secretNote,
          style: TextStyle(fontSize: Fs.sub, height: 19 / Fs.sub, color: tok.sub),
        ),
      ),
      AppButton(label: _connecting ? l.connecting : l.connect, big: true, loading: _connecting, onTap: _submit),
    ];
  }
}

/// Auswahl-Karte im Willkommen-Bildschirm (.choice).
class _Choice extends StatelessWidget {
  const _Choice({required this.icon, required this.title, required this.text, required this.onTap});
  final Ic icon;
  final String title;
  final String text;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tok = context.tok;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Pressable(
        onTap: onTap,
        pressScale: 0.97,
        radius: BorderRadius.circular(Sizes.rChoice),
        semanticLabel: '$title. $text',
        excludeChildSemantics: true,
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: tok.card,
            borderRadius: BorderRadius.circular(Sizes.rChoice),
            boxShadow: tok.cardShadow,
          ),
          child: Row(
            children: [
              Container(
                width: 48,
                height: 48,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: tok.pc, borderRadius: BorderRadius.circular(Sizes.rSetupIcon)),
                child: AppIcon(icon, size: 26, color: tok.onPc),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(fontSize: Fs.input, fontWeight: FontWeight.w500, color: tok.text),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      text,
                      style: TextStyle(fontSize: Fs.sub, height: 18 / Fs.sub, color: tok.sub),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
