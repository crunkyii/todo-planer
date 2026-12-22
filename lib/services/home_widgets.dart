import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/models.dart';
import '../data/store.dart';
import '../l10n/gen/app_localizations.dart';
import '../theme/color_math.dart';
import '../theme/tokens.dart';
import '../util/dates.dart';
import '../util/fmt.dart';
import '../util/task_logic.dart';
import 'widget_config.dart';

/// Startbildschirm-Widgets (nur Android).
///
/// Die Widgets sind natives Android (Kotlin, `android/app/src/main/kotlin/.../widgets`).
/// Sie können die Datenbank der App nicht lesen – darum schreibt die App nach jeder
/// Änderung eine kleine Zusammenfassung als JSON in die Einstellungen ([prefsKey]) und
/// sagt Android über einen Kanal Bescheid, dass neu gezeichnet werden soll.
class HomeWidgets {
  static const prefsKey = 'widget.v1';
  static const _channel = MethodChannel('todo_liste/widgets');

  /// Höchstens so viele künftige Aufgaben je Kategorie wandern ins Widget (es zeigt ohnehin nur
  /// wenige). Was heute dran oder überfällig ist, kommt immer ganz mit – sonst stimmten die
  /// Zahlen „heute“ und „überfällig“ nicht.
  static const maxTasks = 60;

  /// Wird aufgerufen, wenn im Widget auf „+“ getippt wurde.
  VoidCallback? _onNewTask;
  bool _pendingNewTask = false;
  bool _listening = false;

  /// Was [push] zuletzt unter [prefsKey] geschrieben hat. Dort schreibt aber auch Android
  /// (`WidgetData.save` nach einem Haken im Widget) – nach einem Merkzettel gilt der Wert darum
  /// nicht mehr, siehe [applyHabitToggles].
  String? _last;

  bool get _android => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// Gibt es hier Startbildschirm-Widgets (nur Android)?
  bool get supported => _android;

  Store? _store;

  /// Meldet einen „+“-Tipp, der die App gestartet hat, sobald jemand zuhört, und übernimmt
  /// Gewohnheiten, die im Widget abgehakt wurden, in [store].
  Future<void> listen(VoidCallback onNewTask, {Store? store}) async {
    _onNewTask = onNewTask;
    _store = store;
    if (_pendingNewTask) {
      _pendingNewTask = false;
      onNewTask();
    }
    if (!_android || _listening) return;
    _listening = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'action' && call.arguments == 'new_task') _newTask();
      if (call.method == 'action' && call.arguments == 'habits') await applyHabitToggles();
    });
    await applyHabitToggles();
    try {
      if (await _channel.invokeMethod<String>('initialAction') == 'new_task') _newTask();
    } on MissingPluginException {
      // Tests und andere Plattformen: kein Widget-Kanal.
    } on PlatformException catch (e) {
      debugPrint('Widget-Start nicht abgefragt: ${e.code}');
    }
  }

  /// Holt die im Widget abgehakten Gewohnheiten von Android und trägt sie in die Daten ein
  /// (beim Start, beim Zurückkommen in die App und sofort, wenn die App im Hintergrund läuft).
  /// Android streicht den Merkzettel erst, wenn die App ihn gespeichert hat und quittiert –
  /// endet die App vorher oder geht etwas schief, kommt er beim nächsten Mal wieder.
  Future<void> applyHabitToggles() async {
    final store = _store;
    if (!_android || store == null) return;
    try {
      final raw = await _channel.invokeMethod<String>('takeHabitToggles');
      if (raw == null) return;
      // Android hat die Zusammenfassung schon selbst geändert: Der nächste [push] schreibt den
      // Stand des Stores sicher zurück, auch wenn er gleich aussieht wie vorher.
      _last = null;
      applyWidgetHabitToggles(store, raw);
      await store.flush();
      await _channel.invokeMethod<void>('ackHabitToggles', raw);
    } on MissingPluginException {
      // Tests: kein Widget-Kanal.
    } on PlatformException catch (e) {
      debugPrint('Widget-Gewohnheiten nicht übernommen: ${e.code}');
    } on Object catch (e) {
      // Nicht quittiert: Der Merkzettel kommt beim nächsten Mal wieder. Der Start der App und
      // die Abfrage eines „+“-Tipps danach hängen nicht daran.
      debugPrint('Widget-Gewohnheiten nicht übernommen: ${e.runtimeType}');
    }
  }

  /// Meldet [onNewTask] ab – nur, wenn nicht schon ein neuer App-Bildschirm übernommen hat
  /// (Wechsel mit Animation). Danach bleiben abgehakte Gewohnheiten in Android liegen, bis
  /// wieder jemand zuhört (abgemeldet gehören sie zu keinem Konto).
  void unlisten(VoidCallback onNewTask) {
    if (_onNewTask != onNewTask) return;
    _onNewTask = null;
    _store = null;
  }

  void _newTask() {
    final cb = _onNewTask;
    if (cb == null) {
      _pendingNewTask = true;
    } else {
      cb();
    }
  }

  /// Die Widgets, die gerade am Startbildschirm liegen (Optionen → „Widgets“) – leer, wenn es
  /// keine gibt oder Android sie nicht nennen kann.
  Future<List<PlacedWidget>> placed() async {
    if (!_android) return const [];
    try {
      return parsePlacedWidgets(await _channel.invokeListMethod<Object?>('placed'));
    } on MissingPluginException {
      return const [];
    } on PlatformException catch (e) {
      debugPrint('Widgets nicht abgefragt: ${e.code}');
      return const [];
    }
  }

  /// Öffnet die Einstellungen des Widgets [id]. Manche Startbildschirme (z. B. ColorOS) bieten
  /// beim Gedrückthalten keine „Einstellungen“ an – dort geht es nur so. `false`, wenn es das
  /// Widget nicht mehr gibt.
  Future<bool> configure(int id) async {
    if (!_android) return false;
    try {
      return await _channel.invokeMethod<bool>('configure', id) ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException catch (e) {
      debugPrint('Widget-Einstellungen nicht geöffnet: ${e.code}');
      return false;
    }
  }

  /// Schreibt die Zusammenfassung und lässt die Widgets neu zeichnen (nur wenn sich etwas geändert hat).
  Future<void> push(Store store, AppLocalizations l, {required String themeId}) async {
    if (!_android) return;
    final json = jsonEncode(buildWidgetSnapshot(store, l, themeId: themeId));
    if (json == _last) return;
    _last = json;
    await _write(json);
  }

  /// Leert die Widgets (nach dem Abmelden): Ohne Zusammenfassung zeigen sie keine Aufgaben und
  /// Gewohnheiten mehr.
  Future<void> clear() async {
    if (!_android || _last == '') return;
    _last = '';
    await _write(null);
  }

  Future<void> _write(String? json) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final ok = json == null ? await prefs.remove(prefsKey) : await prefs.setString(prefsKey, json);
      if (!ok) throw StateError('nicht gespeichert');
      await _channel.invokeMethod<void>('update');
    } on MissingPluginException {
      // Tests: kein Widget-Kanal.
    } on Object catch (e) {
      // Beim nächsten Anstoß denselben Stand noch einmal versuchen.
      if (_last == (json ?? '')) _last = null;
      debugPrint('Widgets nicht aktualisiert: ${e is PlatformException ? e.code : e.runtimeType}');
    }
  }
}

