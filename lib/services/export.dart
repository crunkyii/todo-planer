import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../data/models.dart';
import '../data/store.dart';
import '../l10n/gen/app_localizations.dart';
import '../util/dates.dart';
import '../util/fmt.dart';
import '../util/task_logic.dart';

/// Die drei Dateiformate des Exports.
enum ExportFormat {
  pdf('pdf', 'application/pdf'),
  txt('txt', 'text/plain'),
  csv('csv', 'text/csv');

  const ExportFormat(this.ext, this.mime);
  final String ext;
  final String mime;
}

/// Eine Tabelle des Exports (Aufgaben, Gewohnheiten …) als fertige Texte.
class ExportTable {
  const ExportTable(this.title, this.head, this.rows, {this.main = 0, this.wide = const {}});
  final String title;
  final List<String> head;
  final List<List<String>> rows;

  /// Spalte mit dem Namen des Eintrags (im Text-Export die Überschrift der Zeile).
  final int main;

  /// Weitere breite Spalten im PDF (Unteraufgaben, Notiz).
  final Set<int> wide;
}

/// Alles, was exportiert wird – in der Sprache der App, unabhängig vom Dateiformat.
class ExportData {
  const ExportData({required this.title, required this.stamp, required this.tables, this.note});
  final String title;

  /// Hinweis unter dem Stand – z. B. dass ältere erledigte Aufgaben fehlen (offline).
  final String? note;

  /// „Stand: 18.11.2026“
  final String stamp;
  final List<ExportTable> tables;
}

/// Sammelt alle Daten der App für den Export: Aufgaben (offene zuerst, nach Abgabe),
/// Gewohnheiten, Wochenplan und Kategorien.
///
/// Ältere erledigte Aufgaben liegen im Modus „Auf allen Geräten“ nur online: Der Aufrufer
/// holt sie vorher und gibt sie als [older] mit, dazu wie viele der Server nicht geliefert hat
/// ([olderMissing]). Ohne sie (offline) steht im Export ein Hinweis, wie viele fehlen.
ExportData buildExport(Store store, AppLocalizations l, Fmt f, {List<Task>? older, int olderMissing = 0}) {
  String yesNo(bool v) => v ? l.yes : l.no;

  final missing = older == null ? store.olderWaiting() : olderMissing;
  final tasks = [...store.tasksWithOlder, ...?older]..sort((a, b) => doneLast(a, b) ?? a.due.compareTo(b.due));
  // Erst die wöchentlichen, dann die einmaligen nach ihrer Woche; darin nach dem eingestellten
  // Wochenbeginn wie in der App, dann Beginn und Name.
  String week(WeekBlock b) => b.repeat || b.weekStart == null ? '' : b.weekStart!;
  final blocks = store.blocks
    ..sort((a, b) {
      final w = week(a).compareTo(week(b));
      if (w != 0) return w;
      final d = ((a.day - weekFirstDay) % 7).compareTo((b.day - weekFirstDay) % 7);
      if (d != 0) return d;
      return a.start != b.start ? a.start.compareTo(b.start) : a.name.compareTo(b.name);
    });

  return ExportData(
    title: l.appTitle,
    stamp: l.exportStamp(f.fullDate(today())),
    note: missing > 0 ? l.exportOlderMissing(missing) : null,
    tables: [
      ExportTable(
        l.navTasks,
        [l.colTitle, l.colCategory, l.colDue, l.time, l.done, l.yearly, l.subtasks, l.notes],
        [
          for (final t in tasks)
            [
              t.title,
              store.catOf(t.categoryId).name,
              f.fullDate(t.dueDate),
              t.dueTime == null ? '' : f.time(t.dueTime!),
              yesNo(t.done),
              yesNo(repeatOf(t) == Recurrence.yearly),
              [for (final s in t.subs) '${s.done ? '[x]' : '[ ]'} ${s.title}'].join(', '),
              t.notes,
            ],
        ],
        wide: const {6, 7},
      ),
      ExportTable(
        l.habits,
        [l.name, l.colDaysDone, l.colLastDone],
        [
          for (final h in store.habits)
            () {
              final days = store.habitDoneDays(h.id);
              return [h.name, '${days.length}', days.isEmpty ? '' : f.fullDate(parseIsoDate(days.last))];
            }(),
        ],
      ),
      ExportTable(
        l.weeklyPlan,
        [l.colDay, l.colFrom, l.colTo, l.name, l.everyWeek],
        [
          for (final b in blocks)
            [
              f.wdLong(b.day),
              f.time(b.start),
              f.time(b.end),
              b.name,
              b.repeat || b.weekStart == null ? l.yes : l.exportWeekOf(f.fullDate(parseIsoDate(b.weekStart!))),
            ],
        ],
        main: 3,
      ),
      ExportTable(
        l.categories,
        [l.name, l.colLeadDays],
        [
          for (final c in store.categories) [c.name, '${c.offset}'],
        ],
      ),
    ],
  );
}

