import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'data/cloud.dart';
import 'data/settings_store.dart';
import 'data/sql/sql_config.dart';
import 'data/store.dart';
import 'data/sync_service.dart';
import 'l10n/gen/app_localizations.dart';
import 'services/error_messages.dart';
import 'services/flick_export.dart';
import 'services/home_widgets.dart';
import 'services/launch_commands.dart';
import 'services/marketplace.dart';
import 'services/reminders.dart';
import 'services/updater.dart';
import 'theme/tokens.dart';
import 'util/dates.dart';
import 'util/fmt.dart';
import 'util/task_logic.dart';
import 'widgets/app_icon.dart';
import 'widgets/snack.dart';

/// Alle Dienste der App an einem Ort; über [AppScope] im Widget-Baum erreichbar.
class AppServices extends ChangeNotifier {
  AppServices({
    required this.settings,
    required this.store,
    required this.cloud,
    required this.sync,
    required this.reminders,
    this.updater,
    LaunchCommands? launch,
    FlickExport? flick,
    this.catalog = Catalog.empty,
  }) : launch = launch ?? LaunchCommands(),
       flick = flick ?? FlickExport() {
    _adoptFlickPlugin();
    updater?.addListener(_announceUpdate);
    updater?.beforeLaunch = store.flush;
    store.onLocalChange = _onLocalChange;
    store.addListener(_refreshRemindersAndWidgets);
    settings.addListener(_onSettingsChanged);
    sync.onPulled = _afterPull;
    settings.customColumns = () => [for (final c in store.boardColumns) c.listId];
    reminders.exactAllowed.addListener(_refreshRemindersAndWidgets);
    _lifecycle = AppLifecycleListener(onResume: _onResume);
    store.addListener(_scheduleNextChange);
    store.addListener(_followCategories);
    _scheduleNextChange();
  }

  /// Als eigene Liste eingeblendete Kategorien folgen ihrer Nachfolgerin, wenn sie gelöscht
  /// oder zusammengeführt werden – samt Platz in der Reihenfolge.
  void _followCategories() => settings.remapBoardCats(store.categoryIdFor);

  /// Startbildschirm-Widgets (Android): bekommen nach jeder Änderung die aktuellen Daten.
  final homeWidgets = HomeWidgets();

  /// Aufrufe von außen (`todoplaner://…`, z. B. aus dem Windows-Launcher Flick).
  final LaunchCommands launch;

  /// Windows: die heutigen Aufgaben als Liste für Flick (nur mit Plugin und wenn eingeschaltet).
  final FlickExport flick;

  /// Themes und Plugins, die diese App anbietet (Optionen → Erweiterungen).
  final Catalog catalog;

  /// Ist die Erweiterung [id] installiert, eingeschaltet und im Katalog?
  bool extensionOn(String id) => catalog.byId(id) != null && settings.isOn(id);

  /// Das Plugin „Flick“ ist aktiv (nur Windows): Abschnitt in den Optionen und Export der Liste.
  bool get flickActive => flick.dir != null && extensionOn(flickPluginId);

  /// Was der Flick-Export schreibt: die heutigen Aufgaben – oder `null` (Liste leeren), wenn das
  /// Plugin fehlt bzw. aus ist oder „Heutige Aufgaben für Flick“ aus ist.
  List<String>? flickEntries(AppLocalizations l) => flickActive && settings.flick ? flickTodayEntries(store, l) : null;

  /// Eingeschaltetes Theme aus dem Marktplatz; `null` = das gewählte der App.
  ThemeColors? get marketTheme => [
    for (final e in catalog.of(ExtKind.theme))
      if (settings.isOn(e.id)) ?e.colors,
  ].firstOrNull;

  /// Wer Flick schon vor dem Marktplatz benutzt hat (Schalter an oder schon Dateien geschrieben),
  /// bekommt das Plugin einmalig als installiert – sonst wäre die Liste nach dem Update weg.
  void _adoptFlickPlugin() {
    if (settings.extensionsKnown) return;
    final used = flick.dir != null && (settings.flick || flick.hasFiles);
    settings.updateDevice((s) {
      s.extensionsKnown = true;
      if (used) s.extensions[flickPluginId] = true;
    });
  }

  /// Installiert [e]. Plugins sind danach eingeschaltet, Themes erst nach „Theme verwenden“.
  void installExtension(MarketEntry e) => settings.updateDevice((s) => s.extensions[e.id] = e.kind == ExtKind.plugin);

