import '../data/models.dart';
import 'dates.dart';

/// Wörter, bei denen sich eine Aufgabe jedes Jahr wiederholt (Deutsch und Englisch).
const yearlyWords = [
  'geburtstag',
  'jahrestag',
  'hochzeitstag',
  'namenstag',
  'todestag',
  'jubiläum',
  'jubilaeum',
  'birthday',
  'bday',
  'anniversary',
];

// Das ganze Wort samt Vorsilbe („Kindergeburtstag“), aber nicht mitten in einem längeren
// („Geburtstagsgeschenk kaufen“ ist kein Geburtstag).
final _yearlyRe = RegExp('\\p{L}*(?:${yearlyWords.join('|')})(?!\\p{L})', caseSensitive: false, unicode: true);

/// Wo im Titel das Wort steht, das die Aufgabe jährlich macht – `null`, wenn keines vorkommt.
({int start, int end})? yearlyMatch(String title) {
  final m = _yearlyRe.firstMatch(title);
  return m == null ? null : (start: m.start, end: m.end);
}

/// „Max Mustermanns Geburtstag“, „Hochzeitstag“ … wiederholen sich jedes Jahr.
bool isYearly(String title) => _yearlyRe.hasMatch(title);

/// Der nächste Jahrestag von [due], der nicht vor [from] liegt – auch wenn man erst Jahre
/// später abhakt, ist die neue Aufgabe nie schon überfällig.
DateTime nextYearly(DateTime due, DateTime from) {
  var d = nextYear(due);
  while (d.isBefore(sod(from))) {
    d = nextYear(d);
  }
  return d;
}

/// Derselbe Tag im nächsten Jahr (29. Februar → 28. Februar, danach bleibt es der 28.).
DateTime nextYear(DateTime d) =>
    d.month == 2 && d.day == 29 ? DateTime(d.year + 1, 2, 28) : DateTime(d.year + 1, d.month, d.day);

/// Wie sich [t] wiederholt: wie selbst gewählt – oder, nie gewählt, nach dem Titel
/// („Geburtstag“ → jährlich, sonst gar nicht).
Recurrence repeatOf(Task t) => t.recurrence ?? (isYearly(t.title) ? Recurrence.yearly : Recurrence.none);

/// Der nächste Termin einer Aufgabe mit Fälligkeit [due], der nicht vor [from] liegt – wie
/// [nextYearly] für jede Wiederholung. Ohne Wiederholung bleibt es [due].
DateTime nextOccurrence(Recurrence r, DateTime due, DateTime from) {
  final start = sod(due), first = sod(from);
  switch (r) {
    case Recurrence.none:
      return start;
    case Recurrence.yearly:
      return nextYearly(start, from);
    case Recurrence.daily:
      // Lange liegen geblieben: gleich der heutige Termin.
      final d = addDays(start, 1);
      return d.isBefore(first) ? first : d;
    case Recurrence.weekly || Recurrence.monthly:
      // Immer vom ersten Termin aus gezählt: gleicher Wochentag bzw. gleicher Tag im Monat.
      DateTime step(int n) => r == Recurrence.weekly ? addDays(start, 7 * n) : addMonths(start, n);
      var n = 1;
      while (step(n).isBefore(first)) {
        n++;
      }
      return step(n);
  }
}

/// [n] Monate nach [d], immer vom selben Tag aus gezählt: Gibt es den Tag im Zielmonat nicht
/// (31. → April), wird es dessen letzter Tag.
DateTime addMonths(DateTime d, int n) {
  final m = d.month - 1 + n;
  final year = d.year + m ~/ 12, month = m % 12 + 1;
  final last = DateTime(year, month + 1, 0).day;
  return DateTime(year, month, d.day < last ? d.day : last);
}

/// Abschnitte der Aufgabenliste in fester Reihenfolge.
enum Section { overdue, today, tomorrow, week, later, done }

/// „Erledigen am“ = Fälligkeit minus Vorlauf der Kategorie (Hausübung: Vortag).
DateTime doDate(Task t, int offset) => addDays(sod(t.dueDate), -offset);