/// Dateiname wie `todo-liste-2026-11-18.pdf`.
String exportFileName(ExportFormat format) => 'todo-liste-${isoDate(today())}.${format.ext}';

/// Die Datei im Format [format]. [commaCsv] wählt nur das CSV-Trennzeichen (`,` für Englisch,
/// sonst `;` wie in deutschem Excel) – die Sprache der Texte steckt schon in [data].
Future<Uint8List> exportBytes(ExportData data, ExportFormat format, {bool commaCsv = false}) async => switch (format) {
  // Das PDF entsteht in einem eigenen Isolate: Bei vielen Aufgaben dauert das Setzen der
  // Tabellen spürbar, und die Oberfläche soll dabei nicht stehen bleiben.
  ExportFormat.pdf => await Isolate.run(() => exportPdf(data)),
  ExportFormat.txt => utf8.encode(exportTxt(data)),
  // Mit BOM, damit Excel die Umlaute richtig liest.
  ExportFormat.csv => Uint8List.fromList([0xEF, 0xBB, 0xBF, ...utf8.encode(exportCsv(data, sep: commaCsv ? ',' : ';'))]),
};

/// Text zum Lesen: je Eintrag eine Zeile mit dem Namen, darunter die übrigen Angaben.
String exportTxt(ExportData data) {
  final out = StringBuffer()
    ..writeln(data.title)
    ..writeln(data.stamp);
  if (data.note != null) out.writeln(data.note);
  for (final t in data.tables) {
    final heading = '${t.title.toUpperCase()} (${t.rows.length})';
    out
      ..writeln()
      ..writeln(heading)
      ..writeln('=' * heading.length);
    for (final r in t.rows) {
      out.writeln('- ${_indent(r[t.main], '  ')}');
      final rest = [
        for (var i = 0; i < r.length; i++)
          if (i != t.main && r[i].isNotEmpty) '${t.head[i]}: ${_indent(r[i], '    ')}',
      ];
      if (rest.isNotEmpty) out.writeln('  ${rest.join(' | ')}');
    }
  }
  return out.toString().replaceAll('\n', '\r\n');
}

/// Mehrzeilige Werte (Notiz, Titel von außen): Folgezeilen eingerückt, damit keine wie ein neuer
/// Eintrag aussieht; `\r\n` und `\r` werden zu einem Umbruch (sonst am Ende `\r\r\n`).
String _indent(String v, String pad) => v.replaceAll(RegExp(r'\r\n?|\n'), '\n$pad');