  /// Schaltet [e] ein oder aus. Ein Theme schaltet dabei die anderen aus.
  void setExtensionOn(MarketEntry e, bool on) {
    if (!settings.isInstalled(e.id)) return;
    settings.updateDevice((s) {
      if (on && e.kind == ExtKind.theme) {
        for (final t in catalog.of(ExtKind.theme)) {
          if (s.isInstalled(t.id)) s.extensions[t.id] = false;
        }
      }
      s.extensions[e.id] = on;
    });
  }

  /// Entfernt [e]. Flick löscht dabei alles, was sein Export geschrieben hat.
  Future<void> removeExtension(MarketEntry e) async {
    settings.updateDevice((s) {
      s.extensions.remove(e.id);
      if (e.id == flickPluginId) s.flick = false;
    });
    if (e.id == flickPluginId) await flick.removeAll();
  }

  late final AppLifecycleListener _lifecycle;
  Timer? _nextChangeTimer;
  DateTime _nextChange = clock();

  /// Zurück in der App: Neues vom Server holen und „heute“ neu berechnen.
  void _onResume() {
    if (signedIn) sync.schedule(remote: true);
    // Die Erlaubnis für pünktliche Benachrichtigungen kann sich im System geändert haben.
    unawaited(reminders.refreshExact());
    // War die App im Hintergrund, kann der Zeitpunkt inzwischen vorbei sein.
    if (!clock().isBefore(_nextChange)) _listChanged();
  }

  /// Neu zeichnen, sobald sich die Liste von selbst ändert: um Mitternacht („Heute“, „Morgen“,
  /// Gewohnheiten) und wenn die Uhrzeit einer Abgabe vorbei ist (ab dann ist sie überfällig).
  void _scheduleNextChange() {
    _nextChangeTimer?.cancel();
    final now = clock();
    _nextChange = nextListChange(store.tasks, now);
    _nextChangeTimer = Timer(_nextChange.difference(now) + const Duration(seconds: 1), _listChanged);
  }

  /// Zeichnet neu; der Zeitgeber wird dabei neu gestellt (der Store meldet die Änderung).
  void _listChanged() => store.touch();

  final SettingsStore settings;
  final Store store;
  final Cloud cloud;
  final SyncService sync;
  final Reminders reminders;
  final snack = SnackController();

  /// Auto-Update (nur die installierte Windows-App; sonst `null` oder ohne Wirkung).
  final Updater? updater;
  bool _updateAnnounced = false;

  /// `true` = Einrichtung „Datenbank verbinden“ wurde aus Login/Optionen geöffnet.
  bool setupOpen = false;

  /// Die Anmeldung nach dem Verbinden im „Konto erstellen“-Modus starten.
  bool registerNext = false;

  StreamSubscription<AuthState>? _authSub;
  String? _userId;
  Timer? _reminderTimer;
  String? _reminderSig;
  AppLocalizations? _l;

  User? get user => cloud.user;

  /// Angemeldet: bei Supabase mit Konto, bei der eigenen SQL-Datenbank mit Passwort.
  bool get signedIn => switch (settings.syncMode) {
    SyncMode.cloud => user != null,
    SyncMode.sql => settings.sql?.hasPassword ?? false,
    SyncMode.none || SyncMode.local => false,
  };

  /// Eigene SQL-Datenbank eingerichtet, aber abgemeldet: Die Einrichtung fragt das Passwort neu ab.
  bool get sqlSignedOut => settings.syncMode == SyncMode.sql && !signedIn;

  /// Start fertig: Erst danach heißt „kein Konto“ wirklich abgemeldet (vorher stellt Supabase die
  /// Sitzung noch her).
  bool _started = false;

  /// Abgemeldet, aber die Daten liegen noch am Gerät: Widgets, Flick und Erinnerungen zeigen dann
  /// nichts davon (Befund AUTH-5).
  bool get _hideLocalData => _started && settings.syncs && !signedIn;

  /// Startet Supabase bzw. den Abgleich mit der eigenen SQL-Datenbank, falls eingerichtet.
  Future<void> boot() async {
    try {
      await _boot();
    } finally {
      _started = true;
      _refreshRemindersAndWidgets();
    }
  }

  Future<void> _boot() async {
    unawaited(updater?.check(silent: true));
    await sync.start();
    if (settings.syncMode == SyncMode.sql && signedIn) {
      await _onSignedIn(settings.sql!.owner);
      return;
    }
    if (settings.syncMode == SyncMode.cloud && settings.cloud != null) {
      try {
        await _initCloud(settings.cloud!);
      } on Object catch (e) {
        debugPrint('Supabase-Start fehlgeschlagen: ${e.runtimeType}');
      }
    }
  }