/// Ein Widget am Startbildschirm: seine ID bei Android und seine Art.
typedef PlacedWidget = ({int id, WidgetKind kind});

/// Liest die Antwort von Android (`[{id, kind}, …]`). Unbekannte Arten (neuere Android-Seite) und
/// unlesbare Einträge fallen weg.
List<PlacedWidget> parsePlacedWidgets(List<Object?>? raw) => [
  for (final e in raw ?? const <Object?>[])
    if (e case {'id': final int id, 'kind': final String kind})
      if (WidgetKind.values.asNameMap()[kind] case final k?) (id: id, kind: k),
];

/// Trägt ein, was im Widget abgehakt wurde. [json] ist der Merkzettel von Android:
/// `{"<Gewohnheit>|<Tag>": {"d": true/false, "t": <ms seit 1970>}}` – der zuletzt gewünschte
/// Zustand je Gewohnheit und Tag und wann getippt wurde. Hat ein anderes Gerät den Tag danach
/// geändert, gewinnt dessen Stand; sonst zählt der Zeitpunkt des Tipps, nicht der des Übernehmens.
/// Ältere Versionen schrieben nur `true/false` (ohne Zeitpunkt: gilt wie bisher sofort).
/// Unbekannte Gewohnheiten und kaputte Einträge werden übersprungen. Gibt zurück, wie viele
/// Tage sich geändert haben.
int applyWidgetHabitToggles(Store store, String? json) {
  if (json == null) return 0;
  final Object? data;
  try {
    data = jsonDecode(json);
  } on FormatException {
    return 0;
  }
  if (data is! Map<String, dynamic>) return 0;
  final known = {for (final h in store.habits) h.id};
  final days = <({String habitId, String day, bool done, DateTime? at})>[];
  data.forEach((key, value) {
    final cut = key.lastIndexOf('|');
    final (done, at) = switch (value) {
      bool d => (d, null),
      {'d': bool d, 't': int t} when t > 0 => (d, DateTime.fromMillisecondsSinceEpoch(t, isUtc: true)),
      _ => (null, null),
    };
    if (cut <= 0 || done == null) return;
    final id = key.substring(0, cut);
    final day = key.substring(cut + 1);
    if (!known.contains(id) || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(day)) return;
    days.add((habitId: id, day: day, done: done, at: at));
  });
  // Alle auf einmal: eine Neuzeichnung und ein Abgleich statt einer je Tag.
  return store.setHabitDays(days);
}