/// Tabelle für Excel & Co.: je Bereich eine Überschrift, eine Kopfzeile und die Einträge.
/// Trennzeichen ist der Strichpunkt (wie Excel auf Deutsch), auf Englisch das Komma.
String exportCsv(ExportData data, {String sep = ';'}) {
  String cell(String v) {
    // Beginnt eine Zelle mit = + - @, würde Excel sie als Formel ausführen: entschärfen. Auch mit
    // Leerraum davor – manche Programme entfernen ihn beim Import und lesen dann eine Formel.
    final s = RegExp(r'^[\t\r]|^\s*[=+\-@]').hasMatch(v) ? "'$v" : v;
    return RegExp('[;,"\\r\\n]').hasMatch(s) ? '"${s.replaceAll('"', '""')}"' : s;
  }

  final lines = <String>[if (data.note != null) cell(data.note!)];
  for (final t in data.tables) {
    if (lines.isNotEmpty) lines.add('');
    lines
      ..add(cell(t.title))
      ..add(t.head.map(cell).join(sep));
    for (final r in t.rows) {
      lines.add(r.map(cell).join(sep));
    }
  }
  return '${lines.join('\r\n')}\r\n';
}

/// Die eingebaute PDF-Schrift kennt nur westeuropäische Zeichen (Umlaute ja, Emojis nein).
/// Typografische Zeichen werden ersetzt, alles andere Unbekannte wird je sichtbarem Zeichen zu „?“.
String pdfSafe(String s) {
  const map = {
    '„': '"',
    '“': '"',
    '”': '"',
    '‚': "'",
    '‘': "'",
    '’': "'",
    '–': '-',
    '—': '-',
    '…': '...',
    '€': 'EUR',
    '•': '-',
    '\u2002': ' ',
    '\u2003': ' ',
    '\u2007': ' ',
    '\u2009': ' ',
    '\u202F': ' ',
    '\u2010': '-',
    '\u2011': '-',
    '\u2212': '-',
    '‹': '<',
    '›': '>',
    '\u2028': '\n',
    '\u2029': '\n',
    '→': '->',
    '✓': 'x',
    '✔': 'x',
  };
  final out = <String>[];
  var joined = false;
  for (final r in s.runes) {
    // Emoji-Folge (mit Verbinder U+200D): das ganze sichtbare Zeichen wird nur ein „?“.
    if (joined) {
      joined = false;
      continue;
    }
    if (r == 0x200D) {
      joined = true;
      continue;
    }
    // Unsichtbare Format-Zeichen und Hautfarben ersatzlos weg, sonst stünde „?“ mitten im Wort.
    if (_pdfDropped(r)) continue;
    // Zerlegte Umlaute & Co. (Buchstabe + kombinierendes Zeichen) zusammensetzen, sonst weglassen.
    if (r >= 0x0300 && r <= 0x036F) {
      final composed = out.isEmpty ? null : _pdfCompose[r]?[out.last];
      if (composed != null) out.last = composed;
      continue;
    }
    final ch = String.fromCharCode(r);
    out.add(map[ch] ?? (r < 0x20 && r != 0x0A ? ' ' : (_latin1Printable(r) ? ch : '?')));
  }
  return out.join();
}

/// Zeichen, die die eingebaute PDF-Schrift darstellen kann (Latin-1 ohne Steuerzeichen).
bool _latin1Printable(int r) => r <= 0xFF && (r < 0x7F || r > 0x9F);

/// Null-Breiten-Zeichen, Varianten-Wähler und Hautfarben: nicht sichtbar bzw. Teil eines Emojis.
bool _pdfDropped(int r) =>
    (r >= 0x200B && r <= 0x200C) ||
    r == 0x2060 ||
    r == 0xFE0E ||
    r == 0xFE0F ||
    r == 0xFEFF ||
    (r >= 0x1F3FB && r <= 0x1F3FF);