  Future<void> _initCloud(CloudConfig c) async {
    await _authSub?.cancel();
    await cloud.init(c);
    _authSub = cloud.authChanges.listen(
      (_) => unawaited(_authChanged()),
      onError: (Object e) => debugPrint('Anmelde-Meldung fehlerhaft: ${errorLogLine(e)}'),
    );
    await _authChanged();
  }

  /// Ist der Start von Supabase gescheitert (siehe [boot]), vor dem Anmelden noch einmal
  /// versuchen. Wirft, wenn es wieder nicht klappt (Text dazu über `friendlyErrorMessage`).
  Future<void> ensureCloud() async {
    final c = settings.cloud;
    if (settings.syncMode != SyncMode.cloud || c == null || cloud.ready) return;
    await _initCloud(c);
  }

  /// Wirft nie: Ein Fehler beim Übernehmen des Kontos landet sonst unbemerkt in der Zone, und
  /// ein neuer Versuch kehrte wegen `id == _userId` sofort zurück.
  Future<void> _authChanged() async {
    // Meldungen von Supabase zählen nur, solange Supabase gewählt ist.
    if (settings.syncMode != SyncMode.cloud) return;
    final id = cloud.user?.id;
    if (id == _userId) return;
    _userId = id;
    try {
      if (id != null) {
        if (!await _onSignedIn('${settings.cloud?.host}|$id')) {
          // Abgelehnt: wieder abmelden, die lokalen Daten bleiben.
          _userId = null;
          await cloud.signOut();
        }
      } else {
        await sync.detach();
      }
    } on Object catch (e) {
      // Beim nächsten Anstoß (neue Anmelde-Meldung, Abmelden) noch einmal von vorn.
      _userId = null;
      debugPrint('Kontowechsel fehlgeschlagen: ${errorLogLine(e)}');
    }
    _refreshRemindersAndWidgets();
    notifyListeners();
  }

  /// Fragt nach, ob [pending] noch nicht hochgeladene Änderungen gelöscht werden dürfen
  /// (`true` = löschen). Setzt der Bildschirm; ohne Bildschirm wird nichts gelöscht.
  Future<bool> Function(int pending)? confirmDiscard;

  /// Darf zu [owner] gewechselt werden? Gehören die lokalen Daten einem anderen Konto bzw. einer
  /// anderen Datenbank und ist davon noch etwas nicht hochgeladen, wird vorher nachgefragt.
  Future<bool> _mayDiscardFor(String owner) async {
    if (settings.owner == null || settings.owner == owner) return true;
    await store.refreshPending();
    if (store.pending == 0) return true;
    return await confirmDiscard?.call(store.pending) ?? false;
  }

  /// Vor dem Wechsel der Datenbank: Was noch in der Warteschlange liegt, zuerst hochladen.
  Future<void> _flush() async {
    await sync.idle();
    await sync.sync();
    await sync.idle();
  }

  /// Gehören die lokalen Daten einem anderen Konto [owner], werden sie verworfen (nach
  /// Rückfrage, wenn davon noch etwas nicht hochgeladen ist – siehe [_mayDiscardFor]);
  /// lokale Daten ohne Konto („Nur auf diesem Gerät“) werden hochgeladen.
  /// `false` = abgelehnt, es bleibt alles, wie es war.
  Future<bool> _onSignedIn(String owner, {bool asked = false}) async {
    if (settings.owner != owner) {
      if (settings.owner != null) {
        if (!asked && !await _mayDiscardFor(owner)) return false;
        // Ein noch laufender Abgleich darf nicht in die verworfenen Daten hineinschreiben.
        await sync.idle();
        await store.wipe();
      } else {
        await store.markAllDirty();
      }
      await settings.adoptOwner(owner);
    }
    // Nicht darauf warten, damit der Start bei langsamem Netz nicht hängt. Standard-
    // Kategorien erst nach dem ersten erfolgreichen Abruf (siehe [_afterPull]) – sonst
    // entstehen sie auf jedem Gerät doppelt.
    _firstSyncDone = false;
    unawaited(sync.attach());
    return true;
  }

  /// Erst nach dem ersten Abruf wissen wir, ob das Konto schon Kategorien hat.
  bool _firstSyncDone = false;

  void _afterPull() {
    if (!_firstSyncDone) {
      _firstSyncDone = true;
      // Gleichnamige Kategorien (z. B. Standard-Kategorien von zwei Geräten) zusammenführen.
      store.mergeDuplicateCategories();
      _ensureDefaults();
    }
    // Was ein anderes Gerät in einer hier gelöschten Kategorie angelegt hat, kommt erst jetzt an.
    store.reassignOrphans();
  }

