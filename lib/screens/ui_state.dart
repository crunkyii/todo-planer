import 'package:flutter/foundation.dart';

import '../data/models.dart';
import '../data/settings_store.dart';
import '../util/dates.dart';
import '../util/task_logic.dart';
import 'drag_order.dart';

enum AppTab { tasks, calendar, week, stats, settings }

enum SortMode { date, category, name }

/// Bildschirm-Zustand wie `state` im Prototyp (Tab, Filter, eingeklappte Abschnitte …).
class UiState extends ChangeNotifier {
  /// Mit [settings] bleiben Sortierung und „Erledigte ausblenden“ über einen Neustart erhalten.
  UiState([SettingsStore? settings]) : _settings = settings {
    if (settings != null) {
      _sort = SortMode.values.asNameMap()[settings.taskSort] ?? SortMode.date;
      _hideDone = settings.hideDone;
    }
  }

  final SettingsStore? _settings;

  AppTab tab = AppTab.tasks;

  /// Am Handy: Reihenfolge der Abschnitte, solange einer gezogen wird. Jede Änderung zählt
  /// [sectionDragTick] hoch – das baut nur die Aufgabenliste neu, nicht die ganze App.
  final sectionDrag = DragOrder();
  final sectionDragTick = ValueNotifier(0);

  /// Aufgabe, die kurz hervorgehoben werden soll (Flick: Enter auf einer Zeile). Ihre Karte
  /// scrollt ins Bild, pulsiert und setzt den Wert danach wieder auf `null`.
  final focusTask = ValueNotifier<String?>(null);

  /// Unterseite „Kategorien“ in den Optionen.
  bool cats = false;

  /// [filterAll], eine Kategorie-ID oder [filterHabits]. Zum Lesen [filterIn] nehmen.
  String filter = filterAll;

  /// Der Filter, der gerade gilt: Zeigt er auf eine Kategorie, die es nicht mehr gibt
  /// (z. B. am anderen Gerät gelöscht), gilt „Alle“ – sonst bliebe die Liste leer und kein
  /// Chip wäre markiert.
  String filterIn(Iterable<TaskCategory> categories) =>
      filter == filterAll || filter == filterHabits || categories.any((c) => c.id == filter) ? filter : filterAll;

  /// Schlüssel der Karte „Gewohnheiten“ in [collapsed] (hat nichts mit [filterHabits] zu tun).
  static const habitsCard = 'habits';

  /// Eingeklappte Abschnitte: `Section.name`, `k-<Kategorie>` oder [habitsCard].
  final Set<String> collapsed = {'done'};
  SortMode _sort = SortMode.date;
  SortMode get sort => _sort;
  set sort(SortMode v) {
    if (v == _sort) return;
    _sort = v;
    _settings?.updateDevice((s) => s.taskSort = v.name);
  }

  bool _hideDone = false;
  bool get hideDone => _hideDone;
  set hideDone(bool v) {
    if (v == _hideDone) return;
    _hideDone = v;
    _settings?.updateDevice((s) => s.hideDone = v);
  }

  /// `null` = Suche zu.
  String? search;

  DateTime calMonth = DateTime(clock().year, clock().month);
  DateTime calSel = today();

  /// Erster Tag der gezeigten Woche (nach `weekFirstDay`, nicht immer ein Montag).
  DateTime weekStart = weekStartOf(clock());

  /// Tagesansicht im Wochenplan: Stelle des Tags in der gezeigten Woche (0–6, ab [weekStart])
  /// oder `null` = ganze Woche.
  int? weekDay;
  int statRange = 7;
  String? heatSel;

  /// Richtung der letzten Seiten-Animation (+1 = nach rechts).
  int enterDir = 1;

  /// Art der letzten Wochen-Animation (Zoom in die Tagesansicht oder heraus).
  bool? zoomIn;

  void set(void Function(UiState s) f) {
    f(this);
    notifyListeners();
  }

  void goTab(AppTab t) {
    if (t == tab && !cats) return;
    enterDir = t.index >= tab.index ? 1 : -1;
    tab = t;
    cats = false;
    zoomIn = null;
    notifyListeners();
  }

  void toggleCollapsed(String id) {
    if (!collapsed.remove(id)) collapsed.add(id);
    notifyListeners();
  }

  /// Pfeile im Wochenplan: in der Woche ±7 Tage, in der Tagesansicht ±1 Tag; 0 = heute.
  void weekStep(int dir) {
    zoomIn = null;
    final wd = weekDay;
    if (wd == null) {
      weekStart = dir == 0 ? weekStartOf(clock()) : addDays(weekStart, 7 * dir);
    } else {
      final d = dir == 0 ? today() : addDays(weekStart, wd + dir);
      weekStart = weekStartOf(d);
      weekDay = weekPos(d);
    }
    notifyListeners();
  }

  /// Der Wochenbeginn wurde umgestellt: dieselbe Woche (bzw. denselben Tag) neu ausrichten.
  void weekFirstDayChanged() {
    final wd = weekDay;
    final t = today();
    final hasToday = dayDiff(t, weekStart) >= 0 && dayDiff(t, weekStart) < 7;
    // Ohne heute zählt die Mitte der gezeigten Woche – so bleibt möglichst viel von ihr stehen.
    final d = wd != null ? addDays(weekStart, wd) : (hasToday ? t : addDays(weekStart, 3));
    weekStart = weekStartOf(d);
    if (wd != null) weekDay = weekPos(d);
    notifyListeners();
  }

  void toggleWeekDay(int i) {
    zoomIn = weekDay == null;
    weekDay = weekDay == null ? i : null;
    notifyListeners();
  }

  /// Gibt auch die eigenen Zuhörer-Listen frei ([sectionDragTick], [focusTask]) –
  /// `AppShell` ruft das auf, wenn der Bildschirm verschwindet.
  @override
  void dispose() {
    sectionDragTick.dispose();
    focusTask.dispose();
    super.dispose();
  }
}