/// Buchstabe + kombinierendes Zeichen → fertiges Latin-1-Zeichen (Text in zerlegter Form, NFD).
const _pdfCompose = {
  0x0300: {'A': 'À', 'E': 'È', 'I': 'Ì', 'O': 'Ò', 'U': 'Ù', 'a': 'à', 'e': 'è', 'i': 'ì', 'o': 'ò', 'u': 'ù'},
  0x0301: {
    'A': 'Á', 'E': 'É', 'I': 'Í', 'O': 'Ó', 'U': 'Ú', 'Y': 'Ý', //
    'a': 'á', 'e': 'é', 'i': 'í', 'o': 'ó', 'u': 'ú', 'y': 'ý',
  },
  0x0302: {'A': 'Â', 'E': 'Ê', 'I': 'Î', 'O': 'Ô', 'U': 'Û', 'a': 'â', 'e': 'ê', 'i': 'î', 'o': 'ô', 'u': 'û'},
  0x0303: {'A': 'Ã', 'N': 'Ñ', 'O': 'Õ', 'a': 'ã', 'n': 'ñ', 'o': 'õ'},
  0x0308: {
    'A': 'Ä', 'E': 'Ë', 'I': 'Ï', 'O': 'Ö', 'U': 'Ü', //
    'a': 'ä', 'e': 'ë', 'i': 'ï', 'o': 'ö', 'u': 'ü', 'y': 'ÿ',
  },
  0x030A: {'A': 'Å', 'a': 'å'},
  0x0327: {'C': 'Ç', 'c': 'ç'},
};

/// Höchstens so viel Text steht im PDF in einer Zelle einer Tabellenzeile. Eine Tabellenzeile
/// kann nicht über zwei Seiten gehen – wäre sie höher als eine Seite, legte die PDF-Bibliothek
/// endlos neue Seiten an. Längeres (Notiz, viele Unteraufgaben) geht in Fortsetzungszeilen
/// weiter; gekürzt wird nichts.
const pdfCellMax = 400;

/// Höchstens so viele Zeilen je Zelle – auch kurze Zeilen brauchen jede ihre Höhe.
const pdfCellLines = 15;

/// Schmale Spalten (Datum, Kategorie …) sind so breit wie ihr Inhalt: Längere Texte brechen nach
/// so vielen Zeichen um, sonst nähme eine sehr lange Kategorie Titel und Notiz den Platz weg.
const pdfNarrowWidth = 20;

/// Teilt eine Zeile der Tabelle auf eine oder mehrere Zeilen im PDF auf: Jede Zelle hat höchstens
/// [pdfCellMax] Zeichen und [pdfCellLines] Zeilen, der Rest steht in den Zeilen darunter.
/// [wide] = breite Spalte (Name, Unteraufgaben, Notiz); schmale brechen nach [pdfNarrowWidth] um.
List<List<String>> pdfRows(List<String> row, bool Function(int column) wide) {
  final cells = [for (final (i, v) in row.indexed) _pdfChunks(pdfSafe(v), wide(i) ? pdfCellMax : pdfNarrowWidth)];
  final n = cells.fold(1, (m, c) => c.length > m ? c.length : m);
  return [
    for (var k = 0; k < n; k++) [for (final c in cells) k < c.length ? c[k] : ''],
  ];
}

/// [text] in Stücke für je eine Zelle; jede Zeile höchstens [width] Zeichen (an Leerzeichen
/// umgebrochen, wo es geht).
List<String> _pdfChunks(String text, int width) {
  final lines = <String>[];
  for (var line in text.split('\n')) {
    while (line.length > width) {
      final cut = line.lastIndexOf(' ', width);
      final at = cut > 0 ? cut : width;
      lines.add(line.substring(0, at));
      line = line.substring(cut > 0 ? at + 1 : at);
    }
    lines.add(line);
  }
  final out = <String>[];
  var chunk = <String>[];
  var chars = 0;
  for (final line in lines) {
    if (chunk.isNotEmpty && (chunk.length >= pdfCellLines || chars + line.length > pdfCellMax)) {
      out.add(chunk.join('\n'));
      chunk = [];
      chars = 0;
    }
    chunk.add(line);
    chars += line.length;
  }
  out.add(chunk.join('\n'));
  return out;
}