/// Wann sich die Liste das nächste Mal von selbst ändert: um Mitternacht (neuer Tag) oder
/// vorher, sobald die Uhrzeit einer offenen Aufgabe vorbei ist (ab dann ist sie überfällig).
///
/// Dieselbe Rechnung (mit dem Kalender, also auch an den Tagen der Zeitumstellung richtig) macht
/// das Android-Widget für sich: `WidgetData.nextChangeMillis` (Kotlin).
DateTime nextListChange(Iterable<Task> tasks, DateTime now) {
  var next = addDays(sod(now), 1);
  for (final t in tasks) {
    if (!t.done && t.hasTime && t.due.isAfter(now) && t.due.isBefore(next)) next = t.due;
  }
  return next;
}

/// Überfällig erst, wenn die Abgabe vorbei ist: nach der Uhrzeit – ohne Uhrzeit gilt der
/// ganze Abgabetag (bis 23:59). Der Vorlauf der Kategorie macht eine Aufgabe nie überfällig,
/// er holt sie nur früher in die Liste.
///
/// Dieselbe Regel steht für die Android-Widgets in `WidgetData.isLate` (Kotlin) – beide
/// Stellen gemeinsam ändern.
bool isLate(Task t, {DateTime? now}) {
  if (t.done) return false;
  final n = now ?? clock();
  final deadline = t.hasTime ? t.due : addDays(sod(t.dueDate), 1);
  return t.hasTime ? deadline.isBefore(n) : !deadline.isAfter(n);
}

/// In welchem Abschnitt der Liste die Aufgabe steht. [offset] = Vorlauf ihrer Kategorie in Tagen.
Section sectionOf(Task t, int offset, {DateTime? now}) {
  if (t.done) return Section.done;
  final n = now ?? clock();
  if (isLate(t, now: n)) return Section.overdue;
  // Erledigen-Tag heute oder schon vorbei, Abgabe aber noch offen: gehört zu „Heute“.
  return _periodIn(dayDiff(doDate(t, offset), n), n);
}

/// Ob [t] zum Zeitraum-Filter einer eigenen Spalte passt. Erledigte zählen zu dem Zeitraum, in
/// dem sie stünden, wären sie noch offen; liegen sie zurück, passen sie zu keinem.
bool _inPeriods(Task t, List<String> periods, int offset, DateTime now) {
  if (!t.done) return periods.contains(sectionOf(t, offset, now: now).name);
  final d = dayDiff(doDate(t, offset), now);
  if (dayDiff(sod(t.dueDate), now) < 0) return false;
  return periods.contains(_periodIn(d, now).name);
}

/// Der Zeitraum, der in [days] Tagen liegt (heute und früher: „Heute“).
Section _periodIn(int days, DateTime now) {
  if (days <= 0) return Section.today;
  if (days == 1) return Section.tomorrow;
  return days <= 6 - weekPos(now) ? Section.week : Section.later;
}

/// Die Aufgaben einer eigenen Spalte: offene zuerst, dann nach [byDo].
List<Task> columnTasks(BoardColumn c, Iterable<Task> tasks, int Function(Task) offsetOf, {DateTime? now}) {
  final n = now ?? clock();
  final q = c.query.trim().toLowerCase();
  return [
    for (final t in tasks)
      if ((c.categories.isEmpty || c.categories.contains(t.categoryId)) &&
          (c.status == ColumnStatus.all || t.done == (c.status == ColumnStatus.done)) &&
          (c.periods.isEmpty || _inPeriods(t, c.periods, offsetOf(t), n)) &&
          _hasText(t, q))
        t,
  ]..sort((a, b) => doneLast(a, b) ?? byDo(a, b, offsetOf));
}

/// Ob [q] (klein geschrieben) in Titel, Notiz oder einer Unteraufgabe steht.
bool _hasText(Task t, String q) =>
    q.isEmpty || '${t.title} ${t.notes} ${t.subs.map((s) => s.title).join(' ')}'.toLowerCase().contains(q);

