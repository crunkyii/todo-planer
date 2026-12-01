import 'package:material_ui/material_ui.dart';

import '../../app_services.dart';
import '../../services/export.dart';
import '../../util/fmt.dart';
import '../../widgets/app_icon.dart';
import '../../widgets/ui.dart';
import 'sheet_parts.dart';

/// Auswahl des Dateiformats für den Export; ein Tipp öffnet „Speichern unter“.
class ExportSheet extends StatefulWidget {
  const ExportSheet({super.key});

  @override
  State<ExportSheet> createState() => _ExportSheetState();
}

class _ExportSheetState extends State<ExportSheet> {
  /// Läuft gerade ein Export? Gilt für alle Blätter: Das Blatt lässt sich während des Laufs
  /// schließen und neu öffnen, ein zweiter Tipp darf dann keinen zweiten Lauf starten.
  static final _running = ValueNotifier(false);

  Future<void> _export(ExportFormat format) async {
    if (_running.value) return;
    final app = context.app;
    final l = context.l;
    final nav = Navigator.of(context);
    _running.value = true;
    try {
      final f = Fmt.of(context);
      // Ältere erledigte Aufgaben liegen nur online: für den Export alle holen. Klappt das
      // nicht (offline), steht im Export und in der Meldung, wie viele fehlen.
      final older = await app.sync.fetchOlderDone();
      final data = buildExport(app.store, l, f, older: older?.tasks, olderMissing: older?.missing ?? 0);
      final bytes = await exportBytes(data, format, commaCsv: f.en);
      // Inzwischen geschlossen: kein „Speichern unter“ ohne sichtbaren Anlass.
      if (!mounted) return;
      final saved = await saveExportFile(exportFileName(format), bytes, format.mime);
      if (!saved) return; // abgebrochen: Auswahl bleibt offen
      if (mounted) nav.pop();
      app.snack.show(data.note ?? l.exportSaved, icon: data.note == null ? Ic.check : Ic.alert);
    } on Object catch (e) {
      // Auch Programmfehler (z. B. aus der PDF-Bibliothek) melden statt still zu scheitern.
      debugPrint('Export fehlgeschlagen: ${e.runtimeType}');
      app.snack.show(l.exportFailed, icon: Ic.alert);
    } finally {
      _running.value = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l;
    Widget row(ExportFormat f, String sub) =>
        SetRow(title: f.ext.toUpperCase(), subtitle: sub, chevron: true, onTap: () => _export(f));
    return SheetBody(
      children: [
        SheetTitle(l.exportData),
        ValueListenableBuilder(
          valueListenable: _running,
          builder: (context, busy, child) => Opacity(opacity: busy ? 0.5 : 1, child: child),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              row(ExportFormat.pdf, l.exportPdfSub),
              row(ExportFormat.txt, l.exportTxtSub),
              row(ExportFormat.csv, l.exportCsvSub),
            ],
          ),
        ),
      ],
    );
  }
}
