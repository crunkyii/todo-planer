import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show AssetBundle;

import '../data/models.dart';
import '../data/store.dart';
import '../l10n/gen/app_localizations.dart';
import '../util/dates.dart';
import '../util/fmt.dart';
import '../util/task_logic.dart';
import 'launch_commands.dart';

/// Die heutigen Aufgaben für den Windows-Launcher Flick (https://github.com/Whiskey-Bravo/flick).
///
/// Flick hat keine Erweiterungen, die Text von einem Programm abholen. Ein Flick-Shortcut mit
/// `pick = "<Ordner>"` zeigt aber die **Unterordner** eines Ordners als Liste in der Leiste.
/// Darum legt die App für jede heutige Aufgabe einen leeren Ordner an, dessen Name die Zeile
/// ist (`08∶00 Mathe lernen`). Flick sortiert die Ordner nach Namen – eine unsichtbare Nummer
/// vorne hält die Reihenfolge der App. Die Datenbank liest Flick nie.
///
/// Nur unter Windows, nur mit installiertem Plugin „Flick“ (Optionen → Erweiterungen) und nur, wenn
/// „Heutige Aufgaben für Flick“ an ist.
class FlickExport {
  /// [dir] braucht einen Elternordner (daneben liegen die Symbole); Trenner am Ende fallen weg.
  FlickExport({String? dir, @visibleForTesting Future<void> Function(Directory)? deleteDir})
    : dir = _checked(dir ?? defaultDir()),
      _deleteDir = deleteDir ?? _delete;

  static String? _checked(String? dir) {
    if (dir == null) return null;
    flickIconDir(dir);
    return dir.replaceAll(RegExp(r'[\\/]+$'), '');
  }

  /// Ohne Ordner: schreibt nie und zeigt keine Zeilen in den Optionen (Tests).
  FlickExport.off() : dir = null, _deleteDir = _delete;

  static Future<void> _delete(Directory d) => d.delete();

  /// Der Ordner, den der Flick-Shortcut „Aufgaben“ liest; `null` = nicht Windows.
  final String? dir;

  /// Mehr zeigt Flick in einer Liste nicht an (die Kopfzeile zählt mit).
  static const maxEntries = 50;

  /// Längster Ordnername (Windows erlaubt 255 Zeichen; Flick zeigt ohnehin nur eine Zeile).
  static const maxName = 120;

  /// `%LOCALAPPDATA%\ToDo Planer\Flick\Heute`.
  static String? defaultDir() {
    if (kIsWeb || !Platform.isWindows) return null;
    final base = Platform.environment['LOCALAPPDATA'];
    if (base == null || base.isEmpty) return null;
    return '$base\\ToDo Planer\\Flick\\Heute';
  }

  /// Neben [dir]: der Ordner mit den Symbolen der Shortcuts (`…\Flick\Icons`).
  String? get iconDir => switch (dir) {
    final d? => flickIconDir(d).replaceAll('/', Platform.pathSeparator),
    null => null,
  };

  /// Legt die Symbole der Shortcuts in [iconDir] ab. Überschreibt sie jedes Mal – so kommen neue
  /// Symbole einer neueren App-Version mit. Klappt das nicht, zeigt Flick sein eigenes Symbol.
  Future<void> writeIcons(AssetBundle bundle) async {
    final icons = iconDir;
    if (icons == null) return;
    try {
      await Directory(icons).create(recursive: true);
    } on FileSystemException catch (e) {
      debugPrint('Flick-Symbole nicht geschrieben: ${e.osError?.errorCode}');
      return;
    }
    // Je Symbol einzeln: Fehlt ein Asset (FlutterError) oder ist eine Datei gesperrt, fehlt nur dieses.
    for (final i in FlickIcon.values) {
      try {
        final data = await bundle.load(i.asset);
        await File('$icons${Platform.pathSeparator}${i.file}').writeAsBytes(
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
          flush: true,
        );
      } on Object catch (e) {
        debugPrint('Flick-Symbol ${i.file} nicht geschrieben: ${e.runtimeType}');
      }
    }
  }

  /// Liegen schon Dateien von Flick da (Liste oder Symbole)? Dann wurde Flick vor dem Marktplatz
  /// benutzt, und das Plugin gilt als installiert.
  bool get hasFiles {
    final d = dir, icons = iconDir;
    if (d == null || icons == null) return false;
    try {
      return Directory(d).existsSync() || Directory(icons).existsSync();
    } on FileSystemException {
      return false;
    }
  }

