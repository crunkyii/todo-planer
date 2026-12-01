import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import '../data/models.dart';
import '../util/dates.dart';

/// Eine geplante Benachrichtigung (Aufgabe oder Block, in der Zukunft).
class Reminder {
  const Reminder({required this.id, required this.at, required this.title, required this.body, this.taskId});
  final int id;

  /// Die Aufgabe, um die es geht (Block ohne Aufgabe: `null`).
  final String? taskId;
  final DateTime at;
  final String title;
  final String body;
}

/// [minutes] vor [time]. Ganze Tage nach dem Kalender: „1 Tag vorher“ ist auch über die
/// Zeitumstellung hinweg dieselbe Uhrzeit. Der Rest ist echte Zeit.
DateTime _before(DateTime time, int minutes) {
  const day = 24 * 60;
  return DateTime(
    time.year,
    time.month,
    time.day - minutes ~/ day,
    time.hour,
    time.minute,
  ).subtract(Duration(minutes: minutes % day));
}

/// So viele Tage im Voraus werden Blöcke geplant. Die App plant bei jedem Start neu.
const _blockDays = 14;

/// Höchstens so viele Aufgaben bzw. Blöcke werden auf einmal geplant.
const _taskLimit = 40, _blockLimit = 60;

/// Mindestabstand zu „jetzt“: Was früher fällig ist, wird nicht mehr geplant. Bis zum Planen
/// vergeht Zeit (beim ersten Mal der Erlaubnis-Dialog), und einen vergangenen Zeitpunkt lehnt
/// das Plugin ab.
const remindMinLead = Duration(seconds: 5);

/// Ob [at] noch weit genug in der Zukunft liegt, um sich zu melden.
bool _stillAhead(DateTime at, DateTime now) => at.isAfter(now.add(remindMinLead));

/// Wählt die nächsten offenen Aufgaben mit Uhrzeit aus, die sich melden sollen (höchstens [_taskLimit]).
List<Reminder> upcomingReminders(Iterable<Task> tasks, String Function(Task) body, {DateTime? now}) {
  final n = now ?? clock();
  final list = [
    for (final t in tasks)
      if (!t.done && !t.deleted && t.hasTime && t.remind != remindNone)
        if (_before(t.due, t.remind) case final at when _stillAhead(at, n)) (t, at),
  ]..sort((a, b) => a.$2.compareTo(b.$2));
  return [
    for (final (t, at) in list.take(_taskLimit))
      Reminder(id: t.id.hashCode & 0x7fffffff, at: at, title: t.title, body: body(t), taskId: t.id),
  ];
}

/// Die nächsten Blöcke, die sich melden sollen (höchstens [_blockLimit]). [blocksOn] liefert die
/// Blöcke eines Tages, [body] bekommt den Block und seinen Tag. Einmalige Blöcke, deren Aufgabe
/// erledigt ist ([taskDone]), melden sich nicht; wöchentliche gehen weiter.
List<Reminder> upcomingBlockReminders(
  List<WeekBlock> Function(DateTime day) blocksOn,
  String Function(WeekBlock, DateTime day) body, {
  bool Function(String taskId)? taskDone,
  DateTime? now,
}) {
  final n = now ?? clock();
  final end = addDays(n, _blockDays);
  final list = <(WeekBlock, DateTime, DateTime)>[];
  // Ein Block mit einer Woche Vorlauf meldet sich schon, wenn er selbst noch weiter weg ist.
  for (var i = 0; i <= _blockDays + remindMax ~/ (24 * 60); i++) {
    final day = addDays(sod(n), i);
    for (final b in blocksOn(day)) {
      if (b.remind == remindNone) continue;
      if (b.taskId case final id? when !b.repeat && (taskDone?.call(id) ?? false)) continue;
      final at = _before(DateTime(day.year, day.month, day.day, 0, b.start), b.remind);
      if (_stillAhead(at, n) && at.isBefore(end)) list.add((b, day, at));
    }
  }
  list.sort((a, b) => a.$3.compareTo(b.$3));
  return [
    for (final (b, day, at) in list.take(_blockLimit))
      Reminder(
        id: '${b.id}@${isoDate(day)}'.hashCode & 0x7fffffff,
        at: at,
        title: b.name,
        body: body(b, day),
        taskId: b.taskId,
      ),
  ];
}