/// Ob eine Aufgabe in diesem Abschnitt in der Liste steht – laut „In Aufgaben zeigen“ ihrer
/// Kategorie. Überfällige und erledigte zählen wie „Heute“: Die sieht man, außer bei „Nie“.
/// Das Android-Widget hat dieselbe Regel: `WidgetData.shownInList` (Kotlin) – beide gleich halten.
bool shownInList(ListFrom from, Section s) {
  if (from == ListFrom.never) return false;
  final last = switch (from) {
    ListFrom.always || ListFrom.never => Section.later,
    ListFrom.week => Section.week,
    ListFrom.tomorrow => Section.tomorrow,
    ListFrom.today => Section.today,
  };
  return s == Section.done || s.index <= last.index;
}

/// Sortierung nach Erledigen-Tag, dann nach Fälligkeit.
int byDo(Task a, Task b, int Function(Task) offsetOf) {
  final c = doDate(a, offsetOf(a)).compareTo(doDate(b, offsetOf(b)));
  return c != 0 ? c : a.due.compareTo(b.due);
}

/// Die offenen Aufgaben, nach [byDo] sortiert – gleiche Reihenfolge wie die Aufgabenliste
/// (für Startbildschirm-Widgets und den Flick-Export).
List<Task> openTasksByDo(Iterable<Task> tasks, int Function(Task) offsetOf) =>
    tasks.where((t) => !t.done).toList()..sort((a, b) => byDo(a, b, offsetOf));

/// Offene vor erledigten; `null` = beide gleich (dann weiter sortieren).
int? doneLast(Task a, Task b) => a.done == b.done ? null : (a.done ? 1 : -1);

/// Filter der Aufgabenliste: alle Kategorien …
const filterAll = 'alle';

/// … oder nur die Gewohnheiten (alles andere ist die ID einer Kategorie).
const filterHabits = 'habits';

/// Offene Kategorien je Tag (`yyyy-mm-dd`) – für die Punkte im Kalender. Ein Durchlauf, statt
/// für jeden Tag alle Aufgaben zu durchsuchen.
Map<String, Set<String>> openCategoriesByDay(Iterable<Task> tasks) {
  final byDay = <String, Set<String>>{};
  for (final t in tasks) {
    if (!t.done) (byDay[isoDate(t.dueDate)] ??= <String>{}).add(t.categoryId);
  }
  return byDay;
}

/// Filtert nach Kategorie ([filterAll] oder eine ID), „Erledigte ausblenden“ und Suchtext
/// (auch in Notiz und Unteraufgaben).
List<Task> filterTasks(Iterable<Task> tasks, {required String filter, required bool hideDone, String? search}) {
  final q = (search ?? '').trim().toLowerCase();
  return [
    for (final t in tasks)
      if ((filter == filterAll || t.categoryId == filter) && !(hideDone && t.done) && _hasText(t, q)) t,
  ];
}

/// Vorschlag für die Kategorie einer neuen Aufgabe: die, die zuletzt am häufigsten benutzt
/// wurde. Gezählt werden die [recent] zuletzt angelegten Aufgaben – so passt sich der
/// Vorschlag an, wenn sich die Gewohnheit ändert. Bei Gleichstand gewinnt die zuletzt
/// benutzte; ohne Aufgaben die erste Kategorie.
String? suggestCategory(Iterable<Task> tasks, List<String> categoryIds, {int recent = 20}) {
  if (categoryIds.isEmpty) return null;
  final latest = tasks.where((t) => categoryIds.contains(t.categoryId)).toList()
    ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
  final count = <String, int>{};
  for (final t in latest.take(recent)) {
    count[t.categoryId] = (count[t.categoryId] ?? 0) + 1;
  }
  // Die Map merkt sich die Reihenfolge des Einfügens: zuerst steht die zuletzt benutzte.
  var best = categoryIds.first;
  var bestCount = 0;
  count.forEach((id, n) {
    if (n > bestCount) {
      best = id;
      bestCount = n;
    }
  });
  return best;
}