  /// Plugin entfernt: löscht die Liste, die Symbole und den Ordner `…\Flick`, sofern er dann leer ist.
  /// Wie beim Ausschalten bleibt alles, was nicht von der App ist.
  Future<void> removeAll() {
    final d = dir, icons = iconDir;
    if (d == null || icons == null) return _queue;
    _last = _retry;
    final sep = Platform.pathSeparator;
    return _queue = _queue
        .then((_) async {
          await _write(null);
          for (final i in FlickIcon.values) {
            final f = File('$icons$sep${i.file}');
            if (await f.exists()) await f.delete();
          }
          for (final path in [icons, icons.substring(0, icons.lastIndexOf(sep))]) {
            try {
              await Directory(path).delete();
            } on FileSystemException {
              // fehlt oder nicht leer: stehen lassen
            }
          }
        })
        .catchError((Object e) {
          debugPrint('Flick-Dateien nicht gelöscht: ${e.runtimeType}');
        });
  }

  /// Löscht einen leeren Ordner (Tests: ein gerade offener Ordner).
  final Future<void> Function(Directory) _deleteDir;

  /// Zuletzt geschriebener Stand: `null` = ausgeschaltet, [_retry] = unbekannt oder der letzte
  /// Versuch hat nicht ganz geklappt. Am Anfang unbekannt – sonst würde ein erstes „aus“ (`null`)
  /// nach dem Start übersprungen und alte Ordner blieben für immer liegen.
  Object? _last = _retry;

  /// Gleicht keinem Stand, auch nicht `null` – so schreibt der nächste [push] auf jeden Fall.
  static const _retry = Object();
  Future<void> _queue = Future.value();

  /// Schreibt [names] als Unterordner (`null` = Liste ausschalten und den Ordner leeren).
  /// Aufrufe laufen nacheinander; ein unveränderter Stand schreibt nichts.
  Future<void> push(List<String>? names) {
    final sig = names?.join('\n');
    if (dir == null || sig == _last) return _queue;
    _last = sig;
    // „Aus“, nichts in Arbeit und kein Ordner da: nichts aufzuräumen (der übliche Start).
    if (names == null && _pending == 0 && !_rootExists()) return _queue;
    _pending++;
    return _queue = _queue
        .then((_) async {
          // Ein alter Ordner war gerade offen: beim nächsten Mal noch einmal abgleichen.
          if (!await _write(names) && _last == sig) _last = _retry;
        })
        .catchError((Object e) {
          // Ordner gesperrt oder ohne Rechte: beim nächsten Mal noch einmal versuchen.
          _last = _retry;
          debugPrint('Flick-Liste nicht geschrieben: ${e.runtimeType}');
        })
        .whenComplete(() => _pending--);
  }

  int _pending = 0;

  bool _rootExists() {
    try {
      return Directory(dir!).existsSync();
    } on FileSystemException {
      return true;
    }
  }

  /// Ergebnis: `false`, wenn ein alter, leerer Ordner nicht gelöscht werden konnte.
  Future<bool> _write(List<String>? names) async {
    final root = Directory(dir!);
    if (names == null) {
      if (!await root.exists()) return true;
      final ok = await _sync(root, const []);
      // Nur löschen, wenn wirklich leer – sonst liegt dort etwas, das nicht von der App ist.
      try {
        await root.delete();
      } on FileSystemException {
        // nicht leer: stehen lassen
      }
      return ok;
    }
    await root.create(recursive: true);
    return _sync(root, names);
  }

  /// Gleicht die Unterordner von [root] mit [names] ab. Gelöscht werden nur **leere** Ordner
  /// (`delete` ohne `recursive`) – was jemand selbst hineingelegt hat, bleibt.
  /// Ergebnis: `false`, wenn ein leerer Ordner nicht wegging (gerade offen).
  Future<bool> _sync(Directory root, List<String> names) async {
    var ok = true;
    final want = names.toSet();
    final have = <String>{};
    await for (final e in root.list(followLinks: false)) {
      if (e is! Directory) continue;
      final name = e.path.substring(e.path.lastIndexOf(Platform.pathSeparator) + 1);
      if (want.contains(name)) {
        have.add(name);
      } else {
        try {
          await _deleteDir(e);
        } on FileSystemException {
          // Nicht leer: Das ist nicht von der App und bleibt. Leer, aber gerade offen: später noch einmal.
          if (await e.list().isEmpty) ok = false;
        }
      }
    }
    // Scheitert ein Name, kommen die übrigen trotzdem; danach der erste Fehler, damit erneut versucht wird.
    FileSystemException? failed;
    for (final n in names) {
      if (have.contains(n)) continue;
      try {
        await Directory('${root.path}${Platform.pathSeparator}$n').create();
      } on FileSystemException catch (e) {
        failed ??= e;
      }
    }
    if (failed != null) throw failed;
    return ok;
  }
}