/// Alles zusammen. Meldet sich eine Aufgabe schon selbst genau dann, wenn auch ihr Block
/// dran wäre, kommt nur die eine Benachrichtigung.
List<Reminder> mergeReminders(List<Reminder> tasks, List<Reminder> blocks) {
  final seen = {for (final r in tasks) (r.taskId, r.at)};
  return [
    ...tasks,
    for (final r in blocks)
      if (r.taskId == null || !seen.contains((r.taskId, r.at))) r,
  ];
}

/// Plant mit [schedule] auf die Minute genau, wenn [exact]; verweigert Android das (Erlaubnis
/// inzwischen entzogen), stattdessen ungenau. Ergebnis: ob es genau geklappt hat.
/// Fehlercode von flutter_local_notifications, wenn Android genaue Alarme verweigert.
const exactDeniedCode = 'exact_alarms_not_permitted';

Future<bool> scheduleExactOrInexact(
  Future<void> Function(AndroidScheduleMode mode) schedule, {
  required bool exact,
}) async {
  if (exact) {
    try {
      await schedule(AndroidScheduleMode.exactAllowWhileIdle);
      return true;
    } on PlatformException catch (e) {
      // Andere Plattformfehler sind kein „nicht erlaubt“ – die gehen an den Aufrufer.
      if (e.code != exactDeniedCode) rethrow;
      debugPrint('Genaue Erinnerung nicht erlaubt: ${e.code}');
    }
  }
  await schedule(AndroidScheduleMode.inexactAllowWhileIdle);
  return false;
}

/// Plant [items] einzeln mit [schedule]. Scheitert einer, kommen die übrigen trotzdem dran.
/// Was inzwischen zu knapp oder vorbei ist ([remindMinLead]), wird übersprungen. Hört auf, sobald
/// [stale] `true` liefert (eine neuere Planung läuft). Ergebnis: ob keiner gescheitert ist.
Future<bool> scheduleEach(
  List<Reminder> items,
  Future<void> Function(Reminder r) schedule, {
  bool Function()? stale,
  DateTime Function()? now,
}) async {
  var ok = true;
  for (final r in items) {
    if (stale?.call() ?? false) break;
    if (!_stillAhead(r.at, (now ?? clock)())) continue;
    try {
      await schedule(r);
    } on Object catch (e) {
      ok = false;
      debugPrint('Erinnerung konnte nicht geplant werden: ${e.runtimeType}');
    }
  }
  return ok;
}

/// Linux: meldet Erinnerungen nach der echten Uhrzeit. Ein Dart-Timer läuft nach einer Uhr, die im
/// Ruhezustand stillsteht – ein langer Timer käme nach zwei Stunden zugeklapptem Laptop zwei Stunden
/// zu spät. Darum wartet hier jeder Timer höchstens [tick] und vergleicht dann mit der Uhrzeit.
class WallClockAlarms {
  WallClockAlarms(this._show, {DateTime Function()? now, this.tick = const Duration(seconds: 30)})
    : _now = now ?? clock;
  final void Function(Reminder r) _show;
  final DateTime Function() _now;
  final Duration tick;
  final List<Reminder> _pending = [];
  Timer? _timer;

  /// Was noch aussteht, nach Zeitpunkt sortiert.
  List<Reminder> get pending => List.unmodifiable(_pending);

  void add(Reminder r) {
    _pending
      ..add(r)
      ..sort((a, b) => a.at.compareTo(b.at));
    _arm();
  }

