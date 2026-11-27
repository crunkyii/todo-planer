import 'package:material_ui/material_ui.dart';

import 'app_services.dart';
import 'data/settings_store.dart';
import 'l10n/gen/app_localizations.dart';
import 'screens/login_screen.dart';
import 'screens/setup_screen.dart';
import 'screens/shell.dart';
import 'theme/app_theme.dart';
import 'theme/tokens.dart';
import 'widgets/ui.dart';

/// Die App: Theme, Sprache und welcher Bildschirm gerade dran ist.
class TodoApp extends StatelessWidget {
  const TodoApp({super.key, required this.services});
  final AppServices services;

  @override
  Widget build(BuildContext context) {
    final s = services.settings;
    return AppScope(
      services: services,
      child: ListenableBuilder(
        listenable: s,
        builder: (context, _) => MaterialApp(
          onGenerateTitle: (c) => AppLocalizations.of(c).appTitle,
          debugShowCheckedModeBanner: false,
          locale: Locale(s.lang),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: const [AppLocalizations.delegate, ...GlobalMaterialLocalizations.delegates],
          theme: buildAppTheme(s.theme, dark: false, custom: services.marketTheme),
          darkTheme: buildAppTheme(s.theme, dark: true, custom: services.marketTheme),
          themeMode: themeModeOf(s.mode),
          themeAnimationDuration: const Duration(milliseconds: 200),
          scrollBehavior: const AppScrollBehavior(),
          builder: (context, child) => MediaQuery.withClampedTextScaling(maxScaleFactor: maxTextScale, child: child!),
          home: const RootGate(),
        ),
      ),
    );
  }
}

/// Einrichtung → Anmeldung → App, je nach gespeichertem Zustand.
class RootGate extends StatefulWidget {
  const RootGate({super.key});

  @override
  State<RootGate> createState() => _RootGateState();
}

class _RootGateState extends State<RootGate> {
  AppServices? _app;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final app = AppScope.read(context);
    if (identical(app, _app)) return;
    _app = app..confirmDiscard = (n) => showDiscardDialog(context, n);
  }

  @override
  void dispose() {
    _app?.confirmDiscard = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([app, app.settings]),
      builder: (context, _) {
        final s = app.settings;
        final Widget screen;
        if (s.syncMode == SyncMode.none || app.setupOpen || app.sqlSignedOut) {
          // Von der eigenen SQL-Datenbank abgemeldet: gleich wieder zu deren Zugangsdaten.
          final atDb = app.setupOpen || app.sqlSignedOut;
          screen = SetupScreen(key: ValueKey('setup-$atDb'), startAtDb: atDb);
        } else if (s.syncMode == SyncMode.cloud && app.user == null) {
          screen = LoginScreen(key: ValueKey('login-${s.cloud?.url}'));
        } else {
          screen = const AppShell();
        }
        return AnimatedSwitcher(duration: const Duration(milliseconds: 250), child: screen);
      },
    );
  }
}

/// Vor dem Wechsel zu einem anderen Konto bzw. einer anderen Datenbank: [pending] Änderungen
/// sind noch nicht hochgeladen und würden gelöscht. `true` = löschen und wechseln.
Future<bool> showDiscardDialog(BuildContext context, int pending) async {
  if (!context.mounted) return false;
  final l = context.l;
  final tok = context.tok;
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      backgroundColor: tok.surf,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Sizes.rSheet)),
      title: Text(
        l.discardTitle,
        style: TextStyle(fontSize: Fs.sheetTitle, color: tok.text),
      ),
      content: SizedBox(
        width: 360,
        child: Text(
          l.discardBody(pending),
          style: TextStyle(fontSize: Fs.body, color: tok.text),
        ),
      ),
      actions: [
        AppButton(label: l.cancel, kind: BtnKind.text, onTap: () => Navigator.pop(context, false)),
        AppButton(label: l.discardConfirm, kind: BtnKind.danger, onTap: () => Navigator.pop(context, true)),
      ],
    ),
  );
  return ok ?? false;
}