/// Die Zeilen für Flick: Kopfzeile mit Datum, dann die offenen Aufgaben von heute und die
/// überfälligen – in derselben Reihenfolge und mit denselben Regeln („In Aufgaben zeigen“
/// der Kategorie) wie der Abschnitt „Heute“ der App.
List<String> flickTodayEntries(Store store, AppLocalizations l) => [
  for (final r in _flickRows(store, l, clock())) r.name,
];

/// Die Aufgabe hinter einer Flick-Zeile ([row] = Ordnername, wie Flick ihn als `{name}` schickt).
/// Zuerst genau, sonst nach dem sichtbaren Text – falls sich die Liste seit dem Schreiben
/// verschoben hat. Dabei zählt der Text mit und ohne „überfällig“: Lief die App seit gestern
/// nicht, zeigt Flick noch `Vokabeln`, die App kennt die Zeile aber schon als überfällig.
/// `null` = Kopfzeile, „Nichts fällig“ oder nicht mehr offen.
Task? flickTaskForRow(Store store, AppLocalizations l, String row) {
  final rows = _flickRows(store, l, clock());
  final exact = rows.where((r) => r.name == row).firstOrNull?.task;
  if (exact != null) return exact;
  final visible = _stripSortKey(row);
  final f = Fmt(l);
  bool matches(Task t) =>
      [false, true].any((overdue) => _stripSortKey(flickFolderName(0, _rowText(t, l, f, overdue: overdue))) == visible);
  return rows.where((r) => r.task != null && matches(r.task!)).firstOrNull?.task;
}

/// Der Text einer Aufgaben-Zeile, vor [flickFolderName].
String _rowText(Task t, AppLocalizations l, Fmt f, {required bool overdue}) {
  final title = t.hasTime ? l.flickTimed(f.time(t.dueTime!), t.title) : t.title;
  return overdue ? l.flickOverdue(title) : title;
}

List<({String name, Task? task})> _flickRows(Store store, AppLocalizations l, DateTime n) {
  final f = Fmt(l);
  int offset(Task t) => store.catOf(t.categoryId).offset;
  // Wie in der App: erst der Abschnitt „Überfällig“, dann „Heute“, jeweils nach Erledigen-Tag.
  final overdue = <(Task, String)>[], todays = <(Task, String)>[];
  for (final t in openTasksByDo(store.tasks, offset)) {
    final s = sectionOf(t, offset(t), now: n);
    if (s != Section.overdue && s != Section.today) continue;
    if (!shownInList(store.catOf(t.categoryId).listFrom, s)) continue;
    final overdueRow = s == Section.overdue;
    (overdueRow ? overdue : todays).add((t, _rowText(t, l, f, overdue: overdueRow)));
  }
  final rows = [...overdue, ...todays];
  final shown = rows.take(FlickExport.maxEntries - 1).toList();
  return [
    (name: flickFolderName(0, l.flickHeader(f.longDate(n), rows.length)), task: null),
    if (shown.isEmpty) (name: flickFolderName(1, l.nothingDue), task: null),
    for (var i = 0; i < shown.length; i++) (name: flickFolderName(i + 1, shown[i].$2), task: shown[i].$1),
  ];
}

/// Der Ordnername ohne die unsichtbare Sortiernummer.
String _stripSortKey(String name) => name.replaceAll(RegExp('^[${_sortDigits.join()}]+'), '');

/// Zeichen, die in Windows-Ordnernamen verboten sind, durch ähnlich aussehende ersetzt. Ebenso
/// `&`, `#`, `+` und `%`: Flick setzt den Namen als `{name}` in den Link – ob kodiert, ist nicht
/// belegt. Roh hätten sie dort eine Bedeutung (`&` trennt, `#` schneidet ab, `+` wird zum Leerzeichen).
const _lookalikes = {
  ':': '∶',
  '/': '∕',
  '\\': '∖',
  '*': '∗',
  '?': '？',
  '"': '”',
  '<': '‹',
  '>': '›',
  '|': 'ǀ',
  '&': '＆',
  '#': '＃',
  '+': '＋',
  '%': '％',
};

/// Unsichtbare Zeichen (Unicode „default ignorable“, nach Codepunkt aufsteigend) als Ziffern der
/// Sortiernummer: Flick zeigt sie nicht an, sortiert aber danach.
const _sortDigits = ['​', '‌', '‍', '⁠', '⁡', '⁢', '⁣', '⁤'];