  void clear() {
    _timer?.cancel();
    _timer = null;
    _pending.clear();
  }

  /// Meldet alles, was nach der Uhr fällig ist, und wartet dann auf das Nächste.
  @visibleForTesting
  void check() {
    final n = _now();
    while (_pending.isNotEmpty && !_pending.first.at.isAfter(n)) {
      _show(_pending.removeAt(0));
    }
    _arm();
  }

  /// Die nächste Wartezeit: bis zum nächsten Eintrag, aber nie länger als [tick].
  @visibleForTesting
  Duration? get nextWait {
    if (_pending.isEmpty) return null;
    final wait = _pending.first.at.difference(_now());
    return wait.isNegative ? Duration.zero : (wait < tick ? wait : tick);
  }

  void _arm() {
    _timer?.cancel();
    final wait = nextWait;
    _timer = wait == null ? null : Timer(wait, check);
  }
}

/// Erinnerungen per System-Benachrichtigung (Android, Windows). Unter Linux kann das
/// Plugin nicht vorplanen – dort erinnert die App, solange sie läuft ([WallClockAlarms]).
class Reminders {
  /// Kleines Icon der Benachrichtigungen unter Android: einfarbig mit durchsichtigem Grund
  /// (`res/drawable/ic_notification.xml`, in `res/raw/keep.xml` vor dem Schrumpfen geschützt).
  @visibleForTesting
  static const androidIcon = 'ic_notification';

  final _plugin = FlutterLocalNotificationsPlugin();
  late final _alarms = WallClockAlarms(
    // Läuft viel später als die Planung: Fehler (z. B. kein Benachrichtigungsdienst) selbst abfangen.
    (r) => unawaited(_showNow(r)),
  );
  bool _ready = false;
  bool _asked = false;
  String _channelName = 'Reminders';
  String _channelDesc = '';

  /// Android: ob das System genaue Alarme erlaubt; `null` = gibt es hier nicht (Windows, Linux).
  final exactAllowed = ValueNotifier<bool?>(null);

  /// Ob Erinnerungen überhaupt ankommen können: `false` = Benachrichtigungen verweigert oder der
  /// Start ist gescheitert, `null` = unbekannt (noch nicht gefragt, oder das System sagt es nicht).
  final notificationsAllowed = ValueNotifier<bool?>(null);

  AndroidFlutterLocalNotificationsPlugin? get _android =>
      _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();

  /// Fragt das System neu – die Erlaubnis lässt sich jederzeit dort ändern.
  Future<void> refreshExact() async {
    if (!_ready || !Platform.isAndroid) return;
    try {
      exactAllowed.value = await _android?.canScheduleExactNotifications() ?? false;
    } on Object catch (e) {
      debugPrint('Genaue Alarme nicht abfragbar: ${e.runtimeType}');
    }
    try {
      notificationsAllowed.value = await _android?.areNotificationsEnabled();
    } on Object catch (e) {
      debugPrint('Benachrichtigungen nicht abfragbar: ${e.runtimeType}');
    }
  }

  /// Öffnet die Systemseite für genaue Alarme (nur wenn sie noch nicht erlaubt sind).
  Future<void> askExact() async {
    try {
      await _android?.requestExactAlarmsPermission();
    } on Object catch (e) {
      debugPrint('Genaue Alarme nicht anfragbar: ${e.runtimeType}');
    }
    await refreshExact();
  }

  bool get _canSchedule => !kIsWeb && (Platform.isAndroid || Platform.isWindows);