/// PDF zum Lesen und Drucken: Titel, Stand und je Bereich eine Tabelle.
Future<Uint8List> exportPdf(ExportData data) {
  final doc = pw.Document(title: pdfSafe(data.title), creator: pdfSafe(data.title));
  const soft = PdfColor.fromInt(0xFF6B7785);

  doc.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      // Eine lange Tabelle darf viele Seiten füllen (Vorgabe der Bibliothek wären 20).
      maxPages: 2000,
      margin: const pw.EdgeInsets.fromLTRB(36, 40, 36, 40),
      footer: (c) => pw.Align(
        alignment: pw.Alignment.centerRight,
        child: pw.Text('${c.pageNumber} / ${c.pagesCount}', style: const pw.TextStyle(fontSize: 9, color: soft)),
      ),
      build: (c) => [
        pw.Text(
          pdfSafe(data.title),
          style: pw.TextStyle(fontSize: 22, fontWeight: pw.FontWeight.bold, color: _ink),
        ),
        pw.SizedBox(height: 2),
        pw.Text(pdfSafe(data.stamp), style: const pw.TextStyle(fontSize: 10, color: soft)),
        if (data.note != null) pw.Text(pdfSafe(data.note!), style: const pw.TextStyle(fontSize: 10, color: soft)),
        for (final t in data.tables) ...[
          pw.SizedBox(height: 18),
          pw.Text(
            pdfSafe('${t.title} (${t.rows.length})'),
            style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold, color: _ink),
          ),
          pw.SizedBox(height: 6),
          if (t.rows.isEmpty) pw.Text('-', style: const pw.TextStyle(fontSize: 10, color: soft)) else _pdfTable(t),
        ],
      ],
    ),
  );
  return doc.save();
}

/// Schriftfarbe im PDF.
const _ink = PdfColor.fromInt(0xFF1F2933);

pw.Widget _pdfTable(ExportTable t) {
  const head = PdfColor.fromInt(0xFF2F6FB0);
  const stripe = PdfColor.fromInt(0xFFF2F6FA);
  const line = PdfColor.fromInt(0xFFD5DDE5);
  // Fortsetzungszeilen bekommen den Streifen ihrer Zeile, damit man sieht, was zusammengehört.
  final rows = <List<String>>[], odd = <bool>[];
  for (final (n, r) in t.rows.indexed) {
    for (final part in pdfRows(r, (i) => i == t.main || t.wide.contains(i))) {
      rows.add(part);
      odd.add(n.isOdd);
    }
  }
  return pw.TableHelper.fromTextArray(
    headers: [for (final h in t.head) pdfSafe(h)],
    data: rows,
    border: const pw.TableBorder(
      horizontalInside: pw.BorderSide(color: line, width: 0.5),
      bottom: pw.BorderSide(color: line, width: 0.5),
    ),
    headerStyle: pw.TextStyle(fontSize: 9.5, fontWeight: pw.FontWeight.bold, color: PdfColors.white),
    headerDecoration: const pw.BoxDecoration(color: head),
    headerAlignment: pw.Alignment.centerLeft,
    cellStyle: const pw.TextStyle(fontSize: 9.5, color: _ink),
    cellAlignment: pw.Alignment.topLeft,
    cellPadding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 4),
    // `rowNum` zählt die Kopfzeile mit.
    cellDecoration: (_, _, rowNum) =>
        odd[rowNum - 1] ? const pw.BoxDecoration(color: stripe) : const pw.BoxDecoration(),
    // Schmale Spalten (Datum, Ja/Nein …) so breit wie ihr Inhalt (umgebrochen, siehe
    // [pdfNarrowWidth]); Name, Unteraufgaben und Notiz teilen sich den Rest.
    columnWidths: {t.main: const pw.FlexColumnWidth(3), for (final w in t.wide) w: const pw.FlexColumnWidth(2)},
    defaultColumnWidth: const pw.IntrinsicColumnWidth(),
  );
}

/// Öffnet „Speichern unter“ und schreibt die Datei. `false`, wenn abgebrochen wurde.
/// Tests ersetzen das, damit kein Dialog aufgeht.
Future<bool> Function(String name, Uint8List bytes, String mime) saveExportFile = (name, bytes, mime) async =>
    await FilePicker.saveFile(fileName: name, bytes: bytes, mimeType: mime) != null;