/// Zwei unsichtbare Ziffern (Basis 8) reichen für [FlickExport.maxEntries] Zeilen.
String _sortKey(int index) => _sortDigits[index ~/ 8 % 8] + _sortDigits[index % 8];

/// Ein gültiger Windows-Ordnername für Zeile [index]. Vorne steht unsichtbar ihre Nummer – sie hält
/// die Reihenfolge, weil Flick die Ordner nach Namen sortiert, und macht den Namen eindeutig und nie
/// zu einem reservierten Namen wie `CON`.
String flickFolderName(int index, String text) {
  final clean = text
      .split('')
      .map((c) => _lookalikes[c] ?? (c.codeUnitAt(0) < 0x20 ? ' ' : c))
      .join()
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  var name = '${_sortKey(index)}$clean';
  if (name.length > FlickExport.maxName) {
    var cut = FlickExport.maxName - 1;
    // Kein halbes Emoji (UTF-16-Paar) stehen lassen.
    if ((name.codeUnitAt(cut - 1) & 0xFC00) == 0xD800) cut--;
    name = '${name.substring(0, cut)}…';
  }
  // Windows schneidet Punkte und Leerzeichen am Ende ab – dann passte der Name nicht mehr.
  return name.replaceAll(RegExp(r'[. ]+$'), '');
}

/// Die Symbole der Flick-Shortcuts (`assets/flick`).
enum FlickIcon {
  add('aufgabe_hinzufuegen.ico'),
  today('aufgaben_anzeigen.ico'),
  open('todo_planer_oeffnen.ico');

  const FlickIcon(this.file);
  final String file;
  String get asset => 'assets/flick/$file';
}

/// Namen der Flick-Shortcuts und die Tab-Auswahl von „todo“ – an dieser einen Stelle.
///
/// Absichtlich in jeder Sprache gleich (deutsch): Es sind Befehle, die man in Flick eintippt,
/// keine Anzeigetexte. Gleich halten mit `tool/flick/todo-planer.toml` (prüft test/flick_test.dart)
/// und den ARB-Texten `flickTodaySub`/`flickGuideList`. Die Tab-Namen versteht
/// `parseLaunchCommand` (deutsch und englisch).
abstract final class FlickNames {
  static const add = 'addAufgabe';
  static const today = 'Aufgaben';
  static const open = 'todo';
  static const tabs = ['Aufgaben', 'Kalender', 'Wochenplan', 'Statistik', 'Optionen'];
}

/// Ordner der Symbole zum Listen-Ordner [dir] (`…/Flick/Heute` → `…/Flick/Icons`), mit `/`.
/// Wirft [ArgumentError], wenn [dir] keinen Elternordner hat.
String flickIconDir(String dir) {
  final d = dir.replaceAll(r'\', '/').replaceAll(RegExp(r'/+$'), '');
  final cut = d.lastIndexOf('/');
  if (cut <= 0) throw ArgumentError.value(dir, 'dir', 'Ordner ohne Elternordner');
  return '${d.substring(0, cut)}/Icons';
}

/// Die Shortcuts für die `config.toml` von Flick (Optionen → „Flick-Shortcuts kopieren“).
/// [dir] ist der Ordner von [FlickExport]; die Namen der Shortcuts bleiben in jeder Sprache gleich.
String flickShortcuts(AppLocalizations l, String dir) {
  String q(String s) => '"${s.replaceAll(r'\', r'\\').replaceAll('"', r'\"')}"';
  final icons = flickIconDir(dir);
  String shortcut(String name, String about, FlickIcon icon, List<String> more) => [
    '[[shortcut]]',
    'name = ${q(name)}',
    'about = ${q(about)}',
    'icon = ${q('$icons/${icon.file}')}',
    ...more,
    '',
  ].join('\n');
  return [
    '# ToDo Planer → Flick (https://github.com/Whiskey-Bravo/flick)',
    '',
    shortcut(FlickNames.add, l.flickAboutAdd, FlickIcon.add, ['open = "$launchScheme://add"']),
    // Flick verlangt bei einer Liste {name} im Ziel – die App öffnet damit einfach „Aufgaben“.
    shortcut(FlickNames.today, l.flickAboutToday, FlickIcon.today, [
      'pick = ${q(dir.replaceAll(r'\', '/'))}',
      'open = "$launchScheme://tab/aufgaben?zeile={name}"',
    ]),
    shortcut(FlickNames.open, l.flickAboutTab, FlickIcon.open, [
      'choices = [${FlickNames.tabs.map(q).join(', ')}]',
      'open = "$launchScheme://tab/{name}"',
    ]),
  ].join('\n');
}