  Future<void> init({required String appName}) async {
    if (kIsWeb || !(Platform.isAndroid || Platform.isWindows || Platform.isLinux)) return;
    try {
      tzdata.initializeTimeZones();
      await _plugin.initialize(
        settings: InitializationSettings(
          android: const AndroidInitializationSettings('@drawable/$androidIcon'),
          linux: LinuxInitializationSettings(defaultActionName: appName),
          windows: WindowsInitializationSettings(
            appName: appName,
            appUserModelId: 'at.todoliste.app',
            guid: '6a1f6b0e-3c2d-4f5e-9a7b-2c1d0e9f8a71',
          ),
        ),
      );
      _ready = true;
      await refreshExact();
    } on Object catch (e) {
      notificationsAllowed.value = false;
      debugPrint('Erinnerungen nicht verfügbar: ${e.runtimeType}');
    }
  }

  Future<void> _showNow(Reminder r) =>
      _plugin.show(id: r.id, title: r.title, body: r.body, notificationDetails: _details).catchError((Object e) {
        debugPrint('Erinnerung nicht angezeigt: ${e.runtimeType}');
      });

  void setTexts({required String channelName, required String channelDesc}) {
    _channelName = channelName;
    _channelDesc = channelDesc;
  }

  NotificationDetails get _details => NotificationDetails(
    android: AndroidNotificationDetails(
      'reminders',
      _channelName,
      channelDescription: _channelDesc,
      importance: Importance.high,
      priority: Priority.high,
    ),
    linux: const LinuxNotificationDetails(),
    windows: const WindowsNotificationDetails(),
  );

  Future<void> _last = Future.value();
  int _run = 0;

  /// Plant alle Erinnerungen neu. [enabled] = Schalter „Erinnerungen“,
  /// [exact] = pünktlich, sofern das System es erlaubt. Läuft noch eine Planung,
  /// hört sie auf – sonst legte sie nach dem Löschen hier noch Veraltetes an.
  /// Ergebnis: `false`, wenn etwas nicht geplant werden konnte – dann lohnt ein neuer Versuch.
  Future<bool> reschedule(List<Reminder> items, {required bool enabled, bool exact = false}) {
    final run = ++_run;
    final next = _last.then<bool>((_) => run == _run ? _reschedule(items, run, enabled: enabled, exact: exact) : true);
    // Die Kette darf an einem Fehler nicht hängen bleiben: sonst liefe keine spätere Planung mehr.
    _last = next.then<void>((_) {}, onError: (Object e) => debugPrint('Planung fehlgeschlagen: ${e.runtimeType}'));
    return next;
  }

  Future<bool> _reschedule(List<Reminder> items, int run, {required bool enabled, required bool exact}) async {
    if (!_ready) return true;
    _alarms.clear();
    try {
      // Was schon angezeigt wird, bleibt stehen (Info-Center); nur das Geplante fällt weg. Unter
      // Windows kennt das Plugin kein cancelAllPendingNotifications – dort einzeln löschen.
      if (_canSchedule) {
        if (Platform.isAndroid) {
          await _plugin.cancelAllPendingNotifications();
        } else {
          for (final p in await _plugin.pendingNotificationRequests()) {
            await _plugin.cancel(id: p.id);
          }
        }
      }
      if (!enabled || items.isEmpty) return true;
      if (Platform.isAndroid && !_asked) {
        _asked = true;
        notificationsAllowed.value = await _android?.requestNotificationsPermission() ?? notificationsAllowed.value;
      }
      var precise = exact && exactAllowed.value == true;
      return await scheduleEach(items, stale: () => run != _run, (r) async {
        if (_canSchedule) {
          precise = await scheduleExactOrInexact(
            (mode) => _plugin.zonedSchedule(
              id: r.id,
              title: r.title,
              body: r.body,
              scheduledDate: tz.TZDateTime.from(r.at, tz.UTC),
              notificationDetails: _details,
              androidScheduleMode: mode,
            ),
            exact: precise,
          );
        } else {
          if (r.at.difference(clock()).inDays > 7) return;
          _alarms.add(r);
        }
      });
    } on Object catch (e) {
      debugPrint('Erinnerungen konnten nicht geplant werden: ${e.runtimeType}');
      return false;
    }
  }
}