  /// Die App braucht mindestens eine Kategorie. Beim allerersten Start werden die
  /// Standard-Kategorien in der gewählten Sprache angelegt (danach sind es eigene Einträge).
  void _ensureDefaults() {
    final l = _l;
    if (l == null) return;
    store.ensureDefaultCategories([
      (name: l.catHomework, color: ColorPreset.skyBlue.hex, offset: 1),
      (name: l.catTask, color: ColorPreset.mintGreen.hex, offset: 0),
      (name: l.catTest, color: ColorPreset.coral.hex, offset: 2),
      (name: l.catAppointment, color: ColorPreset.lavender.hex, offset: 0),
    ]);
  }

  /// Wird vom App-Bildschirm mit den aktuellen Texten aufgerufen.
  void enterApp(AppLocalizations l) {
    final changed = _l?.localeName != l.localeName;
    _l = l;
    _announceUpdate();
    reminders.setTexts(channelName: l.notifChannelName, channelDesc: l.notifChannelDesc);
    if (settings.syncMode == SyncMode.local || (signedIn && _firstSyncDone)) _ensureDefaults();
    if (changed) _refreshRemindersAndWidgets();
  }

  /// Die App braucht mindestens eine Kategorie, um eine Aufgabe anzulegen – notfalls
  /// sofort (auch vor dem ersten Abgleich; Doppelte werden danach zusammengeführt).
  void ensureCategoriesNow(AppLocalizations l) {
    _l = l;
    _ensureDefaults();
  }

  Future<void> chooseLocal() async {
    await settings.setLocalMode();
    setupOpen = false;
    notifyListeners();
  }

  /// Neue Datenbank übernehmen (nach erfolgreichem Verbindungstest).
  /// Danach kommt die Anmeldung – mit [register] als „Konto erstellen“, sonst als „Anmelden“.
  /// Vorher geht die Warteschlange noch an die alte Datenbank.
  Future<void> connectCloud(CloudConfig c, {bool register = true}) async {
    await _flush();
    await sync.detach();
    await sync.sql.close();
    await settings.setCloud(c);
    setupOpen = false;
    registerNext = register;
    _userId = null;
    await _initCloud(c);
    notifyListeners();
  }

  /// „Verbindung testen“: verbindet mit [c] und legt die Tabellen an. Wirft bei einem Fehler
  /// (Text dazu über `friendlyErrorMessage`).
  Future<void> testSql(SqlConfig c) => sync.sql.check(c);

  /// Eigene SQL-Datenbank übernehmen (nach erfolgreichem [testSql]). Angemeldet ist man damit
  /// schon – wie beim Kontowechsel werden fremde lokale Daten verworfen, eigene hochgeladen.
  /// Vorher geht die Warteschlange noch an die alte Datenbank; was dann noch fehlt, wird nur
  /// nach Rückfrage gelöscht. `false` = abgelehnt, es bleibt alles, wie es war.
  Future<bool> connectSql(SqlConfig c) async {
    await _flush();
    if (!await _mayDiscardFor(c.owner)) return false;
    await sync.detach();
    await sync.sql.close();
    await _authSub?.cancel();
    _authSub = null;
    _userId = null;
    await settings.setSql(c);
    setupOpen = false;
    registerNext = false;
    await _onSignedIn(c.owner, asked: true);
    notifyListeners();
    return true;
  }

  void openSetup() {
    setupOpen = true;
    notifyListeners();
  }

  void closeSetup() {
    setupOpen = false;
    notifyListeners();
  }

  bool _signingOut = false;

  /// Doppeltes Tippen startet kein zweites Abmelden. Scheitert das Abmelden am Server, wird der
  /// Zustand trotzdem neu gelesen.
  Future<void> signOut() async {
    if (_signingOut) return;
    _signingOut = true;
    try {
      snack.clear();
      registerNext = false; // nach dem Abmelden kommt „Anmelden“, nicht „Konto erstellen“
      _started = true;
      await _flush();
      await sync.detach();
      if (settings.syncMode == SyncMode.sql) {
        // Kein Konto in der App: Abmelden heißt, das Passwort vergessen. Die Daten bleiben am
        // Gerät und gehören weiter dieser Datenbank.
        await sync.sql.close();
        await settings.forgetSqlPassword();
        _refreshRemindersAndWidgets();
        notifyListeners();
        return;
      }
      try {
        await cloud.signOut();
      } finally {
        await _authChanged();
      }
    } finally {
      _signingOut = false;
    }
  }

