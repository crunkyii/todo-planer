import 'package:material_ui/material_ui.dart';

import '../data/local_db.dart' show DatabaseTooNew;
import '../l10n/gen/app_localizations.dart';
import '../services/error_messages.dart';
import '../theme/app_theme.dart';
import '../theme/tokens.dart';
import '../widgets/app_icon.dart';

/// Führt den Start [start] aus. Wirft er, kommt statt der App eine kleine Fehler-App – sonst
/// erschiene nie ein Fenster, und unter Windows hielte der unsichtbare Prozess die
/// Einzelinstanz-Sperre, sodass jeder weitere Start still endet.
Future<Widget> startOrError(Future<Widget> Function() start) async {
  try {
    return await start();
  } on Object catch (e, st) {
    // Nur die Art des Fehlers ins Log – die Meldung kann Daten enthalten.
    debugPrint('Start fehlgeschlagen: ${errorLogLine(e)}\n$st');
    return StartErrorApp(error: errorLogLine(e), tooNew: e is DatabaseTooNew);
  }
}

/// Fehler, die niemand abfängt (z. B. in `unawaited`-Aufrufen), nur ins Log schreiben.
void logUncaughtErrors() {
  WidgetsBinding.instance.platformDispatcher.onError = (e, st) {
    debugPrint('Unbehandelter Fehler: ${errorLogLine(e)}\n$st');
    return true;
  };
}

/// Ersatz für die App, wenn der Start scheitert: sagt, was los ist, statt still hängen zu bleiben.
class StartErrorApp extends StatelessWidget {
  const StartErrorApp({super.key, required this.error, this.tooNew = false});

  /// Art des Fehlers (ohne Meldungstext), damit eine Rückmeldung etwas Greifbares hat.
  final String error;

  /// Die Datenbank stammt von einer neueren App-Version (siehe [DatabaseTooNew]).
  final bool tooNew;

  @override
  Widget build(BuildContext context) => MaterialApp(
    onGenerateTitle: (c) => AppLocalizations.of(c).appTitle,
    debugShowCheckedModeBanner: false,
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: const [AppLocalizations.delegate, ...GlobalMaterialLocalizations.delegates],
    theme: buildAppTheme('himmel', dark: false),
    darkTheme: buildAppTheme('himmel', dark: true),
    home: Builder(
      builder: (context) {
        final l = AppLocalizations.of(context);
        final tok = context.tok;
        return Material(
          color: tok.bg,
          child: SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(32),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: Sizes.maxWidth),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      AppIcon(Ic.alert, size: 44, stroke: 1.5, color: tok.sub),
                      const SizedBox(height: 16),
                      Text(
                        l.startErrorTitle,
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: Fs.title, color: tok.text),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        tooNew ? l.startErrorTooNew : l.startErrorBody(error),
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: Fs.body, color: tok.sub),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    ),
  );
}