/// Alles, was die Widgets brauchen – ohne Datum von „heute“: Das rechnet das Widget selbst,
/// damit es auch nach Mitternacht stimmt, wenn die App nicht läuft.
///
/// - `tasks`: offene Aufgaben, sortiert wie die Aufgabenliste (erst nach `s`, dann nach `d`): alle,
///   die heute dran oder überfällig sind,
///   dazu je Kategorie höchstens [HomeWidgets.maxTasks] künftige (`t` Titel, `d` Abgabetag, `s` Tag, ab dem sie in der
///   Liste steht (Abgabe minus Vorlauf der Kategorie), `m` Minuten oder null, `c` Farbe,
///   `k` Kategorie)
/// - `cats`: Kategorien (`id`, `n` Name, `c` Farbe, `l` „In Aufgaben zeigen“ als [ListFrom]-Name) –
///   jedes Widget kann auf einzelne davon eingestellt werden; ohne Auswahl filtert es wie
///   [shownInList] (`WidgetData.tasks` in Kotlin); `more` (nur wenn gekappt): Listen-Tag der ersten
///   künftigen Aufgabe, die fehlt – ab da zeigt „Demnächst“ die Zahl mit „+“
/// - `wf`: erster Tag der Woche (0 = Montag) für den Abschnitt „Diese Woche“
/// - `habits`: Gewohnheiten (`id`, `n` Name, `c` Farbe, `days` erledigte Tage der letzten 14 Tage)
/// - `labels`: Texte in der Sprache der App (`until`/`untilDate` mit `{}` als Platz für Tag/Uhrzeit,
///   `habitDone`/`habitOpen` mit `{}` für den Namen einer Gewohnheit – für den Bildschirmleser;
///   `more` mit `{}` für die Anzahl der Zeilen, die nicht mehr ins Widget passen);
///   `wd` Wochentage Mo–So; `mon` Monate kurz (Jän.–Dez.); `lang` für das Datumsformat
/// - `accent` / `accentDark`: Primärfarbe des gewählten Themes
Map<String, Object?> buildWidgetSnapshot(Store store, AppLocalizations l, {required String themeId}) {
  final f = Fmt(l);
  int offset(Task t) => store.catOf(t.categoryId).offset;
  // Gleiche Reihenfolge wie die Aufgabenliste der App.
  final open = openTasksByDo(store.tasks, offset);
  final t0 = today();
  final sent = <Task>[];
  final perCat = <String, int>{};
  final more = <String, String>{};
  for (final t in open) {
    final s = doDate(t, offset(t));
    if (!s.isAfter(t0)) {
      sent.add(t);
      continue;
    }
    final k = store.catOf(t.categoryId).id;
    if ((perCat[k] ?? 0) < HomeWidgets.maxTasks) {
      perCat.update(k, (n) => n + 1, ifAbsent: () => 1);
      sent.add(t);
    } else {
      more.putIfAbsent(k, () => isoDate(s));
    }
  }
  final recent = [for (var i = 0; i < 14; i++) isoDate(addDays(t0, -i))];
  final th = themeOf(themeId);
  return {
    // Version des Formats – noch liest sie niemand; sie ist für spätere Änderungen da.
    'v': 1,
    'lang': l.localeName,
    'accent': toHex(AppTokens.build(th, dark: false).p),
    'accentDark': toHex(AppTokens.build(th, dark: true).p),
    'labels': {
      'today': l.today,
      'tomorrow': l.tomorrow,
      'yesterday': l.yesterday,
      'overdue': l.overdue,
      'upcoming': l.widgetUpcoming,
      'habits': l.habits,
      'nothingDue': l.nothingDue,
      'noHabits': l.widgetNoHabits,
      'newTask': l.newTask,
      'until': l.widgetUntil('{}'),
      'untilDate': l.widgetUntilDate('{}'),
      // Für den Bildschirmleser: Name und Zustand einer Gewohnheit (`{}` = Name).
      'habitDone': l.widgetHabitDone('{}'),
      'habitOpen': l.widgetHabitOpen('{}'),
      // Letzte Zeile, wenn nicht alle Aufgaben ins Widget passen (`{}` = Anzahl).
      'more': l.widgetMoreRows('{}'),
      'moreInApp': l.widgetMoreInApp,
    },
    'wd': [for (var i = 0; i < 7; i++) f.wd(i)],
    'mon': [for (var m = 1; m <= 12; m++) f.monShort(DateTime(2024, m))],
    'cats': [
      for (final c in store.categories)
        {'id': c.id, 'n': c.name, 'c': c.color, 'l': c.listFrom.name, 'more': ?more[c.id]},
    ],
    'wf': weekFirstDay,
    'tasks': [
      for (final t in sent)
        {
          't': t.title,
          'd': isoDate(t.dueDate),
          's': isoDate(doDate(t, offset(t))),
          'm': t.dueTime,
          // Gelöschte oder noch unbekannte Kategorie: dieselbe Ersatz-Kategorie wie in der App.
          'c': store.catOf(t.categoryId).color,
          'k': store.catOf(t.categoryId).id,
        },
    ],
    'habits': [
      for (final h in store.habits)
        {'id': h.id, 'n': h.name, 'c': h.color, 'days': recent.where((d) => store.habitDone(h.id, d)).toList()},
    ],
  };
}