  /// Einmal pro Start melden, dass es eine neue Version gibt (installiert wird in den Optionen).
  void _announceUpdate() {
    final l = _l, version = updater?.found?.version;
    if (l == null || version == null || _updateAnnounced || updater?.state != UpdateState.available) return;
    _updateAnnounced = true;
    snack.show(l.updateAvailable(version), icon: Ic.sync);
  }

  void _onLocalChange() {
    if (signedIn) sync.schedule();
  }

  void _onSettingsChanged() {
    if (settings.dirty && signedIn) sync.schedule();
    _refreshRemindersAndWidgets();
  }

  /// Nach jeder Änderung an Daten oder Einstellungen (gebündelt, mit kurzer Pause): die
  /// Startbildschirm-Widgets bekommen den neuen Stand und die Erinnerungen werden neu geplant.
  void _refreshRemindersAndWidgets() {
    _reminderTimer?.cancel();
    _reminderTimer = Timer(const Duration(milliseconds: 800), () {
      final l = _l;
      if (l == null) return;
      if (_hideLocalData) {
        unawaited(homeWidgets.clear());
        unawaited(flick.push(null));
        _rescheduleReminders(const []);
        return;
      }
      unawaited(homeWidgets.push(store, l, themeId: settings.theme));
      unawaited(flick.push(flickEntries(l)));
      final f = Fmt(l);
      // Kommt die Benachrichtigung schon an einem anderen Tag, steht das Datum dabei.
      String when(DateTime day, int start, int remind, String time) =>
          remind > start ? l.dayWithTime(f.wdDayMon(day), time) : time;
      final items = mergeReminders(
        upcomingReminders(
          store.tasks,
          (t) =>
              l.dayWithTime(store.catOf(t.categoryId).name, when(t.dueDate, t.dueTime!, t.remind, f.time(t.dueTime!))),
        ),
        upcomingBlockReminders(
          store.blocksOn,
          (b, day) => when(day, b.start, b.remind, l.rangeDash(f.time(b.start), f.time(b.end))),
          taskDone: (id) => store.taskById(id)?.done ?? false,
        ),
      );
      _rescheduleReminders(items);
    });
  }

  void _rescheduleReminders(List<Reminder> items) {
    // Nur neu planen, wenn sich an den Erinnerungen wirklich etwas geändert hat
    // (der Store meldet auch Gewohnheiten, Sync-Status usw.) – und einmal am Tag, weil nicht
    // überall beliebig weit vorausgeplant wird.
    final exact = settings.exactRemind && reminders.exactAllowed.value == true;
    final sig =
        '${isoDate(today())}|${settings.remind}|$exact|${items.map((r) => '${r.id}@${r.at.millisecondsSinceEpoch}:${r.title}:${r.body}').join(',')}';
    if (sig == _reminderSig) return;
    _reminderSig = sig;
    // Ging etwas schief, plant die nächste Änderung alles noch einmal.
    void retry() {
      if (_reminderSig == sig) _reminderSig = null;
    }
    unawaited(
      reminders.reschedule(items, enabled: settings.remind, exact: exact).then((ok) {
        if (!ok) retry();
      }, onError: (Object _) => retry()),
    );
  }

  /// Toast-Helfer: „Gespeichert“ bzw. offline „Am Gerät gespeichert“.
  bool get offlineCloud => settings.syncs && !sync.online;

  @override
  void dispose() {
    unawaited(_authSub?.cancel());
    _reminderTimer?.cancel();
    _nextChangeTimer?.cancel();
    store
      ..removeListener(_scheduleNextChange)
      ..removeListener(_refreshRemindersAndWidgets)
      ..removeListener(_followCategories)
      ..onLocalChange = null;
    settings.removeListener(_onSettingsChanged);
    reminders.exactAllowed.removeListener(_refreshRemindersAndWidgets);
    sync.onPulled = null;
    updater
      ?..removeListener(_announceUpdate)
      ..dispose();
    _lifecycle.dispose();
    snack.dispose();
    super.dispose();
  }
}

class AppScope extends InheritedWidget {
  const AppScope({super.key, required this.services, required super.child});
  final AppServices services;

  static AppServices of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<AppScope>()!.services;

  /// Ohne Abhängigkeit (für Aktionen in Callbacks).
  static AppServices read(BuildContext context) => context.getInheritedWidgetOfExactType<AppScope>()!.services;

  @override
  bool updateShouldNotify(AppScope oldWidget) => oldWidget.services != services;
}

/// Kurzer Zugriff in Widgets.
extension AppX on BuildContext {
  AppServices get app => AppScope.read(this);
  AppLocalizations get l => AppLocalizations.of(this);
}
